import Foundation

/// A colour in sRGB, each part from 0 to 1.
public struct RGB: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    /// - Parameter hex: The colour as `0xRRGGBB`.
    public init(hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    /// How bright the colour is, from 0 (black) to 1 (white), as WCAG 2
    /// defines it.
    public var relativeLuminance: Double {
        func linear(_ part: Double) -> Double {
            part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// The contrast between two colours, from 1 (the same) to 21 (black
    /// on white), as WCAG 2 defines it.
    public func contrast(with other: RGB) -> Double {
        let lighter = max(relativeLuminance, other.relativeLuminance)
        let darker = min(relativeLuminance, other.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

/// The colours of one theme, for light or for dark.
public struct Palette: Equatable, Sendable {
    /// Behind a conversation.
    public let background: RGB
    /// What was said.
    public let text: RGB
    /// What happened: joins, topics, notes from the app.
    public let secondaryText: RGB
    /// What went wrong.
    public let error: RGB
    /// Controls and the selection.
    public let accent: RGB

    public init(background: RGB, text: RGB, secondaryText: RGB, error: RGB, accent: RGB) {
        self.background = background
        self.text = text
        self.secondaryText = secondaryText
        self.error = error
        self.accent = accent
    }

    fileprivate init(
        _ background: UInt32, _ text: UInt32, _ secondary: UInt32, _ error: UInt32,
        _ accent: UInt32
    ) {
        self.init(
            background: RGB(hex: background),
            text: RGB(hex: text),
            secondaryText: RGB(hex: secondary),
            error: RGB(hex: error),
            accent: RGB(hex: accent)
        )
    }
}

/// A set of colours to choose from.
public enum ThemeID: String, Codable, CaseIterable, Sendable {
    /// The colours of macOS, including the user's accent colour.
    case system
    /// Warm, like paper.
    case paper
    /// Blue.
    case ocean
    /// Green.
    case forest
    /// Pink, like cherry blossoms.
    case sakura

    /// The theme's colours, or `nil` when they are left to the system.
    ///
    /// Every text colour keeps a contrast of at least 4.5 to 1 against
    /// the background; the tests check it.
    public func palette(dark: Bool) -> Palette? {
        switch (self, dark) {
        case (.system, _): return nil
        case (.paper, false): return Palette(0xFAF6EE, 0x2B2620, 0x6F6557, 0xB3261E, 0x9A5B13)
        case (.paper, true): return Palette(0x1F1C18, 0xEAE3D6, 0xA69C8C, 0xFF8A80, 0xE0A458)
        case (.ocean, false): return Palette(0xF3F8FC, 0x16283A, 0x52677B, 0xB3261E, 0x0B6BB5)
        case (.ocean, true): return Palette(0x0F1B26, 0xDCE8F2, 0x8FA3B5, 0xFF8A80, 0x5AB0F2)
        case (.forest, false): return Palette(0xF4F8F1, 0x1D2B1F, 0x566A58, 0xB3261E, 0x2E7D32)
        case (.forest, true): return Palette(0x121A14, 0xDDE8DC, 0x91A593, 0xFF8A80, 0x7CC77F)
        case (.sakura, false): return Palette(0xFDF5F7, 0x33222A, 0x7A5F6A, 0xB3261E, 0xB83B6E)
        case (.sakura, true): return Palette(0x211820, 0xF0E1E7, 0xB39AA5, 0xFF8A80, 0xF08DB3)
        }
    }
}
