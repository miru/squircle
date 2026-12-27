import Foundation

/// One line in the list of what has happened on a page.
public struct ChatLine: Identifiable, Equatable, Sendable {
    /// What a line is, so that it can be drawn accordingly.
    public enum Kind: Equatable, Sendable {
        /// Something said, or a reply from the server.
        case message
        /// Something that happened in a channel: someone joined or left,
        /// the topic or a mode changed.
        case event
        /// Something the app says about the connection.
        case status
        /// Something that went wrong.
        case error
    }

    /// Unique within one model, in the order the lines were added.
    public let id: Int
    public let kind: Kind
    public let text: String
    /// When it was said or happened: the time the server gives for it
    /// when it gives one, and otherwise when it arrived here.
    public let time: Date

    public init(id: Int, kind: Kind, text: String, time: Date) {
        self.id = id
        self.kind = kind
        self.text = text
        self.time = time
    }
}
