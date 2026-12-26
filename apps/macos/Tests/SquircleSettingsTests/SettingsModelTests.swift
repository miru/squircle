import Foundation
import SquircleSettings
import Testing

/// Storage that lives only as long as a test.
@MainActor
final class MemoryStorage {
    var data: Data?
    var saves = 0

    var store: SettingsStore {
        SettingsStore(
            load: { self.data },
            save: { data in
                self.data = data
                self.saves += 1
            }
        )
    }
}

@MainActor
@Suite struct SettingsModelTests {
    @Test func startsFromDefaultsWhenNothingWasSaved() {
        let storage = MemoryStorage()
        let model = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        #expect(model.settings == AppSettings())
        // Reading does not write.
        #expect(storage.saves == 0)
    }

    @Test func aChangeIsSavedAndReadBackByTheNextStart() {
        let storage = MemoryStorage()
        let first = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        first.update { $0.theme = .forest }
        first.update { $0.chatFontSize = 16 }
        #expect(storage.saves == 2)

        let second = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        #expect(second.settings.theme == .forest)
        #expect(second.settings.chatFontSize == 16)
    }

    @Test func nothingIsWrittenWhenNothingChanges() {
        let storage = MemoryStorage()
        let model = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        model.update { $0.theme = .system }
        model.update { _ in }
        #expect(storage.saves == 0)
    }

    @Test func changesAreKeptWithinRange() {
        let storage = MemoryStorage()
        let model = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        model.update { $0.chatFontSize = 1000 }
        #expect(model.settings.chatFontSize == AppSettings.fontSizeRange.upperBound)
        model.update { $0.chatFont = .named("") }
        #expect(model.settings.chatFont == .systemMonospaced)
    }

    @Test func damagedStorageMeansDefaults() {
        let storage = MemoryStorage()
        storage.data = Data("not json".utf8)
        let model = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        #expect(model.settings == AppSettings())
        // What could not be read is left alone until something changes.
        #expect(storage.saves == 0)
        #expect(storage.data == Data("not json".utf8))
    }

    @Test func resetGoesBackToDefaultsAndSaves() {
        let storage = MemoryStorage()
        let model = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        model.update {
            $0.theme = .sakura
            $0.language = .japanese
        }
        model.reset()
        #expect(model.settings == AppSettings())
        let next = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        #expect(next.settings == AppSettings())
    }

    @Test func theLanguageFollowsTheChoiceAtOnce() {
        let storage = MemoryStorage()
        let model = SettingsModel(store: storage.store, preferredLanguages: ["ja-JP"])
        #expect(model.language == .japanese)
        #expect(model.strings(.connect) == Strings(language: .japanese)(.connect))
        model.update { $0.language = .english }
        #expect(model.language == .english)
        #expect(model.strings(.connect) == Strings(language: .english)(.connect))
    }

    @Test func savesThroughUserDefaults() throws {
        let suite = "squircle.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = SettingsModel(
            store: .userDefaults(defaults), preferredLanguages: ["en-US"]
        )
        first.update { $0.appearance = .dark }
        #expect(defaults.data(forKey: SettingsStore.defaultsKey) != nil)

        let second = SettingsModel(
            store: .userDefaults(defaults), preferredLanguages: ["en-US"]
        )
        #expect(second.settings.appearance == .dark)
    }
}
