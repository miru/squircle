import SquircleCore

/// What was sent from one page's input field, to go back to. Kept only as
/// long as the app runs.
public struct InputHistory: Equatable, Sendable {
    private let linesKept: Int
    private var lines: [String] = []
    /// The line being shown. `nil` while the user is at what they type.
    private var position: Int?
    /// What was being typed when the user began to go back.
    private var unsent = ""

    public init(linesKept: Int = 100) {
        self.linesKept = linesKept
    }

    /// Takes a line that was sent. The next look back starts from it.
    public mutating func add(_ line: String) {
        position = nil
        unsent = ""
        guard !line.trimmed.isEmpty, line != lines.last else { return }
        lines.append(line)
        lines.removeFirst(max(0, lines.count - linesKept))
    }

    /// The line before the one shown, or `nil` when there is none.
    /// `current` is what the field holds, to come back to.
    public mutating func older(than current: String) -> String? {
        let next = (position ?? lines.count) - 1
        guard lines.indices.contains(next) else { return nil }
        if position == nil { unsent = current }
        position = next
        return lines[next]
    }

    /// The line after the one shown, and after the last of them what was
    /// being typed. `nil` when the user is there already.
    public mutating func newer() -> String? {
        guard let shown = position else { return nil }
        guard lines.indices.contains(shown + 1) else {
            position = nil
            return unsent
        }
        position = shown + 1
        return lines[shown + 1]
    }
}

/// Finishes a nickname or a channel's name that was begun, and goes on to
/// the next that fits when asked again.
public struct NameCompletion: Equatable, Sendable {
    /// A text and where the cursor is in it, counted in UTF-16 units as
    /// text fields do.
    public struct Result: Equatable, Sendable {
        public let text: String
        public let cursor: Int
    }

    private var last: Result?
    private var before = ""
    private var after = ""
    private var candidates: [String] = []
    private var index = 0

    public init() {}

    /// The text with the name before the cursor finished, or `nil` when
    /// nothing fits.
    ///
    /// - Parameter names: The names to choose from. What cannot be a name
    ///   is left out.
    public mutating func next(
        in text: String, cursor: Int, among names: [String], rule: NameCase = .rfc1459
    ) -> Result? {
        if let last, last.text == text, last.cursor == cursor, !candidates.isEmpty {
            index = (index + 1) % candidates.count
        } else {
            last = nil
            guard cursor >= 0, cursor <= text.utf16.count,
                  let end = text.utf16.index(text.startIndex, offsetBy: cursor)
                      .samePosition(in: text)
            else { return nil }
            let head = text[..<end]
            let start = head.lastIndex { $0.isWhitespace }.map(head.index(after:)) ?? head.startIndex
            let begun = Array(rule.fold(String(head[start...])).utf8)
            guard !begun.isEmpty else { return nil }
            candidates = names
                .map { (name: $0, key: Array(rule.fold($0).utf8)) }
                .filter { $0.key.starts(with: begun) }
                .filter { singleWord($0.name) == $0.name && !$0.name.hasPrefix("/") }
                .sorted { $0.key.lexicographicallyPrecedes($1.key) }
                .map(\.name)
            guard !candidates.isEmpty else { return nil }
            before = String(head[..<start])
            after = String(text[end...])
            index = 0
        }
        let name = candidates[index]
        // Whoever is named first is being spoken to.
        let isAddressed = before.isEmpty && !MessageRouter.isChannel(name)
        let ending = after.first?.isWhitespace == true ? "" : " "
        let head = before + name + (isAddressed ? ":" : "") + ending
        let result = Result(text: head + after, cursor: head.utf16.count)
        last = result
        return result
    }
}
