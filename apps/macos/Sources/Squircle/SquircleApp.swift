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
    @State private var settings: SettingsModel

    init() {
        let storage = FileServerStorage.standard()
        EarlierData.adopt(into: storage)
        let workspace = Workspace(
            servers: ServerList(storage: storage, vault: KeychainVault())
        )
        _workspace = State(initialValue: workspace)
        _desk = State(initialValue: CommandDesk(workspace: workspace))
        // After the earlier choices were copied, so that it reads them.
        _settings = State(initialValue: SettingsModel())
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

/// What versions that did not run in the App Sandbox saved. In the sandbox
/// macOS gives the app a home folder of its own, so the saved servers and
/// the settings are copied from the user's real one, once. The bundle is
/// allowed to read just these two places there (Bundle/Squircle.entitlements).
/// The passwords are in the keychain, which is the same one as before.
enum EarlierData {
    /// The user's home folder as the system knows it, which in the
    /// sandbox is not the one the app is told about.
    private static var realHome: URL? {
        guard let entry = getpwuid(getuid()), let folder = entry.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: folder), isDirectory: true)
    }

    private static var sandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    /// Call before the settings and the servers are read.
    static func adopt(into storage: FileServerStorage) {
        guard sandboxed, let home = realHome else { return }
        // A failure leaves the list empty, as on a first run; the earlier
        // file is untouched either way.
        _ = try? storage.adopt(from: FileServerStorage.earlier(home: home))
        if let bundle = Bundle.main.bundleIdentifier {
            EarlierDefaults.adopt(from: EarlierDefaults.file(home: home, bundle: bundle), into: .standard)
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
