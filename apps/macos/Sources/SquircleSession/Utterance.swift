import Foundation
import SquircleCore

/// Something said on the page of a channel or of a person, as a
/// connection tells it to whoever listens.
public struct Utterance: Equatable, Sendable {
    /// The page it was said on.
    public let buffer: BufferID
    /// That page's name as it is shown.
    public let bufferName: String
    /// The line as the page shows it.
    public let text: String
    /// When the server says it was said. `nil` when the server did not
    /// say, and for our own words.
    public let sentAt: Date?

    public init(buffer: BufferID, bufferName: String, text: String, sentAt: Date?) {
        self.buffer = buffer
        self.bufferName = bufferName
        self.text = text
        self.sentAt = sentAt
    }
}

/// Reads the time a server puts on a message (the IRCv3 `server-time`
/// capability, which the core asks for).
public enum ServerTime {
    /// The time on a message, or `nil` when it carries none that can be
    /// read.
    public static func of(_ message: IrcMessage) -> Date? {
        message.tags.first { $0.key == "time" }.flatMap { parse($0.value) }
    }

    /// Reads `2026-12-26T01:02:03.500Z`, with or without the fraction.
    public static func parse(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}
