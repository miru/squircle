//! Server parameters announced in `RPL_ISUPPORT` (005).

use std::collections::BTreeMap;

use squircle_proto::CaseMapping;

/// What a server says about itself: limits, prefixes, its network name.
///
/// Tokens are kept as text; the getters interpret the ones the client uses.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Isupport {
    tokens: BTreeMap<String, String>,
}

impl Isupport {
    /// Applies the tokens of one 005 reply. `tokens` is the reply's
    /// parameters without the leading nickname and the trailing text.
    pub(crate) fn apply<'a>(&mut self, tokens: impl IntoIterator<Item = &'a str>) {
        for token in tokens {
            if let Some(removed) = token.strip_prefix('-') {
                self.tokens.remove(&removed.to_ascii_uppercase());
                continue;
            }
            let (key, value) = token.split_once('=').unwrap_or((token, ""));
            if key.is_empty() {
                continue;
            }
            self.tokens
                .insert(key.to_ascii_uppercase(), unescape(value));
        }
    }

    /// The raw value of a token, or `None` when the server did not send it.
    /// A token without a value gives an empty string. Keys are upper case.
    pub fn get(&self, key: &str) -> Option<&str> {
        self.tokens.get(key).map(String::as_str)
    }

    /// How the server compares nicknames and channel names.
    ///
    /// Falls back to the protocol's default when the server names no
    /// mapping, or one this client does not know.
    pub fn casemapping(&self) -> CaseMapping {
        self.get("CASEMAPPING")
            .and_then(CaseMapping::from_isupport)
            .unwrap_or_default()
    }

    /// The network's name, such as `Libera.Chat`.
    pub fn network(&self) -> Option<&str> {
        self.get("NETWORK")
    }

    /// The characters a channel name can start with.
    pub fn chantypes(&self) -> &str {
        self.get("CHANTYPES").unwrap_or("#&")
    }
}

/// Reverses the `\xHH` escaping of token values.
fn unescape(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    let mut rest = value;
    while let Some(index) = rest.find("\\x") {
        out.push_str(&rest[..index]);
        let after = &rest[index + 2..];
        let byte = after
            .get(..2)
            .and_then(|hex| u8::from_str_radix(hex, 16).ok());
        match byte {
            Some(byte) if byte.is_ascii() => {
                out.push(char::from(byte));
                rest = &after[2..];
            }
            _ => {
                out.push_str("\\x");
                rest = after;
            }
        }
    }
    out.push_str(rest);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_tokens_and_defaults() {
        let mut isupport = Isupport::default();
        assert_eq!(isupport.casemapping(), CaseMapping::Rfc1459);
        assert_eq!(isupport.chantypes(), "#&");
        assert_eq!(isupport.network(), None);

        isupport.apply([
            "CASEMAPPING=ascii",
            "chantypes=#",
            "NETWORK=Example\\x20Net",
            "SAFELIST",
        ]);
        assert_eq!(isupport.casemapping(), CaseMapping::Ascii);
        assert_eq!(isupport.chantypes(), "#");
        assert_eq!(isupport.network(), Some("Example Net"));
        assert_eq!(isupport.get("SAFELIST"), Some(""));
        assert_eq!(isupport.get("MISSING"), None);
    }

    #[test]
    fn later_replies_update_and_remove_tokens() {
        let mut isupport = Isupport::default();
        isupport.apply(["NICKLEN=9", "SAFELIST"]);
        isupport.apply(["NICKLEN=30", "-SAFELIST"]);
        assert_eq!(isupport.get("NICKLEN"), Some("30"));
        assert_eq!(isupport.get("SAFELIST"), None);
    }

    #[test]
    fn unknown_casemapping_uses_the_default() {
        let mut isupport = Isupport::default();
        isupport.apply(["CASEMAPPING=rfc7613"]);
        assert_eq!(isupport.casemapping(), CaseMapping::Rfc1459);
    }

    #[test]
    fn leaves_broken_escapes_alone() {
        assert_eq!(unescape("a\\x20b\\x3Dc"), "a b=c");
        assert_eq!(unescape("a\\xZZb"), "a\\xZZb");
        assert_eq!(unescape("a\\x2"), "a\\x2");
        assert_eq!(unescape("日本\\x20語"), "日本 語");
        assert_eq!(unescape("a\\xFFb"), "a\\xFFb");
    }
}
