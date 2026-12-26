//! Opening a connection over TCP, with or without TLS.

use std::fmt;
use std::io;
use std::sync::Arc;
use std::time::Duration;

use rustls::ClientConfig;
use rustls::pki_types::ServerName;
use rustls_platform_verifier::BuilderVerifierExt;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::net::TcpStream;
use tokio_rustls::TlsConnector;

use crate::encoding::TextEncoding;
use crate::link::{Receiver, Sender};

/// The reading side of an open connection, plain or TLS.
pub type BoxedReader = Box<dyn AsyncRead + Send + Unpin>;

/// The writing side of an open connection, plain or TLS.
pub type BoxedWriter = Box<dyn AsyncWrite + Send + Unpin>;

/// Whether the connection is encrypted.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Security {
    /// TLS from the first byte. The server's certificate is checked against
    /// the operating system's trust settings.
    Tls,
    /// No encryption. Everything, passwords included, is readable on the
    /// network.
    Plaintext,
}

/// Where and how to connect.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConnectOptions {
    /// Host name or IP address of the server.
    pub host: String,
    /// TCP port.
    pub port: u16,
    /// Whether to use TLS.
    pub security: Security,
    /// Text encodings for this connection.
    pub encoding: TextEncoding,
    /// Time allowed for name lookup, TCP connect and TLS handshake together.
    pub timeout: Duration,
}

impl ConnectOptions {
    /// Options for a TLS connection on the standard port, 6697.
    pub fn tls(host: impl Into<String>) -> Self {
        Self {
            host: host.into(),
            port: 6697,
            security: Security::Tls,
            encoding: TextEncoding::utf8(),
            timeout: Duration::from_secs(30),
        }
    }

    /// Options for an unencrypted connection on the standard port, 6667.
    pub fn plaintext(host: impl Into<String>) -> Self {
        Self {
            port: 6667,
            security: Security::Plaintext,
            ..Self::tls(host)
        }
    }
}

/// Why a connection could not be opened.
#[derive(Debug)]
pub enum ConnectError {
    /// The connection was not ready within [`ConnectOptions::timeout`].
    Timeout,
    /// The host is neither a valid DNS name nor an IP address, so its
    /// certificate cannot be checked.
    InvalidHost,
    /// TLS could not be set up on this machine.
    TlsSetup(rustls::Error),
    /// Name lookup, TCP connect or the TLS handshake failed. A rejected
    /// certificate shows up here.
    Io(io::Error),
}

impl fmt::Display for ConnectError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Timeout => f.write_str("connecting timed out"),
            Self::InvalidHost => f.write_str("host is not a valid name or address"),
            Self::TlsSetup(error) => write!(f, "could not set up TLS: {error}"),
            Self::Io(error) => write!(f, "could not connect: {error}"),
        }
    }
}

impl std::error::Error for ConnectError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Timeout | Self::InvalidHost => None,
            Self::TlsSetup(error) => Some(error),
            Self::Io(error) => Some(error),
        }
    }
}

/// An open connection, as two halves that can be moved to separate tasks.
pub struct Connection {
    /// Reads messages from the server.
    pub receiver: Receiver<BoxedReader>,
    /// Sends messages to the server.
    pub sender: Sender<BoxedWriter>,
}

impl fmt::Debug for Connection {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Connection").finish_non_exhaustive()
    }
}

/// Opens a connection.
///
/// With [`Security::Tls`], the server's certificate is verified the way the
/// operating system would: the system trust store and any certificates the
/// user has added or distrusted there are honoured.
pub async fn connect(options: &ConnectOptions) -> Result<Connection, ConnectError> {
    let tls_config = match options.security {
        Security::Tls => Some(Arc::new(platform_tls_config()?)),
        Security::Plaintext => None,
    };
    connect_inner(options, tls_config).await
}

/// Opens a TLS connection with a caller-supplied TLS configuration, whatever
/// [`ConnectOptions::security`] says.
///
/// This is the hook for cases the default cannot cover, such as trusting a
/// private certificate authority or presenting a client certificate.
pub async fn connect_with_tls_config(
    options: &ConnectOptions,
    tls_config: Arc<ClientConfig>,
) -> Result<Connection, ConnectError> {
    connect_inner(options, Some(tls_config)).await
}

async fn connect_inner(
    options: &ConnectOptions,
    tls_config: Option<Arc<ClientConfig>>,
) -> Result<Connection, ConnectError> {
    let server_name = match tls_config {
        Some(_) => Some(
            ServerName::try_from(options.host.clone()).map_err(|_| ConnectError::InvalidHost)?,
        ),
        None => None,
    };

    let open = async {
        let tcp = TcpStream::connect((options.host.as_str(), options.port)).await?;
        // Messages are small and interactive; do not wait to batch them.
        tcp.set_nodelay(true)?;

        let halves: (BoxedReader, BoxedWriter) = match (tls_config, server_name) {
            (Some(config), Some(name)) => {
                let tls = TlsConnector::from(config).connect(name, tcp).await?;
                let (reader, writer) = tokio::io::split(tls);
                (Box::new(reader), Box::new(writer))
            }
            _ => {
                let (reader, writer) = tcp.into_split();
                (Box::new(reader), Box::new(writer))
            }
        };
        Ok::<_, io::Error>(halves)
    };

    let (reader, writer) = tokio::time::timeout(options.timeout, open)
        .await
        .map_err(|_| ConnectError::Timeout)?
        .map_err(ConnectError::Io)?;

    Ok(Connection {
        receiver: Receiver::new(reader, options.encoding),
        sender: Sender::new(writer, options.encoding),
    })
}

/// Builds the default TLS configuration: verification by the operating
/// system, no client certificate.
fn platform_tls_config() -> Result<ClientConfig, ConnectError> {
    let provider = Arc::new(rustls::crypto::aws_lc_rs::default_provider());
    let config = ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(ConnectError::TlsSetup)?
        .with_platform_verifier()
        .map_err(ConnectError::TlsSetup)?
        .with_no_client_auth();
    Ok(config)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::link::Received;
    use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
    use rustls::{RootCertStore, ServerConfig};
    use squircle_proto::Message;
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
    use tokio::net::TcpListener;
    use tokio_rustls::TlsAcceptor;

    const LOCALHOST: &str = "127.0.0.1";

    /// Answers one line with a welcome, like the start of an IRC session.
    async fn greet<S: AsyncRead + AsyncWrite + Unpin>(stream: S) {
        let mut stream = BufReader::new(stream);
        let mut line = String::new();
        stream.read_line(&mut line).await.unwrap();
        assert_eq!(line, "NICK alice\r\n");
        stream
            .write_all(b":irc.test 001 alice :Welcome\r\n")
            .await
            .unwrap();
        stream.shutdown().await.unwrap();
    }

    async fn exchange_greeting(mut connection: Connection) {
        connection
            .sender
            .send(&Message::new("NICK", ["alice"]))
            .await
            .unwrap();
        let welcome = Message::parse(":irc.test 001 alice :Welcome").unwrap();
        assert_eq!(
            connection.receiver.recv().await.unwrap(),
            Some(Received::Message(welcome))
        );
        assert_eq!(connection.receiver.recv().await.unwrap(), None);
    }

    fn options(port: u16, security: Security) -> ConnectOptions {
        ConnectOptions {
            port,
            security,
            timeout: Duration::from_secs(10),
            ..ConnectOptions::tls(LOCALHOST)
        }
    }

    /// A TLS server identity for 127.0.0.1, and a client configuration that
    /// trusts exactly that certificate.
    fn test_tls() -> (TlsAcceptor, Arc<ClientConfig>) {
        let identity = rcgen::generate_simple_self_signed(vec![LOCALHOST.to_owned()]).unwrap();
        let certificate = CertificateDer::from(identity.cert.der().to_vec());
        let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(
            identity.signing_key.serialize_der(),
        ));
        let provider = Arc::new(rustls::crypto::aws_lc_rs::default_provider());

        let server = ServerConfig::builder_with_provider(provider.clone())
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_no_client_auth()
            .with_single_cert(vec![certificate.clone()], key)
            .unwrap();

        let mut roots = RootCertStore::empty();
        roots.add(certificate).unwrap();
        let client = ClientConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_root_certificates(roots)
            .with_no_client_auth();

        (TlsAcceptor::from(Arc::new(server)), Arc::new(client))
    }

    #[test]
    fn default_ports() {
        assert_eq!(ConnectOptions::tls("irc.example.net").port, 6697);
        assert_eq!(
            ConnectOptions::tls("irc.example.net").security,
            Security::Tls
        );
        assert_eq!(ConnectOptions::plaintext("irc.example.net").port, 6667);
        assert_eq!(
            ConnectOptions::plaintext("irc.example.net").security,
            Security::Plaintext
        );
    }

    #[tokio::test]
    async fn plaintext_round_trip() {
        let listener = TcpListener::bind((LOCALHOST, 0)).await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.unwrap();
            greet(tcp).await;
        });

        let connection = connect(&options(port, Security::Plaintext)).await.unwrap();
        exchange_greeting(connection).await;
        server.await.unwrap();
    }

    #[tokio::test]
    async fn tls_round_trip_with_a_trusted_certificate() {
        let (acceptor, client_config) = test_tls();
        let listener = TcpListener::bind((LOCALHOST, 0)).await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.unwrap();
            greet(acceptor.accept(tcp).await.unwrap()).await;
        });

        let connection = connect_with_tls_config(&options(port, Security::Tls), client_config)
            .await
            .unwrap();
        exchange_greeting(connection).await;
        server.await.unwrap();
    }

    #[tokio::test]
    async fn tls_rejects_a_certificate_the_system_does_not_trust() {
        let (acceptor, _) = test_tls();
        let listener = TcpListener::bind((LOCALHOST, 0)).await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.unwrap();
            // The handshake fails on the server side too.
            assert!(acceptor.accept(tcp).await.is_err());
        });

        let result = connect(&options(port, Security::Tls)).await;
        assert!(matches!(result, Err(ConnectError::Io(_))), "got {result:?}");
        server.await.unwrap();
    }

    #[tokio::test]
    async fn times_out_when_the_server_never_answers_the_handshake() {
        let (_, client_config) = test_tls();
        let listener = TcpListener::bind((LOCALHOST, 0)).await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = tokio::spawn(async move {
            // Accept the TCP connection and then stay silent.
            let (tcp, _) = listener.accept().await.unwrap();
            tokio::time::sleep(Duration::from_secs(5)).await;
            drop(tcp);
        });

        let slow = ConnectOptions {
            timeout: Duration::from_millis(100),
            ..options(port, Security::Tls)
        };
        let result = connect_with_tls_config(&slow, client_config).await;
        assert!(
            matches!(result, Err(ConnectError::Timeout)),
            "got {result:?}"
        );
        server.abort();
    }

    #[tokio::test]
    async fn refuses_a_host_that_cannot_be_verified() {
        let bad = ConnectOptions::tls("not a host name");
        let result = connect(&bad).await;
        assert!(
            matches!(result, Err(ConnectError::InvalidHost)),
            "got {result:?}"
        );
    }

    #[tokio::test]
    async fn reports_a_refused_connection() {
        // Bind and drop to get a port nothing listens on.
        let listener = TcpListener::bind((LOCALHOST, 0)).await.unwrap();
        let port = listener.local_addr().unwrap().port();
        drop(listener);

        let result = connect(&options(port, Security::Plaintext)).await;
        assert!(matches!(result, Err(ConnectError::Io(_))), "got {result:?}");
    }
}
