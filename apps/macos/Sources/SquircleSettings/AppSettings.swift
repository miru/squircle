import Foundation

/// What the user has chosen for the whole app, whatever the server.
///
/// Reading is forgiving: a value that is missing or cannot be understood
/// falls back to its default on its own, so that settings saved by an
/// older or a newer version never stop the app from starting.
public struct AppSettings: Equatable, Sendable, Codable {
    /// The sizes, in points, the text of a conversation can have.
    public static let fontSizeRange: ClosedRange<Double> = 9...36
    /// The space, in points, that can be put between lines.
    public static let lineSpacingRange: ClosedRange<Double> = 0...12

    /// The language of the app's own texts.
    public var language: LanguageChoice = .system
    /// Light or dark.
    public var appearance: Appearance = .system
    /// The colours.
    public var theme: ThemeID = .system
    /// The font of conversations and of the field to type into.
    public var chatFont: FontFamily = .systemMonospaced
    /// Its size in points.
    public var chatFontSize: Double = 13
    /// Extra space between lines, in points.
    public var lineSpacing: Double = 2
    /// Which messages notify while the app is not in front.
    public var notifications: NotificationScope = .all

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case language, appearance, theme, chatFont, chatFontSize, lineSpacing, notifications
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        language = (try? values.decodeIfPresent(LanguageChoice.self, forKey: .language))
            ?? defaults.language
        appearance = (try? values.decodeIfPresent(Appearance.self, forKey: .appearance))
            ?? defaults.appearance
        theme = (try? values.decodeIfPresent(ThemeID.self, forKey: .theme)) ?? defaults.theme
        chatFont = (try? values.decodeIfPresent(FontFamily.self, forKey: .chatFont))
            ?? defaults.chatFont
        chatFontSize = (try? values.decodeIfPresent(Double.self, forKey: .chatFontSize))
            ?? defaults.chatFontSize
        lineSpacing = (try? values.decodeIfPresent(Double.self, forKey: .lineSpacing))
            ?? defaults.lineSpacing
        notifications = (try? values.decodeIfPresent(NotificationScope.self, forKey: .notifications))
            ?? defaults.notifications
        self = normalized()
    }

    /// The same settings with every value brought to something usable.
    public func normalized() -> AppSettings {
        let defaults = AppSettings()
        var result = self
        result.chatFont = chatFont.normalized()
        result.chatFontSize = Self.clamp(
            chatFontSize, to: Self.fontSizeRange, otherwise: defaults.chatFontSize
        )
        result.lineSpacing = Self.clamp(
            lineSpacing, to: Self.lineSpacingRange, otherwise: defaults.lineSpacing
        )
        return result
    }

    private static func clamp(
        _ value: Double, to range: ClosedRange<Double>, otherwise fallback: Double
    ) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Which messages notify while the app is not in front.
public enum NotificationScope: String, Codable, CaseIterable, Sendable {
    /// Everything said in a channel or to us.
    case all
    /// What is said to us alone, and what names us in a channel.
    case mentionsAndPrivate
    /// Nothing.
    case off
}

/// Light or dark.
public enum Appearance: String, Codable, CaseIterable, Sendable {
    /// As macOS is set.
    case system
    case light
    case dark
}

/// A font, by the name of its family.
public enum FontFamily: Hashable, Sendable {
    /// The system's font with letters of equal width. Nicknames and
    /// messages line up in it.
    case systemMonospaced
    /// The system's usual font.
    case system
    /// An installed font. When it is missing, the system's font is used.
    case named(String)

    private static let namePrefix = "name:"

    /// Reads what `storageValue` gave. Anything else is the default.
    public init(storageValue: String) {
        switch storageValue {
        case "system-monospaced":
            self = .systemMonospaced
        case "system":
            self = .system
        default:
            if storageValue.hasPrefix(Self.namePrefix) {
                let name = String(storageValue.dropFirst(Self.namePrefix.count))
                self = FontFamily.named(name).normalized()
            } else {
                self = .systemMonospaced
            }
        }
    }

    /// One string that says which font this is.
    public var storageValue: String {
        switch self {
        case .systemMonospaced: "system-monospaced"
        case .system: "system"
        case .named(let name): Self.namePrefix + name
        }
    }

    /// A family without a name is the default.
    public func normalized() -> FontFamily {
        if case .named(let name) = self,
           name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return .systemMonospaced
        }
        return self
    }
}

extension FontFamily: Codable {
    public init(from decoder: any Decoder) throws {
        self.init(storageValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageValue)
    }
}
