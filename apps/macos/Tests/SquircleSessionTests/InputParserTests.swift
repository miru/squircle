import SquircleSession
import Testing

@Suite struct InputParserTests {
    @Test func emptyInputIsNothing() {
        #expect(InputParser.parse("", target: "#rust") == nil)
        #expect(InputParser.parse("   \n", target: "#rust") == nil)
        #expect(InputParser.parse("/", target: "#rust") == nil)
        #expect(InputParser.parse("/   ", target: "#rust") == nil)
    }

    @Test func plainTextGoesToTheTarget() {
        #expect(
            InputParser.parse("hello there", target: "#rust")
                == .message(target: "#rust", text: "hello there")
        )
        // Spaces inside the text are the user's; only the ends are trimmed.
        #expect(
            InputParser.parse("  a  b  ", target: " #rust ")
                == .message(target: "#rust", text: "a  b")
        )
    }

    @Test func plainTextWithoutATargetIsReported() {
        #expect(InputParser.parse("hello", target: "") == .missingTarget)
        #expect(InputParser.parse("hello", target: "  ") == .missingTarget)
    }

    @Test func aSlashSendsTheRestAsACommand() {
        #expect(InputParser.parse("/join #rust", target: "") == .raw("join #rust"))
        #expect(InputParser.parse("  /whois bob  ", target: "#rust") == .raw("whois bob"))
    }

    @Test func twoSlashesSendTextThatStartsWithASlash() {
        #expect(
            InputParser.parse("//etc/hosts is a file", target: "#rust")
                == .message(target: "#rust", text: "/etc/hosts is a file")
        )
        #expect(InputParser.parse("//x", target: "") == .missingTarget)
    }
}
