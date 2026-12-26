//! The task that drives one connection.

use std::fmt;
use std::io;
use std::time::Duration;

use squircle_client::{Config, Event, Session};
use squircle_net::encoding::UnmappableError;
use squircle_net::{
    ConnectError, ConnectOptions, Connection, Received, Receiver, Rejected, SendError, Sender,
};
use squircle_proto::{EncodeError, Message};
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::sync::mpsc;
use tokio::time::Instant;

/// How long to wait for the server to close the connection after `QUIT`
/// before closing it ourselves.
const QUIT_GRACE: Duration = Duration::from_secs(5);

/// The stream of events from an engine.
pub type Events = mpsc::UnboundedReceiver<EngineEvent>;

/// Something for the engine to do.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Command {
    /// Send a message to the server.
    ///
    /// Messages are sent as soon as they are taken from the queue, so wait
    /// for [`Event::Registered`] before sending anything but registration
    /// commands.
    Send(Message),
    /// Leave: send `QUIT` with an optional reason and end the connection.
    Quit {
        /// The parting message other users see.
        reason: Option<String>,
    },
}

/// Something the engine reports.
#[derive(Debug)]
pub enum EngineEvent {
    /// The connection is open and registration has begun.
    Connected,
    /// A message arrived. Every well-formed message is reported, including
    /// those the session acted on.
    Received(Message),
    /// The session drew a conclusion from a message. Reported right after
    /// the [`EngineEvent::Received`] for the message that caused it.
    Session(Event),
    /// A line arrived that could not be used. The connection carries on.
    Rejected(Rejected),
    /// A message from a [`Command::Send`] could not be sent. The connection
    /// carries on.
    SendFailed {
        /// The message that was not sent.
        message: Message,
        /// Why.
        failure: SendFailure,
    },
    /// The connection is over. This is always the last event.
    Disconnected(Disconnect),
}

/// Why a message was not sent.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SendFailure {
    /// The message is not well-formed.
    Invalid(EncodeError),
    /// The message has a character the connection's encoding cannot express.
    Unmappable(UnmappableError),
    /// The message is longer than the protocol allows.
    TooLong,
}

impl fmt::Display for SendFailure {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Invalid(error) => write!(f, "invalid message: {error}"),
            Self::Unmappable(error) => error.fmt(f),
            Self::TooLong => f.write_str("message is longer than the protocol allows"),
        }
    }
}

/// Why the connection ended.
#[derive(Debug)]
pub enum Disconnect {
    /// The connection could not be opened.
    ConnectFailed(ConnectError),
    /// We left: a [`Command::Quit`] was carried out, or every [`Handle`] was
    /// dropped.
    Quit,
    /// The server closed the connection.
    ClosedByServer,
    /// The connection broke.
    Io(io::Error),
}

impl fmt::Display for Disconnect {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ConnectFailed(error) => error.fmt(f),
            Self::Quit => f.write_str("disconnected"),
            Self::ClosedByServer => f.write_str("the server closed the connection"),
            Self::Io(error) => write!(f, "the connection broke: {error}"),
        }
    }
}

/// The engine is no longer running, so the command was not accepted.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Stopped;

impl fmt::Display for Stopped {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("the connection has ended")
    }
}

impl std::error::Error for Stopped {}

/// Sends commands to a running engine. Cheap to clone.
///
/// Dropping every handle makes the engine quit.
#[derive(Debug, Clone)]
pub struct Handle {
    commands: mpsc::UnboundedSender<Command>,
}

impl Handle {
    /// Queues a message for sending.
    pub fn send(&self, message: Message) -> Result<(), Stopped> {
        self.command(Command::Send(message))
    }

    /// Asks the engine to leave the server.
    pub fn quit(&self, reason: Option<String>) -> Result<(), Stopped> {
        self.command(Command::Quit { reason })
    }

    /// Queues any command.
    pub fn command(&self, command: Command) -> Result<(), Stopped> {
        self.commands.send(command).map_err(|_| Stopped)
    }
}

/// Connects to a server and runs a session on it, on the current Tokio
/// runtime.
///
/// Returns at once. Progress, including a failure to connect, arrives as
/// events.
pub fn spawn(options: ConnectOptions, config: Config) -> (Handle, Events) {
    let (handle, commands, events_tx, events) = channels();
    tokio::spawn(async move {
        let disconnect = match squircle_net::connect(&options).await {
            Ok(connection) => {
                run(
                    connection.receiver,
                    connection.sender,
                    config,
                    commands,
                    &events_tx,
                )
                .await
            }
            Err(error) => Disconnect::ConnectFailed(error),
        };
        let _ = events_tx.send(EngineEvent::Disconnected(disconnect));
    });
    (handle, events)
}

/// Runs a session on a connection that is already open, on the current
/// Tokio runtime. This is for connections made with a custom TLS
/// configuration.
pub fn spawn_with_connection(connection: Connection, config: Config) -> (Handle, Events) {
    let (handle, commands, events_tx, events) = channels();
    tokio::spawn(async move {
        let disconnect = run(
            connection.receiver,
            connection.sender,
            config,
            commands,
            &events_tx,
        )
        .await;
        let _ = events_tx.send(EngineEvent::Disconnected(disconnect));
    });
    (handle, events)
}

type EventSender = mpsc::UnboundedSender<EngineEvent>;

fn channels() -> (
    Handle,
    mpsc::UnboundedReceiver<Command>,
    EventSender,
    Events,
) {
    let (commands_tx, commands_rx) = mpsc::unbounded_channel();
    let (events_tx, events_rx) = mpsc::unbounded_channel();
    (
        Handle {
            commands: commands_tx,
        },
        commands_rx,
        events_tx,
        events_rx,
    )
}

/// Drives one open connection until it ends, and says why it ended.
async fn run<R, W>(
    mut receiver: Receiver<R>,
    mut sender: Sender<W>,
    config: Config,
    mut commands: mpsc::UnboundedReceiver<Command>,
    events: &EventSender,
) -> Disconnect
where
    R: AsyncRead + Unpin,
    W: AsyncWrite + Unpin,
{
    let _ = events.send(EngineEvent::Connected);
    let mut session = Session::new(config);
    let mut link = Link {
        sender: &mut sender,
        events,
        quit_deadline: None,
    };

    for message in session.start() {
        if let Err(error) = link.send(message).await {
            return Disconnect::Io(error);
        }
    }

    let mut commands_open = true;
    let reason = 'session: loop {
        tokio::select! {
            received = receiver.recv() => match received {
                Ok(Some(Received::Message(message))) => {
                    let actions = session.handle(&message);
                    let _ = events.send(EngineEvent::Received(message));
                    for event in actions.events {
                        let _ = events.send(EngineEvent::Session(event));
                    }
                    for reply in actions.send {
                        if let Err(error) = link.send(reply).await {
                            break 'session Disconnect::Io(error);
                        }
                    }
                }
                Ok(Some(Received::Rejected(rejected))) => {
                    let _ = events.send(EngineEvent::Rejected(rejected));
                }
                Ok(None) if link.quit_deadline.is_some() => break 'session Disconnect::Quit,
                Ok(None) => break 'session Disconnect::ClosedByServer,
                Err(error) => break 'session Disconnect::Io(error),
            },

            command = commands.recv(), if commands_open => {
                let message = match command {
                    Some(Command::Send(message)) => message,
                    Some(Command::Quit { reason }) => Message::new("QUIT", reason),
                    None => {
                        // Nobody can command us any more: leave politely.
                        commands_open = false;
                        Message::new("QUIT", [""; 0])
                    }
                };
                if let Err(error) = link.send(message).await {
                    break 'session Disconnect::Io(error);
                }
            }

            () = wait_until(link.quit_deadline) => break 'session Disconnect::Quit,
        }

        // With nobody listening there is no reason to stay connected.
        if events.is_closed() && link.quit_deadline.is_none() {
            if let Err(error) = link.send(Message::new("QUIT", [""; 0])).await {
                break 'session Disconnect::Io(error);
            }
        }
    };

    let _ = sender.shutdown().await;
    reason
}

/// The sending side as the loop sees it.
struct Link<'a, W> {
    sender: &'a mut Sender<W>,
    events: &'a EventSender,
    /// Set once a `QUIT` has gone out: when to stop waiting for the server.
    quit_deadline: Option<Instant>,
}

impl<W: AsyncWrite + Unpin> Link<'_, W> {
    /// Sends one message. A message that cannot be sent is reported as an
    /// event; only a broken connection is an error.
    async fn send(&mut self, message: Message) -> io::Result<()> {
        let failure = match self.sender.send(&message).await {
            Ok(()) => {
                if message.command == "QUIT" && self.quit_deadline.is_none() {
                    self.quit_deadline = Some(Instant::now() + QUIT_GRACE);
                }
                return Ok(());
            }
            Err(SendError::Io(error)) => return Err(error),
            Err(SendError::Encode(error)) => SendFailure::Invalid(error),
            Err(SendError::Unmappable(error)) => SendFailure::Unmappable(error),
            Err(SendError::TooLong) => SendFailure::TooLong,
        };
        let _ = self
            .events
            .send(EngineEvent::SendFailed { message, failure });
        Ok(())
    }
}

/// Sleeps until the deadline, or forever when there is none.
async fn wait_until(deadline: Option<Instant>) {
    match deadline {
        Some(deadline) => tokio::time::sleep_until(deadline).await,
        None => std::future::pending().await,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use squircle_net::TextEncoding;
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader, DuplexStream, ReadHalf, WriteHalf};
    use tokio::net::TcpListener;

    /// The server's end of an in-memory connection.
    struct FakeServer {
        reader: BufReader<ReadHalf<DuplexStream>>,
        writer: WriteHalf<DuplexStream>,
    }

    impl FakeServer {
        async fn expect(&mut self, expected: &str) {
            let mut line = String::new();
            self.reader.read_line(&mut line).await.unwrap();
            assert_eq!(line.trim_end_matches("\r\n"), expected);
        }

        async fn say(&mut self, line: &str) {
            self.writer
                .write_all(format!("{line}\r\n").as_bytes())
                .await
                .unwrap();
        }

        /// Reads the opening lines and welcomes the client.
        async fn register(&mut self) {
            self.expect("CAP LS 302").await;
            self.expect("NICK alice").await;
            self.expect("USER alice 0 * alice").await;
            self.say(":srv 001 alice :Welcome").await;
        }
    }

    /// Starts an engine wired to a fake server.
    fn start() -> (Handle, Events, FakeServer) {
        let (client_side, server_side) = tokio::io::duplex(4096);
        let (client_read, client_write) = tokio::io::split(client_side);
        let (server_read, server_write) = tokio::io::split(server_side);
        let encoding = TextEncoding::utf8();

        let (handle, commands, events_tx, events) = channels();
        tokio::spawn(async move {
            let receiver = Receiver::new(client_read, encoding);
            let sender = Sender::new(client_write, encoding);
            let disconnect =
                run(receiver, sender, Config::new("alice"), commands, &events_tx).await;
            let _ = events_tx.send(EngineEvent::Disconnected(disconnect));
        });

        let server = FakeServer {
            reader: BufReader::new(server_read),
            writer: server_write,
        };
        (handle, events, server)
    }

    async fn next(events: &mut Events) -> EngineEvent {
        tokio::time::timeout(Duration::from_secs(30), events.recv())
            .await
            .expect("timed out waiting for an event")
            .expect("event stream ended early")
    }

    /// Skips the events of a normal registration.
    async fn registered(events: &mut Events) {
        assert!(matches!(next(events).await, EngineEvent::Connected));
        assert!(matches!(next(events).await, EngineEvent::Received(_)));
        assert!(matches!(
            next(events).await,
            EngineEvent::Session(Event::Registered { .. })
        ));
    }

    #[tokio::test]
    async fn registers_and_reports_in_order() {
        let (_handle, mut events, mut server) = start();
        server.register().await;

        assert!(matches!(next(&mut events).await, EngineEvent::Connected));
        match next(&mut events).await {
            EngineEvent::Received(message) => assert_eq!(message.command, "001"),
            other => panic!("unexpected {other:?}"),
        }
        match next(&mut events).await {
            EngineEvent::Session(Event::Registered { nick }) => assert_eq!(nick, "alice"),
            other => panic!("unexpected {other:?}"),
        }
    }

    #[tokio::test]
    async fn answers_pings_by_itself() {
        let (_handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        server.say("PING :token").await;
        server.expect("PONG token").await;
    }

    #[tokio::test]
    async fn sends_commands_and_reports_unsendable_ones() {
        let (handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        let injected = Message::new("PRIVMSG", ["#a", "hi\r\nQUIT"]);
        handle.send(injected.clone()).unwrap();
        handle
            .send(Message::new("PRIVMSG", ["#a", "hello there"]))
            .unwrap();

        // Only the valid message reaches the server.
        server.expect("PRIVMSG #a :hello there").await;
        match next(&mut events).await {
            EngineEvent::SendFailed { message, failure } => {
                assert_eq!(message, injected);
                assert!(matches!(failure, SendFailure::Invalid(_)));
            }
            other => panic!("unexpected {other:?}"),
        }
    }

    #[tokio::test]
    async fn reports_unusable_lines_and_carries_on() {
        let (_handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        server.say("B4D line").await;
        server.say("PING :still-here").await;
        assert!(matches!(
            next(&mut events).await,
            EngineEvent::Rejected(Rejected::Malformed { .. })
        ));
        server.expect("PONG still-here").await;
    }

    #[tokio::test]
    async fn quits_on_command() {
        let (handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        handle.quit(Some("good night".into())).unwrap();
        server.expect("QUIT :good night").await;
        drop(server);

        assert!(matches!(
            next(&mut events).await,
            EngineEvent::Disconnected(Disconnect::Quit)
        ));
        assert!(events.recv().await.is_none());
        assert_eq!(handle.send(Message::new("PING", ["x"])), Err(Stopped));
    }

    #[tokio::test(start_paused = true)]
    async fn stops_waiting_when_the_server_ignores_quit() {
        let (handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        handle.quit(None).unwrap();
        server.expect("QUIT").await;
        // The server keeps the connection open; the paused clock jumps
        // ahead to the grace period's end.
        assert!(matches!(
            next(&mut events).await,
            EngineEvent::Disconnected(Disconnect::Quit)
        ));
        drop(server);
    }

    #[tokio::test]
    async fn quits_when_every_handle_is_dropped() {
        let (handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        drop(handle);
        server.expect("QUIT").await;
        drop(server);
        assert!(matches!(
            next(&mut events).await,
            EngineEvent::Disconnected(Disconnect::Quit)
        ));
    }

    #[tokio::test]
    async fn quits_when_nobody_listens_for_events() {
        let (_handle, events, mut server) = start();
        server.register().await;
        drop(events);

        // The next thing the engine does notices the missing listener.
        // Whether that is the welcome or the ping depends on timing, so
        // the two replies can come in either order.
        server.say("PING :x").await;
        let mut lines = Vec::new();
        for _ in 0..2 {
            let mut line = String::new();
            server.reader.read_line(&mut line).await.unwrap();
            lines.push(line);
        }
        lines.sort();
        assert_eq!(lines, ["PONG x\r\n", "QUIT\r\n"]);
    }

    #[tokio::test]
    async fn reports_when_the_server_closes_the_connection() {
        let (_handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        server.say("ERROR :Closing Link").await;
        drop(server);

        assert!(matches!(next(&mut events).await, EngineEvent::Received(_)));
        assert!(matches!(
            next(&mut events).await,
            EngineEvent::Session(Event::ServerError(_))
        ));
        assert!(matches!(
            next(&mut events).await,
            EngineEvent::Disconnected(Disconnect::ClosedByServer)
        ));
    }

    #[tokio::test]
    async fn spawn_connects_over_tcp() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.unwrap();
            let mut tcp = BufReader::new(tcp);
            let mut line = String::new();
            tcp.read_line(&mut line).await.unwrap();
            assert_eq!(line, "CAP LS 302\r\n");
            tcp.write_all(b":srv 001 alice :Welcome\r\n").await.unwrap();
            line.clear();
            while tcp.read_line(&mut line).await.unwrap() > 0 {
                if line.starts_with("QUIT") {
                    break;
                }
                line.clear();
            }
        });

        let options = ConnectOptions {
            port,
            ..ConnectOptions::plaintext("127.0.0.1")
        };
        let (handle, mut events) = spawn(options, Config::new("alice"));
        registered(&mut events).await;
        handle.quit(None).unwrap();
        assert!(matches!(
            next(&mut events).await,
            EngineEvent::Disconnected(Disconnect::Quit)
        ));
        server.await.unwrap();
    }

    #[tokio::test]
    async fn spawn_reports_a_failed_connection() {
        // Bind and drop to get a port nothing listens on.
        let listener = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
        let port = listener.local_addr().unwrap().port();
        drop(listener);

        let options = ConnectOptions {
            port,
            ..ConnectOptions::plaintext("127.0.0.1")
        };
        let (_handle, mut events) = spawn(options, Config::new("alice"));
        assert!(matches!(
            next(&mut events).await,
            EngineEvent::Disconnected(Disconnect::ConnectFailed(_))
        ));
        assert!(events.recv().await.is_none());
    }
}
