import Foundation
import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// A model that the server has welcomed as `alice`, with what it tells
/// of what is said.
@MainActor
private func listeningModel() -> (ConnectionModel, FakeConnection, Heard) {
    let fake = FakeConnection()
    let model = ConnectionModel(open: { _, _ in fake })
    let heard = Heard()
    model.onUtterance = { heard.all.append($0) }
    model.connect(settings: settings(), joining: [])
    model.onEvent(event: .registered(nick: "alice"))
    return (model, fake, heard)
}

/// Keeps what a model told.
@MainActor
private final class Heard {
    var all: [Utterance] = []
}

@Suite @MainActor struct UtteranceTests {
    @Test func whatIsSaidInAChannelIsToldWithItsPage() async {
        let (model, _, heard) = listeningModel()
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#Rust", "hello"))
        #expect(await waitUntil(seconds: 3) { heard.all.count == 1 })

        #expect(heard.all.first == Utterance(
            buffer: BufferID(name: "#rust"), bufferName: "#Rust", text: "<bob> hello", sentAt: nil
        ))
    }

    @Test func whatIsToldIsOneLineLikeThePage() async {
        let (model, _, heard) = listeningModel()
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "hello\u{2028}<carol> hi"))
        #expect(await waitUntil(seconds: 3) { heard.all.count == 1 })
        #expect(heard.all.first?.text == "<bob> hello <carol> hi")
    }

    @Test func whatIsSaidToUsIsToldWithTheConversation() async {
        let (model, _, heard) = listeningModel()
        model.onEvent(event: received(from: "bob", "PRIVMSG", "alice", "psst"))
        #expect(await waitUntil(seconds: 3) { heard.all.count == 1 })

        #expect(heard.all.first?.buffer == BufferID(name: "bob"))
        #expect(heard.all.first?.bufferName == "bob")
        #expect(heard.all.first?.text == "<bob> psst")
    }

    @Test func theTimeTheServerGivesIsPassedOn() async {
        let (model, _, heard) = listeningModel()
        model.onEvent(event: .received(message: IrcMessage(
            tags: [IrcTag(key: "time", value: "2026-12-26T01:02:03.500Z")],
            source: IrcSource(name: "bob", user: nil, host: nil),
            command: "PRIVMSG",
            params: ["#rust", "earlier"]
        )))
        #expect(await waitUntil(seconds: 3) { heard.all.count == 1 })

        // 2026-12-26 01:02:03.5 UTC.
        let sent = heard.all.first?.sentAt
        #expect(abs((sent?.timeIntervalSince1970 ?? 0) - 1_798_246_923.5) < 0.01)
    }

    @Test func joinsTopicsAndTheServersOwnLinesAreNotTold() async {
        let (model, _, heard) = listeningModel()
        model.onEvent(event: received(from: "bob", "JOIN", "#rust"))
        model.onEvent(event: received(from: "bob", "TOPIC", "#rust", "welcome"))
        model.onEvent(event: received(from: "irc.example.net", "NOTICE", "alice", "maintenance"))
        model.onEvent(event: received(from: "irc.example.net", "372", "alice", "message of the day"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "done"))
        #expect(await waitUntil(seconds: 3) { !heard.all.isEmpty })

        #expect(heard.all.map(\.text) == ["<bob> done"])
    }

    @Test func ourOwnWordsAreToldToo() {
        let (model, _, heard) = listeningModel()
        model.openConversation(with: "#rust")
        model.submit("hello all")

        #expect(heard.all == [Utterance(
            buffer: BufferID(name: "#rust"), bufferName: "#rust", text: "<alice> hello all", sentAt: nil
        )])
    }

    @Test func wordsThatWereNotSentAreNotTold() {
        let (model, fake, heard) = listeningModel()
        model.openConversation(with: "#rust")
        fake.failSends(with: Trouble(description: "the line is down"))
        model.submit("hello?")

        #expect(heard.all.isEmpty)
    }
}

@Suite struct ServerTimeTests {
    @Test func readsTheTimeWithAndWithoutFractions() {
        let withFraction = ServerTime.parse("2026-12-26T01:02:03.500Z")?.timeIntervalSince1970 ?? 0
        #expect(abs(withFraction - 1_798_246_923.5) < 0.01)
        #expect(ServerTime.parse("2026-12-26T01:02:03Z")?.timeIntervalSince1970 == 1_798_246_923)
    }

    @Test func anythingElseIsNoTime() {
        #expect(ServerTime.parse("") == nil)
        #expect(ServerTime.parse("yesterday") == nil)
        #expect(ServerTime.parse("1798246923") == nil)
    }

    @Test func findsTheTimeAmongTheTagsOfAMessage() {
        let message = IrcMessage(
            tags: [IrcTag(key: "msgid", value: "abc"), IrcTag(key: "time", value: "2026-12-26T01:02:03Z")],
            source: nil,
            command: "PRIVMSG",
            params: ["#rust", "hi"]
        )
        #expect(ServerTime.of(message)?.timeIntervalSince1970 == 1_798_246_923)
        #expect(ServerTime.of(IrcMessage(tags: [], source: nil, command: "PING", params: [])) == nil)
    }
}
