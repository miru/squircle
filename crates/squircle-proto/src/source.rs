//! The source (prefix) of a message.

use std::fmt;

/// Where a message came from: a server name, or a user as `nick!user@host`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Source {
    /// The nickname, or the server name when the message comes from a server.
    pub name: String,
    /// The user (ident) part, when present.
    pub user: Option<String>,
    /// The host part, when present.
    pub host: Option<String>,
}

impl Source {
    /// Splits a source, given without its leading `:`, into its parts.
    ///
    /// This never fails: anything that does not look like `nick!user@host`
    /// is kept whole as the name.
    pub fn parse(raw: &str) -> Self {
        let (rest, host) = match raw.split_once('@') {
            Some((rest, host)) => (rest, Some(host.to_owned())),
            None => (raw, None),
        };
        let (name, user) = match rest.split_once('!') {
            Some((name, user)) => (name, Some(user.to_owned())),
            None => (rest, None),
        };
        Self {
            name: name.to_owned(),
            user,
            host,
        }
    }
}

impl fmt::Display for Source {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.name)?;
        if let Some(user) = &self.user {
            write!(f, "!{user}")?;
        }
        if let Some(host) = &self.host {
            write!(f, "@{host}")?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_full_user_source() {
        let source = Source::parse("alice!ident@host.example");
        assert_eq!(source.name, "alice");
        assert_eq!(source.user.as_deref(), Some("ident"));
        assert_eq!(source.host.as_deref(), Some("host.example"));
    }

    #[test]
    fn parses_server_name() {
        let source = Source::parse("irc.example.net");
        assert_eq!(source.name, "irc.example.net");
        assert_eq!(source.user, None);
        assert_eq!(source.host, None);
    }

    #[test]
    fn parses_nick_with_host_only() {
        let source = Source::parse("alice@host.example");
        assert_eq!(source.name, "alice");
        assert_eq!(source.user, None);
        assert_eq!(source.host.as_deref(), Some("host.example"));
    }

    #[test]
    fn display_round_trips() {
        for raw in [
            "alice!ident@host.example",
            "alice@host",
            "alice!ident",
            "irc.example.net",
        ] {
            assert_eq!(Source::parse(raw).to_string(), raw);
        }
    }
}
