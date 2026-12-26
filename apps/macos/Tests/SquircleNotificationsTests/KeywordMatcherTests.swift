import SquircleNotifications
import Testing

@Suite struct KeywordMatcherTests {
    @Test func aKeywordIsFoundAnywhereInTheText() {
        #expect(KeywordMatcher.firstMatch(of: ["deploy"], in: "we redeployed it") == "deploy")
        #expect(KeywordMatcher.firstMatch(of: ["deploy"], in: "nothing here") == nil)
    }

    @Test func theLetterCaseDoesNotMatter() {
        #expect(KeywordMatcher.firstMatch(of: ["Squircle"], in: "SQUIRCLE is out") == "Squircle")
        #expect(KeywordMatcher.firstMatch(of: ["RUST"], in: "i like rust") == "RUST")
    }

    @Test func japaneseIsFoundWithoutSpacesAroundIt() {
        #expect(KeywordMatcher.firstMatch(of: ["障害"], in: "サーバーで障害が起きています") == "障害")
        #expect(KeywordMatcher.firstMatch(of: ["障害"], in: "何も起きていません") == nil)
    }

    @Test func fullAndHalfWidthFormsAreTheSame() {
        #expect(KeywordMatcher.firstMatch(of: ["irc"], in: "ＩＲＣの話") == "irc")
        #expect(KeywordMatcher.firstMatch(of: ["サーバー"], in: "ｻｰﾊﾞｰが落ちた") == "サーバー")
    }

    @Test func theFirstRegisteredKeywordThatIsFoundIsGiven() {
        let keywords = ["alpha", "beta", "gamma"]
        #expect(KeywordMatcher.firstMatch(of: keywords, in: "gamma then beta") == "beta")
    }

    @Test func withoutKeywordsNothingIsFound() {
        #expect(KeywordMatcher.firstMatch(of: [], in: "anything") == nil)
        // An empty keyword would be found in every text.
        #expect(KeywordMatcher.firstMatch(of: ["", "  "], in: "anything  at all") == nil)
    }
}
