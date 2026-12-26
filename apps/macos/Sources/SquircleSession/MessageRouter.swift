import SquircleCore

/// Decides on which page a message from the server belongs, and how it
/// reads there.
public enum MessageRouter {
    public enum Destination: Equatable, Sendable {
        /// The server's own page.
        case server
        /// The page of this channel or person.
        case buffer(String)
    }

    public struct Routed: Equatable, Sendable {
        public let destination: Destination
        public let kind: ChatLine.Kind
        public let text: String

        public init(destination: Destination, kind: ChatLine.Kind, text: String) {
            self.destination = destination
            self.kind = kind
            self.text = text
        }
    }

    /// Whether a name is a channel's rather than a person's.
    public static func isChannel(_ name: String) -> Bool {
        false
    }

    /// Returns `nil` for messages that are not worth a line.
    public static func route(_ message: IrcMessage, ownNick: String) -> Routed? {
        nil
    }
}
