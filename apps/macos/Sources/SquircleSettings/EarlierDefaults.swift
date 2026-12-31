import Foundation

/// The choices saved by versions of the app that did not run in the App
/// Sandbox. In the sandbox, macOS keeps the app's defaults in another
/// place, and the app would start as if nothing had ever been chosen.
public enum EarlierDefaults {
    /// Set once the earlier choices were looked at, so that it happens
    /// only on the first run.
    public static let adoptedKey = "earlierDefaultsAdopted"
    /// The only defaults keys that belong to Squircle.
    public static let knownKeys: Set<String> = [
        SettingsStore.defaultsKey,
        "memberPaneShown",
        "memberPaneWidth",
        "otherChannelsPaneShown",
        "otherChannelsPaneHeight",
    ]
    /// A file of defaults is small; anything larger is not ours.
    static let largestFile = 1_048_576

    /// The file the defaults of `bundle` were kept in, in the Library of
    /// the given home folder.
    public static func file(home: URL, bundle: String) -> URL {
        home.appendingPathComponent("Library/Preferences/\(bundle).plist")
    }

    /// Copies each value in `file` that `defaults` has nothing for. A
    /// value that is already there is kept. Does nothing after the first
    /// time, and nothing when the file is missing or cannot be read.
    ///
    /// - Returns: How many values were copied.
    @discardableResult
    public static func adopt(from file: URL, into defaults: UserDefaults) -> Int {
        guard !defaults.bool(forKey: adoptedKey) else { return 0 }
        defer { defaults.set(true, forKey: adoptedKey) }
        guard let values = read(file) else { return 0 }
        var copied = 0
        for (key, value) in values where knownKeys.contains(key) && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
            copied += 1
        }
        return copied
    }

    private static func read(_ file: URL) -> [String: Any]? {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber
        guard let size, size.intValue <= largestFile else { return nil }
        guard let data = try? Data(contentsOf: file) else { return nil }
        let list = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return list as? [String: Any]
    }
}
