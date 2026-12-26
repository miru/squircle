import SquircleCore

/// What the user types to say where to connect, before it is checked.
public struct ConnectionDraft: Equatable, Sendable {
    public var host = ""
    public var port = ""
    public var useTls = false
    public var nick = ""
    /// A channel to join once connected. Optional.
    public var channel = ""

    public init() {}

    /// The channel to join, or `nil` when none was given.
    public var channelToJoin: String? {
        nil
    }

    /// The settings to connect with, or `nil` while something is missing
    /// or cannot be right.
    public func settings() -> ConnectionSettings? {
        nil
    }
}
