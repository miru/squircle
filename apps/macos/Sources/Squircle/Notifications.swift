import AppKit
import SquircleNotifications
import SquircleSession
import SquircleSettings
import SquircleWorkspace

/// Ties what the connections hear to the notifications of macOS.
@MainActor
final class AppNotifications {
    static let shared = AppNotifications()

    private var system: SystemNotifications?
    private var notifier: MessageNotifier?

    /// Starts notifying. Does this once, however often it is called.
    /// Started with `swift run` there is no app bundle, and nothing is
    /// set up: macOS has no notifications for such a program.
    func start(workspace: Workspace, settings: SettingsModel) {
        guard notifier == nil else { return }
        guard let system = SystemNotifications(open: { [weak workspace] server, page in
            NSApplication.shared.activate()
            guard let session = workspace?.sessions[server] else { return }
            workspace?.select(Workspace.Place(server: server, buffer: session.pageID(for: page)))
        }) else { return }
        self.system = system

        let notifier = MessageNotifier(
            scope: { settings.settings.notifications },
            keywords: { settings.settings.keywords },
            appIsActive: { NSApplication.shared.isActive },
            serverName: { [weak workspace] in workspace?.servers.profile($0)?.displayName },
            post: { system.post($0) }
        )
        self.notifier = notifier
        workspace.onMessage = { notifier.received($1, on: $0) }

        if settings.settings.notifications != .off {
            system.askPermission()
        }
    }
}
