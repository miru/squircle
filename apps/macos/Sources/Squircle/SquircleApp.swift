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
    @State private var workspace: Workspace
    /// Gives the commands chosen in menus.
    @State private var desk: CommandDesk
    /// What holds for the whole app. Read from the user's defaults.
    @State private var settings = SettingsModel()

    init() {
        let workspace = Workspace(
            servers: ServerList(storage: FileServerStorage.standard(), vault: KeychainVault())
        )
        _workspace = State(initialValue: workspace)
        _desk = State(initialValue: CommandDesk(workspace: workspace))
    }

    var body: some Scene {
        // One window for every server.
        Window("Squircle", id: "main") {
            RootView(desk: desk)
                .squircleSettings(settings)
                .task {
                    let workspace = workspace
                    AppDelegate.leaveServers = { [weak workspace] in workspace?.disconnectAll() ?? 0 }
                    AppNotifications.shared.start(workspace: workspace, settings: settings)
                }
        }
        .commands { SquircleCommands(desk: desk, settings: settings) }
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

    /// Leaves every server, and says how many connections were asked to
    /// end. Set once the window is there.
    @MainActor static var leaveServers: (@MainActor () -> Int)?
    /// How long the app stays, when it ends, to let the goodbyes go out.
    private static let timeToLeave: TimeInterval = 0.4

    /// Says goodbye to the servers, so that the others see us leave
    /// rather than a connection that broke. The core sends on a thread of
    /// its own; this one only has to stay out of its way for a moment.
    func applicationWillTerminate(_ notification: Notification) {
        if let leave = Self.leaveServers, leave() > 0 {
            Thread.sleep(forTimeInterval: Self.timeToLeave)
        }
    }
}
