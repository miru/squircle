import Foundation
import SquircleCore

/// Something another person said, in a channel or to us, apart from how
/// it reads on its page. It is what a notification is made from.
public struct IncomingMessage: Equatable, Sendable {
    /// The page it belongs to: the channel, or the person who said it.
    public let page: String
    /// Whether that page is a channel's rather than a person's.
    public let isChannel: Bool
    /// Who said it.
    public let sender: String
    /// What was said, without colours and other formatting.
    public let text: String
    /// Whether it is an action (`/me`): `text` then follows the sender's
    /// name.
    public let isAction: Bool
    /// Whether our nickname stands in the text.
    public let mentionsUs: Bool
    /// When it was said, if the server told. A bouncer that plays back
    /// what we missed gives the time of the original.
    public let sentAt: Date?
    /// How long ago the server welcomed us on this connection. `nil` when
    /// that is not known.
    public let secondsSinceWelcome: TimeInterval?

    public init(
        page: String,
        isChannel: Bool,
        sender: String,
        text: String,
        isAction: Bool,
        mentionsUs: Bool,
        sentAt: Date?,
        secondsSinceWelcome: TimeInterval?
    ) {
        self.page = page
        self.isChannel = isChannel
        self.sender = sender
        self.text = text
        self.isAction = isAction
        self.mentionsUs = mentionsUs
        self.sentAt = sentAt
        self.secondsSinceWelcome = secondsSinceWelcome
    }

    /// Reads a message from the server. Returns `nil` for everything that
    /// is not somebody else's words on a page: our own words played back,
    /// what happens in a channel, a server's notices to us, and requests
    /// between programs (CTCP) other than an action.
    public init?(
        _ message: IrcMessage,
        ownNick: String,
        rule: NameCase = .rfc1459,
        secondsSinceWelcome: TimeInterval? = nil
    ) {
        let command = message.command.uppercased()
        guard command == "PRIVMSG" || command == "NOTICE",
              message.params.count >= 2,
              let who = message.source?.name,
              !rule.same(who, ownNick)
        else { return nil }

        let target = message.params[0]
        let toChannel = MessageRouter.isChannel(target)
        // A notice to us alone is shown on the server's page.
        if command == "NOTICE", !toChannel { return nil }

        var said = message.params[1]
        var isAction = false
        if said.hasPrefix("\u{1}") {
            guard command == "PRIVMSG", let action = MessageRouter.action(said) else { return nil }
            said = action
            isAction = true
        }

        let text = Self.plain(said)
        self.init(
            page: toChannel ? target : who,
            isChannel: toChannel,
            sender: who,
            text: text,
            isAction: isAction,
            mentionsUs: Self.mentions(ownNick, in: text),
            sentAt: message.tags.first { $0.key == "time" }.flatMap { Self.time($0.value) },
            secondsSinceWelcome: secondsSinceWelcome
        )
    }

    /// Whether `nick` stands in `text` as a name of its own, whatever the
    /// letter case: not as a part of a longer name or word in the
    /// characters nicknames are made of.
    public static func mentions(_ nick: String, in text: String) -> Bool {
        let needle = Array(nick.lowercased())
        let hay = Array(text.lowercased())
        guard !needle.isEmpty, hay.count >= needle.count else { return false }
        for start in 0...(hay.count - needle.count)
        where hay[start..<(start + needle.count)].elementsEqual(needle) {
            let end = start + needle.count
            let before = start > 0 ? hay[start - 1] : nil
            let after = end < hay.count ? hay[end] : nil
            if !isNameCharacter(before), !isNameCharacter(after) {
                return true
            }
        }
        return false
    }

    private static func isNameCharacter(_ character: Character?) -> Bool {
        guard let character, character.isASCII else { return false }
        return character.isLetter || character.isNumber || "_-[]\\`^{}|".contains(character)
    }

    /// `text` without the codes for bold, colours and the like, and as
    /// one line (see `DisplayText`).
    public static func plain(_ text: String) -> String {
        var result = ""
        var rest = text[...]
        // Takes up to two digits of a colour number.
        func dropDigits() {
            var taken = 0
            while taken < 2, let next = rest.first, next.isASCII, next.isNumber {
                rest = rest.dropFirst()
                taken += 1
            }
        }
        // Takes up to `limit` hex digits of an IRCv3 hex colour.
        func dropHex(_ limit: Int) {
            var taken = 0
            while taken < limit, let next = rest.first, next.isASCII, next.isHexDigit {
                rest = rest.dropFirst()
                taken += 1
            }
        }
        while let character = rest.first {
            rest = rest.dropFirst()
            switch character {
            case "\u{3}":
                // Colour: a number, then perhaps a comma and a second one.
                guard let next = rest.first, next.isASCII, next.isNumber else { continue }
                dropDigits()
                let afterComma = rest.dropFirst()
                if rest.first == ",", let digit = afterComma.first, digit.isASCII, digit.isNumber {
                    rest = afterComma
                    dropDigits()
                }
            case "\u{4}":
                // IRCv3 hex colour: up to 6 hex digits, optional comma and 6 more.
                guard let next = rest.first, next.isASCII, next.isHexDigit else { continue }
                dropHex(6)
                let afterComma = rest.dropFirst()
                if rest.first == ",", let hex = afterComma.first, hex.isASCII, hex.isHexDigit {
                    rest = afterComma
                    dropHex(6)
                }
            case "\u{2}", "\u{F}", "\u{11}", "\u{16}", "\u{1D}", "\u{1E}", "\u{1F}":
                // Bold, reset, monospace, reverse, italic, strike-through,
                // underline.
                continue
            default:
                // Drop remaining C0/C1 control characters except tab and
                // line-breakers (which DisplayText.singleLine turns into spaces).
                if let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1,
                   isNonPrintingControl(scalar) {
                    continue
                }
                result.append(character)
            }
        }
        return DisplayText.singleLine(result)
    }

    private static func isNonPrintingControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x08, 0x0E...0x1F, 0x7F...0x84, 0x86...0x9F: true
        default: false
        }
    }

    /// Reads a time as the `time` tag gives it: `2026-01-01T00:00:00.000Z`.
    private static func time(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}
