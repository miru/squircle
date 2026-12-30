import SquircleCore

/// Names one page of a connection: the server's page, a channel or a
/// conversation with one person.
///
/// Names that the server treats as the same name the same page. Which
/// those are depends on the server: `ConnectionModel.pageID(for:)` knows.
public struct BufferID: Hashable, Sendable {
    /// The name as the server compares it. Its bytes and not a string:
    /// Swift takes an accented letter written as one character and as two
    /// for the same, and the server does not.
    private let key: [UInt8]
    /// The name as it was given, to apply another rule to.
    let name: String

    /// The page of the server itself.
    public static let server = BufferID(name: "")

    /// The page of a channel or of a conversation with a person.
    public init(name: String, rule: NameCase = .rfc1459) {
        key = Array(rule.fold(name).utf8)
        self.name = name
    }

    public static func == (one: BufferID, other: BufferID) -> Bool {
        one.key == other.key
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(key)
    }
}

/// One page of a connection, with what has been said on it.
public struct Buffer: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// What the server says that belongs to no conversation.
        case server
        case channel
        /// A conversation with one person.
        case query
    }

    public internal(set) var id: BufferID
    public let kind: Kind
    /// The name to show: the channel, the person, or the server.
    public internal(set) var name: String
    public internal(set) var lines: [ChatLine] = []
    /// The channel's topic, when it has one and it is known.
    public internal(set) var topic: String?
    /// Whether we are in the channel now. Always `false` for other pages.
    public internal(set) var isJoined = false
    /// Who is in the channel, in the order to show them: those of the
    /// highest rank first. Empty for other pages, while we are not in the
    /// channel, and until the server has listed everyone.
    public internal(set) var members: [Member] = []
    /// How many things were said here since the page was last read.
    public internal(set) var unread = 0

    init(id: BufferID, kind: Kind, name: String) {
        self.id = id
        self.kind = kind
        self.name = name
    }
}
