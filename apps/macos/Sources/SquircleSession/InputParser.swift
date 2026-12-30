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
    /// A line starting with `/` is a command. The app's own (`/me`, `/msg`,
    /// `/query`) and the ones IRC programs have in common (`/topic`,
    /// `/part`, `/kick`, `/quit`, `/away`, `/notice`, `/invite`) are read
    /// here; any other command is sent as typed, as is what follows
    /// `/quote` or `/raw`.
    /// Two slashes send text that itself starts with a slash. Anything else
    /// is said to `target`. Returns `nil` when there is nothing to send.
    public static func parse(_ input: String, target: String) -> Outgoing? {
        let trimmed = input.trimmed
        guard !trimmed.isEmpty else { return nil }

        var text = trimmed
        if trimmed.hasPrefix("/"), !trimmed.hasPrefix("//") {
            let command = String(trimmed.dropFirst()).trimmed
            if command.isEmpty { return nil }
            // A client's line has no prefix (RFC 2812, 2.3): the server
            // knows who is speaking.
            if command.hasPrefix(":") { return .usage("/<command> [parameters]") }
            let page = target.trimmed
            return own(command, target: page) ?? standard(command, target: page) ?? .raw(command)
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

    /// Reads a command that IRC programs have in common, and writes it the
    /// way RFC 2812 gives its parameters. What these have in common is free
    /// text at the end: sent as typed, a server would read its first word
    /// only. A channel that is left out is the one being read. Returns
    /// `nil` for any other command.
    private static func standard(_ command: String, target: String) -> Outgoing? {
        let (name, rest) = firstWord(of: command)
        let here = MessageRouter.isChannel(target) ? target : nil
        switch name.lowercased() {
        case "quote", "raw":
            let usage = "/\(name.lowercased()) <line>"
            guard !rest.isEmpty, !rest.hasPrefix(":") else { return .usage(usage) }
            return .raw(rest)
        case "quit":
            // 3.1.7: QUIT [ <Quit Message> ]
            return .raw(line("QUIT", [], text: rest))
        case "away":
            // 4.1: AWAY [ <text> ]
            return .raw(line("AWAY", [], text: rest))
        case "topic":
            // 3.2.4: TOPIC <channel> [ <topic> ]
            let (channel, text) = channelFirst(rest, or: here)
            guard let channel else { return .usage("/topic [#channel] [topic]") }
            return .raw(line("TOPIC", [channel], text: text))
        case "part":
            // 3.2.2: PART <channel> *( "," <channel> ) [ <Part Message> ]
            let (channel, text) = channelFirst(rest, or: here)
            guard let channel else { return .usage("/part [#channel] [reason]") }
            return .raw(line("PART", [channel], text: text))
        case "kick":
            // 3.2.8: KICK <channel> <user> [<comment>]
            let (channel, others) = channelFirst(rest, or: here)
            let (who, text) = firstWord(of: others)
            guard let channel, !who.isEmpty else {
                return .usage("/kick [#channel] <nickname> [reason]")
            }
            return .raw(line("KICK", [channel, who], text: text))
        case "notice":
            // 3.3.2: NOTICE <msgtarget> <text>
            let (to, text) = firstWord(of: rest)
            guard !to.isEmpty, !text.isEmpty else { return .usage("/notice <name> <message>") }
            return .raw(line("NOTICE", [to], text: text))
        case "invite":
            // 3.2.7: INVITE <nickname> <channel>
            let (who, others) = firstWord(of: rest)
            let (channel, more) = channelFirst(others, or: here)
            guard !who.isEmpty, let channel, more.isEmpty else {
                return .usage("/invite <nickname> [#channel]")
            }
            return .raw(line("INVITE", [who, channel], text: ""))
        default:
            return nil
        }
    }

    /// The channel that `text` starts with, or else `fallback`, and what
    /// is left of the text.
    private static func channelFirst(
        _ text: String, or fallback: String?
    ) -> (channel: String?, rest: String) {
        let (word, rest) = firstWord(of: text)
        return MessageRouter.isChannel(word) ? (word, rest) : (fallback, text)
    }

    /// A line for the server. `text`, when there is any, goes last behind a
    /// colon, which is what lets it hold spaces (RFC 2812, 2.3.1).
    private static func line(_ command: String, _ params: [String], text: String) -> String {
        var words = [command] + params
        if !text.isEmpty { words.append(":" + text) }
        return words.joined(separator: " ")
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
