import SquircleCore

/// Turns a message from the server into a line of text to show.
public enum MessageFormatter {
    /// Returns `nil` for messages that are not worth showing.
    public static func describe(_ message: IrcMessage) -> String? {
        nil
    }
}
