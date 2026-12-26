//! Roc's side of the engine, on every target: the memory Roc allocates, what happens when it
//! crashes, and the calls into the app (`mount`, `run`).
//!
//! Every call into Roc is guarded (`guarded`): it runs with a jump target set (this crate's
//! `guard.c`; in a browser, web/host's `rocx_guarded`, a `try` in the page's JavaScript, as wasm has
//! no setjmp). A hosted function that ends the running computation (a read whose value isn't in yet,
//! a failure) notes why (`abort`) and jumps back to it, as the browser's runtime throws through the
//! wasm frames, and so does a crash (`roc_crashed`). The frames it skips are Roc's and the
//! trampoline's, which hold nothing to drop; a hosted function jumps only once it has let go of
//! what it holds, and never while it borrows the engine.
//!
//! What the skipped Roc frames held is freed as the browser's host frees it (rocx-memory, shared):
//! each call runs in a frame, and one that ends early answers its frame (`Unwound`), which its
//! caller reclaims once it has let go of what the run made.
//!
//! On the server (the `server` feature) Roc's memory, its guard and its calls are the server's own
//! (server/host's `roc.rs`: a list of allocations per call, freed whole when a call crashes, a
//! page's freed when it has been written, as before D-158: rocx-memory's frames are per thread, and
//! the server's Roc runs on many): the host hands them over once (`set_hooks`), and none of the
//! symbols Roc links against is defined here.
//!
//! On a phone (the `machine` feature, D-267) the app's Roc is a WebAssembly module in an interpreter
//! (native/core's `machine.rs`), handed over as a `Machine` (`set_machine`). Its memory is the
//! module's own: a box is an address there, which the engine keeps and never follows, and its
//! references are counted there. Nothing jumps: a hosted function that ends its call notes why
//! (`ending`), returns nothing worth reading (`Answer`), and the machine unwinds the module, as it
//! does a trap.
//!
//! # Safety
//!
//! The unsafe blocks here rest on three invariants, which their comments name:
//!
//! - **Roc's ABI.** The functions Roc calls (`roc_alloc` and its kin, `roc_dbg`,
//!   `roc_expect_failed`, `roc_crashed`, and `host()`'s callbacks, which the glue's helpers call)
//!   are called by the app's compiled Roc with what its ABI promises: `bytes` readable for `len`
//!   bytes; to free or resize, what `roc_alloc` or `roc_realloc` gave, still allocated, with the
//!   alignment it was made with. A Str or box Roc hands the host comes with a reference the host
//!   owns (the glue's ownership rules, atop `roc_platform_abi.rs`), so the host may read it, and
//!   lets go of that reference once.
//! - **The guard.** A jump out of a call into Roc (`abort` and a crash: `guard.c`'s longjmp, or
//!   the browser's throw) skips every frame between it and the guard, which Rust allows only for
//!   frames with nothing to drop. Roc's frames and the trampoline's hold nothing. A hosted function
//!   that may end the call is a body given to `hosted`, the one way for it to jump: only once the
//!   body has returned, and so let go of what it held and of any borrow of the engine. The others
//!   hold `entered()`'s guard, and always return.
//! - **The app's entries.** Linked in, `roc_mount` and `roc_run` are the app's, as the glue
//!   declares them. With `dynamic`, the two addresses `set_entries` was given are the
//!   tests' stand-in's `roc_mount` and `roc_run`, of the glue's signatures.

#[cfg(not(feature = "machine"))]
use crate::abi;
use crate::abi::{RocErasedCallable as Callable, RocHost, RocStr};
use crate::prelude::*;
#[cfg(not(feature = "server"))]
use core::cell::RefCell;
#[cfg(not(feature = "server"))]
use core::ffi::c_void;
#[cfg(not(feature = "server"))]
use core::ptr::NonNull;
use rocx_memory as memory;

// ---- Memory ----
//
// Roc's memory is rocx-memory's (web/memory, the browser's host's too): each allocation numbered by
// the call into Roc that made it, so what a call that ends early held is freed once the engine has
// let go of what it handed over (`Unwound::reclaim`).

/// How many allocations Roc holds now.
pub fn live_allocations() -> i64 {
    memory::live()
}

/// The host's notes of what runs allocate (0 between runs, unless a run that ended early waits to
/// be reclaimed), and how many allocations Roc has made: for the tests.
pub fn memory_notes() -> (u32, i64) {
    (memory::notes_kept(), memory::allocated())
}

#[cfg(not(feature = "server"))]
fn out_of_memory() -> ! {
    crate::die("rocx native: out of memory")
}

#[cfg(not(feature = "server"))]
fn allocated(ptr: *mut u8) -> NonNull<c_void> {
    NonNull::new(ptr.cast()).unwrap_or_else(|| out_of_memory())
}

#[cfg(not(feature = "server"))]
fn allocate(length: usize, alignment: usize) -> NonNull<c_void> {
    allocated(memory::alloc_for_roc(length, alignment))
}

#[cfg(not(feature = "server"))]
fn deallocate(user: *mut c_void, alignment: usize) {
    if !user.is_null() {
        // SAFETY: Roc's ABI: `user` is what `roc_alloc` or `roc_realloc` gave (rocx-memory's), still
        // allocated, with its alignment.
        unsafe { memory::dealloc_for_roc(user.cast(), alignment) };
    }
}

#[cfg(not(feature = "server"))]
fn resize(user: *mut c_void, length: usize, alignment: usize) -> NonNull<c_void> {
    if user.is_null() {
        return allocate(length, alignment);
    }
    // SAFETY: Roc's ABI: `user` (not null) is what `roc_alloc` or `roc_realloc` gave, still
    // allocated, with its alignment.
    allocated(unsafe { memory::realloc_for_roc(user.cast(), length, alignment) })
}

#[cfg(not(feature = "server"))]
#[cfg_attr(not(feature = "machine"), unsafe(no_mangle))]
pub extern "C" fn roc_alloc(length: usize, alignment: usize) -> NonNull<c_void> {
    allocate(length, alignment)
}

#[cfg(not(feature = "server"))]
#[cfg_attr(not(feature = "machine"), unsafe(no_mangle))]
pub extern "C" fn roc_dealloc(ptr: *mut c_void, alignment: usize) {
    deallocate(ptr, alignment)
}

#[cfg(not(feature = "server"))]
#[cfg_attr(not(feature = "machine"), unsafe(no_mangle))]
pub extern "C" fn roc_realloc(
    ptr: *mut c_void,
    length: usize,
    alignment: usize,
) -> NonNull<c_void> {
    resize(ptr, length, alignment)
}

#[cfg(not(feature = "server"))]
#[cfg_attr(not(feature = "machine"), unsafe(no_mangle))]
pub extern "C" fn roc_dbg(bytes: *const u8, len: usize) {
    crate::log(crate::Level::Debug, &format!("dbg: {}", text(bytes, len)));
}

#[cfg(not(feature = "server"))]
#[cfg_attr(not(feature = "machine"), unsafe(no_mangle))]
pub extern "C" fn roc_expect_failed(bytes: *const u8, len: usize) {
    crate::log(crate::Level::Error, &format!("expect failed: {}", text(bytes, len)));
}

/// A crash ends the call it happened in: it jumps back to the guard, as Roc's ABI asks (it never
/// returns).
#[cfg(not(feature = "server"))]
#[cfg_attr(not(feature = "machine"), unsafe(no_mangle))]
pub extern "C" fn roc_crashed(bytes: *const u8, len: usize) {
    let message = text(bytes, len);
    abort(Abort::Crash(message))
}

#[cfg(not(feature = "server"))]
fn text(bytes: *const u8, len: usize) -> String {
    // SAFETY: Roc's ABI: `bytes` is readable for `len` bytes for the call.
    String::from_utf8_lossy(unsafe { core::slice::from_raw_parts(bytes, len) }).into_owned()
}

#[cfg(not(feature = "server"))]
extern "C" fn host_alloc(_: *mut RocHost, length: usize, alignment: usize) -> NonNull<c_void> {
    allocate(length, alignment)
}
#[cfg(not(feature = "server"))]
extern "C" fn host_dealloc(_: *mut RocHost, ptr: *mut c_void, alignment: usize) {
    deallocate(ptr, alignment)
}
#[cfg(not(feature = "server"))]
extern "C" fn host_realloc(
    _: *mut RocHost,
    ptr: *mut c_void,
    length: usize,
    alignment: usize,
) -> NonNull<c_void> {
    resize(ptr, length, alignment)
}
#[cfg(not(feature = "server"))]
extern "C" fn host_dbg(_: *mut RocHost, bytes: *const u8, len: usize) {
    roc_dbg(bytes, len)
}
#[cfg(not(feature = "server"))]
extern "C" fn host_expect_failed(_: *mut RocHost, bytes: *const u8, len: usize) {
    roc_expect_failed(bytes, len)
}
#[cfg(not(feature = "server"))]
extern "C" fn host_crashed(_: *mut RocHost, bytes: *const u8, len: usize) {
    roc_crashed(bytes, len)
}

/// The context the glue's helpers take (`RocStr::from_str`, `decref`): the same allocator; on the
/// server, the server's (`Hooks::host`).
#[cfg(feature = "server")]
pub fn host() -> RocHost {
    (hooks().host)()
}

/// The context the glue's helpers take (`RocStr::from_str`, `decref`): the same allocator.
#[cfg(not(feature = "server"))]
pub fn host() -> RocHost {
    RocHost {
        env: core::ptr::null_mut(),
        roc_alloc: host_alloc,
        roc_dealloc: host_dealloc,
        roc_realloc: host_realloc,
        roc_dbg: host_dbg,
        roc_expect_failed: host_expect_failed,
        roc_crashed: host_crashed,
    }
}

/// A Str for Roc, its one reference Roc's.
pub fn given(text: &str) -> RocStr {
    RocStr::from_str(text, &host())
}

/// A Str Roc gave a hosted function, copied, and let go of.
pub fn taken(text: RocStr) -> String {
    let copy = text.as_str().to_owned();
    if !in_read_only_data(&text) {
        // SAFETY: Roc's ABI: the hosted function was given this Str with a reference of its own,
        // let go of here, once, after its text was copied; a literal (never counted) is left be.
        unsafe { text.decref(&host()) };
    }
    copy
}

/// A Str Roc gave a hosted function, read where it is and then let go of: for a key the engine
/// only looks up (a row's, each time its list is read again), which needs no copy. `f` must not
/// jump out of the hosted function (`fail`, `abort`), or the Str's reference is never let go of:
/// what `f` answers is acted on after.
pub fn lent<R>(text: RocStr, f: impl FnOnce(&str) -> R) -> R {
    let answer = f(text.as_str());
    if !in_read_only_data(&text) {
        // SAFETY: as `taken`'s: the hosted function's own reference, let go of once, after its
        // last use (`f` has returned, and what it answered borrows nothing of the Str).
        unsafe { text.decref(&host()) };
    }
    answer
}

/// Whether a Str is a literal in the app's read-only data (its refcount 0: never let go of) that
/// sits at an address no allocation would: what Roc allocates is word-aligned, a literal (the
/// route table `Router.app!` is given, say) needn't be, and the glue's `decref` reads the refcount
/// as an aligned word, which a debug build checks.
fn in_read_only_data(text: &RocStr) -> bool {
    let small = (text.length as isize) < 0;
    let slice = !small && text.capacity_or_alloc_ptr & 1 != 0;
    let allocation = if slice { text.capacity_or_alloc_ptr & !1 } else { text.bytes as usize };
    !small && allocation != 0 && !allocation.is_multiple_of(core::mem::align_of::<usize>())
}

/// Lets go of a reference to a box Roc gave the host.
#[allow(
    clippy::not_unsafe_ptr_arg_deref,
    reason = "a box from Roc, as every caller's is: an unsafe fn would only move the unsafe to each call"
)]
pub fn release(callable: Callable) {
    if !callable.is_null() {
        #[cfg(feature = "machine")]
        with_machine((), |machine| machine.release(callable));
        // SAFETY: Roc's ABI: each caller holds a reference to this box (one Roc gave it, or one it
        // took with `retain`), let go of here.
        #[cfg(not(feature = "machine"))]
        unsafe {
            abi::decref_erased_callable(callable, &host())
        }
    }
}

/// Another reference to a box the host holds, for Roc to take.
#[allow(
    clippy::not_unsafe_ptr_arg_deref,
    reason = "a box from Roc, as every caller's is: an unsafe fn would only move the unsafe to each call"
)]
pub fn retain(callable: Callable) -> Callable {
    #[cfg(feature = "machine")]
    with_machine((), |machine| machine.retain(callable));
    // SAFETY: Roc's ABI: each caller holds a reference to this box, so it is live to count again.
    #[cfg(not(feature = "machine"))]
    unsafe {
        abi::incref_erased_callable(callable, 1)
    };
    callable
}

// ---- Calls ----

/// What a read waits for: a request's answer, or a memo's first value.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum Wait {
    Request(u64),
    Memo(u64),
}

/// Why a call into Roc ended without an answer: it waits (the browser's `NotReady`), it failed
/// (`Failed`: the nearest <Errored> shows why; a memo's failure names the memo), or Roc crashed.
#[derive(Debug)]
pub enum Abort {
    Wait(Wait),
    Failed(String, Option<u64>),
    Crash(String),
}

#[cfg(not(any(feature = "server", feature = "machine")))]
unsafe extern "C" {
    fn rocx_guarded(call: extern "C" fn(*mut c_void), data: *mut c_void) -> i32;
    fn rocx_guard_active() -> i32;
    fn rocx_guard_escape() -> !;
}

#[cfg(not(feature = "server"))]
local! {
    /// Why the call running on this thread is ending, for its guard.
    static ABORT: RefCell<Option<Abort>> = RefCell::new(None);
}

/// Ends the running call into Roc, with why: jumps back to its guard, the server's (`Hooks::fail`,
/// `Hooks::crash`), whose caller tells a failure from a crash. On the server nothing waits: a read
/// is answered as it is made, so a wait is a failure there.
#[cfg(feature = "server")]
fn abort(why: Abort) -> ! {
    match why {
        Abort::Failed(why, _) => (hooks().fail)(why),
        Abort::Crash(why) => (hooks().crash)(why),
        Abort::Wait(Wait::Memo(_)) => {
            (hooks().fail)("rocx: a memo was read before its value was in".into())
        }
        Abort::Wait(Wait::Request(_)) => {
            (hooks().fail)("rocx: a read waited on the server, where nothing waits".into())
        }
    }
}

/// Ends the running call into Roc, with why: jumps back to its guard. `hosted` calls it, and
/// `roc_crashed`: each holds nothing to drop, and no borrow of the engine.
#[cfg(not(any(feature = "server", feature = "machine")))]
fn abort(why: Abort) -> ! {
    // SAFETY: asks the guard (guard.c, or web/host's) only whether a call is guarded.
    if unsafe { rocx_guard_active() } == 0 {
        // Said by hand: `{why:?}` was a browser's only use of Debug's formatting, 8 KB of every wasm.
        let (kind, why) = match &why {
            Abort::Wait(Wait::Request(_)) => ("waiting on", "a request's answer"),
            Abort::Wait(Wait::Memo(_)) => ("waiting on", "a memo's first value"),
            Abort::Failed(why, _) => ("failed:", why.as_str()),
            Abort::Crash(why) => ("crashed:", why.as_str()),
        };
        crate::die(&format!("rocx native: Roc ended outside a call the host guards, {kind} {why}"));
    }
    ABORT.with(|slot| *slot.borrow_mut() = Some(why));
    // SAFETY: The guard: a call is guarded (just asked), `why` is moved out, so this frame holds
    // nothing to drop, and the caller holds nothing either (this function's contract).
    unsafe { rocx_guard_escape() }
}

/// Outside a hosted function there is no call to end (a glue helper out of memory).
#[cfg(feature = "machine")]
fn abort(why: Abort) -> ! {
    crate::die(&format!("rocx native: {why:?}, outside a call into Roc"))
}

/// A call into Roc that ended early: its frame, whose allocations wait until the engine has let go
/// of everything the run handed it (its computations, signals, boxes), then are freed (`reclaim`).
/// One never reclaimed (a crash) is a leak, never a use after free.
#[must_use]
#[derive(Debug)]
pub struct Unwound(#[cfg_attr(feature = "server", allow(dead_code))] u32);

impl Unwound {
    pub fn reclaim(self) {
        // On the server what a failed run made is the page's, freed with it (`Hooks::run`).
        #[cfg(feature = "machine")]
        with_machine((), |machine| machine.reclaim(self.0));
        #[cfg(not(any(feature = "server", feature = "machine")))]
        memory::reclaim(self.0)
    }

    /// A call the machine unwound: its frame there.
    #[cfg(feature = "machine")]
    pub fn new(frame: u32) -> Self {
        Unwound(frame)
    }
}

/// Runs `call`, which calls into Roc, guarded and in a frame of its own: its result, or why it
/// ended and its frame.
#[cfg(not(any(feature = "server", feature = "machine")))]
fn guarded<F: FnOnce() -> R, R>(call: F) -> Result<R, (Abort, Unwound)> {
    struct Slot<F, R> {
        call: Option<F>,
        out: Option<R>,
    }
    extern "C" fn trampoline<F: FnOnce() -> R, R>(data: *mut c_void) {
        // SAFETY: `data` is the `Slot` `guarded` passed `rocx_guarded` below, alive on its stack
        // for this call, and nothing else uses it until `rocx_guarded` returns.
        let slot = unsafe { &mut *(data as *mut Slot<F, R>) };
        if let Some(call) = slot.call.take() {
            slot.out = Some(call());
        }
    }
    let mut slot = Slot { call: Some(call), out: None };
    let frame = memory::frame_begin();
    // SAFETY: The guard: `rocx_guarded` calls the trampoline with `slot` once, with a jump target
    // set; a jump out skips only the trampoline's and Roc's frames (and `call`'s, which holds
    // nothing to drop: `mount`'s and `run`'s closures hold a box's address alone).
    let ended =
        unsafe { rocx_guarded(trampoline::<F, R>, &mut slot as *mut Slot<F, R> as *mut c_void) }
            != 0;
    if ended {
        memory::frame_unwound(frame);
        let why = ABORT
            .with(|slot| slot.borrow_mut().take())
            .unwrap_or_else(|| Abort::Crash("crashed".into()));
        return Err((why, Unwound(frame)));
    }
    memory::frame_end(frame);
    Ok(slot.out.take().expect("a call that returned has its result"))
}

// The app's two entry points: linked in (a browser's), or, with the `dynamic` feature, the engine's
// tests' stand-in's (`set_entries`).
#[cfg(feature = "dynamic")]
static ENTRIES: std::sync::Mutex<Option<(usize, usize)>> = std::sync::Mutex::new(None);

/// The stand-in's `roc_mount` and `roc_run`.
#[cfg(feature = "dynamic")]
pub fn set_entries(mount: usize, run: usize) {
    *ENTRIES.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some((mount, run));
}

#[cfg(feature = "dynamic")]
fn entries() -> (usize, usize) {
    match *ENTRIES.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) {
        Some(entries) => entries,
        None => abort(Abort::Crash("rocx native: no app is loaded".into())),
    }
}

#[cfg(not(any(feature = "server", feature = "machine")))]
fn call_mount() -> RocStr {
    #[cfg(feature = "dynamic")]
    {
        // SAFETY: The app's entries: the address is the stand-in's `roc_mount`, of this type.
        let mount: extern "C" fn() -> RocStr = unsafe { core::mem::transmute(entries().0) };
        mount()
    }
    // SAFETY: The app's entries: the linked app's `roc_mount`; called inside `guarded` (`mount`).
    #[cfg(not(feature = "dynamic"))]
    unsafe {
        abi::roc_mount()
    }
}

#[cfg(not(any(feature = "server", feature = "machine")))]
fn call_run(callable: Callable) -> RocStr {
    #[cfg(feature = "dynamic")]
    {
        // SAFETY: The app's entries: the address is the stand-in's `roc_run`, of this type.
        let run: extern "C" fn(Callable) -> RocStr = unsafe { core::mem::transmute(entries().1) };
        run(callable)
    }
    // SAFETY: The app's entries: the linked app's `roc_run`, given a box with a reference for it
    // (`run` retains one); called inside `guarded`.
    #[cfg(not(feature = "dynamic"))]
    unsafe {
        abi::roc_run(callable)
    }
}

/// The app's markup (`main!`'s), as JSON, its holes kept by the host.
#[cfg(not(any(feature = "server", feature = "machine")))]
pub fn mount() -> Result<String, (Abort, Unwound)> {
    let json = guarded(call_mount)?;
    Ok(taken(json))
}

/// Runs a box the host keeps (a computation, a handler, a fallback): its answer, as JSON.
#[cfg(not(any(feature = "server", feature = "machine")))]
pub fn run(callable: Callable) -> Result<String, (Abort, Unwound)> {
    // `run_for_host!` takes a reference: the host keeps its own.
    retain(callable);
    let json = guarded(|| call_run(callable))?;
    Ok(taken(json))
}

// ---- The app's Roc in a machine (the `machine` feature, D-267) ----

/// The app's Roc as a module in a WebAssembly machine: calls into it, and its boxes' references,
/// which are counted in its memory.
#[cfg(feature = "machine")]
pub trait Machine {
    /// The app's markup, as JSON; or why the call ended (`ended`, or the machine's own trap, a
    /// `Crash`) and its frame.
    fn mount(&self) -> Result<String, (Abort, Unwound)>;
    /// Runs a box, which has a reference for the run.
    fn run(&self, callable: Callable) -> Result<String, (Abort, Unwound)>;
    fn retain(&self, callable: Callable);
    fn release(&self, callable: Callable);
    /// Frees what a call that ended early held (`Unwound::reclaim`).
    fn reclaim(&self, frame: u32);
}

#[cfg(feature = "machine")]
local! {
    static MACHINE: RefCell<Option<Rc<dyn Machine>>> = RefCell::new(None);
}

/// The app's Roc from now on, on this thread. One in place of another: only once the engine has let
/// go of all of the last one's (`engine::reset`), whose addresses mean nothing in this one.
#[cfg(feature = "machine")]
pub fn set_machine(machine: Rc<dyn Machine>) {
    MACHINE.with(|slot| *slot.borrow_mut() = Some(machine));
}

/// `f` with the machine; `none` when no app is loaded.
#[cfg(feature = "machine")]
fn with_machine<R>(none: R, f: impl FnOnce(&dyn Machine) -> R) -> R {
    let machine = MACHINE.with(|slot| slot.borrow().clone());
    machine.map_or(none, |machine| f(&*machine))
}

/// Notes why the running call into Roc ends, for the machine to unwind the module and `ended` to
/// answer: a hosted function's failure or wait, or Roc's crash.
#[cfg(feature = "machine")]
pub fn end(why: Abort) {
    ABORT.with(|slot| *slot.borrow_mut() = Some(why));
}

/// Whether the hosted function that just returned ended its call.
#[cfg(feature = "machine")]
pub fn ending() -> bool {
    ABORT.with(|slot| slot.borrow().is_some())
}

/// Why the call that ended did, once.
#[cfg(feature = "machine")]
pub fn ended() -> Option<Abort> {
    ABORT.with(|slot| slot.borrow_mut().take())
}

#[cfg(feature = "machine")]
fn no_app<T>() -> Result<T, (Abort, Unwound)> {
    Err((Abort::Crash("rocx native: no app is loaded".into()), Unwound(0)))
}

/// The app's markup (`main!`'s), as JSON, its holes kept by the host.
#[cfg(feature = "machine")]
pub fn mount() -> Result<String, (Abort, Unwound)> {
    with_machine(no_app(), |machine| machine.mount())
}

/// Runs a box the host keeps (a computation, a handler, a fallback): its answer, as JSON.
#[cfg(feature = "machine")]
pub fn run(callable: Callable) -> Result<String, (Abort, Unwound)> {
    // `run_for_host!` takes a reference: the host keeps its own.
    retain(callable);
    with_machine(no_app(), |machine| machine.run(callable))
}

// ---- The server's Roc (the `server` feature) ----

/// What the server hands the engine of its own Roc, once, before any call (`set_hooks`): its
/// allocator (the glue's helpers' context), its guarded call (what the run allocated joins the
/// page's list, a failed run's too, so nothing the engine was handed is freed before the page is),
/// its two ways to end a call (a failure, a crash: back to the call's guard, as `fail` and
/// `crash_outward` do there), and the flag each function Roc calls sets while the host's code runs
/// (`preempt::host`, D-057: an interrupt for a call past its deadline lands only in Roc's code).
#[cfg(feature = "server")]
pub struct Hooks {
    pub host: fn() -> RocHost,
    pub run: fn(Callable) -> Result<String, Abort>,
    pub fail: fn(String) -> !,
    pub crash: fn(String) -> !,
    pub enter: fn() -> bool,
    pub leave: fn(bool),
}

#[cfg(feature = "server")]
static HOOKS: core::sync::atomic::AtomicPtr<Hooks> =
    core::sync::atomic::AtomicPtr::new(core::ptr::null_mut());

/// The server's Roc, for every engine on every thread after it.
#[cfg(feature = "server")]
pub fn set_hooks(hooks: &'static Hooks) {
    HOOKS.store(hooks as *const Hooks as *mut Hooks, core::sync::atomic::Ordering::Release);
}

#[cfg(feature = "server")]
fn hooks() -> &'static Hooks {
    let hooks = HOOKS.load(core::sync::atomic::Ordering::Acquire);
    if hooks.is_null() {
        crate::die("rocx engine: the server's Roc wasn't handed over (roc::set_hooks)");
    }
    // SAFETY: `set_hooks` stores only a `&'static Hooks` (Release, read here with Acquire), so a
    // non-null pointer is one, alive for the rest of the program.
    unsafe { &*hooks }
}

/// Runs a box the host keeps (a computation, a page's mount, a fallback), in the server's guarded
/// call: its answer, as JSON, or why it ended (its frame is nothing: the server frees what it made
/// with the page).
#[cfg(feature = "server")]
pub fn run(callable: Callable) -> Result<String, (Abort, Unwound)> {
    (hooks().run)(callable).map_err(|why| (why, Unwound(0)))
}

/// The app's markup: on the server a page's mount is a box the engine runs (`run`).
#[cfg(feature = "server")]
pub fn mount() -> Result<String, (Abort, Unwound)> {
    Err((
        Abort::Crash(
            "rocx engine: a server's render mounts its page's box (server::render)".into(),
        ),
        Unwound(0),
    ))
}

/// A hosted function that may end the call into Roc it was made in (a read that waits, a failure):
/// `body`'s answer, or, once `body` has returned and so let go of all it held (and of any borrow of
/// the engine), the jump to the call's guard with why. The only way to `abort` from the engine's
/// hosted functions, so a frame a jump skips never holds a thing to drop: `body`'s is gone, and this
/// one holds the flag as it was (a bool), which the guard puts back after a jump. The host's code
/// runs from here until it answers, as with `entered`.
#[inline(always)]
pub fn hosted<T: Answer>(body: impl FnOnce() -> Result<T, Abort>) -> T {
    #[cfg(feature = "server")]
    let was = (hooks().enter)();
    match body() {
        Ok(answer) => {
            #[cfg(feature = "server")]
            (hooks().leave)(was);
            answer
        }
        #[cfg(not(feature = "machine"))]
        Err(why) => abort(why),
        // Returned to the machine, which reads `ending` before the answer, and unwinds the module.
        #[cfg(feature = "machine")]
        Err(why) => {
            end(why);
            T::none()
        }
    }
}

/// What a hosted function answers Roc: with a machine, one that ended its call returns `none`, which
/// nobody reads.
pub trait Answer {
    fn none() -> Self;
}

impl Answer for () {
    fn none() {}
}
impl Answer for bool {
    fn none() -> Self {
        false
    }
}
impl Answer for u64 {
    fn none() -> Self {
        0
    }
}
impl Answer for Callable {
    fn none() -> Self {
        core::ptr::null_mut()
    }
}
impl Answer for RocStr {
    fn none() -> Self {
        given("")
    }
}

/// The host's code runs from here until this is dropped: the first line of every function Roc
/// calls in the engine that always answers (`let _host = roc::entered();`; one that may end the
/// call is `hosted`'s). On the server, its preemption flag
/// (`Hooks::enter`); elsewhere, nothing.
pub struct Entered(#[allow(dead_code)] bool);

#[inline(always)]
pub fn entered() -> Entered {
    #[cfg(feature = "server")]
    return Entered((hooks().enter)());
    #[cfg(not(feature = "server"))]
    Entered(false)
}

#[cfg(feature = "server")]
impl Drop for Entered {
    fn drop(&mut self) {
        (hooks().leave)(self.0)
    }
}
