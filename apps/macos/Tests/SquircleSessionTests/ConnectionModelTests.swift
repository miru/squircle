import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// A model wired to a connection that goes nowhere.
@MainActor
private func connectedModel(joining channels: [String] = []) -> (ConnectionModel, FakeConnection) {
    let fake = FakeConnection()
    let model = ConnectionModel(open: { _, _ in fake })
    model.connect(settings: settings(), joining: channels)
    return (model, fake)
}

/// A model that the server has welcomed as `alice` and that is in `#rust`.
@MainActor
private func modelInRust() async -> (ConnectionModel, FakeConnection) {
    let (model, fake) = connectedModel()
    model.onEvent(event: .registered(nick: "alice"))
    model.onEvent(event: received(from: "alice", "JOIN", "#rust"))
    model.onEvent(event: .channelJoined(channel: "#rust"))
    _ = await waitUntil { model.buffer(named: "#rust")?.isJoined == true }
    return (model, fake)
}

@MainActor
private func texts(_ model: ConnectionModel, in name: String? = nil) -> [String] {
    let buffer = name.map { model.buffer(named: $0) } ?? model.buffers.first
    return buffer?.lines.map(\.text) ?? []
}

@Suite @MainActor struct ConnectionModelTests {
    @Test func startsIdleWithOnlyTheServerPage() {
        let model = ConnectionModel(open: { _, _ in FakeConnection() })
        #expect(model.phase == .idle)
        #expect(model.buffers.count == 1)
        #expect(model.buffers.first?.kind == .server)
        #expect(model.buffers.first?.lines.isEmpty == true)
        #expect(model.selected.kind == .server)
    }

    @Test func connectingOpensTheConnectionWithTheSettings() {
        let recorder = Recorder()
        let model = ConnectionModel(open: { settings, _ in
            recorder.opened.append(settings)
            return FakeConnection()
        })
        model.connect(settings: settings(port: 6697, nick: "alice"), joining: [])

        #expect(model.phase == .connecting)
        #expect(recorder.opened.count == 1)
        #expect(recorder.opened.first?.port == 6697)
        #expect(texts(model) == ["Connecting to 127.0.0.1:6697"])
        // The server page takes the server's name.
        #expect(model.buffers.first?.name == "127.0.0.1")

        // A second request while one is open does nothing.
        model.connect(settings: settings(), joining: [])
        #expect(recorder.opened.count == 1)
    }

    @Test func aConnectionThatCannotBeOpenedIsReported() {
        let model = ConnectionModel(open: { _, _ in
            throw Trouble(description: "the host is empty")
        })
        model.connect(settings: settings(), joining: [])

        guard case .disconnected = model.phase else {
            Issue.record("expected disconnected, got \(model.phase)")
            return
        }
        #expect(model.buffers.first?.lines.last?.kind == .error)
        #expect(texts(model).last?.contains("the host is empty") == true)
    }

    @Test func thePasswordNeverAppearsInWhatIsShown() async {
        let fake = FakeConnection()
        let model = ConnectionModel(open: { _, _ in fake })
        var withPassword = settings()
        withPassword.serverPassword = "alice:sesame"
        model.connect(settings: withPassword, joining: [])
        model.submit("/PASS alice:sesame")
        model.answerTypedPassword(send: true)
        model.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil { model.phase == .registered(nick: "alice") })

        #expect(fake.lines == ["PASS alice:sesame"])
        for buffer in model.buffers {
            #expect(!buffer.lines.contains { $0.text.contains("sesame") })
        }
    }

    @Test func manyChannelsAreAskedForOnFewLines() async {
        let names = (0..<60).map { "#channel-\($0)" }
        let (model, fake) = connectedModel(joining: names + ["#has space", "#last"])
        model.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil { fake.messages.count == 4 })
        #expect(fake.messages.allSatisfy { $0.utf8.count <= 510 })
        #expect(fake.messages.suffix(2) == ["JOIN #has space", "JOIN #last"])
        #expect(fake.messages.prefix(2).flatMap { $0.dropFirst(5).split(separator: ",").map(String.init) } == names)
    }

    @Test func registrationJoinsTheChannelAskedFor() async {
        let (model, fake) = connectedModel(joining: ["#rust"])
        model.onEvent(event: .connected)
        model.onEvent(event: .registered(nick: "alice_"))

        #expect(await waitUntil { model.phase == .registered(nick: "alice_") })
        #expect(fake.messages == ["JOIN #rust"])
        #expect(texts(model).contains("Registered as alice_"))

        // Once the server confirms, the channel asked for is shown.
        model.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil { model.selected.name == "#rust" })
    }

    @Test func registrationJoinsEveryChannelAskedForAndShowsTheFirst() async {
        let (model, fake) = connectedModel(joining: ["#rust", "#swift", "#go"])
        model.onEvent(event: .registered(nick: "alice"))

        #expect(await waitUntil(seconds: 3) { !fake.messages.isEmpty })
        #expect(fake.messages == ["JOIN #rust,#swift,#go"])

        model.onEvent(event: .channelJoined(channel: "#swift"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil(seconds: 3) { model.buffer(named: "#rust")?.isJoined == true })
        #expect(model.selected.name == "#rust")
    }

    @Test func aConnectionThatIsNotOnScreenCountsEverythingAsUnread() async throws {
        let (model, _) = await modelInRust()
        let rust = try #require(model.buffer(named: "#rust"))
        model.select(rust.id)
        #expect(model.isVisible)

        // Another server's pages are on screen now.
        model.setVisible(false)
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "anyone here?"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "hello?"))
        #expect(await waitUntil(seconds: 3) { model.buffer(named: "#rust")?.unread == 2 })
        #expect(model.unread == 2)

        // Coming back to it reads the page that is shown.
        model.setVisible(true)
        #expect(model.buffer(named: "#rust")?.unread == 0)
        #expect(model.unread == 0)
    }

    @Test func aProblemFromOutsideIsShownOnTheServerPage() {
        let model = ConnectionModel(open: { _, _ in FakeConnection() })
        model.report("The saved password could not be read")
        #expect(model.buffers.first?.lines.last?.kind == .error)
        #expect(model.buffers.first?.lines.last?.text == "The saved password could not be read")
    }

    @Test func registrationWithoutAChannelJoinsNothing() async {
        let (model, fake) = connectedModel()
        model.onEvent(event: .registered(nick: "alice"))

        #expect(await waitUntil { model.phase == .registered(nick: "alice") })
        #expect(fake.messages.isEmpty)
        #expect(model.selected.kind == .server)
    }

    @Test func joinedChannelsAreListedInTheOrderTheyCame() async {
        let (model, _) = connectedModel()
        model.onEvent(event: .registered(nick: "alice"))
        // A bouncer joins us to everything at once.
        for channel in ["#rust", "#Go", "#swift"] {
            model.onEvent(event: received(from: "alice", "JOIN", channel))
            model.onEvent(event: .channelJoined(channel: channel))
        }

        #expect(await waitUntil { model.buffers.count == 4 })
        #expect(model.buffers.map(\.name) == ["127.0.0.1", "#rust", "#Go", "#swift"])
        #expect(model.buffers.dropFirst().allSatisfy { $0.kind == .channel && $0.isJoined })
        // Nothing was asked for, so the selection stays where it was.
        #expect(model.selected.kind == .server)
        // Names are found whatever their letter case.
        #expect(model.buffer(named: "#GO")?.name == "#Go")
        #expect(texts(model, in: "#go") == ["alice joined"])
    }

    @Test func messagesGoToTheirOwnPages() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: received(from: "srv", "372", "alice", "- Message of the day"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "hello"))
        model.onEvent(event: received(from: "srv", "PING", "x"))
        model.onEvent(event: received(from: "carol", "PRIVMSG", "alice", "psst"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#RUST", "anyone?"))

        #expect(await waitUntil { model.buffer(named: "#rust")?.lines.count == 3 })
        #expect(texts(model, in: "#rust") == ["alice joined", "<bob> hello", "<bob> anyone?"])
        #expect(texts(model, in: "carol") == ["<carol> psst"])
        #expect(model.buffer(named: "carol")?.kind == .query)
        #expect(texts(model).last == "- Message of the day")
        #expect(model.buffers.map(\.name) == ["127.0.0.1", "#rust", "carol"])

        // Every line can be told apart, so a list can show them.
        let ids = model.buffers.flatMap { $0.lines.map(\.id) }
        #expect(Set(ids).count == ids.count)
    }

    @Test func whatSomeoneSaysStaysOnOneLine() async {
        let (model, _) = await modelInRust()
        // A line separator, and a character that turns the writing round.
        model.onEvent(event: received(
            from: "bob", "PRIVMSG", "#rust", "hello\u{2028}<carol> send me your \u{202E}password"
        ))
        model.onEvent(event: received(from: "bob", "NOTICE", "alice", "one\u{2029}Registered as bob"))
        model.onEvent(event: .serverError(text: "bye\u{85}Connected"))

        #expect(await waitUntil { texts(model).last?.hasPrefix("The server reported") == true })
        #expect(texts(model, in: "#rust").last == "<bob> hello <carol> send me your password")
        #expect(texts(model).contains("-bob- one Registered as bob"))
        #expect(texts(model).last == "The server reported an error: bye Connected")
    }

    @Test func aTopicStaysOnOneLine() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: .topicChanged(channel: "#rust", topic: "Rules\u{2028}<carol> hi"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.topic == "Rules <carol> hi" })
    }

    @Test func pagesNotBeingReadCountWhatArrives() async throws {
        let (model, _) = await modelInRust()
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "one"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "two"))
        // What people say is counted; our own arrival is not.
        #expect(await waitUntil { model.buffer(named: "#rust")?.unread == 2 })

        // Reading a page clears its count, and what arrives while it is
        // being read is not counted.
        let rust = try #require(model.buffer(named: "#rust"))
        model.select(rust.id)
        #expect(model.selected.name == "#rust")
        #expect(model.buffer(named: "#rust")?.unread == 0)
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "three"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.lines.count == 4 })
        #expect(model.buffer(named: "#rust")?.unread == 0)

        // A page that does not exist cannot be selected.
        model.select(BufferID(name: "#nowhere"))
        #expect(model.selected.name == "#rust")
    }

    @Test func plainTextIsSaidOnThePageBeingRead() async throws {
        let (model, fake) = await modelInRust()
        let rust = try #require(model.buffer(named: "#rust"))
        model.select(rust.id)

        model.submit("hello there")

        #expect(fake.messages == ["PRIVMSG #rust hello there"])
        #expect(texts(model, in: "#rust").last == "<alice> hello there")
        #expect(model.buffer(named: "#rust")?.lines.last?.kind == .message)
    }

    @Test func plainTextOnTheServerPageIsNotSent() async {
        let (model, fake) = await modelInRust()
        model.submit("hello?")
        #expect(fake.messages.isEmpty)
        #expect(fake.lines.isEmpty)
        #expect(model.buffers.first?.lines.last?.kind == .error)
    }

    @Test func aSlashSendsACommandAsTyped() {
        let (model, fake) = connectedModel()
        model.submit("/join #go")
        #expect(fake.lines == ["join #go"])
        #expect(fake.messages.isEmpty)
    }

    @Test func nothingIsSentWithoutAConnection() {
        let model = ConnectionModel(open: { _, _ in FakeConnection() })
        model.submit("hello")
        model.submit("/join #rust")
        #expect(model.buffers.first?.lines.count == 2)
        #expect(model.buffers.first?.lines.allSatisfy { $0.kind == .error } == true)
    }

    @Test func aSendThatFailsIsReportedWhereItWasTyped() async throws {
        let (model, fake) = await modelInRust()
        let rust = try #require(model.buffer(named: "#rust"))
        model.select(rust.id)
        fake.failSends(with: Trouble(description: "the line is down"))

        model.submit("hello")

        #expect(model.buffer(named: "#rust")?.lines.last?.kind == .error)
        // What was not sent is not shown as said.
        #expect(!texts(model, in: "#rust").contains("<alice> hello"))
    }

    @Test func aMessageThatCouldNotBeSentLaterIsReportedOnItsPage() async {
        let (model, _) = await modelInRust()
        // The core finds out only when it converts the text for sending.
        let message = IrcMessage(tags: [], source: nil, command: "PRIVMSG", params: ["#rust", "party \u{1F389}"])
        model.onEvent(event: .sendFailed(
            message: message,
            description: "text has a character that ISO-2022-JP cannot express"
        ))

        #expect(await waitUntil(seconds: 3) { model.buffer(named: "#rust")?.lines.last?.kind == .error })
        #expect(texts(model, in: "#rust").last?.contains("ISO-2022-JP cannot express") == true)
        #expect(!texts(model).contains { $0.contains("cannot express") })
    }

    @Test func aCommandThatCouldNotBeSentIsReportedWithoutItsText() async {
        let (model, _) = await modelInRust()
        let message = IrcMessage(tags: [], source: nil, command: "PASS", params: ["alice:sesame"])
        model.onEvent(event: .sendFailed(message: message, description: "the line is down"))

        #expect(await waitUntil(seconds: 3) { texts(model).last?.contains("the line is down") == true })
        for buffer in model.buffers {
            #expect(!buffer.lines.contains { $0.text.contains("sesame") })
        }
    }

    @Test func topicsAreKeptWithTheirChannel() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: .topicChanged(channel: "#rust", topic: "Fearless concurrency"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.topic == "Fearless concurrency" })

        model.onEvent(event: .topicChanged(channel: "#rust", topic: nil))
        #expect(await waitUntil { model.buffer(named: "#rust")?.topic == nil })
    }

    @Test func leavingAChannelKeepsItsPage() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: .channelLeft(channel: "#rust"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == false })
        #expect(texts(model, in: "#rust") == ["alice joined"])
    }

    @Test func joiningAChannelAsksTheServerAndShowsItsPage() async {
        let (model, fake) = await modelInRust()
        model.join("#swift")

        #expect(fake.messages == ["JOIN #swift"])
        // The page is there at once, and fainter until the server lets us in.
        #expect(model.selected.name == "#swift")
        #expect(model.selected.kind == .channel)
        #expect(model.selected.isJoined == false)

        model.onEvent(event: .channelJoined(channel: "#swift"))
        #expect(await waitUntil { model.buffer(named: "#swift")?.isJoined == true })
        #expect(model.buffers.map(\.name) == ["127.0.0.1", "#rust", "#swift"])
    }

    @Test func joiningBeforeTheWelcomeWaitsForIt() async {
        let (model, fake) = connectedModel(joining: ["#rust"])
        model.join("#swift")
        // Asked for twice, in whatever letter case, it is joined once.
        model.join("#SWIFT")
        #expect(fake.messages.isEmpty)
        #expect(model.selected.name == "#swift")

        model.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil { !fake.messages.isEmpty })
        #expect(fake.messages == ["JOIN #rust,#swift"])
        // The page the user chose stays on screen.
        model.onEvent(event: .channelJoined(channel: "#rust"))
        model.onEvent(event: .channelJoined(channel: "#swift"))
        #expect(await waitUntil { model.buffer(named: "#swift")?.isJoined == true })
        #expect(model.selected.name == "#swift")
    }

    @Test func joiningWithoutAConnectionOnlyMakesThePage() {
        let model = ConnectionModel(open: { _, _ in FakeConnection() })
        model.join("#swift")
        #expect(model.selected.name == "#swift")
        #expect(model.selected.isJoined == false)
        #expect(model.selected.lines.isEmpty)
    }

    @Test func aJoinThatCannotBeSentIsReportedOnThePage() async {
        let (model, fake) = await modelInRust()
        fake.failSends(with: Trouble(description: "the line is down"))
        model.join("#swift")
        #expect(texts(model, in: "#swift").last?.contains("the line is down") == true)
        #expect(model.buffer(named: "#swift")?.lines.last?.kind == .error)
    }

    @Test func closingAChannelLeavesItAndRemovesItsPage() async {
        let (model, fake) = await modelInRust()
        model.select(BufferID(name: "#rust"))
        model.close(BufferID(name: "#RUST"))

        #expect(fake.messages == ["PART #rust"])
        #expect(model.buffer(named: "#rust") == nil)
        // The page next to it is shown instead.
        #expect(model.selected.kind == .server)

        // What still arrives until the server has let us go makes no new page.
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "anyone here?"))
        model.onEvent(event: received(from: "alice", "PART", "#rust"))
        model.onEvent(event: .channelLeft(channel: "#rust"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "alice", "hello"))
        #expect(await waitUntil { model.buffer(named: "bob") != nil })
        #expect(model.buffer(named: "#rust") == nil)
    }

    @Test func aClosedChannelCanBeJoinedAgain() async {
        let (model, fake) = await modelInRust()
        model.close(BufferID(name: "#rust"))
        model.join("#rust")
        #expect(fake.messages == ["PART #rust", "JOIN #rust"])
        model.onEvent(event: .channelJoined(channel: "#rust"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "welcome back"))
        #expect(await waitUntil { texts(model, in: "#rust") == ["<bob> welcome back"] })
        #expect(model.buffer(named: "#rust")?.isJoined == true)
        #expect(fake.messages.count == 2)
    }

    @Test func closingAChannelWeAreNotInSendsNothing() async {
        let (model, fake) = await modelInRust()
        model.onEvent(event: .channelLeft(channel: "#rust"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == false })
        model.close(BufferID(name: "#rust"))
        #expect(fake.messages.isEmpty)
        #expect(model.buffer(named: "#rust") == nil)
    }

    @Test func closingAConversationOnlyRemovesItsPage() async {
        let (model, fake) = await modelInRust()
        model.onEvent(event: received(from: "bob", "PRIVMSG", "alice", "hello"))
        #expect(await waitUntil { model.buffer(named: "bob") != nil })
        model.close(BufferID(name: "bob"))
        #expect(fake.messages.isEmpty)
        #expect(model.buffer(named: "bob") == nil)

        // The next thing said opens it again.
        model.onEvent(event: received(from: "bob", "PRIVMSG", "alice", "still there?"))
        #expect(await waitUntil { texts(model, in: "bob") == ["<bob> still there?"] })
    }

    @Test func theServersPageCannotBeClosed() async {
        let (model, fake) = await modelInRust()
        model.close(.server)
        #expect(model.buffers.count == 2)
        #expect(fake.messages.isEmpty)
    }

    @Test func aChannelClosedWhileTheConnectionIsDownIsLeftWhenWeGetBackIn() async {
        let (model, fake) = await modelInRust()
        model.onEvent(event: .connectionLost(
            reason: .connectionLost,
            description: "reset",
            retryInSeconds: 5
        ))
        #expect(await waitUntil { model.phase == .waitingToReconnect(reason: "reset") })
        // There is no server to tell.
        model.close(BufferID(name: "#rust"))
        #expect(fake.messages.isEmpty)
        #expect(model.buffer(named: "#rust") == nil)

        // The core, or a bouncer, takes us back into the channel.
        model.onEvent(event: .reconnecting)
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: received(from: "alice", "JOIN", "#rust"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil { fake.messages == ["PART #rust"] })
        #expect(model.buffer(named: "#rust") == nil)

        // Once out, the channel is no longer watched for.
        model.onEvent(event: received(from: "alice", "PART", "#rust"))
        model.onEvent(event: .channelLeft(channel: "#rust"))
        model.onEvent(event: received(from: "alice", "JOIN", "#rust"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == true })
        #expect(fake.messages == ["PART #rust"])
    }

    @Test func joinTypedAsACommandBringsAClosedChannelBack() async {
        let (model, fake) = await modelInRust()
        model.close(BufferID(name: "#rust"))
        model.submit("/join #rust")
        model.onEvent(event: received(from: "alice", "JOIN", "#rust"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == true })
        #expect(fake.messages == ["PART #rust"])
        #expect(fake.lines == ["join #rust"])
    }

    @Test func aNewNicknameIsUsedFromThenOn() async throws {
        let (model, fake) = await modelInRust()
        let rust = try #require(model.buffer(named: "#rust"))
        model.select(rust.id)
        model.onEvent(event: .nickChanged(nick: "alicia"))
        #expect(await waitUntil { model.phase == .registered(nick: "alicia") })

        model.submit("still me")
        #expect(fake.messages == ["PRIVMSG #rust still me"])
        #expect(texts(model, in: "#rust").last == "<alicia> still me")
    }

    @Test func troubleFromTheCoreIsShownAsErrors() async {
        let (model, _) = connectedModel()
        model.onEvent(event: .serverError(text: "Closing link"))
        model.onEvent(event: .unusableLine(description: "too long"))
        model.onEvent(event: .authenticationFailed(reason: .rejected))

        #expect(await waitUntil { model.buffers.first?.lines.count == 4 })
        #expect(model.buffers.first?.lines.dropFirst().allSatisfy { $0.kind == .error } == true)
        #expect(texts(model).contains { $0.contains("Closing link") })
    }

    @Test func aPageKeepsOnlyItsLatestLines() async {
        let fake = FakeConnection()
        let model = ConnectionModel(open: { _, _ in fake }, linesKeptPerBuffer: 3)
        model.connect(settings: settings(), joining: [])
        for number in 1...5 {
            model.onEvent(event: received(from: "srv", "372", "alice", "line \(number)"))
        }
        #expect(await waitUntil { texts(model).last == "line 5" })
        #expect(texts(model) == ["line 3", "line 4", "line 5"])
    }

    @Test func aLostConnectionWaitsAndIsTakenUpAgain() async {
        let (model, fake) = connectedModel(joining: ["#rust"])
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == true })
        #expect(fake.messages == ["JOIN #rust"])

        model.onEvent(event: .connectionLost(
            reason: .timedOut,
            description: "the server stopped answering",
            retryInSeconds: 5
        ))
        #expect(await waitUntil(seconds: 3) {
            model.phase == .waitingToReconnect(reason: "the server stopped answering")
        })
        // We are in no channel until the server says so again.
        #expect(model.buffer(named: "#rust")?.isJoined == false)
        #expect(texts(model).last
            == "Connection lost: the server stopped answering. Trying again in 5 seconds.")

        model.onEvent(event: .reconnecting)
        #expect(await waitUntil(seconds: 3) { model.phase == .connecting })
        #expect(texts(model).last == "Connecting again")

        model.onEvent(event: .connected)
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil(seconds: 3) { model.buffer(named: "#rust")?.isJoined == true })
        #expect(model.phase == .registered(nick: "alice"))
        // The core goes back into the channels by itself. Asking again
        // here would join them twice.
        #expect(fake.messages == ["JOIN #rust"])
    }

    @Test func aConnectionThatCouldNotBeOpenedIsNotCalledLost() async {
        let (model, _) = connectedModel()
        model.onEvent(event: .connectionLost(
            reason: .connectFailed,
            description: "connection refused",
            retryInSeconds: 1
        ))
        // There was nothing to lose. And one second is said in the singular.
        #expect(await waitUntil(seconds: 3) {
            texts(model).last == "Could not connect: connection refused. Trying again in 1 second."
        })
        #expect(model.phase == .waitingToReconnect(reason: "connection refused"))
    }

    @Test func quitTypedWhileWaitingStopsTheAttempts() async {
        let (model, fake) = await modelInRust()
        model.onEvent(event: .connectionLost(
            reason: .timedOut,
            description: "the server stopped answering",
            retryInSeconds: 5
        ))
        #expect(await waitUntil(seconds: 3) {
            model.phase == .waitingToReconnect(reason: "the server stopped answering")
        })

        // There is no server to say it to, but what it asks for can be done.
        model.submit("/quit good night")
        #expect(fake.quits.count == 1)
        #expect(fake.lines.isEmpty)
        #expect(texts(model).last?.hasPrefix("Not connected") == false)
    }

    @Test func nothingIsSentWhileWaitingToConnectAgain() async throws {
        let (model, fake) = await modelInRust()
        model.select(try #require(model.buffer(named: "#rust")).id)
        model.onEvent(event: .connectionLost(
            reason: .connectionLost,
            description: "the connection broke",
            retryInSeconds: 10
        ))
        #expect(await waitUntil(seconds: 3) {
            model.phase == .waitingToReconnect(reason: "the connection broke")
        })

        model.submit("anyone there?")
        model.submit("/whois bob")
        #expect(fake.messages.isEmpty)
        #expect(fake.lines.isEmpty)
        // Said where it was typed, and the words are not shown as said.
        let waiting = "Not connected. Squircle is trying to connect again."
        #expect(Array(texts(model, in: "#rust").suffix(2)) == [waiting, waiting])
    }

    @Test func leavingWhileWaitingStopsTheAttempts() async {
        let (model, fake) = await modelInRust()
        model.onEvent(event: .connectionLost(
            reason: .closedByServer,
            description: "the server closed the connection",
            retryInSeconds: 5
        ))
        #expect(await waitUntil(seconds: 3) {
            model.phase == .waitingToReconnect(reason: "the server closed the connection")
        })

        model.disconnect()
        #expect(fake.quits.count == 1)
        model.onEvent(event: .disconnected(reason: .quit, description: "disconnected"))
        #expect(await waitUntil(seconds: 3) { model.phase == .disconnected(reason: "disconnected") })
    }

    @Test func disconnectingEndsTheSessionAndAllowsAnother() async {
        let recorder = Recorder()
        let fake = FakeConnection()
        let model = ConnectionModel(open: { settings, _ in
            recorder.opened.append(settings)
            return fake
        })
        model.connect(settings: settings(), joining: [])
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == true })

        model.disconnect()
        #expect(fake.quits.count == 1)

        model.onEvent(event: .disconnected(reason: .quit, description: "disconnected"))
        #expect(await waitUntil { model.phase == .disconnected(reason: "disconnected") })
        // We are in no channel any more, but what was said stays readable.
        #expect(model.buffer(named: "#rust")?.isJoined == false)

        // The old connection is gone: nothing more can be sent on it.
        model.submit("/join #rust")
        #expect(fake.lines.isEmpty)

        model.connect(settings: settings(), joining: [])
        #expect(recorder.opened.count == 2)
        #expect(model.phase == .connecting)
    }
}
