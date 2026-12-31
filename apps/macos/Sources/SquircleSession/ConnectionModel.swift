import Foundation
import Observation
import SquircleCore

/// What one connection shows on screen and accepts from the user.
///
/// What happens is kept on pages: one for the server, one for each
/// channel and one for each conversation with a person. The core reports
/// events on a thread of its own; the model passes each one through a
/// stream to the main actor, which keeps them in order.
@MainActor
@Observable
public final class ConnectionModel: IrcConnectionListener {
    /// Where the connection stands.
    public enum Phase: Equatable, Sendable {
        /// Nothing has been asked for yet.
        case idle
        /// A connection is open and the server has not welcomed us yet.
        case connecting
        /// The server knows us under this nickname.
        case registered(nick: String)
        /// The connection was lost, or could not be opened, and the core
        /// will open it again shortly.
        case waitingToReconnect(reason: String)
        /// The connection has ended.
        case disconnected(reason: String)
    }

    public private(set) var phase: Phase = .idle
    /// The pages, the server's first and the others in the order they
    /// first appeared.
    public private(set) var buffers: [Buffer] = [
        Buffer(id: .server, kind: .server, name: "Server"),
    ]
    /// The page being read. What the user types is said there.
    public private(set) var selectedID: BufferID = .server
    /// Whether this connection's pages are on screen. While they are not,
    /// everything said counts as unread, the page being read included.
    public private(set) var isVisible = true
    /// How the server compares names. Names it treats as the same are one
    /// person or channel.
    public private(set) var nameCase: NameCase = .rfc1459
    /// Whether the user is to be asked about a password they typed: it
    /// would go out without encryption, and anybody on the way could read
    /// it. Answer with `answerTypedPassword`.
    public var asksAboutTypedPassword: Bool { !heldPasswords.isEmpty }
    /// What waits for that answer, and the page it was given on, in order.
    private var heldPasswords: [(outgoing: Outgoing, page: BufferID)] = []
    /// Called with everything another person says, in a channel or to us.
    /// Notifications are made from it.
    @ObservationIgnored public var onIncomingMessage: ((IncomingMessage) -> Void)?

    /// Told of everything said on the page of a channel or of a person,
    /// our own words included, as it is added to the page. Not told of
    /// joins and other events, nor of the server's own page.
    @ObservationIgnored public var onUtterance: (@MainActor (Utterance) -> Void)?

    @ObservationIgnored private let open: ConnectionOpener
    @ObservationIgnored private let linesKeptPerBuffer: Int
    @ObservationIgnored private let pagesKept: Int
    @ObservationIgnored private var connection: (any ConnectionHandle)?
    @ObservationIgnored private var pump: Task<Void, Never>?
    @ObservationIgnored private nonisolated let events: AsyncStream<ConnectionEvent>.Continuation
    @ObservationIgnored private nonisolated let backlog: Backlog
    /// Our nickname: the one asked for, then the one the server gave us.
    @ObservationIgnored private var nick = ""
    @ObservationIgnored private var isEncrypted = false
    /// The channels to join once the server welcomes us. The first one is
    /// then shown.
    @ObservationIgnored private var channelsToJoin: [String] = []
    @ObservationIgnored private var channelToShow: BufferID?
    /// Whether the first channel joined on being welcomed is to be shown.
    /// Not once the user has picked a channel to join themselves.
    @ObservationIgnored private var showsFirstChannel = false
    /// Channels whose pages the user removed and that we have not been
    /// seen to leave yet. Nothing makes a page for them again, and should
    /// we find ourselves back in one, we leave it.
    @ObservationIgnored private var leaving: Set<BufferID> = []
    /// Channels the user asked to be in on this connection: the saved ones
    /// and those of a typed `JOIN`. They get a page however many pages
    /// there are.
    @ObservationIgnored private var askedFor: Set<BufferID> = []
    /// The channels whose list of members is whole: the server has listed
    /// everyone, and every change since has been applied.
    @ObservationIgnored private var listed: Set<BufferID> = []
    /// The channels whose list the server was asked for again, and has
    /// not sent yet.
    @ObservationIgnored private var relisting: Set<BufferID> = []
    @ObservationIgnored private var nextLineID = 0
    @ObservationIgnored private let now: @Sendable () -> Date
    /// When the server welcomed us on the connection that is open now.
    @ObservationIgnored private var welcomedAt: Date?

    /// - Parameters:
    ///   - open: Opens the connection. Tests pass a stand-in.
    ///   - linesKeptPerBuffer: How many lines a page keeps; older ones are
    ///     dropped, so that a long session does not grow without end.
    ///   - pagesKept: How many pages what comes from the network can make.
    ///     Once there are this many, what would need a new page is shown
    ///     on the server's page instead, so that messages under endless
    ///     new names do not make pages without end. The user can still
    ///     open more.
    ///   - eventsWaiting: How many events from the core may wait to be
    ///     shown. While that many wait, the core's thread is held, and the
    ///     core in turn stops reading from the server, so that a server
    ///     that talks faster than the screen keeps up cannot fill the
    ///     memory.
    ///   - now: The time. Tests pass a clock of their own.
    public init(
        open: @escaping ConnectionOpener = { settings, listener in
            try IrcConnection.open(settings: settings, listener: listener)
        },
        linesKeptPerBuffer: Int = 5000,
        pagesKept: Int = 500,
        eventsWaiting: Int = 256,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.open = open
        self.now = now
        self.linesKeptPerBuffer = max(1, linesKeptPerBuffer)
        self.pagesKept = max(1, pagesKept)
        let (stream, continuation) = AsyncStream.makeStream(of: ConnectionEvent.self)
        events = continuation
        let backlog = Backlog(limit: max(1, eventsWaiting))
        self.backlog = backlog
        pump = Task { [weak self] in
            for await event in stream {
                self?.apply(event)
                backlog.taken()
            }
        }
    }

    deinit {
        events.finish()
    }

    /// Our nickname on this server, while it knows us.
    public var ownNick: String? {
        if case .registered(let nick) = phase { nick } else { nil }
    }

    /// Whether a connection is open, being opened, or about to be opened
    /// again. Disconnecting is what makes sense then, not connecting.
    public var isActive: Bool {
        switch phase {
        case .connecting, .registered, .waitingToReconnect: true
        case .idle, .disconnected: false
        }
    }

    /// Whether this member of a channel is us.
    public func isOurs(_ member: Member) -> Bool {
        ownNick.map { member.isKnown(as: $0, rule: nameCase) } ?? false
    }

    /// The page being read.
    public var selected: Buffer {
        buffers.first { $0.id == selectedID } ?? buffers[0]
    }

    /// The page of this channel or person, whatever the letter case.
    public func buffer(named name: String) -> Buffer? {
        let id = pageID(for: name)
        return buffers.first { $0.id == id }
    }

    /// The page of this channel or person, by the server's rule for
    /// comparing names, whether or not it exists.
    public func pageID(for name: String) -> BufferID {
        BufferID(name: name, rule: nameCase)
    }

    /// How many things were said on all pages since they were last read.
    public var unread: Int {
        buffers.reduce(0) { $0 + $1.unread }
    }

    /// Shows a page and, when this connection is on screen, marks it as
    /// read. Does nothing for a page that does not exist.
    public func select(_ id: BufferID) {
        guard let slot = position(of: id) else { return }
        selectedID = id
        if isVisible { buffers[slot].unread = 0 }
    }

    /// Says whether this connection's pages are on screen. Coming on
    /// screen reads the page that is shown.
    public func setVisible(_ visible: Bool) {
        isVisible = visible
        if visible, let slot = position(of: selectedID) {
            buffers[slot].unread = 0
        }
    }

    /// Shows a problem that did not come from the connection itself, such
    /// as a saved password that could not be read.
    public func report(_ problem: String) {
        add(.error, problem, to: .server)
    }

    /// Shows the page of a channel or person, making it if need be.
    public func openConversation(with name: String) {
        let cleaned = name.trimmed
        guard !cleaned.isEmpty else { return }
        select(buffers[ensureBuffer(named: cleaned)].id)
    }

    /// Goes into a channel and shows its page. Before the server has
    /// welcomed us, the channel is joined once it does; without a
    /// connection only the page is made.
    public func join(_ channel: String) {
        let name = channel.trimmed
        guard !name.isEmpty else { return }
        let id = buffers[ensureBuffer(named: name)].id
        leaving.remove(id)
        showsFirstChannel = false
        channelToShow = nil
        select(id)
        guard let connection else { return }
        switch phase {
        case .registered:
            do {
                try connection.send(message: IrcMessage(
                    tags: [],
                    source: nil,
                    command: "JOIN",
                    params: [name]
                ))
            } catch {
                add(.error, "Could not join \(name): \(String(describing: error))", to: id)
            }
        case .connecting, .waitingToReconnect:
            if !channelsToJoin.contains(where: { pageID(for: $0) == id }) {
                channelsToJoin.append(name)
            }
        case .idle, .disconnected:
            break
        }
    }

    /// Removes a page from the list. A channel we are in is left first.
    /// The server's own page stays.
    public func close(_ id: BufferID) {
        guard id != .server, let slot = position(of: id) else { return }
        let page = buffers[slot]
        if page.kind == .channel, let connection {
            channelsToJoin.removeAll { pageID(for: $0) == id }
            switch phase {
            case .registered where page.isJoined:
                leaving.insert(id)
                do {
                    try connection.send(message: IrcMessage(
                        tags: [],
                        source: nil,
                        command: "PART",
                        params: [page.name]
                    ))
                } catch {
                    add(.error, "Could not leave \(page.name): \(String(describing: error))", to: .server)
                }
            case .connecting, .waitingToReconnect:
                // There is no server to tell, and the core means to go
                // back into the channel. It is left when that happens.
                leaving.insert(id)
            case .registered, .idle, .disconnected:
                break
            }
        }
        buffers.remove(at: slot)
        listed.remove(id)
        if selectedID == id {
            // The page above it; at the least the server's.
            select(buffers[max(0, slot - 1)].id)
        }
    }

    /// Opens a connection. `channels` are joined once the server welcomes
    /// us. Does nothing while a connection is already open.
    public func connect(settings: ConnectionSettings, joining channels: [String] = []) {
        guard connection == nil else { return }
        phase = .connecting
        nick = settings.nick
        isEncrypted = settings.useTls
        heldPasswords.removeAll()
        channelsToJoin = channels
        channelToShow = nil
        showsFirstChannel = true
        leaving = []
        askedFor = []
        if buffers[0].name != settings.host {
            // Another server: its rule is not known yet.
            compareNames(by: .rfc1459)
        }
        buffers[0].name = settings.host
        add(.status, "Connecting to \(settings.host):\(settings.port)", to: .server)
        do {
            connection = try open(settings, self)
        } catch {
            let reason = String(describing: error)
            phase = .disconnected(reason: reason)
            add(.error, "Could not connect: \(reason)", to: .server)
        }
    }

    /// How many messages a text may be sent as. RFC 1459, section 8.10: a
    /// server lets five through at once, and may throw out whoever sends
    /// more.
    private static let mostPieces = 5

    /// Takes a line typed by the user: a command after a slash, or text to
    /// say on the page being read. Text too long for one message is sent
    /// as several.
    ///
    /// Returns `false` for text that is too long for that as well. Nothing
    /// of it was sent, and the user will want it back to shorten it.
    @discardableResult
    public func submit(_ input: String) -> Bool {
        let page = selected
        let target = page.kind == .server ? "" : page.name
        guard let outgoing = InputParser.parse(input, target: target) else { return true }
        return perform(outgoing, on: page.id)
    }

    /// Does what a typed line or a filled-in form asks for. `id` is the
    /// page it was given on: our own words are shown there, and what goes
    /// wrong.
    ///
    /// A password on a connection without encryption is held back until the
    /// user has agreed; see `asksAboutTypedPassword`.
    ///
    /// Returns `false` for text that is too long to send, as `submit` does.
    @discardableResult
    public func perform(_ outgoing: Outgoing, on id: BufferID? = nil) -> Bool {
        let page = buffers.first { $0.id == id } ?? selected
        guard let connection else {
            add(.error, "Not connected.", to: page.id)
            return true
        }
        if case .waitingToReconnect = phase {
            if case .raw(let line) = outgoing,
               line.split(separator: " ").first?.uppercased() == "QUIT" {
                // There is no server to say it to, but what it asks for
                // can be done: stop trying.
                connection.quit(reason: nil)
                return true
            }
            // The core would only hand it back. Saying so here keeps the
            // words from being shown as said.
            add(.error, "Not connected. Squircle is trying to connect again.", to: page.id)
            return true
        }
        if !isEncrypted, TypedPassword.isIn(outgoing) {
            heldPasswords.append((outgoing, page.id))
            return true
        }
        return carryOut(outgoing, on: page, with: connection)
    }

    /// Takes the user's answer on sending a typed password without
    /// encryption. The next one is asked about again.
    public func answerTypedPassword(send: Bool) {
        guard !heldPasswords.isEmpty else { return }
        let held = heldPasswords.removeFirst()
        let page = buffers.first { $0.id == held.page } ?? selected
        guard send, let connection else {
            add(.status, "Not sent: the password would have gone out without encryption.", to: page.id)
            return
        }
        carryOut(held.outgoing, on: page, with: connection)
    }

    @discardableResult
    private func carryOut(
        _ outgoing: Outgoing, on page: Buffer, with connection: any ConnectionHandle
    ) -> Bool {
        do {
            switch outgoing {
            case .raw(let line):
                // Not shown: a command can carry a password.
                try connection.sendRaw(line: line)
                stopLeaving(channelsJoinedBy: line)
            case .message(let destination, let text):
                try say(text, to: destination, on: page.id, with: connection)
            case .action(let destination, let text):
                // The character that ends an action cannot be part of one.
                let words = text.filter { $0 != "\u{1}" }
                try say(words, to: destination, on: page.id, with: connection, asAction: true)
            case .quietMessage(let destination, let text):
                // Not shown, and no page is made: it can carry a password.
                try say(text, to: destination, on: nil, with: connection)
                add(.status, "Message sent to \(destination).", to: page.id)
            case .query(let name, let text):
                let id = buffers[ensureBuffer(named: name)].id
                select(id)
                if let text {
                    try say(text, to: name, on: id, with: connection)
                }
            case .usage(let usage):
                add(.error, "Usage: \(usage)", to: page.id)
            case .missingTarget:
                add(
                    .error,
                    "Choose a channel on the left to speak in, or type /join #channel.",
                    to: page.id
                )
            }
        } catch let error as TooLong {
            add(
                .error,
                "Not sent: the text is too long. It would take \(error.pieces) messages, "
                    + "and a server takes \(Self.mostPieces) at once.",
                to: selectedID
            )
            return false
        } catch {
            add(.error, "Could not send: \(String(describing: error))", to: selectedID)
        }
        return true
    }

    /// Text that would take more messages than a server takes at once.
    private struct TooLong: Error {
        let pieces: Int
    }

    /// Says `text` to a channel or person, in as many messages as it
    /// takes, and shows each on a page, if one is given.
    private func say(
        _ text: String, to destination: String, on id: BufferID?,
        with connection: any ConnectionHandle, asAction: Bool = false
    ) throws {
        let pieces = connection.splitText(
            text: text, target: destination, nick: nick, isAction: asAction
        )
        guard pieces.count <= Self.mostPieces else { throw TooLong(pieces: pieces.count) }
        for piece in pieces {
            try connection.send(message: IrcMessage(
                tags: [],
                source: nil,
                command: "PRIVMSG",
                params: [destination, asAction ? "\u{1}ACTION \(piece)\u{1}" : piece]
            ))
            if let id {
                showSaid(asAction ? "* \(nick) \(piece)" : "<\(nick)> \(piece)", on: id)
            }
        }
    }

    /// Shows our own words on a page: the server does not send them back
    /// to us.
    private func showSaid(_ words: String, on id: BufferID) {
        guard let slot = position(of: id) else { return }
        let line = DisplayText.singleLine(words)
        add(.message, line, to: id)
        onUtterance?(Utterance(
            buffer: id, bufferName: buffers[slot].name, text: line, sentAt: nil
        ))
    }

    /// Leaves the server, or stops trying to get back to it. The connection
    /// ends when the core reports it. Returns whether there was a
    /// connection to end.
    @discardableResult
    public func disconnect() -> Bool {
        guard let connection else { return false }
        connection.quit(reason: nil)
        return true
    }

    // IrcConnectionListener. Called from a thread of the core.
    // While too many events wait to be shown, this holds that thread.
    public nonisolated func onEvent(event: ConnectionEvent) {
        backlog.waitForRoom()
        events.yield(event)
    }

    private func apply(_ event: ConnectionEvent) {
        switch event {
        case .connected:
            add(.status, "Connected", to: .server)
        case .received(let message):
            show(message)
        case .registered(let given):
            nick = given
            welcomedAt = now()
            phase = .registered(nick: given)
            add(.status, "Registered as \(given)", to: .server)
            joinChannelsAskedFor()
        case .loggedIn(let account):
            add(.status, "Logged in as \(account)", to: .server)
        case .authenticationFailed(let reason):
            add(.error, "Logging in failed: \(reason)", to: .server)
        case .nickRejected(let rejected, let trying):
            if let trying {
                add(.status, "The nickname \(rejected) was refused; trying \(trying)", to: .server)
            } else {
                add(
                    .error,
                    "The nickname \(rejected) was refused and there is no other to try",
                    to: .server
                )
            }
        case .serverError(let text):
            add(.error, "The server reported an error: \(text)", to: .server)
        case .unusableLine(let description):
            add(.error, "A line from the server could not be used: \(description)", to: .server)
        case .sendFailed(let message, let description):
            // The message itself is not shown: it can carry a password.
            // Words meant for a page are reported there, where they were
            // already shown as said; anything else on the server's page.
            let spoken = ["PRIVMSG", "NOTICE"].contains(message.command.uppercased())
            if spoken, let target = message.params.first, let page = buffer(named: target) {
                add(.error, "The last message could not be sent: \(description)", to: page.id)
            } else {
                add(.error, "Could not send: \(description)", to: .server)
            }
        case .channelJoined(let channel):
            if leaving.contains(pageID(for: channel)), buffer(named: channel) == nil {
                // The user removed this channel while there was no server
                // to tell. Now there is.
                _ = try? connection?.send(message: IrcMessage(
                    tags: [],
                    source: nil,
                    command: "PART",
                    params: [channel]
                ))
                return
            }
            if !hasRoom(forPageOf: channel) {
                // A server can put us into channels without being asked.
                add(
                    .status,
                    "Joined \(channel). There are too many pages to show it on one.",
                    to: .server
                )
                return
            }
            let slot = ensureBuffer(named: channel)
            buffers[slot].isJoined = true
            if buffers[slot].id == channelToShow {
                channelToShow = nil
                select(buffers[slot].id)
            }
        case .channelLeft(let channel):
            leaving.remove(pageID(for: channel))
            listed.remove(pageID(for: channel))
            relisting.remove(pageID(for: channel))
            if let slot = position(of: pageID(for: channel)) {
                buffers[slot].isJoined = false
                buffers[slot].members = []
            }
        case .topicChanged(let channel, let topic):
            guard hasRoom(forPageOf: channel) else { return }
            buffers[ensureBuffer(named: channel)].topic = topic.map(IncomingMessage.plain)
        case .membersChanged(let channel, let members):
            // Only for a page that is there: the list of a channel whose
            // page the user removed is of no use, and makes no page.
            let id = pageID(for: channel)
            relisting.remove(id)
            if let slot = position(of: id) {
                buffers[slot].members = members.map {
                    Member(nick: $0.nick, prefixes: $0.prefixes)
                }
                listed.insert(id)
            } else {
                listed.remove(id)
            }
        case .membersUpdated(let channel, let removed, let placed):
            update(membersOf: channel, removed: removed, placed: placed)
        case .nickChanged(let given):
            nick = given
            if case .registered = phase {
                phase = .registered(nick: given)
            }
            add(.status, "You are now known as \(given)", to: .server)
        case .nameCaseChanged(let rule):
            compareNames(by: rule)
        case .connectionLost(let reason, let description, let seconds):
            // The connection object stays: the core opens the next
            // connection on it, and goes back into the channels by itself.
            phase = .waitingToReconnect(reason: description)
            heldPasswords.removeAll()
            welcomedAt = nil
            listed = []
            relisting = []
            for slot in buffers.indices {
                buffers[slot].isJoined = false
                // Who is there is not known without a connection.
                buffers[slot].members = []
            }
            let wait = seconds == 1 ? "1 second" : "\(seconds) seconds"
            // An attempt that failed had no connection to lose.
            let what = reason == .connectFailed ? "Could not connect" : "Connection lost"
            add(.status, "\(what): \(description). Trying again in \(wait).", to: .server)
        case .reconnecting:
            phase = .connecting
            add(.status, "Connecting again", to: .server)
        case .disconnected(_, let description):
            connection = nil
            heldPasswords.removeAll()
            welcomedAt = nil
            leaving = []
            listed = []
            relisting = []
            phase = .disconnected(reason: description)
            for slot in buffers.indices {
                buffers[slot].isJoined = false
                // Who is there is not known without a connection.
                buffers[slot].members = []
            }
            add(.status, "Disconnected: \(description)", to: .server)
        }
    }

    private func show(_ message: IrcMessage) {
        let sentAt = ServerTime.of(message)
        if showsElsewhere(message, sentAt: sentAt) { return }
        guard let routed = MessageRouter.route(message, ownNick: nick, rule: nameCase) else { return }
        // As the page shows it, which is also how it is told to others:
        // one line, without the codes for colours, bold and the like.
        let text = IncomingMessage.plain(routed.text)
        switch routed.destination {
        case .server:
            add(routed.kind, text, to: .server, sentAt: sentAt)
            tellOfRefusal(message, text: text)
        case .buffer(let name):
            let id = pageID(for: name)
            if leaving.contains(id), position(of: id) == nil {
                // Said in a channel whose page the user has just removed.
                return
            }
            if !hasRoom(forPageOf: name) {
                // No more pages are made for what the network sends. A
                // person's name already stands in the line.
                let place = MessageRouter.isChannel(name) ? "[\(name)] " : ""
                add(routed.kind, place + text, to: .server, sentAt: sentAt)
                // Still something to notify about: the limit must not be
                // a way to keep a message from being noticed.
                tellOfIncoming(message)
                return
            }
            let slot = ensureBuffer(named: name)
            add(routed.kind, text, to: buffers[slot].id, sentAt: sentAt)
            let beingRead = isVisible && buffers[slot].id == selectedID
            if routed.kind == .message, !beingRead {
                buffers[slot].unread += 1
            }
            if routed.kind == .message {
                onUtterance?(Utterance(
                    buffer: buffers[slot].id,
                    bufferName: buffers[slot].name,
                    text: text,
                    sentAt: sentAt
                ))
            }
            tellOfIncoming(message)
        }
    }

    /// Shows an error reply also where the user is likely to look for it:
    /// on the page of the channel or person it is about, or else on the
    /// page being read. The server's own page has it already.
    private func tellOfRefusal(_ message: IrcMessage, text: String) {
        // 400 to 599 are errors (RFC 2812, 5.2). 422 only says that there
        // is no message of the day, which nobody asked for.
        guard let number = Int(message.command), (400..<600).contains(number), number != 422,
              case .registered = phase
        else { return }
        let about = message.params.dropFirst().dropLast().lazy
            .map { self.pageID(for: $0) }
            .first { $0 != .server && self.position(of: $0) != nil }
        let id = about ?? selectedID
        if id != .server { add(.error, text, to: id) }
    }

    /// Hands what another person said to whoever makes notifications.
    private func tellOfIncoming(_ message: IrcMessage) {
        if let onIncomingMessage,
           let incoming = IncomingMessage(
               message,
               ownNick: nick,
               rule: nameCase,
               secondsSinceWelcome: welcomedAt.map { now().timeIntervalSince($0) }
           ) {
            onIncomingMessage(incoming)
        }
    }

    /// Applies a change to the list of a channel's members: takes out
    /// `removed`, then puts in `placed`, each at its position.
    ///
    /// The change only fits a list that is whole. Where the page has none,
    /// or the change does not fit it, the list is emptied and the server
    /// is asked for it again, once.
    private func update(membersOf channel: String, removed: [String], placed: [PlacedMember]) {
        let id = pageID(for: channel)
        guard let slot = position(of: id) else {
            listed.remove(id)
            return
        }
        var fits = listed.contains(id)
        if fits {
            var members = buffers[slot].members
            if !removed.isEmpty {
                // By their bytes: names that look the same can be written
                // differently, and are different people to the server.
                let gone = Set(removed.map { Array($0.utf8) })
                members.removeAll { gone.contains($0.id) }
            }
            for entry in placed {
                let index = Int(entry.index)
                guard index <= members.count else {
                    fits = false
                    break
                }
                members.insert(
                    Member(nick: entry.member.nick, prefixes: entry.member.prefixes), at: index
                )
            }
            if fits {
                buffers[slot].members = members
                return
            }
        }
        listed.remove(id)
        buffers[slot].members = []
        guard !relisting.contains(id), case .registered = phase, let connection else { return }
        relisting.insert(id)
        _ = try? connection.send(message: IrcMessage(
            tags: [], source: nil, command: "NAMES", params: [buffers[slot].name]
        ))
    }

    /// Shows that someone left the server or took another name, on the
    /// pages of the channels they are in and of the conversation with
    /// them. Returns whether `message` was one of those two.
    ///
    /// The core reports the message before it changes who is in which
    /// channel, so the lists here still hold the person.
    private func showsElsewhere(_ message: IrcMessage, sentAt: Date?) -> Bool {
        let command = message.command.uppercased()
        guard command == "QUIT" || command == "NICK", let who = message.source?.name else {
            return false
        }
        let text: String
        if command == "QUIT" {
            let reason = message.params.first ?? ""
            text = reason.isEmpty ? "\(who) quit" : "\(who) quit (\(reason))"
        } else {
            guard let new = message.params.first, !new.isEmpty else { return true }
            text = "\(who) is now known as \(new)"
        }
        let line = IncomingMessage.plain(text)
        let conversation = pageID(for: who)
        for page in buffers {
            let concerned = switch page.kind {
            case .channel: page.members.contains { $0.isKnown(as: who, rule: nameCase) }
            case .query: page.id == conversation
            case .server: false
            }
            if concerned {
                add(.event, line, to: page.id, sentAt: sentAt)
            }
        }
        if command == "NICK", let new = message.params.first {
            renameConversation(from: who, to: new)
        }
        return true
    }

    /// Takes on the server's rule for comparing names. Pages that turn out
    /// to be of the same channel or person become one.
    private func compareNames(by rule: NameCase) {
        guard rule != nameCase else { return }
        nameCase = rule
        var kept: [Buffer] = []
        for var page in buffers {
            page.id = pageID(for: page.id.name)
            guard let first = kept.firstIndex(where: { $0.id == page.id }) else {
                kept.append(page)
                continue
            }
            // Lines are numbered in the order they came in.
            let lines = (kept[first].lines + page.lines).sorted { $0.id < $1.id }
            kept[first].lines = Array(lines.suffix(linesKeptPerBuffer))
            kept[first].unread += page.unread
            if page.isJoined, !kept[first].isJoined {
                kept[first].isJoined = true
                kept[first].topic = page.topic
                kept[first].members = page.members
            }
        }
        buffers = kept
        func again(_ ids: Set<BufferID>) -> Set<BufferID> {
            Set(ids.map { pageID(for: $0.name) })
        }
        leaving = again(leaving)
        askedFor = again(askedFor)
        listed = again(listed)
        relisting = again(relisting)
        channelToShow = channelToShow.map { pageID(for: $0.name) }
        select(pageID(for: selectedID.name))
    }

    /// Gives the page of the conversation with a person their new name,
    /// so that what they say from now on is shown on the same page. When
    /// the new name has a page of its own already, both pages stay.
    private func renameConversation(from old: String, to new: String) {
        let oldID = pageID(for: old)
        let newID = pageID(for: new)
        guard let slot = position(of: oldID), buffers[slot].kind == .query,
              !MessageRouter.isChannel(new)
        else { return }
        if oldID == newID {
            buffers[slot].name = new
            return
        }
        guard position(of: newID) == nil else { return }
        var renamed = Buffer(id: newID, kind: .query, name: new)
        renamed.lines = buffers[slot].lines
        renamed.unread = buffers[slot].unread
        buffers[slot] = renamed
        if selectedID == oldID {
            selectedID = newID
        }
    }

    private func joinChannelsAskedFor() {
        guard let connection else { return }
        let channels = channelsToJoin
        channelsToJoin = []
        let showsFirst = showsFirstChannel
        showsFirstChannel = false
        for names in Self.grouped(channels) {
            do {
                try connection.send(message: IrcMessage(
                    tags: [],
                    source: nil,
                    command: "JOIN",
                    params: [names.joined(separator: ",")]
                ))
                if showsFirst, channelToShow == nil {
                    channelToShow = names.first.map(pageID(for:))
                }
            } catch {
                add(
                    .error,
                    "Could not join \(names.joined(separator: ", ")): \(String(describing: error))",
                    to: .server
                )
            }
        }
        askedFor.formUnion(channels.map(pageID(for:)))
    }

    /// Channels to ask for together. A server takes a line about every two
    /// seconds, and lets one name many channels (RFC 1459, 4.2.1).
    private static func grouped(_ channels: [String]) -> [[String]] {
        /// Well inside the 510 bytes a line may have.
        let room = 400
        var groups: [[String]] = []
        var used = room
        for channel in channels {
            // One that cannot be right must not take others with it.
            let isPlain = !channel.isEmpty && !channel.contains(where: \.isWhitespace)
            let length = channel.utf8.count + 1
            if isPlain, used + length <= room {
                groups[groups.count - 1].append(channel)
                used += length
            } else {
                groups.append([channel])
                used = isPlain ? length : room
            }
        }
        return groups
    }

    /// A `JOIN` typed as a command means the user wants those channels
    /// after all, whatever was removed before.
    private func stopLeaving(channelsJoinedBy line: String) {
        let words = line.split(separator: " ", omittingEmptySubsequences: true)
        guard words.count >= 2, words[0].uppercased() == "JOIN" else { return }
        for name in words[1].split(separator: ",") {
            leaving.remove(pageID(for: String(name)))
            askedFor.insert(pageID(for: String(name)))
        }
    }

    /// Whether something from the network may be shown on the page of
    /// this channel or person: the page is there, or the user asked for
    /// the channel, or there are not too many pages yet.
    private func hasRoom(forPageOf name: String) -> Bool {
        let id = pageID(for: name)
        return position(of: id) != nil || askedFor.contains(id) || buffers.count < pagesKept
    }

    private func position(of id: BufferID) -> Int? {
        buffers.firstIndex { $0.id == id }
    }

    /// The position of the page for this channel or person, which is made
    /// when it does not exist yet.
    private func ensureBuffer(named name: String) -> Int {
        let id = pageID(for: name)
        if let existing = position(of: id) {
            return existing
        }
        let kind: Buffer.Kind = MessageRouter.isChannel(name) ? .channel : .query
        buffers.append(Buffer(id: id, kind: kind, name: name))
        return buffers.count - 1
    }

    /// Adds a line to a page. Whatever the text holds, it is shown as one
    /// line: much of what is added carries words from the network.
    ///
    /// - Parameter sentAt: When the server says it was said, if it does.
    ///   A bouncer that plays back what we missed gives the time of the
    ///   original.
    private func add(
        _ kind: ChatLine.Kind, _ text: String, to id: BufferID, sentAt: Date? = nil
    ) {
        let slot = position(of: id) ?? 0
        let arrived = now()
        // A server whose clock runs ahead does not get to say that
        // something will be said later.
        let time = min(sentAt ?? arrived, arrived)
        buffers[slot].lines.append(ChatLine(
            id: nextLineID, kind: kind, text: DisplayText.singleLine(text), time: time
        ))
        nextLineID += 1
        let excess = buffers[slot].lines.count - linesKeptPerBuffer
        if excess > 0 {
            buffers[slot].lines.removeFirst(excess)
        }
    }
}

/// Counts the events that wait to be shown, and holds the thread that
/// brings more while there are too many.
private final class Backlog: @unchecked Sendable {
    private let condition = NSCondition()
    private let limit: Int
    private var waiting = 0

    init(limit: Int) {
        self.limit = limit
    }

    /// Counts one more event, after waiting until there is room for it.
    /// The main thread is never held: it is the one that makes room.
    func waitForRoom() {
        condition.lock()
        if !Thread.isMainThread {
            while waiting >= limit {
                condition.wait()
            }
        }
        waiting += 1
        condition.unlock()
    }

    /// Says that an event has been shown.
    func taken() {
        condition.lock()
        waiting -= 1
        condition.signal()
        condition.unlock()
    }
}
