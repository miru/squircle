//! The session state machine.

use squircle_proto::{CaseMapping, Message};

use crate::caps::{self, Capabilities};
use crate::channels::{Change, Channel, Channels, Member};
use crate::config::Config;
use crate::isupport::Isupport;
use crate::sasl;

/// How many times to append an underscore once the configured nicknames
/// have all been refused.
const MAX_UNDERSCORES: usize = 3;

/// What the caller should do after handing a message to the session.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Actions {
    /// Messages to send to the server, in order.
    ///
    /// These can carry passwords (`PASS`, `AUTHENTICATE`), so they must not
    /// be written to logs as they are.
    pub send: Vec<Message>,
    /// Things that happened, for the user interface.
    pub events: Vec<Event>,
}

/// Something that happened in the session.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Event {
    /// The server accepted us. `nick` is the nickname it gave us, which can
    /// differ from the one asked for.
    Registered {
        /// Our nickname on this server.
        nick: String,
    },
    /// We are logged in to an account.
    LoggedIn {
        /// The account name as the server reports it.
        account: String,
    },
    /// Logging in did not work. The session has sent `QUIT` and will do
    /// nothing further.
    AuthenticationFailed(AuthFailure),
    /// The server refused a nickname during registration.
    NickRejected {
        /// The nickname that was refused.
        rejected: String,
        /// The nickname now being tried. `None` means there is nothing left
        /// to try: the session has sent `QUIT`.
        trying: Option<String>,
    },
    /// The server reported a fatal error and is closing the connection.
    ServerError(String),
    /// We joined a channel. It is now in [`Session::channels`].
    Joined {
        /// The channel's name.
        channel: String,
    },
    /// We are no longer in a channel: we left it or were removed from it.
    Left {
        /// The channel's name.
        channel: String,
    },
    /// The server has listed everyone in a channel: after we joined it,
    /// and whenever the list is asked for again (`NAMES`).
    MembersChanged {
        /// The channel's name.
        channel: String,
        /// Everyone in the channel now, those of the highest rank first
        /// and in alphabetical order of nickname within a rank.
        members: Vec<Member>,
    },
    /// Some of the people in a channel, or their ranks, changed. Reported
    /// only for a channel whose members were reported as a whole before,
    /// with [`Event::MembersChanged`], and describes the change to that
    /// list: take out `removed`, then put in `placed`, in the order given.
    MembersUpdated {
        /// The channel's name.
        channel: String,
        /// The nicknames of those to take out of the list, as the list
        /// had them. Someone whose rank or nickname changed is among
        /// them, and comes back in `placed`.
        removed: Vec<String>,
        /// Those to put into the list, by rising position.
        placed: Vec<Placed>,
    },
    /// A channel's topic was learned, set or cleared.
    TopicChanged {
        /// The channel's name.
        channel: String,
        /// The topic now, or `None` when there is none.
        topic: Option<String>,
    },
    /// Our own nickname changed after registration.
    NickChanged {
        /// Our new nickname.
        nick: String,
    },
    /// The server said how it compares nicknames and channel names. Until
    /// it does, the protocol's default holds.
    CaseMappingChanged {
        /// The rule from now on.
        mapping: CaseMapping,
    },
}

/// A member and where they stand in the list of their channel.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Placed {
    /// The position in the list as it is once every change is made,
    /// counted from 0.
    pub index: usize,
    /// The member.
    pub member: Member,
}

/// Why logging in failed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AuthFailure {
    /// The server does not offer SASL with a mechanism we support.
    NotOffered,
    /// The server offered SASL but would not enable it.
    Refused,
    /// The server rejected the credentials or aborted the exchange.
    Rejected,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Phase {
    /// `start` has not been called.
    Idle,
    /// Waiting for the server's capability list.
    Listing,
    /// Waiting for the answer to our capability request.
    Requesting,
    /// In the SASL exchange.
    Authenticating,
    /// Negotiation is over; waiting for the welcome.
    Finishing,
    /// Registered and in normal operation.
    Registered,
    /// Gave up and sent `QUIT`.
    Failed,
}

/// One connection's worth of IRC state.
///
/// Call [`Session::start`] once and send what it returns, then pass every
/// received message to [`Session::handle`] and carry out its [`Actions`].
/// A session is used for a single connection: make a new one to reconnect.
#[derive(Debug)]
pub struct Session {
    config: Config,
    phase: Phase,
    caps: Capabilities,
    isupport: Isupport,
    channels: Channels,
    nick: String,
    /// How many nicknames have been refused so far.
    nicks_refused: usize,
    /// The rule for comparing names that was last reported.
    reported_mapping: Option<CaseMapping>,
    account: Option<String>,
    sasl_response_sent: bool,
    sasl_succeeded: bool,
}

impl Session {
    /// Creates a session that has not yet said anything.
    pub fn new(config: Config) -> Self {
        Self {
            nick: config.nick.clone(),
            config,
            phase: Phase::Idle,
            caps: Capabilities::default(),
            isupport: Isupport::default(),
            channels: Channels::default(),
            nicks_refused: 0,
            reported_mapping: None,
            account: None,
            sasl_response_sent: false,
            sasl_succeeded: false,
        }
    }

    /// Returns the messages that open the session. Calling this again
    /// returns nothing.
    ///
    /// Capability negotiation is requested first. A server that supports it
    /// then holds registration open until we finish negotiating; a server
    /// that does not simply ignores the request and registers us.
    pub fn start(&mut self) -> Vec<Message> {
        if self.phase != Phase::Idle {
            return Vec::new();
        }
        self.phase = Phase::Listing;

        let mut send = vec![Message::new("CAP", ["LS", "302"])];
        if let Some(password) = &self.config.server_password {
            send.push(Message::new("PASS", [password.as_str()]));
        }
        send.push(Message::new("NICK", [self.nick.as_str()]));
        send.push(Message::new(
            "USER",
            [
                self.config.username.as_str(),
                "0",
                "*",
                self.config.realname.as_str(),
            ],
        ));
        send
    }

    /// Takes one message from the server and says what to do about it.
    ///
    /// Messages the session has no interest in produce empty actions; the
    /// caller still has the message and can show it.
    pub fn handle(&mut self, message: &Message) -> Actions {
        let mut actions = Actions::default();
        if self.phase == Phase::Idle {
            return actions;
        }

        match message.command.as_str() {
            // Keep-alive and fatal errors matter in every phase.
            "PING" => actions
                .send
                .push(Message::new("PONG", message.params.iter().cloned())),
            "ERROR" => {
                let text = message.params.first().cloned().unwrap_or_default();
                actions.events.push(Event::ServerError(text));
            }
            _ if self.phase == Phase::Failed => {}
            "CAP" => self.on_cap(message, &mut actions),
            "AUTHENTICATE" => self.on_authenticate(message, &mut actions),
            "001" => self.on_welcome(message, &mut actions),
            "005" => self.on_isupport(message, &mut actions),
            "900" => self.on_logged_in(message, &mut actions),
            "903" if self.phase == Phase::Authenticating => {
                self.sasl_succeeded = true;
                self.end_negotiation(&mut actions);
            }
            "902" | "904" | "905" | "906" if self.phase == Phase::Authenticating => {
                self.fail(AuthFailure::Rejected, &mut actions);
            }
            "432" | "433" | "436" | "437" if self.is_registering() => {
                self.on_nick_rejected(message, &mut actions);
            }
            _ => {}
        }
        if self.phase == Phase::Registered {
            self.track(message, &mut actions);
        }
        actions
    }

    /// Our nickname: the one being asked for before registration, and the
    /// one the server confirmed after it.
    pub fn nick(&self) -> &str {
        &self.nick
    }

    /// Whether the server has welcomed us.
    pub fn is_registered(&self) -> bool {
        self.phase == Phase::Registered
    }

    /// The account we are logged in to, if any.
    pub fn account(&self) -> Option<&str> {
        self.account.as_deref()
    }

    /// The capabilities currently switched on, in alphabetical order.
    pub fn enabled_capabilities(&self) -> impl Iterator<Item = &str> {
        self.caps.enabled()
    }

    /// What the server has announced about itself.
    pub fn isupport(&self) -> &Isupport {
        &self.isupport
    }

    /// The channels we are in, with their members and topics.
    pub fn channels(&self) -> &Channels {
        &self.channels
    }

    fn is_registering(&self) -> bool {
        matches!(
            self.phase,
            Phase::Listing | Phase::Requesting | Phase::Authenticating | Phase::Finishing
        )
    }

    fn on_cap(&mut self, message: &Message, actions: &mut Actions) {
        // CAP <nick or *> <subcommand> [*] :<list>
        let Some(subcommand) = message.params.get(1) else {
            return;
        };
        let list = message
            .params
            .last()
            .map(String::as_str)
            .unwrap_or_default();

        match subcommand.to_ascii_uppercase().as_str() {
            "LS" => {
                self.caps.offer(list);
                // All lines but the last carry a lone "*" before the list.
                let more_follows = message.params.len() >= 4 && message.params[2] == "*";
                if self.phase == Phase::Listing && !more_follows {
                    self.request_capabilities(actions);
                }
            }
            "ACK" => {
                self.caps.acknowledge(list);
                if self.phase == Phase::Requesting {
                    self.after_request_accepted(actions);
                }
            }
            "NAK" if self.phase == Phase::Requesting => {
                if self.config.sasl.is_some() {
                    self.fail(AuthFailure::Refused, actions);
                } else {
                    self.end_negotiation(actions);
                }
            }
            "NEW" => self.caps.offer(list),
            "DEL" => self.caps.withdraw(list),
            _ => {}
        }
    }

    fn request_capabilities(&mut self, actions: &mut Actions) {
        if self.config.sasl.is_some() && !self.caps.offers_sasl_plain() {
            self.fail(AuthFailure::NotOffered, actions);
            return;
        }

        let mut wanted: Vec<&str> = caps::WANTED
            .iter()
            .copied()
            .filter(|name| self.caps.is_offered(name))
            .collect();
        if self.config.sasl.is_some() {
            wanted.push(caps::SASL);
        }

        if wanted.is_empty() {
            self.end_negotiation(actions);
        } else {
            actions
                .send
                .push(Message::new("CAP", ["REQ", wanted.join(" ").as_str()]));
            self.phase = Phase::Requesting;
        }
    }

    fn after_request_accepted(&mut self, actions: &mut Actions) {
        if self.config.sasl.is_none() {
            self.end_negotiation(actions);
        } else if self.caps.is_enabled(caps::SASL) {
            actions.send.push(Message::new("AUTHENTICATE", ["PLAIN"]));
            self.phase = Phase::Authenticating;
        } else {
            self.fail(AuthFailure::Refused, actions);
        }
    }

    fn on_authenticate(&mut self, message: &Message, actions: &mut Actions) {
        // "AUTHENTICATE +" is the server's go-ahead to send our response.
        let go_ahead = message.params.first().is_some_and(|param| param == "+");
        if self.phase != Phase::Authenticating || !go_ahead || self.sasl_response_sent {
            return;
        }
        if let Some(credentials) = &self.config.sasl {
            self.sasl_response_sent = true;
            let Some(pieces) = sasl::plain_response(credentials) else {
                self.fail(AuthFailure::Rejected, actions);
                return;
            };
            for piece in pieces {
                actions.send.push(Message::new("AUTHENTICATE", [piece]));
            }
        }
    }

    fn on_logged_in(&mut self, message: &Message, actions: &mut Actions) {
        // 900 <nick> <nick!user@host> <account> :You are now logged in as ...
        if let Some(account) = message.params.get(2) {
            self.account = Some(account.clone());
            actions.events.push(Event::LoggedIn {
                account: account.clone(),
            });
        }
    }

    fn on_welcome(&mut self, message: &Message, actions: &mut Actions) {
        if !self.is_registering() {
            return;
        }
        // A server without capability support registers us straight away.
        // If logging in was required, that is not good enough.
        if self.config.sasl.is_some() && !self.sasl_succeeded {
            self.fail(AuthFailure::NotOffered, actions);
            return;
        }
        if let Some(nick) = message.params.first() {
            self.nick = nick.clone();
        }
        self.phase = Phase::Registered;
        actions.events.push(Event::Registered {
            nick: self.nick.clone(),
        });
    }

    fn on_isupport(&mut self, message: &Message, actions: &mut Actions) {
        // 005 <nick> <token>... :are supported by this server
        let end = message.params.len().saturating_sub(1);
        if let Some(tokens) = message.params.get(1..end) {
            self.isupport.apply(tokens.iter().map(String::as_str));
        }
        let mapping = self.isupport.casemapping();
        self.channels.set_casemapping(mapping);

        // Not reported while the server has not named a rule: it may take
        // several lines, and the rule may be on a later one.
        let named = self.isupport.get("CASEMAPPING").is_some() || self.reported_mapping.is_some();
        if named && self.reported_mapping != Some(mapping) {
            self.reported_mapping = Some(mapping);
            actions.events.push(Event::CaseMappingChanged { mapping });
        }
    }

    /// Keeps our nickname and the channels we are in up to date.
    fn track(&mut self, message: &Message, actions: &mut Actions) {
        let changes = self.channels.handle(message, &self.nick, &self.isupport);

        if message.command == "NICK" {
            // :old!user@host NICK <new>
            let old = message.source.as_ref().map(|source| source.name.as_str());
            if let (Some(old), Some(new)) = (old, message.params.first())
                && self.isupport.casemapping().eq(old, &self.nick)
            {
                self.nick.clone_from(new);
                actions
                    .events
                    .push(Event::NickChanged { nick: new.clone() });
            }
        }

        actions
            .events
            .extend(changes.into_iter().map(|change| match change {
                Change::Joined(channel) => Event::Joined { channel },
                Change::Left(channel) => Event::Left { channel },
                Change::Listed(channel) => {
                    let rank_symbols = self.isupport.prefix().1;
                    let members = self
                        .channels
                        .get(&channel)
                        .map(|known| known.members_by_rank(rank_symbols))
                        .unwrap_or_default()
                        .into_iter()
                        .cloned()
                        .collect();
                    Event::MembersChanged { channel, members }
                }
                Change::Members { channel, delta } => {
                    let rank_symbols = self.isupport.prefix().1;
                    let placed = self
                        .channels
                        .get(&channel)
                        .map(|known| known.placed_positions(&delta.placed, rank_symbols))
                        .unwrap_or_default()
                        .into_iter()
                        .map(|(index, member)| Placed { index, member })
                        .collect();
                    Event::MembersUpdated {
                        channel,
                        removed: delta.removed,
                        placed,
                    }
                }
                Change::Topic(channel) => {
                    let topic = self
                        .channels
                        .get(&channel)
                        .and_then(Channel::topic)
                        .map(str::to_owned);
                    Event::TopicChanged { channel, topic }
                }
            }));
    }

    fn on_nick_rejected(&mut self, message: &Message, actions: &mut Actions) {
        let rejected = message
            .params
            .get(1)
            .cloned()
            .unwrap_or_else(|| self.nick.clone());
        self.nicks_refused += 1;

        let trying = self.nick_candidate(self.nicks_refused);
        match &trying {
            Some(nick) => {
                self.nick = nick.clone();
                actions.send.push(Message::new("NICK", [nick.as_str()]));
            }
            None => {
                actions.send.push(Message::new("QUIT", [""; 0]));
                self.phase = Phase::Failed;
            }
        }
        actions
            .events
            .push(Event::NickRejected { rejected, trying });
    }

    /// The nickname to use for attempt number `index`, counting from zero:
    /// the configured ones first, then the last of those with underscores.
    fn nick_candidate(&self, index: usize) -> Option<String> {
        let configured = 1 + self.config.alt_nicks.len();
        if index == 0 {
            return Some(self.config.nick.clone());
        }
        if index < configured {
            return Some(self.config.alt_nicks[index - 1].clone());
        }
        let underscores = index - configured + 1;
        if underscores > MAX_UNDERSCORES {
            return None;
        }
        let base = self.config.alt_nicks.last().unwrap_or(&self.config.nick);
        Some(format!("{base}{}", "_".repeat(underscores)))
    }

    fn end_negotiation(&mut self, actions: &mut Actions) {
        actions.send.push(Message::new("CAP", ["END"]));
        self.phase = Phase::Finishing;
    }

    fn fail(&mut self, reason: AuthFailure, actions: &mut Actions) {
        actions.send.push(Message::new("QUIT", [""; 0]));
        actions.events.push(Event::AuthenticationFailed(reason));
        self.phase = Phase::Failed;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::SaslPlain;

    fn lines(messages: &[Message]) -> Vec<String> {
        messages
            .iter()
            .map(|message| message.encode().unwrap())
            .collect()
    }

    /// Feeds one server line to the session and returns what it wants sent,
    /// as text, along with the events.
    fn feed(session: &mut Session, line: &str) -> (Vec<String>, Vec<Event>) {
        let actions = session.handle(&Message::parse(line).unwrap());
        (lines(&actions.send), actions.events)
    }

    fn nothing() -> (Vec<String>, Vec<Event>) {
        (Vec::new(), Vec::new())
    }

    fn sends(expected: &[&str]) -> (Vec<String>, Vec<Event>) {
        (
            expected.iter().map(|line| (*line).to_owned()).collect(),
            Vec::new(),
        )
    }

    fn with_sasl() -> Config {
        let mut config = Config::new("alice");
        config.sasl = Some(SaslPlain {
            account: "jilles".into(),
            password: "sesame".into(),
        });
        config
    }

    /// A session that the server has welcomed as `alice`.
    fn registered() -> Session {
        let mut session = Session::new(Config::new("alice"));
        session.start();
        feed(&mut session, ":srv 001 alice :Welcome");
        session
    }

    fn events(session: &mut Session, line: &str) -> Vec<Event> {
        let (sent, events) = feed(session, line);
        assert_eq!(sent, Vec::<String>::new(), "{line}");
        events
    }

    /// `members` are written as rank symbols and nickname: `"@bob"`.
    fn members_changed(channel: &str, members: &[&str]) -> Event {
        let members = members
            .iter()
            .map(|member| {
                let nick = member.trim_start_matches(['~', '&', '@', '%', '+']);
                Member::new(nick, &member[..member.len() - nick.len()])
            })
            .collect();
        Event::MembersChanged {
            channel: channel.into(),
            members,
        }
    }

    /// A change to the listed members: `placed` are written as position,
    /// rank symbols and nickname.
    fn members_updated(channel: &str, removed: &[&str], placed: &[(usize, &str)]) -> Event {
        let placed = placed
            .iter()
            .map(|&(index, member)| {
                let nick = member.trim_start_matches(['~', '&', '@', '%', '+']);
                Placed {
                    index,
                    member: Member::new(nick, &member[..member.len() - nick.len()]),
                }
            })
            .collect();
        Event::MembersUpdated {
            channel: channel.into(),
            removed: removed.iter().map(|&nick| nick.to_owned()).collect(),
            placed,
        }
    }

    #[test]
    fn tracks_the_channels_we_are_in() {
        let mut session = registered();
        assert!(session.channels().is_empty());

        assert_eq!(
            events(&mut session, ":alice!a@host JOIN #rust"),
            [Event::Joined {
                channel: "#rust".into()
            }]
        );
        assert_eq!(
            events(&mut session, ":srv 332 alice #rust :Fearless concurrency"),
            [Event::TopicChanged {
                channel: "#rust".into(),
                topic: Some("Fearless concurrency".into()),
            }]
        );
        assert_eq!(
            events(&mut session, ":srv 353 alice = #rust :alice @bob"),
            []
        );
        assert_eq!(
            events(&mut session, ":srv 366 alice #rust :End of /NAMES list."),
            [members_changed("#rust", &["@bob", "alice"])]
        );

        let channel = session.channels().get("#RUST").unwrap();
        assert_eq!(channel.topic(), Some("Fearless concurrency"));
        assert_eq!(channel.member("Bob").unwrap().prefixes(), "@");
        assert_eq!(channel.member_count(), 2);

        assert_eq!(
            events(&mut session, ":bob!b@host KICK #rust alice :out"),
            [Event::Left {
                channel: "#rust".into()
            }]
        );
        assert!(session.channels().is_empty());
    }

    #[test]
    fn a_cleared_topic_is_reported_as_none() {
        let mut session = registered();
        feed(&mut session, ":alice!a@host JOIN #rust");
        feed(&mut session, ":srv 332 alice #rust :Fearless concurrency");
        assert_eq!(
            events(&mut session, ":bob!b@host TOPIC #rust :"),
            [Event::TopicChanged {
                channel: "#rust".into(),
                topic: None,
            }]
        );
    }

    #[test]
    fn follows_our_own_change_of_nickname() {
        let mut session = registered();
        feed(&mut session, ":alice!a@host JOIN #rust");
        feed(&mut session, ":srv 353 alice = #rust :alice");
        feed(&mut session, ":srv 366 alice #rust :End of /NAMES list.");

        assert_eq!(
            events(&mut session, ":Alice!a@host NICK :alicia"),
            [
                Event::NickChanged {
                    nick: "alicia".into()
                },
                members_updated("#rust", &["alice"], &[(0, "alicia")]),
            ]
        );
        assert_eq!(session.nick(), "alicia");

        // What happens to the new nickname now happens to us.
        assert_eq!(
            events(&mut session, ":alicia!a@host PART #rust"),
            [Event::Left {
                channel: "#rust".into()
            }]
        );
    }

    #[test]
    fn someone_elses_change_of_nickname_is_not_ours() {
        let mut session = registered();
        feed(&mut session, ":alice!a@host JOIN #rust");
        feed(&mut session, ":srv 353 alice = #rust :alice bob");
        feed(&mut session, ":srv 366 alice #rust :End of /NAMES list.");

        assert_eq!(
            events(&mut session, ":bob!b@host NICK robert"),
            [members_updated("#rust", &["bob"], &[(1, "robert")])]
        );
        assert_eq!(session.nick(), "alice");
        assert_eq!(events(&mut session, ":zed!z@host NICK zoe"), []);
    }

    #[test]
    fn reports_the_members_in_the_order_of_the_servers_ranks() {
        let mut session = registered();
        feed(
            &mut session,
            ":srv 005 alice PREFIX=(qaohv)~&@%+ :are supported",
        );
        feed(&mut session, ":alice!a@host JOIN #rust");
        feed(
            &mut session,
            ":srv 353 alice = #rust :alice +zed @bob ~carol",
        );
        assert_eq!(
            events(&mut session, ":srv 366 alice #rust :End of /NAMES list."),
            [members_changed(
                "#rust",
                &["~carol", "@bob", "+zed", "alice"]
            )]
        );

        // A new rank moves its holder up the list.
        assert_eq!(
            events(&mut session, ":carol!c@host MODE #rust +o alice"),
            [members_updated("#rust", &["alice"], &[(1, "@alice")])]
        );
        assert_eq!(
            events(&mut session, ":bob!b@host QUIT :bye"),
            [members_updated("#rust", &["bob"], &[])]
        );
        // Several at once come by rising position.
        assert_eq!(
            events(&mut session, ":carol!c@host MODE #rust +o-o zed alice"),
            [members_updated(
                "#rust",
                &["zed", "alice"],
                &[(1, "@+zed"), (2, "alice")]
            )]
        );
    }

    #[test]
    fn a_bouncer_that_puts_us_into_a_channel_tells_us_who_the_operators_are() {
        // What ZNC sends on attaching: the server's parameters, then for
        // each channel a JOIN of our own, the topic and the names.
        let mut session = registered();
        feed(
            &mut session,
            ":irc.znc.in 005 alice CHANTYPES=#&!+ PREFIX=(ov)@+ CASEMAPPING=rfc1459 :are supported",
        );
        feed(&mut session, ":alice!~a@host.example.jp JOIN :#name:*.jp");
        feed(
            &mut session,
            ":irc.example.jp 353 alice @ #name:*.jp :alice @bob +carol dave ",
        );
        assert_eq!(
            events(
                &mut session,
                ":irc.example.jp 366 alice #name:*.jp :End of NAMES list."
            ),
            [members_changed(
                "#name:*.jp",
                &["@bob", "+carol", "alice", "dave"]
            )]
        );

        // Being made an operator ourselves shows as well.
        assert_eq!(
            events(&mut session, ":bob!~b@host MODE #name:*.jp +o alice"),
            [members_updated("#name:*.jp", &["alice"], &[(0, "@alice")])]
        );
    }

    #[test]
    fn compares_channel_names_the_way_the_server_does() {
        let mut session = registered();
        feed(&mut session, ":alice!a@host JOIN #a[1]");
        assert!(session.channels().get("#A{1}").is_some());

        // The rule can arrive after we have joined; it still applies.
        feed(
            &mut session,
            ":srv 005 alice CASEMAPPING=ascii PREFIX=(qov)~@+ :are supported",
        );
        assert!(session.channels().get("#A{1}").is_none());
        assert!(session.channels().get("#A[1]").is_some());

        // The server's own list of ranks is used from then on.
        feed(&mut session, ":srv 353 alice = #a[1] :~alice +bob");
        feed(&mut session, ":srv 366 alice #a[1] :End");
        let channel = session.channels().get("#a[1]").unwrap();
        assert_eq!(channel.member("alice").unwrap().prefixes(), "~");
    }

    #[test]
    fn does_not_track_channels_before_registration() {
        let mut session = Session::new(Config::new("alice"));
        session.start();
        assert_eq!(feed(&mut session, ":alice!a@host JOIN #rust"), nothing());
        assert_eq!(feed(&mut session, ":alice!a@host NICK alicia"), nothing());
        assert!(session.channels().is_empty());
        assert_eq!(session.nick(), "alice");
    }

    #[test]
    fn opens_with_cap_then_identity() {
        let mut config = Config::new("alice");
        config.username = "al".into();
        config.realname = "Alice Liddell".into();
        config.server_password = Some("secret".into());
        let mut session = Session::new(config);

        assert_eq!(
            lines(&session.start()),
            [
                "CAP LS 302",
                "PASS secret",
                "NICK alice",
                "USER al 0 * :Alice Liddell"
            ]
        );
        assert!(session.start().is_empty());
    }

    #[test]
    fn ignores_messages_before_start() {
        let mut session = Session::new(Config::new("alice"));
        assert_eq!(feed(&mut session, "PING :x"), nothing());
    }

    #[test]
    fn registers_on_a_server_without_capabilities() {
        let mut session = Session::new(Config::new("alice"));
        session.start();

        assert_eq!(
            feed(&mut session, ":srv 421 * CAP :Unknown command"),
            nothing()
        );
        assert!(!session.is_registered());
        assert_eq!(
            feed(&mut session, ":srv 001 alice :Welcome"),
            (
                vec![],
                vec![Event::Registered {
                    nick: "alice".into()
                }]
            )
        );
        assert!(session.is_registered());
    }

    #[test]
    fn requests_only_wanted_capabilities_that_are_offered() {
        let mut session = Session::new(Config::new("alice"));
        session.start();

        // A list in two lines: the first is marked with "*".
        assert_eq!(
            feed(
                &mut session,
                ":srv CAP * LS * :batch multi-prefix sasl=PLAIN"
            ),
            nothing()
        );
        assert_eq!(
            feed(&mut session, ":srv CAP * LS :server-time echo-message"),
            sends(&["CAP REQ :multi-prefix server-time"])
        );
        assert_eq!(
            feed(&mut session, ":srv CAP * ACK :multi-prefix server-time"),
            sends(&["CAP END"])
        );
        assert_eq!(
            session.enabled_capabilities().collect::<Vec<_>>(),
            ["multi-prefix", "server-time"]
        );

        let (_, events) = feed(&mut session, ":srv 001 alice :Welcome");
        assert_eq!(
            events,
            [Event::Registered {
                nick: "alice".into()
            }]
        );
    }

    #[test]
    fn ends_negotiation_when_nothing_wanted_is_offered() {
        let mut session = Session::new(Config::new("alice"));
        session.start();
        assert_eq!(
            feed(&mut session, ":srv CAP * LS :batch echo-message"),
            sends(&["CAP END"])
        );
    }

    #[test]
    fn carries_on_when_the_request_is_refused() {
        let mut session = Session::new(Config::new("alice"));
        session.start();
        feed(&mut session, ":srv CAP * LS :server-time");
        assert_eq!(
            feed(&mut session, ":srv CAP * NAK :server-time"),
            sends(&["CAP END"])
        );
        assert_eq!(session.enabled_capabilities().count(), 0);
    }

    #[test]
    fn logs_in_with_sasl_plain() {
        let mut session = Session::new(with_sasl());
        session.start();

        assert_eq!(
            feed(
                &mut session,
                ":srv CAP * LS :sasl=EXTERNAL,PLAIN server-time"
            ),
            sends(&["CAP REQ :server-time sasl"])
        );
        assert_eq!(
            feed(&mut session, ":srv CAP * ACK :server-time sasl"),
            sends(&["AUTHENTICATE PLAIN"])
        );
        assert_eq!(
            feed(&mut session, "AUTHENTICATE +"),
            sends(&["AUTHENTICATE AGppbGxlcwBzZXNhbWU="])
        );
        // A repeated go-ahead must not resend the password.
        assert_eq!(feed(&mut session, "AUTHENTICATE +"), nothing());

        assert_eq!(
            feed(
                &mut session,
                ":srv 900 alice alice!a@host jilles :You are now logged in as jilles"
            ),
            (
                vec![],
                vec![Event::LoggedIn {
                    account: "jilles".into()
                }]
            )
        );
        assert_eq!(session.account(), Some("jilles"));
        assert_eq!(
            feed(
                &mut session,
                ":srv 903 alice :SASL authentication successful"
            ),
            sends(&["CAP END"])
        );

        let (_, events) = feed(&mut session, ":srv 001 alice :Welcome");
        assert_eq!(
            events,
            [Event::Registered {
                nick: "alice".into()
            }]
        );
    }

    #[test]
    fn quits_when_sasl_is_required_but_not_offered() {
        let mut session = Session::new(with_sasl());
        session.start();

        assert_eq!(
            feed(&mut session, ":srv CAP * LS :server-time sasl=EXTERNAL"),
            (
                vec!["QUIT".to_owned()],
                vec![Event::AuthenticationFailed(AuthFailure::NotOffered)]
            )
        );
        // After giving up, nothing but keep-alive gets an answer.
        assert_eq!(feed(&mut session, ":srv 001 alice :Welcome"), nothing());
        assert_eq!(feed(&mut session, "PING :x"), sends(&["PONG x"]));
        assert!(!session.is_registered());
    }

    #[test]
    fn quits_when_sasl_is_required_and_the_server_has_no_capabilities() {
        let mut session = Session::new(with_sasl());
        session.start();

        assert_eq!(
            feed(&mut session, ":srv 001 alice :Welcome"),
            (
                vec!["QUIT".to_owned()],
                vec![Event::AuthenticationFailed(AuthFailure::NotOffered)]
            )
        );
        assert!(!session.is_registered());
    }

    #[test]
    fn quits_when_the_server_will_not_enable_sasl() {
        let mut session = Session::new(with_sasl());
        session.start();
        feed(&mut session, ":srv CAP * LS :sasl");
        assert_eq!(
            feed(&mut session, ":srv CAP * NAK :sasl"),
            (
                vec!["QUIT".to_owned()],
                vec![Event::AuthenticationFailed(AuthFailure::Refused)]
            )
        );
    }

    #[test]
    fn quits_when_credentials_are_rejected() {
        let mut session = Session::new(with_sasl());
        session.start();
        feed(&mut session, ":srv CAP * LS :sasl=PLAIN");
        feed(&mut session, ":srv CAP * ACK :sasl");
        feed(&mut session, "AUTHENTICATE +");

        assert_eq!(
            feed(&mut session, ":srv 904 alice :SASL authentication failed"),
            (
                vec!["QUIT".to_owned()],
                vec![Event::AuthenticationFailed(AuthFailure::Rejected)]
            )
        );
    }

    #[test]
    fn tries_other_nicknames_when_refused() {
        let mut config = Config::new("alice");
        config.alt_nicks = vec!["alice2".into()];
        let mut session = Session::new(config);
        session.start();

        let reject = |session: &mut Session, nick: &str| {
            feed(
                session,
                &format!(":srv 433 * {nick} :Nickname is already in use"),
            )
        };
        let rejected = |rejected: &str, trying: Option<&str>| Event::NickRejected {
            rejected: rejected.to_owned(),
            trying: trying.map(str::to_owned),
        };

        assert_eq!(
            reject(&mut session, "alice"),
            (
                vec!["NICK alice2".to_owned()],
                vec![rejected("alice", Some("alice2"))]
            )
        );
        assert_eq!(session.nick(), "alice2");
        assert_eq!(
            reject(&mut session, "alice2"),
            (
                vec!["NICK alice2_".to_owned()],
                vec![rejected("alice2", Some("alice2_"))]
            )
        );
        reject(&mut session, "alice2_");
        reject(&mut session, "alice2__");
        assert_eq!(session.nick(), "alice2___");

        // Nothing left to try.
        assert_eq!(
            reject(&mut session, "alice2___"),
            (vec!["QUIT".to_owned()], vec![rejected("alice2___", None)])
        );
    }

    #[test]
    fn takes_the_nickname_the_server_assigns() {
        let mut session = Session::new(Config::new("alice"));
        session.start();
        feed(&mut session, ":srv 433 * alice :Nickname is already in use");
        let (_, events) = feed(&mut session, ":srv 001 alice_ :Welcome");
        assert_eq!(
            events,
            [Event::Registered {
                nick: "alice_".into()
            }]
        );
        assert_eq!(session.nick(), "alice_");

        // After registration a refused nickname is the caller's business.
        assert_eq!(
            feed(
                &mut session,
                ":srv 433 alice_ bob :Nickname is already in use"
            ),
            nothing()
        );
    }

    #[test]
    fn answers_pings_and_reports_errors() {
        let mut session = Session::new(Config::new("alice"));
        session.start();
        assert_eq!(
            feed(&mut session, "PING :irc.example.net"),
            sends(&["PONG irc.example.net"])
        );
        assert_eq!(
            feed(&mut session, "PING :two words"),
            sends(&["PONG :two words"])
        );
        assert_eq!(
            feed(&mut session, "ERROR :Closing Link: (Ping timeout)"),
            (
                vec![],
                vec![Event::ServerError("Closing Link: (Ping timeout)".into())]
            )
        );
    }

    #[test]
    fn records_server_parameters() {
        let mut session = Session::new(Config::new("alice"));
        session.start();
        feed(&mut session, ":srv 001 alice :Welcome");
        feed(
            &mut session,
            ":srv 005 alice CASEMAPPING=ascii NETWORK=ExampleNet CHANTYPES=# :are supported by this server",
        );
        assert_eq!(
            session.isupport().casemapping(),
            squircle_proto::CaseMapping::Ascii
        );
        assert_eq!(session.isupport().network(), Some("ExampleNet"));
        assert_eq!(session.isupport().get("ARE"), None);
    }

    #[test]
    fn follows_capability_changes_after_registration() {
        let mut session = Session::new(Config::new("alice"));
        session.start();
        feed(&mut session, ":srv CAP * LS :server-time");
        feed(&mut session, ":srv CAP * ACK :server-time");
        feed(&mut session, ":srv 001 alice :Welcome");

        assert_eq!(
            feed(&mut session, ":srv CAP alice DEL :server-time"),
            nothing()
        );
        assert_eq!(session.enabled_capabilities().count(), 0);
        assert_eq!(
            feed(&mut session, ":srv CAP alice NEW :server-time"),
            nothing()
        );
        assert_eq!(session.enabled_capabilities().count(), 0);
    }

    #[test]
    fn the_changes_applied_in_turn_give_the_list_as_it_is() {
        let mut session = registered();
        feed(
            &mut session,
            ":srv 005 alice PREFIX=(qaohv)~&@%+ :are supported",
        );
        feed(&mut session, ":alice!a@host JOIN #rust");
        feed(
            &mut session,
            ":srv 353 alice = #rust :alice +zed @bob ~carol dave",
        );

        // A list kept the way a user interface keeps it.
        let mut kept: Vec<Member> = Vec::new();
        let lines = [
            ":srv 366 alice #rust :End of /NAMES list.",
            ":erin!e@host JOIN #rust",
            ":carol!c@host MODE #rust +ov-v erin erin zed",
            ":bob!b@host NICK Robert",
            ":dave!d@host NICK aaron",
            ":carol!c@host MODE #rust +h-o+v aaron erin alice",
            ":zed!z@host PART #rust :bye",
            ":frank!f@host JOIN #rust",
            ":gina!g@host JOIN #rust",
            ":carol!c@host KICK #rust frank :out",
            ":carol!c@host MODE #rust +oo-q gina aaron carol",
            // Somebody takes the name of somebody who is there.
            ":gina!g@host NICK Erin",
            ":Robert!b@host QUIT :gone",
            ":alice!a@host NICK alicia",
            ":carol!c@host MODE #rust +b-o *!*@bad alicia",
        ];
        for line in lines {
            for event in feed(&mut session, line).1 {
                match event {
                    Event::MembersChanged { members, .. } => kept = members,
                    Event::MembersUpdated {
                        removed, placed, ..
                    } => {
                        kept.retain(|member| !removed.iter().any(|nick| nick == member.nick()));
                        let mut last = None;
                        for placed in placed {
                            assert!(last < Some(placed.index), "{line}: not by rising position");
                            last = Some(placed.index);
                            assert!(placed.index <= kept.len(), "{line}: no such position");
                            kept.insert(placed.index, placed.member);
                        }
                    }
                    _ => {}
                }
            }
            let prefix = session.isupport().prefix().1.to_owned();
            let now: Vec<Member> = session
                .channels()
                .get("#rust")
                .unwrap()
                .members_by_rank(&prefix)
                .into_iter()
                .cloned()
                .collect();
            assert_eq!(kept, now, "after {line}");
        }
        assert_eq!(kept.len(), 4);
    }

    #[test]
    fn says_how_the_server_compares_names() {
        let changed = |mapping| vec![Event::CaseMappingChanged { mapping }];
        let mut session = registered();
        // A server may take several lines to say what it supports.
        let line = ":srv 005 alice CHANTYPES=# :are supported";
        assert_eq!(feed(&mut session, line).1, []);
        let line = ":srv 005 alice CASEMAPPING=ascii :are supported";
        assert_eq!(feed(&mut session, line).1, changed(CaseMapping::Ascii));
        // Said once.
        assert_eq!(feed(&mut session, line).1, []);
        // Taken back: the protocol's own rule holds again.
        let line = ":srv 005 alice -CASEMAPPING :are supported";
        assert_eq!(feed(&mut session, line).1, changed(CaseMapping::Rfc1459));
    }

    #[test]
    fn says_the_usual_mapping_too() {
        // The user interface may still hold the rule of another server.
        let mut session = registered();
        let line = ":srv 005 alice CASEMAPPING=rfc1459 :are supported";
        assert_eq!(
            feed(&mut session, line).1,
            vec![Event::CaseMappingChanged {
                mapping: CaseMapping::Rfc1459
            }]
        );
    }

    #[test]
    fn refuses_sasl_credentials_containing_nul() {
        for credentials in [
            SaslPlain {
                account: "alice\0bob".into(),
                password: "secret".into(),
            },
            SaslPlain {
                account: "alice".into(),
                password: "sec\0ret".into(),
            },
        ] {
            let mut config = Config::new("alice");
            config.sasl = Some(credentials);
            let mut session = Session::new(config);
            session.start();
            feed(&mut session, ":srv CAP * LS :sasl=PLAIN");
            feed(&mut session, ":srv CAP * ACK :sasl");
            let (sent, events) = feed(&mut session, "AUTHENTICATE +");
            assert_eq!(sent, ["QUIT"]);
            assert_eq!(events, [Event::AuthenticationFailed(AuthFailure::Rejected)]);
        }
    }
}
