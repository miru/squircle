//! Network transport for Squircle.
//!
//! This crate moves [`squircle_proto::Message`]s over a byte stream. It is
//! built from three independent parts, each usable and testable on its own:
//!
//! - [`framing`] cuts a byte stream into lines. No I/O.
//! - [`encoding`] converts between bytes and text, including legacy
//!   encodings such as ISO-2022-JP. No I/O.
//! - [`Receiver`] and [`Sender`] combine the two over any async stream, and
//!   [`connect`] opens that stream over TCP, with or without TLS.
//!
//! The crate knows nothing about IRC beyond the wire format: registration,
//! capability negotiation and reconnection policy belong to the layer above.

pub mod encoding;
pub mod framing;

mod connect;
mod link;
mod split;

pub use connect::{
    BoxedReader, BoxedWriter, ConnectError, ConnectOptions, Connection, Security, connect,
    connect_with_tls_config,
};
pub use encoding::TextEncoding;
pub use link::{Received, Receiver, Rejected, SendError, Sender};
pub use split::split_text;

/// The TLS library, re-exported for callers of [`connect_with_tls_config`].
pub use rustls;
