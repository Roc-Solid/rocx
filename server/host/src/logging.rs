//! The server's log, on stderr: a line an event, the host's own (starting, stopping, crashes,
//! forwarding) and Roc's (`Log.info!` and the others, through `Host.log!`) alike, each a level, a
//! message and fields, written by one formatter in one of two formats:
//!
//! - pretty, for a person at a terminal: `14:03:12 info  gate failed  path=/admin error="no session"`
//!   (the local time, the level, the message, then after two spaces the fields, a value quoted when
//!   it has a space, a quote, an `=` or a control character in it, or is empty). When stderr is a
//!   terminal the time and the fields' names are dimmed and the level is coloured, so the message
//!   and the values stand out (D-111);
//! - JSON, for a machine: `{"time":"2026-11-21T13:03:12.345Z","level":"info","msg":"gate failed",
//!   "error":"no session","path":"/admin"}` (the time in RFC 3339, UTC), the fields beside `time`,
//!   `level` and `msg`.
//!
//! A field named `time`, `level` or `msg` is written as `fields.time` (and so on), in both, so it
//! can't take the place of the line's own. Either way an event is one line: what would break it
//! (a newline in a message) is escaped. One kind of event is several lines when pretty: a listing
//! (`listing`, under `--dev` the places to open under the server's address, D-111), a line an item
//! under the line before it; in JSON it is one event, an item a field.
//!
//! The format is `ROCX_LOG`'s (`pretty` or `json`) if it names one, read once (`start`), or else
//! pretty when stderr is a terminal and JSON when it isn't (a server in production, its log
//! collected).
//!
//! The log leaves out what is below its lowest level: info, so debug's lines (a phone's render
//! timings, an app's `Log.debug!`) are written only when asked for (D-143). `ROCX_LOG` names
//! another, alone or beside the format, a comma between (`debug`, `warn`, `json,debug`); under
//! `--debug` (as tests start a server) it is debug unless `ROCX_LOG` names one (`debug_by_default`).
//! A line below it is dropped where it is logged, before anything is made of it.
//!
//! Logging is off the request path: an event is a record (its time, level, message and fields, the
//! format it is to be written in) put on a queue, and the call goes on. One thread, the writer,
//! takes them in order (one queue, first in first out: a request's lines come out in the order it
//! logged them, and whole, never interleaved with another's), formats them (parsing Roc's fields
//! there too) and writes them through a buffer, flushed whenever the queue is empty: a line is out
//! at once when the server is quiet, and lines go out together when it is busy.
//!
//! The queue holds `QUEUED` events. When it is full, a call that logs waits for room: a log that
//! drops lines when the server is busiest loses what was most worth reading, and a log that grows
//! without bound turns a flood of lines into a server out of memory. Waiting slows the callers
//! down to what stderr takes, which is what the log can keep anyway. A stop flushes the queue
//! (`flush`, before the process exits), and so does a crash the host can't recover from, or a
//! panic. Before the writer starts, and on it, an event is written there and then.

use chrono::{DateTime, Utc};
use serde_json::Value;
use std::cell::Cell;
use std::io::{BufWriter, Write};
use std::sync::atomic::{AtomicU8, Ordering};
use std::sync::mpsc::{Receiver, SyncSender, TrySendError, sync_channel};
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

unsafe extern "C" {
    fn tzset();
}

/// How many events the queue holds before a call that logs waits for room.
const QUEUED: usize = 64 * 1024;

/// How long `flush` waits for the writer: it never hangs a stop.
const FLUSH_WAIT: Duration = Duration::from_secs(5);

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Level {
    Debug,
    Info,
    Warn,
    Error,
}

impl Level {
    /// Its code, as `Host.log!` gives it and `LOWEST` keeps it: 0 debug, 1 info, 2 warn, 3 error.
    fn code(self) -> u8 {
        match self {
            Level::Debug => 0,
            Level::Info => 1,
            Level::Warn => 2,
            Level::Error => 3,
        }
    }

    /// A level by its name, as `ROCX_LOG` says it (any case).
    fn named(name: &str) -> Option<Level> {
        match name.to_ascii_lowercase().as_str() {
            "debug" => Some(Level::Debug),
            "info" => Some(Level::Info),
            "warn" => Some(Level::Warn),
            "error" => Some(Level::Error),
            _ => None,
        }
    }

    /// The level `Host.log!` is given: 0 debug, 1 info, 2 warn, 3 (or more) error.
    fn from_code(code: u8) -> Level {
        match code {
            0 => Level::Debug,
            1 => Level::Info,
            2 => Level::Warn,
            _ => Level::Error,
        }
    }

    /// As JSON writes it.
    fn name(self) -> &'static str {
        match self {
            Level::Debug => "debug",
            Level::Info => "info",
            Level::Warn => "warn",
            Level::Error => "error",
        }
    }

    /// As a pretty line shows it: as wide as each other.
    fn shown(self) -> &'static str {
        match self {
            Level::Debug => "debug",
            Level::Info => "info ",
            Level::Warn => "warn ",
            Level::Error => "error",
        }
    }

    /// Its colour on a terminal (ANSI): grey, cyan, yellow, a bold red.
    fn colour(self) -> &'static str {
        match self {
            Level::Debug => "\x1b[90m",
            Level::Info => "\x1b[36m",
            Level::Warn => "\x1b[33m",
            Level::Error => "\x1b[1;31m",
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Format {
    Pretty,
    Json,
}

/// What `ROCX_LOG` says, read once (`given`).
struct Given {
    /// The format it names, if it names one.
    format: Option<Format>,
    /// The lowest level it names, if it names one.
    level: Option<Level>,
    /// What it said, when it said a word that is neither (and the log says so as it starts).
    unknown: Option<String>,
}

static GIVEN: OnceLock<Given> = OnceLock::new();

fn given() -> &'static Given {
    GIVEN.get_or_init(|| read_given(std::env::var("ROCX_LOG").ok().as_deref().unwrap_or("")))
}

/// `ROCX_LOG`'s words, a comma (or a space) between: `pretty` or `json`, and a level (any case).
fn read_given(said: &str) -> Given {
    let mut given = Given { format: None, level: None, unknown: None };
    for word in said.split([',', ' ']).map(str::trim).filter(|word| !word.is_empty()) {
        match word.to_ascii_lowercase().as_str() {
            "pretty" => given.format = Some(Format::Pretty),
            "json" => given.format = Some(Format::Json),
            other => match Level::named(other) {
                Some(level) => given.level = Some(level),
                None => given.unknown = Some(said.trim().to_string()),
            },
        }
    }
    given
}

/// The lowest level written (`Level::code`): info until `start` reads `ROCX_LOG`.
static LOWEST: AtomicU8 = AtomicU8::new(1);

/// Whether a line at `level` is written.
fn wanted(level: Level) -> bool {
    level.code() >= LOWEST.load(Ordering::Relaxed)
}

static TERMINAL: OnceLock<bool> = OnceLock::new();

/// Whether stderr is a terminal (a person reads it), asked once.
fn terminal() -> bool {
    // SAFETY: C: a number alone.
    *TERMINAL.get_or_init(|| unsafe { libc::isatty(libc::STDERR_FILENO) } == 1)
}

/// The log's format: `ROCX_LOG`'s, or pretty on a terminal and JSON elsewhere.
fn format() -> Format {
    given().format.unwrap_or(if terminal() { Format::Pretty } else { Format::Json })
}

/// Whether the log is JSON, read without allocating or locking (a signal handler asks:
/// `coroutine::overflowed`): `format`'s answer, as far as it is known yet.
pub fn is_json() -> bool {
    match GIVEN.get().and_then(|given| given.format) {
        Some(format) => format == Format::Json,
        None => !matches!(TERMINAL.get(), Some(true)),
    }
}

/// An event, as it waits on the queue: formatted by the writer.
struct Record {
    time: DateTime<Utc>,
    format: Format,
    level: Level,
    message: String,
    fields: Fields,
}

enum Fields {
    /// The host's.
    Pairs(Vec<(String, Value)>),
    /// Roc's: JSON, an object (a record's), or none ("").
    Json(String),
    /// A listing's items, each a label and its value (`listing`).
    Listing(Vec<(String, String)>),
}

/// Dim, on a terminal: the time and a field's name.
const DIM: &str = "\x1b[2m";
const PLAIN: &str = "\x1b[0m";

/// Where a pretty line's message starts: after the time (`HH:MM:SS `) and the level (`info  `). A
/// listing's items line up there.
const MESSAGE_AT: usize = 15;

/// Under `--dev`, the places to open, as the platform gathered them as it started
/// (`Host.dev_links!`): each a label and a path or URL. The server lists them under its address.
static LINKS: Mutex<Vec<(String, String)>> = Mutex::new(Vec::new());

enum Message {
    Record(Record),
    /// Everything before this is written and flushed: then the writer says so.
    Flush(std::sync::mpsc::Sender<()>),
}

/// Where events are queued for the writer, once it has started.
static QUEUE: OnceLock<SyncSender<Message>> = OnceLock::new();

thread_local! {
    /// Whether this thread is the writer (which can't wait on its own queue).
    static WRITER: Cell<bool> = const { Cell::new(false) };
}

/// The server is starting: `ROCX_LOG` is read (once, now): its lowest level kept, and a word it
/// doesn't know said; the writer starts, and a panic, from here on, is an event (flushed, as the
/// process may end).
pub fn start() {
    LOWEST.store(given().level.unwrap_or(Level::Info).code(), Ordering::Relaxed);
    // The time zone (`TZ`, or the system's), read now, for the pretty lines' local time.
    // SAFETY: C: `tzset` sets the C library's zone, while `main` is the only thread (the writer,
    // whose `localtime_r` reads it, starts below).
    unsafe { tzset() };
    let (queue, queued) = sync_channel(QUEUED);
    let started = std::thread::Builder::new().name("rocx-log".into()).spawn(move || {
        WRITER.with(|writer| writer.set(true));
        write_all(queued);
    });
    if started.is_ok() {
        let _ = QUEUE.set(queue);
    }
    std::panic::set_hook(Box::new(|info| {
        let thread = std::thread::current().name().unwrap_or("unnamed").to_string();
        error(
            "rocx server: the host panicked",
            &[("thread", thread.into()), ("error", info.to_string().into())],
        );
        flush();
    }));
    if let Some(said) = &given().unknown {
        warn(
            "rocx server: ROCX_LOG is a format (pretty or json) and a lowest level (debug, info, warn or error); a word it doesn't know is left out",
            &[("ROCX_LOG", said.as_str().into())],
        );
    }
}

/// Under `--debug` (as tests start a server): debug's lines too, unless `ROCX_LOG` names a level.
pub fn debug_by_default() {
    if given().level.is_none() {
        LOWEST.store(Level::Debug.code(), Ordering::Relaxed);
    }
}

/// Waits (a few seconds at most) until every event logged before is written: before the process
/// exits, or aborts.
pub fn flush() {
    let Some(queue) = QUEUE.get() else { return };
    if WRITER.with(Cell::get) {
        return;
    }
    let (done, finished) = std::sync::mpsc::channel();
    if queue.send(Message::Flush(done)).is_ok() {
        let _ = finished.recv_timeout(FLUSH_WAIT);
    }
}

pub fn debug(message: &str, fields: &[(&str, Value)]) {
    log(Level::Debug, message, fields)
}

pub fn info(message: &str, fields: &[(&str, Value)]) {
    log(Level::Info, message, fields)
}

pub fn warn(message: &str, fields: &[(&str, Value)]) {
    log(Level::Warn, message, fields)
}

pub fn error(message: &str, fields: &[(&str, Value)]) {
    log(Level::Error, message, fields)
}

/// The places to open, from the platform (`Host.dev_links!`): a line each, its label, a tab, then its
/// path or URL. A line without a tab is left out.
pub fn set_links(text: &str) {
    let links = text
        .lines()
        .filter_map(|line| line.split_once('\t'))
        .map(|(label, at)| (label.to_string(), at.to_string()))
        .collect();
    *LINKS.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = links;
}

/// The places to open, as the platform gave them (none outside `--dev`).
pub fn links() -> Vec<(String, String)> {
    LINKS.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone()
}

/// Logs a listing at info: pretty, a line an item, `➜ label  value`, the labels as wide as each
/// other, under the line before it (no time or level of its own); JSON, one event, `message`, an
/// item a field.
pub fn listing(message: &str, items: &[(String, String)]) {
    if !wanted(Level::Info) {
        return;
    }
    queued(Record {
        time: Utc::now(),
        format: format(),
        level: Level::Info,
        message: message.to_string(),
        fields: Fields::Listing(items.to_vec()),
    });
}

/// Logs an event: its level, its message and its fields.
pub fn log(level: Level, message: &str, fields: &[(&str, Value)]) {
    if !wanted(level) {
        return;
    }
    let fields = fields.iter().map(|(key, value)| (key.to_string(), value.clone())).collect();
    queued(Record {
        time: Utc::now(),
        format: format(),
        level,
        message: message.to_string(),
        fields: Fields::Pairs(fields),
    });
}

/// An event from Roc (`Host.log!`): its level's code, its message, and its fields as JSON, an
/// object (a record's), or none (""). Anything else JSON is one field, `fields`.
pub fn from_roc(level: u8, message: String, fields: String) {
    let level = Level::from_code(level);
    if !wanted(level) {
        return;
    }
    queued(Record {
        time: Utc::now(),
        format: format(),
        level,
        message,
        fields: Fields::Json(fields),
    });
}

/// The keys of the warnings `warn_once` has said (`Host.warn!`'s, D-249), each a mistake in the
/// app's code at one place (an endpoint): at most `SAID_MOST`, then forgotten, so a key may be said
/// once more rather than the list grow without bound.
static SAID: Mutex<Vec<String>> = Mutex::new(Vec::new());
const SAID_MOST: usize = 256;

/// A warning from Roc (`Host.warn!`: a mistake in the app's code that the platform works around),
/// said the first time its key comes, as the browser's engine says its own: its message, and the
/// fields given (the call's trace, or "").
pub fn warn_once(key: &str, message: String, fields: String) {
    let first = first_time(&mut SAID.lock().unwrap_or_else(|poisoned| poisoned.into_inner()), key);
    if first {
        from_roc(2, message, fields);
    }
}

/// Whether `key` is new to `said`, noted if it is; with `SAID_MOST` noted already, they are
/// forgotten first.
fn first_time(said: &mut Vec<String>, key: &str) -> bool {
    if said.iter().any(|each| each == key) {
        return false;
    }
    if said.len() >= SAID_MOST {
        said.clear();
    }
    said.push(key.to_string());
    true
}

/// Puts the event on the queue, waiting for room if it is full; with no writer to take it (not
/// started yet, or this is it, or it has gone), writes it now. Waiting for room blocks the thread,
/// even a Roc thread (whose other calls wait too, rather than pause): the writer is a thread of its
/// own that never waits on Roc, so the queue soon has room, and a full one is rare (a burst of
/// thousands of lines), and a brake on whatever logs that much.
fn queued(record: Record) {
    let record = match QUEUE.get() {
        Some(queue) if !WRITER.with(Cell::get) => match queue.try_send(Message::Record(record)) {
            Ok(()) => return,
            Err(TrySendError::Full(message)) => match queue.send(message) {
                Ok(()) => return,
                Err(gone) => gone.0,
            },
            Err(TrySendError::Disconnected(message)) => message,
        },
        _ => Message::Record(record),
    };
    if let Message::Record(record) = record {
        let mut out = std::io::stderr().lock();
        let _ = out.write_all(line(&record).as_bytes());
    }
}

/// The writer: each event in turn, written to a buffer flushed whenever the queue is empty.
fn write_all(queued: Receiver<Message>) {
    let mut out = BufWriter::with_capacity(64 * 1024, std::io::stderr());
    while let Ok(first) = queued.recv() {
        let mut next = Some(first);
        while let Some(message) = next {
            match message {
                Message::Record(record) => {
                    let _ = out.write_all(line(&record).as_bytes());
                }
                Message::Flush(done) => {
                    let _ = out.flush();
                    let _ = done.send(());
                }
            }
            next = queued.try_recv().ok();
        }
        let _ = out.flush();
    }
    let _ = out.flush();
}

/// A field's name as the line writes it: one that would take the place of the line's own is moved
/// aside.
fn key(name: &str) -> std::borrow::Cow<'_, str> {
    match name {
        "time" | "level" | "msg" => format!("fields.{name}").into(),
        _ => name.into(),
    }
}

/// Roc's fields, from their JSON.
fn parsed(fields: &str) -> Vec<(String, Value)> {
    if fields.trim().is_empty() {
        return Vec::new();
    }
    match serde_json::from_str::<Value>(fields) {
        Ok(Value::Object(object)) => object.into_iter().collect(),
        Ok(Value::Null) => Vec::new(),
        Ok(other) => vec![("fields".to_string(), other)],
        Err(_) => vec![("fields".to_string(), Value::String(fields.to_string()))],
    }
}

/// The event's line, in its format, ending in a newline.
fn line(record: &Record) -> String {
    let parsed;
    let fields: &[(String, Value)] = match &record.fields {
        Fields::Pairs(pairs) => pairs,
        Fields::Json(json) => {
            parsed = self::parsed(json);
            &parsed
        }
        Fields::Listing(items) => {
            if record.format == Format::Pretty {
                return listed(items);
            }
            parsed = items
                .iter()
                .map(|(label, value)| (label.clone(), Value::String(value.clone())))
                .collect();
            &parsed
        }
    };
    let level = record.level;
    let mut out = String::with_capacity(64 + record.message.len());
    match record.format {
        Format::Pretty => {
            let colour = terminal();
            if colour {
                out.push_str(DIM);
            }
            out.push_str(&local_time(record.time));
            if colour {
                out.push_str(PLAIN);
            }
            out.push(' ');
            if colour {
                out.push_str(level.colour());
                out.push_str(level.shown());
                out.push_str(PLAIN);
            } else {
                out.push_str(level.shown());
            }
            out.push(' ');
            one_line(&record.message, &mut out);
            for (index, (name, value)) in arranged(fields).iter().enumerate() {
                // Two spaces after the message; none before the first field when there is no message.
                out.push_str(if index > 0 {
                    " "
                } else if record.message.is_empty() {
                    ""
                } else {
                    "  "
                });
                if colour {
                    out.push_str(DIM);
                }
                one_line(name, &mut out);
                out.push('=');
                if colour {
                    out.push_str(PLAIN);
                }
                out.push_str(value);
            }
        }
        Format::Json => {
            out.push_str("{\"time\":\"");
            out.push_str(&record.time.to_rfc3339_opts(chrono::SecondsFormat::Millis, true));
            out.push_str("\",\"level\":\"");
            out.push_str(level.name());
            out.push_str("\",\"msg\":");
            out.push_str(&json_string(&record.message));
            for (name, value) in fields {
                out.push(',');
                out.push_str(&json_string(&key(name)));
                out.push(':');
                out.push_str(&value.to_string());
            }
            out.push('}');
        }
    }
    out.push('\n');
    out
}

/// The fields a request's line is read by, first, in the order they are read (D-113): where, how,
/// and what came of it; then the durations; then the rest as they came.
const LEADING: [&str; 3] = ["path", "method", "status"];

/// The fields that say which trace and span a line was written in (D-199): a JSON line's alone.
const TRACED: [&str; 2] = ["trace_id", "span_id"];

/// A pretty line's fields, each its name and its value as shown (D-113): `path`, `method` and
/// `status` first, then the durations, then the rest in their order. A duration is a number whose
/// name ends in `_ns`, `_us` or `_ms`: shown without the suffix, in the unit that reads best
/// (`duration_ns=12345` is `duration=12µs`). A line's trace and span (`trace_id`, `span_id`, D-199)
/// are for a collector, so a person at a terminal doesn't see them. JSON keeps the fields as they
/// are.
fn arranged(fields: &[(String, Value)]) -> Vec<(String, String)> {
    let mut leading: Vec<(usize, String, String)> = Vec::new();
    let mut durations = Vec::new();
    let mut rest = Vec::new();
    for (name, value) in fields {
        if TRACED.contains(&name.as_str()) {
            continue;
        }
        if let Some(at) = LEADING.iter().position(|each| *each == name.as_str()) {
            leading.push((at, key(name).into_owned(), pretty(value)));
        } else if let Some((short, nanos)) = duration(name, value) {
            durations.push((short.to_string(), human(nanos)));
        } else {
            rest.push((key(name).into_owned(), pretty(value)));
        }
    }
    leading.sort_by_key(|(at, _, _)| *at);
    leading.into_iter().map(|(_, name, value)| (name, value)).chain(durations).chain(rest).collect()
}

/// A field that is a duration (D-113): its name without the unit, and the time in nanoseconds.
fn duration<'a>(name: &'a str, value: &Value) -> Option<(&'a str, f64)> {
    let amount = value.as_f64().filter(|amount| *amount >= 0.0)?;
    let (short, per) = if let Some(short) = name.strip_suffix("_ns") {
        (short, 1.0)
    } else if let Some(short) = name.strip_suffix("_us") {
        (short, 1e3)
    } else {
        let short = name.strip_suffix("_ms")?;
        (short, 1e6)
    };
    (!short.is_empty()).then_some((short, amount * per))
}

/// A duration as a person reads it: below 2 µs in nanoseconds, below 2 ms in microseconds, below
/// 2 s in milliseconds, whole; then seconds, to a tenth.
fn human(nanos: f64) -> String {
    if nanos < 2e3 {
        format!("{}ns", nanos.round())
    } else if nanos < 2e6 {
        format!("{}µs", (nanos / 1e3).round())
    } else if nanos < 2e9 {
        format!("{}ms", (nanos / 1e6).round())
    } else {
        format!("{:.1}s", nanos / 1e9)
    }
}

/// A listing, pretty: a line an item, under the message of the line before it, `➜ label  value`,
/// the labels padded to the longest; on a terminal the arrow coloured and the value bold.
fn listed(items: &[(String, String)]) -> String {
    let colour = terminal();
    let widest = items.iter().map(|(label, _)| label.chars().count()).max().unwrap_or(0);
    let mut out = String::new();
    for (label, value) in items {
        out.push_str(&" ".repeat(MESSAGE_AT));
        out.push_str(if colour { "\x1b[36m➜\x1b[0m " } else { "➜ " });
        one_line(label, &mut out);
        out.push_str(&" ".repeat(widest - label.chars().count() + 2));
        if colour {
            out.push_str("\x1b[1m");
        }
        one_line(value, &mut out);
        if colour {
            out.push_str(PLAIN);
        }
        out.push('\n');
    }
    out
}

/// The time of day where the server is (`HH:MM:SS`), from the C library: chrono's own time zone
/// lookup needs CoreFoundation on macOS, which an app isn't linked with. UTC's when the C library
/// can't say.
fn local_time(time: DateTime<Utc>) -> String {
    let utc = || time.format("%H:%M:%S").to_string();
    // The C library's own `time_t`, as `localtime_r` takes it, without naming the type: libc
    // deprecates `libc::time_t` on musl (the release hosts' targets), as it will follow musl 1.2's
    // 64-bit one. It is 64 bits on every target the hosts build for, where this is no conversion;
    // where it were narrower, a time past it would be told by UTC.
    #[allow(
        clippy::useless_conversion,
        reason = "no conversion where time_t is 64 bits, a checked one where it is narrower"
    )]
    let Some(seconds) = time.timestamp().try_into().ok() else { return utc() };
    // SAFETY: a `tm` is plain integers (and, on some targets, a pointer `localtime_r` sets), for
    // which zeroes are a value.
    let mut parts: libc::tm = unsafe { std::mem::zeroed() };
    // SAFETY: C: `localtime_r` reads `seconds` and writes `parts`, both this frame's, and keeps
    // neither.
    if unsafe { libc::localtime_r(&seconds, &mut parts) }.is_null() {
        return utc();
    }
    format!("{:02}:{:02}:{:02}", parts.tm_hour, parts.tm_min, parts.tm_sec)
}

fn json_string(text: &str) -> String {
    serde_json::to_string(text).unwrap_or_else(|_| "\"\"".into())
}

/// A field's value on a pretty line: text as it is, anything else as JSON; quoted (as a JSON
/// string) when it is empty or has a space, a quote, an `=` or a control character in it.
fn pretty(value: &Value) -> String {
    let text = match value {
        Value::String(text) => text.clone(),
        other => other.to_string(),
    };
    if text.is_empty()
        || text.chars().any(|c| c.is_whitespace() || c.is_control() || c == '"' || c == '=')
    {
        json_string(&text)
    } else {
        text
    }
}

/// Text on a pretty line, kept to it: a control character (a newline, an escape that would talk to
/// the terminal) is written escaped, a tab as it is.
fn one_line(text: &str, out: &mut String) {
    for c in text.chars() {
        if c.is_control() && c != '\t' {
            out.extend(c.escape_default());
        } else {
            out.push(c);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_warning_is_said_once_for_each_key_and_so_many_keys_are_kept() {
        let mut said = Vec::new();
        assert!(first_time(&mut said, "d249 POST /api/join"));
        assert!(!first_time(&mut said, "d249 POST /api/join"), "the same key again is not said");
        assert!(first_time(&mut said, "d249 POST /api/leave"), "another key is");
        for at in 0..SAID_MOST {
            first_time(&mut said, &format!("d249 POST /api/{at}"));
        }
        assert!(said.len() <= SAID_MOST, "kept: {}", said.len());
        assert!(
            first_time(&mut said, "d249 POST /api/join"),
            "past so many keys they are forgotten, and one is said again"
        );
    }

    #[test]
    fn rocx_log_names_a_format_and_a_lowest_level() {
        let both = read_given("json,debug");
        assert!(
            both.format == Some(Format::Json)
                && both.level == Some(Level::Debug)
                && both.unknown.is_none()
        );
        let level = read_given(" WARN ");
        assert!(
            level.format.is_none() && level.level == Some(Level::Warn) && level.unknown.is_none()
        );
        let format = read_given("pretty");
        assert!(format.format == Some(Format::Pretty) && format.level.is_none());
        let unknown = read_given("loud, error");
        assert!(
            unknown.level == Some(Level::Error)
                && unknown.unknown.as_deref() == Some("loud, error")
        );
        let unset = read_given("");
        assert!(unset.format.is_none() && unset.level.is_none() && unset.unknown.is_none());
    }

    #[test]
    fn a_line_below_the_lowest_level_is_left_out() {
        LOWEST.store(Level::Info.code(), Ordering::Relaxed);
        assert!(!wanted(Level::Debug) && wanted(Level::Info) && wanted(Level::Error));
        LOWEST.store(Level::Debug.code(), Ordering::Relaxed);
        assert!(wanted(Level::Debug));
        LOWEST.store(Level::Info.code(), Ordering::Relaxed);
    }
}
