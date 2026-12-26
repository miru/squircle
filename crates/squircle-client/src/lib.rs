//! IRC session logic for Squircle.
//!
//! [`Session`] is a state machine that knows what to say to a server and
//! what the server's answers mean. It does no I/O: you hand it each message
//! you receive, and it hands back the messages to send and the events worth
//! telling the user about. That keeps it independent of the transport and
//! lets every exchange be tested as plain data.
//!
//! This first part covers the start of a session: registration, capability
//! negotiation, SASL authentication and keep-alive.
//!
//! ```
//! use squircle_client::{Config, Event, Session};
//! use squircle_proto::Message;
//!
//! let mut session = Session::new(Config::new("alice"));
//! let hello = session.start();
//! assert_eq!(hello[0].encode().unwrap(), "CAP LS 302");
//!
//! // A server without capability support simply welcomes us.
//! let welcome = Message::parse(":irc.example.net 001 alice :Welcome").unwrap();
//! let actions = session.handle(&welcome);
//! assert_eq!(actions.events, [Event::Registered { nick: "alice".into() }]);
//! ```

mod caps;
mod config;
mod isupport;
mod sasl;
mod session;

pub use config::{Config, SaslPlain};
pub use isupport::Isupport;
pub use session::{Actions, AuthFailure, Event, Session};
