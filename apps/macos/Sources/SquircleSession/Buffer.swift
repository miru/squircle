/// Names one page of a connection: the server's page, a channel or a
/// conversation with one person.
///
/// Names differ only in letter case name the same page. The comparison is
/// a plain lower-casing, not the server's own rule, which treats a few
/// more characters as the same; the difference shows only for names that
/// contain `[]\~` or `{}|^`.
public struct BufferID: Hashable, Sendable {
    let key: String

    /// The page of the server itself.
    public static let server = BufferID(key: "")

    /// The page of a channel or of a conversation with a person.
    public init(name: String) {
        key = name.lowercased()
    }

    private init(key: String) {
        self.key = key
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

    public let id: BufferID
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
