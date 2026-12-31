//! Plain data that crosses the language boundary, and its conversions.

use std::time::Duration;

use squircle_client::{AuthFailure, Config, Event, Member, Placed, SaslPlain};
use squircle_engine::{Disconnect, EngineEvent, Policy, Reconnect};
use squircle_net::{ConnectOptions, Rejected, Security, TextEncoding};
use squircle_proto::{CaseMapping, MAX_MESSAGE_BYTES, Message, Source, Tag};
use zeroize::Zeroize;

/// Where to connect and who to be.
#[derive(Clone, uniffi::Record)]
pub struct ConnectionSettings {
    /// Host name or IP address of the server.
    pub host: String,
    /// TCP port. The usual ports are 6697 with TLS and 6667 without.
    pub port: u16,
    /// Whether to encrypt the connection with TLS.
    pub use_tls: bool,
    /// The nickname to ask for first.
    pub nick: String,
    /// Nicknames to try, in order, when the first is taken.
    pub alt_nicks: Vec<String>,
    /// The user name (ident).
    pub username: String,
    /// The free-form "real name" shown to other users.
    pub realname: String,
    /// The server password, when the server needs one.
    pub server_password: Option<String>,
    /// Account credentials. When set, logging in is mandatory: the
    /// connection ends if the server cannot or will not log us in.
    pub account: Option<Account>,
    /// The name of the text encoding to send in, such as `ISO-2022-JP`, for
    /// networks that do not use UTF-8. Leave empty for UTF-8.
    pub send_encoding: Option<String>,
    /// The name of the text encoding in which to read received lines that
    /// are not UTF-8, such as `ISO-2022-JP`. Lines that are valid UTF-8 are
    /// always read as UTF-8. Leave empty for UTF-8, which reads the rest as
    /// Windows-1252. This does not follow `send_encoding`.
    pub receive_encoding: Option<String>,
    /// Whether to connect again, and go back into the channels we were in,
    /// when the connection is lost or cannot be opened. The wait starts at
    /// a few seconds and grows with each failure, up to a few minutes.
    pub reconnect: bool,
    /// Whether the server password and the account's password may be sent
    /// over a connection that is not encrypted, where anybody on the way
    /// can read them. Without it, settings that hold a password and do not
    /// use TLS are refused. Set it only once the user has agreed.
    pub allow_password_without_tls: bool,
}

/// A length of time in whole seconds, rounded up.
fn whole_seconds(time: Duration) -> u32 {
    let seconds = time.as_secs() + u64::from(time.subsec_nanos() > 0);
    u32::try_from(seconds).unwrap_or(u32::MAX)
}

/// Whether `text` contains a NUL, CR or LF that cannot appear on an IRC line.
fn contains_forbidden(text: &str) -> bool {
    text.contains(['\0', '\r', '\n'])
}

/// Validates a single-word registration token (nickname or username).
fn validate_single_token(value: &str, label: &str) -> Result<(), String> {
    if contains_forbidden(value) {
        return Err(format!("{label} contains a forbidden control character"));
    }
    if value.chars().any(char::is_whitespace) || value.starts_with(':') {
        return Err(format!("{label} cannot contain spaces or start with ':'"));
    }
    Ok(())
}

/// The name of an encoding as given in the settings; UTF-8 when left empty.
fn encoding_label(setting: Option<&str>) -> &str {
    match setting.map(str::trim) {
        None | Some("") => "utf-8",
        Some(label) => label,
    }
}

/// An account name and its password.
#[derive(Clone, uniffi::Record)]
pub struct Account {
    /// The account to log in to.
    pub name: String,
    /// The account's password.
    pub password: String,
}

impl std::fmt::Debug for Account {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Account")
            .field("name", &self.name)
            .field("password", &"<redacted>")
            .finish()
    }
}

impl std::fmt::Debug for ConnectionSettings {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ConnectionSettings")
            .field("host", &self.host)
            .field("port", &self.port)
            .field("use_tls", &self.use_tls)
            .field("nick", &self.nick)
            .field("alt_nicks", &self.alt_nicks)
            .field("username", &self.username)
            .field("realname", &self.realname)
            .field(
                "server_password",
                &self.server_password.as_ref().map(|_| "<redacted>"),
            )
            .field("account", &self.account)
            .field("send_encoding", &self.send_encoding)
            .field("receive_encoding", &self.receive_encoding)
            .field("reconnect", &self.reconnect)
            .field(
                "allow_password_without_tls",
                &self.allow_password_without_tls,
            )
            .finish()
    }
}

impl ConnectionSettings {
    /// How the connection is to be looked after.
    pub(crate) fn policy(&self) -> Policy {
        Policy {
            reconnect: self.reconnect.then(Reconnect::default),
            ..Policy::default()
        }
    }

    /// Splits the settings into what the transport and the session need.
    /// Returns a description of the problem when a setting is unusable.
    pub(crate) fn into_parts(mut self) -> Result<(ConnectOptions, Config), String> {
        let result = self.validate_and_build();
        if result.is_err() {
            if let Some(password) = &mut self.server_password {
                password.zeroize();
            }
            if let Some(account) = &mut self.account {
                account.password.zeroize();
            }
        }
        result
    }

    fn validate_and_build(&mut self) -> Result<(ConnectOptions, Config), String> {
        let host = self.host.trim();
        if host.is_empty() {
            return Err("the host is empty".to_owned());
        }
        if contains_forbidden(host) {
            return Err("the host contains a forbidden control character".to_owned());
        }

        let nick = self.nick.trim();
        if nick.is_empty() {
            return Err("the nickname is empty".to_owned());
        }
        validate_single_token(nick, "the nickname")?;
        for alt in &self.alt_nicks {
            if !alt.is_empty() {
                validate_single_token(alt, "an alternate nickname")?;
            }
        }
        if !self.username.trim().is_empty() {
            validate_single_token(&self.username, "the username")?;
        }
        if contains_forbidden(&self.realname) {
            return Err("the real name contains a forbidden control character".to_owned());
        }

        let has_password = self
            .server_password
            .as_ref()
            .is_some_and(|password| !password.is_empty())
            || self.account.is_some();
        if has_password && !self.use_tls && !self.allow_password_without_tls {
            return Err(
                "a password would be sent without encryption, and the user has not agreed to that"
                    .to_owned(),
            );
        }
        let sending = encoding_label(self.send_encoding.as_deref());
        let reading = encoding_label(self.receive_encoding.as_deref());
        for label in [sending, reading] {
            if TextEncoding::legacy(label).is_none() {
                return Err(format!("unknown or unsupported text encoding: {label}"));
            }
        }
        let encoding = TextEncoding::sending_and_reading(sending, reading)
            .ok_or_else(|| format!("unusable text encodings: {sending}, {reading}"))?;

        if let Some(password) = self.server_password.as_deref().filter(|p| !p.is_empty()) {
            if contains_forbidden(password) {
                return Err("the server password contains a forbidden control character".to_owned());
            }
            let mut line = Message::new("PASS", [password])
                .encode()
                .map_err(|_| "the server password cannot be sent as a valid IRC line".to_owned())?;
            let encoded = encoding.encode(&line);
            line.zeroize();
            let mut encoded = encoded.map_err(|_| {
                format!(
                    "the server password has a character that {} cannot express",
                    encoding.outgoing_name()
                )
            })?;
            let len = encoded.len();
            encoded.zeroize();
            if len + 2 > MAX_MESSAGE_BYTES {
                return Err("the server password is longer than the protocol allows".to_owned());
            }
        }

        if let Some(account) = &self.account
            && (contains_forbidden(&account.name) || contains_forbidden(&account.password))
        {
            return Err("the account credentials contain a forbidden control character".to_owned());
        }

        let mut options = ConnectOptions::tls(host);
        options.port = self.port;
        options.encoding = encoding;
        if !self.use_tls {
            options.security = Security::Plaintext;
        }

        let mut config = Config::new(nick);
        config.alt_nicks = std::mem::take(&mut self.alt_nicks);
        if !self.username.trim().is_empty() {
            config.username = std::mem::take(&mut self.username);
        }
        if !self.realname.trim().is_empty() {
            config.realname = std::mem::take(&mut self.realname);
        }
        config.server_password = self
            .server_password
            .take()
            .filter(|password| !password.is_empty());
        config.sasl = self.account.take().map(|account| SaslPlain {
            account: account.name,
            password: account.password,
        });
        Ok((options, config))
    }
}

/// One IRC message.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct IrcMessage {
    /// IRCv3 message tags.
    pub tags: Vec<IrcTag>,
    /// Who sent the message. Absent on messages we send.
    pub source: Option<IrcSource>,
    /// The command in upper case (`PRIVMSG`), or a three digit numeric.
    pub command: String,
    /// The parameters.
    pub params: Vec<String>,
}

/// One message tag.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct IrcTag {
    /// The tag key.
    pub key: String,
    /// The value, empty when the tag has none.
    pub value: String,
}

/// The sender of a message: a server, or a user as `name!user@host`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct IrcSource {
    /// The nickname, or the server name.
    pub name: String,
    /// The user (ident) part, when present.
    pub user: Option<String>,
    /// The host part, when present.
    pub host: Option<String>,
}

impl From<Message> for IrcMessage {
    fn from(message: Message) -> Self {
        Self {
            tags: message
                .tags
                .into_iter()
                .map(|tag| IrcTag {
                    key: tag.key,
                    value: tag.value,
                })
                .collect(),
            source: message.source.map(|source| IrcSource {
                name: source.name,
                user: source.user,
                host: source.host,
            }),
            command: message.command,
            params: message.params,
        }
    }
}

impl From<IrcMessage> for Message {
    fn from(message: IrcMessage) -> Self {
        let mut converted = Message::new(&message.command, message.params);
        converted.tags = message
            .tags
            .into_iter()
            .map(|tag| Tag::new(tag.key, tag.value))
            .collect();
        converted.source = message.source.map(|source| Source {
            name: source.name,
            user: source.user,
            host: source.host,
        });
        converted
    }
}

/// Something that happened on a connection.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum ConnectionEvent {
    /// The connection is open and registration has begun.
    Connected,
    /// A message arrived. Every well-formed message is reported.
    Received {
        /// The message.
        message: IrcMessage,
    },
    /// The server accepted us.
    Registered {
        /// Our nickname on this server, which can differ from the one
        /// asked for.
        nick: String,
    },
    /// We are logged in to an account.
    LoggedIn {
        /// The account name as the server reports it.
        account: String,
    },
    /// Logging in did not work. The connection is being closed.
    AuthenticationFailed {
        /// Why.
        reason: AuthFailureReason,
    },
    /// The server refused a nickname during registration.
    NickRejected {
        /// The nickname that was refused.
        rejected: String,
        /// The nickname now being tried. When absent, nothing is left to
        /// try and the connection is being closed.
        trying: Option<String>,
    },
    /// The server reported a fatal error.
    ServerError {
        /// The server's explanation.
        text: String,
    },
    /// A line arrived that could not be used. The connection carries on.
    UnusableLine {
        /// What was wrong, for diagnostics.
        description: String,
    },
    /// A message could not be sent. The connection carries on.
    SendFailed {
        /// The message that was not sent.
        message: IrcMessage,
        /// Why, in English, for diagnostics.
        description: String,
    },
    /// We joined a channel.
    ChannelJoined {
        /// The channel's name.
        channel: String,
    },
    /// We are no longer in a channel: we left it or were removed from it.
    ChannelLeft {
        /// The channel's name.
        channel: String,
    },
    /// A channel's topic was learned, set or cleared.
    TopicChanged {
        /// The channel's name.
        channel: String,
        /// The topic now. Absent when there is none.
        topic: Option<String>,
    },
    /// The server has listed everyone in a channel we are in: once after
    /// we joined, and again whenever the list is asked for (`NAMES`). It
    /// replaces whatever was known of the channel's members.
    MembersChanged {
        /// The channel's name.
        channel: String,
        /// Everyone in the channel now, in the order to show them: those
        /// of the highest rank first, and in alphabetical order of
        /// nickname within a rank.
        members: Vec<ChannelMember>,
    },
    /// Some of the people in a channel, or their ranks, changed. It is a
    /// change to the list last given by
    /// [`ConnectionEvent::MembersChanged`] and the updates since, and is
    /// reported only after that event: take out everyone in `removed`,
    /// then put in everyone in `placed`, in the order given. A list that
    /// did not get every update no longer fits; ask the server for it
    /// again with `NAMES`.
    MembersUpdated {
        /// The channel's name.
        channel: String,
        /// The nicknames to take out, written exactly as the list has
        /// them. Someone whose rank or nickname changed is among them and
        /// comes back in `placed`.
        removed: Vec<String>,
        /// Those to put in, by rising position.
        placed: Vec<PlacedMember>,
    },
    /// Our own nickname changed after registration.
    NickChanged {
        /// Our new nickname.
        nick: String,
    },
    /// The connection ended, or could not be opened, and will be tried
    /// again. Only reported when the settings ask for reconnecting. What
    /// was known about channels is out of date from here on: we are in
    /// none until [`ConnectionEvent::ChannelJoined`] says so again.
    ConnectionLost {
        /// Why.
        reason: DisconnectReason,
        /// Details in English, for diagnostics.
        description: String,
        /// How long until the next attempt, rounded up to whole seconds.
        retry_in_seconds: u32,
    },
    /// The server said how it compares nicknames and channel names.
    /// Until it does, [`NameCase::Rfc1459`] holds.
    NameCaseChanged {
        /// The rule from now on.
        rule: NameCase,
    },
    /// The wait is over and a new connection is being opened. Followed by
    /// [`ConnectionEvent::Connected`] or another
    /// [`ConnectionEvent::ConnectionLost`].
    Reconnecting,
    /// The connection is over and will not be tried again. This is always
    /// the last event.
    Disconnected {
        /// Why.
        reason: DisconnectReason,
        /// Details in English, for diagnostics.
        description: String,
    },
}

/// Which letters a server treats as the same in nicknames and channel
/// names. `A` to `Z` and `a` to `z` are the same in all of them.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum NameCase {
    /// Nothing else.
    Ascii,
    /// Also `[]\^` and `{}|~` (RFC 2812, section 2.2). The default.
    Rfc1459,
    /// Also `[]\` and `{}|`.
    Rfc1459Strict,
}

impl From<CaseMapping> for NameCase {
    fn from(mapping: CaseMapping) -> Self {
        match mapping {
            CaseMapping::Ascii => Self::Ascii,
            CaseMapping::Rfc1459 => Self::Rfc1459,
            CaseMapping::Rfc1459Strict => Self::Rfc1459Strict,
        }
    }
}

/// Why logging in failed.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AuthFailureReason {
    /// The server does not offer a login method we support.
    NotOffered,
    /// The server offered logging in but would not enable it.
    Refused,
    /// The server rejected the account name or password.
    Rejected,
}

/// Why a connection ended.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum DisconnectReason {
    /// The connection could not be opened.
    ConnectFailed,
    /// We left.
    Quit,
    /// The server closed the connection.
    ClosedByServer,
    /// The connection broke.
    ConnectionLost,
    /// The server stopped answering.
    TimedOut,
}

impl From<&Disconnect> for DisconnectReason {
    fn from(disconnect: &Disconnect) -> Self {
        match disconnect {
            Disconnect::ConnectFailed(_) => Self::ConnectFailed,
            Disconnect::Quit => Self::Quit,
            Disconnect::ClosedByServer => Self::ClosedByServer,
            Disconnect::Io(_) => Self::ConnectionLost,
            Disconnect::TimedOut => Self::TimedOut,
        }
    }
}

/// Someone in a channel.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ChannelMember {
    /// The nickname, as the server last wrote it.
    pub nick: String,
    /// The rank symbols this person holds in the channel, highest first:
    /// `"@"` for an operator, `"@+"` for an operator who also has voice,
    /// and an empty string for nobody in particular.
    pub prefixes: String,
}

/// A member and where they stand in the list of their channel.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PlacedMember {
    /// The position in the list as it is once every change of the event
    /// is made, counted from 0.
    pub index: u32,
    /// The member.
    pub member: ChannelMember,
}

impl From<Placed> for PlacedMember {
    fn from(placed: Placed) -> Self {
        Self {
            index: u32::try_from(placed.index).unwrap_or(u32::MAX),
            member: placed.member.into(),
        }
    }
}

impl From<Member> for ChannelMember {
    fn from(member: Member) -> Self {
        Self {
            nick: member.nick().to_owned(),
            prefixes: member.prefixes().to_owned(),
        }
    }
}

impl ConnectionEvent {
    /// Turns an engine event into the event the user interface sees.
    ///
    /// Gives `None` for an event that is not part of this API. There is
    /// none at present.
    pub(crate) fn from_engine(event: EngineEvent) -> Option<Self> {
        Some(match event {
            EngineEvent::Connected => Self::Connected,
            EngineEvent::Received(message) => Self::Received {
                message: message.into(),
            },
            EngineEvent::Session(event) => return Self::from_session(event),
            EngineEvent::Rejected(Rejected::TooLong) => Self::UnusableLine {
                description: "the line was too long".to_owned(),
            },
            EngineEvent::Rejected(Rejected::Malformed { line, error }) => Self::UnusableLine {
                description: format!("{error}: {line}"),
            },
            EngineEvent::SendFailed {
                mut message,
                failure,
            } => {
                if message.command.eq_ignore_ascii_case("PASS")
                    || message.command.eq_ignore_ascii_case("AUTHENTICATE")
                {
                    message.params.clear();
                }
                Self::SendFailed {
                    message: message.into(),
                    description: failure.to_string(),
                }
            }
            EngineEvent::Lost {
                disconnect,
                retry_in,
            } => Self::ConnectionLost {
                reason: (&disconnect).into(),
                description: disconnect.to_string(),
                retry_in_seconds: whole_seconds(retry_in),
            },
            EngineEvent::Reconnecting => Self::Reconnecting,
            EngineEvent::Disconnected(disconnect) => Self::Disconnected {
                reason: (&disconnect).into(),
                description: disconnect.to_string(),
            },
        })
    }

    fn from_session(event: Event) -> Option<Self> {
        Some(match event {
            Event::Registered { nick } => Self::Registered { nick },
            Event::LoggedIn { account } => Self::LoggedIn { account },
            Event::AuthenticationFailed(failure) => Self::AuthenticationFailed {
                reason: match failure {
                    AuthFailure::NotOffered => AuthFailureReason::NotOffered,
                    AuthFailure::Refused => AuthFailureReason::Refused,
                    AuthFailure::Rejected => AuthFailureReason::Rejected,
                },
            },
            Event::NickRejected { rejected, trying } => Self::NickRejected { rejected, trying },
            Event::ServerError(text) => Self::ServerError { text },
            Event::Joined { channel } => Self::ChannelJoined { channel },
            Event::Left { channel } => Self::ChannelLeft { channel },
            Event::TopicChanged { channel, topic } => Self::TopicChanged { channel, topic },
            Event::NickChanged { nick } => Self::NickChanged { nick },
            Event::CaseMappingChanged { mapping } => Self::NameCaseChanged {
                rule: mapping.into(),
            },
            Event::MembersChanged { channel, members } => Self::MembersChanged {
                channel,
                members: members.into_iter().map(Into::into).collect(),
            },
            Event::MembersUpdated {
                channel,
                removed,
                placed,
            } => Self::MembersUpdated {
                channel,
                removed,
                placed: placed.into_iter().map(Into::into).collect(),
            },
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn settings() -> ConnectionSettings {
        ConnectionSettings {
            host: "irc.example.net".into(),
            port: 6697,
            use_tls: true,
            nick: "alice".into(),
            alt_nicks: vec![],
            username: String::new(),
            realname: String::new(),
            server_password: None,
            account: None,
            send_encoding: None,
            receive_encoding: None,
            reconnect: false,
            allow_password_without_tls: false,
        }
    }

    #[test]
    fn reconnecting_is_asked_for_in_the_settings() {
        assert_eq!(settings().policy().reconnect, None);
        let persistent = ConnectionSettings {
            reconnect: true,
            ..settings()
        };
        assert_eq!(persistent.policy().reconnect, Some(Reconnect::default()));
        // Either way a dead connection is noticed.
        assert_eq!(
            persistent.policy().keep_alive,
            settings().policy().keep_alive
        );
    }

    #[test]
    fn a_lost_connection_is_reported_with_the_wait_before_the_next_attempt() {
        let lost = EngineEvent::Lost {
            disconnect: Disconnect::TimedOut,
            retry_in: Duration::from_millis(4_200),
        };
        match ConnectionEvent::from_engine(lost) {
            Some(ConnectionEvent::ConnectionLost {
                reason,
                description,
                retry_in_seconds,
            }) => {
                assert_eq!(reason, DisconnectReason::TimedOut);
                assert_eq!(description, "the server stopped answering");
                // Rounded up: saying "in 4 seconds" and taking longer is worse.
                assert_eq!(retry_in_seconds, 5);
            }
            other => panic!("unexpected {other:?}"),
        }
        assert_eq!(
            ConnectionEvent::from_engine(EngineEvent::Reconnecting),
            Some(ConnectionEvent::Reconnecting)
        );
    }

    #[test]
    fn passes_on_only_the_events_that_are_part_of_the_api() {
        let registered = EngineEvent::Session(Event::Registered {
            nick: "alice".into(),
        });
        assert_eq!(
            ConnectionEvent::from_engine(registered),
            Some(ConnectionEvent::Registered {
                nick: "alice".into()
            })
        );
        assert_eq!(
            ConnectionEvent::from_engine(EngineEvent::Connected),
            Some(ConnectionEvent::Connected)
        );

        let convert = |event| ConnectionEvent::from_engine(EngineEvent::Session(event));
        assert_eq!(
            convert(Event::Joined {
                channel: "#rust".into()
            }),
            Some(ConnectionEvent::ChannelJoined {
                channel: "#rust".into()
            })
        );
        assert_eq!(
            convert(Event::Left {
                channel: "#rust".into()
            }),
            Some(ConnectionEvent::ChannelLeft {
                channel: "#rust".into()
            })
        );
        assert_eq!(
            convert(Event::TopicChanged {
                channel: "#rust".into(),
                topic: Some("Fearless concurrency".into()),
            }),
            Some(ConnectionEvent::TopicChanged {
                channel: "#rust".into(),
                topic: Some("Fearless concurrency".into()),
            })
        );
        assert_eq!(
            convert(Event::NickChanged {
                nick: "alicia".into()
            }),
            Some(ConnectionEvent::NickChanged {
                nick: "alicia".into()
            })
        );

        assert_eq!(
            convert(Event::MembersChanged {
                channel: "#rust".into(),
                members: vec![Member::new("bob", "@+"), Member::new("alice", "")],
            }),
            Some(ConnectionEvent::MembersChanged {
                channel: "#rust".into(),
                members: vec![
                    ChannelMember {
                        nick: "bob".into(),
                        prefixes: "@+".into()
                    },
                    ChannelMember {
                        nick: "alice".into(),
                        prefixes: String::new()
                    },
                ],
            })
        );
    }

    #[test]
    fn a_change_to_the_members_is_passed_on_as_a_change() {
        let convert = |event| ConnectionEvent::from_engine(EngineEvent::Session(event));
        assert_eq!(
            convert(Event::MembersUpdated {
                channel: "#rust".into(),
                removed: vec!["bob".into()],
                placed: vec![Placed {
                    index: 3,
                    member: Member::new("robert", "+"),
                }],
            }),
            Some(ConnectionEvent::MembersUpdated {
                channel: "#rust".into(),
                removed: vec!["bob".into()],
                placed: vec![PlacedMember {
                    index: 3,
                    member: ChannelMember {
                        nick: "robert".into(),
                        prefixes: "+".into()
                    },
                }],
            })
        );
    }

    #[test]
    fn a_password_is_not_sent_without_encryption_unless_that_was_allowed() {
        let plain = || ConnectionSettings {
            port: 6667,
            use_tls: false,
            ..settings()
        };
        // Without a password there is nothing to protect.
        assert!(plain().into_parts().is_ok());

        let with_password = || ConnectionSettings {
            server_password: Some("secret".into()),
            ..plain()
        };
        let with_account = || ConnectionSettings {
            account: Some(Account {
                name: "alice".into(),
                password: "sesame".into(),
            }),
            ..plain()
        };
        for refused in [with_password(), with_account()] {
            let problem = refused.into_parts().unwrap_err();
            assert!(problem.contains("without encryption"), "{problem}");
            assert!(!problem.contains("secret") && !problem.contains("sesame"));
        }
        // An empty password is none.
        let empty = ConnectionSettings {
            server_password: Some(String::new()),
            ..plain()
        };
        assert!(empty.into_parts().is_ok());

        for allowed in [with_password(), with_account()] {
            let allowed = ConnectionSettings {
                allow_password_without_tls: true,
                ..allowed
            };
            assert!(allowed.into_parts().is_ok());
        }
        // With encryption nothing needs allowing.
        let encrypted = ConnectionSettings {
            use_tls: true,
            ..with_password()
        };
        assert!(encrypted.into_parts().is_ok());
    }

    #[test]
    fn fills_in_defaults() {
        let (options, config) = settings().into_parts().unwrap();
        assert_eq!(options.host, "irc.example.net");
        assert_eq!(options.port, 6697);
        assert_eq!(options.security, Security::Tls);
        assert_eq!(options.encoding, TextEncoding::utf8());
        assert_eq!(config.nick, "alice");
        assert_eq!(config.username, "alice");
        assert_eq!(config.realname, "alice");
        assert_eq!(config.sasl, None);
    }

    #[test]
    fn carries_every_setting_across() {
        let (options, config) = ConnectionSettings {
            port: 6667,
            use_tls: false,
            alt_nicks: vec!["alice2".into()],
            username: "al".into(),
            realname: "Alice Liddell".into(),
            server_password: Some("secret".into()),
            account: Some(Account {
                name: "alice".into(),
                password: "sesame".into(),
            }),
            allow_password_without_tls: true,
            send_encoding: Some(" ISO-2022-JP ".into()),
            receive_encoding: Some("shift_jis".into()),
            ..settings()
        }
        .into_parts()
        .unwrap();

        assert_eq!(options.security, Security::Plaintext);
        assert_eq!(options.port, 6667);
        assert_eq!(options.encoding.outgoing_name(), "ISO-2022-JP");
        assert_eq!(options.encoding.fallback_name(), "Shift_JIS");
        assert_eq!(config.alt_nicks, ["alice2"]);
        assert_eq!(config.username, "al");
        assert_eq!(config.realname, "Alice Liddell");
        assert_eq!(config.server_password.as_deref(), Some("secret"));
        assert_eq!(config.sasl.as_ref().unwrap().account, "alice");
    }

    #[test]
    fn rejects_unusable_settings() {
        let no_host = ConnectionSettings {
            host: "  ".into(),
            ..settings()
        };
        assert!(no_host.into_parts().is_err());

        let no_nick = ConnectionSettings {
            nick: String::new(),
            ..settings()
        };
        assert!(no_nick.into_parts().is_err());

        let bad_sending = ConnectionSettings {
            send_encoding: Some("klingon".into()),
            ..settings()
        };
        assert!(bad_sending.into_parts().unwrap_err().contains("klingon"));

        let bad_reading = ConnectionSettings {
            send_encoding: Some("iso-2022-jp".into()),
            receive_encoding: Some("vulcan".into()),
            ..settings()
        };
        assert!(bad_reading.into_parts().unwrap_err().contains("vulcan"));
    }

    #[test]
    fn encodings_left_empty_mean_utf8() {
        let (options, _) = settings().into_parts().unwrap();
        assert_eq!(options.encoding, TextEncoding::utf8());

        let blank = ConnectionSettings {
            send_encoding: Some("  ".into()),
            receive_encoding: Some(String::new()),
            ..settings()
        };
        assert_eq!(blank.into_parts().unwrap().0.encoding, TextEncoding::utf8());

        // Each is on its own: reading ISO-2022-JP while sending UTF-8.
        let reading = ConnectionSettings {
            receive_encoding: Some("iso-2022-jp".into()),
            ..settings()
        };
        let encoding = reading.into_parts().unwrap().0.encoding;
        assert_eq!(encoding.outgoing_name(), "UTF-8");
        assert_eq!(encoding.fallback_name(), "ISO-2022-JP");
    }

    #[test]
    fn messages_survive_the_round_trip() {
        let original =
            Message::parse("@time=2026-01-01T00:00:00Z;flag :alice!a@host PRIVMSG #a :hi there")
                .unwrap();
        let converted: IrcMessage = original.clone().into();
        assert_eq!(converted.command, "PRIVMSG");
        assert_eq!(converted.source.as_ref().unwrap().name, "alice");
        assert_eq!(converted.tags[1].value, "");
        assert_eq!(Message::from(converted), original);
    }

    #[test]
    fn debug_output_hides_the_password() {
        let account = Account {
            name: "alice".into(),
            password: "sesame".into(),
        };
        assert!(!format!("{account:?}").contains("sesame"));
    }

    #[test]
    fn printing_the_settings_for_diagnostics_hides_the_passwords() {
        let secret = ConnectionSettings {
            server_password: Some("hunter2".into()),
            account: Some(Account {
                name: "alice".into(),
                password: "correct horse".into(),
            }),
            ..settings()
        };
        let printed = format!("{secret:?}");
        assert!(!printed.contains("hunter2"), "{printed}");
        assert!(!printed.contains("correct horse"), "{printed}");
        // What is not secret is still there to read.
        assert!(printed.contains("irc.example.net"), "{printed}");
        assert!(printed.contains("alice"), "{printed}");
    }

    #[test]
    fn the_rule_for_comparing_names_is_passed_on() {
        for (mapping, rule) in [
            (CaseMapping::Ascii, NameCase::Ascii),
            (CaseMapping::Rfc1459, NameCase::Rfc1459),
            (CaseMapping::Rfc1459Strict, NameCase::Rfc1459Strict),
        ] {
            assert_eq!(
                ConnectionEvent::from_session(Event::CaseMappingChanged { mapping }),
                Some(ConnectionEvent::NameCaseChanged { rule })
            );
        }
    }

    #[test]
    fn refuses_control_characters_and_unsendable_credentials() {
        let mut bad_nick = settings();
        bad_nick.nick = "alice\r\nQUIT".into();
        assert!(bad_nick.into_parts().is_err());

        let mut space_nick = settings();
        space_nick.nick = "alice bob".into();
        assert!(space_nick.into_parts().is_err());

        let mut nul_account = settings();
        nul_account.account = Some(Account {
            name: "alice\0bob".into(),
            password: "secret".into(),
        });
        let err = nul_account.into_parts().unwrap_err();
        assert!(!err.contains("secret"));

        let mut unmappable_pass = settings();
        unmappable_pass.send_encoding = Some("iso-2022-jp".into());
        unmappable_pass.server_password = Some("secret☕".into());
        let err = unmappable_pass.into_parts().unwrap_err();
        assert!(!err.contains("secret"));

        let mut huge_pass = settings();
        huge_pass.server_password = Some("x".repeat(600));
        let err = huge_pass.into_parts().unwrap_err();
        assert!(!err.contains("xxxx"));

        let failed = ConnectionEvent::from_engine(EngineEvent::SendFailed {
            message: Message::new("PASS", ["hunter2"]),
            failure: squircle_engine::SendFailure::TooLong,
        });
        match failed {
            Some(ConnectionEvent::SendFailed { message, .. }) => {
                assert_eq!(message.command, "PASS");
                assert!(message.params.is_empty());
            }
            other => panic!("unexpected {other:?}"),
        }
    }
}
