//! Runs a Squircle IRC session.
//!
//! The other crates are deliberately passive: `squircle-net` moves messages
//! and `squircle-client` decides what they mean. This crate is the part that
//! runs. It opens the connection, feeds received messages to the session,
//! sends what the session asks for, and presents the result as two queues:
//! [`Command`]s in, [`EngineEvent`]s out. A user interface needs nothing
//! else to drive a connection.
//!
//! An engine looks after its connection according to a [`Policy`]. It
//! notices a connection that has died silently, and, when asked to, it
//! connects again after a loss and goes back into the channels it was in:
//! [`EngineEvent::Lost`] and [`EngineEvent::Reconnecting`] tell the story.
//! When the engine is finished, for any reason, the last event is
//! [`EngineEvent::Disconnected`].

mod engine;

pub use engine::{
    Command, Disconnect, EngineEvent, Events, Handle, KeepAlive, Policy, Reconnect, SendFailure,
    Stopped, spawn, spawn_with_connection, spawn_with_policy,
};
