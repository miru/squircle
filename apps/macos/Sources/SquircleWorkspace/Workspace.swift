import Foundation
import Observation
import SquircleCore
import SquircleServers
import SquircleSession

/// Everything the window shows: the saved servers and a connection for
/// each of them. Any number of them can be connected at the same time.
@MainActor
@Observable
public final class Workspace {
    /// One page of one server.
    public struct Place: Hashable, Sendable {
        public var server: UUID
        public var buffer: BufferID

        public init(server: UUID, buffer: BufferID = .server) {
            self.server = server
            self.buffer = buffer
        }
    }

    public let servers: ServerList
    /// The connection of each saved server. It is there whether or not it
    /// is connected, and keeps its pages when the connection ends.
    public private(set) var sessions: [UUID: ConnectionModel] = [:]
    /// The server whose pages are on screen.
    public private(set) var selectedServer: UUID?
    /// What was said lately on every page of every server.
    public let activity = ActivityFeed()

    /// How much older than its arrival a message may be and still count
    /// as said now. A bouncer plays back what was said while we were away
    /// when we connect; that is history, and it stays out of `activity`.
    /// The allowance covers clocks that disagree and a short loss of the
    /// connection.
    public static let historyAge: TimeInterval = 120

    @ObservationIgnored private let makeSession: @MainActor () -> ConnectionModel
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var started = false

    /// - Parameters:
    ///   - makeSession: Makes the connection of one server. Tests pass one
    ///     that goes nowhere.
    ///   - now: The time. Tests pass a clock of their own.
    public init(
        servers: ServerList,
        makeSession: @escaping @MainActor () -> ConnectionModel = { ConnectionModel() },
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.servers = servers
        self.makeSession = makeSession
        self.now = now
        matchSessionsToServers()
    }

    /// The page on screen.
    public var selection: Place? {
        guard let id = selectedServer, let session = sessions[id] else { return nil }
        return Place(server: id, buffer: session.selectedID)
    }

    /// What was said lately on the pages other than the one on screen,
    /// the newest last.
    public var otherActivity: [ActivityFeed.Entry] {
        let here = selection
        return activity.entries.filter { $0.place != here }
    }

    public var selectedProfile: ServerProfile? {
        selectedServer.flatMap { servers.profile($0) }
    }

    public var selectedSession: ConnectionModel? {
        selectedServer.flatMap { sessions[$0] }
    }

    /// Shows a page. What is said on the other servers from then on counts
    /// as unread.
    public func select(_ place: Place?) {
        guard let place, let session = sessions[place.server] else {
            selectedSession?.setVisible(false)
            selectedServer = nil
            return
        }
        if selectedServer != place.server {
            selectedSession?.setVisible(false)
        }
        selectedServer = place.server
        session.select(place.buffer)
        session.setVisible(true)
    }

    /// Connects a saved server, with its saved password. Does nothing
    /// while it is already connected.
    public func connect(_ id: UUID) {
        guard let profile = servers.profile(id), let session = sessions[id] else { return }
        let password: String?
        do {
            password = try servers.password(for: id)
        } catch {
            // Connecting without it would only be refused, or worse, let
            // us in as somebody else.
            session.report("The saved password could not be read: \(String(describing: error))")
            return
        }
        session.connect(settings: profile.settings(serverPassword: password), joining: profile.channels)
    }

    public func disconnect(_ id: UUID) {
        sessions[id]?.disconnect()
    }

    /// Shows the first server and connects those marked to connect when
    /// the app starts. Does this once, however often it is called.
    public func start() {
        guard !started else { return }
        started = true
        if selectedServer == nil, let first = servers.profiles.first {
            select(Place(server: first.id))
        }
        for profile in servers.profiles where profile.connectsAtLaunch {
            connect(profile.id)
        }
    }

    /// Saves a new or changed server. A new one is shown at once.
    public func save(_ profile: ServerProfile, password: PasswordChange = .keep) throws {
        let isNew = servers.profile(profile.id) == nil
        defer {
            // The server may have been saved even when its password was not.
            matchSessionsToServers()
            if isNew, sessions[profile.id] != nil {
                select(Place(server: profile.id))
            }
        }
        try servers.save(profile, password: password)
    }

    /// Disconnects a server and forgets it, its pages and its password.
    public func remove(_ id: UUID) throws {
        defer {
            matchSessionsToServers()
            if selectedServer == id || selectedServer == nil {
                select(servers.profiles.first.map { Place(server: $0.id) })
            }
        }
        try servers.remove(id)
    }

    /// Adds what was said on a server to `activity`, unless it is history.
    private func note(_ utterance: Utterance, on server: UUID) {
        let arrived = now()
        if let sent = utterance.sentAt, arrived.timeIntervalSince(sent) > Self.historyAge {
            return
        }
        activity.add(
            place: Place(server: server, buffer: utterance.buffer),
            bufferName: utterance.bufferName,
            text: utterance.text,
            // A server whose clock runs ahead does not get to say that
            // something will be said later.
            time: min(utterance.sentAt ?? arrived, arrived)
        )
    }

    /// Gives every saved server a connection and ends those of servers
    /// that are no longer saved.
    private func matchSessionsToServers() {
        let saved = Set(servers.profiles.map(\.id))
        for (id, session) in sessions where !saved.contains(id) {
            session.disconnect()
            session.onUtterance = nil
            sessions[id] = nil
            activity.remove(server: id)
        }
        for id in saved where sessions[id] == nil {
            let session = makeSession()
            session.setVisible(false)
            session.onUtterance = { [weak self] utterance in
                self?.note(utterance, on: id)
            }
            sessions[id] = session
        }
        if let id = selectedServer, sessions[id] == nil {
            selectedServer = nil
        }
    }
}
