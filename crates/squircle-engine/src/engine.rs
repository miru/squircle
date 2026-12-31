//! The task that drives one connection.

use std::collections::VecDeque;
use std::fmt;
use std::future::Future;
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

/// What the engine asks a silent server, to learn whether it is still there.
const KEEP_ALIVE_TOKEN: &str = "squircle";

/// How an engine looks after its connection.
///
/// The default checks that the connection is alive and does not connect
/// again when it ends.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Policy {
    /// How a dead connection is noticed.
    pub keep_alive: KeepAlive,
    /// How to connect again after the connection is lost. `None` means the
    /// engine ends with its first connection.
    pub reconnect: Option<Reconnect>,
}

/// How a dead connection is noticed.
///
/// A connection can die without the system saying so: a laptop sleeps, a
/// network changes, a router forgets the connection. Then nothing arrives
/// and nothing fails. So after a silence the engine asks the server to
/// answer, and treats a further silence as a lost connection.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct KeepAlive {
    /// How long the server may be silent before it is asked to answer.
    pub idle: Duration,
    /// How long the answer may take.
    pub timeout: Duration,
}

impl Default for KeepAlive {
    fn default() -> Self {
        Self {
            idle: Duration::from_secs(90),
            timeout: Duration::from_secs(60),
        }
    }
}

/// How to connect again after the connection is lost.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Reconnect {
    /// The wait before the first new attempt. Each failure doubles it.
    pub first_delay: Duration,
    /// The longest the wait becomes.
    pub longest_delay: Duration,
    /// A session that stayed registered this long is taken to be working:
    /// the wait after it starts over from `first_delay`.
    pub steady_after: Duration,
    /// How many times in a row the server may close the connection before
    /// welcoming us, before the engine stops trying. A wrong password looks
    /// like this, and repeating it forever helps nobody.
    pub refusals: u32,
}

impl Default for Reconnect {
    fn default() -> Self {
        Self {
            first_delay: Duration::from_secs(5),
            longest_delay: Duration::from_secs(300),
            steady_after: Duration::from_secs(60),
            refusals: 3,
        }
    }
}

/// How many events wait to be taken before the engine stops to wait for
/// its listener.
const EVENTS_QUEUED: usize = 256;

/// How many messages may wait for their turn to be sent.
const MESSAGES_WAITING: usize = 200;

/// How many pending channels are tracked for automatic rejoin.
const MAX_PENDING_CHANNELS: usize = 1_000;

/// The stream of events from an engine.
///
/// It holds a limited number of events. While it is full the engine does
/// nothing else: it reads no more from the server, which is thereby made to
/// wait, so that a server that talks faster than its listener takes events
/// cannot fill the memory. Take the events promptly; an engine whose events
/// are not taken for long is in the end given up by its server.
pub type Events = mpsc::Receiver<EngineEvent>;

/// Something for the engine to do.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Command {
    /// Send a message to the server.
    ///
    /// Messages go out in the order they came, as fast as a server puts up
    /// with: a few at once, and then one every two seconds. When too many
    /// are waiting, or the connection ends before their turn comes, they
    /// come back as [`EngineEvent::SendFailed`]. A `QUIT` does not wait.
    ///
    /// They are not held back until the server has welcomed us, so wait
    /// for [`Event::Registered`] before sending anything but registration
    /// commands. While a connection attempt is under way they are held and
    /// sent once it succeeds. While the engine waits to try again there is
    /// nowhere to send them: they come back as [`EngineEvent::SendFailed`].
    Send(Message),
    /// Leave: send `QUIT` with an optional reason and end the connection.
    /// Without a connection the engine simply ends, and tries no more.
    Quit {
        /// The parting message other users see.
        reason: Option<String>,
    },
}

/// Something the engine reports.
#[derive(Debug)]
pub enum EngineEvent {
    /// The connection is open and registration has begun. An engine that
    /// connects again reports this for every connection.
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
    /// The connection ended, or could not be opened, and the engine will
    /// try again. Only an engine with a [`Reconnect`] policy reports this.
    /// Everything known about channels is out of date from here on.
    Lost {
        /// Why the connection ended.
        disconnect: Disconnect,
        /// How long the engine waits before it tries again.
        retry_in: Duration,
    },
    /// The wait is over and a new connection is being opened. Followed by
    /// [`EngineEvent::Connected`] or another [`EngineEvent::Lost`].
    Reconnecting,
    /// The engine is finished and will not connect again. This is always
    /// the last event.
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
    /// There is no connection at the moment.
    NotConnected,
    /// Too many messages are waiting for their turn already.
    TooMany,
}

impl fmt::Display for SendFailure {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Invalid(error) => write!(f, "invalid message: {error}"),
            Self::Unmappable(error) => error.fmt(f),
            Self::TooLong => f.write_str("message is longer than the protocol allows"),
            Self::NotConnected => f.write_str("not connected"),
            Self::TooMany => f.write_str("too many messages are waiting to be sent"),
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
    /// The server stopped answering.
    TimedOut,
}

impl fmt::Display for Disconnect {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ConnectFailed(error) => error.fmt(f),
            Self::Quit => f.write_str("disconnected"),
            Self::ClosedByServer => f.write_str("the server closed the connection"),
            Self::Io(error) => write!(f, "the connection broke: {error}"),
            Self::TimedOut => f.write_str("the server stopped answering"),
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
/// runtime. The engine ends when the connection does.
///
/// Returns at once. Progress, including a failure to connect, arrives as
/// events.
pub fn spawn(options: ConnectOptions, config: Config) -> (Handle, Events) {
    spawn_with_policy(options, config, Policy::default())
}

/// Like [`spawn`], with a say in how the connection is looked after: with a
/// [`Reconnect`] policy the engine connects again whenever the connection
/// is lost, and goes back into the channels it was in.
pub fn spawn_with_policy(
    options: ConnectOptions,
    config: Config,
    policy: Policy,
) -> (Handle, Events) {
    let (handle, commands, events_tx, events) = channels();
    let connect = move || {
        let options = options.clone();
        async move {
            let connection = squircle_net::connect(&options).await?;
            Ok((connection.receiver, connection.sender))
        }
    };
    tokio::spawn(supervise(connect, config, policy, commands, events_tx));
    (handle, events)
}

/// Runs a session on a connection that is already open, on the current
/// Tokio runtime. This is for connections made with a custom TLS
/// configuration. The engine ends when the connection does.
pub fn spawn_with_connection(connection: Connection, config: Config) -> (Handle, Events) {
    let (handle, mut commands, events_tx, events) = channels();
    tokio::spawn(async move {
        let ended = run(
            connection.receiver,
            connection.sender,
            config,
            &mut commands,
            &events_tx,
            Start::default(),
        )
        .await;
        let _ = events_tx
            .send(EngineEvent::Disconnected(ended.disconnect))
            .await;
    });
    (handle, events)
}

type EventSender = mpsc::Sender<EngineEvent>;

fn channels() -> (
    Handle,
    mpsc::UnboundedReceiver<Command>,
    EventSender,
    Events,
) {
    let (commands_tx, commands_rx) = mpsc::unbounded_channel();
    let (events_tx, events_rx) = mpsc::channel(EVENTS_QUEUED);
    (
        Handle {
            commands: commands_tx,
        },
        commands_rx,
        events_tx,
        events_rx,
    )
}

/// Runs connections one after another for as long as the policy says.
///
/// `connect` opens a connection each time it is called, so that tests can
/// supply connections that never touch the network.
async fn supervise<C, F, R, W>(
    mut connect: C,
    config: Config,
    policy: Policy,
    mut commands: mpsc::UnboundedReceiver<Command>,
    events: EventSender,
) where
    C: FnMut() -> F,
    F: Future<Output = Result<(Receiver<R>, Sender<W>), ConnectError>>,
    R: AsyncRead + Unpin,
    W: AsyncWrite + Unpin,
{
    let mut rejoin = Vec::new();
    let mut next_delay = policy.reconnect.map(|reconnect| reconnect.first_delay);
    let mut refusals = 0;

    let last = 'engine: loop {
        // Open a connection. What is asked to be sent meanwhile is held.
        let mut held = Vec::new();
        let opened = {
            let attempt = connect();
            tokio::pin!(attempt);
            loop {
                tokio::select! {
                    result = &mut attempt => break result,
                    command = commands.recv() => match command {
                        Some(Command::Send(message)) => {
                            if held.len() < MESSAGES_WAITING {
                                held.push(message);
                            } else {
                                let _ = events
                                    .send(EngineEvent::SendFailed {
                                        message: redact_for_event(message),
                                        failure: SendFailure::TooMany,
                                    })
                                    .await;
                            }
                        }
                        Some(Command::Quit { .. }) | None => break 'engine Disconnect::Quit,
                    },
                    () = events.closed() => break 'engine Disconnect::Quit,
                }
            }
        };

        let (disconnect, registered_for) = match opened {
            Ok((receiver, sender)) => {
                let start = Start {
                    keep_alive: policy.keep_alive,
                    rejoin: std::mem::take(&mut rejoin),
                    held,
                };
                let ended = run(
                    receiver,
                    sender,
                    config.clone(),
                    &mut commands,
                    &events,
                    start,
                )
                .await;
                rejoin = ended.channels;
                (ended.disconnect, ended.registered_for)
            }
            Err(error) => {
                for message in held {
                    let _ = events
                        .send(EngineEvent::SendFailed {
                            message: redact_for_event(message),
                            failure: SendFailure::NotConnected,
                        })
                        .await;
                }
                (Disconnect::ConnectFailed(error), None)
            }
        };

        // Decide whether to try again.
        let (Some(reconnect), Some(delay)) = (policy.reconnect, next_delay.as_mut()) else {
            break disconnect;
        };
        if matches!(disconnect, Disconnect::Quit) || events.is_closed() {
            break disconnect;
        }
        match registered_for {
            Some(registered_for) => {
                refusals = 0;
                if registered_for >= reconnect.steady_after {
                    *delay = reconnect.first_delay;
                }
            }
            None if matches!(disconnect, Disconnect::ClosedByServer) => {
                refusals += 1;
                if refusals >= reconnect.refusals {
                    break disconnect;
                }
            }
            None => {}
        }
        let retry_in = *delay;
        *delay = delay.saturating_mul(2).min(reconnect.longest_delay);
        let _ = events
            .send(EngineEvent::Lost {
                disconnect,
                retry_in,
            })
            .await;

        // Wait. There is nowhere to send anything, and leaving is easy.
        let retry_at = Instant::now() + retry_in;
        loop {
            tokio::select! {
                () = tokio::time::sleep_until(retry_at) => break,
                command = commands.recv() => match command {
                    Some(Command::Send(message)) => {
                        let _ = events.send(EngineEvent::SendFailed {
                            message: redact_for_event(message),
                            failure: SendFailure::NotConnected,
                        }).await;
                    }
                    Some(Command::Quit { .. }) | None => break 'engine Disconnect::Quit,
                },
                () = events.closed() => break 'engine Disconnect::Quit,
            }
        }
        let _ = events.send(EngineEvent::Reconnecting).await;
    };
    let _ = events.send(EngineEvent::Disconnected(last)).await;
}

/// What a connection starts with.
#[derive(Default)]
struct Start {
    keep_alive: KeepAlive,
    /// Channels to go back into once the server has welcomed us.
    rejoin: Vec<String>,
    /// Messages that were asked to be sent while the connection was opened.
    held: Vec<Message>,
}

/// How a connection ended.
struct Ended {
    disconnect: Disconnect,
    /// How long the session had been registered, if it ever was.
    registered_for: Option<Duration>,
    /// The channels we were in, and those we had not yet got back into.
    channels: Vec<String>,
}

/// Drives one open connection until it ends, and says how it ended.
async fn run<R, W>(
    mut receiver: Receiver<R>,
    mut sender: Sender<W>,
    config: Config,
    commands: &mut mpsc::UnboundedReceiver<Command>,
    events: &EventSender,
    start: Start,
) -> Ended
where
    R: AsyncRead + Unpin,
    W: AsyncWrite + Unpin,
{
    let _ = events.send(EngineEvent::Connected).await;
    let Start {
        keep_alive,
        rejoin: mut pending,
        held,
    } = start;
    let mut session = Session::new(config);
    let mut link = Link {
        sender: &mut sender,
        events,
        patience: keep_alive.timeout,
        quit_deadline: None,
    };
    let mut registered_at = None;
    let mut waiting: VecDeque<Message> = held.into();
    let mut pace = Pace::new();
    // When the server was last heard from, and when it was asked to answer.
    let mut heard_at = Instant::now();
    let mut asked_at = None;

    let mut commands_open = true;
    let disconnect = 'session: {
        for message in session.start() {
            if let Err(disconnect) = link.send_session(message).await {
                break 'session disconnect;
            }
        }
        for message in &waiting {
            note_channels(&mut pending, message);
        }

        loop {
            let silence_ends = match asked_at {
                Some(asked_at) => asked_at + keep_alive.timeout,
                None => heard_at + keep_alive.idle,
            };
            tokio::select! {
                received = receiver.recv() => {
                    heard_at = Instant::now();
                    asked_at = None;
                    match received {
                        Ok(Some(Received::Message(message))) => {
                            let actions = session.handle(&message);
                            let _ = events.send(EngineEvent::Received(message)).await;
                            let mut replies = actions.send;
                            let mut rejoining = Vec::new();
                            for event in actions.events {
                                match &event {
                                    Event::Registered { .. } => {
                                        registered_at = Some(Instant::now());
                                        rejoining = joins(&pending);
                                    }
                                    Event::Joined { .. } => {
                                        pending.retain(|channel| {
                                            session.channels().get(channel).is_none()
                                        });
                                    }
                                    _ => {}
                                }
                                let _ = events.send(EngineEvent::Session(event)).await;
                            }
                            for _ in &rejoining {
                                pace.count();
                            }
                            replies.append(&mut rejoining);
                            for reply in replies {
                                if let Err(disconnect) = link.send_session(reply).await {
                                    break 'session disconnect;
                                }
                            }
                        }
                        Ok(Some(Received::Rejected(rejected))) => {
                            let _ = events.send(EngineEvent::Rejected(rejected)).await;
                        }
                        Ok(None) if link.quit_deadline.is_some() => break 'session Disconnect::Quit,
                        Ok(None) => break 'session Disconnect::ClosedByServer,
                        Err(error) => break 'session Disconnect::Io(error),
                    }
                }

                command = commands.recv(), if commands_open => {
                    let farewell = match command {
                        Some(Command::Send(message)) if !is_quit(&message) => {
                            if waiting.len() < MESSAGES_WAITING {
                                note_channels(&mut pending, &message);
                                waiting.push_back(message);
                            } else {
                                link.report(message, SendFailure::TooMany).await;
                            }
                            continue;
                        }
                        Some(Command::Send(message)) => message,
                        Some(Command::Quit { reason }) => Message::new("QUIT", reason),
                        None => {
                            // Nobody can command us any more: leave politely.
                            commands_open = false;
                            Message::new("QUIT", [""; 0])
                        }
                    };
                    // What was said before leaving goes out before it, as
                    // far as there is room.
                    while Instant::now() >= pace.next_turn()
                        && let Some(message) = waiting.pop_front()
                    {
                        pace.count();
                        if let Err(disconnect) = link.send(message).await {
                            break 'session disconnect;
                        }
                    }
                    if let Err(disconnect) = link.send(farewell).await {
                        break 'session disconnect;
                    }
                }

                () = tokio::time::sleep_until(pace.next_turn()), if !waiting.is_empty() && link.quit_deadline.is_none() => {
                    if let Some(message) = waiting.pop_front() {
                        pace.count();
                        if let Err(disconnect) = link.send(message).await {
                            break 'session disconnect;
                        }
                    }
                }

                () = wait_until(link.quit_deadline) => break 'session Disconnect::Quit,

                () = tokio::time::sleep_until(silence_ends), if link.quit_deadline.is_none() => {
                    if asked_at.is_some() {
                        break 'session Disconnect::TimedOut;
                    }
                    asked_at = Some(Instant::now());
                    let question = Message::new("PING", [KEEP_ALIVE_TOKEN]);
                    if let Err(disconnect) = link.send(question).await {
                        break 'session disconnect;
                    }
                }
            }

            // With nobody listening there is no reason to stay connected.
            if events.is_closed()
                && link.quit_deadline.is_none()
                && let Err(disconnect) = link.send(Message::new("QUIT", [""; 0])).await
            {
                break 'session disconnect;
            }
        }
    };

    for message in waiting {
        link.report(message, SendFailure::NotConnected).await;
    }

    // Closing waits for what is still to be written, and a server that
    // has stopped reading would keep us here for good.
    let _ = tokio::time::timeout(QUIT_GRACE, sender.shutdown()).await;
    let mut channels: Vec<String> = session
        .channels()
        .iter()
        .map(|channel| channel.name().to_owned())
        .collect();
    pending.retain(|channel| session.channels().get(channel).is_none());
    channels.append(&mut pending);
    Ended {
        disconnect,
        registered_for: registered_at.map(|at: Instant| at.elapsed()),
        channels,
    }
}

/// Keeps the list of channels we mean to be in up to date with a message
/// that is about to be sent: a `JOIN` adds its channels, so that they are
/// joined after a loss even if the server never got to answer, and a `PART`
/// takes its channels off again.
///
/// Channel keys are not kept: a channel that needs one is not got back
/// into by itself.
fn note_channels(pending: &mut Vec<String>, message: &Message) {
    let joining = message.command.eq_ignore_ascii_case("JOIN");
    if !joining && !message.command.eq_ignore_ascii_case("PART") {
        return;
    }
    let Some(names) = message.params.first() else {
        return;
    };
    // `JOIN 0` leaves every channel and names none. A name with a space
    // cannot be sent, and would take the names sent with it down too.
    let usable = |name: &&str| !name.is_empty() && *name != "0" && !name.contains(' ');
    for name in names.split(',').filter(usable) {
        let known = pending
            .iter()
            .position(|channel| channel.eq_ignore_ascii_case(name));
        match (joining, known) {
            (true, None) if pending.len() < MAX_PENDING_CHANNELS => pending.push(name.to_owned()),
            (false, Some(position)) => {
                pending.remove(position);
            }
            _ => {}
        }
    }
}

/// The `JOIN` messages that take us into these channels, with as many
/// names on a line as fit comfortably: a line for each channel would look
/// like flooding to a server, which would throw us out again.
fn joins(channels: &[String]) -> Vec<Message> {
    /// Well inside the 510 bytes a line may have.
    const ROOM: usize = 400;
    let mut messages = Vec::new();
    let mut names = String::new();
    for channel in channels {
        if !names.is_empty() && names.len() + 1 + channel.len() > ROOM {
            messages.push(Message::new("JOIN", [std::mem::take(&mut names)]));
        }
        if !names.is_empty() {
            names.push(',');
        }
        names.push_str(channel);
    }
    if !names.is_empty() {
        messages.push(Message::new("JOIN", [names]));
    }
    messages
}

fn is_quit(message: &Message) -> bool {
    message.command.eq_ignore_ascii_case("QUIT")
}

/// Whether `message` carries authentication credentials that must never be
/// leaked in diagnostic events or skipped silently during registration.
fn is_secret(message: &Message) -> bool {
    message.command.eq_ignore_ascii_case("PASS")
        || message.command.eq_ignore_ascii_case("AUTHENTICATE")
}

/// Strips parameters from secret-bearing messages before reporting them in
/// [`EngineEvent::SendFailed`].
fn redact_for_event(mut message: Message) -> Message {
    if is_secret(&message) {
        message.params.clear();
    }
    message
}

/// The sending side as the loop sees it.
struct Link<'a, W> {
    sender: &'a mut Sender<W>,
    events: &'a EventSender,
    /// How long the server may take to accept a message.
    patience: Duration,
    /// Set once a `QUIT` has gone out: when to stop waiting for the server.
    quit_deadline: Option<Instant>,
}

impl<W: AsyncWrite + Unpin> Link<'_, W> {
    /// Sends one message. A message that cannot be sent is reported as an
    /// event; only a connection that is of no more use is an error, and
    /// the error says how it ended.
    ///
    /// A server that no longer reads what we write would otherwise hold
    /// the whole loop here: nothing more would be read, the keep-alive
    /// would not run, and not even leaving would work. So a message the
    /// server does not accept in time ends the connection.
    async fn send(&mut self, message: Message) -> Result<(), Disconnect> {
        let sent = tokio::time::timeout(self.patience, self.sender.send(&message)).await;
        let Ok(sent) = sent else {
            return Err(Disconnect::TimedOut);
        };
        let failure = match sent {
            Ok(()) => {
                if is_quit(&message) && self.quit_deadline.is_none() {
                    self.quit_deadline = Some(Instant::now() + QUIT_GRACE);
                }
                return Ok(());
            }
            Err(SendError::Io(error)) => return Err(Disconnect::Io(error)),
            Err(SendError::Encode(error)) => SendFailure::Invalid(error),
            Err(SendError::Unmappable(error)) => SendFailure::Unmappable(error),
            Err(SendError::TooLong) => SendFailure::TooLong,
        };
        self.report(message, failure).await;
        Ok(())
    }

    /// Sends one message produced by the session itself. If a credential
    /// message (`PASS` or `AUTHENTICATE`) cannot be encoded or sent, the
    /// connection is aborted rather than continuing without authentication.
    async fn send_session(&mut self, message: Message) -> Result<(), Disconnect> {
        let secret = is_secret(&message);
        let sent = tokio::time::timeout(self.patience, self.sender.send(&message)).await;
        let Ok(sent) = sent else {
            return Err(Disconnect::TimedOut);
        };
        let failure = match sent {
            Ok(()) => {
                if is_quit(&message) && self.quit_deadline.is_none() {
                    self.quit_deadline = Some(Instant::now() + QUIT_GRACE);
                }
                return Ok(());
            }
            Err(SendError::Io(error)) => return Err(Disconnect::Io(error)),
            Err(SendError::Encode(error)) => SendFailure::Invalid(error),
            Err(SendError::Unmappable(error)) => SendFailure::Unmappable(error),
            Err(SendError::TooLong) => SendFailure::TooLong,
        };
        self.report(message, failure).await;
        if secret {
            return Err(Disconnect::Quit);
        }
        Ok(())
    }

    /// Reports a message that is not going to be sent.
    async fn report(&mut self, message: Message, failure: SendFailure) {
        let _ = self
            .events
            .send(EngineEvent::SendFailed {
                message: redact_for_event(message),
                failure,
            })
            .await;
    }
}

/// When the next message may be sent without the server taking us for
/// somebody who floods it.
///
/// RFC 1459, section 8.10: a server keeps a timer for each client that
/// goes up by two seconds with each message, and stops listening to a
/// client whose timer is ten seconds ahead. Many throw such a client out
/// when more keeps coming. This is the same timer on our side. Only what
/// we are told to send is counted, and the way back into the channels: what
/// else the engine sends by itself is rare.
struct Pace {
    timer: Instant,
}

impl Pace {
    const COST: Duration = Duration::from_secs(2);
    const AHEAD: Duration = Duration::from_secs(10);

    fn new() -> Self {
        Self {
            timer: Instant::now(),
        }
    }

    /// The time from which another message fits.
    fn next_turn(&self) -> Instant {
        self.timer
            .checked_sub(Self::AHEAD - Self::COST)
            .unwrap_or_else(Instant::now)
    }

    /// Counts a message sent now.
    fn count(&mut self) {
        self.timer = self.timer.max(Instant::now()) + Self::COST;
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
    use std::sync::Arc;
    use std::sync::atomic::{AtomicUsize, Ordering};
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

        /// Reads the opening lines, turns the client away and hangs up.
        async fn refuse(mut self) {
            self.expect("CAP LS 302").await;
            self.expect("NICK alice").await;
            self.expect("USER alice 0 * alice").await;
            self.say(":srv 464 alice :Password incorrect").await;
            self.say("ERROR :Closing Link: alice (Bad Password)").await;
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

        let (handle, mut commands, events_tx, events) = channels();
        tokio::spawn(async move {
            let receiver = Receiver::new(client_read, encoding);
            let sender = Sender::new(client_write, encoding);
            let ended = run(
                receiver,
                sender,
                Config::new("alice"),
                &mut commands,
                &events_tx,
                Start::default(),
            )
            .await;
            let _ = events_tx
                .send(EngineEvent::Disconnected(ended.disconnect))
                .await;
        });

        let server = FakeServer {
            reader: BufReader::new(server_read),
            writer: server_write,
        };
        (handle, events, server)
    }

    /// A way out that stops taking anything once it is clogged, the way a
    /// socket does when the other end no longer reads: writing, flushing
    /// and closing all wait for ever.
    struct Clogging<W> {
        inner: W,
        clogged: Arc<std::sync::atomic::AtomicBool>,
    }

    impl<W: AsyncWrite + Unpin> AsyncWrite for Clogging<W> {
        fn poll_write(
            mut self: std::pin::Pin<&mut Self>,
            cx: &mut std::task::Context<'_>,
            buf: &[u8],
        ) -> std::task::Poll<io::Result<usize>> {
            if self.clogged.load(Ordering::SeqCst) {
                return std::task::Poll::Pending;
            }
            std::pin::Pin::new(&mut self.inner).poll_write(cx, buf)
        }

        fn poll_flush(
            mut self: std::pin::Pin<&mut Self>,
            cx: &mut std::task::Context<'_>,
        ) -> std::task::Poll<io::Result<()>> {
            if self.clogged.load(Ordering::SeqCst) {
                return std::task::Poll::Pending;
            }
            std::pin::Pin::new(&mut self.inner).poll_flush(cx)
        }

        fn poll_shutdown(
            mut self: std::pin::Pin<&mut Self>,
            cx: &mut std::task::Context<'_>,
        ) -> std::task::Poll<io::Result<()>> {
            if self.clogged.load(Ordering::SeqCst) {
                return std::task::Poll::Pending;
            }
            std::pin::Pin::new(&mut self.inner).poll_shutdown(cx)
        }
    }

    /// Starts an engine wired to a fake server, whose way out the test can
    /// clog.
    fn start_cloggable() -> (
        Handle,
        Events,
        FakeServer,
        Arc<std::sync::atomic::AtomicBool>,
    ) {
        let (client_side, server_side) = tokio::io::duplex(4096);
        let (client_read, client_write) = tokio::io::split(client_side);
        let (server_read, server_write) = tokio::io::split(server_side);
        let encoding = TextEncoding::utf8();
        let clogged = Arc::new(std::sync::atomic::AtomicBool::new(false));
        let writer = Clogging {
            inner: client_write,
            clogged: Arc::clone(&clogged),
        };

        let (handle, mut commands, events_tx, events) = channels();
        tokio::spawn(async move {
            let receiver = Receiver::new(client_read, encoding);
            let sender = Sender::new(writer, encoding);
            let ended = run(
                receiver,
                sender,
                Config::new("alice"),
                &mut commands,
                &events_tx,
                Start::default(),
            )
            .await;
            let _ = events_tx
                .send(EngineEvent::Disconnected(ended.disconnect))
                .await;
        });

        let server = FakeServer {
            reader: BufReader::new(server_read),
            writer: server_write,
        };
        (handle, events, server, clogged)
    }

    async fn next(events: &mut Events) -> EngineEvent {
        tokio::time::timeout(Duration::from_secs(30), events.recv())
            .await
            .expect("timed out waiting for an event")
            .expect("event stream ended early")
    }

    /// Waits for an event far longer than any delay the engine uses. For
    /// tests that run with the clock paused, where waiting costs nothing.
    async fn eventually(events: &mut Events) -> EngineEvent {
        tokio::time::timeout(Duration::from_secs(3600), events.recv())
            .await
            .expect("timed out waiting for an event")
            .expect("event stream ended early")
    }

    /// Where a persistent engine "connects" in tests: every attempt either
    /// fails or hands the test the server's end of a fresh connection.
    struct Dial {
        servers: mpsc::UnboundedReceiver<FakeServer>,
        /// How many of the next attempts fail.
        failing: Arc<AtomicUsize>,
        attempts: Arc<AtomicUsize>,
    }

    impl Dial {
        async fn server(&mut self) -> FakeServer {
            tokio::time::timeout(Duration::from_secs(3600), self.servers.recv())
                .await
                .expect("timed out waiting for a connection")
                .expect("the engine has stopped")
        }
    }

    /// Starts an engine that connects again by itself.
    fn start_persistent(reconnect: Reconnect) -> (Handle, Events, Dial) {
        let (handle, commands, events_tx, events) = channels();
        let (servers_tx, servers) = mpsc::unbounded_channel();
        let failing = Arc::new(AtomicUsize::new(0));
        let attempts = Arc::new(AtomicUsize::new(0));
        let connect = {
            let failing = Arc::clone(&failing);
            let attempts = Arc::clone(&attempts);
            move || {
                attempts.fetch_add(1, Ordering::SeqCst);
                // Only this closure takes from the count, so there is no race.
                let left = failing.load(Ordering::SeqCst);
                let fail = left > 0;
                if fail {
                    failing.store(left - 1, Ordering::SeqCst);
                }
                let servers_tx = servers_tx.clone();
                async move {
                    if fail {
                        return Err(ConnectError::Timeout);
                    }
                    let (client_side, server_side) = tokio::io::duplex(4096);
                    let (client_read, client_write) = tokio::io::split(client_side);
                    let (server_read, server_write) = tokio::io::split(server_side);
                    let encoding = TextEncoding::utf8();
                    let _ = servers_tx.send(FakeServer {
                        reader: BufReader::new(server_read),
                        writer: server_write,
                    });
                    Ok((
                        Receiver::new(client_read, encoding),
                        Sender::new(client_write, encoding),
                    ))
                }
            }
        };
        let policy = Policy {
            keep_alive: KeepAlive::default(),
            reconnect: Some(reconnect),
        };
        tokio::spawn(supervise(
            connect,
            Config::new("alice"),
            policy,
            commands,
            events_tx,
        ));
        (
            handle,
            events,
            Dial {
                servers,
                failing,
                attempts,
            },
        )
    }

    /// Reads events until the connection is reported lost, and says when
    /// the next attempt is due.
    async fn lost(events: &mut Events) -> (Disconnect, Duration) {
        loop {
            match eventually(events).await {
                EngineEvent::Lost {
                    disconnect,
                    retry_in,
                } => return (disconnect, retry_in),
                EngineEvent::Disconnected(disconnect) => panic!("ended for good: {disconnect}"),
                _ => {}
            }
        }
    }

    /// Reads events until the session is registered.
    async fn welcomed(events: &mut Events) {
        loop {
            match eventually(events).await {
                EngineEvent::Session(Event::Registered { .. }) => return,
                EngineEvent::Disconnected(disconnect) => panic!("ended for good: {disconnect}"),
                _ => {}
            }
        }
    }

    #[tokio::test(start_paused = true)]
    async fn asks_a_silent_server_whether_it_is_still_there() {
        let (_handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        let quiet_since = Instant::now();
        server.expect("PING squircle").await;
        assert_eq!(quiet_since.elapsed(), KeepAlive::default().idle);

        // Any answer will do, and the next question waits for a new silence.
        server.say(":srv PONG srv :squircle").await;
        let answered = Instant::now();
        server.expect("PING squircle").await;
        assert!(answered.elapsed() >= KeepAlive::default().idle);
    }

    #[tokio::test(start_paused = true)]
    async fn gives_up_a_connection_that_does_not_answer() {
        let (_handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        let quiet_since = Instant::now();
        server.expect("PING squircle").await;
        match eventually(&mut events).await {
            EngineEvent::Disconnected(Disconnect::TimedOut) => {}
            other => panic!("unexpected {other:?}"),
        }
        let keep_alive = KeepAlive::default();
        assert_eq!(quiet_since.elapsed(), keep_alive.idle + keep_alive.timeout);
    }

    #[tokio::test(start_paused = true)]
    async fn a_talkative_server_is_not_asked() {
        let (_handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        for _ in 0..10 {
            tokio::time::sleep(Duration::from_secs(60)).await;
            server.say("PING :are-you-there").await;
            server.expect("PONG are-you-there").await;
        }
    }

    #[tokio::test(start_paused = true)]
    async fn connects_again_after_the_connection_is_lost() {
        let (_handle, mut events, mut dial) = start_persistent(Reconnect::default());
        let mut server = dial.server().await;
        server.register().await;
        welcomed(&mut events).await;

        drop(server);
        let (disconnect, retry_in) = lost(&mut events).await;
        assert!(matches!(disconnect, Disconnect::ClosedByServer));
        assert_eq!(retry_in, Reconnect::default().first_delay);

        let lost_at = Instant::now();
        assert!(matches!(
            eventually(&mut events).await,
            EngineEvent::Reconnecting
        ));
        assert_eq!(lost_at.elapsed(), retry_in);
        let mut server = dial.server().await;
        assert!(matches!(
            eventually(&mut events).await,
            EngineEvent::Connected
        ));
        server.register().await;
        welcomed(&mut events).await;
    }

    #[tokio::test(start_paused = true)]
    async fn goes_back_into_the_channels_it_was_in() {
        let (_handle, mut events, mut dial) = start_persistent(Reconnect::default());
        let mut server = dial.server().await;
        server.register().await;
        welcomed(&mut events).await;
        server.say(":alice!a@host JOIN #rust").await;
        server.say(":alice!a@host JOIN #swift").await;
        server.say(":alice!a@host PART #swift").await;
        server.say("PING :done").await;
        server.expect("PONG done").await;

        drop(server);
        lost(&mut events).await;
        let mut server = dial.server().await;
        server.register().await;
        // Only where we still were, and only once we are welcome.
        server.expect("JOIN #rust").await;

        // A channel we could not get back into is tried again next time.
        drop(server);
        lost(&mut events).await;
        let mut server = dial.server().await;
        server.register().await;
        server.expect("JOIN #rust").await;
    }

    #[tokio::test(start_paused = true)]
    async fn joins_what_was_asked_for_just_before_the_loss() {
        let (handle, mut events, mut dial) = start_persistent(Reconnect::default());
        let mut server = dial.server().await;
        server.register().await;
        welcomed(&mut events).await;

        // Asked for, and the connection goes before the server answers.
        handle
            .send(Message::new("JOIN", ["#late,#Later", "key"]))
            .unwrap();
        handle.send(Message::new("JOIN", ["#LATE"])).unwrap();
        server.expect("JOIN #late,#Later key").await;
        server.expect("JOIN #LATE").await;
        // Changing our mind counts too.
        handle.send(Message::new("JOIN", ["#never"])).unwrap();
        handle.send(Message::new("PART", ["#never"])).unwrap();
        server.expect("JOIN #never").await;
        server.expect("PART #never").await;
        drop(server);
        lost(&mut events).await;

        let mut server = dial.server().await;
        server.register().await;
        server.expect("JOIN #late,#Later").await;
        // Nothing twice, and nothing else: the next line is our answer.
        server.say("PING :done").await;
        server.expect("PONG done").await;
    }

    #[tokio::test(start_paused = true)]
    async fn rejoins_many_channels_on_few_lines() {
        let (_handle, mut events, mut dial) = start_persistent(Reconnect::default());
        let mut server = dial.server().await;
        server.register().await;
        welcomed(&mut events).await;
        let channels: Vec<String> = (0..60).map(|n| format!("#channel-number-{n:02}")).collect();
        for channel in &channels {
            server.say(&format!(":alice!a@host JOIN {channel}")).await;
        }
        server.say("PING :done").await;
        server.expect("PONG done").await;
        drop(server);
        lost(&mut events).await;

        // A line for each channel would look like flooding to the server,
        // which would throw us out again.
        let mut server = dial.server().await;
        server.register().await;
        server.say("PING :done").await;
        let mut lines = Vec::new();
        loop {
            let mut line = String::new();
            server.reader.read_line(&mut line).await.unwrap();
            if line == "PONG done\r\n" {
                break;
            }
            lines.push(line);
        }
        assert_eq!(lines.len(), 3, "{lines:?}");
        let mut rejoined = Vec::new();
        for line in &lines {
            assert!(line.len() <= 512, "{line:?}");
            let names = line.strip_prefix("JOIN ").unwrap().trim_end();
            rejoined.extend(names.split(',').map(str::to_owned));
        }
        rejoined.sort();
        assert_eq!(rejoined, channels);
    }

    #[tokio::test(start_paused = true)]
    async fn waits_longer_after_each_failure_and_starts_over_once_steady() {
        let policy = Reconnect::default();
        let (_handle, mut events, mut dial) = start_persistent(policy);
        let mut server = dial.server().await;
        server.register().await;
        welcomed(&mut events).await;

        dial.failing.store(3, Ordering::SeqCst);
        drop(server);
        let mut delays = Vec::new();
        for _ in 0..4 {
            let (_, retry_in) = lost(&mut events).await;
            delays.push(retry_in.as_secs());
        }
        assert_eq!(delays, [5, 10, 20, 40]);

        // A connection that lasts makes the next wait short again.
        let mut server = dial.server().await;
        server.register().await;
        welcomed(&mut events).await;
        tokio::time::sleep(policy.steady_after).await;
        drop(server);
        let (_, retry_in) = lost(&mut events).await;
        assert_eq!(retry_in, policy.first_delay);

        // And the wait never grows past its limit.
        dial.failing.store(20, Ordering::SeqCst);
        let mut longest = Duration::ZERO;
        for _ in 0..20 {
            let (_, retry_in) = lost(&mut events).await;
            longest = longest.max(retry_in);
        }
        assert_eq!(longest, policy.longest_delay);
    }

    #[tokio::test(start_paused = true)]
    async fn a_failed_first_attempt_is_tried_again() {
        let (handle, commands, events_tx, mut events) = channels();
        let attempts = Arc::new(AtomicUsize::new(0));
        let connect = {
            let attempts = Arc::clone(&attempts);
            move || {
                attempts.fetch_add(1, Ordering::SeqCst);
                async {
                    Err::<(Receiver<DuplexStream>, Sender<DuplexStream>), _>(ConnectError::Timeout)
                }
            }
        };
        let policy = Policy {
            keep_alive: KeepAlive::default(),
            reconnect: Some(Reconnect::default()),
        };
        tokio::spawn(supervise(
            connect,
            Config::new("alice"),
            policy,
            commands,
            events_tx,
        ));

        let (disconnect, _) = lost(&mut events).await;
        assert!(matches!(
            disconnect,
            Disconnect::ConnectFailed(ConnectError::Timeout)
        ));
        lost(&mut events).await;
        assert_eq!(attempts.load(Ordering::SeqCst), 2);

        // Told to leave while waiting, it ends at once and tries no more.
        handle.quit(None).unwrap();
        loop {
            match eventually(&mut events).await {
                EngineEvent::Disconnected(Disconnect::Quit) => break,
                EngineEvent::Disconnected(other) => panic!("unexpected {other}"),
                _ => {}
            }
        }
        tokio::time::sleep(Duration::from_secs(3600)).await;
        assert_eq!(attempts.load(Ordering::SeqCst), 2);
    }

    #[tokio::test(start_paused = true)]
    async fn what_is_sent_without_a_connection_is_reported() {
        let (handle, mut events, mut dial) = start_persistent(Reconnect::default());
        let mut server = dial.server().await;
        server.register().await;
        welcomed(&mut events).await;
        drop(server);
        lost(&mut events).await;

        let unsent = Message::new("PRIVMSG", ["#a", "anyone?"]);
        handle.send(unsent.clone()).unwrap();
        match eventually(&mut events).await {
            EngineEvent::SendFailed { message, failure } => {
                assert_eq!(message, unsent);
                assert_eq!(failure, SendFailure::NotConnected);
            }
            other => panic!("unexpected {other:?}"),
        }
    }

    #[tokio::test(start_paused = true)]
    async fn stops_when_the_server_keeps_turning_us_away() {
        let policy = Reconnect::default();
        let (_handle, mut events, mut dial) = start_persistent(policy);
        // A server that lets us in and closes before any welcome: a wrong
        // password looks like this, and repeating it forever helps nobody.
        for _ in 1..policy.refusals {
            dial.server().await.refuse().await;
            lost(&mut events).await;
        }
        dial.server().await.refuse().await;
        loop {
            match eventually(&mut events).await {
                EngineEvent::Disconnected(Disconnect::ClosedByServer) => break,
                EngineEvent::Lost { .. } => panic!("tried again"),
                EngineEvent::Disconnected(other) => panic!("unexpected {other}"),
                _ => {}
            }
        }
        assert_eq!(dial.attempts.load(Ordering::SeqCst), 3);
    }

    #[tokio::test(start_paused = true)]
    async fn an_unreachable_server_is_tried_for_as_long_as_it_takes() {
        let (_handle, mut events, dial) = start_persistent(Reconnect::default());
        dial.failing.store(usize::MAX, Ordering::SeqCst);
        for _ in 0..50 {
            lost(&mut events).await;
        }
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

    // RFC 1459, 8.10: a server lets a client be ten seconds ahead, at two
    // seconds a message.
    #[tokio::test(start_paused = true)]
    async fn sends_five_at_once_and_then_one_every_two_seconds() {
        let (handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        let began = Instant::now();
        for number in 0..8 {
            handle
                .send(Message::new("PRIVMSG", ["#a", &number.to_string()]))
                .unwrap();
        }
        let mut times = Vec::new();
        for number in 0..8 {
            server.expect(&format!("PRIVMSG #a {number}")).await;
            times.push(began.elapsed().as_secs());
        }
        assert_eq!(times, [0, 0, 0, 0, 0, 2, 4, 6]);

        // After a rest there is room for five again.
        tokio::time::sleep(Duration::from_secs(20)).await;
        let began = Instant::now();
        for _ in 0..5 {
            handle.send(Message::new("AWAY", [""; 0])).unwrap();
        }
        for _ in 0..5 {
            server.expect("AWAY").await;
        }
        assert_eq!(began.elapsed().as_secs(), 0);
    }

    #[tokio::test(start_paused = true)]
    async fn answers_and_leaves_without_waiting_its_turn() {
        for typed in [false, true] {
            let (handle, mut events, mut server) = start();
            server.register().await;
            registered(&mut events).await;
            let began = Instant::now();
            for number in 0..7 {
                handle
                    .send(Message::new("PRIVMSG", ["#a", &number.to_string()]))
                    .unwrap();
            }
            for number in 0..5 {
                server.expect(&format!("PRIVMSG #a {number}")).await;
            }
            server.say("PING :token").await;
            server.expect("PONG token").await;
            assert!(matches!(next(&mut events).await, EngineEvent::Received(_)));
            if typed {
                handle.send(Message::new("quit", ["bye"])).unwrap();
            } else {
                handle.quit(Some("bye".into())).unwrap();
            }
            server.expect("QUIT bye").await;
            assert_eq!(began.elapsed().as_secs(), 0);

            // What was still waiting is not lost without a word.
            for number in 5..7 {
                match next(&mut events).await {
                    EngineEvent::SendFailed { message, failure } => {
                        assert_eq!(message.params[1], number.to_string());
                        assert_eq!(failure, SendFailure::NotConnected);
                    }
                    other => panic!("unexpected {other:?}"),
                }
            }
        }
    }

    #[tokio::test(start_paused = true)]
    async fn says_what_there_is_room_for_before_it_leaves() {
        // Which of two things that are ready is done first is a matter of
        // chance, so once is not enough.
        for _ in 0..50 {
            let (handle, mut events, mut server) = start();
            server.register().await;
            registered(&mut events).await;
            handle
                .send(Message::new("PRIVMSG", ["#a", "goodbye"]))
                .unwrap();
            handle.quit(None).unwrap();
            handle
                .send(Message::new("PRIVMSG", ["#a", "late"]))
                .unwrap();
            server.expect("PRIVMSG #a goodbye").await;
            server.expect("QUIT").await;
            drop(server);
            // Nothing is said after leaving.
            assert!(matches!(
                next(&mut events).await,
                EngineEvent::SendFailed { message, .. } if message.params[1] == "late"
            ));
        }
    }

    #[tokio::test(start_paused = true)]
    async fn counts_the_channels_it_goes_back_into() {
        let names: Vec<String> = (0..60).map(|n| format!("#channel-{n:03}")).collect();
        let lines = joins(&names).len();
        assert_eq!(lines, 2);
        let (handle, mut events, mut dial) = start_persistent(Reconnect::default());
        let mut server = dial.server().await;
        server.register().await;
        welcomed(&mut events).await;
        handle
            .send(Message::new("JOIN", [names.join(",")]))
            .unwrap();
        let mut line = String::new();
        server.reader.read_line(&mut line).await.unwrap();
        drop(server);
        lost(&mut events).await;
        let mut server = dial.server().await;
        server.register().await;
        for _ in 0..lines {
            line.clear();
            server.reader.read_line(&mut line).await.unwrap();
            assert!(line.starts_with("JOIN #channel-"), "{line}");
        }
        let began = Instant::now();
        for number in 0..4 {
            handle
                .send(Message::new("PRIVMSG", ["#a", &number.to_string()]))
                .unwrap();
        }
        let mut times = Vec::new();
        for number in 0..4 {
            server.expect(&format!("PRIVMSG #a {number}")).await;
            times.push(began.elapsed().as_secs());
        }
        assert_eq!(times, [0, 0, 0, 2]);
    }

    #[tokio::test(start_paused = true)]
    async fn does_not_let_messages_wait_without_end() {
        let (handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;
        for number in 0..MESSAGES_WAITING + 10 {
            handle
                .send(Message::new("JOIN", [format!("#c{number}")]))
                .unwrap();
        }
        server.expect("JOIN #c0").await;
        match next(&mut events).await {
            EngineEvent::SendFailed { failure, .. } => assert_eq!(failure, SendFailure::TooMany),
            other => panic!("unexpected {other:?}"),
        }
    }

    #[tokio::test(start_paused = true)]
    async fn what_waits_when_the_connection_ends_is_reported() {
        let (handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;
        for number in 0..6 {
            handle
                .send(Message::new("PRIVMSG", ["#a", &number.to_string()]))
                .unwrap();
        }
        for number in 0..5 {
            server.expect(&format!("PRIVMSG #a {number}")).await;
        }
        drop(server);
        assert!(matches!(
            next(&mut events).await,
            EngineEvent::SendFailed { message, failure: SendFailure::NotConnected } if message.params[1] == "5"
        ));
        assert!(matches!(
            next(&mut events).await,
            EngineEvent::Disconnected(_)
        ));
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

    #[tokio::test(start_paused = true)]
    async fn a_server_that_stops_reading_is_given_up_on() {
        let (handle, mut events, mut server, clogged) = start_cloggable();
        server.register().await;
        loop {
            if let EngineEvent::Session(Event::Registered { .. }) = eventually(&mut events).await {
                break;
            }
        }

        // From here on nothing we write is taken. The server keeps talking,
        // so the silence that the keep-alive looks for never comes.
        clogged.store(true, Ordering::SeqCst);
        handle
            .send(Message::new("PRIVMSG", ["#rust", "anyone there?"]))
            .unwrap();
        let chatter = tokio::spawn(async move {
            loop {
                server.say(":bob!b@host PRIVMSG #rust :still here").await;
                tokio::time::sleep(Duration::from_secs(1)).await;
            }
        });

        let asked = Instant::now();
        loop {
            if let EngineEvent::Disconnected(disconnect) = eventually(&mut events).await {
                assert!(
                    matches!(disconnect, Disconnect::TimedOut),
                    "got {disconnect:?}"
                );
                break;
            }
        }
        // Not at once, and not much later than the answer to a keep-alive
        // question may take; closing the stuck connection is not waited
        // for without end either.
        let waited = asked.elapsed();
        let patience = KeepAlive::default().timeout;
        assert!(waited >= patience, "gave up after only {waited:?}");
        assert!(
            waited <= patience + QUIT_GRACE + Duration::from_secs(1),
            "took {waited:?}"
        );
        chatter.abort();
    }

    #[tokio::test(start_paused = true)]
    async fn leaving_works_while_the_server_does_not_read() {
        let (handle, mut events, mut server, clogged) = start_cloggable();
        server.register().await;
        loop {
            if let EngineEvent::Session(Event::Registered { .. }) = eventually(&mut events).await {
                break;
            }
        }

        clogged.store(true, Ordering::SeqCst);
        handle
            .send(Message::new("PRIVMSG", ["#rust", "anyone there?"]))
            .unwrap();
        handle.quit(None).unwrap();

        loop {
            if let EngineEvent::Disconnected(_) = eventually(&mut events).await {
                break;
            }
        }
    }

    #[tokio::test]
    async fn stops_reading_while_nobody_takes_the_events() {
        let (_handle, mut events, mut server) = start();
        server.register().await;
        registered(&mut events).await;

        // Far more than the queue of events and the connection hold.
        const LINES: usize = EVENTS_QUEUED * 20;
        let FakeServer { reader, mut writer } = server;
        let written = Arc::new(AtomicUsize::new(0));
        let talking = {
            let written = Arc::clone(&written);
            tokio::spawn(async move {
                for number in 0..LINES {
                    let line = format!(":bob!b@host PRIVMSG #rust :line {number}\r\n");
                    writer.write_all(line.as_bytes()).await.unwrap();
                    written.fetch_add(1, Ordering::SeqCst);
                }
                writer
            })
        };

        // Nobody takes events: the engine fills its queue and then leaves
        // the rest with the server, which has to wait.
        tokio::time::sleep(Duration::from_millis(300)).await;
        assert!(written.load(Ordering::SeqCst) < LINES);
        assert!(!talking.is_finished());
        assert!(events.len() <= EVENTS_QUEUED);

        // Once they are taken, every line arrives, in order.
        let mut number = 0;
        while number < LINES {
            if let EngineEvent::Received(message) = next(&mut events).await
                && message.command == "PRIVMSG"
            {
                assert_eq!(message.params[1], format!("line {number}"));
                number += 1;
            }
        }
        let _writer = talking.await.unwrap();
        drop(reader);
    }

    #[tokio::test]
    async fn unsendable_registration_password_aborts_and_redacts_secret() {
        let (client_side, server_side) = tokio::io::duplex(4096);
        let (client_read, client_write) = tokio::io::split(client_side);
        let (server_read, _server_write) = tokio::io::split(server_side);
        let encoding = TextEncoding::legacy("iso-2022-jp").unwrap();

        let mut config = Config::new("alice");
        config.server_password = Some("secret☕".into());

        let (_handle, mut commands, events_tx, mut events) = channels();
        tokio::spawn(async move {
            let receiver = Receiver::new(client_read, encoding);
            let sender = Sender::new(client_write, encoding);
            let ended = run(
                receiver,
                sender,
                config,
                &mut commands,
                &events_tx,
                Start::default(),
            )
            .await;
            let _ = events_tx
                .send(EngineEvent::Disconnected(ended.disconnect))
                .await;
        });

        let mut seen_failed = false;
        let mut disconnected = false;
        while let Some(event) = events.recv().await {
            match event {
                EngineEvent::SendFailed { message, .. } => {
                    assert_eq!(message.command, "PASS");
                    assert!(
                        message.params.is_empty(),
                        "password leaked in SendFailed: {:?}",
                        message.params
                    );
                    seen_failed = true;
                }
                EngineEvent::Disconnected(_) => {
                    disconnected = true;
                    break;
                }
                _ => {}
            }
        }
        assert!(seen_failed);
        assert!(disconnected);

        let mut received = String::new();
        let mut reader = BufReader::new(server_read);
        while reader.read_line(&mut received).await.unwrap() > 0 {}
        assert!(
            !received.contains("NICK"),
            "continued registration: {received}"
        );
        assert!(
            !received.contains("USER"),
            "continued registration: {received}"
        );
    }

    #[tokio::test]
    async fn held_commands_while_connecting_are_bounded() {
        let (handle, commands, events_tx, mut events) = channels();
        let task = tokio::spawn(supervise(
            || async {
                std::future::pending::<
                    Result<
                        (
                            Receiver<ReadHalf<DuplexStream>>,
                            Sender<WriteHalf<DuplexStream>>,
                        ),
                        ConnectError,
                    >,
                >()
                .await
            },
            Config::new("alice"),
            Policy::default(),
            commands,
            events_tx,
        ));

        for number in 0..(MESSAGES_WAITING + 5) {
            handle
                .send(Message::new("PRIVMSG", ["#rust", &format!("m{number}")]))
                .unwrap();
        }

        let mut too_many = 0;
        for _ in 0..5 {
            if let EngineEvent::SendFailed {
                failure: SendFailure::TooMany,
                ..
            } = next(&mut events).await
            {
                too_many += 1;
            }
        }
        assert_eq!(too_many, 5);
        handle.quit(None).unwrap();
        let _ = task.await;
    }
}
