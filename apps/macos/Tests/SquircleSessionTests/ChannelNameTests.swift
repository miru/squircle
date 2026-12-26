import SquircleSession
import Testing

@Suite struct ChannelNameTests {
    @Test func aNameWithItsSignIsKeptAsTyped() {
        #expect(ChannelName.normalized("#rust") == "#rust")
        #expect(ChannelName.normalized("&local") == "&local")
        #expect(ChannelName.normalized("+plain") == "+plain")
        #expect(ChannelName.normalized("!12345safe") == "!12345safe")
        // As Japanese networks write them, and in Japanese.
        #expect(ChannelName.normalized("#name:*.jp") == "#name:*.jp")
        #expect(ChannelName.normalized("#雑談") == "#雑談")
        #expect(ChannelName.normalized("#Rust") == "#Rust")
    }

    @Test func aNameWithoutASignGetsOne() {
        #expect(ChannelName.normalized("rust") == "#rust")
        #expect(ChannelName.normalized("雑談:*.jp") == "#雑談:*.jp")
    }

    @Test func theSpaceAroundANameIsDropped() {
        #expect(ChannelName.normalized("  #rust \n") == "#rust")
    }

    @Test func theWideSignOfAJapaneseKeyboardIsRead() {
        #expect(ChannelName.normalized("＃雑談") == "#雑談")
    }

    @Test func whatCannotBeAChannelIsRefused() {
        #expect(ChannelName.normalized("") == nil)
        #expect(ChannelName.normalized("   ") == nil)
        #expect(ChannelName.normalized("#") == nil)
        #expect(ChannelName.normalized("＃") == nil)
        // A name cannot hold a space, a comma, or a control character;
        // sent as typed, these would name other channels or other commands.
        #expect(ChannelName.normalized("#two words") == nil)
        #expect(ChannelName.normalized("#one,#two") == nil)
        #expect(ChannelName.normalized("#bell\u{7}") == nil)
        #expect(ChannelName.normalized("#line\r\nQUIT") == nil)
        #expect(ChannelName.normalized("#wide\u{3000}space") == nil)
    }
}
