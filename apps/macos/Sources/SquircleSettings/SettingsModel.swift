import Foundation
import Observation

/// The app-wide settings as the views see them: read at the start, saved
/// with every change.
@MainActor
@Observable
public final class SettingsModel {
    /// What is in force now. Change it through `update`.
    public private(set) var settings: AppSettings

    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let preferredLanguages: [String]

    /// - Parameters:
    ///   - store: Where the settings are kept. Tests pass one in memory.
    ///   - preferredLanguages: The user's languages, the most wanted
    ///     first. Used when the language is left to the system.
    public init(
        store: SettingsStore = .userDefaults(),
        preferredLanguages: [String] = Locale.preferredLanguages
    ) {
        self.store = store
        self.preferredLanguages = preferredLanguages
        // What cannot be read at all is treated as nothing saved. It is
        // not overwritten until the user changes something.
        if let data = store.load(),
           let saved = try? JSONDecoder().decode(AppSettings.self, from: data)
        {
            settings = saved
        } else {
            settings = AppSettings()
        }
    }

    /// The language to show texts in.
    public var language: Language {
        settings.language.resolved(preferredLanguages: preferredLanguages)
    }

    /// The app's texts in that language.
    public var strings: Strings {
        Strings(language: language)
    }

    /// Changes the settings and saves them. Values out of range are
    /// brought back into it. Nothing is written when nothing changes.
    public func update(_ change: (inout AppSettings) -> Void) {
        var changed = settings
        change(&changed)
        changed = changed.normalized()
        guard changed != settings else { return }
        settings = changed
        if let data = try? JSONEncoder().encode(changed) {
            store.save(data)
        }
    }

    /// Goes back to the settings of a first start.
    public func reset() {
        update { $0 = AppSettings() }
    }
}
