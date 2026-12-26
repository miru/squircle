import SquircleCore

/// What the user types to say where to connect, before it is checked.
public struct ConnectionDraft: Equatable, Sendable {
    public var host = ""
    public var port = "6697"
    public var useTls = true
    public var nick = ""
    public var serverPassword = ""
    /// A channel to join once connected. Optional.
    public var channel = ""

    public init() {}

    /// The channel to join, or `nil` when none was given.
    public var channelToJoin: String? {
        let name = channel.trimmed
        return name.isEmpty ? nil : name
    }

    /// The settings to connect with, or `nil` while something is missing
    /// or cannot be right.
    public func settings() -> ConnectionSettings? {
        let server = host.trimmed
        let nickname = nick.trimmed
        guard !server.isEmpty, !nickname.isEmpty else { return nil }
        // Only plain digits: `UInt16("+80")` would otherwise pass.
        guard port.allSatisfy(\.isASCII), port.allSatisfy(\.isNumber),
              let number = UInt16(port), number != 0
        else { return nil }

        return ConnectionSettings(
            host: server,
            port: number,
            useTls: useTls,
            nick: nickname,
            altNicks: [],
            username: "",
            realname: "",
            serverPassword: nil,
            account: nil,
            legacyEncoding: nil
        )
    }
}
