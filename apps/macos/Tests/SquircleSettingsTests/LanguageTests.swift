import SquircleSettings
import Testing

@Suite struct LanguageTests {
    @Test func followsTheFirstSystemLanguageWeHave() {
        #expect(Language.preferred(from: ["ja-JP", "en-US"]) == .japanese)
        #expect(Language.preferred(from: ["en-GB", "ja-JP"]) == .english)
        #expect(Language.preferred(from: ["fr-FR", "ja-JP", "en-US"]) == .japanese)
        #expect(Language.preferred(from: ["ja"]) == .japanese)
        #expect(Language.preferred(from: ["JA_jp"]) == .japanese)
    }

    @Test func fallsBackToEnglish() {
        #expect(Language.preferred(from: []) == .english)
        #expect(Language.preferred(from: ["fr-FR", "de"]) == .english)
        // Javanese is not Japanese.
        #expect(Language.preferred(from: ["jv-ID"]) == .english)
        #expect(Language.preferred(from: [""]) == .english)
    }

    @Test func aChosenLanguageWinsOverTheSystem() {
        #expect(LanguageChoice.system.resolved(preferredLanguages: ["ja-JP"]) == .japanese)
        #expect(LanguageChoice.system.resolved(preferredLanguages: ["en-US"]) == .english)
        #expect(LanguageChoice.english.resolved(preferredLanguages: ["ja-JP"]) == .english)
        #expect(LanguageChoice.japanese.resolved(preferredLanguages: ["en-US"]) == .japanese)
    }

    @Test func everyTextExistsInEveryLanguage() {
        for language in Language.allCases {
            let strings = Strings(language: language)
            for key in TextKey.allCases {
                #expect(!strings(key).isEmpty, "\(key) in \(language)")
            }
        }
    }

    @Test func japaneseIsNotEnglishLeftOver() {
        let english = Strings(language: .english)
        let japanese = Strings(language: .japanese)
        // The names of the languages are the same everywhere, so that a
        // reader who is lost can still find their own.
        let sameOnPurpose: Set<TextKey> = [.languageEnglish, .languageJapanese]
        for key in TextKey.allCases where !sameOnPurpose.contains(key) {
            #expect(english(key) != japanese(key), "\(key)")
        }
        for key in sameOnPurpose {
            #expect(english(key) == japanese(key), "\(key)")
        }
    }

    @Test func everyKnownRankHasANameInEveryLanguage() {
        let english = Strings(language: .english)
        let japanese = Strings(language: .japanese)
        for symbol in ["~", "&", "@", "%", "+"] {
            #expect(english.rankName(symbol)?.isEmpty == false, "\(symbol)")
            #expect(japanese.rankName(symbol)?.isEmpty == false, "\(symbol)")
            #expect(english.rankName(symbol) != japanese.rankName(symbol), "\(symbol)")
        }
        // The word Japanese IRC users know an operator by.
        #expect(japanese.rankName("@")?.contains("なると") == true)
        // No rank, and a symbol of a server's own, have no name.
        #expect(english.rankName("") == nil)
        #expect(japanese.rankName("!") == nil)
    }

    @Test func textsWithNamesKeepTheNames() {
        for language in Language.allCases {
            let strings = Strings(language: language)
            #expect(strings.messagePrompt(for: "#rust").contains("#rust"))
            #expect(strings.disconnected(reason: "timed out").contains("timed out"))
            #expect(strings.points(13).contains("13"))
            #expect(strings.addChannelTitle(server: "Cafe").contains("Cafe"))
            #expect(strings.channelNotSaved(reason: "disk full").contains("disk full"))
            #expect(strings.operators(count: 3).contains("3"))
        }
        #expect(Strings(language: .english).points(13.5).contains("13.5"))
    }
}
