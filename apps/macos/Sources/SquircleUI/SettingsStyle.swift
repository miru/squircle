import AppKit
import SquircleSettings
import SwiftUI

extension View {
    /// Makes the app-wide settings known to the views inside and applies
    /// what holds for a whole window: the language, the accent colour and
    /// light or dark.
    public func squircleSettings(_ settings: SettingsModel) -> some View {
        modifier(SettingsApplier(settings: settings))
    }
}

private struct SettingsApplier: ViewModifier {
    let settings: SettingsModel

    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .environment(settings)
            .environment(\.locale, Locale(identifier: settings.language.rawValue))
            .tint(ThemeColors(theme: settings.settings.theme, scheme: scheme).accent)
            .onChange(of: settings.settings.appearance, initial: true) { _, appearance in
                // Set on the app and not on a view, so that every window,
                // its title bar included, changes together. `nil` follows
                // macOS.
                NSApplication.shared.appearance = appearance.nsAppearance
            }
    }
}

extension Appearance {
    fileprivate var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// The colours a conversation is drawn in.
struct ThemeColors {
    /// Behind the conversation. `nil` leaves it to the system.
    let background: Color?
    let text: Color
    let secondaryText: Color
    let error: Color
    /// For controls. `nil` is the user's accent colour.
    let accent: Color?

    init(theme: ThemeID, scheme: ColorScheme) {
        if let palette = theme.palette(dark: scheme == .dark) {
            background = Color(palette.background)
            text = Color(palette.text)
            secondaryText = Color(palette.secondaryText)
            error = Color(palette.error)
            accent = Color(palette.accent)
        } else {
            background = nil
            text = .primary
            secondaryText = .secondary
            error = .red
            accent = nil
        }
    }
}

extension Color {
    init(_ rgb: RGB) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
    }
}

extension AppSettings {
    /// The font of conversations.
    var chatSwiftUIFont: Font {
        switch chatFont {
        case .systemMonospaced: .system(size: chatFontSize, design: .monospaced)
        case .system: .system(size: chatFontSize)
        case .named(let name): .custom(name, fixedSize: chatFontSize)
        }
    }
}
