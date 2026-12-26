import Observation
import SquircleCore

/// What one connection shows on screen and accepts from the user.
///
/// The core reports events on a thread of its own. The model passes each
/// one through a stream to the main actor, which keeps them in order.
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
        /// The connection has ended.
        case disconnected(reason: String)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var lines: [ChatLine] = []
    /// Where plain text goes: a channel or a nickname.
    public var target = ""

    @ObservationIgnored private let open: ConnectionOpener
    @ObservationIgnored private var connection: (any ConnectionHandle)?
    @ObservationIgnored private var pump: Task<Void, Never>?
    @ObservationIgnored private nonisolated let events: AsyncStream<ConnectionEvent>.Continuation
    /// Our nickname: the one asked for, then the one the server gave us.
    @ObservationIgnored private var nick = ""
    /// The channel to join once the server welcomes us.
    @ObservationIgnored private var channelToJoin: String?
    @ObservationIgnored private var nextLineID = 0

    public init(open: @escaping ConnectionOpener = { settings, listener in
        try IrcConnection.open(settings: settings, listener: listener)
    }) {
        self.open = open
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

    /// Opens a connection. `channel` is joined once the server welcomes us.
    /// Does nothing while a connection is already open.
    public func connect(settings: ConnectionSettings, joining channel: String?) {
        guard connection == nil else { return }
        phase = .connecting
        nick = settings.nick
        channelToJoin = channel
        add(.status, "Connecting to \(settings.host):\(settings.port)")
        do {
            connection = try open(settings, self)
        } catch {
            let reason = String(describing: error)
            phase = .disconnected(reason: reason)
            add(.error, "Could not connect: \(reason)")
        }
    }

    /// Takes a line typed by the user: a command after a slash, or text for
    /// the current target.
    public func submit(_ input: String) {
        guard let outgoing = InputParser.parse(input, target: target) else { return }
        guard let connection else {
            add(.error, "Not connected.")
            return
        }
        do {
            switch outgoing {
            case .raw(let line):
                try connection.sendRaw(line: line)
            case .message(let destination, let text):
                try connection.send(message: IrcMessage(
                    tags: [],
                    source: nil,
                    command: "PRIVMSG",
                    params: [destination, text]
                ))
                // The server does not send our own words back to us.
                add(.message, MessageFormatter.said(by: nick, to: destination, text))
            case .missingTarget:
                add(.error, "Nowhere to send this: join a channel or choose a target first.")
            }
        } catch {
            add(.error, "Could not send: \(String(describing: error))")
        }
    }

    /// Leaves the server. The connection ends when the core reports it.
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
            add(.status, "Connected")
        case .received(let message):
            if let text = MessageFormatter.describe(message) {
                add(.message, text)
            }
        case .registered(let given):
            nick = given
            phase = .registered(nick: given)
            add(.status, "Registered as \(given)")
            joinChannelAskedFor()
        case .loggedIn(let account):
            add(.status, "Logged in as \(account)")
        case .authenticationFailed(let reason):
            add(.error, "Logging in failed: \(reason)")
        case .nickRejected(let rejected, let trying):
            if let trying {
                add(.status, "The nickname \(rejected) was refused; trying \(trying)")
            } else {
                add(.error, "The nickname \(rejected) was refused and there is no other to try")
            }
        case .serverError(let text):
            add(.error, "The server reported an error: \(text)")
        case .unusableLine(let description):
            add(.error, "A line from the server could not be used: \(description)")
        case .sendFailed(_, let description):
            add(.error, "Could not send: \(description)")
        case .disconnected(_, let description):
            connection = nil
            phase = .disconnected(reason: description)
            add(.status, "Disconnected: \(description)")
        }
    }

    private func joinChannelAskedFor() {
        guard let channel = channelToJoin, let connection else { return }
        channelToJoin = nil
        do {
            try connection.send(message: IrcMessage(
                tags: [],
                source: nil,
                command: "JOIN",
                params: [channel]
            ))
            target = channel
        } catch {
            add(.error, "Could not join \(channel): \(String(describing: error))")
        }
    }

    private func add(_ kind: ChatLine.Kind, _ text: String) {
        lines.append(ChatLine(id: nextLineID, kind: kind, text: text))
        nextLineID += 1
    }
}
