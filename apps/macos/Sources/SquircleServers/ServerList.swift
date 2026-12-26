import Foundation
import Observation

/// The file of saved servers: a format number and the servers.
struct SavedServers: Codable {
    static let currentVersion = 1

    var version: Int
    var servers: [ServerProfile]

    init(servers: [ServerProfile]) {
        version = Self.currentVersion
        self.servers = servers
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        // A newer version may mean things by its fields that this one
        // would get wrong, and saving would then lose them.
        guard version <= Self.currentVersion else { throw ServerStorageError.newerFormat(version) }
        servers = try values.decode([ServerProfile].self, forKey: .servers)
    }
}

/// The servers the user has saved, in the order they were added.
///
/// Every change is written at once. Passwords go to the vault and never to
/// the storage.
@MainActor
@Observable
public final class ServerList {
    public private(set) var profiles: [ServerProfile] = []
    /// Why the saved servers could not be read, when they could not. The
    /// list is then empty, and what was saved is moved aside, not lost,
    /// the first time something new is saved.
    public private(set) var problem: String?

    @ObservationIgnored private let storage: any ServerStorage
    @ObservationIgnored private let vault: any PasswordVault
    @ObservationIgnored private var unreadable = false

    public init(storage: any ServerStorage, vault: any PasswordVault) {
        self.storage = storage
        self.vault = vault
        do {
            guard let data = try storage.read() else { return }
            var seen = Set<UUID>()
            // Two servers cannot share an identifier: the first one wins.
            profiles = try JSONDecoder().decode(SavedServers.self, from: data).servers
                .filter { seen.insert($0.id).inserted }
        } catch {
            unreadable = true
            problem = "The saved servers could not be read: \(Self.describe(error))"
        }
    }

    public func profile(_ id: UUID) -> ServerProfile? {
        profiles.first { $0.id == id }
    }

    /// Adds a server, or replaces the saved one with the same identifier.
    /// When the password cannot be saved, the server itself still is.
    public func save(_ profile: ServerProfile, password: PasswordChange = .keep) throws {
        var next = profiles
        if let slot = next.firstIndex(where: { $0.id == profile.id }) {
            next[slot] = profile
        } else {
            next.append(profile)
        }
        try write(next)
        profiles = next
        switch password {
        case .keep: break
        case .set(let secret): try vault.setPassword(secret, for: profile.id)
        case .remove: try vault.removePassword(for: profile.id)
        }
    }

    /// Forgets a server and its password.
    public func remove(_ id: UUID) throws {
        let next = profiles.filter { $0.id != id }
        try write(next)
        profiles = next
        try vault.removePassword(for: id)
    }

    /// The server's saved password, or `nil` when it has none.
    public func password(for id: UUID) throws -> String? {
        try vault.password(for: id)
    }

    /// Whether a password is saved for the server. `false` when that
    /// cannot be told.
    public func hasPassword(_ id: UUID) -> Bool {
        (try? vault.hasPassword(for: id)) ?? false
    }

    private func write(_ list: [ServerProfile]) throws {
        if unreadable {
            try storage.setAside()
            unreadable = false
            problem = nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try storage.write(try encoder.encode(SavedServers(servers: list)))
    }

    /// Says what went wrong without repeating what the file holds.
    private static func describe(_ error: any Error) -> String {
        if error is DecodingError {
            return "the file is not in the form this version writes"
        }
        if let known = error as? ServerStorageError {
            return known.description
        }
        return error.localizedDescription
    }
}
