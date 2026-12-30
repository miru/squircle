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
        guard let first = name.first else { return false }
        return "#&+!".contains(first)
    }

    /// Returns `nil` for messages that are not worth a line.
    public static func route(
        _ message: IrcMessage, ownNick: String, rule: NameCase = .rfc1459
    ) -> Routed? {
        let params = message.params
        let command = message.command.uppercased()

        if command.count == 3, command.allSatisfy(\.isNumber) {
            return numeric(command, params)
        }
        if command == "PING" || command == "PONG" {
            return nil
        }
        if let who = message.source?.name,
           let routed = fromSomeone(who, command, params, ownNick: ownNick, rule: rule) {
            return routed.line
        }

        // Anything else is shown on the server's page as it came.
        let words = [message.source?.name, message.command].compactMap { $0 } + params
        return Routed(destination: .server, kind: .message, text: words.joined(separator: " "))
    }

    private static func numeric(_ command: String, _ params: [String]) -> Routed? {
        switch command {
        case "353", "366":
            // The list of names. Who is in a channel is not shown as text.
            return nil
        case "332" where params.count >= 3:
            return Routed(destination: .buffer(params[1]), kind: .event, text: "Topic: \(params[2])")
        default:
            // Replies start with our own nickname, which says nothing new.
            let text = params.dropFirst().joined(separator: " ")
            return Routed(destination: .server, kind: .message, text: text)
        }
    }

    /// The outcome for a message that has a sender: a line, or the
    /// decision to show nothing.
    private enum Outcome {
        case show(Routed)
        case hide

        var line: Routed? {
            if case .show(let routed) = self { return routed }
            return nil
        }
    }

    /// Returns `nil` when the message is not one of the kinds known here.
    private static func fromSomeone(
        _ who: String,
        _ command: String,
        _ params: [String],
        ownNick: String,
        rule: NameCase
    ) -> Outcome? {
        func inChannel(_ text: String) -> Outcome {
            .show(Routed(destination: .buffer(params[0]), kind: .event, text: text))
        }

        switch command {
        case "PRIVMSG" where params.count >= 2:
            let target = params[0]
            let text = action(params[1]).map { "* \(who) \($0)" } ?? "<\(who)> \(params[1])"
            // Said to us, it belongs to the conversation with the sender.
            // Our own words to someone, played back by a bouncer, belong to
            // the conversation with that person.
            let fromUs = rule.same(who, ownNick)
            let page = isChannel(target) || fromUs ? target : who
            return .show(Routed(destination: .buffer(page), kind: .message, text: text))
        case "NOTICE" where params.count >= 2:
            let destination: Destination = isChannel(params[0]) ? .buffer(params[0]) : .server
            return .show(Routed(destination: destination, kind: .message, text: "-\(who)- \(params[1])"))
        case "JOIN" where params.count >= 1:
            return inChannel("\(who) joined")
        case "PART" where params.count >= 1:
            return inChannel("\(who) left" + reason(params.dropFirst().first))
        case "KICK" where params.count >= 2:
            return inChannel("\(who) removed \(params[1])" + reason(params.dropFirst(2).first))
        case "TOPIC" where params.count >= 1:
            let topic = params.dropFirst().first ?? ""
            return inChannel(topic.isEmpty ? "\(who) cleared the topic" : "\(who) set the topic: \(topic)")
        case "MODE" where params.count >= 2 && isChannel(params[0]):
            return inChannel("\(who) set mode \(params.dropFirst().joined(separator: " "))")
        case "QUIT", "NICK":
            // There is no telling yet which channels this person was in.
            return .hide
        default:
            return nil
        }
    }

    /// The text of a `/me` action, or `nil` when `text` is not one.
    static func action(_ text: String) -> String? {
        let opening = "\u{1}ACTION "
        guard text.hasPrefix(opening) else { return nil }
        var rest = text.dropFirst(opening.count)
        if rest.last == "\u{1}" { rest = rest.dropLast() }
        return String(rest)
    }

    private static func reason(_ text: String?) -> String {
        guard let text, !text.isEmpty else { return "" }
        return " (\(text))"
    }
}
