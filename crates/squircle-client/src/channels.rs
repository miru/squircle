//! The channels we are in, and who is in them with us.

use std::collections::{BTreeMap, HashSet};

use squircle_proto::{CaseMapping, Message};

use crate::isupport::Isupport;

/// The most channels we are taken to be in. A server decides when we join
/// a channel, and could otherwise make this state grow without end. Joins
/// beyond it are not recorded.
pub(crate) const MAX_CHANNELS: usize = 1_000;

/// The most members recorded for one channel, for the same reason. Those
/// who come after are not recorded.
pub(crate) const MAX_MEMBERS: usize = 25_000;

/// The most members recorded for all channels together, the lists being
/// received included. Each of us in a channel is recorded regardless.
pub(crate) const MAX_MEMBERS_IN_ALL: usize = 250_000;

/// Someone in a channel.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Member {
    nick: String,
    prefixes: String,
}

impl Member {
    /// Someone with this nickname who holds these rank symbols, highest
    /// first.
    pub fn new(nick: &str, prefixes: &str) -> Self {
        Self {
            nick: nick.to_owned(),
            prefixes: prefixes.to_owned(),
        }
    }

    /// The nickname, as the server last wrote it.
    pub fn nick(&self) -> &str {
        &self.nick
    }

    /// The rank symbols this member holds in the channel, highest first:
    /// `"@"` for an operator, `"@+"` for an operator who also has voice,
    /// and an empty string for nobody in particular.
    ///
    /// Servers list every rank only when the `multi-prefix` capability is
    /// on; without it, the list of names gives just the highest.
    pub fn prefixes(&self) -> &str {
        &self.prefixes
    }
}

/// A channel we are in.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Channel {
    name: String,
    mapping: CaseMapping,
    topic: Option<String>,
    members: BTreeMap<String, Member>,
    /// The list of names being received, until the server says it is
    /// complete.
    incoming: Option<BTreeMap<String, Member>>,
    /// Whether the server has listed everyone at least once. Until then
    /// the members are not complete, and their changes are not reported.
    listed: bool,
}

impl Channel {
    /// The channel's name, as the server wrote it when we joined.
    pub fn name(&self) -> &str {
        &self.name
    }

    /// The topic, or `None` when there is none or it is not yet known.
    pub fn topic(&self) -> Option<&str> {
        self.topic.as_deref()
    }

    /// Everyone in the channel, in alphabetical order of nickname.
    pub fn members(&self) -> impl Iterator<Item = &Member> {
        self.members.values()
    }

    /// Everyone in the channel the way a list of users shows them: those
    /// of the highest rank first, and in alphabetical order of nickname
    /// within a rank. `rank_symbols` lists every rank symbol, highest
    /// first, as [`Isupport::prefix`] gives them; a symbol that is not
    /// among them counts as no rank.
    pub fn members_by_rank(&self, rank_symbols: &str) -> Vec<&Member> {
        let ranks: Vec<char> = rank_symbols.chars().collect();
        if ranks.len() <= 64 {
            let unranked = ranks.len();
            let mut buckets: Vec<Vec<&Member>> = vec![Vec::new(); unranked + 1];
            for member in self.members.values() {
                let bucket = rank_of(&member.prefixes, &ranks).min(unranked);
                buckets[bucket].push(member);
            }
            let mut members = Vec::with_capacity(self.members.len());
            for bucket in buckets {
                members.extend(bucket);
            }
            return members;
        }
        let mut members: Vec<&Member> = self.members.values().collect();
        // Stable: the alphabetical order is kept within a rank.
        members.sort_by_key(|member| rank_of(&member.prefixes, &ranks));
        members
    }

    /// Computes the `(index, member)` pairs in rank-sorted order for `nicks`,
    /// sorted by rising index.
    pub(crate) fn placed_positions(
        &self,
        nicks: &[String],
        rank_symbols: &str,
    ) -> Vec<(usize, Member)> {
        if nicks.is_empty() {
            return Vec::new();
        }
        let ranks: Vec<char> = rank_symbols.chars().collect();
        if nicks.len() == 1 {
            let target_key = self.mapping.fold(&nicks[0]);
            let Some(target) = self.members.get(&target_key) else {
                return Vec::new();
            };
            let target_rank = rank_of(&target.prefixes, &ranks);
            let mut index = 0usize;
            for (key, member) in &self.members {
                let m_rank = rank_of(&member.prefixes, &ranks);
                if m_rank < target_rank
                    || (m_rank == target_rank && key.as_str() < target_key.as_str())
                {
                    index += 1;
                }
            }
            return vec![(index, target.clone())];
        }
        let moved: HashSet<&str> = nicks.iter().map(String::as_str).collect();
        self.members_by_rank(rank_symbols)
            .into_iter()
            .enumerate()
            .filter(|(_, member)| moved.contains(member.nick()))
            .map(|(index, member)| (index, member.clone()))
            .collect()
    }

    /// How many people are in the channel.
    pub fn member_count(&self) -> usize {
        self.members.len()
    }

    /// The member with this nickname, compared the way the server
    /// compares nicknames.
    pub fn member(&self, nick: &str) -> Option<&Member> {
        self.members.get(&self.mapping.fold(nick))
    }

    fn new(name: &str, mapping: CaseMapping) -> Self {
        Self {
            name: name.to_owned(),
            mapping,
            topic: None,
            members: BTreeMap::new(),
            incoming: None,
            listed: false,
        }
    }

    /// Adds a change of the members to `changes`, once the channel has
    /// been listed. Before that the members are known only in part.
    fn report(&self, delta: Delta, changes: &mut Vec<Change>) {
        if self.listed {
            changes.push(Change::Members {
                channel: self.name.clone(),
                delta,
            });
        }
    }

    /// The current members, and the list being received if there is one.
    /// A change is applied to both so that it survives the list's arrival.
    fn lists(&mut self) -> impl Iterator<Item = &mut BTreeMap<String, Member>> {
        std::iter::once(&mut self.members).chain(self.incoming.as_mut())
    }

    /// Adds someone without a rank, while there is room: in the channel,
    /// and for `room` more in all. Returns whether the members changed.
    fn add(&mut self, nick: &str, mut room: usize) -> bool {
        let key = self.mapping.fold(nick);
        let mut changed = false;
        for (index, list) in self.lists().enumerate() {
            if room > 0 && !list.contains_key(&key) && list.len() < MAX_MEMBERS {
                room -= 1;
                let member = Member {
                    nick: nick.to_owned(),
                    prefixes: String::new(),
                };
                list.insert(key.clone(), member);
                changed |= index == 0;
            }
        }
        changed
    }

    /// Removes someone. Returns the nickname they were known under, when
    /// the members changed.
    fn remove(&mut self, nick: &str) -> Option<String> {
        let key = self.mapping.fold(nick);
        let mut gone = None;
        for (index, list) in self.lists().enumerate() {
            if let Some(member) = list.remove(&key)
                && index == 0
            {
                gone = Some(member.nick);
            }
        }
        gone
    }

    /// Gives someone a new nickname. Returns the nicknames that are gone
    /// from the members: the old one, and that of anybody who was known
    /// under the new one. Empty when the members did not change.
    fn rename(&mut self, old: &str, new: &str) -> Vec<String> {
        let old_key = self.mapping.fold(old);
        let new_key = self.mapping.fold(new);
        let mut gone = Vec::new();
        for (index, list) in self.lists().enumerate() {
            if let Some(mut member) = list.remove(&old_key) {
                let old_nick = std::mem::replace(&mut member.nick, new.to_owned());
                let displaced = list.insert(new_key.clone(), member);
                if index == 0 {
                    gone.push(old_nick);
                    gone.extend(displaced.map(|member| member.nick));
                }
            }
        }
        gone
    }

    /// Gives or takes a rank. `order` lists every rank symbol, highest
    /// first. Returns the member's nickname when the members changed.
    fn set_rank(&mut self, nick: &str, symbol: char, give: bool, order: &str) -> Option<String> {
        let key = self.mapping.fold(nick);
        let mut changed = None;
        for (index, list) in self.lists().enumerate() {
            let Some(member) = list.get_mut(&key) else {
                continue;
            };
            let has = member.prefixes.contains(symbol);
            if give && !has {
                member.prefixes.push(symbol);
                member.prefixes = in_rank_order(&member.prefixes, order);
            } else if !give && has {
                member.prefixes.retain(|held| held != symbol);
            } else {
                continue;
            }
            if index == 0 {
                changed = Some(member.nick.clone());
            }
        }
        changed
    }

    /// Adds the names of one `RPL_NAMREPLY` to the list being received, at
    /// most `room` new ones.
    fn receive_names(&mut self, names: &str, rank_symbols: &str, mut room: usize) {
        let mapping = self.mapping;
        let incoming = self.incoming.get_or_insert_with(BTreeMap::new);
        for name in names.split(' ') {
            let nick = name.trim_start_matches(|c| rank_symbols.contains(c));
            let prefixes = &name[..name.len() - nick.len()];
            // With `userhost-in-names` a name is followed by its address.
            let nick = nick.split('!').next().unwrap_or(nick);
            if nick.is_empty() {
                continue;
            }
            let member = Member {
                nick: nick.to_owned(),
                prefixes: in_rank_order(prefixes, rank_symbols),
            };
            let key = mapping.fold(nick);
            if incoming.contains_key(&key) {
                incoming.insert(key, member);
            } else if room > 0 && incoming.len() < MAX_MEMBERS {
                room -= 1;
                incoming.insert(key, member);
            }
        }
    }

    /// Reads the changes of rank out of a `MODE` message's mode string and
    /// arguments. Returns the nicknames of the members whose rank changed,
    /// each once.
    fn apply_modes(
        &mut self,
        modes: &str,
        arguments: &[String],
        isupport: &Isupport,
    ) -> Vec<String> {
        let (rank_modes, rank_symbols) = isupport.prefix();
        let [list, always, when_set, _] = isupport.chanmodes();
        let mut arguments = arguments.iter();
        let mut give = true;
        let mut changed: Vec<String> = Vec::new();
        let mut seen: HashSet<String> = HashSet::new();
        for mode in modes.chars() {
            match mode {
                '+' => give = true,
                '-' => give = false,
                _ => {
                    let rank = rank_modes.chars().position(|known| known == mode);
                    let symbol = rank.and_then(|index| rank_symbols.chars().nth(index));
                    if let Some(symbol) = symbol {
                        let Some(nick) = arguments.next() else {
                            break;
                        };
                        if let Some(nick) = self.set_rank(nick, symbol, give, rank_symbols)
                            && seen.insert(nick.clone())
                        {
                            changed.push(nick);
                        }
                    } else if list.contains(mode)
                        || always.contains(mode)
                        || (give && when_set.contains(mode))
                    {
                        // Not a rank, but it uses up an argument.
                        if arguments.next().is_none() {
                            break;
                        }
                    }
                }
            }
        }
        changed
    }
}

/// The highest rank `prefixes` holds in `ranks`, or `usize::MAX` when it
/// holds none.
fn rank_of(prefixes: &str, ranks: &[char]) -> usize {
    if prefixes.is_empty() || ranks.is_empty() {
        return usize::MAX;
    }
    prefixes
        .chars()
        .filter_map(|held| ranks.iter().position(|&known| known == held))
        .min()
        .unwrap_or(usize::MAX)
}

/// Whether `name` can name a channel on the wire: not empty, and without
/// the characters RFC 2812 (section 2.3.1, `chanstring`) keeps out of a
/// channel name: NUL, BELL, CR, LF, space and comma. Anything else, such
/// as a wide space, belongs to the name.
fn is_usable_channel_name(name: &str) -> bool {
    !name.is_empty() && !name.contains(['\0', '\u{7}', '\r', '\n', ' ', ','])
}

/// Sorts rank symbols highest first, following `order`, and drops repeats.
fn in_rank_order(prefixes: &str, order: &str) -> String {
    let rank = |symbol: char| order.chars().position(|known| known == symbol);
    let mut symbols: Vec<char> = prefixes.chars().collect();
    symbols.sort_by_key(|&symbol| rank(symbol).unwrap_or(usize::MAX));
    symbols.dedup();
    symbols.into_iter().collect()
}

/// How the members of a channel changed, by nickname.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub(crate) struct Delta {
    /// Those who are gone, under the nicknames they were known by.
    pub(crate) removed: Vec<String>,
    /// Those who are new, or whose place in the order may have changed,
    /// under the nicknames they are known by now. Whoever is also among
    /// `removed` was there before.
    pub(crate) placed: Vec<String>,
}

impl Delta {
    fn removed(nick: String) -> Self {
        Self {
            removed: vec![nick],
            placed: Vec::new(),
        }
    }
}

/// What changed when a message was applied.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum Change {
    /// We joined this channel.
    Joined(String),
    /// We are no longer in this channel.
    Left(String),
    /// The server has listed everyone in this channel.
    Listed(String),
    /// Some of the people in this channel, or their ranks, changed. Only
    /// reported once the channel has been listed.
    Members {
        /// The channel's name.
        channel: String,
        /// Who changed.
        delta: Delta,
    },
    /// This channel's topic changed.
    Topic(String),
}

/// The channels we are in.
///
/// Names are compared the way the server compares them, so `#Rust` and
/// `#rust` are one channel.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Channels {
    mapping: CaseMapping,
    joined: BTreeMap<String, Channel>,
}

impl Channels {
    /// The channel with this name, if we are in it.
    pub fn get(&self, name: &str) -> Option<&Channel> {
        self.joined.get(&self.mapping.fold(name))
    }

    /// Every channel we are in, in alphabetical order.
    pub fn iter(&self) -> impl Iterator<Item = &Channel> {
        self.joined.values()
    }

    /// How many channels we are in.
    pub fn len(&self) -> usize {
        self.joined.len()
    }

    /// How many members are recorded, those of the lists being received
    /// included.
    fn members_in_all(&self) -> usize {
        self.joined
            .values()
            .map(|channel| {
                channel.members.len() + channel.incoming.as_ref().map_or(0, BTreeMap::len)
            })
            .sum()
    }

    /// Whether we are in no channel at all.
    pub fn is_empty(&self) -> bool {
        self.joined.is_empty()
    }

    /// Changes how names are compared, when the server announces its rule.
    /// What is already known is filed again under the new rule.
    pub(crate) fn set_casemapping(&mut self, mapping: CaseMapping) {
        if mapping == self.mapping {
            return;
        }
        self.mapping = mapping;
        let refile = |members: BTreeMap<String, Member>| {
            members
                .into_values()
                .map(|member| (mapping.fold(&member.nick), member))
                .collect()
        };
        self.joined = std::mem::take(&mut self.joined)
            .into_values()
            .map(|mut channel| {
                channel.mapping = mapping;
                channel.members = refile(channel.members);
                channel.incoming = channel.incoming.map(refile);
                (mapping.fold(&channel.name), channel)
            })
            .collect();
    }

    /// Applies one message from the server and says what it changed.
    /// `own_nick` is our nickname before this message.
    pub(crate) fn handle(
        &mut self,
        message: &Message,
        own_nick: &str,
        isupport: &Isupport,
    ) -> Vec<Change> {
        let mut changes = Vec::new();
        let params = &message.params;
        let room = |known: &Self| MAX_MEMBERS_IN_ALL.saturating_sub(known.members_in_all());
        let source = message.source.as_ref().map(|source| source.name.as_str());

        match message.command.as_str() {
            "JOIN" => {
                // :nick!user@host JOIN <channel>
                let (Some(nick), Some(names)) = (source, params.first()) else {
                    return changes;
                };
                for name in names.split(',').filter(|name| is_usable_channel_name(name)) {
                    let key = self.mapping.fold(name);
                    let room = room(self);
                    if self.mapping.eq(nick, own_nick) {
                        if !self.joined.contains_key(&key) && self.joined.len() < MAX_CHANNELS {
                            let mut channel = Channel::new(name, self.mapping);
                            // Us, for whom there is always room.
                            channel.add(nick, 1);
                            self.joined.insert(key, channel);
                            changes.push(Change::Joined(name.to_owned()));
                        }
                    } else if let Some(channel) = self.joined.get_mut(&key)
                        && channel.add(nick, room)
                    {
                        let delta = Delta {
                            removed: Vec::new(),
                            placed: vec![nick.to_owned()],
                        };
                        channel.report(delta, &mut changes);
                    }
                }
            }
            "PART" => {
                // :nick!user@host PART <channel> [<reason>]
                let (Some(nick), Some(names)) = (source, params.first()) else {
                    return changes;
                };
                for name in names.split(',') {
                    self.leave(name, nick, own_nick, &mut changes);
                }
            }
            "KICK" => {
                // :nick!user@host KICK <channel> <kicked> [<reason>]
                if let [name, kicked, ..] = params.as_slice() {
                    self.leave(name, kicked, own_nick, &mut changes);
                }
            }
            "QUIT" => {
                // :nick!user@host QUIT [<reason>]
                let Some(nick) = source else {
                    return changes;
                };
                for channel in self.joined.values_mut() {
                    if let Some(gone) = channel.remove(nick) {
                        channel.report(Delta::removed(gone), &mut changes);
                    }
                }
            }
            "NICK" => {
                // :old!user@host NICK <new>
                let (Some(old), Some(new)) = (source, params.first()) else {
                    return changes;
                };
                for channel in self.joined.values_mut() {
                    let removed = channel.rename(old, new);
                    if !removed.is_empty() {
                        let delta = Delta {
                            removed,
                            placed: vec![new.clone()],
                        };
                        channel.report(delta, &mut changes);
                    }
                }
            }
            "353" => {
                // 353 <me> <symbol> <channel> :<names>
                let room = room(self);
                if let [_, .., name, names] = params.as_slice()
                    && let Some(channel) = self.joined.get_mut(&self.mapping.fold(name))
                {
                    channel.receive_names(names, isupport.prefix().1, room);
                }
            }
            "366" => {
                // 366 <me> <channel> :End of /NAMES list
                let channel = params
                    .get(1)
                    .and_then(|name| self.joined.get_mut(&self.mapping.fold(name)));
                if let Some(channel) = channel
                    && let Some(complete) = channel.incoming.take()
                {
                    channel.members = complete;
                    channel.listed = true;
                    changes.push(Change::Listed(channel.name.clone()));
                }
            }
            "332" => {
                // 332 <me> <channel> :<topic>
                if let [_, name, topic, ..] = params.as_slice() {
                    self.set_topic(name, Some(topic), &mut changes);
                }
            }
            "331" => {
                // 331 <me> <channel> :No topic is set
                if let [_, name, ..] = params.as_slice() {
                    self.set_topic(name, None, &mut changes);
                }
            }
            "TOPIC" => {
                // :nick!user@host TOPIC <channel> :<topic>
                if let Some(name) = params.first() {
                    self.set_topic(name, params.get(1), &mut changes);
                }
            }
            "MODE" => {
                // :nick!user@host MODE <target> <modes> [<argument>...]
                if let [name, modes, arguments @ ..] = params.as_slice()
                    && let Some(channel) = self.joined.get_mut(&self.mapping.fold(name))
                {
                    let moved = channel.apply_modes(modes, arguments, isupport);
                    if !moved.is_empty() {
                        let delta = Delta {
                            removed: moved.clone(),
                            placed: moved,
                        };
                        channel.report(delta, &mut changes);
                    }
                }
            }
            _ => {}
        }
        changes
    }

    /// Takes `nick` out of a channel; if that is us, the channel goes too.
    fn leave(&mut self, name: &str, nick: &str, own_nick: &str, changes: &mut Vec<Change>) {
        let key = self.mapping.fold(name);
        if self.mapping.eq(nick, own_nick) {
            if let Some(channel) = self.joined.remove(&key) {
                changes.push(Change::Left(channel.name));
            }
        } else if let Some(channel) = self.joined.get_mut(&key)
            && let Some(gone) = channel.remove(nick)
        {
            channel.report(Delta::removed(gone), changes);
        }
    }

    /// Records a channel's topic. An empty topic means there is none.
    fn set_topic(&mut self, name: &str, topic: Option<&String>, changes: &mut Vec<Change>) {
        if let Some(channel) = self.joined.get_mut(&self.mapping.fold(name)) {
            channel.topic = topic.filter(|topic| !topic.is_empty()).cloned();
            changes.push(Change::Topic(channel.name.clone()));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A set of channels along with what the server said about itself.
    struct Fixture {
        channels: Channels,
        isupport: Isupport,
        nick: &'static str,
    }

    impl Fixture {
        fn new() -> Self {
            Self {
                channels: Channels::default(),
                isupport: Isupport::default(),
                nick: "alice",
            }
        }

        fn with_isupport(tokens: &[&str]) -> Self {
            let mut fixture = Self::new();
            fixture.isupport.apply(tokens.iter().copied());
            fixture
                .channels
                .set_casemapping(fixture.isupport.casemapping());
            fixture
        }

        /// What a line changed. Which members changed is left out, so
        /// that a test can say just that a channel's members did.
        fn feed(&mut self, line: &str) -> Vec<Change> {
            self.feed_in_full(line)
                .into_iter()
                .map(|change| match change {
                    Change::Members { channel, .. } => members(&channel),
                    other => other,
                })
                .collect()
        }

        /// What a line changed, with which members changed.
        fn feed_in_full(&mut self, line: &str) -> Vec<Change> {
            let message = Message::parse(line).unwrap();
            self.channels.handle(&message, self.nick, &self.isupport)
        }

        /// The members of a channel as `prefixes` + `nick`, in order.
        fn members(&self, channel: &str) -> Vec<String> {
            self.channels
                .get(channel)
                .unwrap_or_else(|| panic!("not in {channel}"))
                .members()
                .map(|member| format!("{}{}", member.prefixes(), member.nick()))
                .collect()
        }

        /// Joins `#rust` and receives its list of names.
        fn in_rust() -> Self {
            let mut fixture = Self::new();
            fixture.feed(":alice!a@host JOIN #rust");
            fixture.feed(":srv 353 alice = #rust :alice @bob +carol");
            fixture.feed(":srv 366 alice #rust :End of /NAMES list.");
            fixture
        }
    }

    fn joined(name: &str) -> Change {
        Change::Joined(name.to_owned())
    }

    fn left(name: &str) -> Change {
        Change::Left(name.to_owned())
    }

    fn members(name: &str) -> Change {
        Change::Members {
            channel: name.to_owned(),
            delta: Delta::default(),
        }
    }

    fn listed(name: &str) -> Change {
        Change::Listed(name.to_owned())
    }

    fn delta(name: &str, removed: &[&str], placed: &[&str]) -> Change {
        let owned = |nicks: &[&str]| nicks.iter().map(|&nick| nick.to_owned()).collect();
        Change::Members {
            channel: name.to_owned(),
            delta: Delta {
                removed: owned(removed),
                placed: owned(placed),
            },
        }
    }

    fn topic(name: &str) -> Change {
        Change::Topic(name.to_owned())
    }

    #[test]
    fn starts_in_no_channel() {
        let fixture = Fixture::new();
        assert!(fixture.channels.is_empty());
        assert_eq!(fixture.channels.len(), 0);
        assert!(fixture.channels.get("#rust").is_none());
    }

    #[test]
    fn joining_adds_the_channel_with_us_in_it() {
        let mut fixture = Fixture::new();
        assert_eq!(fixture.feed(":alice!a@host JOIN #Rust"), [joined("#Rust")]);

        assert_eq!(fixture.channels.len(), 1);
        let channel = fixture.channels.get("#rust").unwrap();
        assert_eq!(channel.name(), "#Rust");
        assert_eq!(channel.topic(), None);
        assert_eq!(fixture.members("#rust"), ["alice"]);
    }

    #[test]
    fn someone_elses_join_to_a_channel_we_are_not_in_is_ignored() {
        let mut fixture = Fixture::new();
        assert_eq!(fixture.feed(":bob!b@host JOIN #rust"), []);
        assert!(fixture.channels.is_empty());
    }

    #[test]
    fn the_list_of_names_replaces_the_members_once_complete() {
        let mut fixture = Fixture::new();
        fixture.feed(":alice!a@host JOIN #rust");

        // The list can come in several replies and is used only when whole.
        assert_eq!(fixture.feed(":srv 353 alice = #rust :alice @bob"), []);
        assert_eq!(fixture.members("#rust"), ["alice"]);
        assert_eq!(fixture.feed(":srv 353 alice = #rust :+carol"), []);
        assert_eq!(
            fixture.feed(":srv 366 alice #rust :End of /NAMES list."),
            [listed("#rust")]
        );
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "+carol"]);
        assert_eq!(fixture.channels.get("#rust").unwrap().member_count(), 3);
    }

    #[test]
    fn a_later_list_of_names_drops_people_it_does_not_mention() {
        let mut fixture = Fixture::in_rust();
        fixture.feed(":srv 353 alice = #rust :alice @bob");
        fixture.feed(":srv 366 alice #rust :End of /NAMES list.");
        assert_eq!(fixture.members("#rust"), ["alice", "@bob"]);
    }

    #[test]
    fn names_for_a_channel_we_are_not_in_are_ignored() {
        let mut fixture = Fixture::in_rust();
        assert_eq!(fixture.feed(":srv 353 alice = #other :dave erin"), []);
        assert_eq!(fixture.feed(":srv 366 alice #other :End"), []);
        assert!(fixture.channels.get("#other").is_none());
        // The end of a list that never started changes nothing either.
        assert_eq!(fixture.feed(":srv 366 alice #rust :End"), []);
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "+carol"]);
    }

    #[test]
    fn lists_members_highest_rank_first_then_by_name() {
        let mut fixture = Fixture::with_isupport(&["PREFIX=(qaohv)~&@%+"]);
        fixture.feed(":alice!a@host JOIN #rust");
        fixture.feed(":srv 353 alice = #rust :zed +Yuki @+bob alice %dave ~carol @Adam &eve");
        fixture.feed(":srv 366 alice #rust :End of /NAMES list.");

        let listed: Vec<String> = fixture
            .channels
            .get("#rust")
            .unwrap()
            .members_by_rank("~&@%+")
            .iter()
            .map(|member| format!("{}{}", member.prefixes(), member.nick()))
            .collect();
        // Within a rank, names are in the server's order, whatever their
        // letter case.
        assert_eq!(
            listed,
            [
                "~carol", "&eve", "@Adam", "@+bob", "%dave", "+Yuki", "alice", "zed"
            ]
        );
    }

    #[test]
    fn a_rank_the_server_did_not_announce_sorts_with_no_rank() {
        let mut fixture = Fixture::in_rust();
        fixture.feed(":bob!b@host MODE #rust +v alice");
        let channel = fixture.channels.get("#rust").unwrap();
        let listed: Vec<&str> = channel
            .members_by_rank("@")
            .iter()
            .map(|member| member.nick())
            .collect();
        assert_eq!(listed, ["bob", "alice", "carol"]);
    }

    #[test]
    fn names_can_carry_several_ranks_and_a_host() {
        let mut fixture = Fixture::with_isupport(&["PREFIX=(qaohv)~&@%+"]);
        fixture.feed(":alice!a@host JOIN #rust");
        fixture.feed(":srv 353 alice @ #rust :~@bob!b@example.net %+carol alice");
        fixture.feed(":srv 366 alice #rust :End");
        assert_eq!(fixture.members("#rust"), ["alice", "~@bob", "%+carol"]);
    }

    #[test]
    fn others_come_and_go() {
        let mut fixture = Fixture::in_rust();

        assert_eq!(fixture.feed(":dave!d@host JOIN #rust"), [members("#rust")]);
        assert_eq!(
            fixture.members("#rust"),
            ["alice", "@bob", "+carol", "dave"]
        );

        assert_eq!(
            fixture.feed(":dave!d@host PART #rust :bye"),
            [members("#rust")]
        );
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "+carol"]);

        // Leaving a channel twice, or one we are not in, changes nothing.
        assert_eq!(fixture.feed(":dave!d@host PART #rust"), []);
        assert_eq!(fixture.feed(":dave!d@host PART #other"), []);
    }

    #[test]
    fn joining_again_keeps_the_rank() {
        // Some servers repeat a JOIN, for instance when an account changes.
        let mut fixture = Fixture::in_rust();
        assert_eq!(fixture.feed(":bob!b@host JOIN #rust"), []);
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "+carol"]);
    }

    #[test]
    fn our_own_part_leaves_the_channel() {
        let mut fixture = Fixture::in_rust();
        assert_eq!(fixture.feed(":alice!a@host PART #RUST"), [left("#rust")]);
        assert!(fixture.channels.is_empty());
    }

    #[test]
    fn a_kick_removes_the_person_named() {
        let mut fixture = Fixture::in_rust();
        assert_eq!(
            fixture.feed(":bob!b@host KICK #rust carol :enough"),
            [members("#rust")]
        );
        assert_eq!(fixture.members("#rust"), ["alice", "@bob"]);

        assert_eq!(
            fixture.feed(":bob!b@host KICK #rust Alice :you too"),
            [left("#rust")]
        );
        assert!(fixture.channels.is_empty());
    }

    #[test]
    fn a_quit_removes_the_person_from_every_channel() {
        let mut fixture = Fixture::in_rust();
        fixture.feed(":alice!a@host JOIN #go");
        fixture.feed(":srv 353 alice = #go :alice bob");
        fixture.feed(":srv 366 alice #go :End");
        fixture.feed(":alice!a@host JOIN #quiet");

        assert_eq!(
            fixture.feed(":bob!b@host QUIT :gone"),
            [members("#go"), members("#rust")]
        );
        assert_eq!(fixture.members("#go"), ["alice"]);
        assert_eq!(fixture.members("#rust"), ["alice", "+carol"]);
        assert_eq!(fixture.members("#quiet"), ["alice"]);
    }

    #[test]
    fn a_nick_change_follows_the_person_and_keeps_the_rank() {
        let mut fixture = Fixture::in_rust();
        assert_eq!(fixture.feed(":bob!b@host NICK :robert"), [members("#rust")]);
        assert_eq!(fixture.members("#rust"), ["alice", "+carol", "@robert"]);

        // A change of letter case only is still a change of how it is shown.
        assert_eq!(
            fixture.feed(":robert!b@host NICK Robert"),
            [members("#rust")]
        );
        assert_eq!(fixture.members("#rust"), ["alice", "+carol", "@Robert"]);

        // Someone we share no channel with changes nothing.
        assert_eq!(fixture.feed(":zed!z@host NICK zoe"), []);
    }

    #[test]
    fn the_topic_is_learned_set_and_cleared() {
        let mut fixture = Fixture::in_rust();
        assert_eq!(
            fixture.feed(":srv 332 alice #rust :Fearless concurrency"),
            [topic("#rust")]
        );
        assert_eq!(
            fixture.channels.get("#rust").unwrap().topic(),
            Some("Fearless concurrency")
        );

        assert_eq!(
            fixture.feed(":bob!b@host TOPIC #rust :Zero-cost abstractions"),
            [topic("#rust")]
        );
        assert_eq!(
            fixture.channels.get("#rust").unwrap().topic(),
            Some("Zero-cost abstractions")
        );

        assert_eq!(fixture.feed(":bob!b@host TOPIC #rust :"), [topic("#rust")]);
        assert_eq!(fixture.channels.get("#rust").unwrap().topic(), None);

        fixture.feed(":srv 332 alice #rust :Back again");
        assert_eq!(
            fixture.feed(":srv 331 alice #rust :No topic is set"),
            [topic("#rust")]
        );
        assert_eq!(fixture.channels.get("#rust").unwrap().topic(), None);

        // Topics of channels we are not in are not ours to keep.
        assert_eq!(fixture.feed(":srv 332 alice #other :Elsewhere"), []);
    }

    #[test]
    fn modes_give_and_take_ranks() {
        let mut fixture = Fixture::in_rust();
        assert_eq!(
            fixture.feed(":bob!b@host MODE #rust +o carol"),
            [members("#rust")]
        );
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "@+carol"]);

        assert_eq!(
            fixture.feed(":bob!b@host MODE #rust -v+v carol alice"),
            [members("#rust")]
        );
        assert_eq!(fixture.members("#rust"), ["+alice", "@bob", "@carol"]);

        // Giving a rank someone already has changes nothing.
        assert_eq!(fixture.feed(":bob!b@host MODE #rust +o carol"), []);
    }

    #[test]
    fn modes_with_parameters_do_not_shift_the_names() {
        let mut fixture = Fixture::in_rust();
        // k and b take a parameter when set and when removed, l only when
        // set, and m and n never do.
        assert_eq!(
            fixture.feed(":bob!b@host MODE #rust +kmlo secret 10 carol"),
            [members("#rust")]
        );
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "@+carol"]);

        assert_eq!(
            fixture.feed(":bob!b@host MODE #rust -lk+bv secret *!*@bad alice"),
            [members("#rust")]
        );
        assert_eq!(fixture.members("#rust"), ["+alice", "@bob", "@+carol"]);

        // Modes that touch no one, or that run out of parameters, change
        // nothing.
        assert_eq!(fixture.feed(":bob!b@host MODE #rust +nt"), []);
        assert_eq!(fixture.feed(":bob!b@host MODE #rust +o"), []);
        assert_eq!(fixture.feed(":bob!b@host MODE #rust +o nobody"), []);
    }

    #[test]
    fn our_own_user_modes_are_not_channel_modes() {
        let mut fixture = Fixture::in_rust();
        assert_eq!(fixture.feed(":alice MODE alice :+i"), []);
        assert_eq!(fixture.feed(":bob!b@host MODE #other +o alice"), []);
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "+carol"]);
    }

    #[test]
    fn changes_during_a_list_of_names_are_not_lost() {
        let mut fixture = Fixture::in_rust();
        fixture.feed(":srv 353 alice = #rust :alice @bob +carol");
        fixture.feed(":dave!d@host JOIN #rust");
        fixture.feed(":carol!c@host PART #rust");
        fixture.feed(":srv 366 alice #rust :End");
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "dave"]);
    }

    #[test]
    fn names_follow_the_servers_case_rule() {
        // Under rfc1459, the default, [ and { are the same letter.
        let mut fixture = Fixture::in_rust();
        fixture.feed(":dave[w]!d@host JOIN #RUST");
        assert_eq!(
            fixture.feed(":DAVE{W}!d@host PART #rust"),
            [members("#rust")]
        );
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "+carol"]);

        // Under ascii they are different.
        let mut fixture = Fixture::with_isupport(&["CASEMAPPING=ascii"]);
        fixture.feed(":alice!a@host JOIN #rust");
        fixture.feed(":dave[w]!d@host JOIN #rust");
        assert_eq!(fixture.feed(":dave{w}!d@host PART #rust"), []);
        assert_eq!(fixture.members("#rust"), ["alice", "dave[w]"]);
    }

    #[test]
    fn a_new_case_rule_is_applied_to_what_is_already_known() {
        let mut fixture = Fixture::new();
        fixture.feed(":alice!a@host JOIN #a[1]");
        fixture.feed(":dave[w]!d@host JOIN #a[1]");
        assert!(fixture.channels.get("#A{1}").is_some());

        fixture.channels.set_casemapping(CaseMapping::Ascii);
        assert!(fixture.channels.get("#A{1}").is_none());
        let channel = fixture.channels.get("#A[1]").unwrap();
        assert_eq!(channel.member("DAVE[W]").unwrap().nick(), "dave[w]");
        assert!(channel.member("dave{w}").is_none());
    }

    #[test]
    fn messages_that_are_too_short_are_ignored() {
        let mut fixture = Fixture::in_rust();
        for line in [
            "JOIN #rust",
            ":dave!d@host JOIN",
            ":dave!d@host PART",
            ":bob!b@host KICK #rust",
            ":bob!b@host NICK",
            ":srv 353 alice",
            ":srv 366 alice",
            ":srv 332 alice #rust",
            ":bob!b@host TOPIC",
            ":bob!b@host MODE #rust",
        ] {
            assert_eq!(fixture.feed(line), [], "{line}");
        }
        assert_eq!(fixture.members("#rust"), ["alice", "@bob", "+carol"]);
    }

    #[test]
    fn a_server_cannot_put_us_into_channels_without_end() {
        let mut fixture = Fixture::new();
        for number in 0..MAX_CHANNELS {
            let changes = fixture.feed(&format!(":alice!a@host JOIN #c{number}"));
            assert_eq!(changes, [joined(&format!("#c{number}"))]);
        }
        assert_eq!(fixture.feed(":alice!a@host JOIN #one-more"), []);
        assert_eq!(fixture.channels.len(), MAX_CHANNELS);
        assert!(fixture.channels.get("#one-more").is_none());

        // Leaving one makes room again.
        fixture.feed(":alice!a@host PART #c0");
        assert_eq!(
            fixture.feed(":alice!a@host JOIN #one-more"),
            [joined("#one-more")]
        );
    }

    #[test]
    fn a_channel_does_not_take_members_without_end() {
        let mut fixture = Fixture::in_rust();
        let known = fixture.channels.get("#rust").unwrap().member_count();
        for number in known..MAX_MEMBERS {
            let changes = fixture.feed(&format!(":n{number}!u@host JOIN #rust"));
            assert_eq!(changes, [members("#rust")]);
        }
        assert_eq!(fixture.feed(":late!u@host JOIN #rust"), []);
        let channel = fixture.channels.get("#rust").unwrap();
        assert_eq!(channel.member_count(), MAX_MEMBERS);
        assert!(channel.member("late").is_none());

        // Those who are known can still leave, and that makes room.
        assert_eq!(fixture.feed(":bob!u@host PART #rust"), [members("#rust")]);
        assert_eq!(fixture.feed(":late!u@host JOIN #rust"), [members("#rust")]);
    }

    #[test]
    fn a_list_of_names_is_not_taken_without_end() {
        let mut fixture = Fixture::new();
        fixture.feed(":alice!a@host JOIN #rust");
        let mut number = 0;
        while number < MAX_MEMBERS + 100 {
            let names: Vec<String> = (number..number + 50).map(|n| format!("n{n}")).collect();
            fixture.feed(&format!(":srv 353 alice = #rust :{}", names.join(" ")));
            number += 50;
        }
        fixture.feed(":srv 366 alice #rust :End of /NAMES list.");
        let channel = fixture.channels.get("#rust").unwrap();
        assert_eq!(channel.member_count(), MAX_MEMBERS);
        assert!(channel.member("n0").is_some());
    }

    #[test]
    fn all_channels_together_do_not_take_members_without_end() {
        let mut fixture = Fixture::new();
        let in_all = |fixture: &Fixture| -> usize {
            fixture.channels.iter().map(Channel::member_count).sum()
        };
        // Two more channels than there is room for, each as full as it may be.
        let channels = MAX_MEMBERS_IN_ALL / MAX_MEMBERS + 2;
        for channel in 0..channels {
            fixture.feed(&format!(":alice!a@host JOIN #c{channel}"));
            for first in (0..MAX_MEMBERS).step_by(100) {
                let names: Vec<String> = (first..first + 100).map(|n| format!("n{n}")).collect();
                fixture.feed(&format!(
                    ":srv 353 alice = #c{channel} :{}",
                    names.join(" ")
                ));
            }
            // Every other list is never finished.
            if channel % 2 == 0 {
                fixture.feed(&format!(":srv 366 alice #c{channel} :End"));
            }
        }
        assert!(fixture.channels.members_in_all() <= MAX_MEMBERS_IN_ALL + channels);
        assert!(in_all(&fixture) <= MAX_MEMBERS_IN_ALL);

        // Nobody else is taken in, but a channel we join has us in it.
        fixture.feed(":zoe!z@host JOIN #c0");
        assert!(fixture.channels.get("#c0").unwrap().member("zoe").is_none());
        fixture.feed(":alice!a@host JOIN #mine");
        assert_eq!(fixture.members("#mine"), ["alice"]);

        // Leaving a full channel makes room.
        fixture.feed(":alice!a@host PART #c0");
        fixture.feed(":zoe!z@host JOIN #mine");
        assert_eq!(fixture.members("#mine"), ["alice", "zoe"]);
    }

    #[test]
    fn says_which_members_changed() {
        let mut fixture = Fixture::in_rust();
        assert_eq!(
            fixture.feed_in_full(":dave!d@host JOIN #rust"),
            [delta("#rust", &[], &["dave"])]
        );
        assert_eq!(
            fixture.feed_in_full(":BOB!b@host PART #rust"),
            [delta("#rust", &["bob"], &[])]
        );
        assert_eq!(
            fixture.feed_in_full(":carol!c@host NICK caroline"),
            [delta("#rust", &["carol"], &["caroline"])]
        );
        assert_eq!(
            fixture.feed_in_full(":srv MODE #rust +o-v+v dave caroline dave"),
            [delta("#rust", &["dave", "caroline"], &["dave", "caroline"])]
        );
        assert_eq!(
            fixture.feed_in_full(":dave!d@host QUIT :bye"),
            [delta("#rust", &["dave"], &[])]
        );
        assert_eq!(
            fixture.feed_in_full(":alice!a@host KICK #rust caroline"),
            [delta("#rust", &["caroline"], &[])]
        );
    }

    #[test]
    fn a_new_name_that_someone_else_holds_takes_their_place() {
        let mut fixture = Fixture::in_rust();
        assert_eq!(
            fixture.feed_in_full(":carol!c@host NICK Bob"),
            [delta("#rust", &["carol", "bob"], &["Bob"])]
        );
        assert_eq!(fixture.members("#rust"), ["alice", "+Bob"]);
    }

    #[test]
    fn members_are_not_reported_before_the_channel_is_listed() {
        let mut fixture = Fixture::new();
        fixture.feed(":alice!a@host JOIN #rust");
        assert_eq!(fixture.feed_in_full(":bob!b@host JOIN #rust"), []);
        assert_eq!(fixture.feed_in_full(":srv MODE #rust +o bob"), []);
        fixture.feed(":srv 353 alice = #rust :alice @bob");
        assert_eq!(
            fixture.feed_in_full(":srv 366 alice #rust :End of /NAMES list."),
            [listed("#rust")]
        );
        // What happened before the list arrived is in it all the same.
        assert_eq!(fixture.members("#rust"), ["alice", "@bob"]);
        assert_eq!(
            fixture.feed_in_full(":carol!c@host JOIN #rust"),
            [delta("#rust", &[], &["carol"])]
        );

        // A second list is reported as a whole again.
        fixture.feed(":srv 353 alice = #rust :alice @bob carol");
        assert_eq!(
            fixture.feed_in_full(":srv 366 alice #rust :End of /NAMES list."),
            [listed("#rust")]
        );
    }

    #[test]
    fn channel_names_the_protocol_forbids_are_ignored() {
        let mut fixture = Fixture::new();
        assert_eq!(fixture.feed(":alice!a@host JOIN :#rust +o attacker"), []);
        assert_eq!(fixture.feed(":alice!a@host JOIN :#rust\u{7}"), []);
        assert!(fixture.channels.is_empty());
    }

    /// RFC 2812 forbids only NUL, BELL, CR, LF, space and comma. A wide
    /// space, or the escape character of a name read in the wrong
    /// encoding, is part of the name.
    #[test]
    fn channel_names_with_other_unusual_characters_are_kept() {
        for name in ["#日本語:*.jp", "#a\u{3000}b", "#a\u{a0}b", "#a\u{1b}$B$3(B"] {
            let mut fixture = Fixture::new();
            assert_eq!(
                fixture.feed(&format!(":alice!a@host JOIN {name}")),
                [joined(name)],
                "{name:?}"
            );
        }
    }
}
