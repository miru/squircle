import SquircleSession
import Testing

@Suite struct DisplayTextTests {
    @Test func ordinaryTextStaysAsItIs() {
        for text in [
            "",
            "hello there",
            "こんにちは　世界",
            "tab\there",
            // Bold, colour and reset: the page shows them as they came.
            "\u{2}bold\u{2} \u{3}4red\u{F}",
            // A family joined with zero-width joiners.
            "👨\u{200D}👩\u{200D}👧",
            // Text that runs from right to left by itself.
            "שלום עולם",
        ] {
            #expect(DisplayText.singleLine(text) == text, "\(text)")
        }
    }

    @Test func whatWouldStartANewLineBecomesASpace() {
        for breaker in ["\u{A}", "\u{B}", "\u{C}", "\u{D}", "\u{85}", "\u{2028}", "\u{2029}"] {
            let codes = breaker.unicodeScalars.map { String($0.value, radix: 16) }
            #expect(
                DisplayText.singleLine("one\(breaker)<carol> two") == "one <carol> two",
                "\(codes)"
            )
        }
        #expect(DisplayText.singleLine("a\r\nb") == "a  b")
    }

    @Test func charactersThatForceADirectionAreDropped() throws {
        let forcing: [UInt32] = Array(0x202A...0x202E) + Array(0x2066...0x2069)
        for value in forcing {
            let scalar = try #require(Unicode.Scalar(value))
            #expect(
                DisplayText.singleLine("ab\(Character(scalar))cd") == "abcd",
                "\(String(value, radix: 16))"
            )
        }
    }
}
