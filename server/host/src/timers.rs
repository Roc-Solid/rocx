//! Intervals and stop hooks (D-151): `Process.set_interval!(ms, tick!)` and `Process.on_stop!(last!)`,
//! set while the server starts (the app's `init!`, the plugins' starts).
//!
//! The host keeps each function Roc hands it (a box, `Host.set_interval!`'s and `Host.on_stop!`'s),
//! and runs it later in a call of its own, as it runs a background loop: an interval `ms` after its
//! last run ended (so runs never overlap and never pile up), until it is cleared or the server
//! stops; a stop hook once, as the server stops, after every interval's last run has ended. Nothing
//! polls: an interval waits on a timer, its clearing and the server's stop at once.
//!
//! Only while the server starts. A function Roc made in a call belongs to that call's list of
//! allocations until it returns (`roc`), and a call that crashes frees all of it: one a request
//! handed over and then crashed would leave the host holding freed memory. A crash while the server
//! starts stops it, before anything runs: nothing runs until the start is over (`begin`), and
//! nothing set during a start that failed is ever touched. After a start that worked, what it made
//! and still holds lives on, untracked, as the app's context does; Roc's reference counts are
//! atomic, so each run, on whichever of Roc's threads, shares what the function holds, and nothing
//! changes it (the host's reference means another always holds it).
//!
//! A run is an ordinary call (not a background loop's): its waits don't end because the server is
//! stopping, so a run under way as it stops finishes, and a stop hook writes what it writes.

use crate::{abi, coroutine, hosted, logging, roc};
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::Notify;
use tokio::task::JoinHandle;

/// A function Roc handed the host: kept, and run on any of Roc's threads (its counts are atomic).
struct Kept(abi::RocErasedCallable);

// SAFETY: the box is the host's reference (roc.rs's Roc's ABI), run or let go of by one thread at a
// time, and Roc's counts are atomic, so it may move to another thread.
unsafe impl Send for Kept {}

/// An interval: set and waiting for the start to be over, or running.
enum Interval {
    Set { ms: u64, run: Kept },
    Running { cleared: Arc<Notify>, task: JoinHandle<()> },
}

static INTERVALS: Mutex<BTreeMap<u64, Interval>> = Mutex::new(BTreeMap::new());
static STOP_HOOKS: Mutex<Vec<Kept>> = Mutex::new(Vec::new());
static NEXT: AtomicU64 = AtomicU64::new(1);
/// Whether the start is over (`begin`): then nothing more may be set.
static BEGUN: AtomicBool = AtomicBool::new(false);

const ONLY_AT_START: &str = "set only while the server starts (the app's init!, a plugin's start): anywhere else, the call that set it could crash and free it";

/// `Host.set_interval!`: interval `run`, every `ms` milliseconds once the start is over; its number.
pub fn set_interval(ms: u64, run: abi::RocErasedCallable) -> u64 {
    if BEGUN.load(Ordering::Acquire) {
        roc::release(run);
        roc::fail(format!("Process.set_interval! is {ONLY_AT_START}"));
    }
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    INTERVALS
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .insert(id, Interval::Set { ms, run: Kept(run) });
    id
}

/// `Host.clear_interval!`: interval `id` stopped, after its run under way; none such, nothing.
pub fn clear_interval(id: u64) {
    let removed = INTERVALS.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).remove(&id);
    match removed {
        // Cleared before it ran: the function goes now.
        Some(Interval::Set { run, .. }) => roc::release(run.0),
        // Its task lets go of it once its run under way has ended (`ticking`).
        Some(Interval::Running { cleared, .. }) => cleared.notify_one(),
        None => {}
    }
}

/// `Host.on_stop!`: `run`, once as the server stops.
pub fn on_stop(run: abi::RocErasedCallable) {
    if BEGUN.load(Ordering::Acquire) {
        roc::release(run);
        roc::fail(format!("Process.on_stop! is {ONLY_AT_START}"));
    }
    STOP_HOOKS.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).push(Kept(run));
}

/// The start is over, and worked: each interval set during it starts (its first run `ms` from
/// now), and nothing more may be set.
pub fn begin() {
    BEGUN.store(true, Ordering::Release);
    let mut intervals = INTERVALS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let ids: Vec<u64> = intervals.keys().copied().collect();
    for id in ids {
        if let Some(Interval::Set { ms, run }) = intervals.remove(&id) {
            let cleared = Arc::new(Notify::new());
            let task = tokio::spawn(ticking(id, ms, run, cleared.clone()));
            intervals.insert(id, Interval::Running { cleared, task });
        }
    }
}

/// Interval `id`: `run` each `ms` after its last run ended, until it is cleared or the server stops;
/// then the function goes.
async fn ticking(id: u64, ms: u64, run: Kept, cleared: Arc<Notify>) {
    let every = Duration::from_millis(ms.max(1));
    loop {
        tokio::select! {
            _ = tokio::time::sleep(every) => {}
            _ = cleared.notified() => break,
            _ = hosted::stopped() => break,
        }
        if let Err(why) = once(Kept(run.0)).await {
            logging::error(
                "rocx server: an interval's run crashed; it runs again as set",
                &[("interval", id.into()), ("error", why.into())],
            );
        }
    }
    roc::release(run.0);
}

/// Runs `callable` once (the host keeps its reference), in a call of its own on one of Roc's
/// threads: why it crashed, if it did.
async fn once(callable: Kept) -> Result<(), String> {
    let ran = coroutine::run(move || {
        let callable = callable;
        hosted::call(None, || roc::run(callable.0))
    })
    .await;
    match ran {
        Ok(Ok(_)) => Ok(()),
        Ok(Err(crash)) => Err(crash.0),
        Err(_) => Err("the run ended without an answer".into()),
    }
}

/// The server is stopping: every interval's run under way ends (none starts again), then each stop
/// hook runs, once, in the order they were set.
pub async fn finish() {
    let running: Vec<JoinHandle<()>> = {
        let mut intervals = INTERVALS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        std::mem::take(&mut *intervals)
            .into_values()
            .filter_map(|interval| match interval {
                Interval::Running { task, .. } => Some(task),
                Interval::Set { .. } => None,
            })
            .collect()
    };
    for task in running {
        let _ = task.await;
    }
    let hooks =
        std::mem::take(&mut *STOP_HOOKS.lock().unwrap_or_else(|poisoned| poisoned.into_inner()));
    for hook in hooks {
        if let Err(why) = once(Kept(hook.0)).await {
            logging::error("rocx server: a stop hook crashed", &[("error", why.into())]);
        }
        roc::release(hook.0);
    }
}

// ---- What Roc calls (`Host.roc`) ----

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_set_interval(ms: u64, run: abi::RocErasedCallable) -> u64 {
    let _host = crate::preempt::host();
    set_interval(ms, run)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_clear_interval(id: u64) {
    let _host = crate::preempt::host();
    clear_interval(id)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_on_stop(run: abi::RocErasedCallable) {
    let _host = crate::preempt::host();
    on_stop(run)
}
