import Foundation
import SquircleCore

/// One saved server: where to connect, as whom, and how.
///
/// The password is not part of it. It is kept in a `PasswordVault` under
/// the profile's `id`, so that it never reaches the file of saved servers.
public struct ServerProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// A name of the user's choosing for the list. May be empty.
    public var name: String
    public var host: String
    public var port: UInt16
    public var useTls: Bool
    public var nick: String
    /// Nicknames to try, in order, when `nick` is taken.
    public var altNicks: [String]
    /// The login name. The core uses the nickname when this is empty.
    public var username: String
    public var realname: String
    /// The encoding to send text in.
    public var sendEncoding: TextEncodingChoice
    /// The encoding in which to read received text that is not UTF-8.
    public var receiveEncoding: TextEncodingChoice
    /// Channels to join once connected.
    public var channels: [String]
    /// Whether to connect to this server when the app starts.
    public var connectsAtLaunch: Bool

    public init(
        id: UUID = UUID(),
        name: String = "",
        host: String,
        port: UInt16 = 6697,
        useTls: Bool = true,
        nick: String,
        altNicks: [String] = [],
        username: String = "",
        realname: String = "",
        sendEncoding: TextEncodingChoice = .utf8,
        receiveEncoding: TextEncodingChoice = .utf8,
        channels: [String] = [],
        connectsAtLaunch: Bool = false
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.useTls = useTls
        self.nick = nick
        self.altNicks = altNicks
        self.username = username
        self.realname = realname
        self.sendEncoding = sendEncoding
        self.receiveEncoding = receiveEncoding
        self.channels = channels
        self.connectsAtLaunch = connectsAtLaunch
    }

    /// What to call the server in lists: its name, or its address when it
    /// has none.
    public var displayName: String {
        name
    }

    /// The settings to open a connection with.
    public func settings(serverPassword: String?) -> ConnectionSettings {
        ConnectionSettings(
            host: host,
            port: port,
            useTls: useTls,
            nick: nick,
            altNicks: altNicks,
            username: username,
            realname: realname,
            serverPassword: nil,
            account: nil,
            sendEncoding: nil,
            receiveEncoding: nil
        )
    }
}
