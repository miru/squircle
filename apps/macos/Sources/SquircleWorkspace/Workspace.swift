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
    /// Called with everything another person says on any server, and the
    /// server it was said on.
    @ObservationIgnored public var onMessage: ((UUID, IncomingMessage) -> Void)?

    @ObservationIgnored private let makeSession: @MainActor () -> ConnectionModel
    @ObservationIgnored private var started = false

    /// - Parameter makeSession: Makes the connection of one server. Tests
    ///   pass one that goes nowhere.
    public init(
        servers: ServerList,
        makeSession: @escaping @MainActor () -> ConnectionModel = { ConnectionModel() }
    ) {
        self.servers = servers
        self.makeSession = makeSession
        matchSessionsToServers()
    }

    /// The page on screen.
    public var selection: Place? {
        guard let id = selectedServer, let session = sessions[id] else { return nil }
        return Place(server: id, buffer: session.selectedID)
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

    /// Adds a channel to a server: joins it now when connected, shows its
    /// page, and saves it with the server so that it is joined on every
    /// later connection. Returns `false`, and does nothing, when the name
    /// cannot be a channel's or the server is not there.
    ///
    /// Throws when the server could not be saved. The channel is joined
    /// all the same.
    @discardableResult
    public func addChannel(_ typed: String, to id: UUID) throws -> Bool {
        guard let name = ChannelName.normalized(typed),
              var profile = servers.profile(id), let session = sessions[id]
        else { return false }
        let page = BufferID(name: name)
        session.join(name)
        select(Place(server: id, buffer: page))
        if !profile.channels.contains(where: { BufferID(name: $0) == page }) {
            profile.channels.append(name)
            try servers.save(profile)
        }
        return true
    }

    /// Removes a page from the list. A channel is left, and is no longer
    /// joined when its server connects. The server's own page stays.
    ///
    /// Throws when the server could not be saved. The page is removed all
    /// the same.
    public func removePage(_ place: Place) throws {
        guard place.buffer != .server, let session = sessions[place.server] else { return }
        session.close(place.buffer)
        guard var profile = servers.profile(place.server) else { return }
        let kept = profile.channels.filter { BufferID(name: $0) != place.buffer }
        if kept != profile.channels {
            profile.channels = kept
            try servers.save(profile)
        }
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

    /// Gives every saved server a connection and ends those of servers
    /// that are no longer saved.
    private func matchSessionsToServers() {
        let saved = Set(servers.profiles.map(\.id))
        for (id, session) in sessions where !saved.contains(id) {
            session.disconnect()
            sessions[id] = nil
        }
        for id in saved where sessions[id] == nil {
            let session = makeSession()
            session.setVisible(false)
            session.onIncomingMessage = { [weak self] message in
                self?.onMessage?(id, message)
            }
            sessions[id] = session
        }
        if let id = selectedServer, sessions[id] == nil {
            selectedServer = nil
        }
    }
}
