import Foundation

/// What the user types to describe a server, before it is checked.
public struct ServerDraft: Equatable, Sendable {
    public var name = ""
    public var host = ""
    public var port = "6697"
    public var useTls = true
    public var nick = ""
    /// Other nicknames to try, separated by spaces or commas.
    public var altNicks = ""
    public var username = ""
    public var realname = ""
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
    /// Channels to join once connected, separated by spaces or commas.
    public var channels = ""
    public var connectsAtLaunch = false
    /// Whether to connect again when the connection is lost.
    public var reconnects = true
    /// A password typed now. A bouncer such as ZNC expects `user:password`
    /// or `user/network:password`. Left empty, a saved one stays as it is.
    public var password = ""
    /// Whether to delete the saved password.
    public var forgetsPassword = false

    /// The profile being changed, or `nil` for a new server.
    public private(set) var id: UUID?
    /// The identifier a new server gets. It is chosen once for the form,
    /// so that saving again after a failure does not add a second server.
    private let newID = UUID()

    /// A draft for a new server.
    public init() {}

    /// A draft to change a saved server.
    public init(editing profile: ServerProfile) {
        id = profile.id
        name = profile.name
        host = profile.host
        port = String(profile.port)
        useTls = profile.useTls
        nick = profile.nick
        altNicks = profile.altNicks.joined(separator: " ")
        username = profile.username
        realname = profile.realname
        sendEncoding = profile.sendEncoding
        receiveEncoding = profile.receiveEncoding
        channels = profile.channels.joined(separator: " ")
        connectsAtLaunch = profile.connectsAtLaunch
        reconnects = profile.reconnects
    }

    /// What to do with the saved password.
    public var passwordChange: PasswordChange {
        if forgetsPassword { return .remove }
        // As typed: spaces can be part of a password.
        return password.isEmpty ? .keep : .set(password)
    }

    /// The profile to save, or `nil` while something is missing or cannot
    /// be right. A changed server keeps its identifier; a new one gets the
    /// one chosen for this form.
    public func profile() -> ServerProfile? {
        let server = Self.trimmed(host)
        let nickname = Self.trimmed(nick)
        guard !server.isEmpty, !nickname.isEmpty else { return nil }
        // An address or a nickname cannot have a space inside.
        guard !server.contains(where: \.isWhitespace), !nickname.contains(where: \.isWhitespace) else {
            return nil
        }
        // Only plain digits: `UInt16("+80")` would otherwise pass.
        guard port.allSatisfy(\.isASCII), port.allSatisfy(\.isNumber),
              let number = UInt16(port), number != 0
        else { return nil }

        return ServerProfile(
            id: id ?? newID,
            name: Self.trimmed(name),
            host: server,
            port: number,
            useTls: useTls,
            nick: nickname,
            altNicks: Self.words(altNicks),
            username: Self.trimmed(username),
            realname: Self.trimmed(realname),
            sendEncoding: sendEncoding,
            receiveEncoding: receiveEncoding,
            channels: Self.words(channels),
            connectsAtLaunch: connectsAtLaunch,
            reconnects: reconnects
        )
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The names in a list typed with spaces or commas between them.
    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
    }
}
