//! Cutting a byte stream into lines.

use squircle_proto::{MAX_MESSAGE_BYTES, MAX_TAGS_BYTES};

/// Longest line accepted from a server, without its line ending.
pub const MAX_LINE_BYTES: usize = MAX_TAGS_BYTES + MAX_MESSAGE_BYTES;

/// One unit cut from the stream.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Frame {
    /// A complete, non-empty line without its line ending.
    Line(Vec<u8>),
    /// A line longer than the limit. Its bytes were dropped.
    TooLong,
}

/// Collects bytes as they arrive and hands out complete lines.
///
/// Lines end with LF; a CR just before it is removed. Empty lines are
/// skipped. A line over the limit is dropped without growing the buffer, so
/// a misbehaving server cannot exhaust memory.
#[derive(Debug)]
pub struct LineBuffer {
    buf: Vec<u8>,
    /// Start of the bytes not yet handed out.
    start: usize,
    /// How many bytes after `start` are known to hold no LF.
    scanned: usize,
    /// True while skipping the rest of an over-long line.
    discarding: bool,
    max_len: usize,
}

impl Default for LineBuffer {
    fn default() -> Self {
        Self::new()
    }
}

impl LineBuffer {
    /// Creates a buffer with the standard limit, [`MAX_LINE_BYTES`].
    pub fn new() -> Self {
        Self::with_max_len(MAX_LINE_BYTES)
    }

    /// Creates a buffer that accepts lines of up to `max_len` bytes.
    pub fn with_max_len(max_len: usize) -> Self {
        Self {
            buf: Vec::new(),
            start: 0,
            scanned: 0,
            discarding: false,
            max_len,
        }
    }

    /// Adds bytes read from the stream.
    pub fn extend(&mut self, bytes: &[u8]) {
        self.buf.extend_from_slice(bytes);
    }

    /// Returns the next complete frame, or `None` when more bytes are needed.
    pub fn next_frame(&mut self) -> Option<Frame> {
        loop {
            let pending = &self.buf[self.start..];
            let Some(offset) = pending[self.scanned..].iter().position(|&b| b == b'\n') else {
                self.wait_for_more();
                return None;
            };

            let end = self.scanned + offset;
            let mut line = &pending[..end];
            if let [rest @ .., b'\r'] = line {
                line = rest;
            }
            let frame = if self.discarding || line.len() > self.max_len {
                Some(Frame::TooLong)
            } else if line.is_empty() {
                None
            } else {
                Some(Frame::Line(line.to_vec()))
            };

            self.discarding = false;
            self.start += end + 1;
            self.scanned = 0;
            if frame.is_some() {
                return frame;
            }
        }
    }

    /// Tidies the buffer when it holds no complete line.
    fn wait_for_more(&mut self) {
        let pending_len = self.buf.len() - self.start;
        // One extra byte of slack for a CR whose LF has not arrived yet.
        if self.discarding || pending_len > self.max_len + 1 {
            self.discarding = true;
            self.buf.clear();
            self.start = 0;
            self.scanned = 0;
            return;
        }
        if self.start > 0 {
            self.buf.drain(..self.start);
            self.start = 0;
        }
        self.scanned = pending_len;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(text: &str) -> Option<Frame> {
        Some(Frame::Line(text.as_bytes().to_vec()))
    }

    #[test]
    fn yields_lines_from_one_chunk() {
        let mut buffer = LineBuffer::new();
        buffer.extend(b"PING :a\r\nPING :b\nPING :c\r\n");
        assert_eq!(buffer.next_frame(), line("PING :a"));
        assert_eq!(buffer.next_frame(), line("PING :b"));
        assert_eq!(buffer.next_frame(), line("PING :c"));
        assert_eq!(buffer.next_frame(), None);
    }

    #[test]
    fn joins_a_line_split_across_chunks() {
        let mut buffer = LineBuffer::new();
        buffer.extend(b"PRIV");
        assert_eq!(buffer.next_frame(), None);
        buffer.extend(b"MSG #a :hi\r");
        assert_eq!(buffer.next_frame(), None);
        buffer.extend(b"\nPI");
        assert_eq!(buffer.next_frame(), line("PRIVMSG #a :hi"));
        assert_eq!(buffer.next_frame(), None);
        buffer.extend(b"NG\n");
        assert_eq!(buffer.next_frame(), line("PING"));
    }

    #[test]
    fn handles_one_byte_at_a_time() {
        let mut buffer = LineBuffer::new();
        let mut frames = Vec::new();
        for byte in b"A 1\r\nB 2\r\n" {
            buffer.extend(&[*byte]);
            frames.extend(buffer.next_frame());
        }
        assert_eq!(frames, [line("A 1").unwrap(), line("B 2").unwrap()]);
    }

    #[test]
    fn skips_empty_lines() {
        let mut buffer = LineBuffer::new();
        buffer.extend(b"\r\n\n\r\nPING\r\n\r\n");
        assert_eq!(buffer.next_frame(), line("PING"));
        assert_eq!(buffer.next_frame(), None);
    }

    #[test]
    fn keeps_a_carriage_return_inside_a_line() {
        let mut buffer = LineBuffer::new();
        buffer.extend(b"a\rb\r\n");
        assert_eq!(buffer.next_frame(), line("a\rb"));
    }

    #[test]
    fn accepts_a_line_exactly_at_the_limit() {
        let mut buffer = LineBuffer::with_max_len(4);
        buffer.extend(b"abcd\r");
        assert_eq!(buffer.next_frame(), None);
        buffer.extend(b"\n");
        assert_eq!(buffer.next_frame(), line("abcd"));
    }

    #[test]
    fn reports_an_over_long_line_that_arrives_whole() {
        let mut buffer = LineBuffer::with_max_len(4);
        buffer.extend(b"abcde\r\nok\r\n");
        assert_eq!(buffer.next_frame(), Some(Frame::TooLong));
        assert_eq!(buffer.next_frame(), line("ok"));
    }

    #[test]
    fn drops_an_over_long_line_without_buffering_it() {
        let mut buffer = LineBuffer::with_max_len(8);
        for _ in 0..1000 {
            buffer.extend(b"xxxxxxxxxxxxxxxx");
            assert_eq!(buffer.next_frame(), None);
            assert!(buffer.buf.len() <= 16);
        }
        buffer.extend(b"tail\r\nnext\r\n");
        assert_eq!(buffer.next_frame(), Some(Frame::TooLong));
        assert_eq!(buffer.next_frame(), line("next"));
        assert_eq!(buffer.next_frame(), None);
    }

    #[test]
    fn recovers_after_an_over_long_line_ends_in_a_later_chunk() {
        let mut buffer = LineBuffer::with_max_len(4);
        buffer.extend(b"abcdefgh");
        assert_eq!(buffer.next_frame(), None);
        buffer.extend(b"\n");
        assert_eq!(buffer.next_frame(), Some(Frame::TooLong));
        buffer.extend(b"ok\n");
        assert_eq!(buffer.next_frame(), line("ok"));
    }
}
