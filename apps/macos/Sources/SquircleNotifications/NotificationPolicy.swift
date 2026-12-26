import Foundation
import SquircleSession
import SquircleSettings

/// Decides whether something said is worth a notification.
public enum NotificationPolicy {
    /// How long after the server's welcome messages without a time of
    /// their own stay silent, in seconds. A bouncer plays back what we
    /// missed right after the welcome, and without the time of the
    /// original those lines look like new ones.
    public static let quietAfterWelcome: TimeInterval = 10
    /// How old, in seconds, a message with a time of its own may be and
    /// still count as said just now.
    public static let oldestLive: TimeInterval = 60

    /// - Parameters:
    ///   - hasKeyword: Whether one of the user's keywords stands in the
    ///     message. Such a message notifies whatever `scope` says and
    ///     also while the app is in front: the user asked to hear of it.
    ///   - appIsActive: Whether the app is the one in front. The user is
    ///     looking at it then, and the unread counts do the telling.
    ///   - now: The time now, to tell how old the message is.
    public static func shouldNotify(
        _ message: IncomingMessage,
        scope: NotificationScope,
        hasKeyword: Bool = false,
        appIsActive: Bool,
        now: Date
    ) -> Bool {
        if !hasKeyword {
            guard !appIsActive else { return false }
            switch scope {
            case .off:
                return false
            case .mentionsAndPrivate:
                guard message.mentionsUs || !message.isChannel else { return false }
            case .all:
                break
            }
        }
        if let sentAt = message.sentAt {
            // The server says when it was said: a playback shows its age.
            return now.timeIntervalSince(sentAt) <= oldestLive
        }
        guard let sinceWelcome = message.secondsSinceWelcome else { return false }
        return sinceWelcome >= quietAfterWelcome
    }
}
