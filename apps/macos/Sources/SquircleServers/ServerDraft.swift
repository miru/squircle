import Foundation

/// What the user types to describe a server, before it is checked.
public struct ServerDraft: Equatable, Sendable {
    public var name = ""
    public var host = ""
    public var port = "6697"
    public var useTls = true
    public var nick = ""
    public var altNicks = ""
    public var username = ""
    public var realname = ""
    public var sendEncoding = TextEncodingChoice.utf8
    public var receiveEncoding = TextEncodingChoice.utf8
    public var channels = ""
    public var connectsAtLaunch = false
    public var password = ""
    public var forgetsPassword = false
    public private(set) var id: UUID?

    public init() {}

    public init(editing profile: ServerProfile) {}

    public var passwordChange: PasswordChange { .keep }

    public func profile() -> ServerProfile? { nil }
}
