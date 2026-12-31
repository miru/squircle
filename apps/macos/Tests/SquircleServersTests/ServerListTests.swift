import Foundation
import SquircleServers
import Testing

@Suite @MainActor struct ServerListTests {
    private let cafe = ServerProfile(name: "Cafe", host: "irc.example.net", nick: "alice")
    private let club = ServerProfile(name: "Club", host: "irc.example.org", nick: "alice")

    @Test func startsEmptyWhenNothingWasSaved() {
        let list = ServerList(storage: MemoryServerStorage(), vault: MemoryVault())
        #expect(list.profiles.isEmpty)
        #expect(list.problem == nil)
    }

    @Test func whatIsSavedIsThereTheNextTime() throws {
        let storage = MemoryServerStorage()
        let vault = MemoryVault()
        let list = ServerList(storage: storage, vault: vault)
        try list.save(cafe, password: .set("alice:sesame"))
        try list.save(club)
        #expect(list.profiles == [cafe, club])

        let again = ServerList(storage: storage, vault: vault)
        #expect(again.profiles == [cafe, club])
        #expect(again.profile(club.id) == club)
        #expect(try again.password(for: cafe.id) == "alice:sesame")
        #expect(again.hasPassword(cafe.id))
        #expect(try again.password(for: club.id) == nil)
        #expect(!again.hasPassword(club.id))
    }

    @Test func savingAServerAgainReplacesItInPlace() throws {
        let list = ServerList(storage: MemoryServerStorage(), vault: MemoryVault())
        try list.save(cafe, password: .set("first"))
        try list.save(club)

        var renamed = cafe
        renamed.name = "Coffee"
        try list.save(renamed)
        #expect(list.profiles.map(\.name) == ["Coffee", "Club"])
        // Saving without a word about the password leaves it alone.
        #expect(try list.password(for: cafe.id) == "first")

        try list.save(renamed, password: .set("second"))
        #expect(try list.password(for: cafe.id) == "second")
        try list.save(renamed, password: .remove)
        #expect(try list.password(for: cafe.id) == nil)
    }

    @Test func removingAServerForgetsItsPasswordToo() throws {
        let storage = MemoryServerStorage()
        let vault = MemoryVault()
        let list = ServerList(storage: storage, vault: vault)
        try list.save(cafe, password: .set("sesame"))
        try list.save(club, password: .set("mellon"))

        try list.remove(cafe.id)
        #expect(list.profiles == [club])
        #expect(try vault.password(for: cafe.id) == nil)
        #expect(try vault.password(for: club.id) == "mellon")
        #expect(ServerList(storage: storage, vault: vault).profiles == [club])
    }

    @Test func passwordsNeverReachTheFile() throws {
        let storage = MemoryServerStorage()
        let list = ServerList(storage: storage, vault: MemoryVault())
        try list.save(cafe, password: .set("alice:sesame"))

        let written = String(decoding: try #require(storage.data), as: UTF8.self)
        #expect(written.contains("irc.example.net"))
        #expect(!written.contains("sesame"))
        #expect(!written.lowercased().contains("password"))
    }

    @Test func aServerIsSavedEvenWhenItsPasswordCannotBe() throws {
        let storage = MemoryServerStorage()
        let vault = MemoryVault()
        let list = ServerList(storage: storage, vault: vault)
        vault.fail(with: VaultError(status: -25308))

        #expect(throws: VaultError.self) {
            try list.save(cafe, password: .set("sesame"))
        }
        #expect(list.profiles == [cafe])
        #expect(ServerList(storage: storage, vault: MemoryVault()).profiles == [cafe])
        #expect(!list.hasPassword(cafe.id))
    }

    @Test func whatCannotBeReadIsReportedAndSetAsideBeforeAnythingIsWritten() throws {
        for unreadable in ["not json at all", #"{"version":99,"servers":[]}"#, #"{"servers":[{"nick":"alice"}]}"#] {
            let storage = MemoryServerStorage(data: Data(unreadable.utf8))
            let list = ServerList(storage: storage, vault: MemoryVault())
            #expect(list.profiles.isEmpty, "\(unreadable)")
            #expect(list.problem != nil, "\(unreadable)")
            // Nothing is touched until the user saves something.
            #expect(storage.data == Data(unreadable.utf8))
            #expect(storage.setAsideData.isEmpty)

            try list.save(cafe)
            #expect(storage.setAsideData == [Data(unreadable.utf8)])
            #expect(list.problem == nil)
            #expect(ServerList(storage: storage, vault: MemoryVault()).profiles == [cafe])
        }
    }

    @Test func twoServersWithOneIdentifierCountAsTheFirst() throws {
        let storage = MemoryServerStorage()
        let list = ServerList(storage: storage, vault: MemoryVault())
        try list.save(cafe)
        let written = String(decoding: try #require(storage.data), as: UTF8.self)
        // The same server twice, as a file edited by hand might have it.
        let start = try #require(written.range(of: "[")).upperBound
        let end = try #require(written.range(of: "]", options: .backwards)).lowerBound
        let one = written[start..<end]
        let doubled = written.replacingCharacters(in: start..<end, with: "\(one),\(one)")

        let again = ServerList(storage: MemoryServerStorage(data: Data(doubled.utf8)), vault: MemoryVault())
        #expect(again.problem == nil)
        #expect(again.profiles == [cafe])
    }

    @Test func theFileIsWrittenForTheUserAlone() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("squircle-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = FileServerStorage(url: folder.appendingPathComponent("Squircle/servers.json"))
        #expect(try storage.read() == nil)

        let list = ServerList(storage: storage, vault: MemoryVault())
        try list.save(cafe)
        #expect(ServerList(storage: storage, vault: MemoryVault()).profiles == [cafe])

        let attributes = try FileManager.default.attributesOfItem(atPath: storage.url.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        try storage.setAside()
        #expect(try storage.read() == nil)
        let aside = folder.appendingPathComponent("Squircle/servers.unreadable.json")
        #expect(FileManager.default.fileExists(atPath: aside.path))
        // Setting aside when there is nothing to set aside is not an error.
        try storage.setAside()
    }

    @Test func aFileFarTooLargeIsNotRead() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("squircle-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("servers.json")
        try Data(repeating: 0x20, count: 2_000_000).write(to: url)

        #expect(throws: ServerStorageError.tooLarge) {
            try FileServerStorage(url: url).read()
        }
        let list = ServerList(storage: FileServerStorage(url: url), vault: MemoryVault())
        #expect(list.problem?.contains("too large") == true)
    }

    @Test func serversSavedByAnEarlierVersionAreCopiedOnce() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("squircle-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let earlier = FileServerStorage.earlier(home: folder.appendingPathComponent("home"))
        #expect(earlier.url.path.hasSuffix("/home/Library/Application Support/Squircle/servers.json"))
        let storage = FileServerStorage(url: folder.appendingPathComponent("container/Squircle/servers.json"))

        // Nothing was saved before: nothing to copy.
        #expect(try storage.adopt(from: earlier) == false)
        #expect(try storage.read() == nil)

        try ServerList(storage: earlier, vault: MemoryVault()).save(cafe)
        #expect(try storage.adopt(from: earlier))
        #expect(ServerList(storage: storage, vault: MemoryVault()).profiles == [cafe])
        // The earlier file stays, for an older version of the app.
        #expect(ServerList(storage: earlier, vault: MemoryVault()).profiles == [cafe])
        let attributes = try FileManager.default.attributesOfItem(atPath: storage.url.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        // What is saved here by now is not replaced.
        try ServerList(storage: storage, vault: MemoryVault()).save(club)
        #expect(try storage.adopt(from: earlier) == false)
        #expect(ServerList(storage: storage, vault: MemoryVault()).profiles == [cafe, club])
    }

    @Test func aPlaceIsNotCopiedOntoItself() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("squircle-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = FileServerStorage.earlier(home: folder)
        try ServerList(storage: storage, vault: MemoryVault()).save(cafe)
        #expect(try storage.adopt(from: FileServerStorage.earlier(home: folder)) == false)
        #expect(ServerList(storage: storage, vault: MemoryVault()).profiles == [cafe])
    }
}
