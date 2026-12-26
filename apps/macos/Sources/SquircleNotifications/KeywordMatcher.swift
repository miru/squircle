import Foundation

/// Finds the user's keywords in what is said.
public enum KeywordMatcher {
    /// The first of `keywords`, in their order, that stands anywhere in
    /// `text`, or `nil`. Letter case does not matter, nor whether a
    /// character is written full or half width. A keyword is looked for
    /// as it is, not as a word of its own: Japanese puts no spaces
    /// between words.
    public static func firstMatch(of keywords: [String], in text: String) -> String? {
        keywords.first { keyword in
            let wanted = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !wanted.isEmpty else { return false }
            return text.range(of: wanted, options: [.caseInsensitive, .widthInsensitive]) != nil
        }
    }
}
