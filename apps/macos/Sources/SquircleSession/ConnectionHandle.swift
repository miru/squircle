import SquircleCore

/// What the model needs from an open connection.
///
/// `IrcConnection` from the core is the real one. Tests put a stand-in in
/// its place, so the model can be tested without a network.
public protocol ConnectionHandle {
    /// Sends one message, built from its parts.
    func send(message: IrcMessage) throws
    /// Sends one line as typed, such as `JOIN #channel`.
    func sendRaw(line: String) throws
    /// Cuts text into pieces that each fit in one `PRIVMSG` to `target`.
    func splitText(text: String, target: String, nick: String, isAction: Bool) -> [String]
    /// Leaves the server, with an optional parting message.
    func quit(reason: String?)
}

extension IrcConnection: ConnectionHandle {}

/// Opens a connection that reports to `listener`.
public typealias ConnectionOpener =
    @MainActor (ConnectionSettings, any IrcConnectionListener) throws -> any ConnectionHandle
