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
    /// How much older than its arrival a message may be and still count
    /// as said now. A bouncer plays back what was said while we were away
    /// when we connect; that is history, and it stays out of `activity`.
    /// The allowance covers clocks that disagree and a short loss of the
    /// connection.
    public static let historyAge: TimeInterval = 120
    /// The servers the user is to be asked about, in the order they came
    /// up: each has a password and no encryption, and nobody has agreed
    /// yet to send the one without the other. Answer with
    /// `answerPasswordQuestion`.
    public private(set) var passwordQuestions: [UUID] = []
    /// The server on which a typed password waits for the user's answer,
    /// if there is one. Answer on its session.
    public var typedPasswordQuestion: UUID? {
        servers.profiles.first { sessions[$0.id]?.asksAboutTypedPassword == true }?.id
    }
    /// What was said lately on every page of every server.
    public let activity = ActivityFeed()
    /// Called with everything another person says on any server, and the
    /// server it was said on.
    @ObservationIgnored public var onMessage: ((UUID, IncomingMessage) -> Void)?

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
    /// the newest last. What was said on a page that has been removed
    /// since is left out: there is nowhere to go to from it.
    public var otherActivity: [ActivityFeed.Entry] {
        let here = selection
        var pages: [UUID: Set<BufferID>] = [:]
        for (id, session) in sessions {
            pages[id] = Set(session.buffers.map(\.id))
        }
        return activity.entries.filter { entry in
            entry.place != here && pages[entry.place.server]?.contains(entry.place.buffer) == true
        }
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
        let hasPassword = !(password ?? "").isEmpty
        if hasPassword, !profile.useTls, !profile.allowsUnencryptedLogin {
            // Anybody on the way could read it. The user decides.
            if !passwordQuestions.contains(id) {
                passwordQuestions.append(id)
            }
            return
        }
        session.connect(settings: profile.settings(serverPassword: password), joining: profile.channels)
    }

    /// Takes the user's answer on sending a server's password without
    /// encryption. A yes is saved with the server, so that it is asked
    /// once, and the server is connected. A no leaves it unconnected.
    ///
    /// Throws when the answer could not be saved. Nothing is connected
    /// then: the next attempt asks again.
    public func answerPasswordQuestion(for id: UUID, send: Bool) throws {
        passwordQuestions.removeAll { $0 == id }
        guard var profile = servers.profile(id) else { return }
        guard send else {
            sessions[id]?.report("Not connected: the password would be sent without encryption.")
            return
        }
        profile.allowsUnencryptedLogin = true
        try servers.save(profile)
        connect(id)
    }

    public func disconnect(_ id: UUID) {
        sessions[id]?.disconnect()
    }

    /// Leaves every server, as when the app is about to end. Returns how
    /// many connections were asked to end.
    @discardableResult
    public func disconnectAll() -> Int {
        sessions.values.reduce(0) { $0 + ($1.disconnect() ? 1 : 0) }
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
        let page = session.pageID(for: name)
        session.join(name)
        select(Place(server: id, buffer: page))
        if !profile.channels.contains(where: { session.pageID(for: $0) == page }) {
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
        let kept = profile.channels.filter { session.pageID(for: $0) != place.buffer }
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

    /// Saves a new or changed server. A new one is shown at once. Whether
    /// its password may be sent without encryption stays as it was saved,
    /// unless the address changed: then it is to be asked again.
    public func save(_ profile: ServerProfile, password: PasswordChange = .keep) throws {
        var profile = profile
        let saved = servers.profile(profile.id)
        let isNew = saved == nil
        if let saved {
            // The form to edit a server knows nothing of what was agreed
            // to; that was sending the password to the saved address.
            let sameAddress = saved.host == profile.host && saved.port == profile.port
            profile.allowsUnencryptedLogin = sameAddress && saved.allowsUnencryptedLogin
        }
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
            session.onIncomingMessage = { [weak self] message in
                self?.onMessage?(id, message)
            }
            sessions[id] = session
        }
        if let id = selectedServer, sessions[id] == nil {
            selectedServer = nil
        }
        passwordQuestions.removeAll { !saved.contains($0) }
    }
}
