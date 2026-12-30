import Foundation

/// Finds the addresses of web pages in text, so that they can be opened.
///
/// The text comes from other people, and whoever writes it may want a
/// click to do something else than it looks like. So a link is always the
/// text itself, letter for letter: no short form is completed and nothing
/// is decoded or corrected. What could be read as another address than it
/// is does not become a link at all, and can still be copied.
public enum Links {
    public struct Link: Equatable, Sendable {
        /// Where in the text it stands.
        public let range: Range<String.Index>
        public let url: URL
    }

    /// Longer ones are not made into links.
    private static let longest = 2048

    /// The text with its links.
    public static func linked(_ text: String) -> AttributedString {
        var shown = AttributedString()
        var done = text.startIndex
        for link in find(in: text) {
            shown += AttributedString(String(text[done..<link.range.lowerBound]))
            var words = AttributedString(String(text[link.range]))
            words.link = link.url
            shown += words
            done = link.range.upperBound
        }
        shown += AttributedString(String(text[done...]))
        return shown
    }

    /// Whether this is a page on the web. Everything else would be handed
    /// to some other app on this Mac.
    public static func mayOpen(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            && url.user() == nil && url.password() == nil && !(url.host() ?? "").isEmpty
    }

    public static func find(in text: String) -> [Link] {
        guard text.utf8.contains(UInt8(ascii: ":")) else { return [] }
        let indices = Array(text.unicodeScalars.indices) + [text.endIndex]
        let scalars = Array(text.unicodeScalars)
        var links: [Link] = []
        var at = 0
        while at < scalars.count {
            guard let slashes = schemeLength(scalars, at) else {
                at += 1
                continue
            }
            let start = at
            // Each step goes on from where the last one stopped, so that
            // no text is looked through twice.
            guard let host = endOfHost(scalars, start + slashes, resume: &at) else { continue }
            var end = host
            if end < scalars.count, ["/", "?", "#"].contains(scalars[end]) {
                while end < scalars.count, isAddressCharacter(scalars[end]) { end += 1 }
                at = end
                // Something that changes the look of the last letter.
                if end < scalars.count, joinsWhatIsBefore(scalars[end]) { continue }
                end = withoutPunctuation(scalars, host, end)
            }
            guard end - start <= longest else { continue }
            let range = indices[start]..<indices[end]
            let words = String(text[range])
            if let url = URL(string: words, encodingInvalidCharacters: false),
               url.absoluteString == words, mayOpen(url) {
                links.append(Link(range: range, url: url))
            }
        }
        return links
    }

    /// The length of `http://` or `https://` at this place.
    private static func schemeLength(_ scalars: [Unicode.Scalar], _ at: Int) -> Int? {
        guard scalars[at] == "h" || scalars[at] == "H" else { return nil }
        // Not the end of a longer word: that is another scheme.
        if at > 0, isLetterOrDigit(scalars[at - 1]) || ["+", "-", "."].contains(scalars[at - 1]) {
            return nil
        }
        for scheme in ["https://", "http://"] {
            let length = scheme.unicodeScalars.count
            guard at + length <= scalars.count else { continue }
            if zip(scheme.unicodeScalars, scalars[at...]).allSatisfy({ $0 == lowercased($1) }) {
                return length
            }
        }
        return nil
    }

    /// Where the name of the server, and its port, end. `nil` when they
    /// are not plainly that.
    private static func endOfHost(
        _ scalars: [Unicode.Scalar], _ start: Int, resume: inout Int
    ) -> Int? {
        var end = start
        while end < scalars.count,
              isLetterOrDigit(scalars[end]) || scalars[end] == "-" || scalars[end] == "." { end += 1 }
        resume = end
        var next = end
        if next < scalars.count, scalars[next] == ":" {
            next += 1
            while next < scalars.count, isDigit(scalars[next]) { next += 1 }
        }
        guard endsAddress(scalars, next) else { return nil }
        if next > end + 1 {
            guard next - end <= 6, let port = Int(text(scalars[(end + 1)..<next])),
                  (1...65535).contains(port), isHost(text(scalars[start..<end])) else { return nil }
            return next
        }
        // Dots and a colon here end a sentence, unless a path follows.
        var name = end
        while name > start, scalars[name - 1] == "." { name -= 1 }
        if name < next, next < scalars.count, ["/", "?", "#"].contains(scalars[next]) { return nil }
        return isHost(text(scalars[start..<name])) ? name : nil
    }

    private static func isHost(_ name: String) -> Bool {
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard !name.isEmpty, name.utf8.count <= 253, labels.allSatisfy({
            !$0.isEmpty && $0.utf8.count <= 63 && !$0.hasPrefix("-") && !$0.hasSuffix("-")
        }) else { return false }
        // A last part that is a number makes the whole an address, and
        // browsers read many ways of writing one. Only the usual is plain.
        let last = labels[labels.count - 1].lowercased()
        guard last.allSatisfy(\.isNumber) || last.hasPrefix("0x") else { return true }
        return labels.count == 4 && labels.allSatisfy { part in
            UInt8(part).map { String($0) == part } ?? false
        }
    }

    /// Whether the name of a server may end before this place. A letter or
    /// sign of another script there could be meant to be read as part of
    /// the name, or as the `/` or `.` in it.
    private static func endsAddress(_ scalars: [Unicode.Scalar], _ at: Int) -> Bool {
        guard at < scalars.count else { return true }
        let scalar = scalars[at]
        if "/?#,;!'\")>]}*".unicodeScalars.contains(scalar) || scalar.properties.isWhitespace
            || "、，！？」』】）〉》”’…".unicodeScalars.contains(scalar) {
            return true
        }
        // Browsers take these for the dot in a name.
        guard "。．｡".unicodeScalars.contains(scalar) else { return false }
        return at + 1 == scalars.count || !scalars[at + 1].properties.isAlphabetic
            && !isDigit(scalars[at + 1])
    }

    /// The end of an address without what belongs to the sentence around
    /// it. A `)` stays when the address has the `(` for it.
    private static func withoutPunctuation(
        _ scalars: [Unicode.Scalar], _ start: Int, _ end: Int
    ) -> Int {
        var end = end
        var open = scalars[start..<end].count { $0 == "(" } - scalars[start..<end].count { $0 == ")" }
        while end > start {
            let last = scalars[end - 1]
            if last == ")", open < 0 {
                open += 1
            } else if !".,;:!?'*".unicodeScalars.contains(last) {
                break
            }
            end -= 1
        }
        return end
    }

    private static func joinsWhatIsBefore(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark, .format: true
        default: false
        }
    }

    /// The characters an address is made of (RFC 3986), without the
    /// brackets, which only stand in the name of a server.
    private static func isAddressCharacter(_ scalar: Unicode.Scalar) -> Bool {
        isLetterOrDigit(scalar) || "-._~:/?#@!$&'()*+,;=%".unicodeScalars.contains(scalar)
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(scalar)
    }

    private static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        isDigit(scalar) || ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar)
    }

    private static func lowercased(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        ("A"..."Z").contains(scalar) ? Unicode.Scalar(UInt8(scalar.value) + 32) : scalar
    }

    private static func text(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }
}
