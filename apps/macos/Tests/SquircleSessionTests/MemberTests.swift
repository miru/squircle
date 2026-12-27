import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// A model that the server has welcomed as `alice` and that is in `#rust`
/// with `@bob` and `+carol`.
@MainActor
private func modelInRustWithOthers() async -> ConnectionModel {
    let model = ConnectionModel(open: { _, _ in FakeConnection() })
    model.connect(settings: settings(), joining: [])
    model.onEvent(event: .registered(nick: "alice"))
    model.onEvent(event: .channelJoined(channel: "#rust"))
    model.onEvent(event: .membersChanged(channel: "#rust", members: [
        ChannelMember(nick: "bob", prefixes: "@"),
        ChannelMember(nick: "carol", prefixes: "+"),
        ChannelMember(nick: "alice", prefixes: ""),
    ]))
    _ = await waitUntil { model.buffer(named: "#rust")?.members.count == 3 }
    return model
}

@Suite @MainActor struct MemberTests {
    @Test func aMemberShowsItsHighestRank() {
        #expect(Member(nick: "bob", prefixes: "@+").rank == "@")
        #expect(Member(nick: "carol", prefixes: "+").rank == "+")
        #expect(Member(nick: "alice").rank == "")
    }

    @Test func operatorsAndThoseAboveThemAreOperators() {
        #expect(Member(nick: "bob", prefixes: "@").isOperator)
        #expect(Member(nick: "bob", prefixes: "@+").isOperator)
        // The founder and the administrators of servers that have them.
        #expect(Member(nick: "carol", prefixes: "~").isOperator)
        #expect(Member(nick: "eve", prefixes: "&@").isOperator)
        // Not those who may only speak, nor half operators, nor the rest.
        #expect(!Member(nick: "dave", prefixes: "%").isOperator)
        #expect(!Member(nick: "yuki", prefixes: "+").isOperator)
        #expect(!Member(nick: "alice").isOperator)
    }

    @Test func aMemberIsKnownByItsNicknameWhateverTheCase() {
        let member = Member(nick: "Alice")
        #expect(member.isKnown(as: "alice"))
        #expect(member.isKnown(as: "ALICE"))
        #expect(!member.isKnown(as: "alice_"))
    }

    @Test func aChannelHasNoMembersUntilTheServerListsThem() async {
        let model = ConnectionModel(open: { _, _ in FakeConnection() })
        model.connect(settings: settings(), joining: [])
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == true })
        #expect(model.buffer(named: "#rust")?.members == [])
    }

    @Test func membersAreKeptWithTheirChannelInTheOrderGiven() async {
        let model = await modelInRustWithOthers()
        #expect(model.buffer(named: "#rust")?.members == [
            Member(nick: "bob", prefixes: "@"),
            Member(nick: "carol", prefixes: "+"),
            Member(nick: "alice"),
        ])
        // The other pages have none.
        #expect(model.buffers.first?.members == [])
    }

    @Test func aNewListReplacesTheOldOne() async {
        let model = await modelInRustWithOthers()
        model.onEvent(event: .membersChanged(channel: "#RUST", members: [
            ChannelMember(nick: "carol", prefixes: "@"),
            ChannelMember(nick: "alice", prefixes: ""),
        ]))
        #expect(await waitUntil { model.buffer(named: "#rust")?.members.count == 2 })
        #expect(model.buffer(named: "#rust")?.members == [
            Member(nick: "carol", prefixes: "@"),
            Member(nick: "alice"),
        ])
    }

    @Test func leavingAChannelEmptiesItsList() async {
        let model = await modelInRustWithOthers()
        model.onEvent(event: .channelLeft(channel: "#rust"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == false })
        #expect(model.buffer(named: "#rust")?.members == [])
    }

    @Test func aLostConnectionEmptiesEveryList() async {
        let model = await modelInRustWithOthers()
        model.onEvent(event: .connectionLost(
            reason: .timedOut, description: "timed out", retryInSeconds: 5
        ))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == false })
        #expect(model.buffer(named: "#rust")?.members == [])
    }

    @Test func theEndOfTheConnectionEmptiesEveryList() async {
        let model = await modelInRustWithOthers()
        model.onEvent(event: .disconnected(reason: .quit, description: "quit"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.isJoined == false })
        #expect(model.buffer(named: "#rust")?.members == [])
    }

    @Test func aListForAChannelWithoutAPageMakesNoPage() async {
        let model = await modelInRustWithOthers()
        model.close(BufferID(name: "#rust"))
        model.onEvent(event: .membersChanged(channel: "#rust", members: [
            ChannelMember(nick: "alice", prefixes: ""),
        ]))
        // Something that is applied after it, to know it has been.
        model.onEvent(event: .topicChanged(channel: "#swift", topic: "next"))
        #expect(await waitUntil { model.buffer(named: "#swift")?.topic == "next" })
        #expect(model.buffer(named: "#rust") == nil)
    }
}
