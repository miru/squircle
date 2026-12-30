import SquircleCore

/// Comparing names the way the server does. The core has the same rules;
/// they are here too because a page can hold thousands of names to look
/// through for each message.
extension NameCase {
    /// The name with every letter in its lower case. Two names the server
    /// treats as the same give the same result.
    public func fold(_ name: String) -> String {
        String(decoding: name.utf8.map(lower), as: UTF8.self)
    }

    /// Whether the server treats the two names as the same.
    public func same(_ one: String, _ other: String) -> Bool {
        one.utf8.elementsEqual(other.utf8) { lower($0) == lower($1) }
    }

    /// Every letter concerned is a single byte in UTF-8, and no byte of a
    /// longer character looks like one.
    private func lower(_ byte: UInt8) -> UInt8 {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): byte + 32
        case UInt8(ascii: "["), UInt8(ascii: "\\"), UInt8(ascii: "]"):
            self == .ascii ? byte : byte + 32
        case UInt8(ascii: "^"): self == .rfc1459 ? byte + 32 : byte
        default: byte
        }
    }
}
