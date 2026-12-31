import Darwin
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
    /// In the App Sandbox, macOS gives the app a Library of its own.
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

    /// Where the servers were saved by versions that did not run in the
    /// App Sandbox: the same place, in the Library of the given home
    /// folder.
    public static func earlier(home: URL) -> FileServerStorage {
        FileServerStorage(
            url: home
                .appendingPathComponent("Library/Application Support/Squircle", isDirectory: true)
                .appendingPathComponent("servers.json")
        )
    }

    /// Copies the servers saved at `earlier` to this place, when nothing
    /// is saved here yet. What is at `earlier` stays as it is, so that an
    /// older version of the app still finds it.
    ///
    /// - Returns: Whether anything was copied.
    @discardableResult
    public func adopt(from earlier: FileServerStorage) throws -> Bool {
        guard earlier.url.standardizedFileURL != url.standardizedFileURL else { return false }
        guard !FileManager.default.fileExists(atPath: url.path) else { return false }
        guard let data = try earlier.read() else { return false }
        try write(data)
        return true
    }

    public func read() throws -> Data? {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return nil }
        let size = try files.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        guard (size?.intValue ?? 0) <= Self.largestFile else { throw ServerStorageError.tooLarge }
        return try Data(contentsOf: url)
    }

    public func write(_ data: Data) throws {
        let files = FileManager.default
        let directory = url.deletingLastPathComponent()
        try files.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        // Create the replacement file already restricted to the user (0600),
        // then move it into place atomically so it is never readable by others.
        let temp = directory.appendingPathComponent(".servers.\(UUID().uuidString).tmp")
        guard files.createFile(
            atPath: temp.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if Darwin.rename(temp.path, url.path) != 0 {
            let code = errno
            try? files.removeItem(at: temp)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    public func setAside() throws {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return }
        let aside = url.deletingPathExtension().appendingPathExtension("unreadable.json")
        if files.fileExists(atPath: aside.path) {
            try files.removeItem(at: aside)
        }
        try files.moveItem(at: url, to: aside)
    }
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
