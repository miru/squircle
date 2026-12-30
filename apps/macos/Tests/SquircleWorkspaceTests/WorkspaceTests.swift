import Foundation
import SquircleCore
import SquircleServers
import SquircleSession
import SquircleTestSupport
import SquircleWorkspace
import Testing

/// A workspace whose connections go nowhere, with what they were asked.
@MainActor
private func makeWorkspace(
    _ profiles: [ServerProfile],
    passwords: [UUID: String] = [:],
    vault: MemoryVault = MemoryVault()
) throws -> (Workspace, Recorder) {
    let list = ServerList(storage: MemoryServerStorage(), vault: vault)
    for profile in profiles {
        try list.save(profile, password: passwords[profile.id].map { .set($0) } ?? .keep)
    }
    let recorder = Recorder()
    let workspace = Workspace(servers: list, makeSession: {
        ConnectionModel(open: { settings, _ in
            recorder.opened.append(settings)
            let connection = FakeConnection()
            recorder.connections.append(connection)
            return connection
        })
    })
    return (workspace, recorder)
}

@Suite @MainActor struct WorkspaceTests {
    private let cafe = ServerProfile(
        name: "Cafe",
        host: "irc.example.net",
        port: 6667,
        useTls: false,
        nick: "alice",
        sendEncoding: .iso2022jp,
        receiveEncoding: .iso2022jp,
        channels: ["#rust", "#swift"],
        connectsAtLaunch: true
    )
    private let club = ServerProfile(name: "Club", host: "irc.example.org", nick: "alicia")

    @Test func everySavedServerHasAConnectionThatIsNotOpenYet() throws {
        let (workspace, recorder) = try makeWorkspace([cafe, club])
        #expect(Set(workspace.sessions.keys) == [cafe.id, club.id])
        #expect(workspace.sessions[cafe.id]?.phase == .idle)
        #expect(recorder.opened.isEmpty)
        #expect(workspace.selection == nil)
    }

    @Test func whatOthersSayIsHandedOnWithItsServer() async throws {
        let (workspace, _) = try makeWorkspace([cafe, club])
        var heard: [(UUID, IncomingMessage)] = []
        workspace.onMessage = { heard.append(($0, $1)) }
        workspace.connect(club.id)
        let session = try #require(workspace.sessions[club.id])
        session.onEvent(event: .registered(nick: "alicia"))
        session.onEvent(event: received(from: "bob", "PRIVMSG", "#swift", "hello"))

        #expect(await waitUntil { heard.count == 1 })
        #expect(heard.first?.0 == club.id)
        #expect(heard.first?.1.page == "#swift")
        #expect(heard.first?.1.text == "hello")
    }

    @Test func connectingUsesTheSavedServerAndItsPassword() async throws {
        // The cafe does not use TLS: the user has agreed to that.
        var cafe = cafe
        cafe.allowsUnencryptedLogin = true
        let (workspace, recorder) = try makeWorkspace([cafe, club], passwords: [cafe.id: "alice/cafe:sesame"])
        workspace.connect(cafe.id)

        #expect(recorder.opened.count == 1)
        let settings = try #require(recorder.opened.first)
        #expect(settings.host == "irc.example.net")
        #expect(settings.port == 6667)
        #expect(settings.nick == "alice")
        #expect(settings.serverPassword == "alice/cafe:sesame")
        #expect(settings.sendEncoding == "ISO-2022-JP")
        // Unless switched off for the server, a lost connection is taken up again.
        #expect(settings.reconnect)
        #expect(workspace.sessions[cafe.id]?.phase == .connecting)
        #expect(workspace.sessions[club.id]?.phase == .idle)

        // Its channels are joined once the server welcomes us.
        workspace.sessions[cafe.id]?.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil(seconds: 3) { recorder.connections.first?.messages.isEmpty == false })
        #expect(recorder.connections.first?.messages == ["JOIN #rust,#swift"])
    }

    @Test func severalServersCanBeConnectedAtTheSameTime() async throws {
        let (workspace, recorder) = try makeWorkspace([cafe, club])
        workspace.connect(cafe.id)
        workspace.connect(club.id)
        // Asking again while connected opens nothing new.
        workspace.connect(cafe.id)
        #expect(recorder.opened.map(\.host) == ["irc.example.net", "irc.example.org"])

        workspace.sessions[cafe.id]?.onEvent(event: .registered(nick: "alice"))
        workspace.sessions[club.id]?.onEvent(event: .registered(nick: "alicia"))
        #expect(await waitUntil(seconds: 3) {
            workspace.sessions[cafe.id]?.phase == .registered(nick: "alice")
                && workspace.sessions[club.id]?.phase == .registered(nick: "alicia")
        })

        // Ending one leaves the other alone.
        workspace.disconnect(cafe.id)
        #expect(recorder.connections[0].quits.count == 1)
        #expect(recorder.connections[1].quits.isEmpty)
    }

    @Test func startingConnectsOnlyTheServersMarkedForItAndOnlyOnce() throws {
        let (workspace, recorder) = try makeWorkspace([club, cafe])
        workspace.start()
        #expect(recorder.opened.map(\.host) == ["irc.example.net"])
        // The first server in the list is the one shown.
        #expect(workspace.selection == Workspace.Place(server: club.id))
        #expect(workspace.selectedProfile == club)

        workspace.start()
        #expect(recorder.opened.count == 1)
    }

    @Test func whatIsSaidOnAServerNotOnScreenCountsAsUnread() async throws {
        let (workspace, _) = try makeWorkspace([cafe, club])
        let cafeSession = try #require(workspace.sessions[cafe.id])
        workspace.connect(cafe.id)
        workspace.select(Workspace.Place(server: cafe.id))
        cafeSession.onEvent(event: .registered(nick: "alice"))
        cafeSession.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil(seconds: 3) { cafeSession.selected.name == "#rust" })
        #expect(workspace.selection == Workspace.Place(server: cafe.id, buffer: BufferID(name: "#rust")))

        // Read as it arrives while its page is on screen.
        cafeSession.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "hello"))
        #expect(await waitUntil(seconds: 3) { cafeSession.buffer(named: "#rust")?.lines.last?.text == "<bob> hello" })
        #expect(cafeSession.unread == 0)

        workspace.select(Workspace.Place(server: club.id))
        #expect(workspace.selectedSession === workspace.sessions[club.id])
        cafeSession.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "still there?"))
        #expect(await waitUntil(seconds: 3) { cafeSession.unread == 1 })

        workspace.select(Workspace.Place(server: cafe.id, buffer: BufferID(name: "#rust")))
        #expect(cafeSession.unread == 0)
    }

    @Test func aPasswordThatCannotBeReadIsReportedAndNothingIsOpened() throws {
        let vault = MemoryVault()
        let (workspace, recorder) = try makeWorkspace([cafe], vault: vault)
        vault.fail(with: VaultError(status: -25308))

        workspace.connect(cafe.id)
        #expect(recorder.opened.isEmpty)
        #expect(workspace.sessions[cafe.id]?.phase == .idle)
        #expect(workspace.sessions[cafe.id]?.buffers.first?.lines.last?.kind == .error)
    }

    @Test func aNewServerIsShownAndAChangedOneKeepsItsConnection() throws {
        let (workspace, recorder) = try makeWorkspace([cafe])
        workspace.start()
        let before = try #require(workspace.sessions[cafe.id])

        try workspace.save(club, password: .set("mellon"))
        #expect(workspace.servers.profiles == [cafe, club])
        #expect(workspace.selection == Workspace.Place(server: club.id))
        #expect(try workspace.servers.password(for: club.id) == "mellon")

        var renamed = cafe
        renamed.name = "Coffee"
        try workspace.save(renamed)
        #expect(workspace.sessions[cafe.id] === before)
        #expect(recorder.connections.first?.quits.isEmpty == true)
        // Changing another server does not move what is on screen.
        #expect(workspace.selection == Workspace.Place(server: club.id))
    }

    @Test func removingAServerDisconnectsItAndShowsAnother() throws {
        // The cafe does not use TLS: the user has agreed to that.
        var cafe = cafe
        cafe.allowsUnencryptedLogin = true
        let (workspace, recorder) = try makeWorkspace([cafe, club], passwords: [cafe.id: "sesame"])
        workspace.start()
        workspace.select(Workspace.Place(server: cafe.id))

        try workspace.remove(cafe.id)
        #expect(recorder.connections.first?.quits.count == 1)
        #expect(workspace.sessions[cafe.id] == nil)
        #expect(workspace.servers.profiles == [club])
        #expect(try workspace.servers.password(for: cafe.id) == nil)
        #expect(workspace.selection == Workspace.Place(server: club.id))

        try workspace.remove(club.id)
        #expect(workspace.selection == nil)
        #expect(workspace.sessions.isEmpty)
    }

    @Test func addingAChannelJoinsItAndSavesItWithTheServer() async throws {
        let (workspace, recorder) = try makeWorkspace([cafe, club])
        workspace.connect(cafe.id)
        workspace.sessions[cafe.id]?.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil { recorder.connections.first?.messages.isEmpty == false })

        // Typed without its sign, on the server that is not on screen.
        workspace.select(Workspace.Place(server: club.id))
        #expect(try workspace.addChannel(" zig ", to: cafe.id))

        #expect(recorder.connections.first?.messages.last == "JOIN #zig")
        #expect(workspace.servers.profile(cafe.id)?.channels == ["#rust", "#swift", "#zig"])
        #expect(workspace.servers.profile(club.id)?.channels == [])
        // The new channel is shown.
        #expect(workspace.selection == Workspace.Place(server: cafe.id, buffer: BufferID(name: "#zig")))
    }

    @Test func aChannelAlreadySavedIsNotSavedTwice() throws {
        let (workspace, _) = try makeWorkspace([cafe])
        #expect(try workspace.addChannel("#RUST", to: cafe.id))
        #expect(workspace.servers.profile(cafe.id)?.channels == ["#rust", "#swift"])
    }

    @Test func aChannelAddedWhileNotConnectedIsJoinedOnTheNextConnection() async throws {
        let (workspace, recorder) = try makeWorkspace([club])
        #expect(try workspace.addChannel("#zig", to: club.id))
        #expect(recorder.opened.isEmpty)
        #expect(workspace.sessions[club.id]?.buffer(named: "#zig")?.isJoined == false)

        workspace.connect(club.id)
        workspace.sessions[club.id]?.onEvent(event: .registered(nick: "alicia"))
        #expect(await waitUntil { recorder.connections.first?.messages == ["JOIN #zig"] })
    }

    @Test func aNameThatCannotBeAChannelIsNotAdded() throws {
        let (workspace, _) = try makeWorkspace([cafe])
        #expect(try workspace.addChannel("two words", to: cafe.id) == false)
        #expect(try workspace.addChannel("#zig", to: UUID()) == false)
        #expect(workspace.servers.profile(cafe.id)?.channels == ["#rust", "#swift"])
        #expect(workspace.sessions[cafe.id]?.buffers.count == 1)
    }

    @Test func removingAChannelLeavesItAndForgetsIt() async throws {
        let (workspace, recorder) = try makeWorkspace([cafe])
        workspace.connect(cafe.id)
        let session = try #require(workspace.sessions[cafe.id])
        session.onEvent(event: .registered(nick: "alice"))
        session.onEvent(event: .channelJoined(channel: "#rust"))
        session.onEvent(event: .channelJoined(channel: "#swift"))
        #expect(await waitUntil { session.buffer(named: "#swift")?.isJoined == true })

        try workspace.removePage(Workspace.Place(server: cafe.id, buffer: BufferID(name: "#Rust")))
        #expect(recorder.connections.first?.messages.last == "PART #rust")
        #expect(session.buffer(named: "#rust") == nil)
        #expect(workspace.servers.profile(cafe.id)?.channels == ["#swift"])

        // Connecting afresh does not go back into it.
        workspace.disconnect(cafe.id)
        session.onEvent(event: .disconnected(reason: .quit, description: "quit"))
        #expect(await waitUntil { session.phase == .disconnected(reason: "quit") })
        workspace.connect(cafe.id)
        session.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil { recorder.connections.last?.messages == ["JOIN #swift"] })
        #expect(recorder.connections.count == 2)
    }

    @Test func removingAPageThatIsNotThereChangesNothing() throws {
        let (workspace, _) = try makeWorkspace([cafe])
        try workspace.removePage(Workspace.Place(server: cafe.id))
        try workspace.removePage(Workspace.Place(server: UUID(), buffer: BufferID(name: "#rust")))
        #expect(workspace.servers.profile(cafe.id)?.channels == ["#rust", "#swift"])
    }

    // A password and no encryption

    @Test func aPasswordIsNotSentWithoutEncryptionBeforeTheUserAgrees() throws {
        let (workspace, recorder) = try makeWorkspace([cafe, club], passwords: [cafe.id: "sesame"])
        workspace.connect(cafe.id)
        // Asked once, however often connecting is tried.
        workspace.connect(cafe.id)
        #expect(recorder.opened.isEmpty)
        #expect(workspace.passwordQuestions == [cafe.id])
        #expect(workspace.sessions[cafe.id]?.phase == .idle)
        #expect(workspace.servers.profile(cafe.id)?.allowsUnencryptedLogin == false)
    }

    @Test func agreeingConnectsAndIsRememberedForTheServer() throws {
        let (workspace, recorder) = try makeWorkspace([cafe], passwords: [cafe.id: "sesame"])
        workspace.connect(cafe.id)
        try workspace.answerPasswordQuestion(for: cafe.id, send: true)
        #expect(workspace.passwordQuestions.isEmpty)
        #expect(recorder.opened.count == 1)
        #expect(recorder.opened.first?.serverPassword == "sesame")
        #expect(recorder.opened.first?.allowPasswordWithoutTls == true)
        #expect(workspace.servers.profile(cafe.id)?.allowsUnencryptedLogin == true)

        // The next connection does not ask again.
        workspace.sessions[cafe.id]?.onEvent(event: .disconnected(reason: .quit, description: "quit"))
        workspace.disconnect(cafe.id)
    }

    @Test func aServerThatWasAgreedToIsNotAskedAbout() throws {
        var agreed = cafe
        agreed.allowsUnencryptedLogin = true
        let (workspace, recorder) = try makeWorkspace([agreed], passwords: [cafe.id: "sesame"])
        workspace.connect(cafe.id)
        #expect(workspace.passwordQuestions.isEmpty)
        #expect(recorder.opened.first?.allowPasswordWithoutTls == true)
    }

    @Test func decliningDoesNotConnectAndSaysSo() throws {
        let (workspace, recorder) = try makeWorkspace([cafe], passwords: [cafe.id: "sesame"])
        workspace.connect(cafe.id)
        try workspace.answerPasswordQuestion(for: cafe.id, send: false)
        #expect(workspace.passwordQuestions.isEmpty)
        #expect(recorder.opened.isEmpty)
        #expect(workspace.servers.profile(cafe.id)?.allowsUnencryptedLogin == false)
        let lines = workspace.sessions[cafe.id]?.buffers.first?.lines.map(\.text) ?? []
        #expect(lines.last == "Not connected: the password would be sent without encryption.")
        // Asking again is possible.
        workspace.connect(cafe.id)
        #expect(workspace.passwordQuestions == [cafe.id])
    }

    @Test func withoutAPasswordOrWithEncryptionNothingIsAsked() throws {
        var encrypted = club
        encrypted.useTls = true
        let (workspace, recorder) = try makeWorkspace(
            [cafe, encrypted], passwords: [club.id: "mellon"]
        )
        workspace.connect(cafe.id)
        workspace.connect(club.id)
        #expect(workspace.passwordQuestions.isEmpty)
        #expect(recorder.opened.count == 2)
        #expect(recorder.opened.allSatisfy { !$0.allowPasswordWithoutTls })
    }

    @Test func connectingAtLaunchAsksToo() throws {
        let (workspace, recorder) = try makeWorkspace([cafe], passwords: [cafe.id: "sesame"])
        workspace.start()
        #expect(recorder.opened.isEmpty)
        #expect(workspace.passwordQuestions == [cafe.id])
    }

    @Test func anotherAddressNeedsAgreeingToAgain() throws {
        var agreed = cafe
        agreed.allowsUnencryptedLogin = true
        let (workspace, _) = try makeWorkspace([agreed], passwords: [cafe.id: "sesame"])

        // Something else about the server does not take the agreement back.
        var renamed = agreed
        renamed.name = "Corner cafe"
        try workspace.save(renamed)
        #expect(workspace.servers.profile(cafe.id)?.allowsUnencryptedLogin == true)

        var moved = renamed
        moved.host = "irc.example.com"
        try workspace.save(moved)
        #expect(workspace.servers.profile(cafe.id)?.allowsUnencryptedLogin == false)
    }

    @Test func aRemovedServerIsNoLongerAskedAbout() throws {
        let (workspace, _) = try makeWorkspace([cafe, club], passwords: [cafe.id: "sesame"])
        workspace.connect(cafe.id)
        try workspace.remove(cafe.id)
        #expect(workspace.passwordQuestions.isEmpty)
    }

    @Test func leavingEveryServerQuitsTheOpenConnectionsOnly() throws {
        let (workspace, recorder) = try makeWorkspace([cafe, club])
        // Nothing is open yet.
        #expect(workspace.disconnectAll() == 0)

        workspace.connect(cafe.id)
        #expect(workspace.disconnectAll() == 1)
        #expect(recorder.connections.count == 1)
        #expect(recorder.connections.first?.quits.count == 1)
    }

    @Test func aConnectionThatHasEndedIsNotAskedToQuitAgain() async throws {
        let (workspace, recorder) = try makeWorkspace([cafe])
        workspace.connect(cafe.id)
        let session = try #require(workspace.sessions[cafe.id])
        session.onEvent(event: .disconnected(reason: .quit, description: "quit"))
        _ = await waitUntil { session.phase == .disconnected(reason: "quit") }
        #expect(workspace.disconnectAll() == 0)
        #expect(recorder.connections.first?.quits.isEmpty == true)
    }
}

/// Japanese on a server that uses ISO-2022-JP, through everything between
/// a saved server and the real core. Nothing leaves this machine.
@Test @MainActor
func japaneseIsReadAndSentInTheEncodingSavedForTheServer() async throws {
    // "こんにちは" in ISO-2022-JP.
    let hello = "\u{1B}$B$3$s$K$A$O\u{1B}(B"
    let server = try StandInServer(
        welcomeNick: "alice",
        afterWelcome: Array(":bob!b@example.net PRIVMSG #cafe :\(hello)\r\n".utf8)
    )
    var draft = ServerDraft()
    draft.host = "127.0.0.1"
    draft.port = String(server.port)
    draft.useTls = false
    draft.nick = "alice"
    draft.sendEncoding = .iso2022jp
    let profile = try #require(draft.profile())

    let list = ServerList(storage: MemoryServerStorage(), vault: MemoryVault())
    let workspace = Workspace(servers: list)
    try workspace.save(profile)
    workspace.connect(profile.id)
    let session = try #require(workspace.sessions[profile.id])

    #expect(await waitUntil { session.buffer(named: "#cafe")?.lines.last?.text == "<bob> こんにちは" })

    session.openConversation(with: "#cafe")
    // With the wave dash as a Mac types it (U+301C).
    session.submit("こんにちは\u{301C}")
    workspace.disconnect(profile.id)
    #expect(await waitUntil { server.isFinished })

    // The same greeting, then JIS row 1 cell 33, then back to ASCII. No
    // `:` before it: the core writes one only when the text needs it, and
    // one word does not.
    #expect(server.lines.contains("PRIVMSG #cafe \u{1B}$B$3$s$K$A$O!A\u{1B}(B"))
    #expect(session.buffer(named: "#cafe")?.lines.last?.text == "<alice> こんにちは\u{301C}")
}
