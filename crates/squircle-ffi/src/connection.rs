//! The connection object the user interface holds.

use std::fmt;
use std::sync::{Arc, OnceLock};

use squircle_engine::{Events, Handle};
use squircle_net::TextEncoding;
use squircle_proto::Message;
use tokio::runtime::Runtime;

use crate::types::{ConnectionEvent, ConnectionSettings, IrcMessage};

/// Receives everything that happens on a connection.
///
/// Events arrive one at a time, in order, on a background thread that
/// belongs to the connection. A user interface should hand them over to its
/// main thread and return quickly.
#[uniffi::export(foreign)]
pub trait IrcConnectionListener: Send + Sync {
    /// Called for each event. The last one is always
    /// [`ConnectionEvent::Disconnected`].
    fn on_event(&self, event: ConnectionEvent);
}

/// Why a call on a connection failed.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum ConnectionError {
    /// The settings cannot be used.
    InvalidSettings {
        /// What is wrong, in English.
        description: String,
    },
    /// The text is not a valid IRC message.
    InvalidMessage {
        /// What is wrong, in English.
        description: String,
    },
    /// The connection has already ended.
    Disconnected,
}

impl fmt::Display for ConnectionError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidSettings { description } => write!(f, "invalid settings: {description}"),
            Self::InvalidMessage { description } => write!(f, "invalid message: {description}"),
            Self::Disconnected => f.write_str("the connection has ended"),
        }
    }
}

impl std::error::Error for ConnectionError {}

/// One connection to an IRC server.
///
/// When the settings ask for it, the connection looks after itself: it
/// connects again after a loss, reporting [`ConnectionEvent::ConnectionLost`]
/// and [`ConnectionEvent::Reconnecting`] on the way. Once it has reported
/// [`ConnectionEvent::Disconnected`] it is finished: open a new one to
/// connect again.
///
/// The listener is kept alive until the connection has ended. If the
/// listener in turn keeps this object alive, call [`IrcConnection::quit`]
/// to end the connection; otherwise simply letting go of this object ends
/// it.
#[derive(Debug, uniffi::Object)]
pub struct IrcConnection {
    handle: Handle,
    encoding: TextEncoding,
}

#[uniffi::export]
impl IrcConnection {
    /// Starts connecting and returns at once. Progress, including a failure
    /// to connect, is reported to the listener.
    #[uniffi::constructor]
    pub fn open(
        settings: ConnectionSettings,
        listener: Arc<dyn IrcConnectionListener>,
    ) -> Result<Arc<Self>, ConnectionError> {
        let policy = settings.policy();
        let (options, config) = settings
            .into_parts()
            .map_err(|description| ConnectionError::InvalidSettings { description })?;

        let encoding = options.encoding;
        let (handle, events) = {
            let _runtime = runtime().enter();
            squircle_engine::spawn_with_policy(options, config, policy)
        };
        deliver(events, listener);
        Ok(Arc::new(Self { handle, encoding }))
    }

    /// Queues a message for sending. Wait for
    /// [`ConnectionEvent::Registered`] before sending ordinary commands.
    ///
    /// A message that turns out to be unsendable is reported later as
    /// [`ConnectionEvent::SendFailed`]. That includes a message queued
    /// while the connection is waiting to connect again.
    pub fn send(&self, message: IrcMessage) -> Result<(), ConnectionError> {
        self.handle
            .send(message.into())
            .map_err(|_| ConnectionError::Disconnected)
    }

    /// Queues a message written as a raw IRC line, such as
    /// `PRIVMSG #channel :hello`.
    pub fn send_raw(&self, line: String) -> Result<(), ConnectionError> {
        let message = Message::parse(&line).map_err(|error| ConnectionError::InvalidMessage {
            description: error.to_string(),
        })?;
        self.handle
            .send(message)
            .map_err(|_| ConnectionError::Disconnected)
    }

    /// Cuts text into pieces that each fit in one `PRIVMSG` to `target`,
    /// in order. Text that fits comes back as the only piece, and so does
    /// text that cannot be sent at all: sending it says why.
    ///
    /// The pieces fit as others receive them, with our name in front, in
    /// the encoding this connection sends in. `nick` is our nickname.
    /// `is_action` says that each piece will be sent as an action
    /// (`/me`), which takes some room of its own.
    pub fn split_text(
        &self,
        text: String,
        target: String,
        nick: String,
        is_action: bool,
    ) -> Vec<String> {
        squircle_net::split_text(&text, &target, &nick, is_action, self.encoding)
    }

    /// Leaves the server, with an optional parting message, and stops any
    /// reconnecting. Does nothing when the connection has already ended.
    pub fn quit(&self, reason: Option<String>) {
        let _ = self.handle.quit(reason);
    }
}

/// Passes events to the listener on a thread of their own, so that the
/// listener's work is not done on the network side's thread.
///
/// A listener that is slow to return does hold the connection up in the
/// end: the engine keeps a limited number of events for it, and reads no
/// more from the server while that many wait.
fn deliver(mut events: Events, listener: Arc<dyn IrcConnectionListener>) {
    let spawned = std::thread::Builder::new()
        .name("squircle-events".to_owned())
        .spawn(move || {
            while let Some(event) = events.blocking_recv() {
                if let Some(event) = ConnectionEvent::from_engine(event) {
                    listener.on_event(event);
                }
            }
        });
    // If the system cannot start a thread, the event receiver is dropped
    // here and the engine quits by itself; there is nobody to tell.
    drop(spawned);
}

/// The background runtime shared by all connections.
fn runtime() -> &'static Runtime {
    static RUNTIME: OnceLock<Runtime> = OnceLock::new();
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(1)
            .thread_name("squircle-net")
            .enable_all()
            .build()
            .expect("the operating system refused to start the network thread")
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::types::DisconnectReason;
    use std::io::{BufRead, BufReader, Write};
    use std::net::TcpListener;
    use std::sync::mpsc;
    use std::time::Duration;

    /// Forwards events to a channel the test can read.
    struct Collector(std::sync::Mutex<mpsc::Sender<ConnectionEvent>>);

    impl IrcConnectionListener for Collector {
        fn on_event(&self, event: ConnectionEvent) {
            let _ = self.0.lock().unwrap().send(event);
        }
    }

    fn collector() -> (
        Arc<dyn IrcConnectionListener>,
        mpsc::Receiver<ConnectionEvent>,
    ) {
        let (sender, receiver) = mpsc::channel();
        (Arc::new(Collector(std::sync::Mutex::new(sender))), receiver)
    }

    fn settings(port: u16) -> ConnectionSettings {
        ConnectionSettings {
            host: "127.0.0.1".into(),
            port,
            use_tls: false,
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

    fn next(events: &mpsc::Receiver<ConnectionEvent>) -> ConnectionEvent {
        events
            .recv_timeout(Duration::from_secs(30))
            .expect("timed out waiting for an event")
    }

    /// Called from ordinary threads, the way a user interface would.
    #[test]
    fn connects_talks_and_quits() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (stream, _) = listener.accept().unwrap();
            let mut writer = stream.try_clone().unwrap();
            let mut lines = BufReader::new(stream).lines().map(Result::unwrap);
            assert_eq!(lines.next().unwrap(), "CAP LS 302");
            assert_eq!(lines.next().unwrap(), "NICK alice");
            assert_eq!(lines.next().unwrap(), "USER alice 0 * alice");
            writer.write_all(b":srv 001 alice :Welcome\r\n").unwrap();
            assert_eq!(lines.next().unwrap(), "JOIN #rust");
            assert_eq!(lines.next().unwrap(), "PRIVMSG #rust :hello there");
            assert_eq!(lines.next().unwrap(), "QUIT :good night");
        });

        let (listener, events) = collector();
        let connection = IrcConnection::open(settings(port), listener).unwrap();

        assert_eq!(next(&events), ConnectionEvent::Connected);
        match next(&events) {
            ConnectionEvent::Received { message } => assert_eq!(message.command, "001"),
            other => panic!("unexpected {other:?}"),
        }
        assert_eq!(
            next(&events),
            ConnectionEvent::Registered {
                nick: "alice".into()
            }
        );

        connection.send_raw("JOIN #rust".into()).unwrap();
        connection
            .send(IrcMessage {
                tags: vec![],
                source: None,
                command: "privmsg".into(),
                params: vec!["#rust".into(), "hello there".into()],
            })
            .unwrap();
        connection.quit(Some("good night".into()));

        server.join().unwrap();
        match next(&events) {
            ConnectionEvent::Disconnected { reason, .. } => {
                assert_eq!(reason, DisconnectReason::Quit)
            }
            other => panic!("unexpected {other:?}"),
        }
        assert_eq!(
            connection.send_raw("PING :x".into()),
            Err(ConnectionError::Disconnected)
        );
    }

    #[test]
    fn reports_a_failed_connection_as_an_event() {
        // Bind and drop to get a port nothing listens on.
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        drop(listener);

        let (listener, events) = collector();
        let _connection = IrcConnection::open(settings(port), listener).unwrap();
        match next(&events) {
            ConnectionEvent::Disconnected {
                reason,
                description,
            } => {
                assert_eq!(reason, DisconnectReason::ConnectFailed);
                assert!(!description.is_empty());
            }
            other => panic!("unexpected {other:?}"),
        }
    }

    #[test]
    fn a_connection_asked_to_reconnect_says_when_it_will_try_again() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (stream, _) = listener.accept().unwrap();
            let mut writer = stream.try_clone().unwrap();
            let mut lines = BufReader::new(stream).lines().map(Result::unwrap);
            assert_eq!(lines.next().unwrap(), "CAP LS 302");
            assert_eq!(lines.next().unwrap(), "NICK alice");
            assert_eq!(lines.next().unwrap(), "USER alice 0 * alice");
            writer.write_all(b":srv 001 alice :Welcome\r\n").unwrap();
            // Hang up, the way a restarting server does.
        });

        let (listener, events) = collector();
        let persistent = ConnectionSettings {
            reconnect: true,
            ..settings(port)
        };
        let connection = IrcConnection::open(persistent, listener).unwrap();
        server.join().unwrap();

        loop {
            match next(&events) {
                ConnectionEvent::ConnectionLost {
                    reason,
                    retry_in_seconds,
                    ..
                } => {
                    assert_eq!(reason, DisconnectReason::ClosedByServer);
                    assert_eq!(retry_in_seconds, 5);
                    break;
                }
                ConnectionEvent::Disconnected { description, .. } => {
                    panic!("gave up: {description}")
                }
                _ => {}
            }
        }

        // Leaving ends the wait, and there is no further attempt.
        connection.quit(None);
        match next(&events) {
            ConnectionEvent::Disconnected { reason, .. } => {
                assert_eq!(reason, DisconnectReason::Quit)
            }
            other => panic!("unexpected {other:?}"),
        }
    }

    /// The whole way round over a real socket. Takes as long as the first
    /// wait before reconnecting, a few seconds.
    #[test]
    fn comes_back_after_a_loss_and_rejoins_its_channel() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            for visit in 1..=2 {
                let (stream, _) = listener.accept().unwrap();
                let mut writer = stream.try_clone().unwrap();
                let mut lines = BufReader::new(stream).lines().map(Result::unwrap);
                assert_eq!(lines.next().unwrap(), "CAP LS 302");
                assert_eq!(lines.next().unwrap(), "NICK alice");
                assert_eq!(lines.next().unwrap(), "USER alice 0 * alice");
                writer.write_all(b":srv 001 alice :Welcome\r\n").unwrap();
                // The first time the client asks; the second time the core
                // does, without being asked.
                assert_eq!(lines.next().unwrap(), "JOIN #rust");
                writer.write_all(b":alice!a@host JOIN #rust\r\n").unwrap();
                if visit == 2 {
                    assert_eq!(lines.next().unwrap(), "QUIT");
                }
                // Otherwise hang up, the way a restarting server does.
            }
        });

        let (listener, events) = collector();
        let persistent = ConnectionSettings {
            reconnect: true,
            ..settings(port)
        };
        let connection = IrcConnection::open(persistent, listener).unwrap();

        let mut story = Vec::new();
        loop {
            let event = next(&events);
            match &event {
                ConnectionEvent::Received { .. } => continue,
                ConnectionEvent::Registered { .. } if story.len() == 1 => {
                    connection.send_raw("JOIN #rust".into()).unwrap();
                }
                ConnectionEvent::ChannelJoined { .. } if story.len() > 3 => {
                    connection.quit(None);
                }
                _ => {}
            }
            let last = matches!(event, ConnectionEvent::Disconnected { .. });
            story.push(event);
            if last {
                break;
            }
        }
        server.join().unwrap();

        let registered = ConnectionEvent::Registered {
            nick: "alice".into(),
        };
        let joined = ConnectionEvent::ChannelJoined {
            channel: "#rust".into(),
        };
        assert_eq!(
            story,
            [
                ConnectionEvent::Connected,
                registered.clone(),
                joined.clone(),
                ConnectionEvent::ConnectionLost {
                    reason: DisconnectReason::ClosedByServer,
                    description: "the server closed the connection".into(),
                    retry_in_seconds: 5,
                },
                ConnectionEvent::Reconnecting,
                ConnectionEvent::Connected,
                registered,
                joined,
                ConnectionEvent::Disconnected {
                    reason: DisconnectReason::Quit,
                    description: "disconnected".into(),
                },
            ]
        );
    }

    #[test]
    fn refuses_bad_settings_and_bad_lines() {
        let (listener, _events) = collector();
        let bad = ConnectionSettings {
            nick: String::new(),
            ..settings(1)
        };
        assert!(matches!(
            IrcConnection::open(bad, listener),
            Err(ConnectionError::InvalidSettings { .. })
        ));

        let server = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let (listener, _events) = collector();
        let connection =
            IrcConnection::open(settings(server.local_addr().unwrap().port()), listener).unwrap();
        assert!(matches!(
            connection.send_raw("B4D line".into()),
            Err(ConnectionError::InvalidMessage { .. })
        ));
    }

    #[test]
    fn letting_go_of_the_connection_ends_it() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (stream, _) = listener.accept().unwrap();
            // Read until the parting line, then hang up like a real server.
            let said_quit = BufReader::new(stream)
                .lines()
                .map(Result::unwrap)
                .any(|line| line == "QUIT");
            assert!(said_quit);
        });

        let (listener, events) = collector();
        let connection = IrcConnection::open(settings(port), listener).unwrap();
        assert_eq!(next(&events), ConnectionEvent::Connected);
        drop(connection);

        server.join().unwrap();
        loop {
            if let ConnectionEvent::Disconnected { reason, .. } = next(&events) {
                assert_eq!(reason, DisconnectReason::Quit);
                break;
            }
        }
    }

    #[test]
    fn long_text_is_cut_for_the_encoding_of_the_connection() {
        let text = "あ".repeat(300);
        let cut = |encoding: Option<&str>| {
            let mut settings = settings(1);
            settings.send_encoding = encoding.map(str::to_owned);
            let connection = IrcConnection::open(settings, collector().0).unwrap();
            connection.split_text(text.clone(), "#rust".into(), "alice".into(), false)
        };
        let utf8 = cut(None);
        let jis = cut(Some("iso-2022-jp"));
        assert_eq!(utf8.concat(), text);
        assert_eq!(jis.concat(), text);
        // Three bytes a character against two.
        assert_eq!((utf8.len(), jis.len()), (3, 2));
    }
}
