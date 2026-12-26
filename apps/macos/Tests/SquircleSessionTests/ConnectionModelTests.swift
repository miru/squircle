import SquircleCore
import SquircleSession
import Testing

/// A model wired to a connection that goes nowhere.
@MainActor
private func connectedModel(joining channel: String? = nil) -> (ConnectionModel, FakeConnection) {
    let fake = FakeConnection()
    let model = ConnectionModel(open: { _, _ in fake })
    model.connect(settings: settings(), joining: channel)
    return (model, fake)
}

@MainActor
private func texts(_ model: ConnectionModel) -> [String] {
    model.lines.map(\.text)
}

@Suite @MainActor struct ConnectionModelTests {
    @Test func startsIdleAndEmpty() {
        let model = ConnectionModel(open: { _, _ in FakeConnection() })
        #expect(model.phase == .idle)
        #expect(model.lines.isEmpty)
        #expect(model.target == "")
    }

    @Test func connectingOpensTheConnectionWithTheSettings() {
        let recorder = Recorder()
        let model = ConnectionModel(open: { settings, _ in
            recorder.opened.append(settings)
            return FakeConnection()
        })
        model.connect(settings: settings(port: 6697, nick: "alice"), joining: nil)

        #expect(model.phase == .connecting)
        #expect(recorder.opened.count == 1)
        #expect(recorder.opened.first?.port == 6697)
        #expect(texts(model) == ["Connecting to 127.0.0.1:6697"])

        // A second request while one is open does nothing.
        model.connect(settings: settings(), joining: nil)
        #expect(recorder.opened.count == 1)
    }

    @Test func aConnectionThatCannotBeOpenedIsReported() {
        let model = ConnectionModel(open: { _, _ in
            throw Trouble(description: "the host is empty")
        })
        model.connect(settings: settings(), joining: nil)

        guard case .disconnected = model.phase else {
            Issue.record("expected disconnected, got \(model.phase)")
            return
        }
        #expect(model.lines.last?.kind == .error)
        #expect(model.lines.last?.text.contains("the host is empty") == true)
    }

    @Test func registrationJoinsTheChannelAndMakesItTheTarget() async {
        let (model, fake) = connectedModel(joining: "#rust")
        model.onEvent(event: .connected)
        model.onEvent(event: .registered(nick: "alice_"))

        #expect(await waitUntil { model.phase == .registered(nick: "alice_") })
        #expect(fake.messages == ["JOIN #rust"])
        #expect(model.target == "#rust")
        #expect(texts(model).contains("Registered as alice_"))
    }

    @Test func registrationWithoutAChannelJoinsNothing() async {
        let (model, fake) = connectedModel()
        model.onEvent(event: .registered(nick: "alice"))

        #expect(await waitUntil { model.phase == .registered(nick: "alice") })
        #expect(fake.messages.isEmpty)
        #expect(model.target == "")
    }

    @Test func receivedMessagesAreShownInOrder() async {
        let (model, _) = connectedModel()
        model.onEvent(event: received(from: "srv", "001", "alice", "Welcome"))
        model.onEvent(event: received(from: "srv", "PING", "x"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "hello"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "anyone?"))

        #expect(await waitUntil { model.lines.count == 4 })
        #expect(texts(model) == [
            "Connecting to 127.0.0.1:6667",
            "Welcome",
            "[#rust] <bob> hello",
            "[#rust] <bob> anyone?",
        ])
        #expect(model.lines.map(\.kind) == [.status, .message, .message, .message])
        // Every line can be told apart, so a list can show them.
        #expect(Set(model.lines.map(\.id)).count == 4)
    }

    @Test func plainTextIsSentToTheTargetAndShown() async {
        let (model, fake) = connectedModel(joining: "#rust")
        model.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil { model.target == "#rust" })

        model.submit("hello there")

        #expect(fake.messages == ["JOIN #rust", "PRIVMSG #rust hello there"])
        #expect(model.lines.last?.text == "[#rust] <alice> hello there")
        #expect(model.lines.last?.kind == .message)
    }

    @Test func aSlashSendsACommandAsTyped() {
        let (model, fake) = connectedModel()
        model.submit("/join #go")
        #expect(fake.lines == ["join #go"])
        #expect(fake.messages.isEmpty)
    }

    @Test func textWithoutATargetIsNotSent() {
        let (model, fake) = connectedModel()
        model.submit("hello?")
        #expect(fake.messages.isEmpty)
        #expect(fake.lines.isEmpty)
        #expect(model.lines.last?.kind == .error)
    }

    @Test func nothingIsSentWithoutAConnection() {
        let model = ConnectionModel(open: { _, _ in FakeConnection() })
        model.submit("hello")
        model.submit("/join #rust")
        #expect(model.lines.last?.kind == .error)
        #expect(model.lines.count == 2)
    }

    @Test func aSendThatFailsIsReported() {
        let (model, fake) = connectedModel()
        model.target = "#rust"
        fake.failSends(with: Trouble(description: "the line is down"))

        model.submit("hello")

        #expect(model.lines.last?.kind == .error)
        // What was not sent is not shown as said.
        #expect(!texts(model).contains("[#rust] <alice> hello"))
    }

    @Test func troubleFromTheCoreIsShownAsErrors() async {
        let (model, _) = connectedModel()
        model.onEvent(event: .serverError(text: "Closing link"))
        model.onEvent(event: .unusableLine(description: "too long"))
        model.onEvent(event: .authenticationFailed(reason: .rejected))

        #expect(await waitUntil { model.lines.count == 4 })
        #expect(model.lines.dropFirst().allSatisfy { $0.kind == .error })
        #expect(texts(model).contains { $0.contains("Closing link") })
    }

    @Test func disconnectingEndsTheSessionAndAllowsAnother() async {
        let recorder = Recorder()
        let fake = FakeConnection()
        let model = ConnectionModel(open: { settings, _ in
            recorder.opened.append(settings)
            return fake
        })
        model.connect(settings: settings(), joining: nil)
        model.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil { model.phase == .registered(nick: "alice") })

        model.disconnect()
        #expect(fake.quits.count == 1)

        model.onEvent(event: .disconnected(reason: .quit, description: "disconnected"))
        #expect(await waitUntil { model.phase == .disconnected(reason: "disconnected") })

        // The old connection is gone: nothing more can be sent on it.
        model.submit("/join #rust")
        #expect(fake.lines.isEmpty)

        model.connect(settings: settings(), joining: nil)
        #expect(recorder.opened.count == 2)
        #expect(model.phase == .connecting)
    }
}
