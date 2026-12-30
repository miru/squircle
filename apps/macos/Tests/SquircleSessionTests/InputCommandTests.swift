import SquircleSession
import Testing

/// The commands the app reads itself, instead of sending them as typed.
@Suite struct InputCommandTests {
    @Test func meSaysAnActionOnThePageBeingRead() {
        #expect(
            InputParser.parse("/me waves  hello", target: "#rust")
                == .action(target: "#rust", text: "waves  hello")
        )
        #expect(InputParser.parse("/ME waves", target: "bob") == .action(target: "bob", text: "waves"))
    }

    @Test func meNeedsSomewhereToSayItAndSomethingToSay() {
        #expect(InputParser.parse("/me waves", target: "") == .missingTarget)
        #expect(InputParser.parse("/me", target: "#rust") == .usage("/me <action>"))
        #expect(InputParser.parse("/me   ", target: "#rust") == .usage("/me <action>"))
    }

    @Test func msgSendsWordsToSomeoneWithoutShowingThem() {
        #expect(
            InputParser.parse("/msg bob are you  there?", target: "#rust")
                == .quietMessage(target: "bob", text: "are you  there?")
        )
        #expect(
            InputParser.parse("/MSG #go hello", target: "")
                == .quietMessage(target: "#go", text: "hello")
        )
    }

    @Test func msgNeedsANameAndAMessage() {
        #expect(InputParser.parse("/msg", target: "#rust") == .usage("/msg <name> <message>"))
        #expect(InputParser.parse("/msg bob", target: "#rust") == .usage("/msg <name> <message>"))
        #expect(InputParser.parse("/msg bob   ", target: "#rust") == .usage("/msg <name> <message>"))
    }

    @Test func queryOpensAConversationAndMaySaySomething() {
        #expect(InputParser.parse("/query bob", target: "#rust") == .query(name: "bob", text: nil))
        #expect(
            InputParser.parse("/Query bob hello there", target: "")
                == .query(name: "bob", text: "hello there")
        )
    }

    @Test func queryNeedsAPersonsName() {
        #expect(InputParser.parse("/query", target: "#rust") == .usage("/query <nickname> [message]"))
        #expect(InputParser.parse("/query #go", target: "#rust") == .usage("/query <nickname> [message]"))
    }

    @Test func aCommandThatOnlyStartsLikeOneIsSentAsTyped() {
        #expect(InputParser.parse("/meow", target: "#rust") == .raw("meow"))
        #expect(InputParser.parse("/msgs bob hi", target: "#rust") == .raw("msgs bob hi"))
    }
}
