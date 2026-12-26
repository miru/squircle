//! Converting between bytes on the wire and text.

use std::borrow::Cow;
use std::fmt;

use encoding_rs::{EUC_JP, Encoding, ISO_2022_JP, SHIFT_JIS, UTF_8, WINDOWS_1252};

/// IRC's "reset formatting" control code.
///
/// ISO-2022-JP forbids this byte, so it is carried around the converter
/// instead of through it.
const FORMAT_RESET: u8 = 0x0F;

/// The escape byte that starts an ISO-2022-JP character set switch.
const ESCAPE: u8 = 0x1B;

/// Which text encodings a connection uses.
///
/// IRC has no way to say which encoding a line is in, and one channel can
/// carry several. So there are two settings: the encoding used for what we
/// send, and the encoding assumed for incoming lines that are not UTF-8.
///
/// Incoming lines that are valid UTF-8 are always read as UTF-8, whatever
/// the settings, because legacy text almost never happens to be valid UTF-8.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TextEncoding {
    outgoing: &'static Encoding,
    fallback: &'static Encoding,
}

impl Default for TextEncoding {
    fn default() -> Self {
        Self::utf8()
    }
}

impl TextEncoding {
    /// Sends UTF-8, and reads lines that are not UTF-8 as Windows-1252.
    pub fn utf8() -> Self {
        Self {
            outgoing: UTF_8,
            fallback: WINDOWS_1252,
        }
    }

    /// Sends UTF-8, and reads lines that are not UTF-8 in the named encoding.
    ///
    /// Returns `None` when the name is unknown or unusable for IRC.
    pub fn utf8_with_fallback(label: &str) -> Option<Self> {
        Some(Self {
            outgoing: UTF_8,
            fallback: lookup(label)?,
        })
    }

    /// Sends the named encoding, and reads lines that are not UTF-8 in it
    /// too. This is the setting for networks that still use a legacy
    /// encoding, such as ISO-2022-JP.
    ///
    /// Returns `None` when the name is unknown or unusable for IRC.
    pub fn legacy(label: &str) -> Option<Self> {
        let encoding = lookup(label)?;
        if encoding == UTF_8 {
            return Some(Self::utf8());
        }
        Some(Self {
            outgoing: encoding,
            fallback: encoding,
        })
    }

    /// Sends in one named encoding and reads lines that are not UTF-8 in
    /// another. The two are independent.
    ///
    /// `UTF-8` as the encoding to read means what it means for
    /// [`utf8`](Self::utf8): lines that are not UTF-8 are read as
    /// Windows-1252, so that no byte is lost.
    ///
    /// Returns `None` when either name is unknown or unusable for IRC.
    pub fn sending_and_reading(outgoing: &str, incoming: &str) -> Option<Self> {
        let outgoing = lookup(outgoing)?;
        let incoming = lookup(incoming)?;
        Some(Self {
            outgoing,
            fallback: if incoming == UTF_8 {
                WINDOWS_1252
            } else {
                incoming
            },
        })
    }

    /// The canonical name of the encoding used for sending.
    pub fn outgoing_name(&self) -> &'static str {
        self.outgoing.name()
    }

    /// The canonical name of the encoding used for incoming lines that are
    /// not UTF-8.
    pub fn fallback_name(&self) -> &'static str {
        self.fallback.name()
    }

    /// Turns one received line into text. This never fails: bytes that make
    /// no sense in the fallback encoding become U+FFFD.
    pub fn decode(&self, bytes: &[u8]) -> String {
        if let Ok(text) = std::str::from_utf8(bytes) {
            // ISO-2022-JP uses only 7-bit bytes, so its text is always valid
            // UTF-8 too. It can only be told apart by its escape sequences.
            let may_be_seven_bit_legacy =
                !self.fallback.is_ascii_compatible() && bytes.is_ascii() && bytes.contains(&ESCAPE);
            if !may_be_seven_bit_legacy {
                return text.to_owned();
            }
        }
        if self.fallback.is_ascii_compatible() {
            return self
                .fallback
                .decode_without_bom_handling(bytes)
                .0
                .into_owned();
        }
        let mut text = String::with_capacity(bytes.len());
        for (index, piece) in bytes.split(|&b| b == FORMAT_RESET).enumerate() {
            if index > 0 {
                text.push(char::from(FORMAT_RESET));
            }
            text.push_str(&self.fallback.decode_without_bom_handling(piece).0);
        }
        text
    }

    /// Turns one line of text into bytes for sending.
    ///
    /// Fails when the text has a character the outgoing encoding cannot
    /// express, rather than silently sending something else.
    pub fn encode(&self, text: &str) -> Result<Vec<u8>, UnmappableError> {
        if self.outgoing == UTF_8 {
            return Ok(text.as_bytes().to_vec());
        }
        let mut bytes = Vec::with_capacity(text.len());
        for (index, piece) in text.split(char::from(FORMAT_RESET)).enumerate() {
            if index > 0 {
                bytes.push(FORMAT_RESET);
            }
            let piece = self.as_the_tables_know_it(piece);
            let (encoded, _, had_unmappable) = self.outgoing.encode(&piece);
            if had_unmappable {
                return Err(UnmappableError {
                    encoding: self.outgoing.name(),
                });
            }
            bytes.extend_from_slice(&encoded);
        }
        Ok(bytes)
    }
}

impl TextEncoding {
    /// Rewrites the few characters that the Japanese encodings' tables know
    /// under another code point than the one a Mac types.
    ///
    /// Unicode's own table and the one used on the web (and by the
    /// converter) disagree about six JIS X 0208 characters: the wave dash,
    /// for one, is U+301C to Unicode and to a Mac's keyboard, and U+FF5E to
    /// the table. Both mean the same JIS character, so the same bytes are
    /// sent. Without this, "〜" could not be sent at all.
    fn as_the_tables_know_it<'a>(&self, text: &'a str) -> Cow<'a, str> {
        let japanese = [ISO_2022_JP, SHIFT_JIS, EUC_JP].contains(&self.outgoing);
        if !japanese || !text.chars().any(|c| jis_twin(c).is_some()) {
            return Cow::Borrowed(text);
        }
        Cow::Owned(text.chars().map(|c| jis_twin(c).unwrap_or(c)).collect())
    }
}

/// The code point the web's JIS X 0208 table uses for a character that
/// Unicode's own table puts elsewhere.
fn jis_twin(c: char) -> Option<char> {
    Some(match c {
        '\u{301C}' => '\u{FF5E}', // wave dash -> fullwidth tilde
        '\u{2016}' => '\u{2225}', // double vertical line -> parallel to
        '\u{2014}' => '\u{2015}', // em dash -> horizontal bar
        '\u{00A2}' => '\u{FFE0}', // cent sign -> fullwidth cent sign
        '\u{00A3}' => '\u{FFE1}', // pound sign -> fullwidth pound sign
        '\u{00AC}' => '\u{FFE2}', // not sign -> fullwidth not sign
        _ => return None,
    })
}

/// The text has a character that the outgoing encoding cannot express.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnmappableError {
    /// The canonical name of the outgoing encoding.
    pub encoding: &'static str,
}

impl fmt::Display for UnmappableError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            f,
            "text has a character that {} cannot express",
            self.encoding
        )
    }
}

impl std::error::Error for UnmappableError {}

/// Finds an encoding by any of its common names.
///
/// IRC lines are split on ASCII bytes, so encodings that do not keep ASCII
/// as single bytes (UTF-16) are refused. ISO-2022-JP is the one exception:
/// it is 7-bit and returns to ASCII around every separator.
fn lookup(label: &str) -> Option<&'static Encoding> {
    let encoding = Encoding::for_label(label.trim().as_bytes())?;
    (encoding.is_ascii_compatible() || encoding == ISO_2022_JP).then_some(encoding)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// "こんにちは" in ISO-2022-JP.
    const KONNICHIWA_JIS: &[u8] = b"\x1b$B$3$s$K$A$O\x1b(B";

    #[test]
    fn utf8_passes_through() {
        let encoding = TextEncoding::utf8();
        assert_eq!(encoding.decode("こんにちは ☕".as_bytes()), "こんにちは ☕");
        assert_eq!(
            encoding.encode("こんにちは ☕").unwrap(),
            "こんにちは ☕".as_bytes()
        );
    }

    #[test]
    fn invalid_utf8_uses_the_fallback() {
        // "café" in Latin-1 is not valid UTF-8.
        assert_eq!(TextEncoding::utf8().decode(b"caf\xe9"), "café");
        let sjis = TextEncoding::utf8_with_fallback("shift_jis").unwrap();
        assert_eq!(sjis.decode(b"\x93\xfa\x96\x7b"), "日本");
    }

    #[test]
    fn looks_up_names_loosely() {
        assert_eq!(
            TextEncoding::legacy(" ISO-2022-JP ")
                .unwrap()
                .outgoing_name(),
            "ISO-2022-JP"
        );
        assert_eq!(
            TextEncoding::legacy("sjis").unwrap().outgoing_name(),
            "Shift_JIS"
        );
        assert_eq!(
            TextEncoding::legacy("latin1").unwrap().outgoing_name(),
            "windows-1252"
        );
        assert_eq!(TextEncoding::legacy("utf-8"), Some(TextEncoding::utf8()));
        assert_eq!(TextEncoding::legacy("no-such-encoding"), None);
        assert_eq!(TextEncoding::legacy("utf-16le"), None);
    }

    #[test]
    fn iso_2022_jp_decodes_escape_sequences() {
        let jis = TextEncoding::legacy("iso-2022-jp").unwrap();
        let mut line = b":taro!t@host PRIVMSG #chan :".to_vec();
        line.extend_from_slice(KONNICHIWA_JIS);
        assert_eq!(jis.decode(&line), ":taro!t@host PRIVMSG #chan :こんにちは");
    }

    #[test]
    fn iso_2022_jp_network_still_reads_utf8_and_ascii() {
        let jis = TextEncoding::legacy("iso-2022-jp").unwrap();
        assert_eq!(
            jis.decode("PRIVMSG #a :こんにちは".as_bytes()),
            "PRIVMSG #a :こんにちは"
        );
        assert_eq!(
            jis.decode(b"PING :irc.example.net"),
            "PING :irc.example.net"
        );
    }

    #[test]
    fn utf8_setting_reads_escape_sequences_as_plain_text() {
        // Without a 7-bit fallback there is nothing to convert.
        let text = TextEncoding::utf8().decode(KONNICHIWA_JIS);
        assert_eq!(text.as_bytes(), KONNICHIWA_JIS);
    }

    #[test]
    fn iso_2022_jp_encodes_and_returns_to_ascii() {
        let jis = TextEncoding::legacy("iso-2022-jp").unwrap();
        let bytes = jis.encode("PRIVMSG #a :こんにちは").unwrap();
        let mut expected = b"PRIVMSG #a :".to_vec();
        expected.extend_from_slice(KONNICHIWA_JIS);
        assert_eq!(bytes, expected);
        assert!(bytes.is_ascii());
    }

    #[test]
    fn iso_2022_jp_keeps_irc_formatting_codes() {
        let jis = TextEncoding::legacy("iso-2022-jp").unwrap();
        // Bold, colour, then reset, around Japanese text.
        let text = "\u{02}太字\u{0F} \u{03}4赤\u{0F}";
        let bytes = jis.encode(text).unwrap();
        assert!(bytes.is_ascii());
        assert_eq!(bytes.iter().filter(|&&b| b == FORMAT_RESET).count(), 2);
        assert_eq!(jis.decode(&bytes), text);
    }

    #[test]
    fn sending_and_reading_can_differ() {
        // A network on its way to UTF-8: we send UTF-8, others still send
        // ISO-2022-JP.
        let moving = TextEncoding::sending_and_reading("utf-8", "iso-2022-jp").unwrap();
        assert_eq!(moving.outgoing_name(), "UTF-8");
        assert_eq!(moving.fallback_name(), "ISO-2022-JP");
        assert_eq!(moving.decode(KONNICHIWA_JIS), "こんにちは");
        assert_eq!(
            moving.encode("こんにちは").unwrap(),
            "こんにちは".as_bytes()
        );

        let mixed = TextEncoding::sending_and_reading(" ISO-2022-JP ", "shift_jis").unwrap();
        assert_eq!(mixed.encode("こんにちは").unwrap(), KONNICHIWA_JIS);
        assert_eq!(mixed.decode(b"\x93\xfa\x96\x7b"), "日本");
        // What is valid UTF-8 is read as UTF-8 whatever the settings.
        assert_eq!(mixed.decode("日本".as_bytes()), "日本");
    }

    #[test]
    fn reading_utf8_means_what_the_utf8_setting_means() {
        assert_eq!(
            TextEncoding::sending_and_reading("utf-8", "utf-8"),
            Some(TextEncoding::utf8())
        );
        assert_eq!(
            TextEncoding::sending_and_reading("iso-2022-jp", "iso-2022-jp"),
            TextEncoding::legacy("iso-2022-jp")
        );
        // Sending a legacy encoding does not by itself change what is read.
        let one_way = TextEncoding::sending_and_reading("iso-2022-jp", "utf-8").unwrap();
        assert_eq!(one_way.encode("こんにちは").unwrap(), KONNICHIWA_JIS);
        assert_eq!(one_way.fallback_name(), "windows-1252");
        assert_eq!(one_way.decode(KONNICHIWA_JIS), "\u{1b}$B$3$s$K$A$O\u{1b}(B");
    }

    #[test]
    fn sending_and_reading_need_usable_names() {
        assert!(TextEncoding::sending_and_reading("klingon", "utf-8").is_none());
        assert!(TextEncoding::sending_and_reading("utf-8", "klingon").is_none());
        assert!(TextEncoding::sending_and_reading("utf-16", "utf-8").is_none());
    }

    #[test]
    fn characters_from_a_mac_keyboard_are_sent_as_their_jis_codes() {
        // Unicode and the tables used on the web disagree about which code
        // point a few JIS characters are. A Mac types the left one of each
        // pair; the tables only know the right one.
        let pairs = [
            ('\u{301C}', '\u{FF5E}'), // wave dash
            ('\u{2016}', '\u{2225}'), // double vertical line
            ('\u{2014}', '\u{2015}'), // dash
            ('\u{00A2}', '\u{FFE0}'), // cent sign
            ('\u{00A3}', '\u{FFE1}'), // pound sign
            ('\u{00AC}', '\u{FFE2}'), // not sign
        ];
        for label in ["iso-2022-jp", "shift_jis", "euc-jp"] {
            let encoding = TextEncoding::legacy(label).unwrap();
            for (typed, known) in pairs {
                let sent = encoding.encode(&format!("5{typed}6"));
                let expected = encoding.encode(&format!("5{known}6")).unwrap();
                assert_eq!(sent, Ok(expected), "{label} U+{:04X}", u32::from(typed));
            }
        }
        // "5〜6" with a wave dash is JIS row 1, cell 33.
        let jis = TextEncoding::legacy("iso-2022-jp").unwrap();
        assert_eq!(jis.encode("5\u{301C}6").unwrap(), b"5\x1b$B!A\x1b(B6");
    }

    #[test]
    fn utf8_sends_every_character_as_it_is() {
        let text = "5\u{301C}6 \u{2014} \u{00A3}";
        assert_eq!(TextEncoding::utf8().encode(text).unwrap(), text.as_bytes());
        // Encodings from elsewhere are not touched either.
        let latin = TextEncoding::legacy("iso-8859-1").unwrap();
        assert_eq!(latin.encode("\u{00A3}5").unwrap(), b"\xa35");
    }

    #[test]
    fn unmappable_text_is_an_error() {
        let jis = TextEncoding::legacy("iso-2022-jp").unwrap();
        assert_eq!(
            jis.encode("coffee ☕"),
            Err(UnmappableError {
                encoding: "ISO-2022-JP"
            })
        );
        let latin = TextEncoding::legacy("windows-1252").unwrap();
        assert!(latin.encode("日本").is_err());
        assert_eq!(latin.encode("café").unwrap(), b"caf\xe9");
    }

    #[test]
    fn undecodable_bytes_become_replacement_characters() {
        let sjis = TextEncoding::utf8_with_fallback("shift_jis").unwrap();
        assert!(sjis.decode(b"ok \xff\xff").contains('\u{FFFD}'));
    }
}
