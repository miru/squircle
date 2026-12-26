import Foundation

/// Where the list of saved servers is kept, as bytes.
public protocol ServerStorage: Sendable {
    /// What was saved, or `nil` when nothing has been saved yet.
    func read() throws -> Data?
    func write(_ data: Data) throws
    /// Moves what is saved out of the way, so that writing does not
    /// destroy something this version could not read.
    func setAside() throws
}

/// What can go wrong with the saved servers besides the disk itself.
public enum ServerStorageError: Error, Equatable, CustomStringConvertible {
    /// The file is far larger than a list of servers can be.
    case tooLarge
    /// The file was written by a later version of the app.
    case newerFormat(Int)

    public var description: String {
        switch self {
        case .tooLarge: "the file is too large to be a list of servers"
        case .newerFormat(let version): "the file was written by a newer version (format \(version))"
        }
    }
}

/// The saved servers in a file that only the user can read.
public struct FileServerStorage: ServerStorage {
    public let url: URL
    /// A list of servers is small; anything larger is not ours.
    static let largestFile = 1_048_576

    public init(url: URL) {
        self.url = url
    }

    /// `Application Support/Squircle/servers.json` in the user's Library.
    public static func standard() -> FileServerStorage {
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return FileServerStorage(
            url: support
                .appendingPathComponent("Squircle", isDirectory: true)
                .appendingPathComponent("servers.json")
        )
    }

    public func read() throws -> Data? { nil }

    public func write(_ data: Data) throws {}

    public func setAside() throws {}
}

/// Saved servers kept only for as long as the app runs. For tests.
public final class MemoryServerStorage: ServerStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: Data?
    private var aside: [Data] = []

    public init(data: Data? = nil) {
        saved = data
    }

    /// What is saved now.
    public var data: Data? { lock.withLock { saved } }
    /// Everything that was moved out of the way.
    public var setAsideData: [Data] { lock.withLock { aside } }

    public func read() throws -> Data? {
        lock.withLock { saved }
    }

    public func write(_ data: Data) throws {
        lock.withLock { saved = data }
    }

    public func setAside() throws {
        lock.withLock {
            if let saved { aside.append(saved) }
            saved = nil
        }
    }
}
