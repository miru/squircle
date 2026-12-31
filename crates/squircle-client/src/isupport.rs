//! Server parameters announced in `RPL_ISUPPORT` (005).

use std::collections::BTreeMap;

use squircle_proto::CaseMapping;

/// How many tokens are remembered. Servers send a few dozen; one that
/// keeps sending new ones does not get to fill the memory.
pub(crate) const MAX_TOKENS: usize = 512;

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
            let key = key.to_ascii_uppercase();
            if self.tokens.len() < MAX_TOKENS || self.tokens.contains_key(&key) {
                self.tokens.insert(key, unescape(value));
            }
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

    /// The channel membership ranks, as `(modes, symbols)` with the highest
    /// rank first: `("ov", "@+")` means mode `o` shows as `@` and mode `v`
    /// as `+`. Both strings have the same number of characters.
    ///
    /// Falls back to operators and voice when the server does not say, or
    /// says something unreadable. A server can announce that it has none.
    pub fn prefix(&self) -> (&str, &str) {
        const DEFAULT: (&str, &str) = ("ov", "@+");
        let Some(value) = self.get("PREFIX") else {
            return DEFAULT;
        };
        if value.is_empty() {
            return ("", "");
        }
        value
            .strip_prefix('(')
            .and_then(|rest| rest.split_once(')'))
            .filter(|(modes, symbols)| modes.chars().count() == symbols.chars().count())
            .unwrap_or(DEFAULT)
    }

    /// The channel modes in their four groups: modes that manage a list
    /// and always take a parameter, modes that always take a parameter,
    /// modes that take one only when being set, and modes that take none.
    ///
    /// Falls back to the modes of the original protocol when the server
    /// does not say.
    pub fn chanmodes(&self) -> [&str; 4] {
        let Some(value) = self.get("CHANMODES") else {
            return ["b", "k", "l", "imnpst"];
        };
        let mut groups = [""; 4];
        for (group, modes) in groups.iter_mut().zip(value.split(',')) {
            *group = modes;
        }
        groups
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
    fn reads_membership_prefixes() {
        let mut isupport = Isupport::default();
        assert_eq!(isupport.prefix(), ("ov", "@+"));

        isupport.apply(["PREFIX=(qaohv)~&@%+"]);
        assert_eq!(isupport.prefix(), ("qaohv", "~&@%+"));

        // A server can say that it has no prefixes at all.
        isupport.apply(["PREFIX="]);
        assert_eq!(isupport.prefix(), ("", ""));
        isupport.apply(["PREFIX"]);
        assert_eq!(isupport.prefix(), ("", ""));
    }

    #[test]
    fn unreadable_prefixes_use_the_default() {
        for broken in ["PREFIX=ov@+", "PREFIX=(ov)@", "PREFIX=(ov", "PREFIX=(o)@+"] {
            let mut isupport = Isupport::default();
            isupport.apply([broken]);
            assert_eq!(isupport.prefix(), ("ov", "@+"), "{broken}");
        }
    }

    #[test]
    fn reads_channel_mode_groups() {
        let mut isupport = Isupport::default();
        assert_eq!(isupport.chanmodes(), ["b", "k", "l", "imnpst"]);

        isupport.apply(["CHANMODES=beI,k,l,BCMNORScimnpstz"]);
        assert_eq!(isupport.chanmodes(), ["beI", "k", "l", "BCMNORScimnpstz"]);

        // Missing groups are empty and extra groups are ignored.
        isupport.apply(["CHANMODES=b,k"]);
        assert_eq!(isupport.chanmodes(), ["b", "k", "", ""]);
        isupport.apply(["CHANMODES=b,k,l,imnpst,x,y"]);
        assert_eq!(isupport.chanmodes(), ["b", "k", "l", "imnpst"]);
    }

    #[test]
    fn leaves_broken_escapes_alone() {
        assert_eq!(unescape("a\\x20b\\x3Dc"), "a b=c");
        assert_eq!(unescape("a\\xZZb"), "a\\xZZb");
        assert_eq!(unescape("a\\x2"), "a\\x2");
        assert_eq!(unescape("日本\\x20語"), "日本 語");
        assert_eq!(unescape("a\\xFFb"), "a\\xFFb");
    }

    #[test]
    fn a_server_cannot_make_the_tokens_grow_without_end() {
        let mut isupport = Isupport::default();
        isupport.apply(["CASEMAPPING=ascii"]);
        for number in 0..MAX_TOKENS * 4 {
            isupport.apply([format!("X{number}=1").as_str()]);
        }
        assert!(isupport.tokens.len() <= MAX_TOKENS);

        // What is already known can still change, and room comes back.
        isupport.apply(["CASEMAPPING=rfc1459"]);
        assert_eq!(isupport.get("CASEMAPPING"), Some("rfc1459"));
        isupport.apply(["-X0", "NETWORK=Example"]);
        assert_eq!(isupport.network(), Some("Example"));
    }
}
