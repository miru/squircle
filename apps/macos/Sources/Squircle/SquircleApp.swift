import AppKit
import SquircleServers
import SquircleSettings
import SquircleUI
import SquircleWorkspace
import SwiftUI

@main
struct SquircleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    /// The saved servers, read from the user's Library, their passwords
    /// in the keychain, and a connection for each.
    @State private var workspace = Workspace(
        servers: ServerList(storage: FileServerStorage.standard(), vault: KeychainVault())
    )
    /// What holds for the whole app. Read from the user's defaults.
    @State private var settings = SettingsModel()

    var body: some Scene {
        // One window for every server.
        Window("Squircle", id: "main") {
            RootView(workspace: workspace)
                .squircleSettings(settings)
                .task { AppNotifications.shared.start(workspace: workspace, settings: settings) }
        }
        // Opened from the app menu, or with Command-comma.
        Settings {
            SettingsView()
                .squircleSettings(settings)
        }
    }
}

/// Started with `swift run`, the program is not an app bundle, and macOS
/// would treat it as a background tool: no Dock icon and no keyboard
/// focus. Saying that it is a regular app makes its window usable.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
