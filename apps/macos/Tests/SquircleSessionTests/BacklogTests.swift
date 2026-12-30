import Foundation
import SquircleCore
import SquircleSession
import SquircleTestSupport
import Testing

/// Counts what a thread other than the main one has handed over.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

/// Keeps the calling thread busy, so that nothing else runs on it.
private func keepBusy(seconds: TimeInterval) {
    Thread.sleep(forTimeInterval: seconds)
}

@Suite @MainActor struct BacklogTests {
    @Test func theCoreIsMadeToWaitWhileEventsPileUp() async {
        let model = ConnectionModel(open: { _, _ in FakeConnection() }, eventsWaiting: 10)
        model.connect(settings: settings(), joining: [])
        let handed = Counter()
        let total = 200

        // The core reports events on a thread of its own.
        let core = Thread {
            for number in 0..<total {
                model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "line \(number)"))
                handed.add()
            }
        }
        core.start()

        // The main actor is busy here and takes nothing: the thread gets
        // to hand over what may wait, and is then held.
        keepBusy(seconds: 0.3)
        #expect(handed.value <= 10)

        // Once the main actor is free, everything arrives, in order.
        _ = await waitUntil { model.buffer(named: "#rust")?.lines.count == total }
        let lines = model.buffer(named: "#rust")?.lines.map(\.text) ?? []
        #expect(lines == (0..<total).map { "<bob> line \($0)" })
        #expect(handed.value == total)
    }

    @Test func eventsHandedOverOnTheMainThreadNeverWait() {
        let model = ConnectionModel(open: { _, _ in FakeConnection() }, eventsWaiting: 2)
        // Waiting here would wait for itself.
        for number in 0..<50 {
            model.onEvent(event: received(from: "bob", "PRIVMSG", "#rust", "line \(number)"))
        }
    }
}
