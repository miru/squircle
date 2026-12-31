//! What the user tells us about themselves.

use std::fmt;

use zeroize::Zeroize;

/// Identity and credentials for one connection.
#[derive(Clone, PartialEq, Eq)]
pub struct Config {
    /// The nickname to ask for first.
    pub nick: String,
    /// Nicknames to try, in order, when the first is taken. After these,
    /// underscores are appended to the last one tried.
    pub alt_nicks: Vec<String>,
    /// The user name (ident). Servers may override it.
    pub username: String,
    /// The free-form "real name" shown in WHOIS.
    pub realname: String,
    /// The server password (`PASS`), when the server needs one.
    pub server_password: Option<String>,
    /// Account credentials. When set, logging in is mandatory: if the server
    /// cannot or will not authenticate us, the session quits rather than
    /// continue without the account.
    pub sasl: Option<SaslPlain>,
}

impl Config {
    /// A configuration that uses `nick` for the user and real names too,
    /// with no passwords.
    pub fn new(nick: impl Into<String>) -> Self {
        let nick = nick.into();
        Self {
            username: nick.clone(),
            realname: nick.clone(),
            nick,
            alt_nicks: Vec::new(),
            server_password: None,
            sasl: None,
        }
    }
}

impl fmt::Debug for Config {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Config")
            .field("nick", &self.nick)
            .field("alt_nicks", &self.alt_nicks)
            .field("username", &self.username)
            .field("realname", &self.realname)
            .field(
                "server_password",
                &self.server_password.as_ref().map(|_| "<redacted>"),
            )
            .field("sasl", &self.sasl)
            .finish()
    }
}

/// Account name and password for SASL PLAIN.
///
/// PLAIN sends the password to the server as-is, so it should only be used
/// over TLS.
#[derive(Clone, PartialEq, Eq)]
pub struct SaslPlain {
    /// The account to log in to.
    pub account: String,
    /// The account's password.
    pub password: String,
}

impl fmt::Debug for SaslPlain {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SaslPlain")
            .field("account", &self.account)
            .field("password", &"<redacted>")
            .finish()
    }
}

impl Drop for Config {
    fn drop(&mut self) {
        if let Some(password) = &mut self.server_password {
            password.zeroize();
        }
    }
}

impl Drop for SaslPlain {
    fn drop(&mut self) {
        self.password.zeroize();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn debug_output_hides_passwords() {
        let mut config = Config::new("alice");
        config.server_password = Some("hunter2".into());
        config.sasl = Some(SaslPlain {
            account: "alice".into(),
            password: "correct horse".into(),
        });
        let printed = format!("{config:?}");
        assert!(!printed.contains("hunter2"));
        assert!(!printed.contains("correct horse"));
        assert!(printed.contains("alice"));
    }
}
