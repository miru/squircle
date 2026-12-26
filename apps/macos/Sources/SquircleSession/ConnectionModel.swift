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
    public private(set) var lines: [ChatLine] = []
    /// Where plain text goes: a channel or a nickname.
    public var target = ""

    public init(open: @escaping ConnectionOpener = { settings, listener in
        try IrcConnection.open(settings: settings, listener: listener)
    }) {}

    /// Opens a connection. `channel` is joined once the server welcomes us.
    public func connect(settings: ConnectionSettings, joining channel: String?) {}

    /// Takes a line typed by the user.
    public func submit(_ input: String) {}

    /// Leaves the server.
    public func disconnect() {}

    // IrcConnectionListener. Called from a thread of the core.
    public nonisolated func onEvent(event: ConnectionEvent) {}
}
