//! Building the SASL PLAIN response.

use zeroize::Zeroize;

use crate::config::SaslPlain;

/// Longest `AUTHENTICATE` parameter the protocol allows.
const CHUNK_BYTES: usize = 400;

/// Returns the parameters of the `AUTHENTICATE` lines that carry the PLAIN
/// response for these credentials, or `None` when the account or password
/// contains a NUL byte (forbidden by RFC 4616, section 2).
///
/// The response is base64 text cut into 400-byte pieces. A final `+` marks
/// the end when the last piece is exactly 400 bytes long.
pub(crate) fn plain_response(credentials: &SaslPlain) -> Option<Vec<String>> {
    if credentials.account.contains('\0') || credentials.password.contains('\0') {
        return None;
    }
    // RFC 4616: authorization id (left empty), NUL, account, NUL, password.
    let mut payload =
        Vec::with_capacity(2 + credentials.account.len() + credentials.password.len());
    payload.push(0);
    payload.extend_from_slice(credentials.account.as_bytes());
    payload.push(0);
    payload.extend_from_slice(credentials.password.as_bytes());
    let mut encoded = base64(&payload);
    payload.zeroize();
    let pieces = chunk(&encoded);
    encoded.zeroize();
    Some(pieces)
}

fn chunk(encoded: &str) -> Vec<String> {
    // Base64 is ASCII, so cutting at byte offsets never splits a character.
    let mut pieces: Vec<String> = encoded
        .as_bytes()
        .chunks(CHUNK_BYTES)
        .map(|piece| String::from_utf8_lossy(piece).into_owned())
        .collect();
    if encoded.len().is_multiple_of(CHUNK_BYTES) {
        pieces.push("+".to_owned());
    }
    pieces
}

/// Standard base64 with padding (RFC 4648).
fn base64(input: &[u8]) -> String {
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
    for group in input.chunks(3) {
        let bits = u32::from(group[0]) << 16
            | u32::from(group.get(1).copied().unwrap_or(0)) << 8
            | u32::from(group.get(2).copied().unwrap_or(0));
        let sextet = |shift: u32| char::from(ALPHABET[(bits >> shift & 0x3F) as usize]);
        out.push(sextet(18));
        out.push(sextet(12));
        out.push(if group.len() > 1 { sextet(6) } else { '=' });
        out.push(if group.len() > 2 { sextet(0) } else { '=' });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_matches_rfc_4648_vectors() {
        let vectors = [
            ("", ""),
            ("f", "Zg=="),
            ("fo", "Zm8="),
            ("foo", "Zm9v"),
            ("foob", "Zm9vYg=="),
            ("fooba", "Zm9vYmE="),
            ("foobar", "Zm9vYmFy"),
        ];
        for (input, expected) in vectors {
            assert_eq!(base64(input.as_bytes()), expected);
        }
        assert_eq!(base64(&[0xFB, 0xFF, 0xFE]), "+//+");
    }

    #[test]
    fn plain_response_has_empty_authorization_id() {
        let credentials = SaslPlain {
            account: "jilles".into(),
            password: "sesame".into(),
        };
        // "\0jilles\0sesame"
        assert_eq!(
            plain_response(&credentials).unwrap(),
            ["AGppbGxlcwBzZXNhbWU="]
        );
    }

    #[test]
    fn plain_response_rejects_nul_bytes() {
        assert_eq!(
            plain_response(&SaslPlain {
                account: "a\0b".into(),
                password: "c".into(),
            }),
            None
        );
        assert_eq!(
            plain_response(&SaslPlain {
                account: "a".into(),
                password: "b\0c".into(),
            }),
            None
        );
    }

    #[test]
    fn long_responses_are_cut_into_400_byte_pieces() {
        let pieces = chunk(&"a".repeat(900));
        assert_eq!(
            pieces.iter().map(String::len).collect::<Vec<_>>(),
            [400, 400, 100]
        );
    }

    #[test]
    fn exact_multiples_end_with_a_plus() {
        let pieces = chunk(&"a".repeat(800));
        assert_eq!(pieces.len(), 3);
        assert_eq!(pieces[2], "+");
        assert_eq!(chunk(""), ["+"]);
    }
}
