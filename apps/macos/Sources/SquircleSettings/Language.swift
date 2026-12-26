/// A language the app's own texts exist in.
public enum Language: String, CaseIterable, Sendable {
    case english = "en"
    case japanese = "ja"

    /// The first of the user's languages that we have, or English.
    ///
    /// - Parameter preferredLanguages: Identifiers such as `ja-JP`, the
    ///   most wanted first, as `Locale.preferredLanguages` gives them.
    public static func preferred(from preferredLanguages: [String]) -> Language {
        for identifier in preferredLanguages {
            let code = identifier
                .split(whereSeparator: { $0 == "-" || $0 == "_" })
                .first
                .map { $0.lowercased() }
            if let code, let language = Language(rawValue: code) {
                return language
            }
        }
        return .english
    }
}

/// What the user chose as the language.
public enum LanguageChoice: String, Codable, CaseIterable, Sendable {
    /// As macOS is set.
    case system
    case english = "en"
    case japanese = "ja"

    /// The language to show.
    public func resolved(preferredLanguages: [String]) -> Language {
        switch self {
        case .system: Language.preferred(from: preferredLanguages)
        case .english: .english
        case .japanese: .japanese
        }
    }
}
