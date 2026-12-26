import Foundation
import SquircleCore
import SquircleSession

/// Waits, on the main actor, until `condition` holds or time runs out.
@MainActor
func waitUntil(seconds: Double = 10, _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// A connection that goes nowhere and remembers what it was asked to do.
final class FakeConnection: ConnectionHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var sentMessages: [IrcMessage] = []
    private var sentLines: [String] = []
    private var quitReasons: [String?] = []
    /// When set, every send fails with this.
    private var failure: (any Error)?

    func send(message: IrcMessage) throws {
        try lock.withLock {
            if let failure { throw failure }
            sentMessages.append(message)
        }
    }

    func sendRaw(line: String) throws {
        try lock.withLock {
            if let failure { throw failure }
            sentLines.append(line)
        }
    }

    func quit(reason: String?) {
        lock.withLock { quitReasons.append(reason) }
    }

    func failSends(with error: any Error) {
        lock.withLock { failure = error }
    }

    /// The structured messages sent, as `COMMAND param param…`.
    var messages: [String] {
        lock.withLock {
            sentMessages.map { ([$0.command] + $0.params).joined(separator: " ") }
        }
    }

    var lines: [String] { lock.withLock { sentLines } }
    var quits: [String?] { lock.withLock { quitReasons } }
}

/// An error with a message of our own, to look for in what is shown.
struct Trouble: Error, CustomStringConvertible {
    let description: String
}

/// Counts and keeps what a test's stand-in closures were given.
@MainActor
final class Recorder {
    var opened: [ConnectionSettings] = []
}

func settings(port: UInt16 = 6667, nick: String = "alice") -> ConnectionSettings {
    ConnectionSettings(
        host: "127.0.0.1",
        port: port,
        useTls: false,
        nick: nick,
        altNicks: [],
        username: "",
        realname: "",
        serverPassword: nil,
        account: nil,
        sendEncoding: nil,
        receiveEncoding: nil
    )
}

func received(from source: String, _ command: String, _ params: String...) -> ConnectionEvent {
    .received(message: IrcMessage(
        tags: [],
        source: IrcSource(name: source, user: nil, host: nil),
        command: command,
        params: params
    ))
}
