//! Capability bookkeeping.

use std::collections::{BTreeMap, BTreeSet};

/// Capabilities we turn on whenever a server offers them.
///
/// Only capabilities the client already copes with belong here: enabling
/// one changes what the server sends.
pub(crate) const WANTED: &[&str] = &["message-tags", "multi-prefix", "server-time"];

/// The capability that makes `AUTHENTICATE` available.
pub(crate) const SASL: &str = "sasl";

/// How many capabilities are remembered, offered or switched on. Servers
/// have a few dozen; one that keeps naming new ones does not get to fill
/// the memory.
pub(crate) const MAX_CAPABILITIES: usize = 512;

/// What the server offers and what is switched on.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub(crate) struct Capabilities {
    /// Offered capabilities with their values (`sasl=PLAIN,EXTERNAL`).
    offered: BTreeMap<String, Option<String>>,
    enabled: BTreeSet<String>,
}

impl Capabilities {
    /// Records one line of a `CAP LS` or `CAP NEW` list.
    pub(crate) fn offer(&mut self, list: &str) {
        for token in list.split_ascii_whitespace() {
            let (name, value) = match token.split_once('=') {
                Some((name, value)) => (name, Some(value.to_owned())),
                None => (token, None),
            };
            if self.offered.len() < MAX_CAPABILITIES || self.offered.contains_key(name) {
                self.offered.insert(name.to_owned(), value);
            }
        }
    }

    /// Records a `CAP ACK` list. A leading `-` means the capability was
    /// switched off.
    pub(crate) fn acknowledge(&mut self, list: &str) {
        for token in list.split_ascii_whitespace() {
            match token.strip_prefix('-') {
                Some(name) => {
                    self.enabled.remove(name);
                }
                None if self.enabled.len() < MAX_CAPABILITIES => {
                    self.enabled.insert(token.to_owned());
                }
                None => {}
            }
        }
    }

    /// Records a `CAP DEL` list: those capabilities are gone.
    pub(crate) fn withdraw(&mut self, list: &str) {
        for name in list.split_ascii_whitespace() {
            self.offered.remove(name);
            self.enabled.remove(name);
        }
    }

    pub(crate) fn is_offered(&self, name: &str) -> bool {
        self.offered.contains_key(name)
    }

    pub(crate) fn is_enabled(&self, name: &str) -> bool {
        self.enabled.contains(name)
    }

    pub(crate) fn enabled(&self) -> impl Iterator<Item = &str> {
        self.enabled.iter().map(String::as_str)
    }

    /// Whether the server offers SASL with the PLAIN mechanism. A server
    /// that does not list mechanisms is given the benefit of the doubt.
    pub(crate) fn offers_sasl_plain(&self) -> bool {
        match self.offered.get(SASL) {
            Some(Some(mechanisms)) => mechanisms
                .split(',')
                .any(|mechanism| mechanism.eq_ignore_ascii_case("PLAIN")),
            Some(None) => true,
            None => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tracks_offers_acks_and_withdrawals() {
        let mut caps = Capabilities::default();
        caps.offer("multi-prefix sasl=PLAIN,EXTERNAL  server-time");
        assert!(caps.is_offered("multi-prefix"));
        assert!(caps.is_offered("sasl"));
        assert!(!caps.is_offered("batch"));
        assert!(!caps.is_enabled("multi-prefix"));

        caps.acknowledge("multi-prefix server-time");
        assert_eq!(
            caps.enabled().collect::<Vec<_>>(),
            ["multi-prefix", "server-time"]
        );

        caps.acknowledge("-multi-prefix");
        assert!(!caps.is_enabled("multi-prefix"));

        caps.withdraw("server-time sasl");
        assert!(!caps.is_enabled("server-time"));
        assert!(!caps.is_offered("sasl"));
    }

    #[test]
    fn checks_sasl_mechanisms() {
        let mut caps = Capabilities::default();
        assert!(!caps.offers_sasl_plain());

        caps.offer("sasl=EXTERNAL,SCRAM-SHA-256");
        assert!(!caps.offers_sasl_plain());

        caps.offer("sasl=EXTERNAL,plain");
        assert!(caps.offers_sasl_plain());

        caps.offer("sasl");
        assert!(caps.offers_sasl_plain());
    }

    #[test]
    fn a_server_cannot_make_the_lists_grow_without_end() {
        let mut caps = Capabilities::default();
        caps.offer("sasl=PLAIN server-time");
        for number in 0..MAX_CAPABILITIES * 4 {
            caps.offer(&format!("vendor/cap-{number}=value"));
            caps.acknowledge(&format!("vendor/cap-{number}"));
        }
        assert!(caps.offered.len() <= MAX_CAPABILITIES);
        assert!(caps.enabled.len() <= MAX_CAPABILITIES);

        // What is already known can still change, and room comes back.
        caps.offer("sasl=EXTERNAL");
        assert!(!caps.offers_sasl_plain());
        caps.withdraw("vendor/cap-0");
        caps.offer("batch");
        caps.acknowledge("-vendor/cap-1 batch");
        assert!(caps.is_offered("batch"));
        assert!(caps.is_enabled("batch"));
    }
}
