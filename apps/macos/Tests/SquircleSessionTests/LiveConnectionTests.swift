import SquircleCore
import SquircleSession
import Testing

/// The model against the real core, talking to a stand-in server on this
/// machine. Nothing leaves the machine.
@Test @MainActor
func theRealCoreConnectsJoinsSendsAndQuits() async throws {
    let server = try StandInServer(welcomeNick: "alice")
    let model = ConnectionModel()
    model.connect(settings: settings(port: server.port), joining: "#rust")

    #expect(await waitUntil { model.phase == .registered(nick: "alice") })
    // The stand-in never confirms the JOIN, so choose where to speak by
    // hand, the way a user would open a conversation.
    model.openConversation(with: "#rust")
    #expect(model.selected.name == "#rust")

    model.submit("hello from the app")
    model.disconnect()

    #expect(await waitUntil {
        if case .disconnected = model.phase { return true }
        return false
    })
    #expect(await waitUntil { server.isFinished })

    let sent = server.lines
    #expect(sent.contains("NICK alice"))
    #expect(sent.contains("JOIN #rust"))
    #expect(sent.contains("PRIVMSG #rust :hello from the app"))
    #expect(sent.last?.hasPrefix("QUIT") == true)
    #expect(model.buffers.first?.lines.map(\.text).contains("Welcome") == true)
}

/// Japanese on a server that uses ISO-2022-JP: what others say is read, and
/// what we say goes out in that encoding. The settings come from the form,
/// so this also shows that the choice made there reaches the core.
@Test @MainActor
func japaneseIsReadAndSentInTheEncodingOfTheServer() async throws {
    // "こんにちは" in ISO-2022-JP.
    let hello = "\u{1B}$B$3$s$K$A$O\u{1B}(B"
    let server = try StandInServer(
        welcomeNick: "alice",
        afterWelcome: Array(":bob!b@example.net PRIVMSG #cafe :\(hello)\r\n".utf8)
    )
    var draft = ConnectionDraft()
    draft.host = "127.0.0.1"
    draft.port = String(server.port)
    draft.useTls = false
    draft.nick = "alice"
    draft.sendEncoding = .iso2022jp
    let model = ConnectionModel()
    model.connect(settings: try #require(draft.settings()), joining: nil)

    #expect(await waitUntil { model.buffer(named: "#cafe")?.lines.last?.text == "<bob> こんにちは" })

    model.openConversation(with: "#cafe")
    // With the wave dash as a Mac types it (U+301C).
    model.submit("こんにちは\u{301C}")
    model.disconnect()
    #expect(await waitUntil { server.isFinished })

    // The same greeting, then JIS row 1 cell 33, then back to ASCII. No
    // `:` before it: the core writes one only when the text needs it, and
    // one word does not.
    #expect(server.lines.contains("PRIVMSG #cafe \u{1B}$B$3$s$K$A$O!A\u{1B}(B"))
    #expect(model.buffer(named: "#cafe")?.lines.last?.text == "<alice> こんにちは\u{301C}")
}
