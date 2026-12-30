//! The API that Squircle's native user interfaces call.
//!
//! Everything here is exported with UniFFI, which generates the matching
//! Swift (and later C#) code. The crate holds no IRC logic of its own: it
//! translates between the engine's Rust types and plain data that can cross
//! the language boundary, and it owns the background threads so that the
//! user interface never has to think about an async runtime.
//!
//! The shape is deliberately small. [`IrcConnection::open`] starts a
//! connection and returns at once; everything that happens afterwards
//! reaches the [`IrcConnectionListener`] as a [`ConnectionEvent`].

mod connection;
mod types;

pub use connection::{ConnectionError, IrcConnection, IrcConnectionListener};
pub use types::{
    Account, AuthFailureReason, ConnectionEvent, ConnectionSettings, DisconnectReason, IrcMessage,
    IrcSource, IrcTag, NameCase,
};

uniffi::setup_scaffolding!();
