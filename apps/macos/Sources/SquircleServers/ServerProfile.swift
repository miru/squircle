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
    /// Whether to connect again, and go back into the channels we were
    /// in, when the connection is lost.
    public var reconnects: Bool
    /// Whether the user has agreed to send this server's password over a
    /// connection that is not encrypted. Asked for when it first matters.
    public var allowsUnencryptedLogin: Bool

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
        connectsAtLaunch: Bool = false,
        reconnects: Bool = true,
        allowsUnencryptedLogin: Bool = false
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
        self.reconnects = reconnects
        self.allowsUnencryptedLogin = allowsUnencryptedLogin
    }

    /// What to call the server in lists: its name, or its address when it
    /// has none.
    public var displayName: String {
        name.isEmpty ? host : name
    }

    /// The settings to open a connection with.
    public func settings(serverPassword: String?) -> ConnectionSettings {
        let password = serverPassword ?? ""
        return ConnectionSettings(
            host: host,
            port: port,
            useTls: useTls,
            nick: nick,
            altNicks: altNicks,
            username: username,
            realname: realname,
            serverPassword: password.isEmpty ? nil : password,
            account: nil,
            sendEncoding: sendEncoding.setting,
            receiveEncoding: receiveEncoding.setting,
            reconnect: reconnects,
            allowPasswordWithoutTls: allowsUnencryptedLogin
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, useTls, nick, altNicks, username, realname
        case sendEncoding, receiveEncoding, channels, connectsAtLaunch, reconnects
        case allowsUnencryptedLogin
    }

    /// Reads a profile written by this or an earlier version. Only the
    /// identifier, the address and the nickname must be there; whatever
    /// else is missing takes its usual value, so that a file from before a
    /// field existed still loads.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        host = try values.decode(String.self, forKey: .host)
        nick = try values.decode(String.self, forKey: .nick)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        port = try values.decodeIfPresent(UInt16.self, forKey: .port) ?? 6697
        useTls = try values.decodeIfPresent(Bool.self, forKey: .useTls) ?? true
        altNicks = try values.decodeIfPresent([String].self, forKey: .altNicks) ?? []
        username = try values.decodeIfPresent(String.self, forKey: .username) ?? ""
        realname = try values.decodeIfPresent(String.self, forKey: .realname) ?? ""
        // An encoding this version does not know is read as UTF-8 rather
        // than making every saved server unreadable.
        sendEncoding = (try? values.decode(TextEncodingChoice.self, forKey: .sendEncoding)) ?? .utf8
        receiveEncoding = (try? values.decode(TextEncodingChoice.self, forKey: .receiveEncoding)) ?? .utf8
        channels = try values.decodeIfPresent([String].self, forKey: .channels) ?? []
        connectsAtLaunch = try values.decodeIfPresent(Bool.self, forKey: .connectsAtLaunch) ?? false
        reconnects = try values.decodeIfPresent(Bool.self, forKey: .reconnects) ?? true
        allowsUnencryptedLogin = try values.decodeIfPresent(
            Bool.self, forKey: .allowsUnencryptedLogin
        ) ?? false
    }
}
