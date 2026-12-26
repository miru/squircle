//! Case mapping for nicknames and channel names.

/// How a server compares nicknames and channel names.
///
/// Servers announce this in the `CASEMAPPING` token of `RPL_ISUPPORT`. The
/// non-ASCII mappings exist because of IRC's Scandinavian origin, where
/// `{}|~` are the lower case forms of `[]\^`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum CaseMapping {
    /// Only `A`-`Z` map to `a`-`z`.
    Ascii,
    /// ASCII, plus `[` `]` `\` `^` map to `{` `}` `|` `~`. This is the
    /// default when a server does not announce a mapping.
    #[default]
    Rfc1459,
    /// Like [`CaseMapping::Rfc1459`], but `~` and `^` stay distinct.
    Rfc1459Strict,
}

impl CaseMapping {
    /// Reads the value of an `RPL_ISUPPORT` `CASEMAPPING` token.
    ///
    /// Returns `None` for a mapping this crate does not know, so the caller
    /// can decide what to fall back to.
    pub fn from_isupport(value: &str) -> Option<Self> {
        match value.to_ascii_lowercase().as_str() {
            "ascii" => Some(Self::Ascii),
            "rfc1459" => Some(Self::Rfc1459),
            // Both spellings are in use.
            "rfc1459-strict" | "strict-rfc1459" => Some(Self::Rfc1459Strict),
            _ => None,
        }
    }

    /// Folds one character to its lower case form under this mapping.
    pub fn fold_char(self, c: char) -> char {
        match (self, c) {
            (_, 'A'..='Z') => c.to_ascii_lowercase(),
            (Self::Rfc1459 | Self::Rfc1459Strict, '[') => '{',
            (Self::Rfc1459 | Self::Rfc1459Strict, ']') => '}',
            (Self::Rfc1459 | Self::Rfc1459Strict, '\\') => '|',
            (Self::Rfc1459, '^') => '~',
            _ => c,
        }
    }

    /// Folds a name so that two names the server considers equal produce the
    /// same string. Use the result as a lookup key, not for display.
    pub fn fold(self, name: &str) -> String {
        name.chars().map(|c| self.fold_char(c)).collect()
    }

    /// Returns whether the server would treat the two names as the same.
    pub fn eq(self, a: &str, b: &str) -> bool {
        let mut left = a.chars().map(|c| self.fold_char(c));
        let mut right = b.chars().map(|c| self.fold_char(c));
        loop {
            match (left.next(), right.next()) {
                (None, None) => return true,
                (x, y) if x == y => {}
                _ => return false,
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_isupport_values() {
        assert_eq!(
            CaseMapping::from_isupport("ascii"),
            Some(CaseMapping::Ascii)
        );
        assert_eq!(
            CaseMapping::from_isupport("rfc1459"),
            Some(CaseMapping::Rfc1459)
        );
        assert_eq!(
            CaseMapping::from_isupport("rfc1459-strict"),
            Some(CaseMapping::Rfc1459Strict)
        );
        assert_eq!(
            CaseMapping::from_isupport("strict-rfc1459"),
            Some(CaseMapping::Rfc1459Strict)
        );
        assert_eq!(CaseMapping::from_isupport("rfc7613"), None);
    }

    #[test]
    fn default_is_rfc1459() {
        assert_eq!(CaseMapping::default(), CaseMapping::Rfc1459);
    }

    #[test]
    fn ascii_folds_letters_only() {
        assert_eq!(CaseMapping::Ascii.fold("#Rust[\\]^"), "#rust[\\]^");
    }

    #[test]
    fn rfc1459_folds_brackets_and_tilde() {
        assert_eq!(CaseMapping::Rfc1459.fold("Nick[\\]^"), "nick{|}~");
        assert!(CaseMapping::Rfc1459.eq("Nick[a]", "nick{A}"));
    }

    #[test]
    fn strict_keeps_tilde_and_caret_apart() {
        assert_eq!(CaseMapping::Rfc1459Strict.fold("Nick[\\]^"), "nick{|}^");
        assert!(!CaseMapping::Rfc1459Strict.eq("a~", "a^"));
        assert!(CaseMapping::Rfc1459.eq("a~", "a^"));
    }

    #[test]
    fn non_ascii_is_left_alone() {
        assert_eq!(CaseMapping::Rfc1459.fold("#日本語Ä"), "#日本語Ä");
        assert!(!CaseMapping::Rfc1459.eq("abc", "abcd"));
    }
}
