//! The HTTP server: plugins' files (`files`), files from disk (as they are, or as the brotli or
//! gzip copy `rocx build` wrote beside one: D-225, D-229), everything else answered by the Roc app.
//! A call into Roc runs on one of Roc's threads, as a coroutine that pauses while its effects wait
//! (`coroutine`); a page of components is rendered there, in the same call. A page or a JSON
//! answer is sent compressed when it is worth it (`compression::answered`, D-245); a stream of
//! events (`text/event-stream`) is a loop Roc runs in a call of its own, writing to the response
//! as it goes, never compressed; a forwarded answer's body is fetched from elsewhere
//! (`client::open`) and sent on as it comes, never through Roc.

use crate::compression::{self, Coding};
use crate::locked::Locked;
use crate::roc::{self, Feed};
use crate::{blobs, channels, client, coroutine, hosted, logging, render};
use bytes::Bytes;
use http_body_util::{BodyExt, Full, Limited, StreamBody, combinators::BoxBody};
use hyper::body::{Frame, Incoming};
use hyper::header::{
    ACCEPT_RANGES, CACHE_CONTROL, CONTENT_ENCODING, CONTENT_LENGTH, CONTENT_RANGE, CONTENT_TYPE,
    ETAG, HeaderMap, HeaderName, HeaderValue, IF_NONE_MATCH, IF_RANGE, RANGE, VARY,
};
use hyper::server::conn::http1;
use hyper::service::service_fn;
use hyper::{Method, Request, Response, StatusCode};
use hyper_util::rt::TokioIo;
use hyper_util::server::graceful::GracefulShutdown;
use std::collections::{HashMap, HashSet};
use std::convert::Infallible;
use std::net::{IpAddr, SocketAddr};
use std::path::{Component, Path, PathBuf};
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant};
use tokio::net::TcpListener;
use tokio::sync::{mpsc, watch};

pub type Body = BoxBody<Bytes, Infallible>;

/// The most a request's body may be unless `--max-body` (`MAX_BODY`) says otherwise: Roc is handed
/// it whole.
const MAX_BODY: usize = 16 << 20;

/// What a forwarded answer (`Server.forward`) keeps of upstream's headers: what says what its body
/// is. The answer's own headers are added after them, or replace them.
const KEPT: [&str; 6] =
    ["content-type", "content-length", "content-range", "accept-ranges", "etag", "last-modified"];

/// How long upstream has to begin its answer, and then to send each piece of its body.
const FORWARD_HEAD: Duration = Duration::from_secs(30);
const FORWARD_IDLE: Duration = Duration::from_secs(60);

/// How the server was started (`--help`).
pub struct Config {
    pub address: SocketAddr,
    /// Directories whose files are served as they are, at their paths.
    pub statics: Vec<PathBuf>,
    /// Single files at given paths (`--file /rocx/client.wasm=site/build/client.wasm`).
    pub files: Vec<(String, PathBuf)>,
    /// What every call to `respond!` is given besides the request.
    pub context: String,
    pub database_url: Option<String>,
    /// How long an actor waits with nothing to do before it is let go (0: never), with a database.
    pub actor_idle_ms: u64,
    /// How many messages each of an actor's two mailboxes holds before a tell waits for room.
    pub actor_mailbox: usize,
    /// The most the key-value store (`Kv`) keeps, in MiB, before the least recently used goes.
    pub kv_max_mb: u64,
    /// Where `enhanced:src`'s copies are kept (`--images-dir`, `data/images`), and the most they
    /// take in MiB before the least recently used go (`--images-max-mb`, 1024) (D-125).
    #[cfg_attr(not(feature = "images"), allow(dead_code))]
    pub images_dir: Option<PathBuf>,
    #[cfg_attr(not(feature = "images"), allow(dead_code))]
    pub images_max_mb: Option<u64>,
    /// A page waits for its photos' copies (`--images-wait`): a static build's server, whose pages
    /// have no next request to get them.
    #[cfg_attr(not(feature = "images"), allow(dead_code))]
    pub images_wait: bool,
    /// The most a request's body may be, in bytes (`--max-body`, `MAX_BODY`): 413 beyond.
    pub max_body: usize,
    /// Where the app is, as the world reaches it (`--public-url`, `PUBLIC_URL`): `Env.public_url!`.
    /// Without it, where the server listens.
    pub public_url: Option<String>,
    /// Pages reload when the server restarts (after a rebuild); crashes show their message; plugins'
    /// early paths under it answer (the dev mailbox at `GET /__rocx/mail`: packages/email).
    pub dev: bool,
    /// `GET /__rocx/allocations` (how many allocations Roc holds now), `GET /__rocx/plugin-files`
    /// (the plugins' files: what a static copy of a site copies), and plugins' early paths under it
    /// (the mailbox as JSON, `/__rocx/mail.json`), for tests.
    pub debug: bool,
    /// The app's tests (`Test.define`) answer under `/__rocx/test` (`rocx test` asks them), and
    /// plugins' early paths under `Test` with them. Never in a deploy: the server warns as it starts.
    pub test: bool,
    /// How often a channel stream (`/rocx/live`) beats: a comment, and its channels' checks again.
    pub live_beat: Duration,
    /// How many threads Roc runs on (`--roc-threads`, `ROCX_ROC_THREADS`; one a core unless they
    /// say): a call that waits holds none (`coroutine`).
    pub roc_threads: usize,
    /// `--describe-sql FILE` (D-058): the server doesn't answer HTTP. It applies the program's
    /// migrations to a scratch database of the app's kind, prepares each statement the file lists,
    /// prints what the database says of each, and exits (`check`).
    pub describe_sql: Option<PathBuf>,
    /// `--sql-database URL` (`ROCX_SQL_DATABASE`): a database the check may migrate, named for it,
    /// in place of the scratch one it makes.
    pub sql_database: Option<String>,
    /// `--tls-cert FILE --tls-key FILE` (D-241): the server speaks HTTPS, and on the same port plain
    /// HTTP for this machine's own requests (`plain_answered`).
    pub tls: Option<tokio_rustls::TlsAcceptor>,
}

pub const USAGE: &str = "usage: <app> [options]
  --port 8080 --host 127.0.0.1         where to listen (PORT)
  --static DIR, --file /PATH=FILE      files served as they are
  --context-file FILE                  what the app's init! is given, once, as it starts
  --env-file FILE                      settings for the environment, read as it starts (none without it: a .env here isn't read unless named); the environment wins, but for an empty variable
  --database-url URL                   the database (DATABASE_URL): postgres://…, or sqlite:<path> (turso:<path>) for a SQLite (Turso) app's file elsewhere
  --actor-idle-ms 900000               an actor idle this long is let go (0: never; kept in the database)
  --actor-mailbox 1000                 the messages an actor's mailbox holds (each of its two lanes): past it, a tell waits for room
  --kv-max-mb 64                       the key-value store's limit (KV_MAX_MB): the least recently used goes past it
  --images-dir data/images             where enhanced:src's copies of photos are kept (D-125)
  --images-max-mb 1024                 the most they take: the least recently used go past it (and any unused for 30 days)
  --images-wait                        a page waits for its photos' copies (a static build's server)
  --max-body 16MiB                     the most a request's body may be (MAX_BODY): bytes, or KiB, MiB, GiB; 413 beyond
  --public-url https://app.example     where the app is, for links it sends (PUBLIC_URL; else where it listens)
  --tls-cert FILE --tls-key FILE       HTTPS, with this certificate (its chain) and key, PEM files; plain HTTP on the
                                       same port is answered only for this machine, and a browser's sent to https://
  --dev                                reload pages on restart, show crashes, plugins' dev pages (/__rocx/mail)
  --debug                              GET /__rocx/allocations and /__rocx/plugin-files, and plugins' debug paths
  --test                               the app's tests at /__rocx/test, for `rocx test` (never in a deploy)
  --live-beat-ms 15000                 how often a channel stream beats, and its checks run again
  --roc-threads N                      the threads Roc runs on (ROCX_ROC_THREADS; one a core)
  --describe-sql FILE                  answer no HTTP: describe each statement FILE lists (a JSON array of SQL) on a scratch
                                       database the program's migrations are applied to, print what the database says, exit
  --sql-database URL                   for --describe-sql, a database it may migrate, in place of a scratch one (ROCX_SQL_DATABASE)
  --precompile IN.wasm OUT.cwasm       serve nothing: compile a module for Wasm.respond! (a host with the wasm feature), write it, exit";

impl Config {
    pub fn parse(args: Vec<String>) -> Result<Config, String> {
        let env = |name: &str| std::env::var(name).ok().filter(|value| !value.is_empty());
        let mut port: u16 = env("PORT").and_then(|port| port.parse().ok()).unwrap_or(8080);
        let mut host = "127.0.0.1".to_string();
        let mut statics = Vec::new();
        let mut files = Vec::new();
        let mut context = String::new();
        let mut database_url = env("DATABASE_URL");
        let mut actor_idle_ms = 15 * 60 * 1000;
        let mut actor_mailbox = 1000;
        let mut kv_max_mb = env("KV_MAX_MB").and_then(|text| text.parse().ok()).unwrap_or(64);
        let (mut images_dir, mut images_max_mb, mut images_wait) =
            (None::<PathBuf>, None::<u64>, false);
        let mut max_body = match env("MAX_BODY") {
            Some(given) => size(&given).map_err(|why| format!("MAX_BODY {why}"))?,
            None => MAX_BODY,
        };
        let mut public_url = env("PUBLIC_URL");
        let mut dev = false;
        let mut debug = false;
        let mut test = false;
        let mut live_beat_ms: u64 = 15_000;
        let mut roc_threads = match env("ROCX_ROC_THREADS") {
            Some(given) => {
                given.trim().parse().ok().filter(|count| *count > 0).ok_or_else(|| {
                    format!("ROCX_ROC_THREADS needs a number above 0, not {given:?}")
                })?
            }
            None => crate::coroutine::default_threads(),
        };
        let mut describe_sql = None;
        let mut sql_database = env("ROCX_SQL_DATABASE");
        let (mut tls_cert, mut tls_key) = (None::<PathBuf>, None::<PathBuf>);
        let mut args = args.into_iter();
        while let Some(arg) = args.next() {
            let mut value = || args.next().ok_or_else(|| format!("{arg} needs a value"));
            if arg.starts_with("--env-file=") {
                continue;
            }
            match arg.as_str() {
                "--port" => port = value()?.parse().map_err(|_| "--port needs a number".to_string())?,
                "--host" => host = value()?,
                "--static" => statics.push(PathBuf::from(value()?)),
                "--file" => {
                    let given = value()?;
                    let (path, file) = given.split_once('=').ok_or("--file needs /PATH=FILE")?;
                    files.push((path.to_string(), PathBuf::from(file)));
                }
                "--context-file" => {
                    let file = value()?;
                    context = std::fs::read_to_string(&file).map_err(|error| format!("{file}: {error}"))?;
                }
                "--database-url" => database_url = Some(value()?),
                "--migrations" => return Err("--migrations is gone: an app embeds its migrations (`program.migrations`, `import \"migrations/0001_notes.sql\" as notes : Str`)".into()),
                "--job-workers" | "--job-retry-ms" => return Err(format!("{arg} is gone: jobs are a plugin (packages/jobs, D-034), whose options say how many workers run and how long a failed job waits: Job.plugin({{ jobs, workers, retry_ms }})")),
                "--actor-idle-ms" => actor_idle_ms = value()?.parse().map_err(|_| "--actor-idle-ms needs a number".to_string())?,
                "--actor-mailbox" => actor_mailbox = value()?.parse().ok().filter(|limit| *limit > 0).ok_or("--actor-mailbox needs a number above 0")?,
                "--smtp-url" | "--mail-from" => return Err(format!("{arg} is gone: email is a plugin (packages/email, D-035), which reads SMTP_URL and MAIL_FROM from the environment (or its options say)")),
                "--kv-max-mb" => kv_max_mb = value()?.parse().map_err(|_| "--kv-max-mb needs a number".to_string())?,
                "--images-dir" => images_dir = Some(PathBuf::from(value()?)),
                "--images-max-mb" => images_max_mb = Some(value()?.parse().ok().filter(|mb| *mb > 0).ok_or("--images-max-mb needs a number above 0")?),
                "--images-wait" => images_wait = true,
                "--max-body" => max_body = size(&value()?).map_err(|why| format!("--max-body {why}"))?,
                "--public-url" => public_url = Some(value()?),
                // Read before anything else starts (`dotenv`, in `main`): here only taken.
                "--env-file" => {
                    value()?;
                }
                "--dev" => dev = true,
                "--debug" => debug = true,
                "--test" => test = true,
                "--live-beat-ms" => live_beat_ms = value()?.parse().ok().filter(|ms| *ms > 0).ok_or("--live-beat-ms needs a number above 0")?,
                "--roc-threads" => roc_threads = value()?.parse().ok().filter(|count| *count > 0).ok_or("--roc-threads needs a number above 0")?,
                "--blocking-threads" => return Err("--blocking-threads is gone: a call into Roc holds no thread while it waits (D-027); --roc-threads (ROCX_ROC_THREADS) says how many threads Roc runs on".into()),
                "--describe-sql" => describe_sql = Some(PathBuf::from(value()?)),
                "--sql-database" => sql_database = Some(value()?),
                "--tls-cert" => tls_cert = Some(PathBuf::from(value()?)),
                "--tls-key" => tls_key = Some(PathBuf::from(value()?)),
                "--help" | "-h" => return Err(USAGE.into()),
                other => return Err(format!("unknown argument {other} (--help lists them)")),
            }
        }
        let address =
            format!("{host}:{port}").parse().map_err(|error| format!("{host}:{port}: {error}"))?;
        let live_beat = Duration::from_millis(live_beat_ms);
        let public_url = public_url.map(|url| public(&url)).transpose()?;
        let tls = match (tls_cert, tls_key) {
            (Some(cert), Some(key)) => {
                Some(tokio_rustls::TlsAcceptor::from(crate::tls::server_config(&cert, &key)?))
            }
            (None, None) => None,
            _ => return Err("--tls-cert and --tls-key go together".into()),
        };
        Ok(Config {
            address,
            statics,
            files,
            context,
            database_url,
            actor_idle_ms,
            actor_mailbox,
            kv_max_mb,
            images_dir,
            images_max_mb,
            images_wait,
            max_body,
            public_url,
            dev,
            debug,
            test,
            live_beat,
            roc_threads,
            describe_sql,
            sql_database,
            tls,
        })
    }
}

/// A size as `--max-body` (`MAX_BODY`) takes it: bytes (`16777216`), or a number of KiB, MiB or GiB
/// (`64MiB`, `512 KiB`; the unit in any case). 0 is refused: a body is read whole, so there is always
/// a limit.
fn size(given: &str) -> Result<usize, String> {
    let trimmed = given.trim();
    let split = trimmed.find(|c: char| !c.is_ascii_digit()).unwrap_or(trimmed.len());
    let (digits, unit) = trimmed.split_at(split);
    let unit = match unit.trim().to_ascii_lowercase().as_str() {
        "" | "b" => 1,
        "kib" => 1 << 10,
        "mib" => 1 << 20,
        "gib" => 1 << 30,
        _ => 0,
    };
    let bytes =
        digits.parse::<usize>().ok().filter(|_| unit > 0).and_then(|count| count.checked_mul(unit));
    match bytes {
        Some(0) => {
            Err("needs a size above 0 (a body is read whole: there is always a limit)".into())
        }
        Some(bytes) => Ok(bytes),
        None => Err(format!("needs a size in bytes, or in KiB, MiB or GiB (64MiB), not {given:?}")),
    }
}

/// A public URL as given (`--public-url`, `PUBLIC_URL`): an http(s) URL, without the `/` at its end.
fn public(url: &str) -> Result<String, String> {
    let trimmed = url.trim().trim_end_matches('/');
    let host = trimmed.strip_prefix("https://").or_else(|| trimmed.strip_prefix("http://"));
    match host {
        Some(host) if !host.is_empty() && !host.contains(char::is_whitespace) => {
            Ok(trimmed.to_string())
        }
        _ => {
            Err(format!("--public-url (PUBLIC_URL) needs an http:// or https:// URL, not {url:?}"))
        }
    }
}

/// Where the server listens, as a URL (`http://127.0.0.1:8080`): its own address, the port it was
/// given (the system's, for `--port 0`); an address that is every one of the machine's is this
/// machine's loopback, the one it can surely be reached at.
pub fn listening_url(address: SocketAddr) -> String {
    let ip = match address.ip() {
        IpAddr::V4(ip) if ip.is_unspecified() => IpAddr::V4(std::net::Ipv4Addr::LOCALHOST),
        IpAddr::V6(ip) if ip.is_unspecified() => IpAddr::V6(std::net::Ipv6Addr::LOCALHOST),
        ip => ip,
    };
    format!("http://{}", SocketAddr::new(ip, address.port()))
}

/// Where people open the app: `listening_url`, as `https://` when the server speaks TLS (D-241).
/// The server's own requests (enhanced:src's, a test's) stay on `listening_url`'s plain HTTP, which
/// it answers from this machine (`plain_answered`), with no certificate to trust.
pub fn shown_url(address: SocketAddr, tls: bool) -> String {
    let url = listening_url(address);
    if tls { url.replacen("http://", "https://", 1) } else { url }
}

/// The address the server listens on, taken before anything else starts: a port in use stops the
/// server there, with nothing running yet to stop.
pub async fn bind(config: &Config) -> Result<TcpListener, String> {
    TcpListener::bind(config.address).await.map_err(|error| format!("{}: {error}", config.address))
}

/// Answers requests on `listener` (`bind`) until `stop` says so; then stops listening and waits (up
/// to `grace`) for the requests and streams being answered.
pub async fn serve(
    listener: TcpListener,
    config: Config,
    mut stop: watch::Receiver<bool>,
    grace: Duration,
) -> std::io::Result<()> {
    // The address in the message itself: what starts the server reads it there.
    // What `--env-file`'s file set, now that the log is set up (D-088).
    if let Some((file, set, kept)) = crate::dotenv::read() {
        logging::info(
            "rocx server: settings read",
            &[("file", file.into()), ("set", set.into()), ("kept", kept.into())],
        );
    }
    let shown = shown_url(listener.local_addr()?, config.tls.is_some());
    let at = if config.tls.is_some() {
        shown.clone()
    } else {
        format!("http://{}", listener.local_addr()?)
    };
    logging::info(&format!("rocx server: {at} (Roc, native)"), &[]);
    // Under --dev, the places to open, under the address (D-111): the platform gathered them from
    // the plugins as it started. A path is the server's; a whole URL, as it is.
    let links = logging::links();
    if !links.is_empty() {
        let base = shown.clone();
        let items: Vec<(String, String)> = links
            .into_iter()
            .map(|(label, at)| {
                (
                    label,
                    if at.starts_with("http://") || at.starts_with("https://") {
                        at
                    } else {
                        format!("{base}{at}")
                    },
                )
            })
            .collect();
        logging::listing("rocx server: links", &items);
    }
    set_version(&config);
    set_manifest(&config);
    set_hashed(&config);
    set_engine(&config);
    let config = Arc::new(config);
    let graceful = GracefulShutdown::new();
    loop {
        tokio::select! {
            accepted = listener.accept() => {
                let Ok((stream, address)) = accepted else { continue };
                unacknowledged_deadline(&stream);
                let config = config.clone();
                let peer = peer_of(address);
                let watcher = graceful.watcher();
                let Some(acceptor) = config.tls.clone() else {
                    let service = service_fn(move |request| answer(request, config.clone(), peer.clone(), Secure::Yes));
                    let connection = http1::Builder::new().serve_connection(TokioIo::new(stream), service);
                    tokio::spawn(watcher.watch(connection));
                    continue;
                };
                // With TLS (D-241), what the client says first tells which it speaks: a TLS
                // handshake starts with 0x16, and an HTTP request with a method's letter.
                tokio::spawn(async move {
                    let mut first = [0u8; 1];
                    let peeked = tokio::time::timeout(HANDSHAKE, stream.peek(&mut first)).await;
                    if !matches!(peeked, Ok(Ok(1))) {
                        return;
                    }
                    if first[0] != 0x16 {
                        let service = service_fn(move |request| answer(request, config.clone(), peer.clone(), Secure::No));
                        let connection = http1::Builder::new().serve_connection(TokioIo::new(stream), service);
                        let _ = watcher.watch(connection).await;
                        return;
                    }
                    let Ok(Ok(secured)) = tokio::time::timeout(HANDSHAKE, acceptor.accept(stream)).await else {
                        return;
                    };
                    let service = service_fn(move |request| answer(request, config.clone(), peer.clone(), Secure::Yes));
                    let connection = http1::Builder::new().serve_connection(TokioIo::new(secured), service);
                    let _ = watcher.watch(connection).await;
                });
            }
            _ = stop.changed() => break,
        }
    }
    drop(listener);
    // Under --dev, the pages' reload streams end now, or the stop would wait for them (`dev`).
    crate::dev::stopping();
    tokio::select! {
        _ = graceful.shutdown() => {}
        _ = tokio::time::sleep(grace) => logging::warn("rocx server: stopped with requests still being answered", &[]),
    }
    Ok(())
}

// Under --dev, every page loads the reload script. It is a file (`/__reload.js`), not inline, so a
// CSP that allows only the site's own scripts (`script-src 'self'`, as packages/guard's does)
// allows it too. A page in a frame (a story in the dev catalog, beside others) leaves reloading to
// the page around it, which reloads it too: each held stream is one of the six connections a
// browser makes to a host, and a seventh frame's would wait for one forever.
const RELOAD: &str = r#"<script src="/__reload.js" data-rocx></script>"#;
// It also shows a failed build's reports over the page (`failed`: an overlay of its own, in a shadow
// root, styled by a constructed sheet, which a page's CSP doesn't stop; closed by its button, a click
// beside it or Esc), and reloads when rocx dev says so (`reload`: the app's `static/` changed). D-240.
const RELOAD_JS: &str = include_str!("reload.js");

fn full(status: StatusCode, content_type: &str, body: impl Into<Bytes>) -> Response<Body> {
    let mut response = Response::new(Full::new(body.into()).boxed());
    *response.status_mut() = status;
    response.headers_mut().insert(CONTENT_TYPE, HeaderValue::from_str(content_type).unwrap());
    response
}

/// Under --dev, what a phone's dev client said (D-063's dev mode, `rocx dev --android`): its log,
/// a JSON array of `{"level":"D"|"I"|"W"|"E","text":…}`, logged here with `from=phone`, so it shows
/// where rocx dev runs, on Wi-Fi as on USB.
async fn phone_log(request: Request<Incoming>, config: &Config) -> Response<Body> {
    let body = match Limited::new(request.into_body(), config.max_body).collect().await {
        Ok(collected) => collected.to_bytes(),
        Err(_) => return full(StatusCode::PAYLOAD_TOO_LARGE, "text/plain", "too long"),
    };
    let Ok(serde_json::Value::Array(lines)) = serde_json::from_slice::<serde_json::Value>(&body)
    else {
        return full(StatusCode::BAD_REQUEST, "text/plain", "a JSON array of {level, text}");
    };
    for line in lines {
        let text = line.get("text").and_then(|text| text.as_str()).unwrap_or("");
        let level = match line.get("level").and_then(|level| level.as_str()) {
            Some("D") => crate::logging::Level::Debug,
            Some("W") => crate::logging::Level::Warn,
            Some("E") => crate::logging::Level::Error,
            _ => crate::logging::Level::Info,
        };
        crate::logging::log(level, text, &[("from", "phone".into())]);
    }
    full(StatusCode::NO_CONTENT, "text/plain", "")
}

/// The address a connection came from, as `Server.Request`'s `peer` has it: the IP alone (no port),
/// an IPv4 client of a dual-stack listener as IPv4 (`203.0.113.7`, not `::ffff:203.0.113.7`).
fn peer_of(address: SocketAddr) -> String {
    address.ip().to_canonical().to_string()
}

/// Whether a connection came over TLS, or the server has none (`Yes`), or is plain HTTP to a server
/// with TLS (`No`: `plain_answered`).
#[derive(Clone, Copy)]
enum Secure {
    Yes,
    No,
}

/// How long a connection to a server with TLS has to say its first byte, and then to finish its
/// handshake.
const HANDSHAKE: Duration = Duration::from_secs(10);

/// Plain HTTP to a server with TLS (D-241) is answered only for this machine's own requests:
/// rocx dev's word to its pages (`dev`), enhanced:src's reads of the app's routes, a test's. A browser
/// says it would rather have HTTPS (`Upgrade-Insecure-Requests: 1`, on every page it opens), and
/// anyone else on the network gets HTTPS whatever it says: both are sent to the same address under
/// `https://`. A temporary redirect, so a browser doesn't keep it for when the server has no TLS.
fn plain_answered<B>(request: &Request<B>, peer: &str) -> Option<Response<Body>> {
    let local = peer.parse::<IpAddr>().is_ok_and(|ip| ip.is_loopback());
    let upgrade = request
        .headers()
        .get("upgrade-insecure-requests")
        .is_some_and(|value| value.as_bytes().trim_ascii() == b"1");
    if local && !upgrade {
        return None;
    }
    // Where to send it: the address it asked for. Without one it can be sent to (no `Host`), refused
    // all the same, never answered in plain.
    let path = request.uri().path_and_query().map(|path| path.as_str()).unwrap_or("/");
    let location = request
        .headers()
        .get(hyper::header::HOST)
        .and_then(|host| host.to_str().ok())
        .and_then(|host| HeaderValue::from_str(&format!("https://{host}{path}")).ok());
    let Some(location) = location else {
        return Some(full(StatusCode::BAD_REQUEST, "text/plain", "this server speaks HTTPS"));
    };
    let mut response =
        full(StatusCode::TEMPORARY_REDIRECT, "text/plain", "this server speaks HTTPS");
    response.headers_mut().insert(hyper::header::LOCATION, location);
    response.headers_mut().insert(VARY, HeaderValue::from_static("upgrade-insecure-requests"));
    response.headers_mut().insert(CACHE_CONTROL, HeaderValue::from_static("no-store"));
    Some(response)
}

async fn answer(
    request: Request<Incoming>,
    config: Arc<Config>,
    peer: String,
    secure: Secure,
) -> Result<Response<Body>, Infallible> {
    let mut response = answered(request, config, peer, secure).await?;
    unkept(&mut response);
    Ok(response)
}

/// `response` with `cache-control: no-store` where it says nothing itself and is no answer to keep: an
/// error, or a redirect that isn't for good. What is between (a CDN) keeps these by rules of its
/// own, by the address's extension: a 404 for `/rocx/start.js`, asked for while a deploy was under
/// way, was answered for hours after the file was there, and a stylesheet that is gone may be a
/// redirect to a sign-in page.
fn unkept<B>(response: &mut Response<B>) {
    let status = response.status();
    let passing = status.is_client_error()
        || status.is_server_error()
        || matches!(
            status,
            StatusCode::FOUND | StatusCode::SEE_OTHER | StatusCode::TEMPORARY_REDIRECT
        );
    if passing && !response.headers().contains_key(CACHE_CONTROL) {
        response.headers_mut().insert(CACHE_CONTROL, HeaderValue::from_static("no-store"));
    }
}

/// The answer to a request (`answer`), before `unkept`.
async fn answered(
    request: Request<Incoming>,
    config: Arc<Config>,
    peer: String,
    secure: Secure,
) -> Result<Response<Body>, Infallible> {
    if let Secure::No = secure
        && let Some(redirect) = plain_answered(&request, &peer)
    {
        return Ok(redirect);
    }
    let path = rocx_engine::url::decode(request.uri().path(), false);
    // A browser asking whether the path is one of the app's pages (D-226), for a link it is about
    // to follow or fetch ahead: what the host itself answers is none, said without sending it.
    if asks_page(&request) && host_answers(&config, &path) {
        return Ok(not_a_page());
    }
    if config.dev && path == "/__reload" {
        // A page notices the server went (a rebuild) when this breaks, and reloads when it can
        // connect again; meanwhile it hears what rocx dev says (a failed build, `static/` changed).
        return Ok(crate::dev::stream());
    }
    if config.dev
        && let Some(what) =
            path.strip_prefix("/__rocx/dev/").filter(|what| matches!(*what, "failed" | "reload"))
    {
        return Ok(crate::dev::told(request, what, &peer).await);
    }
    if config.dev && path == "/__rocx/dev/log" && request.method() == hyper::Method::POST {
        return Ok(phone_log(request, &config).await);
    }
    if config.dev && path == "/__reload.js" {
        let mut response = full(StatusCode::OK, "text/javascript", RELOAD_JS);
        response.headers_mut().insert(CACHE_CONTROL, HeaderValue::from_static("no-store"));
        return Ok(response);
    }
    // A plugin's file (D-050): before the app and its middleware, so a guard never blocks a
    // service worker or a page's script.
    if let Some(response) = crate::files::answer(&request, &path, config.dev) {
        return Ok(response);
    }
    if config.debug && path == "/__rocx/plugin-files" {
        return Ok(full(StatusCode::OK, "application/json", crate::files::listed()));
    }
    // The tab's stream of its channels, and what its pages say on them: the host's, not Roc's
    // (Roc runs only briefly, for each channel's check and hooks: `channels`).
    if path == "/rocx/live" {
        return Ok(channels::stream(request, &config, peer));
    }
    if path == "/rocx/live/send" {
        return Ok(channels::send(request, config, peer).await);
    }
    if config.debug && path == "/__rocx/allocations" {
        return Ok(full(StatusCode::OK, "text/plain", roc::live_allocations().to_string()));
    }
    if matches!(*request.method(), Method::GET | Method::HEAD) {
        #[cfg(feature = "images")]
        if path.starts_with(crate::images::URL_PREFIX) {
            return Ok(image_copy(&path).await);
        }
        let query = request.uri().query();
        let (method, headers) = (request.method(), request.headers());
        if let Some(response) = file(&config, hashed(), &path, query, method, headers).await {
            return Ok(response);
        }
    }
    Ok(from_roc(request, config, peer).await)
}

/// Whether a request asks if its path is one of the app's pages (`Server.asks_page`, D-226): a
/// GET or HEAD with `x-rocx-page: ask`, which a browser sends when its root has no table of the
/// app's pages, before it navigates to a path or fetches it ahead.
fn asks_page<B>(request: &Request<B>) -> bool {
    matches!(*request.method(), Method::GET | Method::HEAD)
        && request.headers().get("x-rocx-page").is_some_and(|value| value.as_bytes() == b"ask")
}

/// Whether the host itself answers a GET at `path`, before the app: its own paths (the tab's
/// stream, a dev server's reload, the debug pages), a plugin's file, a resized image, a static
/// file. None of them is a page.
fn host_answers(config: &Config, path: &str) -> bool {
    #[cfg(feature = "images")]
    if path.starts_with(crate::images::URL_PREFIX) {
        return true;
    }
    (config.dev && matches!(path, "/__reload" | "/__reload.js" | "/__rocx/dev/log"))
        || (config.debug && matches!(path, "/__rocx/plugin-files" | "/__rocx/allocations"))
        || matches!(path, "/rocx/live" | "/rocx/live/send")
        || crate::files::has(path)
        || file_at(config, path).is_some()
        || hashed_now(config, hashed(), path).is_some()
}

/// The answer to `asks_page` where the path is no page (`Server.not_a_page`): 204,
/// `x-rocx-page: none`, no body, kept by no cache. The browser then loads the path itself, once.
fn not_a_page() -> Response<Body> {
    let mut response = Response::new(Full::new(Bytes::new()).boxed());
    *response.status_mut() = StatusCode::NO_CONTENT;
    let headers = response.headers_mut();
    headers.insert("x-rocx-page", HeaderValue::from_static("none"));
    headers.insert(CACHE_CONTROL, HeaderValue::from_static("no-store"));
    headers.insert(hyper::header::VARY, HeaderValue::from_static("x-rocx-page"));
    response
}

/// The file at `path`: one given by `--file`, or one in a `--static` directory (never outside it).
fn file_at(config: &Config, path: &str) -> Option<PathBuf> {
    match config.files.iter().find(|(at, _)| at == path) {
        Some((_, file)) => Some(file.clone()),
        None => {
            let relative = Path::new(path.trim_start_matches('/'));
            if path.ends_with('/')
                || relative.components().any(|part| !matches!(part, Component::Normal(_)))
            {
                return None;
            }
            config
                .statics
                .iter()
                .map(|dir| dir.join(relative))
                .find(|candidate| candidate.is_file())
        }
    }
}

/// How long what a file is answered with may be kept, by a browser and by what is between (a CDN).
enum Keep {
    /// A year, never asked for again: its address changes when its content does.
    Forever,
    /// By nobody: it isn't what its address names.
    Never,
    /// As long as anyone likes, asked again before each use: a 304 while it is the same (`file_tag`).
    Asked,
}

impl Keep {
    fn header(self) -> HeaderValue {
        HeaderValue::from_static(match self {
            Keep::Forever => IMMUTABLE,
            Keep::Never => "no-store",
            Keep::Asked => "no-cache",
        })
    }
}

/// A file for `path` (`file_at`), answered as the request's `query`, `method` and headers (`asked`)
/// say: one named by its content is kept a year, and so is a page's own file asked for with this run's
/// version (`version`, D-148), or by a name the build's list has (`Hashed`, D-281). Any other is asked
/// for again each time (`no-cache`, D-280), and answered 304 with no body when the browser's copy is
/// still the file (`sent_file`, D-223). Under --dev nothing is kept, and no copy is sent. Either way
/// a part of it is sent to a request for one (`file_answer`, D-285).
async fn file(
    config: &Config,
    hashed: &Hashed,
    path: &str,
    query: Option<&str>,
    method: &Method,
    asked: &HeaderMap,
) -> Option<Response<Body>> {
    let Some(found) = file_at(config, path) else {
        // A name another release gave a file (D-281): the file there is today, kept by nobody.
        let now = file_at(config, &hashed_now(config, hashed, path)?)?;
        return sent_file(&now, Keep::Never, method, asked).await;
    };
    if config.dev {
        let mut response =
            file_answer(&found, content_type(&found), None, method, asked).await.ok()?;
        response.headers_mut().insert(CACHE_CONTROL, HeaderValue::from_static("no-store"));
        return Some(response);
    }
    let named = named_by_content(path) || versioned(path, query) || hashed.names.contains(path);
    sent_file(&found, if named { Keep::Forever } else { Keep::Asked }, method, asked).await
}

/// The file at `found`, answered to a request with the headers `asked`: whole, or 304 when it has
/// the file already (`file_tag`), as a plugin's file is (`files::answer`). A file with a copy beside
/// it in a coding (`copy_of`: brotli's, D-229, or gzip's, D-225) is answered with the copy the
/// request takes best (`compression::chosen`: by its weights, brotli's before gzip's between
/// equals), and says either way that its answer depends on that (`vary`). A request for a part of it
/// is sent that part (`file_answer`) of what it would be sent whole, the file or the copy: a copy's
/// parts make up the copy, and its tag says so.
async fn sent_file(
    found: &Path,
    keep: Keep,
    method: &Method,
    asked: &HeaderMap,
) -> Option<Response<Body>> {
    let meta = tokio::fs::metadata(found).await.ok()?;
    let mut copies = Vec::new();
    for coding in Coding::BEST_FIRST {
        if let Some(copy) = copy_of(found, &meta, coding).await {
            copies.push((coding, copy));
        }
    }
    let varies = !copies.is_empty();
    let offered: Vec<Coding> = copies.iter().map(|(coding, _)| *coding).collect();
    let zipped = compression::chosen(&compression::accepted(asked), &offered)
        .and_then(|chosen| copies.into_iter().find(|(coding, _)| *coding == chosen));
    // A copy is another answer than the file, so it has a tag of its own.
    let (sent, tag) = match &zipped {
        Some((coding, (copy, copy_meta))) => {
            (copy.as_path(), file_tag(copy, copy_meta, &format!("{}-", coding.short())).await?)
        }
        None => (found, file_tag(found, &meta, "").await?),
    };
    let known = asked.get(IF_NONE_MATCH).and_then(|value| value.to_str().ok());
    let mut response = if known.is_some_and(|given| names_tag(given, &tag)) {
        let mut unchanged = Response::new(Full::new(Bytes::new()).boxed());
        *unchanged.status_mut() = StatusCode::NOT_MODIFIED;
        unchanged
    } else {
        let mut answer =
            file_answer(sent, content_type(found), Some(&tag), method, asked).await.ok()?;
        if let Some((coding, _)) = zipped {
            answer.headers_mut().insert(CONTENT_ENCODING, coding.header());
        }
        answer
    };
    if varies {
        compression::vary(response.headers_mut());
    }
    // A range past the file's end is an error, kept by nobody (`unkept`).
    if response.status() != StatusCode::RANGE_NOT_SATISFIABLE {
        response.headers_mut().insert(CACHE_CONTROL, keep.header());
    }
    if let Ok(tag) = HeaderValue::from_str(&tag) {
        response.headers_mut().insert(ETAG, tag);
    }
    Some(response)
}

/// The file at `path` as the answer to a request with the headers `asked`, `tag` its ETag if it is
/// sent one: whole, or the part a GET's `Range` asks for (`part_of`, D-285), unless its `If-Range`
/// says the client has another file's beginning (`still`).
async fn file_answer(
    path: &Path,
    content_type: &'static str,
    tag: Option<&str>,
    method: &Method,
    asked: &HeaderMap,
) -> std::io::Result<Response<Body>> {
    let said = |name| asked.get(name).and_then(|value: &HeaderValue| value.to_str().ok());
    let range = said(RANGE).filter(|_| method == Method::GET && still(said(IF_RANGE), tag, None));
    let (part, body) = file_part(path, range, method == Method::HEAD).await?;
    let mut response = Response::new(body);
    *response.status_mut() = part.status;
    let headers = response.headers_mut();
    headers.insert(CONTENT_TYPE, HeaderValue::from_static(content_type));
    headers.insert(ACCEPT_RANGES, HeaderValue::from_static("bytes"));
    headers.insert(CONTENT_LENGTH, HeaderValue::from(part.length));
    if let Some(range) = part.range.and_then(|range| HeaderValue::from_str(&range).ok()) {
        headers.insert(CONTENT_RANGE, range);
    }
    Ok(response)
}

/// The copy in `coding` of the file at `found` that `rocx build` wrote beside it (`<name>.br`,
/// `<name>.gz`), with its details, when it is a copy of the file as it is now (`meta`, its
/// details): one of the file as it was before an edit in place is never sent. Checked by content
/// (`is_copy_of`), not by which is newer, since a deploy that copies the files one by one gives
/// each the time it was copied; and once for the two as they are (`COPIES`), not at each request.
async fn copy_of(
    found: &Path,
    meta: &std::fs::Metadata,
    coding: Coding,
) -> Option<(PathBuf, std::fs::Metadata)> {
    let mut name = found.as_os_str().to_owned();
    name.push(".");
    name.push(coding.short());
    let copy = PathBuf::from(name);
    let copy_meta = tokio::fs::metadata(&copy).await.ok()?;
    if !copy_meta.is_file() {
        return None;
    }
    let stamps = (Stamp::of(meta), Stamp::of(&copy_meta));
    let key = (found.to_path_buf(), coding);
    let checked = |copies: &HashMap<(PathBuf, Coding), Checked>| {
        copies.get(&key).filter(|checked| checked.stamps == stamps).map(|checked| checked.same)
    };
    let known = checked(&COPIES.locked());
    let same = match known {
        Some(same) => same,
        None => {
            let same = match (tokio::fs::read(found).await, tokio::fs::read(&copy).await) {
                (Ok(file), Ok(zipped)) => is_copy_of(coding, &zipped, &file),
                _ => false,
            };
            COPIES.locked().insert(key, Checked { stamps, same });
            same
        }
    };
    same.then_some((copy, copy_meta))
}

/// A file's copy as it was last checked (`copy_of`): the two then, and whether the copy was the
/// file's.
struct Checked {
    stamps: (Stamp, Stamp),
    same: bool,
}

/// The copies checked so far, by their file's path and coding: an entry for each copy a file has,
/// so at most twice as many as the files the server serves.
static COPIES: LazyLock<Mutex<HashMap<(PathBuf, Coding), Checked>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// Whether `zipped`, a copy in `coding`, holds `file`. A gzip file says so by its end: the CRC-32
/// and the length (its low 32 bits) of what it compressed. Brotli's says nothing of the kind, so it
/// is decompressed (once for the two as they are: `COPIES`), no further than a byte past the file's
/// length.
fn is_copy_of(coding: Coding, zipped: &[u8], file: &[u8]) -> bool {
    match coding {
        Coding::Gzip => is_gzip_of(zipped, file),
        Coding::Brotli => {
            use std::io::Read;
            let mut out = Vec::with_capacity(file.len() + 1);
            let read = brotli::Decompressor::new(zipped, 4096)
                .take(file.len() as u64 + 1)
                .read_to_end(&mut out);
            read.is_ok() && out == file
        }
    }
}

/// Whether `zipped`, a gzip file, ends with the CRC-32 and the length of `file`.
fn is_gzip_of(zipped: &[u8], file: &[u8]) -> bool {
    let Some((_, end)) = zipped.split_last_chunk::<8>() else { return false };
    let number = |at: usize| u32::from_le_bytes([end[at], end[at + 1], end[at + 2], end[at + 3]]);
    zipped.starts_with(&[0x1f, 0x8b]) && number(4) == file.len() as u32 && number(0) == crc32(file)
}

/// The CRC-32 that gzip ends with (IEEE 802.3's, reflected: zlib's `crc32`).
fn crc32(bytes: &[u8]) -> u32 {
    const TABLE: [u32; 256] = {
        let mut table = [0u32; 256];
        let mut at = 0;
        while at < 256 {
            let mut value = at as u32;
            let mut bit = 0;
            while bit < 8 {
                value = if value & 1 == 1 { 0xedb8_8320 ^ (value >> 1) } else { value >> 1 };
                bit += 1;
            }
            table[at] = value;
            at += 1;
        }
        table
    };
    !bytes
        .iter()
        .fold(!0u32, |crc, byte| TABLE[((crc ^ *byte as u32) & 0xff) as usize] ^ (crc >> 8))
}

/// What tells, while the server runs, that a file is the one it read before: its size, when it was
/// written, when anything of it last changed (an edit that puts the time back changes this) and which
/// file it is. Never sent: two releases of an image have files of one size and one time (0, D-099).
#[derive(Clone, Copy, PartialEq)]
struct Stamp {
    size: u64,
    written: (i64, i64),
    changed: (i64, i64),
    inode: u64,
}

impl Stamp {
    fn of(meta: &std::fs::Metadata) -> Stamp {
        use std::os::unix::fs::MetadataExt;
        Stamp {
            size: meta.size(),
            written: (meta.mtime(), meta.mtime_nsec()),
            changed: (meta.ctime(), meta.ctime_nsec()),
            inode: meta.ino(),
        }
    }
}

/// The files' tags worked out so far (`file_tag`), each with the file as it was then: an entry for
/// each file (or copy) asked for, so at most three times as many as the files the server serves.
static TAGS: LazyLock<Mutex<HashMap<PathBuf, (Stamp, String)>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// The `ETag` of the file at `path` (`meta`, its details), from its bytes (`files::tag_of`), after
/// `prefix` (a copy's coding): the same bytes deployed again keep their tag, and others never share
/// one, whatever their size and time. Read once for the file as it is, not at each request, a chunk at
/// a time.
async fn file_tag(path: &Path, meta: &std::fs::Metadata, prefix: &str) -> Option<String> {
    let stamp = Stamp::of(meta);
    let known =
        TAGS.locked().get(path).filter(|(then, _)| *then == stamp).map(|(_, tag)| tag.clone());
    if known.is_some() {
        return known;
    }
    let (from, prefix) = (path.to_path_buf(), prefix.to_string());
    let read = move || crate::files::tag_read(&prefix, std::fs::File::open(from)?);
    let tag = tokio::task::spawn_blocking(read).await.ok()?.ok()?;
    TAGS.locked().insert(path.to_path_buf(), (stamp, tag.clone()));
    Some(tag)
}

/// Whether an `If-None-Match` names `etag` (quoted, as the answer's `ETag` has it): `*`, or the
/// tag among those it lists, weak or not.
pub fn names_tag(given: &str, etag: &str) -> bool {
    given.split(',').any(|tag| {
        let tag = tag.trim();
        tag == "*" || tag.trim_start_matches("W/") == etag
    })
}

/// What a page loads to start (D-148): start.js (the engine's page side and the bootstrap, D-158)
/// and the app's wasm, whose names are fixed (start.js asks for the wasm beside it, and a page's
/// bootstrap names it), and the engine's wasm where it isn't named by its bytes (`ENGINE`).
pub const BOOTSTRAP: [&str; 3] = ["/rocx/start.js", "/rocx/app.wasm", "/rocx/engine.wasm"];

/// The engine's wasm beside the app's (D-279), by its file's name, as the server found it when it
/// started: a build's `engine-<hash>.wasm`, which a browser keeps for good, or `rocx dev`'s
/// `engine.wasm`. A page's document asks for it early (rocx-engine's `server::render`).
static ENGINE: std::sync::OnceLock<Option<String>> = std::sync::OnceLock::new();

/// The engine's wasm (`ENGINE`), once `serve` has looked for it.
pub fn engine() -> Option<&'static str> {
    ENGINE.get().and_then(|name| name.as_deref())
}

/// Finds `ENGINE` among the files `config` serves; the first call's stays.
pub fn set_engine(config: &Config) {
    let _ = ENGINE.set(engine_among(config));
}

fn engine_among(config: &Config) -> Option<String> {
    let beside = file_at(config, "/rocx/app.wasm")?;
    let named = std::fs::read_dir(beside.parent()?)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|entry| entry.file_name().into_string().ok())
        .filter(|name| name.starts_with("engine-") && name.ends_with(".wasm"))
        .find(|name| named_by_content(&format!("/rocx/{name}")));
    named.or_else(|| file_at(config, "/rocx/engine.wasm").map(|_| "engine.wasm".to_string()))
}

/// This run's version of the page's own files (D-148): FNV-1a, 64 bits in 16 hex digits, over each of
/// `BOOTSTRAP`'s paths and bytes as the server found them when it started; none under --dev, or
/// with none of them. A page's bootstrap names start.js with it (`/rocx/start.js?v=<version>`, by
/// rocx-engine's `server::render`), start.js asks for the others with the same `?v=`, and a request with it is
/// answered to be kept a year, as a file named by its content is: another build's files make another
/// version, so a browser keeps them until a deploy and asks again after. A page from before a deploy
/// asks with the old one and is answered today's files, not kept, as every file was before.
static VERSION: std::sync::OnceLock<Option<String>> = std::sync::OnceLock::new();

/// This run's version (`VERSION`), once `serve` has worked it out.
pub fn version() -> Option<&'static str> {
    VERSION.get().and_then(|version| version.as_deref())
}

/// The app's wasm's manifest, where the wasm is split by page (D-226): `rocx/pages.txt` as the
/// server found it when it started, line N the chunks page N loads beside main, then the `<Lazy>`
/// parts it may show with theirs (D-254). A page's bootstrap names them (`data-chunks`,
/// `data-parts`, by rocx-engine's `server::render`), by the number the page's root said. None
/// where there is no such file: the wasm is one file.
static MANIFEST: std::sync::OnceLock<Option<Vec<String>>> = std::sync::OnceLock::new();

/// Where the manifest is served from.
const MANIFEST_PATH: &str = "/rocx/pages.txt";

/// The chunks each page loads (`MANIFEST`), once `serve` has read it.
pub fn chunks() -> rocx_engine::server::Chunks<'static> {
    match MANIFEST.get().and_then(|manifest| manifest.as_deref()) {
        Some(lines) => rocx_engine::server::Chunks::Manifest(lines),
        None => rocx_engine::server::Chunks::Whole,
    }
}

/// Reads `MANIFEST` from the files `config` serves; the first call's stays.
pub fn set_manifest(config: &Config) {
    let _ = MANIFEST.set(
        file_at(config, MANIFEST_PATH)
            .and_then(|path| std::fs::read_to_string(path).ok())
            .map(|text| manifest_of(&text)),
    );
}

/// A manifest's lines: each page's words (its chunks' names, then its parts'), one space between.
fn manifest_of(text: &str) -> Vec<String> {
    text.lines().map(|line| line.split_whitespace().collect::<Vec<_>>().join(" ")).collect()
}

/// The files `rocx build` named by their content (D-281): the app's own that its pages name
/// (`/theme-0123456789abcdef.css`) and its components' stylesheets, as the build listed them. Known by
/// that list, never by the look of a name: a photo the app itself calls `photo-0123456789abcdef.png`
/// may change under it.
#[derive(Default)]
struct Hashed {
    names: HashSet<String>,
    /// Each one by its name without the hash (`without_hash`); none where two have one.
    now: HashMap<String, Option<String>>,
}

impl Hashed {
    fn of(listed: &str) -> Hashed {
        let mut found = Hashed::default();
        for name in listed.lines().filter(|line| line.starts_with('/')) {
            found.names.insert(name.to_string());
            if let Some(plain) = without_hash(name) {
                found.now.entry(plain).and_modify(|now| *now = None).or_insert(Some(name.into()));
            }
        }
        found
    }
}

static HASHED: std::sync::OnceLock<Hashed> = std::sync::OnceLock::new();

/// Where the build's list of them is served from.
const HASHED_PATH: &str = "/rocx/files.txt";

fn hashed() -> &'static Hashed {
    static NONE: LazyLock<Hashed> = LazyLock::new(Hashed::default);
    HASHED.get().unwrap_or(&NONE)
}

/// Reads `HASHED` from the files `config` serves; the first call's stays. Under --dev there are
/// none.
pub fn set_hashed(config: &Config) {
    let listed = if config.dev { None } else { file_at(config, HASHED_PATH) };
    let _ = HASHED.set(
        listed
            .and_then(|path| std::fs::read_to_string(path).ok())
            .map(|text| Hashed::of(&text))
            .unwrap_or_default(),
    );
}

/// Where the file is that a name with a hash was given to, when the server has none by that name: an
/// open tab, a page from a cache or an installed app asks for another release's (D-281). Today's
/// hashed one, or the file by its plain name if no page names it any more. None for a name with no hash,
/// or one there is no file for: the app answers that. Under --dev too, where a phone's app may be a
/// release's.
fn hashed_now(config: &Config, hashed: &Hashed, path: &str) -> Option<String> {
    let plain = without_hash(path)?;
    match hashed.now.get(&plain) {
        Some(now) => now.clone(),
        None => file_at(config, &plain).map(|_| plain),
    }
}

/// `/css/theme.css` for `/css/theme-0123456789abcdef.css`: a name without the hash `rocx build` puts in
/// it (rocx-cli/Hashed.roc's `with_hash`), before its extension. None for a name with none.
fn without_hash(path: &str) -> Option<String> {
    let at = path.rfind('/')? + 1;
    let (folder, name) = path.split_at(at);
    let (stem, extension) = match name.rfind('.') {
        Some(dot) if dot > 0 => name.split_at(dot),
        _ => (name, ""),
    };
    let (lead, hash) = stem.rsplit_once('-')?;
    (!lead.is_empty() && is_hash(hash)).then(|| format!("{folder}{lead}{extension}"))
}

/// Whether `text` is a hash as `rocx build` writes one: 16 lowercase hex digits.
fn is_hash(text: &str) -> bool {
    text.len() == 16 && text.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
}

/// Works out `VERSION` from the files `config` serves; the first call's stays.
pub fn set_version(config: &Config) {
    let _ = VERSION.set(if config.dev {
        None
    } else {
        version_of(
            BOOTSTRAP
                .iter()
                .filter_map(|path| Some((*path, std::fs::read(file_at(config, path)?).ok()?))),
        )
    });
}

/// The version of these files (`VERSION`), each its path and bytes; none for none.
fn version_of<'a>(files: impl Iterator<Item = (&'a str, Vec<u8>)>) -> Option<String> {
    let mut hash: u64 = 0xcbf29ce484222325;
    let mut any = false;
    for (path, bytes) in files {
        any = true;
        for byte in path.bytes().chain([0]).chain(bytes).chain([0]) {
            hash = (hash ^ byte as u64).wrapping_mul(0x100000001b3);
        }
    }
    any.then(|| format!("{hash:016x}"))
}

/// Whether a request at `path` with `query` asks for one of the page's own files at this run's
/// version (`v=<version>` among the query's parameters).
fn versioned(path: &str, query: Option<&str>) -> bool {
    match (version(), query) {
        (Some(version), Some(query)) => {
            BOOTSTRAP.contains(&path)
                && query.split('&').any(|pair| pair.strip_prefix("v=") == Some(version))
        }
        _ => false,
    }
}

/// A copy of a photo `enhanced:src` made (D-125): named by the photo's content and its width, so the
/// browser keeps it for good, as it keeps the app's stylesheet. 404 for a name the server has no
/// copy by (one swept: the page that named it is older than the sweep, and shows the photo's `src`).
#[cfg(feature = "images")]
async fn image_copy(path: &str) -> Response<Body> {
    let found = match crate::images::file_for(path) {
        Some(file) => tokio::fs::read(file).await.ok(),
        None => None,
    };
    match found {
        Some(bytes) => {
            let mut response = full(StatusCode::OK, "image/webp", bytes);
            response.headers_mut().insert(CACHE_CONTROL, HeaderValue::from_static(IMMUTABLE));
            response
        }
        None => full(StatusCode::NOT_FOUND, "text/plain; charset=utf-8", "Not Found".to_string()),
    }
}

/// What a file named by its content is answered with: the browser keeps it a year and never asks
/// again, since another content has another name.
pub const IMMUTABLE: &str = "public, max-age=31536000, immutable";

/// Whether rocx build named the file at `path` by its content, beside start.js
/// (`/rocx/styles-0123456789abcdef.css`, the app's stylesheet): directly under `/rocx/` (the
/// platform's), a name, `-`, 16 lowercase hex digits (its hash), and an extension.
pub fn named_by_content(path: &str) -> bool {
    let Some(name) = path.strip_prefix("/rocx/") else { return false };
    let Some((stem, extension)) = name.rsplit_once('.') else { return false };
    let Some((lead, hash)) = stem.rsplit_once('-') else { return false };
    !name.contains('/') && !lead.is_empty() && !extension.is_empty() && is_hash(hash)
}

/// A file's content type, from its name's extension, in either case (a camera's `IMG_0042.JPG`).
/// Every file `rocx build` compresses (rocx-cli/Release.roc's `compresses`) has one here.
pub fn content_type(path: &Path) -> &'static str {
    let extension =
        path.extension().and_then(|extension| extension.to_str()).map(str::to_ascii_lowercase);
    match extension.as_deref() {
        Some("css") => "text/css; charset=utf-8",
        Some("js" | "mjs") => "text/javascript",
        Some("svg") => "image/svg+xml",
        Some("wasm") => "application/wasm",
        Some("html") => "text/html; charset=utf-8",
        Some("txt") => "text/plain; charset=utf-8",
        Some("json" | "map") => "application/json",
        Some("webmanifest") => "application/manifest+json",
        // No charset: an XML file names its own.
        Some("xml") => "application/xml",
        Some("csv") => "text/csv; charset=utf-8",
        Some("pdf") => "application/pdf",
        Some("png") => "image/png",
        Some("jpg" | "jpeg") => "image/jpeg",
        Some("webp") => "image/webp",
        Some("avif") => "image/avif",
        Some("gif") => "image/gif",
        Some("ico") => "image/x-icon",
        // The dev client, which a phone installs from rocx dev's page (`rocx dev --android --lan`).
        Some("apk") => "application/vnd.android.package-archive",
        Some("woff2") => "font/woff2",
        Some("woff") => "font/woff",
        Some("ttf") => "font/ttf",
        Some("otf") => "font/otf",
        // Films, and their subtitles (`<track>`).
        Some("mp4" | "m4v") => "video/mp4",
        Some("webm") => "video/webm",
        Some("mov") => "video/quicktime",
        Some("vtt") => "text/vtt; charset=utf-8",
        // Sound files, for `Audio.play!`.
        Some("wav") => "audio/wav",
        Some("mp3") => "audio/mpeg",
        Some("ogg" | "oga" | "opus") => "audio/ogg",
        Some("m4a" | "aac") => "audio/mp4",
        Some("flac") => "audio/flac",
        Some("weba") => "audio/webm",
        _ => "application/octet-stream",
    }
}

/// Why a request's body wasn't read (`read_body`).
enum Refused {
    TooLarge,
    Unread,
}

/// How long, and how much of, what follows a body over the limit is read and dropped before the
/// 413 (`read_body`).
const LINGER: Duration = Duration::from_secs(5);
const MOST_DROPPED: usize = 64 << 20;

/// A request's body, read up to `max` bytes. Past it, what the client still sends is read and
/// dropped, for up to `LINGER` and `MOST_DROPPED` bytes, and then it is refused: a client still
/// sending what it said it would has sent it by then, and reads the 413. Answered at once, with the
/// rest unread, the connection would be reset under the client's upload, which fails its write
/// (EPIPE) before it reads the answer.
async fn read_body(mut body: Incoming, max: usize) -> Result<Bytes, Refused> {
    let mut read = bytes::BytesMut::new();
    while let Some(frame) = body.frame().await {
        let Ok(frame) = frame else { return Err(Refused::Unread) };
        if let Ok(data) = frame.into_data() {
            if read.len() + data.len() > max {
                drop(read);
                let _ = tokio::time::timeout(LINGER, async {
                    let mut dropped = 0;
                    while dropped < MOST_DROPPED {
                        match body.frame().await {
                            Some(Ok(frame)) => {
                                dropped += frame.data_ref().map_or(0, |data| data.len())
                            }
                            _ => break,
                        }
                    }
                })
                .await;
                return Err(Refused::TooLarge);
            }
            read.extend_from_slice(&data);
        }
    }
    Ok(read.freeze())
}

/// The Roc app's answer: a page or an endpoint.
async fn from_roc(request: Request<Incoming>, config: Arc<Config>, peer: String) -> Response<Body> {
    let method = request.method().clone();
    let target = target(request.uri());
    // What the request says of how the answer may be sent (`compression::answered`), read before
    // its body is.
    let client = compression::Client::of(request.headers(), request.uri().path());
    // Under --dev a crash answers a browser's page with a page (`dev::crash_page`), which reloads.
    let wants_html = request
        .headers()
        .get(hyper::header::ACCEPT)
        .is_some_and(|accept| accept.to_str().is_ok_and(|accept| accept.contains("text/html")));
    // `x-rocx-channel` and `x-rocx-tab` are the host's own, on its requests about a channel
    // (`channels`): never passed on from anyone else. The tags of answers the host sent compressed
    // have the app's own beside them (`compression::Client::untagged`).
    let headers: String = request
        .headers()
        .iter()
        .filter(|(name, _)| !matches!(name.as_str(), "x-rocx-channel" | "x-rocx-tab"))
        .map(|(name, value)| {
            let value = client.untagged(name, &String::from_utf8_lossy(value.as_bytes()));
            format!("{}: {value}\n", name.as_str())
        })
        .collect();
    // Read up to the limit, and refused as it passes it (`read_body`).
    let body = match read_body(request.into_body(), config.max_body).await {
        Ok(body) => body,
        Err(Refused::TooLarge) => {
            return full(
                StatusCode::PAYLOAD_TOO_LARGE,
                "text/plain; charset=utf-8",
                "the request's body is too large",
            );
        }
        Err(Refused::Unread) => {
            return full(
                StatusCode::BAD_REQUEST,
                "text/plain; charset=utf-8",
                "could not read the request's body",
            );
        }
    };

    let started = Instant::now();
    let asked = target.clone();
    let head = method == Method::HEAD;
    let answering = hosted::Asked::new(
        method.as_str(),
        target,
        headers.trim_end_matches('\n').to_string(),
        body,
        peer,
        config.dev,
    );
    let answered = coroutine::run(move || {
        hosted::call_asking(answering.clone(), || {
            hosted::trace_request(&answering);
            let mut answer = roc::respond(&answering)?;
            // The reads its submission reads again in the browser (`Router.revalidate!`, D-054).
            if let Some(keys) = hosted::revalidated().filter(|keys| keys.is_ascii()) {
                answer.headers = if answer.headers.is_empty() {
                    format!("x-rocx-revalidate: {keys}")
                } else {
                    format!("{}\nx-rocx-revalidate: {keys}", answer.headers)
                };
            }
            // A page of components: rendered for GET (and any other method), with the status it
            // set (`<HttpStatusCode>`); not for HEAD, which gets the answer's status and headers.
            let mut unrendered = false;
            if let Some(page) = answer.page.take() {
                if head {
                    roc::drop_page(page);
                    unrendered = true;
                } else {
                    match render::render_page(page)? {
                        render::Rendered::Page(body) => {
                            answer.body = body;
                            answer.status = hosted::status().unwrap_or(answer.status);
                        }
                        // A read the page made, its middleware redirected: the page is that
                        // redirect, with the cookies it set, and the page's own headers but its type.
                        render::Rendered::Redirect(redirect) => {
                            let own = answer.headers.lines().filter(|line| {
                                !line.to_ascii_lowercase().starts_with("content-type:")
                            });
                            answer.headers =
                                own.chain(redirect.headers.lines()).collect::<Vec<_>>().join("\n");
                            answer.status = redirect.status;
                            answer.body = String::new();
                        }
                    }
                }
            }
            hosted::trace_answered(answer.status);
            Ok::<_, roc::Crash>((answer, unrendered))
        })
    })
    .await;
    let took = started.elapsed();

    let (answer, unrendered) = match answered {
        Ok(Ok(answered)) => answered,
        Ok(Err(crash)) => {
            logging::error(
                "rocx server: Roc crashed",
                &[
                    ("method", method.as_str().into()),
                    ("target", asked.as_str().into()),
                    ("error", crash.0.as_str().into()),
                ],
            );
            if config.dev && wants_html && method == Method::GET {
                let page = crate::dev::crash_page(&format!("Roc crashed: {}", crash.0), RELOAD);
                return full(StatusCode::INTERNAL_SERVER_ERROR, "text/html; charset=utf-8", page);
            }
            let shown = if config.dev {
                format!("Roc crashed: {}", crash.0)
            } else {
                "Something went wrong.".into()
            };
            return full(StatusCode::INTERNAL_SERVER_ERROR, "text/plain; charset=utf-8", shown);
        }
        Err(_) => {
            return full(
                StatusCode::INTERNAL_SERVER_ERROR,
                "text/plain; charset=utf-8",
                "the call into Roc failed",
            );
        }
    };

    if let Some(upstream) = answer.forward {
        return forwarded(upstream, &answer.headers, &method, &asked, &config).await;
    }
    if let Some((root, key, questions)) = answer.stored {
        // What the request record asks of it, as the app passed it on (`Server.stored`).
        let asked_for = |wanted: &str| {
            questions.lines().find_map(|line| {
                line.split_once(": ")
                    .filter(|(name, _)| name.eq_ignore_ascii_case(wanted))
                    .map(|(_, value)| value.to_string())
            })
        };
        let conditions = Conditions {
            range: asked_for("range"),
            if_range: asked_for("if-range"),
            if_none_match: asked_for("if-none-match"),
        };
        return stored(root, key, &answer.headers, &method, &asked, conditions).await;
    }

    let status = StatusCode::from_u16(answer.status).unwrap_or(StatusCode::INTERNAL_SERVER_ERROR);
    let mut builder = Response::builder().status(status);
    let mut is_html = false;
    for line in answer.headers.lines() {
        let Some((name, value)) = line.split_once(": ") else { continue };
        let (Ok(name), Ok(value)) =
            (HeaderName::from_bytes(name.as_bytes()), HeaderValue::from_str(value))
        else {
            continue;
        };
        if name == CONTENT_TYPE && value.as_bytes().starts_with(b"text/html") {
            is_html = true;
        }
        builder = builder.header(name, value);
    }
    // While developing, nothing is cached, unless Roc says otherwise.
    if config.dev
        && !answer
            .headers
            .lines()
            .any(|line| line.to_ascii_lowercase().starts_with("cache-control:"))
    {
        builder = builder.header(CACHE_CONTROL, "no-store");
    }

    if let Some(feed) = answer.feed {
        if method == Method::HEAD {
            roc::drop_feed(feed);
            return builder.body(Full::new(Bytes::new()).boxed()).unwrap();
        }
        let (sender, receiver) = mpsc::channel::<Bytes>(8);
        tokio::spawn(send_events(feed, sender));
        let frames = futures_util::stream::unfold(receiver, |mut receiver| async move {
            receiver.recv().await.map(|data| (Ok::<_, Infallible>(Frame::data(data)), receiver))
        });
        return builder.body(StreamBody::new(frames).boxed()).unwrap();
    }

    let server_timing =
        format!("roc;desc=\"answered by Roc, natively\";dur={:.2}", took.as_secs_f64() * 1000.0);
    builder = builder.header("server-timing", server_timing);
    // A HEAD has no body to send, nor to compress: its answer is the GET's status and headers, as
    // the GET's would be sent (of its body's length, or a page's, which isn't rendered).
    if method == Method::HEAD {
        let length =
            (!unrendered).then(|| answer.bytes.as_ref().map_or(answer.body.len(), Vec::len));
        let head = builder.body(Bytes::new()).unwrap();
        return compression::answered(head, &client, compression::Sending::Head(length))
            .await
            .map(|body| Full::new(body).boxed());
    }
    let body = match answer.bytes {
        Some(bytes) => Bytes::from(bytes),
        // Under --dev a page loads the reload script, put in before the page is compressed.
        None if config.dev && is_html => Bytes::from(match answer.body.rfind("</body>") {
            Some(at) => format!("{}{RELOAD}{}", &answer.body[..at], &answer.body[at..]),
            None => answer.body,
        }),
        None => Bytes::from(answer.body),
    };
    let whole = builder.body(body).unwrap();
    compression::answered(whole, &client, compression::Sending::Whole)
        .await
        .map(|body| Full::new(body).boxed())
}

/// What a request asks of a stored object's answer: a range, which object it has the rest of, and
/// whether it has a copy already.
struct Conditions {
    range: Option<String>,
    if_range: Option<String>,
    if_none_match: Option<String>,
}

/// An object the host keeps (`Server.stored`: packages/file-storage's `file:` and `memory:` buckets,
/// D-047), sent as it is, never through Roc: its length, type, ETag and `last-modified`, and the
/// answer's own headers (in place of those); 304 when the request's `If-None-Match` meets its ETag;
/// 206 and the bytes asked for, for one range (`part_of`), of the object the client has the rest of
/// (`still`); 404 when there is none.
async fn stored(
    root: String,
    key: String,
    own: &str,
    method: &Method,
    asked: &str,
    conditions: Conditions,
) -> Response<Body> {
    let found = tokio::task::spawn_blocking(move || blobs::find(&blobs::root(&root)?, &key)).await;
    let found = match found {
        Ok(Ok(found)) => found,
        Ok(Err(blobs::Failure::NotFound)) => {
            return full(StatusCode::NOT_FOUND, "text/plain; charset=utf-8", "Not Found");
        }
        Ok(Err(blobs::Failure::Failed(why))) => {
            logging::error(
                "rocx server: a stored object couldn't be read",
                &[("target", asked.into()), ("error", why.as_str().into())],
            );
            return full(
                StatusCode::INTERNAL_SERVER_ERROR,
                "text/plain; charset=utf-8",
                "the object couldn't be read",
            );
        }
        Err(_) => {
            return full(
                StatusCode::INTERNAL_SERVER_ERROR,
                "text/plain; charset=utf-8",
                "the object couldn't be read",
            );
        }
    };
    let info = match &found {
        blobs::Found::File(_, info) | blobs::Found::Memory(_, info) => info.clone(),
    };
    let etag = format!("\"{}\"", info.etag);
    let modified = chrono::DateTime::<chrono::Utc>::from(info.modified)
        .format("%a, %d %b %Y %H:%M:%S GMT")
        .to_string();
    // The object's headers, then the answer's own in place of any of them.
    let mut headers: Vec<(String, String)> = vec![
        ("content-type".into(), info.content_type.clone()),
        ("accept-ranges".into(), "bytes".into()),
        ("etag".into(), etag.clone()),
        ("last-modified".into(), modified.clone()),
    ];
    for line in own.lines() {
        let Some((name, value)) = line.split_once(": ") else { continue };
        let name = name.to_ascii_lowercase();
        headers.retain(|(kept, _)| *kept != name);
        headers.push((name, value.to_string()));
    }
    let answer = |status: StatusCode, more: Vec<(String, String)>| {
        let mut builder = Response::builder().status(status);
        for (name, value) in headers.iter().chain(more.iter()) {
            if let (Ok(name), Ok(value)) =
                (HeaderName::from_bytes(name.as_bytes()), HeaderValue::from_str(value))
            {
                builder = builder.header(name, value);
            }
        }
        builder
    };
    let met = conditions.if_none_match.as_deref().is_some_and(|given| names_tag(given, &etag));
    if met {
        return answer(StatusCode::NOT_MODIFIED, vec![])
            .body(Full::new(Bytes::new()).boxed())
            .unwrap();
    }
    let still = still(conditions.if_range.as_deref(), Some(&etag), Some(&modified));
    let range = conditions.range.as_deref().filter(|_| still);
    let head = *method == Method::HEAD;
    let (part, body) = match found {
        blobs::Found::Memory(bytes, _) => {
            let part = part_of(range, info.size);
            let sent = bytes.slice(part.start as usize..(part.start + part.length) as usize);
            (part, Full::new(if head { Bytes::new() } else { sent }).boxed())
        }
        blobs::Found::File(path, _) => match file_part(&path, range, head).await {
            Ok(opened) => opened,
            Err(_) => {
                return full(
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "text/plain; charset=utf-8",
                    "the object couldn't be read",
                );
            }
        },
    };
    let more =
        part.range.iter().map(|range| ("content-range".to_string(), range.clone())).collect();
    answer(part.status, more).header(CONTENT_LENGTH, part.length).body(body).unwrap()
}

/// How much of a file is read at a time as it is sent.
const CHUNK: u64 = 256 * 1024;

/// The part of the file at `path` that `range` asks for (`part_of`), and its bytes as a body (none for
/// a `head`). The file is opened, measured and its first chunk read in one step on a blocking
/// thread, and for most files that is all. A longer one's rest is read a chunk at a time, as the
/// client takes it, so a film takes no more memory than a stylesheet; one that fails to read, or gets
/// shorter, meanwhile ends the body there.
async fn file_part(path: &Path, range: Option<&str>, head: bool) -> std::io::Result<(Part, Body)> {
    use std::io::{Read, Seek, SeekFrom};
    let (path, range) = (path.to_path_buf(), range.map(str::to_string));
    let begin = move || {
        let mut file = std::fs::File::open(path)?;
        let part = part_of(range.as_deref(), file.metadata()?.len());
        let wanted = if head { 0 } else { part.length.min(CHUNK) };
        let mut first = Vec::with_capacity(wanted as usize);
        if wanted > 0 {
            if part.start > 0 {
                file.seek(SeekFrom::Start(part.start))?;
            }
            (&mut file).take(wanted).read_to_end(&mut first)?;
        }
        // Got shorter since it was measured: its length would be a lie.
        if (first.len() as u64) < wanted {
            return Err(std::io::ErrorKind::UnexpectedEof.into());
        }
        Ok::<_, std::io::Error>((part, first, file))
    };
    let (part, first, file) =
        tokio::task::spawn_blocking(begin).await.map_err(std::io::Error::other)??;
    if head || part.length <= CHUNK {
        return Ok((part, Full::new(Bytes::from(first)).boxed()));
    }
    let left = part.length - first.len() as u64;
    let rest = futures_util::stream::unfold(
        (tokio::fs::File::from_std(file), Some(first), left),
        |(mut file, first, left)| async move {
            use tokio::io::AsyncReadExt;
            let (chunk, left) = match first {
                Some(first) => (first, left),
                None if left == 0 => return None,
                None => {
                    let mut buffer = vec![0u8; left.min(CHUNK) as usize];
                    match file.read(&mut buffer).await {
                        Ok(0) | Err(_) => return None,
                        Ok(read) => {
                            buffer.truncate(read);
                            (buffer, left - read as u64)
                        }
                    }
                }
            };
            Some((Ok::<_, Infallible>(Frame::data(Bytes::from(chunk))), (file, None, left)))
        },
    );
    Ok((part, StreamBody::new(rest).boxed()))
}

/// What of a file or a stored object an answer sends (`part_of`): its status, its `content-range` if
/// it says one, the first byte sent, and how many are.
struct Part {
    status: StatusCode,
    range: Option<String>,
    start: u64,
    length: u64,
}

/// What of `size` bytes a request whose `Range` is `range` is sent: for one range, 206 and those
/// bytes; for one that starts past the end, 416 and none; for no range, several, or one that can't be
/// read, 200 and all of them.
fn part_of(range: Option<&str>, size: u64) -> Part {
    match range.and_then(|range| one_range(range, size)) {
        Some(Ok((start, end))) => Part {
            status: StatusCode::PARTIAL_CONTENT,
            range: Some(format!("bytes {start}-{end}/{size}")),
            start,
            length: end - start + 1,
        },
        Some(Err(())) => Part {
            status: StatusCode::RANGE_NOT_SATISFIABLE,
            range: Some(format!("bytes */{size}")),
            start: 0,
            length: 0,
        },
        None => Part { status: StatusCode::OK, range: None, start: 0, length: size },
    }
}

/// Whether what a client has the rest of is still what is here, by its `If-Range`: the ETag it was
/// sent (a weak one never is), or the `last-modified`; yes when it doesn't ask. When it isn't, the
/// whole is sent, not a part that doesn't fit the others.
fn still(if_range: Option<&str>, etag: Option<&str>, modified: Option<&str>) -> bool {
    if_range.is_none_or(|given| [etag, modified].contains(&Some(given.trim())))
}

/// The one range `range` asks for of `size` bytes (`bytes=0-99`, `bytes=100-`, `bytes=-100`): its
/// first and last byte; `Err` when it starts past the end; `None` for several, or one that can't
/// be read (the whole object is sent).
fn one_range(range: &str, size: u64) -> Option<Result<(u64, u64), ()>> {
    let spec = range.trim().strip_prefix("bytes=")?;
    if spec.contains(',') {
        return None;
    }
    let (first, last) = spec.split_once('-')?;
    let (first, last) = (first.trim(), last.trim());
    if first.is_empty() {
        let suffix: u64 = last.parse().ok()?;
        if suffix == 0 || size == 0 {
            return Some(Err(()));
        }
        return Some(Ok((size.saturating_sub(suffix), size - 1)));
    }
    let start: u64 = first.parse().ok()?;
    if start >= size {
        return Some(Err(()));
    }
    let end = if last.is_empty() { size - 1 } else { last.parse::<u64>().ok()?.min(size - 1) };
    if end < start {
        return None;
    }
    Some(Ok((start, end)))
}

/// A forwarded answer (`Server.forward`): `upstream` asked with exactly the headers Roc gave it (a
/// range or a cache's question is the app's to pass on, from the request record:
/// `Server.passed_on`), and its answer sent on as it comes, its body never held
/// whole and never in Roc. Upstream's status and the headers in `KEPT`, then the answer's `own`; for
/// HEAD, a 204 or a 304, no body. An error upstream (400 or more) is its status and its reason, a
/// line of text, never what upstream said, nor the answer's headers (they describe the body it
/// would have been); a redirect not followed, or no answer, is a 502 (504 after `FORWARD_HEAD`).
/// The upstream's query is never logged nor shown: a presigned URL's signature is in it.
async fn forwarded(
    upstream: roc::Upstream,
    own: &str,
    method: &Method,
    asked: &str,
    config: &Config,
) -> Response<Body> {
    let shown = upstream.url.split('?').next().unwrap_or_default().to_string();
    let failed = |status: StatusCode, why: String| {
        let why = why.replace(&upstream.url, &shown);
        logging::error(
            "rocx server: forwarding failed",
            &[
                ("method", method.as_str().into()),
                ("target", asked.into()),
                ("upstream", shown.as_str().into()),
                ("error", why.as_str().into()),
            ],
        );
        let said = if config.dev {
            format!("forwarding to {shown}: {why}")
        } else {
            status.canonical_reason().unwrap_or("Bad Gateway").to_string()
        };
        full(status, "text/plain; charset=utf-8", said)
    };
    let outbound =
        match client::Outbound::new(&upstream.method, &upstream.url, &upstream.headers, Vec::new())
        {
            Ok(outbound) => outbound,
            Err(why) => return failed(StatusCode::BAD_GATEWAY, why),
        };
    let response = match tokio::time::timeout(FORWARD_HEAD, client::open(outbound, true)).await {
        Ok(Ok(response)) => response,
        Ok(Err(why)) => return failed(StatusCode::BAD_GATEWAY, why),
        Err(_) => {
            return failed(
                StatusCode::GATEWAY_TIMEOUT,
                format!("no answer within {} s", FORWARD_HEAD.as_secs()),
            );
        }
    };
    let status = response.status();
    if status.is_redirection() && status != StatusCode::NOT_MODIFIED {
        return failed(
            StatusCode::BAD_GATEWAY,
            format!("answered {status}, a redirect it couldn't follow"),
        );
    }
    if status.is_client_error() || status.is_server_error() {
        // A missing object, or a range past its end, is the client's to hear about, not the log's.
        if status != StatusCode::NOT_FOUND && status != StatusCode::RANGE_NOT_SATISFIABLE {
            logging::warn(
                "rocx server: forwarded an error",
                &[
                    ("method", method.as_str().into()),
                    ("target", asked.into()),
                    ("upstream", shown.as_str().into()),
                    ("status", status.as_u16().into()),
                ],
            );
        }
        let mut refused = full(
            status,
            "text/plain; charset=utf-8",
            status.canonical_reason().unwrap_or("Refused"),
        );
        if let Some(range) = response
            .headers()
            .get(hyper::header::CONTENT_RANGE)
            .filter(|_| status == StatusCode::RANGE_NOT_SATISFIABLE)
        {
            refused.headers_mut().insert(hyper::header::CONTENT_RANGE, range.clone());
        }
        return refused;
    }

    let mut builder = Response::builder().status(status);
    let headers = builder.headers_mut().expect("a builder with a status only");
    for name in KEPT {
        if let Some(value) = response.headers().get(name) {
            headers.insert(name, value.clone());
        }
    }
    let mut replaced = HashSet::new();
    for line in own.lines() {
        let Some((name, value)) = line.split_once(": ") else { continue };
        let (Ok(name), Ok(value)) =
            (HeaderName::from_bytes(name.as_bytes()), HeaderValue::from_str(value))
        else {
            continue;
        };
        if replaced.insert(name.clone()) {
            headers.remove(&name);
        }
        headers.append(name, value);
    }
    if config.dev && !headers.contains_key(CACHE_CONTROL) {
        headers.insert(CACHE_CONTROL, HeaderValue::from_static("no-store"));
    }
    if *method == Method::HEAD
        || status == StatusCode::NO_CONTENT
        || status == StatusCode::NOT_MODIFIED
    {
        return builder.body(Full::new(Bytes::new()).boxed()).unwrap();
    }
    // Each piece as it comes. If upstream stops, or goes quiet for `FORWARD_IDLE`, the body ends
    // short of its length, and the client's connection is closed rather than the body passed off
    // as whole.
    let frames = futures_util::stream::unfold(response.into_body(), |mut body| async move {
        match tokio::time::timeout(FORWARD_IDLE, body.frame()).await {
            Ok(Some(Ok(frame))) => Some((Ok::<_, Infallible>(frame), body)),
            _ => None,
        }
    });
    builder.body(StreamBody::new(frames).boxed()).unwrap()
}

/// Sends a stream: Roc runs it to its end in a call of its own, writing each event to the response
/// as it goes (`hosted::call`, with the response), and pausing between them (it holds no thread
/// while it waits). When the client goes, the stream's next `send!` says so, and a `sleep!` ends
/// early.
async fn send_events(feed: Feed, out: mpsc::Sender<Bytes>) {
    let sent = coroutine::run(move || hosted::call(Some(out), || roc::stream(feed))).await;
    if let Ok(Err(crash)) = sent {
        logging::error("rocx server: a stream crashed", &[("error", crash.0.into())]);
    }
}

/// How long what the server sent may go unacknowledged before the connection is dropped: a client
/// whose network went (no FIN ever comes) is noticed at the next write to it, a channel stream's
/// beat (`--live-beat-ms`), and gone about 20 s later, its subscriptions' `on_close!` told. Linux's
/// `TCP_USER_TIMEOUT`, macOS's `TCP_RXT_CONNDROPTIME`; elsewhere, the system's own (minutes).
const UNACKNOWLEDGED: Duration = Duration::from_secs(20);

fn unacknowledged_deadline(stream: &tokio::net::TcpStream) {
    use std::os::fd::AsRawFd;
    #[cfg(target_os = "linux")]
    let (option, value) = (libc::TCP_USER_TIMEOUT, UNACKNOWLEDGED.as_millis() as libc::c_int);
    #[cfg(target_os = "macos")]
    let (option, value) = (0x80 as libc::c_int, UNACKNOWLEDGED.as_secs() as libc::c_int);
    // SAFETY: C: the stream's own socket, and a c_int of the size given, read during the call.
    #[cfg(any(target_os = "linux", target_os = "macos"))]
    unsafe {
        libc::setsockopt(
            stream.as_raw_fd(),
            libc::IPPROTO_TCP,
            option,
            (&value as *const libc::c_int).cast(),
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        );
    }
    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    let _ = stream;
}

/// The path and query Roc is given: a trailing slash dropped (`/syntax/` is `/syntax`).
fn target(uri: &hyper::Uri) -> String {
    let path = uri.path();
    let path = if path.len() > 1 { path.trim_end_matches('/') } else { path };
    let path = if path.is_empty() { "/" } else { path };
    match uri.query() {
        Some(query) => format!("{path}?{query}"),
        None => path.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::{
        Coding, Config, Method, copy_of, crc32, engine_among, is_copy_of, names_tag,
        plain_answered, version_of,
    };

    /// Plain HTTP to a server with TLS (D-241): this machine's own requests answered; a browser's,
    /// and anyone else's, sent to https:// at the address asked for; one with no address refused.
    #[test]
    fn plain_http_beside_tls() {
        let asked = |host: Option<&str>, upgrade: bool| {
            let mut request = hyper::Request::builder().uri("/a/b?c=1");
            if let Some(host) = host {
                request = request.header("host", host);
            }
            if upgrade {
                request = request.header("upgrade-insecure-requests", "1");
            }
            request.body(()).unwrap()
        };
        let location = |answer: Option<hyper::Response<super::Body>>| {
            let answer = answer.expect("not answered in plain");
            assert_eq!(answer.status(), 307);
            answer.headers()["location"].to_str().unwrap().to_string()
        };
        assert!(plain_answered(&asked(Some("127.0.0.1:5173"), false), "127.0.0.1").is_none());
        assert!(plain_answered(&asked(Some("[::1]:5173"), false), "::1").is_none());
        assert_eq!(
            location(plain_answered(&asked(Some("localhost:5173"), true), "127.0.0.1")),
            "https://localhost:5173/a/b?c=1"
        );
        assert_eq!(
            location(plain_answered(&asked(Some("192.168.1.20:5173"), false), "192.168.1.30")),
            "https://192.168.1.20:5173/a/b?c=1"
        );
        let hostless = plain_answered(&asked(None, false), "192.168.1.30").expect("refused");
        assert_eq!(hostless.status(), 400);
    }

    #[test]
    fn a_version_changes_with_a_files_content_and_path() {
        let of = |files: &[(&'static str, &[u8])]| {
            version_of(files.iter().map(|(path, bytes)| (*path, bytes.to_vec())))
        };
        let first = of(&[("/rocx/start.js", b"a"), ("/rocx/app.wasm", b"wasm")]).unwrap();
        assert_eq!(first.len(), 16);
        assert!(first.bytes().all(|byte| byte.is_ascii_hexdigit()));
        assert_eq!(
            of(&[("/rocx/start.js", b"a"), ("/rocx/app.wasm", b"wasm")]).unwrap(),
            first,
            "the same files, the same version"
        );
        assert_ne!(
            of(&[("/rocx/start.js", b"a"), ("/rocx/app.wasm", b"wasm!")]).unwrap(),
            first,
            "another wasm"
        );
        assert_ne!(
            of(&[("/rocx/start.js", b"a"), ("/rocx/other.js", b"wasm")]).unwrap(),
            first,
            "another file"
        );
        assert_ne!(
            of(&[("/rocx/start.js", b"aa"), ("/rocx/app.wasm", b"")]).unwrap(),
            of(&[("/rocx/start.js", b"a"), ("/rocx/app.wasm", b"a")]).unwrap(),
            "the bytes moved from one file to the other"
        );
        assert_eq!(of(&[]), None, "no files: no version");
    }

    #[test]
    fn a_builds_engine_is_found_by_its_name_and_rocx_devs_after_it() {
        let dir = std::env::temp_dir().join(format!("rocx-engine-name-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("rocx")).unwrap();
        let config = Config { statics: vec![dir.clone()], ..Config::parse(Vec::new()).unwrap() };
        let put = |name: &str| std::fs::write(dir.join("rocx").join(name), b"").unwrap();
        put("engine.wasm");
        assert_eq!(engine_among(&config), None, "no app's wasm to run over it");
        put("app.wasm");
        put("engine-notes.wasm");
        assert_eq!(engine_among(&config).as_deref(), Some("engine.wasm"));
        put("engine-0123456789abcdef.wasm");
        assert_eq!(engine_among(&config).as_deref(), Some("engine-0123456789abcdef.wasm"));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_name_is_read_without_its_hash() {
        let of = |path| super::without_hash(path);
        assert_eq!(of("/theme-0123456789abcdef.css").as_deref(), Some("/theme.css"));
        assert_eq!(of("/a-b/x.min-0123456789abcdef.js").as_deref(), Some("/a-b/x.min.js"));
        assert_eq!(of("/LICENSE-0123456789abcdef").as_deref(), Some("/LICENSE"));
        for none in [
            "/theme.css", "/-0123456789abcdef.css", "/theme-0123456789ABCDEF.css",
            "/a-0123456789abcdef/x.css",
        ] {
            assert_eq!(of(none), None, "{none}");
        }
    }

    #[test]
    fn a_file_the_build_named_by_its_content_is_kept_and_an_old_name_gets_todays() {
        let dir = std::env::temp_dir().join(format!("rocx-hashed-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("rocx")).unwrap();
        let put = |name: &str, text: &str| std::fs::write(dir.join(name), text).unwrap();
        put("theme.css", "plain");
        put("theme-00000000000000aa.css", "hashed");
        put("photo-00000000000000bb.png", "the app's own name");
        put("gone.js", "no page names it now");
        put("rocx/styles-00000000000000cc.css", "components");
        let config = super::Config {
            statics: vec![dir.clone()],
            dev: false,
            ..super::Config::parse(Vec::new()).unwrap()
        };
        let hashed =
            super::Hashed::of("/rocx/styles-00000000000000cc.css\n/theme-00000000000000aa.css\n");
        let get = |path: &str| {
            tokio::runtime::Builder::new_current_thread().build().unwrap().block_on(async {
                use http_body_util::BodyExt;
                let asked = hyper::HeaderMap::new();
                let response =
                    super::file(&config, &hashed, path, None, &Method::GET, &asked).await?;
                let kept = response.headers()["cache-control"].to_str().unwrap().to_string();
                let body = response.into_body().collect().await.unwrap().to_bytes();
                Some((String::from_utf8(body.to_vec()).unwrap(), kept))
            })
        };
        let said = |text: &str, kept: &str| Some((text.to_string(), kept.to_string()));
        assert_eq!(get("/theme-00000000000000aa.css"), said("hashed", super::IMMUTABLE));
        assert_eq!(get("/theme.css"), said("plain", "no-cache"));
        assert_eq!(
            get("/theme-1111111111111111.css"),
            said("hashed", "no-store"),
            "a release before"
        );
        assert_eq!(get("/rocx/styles-1111111111111111.css"), said("components", "no-store"));
        assert_eq!(get("/gone-1111111111111111.js"), said("no page names it now", "no-store"));
        assert_eq!(get("/photo-00000000000000bb.png"), said("the app's own name", "no-cache"));
        assert_eq!(get("/other-1111111111111111.css"), None, "the app's to answer");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_files_type_is_by_its_extension_in_either_case() {
        let of = |name: &str| super::content_type(std::path::Path::new(name));
        assert_eq!(of("report.pdf"), "application/pdf", "opened in the browser, not downloaded");
        assert_eq!(of("clip.mp4"), "video/mp4");
        assert_eq!(of("clip.webm"), "video/webm");
        assert_eq!(
            of("clip.vtt"),
            "text/vtt; charset=utf-8",
            "a <track>'s, refused as another type"
        );
        assert_eq!(of("app.webmanifest"), "application/manifest+json");
        assert_eq!(of("sitemap.xml"), "application/xml");
        assert_eq!(of("font.woff"), "font/woff");
        assert_eq!(of("IMG_0042.JPG"), "image/jpeg", "as a camera names it");
        assert_eq!(of("data.unknown"), "application/octet-stream");
        assert_eq!(of("LICENSE"), "application/octet-stream");
    }

    /// `rocx build` compresses these (rocx-cli/Release.roc's `compresses`): each has a type of its own,
    /// and one that `compression::compressible` says compresses.
    #[test]
    fn a_file_the_build_compresses_has_a_type_that_compresses() {
        for extension in [
            "wasm", "js", "mjs", "css", "html", "svg", "json", "txt", "xml", "map", "webmanifest",
            "csv", "ttf", "otf",
        ] {
            let given = super::content_type(std::path::Path::new(&format!("a.{extension}")));
            assert!(crate::compression::compressible(given), ".{extension} is {given}");
        }
    }

    #[test]
    fn if_none_match_names_a_tag_among_those_it_lists() {
        let tag = "\"1f-17c3a\"";
        assert!(names_tag(tag, tag));
        assert!(names_tag("W/\"1f-17c3a\"", tag), "a weak one");
        assert!(names_tag("\"other\", \"1f-17c3a\"", tag), "one of several");
        assert!(names_tag("*", tag));
        assert!(!names_tag("\"1f-17c3b\"", tag), "another file's");
        assert!(!names_tag("1f-17c3a", tag), "unquoted");
        assert!(!names_tag("", tag));
    }

    /// What the file at `path` in `dir` is answered with (`sent_file`), asked with `If-None-Match: given`.
    fn asked_of(
        dir: &std::path::Path,
        path: &str,
        given: Option<&str>,
    ) -> hyper::Response<super::Body> {
        let given: Vec<_> = given.iter().map(|given| ("if-none-match", *given)).collect();
        asked_as(Method::GET, &dir.join(path), &given)
    }

    /// What the file at `path` is answered with (`sent_file`), asked by `method` with `headers`.
    fn asked_as(
        method: Method,
        path: &std::path::Path,
        headers: &[(&'static str, &str)],
    ) -> hyper::Response<super::Body> {
        let mut asked = hyper::HeaderMap::new();
        for (name, value) in headers {
            asked.insert(*name, value.parse().unwrap());
        }
        tokio::runtime::Builder::new_current_thread()
            .build()
            .unwrap()
            .block_on(super::sent_file(path, super::Keep::Asked, &method, &asked))
            .expect("the file")
    }

    /// Two releases of an image: `rocx build --image` writes every file's time as 0, so only the bytes
    /// tell a file from the one of its size before it.
    #[test]
    fn a_file_of_the_same_size_and_time_with_other_bytes_has_another_tag() {
        let root = std::env::temp_dir().join(format!("rocx-file-tag-{}", std::process::id()));
        let release = |name: &str, bytes: &[u8]| {
            let dir = root.join(name);
            std::fs::create_dir_all(&dir).unwrap();
            let path = dir.join("theme.css");
            std::fs::write(&path, bytes).unwrap();
            let file = std::fs::File::options().write(true).open(&path).unwrap();
            file.set_modified(std::time::UNIX_EPOCH).unwrap();
            dir
        };
        let first = asked_of(&release("one", b"a{color:red}"), "theme.css", None);
        let tag = first.headers()["etag"].to_str().unwrap().to_string();
        assert_eq!(first.status(), 200);
        let again = asked_of(&release("two", b"a{color:red}"), "theme.css", Some(&tag));
        assert_eq!(
            again.status(),
            304,
            "the same bytes, deployed again: the browser's copy is good"
        );
        let changed = asked_of(&release("three", b"a{color:tan}"), "theme.css", Some(&tag));
        assert_eq!(changed.status(), 200, "other bytes of the same size: sent");
        assert_ne!(changed.headers()["etag"].to_str().unwrap(), tag);
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn a_file_with_no_hash_in_its_name_is_asked_for_again() {
        let dir = std::env::temp_dir().join(format!("rocx-file-kept-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("theme.css"), b"a{color:red}").unwrap();
        let first = asked_of(&dir, "theme.css", None);
        assert_eq!(first.headers()["cache-control"], "no-cache");
        let tag = first.headers()["etag"].to_str().unwrap().to_string();
        let same = asked_of(&dir, "theme.css", Some(&tag));
        assert_eq!(
            (same.status().as_u16(), &same.headers()["cache-control"]),
            (304, &"no-cache".parse().unwrap())
        );
        // Edited under the running server.
        std::fs::write(dir.join("theme.css"), b"a{color:red;top:0}").unwrap();
        assert_eq!(asked_of(&dir, "theme.css", Some(&tag)).status(), 200);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// An answer's status, its `content-range`, and its body.
    fn sent(response: hyper::Response<super::Body>) -> (u16, Option<String>, Vec<u8>) {
        use http_body_util::BodyExt;
        let range = response.headers().get("content-range");
        let range = range.map(|value| value.to_str().unwrap().to_string());
        let status = response.status().as_u16();
        let body = tokio::runtime::Builder::new_current_thread()
            .build()
            .unwrap()
            .block_on(response.into_body().collect())
            .unwrap();
        (status, range, body.to_bytes().to_vec())
    }

    #[test]
    fn a_part_of_a_file_is_sent_to_a_request_for_one() {
        let dir = std::env::temp_dir().join(format!("rocx-file-range-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let clip = dir.join("clip.mp4");
        // More than two chunks (`CHUNK`) as the body is read.
        let bytes: Vec<u8> = (0..600_000u32).map(|at| (at * 13 + 7) as u8).collect();
        std::fs::write(&clip, &bytes).unwrap();
        let get = |headers: &[(&'static str, &str)]| asked_as(Method::GET, &clip, headers);
        let whole = get(&[]);
        assert_eq!(whole.headers()["accept-ranges"], "bytes");
        assert_eq!(whole.headers()["content-length"], "600000");
        let tag = whole.headers()["etag"].to_str().unwrap().to_string();
        assert_eq!(tag, crate::files::tag_of("", &bytes), "read a chunk at a time");
        assert_eq!(sent(whole), (200, None, bytes.clone()));
        let part = |start: usize, end: usize| {
            (206, Some(format!("bytes {start}-{end}/600000")), bytes[start..=end].to_vec())
        };
        let first = get(&[("range", "bytes=0-1")]);
        assert_eq!(first.headers()["content-type"], "video/mp4");
        assert_eq!(first.headers()["content-length"], "2");
        assert_eq!(first.headers()["etag"], tag.as_str(), "the file's");
        assert_eq!(sent(first), part(0, 1), "what a player asks first");
        assert_eq!(sent(get(&[("range", "bytes=65000-596000")])), part(65_000, 596_000));
        assert_eq!(sent(get(&[("range", "bytes=599990-")])), part(599_990, 599_999));
        assert_eq!(sent(get(&[("range", "bytes=-5")])), part(599_995, 599_999), "the last five");
        for whole in ["bytes=0-1,5-6", "bytes=5-1", "lines=1-2", "bytes=x"] {
            assert_eq!(sent(get(&[("range", whole)])), (200, None, bytes.clone()), "{whole}");
        }
        let past = get(&[("range", "bytes=600000-")]);
        assert!(!past.headers().contains_key("cache-control"), "an error: kept by nobody (unkept)");
        assert_eq!(sent(past), (416, Some("bytes */600000".into()), vec![]));
        // The rest of a download, of the same file and of another.
        let rest = ("range", "bytes=599990-");
        assert_eq!(sent(get(&[rest, ("if-range", &tag)])), part(599_990, 599_999));
        for other in ["\"another\"", &format!("W/{tag}"), "Sun, 27 Dec 2026 20:00:00 GMT"] {
            let answer = get(&[rest, ("if-range", other)]);
            assert_eq!(sent(answer), (200, None, bytes.clone()), "{other}");
        }
        assert_eq!(get(&[rest, ("if-none-match", &tag)]).status(), 304, "it has all of it");
        let head = asked_as(Method::HEAD, &clip, &[rest]);
        assert_eq!(head.headers()["content-length"], "600000", "a HEAD's range says nothing");
        assert_eq!(sent(head), (200, None, vec![]));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_part_is_of_the_copy_where_the_copy_would_be_sent() {
        let dir = std::env::temp_dir().join(format!("rocx-copy-range-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("app.wasm");
        let bytes = b"the file ".repeat(2_000);
        let copy = brotlied(&bytes);
        std::fs::write(&file, &bytes).unwrap();
        std::fs::write(dir.join("app.wasm.br"), &copy).unwrap();
        let first = ("range", "bytes=0-9");
        let plain = asked_as(Method::GET, &file, &[first]);
        assert!(!plain.headers().contains_key("content-encoding"));
        assert_eq!(plain.headers()["vary"], "accept-encoding");
        let tag = plain.headers()["etag"].to_str().unwrap().to_string();
        assert_eq!(sent(plain), (206, Some("bytes 0-9/18000".into()), bytes[..10].to_vec()));
        let br = ("accept-encoding", "br");
        let zipped = asked_as(Method::GET, &file, &[first, br]);
        assert_eq!(zipped.headers()["content-encoding"], "br");
        assert_eq!(
            sent(zipped),
            (206, Some(format!("bytes 0-9/{}", copy.len())), copy[..10].to_vec())
        );
        let mixed = asked_as(Method::GET, &file, &[first, br, ("if-range", &tag)]);
        assert_eq!(sent(mixed), (200, None, copy), "it has the file's beginning, not the copy's");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_part_of_a_file_is_sent_under_dev_too() {
        let dir = std::env::temp_dir().join(format!("rocx-dev-range-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("clip.mp4"), b"0123456789").unwrap();
        let config =
            Config { statics: vec![dir.clone()], dev: true, ..Config::parse(Vec::new()).unwrap() };
        let mut asked = hyper::HeaderMap::new();
        asked.insert("range", "bytes=2-4".parse().unwrap());
        let answer = tokio::runtime::Builder::new_current_thread()
            .build()
            .unwrap()
            .block_on(super::file(
                &config,
                &super::Hashed::default(),
                "/clip.mp4",
                None,
                &Method::GET,
                &asked,
            ))
            .unwrap();
        assert_eq!(answer.headers()["cache-control"], "no-store");
        assert_eq!(sent(answer), (206, Some("bytes 2-4/10".into()), b"234".to_vec()));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn an_error_or_a_passing_redirect_is_kept_by_nobody_unless_it_says_so() {
        let kept = |status: u16, own: Option<&str>| {
            let mut response = hyper::Response::builder().status(status);
            if let Some(own) = own {
                response = response.header("cache-control", own);
            }
            let mut response = response.body(()).unwrap();
            super::unkept(&mut response);
            response.headers().get("cache-control").map(|value| value.to_str().unwrap().to_string())
        };
        for status in [302, 303, 307, 401, 404, 410, 500, 503] {
            assert_eq!(kept(status, None).as_deref(), Some("no-store"), "{status}");
            assert_eq!(kept(status, Some("max-age=60")).as_deref(), Some("max-age=60"), "{status}");
        }
        for status in [200, 204, 301, 304, 308] {
            assert_eq!(kept(status, None), None, "{status}");
        }
    }

    /// `bytes` as a gzip file: one stored block (so at most 65,535 bytes), then gzip's CRC-32 and length.
    fn gzipped(bytes: &[u8]) -> Vec<u8> {
        let length = bytes.len() as u16;
        let mut out = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff, 1];
        out.extend(length.to_le_bytes());
        out.extend((!length).to_le_bytes());
        out.extend(bytes);
        out.extend(crc32(bytes).to_le_bytes());
        out.extend((bytes.len() as u32).to_le_bytes());
        out
    }

    #[test]
    fn a_gzip_file_is_a_copy_of_the_file_whose_crc_and_length_it_ends_with() {
        assert_eq!(crc32(b"123456789"), 0xcbf4_3926, "the check value of CRC-32");
        assert_eq!(crc32(b""), 0);
        let copy = |zipped: &[u8], file: &[u8]| is_copy_of(Coding::Gzip, zipped, file);
        assert!(copy(&gzipped(b"the file"), b"the file"));
        assert!(copy(&gzipped(b""), b""), "an empty file's");
        assert!(!copy(&gzipped(b"the file"), b"the fine"), "another file of the same length");
        assert!(!copy(&gzipped(b"the file"), b"the file, longer"));
        assert!(!copy(b"the file", b"the file"), "not gzip");
        assert!(!copy(&[0x1f, 0x8b], b""), "too short to end with them");
    }

    /// `bytes` as brotli compresses them, at its best (as `rocx build` does).
    fn brotlied(bytes: &[u8]) -> Vec<u8> {
        crate::compression::compress(Coding::Brotli, bytes, crate::compression::Effort::Best)
            .unwrap()
    }

    #[test]
    fn a_brotli_file_is_a_copy_of_the_file_it_decompresses_to() {
        let copy = |zipped: &[u8], file: &[u8]| is_copy_of(Coding::Brotli, zipped, file);
        let long = b"the file ".repeat(2_000);
        assert!(copy(&brotlied(b"the file"), b"the file"));
        assert!(copy(&brotlied(&long), &long), "one longer than a read");
        assert!(copy(&brotlied(b""), b""), "an empty file's");
        assert!(!copy(&brotlied(b"the file"), b"the fine"), "another file of the same length");
        assert!(!copy(&brotlied(b"the file, longer"), b"the file"), "one that goes on");
        assert!(!copy(&brotlied(b"the file"), b"the file, longer"), "one that stops short");
        assert!(!copy(&gzipped(b"the file"), b"the file"), "not brotli");
        assert!(!copy(b"", b""), "nothing at all");
    }

    #[test]
    fn a_gzip_copy_is_sent_only_while_it_is_a_copy_of_its_file_as_it_is() {
        let dir = std::env::temp_dir().join(format!("rocx-gzip-copy-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("app.wasm");
        let copy = dir.join("app.wasm.gz");
        let mut written = std::time::SystemTime::now() - std::time::Duration::from_secs(600);
        // Each write at a time of its own, as an edit's is, whatever the file system's clock keeps.
        let mut write = |path: &std::path::Path, bytes: &[u8]| {
            std::fs::write(path, bytes).unwrap();
            written += std::time::Duration::from_secs(60);
            std::fs::File::options().write(true).open(path).unwrap().set_modified(written).unwrap();
        };
        let found = || {
            let meta = std::fs::metadata(&file).unwrap();
            tokio::runtime::Builder::new_current_thread()
                .build()
                .unwrap()
                .block_on(copy_of(&file, &meta, Coding::Gzip))
                .map(|(path, _)| path)
        };
        write(&file, b"the file");
        assert_eq!(found(), None, "no copy");
        // The copy is the older of the two: a deploy copied it first.
        write(&copy, &gzipped(b"the file"));
        write(&file, b"the file");
        assert_eq!(found(), Some(copy.clone()), "the file's copy, though written before it");
        assert_eq!(found(), Some(copy.clone()), "asked again");
        write(&file, b"the fine");
        assert_eq!(found(), None, "the file edited since: a copy of the one before");
        assert_eq!(found(), None, "asked again");
        write(&copy, &gzipped(b"the fine"));
        assert_eq!(found(), Some(copy.clone()), "made again");
        std::fs::remove_file(&copy).unwrap();
        std::fs::create_dir(&copy).unwrap();
        assert_eq!(found(), None, "a directory by that name");
        // Brotli's copy beside it, checked as gzip's is, by itself.
        let brotli = dir.join("app.wasm.br");
        let found_brotli = || {
            let meta = std::fs::metadata(&file).unwrap();
            tokio::runtime::Builder::new_current_thread()
                .build()
                .unwrap()
                .block_on(copy_of(&file, &meta, Coding::Brotli))
                .map(|(path, _)| path)
        };
        assert_eq!(found_brotli(), None, "no brotli copy");
        write(&brotli, &brotlied(b"the fine"));
        assert_eq!(found_brotli(), Some(brotli.clone()), "the file's");
        write(&file, b"the file");
        assert_eq!(found_brotli(), None, "the file edited since");
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
