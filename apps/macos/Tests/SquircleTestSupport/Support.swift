import Foundation
import SquircleCore
import SquircleSession

/// Waits, on the main actor, until `condition` holds or time runs out.
@MainActor
public func waitUntil(seconds: Double = 10, _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// A connection that goes nowhere and remembers what it was asked to do.
public final class FakeConnection: ConnectionHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var sentMessages: [IrcMessage] = []
    private var sentLines: [String] = []
    private var quitReasons: [String?] = []
    /// When set, every send fails with this.
    private var failure: (any Error)?
    private var pieceLength = Int.max

    public init() {}

    public func send(message: IrcMessage) throws {
        try lock.withLock {
            if let failure { throw failure }
            sentMessages.append(message)
        }
    }

    public func sendRaw(line: String) throws {
        try lock.withLock {
            if let failure { throw failure }
            sentLines.append(line)
        }
    }

    /// Cuts after every `pieceLength` characters: how the core cuts is
    /// tested there.
    public func splitText(text: String, target: String, nick: String, isAction: Bool) -> [String] {
        let length = lock.withLock { pieceLength }
        var pieces: [String] = []
        var rest = text[...]
        repeat {
            pieces.append(String(rest.prefix(length)))
            rest = rest.dropFirst(length)
        } while !rest.isEmpty
        return pieces
    }

    public func cutText(after characters: Int) {
        lock.withLock { pieceLength = characters }
    }

    public func quit(reason: String?) {
        lock.withLock { quitReasons.append(reason) }
    }

    public func failSends(with error: any Error) {
        lock.withLock { failure = error }
    }

    /// The structured messages sent, as `COMMAND param param…`.
    public var messages: [String] {
        lock.withLock {
            sentMessages.map { ([$0.command] + $0.params).joined(separator: " ") }
        }
    }

    public var lines: [String] { lock.withLock { sentLines } }
    public var quits: [String?] { lock.withLock { quitReasons } }
}

/// An error with a message of our own, to look for in what is shown.
public struct Trouble: Error, CustomStringConvertible {
    public let description: String

    public init(description: String) {
        self.description = description
    }
}

/// Counts and keeps what a test's stand-in closures were given.
@MainActor
public final class Recorder {
    public var opened: [ConnectionSettings] = []
    /// The stand-in connections handed out, in order.
    public var connections: [FakeConnection] = []

    public init() {}
}

public func settings(port: UInt16 = 6667, nick: String = "alice") -> ConnectionSettings {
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
        receiveEncoding: nil,
        reconnect: false,
        allowPasswordWithoutTls: false
    )
}

public func received(from source: String, _ command: String, _ params: String...) -> ConnectionEvent {
    .received(message: IrcMessage(
        tags: [],
        source: IrcSource(name: source, user: nil, host: nil),
        command: command,
        params: params
    ))
}
