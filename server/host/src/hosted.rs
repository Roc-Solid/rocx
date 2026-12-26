//! What the host does for Roc: the functions `server/platform/Host.roc` declares, each exported
//! under the name the platform's `hosted` section gives it. They are general: databases, time, live
//! topics and rooms, settings and the environment, calls run in isolation, actors' mailboxes and
//! timers (`actors`), named values, TCP and TLS, HTTP requests, random numbers, AES-GCM. Jobs,
//! cron, migrations, actors' state and email are Roc, built on them (`server/platform`).
//!
//! Each runs in the call into Roc that asked for it, a coroutine on one of Roc's threads
//! (`coroutine`), so it may wait (on Postgres, say) without holding up other requests: the call
//! pauses until the future is done, and its thread runs other calls meanwhile (`wait`). It must not
//! panic into Roc, so each catches its own. One calls back into Roc, `isolated` (`roc::isolated`),
//! as a guarded call of its own, so a crash in it comes back here, and never skips a frame of ours.
//! An actor's turn (`actor_turn`) is a call of its own too, which its actor's task starts.
//!
//! Every call into Roc has a context (`call`): the request it answers (if any: `call_asking`), the
//! stream it sends (if any), whether it is a background loop, its deadline (a job's time limit),
//! the transaction it began (and the levels inside it, savepoints: D-076), the topics it listens
//! to, the rooms it is in, the connections it opened, and, in an actor's turn, the actor and the
//! ones waiting on it (`Turn`). When the call ends, however it ends, the transaction is rolled back
//! if still open, it leaves its rooms and closes its connections.
//!
//! A call with a deadline (`Host.isolated!` given a time limit: a job's) is cut off by the first
//! effect that waits past it (Postgres, a socket, a request to another server, a sleep, an
//! actor's answer, a live topic): the effect stops waiting, lets go of what it holds (a statement
//! is cancelled and its connection closed), and the call ends as a crash ends it
//! (`cut_off`), so the call can't carry on past its limit whatever it does with errors. Calls it
//! runs inside it share its deadline; an actor it asks doesn't (its turn is its own, and ends as
//! it would). Roc that loops without an effect is ended where it runs (`preempt`, D-057), which is
//! told the deadline of the call running on each thread as calls start, pause, resume and end. Every
//! function here Roc calls begins `let _host = preempt::host();`, or is a body given to
//! `roc::hosted` when it may end the call: the host's code runs, and the interrupt waits for Roc's (`server/test/host-entries.test.mjs` fails on one that doesn't).

use crate::abi::{
    AnonStruct2e6fc7635560c0c3 as Isolated, AnonStruct3ed536693d8b85f3 as Answered,
    AnonStruct932918cc5391b9a4 as Ranged, AnonStructA446d6e722328094 as WasmRefused,
    AnonStructB2c3eaec370f1fcd as CodedAbi, AnonStructF4ca8ee1c443b810 as Headed,
    AnonStructFa59a42fc999ca94 as Heard, HostBlobComposeResult, HostBlobComposeResultPayload,
    HostBlobComposeResultTag, HostBlobGetResult, HostBlobGetResultPayload, HostBlobGetResultTag,
    HostBlobHeadResult, HostBlobHeadResultPayload, HostBlobHeadResultTag, HostBlobKeysResult,
    HostBlobKeysResultPayload, HostBlobKeysResultTag, HostBlobRangeResult,
    HostBlobRangeResultPayload, HostBlobRangeResultTag, HostDbExecuteResult,
    HostDbExecuteResultPayload, HostDbExecuteResultTag, HostDbScriptResult,
    HostDbScriptResultPayload, HostDbScriptResultTag, HostHttpOpenResult,
    HostHttpOpenResultPayload, HostHttpOpenResultTag, HostHttpSendResult,
    HostHttpSendResultPayload, HostHttpSendResultTag, HostStoreGetResult as TextResult,
    HostStoreGetResultPayload as TextPayload, HostStoreGetResultTag as TextTag,
    HostTcpReadUpToResult as BytesResult, HostTcpReadUpToResultPayload as BytesPayload,
    HostTcpReadUpToResultTag as BytesTag, HostWasmRespondResult, HostWasmRespondResultPayload,
    HostWasmRespondResultTag, HostZoneOffsetResult, HostZoneOffsetResultPayload,
    HostZoneOffsetResultTag, RocList, RocListWith, RocStr,
};
use crate::locked::Locked;
use crate::roc::Ended;
use crate::{actors, blobs, client, coroutine, db, kv, live, memory, preempt, roc, settings, tcp};
use bytes::Bytes;
use futures_util::future::select_all;
use std::cell::RefCell;
use std::future::Future;
use std::mem::ManuallyDrop;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::OnceLock;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::sync::{broadcast, mpsc, watch};

static RUNTIME: OnceLock<tokio::runtime::Handle> = OnceLock::new();

/// The runtime hosted functions wait on.
pub fn set_runtime(handle: tokio::runtime::Handle) {
    let _ = RUNTIME.set(handle);
}

/// Waits for `future`; a panic becomes an error. In a call into Roc (a coroutine), the call pauses
/// until it is done, and other calls run on its thread meanwhile: what the call keeps in the
/// thread's thread-locals is taken out first and put back after (`Stashed`). Anywhere else, it
/// blocks the thread.
pub fn wait<T>(future: impl Future<Output = Result<T, String>>) -> Result<T, String> {
    if coroutine::in_call() {
        let stashed = Stashed::take();
        let waited = coroutine::pause(future);
        stashed.put_back();
        return waited.unwrap_or_else(|| Err("the host panicked".into()));
    }
    let Some(runtime) = RUNTIME.get() else { return Err("no runtime".into()) };
    catch_unwind(AssertUnwindSafe(|| runtime.block_on(future)))
        .unwrap_or_else(|_| Err("the host panicked".into()))
}

/// What a call keeps in its thread's thread-locals, out of them while it is paused: its context
/// (`CALL`), Roc's (its list of allocations, the page whose render keeps what it makes, why it
/// crashed or failed, its guard's jump target), the render it is doing, and its connections. A
/// future must not touch any of them (it is polled while other calls run on the thread).
struct Stashed {
    /// Whether it was running Roc (`preempt`): never, inside a hosted function, but kept all the same.
    in_roc: bool,
    call: Context,
    roc: roc::Stash,
    render: Option<rocx_engine::engine::Engine>,
    sockets: tcp::Stash,
}

impl Stashed {
    fn take() -> Stashed {
        // Paused, the call isn't running here: its deadline isn't this thread's to watch.
        preempt::set_deadline(None);
        let in_roc = preempt::in_roc();
        preempt::restore(false);
        Stashed {
            in_roc,
            call: CALL.with(|context| context.take()),
            roc: roc::stash(),
            render: rocx_engine::engine::take(),
            sockets: tcp::stash(),
        }
    }

    fn put_back(self) {
        preempt::restore(self.in_roc);
        preempt::set_deadline(self.call.deadline);
        CALL.with(|context| *context.borrow_mut() = self.call);
        roc::unstash(self.roc);
        if let Some(render) = self.render {
            let _ = rocx_engine::engine::put(render);
        }
        tcp::unstash(self.sockets);
    }
}

// ---- Stopping ----

static STOP: OnceLock<watch::Receiver<bool>> = OnceLock::new();

/// What says when the server is stopping (SIGTERM, ^C).
pub fn set_stop(stop: watch::Receiver<bool>) {
    let _ = STOP.set(stop);
}

pub fn stopping() -> bool {
    STOP.get().is_some_and(|stop| *stop.borrow())
}

/// Resolves once the server is stopping.
pub async fn stopped() {
    match STOP.get() {
        Some(stop) => {
            let mut stop = stop.clone();
            let _ = stop.wait_for(|stopping| *stopping).await;
        }
        None => std::future::pending().await,
    }
}

// ---- A call's context ----

/// The request a call into Roc answers (`Host.request!`, `Host.location!`), and what it has said
/// about it: the status its page is to be answered with (`Host.status!`).
#[derive(Default, Clone)]
pub struct Asked {
    pub method: String,
    /// The path and the query, a trailing slash dropped.
    pub target: String,
    /// A `name: value` a line.
    pub headers: String,
    /// As it came: bytes, shared by the call's copies of it.
    pub body: Bytes,
    /// The address of the connection it came on (`203.0.113.7`, `::1`): `Server.Request`'s `peer`.
    /// A request the host makes in-process for a page has the page's.
    pub peer: String,
    /// Whether crashes show their message (`--dev`).
    pub dev: bool,
    /// The status a page rendered for it is answered with, if the page set one
    /// (`<HttpStatusCode>`).
    status: Option<u16>,
    /// The reads its submission has read again in the browser, as JSON (`Router.revalidate!`,
    /// D-054): said in its answer, `x-rocx-revalidate`.
    revalidate: Option<String>,
}

impl Asked {
    pub fn new(
        method: &str,
        target: String,
        headers: String,
        body: Bytes,
        peer: String,
        dev: bool,
    ) -> Asked {
        Asked { method: method.to_string(), target, headers, body, peer, dev, ..Asked::default() }
    }
}

#[derive(Default)]
struct Context {
    /// The request this call answers, if it answers one.
    asked: Option<Asked>,
    /// The response of the stream this call sends.
    out: Option<mpsc::Sender<Bytes>>,
    /// A background loop: its waits end when the server stops.
    background: bool,
    /// When the call must be done by (a job's time limit), shared by the calls it runs.
    deadline: Option<Instant>,
    /// The time limit the deadline came from, in milliseconds, for the message.
    limit_ms: u64,
    /// Whether the deadline cut off an effect of this call, or of a call it ran.
    cut_off: bool,
    /// The connection of the transaction this call began.
    transaction: Option<db::Client>,
    /// The levels opened inside that transaction (a `Db.transaction!` in one: a savepoint each,
    /// `rocx_1`, `rocx_2`…, D-076), innermost last: how many notices the call had when each began,
    /// so one rolled back drops what it notified.
    levels: Vec<usize>,
    /// Why that transaction can't commit any more, if it can't: it lost to another's write (on
    /// Turso's MVCC a conflict rolls it all back there and then), or a level of it couldn't be
    /// undone. Its statements fail with this at once, so none runs outside it, until it ends.
    broken: Option<String>,
    /// Whether that transaction, or the last one, lost to another's write (a conflict, on Turso's
    /// MVCC, D-049), or needs to be exclusive: `Db.transaction!` runs its body again
    /// (`Host.db_conflicted!`).
    conflicted: bool,
    /// Whether the call's next transaction begins exclusive: a statement of its last one changed
    /// the schema, which a concurrent one can't.
    exclusive: bool,
    /// How many times in a row the call's transactions have lost to another's write: each run
    /// again waits a little longer first (`backoff`), so a slower writer isn't starved by faster
    /// ones taking the row before it every time.
    lost: u32,
    /// What its transaction notified, on SQLite: published when it commits (`Db.notify!`).
    notices: Vec<(String, String)>,
    listening: Vec<broadcast::Receiver<live::Message>>,
    rooms: Vec<String>,
    sockets: Vec<u64>,
    /// The answers from other servers whose bodies it reads in chunks (`Http.fetch_chunks!`).
    chunked: Vec<u64>,
    /// In an actor's turn, and the calls it runs: the actor, and the ones waiting on it.
    turn: Option<Turn>,
    /// Its trace: the spans open in it, and the span of the call it runs inside (D-199).
    spans: crate::trace::Spans,
    /// The inline `expect`s that failed in it, as Roc reported each, until `Host.expects_failed!`
    /// takes them (a test's, D-218).
    expects: Vec<String>,
}

/// The actor whose turn a call is (`id`), and the actors whose turns wait on its answer
/// (`waiting`: it was asked in theirs). An ask from it to any of them would wait forever.
#[derive(Clone)]
struct Turn {
    id: actors::Id,
    waiting: Vec<actors::Id>,
}

impl Context {
    /// What a call leaves when it ends.
    fn end(mut self) {
        if let Some(client) = self.transaction.take() {
            crate::logging::warn(
                "rocx server: a call ended with its transaction open: rolled back",
                &[],
            );
            rolled_back(client);
        }
        self.transaction_ended();
        for room in self.rooms.drain(..) {
            live::leave(&room);
        }
        for id in self.sockets.drain(..) {
            tcp::close(id);
        }
        for id in self.chunked.drain(..) {
            client::let_go(id);
        }
        self.spans.end();
    }

    /// The call's transaction has ended (rolled back, or gone with its connection): its levels, why
    /// it was broken, and what it notified go with it.
    fn transaction_ended(&mut self) {
        self.levels.clear();
        self.broken = None;
        self.notices.clear();
    }

    /// Resolves when what this call waits on has gone: its stream's client, or, for a background
    /// loop, the server.
    fn gone(&self) -> impl Future<Output = ()> + use<> {
        let out = self.out.clone();
        let background = self.background;
        async move {
            match out {
                Some(out) => out.closed().await,
                None if background => stopped().await,
                None => std::future::pending().await,
            }
        }
    }
}

thread_local! {
    /// The context of the call running on this thread: a call that pauses takes it out (`wait`), and
    /// puts it back when it resumes.
    static CALL: RefCell<Context> = RefCell::new(Context::default());
}

/// Runs `run` (a call into Roc) with `context`, which keeps the deadline of the call it runs inside,
/// if that comes sooner, and its actor's turn, if it has none of its own. The outer call's context
/// comes back when it ends. Its result, and the time limit that cut it off, if its deadline did
/// (the outer call, sharing it, is told).
fn in_context<T>(mut context: Context, run: impl FnOnce() -> T) -> (T, Option<u64>) {
    let outer = CALL.with(|current| {
        let (deadline, limit_ms, turn, parent) = {
            let current = current.borrow();
            (current.deadline, current.limit_ms, current.turn.clone(), current.spans.current())
        };
        // A call run inside another (an isolated one: a job's run) is part of its trace.
        if parent.is_some() {
            context.spans = crate::trace::Spans::under(parent);
        }
        if let Some(sooner) =
            deadline.filter(|outer| context.deadline.is_none_or(|own| *outer < own))
        {
            context.deadline = Some(sooner);
            context.limit_ms = limit_ms;
        }
        if context.turn.is_none() {
            context.turn = turn;
        }
        preempt::set_deadline(context.deadline);
        current.replace(context)
    });
    let result = run();
    preempt::set_deadline(outer.deadline);
    let ended = CALL.with(|current| current.replace(outer));
    let cut_off = ended.cut_off.then_some(ended.limit_ms);
    if cut_off.is_some() {
        CALL.with(|current| {
            let mut current = current.borrow_mut();
            if current.deadline.is_some() {
                current.cut_off = true;
            }
        });
    }
    ended.end();
    (result, cut_off)
}

/// Runs `run` (a call into Roc) with a context of its own, `out` the response of the stream it
/// sends, if it sends one. The context of a call it runs inside (an isolated one, inside a
/// request's) comes back when it ends.
pub fn call<T>(out: Option<mpsc::Sender<Bytes>>, run: impl FnOnce() -> T) -> T {
    in_context(Context { out, ..Context::default() }, run).0
}

/// Runs `run` (a call into Roc that answers `asked`) with a context of its own, as `call` does.
pub fn call_asking<T>(asked: Asked, run: impl FnOnce() -> T) -> T {
    in_context(Context { asked: Some(asked), ..Context::default() }, run).0
}

/// Runs `run` (a call into Roc) with a context of its own that must be done within `limit_ms`
/// (0: no limit of its own): its result, and the limit, if the deadline cut it off.
fn call_within<T>(limit_ms: u64, run: impl FnOnce() -> T) -> (T, Option<u64>) {
    let deadline = (limit_ms > 0).then(|| Instant::now() + Duration::from_millis(limit_ms));
    in_context(Context { deadline, limit_ms, ..Context::default() }, run)
}

// ---- Deadlines ----

/// An effect waited past its call's deadline.
struct Late;

/// The running call's deadline, if it has one.
fn deadline() -> Option<Instant> {
    CALL.with(|context| context.borrow().deadline)
}

/// Whether the running call's deadline has passed.
fn past_deadline() -> bool {
    deadline().is_some_and(|at| Instant::now() >= at)
}

/// Waits for `future`, as `wait` does, but no longer than the running call's deadline.
fn within<T>(future: impl Future<Output = Result<T, String>>) -> Result<Result<T, String>, Late> {
    let Some(at) = deadline() else { return Ok(wait(future)) };
    if Instant::now() >= at {
        return Err(Late);
    }
    let mut late = false;
    let done = wait(async {
        match tokio::time::timeout_at(at.into(), future).await {
            Ok(done) => done,
            Err(_) => {
                late = true;
                Err(String::new())
            }
        }
    });
    if late { Err(Late) } else { Ok(done) }
}

/// What an effect came to, or, if it waited past the call's deadline, the call's end (`cut_off`).
fn in_time<T>(waited: Result<T, Late>) -> Result<T, Ended> {
    waited.map_err(|Late| cut_off())
}

/// Ends the running call because its deadline has passed, wherever Roc's code was (`preempt`): as
/// an effect that waited past it would (`cut_off`). Called from Roc's code, holding nothing.
pub fn preempted() -> ! {
    roc::end(cut_off())
}

/// The running call's end because its deadline has passed: marked as cut off, and ended as a crash
/// is (what it allocated is freed; what it holds is given back when its context ends), once the
/// hosted function that answers this has returned it to `roc::hosted`.
fn cut_off() -> Ended {
    let limit_ms = CALL.with(|context| {
        let mut context = context.borrow_mut();
        context.cut_off = true;
        context.limit_ms
    });
    Ended::Crashed(format!("timed out after {limit_ms} ms"))
}

/// The request the running call answers, if it answers one.
pub fn asked() -> Option<Asked> {
    CALL.with(|context| context.borrow().asked.clone())
}

/// The status the running call's page set for its answer (`Host.status!`), if it set one.
pub fn status() -> Option<u16> {
    CALL.with(|context| context.borrow().asked.as_ref().and_then(|asked| asked.status))
}

/// The reads the running call's handler said its submission reads again (`Host.revalidate!`), as
/// JSON, if it said: the last it said.
pub fn revalidated() -> Option<String> {
    CALL.with(|context| context.borrow().asked.as_ref().and_then(|asked| asked.revalidate.clone()))
}

/// Runs a background loop (`roc::background`) with a context of its own, whose waits end when
/// the server stops.
pub fn call_background(index: u64) -> Result<(), roc::Crash> {
    in_context(Context { background: true, ..Context::default() }, || roc::background(index)).0
}

/// Waits `duration`; true if the server began stopping meanwhile.
pub fn pause(duration: Duration) -> bool {
    wait(async {
        Ok(tokio::select! {
            _ = tokio::time::sleep(duration) => false,
            _ = stopped() => true,
        })
    })
    .unwrap_or(true)
}

/// A string Roc handed over, copied, and Roc's released.
fn taken(text: RocStr) -> String {
    let copy = text.as_str().to_owned();
    // SAFETY: Roc's ABI (roc.rs): the hosted function owns this reference, let go of once.
    unsafe { text.decref(&roc::host()) };
    copy
}

fn roc_str(text: &str) -> RocStr {
    RocStr::from_str(text, &roc::host())
}

/// Bytes Roc handed over, copied, and Roc's released.
fn taken_bytes(bytes: RocListWith<u8, false>) -> Vec<u8> {
    let copy = bytes.as_slice().to_vec();
    // SAFETY: Roc's ABI (roc.rs): the hosted function owns this reference, let go of once.
    unsafe { bytes.decref(&roc::host()) };
    copy
}

fn roc_bytes(bytes: &[u8]) -> RocListWith<u8, false> {
    // SAFETY: bytes are plain values: a shallow copy owns them outright.
    unsafe { RocListWith::from_slice(bytes, &roc::host()) }
}

fn done(result: Result<(), String>) -> HostDbScriptResult {
    match result {
        Ok(()) => HostDbScriptResult {
            payload: HostDbScriptResultPayload { ok: [] },
            tag: HostDbScriptResultTag::Ok,
        },
        Err(why) => HostDbScriptResult {
            payload: HostDbScriptResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: HostDbScriptResultTag::Err,
        },
    }
}

fn text_or_error(result: Result<String, String>) -> TextResult {
    match result {
        Ok(text) => TextResult {
            payload: TextPayload { ok: ManuallyDrop::new(roc_str(&text)) },
            tag: TextTag::Ok,
        },
        Err(why) => TextResult {
            payload: TextPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: TextTag::Err,
        },
    }
}

fn number_or_error(result: Result<u64, String>) -> HostDbExecuteResult {
    match result {
        Ok(count) => HostDbExecuteResult {
            payload: HostDbExecuteResultPayload { ok: ManuallyDrop::new(count) },
            tag: HostDbExecuteResultTag::Ok,
        },
        Err(why) => HostDbExecuteResult {
            payload: HostDbExecuteResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: HostDbExecuteResultTag::Err,
        },
    }
}

/// A failure a `Host` function says the kind of (D-207): a `code` its platform module turns into a
/// tag once (`Http`'s `TimedOut` and `TooLarge`, `Blobs`' `NotFound`, `Tcp`'s `EndOfInput` and
/// `TimedOut`, `AesGcm`'s `BadKey`, `Forged` and `BadNonce`), and `why`. Code 0 is any other kind,
/// which `why` says.
struct Coded {
    code: u8,
    why: String,
}

impl From<String> for Coded {
    fn from(why: String) -> Self {
        Coded { code: 0, why }
    }
}

impl Coded {
    fn abi(&self) -> ManuallyDrop<CodedAbi> {
        ManuallyDrop::new(CodedAbi { why: roc_str(&self.why), code: self.code })
    }
}

/// `Http`'s codes: no whole answer in time; a body larger than allowed.
const TIMED_OUT: u8 = 1;
const TOO_LARGE: u8 = 2;
/// `Blobs`' code for nothing at a key.
const NOT_FOUND: u8 = 1;
/// `Tcp`'s codes: the connection ended before what was asked for came; nothing came in the time a
/// read was told.
const ENDED: u8 = 1;
const QUIET: u8 = 2;
/// `AesGcm`'s codes: a key of the wrong size; sealed bytes changed, or not sealed under the key; a
/// nonce of the wrong size.
const BAD_KEY: u8 = 1;
const FORGED: u8 = 2;
const BAD_NONCE: u8 = 3;

/// A blob's failure, coded: nothing at its key, or anything else.
fn blob_failure(failure: blobs::Failure) -> Coded {
    match failure {
        blobs::Failure::NotFound => Coded { code: NOT_FOUND, why: "NotFound".into() },
        blobs::Failure::Failed(why) => why.into(),
    }
}

/// Why a read of a connection gave nothing, coded for `Tcp.roc`.
fn unread(failure: tcp::Unread) -> Coded {
    match failure {
        tcp::Unread::Ended => Coded { code: ENDED, why: "the connection ended".into() },
        tcp::Unread::Quiet => Coded { code: QUIET, why: "nothing came in time".into() },
        tcp::Unread::Failed(why) => why.into(),
    }
}

/// Bytes, or why there are none, coded: what `blob_get!`, `http_read!`, `Tcp`'s reads and
/// `AesGcm`'s functions answer.
fn coded_bytes(result: Result<Vec<u8>, Coded>) -> HostBlobGetResult {
    match result {
        Ok(bytes) => HostBlobGetResult {
            payload: HostBlobGetResultPayload {
                // SAFETY: bytes are plain values: a shallow copy owns them outright.
                ok: ManuallyDrop::new(unsafe { RocListWith::from_slice(&bytes, &roc::host()) }),
            },
            tag: HostBlobGetResultTag::Ok,
        },
        Err(failed) => HostBlobGetResult {
            payload: HostBlobGetResultPayload { err: failed.abi() },
            tag: HostBlobGetResultTag::Err,
        },
    }
}

fn bytes_or_error(result: Result<Vec<u8>, String>) -> BytesResult {
    match result {
        Ok(bytes) => BytesResult {
            payload: BytesPayload {
                // SAFETY: bytes are plain values: a shallow copy owns them outright.
                ok: ManuallyDrop::new(unsafe { RocListWith::from_slice(&bytes, &roc::host()) }),
            },
            tag: BytesTag::Ok,
        },
        Err(why) => BytesResult {
            payload: BytesPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: BytesTag::Err,
        },
    }
}

/// Runs `with` and catches a panic: it must never unwind into Roc.
fn guarded<T, E: From<String>>(with: impl FnOnce() -> Result<T, E>) -> Result<T, E> {
    catch_unwind(AssertUnwindSafe(with))
        .unwrap_or_else(|_| Err(E::from("the host panicked".to_string())))
}

/// Runs a statement (`work`) on the call's transaction's connection, if it has one (taken out of
/// the context while it is used, and put back), or on one from the pool; told whether it is in the
/// call's transaction. It waits no longer than the call's deadline: past it, the statement is
/// cancelled and its connection closed (`db::abandon`), even the transaction's, which ends with it.
/// A transaction that can't commit any more (`broken`) runs nothing: the statement fails with why.
fn on_db<T>(
    work: impl AsyncFnOnce(&db::Client, bool) -> Result<T, String>,
) -> Result<Result<T, String>, Late> {
    let pinned = CALL.with(|context| {
        let mut context = context.borrow_mut();
        match context.broken.clone() {
            Some(why) => Err(why),
            None => Ok(context.transaction.take()),
        }
    });
    let pinned = match pinned {
        Ok(pinned) => pinned,
        Err(why) => return Ok(Err(why)),
    };
    let (done, kept) = match pinned {
        Some(client) => match within(work(&client, true)) {
            Err(Late) => {
                abandon(client);
                // Its transaction ends with the connection: its levels and what it notified go too.
                CALL.with(|context| context.borrow_mut().transaction_ended());
                (Err(Late), None)
            }
            done => {
                if let Ok(Err(why)) = &done {
                    noted(why);
                }
                (done, Some(client))
            }
        },
        None => match within(db::client()) {
            Ok(Ok(client)) => match within(work(&client, false)) {
                Err(Late) => {
                    abandon(client);
                    (Err(Late), None)
                }
                done => (done, None),
            },
            Ok(Err(why)) => (Ok(Err(why)), None),
            Err(Late) => (Err(Late), None),
        },
    };
    if kept.is_some() {
        CALL.with(|context| context.borrow_mut().transaction = kept);
    }
    done
}

/// Notes, of a statement of the call's transaction (or its commit) that failed, whether it lost to
/// another's write, or needs an exclusive transaction: `Db.transaction!` runs its body again. One
/// that lost can't commit (on Turso it has been rolled back already): nothing more runs in it, even
/// when the body around a level that lost takes the error and goes on (`broken`, D-076).
fn noted(why: &str) {
    let (conflict, exclusive) = (db::is_conflict(why), db::is_exclusive(why));
    if conflict || exclusive {
        CALL.with(|context| {
            let mut context = context.borrow_mut();
            context.conflicted = true;
            context.exclusive |= exclusive;
            if conflict {
                context.broken.get_or_insert_with(|| why.to_string());
            }
        });
    }
}

fn abandon(client: db::Client) {
    match RUNTIME.get() {
        Some(runtime) => db::abandon(client, runtime),
        None => drop(client),
    }
}

fn rolled_back(client: db::Client) {
    let _ = wait(async {
        db::rollback(&client).await;
        Ok(())
    });
}

// ---- Log, time, streams ----

/// An event on the log (`Log.info!` and the others): its level (0 debug, 1 info, 2 warn, 3 error),
/// its message, and its fields as JSON, or "" (`logging::from_roc`). It is queued, and written by
/// the log's own thread.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_log(level: u8, message: RocStr, fields: RocStr) {
    let _host = preempt::host();
    let ids = CALL.with(|context| context.borrow().spans.ids());
    crate::logging::from_roc(level, taken(message), with_trace(taken(fields), ids));
}

/// A mistake in the app's code that the platform works around (`Host.warn!`: `ErrorLog.unwritten!`,
/// D-249): a warning on the log the first time its key comes, in the call's trace, as the browser's
/// engine says it once on the console (`logging::warn_once`).
#[unsafe(no_mangle)]
pub extern "C" fn roc_warn(key: RocStr, message: RocStr) {
    let _host = preempt::host();
    let ids = CALL.with(|context| context.borrow().spans.ids());
    crate::logging::warn_once(&taken(key), taken(message), with_trace(String::new(), ids));
}

/// A log event's fields (JSON, or "") with the trace and span it was written in, if it was.
fn with_trace(fields: String, ids: Option<(String, String)>) -> String {
    let Some((trace_id, span_id)) = ids else { return fields };
    let own = fields.trim();
    let inner = own.strip_prefix('{').and_then(|rest| rest.strip_suffix('}')).unwrap_or("").trim();
    let ids = format!("\"trace_id\":\"{trace_id}\",\"span_id\":\"{span_id}\"");
    if own.is_empty() || inner.is_empty() && own.starts_with('{') {
        format!("{{{ids}}}")
    } else if own.starts_with('{') {
        format!("{{{inner},{ids}}}")
    } else {
        fields
    }
}

// ---- Traces (D-199, `crate::trace`) ----

/// Runs `change` on the running call's spans.
fn spans<T>(change: impl FnOnce(&mut crate::trace::Spans) -> T) -> T {
    CALL.with(|context| change(&mut context.borrow_mut().spans))
}

/// Opens a span, the child of the current one (or the first of a trace of its own): `Trace.span!`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_trace_open(name: RocStr, attributes: RocStr) {
    let _host = preempt::host();
    let (name, attributes) = (taken(name), crate::trace::attributes(&taken(attributes)));
    spans(|spans| spans.open(&name, attributes, None));
}

/// Opens a span that begins a trace of its own, or continues the one `carried` names (what
/// `roc_host_trace_current` gave another call): `Trace.start!`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_trace_start(carried: RocStr, name: RocStr, attributes: RocStr) {
    let _host = preempt::host();
    let parent = crate::trace::parse_carried(&taken(carried));
    let (name, attributes) = (taken(name), crate::trace::attributes(&taken(attributes)));
    spans(|spans| spans.start(&name, attributes, parent));
}

/// Closes the innermost span.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_trace_close() {
    let _host = preempt::host();
    spans(|spans| spans.close());
}

/// Adds attributes (a JSON object) to the innermost span: `Trace.set!`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_trace_set(attributes: RocStr) {
    let _host = preempt::host();
    let attributes = crate::trace::attributes(&taken(attributes));
    spans(|spans| spans.set(attributes));
}

/// Adds attributes (a JSON object) to the trace's baggage: `Trace.baggage!`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_trace_baggage(attributes: RocStr) {
    let _host = preempt::host();
    let attributes = crate::trace::attributes(&taken(attributes));
    spans(|spans| spans.baggage(attributes));
}

/// Marks the innermost span as an error: `Trace.failed!`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_trace_fail(why: RocStr) {
    let _host = preempt::host();
    let why = taken(why);
    spans(|spans| spans.fail(&why));
}

/// The current span, carried as text to continue its trace elsewhere (a job): "" outside a trace.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_trace_current() -> RocStr {
    let _host = preempt::host();
    let carried = spans(|spans| spans.current()).map(|parent| crate::trace::carried(&parent));
    roc_str(&carried.unwrap_or_default())
}

/// From now on, finished spans are kept for `name` too: an exporter's plugin, as it starts.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_trace_subscribe(name: RocStr) {
    let _host = preempt::host();
    crate::trace::subscribe(&taken(name));
}

/// The spans finished since `name` last took them, as JSON (`crate::trace::take`).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_trace_take(name: RocStr) -> RocStr {
    let _host = preempt::host();
    roc_str(&crate::trace::take(&taken(name)))
}

/// The running call answers a request: its root span opens, continuing the trace of its
/// `traceparent` header, if it has one.
pub fn trace_request(asked: &Asked) {
    let path = asked.target.split('?').next().unwrap_or("").to_string();
    let traceparent = asked.headers.lines().find_map(|line| {
        let (name, value) = line.split_once(':')?;
        name.trim().eq_ignore_ascii_case("traceparent").then(|| value.trim().to_string())
    });
    spans(|spans| spans.open_request(&asked.method, &path, traceparent.as_deref()));
}

/// The running call's request is answered with `status`: its root span closes.
pub fn trace_answered(status: u16) {
    spans(|spans| spans.close_request(status));
}

/// Under `--dev`, the places to open, as the platform gathered them from the plugins as it started
/// (`Host.dev_links!`, D-111): a line each, its label, a tab, its path or URL. The server lists
/// them under its address as it starts to answer.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_dev_links(links: RocStr) {
    let _host = preempt::host();
    crate::logging::set_links(&taken(links));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_now_millis() -> u64 {
    let _host = preempt::host();
    SystemTime::now().duration_since(UNIX_EPOCH).map(|since| since.as_millis() as u64).unwrap_or(0)
}

/// Nanoseconds since the Unix epoch: the system clock's reading when first asked, plus a steady
/// clock's time since, so a duration measured with it is never negative, even when the system clock
/// is set back.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_now_nanos() -> u64 {
    let _host = preempt::host();
    static START: OnceLock<(u64, Instant)> = OnceLock::new();
    let (at, steady) = START.get_or_init(|| {
        (
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|since| since.as_nanos() as u64)
                .unwrap_or(0),
            Instant::now(),
        )
    });
    at.saturating_add(steady.elapsed().as_nanos() as u64)
}

/// Writes to the stream's response, waiting while it is full (the client reads slower than the
/// stream writes); false once its client has gone (or no stream is being sent).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_send(data: RocStr) -> bool {
    let _host = preempt::host();
    let data = taken(data);
    let Some(out) = CALL.with(|context| context.borrow().out.clone()) else { return false };
    wait(async move { Ok(out.send(Bytes::from(data)).await.is_ok()) }).unwrap_or(false)
}

/// Waits `ms` milliseconds; a stream's wait ends early when its client goes (its next `send!` then
/// says so), a background loop's when the server stops.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_sleep(ms: u64) {
    roc::hosted(|| {
        let gone = CALL.with(|context| context.borrow().gone());
        let slept = within(async {
            tokio::select! {
                _ = tokio::time::sleep(Duration::from_millis(ms)) => {}
                _ = gone => {}
            }
            Ok(())
        });
        let _ = in_time(slept)?;
        Ok(())
    })
}

// ---- The request: what it is, where its page is ----

/// The request, as HTTP writes it: `METHOD target`, then the connection's address after a space
/// when there is one (`GET /about 203.0.113.7`), a header a line, a blank line, its body (as text:
/// a byte that isn't UTF-8 is U+FFFD; `respond!` was given the bytes). A call that answers none (a
/// job's, a background loop's) has "".
#[unsafe(no_mangle)]
pub extern "C" fn roc_request() -> RocStr {
    let _host = preempt::host();
    let written = CALL.with(|context| {
        context.borrow().asked.as_ref().map(|asked| {
            let headers = if asked.headers.is_empty() {
                String::new()
            } else {
                format!("\n{}", asked.headers)
            };
            let peer =
                if asked.peer.is_empty() { String::new() } else { format!(" {}", asked.peer) };
            format!(
                "{} {}{peer}{headers}\n\n{}",
                asked.method,
                asked.target,
                String::from_utf8_lossy(&asked.body)
            )
        })
    });
    roc_str(&written.unwrap_or_default())
}

/// The request's path and query (`Router.location!`): "/" for a call that answers none. A source in
/// the browser, which a navigation in place changes (D-040): a hole that reads it isn't static.
#[unsafe(no_mangle)]
pub extern "C" fn roc_location() -> RocStr {
    let _host = preempt::host();
    rocx_engine::engine::touch_now(true);
    let target =
        CALL.with(|context| context.borrow().asked.as_ref().map(|asked| asked.target.clone()));
    roc_str(&target.unwrap_or_else(|| "/".into()))
}

/// The reads a handler's submission reads again in the browser (`Router.revalidate!`, D-054), as
/// JSON: noted for the request being answered, whose answer says it (`x-rocx-revalidate`); the last
/// one said wins. A call answering no request notes nothing.
#[unsafe(no_mangle)]
pub extern "C" fn roc_revalidate(keys: RocStr) {
    let _host = preempt::host();
    let keys = taken(keys);
    CALL.with(|context| {
        if let Some(asked) = context.borrow_mut().asked.as_mut() {
            asked.revalidate = Some(keys);
        }
    });
}

/// The status the page being rendered is to be answered with (`<HttpStatusCode code>`): the last
/// one set wins. A GET a page reads as it renders, answered in-process, has a request of its own.
#[unsafe(no_mangle)]
pub extern "C" fn roc_status(code: u16) {
    let _host = preempt::host();
    CALL.with(|context| {
        if let Some(asked) = context.borrow_mut().asked.as_mut() {
            asked.status = Some(code);
        }
    });
}

// ---- Settings, isolation ----

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_setting(name: RocStr) -> RocStr {
    let _host = preempt::host();
    roc_str(&settings::get(&taken(name)))
}

/// An inline `expect` failed in the running call: kept for it (`roc_expect_failed`, which logs it
/// too).
pub fn expect_failed(what: String) {
    CALL.with(|context| context.borrow_mut().expects.push(what));
}

/// The inline `expect`s that failed in this call so far, taken: a JSON array of what Roc reported
/// for each (D-218).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_expects_failed() -> RocStr {
    let _host = preempt::host();
    let taken = CALL.with(|context| std::mem::take(&mut context.borrow_mut().expects));
    roc_str(&serde_json::to_string(&taken).unwrap_or_else(|_| "[]".into()))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_stopping() -> bool {
    let _host = preempt::host();
    stopping()
}

/// Runs a part of the app in a call of its own, within `limit_ms` (0: no limit): its answer (0), why
/// it failed (1), the crash that ended it (2), or that its time ran out (3).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_isolated(what: RocStr, input: RocStr, limit_ms: u64) -> Isolated {
    let _host = preempt::host();
    let (what, input) = (taken(what), taken(input));
    let ran =
        catch_unwind(AssertUnwindSafe(|| call_within(limit_ms, || roc::isolated(&what, &input))));
    isolated_answer(ran)
}

/// What an isolated call came to, for Roc: its status and what it said. One its deadline cut off is
/// 3, with the crash's "timed out after …", even if it went on to answer.
fn isolated_answer(
    ran: std::thread::Result<(Result<Result<String, String>, roc::Crash>, Option<u64>)>,
) -> Isolated {
    let (status, out) = match ran {
        Ok((_, Some(limit_ms))) => (3, format!("timed out after {limit_ms} ms")),
        Ok((Ok(Ok(answer)), None)) => (0, answer),
        Ok((Ok(Err(why)), None)) => (1, why),
        Ok((Err(crash), None)) => (2, crash.0),
        Err(_) => (2, "the host panicked".to_string()),
    };
    Isolated { out: roc_str(&out), status }
}

// ---- Actors ----

/// How long an ask waits for its answer, and a tell for room in its actor's full mailbox.
const PATIENCE: Duration = Duration::from_secs(30);

/// The actors whose turns wait on the running call: the actor whose turn it is, last, and the ones
/// up its chain of asks before it. None outside a turn.
fn turns_waiting() -> Vec<actors::Id> {
    CALL.with(|context| {
        context.borrow().turn.as_ref().map(|turn| {
            let mut waiting = turn.waiting.clone();
            waiting.push(turn.id.clone());
            waiting
        })
    })
    .unwrap_or_default()
}

/// Runs an actor's turn: `message` (JSON) to the actor `id`, its state as its last turn left it
/// (`kept`: none until a turn has read it, from Postgres), in a call of its own (`actor_for_host!`),
/// whose asks know whose turns wait on it (`waiting`, and the actor itself). Its next state and its
/// reply (JSON), or why it has none: the message isn't one it takes, its kind is none of the app's,
/// it crashed (what the turn allocated is freed, and its state stays as it was).
pub fn actor_turn(
    id: &actors::Id,
    waiting: Vec<actors::Id>,
    kept: Option<&str>,
    message: &str,
) -> Result<(String, String), String> {
    let context = Context { turn: Some(Turn { id: id.clone(), waiting }), ..Context::default() };
    let ran = catch_unwind(AssertUnwindSafe(|| {
        in_context(context, || roc::actor(&id.kind, &id.key, kept, message)).0
    }));
    match ran {
        Ok(Ok(answered)) => answered,
        Ok(Err(crash)) => Err(format!("{} crashed: {}", id.who(), crash.0)),
        Err(_) => Err("the host panicked".to_string()),
    }
}

/// The app's actors' methods (`program.actors`), as the platform starts: a line each, its kind, its
/// name and its lane (`normal` or `urgent`), between tabs.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_actor_methods(lines: RocStr) {
    let _host = preempt::host();
    let lines = taken(lines);
    let mut methods = Vec::new();
    for line in lines.lines().filter(|line| !line.is_empty()) {
        let mut parts = line.split('\t');
        match (parts.next(), parts.next(), parts.next().and_then(actors::Lane::named)) {
            (Some(kind), Some(method), Some(lane)) => {
                methods.push((kind.to_string(), method.to_string(), lane))
            }
            _ => crate::logging::error(
                "rocx actor: a method the platform named in a way the host doesn't read",
                &[("line", line.into())],
            ),
        }
    }
    actors::methods(methods);
}

/// A plugin's file (`Plugin.File`), as the platform starts: served at `url` before anything else
/// answers (`files`).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_plugin_file(
    url: RocStr,
    content_type: RocStr,
    body: RocListWith<u8, false>,
) {
    let _host = preempt::host();
    let (url, content_type) = (taken(url), taken(content_type));
    crate::files::add(url, content_type, taken_bytes(body));
}

/// The plugins' scripts, a URL a line, as the platform starts: every page loads them.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_page_scripts(urls: RocStr) {
    let _host = preempt::host();
    crate::files::set_scripts(
        taken(urls).lines().filter(|url| !url.is_empty()).map(str::to_string).collect(),
    );
}

/// Asks the actor of kind `kind` called `key` (its message as JSON): its reply (JSON), once it has
/// handled the messages before it; or why there is none. An actor asking one whose turn waits on it
/// is refused at once; an ask not answered in 30 s (or by the call's deadline) is given up on.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_actor_ask(kind: RocStr, key: RocStr, message: RocStr) -> TextResult {
    roc::hosted(|| {
        let answered = {
            let to = actors::Id { kind: taken(kind), key: taken(key) };
            let message = taken(message);
            let waiting = turns_waiting();
            if waiting.last() == Some(&to) {
                Ok(Err(format!(
                    "{} asked itself: it would wait for its own answer forever",
                    to.who()
                )))
            } else if let (true, Some(asker)) = (waiting.contains(&to), waiting.last()) {
                Ok(Err(format!(
                    "{} asked {}, whose turn waits on its answer: it would wait forever",
                    asker.who(),
                    to.who()
                )))
            } else {
                match actors::ask(to.clone(), message, waiting) {
                    Err(why) => Ok(Err(why)),
                    Ok(answer) => within(async move {
                        match tokio::time::timeout(PATIENCE, answer).await {
                            Ok(Ok(reply)) => reply,
                            Ok(Err(_)) => {
                                Err(format!("{} didn't answer: the server is stopping", to.who()))
                            }
                            Err(_) => Err(format!(
                                "{} hasn't answered in 30 s (is it waiting on one that is waiting on it?)",
                                to.who()
                            )),
                        }
                    }),
                }
            }
        };
        Ok(text_or_error(in_time(answered)?))
    })
}

/// Sends the actor of kind `kind` called `key` a message (JSON), answered by no one: once there is
/// room for it in its actor's mailbox (`--actor-mailbox`). One that finds none in 30 s (or by the
/// call's deadline) is dropped, and logged. An actor's tell to itself, or to one up its chain of
/// asks, doesn't wait: the room would come only once its own turn had ended.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_actor_tell(kind: RocStr, key: RocStr, message: RocStr) {
    roc::hosted(|| {
        let to = actors::Id { kind: taken(kind), key: taken(key) };
        let wait = !turns_waiting().contains(&to);
        let Some(room) = actors::tell(to.clone(), taken(message), wait) else { return Ok(()) };
        // Let in, or dropped by the router (its kind is none of the app's: logged there; the server
        // stopping): either way, done waiting.
        let waited = within(async move {
            match tokio::time::timeout(PATIENCE, room).await {
                Ok(_) => Ok(()),
                Err(_) => Err(String::new()),
            }
        });
        if in_time(waited)?.is_err() {
            crate::logging::error(
                "rocx actor: a message dropped: its actor's mailbox stayed full for 30 s",
                &[("actor", to.kind.into()), ("key", to.key.into())],
            );
        }
        Ok(())
    })
}

/// Sends the actor of kind `kind` called `key` a message (JSON) in `ms` milliseconds, as the timer
/// numbered `timer` (the platform's: with a database, its row's), for `roc_host_actor_cancel`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_actor_after(
    kind: RocStr,
    key: RocStr,
    ms: u64,
    message: RocStr,
    timer: u64,
) {
    let _host = preempt::host();
    actors::after(actors::Id { kind: taken(kind), key: taken(key) }, ms, taken(message), timer);
}

/// Stops a timer whose message hasn't been handled.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_actor_cancel(timer: u64) {
    let _host = preempt::host();
    actors::cancel(timer);
}

/// Deletes the row of a timer whose turn has ended (`ActorTimers.roc`'s `rocx:actor-timer-done`), in
/// a call of its own: Ok, or why not.
pub fn forget_timer(timer: u64) -> Result<(), String> {
    match call_within(0, || roc::isolated("rocx:actor-timer-done", &timer.to_string())).0 {
        Ok(Ok(_)) => Ok(()),
        Ok(Err(why)) => Err(why),
        Err(crash) => Err(format!("crashed: {}", crash.0)),
    }
}

// ---- Values, randomness ----

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_store_get(name: RocStr) -> TextResult {
    let _host = preempt::host();
    text_or_error(memory::get(&taken(name)).ok_or_else(String::new))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_store_set(name: RocStr, value: RocStr) {
    let _host = preempt::host();
    memory::set(&taken(name), &taken(value));
}

// ---- The key-value store (`Kv`) ----

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_kv_get(key: RocStr) -> TextResult {
    let _host = preempt::host();
    text_or_error(kv::get(&taken(key)).ok_or_else(String::new))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_kv_set(key: RocStr, text: RocStr, ttl_ms: u64) {
    let _host = preempt::host();
    kv::set(&taken(key), &taken(text), ttl_ms);
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_kv_delete(key: RocStr) {
    let _host = preempt::host();
    kv::delete(&taken(key));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_kv_take(key: RocStr) -> TextResult {
    let _host = preempt::host();
    text_or_error(kv::take(&taken(key)).ok_or_else(String::new))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_kv_add(key: RocStr, text: RocStr, ttl_ms: u64) -> bool {
    let _host = preempt::host();
    kv::add(&taken(key), &taken(text), ttl_ms)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_kv_swap(key: RocStr, was: RocStr, text: RocStr, ttl_ms: u64) -> bool {
    let _host = preempt::host();
    kv::swap(&taken(key), &taken(was), &taken(text), ttl_ms)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_kv_increment(key: RocStr, by: i64, ttl_ms: u64) -> TextResult {
    let _host = preempt::host();
    text_or_error(kv::increment(&taken(key), by, ttl_ms).map(|now| now.to_string()))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_kv_push(key: RocStr, text: RocStr, keep: u64, ttl_ms: u64) {
    let _host = preempt::host();
    kv::push(&taken(key), &taken(text), keep, ttl_ms);
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_random_u64() -> u64 {
    let _host = preempt::host();
    use ring::rand::SecureRandom;
    let mut bytes = [0u8; 8];
    let _ = ring::rand::SystemRandom::new().fill(&mut bytes);
    u64::from_le_bytes(bytes)
}

/// So many random bytes. The operating system failing to give them crashes the call: no key or
/// token is ever made of anything less.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_random_bytes(count: u64) -> RocListWith<u8, false> {
    roc::hosted(|| match random(count as usize) {
        Ok(bytes) => Ok(roc_bytes(&bytes)),
        Err(why) => Err(Ended::Crashed(why)),
    })
}

fn random(count: usize) -> Result<Vec<u8>, String> {
    use ring::rand::SecureRandom;
    let mut bytes = vec![0u8; count];
    ring::rand::SystemRandom::new()
        .fill(&mut bytes)
        .map_err(|_| "the operating system gave no random bytes".to_string())?;
    Ok(bytes)
}

/// The process's environment variable `name`; an `Err` when it has none.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_env_var(name: RocStr) -> TextResult {
    let _host = preempt::host();
    let name = taken(name);
    text_or_error(guarded(|| {
        std::env::var_os(&name)
            .map(|value| value.to_string_lossy().into_owned())
            .ok_or_else(String::new)
    }))
}

// ---- The database (Postgres, SQLite or Turso) ----

/// Opens the app's database at `url` (`postgres://…`, `sqlite:<path>`, `turso:<path>`), which the
/// platform's start works out from the program and `--database-url`. Which it is, `roc_host_db_flavor`
/// says from then on.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_open(url: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let url = taken(url);
    done(wait(async { db::open(&url).await.map(|_| ()) }))
}

/// The database the server opened, as a code `Db.engine!` makes a tag (`db::Flavor::code`), 0 for
/// none.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_flavor() -> u8 {
    let _host = preempt::host();
    db::flavor().map_or(0, db::Flavor::code)
}

/// Tells the listeners of `channel` (the topic `db:<channel>`) `payload`, when the call's transaction
/// commits (never, if it rolls back, nor if the level of it it was told in does), or at once outside
/// one: on Postgres with `pg_notify`, which other processes hear too (Postgres drops what a
/// savepoint rolled back to told); on SQLite and Turso in the process, the host keeping the call's
/// notices.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_notify(channel: RocStr, payload: RocStr) -> HostDbScriptResult {
    roc::hosted(|| {
        if db::flavor().is_some_and(db::Flavor::in_process) {
            let (channel, payload) = (taken(channel), taken(payload));
            let kept = CALL.with(|context| {
                let mut context = context.borrow_mut();
                if let Some(why) = context.broken.clone() {
                    // Refused in a transaction that can't commit, as a statement is.
                    Err(why)
                } else if context.transaction.is_some() {
                    context.notices.push((channel.clone(), payload.clone()));
                    Ok(true)
                } else {
                    Ok(false)
                }
            });
            if kept == Ok(false) {
                live::publish(&format!("db:{channel}"), &payload);
            }
            return Ok(done(kept.map(|_| ())));
        }
        let waited = {
            let (channel, payload) = (taken(channel), taken(payload));
            on_db(async |client, _| db::notify(client, &channel, &payload).await)
        };
        Ok(done(in_time(waited)?))
    })
}

/// What the call's transaction notified, published now that it has committed.
fn publish_notices() {
    let notices = CALL.with(|context| std::mem::take(&mut context.borrow_mut().notices));
    for (channel, payload) in notices {
        live::publish(&format!("db:{channel}"), &payload);
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_query(sql: RocStr, params: RocStr) -> TextResult {
    roc::hosted(|| {
        let waited = {
            let (sql, params) = (taken(sql), taken(params));
            on_db(async |client, _| db::query(client, &sql, &params).await)
        };
        Ok(text_or_error(in_time(waited)?))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_execute(sql: RocStr, params: RocStr) -> HostDbExecuteResult {
    roc::hosted(|| {
        let waited = {
            let (sql, params) = (taken(sql), taken(params));
            on_db(async |client, _| db::execute(client, &sql, &params).await)
        };
        Ok(number_or_error(in_time(waited)?))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_script(sql: RocStr) -> HostDbScriptResult {
    roc::hosted(|| {
        let waited = {
            let sql = taken(sql);
            on_db(async |client, in_transaction| db::script(client, in_transaction, &sql).await)
        };
        Ok(done(in_time(waited)?))
    })
}

/// Begins a transaction on a connection the call keeps until it ends; or, inside the one the call
/// has open, a level of it (D-076): a savepoint, which `roc_host_db_commit` releases and
/// `roc_host_db_rollback` rolls back to, the transaction around it going on.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_begin() -> HostDbScriptResult {
    roc::hosted(|| {
        let open = CALL.with(|context| {
            let context = context.borrow();
            context.transaction.is_some().then_some(context.levels.len())
        });
        if let Some(levels) = open {
            let depth = levels + 1;
            let begun = in_time(on_db(async |client, _| db::savepoint(client, depth).await))?;
            if begun.is_ok() {
                CALL.with(|context| {
                    let mut context = context.borrow_mut();
                    let notified = context.notices.len();
                    context.levels.push(notified);
                });
            }
            return Ok(done(begun));
        }
        // The connection, then `begin` on it: one cut off after `begin` was sent is closed, never given
        // back to the pool with a transaction open. Exclusive if the last one needed it.
        let (exclusive, lost) = CALL.with(|context| {
            let mut context = context.borrow_mut();
            context.lost =
                if context.conflicted && !context.exclusive { context.lost + 1 } else { 0 };
            context.conflicted = false;
            (std::mem::take(&mut context.exclusive), context.lost)
        });
        // Run again after losing to another's write: a pause first, random, longer each time.
        if lost > 0 {
            let pause = db::backoff(lost);
            if within(async move {
                tokio::time::sleep(pause).await;
                Ok(())
            })
            .is_err()
            {
                return Err(cut_off());
            }
        }
        let waited = match within(db::client()) {
            Ok(Ok(client)) => match within(db::begin(&client, exclusive)) {
                Err(Late) => {
                    abandon(client);
                    Err(Late)
                }
                Ok(begun) => Ok(begun.map(|()| {
                    CALL.with(|context| context.borrow_mut().transaction = Some(client))
                })),
            },
            Ok(Err(why)) => Ok(Err(why)),
            Err(Late) => Err(Late),
        };
        Ok(done(in_time(waited)?))
    })
}

/// Commits the call's transaction, publishing what it notified (SQLite, Turso); or, in a level of
/// it, releases that level, what it wrote and notified kept in the level around it. One that can't
/// commit (`broken`) is rolled back, and says why.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_commit() -> HostDbScriptResult {
    roc::hosted(|| {
        let levels = CALL.with(|context| context.borrow().levels.len());
        if levels > 0 {
            return Ok(done(released(levels)?));
        }
        let pinned = CALL.with(|context| {
            let mut context = context.borrow_mut();
            context.transaction.take().map(|client| (client, context.broken.take()))
        });
        let Some((client, broken)) = pinned else {
            return Ok(done(Err("no transaction is open".into())));
        };
        let waited = match broken {
            Some(why) => {
                rolled_back(client);
                Ok(Err(why))
            }
            None => match within(db::commit(&client)) {
                Err(Late) => {
                    abandon(client);
                    Err(Late)
                }
                Ok(committed) => {
                    if let Err(why) = &committed {
                        noted(why);
                        rolled_back(client);
                    }
                    Ok(committed)
                }
            },
        };
        if let Ok(Ok(())) = &waited {
            publish_notices();
        }
        CALL.with(|context| context.borrow_mut().transaction_ended());
        Ok(done(in_time(waited)?))
    })
}

/// Ends level `depth` of the call's transaction (`release`), what it wrote kept in the level around
/// it. One that can't be released (on Postgres, a statement of it failed and its body went on) is
/// undone instead, so the level around it can go on, and says why; one that can't be undone either
/// leaves the transaction broken. Either way the level has ended.
fn released(depth: usize) -> Result<Result<(), String>, Ended> {
    let waited = on_db(async |client, _| match db::release(client, depth).await {
        Ok(()) => Ok(None),
        Err(why) => match db::rollback_to(client, depth).await {
            Ok(()) => Ok(Some(why)),
            Err(undoing) => Err(format!("{why} (and undoing the level: {undoing})")),
        },
    });
    let outcome = in_time(waited)?;
    Ok(CALL.with(|context| {
        let mut context = context.borrow_mut();
        let notified = context.levels.pop().unwrap_or(context.notices.len());
        match outcome {
            Ok(None) => Ok(()),
            Ok(Some(why)) => {
                context.notices.truncate(notified);
                Err(why)
            }
            Err(why) => {
                context.notices.truncate(notified);
                if context.transaction.is_some() {
                    context.broken.get_or_insert_with(|| why.clone());
                }
                Err(why)
            }
        }
    }))
}

/// Rolls back the call's transaction; or, in a level of it, rolls back to that level's savepoint and
/// ends it, dropping what it notified, the transaction around it going on. A level that can't be
/// undone (its transaction lost to another's write, which on Turso rolled it all back) leaves the
/// transaction broken: it can't commit, and its body learns so at its next statement.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_rollback() {
    roc::hosted(|| {
        let levels = CALL.with(|context| context.borrow().levels.len());
        if levels > 0 {
            let undone = in_time(on_db(async |client, _| db::rollback_to(client, levels).await))?;
            CALL.with(|context| {
                let mut context = context.borrow_mut();
                if let Some(notified) = context.levels.pop() {
                    context.notices.truncate(notified);
                }
                if let Err(why) = undone
                    && context.transaction.is_some()
                {
                    context.broken.get_or_insert(why);
                }
            });
            return Ok(());
        }
        let pinned = CALL.with(|context| {
            let mut context = context.borrow_mut();
            context.transaction_ended();
            context.transaction.take()
        });
        if let Some(client) = pinned {
            rolled_back(client);
        }
        Ok(())
    })
}

/// Whether the call's last transaction, rolled back, lost to another's write, or needed to be
/// exclusive (Turso's MVCC, D-049): `Db.transaction!` runs its body again. Never for a level inside
/// a transaction still open (D-076): the whole transaction lost, and it runs again from its start
/// once its outermost `Db.transaction!` has rolled it back.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_conflicted() -> bool {
    let _host = preempt::host();
    CALL.with(|context| {
        let context = context.borrow();
        context.conflicted && context.transaction.is_none()
    })
}

/// Listens to a channel of the database's: this call hears what is notified on it (`Db.notify!`,
/// or Postgres's `pg_notify`) on the topic `db:<channel>`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_db_listen(channel: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let channel = taken(channel);
    // Listening on the topic first, so a notification while Postgres is told isn't missed.
    let receiver = live::listen(&format!("db:{channel}"));
    CALL.with(|context| context.borrow_mut().listening.push(receiver));
    done(wait(db::listen(&channel)))
}

// ---- Live ----

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_live_publish(topic: RocStr, message: RocStr) {
    let _host = preempt::host();
    live::publish(&taken(topic), &taken(message));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_live_listen(topic: RocStr) {
    let _host = preempt::host();
    let receiver = live::listen(&taken(topic));
    CALL.with(|context| context.borrow_mut().listening.push(receiver));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_live_join(room: RocStr) {
    let _host = preempt::host();
    let room = taken(room);
    // Joining is published before this call listens, so it doesn't hear its own.
    live::join(&room);
    let receiver = live::listen(&room);
    CALL.with(|context| {
        let mut context = context.borrow_mut();
        context.listening.push(receiver);
        context.rooms.push(room);
    });
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_live_count(room: RocStr) -> u64 {
    let _host = preempt::host();
    live::count(&taken(room))
}

/// The next message on a topic the call listens to (0), none within `ms` (1), or what the call
/// waits on has gone: its stream's client, or the server, for a background loop (2).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_live_next(ms: u64) -> Heard {
    roc::hosted(|| {
        let (mut listening, gone) = CALL.with(|context| {
            let mut context = context.borrow_mut();
            (std::mem::take(&mut context.listening), context.gone())
        });
        let at = deadline();
        let heard: Result<(u8, Option<live::Message>), String> = wait(async {
            let quiet = tokio::time::sleep(Duration::from_millis(ms));
            let next = async {
                if listening.is_empty() {
                    return std::future::pending().await;
                }
                loop {
                    let receivers = listening.iter_mut().map(|receiver| Box::pin(receiver.recv()));
                    let (got, _, _) = select_all(receivers).await;
                    match got {
                        Ok(message) => return message,
                        // Fell behind: the oldest are gone; hear the next.
                        Err(broadcast::error::RecvError::Lagged(_)) => continue,
                        Err(broadcast::error::RecvError::Closed) => {
                            return std::future::pending().await;
                        }
                    }
                }
            };
            let late = async {
                match at {
                    Some(at) => tokio::time::sleep_until(at.into()).await,
                    None => std::future::pending().await,
                }
            };
            Ok(tokio::select! {
                message = next => (0, Some(message)),
                _ = quiet => (1, None),
                _ = gone => (2, None),
                _ = late => (3, None),
            })
        });
        CALL.with(|context| context.borrow_mut().listening = listening);
        let waited = match heard.unwrap_or((1, None)) {
            (3, _) => Err(Late),
            (status, message) => {
                let (topic, text) =
                    message.map(|message| (message.topic, message.text)).unwrap_or_default();
                Ok(Heard { message: roc_str(&text), topic: roc_str(&topic), status })
            }
        };
        in_time(waited)
    })
}

// ---- TCP ----

/// What a socket's effect came to, or `Late` if it failed because the call's deadline passed.
fn socket_in_time<T, E>(done: Result<T, E>) -> Result<Result<T, E>, Late> {
    match done {
        Err(_) if past_deadline() => Err(Late),
        done => Ok(done),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_tcp_connect(host: RocStr, port: u16, tls: bool) -> HostDbExecuteResult {
    roc::hosted(|| {
        let waited = {
            let host = taken(host);
            let made = guarded(|| tcp::connect(&host, port, tls, deadline()));
            if let Ok(id) = made {
                CALL.with(|context| context.borrow_mut().sockets.push(id));
            }
            socket_in_time(made)
        };
        Ok(number_or_error(in_time(waited)?))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_tcp_start_tls(id: u64, host: RocStr) -> HostDbScriptResult {
    roc::hosted(|| {
        let waited = {
            let host = taken(host);
            socket_in_time(guarded(|| tcp::start_tls(id, &host, deadline())))
        };
        Ok(done(in_time(waited)?))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_tcp_write(id: u64, bytes: RocListWith<u8, false>) -> HostDbScriptResult {
    roc::hosted(|| {
        let waited = {
            let copy = taken_bytes(bytes);
            socket_in_time(guarded(|| tcp::write(id, &copy, deadline())))
        };
        Ok(done(in_time(waited)?))
    })
}

/// Exactly `count` bytes; coded `ENDED` if the connection ends first.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_tcp_read_exactly(id: u64, count: u64) -> HostBlobGetResult {
    roc::hosted(|| {
        let waited = socket_in_time(guarded(|| tcp::read_exactly(id, count as usize, deadline())));
        Ok(coded_bytes(in_time(waited)?.map_err(unread)))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_tcp_read_up_to(id: u64, count: u64) -> BytesResult {
    roc::hosted(|| {
        let waited = socket_in_time(guarded(|| tcp::read_up_to(id, count as usize, deadline())));
        Ok(bytes_or_error(in_time(waited)?))
    })
}

/// Up to and including the next `byte`; coded `ENDED` if the connection ends first.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_tcp_read_until(id: u64, byte: u8) -> HostBlobGetResult {
    roc::hosted(|| {
        let waited = socket_in_time(guarded(|| tcp::read_until(id, byte, deadline())));
        Ok(coded_bytes(in_time(waited)?.map_err(unread)))
    })
}

/// Coded `QUIET` when nothing came within `ms`: the connection stays as it was. Past the call's
/// deadline it is cut off, as the other reads are.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_tcp_read_within(id: u64, count: u64, ms: u64) -> HostBlobGetResult {
    roc::hosted(|| {
        let waited =
            socket_in_time(guarded(|| tcp::read_within(id, count as usize, ms, deadline())));
        Ok(coded_bytes(in_time(waited)?.map_err(unread)))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_tcp_close(id: u64) {
    let _host = preempt::host();
    tcp::close(id);
    CALL.with(|context| context.borrow_mut().sockets.retain(|each| *each != id));
}

// ---- HTTP: requests to other servers ----

/// Makes a request and reads its answer whole (`client::fetch`), through the proxy `via` says
/// (`env`, `direct`, `via <url>`): any status is an answer; an `Err` says why there was none, coded
/// (`failure`).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_http_send(
    method: RocStr,
    url: RocStr,
    headers: RocStr,
    body: RocListWith<u8, false>,
    timeout_ms: u64,
    max_bytes: u64,
    follow: bool,
    via: RocStr,
) -> HostHttpSendResult {
    roc::hosted(|| {
        let waited = {
            let (method, url, headers, body, via) =
                (taken(method), taken(url), taken(headers), taken_bytes(body), taken(via));
            let fetched = guarded(|| -> Result<_, Coded> {
                let outbound =
                    client::Outbound::new(&method, &url, &headers, body)?.through(&via)?;
                let (timeout, max_bytes) =
                    (request_timeout(timeout_ms), (max_bytes > 0).then_some(max_bytes));
                wait(async { Ok(client::fetch(outbound, timeout, max_bytes, follow).await) })?
                    .map_err(failure)
            });
            socket_in_time(fetched)
        };
        Ok(match in_time(waited)? {
            Ok(answer) => {
                let answered = Answered {
                    body: roc_bytes(&answer.body),
                    headers: roc_str(&answer.headers),
                    status: answer.status,
                };
                HostHttpSendResult {
                    payload: HostHttpSendResultPayload { ok: ManuallyDrop::new(answered) },
                    tag: HostHttpSendResultTag::Ok,
                }
            }
            Err(failed) => HostHttpSendResult {
                payload: HostHttpSendResultPayload { err: failed.abi() },
                tag: HostHttpSendResultTag::Err,
            },
        })
    })
}

/// Another app's server half answers a request (`Wasm.respond!`): `crate::wasm` runs its module on a
/// thread for blocking work, the call paused meanwhile. Refused with `migrated: false` when the
/// directory hasn't had the module's migrations, and `busy: true` when the space's instance stayed
/// busy for as long as a request waits.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_wasm_respond(
    module: RocStr,
    data: RocStr,
    http: RocStr,
    method: RocStr,
    target: RocStr,
    headers: RocStr,
    body: RocListWith<u8, false>,
) -> HostWasmRespondResult {
    let _host = preempt::host();
    let (module, data, http, method, target, headers, body) = (
        taken(module),
        taken(data),
        taken(http),
        taken(method),
        taken(target),
        taken(headers),
        taken_bytes(body),
    );
    #[cfg(feature = "wasm")]
    let answered = {
        let asked = crate::wasm::Asked {
            module,
            data,
            http: http.lines().filter(|line| !line.is_empty()).map(str::to_string).collect(),
            method,
            target,
            headers,
            body,
        };
        // `wait`'s own error (a panic) is a failure like any other; the module's are within.
        wait(async move {
            let runtime = tokio::runtime::Handle::current();
            Ok(tokio::task::spawn_blocking(move || {
                crate::wasm::respond(asked, runtime).map_err(|refused| match refused {
                    crate::wasm::Refused::NotMigrated(names) => (false, false, names),
                    crate::wasm::Refused::Busy => (true, true, String::new()),
                    crate::wasm::Refused::Failed(why) => (false, true, why),
                })
            })
            .await
            .unwrap_or_else(|_| Err((false, true, "the host panicked".into()))))
        })
        .unwrap_or_else(|why| Err((false, true, why)))
    };
    #[cfg(not(feature = "wasm"))]
    let answered: Result<WasmAnswered, (bool, bool, String)> = {
        let _ = (module, data, http, method, target, headers, body);
        Err((false, true, WITHOUT_WASM.into()))
    };
    match answered {
        Ok(answer) => {
            let answered = Answered {
                body: roc_bytes(&answer.body),
                headers: roc_str(&answer.headers),
                status: answer.status,
            };
            HostWasmRespondResult {
                payload: HostWasmRespondResultPayload { ok: ManuallyDrop::new(answered) },
                tag: HostWasmRespondResultTag::Ok,
            }
        }
        Err((busy, migrated, why)) => HostWasmRespondResult {
            payload: HostWasmRespondResultPayload {
                err: ManuallyDrop::new(WasmRefused { busy, migrated, why: roc_str(&why) }),
            },
            tag: HostWasmRespondResultTag::Err,
        },
    }
}

/// Migrates a data directory for a module (`Wasm.migrate!`): its platform's start, in an instance
/// of its own, on a thread for blocking work.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_wasm_migrate(
    module: RocStr,
    data: RocStr,
    http: RocStr,
) -> HostDbScriptResult {
    let _host = preempt::host();
    let (module, data, http) = (taken(module), taken(data), taken(http));
    #[cfg(feature = "wasm")]
    let migrated = {
        let http: Vec<String> =
            http.lines().filter(|line| !line.is_empty()).map(str::to_string).collect();
        wait(async move {
            let runtime = tokio::runtime::Handle::current();
            tokio::task::spawn_blocking(move || crate::wasm::migrate(&module, &data, http, runtime))
                .await
                .unwrap_or_else(|_| Err("the host panicked".into()))
        })
    };
    #[cfg(not(feature = "wasm"))]
    let migrated: Result<(), String> = {
        let _ = (module, data, http);
        Err(WITHOUT_WASM.into())
    };
    done(migrated)
}

#[cfg(not(feature = "wasm"))]
const WITHOUT_WASM: &str = "this server's host was built without wasm (its `wasm` feature: `rocx build` adds it to an app that uses Wasm)";

#[cfg(not(feature = "wasm"))]
struct WasmAnswered {
    status: u16,
    headers: String,
    body: Vec<u8>,
}

/// The time a request may take: `timeout_ms` (0: no limit), and no longer than the call's deadline.
fn request_timeout(timeout_ms: u64) -> Option<Duration> {
    let timeout = (timeout_ms > 0).then(|| Duration::from_millis(timeout_ms));
    let left = deadline().map(|at| at.saturating_duration_since(Instant::now()));
    match (timeout, left) {
        (Some(given), Some(left)) => Some(given.min(left)),
        (given, left) => given.or(left),
    }
}

/// Why a request to another server came to nothing, as Roc reads it.
fn failure(failure: client::Failure) -> Coded {
    match failure {
        client::Failure::Http(why) => why.into(),
        client::Failure::TimedOut => Coded { code: TIMED_OUT, why: "timed out".into() },
        client::Failure::TooLarge => Coded { code: TOO_LARGE, why: "too large".into() },
    }
}

/// Makes a request as `roc_host_http_send` does, and keeps its answer's body for the call to read
/// in chunks (`roc_host_http_read`): `<id> <status>`, then its headers, a `name: value` a line.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_http_open(
    method: RocStr,
    url: RocStr,
    headers: RocStr,
    body: RocListWith<u8, false>,
    timeout_ms: u64,
    max_bytes: u64,
    follow: bool,
    via: RocStr,
) -> HostHttpOpenResult {
    roc::hosted(|| {
        let waited = {
            let (method, url, headers, body, via) =
                (taken(method), taken(url), taken(headers), taken_bytes(body), taken(via));
            let opened = guarded(|| -> Result<_, Coded> {
                let outbound =
                    client::Outbound::new(&method, &url, &headers, body)?.through(&via)?;
                let (timeout, max_bytes) =
                    (request_timeout(timeout_ms), (max_bytes > 0).then_some(max_bytes));
                let (id, status, headers) = wait(async {
                    Ok(client::open_chunked(outbound, timeout, max_bytes, follow).await)
                })?
                .map_err(failure)?;
                CALL.with(|context| context.borrow_mut().chunked.push(id));
                Ok(format!("{id} {status}\n{headers}"))
            });
            socket_in_time(opened)
        };
        Ok(match in_time(waited)? {
            Ok(text) => HostHttpOpenResult {
                payload: HostHttpOpenResultPayload { ok: ManuallyDrop::new(roc_str(&text)) },
                tag: HostHttpOpenResultTag::Ok,
            },
            Err(failed) => HostHttpOpenResult {
                payload: HostHttpOpenResultPayload { err: failed.abi() },
                tag: HostHttpOpenResultTag::Err,
            },
        })
    })
}

/// The next chunk of an answer's body this call keeps (`roc_host_http_open`), as it comes: empty at
/// its end; "timed out", "too large", or why it broke off. After either, it is let go.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_http_read(id: u64) -> HostBlobGetResult {
    roc::hosted(|| {
        let waited = {
            let read = guarded(|| -> Result<_, Coded> {
                if !CALL.with(|context| context.borrow().chunked.contains(&id)) {
                    return Err("that answer's body isn't this call's to read".to_string().into());
                }
                let read = wait(async { Ok(client::chunk(id).await) })?.map_err(failure);
                if !matches!(&read, Ok(chunk) if !chunk.is_empty()) {
                    CALL.with(|context| context.borrow_mut().chunked.retain(|each| *each != id));
                }
                read
            });
            socket_in_time(read)
        };
        Ok(coded_bytes(in_time(waited)?))
    })
}

/// Lets go of an answer's body this call keeps, read or not: its connection is closed, unless what
/// is left of the body has come already.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_http_close(id: u64) {
    let _host = preempt::host();
    if CALL.with(|context| context.borrow().chunked.contains(&id)) {
        client::let_go(id);
        CALL.with(|context| context.borrow_mut().chunked.retain(|each| *each != id));
    }
}

// ---- AES-GCM ----

/// `plaintext` sealed under `key` (32 bytes): a fresh random nonce, the ciphertext, the tag; coded
/// `BAD_KEY`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_aes_gcm_seal(
    key: RocListWith<u8, false>,
    plaintext: RocListWith<u8, false>,
) -> HostBlobGetResult {
    let _host = preempt::host();
    let (key, plaintext) = (taken_bytes(key), taken_bytes(plaintext));
    coded_bytes(guarded(|| seal(&key, &plaintext)).map_err(Coded::from))
}

/// What `roc_host_aes_gcm_seal` sealed under `key`; coded `BAD_KEY` or `FORGED`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_aes_gcm_open(
    key: RocListWith<u8, false>,
    sealed: RocListWith<u8, false>,
) -> HostBlobGetResult {
    let _host = preempt::host();
    let (key, sealed) = (taken_bytes(key), taken_bytes(sealed));
    coded_bytes(guarded(|| open(&key, &sealed)).map_err(Coded::from))
}

/// Why AES-GCM gave nothing: a key of the wrong size; sealed bytes changed, or not sealed under the
/// key; a nonce of the wrong size; or anything else, as said.
enum AesFailure {
    BadKey,
    Forged,
    BadNonce,
    Failed(String),
}

impl From<String> for AesFailure {
    fn from(why: String) -> Self {
        AesFailure::Failed(why)
    }
}

impl From<AesFailure> for Coded {
    fn from(failure: AesFailure) -> Self {
        match failure {
            AesFailure::BadKey => Coded { code: BAD_KEY, why: "bad key".into() },
            AesFailure::Forged => Coded { code: FORGED, why: "forged".into() },
            AesFailure::BadNonce => Coded { code: BAD_NONCE, why: "bad nonce".into() },
            AesFailure::Failed(why) => why.into(),
        }
    }
}

const NONCE: usize = 12;
const TAG: usize = 16;

fn aes_key(key: &[u8]) -> Result<ring::aead::LessSafeKey, AesFailure> {
    let key = ring::aead::UnboundKey::new(&ring::aead::AES_256_GCM, key)
        .map_err(|_| AesFailure::BadKey)?;
    Ok(ring::aead::LessSafeKey::new(key))
}

fn seal(key: &[u8], plaintext: &[u8]) -> Result<Vec<u8>, AesFailure> {
    let key = aes_key(key)?;
    let nonce: [u8; NONCE] = random(NONCE)?.try_into().map_err(|_| "no nonce".to_string())?;
    let mut sealed = Vec::with_capacity(NONCE + plaintext.len() + TAG);
    sealed.extend_from_slice(&nonce);
    sealed.extend_from_slice(plaintext);
    let tag = key
        .seal_in_place_separate_tag(
            ring::aead::Nonce::assume_unique_for_key(nonce),
            ring::aead::Aad::empty(),
            &mut sealed[NONCE..],
        )
        .map_err(|_| "too long to seal".to_string())?;
    sealed.extend_from_slice(tag.as_ref());
    Ok(sealed)
}

fn open(key: &[u8], sealed: &[u8]) -> Result<Vec<u8>, AesFailure> {
    let key = aes_key(key)?;
    if sealed.len() < NONCE + TAG {
        return Err(AesFailure::Forged);
    }
    let (nonce, rest) = sealed.split_at(NONCE);
    let nonce =
        ring::aead::Nonce::try_assume_unique_for_key(nonce).map_err(|_| AesFailure::Forged)?;
    let mut buffer = rest.to_vec();
    let plaintext = key
        .open_in_place(nonce, ring::aead::Aad::empty(), &mut buffer)
        .map_err(|_| AesFailure::Forged)?;
    Ok(plaintext.to_vec())
}

/// `plaintext` sealed under `key` with the caller's 12-byte `nonce` (RFC 8188's, Web Push's):
/// AES-128 under a 16-byte key, AES-256 under a 32-byte one; the ciphertext, then the tag. Coded
/// `BAD_KEY` or `BAD_NONCE`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_aes_gcm_seal_with_nonce(
    key: RocListWith<u8, false>,
    nonce: RocListWith<u8, false>,
    plaintext: RocListWith<u8, false>,
) -> HostBlobGetResult {
    let _host = preempt::host();
    let (key, nonce, plaintext) = (taken_bytes(key), taken_bytes(nonce), taken_bytes(plaintext));
    coded_bytes(guarded(|| seal_with_nonce(&key, &nonce, &plaintext)).map_err(Coded::from))
}

fn seal_with_nonce(key: &[u8], nonce: &[u8], plaintext: &[u8]) -> Result<Vec<u8>, AesFailure> {
    let algorithm = match key.len() {
        16 => &ring::aead::AES_128_GCM,
        32 => &ring::aead::AES_256_GCM,
        _ => return Err(AesFailure::BadKey),
    };
    let key = ring::aead::LessSafeKey::new(
        ring::aead::UnboundKey::new(algorithm, key).map_err(|_| AesFailure::BadKey)?,
    );
    let nonce =
        ring::aead::Nonce::try_assume_unique_for_key(nonce).map_err(|_| AesFailure::BadNonce)?;
    let mut sealed = plaintext.to_vec();
    key.seal_in_place_append_tag(nonce, ring::aead::Aad::empty(), &mut sealed)
        .map_err(|_| "too long to seal".to_string())?;
    Ok(sealed)
}

// ---- P-256 ----

/// ECDH on P-256 with a key pair made for this call alone, and forgotten with it: its public key
/// (65 bytes, uncompressed), then the 32 bytes it shares with `peer`; "bad key" unless `peer` is an
/// uncompressed point on the curve (ring checks it is).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_p256_ecdh(peer: RocListWith<u8, false>) -> BytesResult {
    let _host = preempt::host();
    let peer = taken_bytes(peer);
    bytes_or_error(guarded(|| p256_ecdh(&peer)))
}

/// ES256: the signature of `message` by `private_key` (its 32-byte scalar), whose public key is
/// `public_key` (65 bytes, uncompressed): 64 bytes, `r` then `s`; "bad key" when they aren't a
/// pair (ring checks the scalar gives the point).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_p256_sign(
    private_key: RocListWith<u8, false>,
    public_key: RocListWith<u8, false>,
    message: RocListWith<u8, false>,
) -> BytesResult {
    let _host = preempt::host();
    let (private_key, public_key, message) =
        (taken_bytes(private_key), taken_bytes(public_key), taken_bytes(message));
    bytes_or_error(guarded(|| p256_sign(&private_key, &public_key, &message)))
}

/// A new P-256 key pair: its public key (65 bytes, uncompressed), then its private key (the 32-byte
/// scalar). Crashes the call when the operating system gives no random bytes, as random bytes do.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_p256_generate() -> RocListWith<u8, false> {
    roc::hosted(|| match guarded(p256_generate) {
        Ok(both) => Ok(roc_bytes(&both)),
        Err(why) => Err(Ended::Crashed(why)),
    })
}

/// ring makes the pair (`generate_pkcs8`) but hands it out only as PKCS#8, which for P-256 it
/// writes from one template: 36 bytes (PrivateKeyInfo's start, then ECPrivateKey's, RFC 5208 and
/// RFC 5915), the scalar, 5 bytes (the `[1]` public key's BIT STRING), the point. Both are taken
/// from where the template puts them, its bytes around them checked, and the pair checked again
/// by ring as `sign!` takes it.
fn p256_generate() -> Result<Vec<u8>, String> {
    use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair};
    let random = ring::rand::SystemRandom::new();
    let document = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &random)
        .map_err(|_| "the operating system gave no random bytes".to_string())?;
    let pkcs8 = document.as_ref();
    if pkcs8.len() != 138
        || pkcs8[34..36] != [0x04, 0x20]
        || pkcs8[68..73] != [0xa1, 0x44, 0x03, 0x42, 0x00]
        || pkcs8[73] != 4
    {
        return Err("ring's PKCS#8 for P-256 isn't laid out as it was".into());
    }
    let (private_key, public_key) = (&pkcs8[36..68], &pkcs8[73..138]);
    EcdsaKeyPair::from_private_key_and_public_key(
        &ECDSA_P256_SHA256_FIXED_SIGNING, private_key, public_key, &random,
    )
    .map_err(|_| "ring's PKCS#8 for P-256 isn't laid out as it was".to_string())?;
    Ok([public_key, private_key].concat())
}

fn p256_ecdh(peer: &[u8]) -> Result<Vec<u8>, String> {
    use ring::agreement::{ECDH_P256, EphemeralPrivateKey, UnparsedPublicKey, agree_ephemeral};
    let random = ring::rand::SystemRandom::new();
    let mine = EphemeralPrivateKey::generate(&ECDH_P256, &random)
        .map_err(|_| "the operating system gave no random bytes".to_string())?;
    let mut both =
        mine.compute_public_key().map_err(|_| "no public key".to_string())?.as_ref().to_vec();
    let shared =
        agree_ephemeral(mine, &UnparsedPublicKey::new(&ECDH_P256, peer), |secret| secret.to_vec())
            .map_err(|_| "bad key".to_string())?;
    both.extend_from_slice(&shared);
    Ok(both)
}

fn p256_sign(private_key: &[u8], public_key: &[u8], message: &[u8]) -> Result<Vec<u8>, String> {
    use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair};
    let random = ring::rand::SystemRandom::new();
    let pair = EcdsaKeyPair::from_private_key_and_public_key(
        &ECDSA_P256_SHA256_FIXED_SIGNING, private_key, public_key, &random,
    )
    .map_err(|_| "bad key".to_string())?;
    let signature = pair
        .sign(&random, message)
        .map_err(|_| "the operating system gave no random bytes".to_string())?;
    Ok(signature.as_ref().to_vec())
}

// ---- Passwords (`Password`) ----

/// A new hash of a password: Argon2id, version 19, with the memory (KiB) and passes the call gives
/// (`password_settings` keeps them in bounds), one lane, a 32-byte tag, and a 16-byte salt from
/// ring's system random, as a PHC string. Run on a blocking thread, in its turn (`hashing`).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_password_hash(
    password: RocStr,
    memory_kib: u32,
    passes: u32,
) -> TextResult {
    let _host = preempt::host();
    let password = taken(password);
    let settings = password_settings(memory_kib, passes);
    text_or_error(hashing(move || password_hash(&password, settings)).and_then(|hashed| hashed))
}

/// 1 when the password is the one the stored hash was made from and the hash is what
/// `roc_host_password_hash` makes with these settings; 2 when it is but the hash is older or made
/// with others; 0 otherwise (a wrong password, a hash that can't be read, or the host failed).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_password_check(
    password: RocStr,
    stored: RocStr,
    memory_kib: u32,
    passes: u32,
) -> u8 {
    let _host = preempt::host();
    let (password, stored) = (taken(password), taken(stored));
    let settings = password_settings(memory_kib, passes);
    hashing(move || password_check(&password, &stored, settings) as u8).unwrap_or(0)
}

/// What a check found: the codes `Password.check!` reads.
#[derive(Clone, Copy, PartialEq, Debug)]
enum PasswordCheck {
    Wrong = 0,
    Right = 1,
    Rehash = 2,
}

/// Argon2id's cost: memory in KiB and passes, one lane (the crate hashes on one thread, so more
/// lanes would change the hash without making it faster).
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
struct PasswordSettings {
    memory_kib: u32,
    passes: u32,
}

/// The most passes and memory a hash is made or checked with: past these, a typo or a hash
/// imported from elsewhere would take a core for seconds, or a GiB for each core.
const PASSWORD_PASSES_MOST: u32 = 10;
const PASSWORD_MEMORY_MOST: u32 = 1 << 20;

/// The least memory OWASP's cheat sheet allows for Argon2id at each number of passes (1 to 5;
/// more passes need no more than 5's).
const PASSWORD_MEMORY_LEAST: [u32; 5] = [47104, 19456, 12288, 9216, 7168];

/// The settings a call gives, kept in bounds: passes 1 to `PASSWORD_PASSES_MOST`, memory at least
/// OWASP's for those passes and at most `PASSWORD_MEMORY_MOST`. Settings out of bounds are a
/// mistake in the app, worked around and said once.
fn password_settings(memory_kib: u32, passes: u32) -> PasswordSettings {
    let kept = password_bounded(memory_kib, passes);
    if kept != (PasswordSettings { memory_kib, passes }) {
        crate::logging::warn_once(
            &format!("password settings {memory_kib} {passes}"),
            format!(
                "Password: {memory_kib} KiB and {passes} passes are out of bounds, so hashes use {} KiB and {} passes (OWASP's least for the passes, at most {PASSWORD_PASSES_MOST} passes and 1 GiB)",
                kept.memory_kib, kept.passes
            ),
            String::new(),
        );
    }
    kept
}

fn password_bounded(memory_kib: u32, passes: u32) -> PasswordSettings {
    let passes = passes.clamp(1, PASSWORD_PASSES_MOST);
    let least = PASSWORD_MEMORY_LEAST[(passes as usize).min(PASSWORD_MEMORY_LEAST.len()) - 1];
    PasswordSettings { memory_kib: memory_kib.clamp(least, PASSWORD_MEMORY_MOST), passes }
}

fn password_argon2(settings: PasswordSettings) -> argon2::Argon2<'static> {
    let params =
        argon2::Params::new(settings.memory_kib, settings.passes, 1, None).unwrap_or_default();
    argon2::Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13, params)
}

fn password_hash(password: &str, settings: PasswordSettings) -> Result<String, String> {
    use argon2::password_hash::{PasswordHasher, SaltString};
    let mut salt = [0u8; 16];
    ring::rand::SecureRandom::fill(&ring::rand::SystemRandom::new(), &mut salt)
        .map_err(|_| "the operating system gave no random bytes".to_string())?;
    let salt = SaltString::encode_b64(&salt).map_err(|why| why.to_string())?;
    password_argon2(settings)
        .hash_password(password.as_bytes(), &salt)
        .map(|hash| hash.to_string())
        .map_err(|why| why.to_string())
}

fn password_check(password: &str, stored: &str, settings: PasswordSettings) -> PasswordCheck {
    use argon2::password_hash::{PasswordHash, PasswordVerifier};
    password_checked(password, stored, settings).unwrap_or_else(|| {
        // No hash to check against (an address nobody has, or one that can't be read): the same
        // work against one made with these settings, so the answer takes as long as a real check's.
        if let Ok(dummy) = PasswordHash::new(&password_dummy(settings)) {
            let _ = password_argon2(settings).verify_password(password.as_bytes(), &dummy);
        }
        PasswordCheck::Wrong
    })
}

/// The check, or `None` when `stored` is no hash this can check (or one costlier than the bounds).
fn password_checked(
    password: &str,
    stored: &str,
    settings: PasswordSettings,
) -> Option<PasswordCheck> {
    use argon2::password_hash::{Error, PasswordHash, PasswordVerifier};
    // bcrypt's three prefixes hash alike; whatever matches one is older than Argon2id.
    if ["$2a$", "$2b$", "$2y$"].iter().any(|prefix| stored.starts_with(prefix)) {
        return match bcrypt::verify(password, stored) {
            Ok(true) => Some(PasswordCheck::Rehash),
            Ok(false) => Some(PasswordCheck::Wrong),
            Err(_) => None,
        };
    }
    let hash = PasswordHash::new(stored).ok()?;
    let argon2 = matches!(hash.algorithm.as_str(), "argon2id" | "argon2i" | "argon2d");
    if !argon2 || hash.salt.is_none() || hash.hash.is_none() {
        return None;
    }
    let params = argon2::Params::try_from(&hash).ok()?;
    if params.m_cost() > PASSWORD_MEMORY_MOST
        || params.t_cost() > PASSWORD_PASSES_MOST
        || params.p_cost() > 16
    {
        return None;
    }
    // The crate checks with the hash's own algorithm, version and settings.
    match argon2::Argon2::default().verify_password(password.as_bytes(), &hash) {
        Ok(()) if password_current(&hash, settings) => Some(PasswordCheck::Right),
        Ok(()) => Some(PasswordCheck::Rehash),
        Err(Error::Password) => Some(PasswordCheck::Wrong),
        Err(_) => None,
    }
}

/// Whether a hash was made as `password_hash` makes one now with `settings`.
fn password_current(
    hash: &argon2::password_hash::PasswordHash,
    settings: PasswordSettings,
) -> bool {
    hash.algorithm.as_str() == "argon2id"
        && hash.version == Some(0x13)
        && argon2::Params::try_from(hash).is_ok_and(|params| {
            params.m_cost() == settings.memory_kib
                && params.t_cost() == settings.passes
                && params.p_cost() == 1
                && params.output_len() == Some(argon2::Params::DEFAULT_OUTPUT_LEN)
        })
}

/// A hash of a random password with `settings`, made the first time a check with them has none
/// to check against. An app has one or two settings; past a few, the oldest is forgotten.
fn password_dummy(settings: PasswordSettings) -> String {
    static DUMMIES: std::sync::Mutex<Vec<(PasswordSettings, String)>> =
        std::sync::Mutex::new(Vec::new());
    let mut dummies = DUMMIES.locked();
    if let Some((_, dummy)) = dummies.iter().find(|(each, _)| *each == settings) {
        return dummy.clone();
    }
    let mut random = [0u8; 16];
    let _ = ring::rand::SecureRandom::fill(&ring::rand::SystemRandom::new(), &mut random);
    let password: String = random.iter().map(|byte| format!("{byte:02x}")).collect();
    let dummy = password_hash(&password, settings).unwrap_or_default();
    if dummies.len() >= 8 {
        dummies.remove(0);
    }
    dummies.push((settings, dummy.clone()));
    dummy
}

/// `work` on one of tokio's blocking threads, at most as many at once as the machine has cores:
/// each Argon2id takes its memory (19 MiB by default) and a core for some 20 ms, so a burst of sign-ins waits its turn
/// instead of taking the memory of hundreds at once. The call pauses meanwhile, holding no Roc thread.
fn hashing<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static) -> Result<T, String> {
    static TURNS: OnceLock<tokio::sync::Semaphore> = OnceLock::new();
    let turns = TURNS.get_or_init(|| {
        tokio::sync::Semaphore::new(std::thread::available_parallelism().map_or(4, usize::from))
    });
    wait(async move {
        let _turn = turns.acquire().await.map_err(|_| "the host is stopping".to_string())?;
        tokio::task::spawn_blocking(work).await.map_err(|_| "the host panicked".to_string())
    })
}

// ---- Time zones ----

/// The offset from UTC, in seconds, of the IANA time zone `zone` at `at_ms` (milliseconds since the
/// epoch), summer time counted, from the zone database compiled in (chrono-tz); an `Err` for a name
/// it doesn't have.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_zone_offset(zone: RocStr, at_ms: i64) -> HostZoneOffsetResult {
    let _host = preempt::host();
    use chrono::{Offset, TimeZone};
    let zone = taken(zone);
    let offset = zone
        .parse::<chrono_tz::Tz>()
        .map_err(|_| format!("no time zone is called {zone}"))
        .and_then(|tz| {
            let at = chrono::DateTime::from_timestamp_millis(at_ms)
                .ok_or_else(|| format!("{at_ms} ms isn't a moment"))?;
            Ok(i64::from(tz.offset_from_utc_datetime(&at.naive_utc()).fix().local_minus_utc()))
        });
    match offset {
        Ok(seconds) => HostZoneOffsetResult {
            payload: HostZoneOffsetResultPayload { ok: ManuallyDrop::new(seconds) },
            tag: HostZoneOffsetResultTag::Ok,
        },
        Err(why) => HostZoneOffsetResult {
            payload: HostZoneOffsetResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: HostZoneOffsetResultTag::Err,
        },
    }
}

// ---- Objects kept by key (packages/file-storage's file: and memory: buckets, D-047) ----

/// Runs `work` (files: it blocks) on a thread for blocking work, the call paused meanwhile.
fn blocking<T: Send + 'static, E: From<String> + Send + 'static>(
    work: impl FnOnce() -> Result<T, E> + Send + 'static,
) -> Result<T, E> {
    // `wait` fails only with why (a panic, no runtime): what `work` answers comes back inside it.
    wait(async move { Ok(tokio::task::spawn_blocking(work).await) }).map_or_else(
        |why| Err(E::from(why)),
        |joined| joined.unwrap_or_else(|_| Err(E::from("the host panicked".to_string()))),
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_blob_put(
    root: RocStr,
    key: RocStr,
    bytes: RocListWith<u8, false>,
    content_type: RocStr,
) -> HostDbScriptResult {
    let _host = preempt::host();
    let (root, key, content_type) = (taken(root), taken(key), taken(content_type));
    let owned = bytes.as_slice().to_vec();
    // SAFETY: Roc's ABI (roc.rs): the hosted function owns this reference, let go of once.
    unsafe { bytes.decref(&roc::host()) };
    done(blocking(move || blobs::put(&blobs::root(&root)?, &key, owned, &content_type)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_blob_get(root: RocStr, key: RocStr) -> HostBlobGetResult {
    let _host = preempt::host();
    let (root, key) = (taken(root), taken(key));
    coded_bytes(blocking(move || blobs::get(&blobs::root(&root)?, &key)).map_err(blob_failure))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_blob_range(
    root: RocStr,
    key: RocStr,
    offset: u64,
    length: u64,
) -> HostBlobRangeResult {
    let _host = preempt::host();
    let (root, key) = (taken(root), taken(key));
    match blocking(move || blobs::range(&blobs::root(&root)?, &key, offset, length)) {
        Ok((bytes, size)) => HostBlobRangeResult {
            payload: HostBlobRangeResultPayload {
                ok: ManuallyDrop::new(Ranged { size, bytes: roc_bytes(&bytes) }),
            },
            tag: HostBlobRangeResultTag::Ok,
        },
        Err(why) => HostBlobRangeResult {
            payload: HostBlobRangeResultPayload { err: blob_failure(why).abi() },
            tag: HostBlobRangeResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_blob_head(root: RocStr, key: RocStr) -> HostBlobHeadResult {
    let _host = preempt::host();
    let (root, key) = (taken(root), taken(key));
    match blocking(move || blobs::head(&blobs::root(&root)?, &key)) {
        Ok(info) => HostBlobHeadResult {
            payload: HostBlobHeadResultPayload {
                ok: ManuallyDrop::new(Headed {
                    size: info.size,
                    content_type: roc_str(&info.content_type),
                    etag: roc_str(&info.etag),
                }),
            },
            tag: HostBlobHeadResultTag::Ok,
        },
        Err(why) => HostBlobHeadResult {
            payload: HostBlobHeadResultPayload { err: blob_failure(why).abi() },
            tag: HostBlobHeadResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_blob_delete(root: RocStr, key: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let (root, key) = (taken(root), taken(key));
    done(blocking(move || blobs::delete(&blobs::root(&root)?, &key)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_blob_compose(
    root: RocStr,
    parts: RocList<RocStr>,
    key: RocStr,
    content_type: RocStr,
) -> HostBlobComposeResult {
    let _host = preempt::host();
    let (root, key, content_type) = (taken(root), taken(key), taken(content_type));
    let named: Vec<String> = parts.as_slice().iter().map(|part| part.as_str().to_owned()).collect();
    // SAFETY: Roc's ABI (roc.rs): the hosted function owns this list's reference (and so its
    // Strs'), let go of once, after the copies.
    unsafe { crate::abi::decref_list_of_str(parts, &roc::host()) };
    match blocking(move || blobs::compose(&blobs::root(&root)?, &named, &key, &content_type)) {
        Ok(()) => HostBlobComposeResult {
            payload: HostBlobComposeResultPayload { ok: [] },
            tag: HostBlobComposeResultTag::Ok,
        },
        Err(why) => HostBlobComposeResult {
            payload: HostBlobComposeResultPayload { err: blob_failure(why).abi() },
            tag: HostBlobComposeResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_blob_check(root: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let root = taken(root);
    done(blocking(move || blobs::check(&blobs::root(&root)?)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_blob_secret(root: RocStr) -> RocStr {
    let _host = preempt::host();
    roc_str(&blobs::secret(&taken(root)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_blob_keys(root: RocStr, prefix: RocStr) -> HostBlobKeysResult {
    let _host = preempt::host();
    let (root, prefix) = (taken(root), taken(prefix));
    match blocking(move || blobs::keys(&blobs::root(&root)?, &prefix)) {
        Ok(keys) => {
            let host = roc::host();
            let listed: Vec<RocStr> = keys.iter().map(|key| roc_str(key)).collect();
            HostBlobKeysResult {
                payload: HostBlobKeysResultPayload {
                    // SAFETY: a shallow copy, which `from_slice` asks to own its elements: each Str
                    // was just made with one reference, which moves into the list (`RocStr` has no
                    // `Drop`, so `listed` going lets go of none).
                    ok: ManuallyDrop::new(unsafe { RocList::from_slice(&listed, &host) }),
                },
                tag: HostBlobKeysResultTag::Ok,
            }
        }
        Err(why) => HostBlobKeysResult {
            payload: HostBlobKeysResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: HostBlobKeysResultTag::Err,
        },
    }
}

// ---- Programs and files (`Cmd`, `File`, D-185) ----
//
// The command-line platform's two modules, on the server: a program run to its end on a blocking
// thread, with a time limit and a cap on what is kept of its output (commands.rs); files read and
// written on one (disk.rs). The call waits; the server's other calls go on.

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_cmd_run(
    program: RocStr,
    args: RocList<RocStr>,
    cwd: RocStr,
    vars: RocList<RocStr>,
    input: RocStr,
    mode: u8,
    limit_ms: u64,
    cap: u64,
) -> crate::abi::HostCmdRunResult {
    let _host = preempt::host();
    use crate::abi::{
        AnonStruct4789a1b2f954e45c as Ran, HostCmdRunResult, HostCmdRunResultPayload,
        HostCmdRunResultTag,
    };
    let strings = |list: RocList<RocStr>| -> Vec<String> {
        let owned = list.as_slice().iter().map(|each| each.as_str().to_owned()).collect();
        // SAFETY: Roc's ABI (roc.rs): the hosted function owns this list's reference (and so its
        // Strs'), let go of once, after the copies.
        unsafe { crate::abi::decref_list_of_str(list, &roc::host()) };
        owned
    };
    let asked = crate::commands::Asked {
        program: taken(program),
        args: strings(args),
        cwd: taken(cwd),
        vars: strings(vars),
        input: taken(input),
        mode,
        limit_ms,
        cap,
    };
    match blocking(move || crate::commands::run(asked).map_err(|error| error.to_string())) {
        Ok(ran) => HostCmdRunResult {
            payload: HostCmdRunResultPayload {
                ok: ManuallyDrop::new(Ran {
                    err: roc_str(&ran.err),
                    out: roc_str(&ran.out),
                    code: ran.code,
                }),
            },
            tag: HostCmdRunResultTag::Ok,
        },
        Err(why) => HostCmdRunResult {
            payload: HostCmdRunResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: HostCmdRunResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_exists(path: RocStr) -> bool {
    let _host = preempt::host();
    let path = taken(path);
    blocking(move || Ok::<_, String>(crate::disk::exists(&path))).unwrap_or(false)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_is_dir(path: RocStr) -> bool {
    let _host = preempt::host();
    let path = taken(path);
    blocking(move || Ok::<_, String>(crate::disk::is_dir(&path))).unwrap_or(false)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_modified(path: RocStr) -> u64 {
    let _host = preempt::host();
    let path = taken(path);
    blocking(move || Ok::<_, String>(crate::disk::modified(&path))).unwrap_or(0)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_read(path: RocStr) -> TextResult {
    let _host = preempt::host();
    let path = taken(path);
    text_or_error(blocking(move || crate::disk::read(&path)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_read_bytes(path: RocStr) -> BytesResult {
    let _host = preempt::host();
    let path = taken(path);
    bytes_or_error(blocking(move || crate::disk::read_bytes(&path)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_write_file(path: RocStr, text: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let (path, text) = (taken(path), taken(text));
    done(blocking(move || crate::disk::write(&path, text.as_bytes())))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_write_bytes(
    path: RocStr,
    bytes: RocListWith<u8, false>,
) -> HostDbScriptResult {
    let _host = preempt::host();
    let path = taken(path);
    let owned = taken_bytes(bytes);
    done(blocking(move || crate::disk::write(&path, &owned)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_create_new(
    path: RocStr,
    text: RocStr,
) -> crate::abi::HostFileCreateNewResult {
    let _host = preempt::host();
    use crate::abi::{
        HostFileCreateNewResult, HostFileCreateNewResultPayload, HostFileCreateNewResultTag,
    };
    let (path, text) = (taken(path), taken(text));
    match blocking(move || crate::disk::create_new(&path, &text)) {
        Ok(made) => HostFileCreateNewResult {
            payload: HostFileCreateNewResultPayload { ok: ManuallyDrop::new(made) },
            tag: HostFileCreateNewResultTag::Ok,
        },
        Err(why) => HostFileCreateNewResult {
            payload: HostFileCreateNewResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: HostFileCreateNewResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_rename(from: RocStr, to: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let (from, to) = (taken(from), taken(to));
    done(blocking(move || crate::disk::rename(&from, &to)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_real_path(path: RocStr) -> TextResult {
    let _host = preempt::host();
    let path = taken(path);
    text_or_error(blocking(move || crate::disk::real_path(&path)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_make_dirs(path: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let path = taken(path);
    done(blocking(move || crate::disk::make_dirs(&path)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_list(path: RocStr) -> HostBlobKeysResult {
    let _host = preempt::host();
    let path = taken(path);
    match blocking(move || crate::disk::list(&path)) {
        Ok(names) => {
            let host = roc::host();
            let listed: Vec<RocStr> = names.iter().map(|name| roc_str(name)).collect();
            HostBlobKeysResult {
                payload: HostBlobKeysResultPayload {
                    // SAFETY: a shallow copy, which `from_slice` asks to own its elements: each Str
                    // was just made with one reference, which moves into the list (`RocStr` has no
                    // `Drop`, so `listed` going lets go of none).
                    ok: ManuallyDrop::new(unsafe { RocList::from_slice(&listed, &host) }),
                },
                tag: HostBlobKeysResultTag::Ok,
            }
        }
        Err(why) => HostBlobKeysResult {
            payload: HostBlobKeysResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: HostBlobKeysResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_delete(path: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let path = taken(path);
    done(blocking(move || crate::disk::delete(&path)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_copy(from: RocStr, to: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let (from, to) = (taken(from), taken(to));
    done(blocking(move || crate::disk::copy(&from, &to)))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_file_symlink(target: RocStr, link: RocStr) -> HostDbScriptResult {
    let _host = preempt::host();
    let (target, link) = (taken(target), taken(link));
    done(blocking(move || crate::disk::symlink(&target, &link)))
}

#[cfg(test)]
mod password_tests {
    use super::*;

    const OWASP: PasswordSettings = PasswordSettings { memory_kib: 19456, passes: 2 };

    #[test]
    fn a_new_hash_is_argon2id_and_checks() {
        let hash = password_hash("correct horse", OWASP).unwrap();
        assert!(hash.starts_with("$argon2id$v=19$m=19456,t=2,p=1$"), "{hash}");
        assert_eq!(password_check("correct horse", &hash, OWASP), PasswordCheck::Right);
        assert_eq!(password_check("correct horsf", &hash, OWASP), PasswordCheck::Wrong);
        assert_ne!(password_hash("correct horse", OWASP).unwrap(), hash);
    }

    #[test]
    fn settings_make_the_hash_and_others_ask_for_it_again() {
        let other = PasswordSettings { memory_kib: 47104, passes: 1 };
        let hash = password_hash("pw", other).unwrap();
        assert!(hash.starts_with("$argon2id$v=19$m=47104,t=1,p=1$"), "{hash}");
        assert_eq!(password_check("pw", &hash, other), PasswordCheck::Right);
        assert_eq!(password_check("pw", &hash, OWASP), PasswordCheck::Rehash);
        assert_eq!(password_check("px", &hash, OWASP), PasswordCheck::Wrong);
    }

    #[test]
    fn settings_out_of_bounds_are_kept_in() {
        let kept = |memory_kib, passes| password_bounded(memory_kib, passes);
        assert_eq!(kept(19456, 2), OWASP);
        assert_eq!(kept(64, 2), OWASP);
        assert_eq!(kept(0, 0), PasswordSettings { memory_kib: 47104, passes: 1 });
        assert_eq!(kept(1000, 3), PasswordSettings { memory_kib: 12288, passes: 3 });
        assert_eq!(kept(1000, 7), PasswordSettings { memory_kib: 7168, passes: 7 });
        assert_eq!(kept(u32::MAX, 99), PasswordSettings { memory_kib: 1 << 20, passes: 10 });
    }

    #[test]
    fn older_hashes_check_and_ask_to_be_made_again() {
        // RFC 9106's settings aside, a cheaper Argon2id.
        let cheap = argon2::Argon2::new(
            argon2::Algorithm::Argon2id,
            argon2::Version::V0x13,
            argon2::Params::new(64, 1, 1, None).unwrap(),
        );
        let salt = argon2::password_hash::SaltString::encode_b64(b"0123456789abcdef").unwrap();
        let hash = argon2::password_hash::PasswordHasher::hash_password(&cheap, b"pw", &salt)
            .unwrap()
            .to_string();
        assert_eq!(password_check("pw", &hash, OWASP), PasswordCheck::Rehash);
        assert_eq!(password_check("px", &hash, OWASP), PasswordCheck::Wrong);
        // bcrypt: OpenBSD's own vector, the same hash as $2b$ and $2y$.
        let bcrypt = "$2a$06$If6bvum7DFjUnE9p2uDeDu0YHzrHM6tf.iqN8.yx.jNN1ILEf7h0i";
        assert_eq!(password_check("abc", bcrypt, OWASP), PasswordCheck::Rehash);
        assert_eq!(
            password_check("abc", &bcrypt.replacen("$2a$", "$2b$", 1), OWASP),
            PasswordCheck::Rehash
        );
        assert_eq!(
            password_check("abc", &bcrypt.replacen("$2a$", "$2y$", 1), OWASP),
            PasswordCheck::Rehash
        );
        assert_eq!(password_check("abd", bcrypt, OWASP), PasswordCheck::Wrong);
    }

    #[test]
    fn what_isnt_a_hash_is_wrong_and_takes_as_long() {
        let real = password_hash("pw", OWASP).unwrap();
        let started = Instant::now();
        assert_eq!(password_check("pw", &real, OWASP), PasswordCheck::Right);
        let checked = started.elapsed();
        password_dummy(OWASP);
        for stored in [
            "",
            "pw",
            "$argon2id$nonsense",
            "$argon2id$v=19$m=19456,t=2,p=1",
            "$2b$04$short",
            "$scrypt$ln=1$x$y",
            // Costlier than the bounds: not checked, so it can't take a core for minutes.
            "$argon2id$v=19$m=19456,t=4000,p=1$MDEyMzQ1Njc4OWFiY2RlZg$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
        ] {
            let started = Instant::now();
            assert_eq!(password_check("pw", stored, OWASP), PasswordCheck::Wrong, "{stored}");
            assert!(
                started.elapsed() * 3 > checked,
                "{stored} answered in {:?}",
                started.elapsed()
            );
        }
    }
}
