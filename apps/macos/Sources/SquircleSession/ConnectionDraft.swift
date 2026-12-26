import SquircleCore

/// What the user types to say where to connect, before it is checked.
public struct ConnectionDraft: Equatable, Sendable {
    public var host = ""
    public var port = "6697"
    public var useTls = true
    public var nick = ""
    /// The password the server asks for before anything else, if it asks
    /// for one. A bouncer such as ZNC expects `user:password` or
    /// `user/network:password` here. Kept only for as long as the form is
    /// on screen; it is never written anywhere.
    public var serverPassword = ""
    /// The encoding to send text in. Choosing it also chooses how to read,
    /// for as long as the two were the same: a network that sends one
    /// encoding nearly always expects it back.
    public var sendEncoding = TextEncodingChoice.utf8 {
        didSet {
            if receiveEncoding == oldValue { receiveEncoding = sendEncoding }
        }
    }
    /// The encoding in which to read received text that is not UTF-8.
    /// Text that is valid UTF-8 is always read as UTF-8.
    public var receiveEncoding = TextEncodingChoice.utf8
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
            // As typed: spaces can be part of a password.
            serverPassword: serverPassword.isEmpty ? nil : serverPassword,
            account: nil,
            sendEncoding: sendEncoding.setting,
            receiveEncoding: receiveEncoding.setting
        )
    }
}
