/// A command that can be given by filling in a form instead of typing it
/// after a slash.
public enum CommandKind: CaseIterable, Hashable, Sendable {
    case action, message, query, notice, whois
    case topic, invite, kick, mode, part
    case join, nick, away, back, quit, raw

    /// What it is called when it is typed.
    public var slashCommands: [String] {
        switch self {
        case .action: ["me"]
        case .message: ["msg"]
        case .query: ["query"]
        case .notice: ["notice"]
        case .whois: ["whois"]
        case .topic: ["topic"]
        case .invite: ["invite"]
        case .kick: ["kick"]
        case .mode: ["mode"]
        case .part: ["part"]
        case .join: ["join"]
        case .nick: ["nick"]
        case .away, .back: ["away"]
        case .quit: ["quit"]
        case .raw: ["quote", "raw"]
        }
    }

    /// What has to be filled in, in the order to show it. Nothing for a
    /// command that is given at once.
    public var fields: [CommandForm.Field] {
        switch self {
        case .action: [.text]
        case .message, .notice: [.recipient, .text]
        case .query: [.person, .firstWords]
        case .whois: [.person]
        case .topic: [.channel, .topic]
        case .invite: [.person, .channel]
        case .kick: [.channel, .person, .reason]
        case .mode: [.modeTarget, .modes]
        case .part: [.channel, .reason]
        case .join: [.channel, .key]
        case .nick: [.newNick]
        case .away: [.awayReason]
        case .back: []
        case .quit: [.reason]
        case .raw: [.line]
        }
    }
}

/// A command being filled in.
public struct CommandForm: Equatable, Sendable {
    public enum Field: Hashable, Sendable {
        /// A channel or a person to send to.
        case recipient
        case person
        case channel
        /// A channel, or ourselves.
        case modeTarget
        case newNick
        case text
        case topic
        case awayReason
        case modes
        case line
        case firstWords
        case reason
        case key

        /// Whether the command can be given with this left empty.
        public var isOptional: Bool {
            switch self {
            case .topic, .modes, .firstWords, .reason, .key: true
            default: false
            }
        }
    }

    public let kind: CommandKind
    /// The channel or person whose page the form was opened on. Empty for
    /// the server's page.
    public let page: String
    private var values: [Field: String] = [:]

    /// - Parameter person: Whom it is about, when the form was opened on
    ///   somebody in a list.
    public init(_ kind: CommandKind, page: String, person: String? = nil) {
        self.kind = kind
        self.page = page
        if MessageRouter.isChannel(page) {
            // The channel to join is another one.
            if kind != .join { values[.channel] = page }
            values[.modeTarget] = page
        } else {
            values[.person] = page
            values[.recipient] = page
        }
        if let person {
            values[.person] = person
            values[.recipient] = person
        }
    }

    /// What is filled in.
    public subscript(field: Field) -> String {
        get { values[field] ?? "" }
        set { values[field] = newValue }
    }

    /// The command, or `nil` while something is missing or cannot be what
    /// it is meant to be.
    public var outgoing: Outgoing? {
        switch kind {
        case .action:
            guard !page.isEmpty, let text = text(.text) else { return nil }
            return .action(target: page, text: text)
        case .message:
            guard let to = word(.recipient), let text = text(.text) else { return nil }
            return .quietMessage(target: to, text: text)
        case .notice:
            guard let to = word(.recipient), let text = text(.text) else { return nil }
            return .raw("NOTICE \(to) :\(text)")
        case .query:
            guard let who = nick(.person) else { return nil }
            return .query(name: who, text: text(.firstWords))
        case .whois:
            return nick(.person).map { .raw("WHOIS \($0)") }
        case .topic:
            // RFC 2812, 3.2.4: an empty topic removes it.
            return channel.map { .raw("TOPIC \($0) :\(text(.topic) ?? "")") }
        case .invite:
            guard let who = nick(.person), let channel else { return nil }
            return .raw("INVITE \(who) \(channel)")
        case .kick:
            guard let who = nick(.person), let channel else { return nil }
            return .raw("KICK \(channel) \(who)" + ending(.reason))
        case .mode:
            guard let target = word(.modeTarget) else { return nil }
            guard let modes = text(.modes) else { return .raw("MODE \(target)") }
            return modes.hasPrefix(":") ? nil : .raw("MODE \(target) \(modes)")
        case .part:
            return channel.map { .raw("PART \($0)" + ending(.reason)) }
        case .join:
            guard let channel else { return nil }
            guard !self[.key].trimmed.isEmpty else { return .raw("JOIN \(channel)") }
            return word(.key).map { .raw("JOIN \(channel) \($0)") }
        case .nick:
            return nick(.newNick).map { .raw("NICK \($0)") }
        case .away:
            return text(.awayReason).map { .raw("AWAY :\($0)") }
        case .back:
            return .raw("AWAY")
        case .quit:
            return .raw("QUIT" + ending(.reason))
        case .raw:
            guard var line = text(.line) else { return nil }
            if line.hasPrefix("/") { line = String(line.dropFirst()).trimmed }
            return line.isEmpty || line.hasPrefix(":") ? nil : .raw(line)
        }
    }

    private var channel: String? {
        ChannelName.normalized(self[.channel])
    }

    private func word(_ field: Field) -> String? {
        singleWord(self[field])
    }

    private func nick(_ field: Field) -> String? {
        word(field).flatMap { MessageRouter.isChannel($0) ? nil : $0 }
    }

    /// A value that may hold spaces, on one line. `nil` when it is empty.
    private func text(_ field: Field) -> String? {
        let lines = self[field].split { $0.isNewline || $0 == "\u{0}" }
        let value = lines.joined(separator: " ").trimmed
        return value.isEmpty ? nil : value
    }

    /// Text that may be left out, as the last parameter.
    private func ending(_ field: Field) -> String {
        text(field).map { " :\($0)" } ?? ""
    }
}

/// `value` if it is a single word, and `nil` otherwise. With a space or a
/// comma in it, it would be more than one parameter or name more than one.
func singleWord(_ value: String) -> String? {
    let value = value.trimmed
    let refused = value.unicodeScalars.contains { scalar in
        scalar == "," || scalar.properties.isWhitespace
            || scalar.properties.generalCategory == .control
    }
    return value.isEmpty || value.hasPrefix(":") || refused ? nil : value
}

/// A channel's name as one word of a command, or `nil` when it has a
/// character that RFC 2812 (section 2.3.1) keeps out of a channel name:
/// NUL, BELL, CR, LF, space or comma. Anything else, such as a wide space,
/// belongs to the name; the names come from the server.
func channelWord(_ value: String) -> String? {
    let refused = value.unicodeScalars.contains { scalar in
        switch scalar.value {
        case 0x00, 0x07, 0x0A, 0x0D, 0x20, 0x2C: true
        default: false
        }
    }
    return value.isEmpty || refused || !MessageRouter.isChannel(value) ? nil : value
}

/// Giving somebody a rank in a channel, or taking it away.
public enum RankChange: CaseIterable, Sendable {
    case giveOperator, takeOperator, giveVoice, takeVoice

    /// The command, or `nil` for a name that cannot be anybody's.
    public func outgoing(channel: String, nick: String) -> Outgoing? {
        guard let channel = channelWord(channel), let nick = singleWord(nick) else { return nil }
        let mode = switch self {
        case .giveOperator: "+o"
        case .takeOperator: "-o"
        case .giveVoice: "+v"
        case .takeVoice: "-v"
        }
        return .raw("MODE \(channel) \(mode) \(nick)")
    }
}
