//! `Tcp` (`server/platform/Tcp.roc`): connections to other servers (an SMTP server; Postgres, for a
//! client written in Roc), plain or over TLS: tokio's sockets and tokio-rustls. Each connect, read
//! and write waits through `hosted::wait`, so the call that asked pauses meanwhile, and its thread
//! runs other calls. A connection belongs to the call that opened it: the host closes what a call
//! left open when it ends. A connection, a read or a write waits `CONNECT` or `IO` at most, and a
//! call with a deadline (a job's time limit) no longer than that. `read_within` waits as long as
//! it is told instead, and nothing coming in that time isn't a failure: the connection is left as
//! it was, nothing read lost (`Connection::fill_within`).
//!
//! Nothing here is locked or shared: a call runs on one thread from its start to its end (and the
//! calls it runs inside it, too), so the connections it opens are kept in that thread's own table,
//! which a call that pauses takes out (`stash`) while other calls run there, and puts back when it
//! resumes. While one of its effects waits, the connection is out of the table, in that effect. An
//! id another call opened is, here, a connection that is closed. Ids are unique across threads (one
//! atomic counter), so one is never taken for another.

use crate::hosted::wait;
use std::cell::RefCell;
use std::collections::HashMap;
use std::future::Future;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio_rustls::client::TlsStream;

/// How long a connection may take to be made, and a read or a write to make progress.
const CONNECT: Duration = Duration::from_secs(10);
const IO: Duration = Duration::from_secs(60);

enum Stream {
    Plain(TcpStream),
    Tls(Box<TlsStream<TcpStream>>),
    /// While going over to TLS, and after that failed.
    Gone,
}

impl Stream {
    async fn read(&mut self, into: &mut [u8]) -> std::io::Result<usize> {
        match self {
            Stream::Plain(stream) => stream.read(into).await,
            Stream::Tls(stream) => stream.read(into).await,
            Stream::Gone => Err(std::io::Error::other("the connection is closed")),
        }
    }

    async fn write_all(&mut self, bytes: &[u8]) -> std::io::Result<()> {
        match self {
            Stream::Plain(stream) => {
                stream.write_all(bytes).await?;
                stream.flush().await
            }
            Stream::Tls(stream) => {
                stream.write_all(bytes).await?;
                stream.flush().await
            }
            Stream::Gone => Err(std::io::Error::other("the connection is closed")),
        }
    }
}

/// `limit`, or less if `deadline` comes sooner (a millisecond at least).
fn bounded(limit: Duration, deadline: Option<Instant>) -> Duration {
    let left = deadline.map_or(limit, |at| at.saturating_duration_since(Instant::now()));
    limit.min(left).max(Duration::from_millis(1))
}

/// `act`, given `IO` (or until `deadline`) to make progress: "timed out" after that.
async fn in_time<T>(
    deadline: Option<Instant>,
    act: impl Future<Output = std::io::Result<T>>,
) -> Result<T, String> {
    match tokio::time::timeout(bounded(IO, deadline), act).await {
        Ok(done) => done.map_err(|error| error.to_string()),
        Err(_) => Err("timed out".into()),
    }
}

/// A connection, and what has been read from it but not yet asked for.
struct Connection {
    stream: Stream,
    buffered: Vec<u8>,
}

/// Why `fill_within` read nothing: nothing came in its time, or the read failed.
enum Unfilled {
    Quiet,
    Failed(String),
}

/// Why a read gave nothing, each its own tag in `Tcp.roc` (D-207, by the code `hosted` gives it):
/// the connection ended before what was asked for came (`read_exactly`, `read_until`); nothing came
/// in the time `read_within` was told, the connection as it was; or it failed, as said.
pub enum Unread {
    Ended,
    Quiet,
    Failed(String),
}

impl From<String> for Unread {
    fn from(why: String) -> Self {
        Unread::Failed(why)
    }
}

impl Connection {
    /// Reads more into the buffer: false once the other end has closed.
    async fn fill(&mut self, deadline: Option<Instant>) -> Result<bool, String> {
        let mut chunk = [0u8; 8192];
        let read = in_time(deadline, self.stream.read(&mut chunk)).await?;
        self.buffered.extend_from_slice(&chunk[..read]);
        Ok(read > 0)
    }

    /// Reads more into the buffer, waiting `limit` at most (or until `deadline`): `Quiet` if
    /// nothing came by then. Giving up loses nothing, as both reads are cancel-safe: tokio's
    /// `TcpStream::read` takes bytes off the socket only in the poll that returns them, and
    /// tokio-rustls's `TlsStream::poll_read` keeps what it has read off the socket in rustls's
    /// session (a record not yet whole, plaintext not yet handed out) and returns `Pending` only
    /// when it has put nothing in `chunk`. So the read dropped at the timeout leaves every byte
    /// for the next one.
    async fn fill_within(
        &mut self,
        limit: Duration,
        deadline: Option<Instant>,
    ) -> Result<bool, Unfilled> {
        let mut chunk = [0u8; 8192];
        match tokio::time::timeout(bounded(limit, deadline), self.stream.read(&mut chunk)).await {
            Ok(Ok(read)) => {
                self.buffered.extend_from_slice(&chunk[..read]);
                Ok(read > 0)
            }
            Ok(Err(error)) => Err(Unfilled::Failed(error.to_string())),
            Err(_) => Err(Unfilled::Quiet),
        }
    }
}

thread_local! {
    /// The connections the call running on this thread has open, by id.
    static CONNECTIONS: RefCell<HashMap<u64, Connection>> = RefCell::new(HashMap::new());
}

/// The running call's connections, taken out while it is paused (`coroutine`).
pub struct Stash(HashMap<u64, Connection>);

pub fn stash() -> Stash {
    Stash(CONNECTIONS.with(|connections| std::mem::take(&mut *connections.borrow_mut())))
}

pub fn unstash(stash: Stash) {
    CONNECTIONS.with(|connections| *connections.borrow_mut() = stash.0);
}

static NEXT: AtomicU64 = AtomicU64::new(1);

/// Does `act` with the connection `id`, which this call opened: taken out of the table while it
/// waits, and put back after.
fn with<T, E: From<String>>(
    id: u64,
    act: impl AsyncFnOnce(&mut Connection) -> Result<T, E>,
) -> Result<T, E> {
    let Some(mut connection) = CONNECTIONS.with(|connections| connections.borrow_mut().remove(&id))
    else {
        return Err(E::from("the connection is closed".to_string()));
    };
    // `wait` fails only with why (a panic, no runtime): what `act` answers comes back inside it.
    let done = wait(async { Ok(act(&mut connection).await) });
    CONNECTIONS.with(|connections| connections.borrow_mut().insert(id, connection));
    done.unwrap_or_else(|why| Err(E::from(why)))
}

async fn tls_over(
    stream: TcpStream,
    host: &str,
    deadline: Option<Instant>,
) -> Result<Stream, String> {
    let name = rustls::pki_types::ServerName::try_from(host.to_string())
        .map_err(|error| format!("{host}: {error}"))?;
    let connector = tokio_rustls::TlsConnector::from(crate::tls::client_config());
    // The handshake now, so a certificate that isn't right is the connect's error.
    match tokio::time::timeout(bounded(IO, deadline), connector.connect(name, stream)).await {
        Ok(Ok(tls)) => Ok(Stream::Tls(Box::new(tls))),
        Ok(Err(error)) => Err(format!("TLS with {host}: {error}")),
        Err(_) => Err(format!("TLS with {host}: timed out")),
    }
}

/// A connection to `host` at `port`; its id.
pub fn connect(host: &str, port: u16, tls: bool, deadline: Option<Instant>) -> Result<u64, String> {
    let stream = wait(async {
        let addresses = match tokio::time::timeout(
            bounded(CONNECT, deadline),
            tokio::net::lookup_host((host, port)),
        )
        .await
        {
            Ok(Ok(addresses)) => addresses,
            Ok(Err(error)) => return Err(format!("{host}:{port}: {error}")),
            Err(_) => return Err(format!("{host}:{port}: timed out looking it up")),
        };
        let mut last = format!("{host}:{port}: no address");
        for address in addresses {
            match tokio::time::timeout(bounded(CONNECT, deadline), TcpStream::connect(address))
                .await
            {
                Ok(Ok(stream)) => {
                    stream.set_nodelay(true).ok();
                    return if tls {
                        tls_over(stream, host, deadline).await
                    } else {
                        Ok(Stream::Plain(stream))
                    };
                }
                Ok(Err(error)) => last = format!("{host}:{port}: {error}"),
                Err(_) => last = format!("{host}:{port}: timed out connecting"),
            }
        }
        Err(last)
    })?;
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    CONNECTIONS.with(|connections| {
        connections.borrow_mut().insert(id, Connection { stream, buffered: Vec::new() })
    });
    Ok(id)
}

/// Goes on over TLS (STARTTLS).
pub fn start_tls(id: u64, host: &str, deadline: Option<Instant>) -> Result<(), String> {
    with(id, async |connection| {
        if !connection.buffered.is_empty() {
            return Err("the server sent more before TLS began".into());
        }
        match std::mem::replace(&mut connection.stream, Stream::Gone) {
            Stream::Plain(stream) => {
                connection.stream = tls_over(stream, host, deadline).await?;
                Ok(())
            }
            other => {
                connection.stream = other;
                Err("the connection is over TLS already".into())
            }
        }
    })
}

pub fn write(id: u64, bytes: &[u8], deadline: Option<Instant>) -> Result<(), String> {
    with(id, async |connection| in_time(deadline, connection.stream.write_all(bytes)).await)
}

/// Exactly `count` bytes; `Ended` if the connection ends first.
pub fn read_exactly(id: u64, count: usize, deadline: Option<Instant>) -> Result<Vec<u8>, Unread> {
    with(id, async |connection| {
        while connection.buffered.len() < count {
            if !connection.fill(deadline).await? {
                return Err(Unread::Ended);
            }
        }
        Ok(connection.buffered.drain(..count).collect())
    })
}

/// What there is, up to `count` bytes, waiting for some; nothing once the connection has ended.
pub fn read_up_to(id: u64, count: usize, deadline: Option<Instant>) -> Result<Vec<u8>, String> {
    with(id, async |connection| {
        if connection.buffered.is_empty() {
            connection.fill(deadline).await?;
        }
        let take = count.min(connection.buffered.len());
        Ok(connection.buffered.drain(..take).collect())
    })
}

/// What there is, up to `count` bytes, as soon as there is some, waiting `ms` milliseconds at most
/// (and no longer than `deadline`): `Quiet` when nothing came in that time, the connection as it
/// was (`fill_within`); nothing once the connection has ended. Unlike the other reads, a quiet
/// connection isn't an error here: a loop that must send something every so often (a heartbeat)
/// waits with this, and reads on after.
pub fn read_within(
    id: u64,
    count: usize,
    ms: u64,
    deadline: Option<Instant>,
) -> Result<Vec<u8>, Unread> {
    with(id, async |connection| {
        if connection.buffered.is_empty() {
            match connection.fill_within(Duration::from_millis(ms), deadline).await {
                Ok(_) => {}
                Err(Unfilled::Quiet) => return Err(Unread::Quiet),
                Err(Unfilled::Failed(why)) => return Err(Unread::Failed(why)),
            }
        }
        let take = count.min(connection.buffered.len());
        Ok(connection.buffered.drain(..take).collect())
    })
}

/// Up to and including the next `byte`; `Ended` if the connection ends first.
pub fn read_until(id: u64, byte: u8, deadline: Option<Instant>) -> Result<Vec<u8>, Unread> {
    with(id, async |connection| {
        let mut searched = 0;
        loop {
            if let Some(at) = connection.buffered[searched..].iter().position(|each| *each == byte)
            {
                return Ok(connection.buffered.drain(..searched + at + 1).collect());
            }
            searched = connection.buffered.len();
            if !connection.fill(deadline).await? {
                return Err(Unread::Ended);
            }
        }
    })
}

/// Closes the connection `id` (one this call opened; any other is nothing to close).
pub fn close(id: u64) {
    let closed = CONNECTIONS.with(|connections| connections.borrow_mut().remove(&id));
    drop(closed);
}

#[cfg(test)]
mod tests {
    use super::{Connection, Stream, Unfilled};
    use std::sync::Arc;
    use std::time::{Duration, Instant};
    use tokio::io::{AsyncWrite, AsyncWriteExt};
    use tokio::net::{TcpListener, TcpStream};

    fn runtime() -> tokio::runtime::Runtime {
        tokio::runtime::Builder::new_current_thread().enable_all().build().expect("a runtime")
    }

    /// Writes the bytes 0 to 199 one at a time (over TLS, a record each), a write every 1.5 ms.
    async fn trickle(stream: &mut (impl AsyncWrite + Unpin)) {
        for byte in 0..200u8 {
            stream.write_all(&[byte]).await.expect("written");
            stream.flush().await.expect("flushed");
            tokio::time::sleep(Duration::from_micros(1500)).await;
        }
    }

    /// Reads with `fill_within`, a millisecond at a time, until 200 bytes have come: what came, and
    /// how many reads were given up on (each dropped while the other end was writing).
    async fn gathered(connection: &mut Connection) -> (Vec<u8>, usize) {
        let mut quiet = 0;
        let until = Instant::now() + Duration::from_secs(10);
        while connection.buffered.len() < 200 && Instant::now() < until {
            match connection.fill_within(Duration::from_millis(1), None).await {
                Ok(true) => {}
                Ok(false) => break,
                Err(Unfilled::Quiet) => quiet += 1,
                Err(Unfilled::Failed(why)) => panic!("the read failed: {why}"),
            }
        }
        (std::mem::take(&mut connection.buffered), quiet)
    }

    /// A first read with nothing to read is `Quiet`, not an error; then many reads given up on while
    /// bytes trickle in lose none of them, in order.
    async fn checked(connection: &mut Connection) {
        assert!(
            matches!(
                connection.fill_within(Duration::from_millis(20), None).await,
                Err(Unfilled::Quiet)
            ),
            "nothing came: quiet"
        );
        let (bytes, quiet) = gathered(connection).await;
        assert_eq!(
            bytes,
            (0..200).collect::<Vec<u8>>(),
            "every byte, in order, after {quiet} reads given up on"
        );
        assert!(quiet > 0, "some reads were given up on");
    }

    #[test]
    fn a_plain_read_given_up_on_loses_nothing() {
        runtime().block_on(async {
            let listener = TcpListener::bind("127.0.0.1:0").await.expect("a port");
            let address = listener.local_addr().expect("its address");
            let writer = tokio::spawn(async move {
                let (mut stream, _) = listener.accept().await.expect("accepted");
                tokio::time::sleep(Duration::from_millis(60)).await;
                trickle(&mut stream).await;
            });
            let stream = TcpStream::connect(address).await.expect("connected");
            let mut connection = Connection { stream: Stream::Plain(stream), buffered: Vec::new() };
            checked(&mut connection).await;
            writer.await.expect("the writer ended");
        });
    }

    /// The same over TLS (tokio-rustls), against a certificate made by openssl for the test (none
    /// made, as on a machine without openssl: not tested).
    #[test]
    fn a_tls_read_given_up_on_loses_nothing() {
        use rustls::pki_types::pem::PemObject;
        use rustls::pki_types::{CertificateDer, PrivateKeyDer, ServerName};
        let dir = std::env::temp_dir().join(format!("rocx-tcp-tls-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("a directory");
        let (key, cert, config) = (dir.join("key.pem"), dir.join("cert.pem"), dir.join("tls.cnf"));
        std::fs::write(&config, "[req]\ndistinguished_name = dn\nx509_extensions = server\nprompt = no\n[dn]\nCN = localhost\n[server]\nsubjectAltName = DNS:localhost\n").expect("written");
        let made = std::process::Command::new("openssl")
            .args(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-keyout"])
            .arg(&key)
            .arg("-out")
            .arg(&cert)
            .arg("-config")
            .arg(&config)
            .output();
        if !made.is_ok_and(|done| done.status.success()) {
            eprintln!("no openssl: TLS not tested");
            return;
        }
        let certificate = CertificateDer::from_pem_file(&cert).expect("the certificate");
        let private = PrivateKeyDer::from_pem_file(&key).expect("the key");
        std::fs::remove_dir_all(&dir).ok();
        let provider = || Arc::new(rustls::crypto::ring::default_provider());
        let server = rustls::ServerConfig::builder_with_provider(provider())
            .with_safe_default_protocol_versions()
            .expect("versions")
            .with_no_client_auth()
            .with_single_cert(vec![certificate.clone()], private)
            .expect("a server's configuration");
        let mut roots = rustls::RootCertStore::empty();
        roots.add(certificate).expect("trusted");
        let client = rustls::ClientConfig::builder_with_provider(provider())
            .with_safe_default_protocol_versions()
            .expect("versions")
            .with_root_certificates(roots)
            .with_no_client_auth();
        runtime().block_on(async {
            let listener = TcpListener::bind("127.0.0.1:0").await.expect("a port");
            let address = listener.local_addr().expect("its address");
            let acceptor = tokio_rustls::TlsAcceptor::from(Arc::new(server));
            let writer = tokio::spawn(async move {
                let (stream, _) = listener.accept().await.expect("accepted");
                let mut tls = acceptor.accept(stream).await.expect("TLS");
                tokio::time::sleep(Duration::from_millis(60)).await;
                trickle(&mut tls).await;
            });
            let stream = TcpStream::connect(address).await.expect("connected");
            let name = ServerName::try_from("localhost").expect("a name");
            let tls = tokio_rustls::TlsConnector::from(Arc::new(client))
                .connect(name, stream)
                .await
                .expect("TLS");
            let mut connection =
                Connection { stream: Stream::Tls(Box::new(tls)), buffered: Vec::new() };
            checked(&mut connection).await;
            writer.await.expect("the writer ended");
        });
    }
}
