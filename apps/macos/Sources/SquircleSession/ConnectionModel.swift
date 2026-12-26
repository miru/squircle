import Observation
import SquircleCore

/// What one connection shows on screen and accepts from the user.
@MainActor
@Observable
public final class ConnectionModel: IrcConnectionListener {
    /// Where the connection stands.
    public enum Phase: Equatable, Sendable {
        /// Nothing has been asked for yet.
        case idle
        /// A connection is open and the server has not welcomed us yet.
        case connecting
        /// The server knows us under this nickname.
        case registered(nick: String)
        /// The connection has ended.
        case disconnected(reason: String)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var buffers: [Buffer] = [
        Buffer(id: .server, kind: .server, name: "Server"),
    ]
    public private(set) var selectedID: BufferID = .server

    public init(
        open: @escaping ConnectionOpener = { settings, listener in
            try IrcConnection.open(settings: settings, listener: listener)
        },
        linesKeptPerBuffer: Int = 5000
    ) {}

    public var selected: Buffer {
        buffers[0]
    }

    public func buffer(named name: String) -> Buffer? {
        nil
    }

    public func select(_ id: BufferID) {}

    public func openConversation(with name: String) {}

    public func connect(settings: ConnectionSettings, joining channel: String?) {}

    public func submit(_ input: String) {}

    public func disconnect() {}

    // IrcConnectionListener. Called from a thread of the core.
    public nonisolated func onEvent(event: ConnectionEvent) {}
}
