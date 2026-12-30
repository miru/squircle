import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// A model that the server has welcomed as `alice`, in `#rust` with bob.
@MainActor
private func modelInRust(pagesKept: Int = 500) async -> (ConnectionModel, FakeConnection) {
    let fake = FakeConnection()
    let model = ConnectionModel(open: { _, _ in fake }, pagesKept: pagesKept)
    model.connect(settings: settings(), joining: [])
    model.onEvent(event: .registered(nick: "alice"))
    model.onEvent(event: received(from: "alice", "JOIN", "#rust"))
    model.onEvent(event: .channelJoined(channel: "#rust"))
    model.onEvent(event: .membersChanged(channel: "#rust", members: [
        ChannelMember(nick: "Bob", prefixes: "@"),
        ChannelMember(nick: "alice", prefixes: ""),
    ]))
    _ = await waitUntil { model.buffer(named: "#rust")?.members.count == 2 }
    return (model, fake)
}

@MainActor
private func texts(_ model: ConnectionModel, in name: String) -> [String] {
    model.buffer(named: name)?.lines.map(\.text) ?? []
}

@MainActor
private func serverTexts(_ model: ConnectionModel) -> [String] {
    model.buffers[0].lines.map(\.text)
}

@Suite @MainActor struct ConversationTests {
    // /me, /msg and /query

    @Test func meSendsAnActionAndShowsIt() async {
        let (model, fake) = await modelInRust()
        model.select(BufferID(name: "#rust"))
        model.submit("/me waves")
        #expect(fake.messages.last == "PRIVMSG #rust \u{1}ACTION waves\u{1}")
        #expect(texts(model, in: "#rust").last == "* alice waves")
    }

    @Test func anActionCannotEndItselfEarly() async {
        let (model, fake) = await modelInRust()
        model.select(BufferID(name: "#rust"))
        model.submit("/me waves\u{1} more")
        #expect(fake.messages.last == "PRIVMSG #rust \u{1}ACTION waves more\u{1}")
    }

    @Test func msgSendsWithoutShowingTheWords() async {
        let (model, fake) = await modelInRust()
        model.select(BufferID(name: "#rust"))
        model.submit("/msg NickServ identify sesame")
        model.answerTypedPassword(send: true)
        #expect(fake.messages.last == "PRIVMSG NickServ identify sesame")
        // It can carry a password: no page shows it, and none is made.
        #expect(model.buffer(named: "NickServ") == nil)
        let everything = model.buffers.flatMap { $0.lines.map(\.text) }
        #expect(!everything.contains { $0.contains("sesame") })
        #expect(texts(model, in: "#rust").last == "Message sent to NickServ.")
    }

    @Test func queryOpensThePageAndSaysTheWordsThere() async {
        let (model, fake) = await modelInRust()
        model.submit("/query bob")
        #expect(model.selected.name == "bob")
        #expect(model.selected.kind == .query)
        #expect(fake.messages.last != "PRIVMSG bob")

        model.select(.server)
        model.submit("/query bob hello")
        #expect(model.selected.name == "bob")
        #expect(fake.messages.last == "PRIVMSG bob hello")
        #expect(texts(model, in: "bob") == ["<alice> hello"])
    }

    @Test func aCommandUsedWronglySaysHowItIsUsed() async {
        let (model, fake) = await modelInRust()
        let sent = fake.messages.count
        model.submit("/msg bob")
        #expect(fake.messages.count == sent)
        #expect(fake.lines.isEmpty)
        #expect(serverTexts(model).last == "Usage: /msg <name> <message>")
    }

    // Others leaving the server and changing their names

    @Test func someoneQuittingIsShownInTheChannelsTheyWereIn() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: received(from: "alice", "JOIN", "#go"))
        model.onEvent(event: .channelJoined(channel: "#go"))
        model.onEvent(event: received(from: "bob", "QUIT", "gone fishing"))
        model.onEvent(event: .membersChanged(channel: "#rust", members: [
            ChannelMember(nick: "alice", prefixes: ""),
        ]))
        _ = await waitUntil { model.buffer(named: "#rust")?.members.count == 1 }
        #expect(texts(model, in: "#rust").last == "bob quit (gone fishing)")
        #expect(model.buffer(named: "#rust")?.lines.last?.kind == .event)
        // Bob was not in #go.
        #expect(!texts(model, in: "#go").contains { $0.contains("quit") })
        // It is not something said: nothing counts as unread.
        #expect(model.buffer(named: "#rust")?.unread == 0)
    }

    @Test func someoneQuittingIsShownInTheConversationWithThem() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: received(from: "carol", "PRIVMSG", "alice", "hi"))
        model.onEvent(event: received(from: "carol", "QUIT"))
        _ = await waitUntil { texts(model, in: "carol").count == 2 }
        #expect(texts(model, in: "carol") == ["<carol> hi", "carol quit"])
    }

    @Test func someoneUnknownQuittingShowsNothingAndMakesNoPage() async {
        let (model, _) = await modelInRust()
        let pages = model.buffers.count
        model.onEvent(event: received(from: "mallory", "QUIT", "bye"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "mark"))
        _ = await waitUntil { texts(model, in: "#rust").last == "<bob> mark" }
        #expect(model.buffers.count == pages)
        let everything = model.buffers.flatMap { $0.lines.map(\.text) }
        #expect(!everything.contains { $0.contains("mallory") })
    }

    @Test func someoneChangingTheirNameIsShownWhereTheyAre() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: received(from: "bob", "NICK", "robert"))
        _ = await waitUntil { texts(model, in: "#rust").last?.contains("robert") == true }
        #expect(texts(model, in: "#rust").last == "bob is now known as robert")
    }

    @Test func theConversationFollowsAPersonWhoChangesTheirName() async {
        let (model, fake) = await modelInRust()
        model.onEvent(event: received(from: "carol", "PRIVMSG", "alice", "hi"))
        _ = await waitUntil { model.buffer(named: "carol") != nil }
        model.select(BufferID(name: "carol"))
        model.onEvent(event: received(from: "carol", "NICK", "caroline"))
        model.onEvent(event: received(from: "caroline", "PRIVMSG", "alice", "still me"))
        _ = await waitUntil { texts(model, in: "caroline").count == 3 }

        // One page, under the new name, with everything that was said.
        #expect(model.buffer(named: "carol") == nil)
        #expect(texts(model, in: "caroline") == [
            "<carol> hi", "carol is now known as caroline", "<caroline> still me",
        ])
        // It is still the page being read, and what is typed goes to the
        // new name.
        #expect(model.selected.name == "caroline")
        #expect(model.selected.unread == 0)
        model.submit("hello")
        #expect(fake.messages.last == "PRIVMSG caroline hello")
    }

    @Test func aNewNameThatAlreadyHasAPageLeavesBothPages() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: received(from: "carol", "PRIVMSG", "alice", "hi"))
        model.onEvent(event: received(from: "dave", "PRIVMSG", "alice", "hello"))
        model.onEvent(event: received(from: "carol", "NICK", "dave"))
        _ = await waitUntil { texts(model, in: "carol").count == 2 }
        #expect(texts(model, in: "carol") == ["<carol> hi", "carol is now known as dave"])
        #expect(texts(model, in: "dave") == ["<dave> hello"])
    }

    @Test func aNameThatChangesOnlyItsLetterCaseKeepsItsPage() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: received(from: "carol", "PRIVMSG", "alice", "hi"))
        model.onEvent(event: received(from: "carol", "NICK", "Carol"))
        _ = await waitUntil { texts(model, in: "carol").count == 2 }
        #expect(model.buffer(named: "carol")?.name == "Carol")
        #expect(model.buffers.count == 3)
    }

    // Colours and other formatting

    @Test func formattingCodesAreNotShown() async {
        let (model, _) = await modelInRust()
        model.onEvent(event: received(
            from: "bob", "PRIVMSG", "#rust", "\u{2}bold\u{2} \u{3}4,12red\u{3} \u{1F}plain\u{F}"
        ))
        model.onEvent(event: .topicChanged(channel: "#rust", topic: "\u{3}04Welcome\u{F}!"))
        _ = await waitUntil { model.buffer(named: "#rust")?.topic != nil }
        #expect(texts(model, in: "#rust").last == "<bob> bold red plain")
        #expect(model.buffer(named: "#rust")?.topic == "Welcome!")
    }

    // A limit on the pages the network can make

    @Test func theNetworkCannotMakePagesWithoutEnd() async {
        // The server's page, #rust, and room for one more.
        let (model, _) = await modelInRust(pagesKept: 3)
        model.onEvent(event: received(from: "carol", "PRIVMSG", "alice", "one"))
        model.onEvent(event: received(from: "dave", "PRIVMSG", "alice", "two"))
        model.onEvent(event: received(from: "erin", "PRIVMSG", "#elsewhere", "three"))
        model.onEvent(event: received(from: "carol", "PRIVMSG", "alice", "four"))
        _ = await waitUntil { texts(model, in: "carol").count == 2 }
        #expect(model.buffers.count == 3)
        #expect(texts(model, in: "carol") == ["<carol> one", "<carol> four"])
        // What had no page left to go to is shown on the server's.
        let server = serverTexts(model)
        #expect(server.contains("<dave> two"))
        #expect(server.contains("[#elsewhere] <erin> three"))
    }

    @Test func whatHasNoPageLeftIsStillToldForNotifications() async {
        let (model, _) = await modelInRust(pagesKept: 2)
        var told: [IncomingMessage] = []
        model.onIncomingMessage = { told.append($0) }
        model.onEvent(event: received(from: "carol", "PRIVMSG", "alice", "are you there?"))
        _ = await waitUntil { !told.isEmpty }
        #expect(model.buffer(named: "carol") == nil)
        #expect(told.map(\.sender) == ["carol"])
        #expect(told.first?.text == "are you there?")
    }

    @Test func channelsTheServerPutsUsIntoDoNotMakePagesWithoutEnd() async {
        // The server's page and #rust: no room for more.
        let (model, fake) = await modelInRust(pagesKept: 2)
        model.onEvent(event: .channelJoined(channel: "#forced"))
        model.onEvent(event: .topicChanged(channel: "#forced", topic: "hello"))
        model.onEvent(event: .topicChanged(channel: "#other", topic: "hello"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "mark"))
        _ = await waitUntil { texts(model, in: "#rust").last == "<bob> mark" }
        #expect(model.buffers.count == 2)
        #expect(serverTexts(model).last == "Joined #forced. There are too many pages to show it on one.")

        // A channel the user asked for by typing still gets its page.
        model.submit("/join #go")
        #expect(fake.lines.last == "join #go")
        model.onEvent(event: .channelJoined(channel: "#Go"))
        _ = await waitUntil { model.buffer(named: "#go")?.isJoined == true }
        #expect(model.buffer(named: "#go")?.isJoined == true)
    }

    @Test func savedChannelsGetTheirPagesWhateverTheLimit() async {
        let fake = FakeConnection()
        let model = ConnectionModel(open: { _, _ in fake }, pagesKept: 1)
        model.connect(settings: settings(), joining: ["#rust", "#go"])
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        model.onEvent(event: .channelJoined(channel: "#go"))
        _ = await waitUntil { model.buffers.count == 3 }
        #expect(model.buffers.map(\.name) == ["127.0.0.1", "#rust", "#go"])
    }

    @Test func theUserCanStillOpenPagesBeyondTheLimit() async {
        let (model, _) = await modelInRust(pagesKept: 2)
        model.submit("/query bob")
        model.join("#go")
        #expect(model.buffer(named: "bob") != nil)
        #expect(model.buffer(named: "#go") != nil)
    }
}
