import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// A model that the server has welcomed as `alice` and that is in `#rust`
/// with `@bob` and `+carol`.
@MainActor
private func modelInRustWithOthers() async -> (ConnectionModel, FakeConnection) {
    let fake = FakeConnection()
    let model = ConnectionModel(open: { _, _ in fake })
    model.connect(settings: settings(), joining: [])
    model.onEvent(event: .registered(nick: "alice"))
    model.onEvent(event: .channelJoined(channel: "#rust"))
    model.onEvent(event: .membersChanged(channel: "#rust", members: [
        ChannelMember(nick: "bob", prefixes: "@"),
        ChannelMember(nick: "carol", prefixes: "+"),
        ChannelMember(nick: "alice", prefixes: ""),
    ]))
    _ = await waitUntil { model.buffer(named: "#rust")?.members.count == 3 }
    return (model, fake)
}

private func placed(_ index: UInt32, _ nick: String, _ prefixes: String = "") -> PlacedMember {
    PlacedMember(index: index, member: ChannelMember(nick: nick, prefixes: prefixes))
}

@MainActor
private func names(_ model: ConnectionModel) -> [String] {
    model.buffer(named: "#rust")?.members.map { $0.prefixes + $0.nick } ?? []
}

/// Waits until everything handed to the model so far has been applied.
@MainActor
private func settle(_ model: ConnectionModel) async {
    let marks = { model.buffers[0].lines.filter { $0.text == "-srv- mark" }.count }
    let before = marks()
    model.onEvent(event: received(from: "srv", "NOTICE", "alice", "mark"))
    _ = await waitUntil { marks() == before + 1 }
}

@Suite @MainActor struct MemberUpdateTests {
    @Test func aChangeIsAppliedToTheListThatIsThere() async {
        let (model, fake) = await modelInRustWithOthers()
        // Carol leaves, dave comes in as an operator, erin without a rank.
        model.onEvent(event: .membersUpdated(
            channel: "#RUST",
            removed: ["carol"],
            placed: [placed(1, "dave", "@"), placed(3, "erin")]
        ))
        await settle(model)
        #expect(names(model) == ["@bob", "@dave", "alice", "erin"])

        // A new rank: out, and back in at another place.
        model.onEvent(event: .membersUpdated(
            channel: "#rust", removed: ["erin"], placed: [placed(0, "erin", "~")]
        ))
        // A new name.
        model.onEvent(event: .membersUpdated(
            channel: "#rust", removed: ["bob"], placed: [placed(3, "robert", "@")]
        ))
        await settle(model)
        #expect(names(model) == ["~erin", "@dave", "alice", "@robert"])
        // Nothing had to be asked of the server.
        #expect(!fake.messages.contains { $0.hasPrefix("NAMES") })
    }

    @Test func namesAreTakenOutAsWrittenAndNotByLetterCase() async {
        let (model, _) = await modelInRustWithOthers()
        model.onEvent(event: .membersUpdated(channel: "#rust", removed: ["BOB"], placed: []))
        await settle(model)
        #expect(names(model) == ["@bob", "+carol", "alice"])
    }

    @Test func aChangeThatDoesNotFitAsksForTheWholeListOnce() async {
        let (model, fake) = await modelInRustWithOthers()
        model.onEvent(event: .membersUpdated(
            channel: "#rust", removed: [], placed: [placed(9, "dave")]
        ))
        model.onEvent(event: .membersUpdated(
            channel: "#rust", removed: [], placed: [placed(0, "erin")]
        ))
        await settle(model)
        // A list that may be wrong is not shown, and nothing is built on it.
        #expect(names(model).isEmpty)
        #expect(fake.messages.filter { $0 == "NAMES #rust" }.count == 1)

        // The whole list puts things right, and changes count again.
        model.onEvent(event: .membersChanged(channel: "#rust", members: [
            ChannelMember(nick: "bob", prefixes: "@"),
            ChannelMember(nick: "alice", prefixes: ""),
        ]))
        model.onEvent(event: .membersUpdated(
            channel: "#rust", removed: [], placed: [placed(2, "dave")]
        ))
        await settle(model)
        #expect(names(model) == ["@bob", "alice", "dave"])
        #expect(fake.messages.filter { $0 == "NAMES #rust" }.count == 1)
    }

    @Test func aChangeForAPageWithoutAListAsksForTheWholeList() async {
        let (model, fake) = await modelInRustWithOthers()
        // The page is removed and made again while we are in the channel.
        model.onEvent(event: .channelJoined(channel: "#go"))
        model.onEvent(event: .membersUpdated(
            channel: "#go", removed: [], placed: [placed(0, "dave")]
        ))
        await settle(model)
        #expect(model.buffer(named: "#go")?.members.isEmpty == true)
        #expect(fake.messages.filter { $0 == "NAMES #go" }.count == 1)
    }

    @Test func aChangeForAChannelWithoutAPageDoesNothing() async {
        let (model, fake) = await modelInRustWithOthers()
        model.onEvent(event: .membersUpdated(
            channel: "#elsewhere", removed: [], placed: [placed(0, "dave")]
        ))
        await settle(model)
        #expect(model.buffer(named: "#elsewhere") == nil)
        #expect(!fake.messages.contains { $0.hasPrefix("NAMES") })
    }

    @Test func aLostConnectionForgetsTheListsItHad() async {
        let (model, fake) = await modelInRustWithOthers()
        model.onEvent(event: .connectionLost(
            reason: .timedOut, description: "gone", retryInSeconds: 5
        ))
        model.onEvent(event: .reconnecting)
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        model.onEvent(event: .membersChanged(channel: "#rust", members: [
            ChannelMember(nick: "alice", prefixes: ""),
        ]))
        model.onEvent(event: .membersUpdated(
            channel: "#rust", removed: [], placed: [placed(1, "bob")]
        ))
        await settle(model)
        #expect(names(model) == ["alice", "bob"])
        #expect(!fake.messages.contains { $0.hasPrefix("NAMES") })
    }

    /// The same letter can be written as one character or as two, and the
    /// server takes them for different people. Swift's strings do not.
    @Test func onlyThePersonWhoLeftIsTakenOut() async {
        let (model, _) = await modelInRustWithOthers()
        model.onEvent(event: .membersUpdated(
            channel: "#rust", removed: [], placed: [placed(3, "ren\u{E9}"), placed(4, "rene\u{301}")]
        ))
        model.onEvent(event: .membersUpdated(
            channel: "#rust", removed: ["rene\u{301}"], placed: []
        ))
        await settle(model)
        #expect(model.buffer(named: "#rust")?.members.map { Array($0.nick.utf8) }.last
            == Array("ren\u{E9}".utf8))
        #expect(names(model).count == 4)
    }
}
