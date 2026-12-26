import AppKit
import SquircleSession
import SquircleUI
import SwiftUI

@main
struct SquircleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = ConnectionModel()

    var body: some Scene {
        // One connection, so one window.
        Window("Squircle", id: "main") {
            RootView(model: model)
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
