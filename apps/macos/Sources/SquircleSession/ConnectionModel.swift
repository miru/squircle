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
    /// Called with everything another person says, in a channel or to us.
    /// Notifications are made from it.
    @ObservationIgnored public var onIncomingMessage: ((IncomingMessage) -> Void)?

    @ObservationIgnored private let open: ConnectionOpener
    @ObservationIgnored private let linesKeptPerBuffer: Int
    @ObservationIgnored private var connection: (any ConnectionHandle)?
    @ObservationIgnored private var pump: Task<Void, Never>?
    @ObservationIgnored private nonisolated let events: AsyncStream<ConnectionEvent>.Continuation
    /// Our nickname: the one asked for, then the one the server gave us.
    @ObservationIgnored private var nick = ""
    /// The channels to join once the server welcomes us. The first one is
    /// then shown.
    @ObservationIgnored private var channelsToJoin: [String] = []
    @ObservationIgnored private var channelToShow: BufferID?
    @ObservationIgnored private var nextLineID = 0
    @ObservationIgnored private let now: @Sendable () -> Date
    /// When the server welcomed us on the connection that is open now.
    @ObservationIgnored private var welcomedAt: Date?

    /// - Parameters:
    ///   - open: Opens the connection. Tests pass a stand-in.
    ///   - linesKeptPerBuffer: How many lines a page keeps; older ones are
    ///     dropped, so that a long session does not grow without end.
    ///   - now: The time. Tests pass a clock of their own.
    public init(
        open: @escaping ConnectionOpener = { settings, listener in
            try IrcConnection.open(settings: settings, listener: listener)
        },
        linesKeptPerBuffer: Int = 5000,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.open = open
        self.now = now
        self.linesKeptPerBuffer = max(1, linesKeptPerBuffer)
        let (stream, continuation) = AsyncStream.makeStream(of: ConnectionEvent.self)
        events = continuation
        pump = Task { [weak self] in
            for await event in stream {
                self?.apply(event)
            }
        }
    }

    deinit {
        events.finish()
    }

    /// The page being read.
    public var selected: Buffer {
        buffers.first { $0.id == selectedID } ?? buffers[0]
    }

    /// The page of this channel or person, whatever the letter case.
    public func buffer(named name: String) -> Buffer? {
        let id = BufferID(name: name)
        return buffers.first { $0.id == id }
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

    /// Opens a connection. `channels` are joined once the server welcomes
    /// us. Does nothing while a connection is already open.
    public func connect(settings: ConnectionSettings, joining channels: [String] = []) {
        guard connection == nil else { return }
        phase = .connecting
        nick = settings.nick
        channelsToJoin = channels
        channelToShow = nil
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

    /// Takes a line typed by the user: a command after a slash, or text to
    /// say on the page being read.
    public func submit(_ input: String) {
        let page = selected
        let target = page.kind == .server ? "" : page.name
        guard let outgoing = InputParser.parse(input, target: target) else { return }
        guard let connection else {
            add(.error, "Not connected.", to: page.id)
            return
        }
        if case .waitingToReconnect = phase {
            if case .raw(let line) = outgoing,
               line.split(separator: " ").first?.uppercased() == "QUIT" {
                // There is no server to say it to, but what it asks for
                // can be done: stop trying.
                connection.quit(reason: nil)
                return
            }
            // The core would only hand it back. Saying so here keeps the
            // words from being shown as said.
            add(.error, "Not connected. Squircle is trying to connect again.", to: page.id)
            return
        }
        do {
            switch outgoing {
            case .raw(let line):
                // Not shown: a command can carry a password.
                try connection.sendRaw(line: line)
            case .message(let destination, let text):
                try connection.send(message: IrcMessage(
                    tags: [],
                    source: nil,
                    command: "PRIVMSG",
                    params: [destination, text]
                ))
                // The server does not send our own words back to us.
                add(.message, "<\(nick)> \(text)", to: page.id)
            case .missingTarget:
                add(
                    .error,
                    "Choose a channel on the left to speak in, or type /join #channel.",
                    to: page.id
                )
            }
        } catch {
            add(.error, "Could not send: \(String(describing: error))", to: page.id)
        }
    }

    /// Leaves the server, or stops trying to get back to it. The connection
    /// ends when the core reports it.
    public func disconnect() {
        connection?.quit(reason: nil)
    }

    // IrcConnectionListener. Called from a thread of the core.
    public nonisolated func onEvent(event: ConnectionEvent) {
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
            let slot = ensureBuffer(named: channel)
            buffers[slot].isJoined = true
            if buffers[slot].id == channelToShow {
                channelToShow = nil
                select(buffers[slot].id)
            }
        case .channelLeft(let channel):
            if let slot = position(of: BufferID(name: channel)) {
                buffers[slot].isJoined = false
            }
        case .topicChanged(let channel, let topic):
            buffers[ensureBuffer(named: channel)].topic = topic
        case .nickChanged(let given):
            nick = given
            if case .registered = phase {
                phase = .registered(nick: given)
            }
            add(.status, "You are now known as \(given)", to: .server)
        case .connectionLost(let reason, let description, let seconds):
            // The connection object stays: the core opens the next
            // connection on it, and goes back into the channels by itself.
            phase = .waitingToReconnect(reason: description)
            welcomedAt = nil
            for slot in buffers.indices {
                buffers[slot].isJoined = false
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
            welcomedAt = nil
            phase = .disconnected(reason: description)
            for slot in buffers.indices {
                buffers[slot].isJoined = false
            }
            add(.status, "Disconnected: \(description)", to: .server)
        }
    }

    private func show(_ message: IrcMessage) {
        guard let routed = MessageRouter.route(message, ownNick: nick) else { return }
        switch routed.destination {
        case .server:
            add(routed.kind, routed.text, to: .server)
        case .buffer(let name):
            let slot = ensureBuffer(named: name)
            add(routed.kind, routed.text, to: buffers[slot].id)
            let beingRead = isVisible && buffers[slot].id == selectedID
            if routed.kind == .message, !beingRead {
                buffers[slot].unread += 1
            }
            if let onIncomingMessage,
               let incoming = IncomingMessage(
                   message,
                   ownNick: nick,
                   secondsSinceWelcome: welcomedAt.map { now().timeIntervalSince($0) }
               ) {
                onIncomingMessage(incoming)
            }
        }
    }

    private func joinChannelsAskedFor() {
        guard let connection else { return }
        let channels = channelsToJoin
        channelsToJoin = []
        for channel in channels {
            do {
                try connection.send(message: IrcMessage(
                    tags: [],
                    source: nil,
                    command: "JOIN",
                    params: [channel]
                ))
                if channelToShow == nil {
                    channelToShow = BufferID(name: channel)
                }
            } catch {
                add(.error, "Could not join \(channel): \(String(describing: error))", to: .server)
            }
        }
    }

    private func position(of id: BufferID) -> Int? {
        buffers.firstIndex { $0.id == id }
    }

    /// The position of the page for this channel or person, which is made
    /// when it does not exist yet.
    private func ensureBuffer(named name: String) -> Int {
        let id = BufferID(name: name)
        if let existing = position(of: id) {
            return existing
        }
        let kind: Buffer.Kind = MessageRouter.isChannel(name) ? .channel : .query
        buffers.append(Buffer(id: id, kind: kind, name: name))
        return buffers.count - 1
    }

    private func add(_ kind: ChatLine.Kind, _ text: String, to id: BufferID) {
        let slot = position(of: id) ?? 0
        buffers[slot].lines.append(ChatLine(id: nextLineID, kind: kind, text: text))
        nextLineID += 1
        let excess = buffers[slot].lines.count - linesKeptPerBuffer
        if excess > 0 {
            buffers[slot].lines.removeFirst(excess)
        }
    }
}
