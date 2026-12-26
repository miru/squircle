import Foundation
import Observation

/// The servers the user has saved, in the order they were added.
@MainActor
@Observable
public final class ServerList {
    public private(set) var profiles: [ServerProfile] = []
    public private(set) var problem: String?

    public init(storage: any ServerStorage, vault: any PasswordVault) {}

    public func profile(_ id: UUID) -> ServerProfile? { nil }

    public func save(_ profile: ServerProfile, password: PasswordChange = .keep) throws {}

    public func remove(_ id: UUID) throws {}

    public func password(for id: UUID) throws -> String? { nil }

    public func hasPassword(_ id: UUID) -> Bool { false }
}
