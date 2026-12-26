/// What a line typed by the user asks for.
public enum Outgoing: Equatable, Sendable {
    /// A command to send as typed, without its leading slash.
    case raw(String)
    /// Text to say to a channel or a person.
    case message(target: String, text: String)
    /// Text with nowhere to go: no channel or person has been chosen.
    case missingTarget
}

/// Reads what the user typed into the input field.
public enum InputParser {
    /// A line starting with `/` is a command and the rest is sent as typed.
    /// Two slashes send text that itself starts with a slash. Anything else
    /// is said to `target`. Returns `nil` when there is nothing to send.
    public static func parse(_ input: String, target: String) -> Outgoing? {
        nil
    }
}
