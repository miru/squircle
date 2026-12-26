//! Runs a Squircle IRC session.
//!
//! The other crates are deliberately passive: `squircle-net` moves messages
//! and `squircle-client` decides what they mean. This crate is the part that
//! runs. It opens the connection, feeds received messages to the session,
//! sends what the session asks for, and presents the result as two queues:
//! [`Command`]s in, [`EngineEvent`]s out. A user interface needs nothing
//! else to drive a connection.
//!
//! One engine serves one connection. When it ends, for any reason, the last
//! event is [`EngineEvent::Disconnected`]; reconnecting means spawning a new
//! engine.

mod engine;

pub use engine::{
    Command, Disconnect, EngineEvent, Events, Handle, SendFailure, Stopped, spawn,
    spawn_with_connection,
};
