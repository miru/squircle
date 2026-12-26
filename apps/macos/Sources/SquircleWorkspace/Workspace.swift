import Foundation
import Observation
import SquircleCore
import SquircleServers
import SquircleSession

/// Everything the window shows: the saved servers and a connection for
/// each of them.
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
    public private(set) var sessions: [UUID: ConnectionModel] = [:]
    public private(set) var selectedServer: UUID?

    public init(
        servers: ServerList,
        makeSession: @escaping @MainActor () -> ConnectionModel = { ConnectionModel() }
    ) {
        self.servers = servers
    }

    public var selection: Place? { nil }

    public var selectedProfile: ServerProfile? { nil }

    public var selectedSession: ConnectionModel? { nil }

    public func select(_ place: Place?) {}

    public func connect(_ id: UUID) {}

    public func disconnect(_ id: UUID) {}

    public func start() {}

    public func save(_ profile: ServerProfile, password: PasswordChange = .keep) throws {}

    public func remove(_ id: UUID) throws {}
}
