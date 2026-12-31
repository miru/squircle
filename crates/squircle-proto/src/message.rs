//! Parsing and encoding of a single IRC message.

use std::fmt;
use std::str::FromStr;

use crate::MAX_PARAMS;
use crate::source::Source;
use crate::tag::{self, Tag};

/// One IRC message: optional tags, optional source, a command and its
/// parameters.
///
/// The format is `[@tags] [:source] COMMAND [params...] [:trailing]`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Message {
    /// IRCv3 message tags, in the order they appeared.
    pub tags: Vec<Tag>,
    /// Who sent the message. Usually absent on messages a client sends.
    pub source: Option<Source>,
    /// The command in upper case (`PRIVMSG`), or a three digit numeric (`001`).
    pub command: String,
    /// The parameters. Whether the last one was written with a leading `:`
    /// is not recorded, because it carries no meaning.
    pub params: Vec<String>,
}

/// Why a line could not be parsed as a [`Message`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ParseError {
    /// The line has tags or a source but no command, or is empty.
    MissingCommand,
    /// The command is neither letters only nor exactly three digits.
    InvalidCommand,
    /// The line has a `:` source marker with nothing after it.
    EmptySource,
    /// The line contains a NUL, CR or LF other than its line ending.
    InvalidCharacter,
}

impl fmt::Display for ParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::MissingCommand => "message has no command",
            Self::InvalidCommand => "command is neither letters nor a three digit numeric",
            Self::EmptySource => "message source is empty",
            Self::InvalidCharacter => "message contains a NUL, CR or LF character",
        })
    }
}

impl std::error::Error for ParseError {}

/// Why a [`Message`] could not be written as a line.
///
/// Encoding is strict so that text from the user or from another network can
/// never smuggle a second command onto the wire.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EncodeError {
    /// The command is neither letters only nor exactly three digits.
    InvalidCommand,
    /// A tag key is empty or contains a space, `;` or `=`.
    InvalidTagKey,
    /// The source is empty or contains a space.
    InvalidSource,
    /// A parameter other than the last is empty, contains a space or starts
    /// with `:`. The value is the parameter's index.
    InvalidMiddleParam(usize),
    /// Some part contains a NUL, CR or LF. A CR or LF in a tag value is
    /// exempt because it is escaped; there is no escape for NUL.
    InvalidCharacter,
    /// There are more parameters than [`crate::MAX_PARAMS`].
    TooManyParams,
}

impl fmt::Display for EncodeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidCommand => {
                f.write_str("command is neither letters nor a three digit numeric")
            }
            Self::InvalidTagKey => f.write_str("tag key is empty or contains a space, ';' or '='"),
            Self::InvalidSource => f.write_str("source is empty or contains a space"),
            Self::InvalidMiddleParam(index) => write!(
                f,
                "parameter {index} is empty, contains a space or starts with ':' but is not last"
            ),
            Self::InvalidCharacter => f.write_str("message contains a NUL, CR or LF character"),
            Self::TooManyParams => write!(f, "message has more than {MAX_PARAMS} parameters"),
        }
    }
}

impl std::error::Error for EncodeError {}

impl Message {
    /// Creates a message with a command and parameters, without tags or
    /// source. The command is stored in upper case.
    pub fn new<I, S>(command: &str, params: I) -> Self
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        Self {
            tags: Vec::new(),
            source: None,
            command: command.to_ascii_uppercase(),
            params: params.into_iter().map(Into::into).collect(),
        }
    }

    /// Parses one line. A trailing CR LF, LF or CR is accepted and ignored.
    ///
    /// The parser is lenient where real servers are sloppy: it accepts runs
    /// of spaces between parts, leading spaces, and any number of
    /// parameters. It does not enforce length limits.
    pub fn parse(line: &str) -> Result<Self, ParseError> {
        // Cutting UTF-8 at ASCII bytes leaves UTF-8, so nothing is lost.
        Self::parse_bytes(line.as_bytes(), |part| {
            String::from_utf8_lossy(part).into_owned()
        })
    }

    /// Parses one line that is still bytes, as it came off the network.
    ///
    /// The line is cut into its parts first, at the ASCII bytes the
    /// protocol cuts at, and only then is each part turned into text with
    /// `decode`: the tag section as a whole, the source as a whole, and
    /// every parameter by itself. A server cuts lines the same way, so a
    /// part cannot change what the parts after it mean, whatever encoding
    /// it is in and however badly it is formed. `decode` is not used for
    /// the command, which must be ASCII.
    ///
    /// Otherwise this behaves like [`Message::parse`].
    pub fn parse_bytes(line: &[u8], decode: impl Fn(&[u8]) -> String) -> Result<Self, ParseError> {
        let mut line = line;
        while let [rest @ .., b'\r' | b'\n'] = line {
            line = rest;
        }
        if line.iter().any(|byte| matches!(byte, 0 | b'\r' | b'\n')) {
            return Err(ParseError::InvalidCharacter);
        }
        // Text made by the decoder is held to the same rule.
        let text = |part: &[u8]| {
            let text = decode(part);
            if text.contains(['\0', '\r', '\n']) {
                Err(ParseError::InvalidCharacter)
            } else {
                Ok(text)
            }
        };
        let mut rest = skip_spaces(line);

        let mut tags = Vec::new();
        if let [b'@', after_at @ ..] = rest {
            let (section, after) = split_at_space(after_at).ok_or(ParseError::MissingCommand)?;
            tags = tag::parse_tags(&text(section)?);
            rest = skip_spaces(after);
        }

        let mut source = None;
        if let [b':', after_colon @ ..] = rest {
            let (raw, after) = split_at_space(after_colon).ok_or(ParseError::MissingCommand)?;
            if raw.is_empty() {
                return Err(ParseError::EmptySource);
            }
            source = Some(Source::parse(&text(raw)?));
            rest = skip_spaces(after);
        }

        let (command, mut rest) = split_at_space(rest).unwrap_or((rest, &[]));
        if command.is_empty() {
            return Err(ParseError::MissingCommand);
        }
        // A valid command is ASCII letters or digits, so it is text as it is.
        let command = std::str::from_utf8(command)
            .ok()
            .filter(|command| is_valid_command(command))
            .ok_or(ParseError::InvalidCommand)?;

        let mut params = Vec::new();
        loop {
            rest = skip_spaces(rest);
            if rest.is_empty() {
                break;
            }
            if let [b':', trailing @ ..] = rest {
                params.push(text(trailing)?);
                break;
            }
            let (param, after) = split_at_space(rest).unwrap_or((rest, &[]));
            params.push(text(param)?);
            rest = after;
        }

        Ok(Self {
            tags,
            source,
            command: command.to_ascii_uppercase(),
            params,
        })
    }

    /// Writes the message as one line, without the trailing CR LF.
    ///
    /// The last parameter gets a leading `:` only when it needs one. The
    /// number of parameters is checked; lengths are not, see
    /// [`crate::MAX_MESSAGE_BYTES`].
    pub fn encode(&self) -> Result<String, EncodeError> {
        let mut out = String::new();

        for (index, tag) in self.tags.iter().enumerate() {
            if tag.key.is_empty() || tag.key.contains([' ', ';', '=']) {
                return Err(EncodeError::InvalidTagKey);
            }
            check_characters(&tag.key)?;
            if tag.value.contains('\0') {
                return Err(EncodeError::InvalidCharacter);
            }
            out.push(if index == 0 { '@' } else { ';' });
            out.push_str(&tag.key);
            if !tag.value.is_empty() {
                out.push('=');
                tag::escape_into(&tag.value, &mut out);
            }
        }
        if !self.tags.is_empty() {
            out.push(' ');
        }

        if let Some(source) = &self.source {
            let raw = source.to_string();
            if source.name.is_empty() || raw.contains(' ') {
                return Err(EncodeError::InvalidSource);
            }
            check_characters(&raw)?;
            out.push(':');
            out.push_str(&raw);
            out.push(' ');
        }

        if !is_valid_command(&self.command) {
            return Err(EncodeError::InvalidCommand);
        }
        out.push_str(&self.command);

        if self.params.len() > MAX_PARAMS {
            return Err(EncodeError::TooManyParams);
        }
        let last = self.params.len().saturating_sub(1);
        for (index, param) in self.params.iter().enumerate() {
            check_characters(param)?;
            let needs_colon = param.is_empty() || param.contains(' ') || param.starts_with(':');
            if needs_colon && index != last {
                return Err(EncodeError::InvalidMiddleParam(index));
            }
            out.push(' ');
            if needs_colon {
                out.push(':');
            }
            out.push_str(param);
        }

        Ok(out)
    }

    /// Returns the value of a tag, or `None` when the tag is absent. A tag
    /// that is present without a value gives an empty string.
    pub fn tag(&self, key: &str) -> Option<&str> {
        self.tags
            .iter()
            .find(|tag| tag.key == key)
            .map(|tag| tag.value.as_str())
    }

    /// Returns the numeric reply code when the command is a numeric.
    pub fn numeric(&self) -> Option<u16> {
        if self.command.len() == 3 && self.command.bytes().all(|b| b.is_ascii_digit()) {
            self.command.parse().ok()
        } else {
            None
        }
    }
}

impl FromStr for Message {
    type Err = ParseError;

    fn from_str(line: &str) -> Result<Self, Self::Err> {
        Self::parse(line)
    }
}

fn skip_spaces(mut bytes: &[u8]) -> &[u8] {
    while let [b' ', rest @ ..] = bytes {
        bytes = rest;
    }
    bytes
}

/// The bytes before the first space and those after it, or `None` when
/// there is no space.
fn split_at_space(bytes: &[u8]) -> Option<(&[u8], &[u8])> {
    let space = bytes.iter().position(|&byte| byte == b' ')?;
    Some((&bytes[..space], &bytes[space + 1..]))
}

fn is_valid_command(command: &str) -> bool {
    let bytes = command.as_bytes();
    let letters = !bytes.is_empty() && bytes.iter().all(u8::is_ascii_alphabetic);
    let numeric = bytes.len() == 3 && bytes.iter().all(u8::is_ascii_digit);
    letters || numeric
}

fn check_characters(text: &str) -> Result<(), EncodeError> {
    if text.contains(['\0', '\r', '\n']) {
        Err(EncodeError::InvalidCharacter)
    } else {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(line: &str) -> Message {
        Message::parse(line).unwrap_or_else(|error| panic!("{line:?} failed: {error}"))
    }

    #[test]
    fn parses_command_only() {
        let msg = parse("QUIT");
        assert_eq!(msg.command, "QUIT");
        assert!(msg.params.is_empty());
        assert_eq!(msg.source, None);
        assert!(msg.tags.is_empty());
    }

    #[test]
    fn parses_source_and_trailing() {
        let msg = parse(":alice!a@host PRIVMSG #chan :hello  there :)");
        assert_eq!(msg.source, Some(Source::parse("alice!a@host")));
        assert_eq!(msg.command, "PRIVMSG");
        assert_eq!(msg.params, ["#chan", "hello  there :)"]);
    }

    #[test]
    fn parses_numeric() {
        let msg = parse(":irc.example.net 001 alice :Welcome to the network");
        assert_eq!(msg.command, "001");
        assert_eq!(msg.numeric(), Some(1));
        assert_eq!(msg.params, ["alice", "Welcome to the network"]);
        assert_eq!(parse("PING x").numeric(), None);
    }

    #[test]
    fn upper_cases_the_command() {
        assert_eq!(parse("privmsg #a b").command, "PRIVMSG");
    }

    #[test]
    fn strips_line_endings() {
        for line in ["PING :x\r\n", "PING :x\n", "PING :x\r", "PING :x"] {
            assert_eq!(parse(line).params, ["x"]);
        }
    }

    #[test]
    fn tolerates_extra_spaces() {
        let msg = parse("  :src   MODE   #chan  +o   alice  ");
        assert_eq!(msg.source, Some(Source::parse("src")));
        assert_eq!(msg.params, ["#chan", "+o", "alice"]);
    }

    #[test]
    fn keeps_empty_trailing() {
        assert_eq!(parse("TOPIC #chan :").params, ["#chan", ""]);
    }

    #[test]
    fn colon_inside_middle_param_is_literal() {
        assert_eq!(parse("CAP * LS a:b :c d").params, ["*", "LS", "a:b", "c d"]);
    }

    #[test]
    fn trailing_keeps_trailing_spaces() {
        assert_eq!(parse("PRIVMSG #a :hi  ").params, ["#a", "hi  "]);
    }

    #[test]
    fn parses_tags() {
        let msg = parse(
            r"@time=2026-01-01T00:00:00.000Z;+draft/reply=abc;flag;note=a\sb\:c :alice PRIVMSG #a :hi",
        );
        assert_eq!(msg.tag("time"), Some("2026-01-01T00:00:00.000Z"));
        assert_eq!(msg.tag("+draft/reply"), Some("abc"));
        assert_eq!(msg.tag("flag"), Some(""));
        assert_eq!(msg.tag("note"), Some("a b;c"));
        assert_eq!(msg.tag("missing"), None);
        assert_eq!(msg.params, ["#a", "hi"]);
    }

    #[test]
    fn parses_non_ascii_text() {
        let msg = parse(":太郎!t@host PRIVMSG #日本語 :こんにちは 世界");
        assert_eq!(msg.source.unwrap().name, "太郎");
        assert_eq!(msg.params, ["#日本語", "こんにちは 世界"]);
    }

    #[test]
    fn rejects_malformed_lines() {
        assert_eq!(Message::parse(""), Err(ParseError::MissingCommand));
        assert_eq!(Message::parse("   \r\n"), Err(ParseError::MissingCommand));
        assert_eq!(Message::parse("@a=b"), Err(ParseError::MissingCommand));
        assert_eq!(Message::parse("@a=b "), Err(ParseError::MissingCommand));
        assert_eq!(Message::parse(":src"), Err(ParseError::MissingCommand));
        assert_eq!(Message::parse(":src "), Err(ParseError::MissingCommand));
        assert_eq!(Message::parse(": PING"), Err(ParseError::EmptySource));
        assert_eq!(Message::parse("PR1V x"), Err(ParseError::InvalidCommand));
        assert_eq!(Message::parse("01 x"), Err(ParseError::InvalidCommand));
        assert_eq!(Message::parse("0001 x"), Err(ParseError::InvalidCommand));
        assert_eq!(
            Message::parse("PING a\rb"),
            Err(ParseError::InvalidCharacter)
        );
        assert_eq!(
            Message::parse("PING a\nQUIT"),
            Err(ParseError::InvalidCharacter)
        );
        assert_eq!(
            Message::parse("PING a\0b"),
            Err(ParseError::InvalidCharacter)
        );
    }

    #[test]
    fn from_str_matches_parse() {
        let msg: Message = "PING :x".parse().unwrap();
        assert_eq!(msg, parse("PING :x"));
    }

    #[test]
    fn encodes_with_colon_only_when_needed() {
        assert_eq!(
            Message::new("join", ["#chan"]).encode().unwrap(),
            "JOIN #chan"
        );
        assert_eq!(
            Message::new("PRIVMSG", ["#chan", "hello there"])
                .encode()
                .unwrap(),
            "PRIVMSG #chan :hello there"
        );
        assert_eq!(
            Message::new("TOPIC", ["#chan", ""]).encode().unwrap(),
            "TOPIC #chan :"
        );
        assert_eq!(
            Message::new("PRIVMSG", ["#chan", ":)"]).encode().unwrap(),
            "PRIVMSG #chan ::)"
        );
        assert_eq!(Message::new("QUIT", [""; 0]).encode().unwrap(), "QUIT");
    }

    #[test]
    fn encodes_tags_and_source() {
        let mut msg = Message::new("PRIVMSG", ["#a", "hi"]);
        msg.tags = vec![Tag::new("+note", "a b;c"), Tag::new("flag", "")];
        msg.source = Some(Source::parse("alice!a@host"));
        assert_eq!(
            msg.encode().unwrap(),
            r"@+note=a\sb\:c;flag :alice!a@host PRIVMSG #a hi"
        );
    }

    #[test]
    fn encode_rejects_injection_and_bad_shapes() {
        assert_eq!(
            Message::new("PRIVMSG", ["#a", "hi\r\nQUIT"]).encode(),
            Err(EncodeError::InvalidCharacter)
        );
        assert_eq!(
            Message::new("PRIVMSG", ["#a\nQUIT", "hi"]).encode(),
            Err(EncodeError::InvalidCharacter)
        );
        assert_eq!(
            Message::new("PRIVMSG", ["two words", "hi"]).encode(),
            Err(EncodeError::InvalidMiddleParam(0))
        );
        assert_eq!(
            Message::new("PRIVMSG", ["", "hi"]).encode(),
            Err(EncodeError::InvalidMiddleParam(0))
        );
        assert_eq!(
            Message::new("PRIVMSG", [":a", "hi"]).encode(),
            Err(EncodeError::InvalidMiddleParam(0))
        );
        assert_eq!(
            Message::new("PRIV MSG", ["x"]).encode(),
            Err(EncodeError::InvalidCommand)
        );
        assert_eq!(
            Message::new("", ["x"]).encode(),
            Err(EncodeError::InvalidCommand)
        );

        let mut bad_tag = Message::new("PING", ["x"]);
        bad_tag.tags = vec![Tag::new("a b", "")];
        assert_eq!(bad_tag.encode(), Err(EncodeError::InvalidTagKey));

        let mut bad_source = Message::new("PING", ["x"]);
        bad_source.source = Some(Source::parse("a b"));
        assert_eq!(bad_source.encode(), Err(EncodeError::InvalidSource));
    }

    #[test]
    fn tag_values_with_line_breaks_are_escaped_not_rejected() {
        let mut msg = Message::new("TAGMSG", ["#a"]);
        msg.tags = vec![Tag::new("+x", "line1\r\nline2")];
        let line = msg.encode().unwrap();
        assert!(!line.contains(['\r', '\n']));
        assert_eq!(parse(&line), msg);
    }

    #[test]
    fn encode_then_parse_round_trips() {
        let lines = [
            "PING x",
            "PRIVMSG #chan :hello there",
            ":irc.example.net 005 alice CASEMAPPING=rfc1459 :are supported by this server",
            r"@a=1;b :alice!a@host NOTICE bob :\o/ hi",
            "TOPIC #chan :",
            ":太郎!t@host PRIVMSG #日本語 :こんにちは 世界",
        ];
        for line in lines {
            assert_eq!(parse(line).encode().unwrap(), line, "for {line:?}");
        }
    }

    #[test]
    fn a_tag_value_cannot_carry_a_nul() {
        // CR and LF are escaped; there is no escape for NUL.
        let mut msg = Message::new("TAGMSG", ["#a"]);
        msg.tags = vec![Tag::new("+x", "a\0b")];
        assert_eq!(msg.encode(), Err(EncodeError::InvalidCharacter));
    }

    // RFC 2812, 2.3.1: params = *14( SPACE middle ) [ SPACE ":" trailing ]
    //                         =/ 14( SPACE middle ) [ SPACE [ ":" ] trailing ]
    #[test]
    fn refuses_more_parameters_than_a_line_may_have() {
        let fifteen: Vec<String> = (0..15).map(|n| n.to_string()).collect();
        assert_eq!(
            Message::new("MODE", fifteen.clone()).encode().unwrap(),
            "MODE 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14"
        );
        let mut sixteen = fifteen;
        sixteen.push("15".to_owned());
        assert_eq!(
            Message::new("MODE", sixteen).encode(),
            Err(EncodeError::TooManyParams)
        );
    }

    #[test]
    fn reads_more_parameters_than_a_line_may_have() {
        // What a server sends is read as it is: the limit is for what we send.
        let line = format!(":srv 005 me{} :are supported", " A=1".repeat(20));
        assert_eq!(Message::parse(&line).unwrap().params.len(), 22);
    }

    /// Marks where each decoded part begins and ends.
    fn bracketed(part: &[u8]) -> String {
        format!("[{}]", String::from_utf8_lossy(part))
    }

    #[test]
    fn bytes_are_cut_into_parts_before_they_are_made_text() {
        let msg = Message::parse_bytes(
            b"@time=1;k=a\\sb :alice!a@host  PRIVMSG #chan  x :hello  there :)\r\n",
            bracketed,
        )
        .unwrap();
        // Tags and the source are each read as a whole, then taken apart.
        assert_eq!(msg.tag("[time"), Some("1"));
        assert_eq!(msg.tag("k"), Some("a b]"));
        assert_eq!(msg.source, Some(Source::parse("[alice!a@host]")));
        assert_eq!(msg.command, "PRIVMSG");
        assert_eq!(msg.params, ["[#chan]", "[x]", "[hello  there :)]"]);
    }

    #[test]
    fn what_a_part_becomes_cannot_move_the_parts_around() {
        // A decoder that turns every part into something with spaces and
        // colons in it changes the words, not how many there are.
        let msg = Message::parse_bytes(b":src KICK #a bob :bye", |_| ": x y".to_owned()).unwrap();
        assert_eq!(msg.command, "KICK");
        assert_eq!(msg.params, [": x y", ": x y", ": x y"]);
    }

    #[test]
    fn parsing_bytes_agrees_with_parsing_text() {
        let lines = [
            "PING x",
            "  :src   MODE   #chan  +o   alice  ",
            ":太郎!t@host PRIVMSG #日本語 :こんにちは 世界",
            r"@a=1;b :alice!a@host NOTICE bob :\o/ hi",
            "TOPIC #chan :",
            "",
            ": PING",
            "PR1V x",
            "@a=b",
        ];
        for line in lines {
            let from_bytes = Message::parse_bytes(line.as_bytes(), |part| {
                String::from_utf8_lossy(part).into_owned()
            });
            assert_eq!(from_bytes, Message::parse(line), "for {line:?}");
        }
    }

    #[test]
    fn bytes_with_forbidden_characters_are_refused() {
        let plain = |part: &[u8]| String::from_utf8_lossy(part).into_owned();
        assert_eq!(
            Message::parse_bytes(b"PING a\0b", plain),
            Err(ParseError::InvalidCharacter)
        );
        assert_eq!(
            Message::parse_bytes(b"PING a\rb", plain),
            Err(ParseError::InvalidCharacter)
        );
        // Also when it is the decoder that brings one in.
        assert_eq!(
            Message::parse_bytes(b"PING a", |_| "a\nQUIT".to_owned()),
            Err(ParseError::InvalidCharacter)
        );
    }
}
