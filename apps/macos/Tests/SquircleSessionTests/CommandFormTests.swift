import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// The commands filled in as forms, for those who do not type them.
@Suite struct CommandFormTests {
    private func made(
        _ kind: CommandKind, on page: String = "#rust", _ values: [CommandForm.Field: String] = [:]
    ) -> Outgoing? {
        var form = CommandForm(kind, page: page)
        for (field, value) in values { form[field] = value }
        return form.outgoing
    }

    /// Every command the README lists, and the ones it names as sent as
    /// typed, can be given without typing it.
    @Test func everyCommandHasAForm() {
        let commands: Set = [
            "me", "msg", "query", "topic", "part", "kick", "invite", "notice", "away", "quit",
            "quote", "raw", "join", "nick", "mode", "whois",
        ]
        #expect(Set(CommandKind.allCases.flatMap(\.slashCommands)) == commands)
    }

    @Test func eachFormMakesItsCommand() {
        #expect(made(.action, [.text: "waves"]) == .action(target: "#rust", text: "waves"))
        #expect(
            made(.message, [.recipient: "bob", .text: "hi there"])
                == .quietMessage(target: "bob", text: "hi there")
        )
        #expect(made(.query, [.person: "bob"]) == .query(name: "bob", text: nil))
        #expect(made(.query, [.person: "bob", .firstWords: "hi"]) == .query(name: "bob", text: "hi"))
        #expect(made(.notice, [.recipient: "bob", .text: "a b"]) == .raw("NOTICE bob :a b"))
        #expect(made(.topic, [.topic: "all welcome"]) == .raw("TOPIC #rust :all welcome"))
        #expect(made(.invite, [.person: "bob"]) == .raw("INVITE bob #rust"))
        #expect(made(.kick, [.person: "bob"]) == .raw("KICK #rust bob"))
        #expect(made(.kick, [.person: "bob", .reason: "too loud"]) == .raw("KICK #rust bob :too loud"))
        #expect(made(.mode, [.modes: "+o bob"]) == .raw("MODE #rust +o bob"))
        #expect(made(.mode) == .raw("MODE #rust"))
        #expect(made(.part) == .raw("PART #rust"))
        #expect(made(.part, [.reason: "see you"]) == .raw("PART #rust :see you"))
        #expect(made(.join, on: "", [.channel: "go"]) == .raw("JOIN #go"))
        #expect(made(.join, on: "", [.channel: "#go", .key: "k"]) == .raw("JOIN #go k"))
        #expect(made(.nick, [.newNick: "alicia"]) == .raw("NICK alicia"))
        #expect(made(.away, [.awayReason: "at lunch"]) == .raw("AWAY :at lunch"))
        #expect(made(.back) == .raw("AWAY"))
        #expect(made(.whois, [.person: "bob"]) == .raw("WHOIS bob"))
        #expect(made(.quit) == .raw("QUIT"))
        #expect(made(.quit, [.reason: "good night"]) == .raw("QUIT :good night"))
        #expect(made(.raw, [.line: "LUSERS"]) == .raw("LUSERS"))
        #expect(made(.raw, [.line: "/LUSERS"]) == .raw("LUSERS"))
    }

    /// RFC 2812, 3.2.4: an empty topic removes it.
    @Test func anEmptyTopicRemovesIt() {
        #expect(made(.topic, [.topic: ""]) == .raw("TOPIC #rust :"))
    }

    @Test func aFormStartsWithThePageItWasOpenedOn() {
        #expect(CommandForm(.kick, page: "#rust")[.channel] == "#rust")
        #expect(CommandForm(.whois, page: "bob")[.person] == "bob")
        #expect(CommandForm(.message, page: "bob")[.recipient] == "bob")
        #expect(CommandForm(.kick, page: "bob")[.channel] == "")
        #expect(CommandForm(.invite, page: "#rust", person: "bob")[.person] == "bob")
    }

    @Test func aFormThatIsNotFilledInMakesNothing() {
        let complete: Set<CommandKind> = [.topic, .mode, .part, .back, .quit]
        for kind in CommandKind.allCases {
            #expect((made(kind) != nil) == complete.contains(kind), "\(kind)")
        }
        #expect(made(.action, on: "", [.text: "waves"]) == nil)
    }

    /// Whatever is pasted into a form, it stays one command with the
    /// parameters it is meant to have.
    @Test func nothingFilledInBecomesAnotherCommand() {
        for bad in ["a b", "a\r\nQUIT", "a\nQUIT", "a\u{0}", ":a", "a,b", ""] {
            #expect(made(.whois, on: "", [.person: bad]) == nil)
            #expect(made(.nick, [.newNick: bad]) == nil)
            #expect(made(.kick, [.person: bad]) == nil)
            #expect(made(.notice, [.recipient: bad, .text: "x"]) == nil)
            #expect(made(.message, [.recipient: bad, .text: "x"]) == nil)
            if !bad.isEmpty { #expect(made(.join, on: "", [.channel: "#a", .key: bad]) == nil) }
        }
        #expect(made(.kick, [.person: "bob", .reason: "a\r\nQUIT :b"]) == .raw("KICK #rust bob :a QUIT :b"))
        #expect(made(.raw, [.line: "PING x\r\nQUIT"]) == .raw("PING x QUIT"))
        #expect(made(.raw, [.line: ":bob PRIVMSG #a :x"]) == nil)
        #expect(made(.mode, [.modes: ":+o bob"]) == nil)
        #expect(made(.message, [.recipient: "bob", .text: "a\nb"]) == .quietMessage(target: "bob", text: "a b"))
    }

    /// The names in a channel come from the server.
    @Test func aNameThatIsNoSingleWordGetsNoRank() {
        for bad in ["a b", ":a", "a,b", ""] {
            #expect(RankChange.giveOperator.outgoing(channel: "#rust", nick: bad) == nil)
        }
        for badChannel in ["#rust +o attacker", "#rust\u{7}", "#a,b", "bob", ""] {
            #expect(RankChange.giveOperator.outgoing(channel: badChannel, nick: "bob") == nil)
        }
    }

    /// Only what the protocol keeps out of a channel's name is refused.
    @Test func aChannelWithAnUnusualNameStillTakesRanks() {
        for channel in ["#日本語:*.jp", "#a\u{3000}b", "#a\u{A0}b", "#a\u{1B}$B$3(B"] {
            #expect(RankChange.giveOperator.outgoing(channel: channel, nick: "bob") != nil, "\(channel)")
        }
    }

    @Test func ranksAreGivenAndTaken() {
        #expect(RankChange.giveOperator.outgoing(channel: "#rust", nick: "bob") == .raw("MODE #rust +o bob"))
        #expect(RankChange.takeOperator.outgoing(channel: "#rust", nick: "bob") == .raw("MODE #rust -o bob"))
        #expect(RankChange.giveVoice.outgoing(channel: "#rust", nick: "bob") == .raw("MODE #rust +v bob"))
        #expect(RankChange.takeVoice.outgoing(channel: "#rust", nick: "bob") == .raw("MODE #rust -v bob"))
    }
}

/// Doing what a form asks, and what the server says to it.
@MainActor
@Suite struct PerformedCommandTests {
    private let fake = FakeConnection()

    private func modelInTwoChannels() async -> ConnectionModel {
        let fake = fake
        let model = ConnectionModel(open: { _, _ in fake })
        model.connect(settings: settings(), joining: [])
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        model.onEvent(event: .channelJoined(channel: "#go"))
        _ = await waitUntil { model.buffers.count == 3 }
        model.select(model.pageID(for: "#go"))
        return model
    }

    @Test func anActionIsShownOnThePageItWasMeantFor() async {
        let model = await modelInTwoChannels()
        let page = model.pageID(for: "#rust")
        #expect(model.perform(.action(target: "#rust", text: "waves"), on: page))
        #expect(fake.messages == ["PRIVMSG #rust \u{1}ACTION waves\u{1}"])
        #expect(model.buffer(named: "#rust")?.lines.last?.text == "* alice waves")
        #expect(model.buffer(named: "#go")?.lines.isEmpty == true)
    }

    @Test func aRefusalIsShownOnThePageItIsAbout() async {
        let model = await modelInTwoChannels()
        model.onEvent(event: received(
            from: "irc.example.net", "482", "alice", "#rust", "You're not channel operator"
        ))
        _ = await waitUntil { model.buffer(named: "#rust")?.lines.isEmpty == false }
        let line = model.buffer(named: "#rust")?.lines.last
        #expect(line?.kind == .error)
        #expect(line?.text.contains("You're not channel operator") == true)
        #expect(model.buffer(named: "#go")?.lines.isEmpty == true)
        #expect(model.buffers[0].lines.last?.text.contains("not channel operator") == true)
    }

    @Test func aRefusalAboutNoPageIsShownOnTheOneBeingRead() async {
        let model = await modelInTwoChannels()
        model.onEvent(event: received(
            from: "irc.example.net", "433", "alice", "bob", "Nickname is already in use"
        ))
        _ = await waitUntil { model.selected.lines.isEmpty == false }
        #expect(model.selected.lines.last?.text.contains("Nickname is already in use") == true)
    }

    @Test func noMessageOfTheDayIsNoRefusal() async {
        let model = await modelInTwoChannels()
        model.onEvent(event: received(from: "irc.example.net", "422", "alice", "MOTD File is missing"))
        _ = await waitUntil { model.buffers[0].lines.last?.text.contains("MOTD") == true }
        #expect(model.selected.lines.isEmpty)
    }
}
