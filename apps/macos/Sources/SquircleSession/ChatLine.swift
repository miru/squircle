/// One line in the list of what has happened on a connection.
public struct ChatLine: Identifiable, Equatable, Sendable {
    /// What a line is, so that it can be drawn accordingly.
    public enum Kind: Equatable, Sendable {
        /// Something from the server or from someone on it.
        case message
        /// Something the app says about the connection.
        case status
        /// Something that went wrong.
        case error
    }

    /// Unique within one model, in the order the lines were added.
    public let id: Int
    public let kind: Kind
    public let text: String

    public init(id: Int, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}
