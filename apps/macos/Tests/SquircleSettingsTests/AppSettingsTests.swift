import Foundation
import SquircleSettings
import Testing

@Suite struct AppSettingsTests {
    @Test func startsFromDefaultsThatFollowTheSystem() {
        let settings = AppSettings()
        #expect(settings.language == .system)
        #expect(settings.appearance == .system)
        #expect(settings.theme == .system)
        #expect(settings.chatFont == .systemMonospaced)
        #expect(settings.chatFontSize == 13)
        #expect(settings.lineSpacing == 2)
    }

    @Test func survivesBeingSavedAndRead() throws {
        var settings = AppSettings()
        settings.language = .japanese
        settings.appearance = .dark
        settings.theme = .ocean
        settings.chatFont = .named("Osaka")
        settings.chatFontSize = 15
        settings.lineSpacing = 4

        let data = try JSONEncoder().encode(settings)
        let read = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(read == settings)
    }

    @Test func missingValuesFallBackToDefaults() throws {
        // What an older version saved: it knew only the language.
        let data = Data(#"{"language":"ja"}"#.utf8)
        let read = try JSONDecoder().decode(AppSettings.self, from: data)
        var expected = AppSettings()
        expected.language = .japanese
        #expect(read == expected)
    }

    @Test func valuesThatCannotBeReadFallBackOneByOne() throws {
        // What a newer version might save: a theme and a language this
        // version does not know. The rest is still used.
        let data = Data(
            #"{"language":"tlh","appearance":7,"theme":"neon","chatFont":12,"chatFontSize":"big","lineSpacing":3,"later":true}"#
                .utf8
        )
        let read = try JSONDecoder().decode(AppSettings.self, from: data)
        var expected = AppSettings()
        expected.lineSpacing = 3
        #expect(read == expected)
    }

    @Test func sizesAreKeptWithinWhatCanBeRead() throws {
        var settings = AppSettings()
        settings.chatFontSize = 400
        settings.lineSpacing = -3
        #expect(settings.normalized().chatFontSize == AppSettings.fontSizeRange.upperBound)
        #expect(settings.normalized().lineSpacing == AppSettings.lineSpacingRange.lowerBound)

        settings.chatFontSize = 1
        settings.lineSpacing = 99
        #expect(settings.normalized().chatFontSize == AppSettings.fontSizeRange.lowerBound)
        #expect(settings.normalized().lineSpacing == AppSettings.lineSpacingRange.upperBound)

        settings.chatFontSize = .nan
        settings.lineSpacing = .infinity
        #expect(settings.normalized().chatFontSize == AppSettings().chatFontSize)
        #expect(settings.normalized().lineSpacing == AppSettings().lineSpacing)

        // The same holds for what is read from storage.
        let data = Data(#"{"chatFontSize":1000,"lineSpacing":-1}"#.utf8)
        let read = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(read.chatFontSize == AppSettings.fontSizeRange.upperBound)
        #expect(read.lineSpacing == AppSettings.lineSpacingRange.lowerBound)
    }

    @Test func aFontIsStoredAsOneString() {
        #expect(FontFamily.systemMonospaced.storageValue == "system-monospaced")
        #expect(FontFamily.system.storageValue == "system")
        #expect(FontFamily.named("Hiragino Sans").storageValue == "name:Hiragino Sans")

        for font in [FontFamily.systemMonospaced, .system, .named("Osaka"), .named("name:odd")] {
            #expect(FontFamily(storageValue: font.storageValue) == font)
        }
        // A family without a name, or anything else, is the default.
        #expect(FontFamily(storageValue: "name:") == .systemMonospaced)
        #expect(FontFamily(storageValue: "name:   ") == .systemMonospaced)
        #expect(FontFamily(storageValue: "comic") == .systemMonospaced)
        #expect(FontFamily.named("  ").normalized() == .systemMonospaced)
    }
}
