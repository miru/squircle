import SquircleCore

/// Turns a message from the server into a line of text to show.
public enum MessageFormatter {
    /// Returns `nil` for messages that are not worth showing.
    public static func describe(_ message: IrcMessage) -> String? {
        let params = message.params
        let command = message.command.uppercased()

        // Replies with a number start with our own nickname, which says
        // nothing new.
        if command.count == 3, command.allSatisfy(\.isNumber) {
            return params.dropFirst().joined(separator: " ")
        }
        if command == "PING" || command == "PONG" {
            return nil
        }

        if let who = message.source?.name {
            switch command {
            case "PRIVMSG" where params.count >= 2:
                return "[\(params[0])] <\(who)> \(params[1])"
            case "NOTICE" where params.count >= 2:
                return "[\(params[0])] -\(who)- \(params[1])"
            case "JOIN" where params.count >= 1:
                return "\(who) joined \(params[0])"
            case "PART" where params.count >= 1:
                return "\(who) left \(params[0])" + reason(params.dropFirst().first)
            case "QUIT":
                return "\(who) quit" + reason(params.first)
            case "NICK" where params.count >= 1:
                return "\(who) is now \(params[0])"
            default:
                break
            }
        }

        // Anything else is shown as it came.
        let words = [message.source?.name, message.command].compactMap { $0 } + params
        return words.joined(separator: " ")
    }

    /// A said message, shown the same way whether it came from the server
    /// or was typed here.
    public static func said(by nick: String, to target: String, _ text: String) -> String {
        "[\(target)] <\(nick)> \(text)"
    }

    private static func reason(_ text: String?) -> String {
        guard let text, !text.isEmpty else { return "" }
        return " (\(text))"
    }
}
