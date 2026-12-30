import Foundation
import SquircleSession
import Testing

/// Addresses in what other people write. Whoever writes them may want a
/// click to do something else than it looks like.
@Suite struct LinkTests {
    private func found(_ text: String) -> [String] {
        Links.find(in: text).map { String(text[$0.range]) }
    }

    @Test(arguments: [
        ("see https://example.com/a?b=c#d now", "https://example.com/a?b=c#d"),
        ("http://example.com", "http://example.com"),
        ("HTTPS://Example.com/A", "HTTPS://Example.com/A"),
        ("https://example.com:8443/x", "https://example.com:8443/x"),
        ("https://example.com.", "https://example.com"),
        ("(see https://example.com/a)", "https://example.com/a"),
        ("https://example.org/wiki/Rust_(game)", "https://example.org/wiki/Rust_(game)"),
        ("<https://example.com/a>, ok", "https://example.com/a"),
        ("「https://example.com/a」です", "https://example.com/a"),
        ("https://example.com、次", "https://example.com"),
        ("https://example.com/a?!", "https://example.com/a"),
        ("https://example.com/%E6%97%A5", "https://example.com/%E6%97%A5"),
        ("http://192.0.2.1/", "http://192.0.2.1/"),
        ("URL:https://example.com/", "https://example.com/"),
        ("見てhttps://example.com/。", "https://example.com/"),
        ("https://example.com。", "https://example.com"),
        ("https://example.com: yes", "https://example.com"),
        ("https://example.com?q=1", "https://example.com?q=1"),
        ("**https://example.com/a**", "https://example.com/a"),
        ("https://xn--exmple-cua.com/", "https://xn--exmple-cua.com/"),
    ])
    func isFound(_ text: String, _ link: String) {
        #expect(found(text) == [link])
    }

    @Test func severalAreFound() {
        #expect(found("http://a.example/1 and https://b.example/2,http://c.example")
            == ["http://a.example/1", "https://b.example/2,http://c.example"])
    }

    /// Only pages on the web. Anything else would hand what a stranger
    /// wrote to some other app on this Mac.
    @Test(arguments: [
        "file:///etc/passwd", "javascript:alert(1)", "ftp://example.com/", "ssh://example.com",
        "x-apple.systempreferences:com.apple.preference.security", "tel:123", "mailto:a@example.com",
        "smb://example.com/share", "data:text/html,hello", "irc://example.com/a", "vnc://example.com",
        "xhttps://example.com", "x+https://example.com",
    ])
    func otherSchemesAreNoLinks(_ text: String) {
        #expect(found(text).isEmpty)
    }

    /// What reads like one place and leads to another.
    @Test(arguments: [
        "https://example.com@evil.example/", "https://example.com:80@evil.example/",
        "https://user:pw@example.com/", "https://ex\u{430}mple.com/", "https://example.com\u{2044}evil.example/",
        "https://example.com\u{FF0F}.evil.example/", "https://exam\u{200B}ple.com/",
        "https://example\u{3002}com/", "https://example.com\u{2024}evil.example/",
        "https://example.com\\@evil.example/", "https://example.com%2F@evil.example/",
        "https://example.com%2eevil.example/", "https:///example.com", "https://", "https://.",
        "https://-/", "https://example..com/", "https://example.com:99999/", "https://example.com:/",
        "https://exam\u{03}ple.com/", "https:example.com", "https:/example.com", "https://a_b.example.com/",
        "https://example.comを見て", "http://2130706433/", "http://0x7f.1/", "http://127.1/",
        "http://0177.0.0.1/", "https://example.com./", "https://example.com/a\u{301}",
    ])
    func misleadingOnesAreNoLinks(_ text: String) {
        #expect(found(text).isEmpty, "\(found(text))")
    }

    /// The link is the text, letter for letter, wherever it is cut.
    @Test func whatIsShownIsWhatIsOpened() {
        let texts = [
            "https://example.com/a\u{202E}gpj.exe", "https://example.com/日本語", "https://example.com/a|b",
            "https://example.com/100%", "https://example.com/a[1]", "https://example.com/a^b{c}",
            "HTTP://EXAMPLE.com/%zz", "https://example.com/a\u{200D}b", "https://example.com/../x",
            "https://example.com//evil.example/", "https://example.com/?u=https://evil.example/@",
        ]
        for text in texts {
            for link in Links.find(in: text) {
                #expect(link.url.absoluteString == String(text[link.range]))
                #expect(link.url.host()?.lowercased() == "example.com")
                #expect(link.url.user() == nil)
            }
        }
        #expect(found("https://example.com/日本語") == ["https://example.com/"])
    }

    @Test func aVeryLongOneIsNoLink() {
        #expect(found("https://example.com/" + String(repeating: "a", count: 5000)).isEmpty)
    }

    /// Whatever a server sends, looking for links must not take long.
    @Test func manyBeginningsAreLookedThroughQuickly() {
        let began = ContinuousClock.now
        for piece in ["https://", "https://a", "http://a/((((", "://", "https://a.example/)))))"] {
            _ = Links.find(in: String(repeating: piece, count: 20_000))
        }
        #expect(ContinuousClock.now - began < .seconds(3))
    }

    @Test func shownTextKeepsItsWords() {
        let shown = Links.linked("<bob> https://example.com/ **no** [x](https://evil.example)")
        #expect(String(shown.characters) == "<bob> https://example.com/ **no** [x](https://evil.example)")
        #expect(shown.runs.compactMap(\.link).map(\.absoluteString)
            == ["https://example.com/", "https://evil.example"])
        #expect(Links.linked("nothing here").runs.allSatisfy { $0.link == nil })
    }

    @Test func onlyPagesOnTheWebMayBeOpened() throws {
        #expect(Links.mayOpen(try #require(URL(string: "https://example.com/"))))
        for other in ["file:///etc/passwd", "ftp://example.com", "javascript:alert(1)", "https://a@b.example"] {
            #expect(!Links.mayOpen(try #require(URL(string: other))), "\(other)")
        }
    }
}
