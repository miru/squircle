/// The text encodings the app offers for a server.
///
/// IRC does not say which encoding a line is in. Most networks use UTF-8;
/// Japanese networks have long used ISO-2022-JP.
public enum TextEncodingChoice: String, CaseIterable, Identifiable, Sendable, Codable {
    case utf8 = "UTF-8"
    case iso2022jp = "ISO-2022-JP"
    case shiftJis = "Shift_JIS"
    case eucJp = "EUC-JP"

    public var id: Self { self }

    /// The name to show, which is also the name the core knows it by.
    public var name: String { rawValue }

    /// What to tell the core: nothing for UTF-8, which is its own choice.
    public var setting: String? {
        self == .utf8 ? nil : rawValue
    }
}
