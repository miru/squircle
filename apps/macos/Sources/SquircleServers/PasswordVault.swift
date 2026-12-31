import Foundation
import Security

/// What to do with a server's saved password.
public enum PasswordChange: Equatable, Sendable {
    /// Leave it as it is.
    case keep
    /// Save this one in its place.
    case set(String)
    /// Delete it.
    case remove
}

/// Where server passwords are kept, apart from everything else that is
/// saved about a server.
public protocol PasswordVault: Sendable {
    /// Whether a password is saved, without reading it.
    func hasPassword(for id: UUID) throws -> Bool
    /// The saved password, or `nil` when there is none.
    func password(for id: UUID) throws -> String?
    func setPassword(_ password: String, for id: UUID) throws
    /// Deletes the saved password. Not an error when there is none.
    func removePassword(for id: UUID) throws
}

/// The keychain refused or failed. The description never holds a password.
public struct VaultError: Error, Equatable, CustomStringConvertible {
    public let status: Int32

    public init(status: Int32) {
        self.status = status
    }

    public var description: String {
        let message = SecCopyErrorMessageString(status, nil) as String?
        return message ?? "keychain error \(status)"
    }
}

/// Passwords in the user's login keychain, one item for each server.
public struct KeychainVault: PasswordVault {
    private let service: String

    /// - Parameter service: The name the items are filed under.
    public init(service: String = "Squircle server password") {
        self.service = service
    }

    private func item(_ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
        ]
    }

    public func hasPassword(for id: UUID) throws -> Bool {
        var query = item(id)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        // Nothing is asked back, so the secret itself is not read.
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        switch status {
        case errSecSuccess: return true
        case errSecItemNotFound: return false
        default: throw VaultError(status: status)
        }
    }

    public func password(for id: UUID) throws -> String? {
        var query = item(id)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw VaultError(status: status) }
        guard let data = found as? Data, let text = String(data: data, encoding: .utf8) else {
            throw VaultError(status: errSecDecode)
        }
        return text
    }

    public func setPassword(_ password: String, for id: UUID) throws {
        let secret = Data(password.utf8)
        let change: [String: Any] = [
            kSecValueData as String: secret,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(item(id) as CFDictionary, change as CFDictionary)
        if status == errSecItemNotFound {
            var new = item(id)
            new[kSecValueData as String] = secret
            new[kSecAttrLabel as String] = "Squircle server password"
            new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VaultError(status: status) }
    }

    public func removePassword(for id: UUID) throws {
        let status = SecItemDelete(item(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VaultError(status: status)
        }
    }
}

/// Passwords kept only for as long as the app runs. For tests.
public final class MemoryVault: PasswordVault, @unchecked Sendable {
    private let lock = NSLock()
    private var passwords: [UUID: String] = [:]
    private var failure: VaultError?

    public init() {}

    /// Makes every later call fail, the way a locked keychain would.
    public func fail(with error: VaultError?) {
        lock.withLock { failure = error }
    }

    public func hasPassword(for id: UUID) throws -> Bool {
        try lock.withLock {
            if let failure { throw failure }
            return passwords[id] != nil
        }
    }

    public func password(for id: UUID) throws -> String? {
        try lock.withLock {
            if let failure { throw failure }
            return passwords[id]
        }
    }

    public func setPassword(_ password: String, for id: UUID) throws {
        try lock.withLock {
            if let failure { throw failure }
            passwords[id] = password
        }
    }

    public func removePassword(for id: UUID) throws {
        try lock.withLock {
            if let failure { throw failure }
            passwords[id] = nil
        }
    }
}
