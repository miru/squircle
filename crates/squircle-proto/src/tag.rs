//! IRCv3 message tags.

use std::collections::HashMap;

/// One message tag, such as `time=2026-01-01T00:00:00.000Z`.
///
/// The value is stored unescaped. A tag without a value and a tag with an
/// empty value are the same thing in IRCv3, so both are an empty string here.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Tag {
    /// The tag key, including any `+` client prefix and vendor prefix.
    pub key: String,
    /// The unescaped value. Empty when the tag carries no value.
    pub value: String,
}

impl Tag {
    /// Creates a tag from a key and an unescaped value.
    pub fn new(key: impl Into<String>, value: impl Into<String>) -> Self {
        Self {
            key: key.into(),
            value: value.into(),
        }
    }
}

/// Parses the tag section of a message, without its leading `@`.
///
/// Empty segments (`a;;b`) and segments with an empty key are skipped. When a
/// key occurs more than once the final occurrence wins, as the spec asks.
pub(crate) fn parse_tags(section: &str) -> Vec<Tag> {
    let mut tags: Vec<Tag> = Vec::new();
    let mut positions: HashMap<&str, usize> = HashMap::new();
    for segment in section.split(';') {
        let (key, raw_value) = segment.split_once('=').unwrap_or((segment, ""));
        if key.is_empty() {
            continue;
        }
        let value = unescape(raw_value);
        match positions.get(key) {
            Some(&index) => tags[index].value = value,
            None => {
                positions.insert(key, tags.len());
                tags.push(Tag::new(key, value));
            }
        }
    }
    tags
}

/// Reverses tag value escaping.
///
/// An unknown escape drops the backslash and keeps the character. A lone
/// backslash at the end produces nothing.
pub(crate) fn unescape(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut chars = raw.chars();
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        match chars.next() {
            Some(':') => out.push(';'),
            Some('s') => out.push(' '),
            Some('\\') => out.push('\\'),
            Some('r') => out.push('\r'),
            Some('n') => out.push('\n'),
            Some(other) => out.push(other),
            None => {}
        }
    }
    out
}

/// Appends the escaped form of a tag value to `out`.
pub(crate) fn escape_into(value: &str, out: &mut String) {
    for c in value.chars() {
        match c {
            ';' => out.push_str("\\:"),
            ' ' => out.push_str("\\s"),
            '\\' => out.push_str("\\\\"),
            '\r' => out.push_str("\\r"),
            '\n' => out.push_str("\\n"),
            other => out.push(other),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unescapes_every_defined_sequence() {
        assert_eq!(unescape(r"a\:b\sc\\d\re\nf"), "a;b c\\d\re\nf");
    }

    #[test]
    fn drops_invalid_backslashes() {
        assert_eq!(unescape(r"\b"), "b");
        assert_eq!(unescape(r"test\"), "test");
    }

    #[test]
    fn escape_round_trips() {
        let original = "semi; space back\\slash\r\n";
        let mut escaped = String::new();
        escape_into(original, &mut escaped);
        assert!(!escaped.contains([' ', ';', '\r', '\n']));
        assert_eq!(unescape(&escaped), original);
    }

    #[test]
    fn empty_and_missing_values_are_equal() {
        assert_eq!(parse_tags("a=;b"), [Tag::new("a", ""), Tag::new("b", "")]);
    }

    #[test]
    fn last_duplicate_wins_and_keeps_first_position() {
        assert_eq!(
            parse_tags("a=1;b=2;a=3"),
            [Tag::new("a", "3"), Tag::new("b", "2")]
        );
    }

    #[test]
    fn skips_empty_segments() {
        assert_eq!(parse_tags(";a=1;;=x;"), [Tag::new("a", "1")]);
    }
}
