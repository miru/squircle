import SquircleCore

/// Someone in a channel.
public struct Member: Identifiable, Equatable, Sendable {
    /// The nickname, as the server last wrote it.
    public let nick: String
    /// The rank symbols this person holds in the channel, highest first:
    /// `"@"` for an operator, `"@+"` for an operator who also has voice,
    /// and nothing for nobody in particular.
    public let prefixes: String

    public init(nick: String, prefixes: String = "") {
        self.nick = nick
        self.prefixes = prefixes
    }

    /// A server has one person of a nickname, so it names the member. By
    /// its bytes, as the server tells names apart: two that look the same
    /// can be two people.
    public var id: [UInt8] { Array(nick.utf8) }

    /// The symbol of the highest rank held, to show beside the nickname.
    public var rank: String {
        prefixes.first.map(String.init) ?? ""
    }

    /// Whether this person runs the channel: an operator (`@`), or one of
    /// the ranks above it that some servers have (`&` and `~`).
    public var isOperator: Bool {
        prefixes.contains { "~&@".contains($0) }
    }

    /// Whether this is the person known as `nick`, by the server's rule for
    /// comparing names.
    public func isKnown(as nick: String, rule: NameCase = .rfc1459) -> Bool {
        rule.same(self.nick, nick)
    }
}
