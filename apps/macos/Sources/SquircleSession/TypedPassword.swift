/// Finds a password in what the user is about to send.
///
/// There is no telling in general: a password is a word like any other.
/// What is looked for are the ways a password is given to a network's
/// services and to the server itself. Words to anybody else are never
/// taken for one.
public enum TypedPassword {
    /// Whether `input` typed on `target` may carry a password and should be
    /// kept out of the in-memory input history.
    public static func shouldExcludeFromHistory(_ input: String, target: String) -> Bool {
        guard let outgoing = InputParser.parse(input, target: target) else { return false }
        if case .quietMessage = outgoing { return true }
        return isIn(outgoing)
    }

    public static func isIn(_ outgoing: Outgoing) -> Bool {
        switch outgoing {
        case .message(let target, let text), .quietMessage(let target, let text):
            isIn(text, to: target)
        case .query(let name, let text):
            isIn(text ?? "", to: name)
        case .raw(let line):
            isIn(line: line)
        case .action, .usage, .missingTarget:
            false
        }
    }

    /// A line as the server gets it.
    private static func isIn(line: String) -> Bool {
        // Tags and a sender may stand before the command.
        let words = words(of: line).drop { $0.hasPrefix("@") || $0.hasPrefix(":") }
            // What starts the last parameter is not part of it.
            .map { $0.hasPrefix(":") ? String($0.dropFirst()) : $0 }
        guard let command = words.first else { return false }
        switch command {
        case "pass", "oper", "authenticate", "identify", "id", "login", "auth":
            return words.count > 1
        case "privmsg", "notice", "squery":
            guard words.count > 2 else { return false }
            return isIn(words.dropFirst(2).joined(separator: " "), to: words[1])
        case "ns": return isIn(words.dropFirst().joined(separator: " "), to: "nickserv")
        case "cs": return isIn(words.dropFirst().joined(separator: " "), to: "chanserv")
        default:
            // Many servers have a command for each service, by its name.
            return isIn(words.dropFirst().joined(separator: " "), to: command)
        }
    }

    private static func isIn(_ text: String, to targets: String) -> Bool {
        guard targets.split(separator: ",").contains(where: { isService(String($0)) }) else {
            return false
        }
        let words = words(of: text)
        guard let verb = words.first else { return false }
        switch verb {
        case "identify", "sidentify", "id", "login", "auth", "setpass", "resetpass", "newpass",
            "changepass", "confirm":
            return words.count > 1
        case "register":
            // `REGISTER #channel` has none.
            return words.count > 2 || words.count == 2 && !MessageRouter.isChannel(words[1])
        case "ghost", "release", "recover", "regain", "reclaim", "group", "link", "drop":
            // The nickname alone is no secret.
            return words.count > 2
        case "set":
            return words.count > 2
                && words.dropFirst().dropLast().contains { ["password", "passwd", "pass"].contains($0) }
        default:
            return false
        }
    }

    /// Services are called NickServ, ChanServ, AuthServ and the like, and
    /// on some networks Q or X. An address may follow the name.
    private static func isService(_ target: String) -> Bool {
        let name = target.lowercased().prefix { $0 != "@" }
        return name.hasSuffix("serv") || name == "q" || name == "x"
    }

    private static func words(of text: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
