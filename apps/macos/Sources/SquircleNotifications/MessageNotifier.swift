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
    /// Whether to play the notification sound: for what is meant for us,
    /// and for what holds one of the user's keywords.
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

    /// The same notification without its sound.
    var silent: MessageNotification {
        MessageNotification(
            id: id, title: title, body: body, playsSound: false, server: server, page: page
        )
    }
}

/// Turns what is said into notifications: for the messages the user
/// wants to hear about while the app is not in front, and at any time
/// for those that hold one of the user's keywords. A message gives one
/// notification at most.
@MainActor
public final class MessageNotifier {
    /// The most characters of a message that a notification carries.
    public static let longestBody = 240
    /// The shortest time between two notification sounds. A notification
    /// that would play one sooner is shown without it, so that a burst of
    /// messages, from one sender or from many, cannot keep the sound
    /// playing.
    public static let shortestGapBetweenSounds: TimeInterval = 3

    /// How many notifications there are at most in `aWhile`. What is
    /// meant for the user and what is not are counted apart, so that a
    /// busy channel does not crowd out a private message. The messages
    /// beyond that are on their pages, as ever.
    public static let mostInAWhile = 10
    public static let aWhile: TimeInterval = 10

    private let scope: () -> NotificationScope
    private let keywords: () -> [String]
    private let appIsActive: () -> Bool
    private let now: () -> Date
    private let serverName: (UUID) -> String?
    private let post: (MessageNotification) -> Void
    /// When a notification last played its sound.
    private var lastSound: Date?
    /// When the latest notifications were made: of what was meant for the
    /// user, and of the rest.
    private var recent: [Bool: [Date]] = [:]

    /// - Parameters:
    ///   - scope: What the user has chosen to be notified about.
    ///   - keywords: The user's keywords, as they are now.
    ///   - appIsActive: Whether the app is the one in front.
    ///   - now: The time. Tests pass a clock of their own.
    ///   - serverName: The name of a saved server, for the title.
    ///   - post: Hands a notification to macOS.
    public init(
        scope: @escaping () -> NotificationScope,
        keywords: @escaping () -> [String] = { [] },
        appIsActive: @escaping () -> Bool,
        now: @escaping () -> Date = { Date() },
        serverName: @escaping (UUID) -> String?,
        post: @escaping (MessageNotification) -> Void
    ) {
        self.scope = scope
        self.keywords = keywords
        self.appIsActive = appIsActive
        self.now = now
        self.serverName = serverName
        self.post = post
    }

    /// Takes something said on a server and notifies when it should.
    public func received(_ message: IncomingMessage, on server: UUID) {
        let hasKeyword = KeywordMatcher.firstMatch(of: keywords(), in: message.text) != nil
        guard NotificationPolicy.shouldNotify(
            message,
            scope: scope(),
            hasKeyword: hasKeyword,
            appIsActive: appIsActive(),
            now: now()
        ) else { return }
        var notification = Self.notification(
            for: message, on: server, serverName: serverName(server), hasKeyword: hasKeyword
        )
        let time = now()
        guard hasRoom(for: notification, at: time) else { return }
        if notification.playsSound {
            // A clock that was set back does not silence anything.
            if let lastSound, time >= lastSound,
               time.timeIntervalSince(lastSound) < Self.shortestGapBetweenSounds {
                notification = notification.silent
            } else {
                lastSound = time
            }
        }
        post(notification)
    }

    /// Counts a notification, unless there were too many lately.
    private func hasRoom(for notification: MessageNotification, at time: Date) -> Bool {
        let isForUs = notification.playsSound
        // A clock that was set back does not silence anything.
        var latest = (recent[isForUs] ?? []).filter {
            $0 <= time && time.timeIntervalSince($0) < Self.aWhile
        }
        defer { recent[isForUs] = latest }
        guard latest.count < Self.mostInAWhile else { return false }
        latest.append(time)
        return true
    }

    static func notification(
        for message: IncomingMessage,
        on server: UUID,
        serverName: String?,
        hasKeyword: Bool = false
    ) -> MessageNotification {
        let pageTitle = DisplayText.safeName(message.page)
        let senderName = DisplayText.safeName(message.sender)
        let title = [pageTitle, serverName.map(DisplayText.safeName)]
            .compactMap { $0 }
            .joined(separator: " — ")
        let body: String
        if message.isAction {
            body = "* \(senderName) \(message.text)"
        } else if message.isChannel {
            body = "\(senderName): \(message.text)"
        } else {
            // The title already names the sender.
            body = message.text
        }
        return MessageNotification(
            id: "\(server.uuidString)/\(message.page.lowercased())",
            title: title,
            body: shortened(body),
            playsSound: hasKeyword || message.mentionsUs || !message.isChannel,
            server: server,
            page: message.page
        )
    }

    private static func shortened(_ text: String) -> String {
        guard text.count > longestBody else { return text }
        return String(text.prefix(longestBody - 1)) + "…"
    }
}
