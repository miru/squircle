import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// Passwords the user types, on a connection anybody on the way can read.
@Suite struct TypedPasswordRecognitionTests {
    private func holds(_ typed: String, on page: String = "#rust") -> Bool {
        InputParser.parse(typed, target: page).map(TypedPassword.isIn) ?? false
    }

    @Test(arguments: [
        "/msg NickServ identify hunter2",
        "/msg nickserv IDENTIFY alice hunter2",
        "/msg NickServ@services.example.net identify hunter2",
        "/msg nickserv id hunter2",
        "/msg nickserv register hunter2 alice@example.net",
        "/msg nickserv ghost alice hunter2",
        "/msg nickserv recover alice hunter2",
        "/msg nickserv set password hunter2",
        "/msg chanserv identify #rust hunter2",
        "/msg AuthServ auth alice hunter2",
        "/msg Q@CServe.example.net AUTH alice hunter2",
        "/msg X@channels.example.net login alice hunter2",
        "/query NickServ identify hunter2",
        "/notice nickserv identify hunter2",
        "/nickserv identify hunter2",
        "/ns identify hunter2",
        "/cs identify #rust hunter2",
        "/identify hunter2",
        "/raw PRIVMSG NickServ :identify hunter2",
        "/quote NS IDENTIFY hunter2",
        "/raw SQUERY NickServ :identify hunter2",
        "/raw PASS hunter2",
        "/ns :identify hunter2",
        "/raw NS :IDENTIFY hunter2",
        "/raw @a=b :alice PASS hunter2",
        "/msg nickserv drop alice hunter2",
        "/msg nickserv link alice hunter2",
        "/msg bob,NickServ identify hunter2",
        "/pass hunter2",
        "/oper alice hunter2",
        "/raw AUTHENTICATE YWxpY2U=",
    ])
    func isRecognised(_ typed: String) {
        #expect(holds(typed))
    }

    @Test func isRecognisedOnTheConversationWithTheService() {
        #expect(holds("identify hunter2", on: "NickServ"))
        #expect(!holds("identify hunter2", on: "bob"))
    }

    @Test(arguments: [
        "hello", "identify yourself", "/msg bob identify hunter2", "/msg nickserv help identify",
        "/msg nickserv help", "/msg nickserv identify", "/msg nickserv ghost alice",
        "/msg chanserv register #rust", "/msg chanserv op #rust alice", "/join #rust key",
        "/whois nickserv", "/topic identify hunter2", "/me identify hunter2", "/away auth me",
        "/msg q hello there",
    ])
    func isNotSeenWhereThereIsNone(_ typed: String) {
        #expect(!holds(typed))
    }

    @Test func passwordLinesAreExcludedFromInputHistory() {
        for secret in [
            "/msg NickServ identify hunter2",
            "/msg bob private words",
            "/PASS hunter2",
            "/oper alice hunter2",
            "/raw AUTHENTICATE YWxpY2U=",
            "/ns identify hunter2",
        ] {
            #expect(TypedPassword.shouldExcludeFromHistory(secret, target: "#rust"), "\(secret)")
        }
        #expect(TypedPassword.shouldExcludeFromHistory("identify hunter2", target: "NickServ"))
        for ordinary in ["hello", "/join #rust", "/topic #rust new topic", "/me waves"] {
            #expect(!TypedPassword.shouldExcludeFromHistory(ordinary, target: "#rust"), "\(ordinary)")
        }
    }
}

@Suite @MainActor struct TypedPasswordQuestionTests {
    private let fake = FakeConnection()

    private func model(tls: Bool = false) async -> ConnectionModel {
        let fake = fake
        let model = ConnectionModel(open: { _, _ in fake })
        var chosen = settings()
        chosen.useTls = tls
        model.connect(settings: chosen)
        model.onEvent(event: .registered(nick: "alice"))
        _ = await waitUntil { model.ownNick == "alice" }
        return model
    }

    @Test func nothingIsSentUntilTheUserAgrees() async {
        let model = await model()
        #expect(model.submit("/msg NickServ identify hunter2"))
        #expect(model.asksAboutTypedPassword)
        #expect(fake.messages.isEmpty)
        model.answerTypedPassword(send: true)
        #expect(!model.asksAboutTypedPassword)
        #expect(fake.messages == ["PRIVMSG NickServ identify hunter2"])
        // Each time anew.
        model.submit("/raw PASS hunter2")
        #expect(model.asksAboutTypedPassword)
        #expect(fake.lines.isEmpty)
    }

    @Test func aNoSendsNothingAndSaysSoWithoutThePassword() async {
        let model = await model()
        model.submit("/msg NickServ identify hunter2")
        model.answerTypedPassword(send: false)
        #expect(!model.asksAboutTypedPassword)
        #expect(fake.messages.isEmpty && fake.lines.isEmpty)
        #expect(model.selected.lines.last?.text.contains("Not sent") == true)
        #expect(!model.buffers.flatMap(\.lines).contains { $0.text.contains("hunter2") })
        // Nothing is left to agree to.
        model.answerTypedPassword(send: true)
        #expect(fake.messages.isEmpty)
    }

    @Test func thereIsNoQuestionWithEncryption() async {
        let model = await model(tls: true)
        model.submit("/msg NickServ identify hunter2")
        #expect(!model.asksAboutTypedPassword)
        #expect(fake.messages == ["PRIVMSG NickServ identify hunter2"])
    }

    @Test func otherWordsAreNotHeld() async {
        let model = await model()
        model.submit("/msg NickServ help")
        #expect(fake.messages == ["PRIVMSG NickServ help"])
    }

    /// An answer that comes after the connection is gone.
    @Test func aQuestionEndsWithItsConnection() async {
        let model = await model()
        model.submit("/msg NickServ identify hunter2")
        model.onEvent(event: .disconnected(reason: .closedByServer, description: "gone"))
        #expect(await waitUntil { !model.asksAboutTypedPassword })
        model.answerTypedPassword(send: true)
        #expect(fake.messages.isEmpty)
    }

    @Test func aFormIsHeldAsWell() async {
        let model = await model()
        var form = CommandForm(.message, page: "")
        form[.recipient] = "NickServ"
        form[.text] = "identify hunter2"
        #expect(form.outgoing.map { model.perform($0) } == true)
        #expect(model.asksAboutTypedPassword)
        #expect(fake.messages.isEmpty)
    }

    @Test func severalTypedPasswordsWaitInOrder() async {
        let model = await model()
        model.submit("/msg NickServ identify first")
        model.submit("/raw PASS second")
        #expect(model.asksAboutTypedPassword)
        #expect(fake.messages.isEmpty && fake.lines.isEmpty)

        model.answerTypedPassword(send: false)
        #expect(model.asksAboutTypedPassword)
        #expect(fake.messages.isEmpty && fake.lines.isEmpty)

        model.answerTypedPassword(send: true)
        #expect(!model.asksAboutTypedPassword)
        #expect(fake.lines == ["PASS second"])
    }
}
