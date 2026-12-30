/// What a line typed by the user asks for.
public enum Outgoing: Equatable, Sendable {
    /// A command to send as typed, without its leading slash.
    case raw(String)
    /// Text to say to a channel or a person.
    case message(target: String, text: String)
    /// An action (`/me`) to say to a channel or a person.
    case action(target: String, text: String)
    /// Text to send to a channel or a person without showing it on a page
    /// (`/msg`). It is how passwords are given to a network's services.
    case quietMessage(target: String, text: String)
    /// Open the conversation with a person (`/query`), and say `text`
    /// there when there is any.
    case query(name: String, text: String?)
    /// A command of the app's own that was not used the way it works. The
    /// value says how it is used.
    case usage(String)
    /// Text with nowhere to go: no channel or person has been chosen.
    case missingTarget
}

/// Reads what the user typed into the input field.
public enum InputParser {
    /// A line starting with `/` is a command. `/me`, `/msg` and `/query`
    /// are read here; the rest of any other command is sent as typed.
    /// Two slashes send text that itself starts with a slash. Anything else
    /// is said to `target`. Returns `nil` when there is nothing to send.
    public static func parse(_ input: String, target: String) -> Outgoing? {
        let trimmed = input.trimmed
        guard !trimmed.isEmpty else { return nil }

        var text = trimmed
        if trimmed.hasPrefix("/"), !trimmed.hasPrefix("//") {
            let command = String(trimmed.dropFirst()).trimmed
            if command.isEmpty { return nil }
            return own(command, target: target.trimmed) ?? .raw(command)
        } else if trimmed.hasPrefix("//") {
            text = String(trimmed.dropFirst())
        }

        let destination = target.trimmed
        guard !destination.isEmpty else { return .missingTarget }
        return .message(target: destination, text: text)
    }

    /// Reads a command of the app's own. Returns `nil` for any other.
    private static func own(_ command: String, target: String) -> Outgoing? {
        let (name, rest) = firstWord(of: command)
        switch name.lowercased() {
        case "me":
            guard !rest.isEmpty else { return .usage("/me <action>") }
            guard !target.isEmpty else { return .missingTarget }
            return .action(target: target, text: rest)
        case "msg":
            let (to, text) = firstWord(of: rest)
            guard !to.isEmpty, !text.isEmpty else { return .usage("/msg <name> <message>") }
            return .quietMessage(target: to, text: text)
        case "query":
            let (who, text) = firstWord(of: rest)
            guard !who.isEmpty, !MessageRouter.isChannel(who) else {
                return .usage("/query <nickname> [message]")
            }
            return .query(name: who, text: text.isEmpty ? nil : text)
        default:
            return nil
        }
    }

    /// The first word of `text`, and what follows the white space after it.
    private static func firstWord(of text: String) -> (word: String, rest: String) {
        guard let gap = text.firstIndex(where: \.isWhitespace) else { return (text, "") }
        return (String(text[..<gap]), String(text[gap...]).trimmed)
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
