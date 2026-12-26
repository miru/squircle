import Foundation
import SquircleSession
import SquircleSettings

/// A notification as macOS is asked to show it.
public struct MessageNotification: Equatable, Sendable {
    /// The same for every message of one conversation, so that a newer
    /// one takes the place of the one before and a busy channel does not
    /// fill Notification Center.
    public let id: String
    public let title: String
    public let body: String
    /// Whether to play the notification sound: for what is meant for us.
    public let playsSound: Bool
    /// The server and the page to show when the notification is clicked.
    public let server: UUID
    public let page: String

    public init(id: String, title: String, body: String, playsSound: Bool, server: UUID, page: String) {
        self.id = id
        self.title = title
        self.body = body
        self.playsSound = playsSound
        self.server = server
        self.page = page
    }
}

/// Turns what is said into notifications, for the messages the user
/// wants to hear about while the app is not in front.
@MainActor
public final class MessageNotifier {
    /// The most characters of a message that a notification carries.
    public static let longestBody = 240

    private let scope: () -> NotificationScope
    private let appIsActive: () -> Bool
    private let now: () -> Date
    private let serverName: (UUID) -> String?
    private let post: (MessageNotification) -> Void

    /// - Parameters:
    ///   - scope: What the user has chosen to be notified about.
    ///   - appIsActive: Whether the app is the one in front.
    ///   - now: The time. Tests pass a clock of their own.
    ///   - serverName: The name of a saved server, for the title.
    ///   - post: Hands a notification to macOS.
    public init(
        scope: @escaping () -> NotificationScope,
        appIsActive: @escaping () -> Bool,
        now: @escaping () -> Date = { Date() },
        serverName: @escaping (UUID) -> String?,
        post: @escaping (MessageNotification) -> Void
    ) {
        self.scope = scope
        self.appIsActive = appIsActive
        self.now = now
        self.serverName = serverName
        self.post = post
    }

    /// Takes something said on a server and notifies when it should.
    public func received(_ message: IncomingMessage, on server: UUID) {
        guard NotificationPolicy.shouldNotify(
            message, scope: scope(), appIsActive: appIsActive(), now: now()
        ) else { return }
        post(Self.notification(for: message, on: server, serverName: serverName(server)))
    }

    static func notification(
        for message: IncomingMessage,
        on server: UUID,
        serverName: String?
    ) -> MessageNotification {
        let title = [message.page, serverName].compactMap { $0 }.joined(separator: " — ")
        let body: String
        if message.isAction {
            body = "* \(message.sender) \(message.text)"
        } else if message.isChannel {
            body = "\(message.sender): \(message.text)"
        } else {
            // The title already names the sender.
            body = message.text
        }
        return MessageNotification(
            id: "\(server.uuidString)/\(message.page.lowercased())",
            title: title,
            body: shortened(body),
            playsSound: message.mentionsUs || !message.isChannel,
            server: server,
            page: message.page
        )
    }

    private static func shortened(_ text: String) -> String {
        guard text.count > longestBody else { return text }
        return String(text.prefix(longestBody - 1)) + "…"
    }
}
