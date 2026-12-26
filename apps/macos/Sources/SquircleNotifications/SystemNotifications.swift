import Foundation
import UserNotifications

/// Hands notifications to macOS and hears about the ones the user clicks.
///
/// macOS ties notifications to an app bundle: asking for its notification
/// centre from a bare program, as `swift run` starts one, ends the
/// program. So this exists only inside a bundle; see `isAvailable`.
public final class SystemNotifications: NSObject, UNUserNotificationCenterDelegate, Sendable {
    /// Whether the program runs from an app bundle with an identifier.
    public static var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    private static let serverKey = "server"
    private static let pageKey = "page"

    private let open: @MainActor @Sendable (UUID, String) -> Void

    /// Returns `nil` outside an app bundle.
    ///
    /// - Parameter open: Called on the main actor with the server and the
    ///   page of a notification the user clicked.
    public init?(open: @escaping @MainActor @Sendable (UUID, String) -> Void) {
        guard Self.isAvailable else { return nil }
        self.open = open
        super.init()
        // The centre does not keep its delegate alive: whoever made this
        // object has to.
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asks the user, the first time, whether notifications are allowed.
    /// macOS remembers the answer and does not ask again.
    public func askPermission() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Shows a notification. Nothing happens when the user does not allow
    /// them. Asks first, which shows the question only if it was never
    /// answered: notifications may have been switched on in the app's
    /// settings after it started.
    public func post(_ notification: MessageNotification) {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard granted else { return }
                UNUserNotificationCenter.current()
                    .add(Self.request(for: notification)) { _ in }
            }
    }

    private static func request(for notification: MessageNotification) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.threadIdentifier = notification.id
        content.userInfo = [
            serverKey: notification.server.uuidString,
            pageKey: notification.page,
        ]
        if notification.playsSound {
            content.sound = .default
        }
        // No trigger: now.
        return UNNotificationRequest(identifier: notification.id, content: content, trigger: nil)
    }

    // UNUserNotificationCenterDelegate. A notification arrives while the
    // app is in front. Without this macOS shows and plays nothing then.
    // Only a message with one of the user's keywords is posted while the
    // app is in front (see `NotificationPolicy`), and that one is to be
    // seen and heard.
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    // UNUserNotificationCenterDelegate. The user clicked a notification.
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        if let id = info[Self.serverKey] as? String,
           let server = UUID(uuidString: id),
           let page = info[Self.pageKey] as? String {
            let open = self.open
            Task { @MainActor in open(server, page) }
        }
        completionHandler()
    }
}
