/// Makes text that came from the network fit to be shown as one line.
///
/// Every line on a page is one thing that was said or that happened. Text
/// from a server, or from another person through it, must not be able to
/// look like more than that.
public enum DisplayText {
    /// `text` as one line that reads in the order it was written.
    ///
    /// A character that starts a new line when shown becomes a space: the
    /// words after it would otherwise stand on a line of their own, and
    /// could be written to look like someone else's. The characters that
    /// force a direction of writing on what follows are dropped: they can
    /// make text read in another order than it was sent in. Everything
    /// else stays, the codes for colours and bold included, and so does
    /// text that runs from right to left by itself.
    public static func singleLine(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { breaksLine($0) || forcesDirection($0) }) else {
            return text
        }
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if breaksLine(scalar) {
                scalars.append(" ")
            } else if !forcesDirection(scalar) {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// `text` as a name safe to show in lists, titles and notifications:
    /// one line, without direction-forcing marks or control characters.
    public static func safeName(_ text: String) -> String {
        let oneLine = singleLine(text)
        guard oneLine.unicodeScalars.contains(where: isControl) else { return oneLine }
        var scalars = String.UnicodeScalarView()
        for scalar in oneLine.unicodeScalars where !isControl(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// Line feed, vertical tab, form feed, carriage return, next line,
    /// line separator and paragraph separator.
    private static func breaksLine(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029: true
        default: false
        }
    }

    /// The marks, embeddings, overrides and isolates of the bidirectional
    /// algorithm, and the characters that end them.
    private static func forcesDirection(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: true
        default: false
        }
    }

    /// C0 and C1 control characters, including DEL.
    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value <= 0x1F || (0x7F...0x9F).contains(scalar.value)
    }
}
