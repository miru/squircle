//! Cuts text that is too long for one message into pieces that fit.

use squircle_proto::MAX_MESSAGE_BYTES;

use crate::TextEncoding;

/// Bytes kept free for the user name a server puts before our words when
/// it passes them on. Servers allow around ten, and mark some with `~`.
const USER_ROOM: usize = 12;
/// Bytes kept free for our host name. RFC 2812, section 2.3.1, allows 63.
const HOST_ROOM: usize = 63;

/// Cuts `text` into pieces that each fit in a `PRIVMSG` to `target`, in
/// order. Joined again, the pieces give `text`.
///
/// The limit of 512 bytes holds for the message as others receive it, with
/// `:nick!user@host ` in front (RFC 2812, section 2.3), so room for that is
/// kept. Lengths are counted in the connection's encoding, including the
/// escape sequences of ISO-2022-JP, which begin and end within each piece.
///
/// A piece ends after a space where there is one in its later half, and
/// otherwise between two characters, but not where the second belongs to
/// the first, as an accent or the parts of a joined emoji do.
///
/// `is_action` says that each piece will be wrapped as a CTCP `ACTION`.
///
/// Text that cannot be cut to fit, or that the encoding cannot express,
/// comes back whole: sending it then says what is wrong, and nothing of it
/// has been said by then.
pub fn split_text(
    text: &str,
    target: &str,
    nick: &str,
    is_action: bool,
    encoding: TextEncoding,
) -> Vec<String> {
    let whole = || vec![text.to_owned()];
    let wrapping = if is_action { "\u{1}ACTION \u{1}" } else { "" };
    let around = format!(":{nick}!@ PRIVMSG {target} :{wrapping}\r\n");
    let (Ok(around), Ok(_)) = (encoding.encode(&around), encoding.encode(text)) else {
        return whole();
    };
    let Some(room) = MAX_MESSAGE_BYTES.checked_sub(around.len() + USER_ROOM + HOST_ROOM) else {
        return whole();
    };

    let mut pieces = Vec::new();
    let mut rest = text;
    while !rest.is_empty() {
        let Some(end) = end_of_piece(rest, room, encoding) else {
            return whole();
        };
        let (piece, after) = rest.split_at(end);
        pieces.push(piece.to_owned());
        rest = after;
    }
    if pieces.is_empty() {
        return whole();
    }
    pieces
}

/// Where the first piece of `text` ends, or `None` when not even its first
/// character fits.
fn end_of_piece(text: &str, room: usize, encoding: TextEncoding) -> Option<usize> {
    let fits = |end: usize| {
        encoding
            .encode(&text[..end])
            .is_ok_and(|bytes| bytes.len() <= room)
    };
    // Every character takes at least one byte, so no more than `room` of
    // them can fit.
    let ends: Vec<usize> = text
        .char_indices()
        .take(room)
        .map(|(start, c)| start + c.len_utf8())
        .collect();
    let count = ends.partition_point(|&end| fits(end));
    let longest = *ends.get(count.checked_sub(1)?)?;
    if longest == text.len() {
        return Some(longest);
    }

    let half = longest / 2;
    if let Some(space) = text[..longest].rfind(' ')
        && space >= half
    {
        return Some(space + 1);
    }
    // Falls back to the longest end when nothing in reach is a clean cut.
    let clean = ends[..count]
        .iter()
        .rev()
        .find(|&&end| end > half && is_clean_cut(text, end));
    Some(clean.copied().unwrap_or(longest))
}

/// Whether the characters on either side of `at` stand on their own.
fn is_clean_cut(text: &str, at: usize) -> bool {
    const JOINER: char = '\u{200D}';
    let is_flag_letter = |c: char| matches!(c, '\u{1F1E6}'..='\u{1F1FF}');
    let before = text[..at].chars().next_back();
    let Some(after) = text[at..].chars().next() else {
        return true;
    };
    let continues = matches!(after,
        JOINER
        | '\u{0300}'..='\u{036F}' // accents
        | '\u{20D0}'..='\u{20FF}' // marks around symbols, such as keycaps
        | '\u{3099}'..='\u{309A}' // Japanese voicing marks
        | '\u{FF9E}'..='\u{FF9F}' // the same in half width
        | '\u{FE00}'..='\u{FE0F}' // variation selectors
        | '\u{E0100}'..='\u{E01EF}'
        | '\u{E0020}'..='\u{E007F}' // tags of regional flags
        | '\u{1F3FB}'..='\u{1F3FF}' // skin tones
    );
    if continues || before == Some(JOINER) {
        return false;
    }
    // Flags are pairs of letters: cut only after a whole number of them.
    if is_flag_letter(after) {
        let letters = text[..at]
            .chars()
            .rev()
            .take_while(|&c| is_flag_letter(c))
            .count();
        return letters.is_multiple_of(2);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The length of the message as others receive it, at its longest.
    fn received_len(piece: &str, is_action: bool, encoding: TextEncoding) -> usize {
        let words = if is_action {
            format!("\u{1}ACTION {piece}\u{1}")
        } else {
            piece.to_owned()
        };
        let user = "u".repeat(USER_ROOM);
        let host = "h".repeat(HOST_ROOM);
        let line = format!(":alice!{user}@{host} PRIVMSG #rust :{words}\r\n");
        encoding.encode(&line).unwrap().len()
    }

    fn split(text: &str, is_action: bool, encoding: TextEncoding) -> Vec<String> {
        let pieces = split_text(text, "#rust", "alice", is_action, encoding);
        assert_eq!(pieces.concat(), text, "nothing is lost");
        for piece in &pieces {
            assert!(received_len(piece, is_action, encoding) <= MAX_MESSAGE_BYTES);
        }
        pieces
    }

    #[test]
    fn short_text_stays_whole() {
        assert_eq!(
            split("hello there", false, TextEncoding::utf8()),
            ["hello there"]
        );
        assert_eq!(
            split_text("", "#a", "me", false, TextEncoding::utf8()),
            [""]
        );
    }

    #[test]
    fn fills_each_message() {
        for is_action in [false, true] {
            let pieces = split(&"x".repeat(1000), is_action, TextEncoding::utf8());
            assert_eq!(pieces.len(), 3);
            assert_eq!(
                received_len(&pieces[0], is_action, TextEncoding::utf8()),
                MAX_MESSAGE_BYTES
            );
        }
    }

    #[test]
    fn cuts_between_words() {
        let pieces = split(&"word ".repeat(200), false, TextEncoding::utf8());
        assert!(pieces.len() > 1);
        for piece in &pieces {
            assert!(piece.starts_with("word") && piece.ends_with("word "));
        }
    }

    #[test]
    fn never_cuts_a_character_in_any_encoding() {
        let text = "日本語の長い文章です、ABCも混ざります。〜".repeat(40);
        for encoding in [
            TextEncoding::utf8(),
            TextEncoding::legacy("iso-2022-jp").unwrap(),
            TextEncoding::legacy("shift_jis").unwrap(),
            TextEncoding::legacy("euc-jp").unwrap(),
        ] {
            let pieces = split(&text, false, encoding);
            assert!(pieces.len() > 1);
            // Each piece can be read by itself.
            for piece in &pieces {
                let bytes = encoding.encode(piece).unwrap();
                assert_eq!(
                    encoding.decode(&bytes).chars().count(),
                    piece.chars().count()
                );
            }
        }
    }

    #[test]
    fn keeps_joined_characters_together() {
        for unit in ["👩‍👩‍👧‍👦", "👍🏽", "🇯🇵", "か\u{3099}", "e\u{301}"]
        {
            for lead in 0..unit.len() {
                let text = format!("{}{}", "x".repeat(lead), unit.repeat(200));
                for piece in split(&text, false, TextEncoding::utf8()) {
                    let units = piece.trim_start_matches('x');
                    assert_eq!(units.replace(unit, ""), "", "{unit} was cut");
                }
            }
        }
    }

    #[test]
    fn a_heap_of_marks_is_cut_somewhere() {
        split(
            &format!("e{}", "\u{301}".repeat(2000)),
            false,
            TextEncoding::utf8(),
        );
    }

    #[test]
    fn text_that_cannot_be_sent_comes_back_whole() {
        let latin = TextEncoding::legacy("iso-2022-jp").unwrap();
        let text = format!("{}☕", "x".repeat(1000));
        assert_eq!(split_text(&text, "#a", "me", false, latin), [text.as_str()]);

        let target = format!("#{}", "a".repeat(600));
        let text = "x".repeat(1000);
        assert_eq!(
            split_text(&text, &target, "me", false, TextEncoding::utf8()),
            [text.as_str()]
        );
    }
}
