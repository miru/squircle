import Foundation

/// Where the settings are kept between two runs of the app.
public struct SettingsStore {
    /// The key the settings are kept under in `UserDefaults`.
    public static let defaultsKey = "appSettings"

    let load: () -> Data?
    let save: (Data) -> Void

    /// - Parameters:
    ///   - load: Gives what was saved last, or `nil`.
    ///   - save: Keeps the data for the next `load`.
    public init(load: @escaping () -> Data?, save: @escaping (Data) -> Void) {
        self.load = load
        self.save = save
    }

    /// Keeps the settings in the user's defaults, as JSON under one key.
    public static func userDefaults(_ defaults: UserDefaults = .standard) -> SettingsStore {
        SettingsStore(
            load: { defaults.data(forKey: defaultsKey) },
            save: { defaults.set($0, forKey: defaultsKey) }
        )
    }
}
