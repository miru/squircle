import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// Which names a server treats as the same (RFC 2812, 2.2, and what the
/// server itself says).
@Suite struct NameCaseTests {
    @Test func eachRuleTreatsItsOwnLettersAsTheSame() {
        #expect(NameCase.ascii.same("Bob", "bOB"))
        #expect(!NameCase.ascii.same("bob[]", "bob{}"))
        #expect(!NameCase.ascii.same("a\\^", "a|~"))

        #expect(NameCase.rfc1459.same("Bob[]\\^", "bob{}|~"))
        #expect(NameCase.rfc1459Strict.same("Bob[]\\", "bob{}|"))
        #expect(!NameCase.rfc1459Strict.same("bob^", "bob~"))
    }

    @Test func otherLettersAreLeftAlone() {
        for rule in [NameCase.ascii, .rfc1459, .rfc1459Strict] {
            #expect(!rule.same("#Ä", "#ä"))
            #expect(rule.same("#日本語", "#日本語"))
            #expect(!rule.same("bob", "bobby"))
            #expect(!rule.same("bobby", "bob"))
            #expect(rule.fold("#Rust日本") == "#rust日本")
        }
    }

    @Test func pagesAreTheSameByTheRule() {
        #expect(BufferID(name: "#a[") == BufferID(name: "#A{"))
        #expect(BufferID(name: "#a[", rule: .ascii) != BufferID(name: "#A{", rule: .ascii))
        #expect(BufferID(name: "#a[", rule: .ascii) == BufferID(name: "#A[", rule: .ascii))
    }
}

@MainActor
@Suite struct NamesOnAServerTests {
    private let fake = FakeConnection()

    private func registered(rule: NameCase? = nil) async -> ConnectionModel {
        let fake = fake
        let model = ConnectionModel(open: { _, _ in fake })
        model.connect(settings: settings(nick: "al[ce"), joining: [])
        model.onEvent(event: .registered(nick: "al[ce"))
        if let rule { model.onEvent(event: .nameCaseChanged(rule: rule)) }
        _ = await waitUntil { model.ownNick != nil && model.nameCase == (rule ?? .rfc1459) }
        return model
    }

    private func settle(_ model: ConnectionModel) async {
        model.onEvent(event: .serverError(text: "that is all"))
        _ = await waitUntil {
            model.buffers[0].lines.last?.text.contains("that is all") ?? false
        }
    }

    @Test func oneConversationForOnePersonHoweverWritten() async {
        let model = await registered()
        model.onEvent(event: received(from: "bob[]", "PRIVMSG", "al[ce", "one"))
        model.onEvent(event: received(from: "BOB{}", "PRIVMSG", "AL{CE", "two"))
        await settle(model)
        #expect(model.buffers.count == 2)
        #expect(model.buffer(named: "bob{}")?.lines.count == 2)
    }

    @Test func twoPeopleWhereTheServerSaysSo() async {
        let model = await registered(rule: .ascii)
        model.onEvent(event: received(from: "bob[]", "PRIVMSG", "al[ce", "one"))
        model.onEvent(event: received(from: "bob{}", "PRIVMSG", "al[ce", "two"))
        await settle(model)
        #expect(model.buffers.count == 3)
        #expect(model.buffer(named: "bob[]")?.lines.count == 1)
    }

    @Test func ourOwnWordsAreKnownHoweverOurNameIsWritten() async {
        let model = await registered()
        var heard: [IncomingMessage] = []
        model.onIncomingMessage = { heard.append($0) }
        // A bouncer plays back what we said to bob.
        model.onEvent(event: received(from: "AL{CE", "PRIVMSG", "bob", "hi"))
        await settle(model)
        #expect(model.buffer(named: "bob")?.lines.count == 1)
        #expect(heard.isEmpty)
    }

    @Test func someoneLeavingIsShownWhereTheyAreHoweverWritten() async {
        let model = await registered()
        model.onEvent(event: .channelJoined(channel: "#rust"))
        model.onEvent(event: .membersChanged(channel: "#rust", members: [
            ChannelMember(nick: "bob[]", prefixes: ""),
        ]))
        model.onEvent(event: received(from: "Bob{}", "QUIT", "bye"))
        await settle(model)
        #expect(model.buffer(named: "#rust")?.lines.last?.text.contains("quit") == true)
    }

    /// The rule comes after the welcome, when pages may be there already.
    @Test func pagesMadeBeforeTheRuleCameFollowIt() async {
        let model = await registered()
        model.openConversation(with: "bob[")
        model.onEvent(event: .nameCaseChanged(rule: .ascii))
        _ = await waitUntil { model.nameCase == .ascii }
        #expect(model.selected.name == "bob[")
        #expect(model.buffer(named: "bob[") != nil)
        #expect(model.buffer(named: "bob{") == nil)
        model.onEvent(event: received(from: "bob[", "PRIVMSG", "al[ce", "hi"))
        await settle(model)
        #expect(model.buffers.count == 2)
    }

    @Test func pagesThatTurnOutToBeOneAreJoined() async {
        let model = await registered(rule: .ascii)
        model.onEvent(event: received(from: "bob[", "PRIVMSG", "al[ce", "one"))
        model.onEvent(event: received(from: "bob{", "PRIVMSG", "al[ce", "two"))
        model.onEvent(event: received(from: "bob[", "PRIVMSG", "al[ce", "three"))
        await settle(model)
        model.select(model.pageID(for: "bob{"))
        model.onEvent(event: .nameCaseChanged(rule: .rfc1459))
        _ = await waitUntil { model.nameCase == .rfc1459 }
        #expect(model.buffers.count == 2)
        let page = model.buffer(named: "bob[")
        #expect(page?.lines.map { String($0.text.split(separator: " ").last ?? "") } == ["one", "two", "three"])
        #expect(model.selected.id == page?.id)
        #expect(model.selected.unread == 0)
    }

    @Test func theFirstChannelIsShownWhenTheRuleComesInBetween() async {
        let fake = fake
        let model = ConnectionModel(open: { _, _ in fake })
        model.connect(settings: settings(), joining: ["#a["])
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: .nameCaseChanged(rule: .ascii))
        model.onEvent(event: .channelJoined(channel: "#a["))
        await settle(model)
        #expect(model.selected.name == "#a[")
    }
}

/// A letter with an accent can be written as one character or as two. The
/// server takes the two for different names; Swift's strings do not.
@Suite @MainActor struct LookalikeNameTests {
    private let one = "ren\u{E9}"
    private let other = "rene\u{301}"

    @Test func peopleWhoseNamesLookTheSameAreToldApart() {
        #expect(BufferID(name: one) != BufferID(name: other))
        #expect(Set([BufferID(name: one), BufferID(name: other)]).count == 2)
        #expect(Member(nick: one).id != Member(nick: other).id)
    }

    @Test func wordsGoToThePersonChosen() async {
        let fake = FakeConnection()
        let model = ConnectionModel(open: { _, _ in fake })
        model.connect(settings: settings(), joining: [])
        model.onEvent(event: .registered(nick: "alice"))
        _ = await waitUntil { model.ownNick == "alice" }
        model.perform(.query(name: one, text: nil))
        model.perform(.query(name: other, text: nil))
        model.submit("secret")
        #expect(fake.messages.map { Array($0.utf8) } == [Array("PRIVMSG \(other) secret".utf8)])
    }
}
