import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// Text too long for one message goes as several. The stand-in connection
/// cuts after four characters.
@MainActor
@Suite struct LongTextTests {
    private let fake = FakeConnection()

    private func modelInRust() async -> ConnectionModel {
        let fake = fake
        fake.cutText(after: 4)
        let model = ConnectionModel(open: { _, _ in fake })
        model.connect(settings: settings(), joining: [])
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: .channelJoined(channel: "#rust"))
        _ = await waitUntil { model.buffer(named: "#rust") != nil }
        model.select(BufferID(name: "#rust"))
        return model
    }

    @Test func eachPieceIsSentAndShownAsOthersSeeIt() async {
        let model = await modelInRust()
        #expect(model.submit("abcdefghij"))
        #expect(fake.messages == ["PRIVMSG #rust abcd", "PRIVMSG #rust efgh", "PRIVMSG #rust ij"])
        #expect(model.selected.lines.map(\.text) == ["<alice> abcd", "<alice> efgh", "<alice> ij"])
    }

    @Test func aLongActionIsSeveralActions() async {
        let model = await modelInRust()
        #expect(model.submit("/me abcdef"))
        #expect(fake.messages == [
            "PRIVMSG #rust \u{1}ACTION abcd\u{1}", "PRIVMSG #rust \u{1}ACTION ef\u{1}",
        ])
        #expect(model.selected.lines.map(\.text) == ["* alice abcd", "* alice ef"])
    }

    @Test func aLongQuietMessageIsReportedOnce() async {
        let model = await modelInRust()
        #expect(model.submit("/msg bob abcdef"))
        #expect(fake.messages == ["PRIVMSG bob abcd", "PRIVMSG bob ef"])
        #expect(model.selected.lines.map(\.text) == ["Message sent to bob."])
    }

    /// RFC 1459, 8.10: a server lets five messages through at once and
    /// holds back, or throws out, whoever sends more.
    @Test func fiveMessagesAreTheMost() async {
        let model = await modelInRust()
        #expect(model.submit(String(repeating: "x", count: 20)))
        #expect(fake.messages.count == 5)
    }

    @Test func moreThanThatIsNotSentAtAllAndHandedBack() async {
        for command in ["", "/me ", "/msg bob ", "/query bob "] {
            let before = fake.messages.count
            let model = await modelInRust()
            #expect(!model.submit(command + String(repeating: "x", count: 21)))
            #expect(fake.messages.count == before)
            #expect(model.selected.lines.last?.kind == .error)
        }
    }
}
