//! IRC wire format for Squircle.
//!
//! This crate turns one line of text into a [`Message`] and back. It does no
//! I/O and has no dependencies, so every other module can build on it and it
//! can be tested in isolation.
//!
//! Lines are handled as `&str`. Turning bytes from the network into text
//! (UTF-8, or a legacy encoding such as ISO-2022-JP) is the transport's job
//! and happens before parsing.
//!
//! ```
//! use squircle_proto::Message;
//!
//! let msg = Message::parse(":alice!a@example.org PRIVMSG #rust :hello there").unwrap();
//! assert_eq!(msg.command, "PRIVMSG");
//! assert_eq!(msg.params, ["#rust", "hello there"]);
//! assert_eq!(msg.source.unwrap().name, "alice");
//! ```

mod casemap;
mod message;
mod source;
mod tag;

pub use casemap::CaseMapping;
pub use message::{EncodeError, Message, ParseError};
pub use source::Source;
pub use tag::Tag;

/// Maximum length in bytes of a message without its tags, including the
/// trailing CR LF.
pub const MAX_MESSAGE_BYTES: usize = 512;

/// Maximum number of parameters in a message we send: fourteen and one
/// more that may hold spaces (RFC 2812, section 2.3.1). Messages from a
/// server are read however many they have.
pub const MAX_PARAMS: usize = 15;

/// Maximum length in bytes of the tag section, including the leading `@` and
/// the trailing space.
pub const MAX_TAGS_BYTES: usize = 8191;

/// Maximum length in bytes of the tag data a client may send, not counting
/// the leading `@` and the trailing space.
pub const MAX_CLIENT_TAG_DATA_BYTES: usize = 4094;
