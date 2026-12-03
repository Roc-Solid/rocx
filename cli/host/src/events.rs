//! One queue of what happened while Roc waits: files changed (`watch`), a child ended (lib.rs), a
//! signal came, a message came or a stream of them ended (`messages`). `next` waits on it; files changed back to back are given as one event.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::{Condvar, Mutex};
use std::time::{Duration, Instant};

pub enum Event {
    Changed(Vec<String>),
    Exited { child: u64, code: i32 },
    Signal(i32),
    Message { from: u64, text: String },
    Ended { from: u64 },
}

static QUEUE: Mutex<VecDeque<Event>> = Mutex::new(VecDeque::new());
static READY: Condvar = Condvar::new();

pub fn push(event: Event) {
    QUEUE.lock().unwrap().push_back(event);
    READY.notify_all();
}

/// The next event, or None after `timeout_ms` (0: no limit). The paths of changes queued one after
/// another are given together, each once.
pub fn next(timeout_ms: u64) -> Option<Event> {
    let deadline = (timeout_ms > 0).then(|| Instant::now() + Duration::from_millis(timeout_ms));
    let mut queue = QUEUE.lock().unwrap();
    loop {
        if let Some(event) = queue.pop_front() {
            if let Event::Changed(mut paths) = event {
                while let Some(Event::Changed(more)) = queue.front() {
                    paths.extend(more.iter().cloned());
                    queue.pop_front();
                }
                let mut seen = std::collections::HashSet::new();
                paths.retain(|path| seen.insert(path.clone()));
                return Some(Event::Changed(paths));
            }
            return Some(event);
        }
        match deadline {
            None => queue = READY.wait(queue).unwrap(),
            Some(deadline) => {
                let now = Instant::now();
                if now >= deadline {
                    return None;
                }
                queue = READY.wait_timeout(queue, deadline - now).unwrap().0;
            }
        }
    }
}

// ---- Signals ----

/// The pipe's end the handler writes to: -1 until `catch_signals` has made it. An atomic, which a
/// signal handler may read (a lock-free load), set before any handler is installed.
static PIPE_WRITE: AtomicI32 = AtomicI32::new(-1);

extern "C" fn on_signal(signal: i32) {
    // Only what a signal handler may do: one write to a pipe, read by the thread below.
    let byte = signal as u8;
    // SAFETY: C: `write` is async-signal-safe, given one byte of this frame's; the descriptor is
    // the pipe's, set before any handler was installed (an atomic, read lock-free).
    unsafe {
        libc::write(
            PIPE_WRITE.load(Ordering::Relaxed),
            &byte as *const u8 as *const libc::c_void,
            1,
        )
    };
}

/// SIGINT, SIGTERM and SIGHUP become events: the app decides what to do (stop its children, exit).
pub fn catch_signals() {
    // Rust's own `main` would do this, and the server's host does: a write to a pipe whose reader
    // has gone (a command's input, `git check-ignore --stdin` outside a repository, which ends at
    // once) must be an error the writer sees, not a signal that ends rocx. rocx's own output to a
    // reader that has gone ends it quietly instead (`roc_host_write`).
    // SAFETY: C: SIGPIPE set to be ignored, on the main thread before any other starts.
    unsafe {
        libc::signal(libc::SIGPIPE, libc::SIG_IGN);
    }
    let mut fds = [0i32; 2];
    // SAFETY: C: `pipe` writes two descriptors into `fds`, an array of two.
    if unsafe { libc::pipe(fds.as_mut_ptr()) } != 0 {
        return;
    }
    PIPE_WRITE.store(fds[1], Ordering::Relaxed);
    for signal in [libc::SIGINT, libc::SIGTERM, libc::SIGHUP] {
        // SAFETY: C: a zeroed `sigaction` is a valid one (no flags, an empty mask once
        // `sigemptyset` has made it so), given `on_signal`, which does only what a handler may.
        unsafe {
            let mut action: libc::sigaction = std::mem::zeroed();
            action.sa_sigaction = on_signal as extern "C" fn(i32) as usize;
            action.sa_flags = libc::SA_RESTART;
            libc::sigemptyset(&mut action.sa_mask);
            libc::sigaction(signal, &action, std::ptr::null_mut());
        }
    }
    let read = fds[0];
    std::thread::spawn(move || {
        let mut byte = 0u8;
        // SAFETY: C: `read` writes at most one byte, into `byte`.
        while unsafe { libc::read(read, &mut byte as *mut u8 as *mut libc::c_void, 1) } == 1 {
            push(Event::Signal(byte as i32));
        }
    });
}
