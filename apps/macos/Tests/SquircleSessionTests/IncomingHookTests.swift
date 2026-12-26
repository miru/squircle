import Foundation
import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// A clock that tests move by hand.
private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = Date(timeIntervalSince1970: 1_767_225_600)

    var now: Date { lock.withLock { time } }
    func advance(by seconds: TimeInterval) { lock.withLock { time += seconds } }
}

@Suite @MainActor struct IncomingHookTests {
    @Test func whatOthersSayIsHandedOnWithTheTimeSinceTheWelcome() async {
        let clock = Clock()
        let model = ConnectionModel(open: { _, _ in FakeConnection() }, now: { clock.now })
        var heard: [IncomingMessage] = []
        model.onIncomingMessage = { heard.append($0) }
        model.connect(settings: settings(), joining: [])
        model.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil { model.phase == .registered(nick: "alice") })

        clock.advance(by: 42)
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "hello"))
        #expect(await waitUntil { heard.count == 1 })
        #expect(heard.first?.page == "#rust")
        #expect(heard.first?.sender == "bob")
        #expect(heard.first?.secondsSinceWelcome == 42)
    }

    @Test func theTimeIsCountedFromTheLatestWelcome() async {
        let clock = Clock()
        let model = ConnectionModel(open: { _, _ in FakeConnection() }, now: { clock.now })
        var heard: [IncomingMessage] = []
        model.onIncomingMessage = { heard.append($0) }
        model.connect(settings: settings(), joining: [])
        model.onEvent(event: .registered(nick: "alice"))
        clock.advance(by: 600)
        model.onEvent(event: .connectionLost(reason: .timedOut, description: "timed out", retryInSeconds: 5))
        model.onEvent(event: .reconnecting)
        model.onEvent(event: .registered(nick: "alice"))
        #expect(await waitUntil {
            model.buffers[0].lines.filter { $0.text == "Registered as alice" }.count == 2
        })
        clock.advance(by: 3)
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "played back"))
        #expect(await waitUntil { heard.count == 1 })
        #expect(heard.first?.secondsSinceWelcome == 3)
    }

    @Test func ourOwnWordsAndEventsAreNotHandedOn() async {
        let model = ConnectionModel(open: { _, _ in FakeConnection() })
        var heard: [IncomingMessage] = []
        model.onIncomingMessage = { heard.append($0) }
        model.connect(settings: settings(), joining: [])
        model.onEvent(event: .registered(nick: "alice"))
        model.onEvent(event: received(from: "alice", "PRIVMSG", "#rust", "mine, played back"))
        model.onEvent(event: received(from: "bob", "JOIN", "#rust"))
        model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "last"))
        #expect(await waitUntil { model.buffer(named: "#rust")?.lines.count == 3 })
        #expect(heard.map(\.text) == ["last"])
    }
}
