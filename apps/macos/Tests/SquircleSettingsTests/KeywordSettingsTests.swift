import Foundation
import SquircleSettings
import Testing

@Suite struct KeywordSettingsTests {
    @Test func thereAreNoKeywordsAtFirst() {
        #expect(AppSettings().keywords.isEmpty)
    }

    @Test func theKeywordsSurviveBeingSavedAndRead() throws {
        var settings = AppSettings()
        settings.keywords = ["deploy", "障害"]
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).keywords == ["deploy", "障害"])
    }

    @Test func whatAnOlderVersionSavedHasNoKeywords() throws {
        let data = Data(#"{"language":"ja"}"#.utf8)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).keywords.isEmpty)
    }

    @Test func keywordsThatCannotBeReadFallBackToNone() throws {
        let data = Data(#"{"keywords":"deploy","lineSpacing":3}"#.utf8)
        let read = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(read.keywords.isEmpty)
        #expect(read.lineSpacing == 3)
    }

    @Test func spaceAroundAKeywordIsDroppedAndEmptyOnesAreLeftOut() {
        var settings = AppSettings()
        settings.keywords = ["  deploy ", "", "   ", "new\nline", "two words"]
        #expect(settings.normalized().keywords == ["deploy", "new line", "two words"])
    }

    @Test func aKeywordIsKeptOnceWhateverTheLetterCaseOrWidth() {
        var settings = AppSettings()
        settings.keywords = ["Rust", "rust", "ＲＵＳＴ", "障害", "障害", "go"]
        #expect(settings.normalized().keywords == ["Rust", "障害", "go"])
    }

    @Test func theListAndEachKeywordHaveALongestSize() {
        var settings = AppSettings()
        settings.keywords = [String(repeating: "あ", count: 500)]
        #expect(settings.normalized().keywords.first?.count == AppSettings.longestKeyword)

        settings.keywords = (0..<1000).map { "word\($0)" }
        let kept = settings.normalized().keywords
        #expect(kept.count == AppSettings.mostKeywords)
        #expect(kept.first == "word0")
    }

    @Test func whatIsReadFromStorageIsTidiedToo() throws {
        let data = Data(#"{"keywords":[" deploy ","DEPLOY",""]}"#.utf8)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).keywords == ["deploy"])
    }

    @MainActor @Test func theModelSavesAnAddedKeywordAndIgnoresARepeat() {
        let storage = MemoryStorage()
        let model = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        model.update { $0.keywords.append("deploy") }
        model.update { $0.keywords.append(" Deploy ") }
        #expect(model.settings.keywords == ["deploy"])
        #expect(storage.saves == 1)

        let next = SettingsModel(store: storage.store, preferredLanguages: ["en-US"])
        #expect(next.settings.keywords == ["deploy"])
    }
}
