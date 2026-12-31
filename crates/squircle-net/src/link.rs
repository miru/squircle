//! Reading and writing messages over an async byte stream.

use std::fmt;
use std::io;

use squircle_proto::{
    EncodeError, MAX_CLIENT_TAG_DATA_BYTES, MAX_MESSAGE_BYTES, Message, ParseError,
};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

use crate::encoding::{TextEncoding, UnmappableError};
use crate::framing::{Frame, LineBuffer};

/// What [`Receiver::recv`] produced.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Received {
    /// A well-formed message.
    Message(Message),
    /// A line that could not be used. The connection itself is still fine,
    /// so the caller can note it and carry on.
    Rejected(Rejected),
}

/// Why a received line was not turned into a message.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Rejected {
    /// The line is not a valid IRC message.
    Malformed {
        /// The line as text, for diagnostics.
        line: String,
        /// What was wrong with it.
        error: ParseError,
    },
    /// The line was longer than [`crate::framing::MAX_LINE_BYTES`] and was
    /// dropped.
    TooLong,
}

/// The receiving half of a connection.
#[derive(Debug)]
pub struct Receiver<R> {
    reader: R,
    lines: LineBuffer,
    encoding: TextEncoding,
    chunk: Box<[u8]>,
}

impl<R: AsyncRead + Unpin> Receiver<R> {
    /// Wraps a byte stream.
    pub fn new(reader: R, encoding: TextEncoding) -> Self {
        Self {
            reader,
            lines: LineBuffer::new(),
            encoding,
            chunk: vec![0; 4096].into_boxed_slice(),
        }
    }

    /// Waits for the next line from the server.
    ///
    /// Returns `Ok(None)` when the server closed the connection. Bytes after
    /// the last line ending are discarded at that point.
    ///
    /// This is cancel safe: dropping the future loses no data, so it can be
    /// used in `tokio::select!`.
    pub async fn recv(&mut self) -> io::Result<Option<Received>> {
        loop {
            if let Some(frame) = self.lines.next_frame() {
                return Ok(Some(self.interpret(frame)));
            }
            let read = self.reader.read(&mut self.chunk).await?;
            if read == 0 {
                return Ok(None);
            }
            self.lines.extend(&self.chunk[..read]);
        }
    }

    fn interpret(&self, frame: Frame) -> Received {
        let bytes = match frame {
            Frame::Line(bytes) => bytes,
            Frame::TooLong => return Received::Rejected(Rejected::TooLong),
        };
        // The line is cut into its parts while it is still bytes, and each
        // part is decoded by itself. Decoding the whole line first would
        // let a part that is badly formed in the connection's encoding
        // take the spaces and words after it with it.
        match Message::parse_bytes(&bytes, |part| self.encoding.decode(part)) {
            Ok(message) => Received::Message(message),
            Err(error) => Received::Rejected(Rejected::Malformed {
                line: self.encoding.decode(&bytes),
                error,
            }),
        }
    }
}

/// Why a message could not be sent.
#[derive(Debug)]
pub enum SendError {
    /// The message is not well-formed. Nothing was written.
    Encode(EncodeError),
    /// The message has a character the connection's encoding cannot
    /// express. Nothing was written.
    Unmappable(UnmappableError),
    /// The message is over the protocol's length limit once encoded. Nothing
    /// was written. Splitting long text is up to the caller.
    TooLong,
    /// Writing to the stream failed. The connection should be considered
    /// broken.
    Io(io::Error),
}

impl fmt::Display for SendError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Encode(error) => write!(f, "invalid message: {error}"),
            Self::Unmappable(error) => error.fmt(f),
            Self::TooLong => f.write_str("message is longer than the protocol allows"),
            Self::Io(error) => write!(f, "could not write to the connection: {error}"),
        }
    }
}

impl std::error::Error for SendError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Encode(error) => Some(error),
            Self::Unmappable(error) => Some(error),
            Self::TooLong => None,
            Self::Io(error) => Some(error),
        }
    }
}

/// The sending half of a connection.
#[derive(Debug)]
pub struct Sender<W> {
    writer: W,
    encoding: TextEncoding,
}

impl<W: AsyncWrite + Unpin> Sender<W> {
    /// Wraps a byte stream.
    pub fn new(writer: W, encoding: TextEncoding) -> Self {
        Self { writer, encoding }
    }

    /// Sends one message and flushes it.
    ///
    /// This is not cancel safe: dropping the future part-way can leave half
    /// a line on the wire. Send from one task, for example through a queue.
    pub async fn send(&mut self, message: &Message) -> Result<(), SendError> {
        let bytes = to_wire(message, self.encoding)?;
        self.writer.write_all(&bytes).await.map_err(SendError::Io)?;
        self.writer.flush().await.map_err(SendError::Io)
    }

    /// Closes the sending side, which for TLS sends the closing alert.
    pub async fn shutdown(&mut self) -> io::Result<()> {
        self.writer.shutdown().await
    }
}

/// Builds the exact bytes for a message, including the CR LF, and checks
/// them against the length limits.
fn to_wire(message: &Message, encoding: TextEncoding) -> Result<Vec<u8>, SendError> {
    let line = message.encode().map_err(SendError::Encode)?;
    let mut bytes = encoding.encode(&line).map_err(SendError::Unmappable)?;

    let (tag_data, rest) = match bytes.strip_prefix(b"@") {
        Some(tagged) => {
            let space = tagged
                .iter()
                .position(|&b| b == b' ')
                .unwrap_or(tagged.len());
            (&tagged[..space], &tagged[(space + 1).min(tagged.len())..])
        }
        None => (&[][..], &bytes[..]),
    };
    if tag_data.len() > MAX_CLIENT_TAG_DATA_BYTES || rest.len() + 2 > MAX_MESSAGE_BYTES {
        return Err(SendError::TooLong);
    }

    bytes.extend_from_slice(b"\r\n");
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use squircle_proto::Tag;
    use tokio::io::duplex;

    fn message(line: &str) -> Received {
        Received::Message(Message::parse(line).unwrap())
    }

    #[tokio::test]
    async fn receives_messages_split_across_writes() {
        let (mut server, client) = duplex(64);
        let mut receiver = Receiver::new(client, TextEncoding::utf8());

        let writer = tokio::spawn(async move {
            for chunk in [&b":srv 001 me :Wel"[..], b"come\r\nPING :1\r", b"\n"] {
                server.write_all(chunk).await.unwrap();
                tokio::task::yield_now().await;
            }
        });

        assert_eq!(
            receiver.recv().await.unwrap(),
            Some(message(":srv 001 me :Welcome"))
        );
        assert_eq!(receiver.recv().await.unwrap(), Some(message("PING :1")));
        writer.await.unwrap();
        assert_eq!(receiver.recv().await.unwrap(), None);
    }

    #[tokio::test]
    async fn reports_bad_lines_and_keeps_going() {
        let (mut server, client) = duplex(64 * 1024);
        let mut receiver = Receiver::new(client, TextEncoding::utf8());

        server.write_all(b"B4D line\r\n").await.unwrap();
        server.write_all(&vec![b'x'; 9000]).await.unwrap();
        server.write_all(b"\r\nPING :ok\r\n").await.unwrap();

        assert_eq!(
            receiver.recv().await.unwrap(),
            Some(Received::Rejected(Rejected::Malformed {
                line: "B4D line".to_owned(),
                error: ParseError::InvalidCommand,
            }))
        );
        assert_eq!(
            receiver.recv().await.unwrap(),
            Some(Received::Rejected(Rejected::TooLong))
        );
        assert_eq!(receiver.recv().await.unwrap(), Some(message("PING :ok")));
    }

    #[tokio::test]
    async fn decodes_with_the_connection_encoding() {
        let (mut server, client) = duplex(1024);
        let jis = TextEncoding::legacy("iso-2022-jp").unwrap();
        let mut receiver = Receiver::new(client, jis);

        server
            .write_all(b":taro PRIVMSG #a :\x1b$B$3$s$K$A$O\x1b(B\r\n")
            .await
            .unwrap();
        assert_eq!(
            receiver.recv().await.unwrap(),
            Some(message(":taro PRIVMSG #a :こんにちは"))
        );
    }

    #[tokio::test]
    async fn drops_an_unfinished_line_at_end_of_stream() {
        let (mut server, client) = duplex(1024);
        let mut receiver = Receiver::new(client, TextEncoding::utf8());
        server.write_all(b"PING :1\r\nPARTIAL").await.unwrap();
        drop(server);
        assert_eq!(receiver.recv().await.unwrap(), Some(message("PING :1")));
        assert_eq!(receiver.recv().await.unwrap(), None);
    }

    #[tokio::test]
    async fn sends_lines_with_crlf() {
        let mut sender = Sender::new(Vec::new(), TextEncoding::utf8());
        sender.send(&Message::new("NICK", ["alice"])).await.unwrap();
        sender
            .send(&Message::new("PRIVMSG", ["#a", "こんにちは 世界"]))
            .await
            .unwrap();
        assert_eq!(
            sender.writer,
            "NICK alice\r\nPRIVMSG #a :こんにちは 世界\r\n".as_bytes()
        );
    }

    #[tokio::test]
    async fn refuses_to_send_bad_messages_and_writes_nothing() {
        let mut sender = Sender::new(Vec::new(), TextEncoding::legacy("iso-2022-jp").unwrap());

        let injected = Message::new("PRIVMSG", ["#a", "hi\r\nQUIT"]);
        assert!(matches!(
            sender.send(&injected).await,
            Err(SendError::Encode(_))
        ));

        let emoji = Message::new("PRIVMSG", ["#a", "☕"]);
        assert!(matches!(
            sender.send(&emoji).await,
            Err(SendError::Unmappable(_))
        ));

        assert!(sender.writer.is_empty());
    }

    #[test]
    fn enforces_the_message_length_limit_in_bytes() {
        let utf8 = TextEncoding::utf8();
        // "PRIVMSG #a " is 11 bytes, so 499 more bytes reach 510 + CR LF.
        let fits = Message::new("PRIVMSG", ["#a", "x".repeat(499).as_str()]);
        assert_eq!(to_wire(&fits, utf8).unwrap().len(), MAX_MESSAGE_BYTES);
        let too_long = Message::new("PRIVMSG", ["#a", "x".repeat(500).as_str()]);
        assert!(matches!(to_wire(&too_long, utf8), Err(SendError::TooLong)));

        // Each kana is 3 bytes in UTF-8: 166 of them fit, 167 do not.
        let kana_fits = Message::new("PRIVMSG", ["#a", "あ".repeat(166).as_str()]);
        assert!(to_wire(&kana_fits, utf8).is_ok());
        let kana_too_long = Message::new("PRIVMSG", ["#a", "あ".repeat(167).as_str()]);
        assert!(matches!(
            to_wire(&kana_too_long, utf8),
            Err(SendError::TooLong)
        ));
    }

    #[test]
    fn tags_have_their_own_length_limit() {
        let utf8 = TextEncoding::utf8();
        let mut tagged = Message::new("PRIVMSG", ["#a", "x".repeat(499).as_str()]);
        // "+k=" is 3 bytes of tag data.
        tagged.tags = vec![Tag::new("+k", "v".repeat(MAX_CLIENT_TAG_DATA_BYTES - 3))];
        assert!(to_wire(&tagged, utf8).is_ok());

        tagged.tags = vec![Tag::new("+k", "v".repeat(MAX_CLIENT_TAG_DATA_BYTES - 2))];
        assert!(matches!(to_wire(&tagged, utf8), Err(SendError::TooLong)));
    }

    #[tokio::test]
    async fn a_part_left_in_another_character_set_does_not_swallow_the_next() {
        let (mut server, client) = duplex(1024);
        let jis = TextEncoding::legacy("iso-2022-jp").unwrap();
        let mut receiver = Receiver::new(client, jis);

        // The channel's name switches to Japanese characters and never
        // switches back. The words after it are still their own.
        server
            .write_all(b":bob!b@host KICK #\x1b$B$3$s alice :\x1b$B$K$A$O\x1b(B\r\n")
            .await
            .unwrap();
        let Some(Received::Message(message)) = receiver.recv().await.unwrap() else {
            panic!("expected a message");
        };
        assert_eq!(message.command, "KICK");
        assert_eq!(message.params, ["#こん", "alice", "にちは"]);
    }

    #[tokio::test]
    async fn each_part_is_read_in_the_encoding_it_is_in() {
        let (mut server, client) = duplex(1024);
        let sjis = TextEncoding::legacy("shift_jis").unwrap();
        let mut receiver = Receiver::new(client, sjis);

        // A UTF-8 channel name, and words in Shift_JIS.
        let mut line = ":bob!b@host PRIVMSG #日本語 :".as_bytes().to_vec();
        line.extend_from_slice(b"\x82\xb1\x82\xf1\r\n");
        server.write_all(&line).await.unwrap();
        let Some(Received::Message(message)) = receiver.recv().await.unwrap() else {
            panic!("expected a message");
        };
        assert_eq!(message.params, ["#日本語", "こん"]);
    }
}
