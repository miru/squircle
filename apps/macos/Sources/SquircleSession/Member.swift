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

    /// A server has one person of a nickname, so it names the member.
    public var id: String { nick }

    /// The symbol of the highest rank held, to show beside the nickname.
    public var rank: String {
        prefixes.first.map(String.init) ?? ""
    }

    /// Whether this person runs the channel: an operator (`@`), or one of
    /// the ranks above it that some servers have (`&` and `~`).
    public var isOperator: Bool {
        prefixes.contains { "~&@".contains($0) }
    }

    /// Whether this is the person known as `nick`, whatever the letter
    /// case. The comparison is a plain lower-casing, as for page names.
    public func isKnown(as nick: String) -> Bool {
        self.nick.lowercased() == nick.lowercased()
    }
}
