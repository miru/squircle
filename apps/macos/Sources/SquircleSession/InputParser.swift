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
        let trimmed = input.trimmed
        guard !trimmed.isEmpty else { return nil }

        var text = trimmed
        if trimmed.hasPrefix("/"), !trimmed.hasPrefix("//") {
            let command = String(trimmed.dropFirst()).trimmed
            return command.isEmpty ? nil : .raw(command)
        } else if trimmed.hasPrefix("//") {
            text = String(trimmed.dropFirst())
        }

        let destination = target.trimmed
        guard !destination.isEmpty else { return .missingTarget }
        return .message(target: destination, text: text)
    }
}

extension String {
    /// Without the white space and line breaks at either end.
    var trimmed: String {
        var view = self[...]
        while let first = view.first, first.isWhitespace { view = view.dropFirst() }
        while let last = view.last, last.isWhitespace { view = view.dropLast() }
        return String(view)
    }
}
