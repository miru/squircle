import Foundation
import SquircleSettings
import Testing

@Suite struct EarlierDefaultsTests {
    /// Defaults that no other test and no app shares, and a folder for
    /// the file of the earlier version.
    private func scene() throws -> (defaults: UserDefaults, suite: String, folder: URL) {
        let suite = "squircle-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (defaults, suite, folder)
    }

    private func write(_ values: [String: Any], to file: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        try data.write(to: file)
    }

    @Test func theFileIsWhereTheDefaultsOfTheAppWere() {
        let file = EarlierDefaults.file(home: URL(fileURLWithPath: "/Users/someone"), bundle: "org.example.App")
        #expect(file.path == "/Users/someone/Library/Preferences/org.example.App.plist")
    }

    @Test func whatWasChosenBeforeIsThereAgain() throws {
        let (defaults, suite, folder) = try scene()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let file = folder.appendingPathComponent("earlier.plist")
        try write(["appSettings": Data("{}".utf8), "memberPaneShown": false, "memberPaneWidth": 210.0], to: file)

        #expect(EarlierDefaults.adopt(from: file, into: defaults) == 3)
        #expect(defaults.data(forKey: "appSettings") == Data("{}".utf8))
        #expect(defaults.object(forKey: "memberPaneShown") as? Bool == false)
        #expect(defaults.double(forKey: "memberPaneWidth") == 210.0)
    }

    @Test func whatIsAlreadyChosenIsKept() throws {
        let (defaults, suite, folder) = try scene()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let file = folder.appendingPathComponent("earlier.plist")
        try write(["memberPaneWidth": 210.0, "otherChannelsPaneHeight": 120.0], to: file)
        defaults.set(300.0, forKey: "memberPaneWidth")

        #expect(EarlierDefaults.adopt(from: file, into: defaults) == 1)
        #expect(defaults.double(forKey: "memberPaneWidth") == 300.0)
        #expect(defaults.double(forKey: "otherChannelsPaneHeight") == 120.0)
    }

    @Test func itHappensOnlyOnce() throws {
        let (defaults, suite, folder) = try scene()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let file = folder.appendingPathComponent("earlier.plist")
        try write(["memberPaneWidth": 210.0], to: file)
        #expect(EarlierDefaults.adopt(from: file, into: defaults) == 1)

        // The user changes their mind, and the earlier file is still there.
        defaults.removeObject(forKey: "memberPaneWidth")
        #expect(EarlierDefaults.adopt(from: file, into: defaults) == 0)
        #expect(defaults.object(forKey: "memberPaneWidth") == nil)
    }

    @Test func aMissingOrBrokenFileChangesNothing() throws {
        let (defaults, suite, folder) = try scene()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(EarlierDefaults.adopt(from: folder.appendingPathComponent("none.plist"), into: defaults) == 0)

        let (other, otherSuite, otherFolder) = try scene()
        defer {
            other.removePersistentDomain(forName: otherSuite)
            try? FileManager.default.removeItem(at: otherFolder)
        }
        let broken = otherFolder.appendingPathComponent("broken.plist")
        try Data("not a property list".utf8).write(to: broken)
        #expect(EarlierDefaults.adopt(from: broken, into: other) == 0)
        #expect(other.object(forKey: "appSettings") == nil)
    }

    @Test func unknownKeysAreNotCopied() throws {
        let (defaults, suite, folder) = try scene()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let file = folder.appendingPathComponent("earlier.plist")
        try write(["memberPaneShown": false, "unrelatedKey": "surprise"], to: file)

        #expect(EarlierDefaults.adopt(from: file, into: defaults) == 1)
        #expect(defaults.object(forKey: "memberPaneShown") as? Bool == false)
        #expect(defaults.object(forKey: "unrelatedKey") == nil)
    }
}
