//! Roc's side of the host: the memory Roc allocates, what happens when it crashes, and the calls
//! into the app (`respond`, `stream`, `drop_feed`, a page's `mount`; `init`, `background`,
//! `isolated`, `actor`; `run`).
//!
//! Every call into Roc is guarded (`guarded`): it runs with a jump target set (`guard.c`), and
//! what it allocates is linked into a list (`Ring`). If the call returns, what it still holds lives
//! on: an answer's strings are copied out and freed, and a stream or a page keeps its list, until
//! the call that sends or renders it. If a call crashes, `roc_crashed` jumps back to the guard, and
//! everything in the list is freed: the request's arguments, whatever Roc had built, a stream's
//! state, a page and what its components made.
//!
//! A page's render is the engine's (`render.rs`): its computations run through `run_kept`, whose
//! lists, a failed run's too, join the page's, freed when the page is let go of.
//!
//! A value Roc makes in a call belongs to that call until the call returns (a call runs on one
//! thread from its start to its end, pausing there while it waits: `coroutine`); after that the host
//! owns it and moves it (a stream to the call that sends it), but never shares it, so no two calls
//! touch one value's counts at once.
//!
//! # Safety
//!
//! The unsafe blocks here, and those elsewhere in the host that name them, rest on these:
//!
//! - **Roc's ABI.** The functions Roc calls (`roc_alloc` and its kin, `roc_dbg`,
//!   `roc_expect_failed`, `roc_crashed`, `host()`'s callbacks, which the glue's helpers call, and
//!   every hosted function) are called by the app's compiled Roc with what its ABI promises:
//!   `bytes` readable for `len` bytes; to free or resize, what `roc_alloc` or `roc_realloc` gave,
//!   still allocated. A Str, list or box a hosted function or the host is given comes with a
//!   reference it owns, let go of once (the glue's ownership rules, atop `roc_platform_abi.rs`);
//!   one the host makes for Roc (`RocStr::from_str`, `from_slice` of plain values, or of Strs just
//!   made) is handed over with its one reference. The app's entry points (`roc_respond` and the
//!   rest) are the glue's, given arguments of its types, each with a reference for the call.
//! - **Blocks.** What Roc gets from `allocate` is `offset_for(align)` bytes into a block of the
//!   global allocator's, of `size` bytes aligned to `align` (at least 16), with its `Header` (its
//!   links, `size` and `align`) the `HEADER` bytes just before it, aligned.
//! - **Rings.** A `Ring` is a circular list of blocks through their headers, around a sentinel that
//!   never moves (boxed); a block is in one ring at most (its links null when in none). The ring a
//!   call adds to is its thread's (`TRACKING`) while it runs, and a call runs on one thread at a
//!   time (a paused one takes its state out: `stash`), so no two threads touch a ring at once; a
//!   ring that outlives its call moves with what owns it (`Feed`, `Page`).
//! - **The guard.** `guard.c`'s `rocx_guarded` sets a jump target and calls its trampoline;
//!   `rocx_guard_escape` jumps back to the innermost, which `rocx_guard_swap` moves out and back
//!   with a paused call's state. A jump skips every frame between, which Rust allows only for
//!   frames with nothing to drop. Roc's frames and the trampoline's hold nothing, nor do `guarded`'s
//!   closures (references and the glue's plain values), and a hosted function lets go of what it
//!   holds before it ends its call (`fail`, `crash_outward`, `hosted::preempted`), which nothing
//!   checks. One thing every one of them holds is skipped: `preempt::host()`'s guard, whose drop
//!   puts the preemption flag back, which the call's guard does instead (`preempt::restore`).
//!   Rust's rules don't allow skipping it; it works because that drop does nothing the guard
//!   doesn't redo (TODO.md).

use crate::abi::{self, RocHost, RocStr};
use crate::{hosted, preempt};
use std::alloc::{Layout, alloc, dealloc};
use std::cell::{Cell, RefCell, UnsafeCell};
use std::ffi::c_void;
use std::ptr::{self, NonNull};
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicPtr, Ordering};

// ---- Memory ----

/// What precedes each allocation Roc makes: its links into the list of the call that made it
/// (null once that call has returned), and what `dealloc` needs to free it.
#[repr(C)]
struct Header {
    prev: *mut Header,
    next: *mut Header,
    size: usize,
    align: usize,
}

const HEADER: usize = std::mem::size_of::<Header>();

/// Allocations Roc holds now, across all threads.
static LIVE: AtomicI64 = AtomicI64::new(0);

/// How many allocations Roc holds now. The tests check that a crash, or a client that goes in the
/// middle of a stream, leaves none behind.
pub fn live_allocations() -> i64 {
    LIVE.load(Ordering::Relaxed)
}

// The running call's, in its thread's thread-locals: a call that pauses takes them out (`stash`),
// and puts them back when it resumes.
thread_local! {
    /// The list the call running on this thread adds to (a `Ring`'s sentinel), or null between
    /// calls.
    static TRACKING: Cell<*mut Header> = const { Cell::new(ptr::null_mut()) };
    /// Why the last call on this thread crashed.
    static CRASH: RefCell<Option<String>> = const { RefCell::new(None) };
    /// Why the last call on this thread failed, when a host effect failed it (`fail`) rather than
    /// Roc crashing: a signals computation whose nearest <Errored> shows it.
    static FAILURE: RefCell<Option<String>> = const { RefCell::new(None) };
    /// The list of the page being rendered on this thread (`Page::rendering`), which what its
    /// computations made and still hold joins when they return (`run`); or null.
    static KEEPING: Cell<*mut Header> = const { Cell::new(ptr::null_mut()) };
}

/// What the running call keeps in this thread's thread-locals (its list, the page it renders, why
/// it crashed or failed, its guard's jump target), taken out while it is paused: other calls run on
/// the thread meanwhile (`coroutine`). `unstash` puts it back when it resumes.
pub struct Stash {
    tracking: *mut Header,
    keeping: *mut Header,
    crash: Option<String>,
    failure: Option<String>,
    guard: *mut c_void,
}

/// Takes the running call's state out of the thread, leaving the thread as it is between calls.
pub fn stash() -> Stash {
    Stash {
        tracking: TRACKING.with(|tracking| tracking.replace(ptr::null_mut())),
        keeping: KEEPING.with(|keeping| keeping.replace(ptr::null_mut())),
        crash: CRASH.with(|slot| slot.borrow_mut().take()),
        failure: FAILURE.with(|slot| slot.borrow_mut().take()),
        // SAFETY: The guard: takes the thread's jump target out (null left), to put back with
        // `unstash` before the call resumes.
        guard: unsafe { rocx_guard_swap(ptr::null_mut()) },
    }
}

/// Puts a resumed call's state back (`stash`).
pub fn unstash(stash: Stash) {
    TRACKING.with(|tracking| tracking.set(stash.tracking));
    KEEPING.with(|keeping| keeping.set(stash.keeping));
    CRASH.with(|slot| *slot.borrow_mut() = stash.crash);
    FAILURE.with(|slot| *slot.borrow_mut() = stash.failure);
    // SAFETY: The guard: the jump target `stash` took out for this call, put back on the thread it
    // resumes on, before Roc runs again.
    unsafe { rocx_guard_swap(stash.guard) };
}

/// Ends the running call with a failure (not a crash): a host effect that can't answer, as the JS
/// runtime throws `Failed`. Jumps back to the call's guard, as a crash does; the caller of the
/// guarded call tells the two apart (`take_failure`). The calling frame must hold nothing to drop.
pub fn fail(message: String) -> ! {
    // SAFETY: asks the guard only whether a call is guarded on this thread.
    if unsafe { rocx_guard_active() } == 0 {
        crate::logging::error(
            "rocx server: a failure outside a call the host guards",
            &[("error", message.into())],
        );
        crate::logging::flush();
        std::process::abort();
    }
    FAILURE.with(|slot| *slot.borrow_mut() = Some(message.clone()));
    CRASH.with(|slot| *slot.borrow_mut() = Some(message));
    // SAFETY: The guard: a call is guarded (above), `message` has moved out, so this frame holds
    // nothing; its callers hold nothing but `preempt::host()`'s guard (this function's contract).
    unsafe { rocx_guard_escape() }
}

/// Ends the running call with a crash: one a host effect saw in a call it made, passed on.
pub fn crash_outward(message: String) -> ! {
    // SAFETY: asks the guard only whether a call is guarded on this thread.
    if unsafe { rocx_guard_active() } == 0 {
        crate::logging::error(
            "rocx server: Roc crashed outside a call the host guards",
            &[("error", message.into())],
        );
        crate::logging::flush();
        std::process::abort();
    }
    CRASH.with(|slot| *slot.borrow_mut() = Some(message));
    // SAFETY: The guard: as `fail`'s.
    unsafe { rocx_guard_escape() }
}

/// Whether the call that just ended was failed (`fail`), and why.
pub fn take_failure() -> Option<String> {
    FAILURE.with(|slot| slot.borrow_mut().take())
}

/// A list of allocations: what a call made and still holds. A request's is let go of when the
/// answer is out (what's left lives on untracked); a stream's goes with it, from the call that made
/// it to the call that sends it, so a crash there frees all of it.
struct Ring(Box<UnsafeCell<Header>>);

impl Ring {
    fn new() -> Ring {
        let ring = Ring(Box::new(UnsafeCell::new(Header {
            prev: ptr::null_mut(),
            next: ptr::null_mut(),
            size: 0,
            align: 0,
        })));
        let sentinel = ring.sentinel();
        // SAFETY: Rings: the sentinel is the new box's, ours alone; it starts as an empty ring.
        unsafe {
            (*sentinel).prev = sentinel;
            (*sentinel).next = sentinel;
        }
        ring
    }

    fn sentinel(&self) -> *mut Header {
        self.0.get()
    }

    /// Moves every allocation in it to the list whose sentinel is `into`.
    fn move_into(&self, into: *mut Header) {
        let sentinel = self.sentinel();
        // SAFETY: Rings: both rings are this thread's (this call's, and the page's it renders), so
        // every header on them is a live block's; their links are spliced, no block left in two.
        unsafe {
            let (first, last) = ((*sentinel).next, (*sentinel).prev);
            if first == sentinel {
                return;
            }
            (*last).next = (*into).next;
            (*(*into).next).prev = last;
            (*into).next = first;
            (*first).prev = into;
            (*sentinel).prev = sentinel;
            (*sentinel).next = sentinel;
        }
    }

    /// Unlinks every allocation in it, freeing each if `free`.
    fn empty(&self, free: bool) {
        let sentinel = self.sentinel();
        // SAFETY: Rings: each header on the ring is a live block's, read for its next before it is
        // unlinked (and freed, if `free`: nothing holds a block of a call that crashed, or of a
        // request that is over).
        unsafe {
            let mut each = (*sentinel).next;
            while each != sentinel {
                let next = (*each).next;
                (*each).prev = ptr::null_mut();
                (*each).next = ptr::null_mut();
                if free {
                    free_block(each);
                }
                each = next;
            }
            (*sentinel).prev = sentinel;
            (*sentinel).next = sentinel;
        }
    }
}

impl Drop for Ring {
    /// What is left lives on, untracked: nothing may point at a sentinel that's gone.
    fn drop(&mut self) {
        self.empty(false);
    }
}

/// Where the user's bytes begin in a block aligned to `align`: after the header, aligned.
fn offset_for(align: usize) -> usize {
    let align = align.max(16);
    (HEADER + align - 1) & !(align - 1)
}

fn out_of_memory() -> ! {
    crate::logging::error("rocx server: out of memory", &[]);
    crate::logging::flush();
    std::process::abort()
}

fn allocate(length: usize, alignment: usize) -> NonNull<c_void> {
    let align = alignment.max(16);
    let offset = offset_for(align);
    let Some(size) = offset.checked_add(length) else { out_of_memory() };
    let Ok(layout) = Layout::from_size_align(size, align) else { out_of_memory() };
    // SAFETY: Blocks: `layout` is nonzero (at least the header), and the header is written at
    // `user - HEADER`, inside the new block; Rings: the ring is this thread's call's, its sentinel
    // and blocks live, so linking the new block in after the sentinel keeps it whole.
    unsafe {
        let base = alloc(layout);
        if base.is_null() {
            out_of_memory()
        }
        let user = base.add(offset);
        let header = user.sub(HEADER) as *mut Header;
        header.write(Header { prev: ptr::null_mut(), next: ptr::null_mut(), size, align });
        let ring = TRACKING.with(Cell::get);
        if !ring.is_null() {
            (*header).next = (*ring).next;
            (*header).prev = ring;
            (*(*ring).next).prev = header;
            (*ring).next = header;
        }
        LIVE.fetch_add(1, Ordering::Relaxed);
        NonNull::new_unchecked(user as *mut c_void)
    }
}

/// # Safety
///
/// `user` is what `allocate` gave, still allocated.
unsafe fn header_of(user: *mut c_void) -> *mut Header {
    // SAFETY: Blocks: the header is the `HEADER` bytes before `user`, inside its block.
    unsafe { (user as *mut u8).sub(HEADER) as *mut Header }
}

/// Frees a block, unlinking it first if a call is still tracking it.
///
/// # Safety
///
/// `header` is a live block's, and nothing uses the block after.
unsafe fn free_block(header: *mut Header) {
    // SAFETY: Blocks and Rings: the caller's block is live, its neighbours on its ring (if it is
    // on one) are too, and its base and layout are what its header says it was allocated with.
    unsafe {
        if !(*header).prev.is_null() {
            (*(*header).prev).next = (*header).next;
            (*(*header).next).prev = (*header).prev;
        }
        let Header { size, align, .. } = header.read();
        let base = (header as *mut u8).add(HEADER).sub(offset_for(align));
        dealloc(base, Layout::from_size_align_unchecked(size, align));
    }
    LIVE.fetch_sub(1, Ordering::Relaxed);
}

fn reallocate(user: *mut c_void, length: usize, alignment: usize) -> NonNull<c_void> {
    // SAFETY: Roc's ABI: `user` is a live block of `allocate`'s (Blocks), holding `old_length`
    // bytes; the new block is another, so the two don't overlap, and the old one is Roc's no more.
    unsafe {
        let header = header_of(user);
        let old_length = (*header).size - offset_for((*header).align);
        let moved = allocate(length, alignment);
        ptr::copy_nonoverlapping(
            user as *const u8,
            moved.as_ptr() as *mut u8,
            old_length.min(length),
        );
        free_block(header);
        moved
    }
}

// Roc's code alone calls these three (the host's own helpers go to `allocate`, `deallocate` and
// `resize`), so each is a place a call past its deadline can end, holding nothing (`preempt`): the
// block it would have freed or moved is in the call's list, and freed with the rest. Like every
// function Roc calls, each says first that the host's code runs (`preempt::host`).

#[unsafe(no_mangle)]
pub extern "C" fn roc_alloc(length: usize, alignment: usize) -> NonNull<c_void> {
    let _host = preempt::host();
    if crate::preempt::pending() {
        hosted::preempted()
    }
    allocate(length, alignment)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dealloc(ptr: *mut c_void, alignment: usize) {
    let _host = preempt::host();
    if crate::preempt::pending() {
        hosted::preempted()
    }
    deallocate(ptr, alignment)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_realloc(
    ptr: *mut c_void,
    length: usize,
    alignment: usize,
) -> NonNull<c_void> {
    let _host = preempt::host();
    if crate::preempt::pending() {
        hosted::preempted()
    }
    resize(ptr, length, alignment)
}

fn deallocate(ptr: *mut c_void, _alignment: usize) {
    if !ptr.is_null() {
        // SAFETY: Roc's ABI: `ptr` is a live block `allocate` gave, which Roc lets go of.
        unsafe { free_block(header_of(ptr)) }
    }
}

fn resize(ptr: *mut c_void, length: usize, alignment: usize) -> NonNull<c_void> {
    if ptr.is_null() {
        return allocate(length, alignment);
    }
    reallocate(ptr, length, alignment)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dbg(bytes: *const u8, len: usize) {
    let _host = preempt::host();
    crate::logging::debug("dbg", &[("value", text(bytes, len).into())]);
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_expect_failed(bytes: *const u8, len: usize) {
    let _host = preempt::host();
    let what = text(bytes, len);
    crate::logging::error("expect failed", &[("expect", what.clone().into())]);
    crate::hosted::expect_failed(what);
}

/// A crash ends the call it happened in: the message is kept for the guard, which this jumps back
/// to. It never returns, as Roc's ABI asks.
#[unsafe(no_mangle)]
pub extern "C" fn roc_crashed(bytes: *const u8, len: usize) {
    let _host = preempt::host();
    let message = text(bytes, len);
    // SAFETY: asks the guard only whether a call is guarded on this thread.
    if unsafe { rocx_guard_active() } == 0 {
        crate::logging::error(
            "rocx server: Roc crashed outside a call the host guards",
            &[("error", message.into())],
        );
        crate::logging::flush();
        std::process::abort();
    }
    CRASH.with(|slot| *slot.borrow_mut() = Some(message));
    // SAFETY: The guard: a call is guarded (above) and `message` has moved out; the frames skipped
    // are Roc's (and `_host`'s guard, The guard's exception).
    unsafe { rocx_guard_escape() }
}

fn text(bytes: *const u8, len: usize) -> String {
    // SAFETY: Roc's ABI: `bytes` is readable for `len` bytes for the call.
    String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(bytes, len) }).into_owned()
}

// The glue's helpers (`RocStr::from_str`, `decref`) allocate and free through a `RocHost`; these
// send them to the same allocator Roc uses, so what they make is tracked like the rest.
extern "C" fn host_alloc(_: *mut RocHost, length: usize, alignment: usize) -> NonNull<c_void> {
    let _host = preempt::host();
    allocate(length, alignment)
}
extern "C" fn host_dealloc(_: *mut RocHost, ptr: *mut c_void, alignment: usize) {
    let _host = preempt::host();
    deallocate(ptr, alignment)
}
extern "C" fn host_realloc(
    _: *mut RocHost,
    ptr: *mut c_void,
    length: usize,
    alignment: usize,
) -> NonNull<c_void> {
    let _host = preempt::host();
    resize(ptr, length, alignment)
}
extern "C" fn host_dbg(_: *mut RocHost, bytes: *const u8, len: usize) {
    let _host = preempt::host();
    roc_dbg(bytes, len)
}
extern "C" fn host_expect_failed(_: *mut RocHost, bytes: *const u8, len: usize) {
    let _host = preempt::host();
    roc_expect_failed(bytes, len)
}
extern "C" fn host_crashed(_: *mut RocHost, bytes: *const u8, len: usize) {
    let _host = preempt::host();
    roc_crashed(bytes, len)
}

/// The context the glue's helpers take.
pub fn host() -> RocHost {
    RocHost {
        env: ptr::null_mut(),
        roc_alloc: host_alloc,
        roc_dealloc: host_dealloc,
        roc_realloc: host_realloc,
        roc_dbg: host_dbg,
        roc_expect_failed: host_expect_failed,
        roc_crashed: host_crashed,
    }
}

// ---- Calls ----

unsafe extern "C" {
    fn rocx_guarded(call: extern "C" fn(*mut c_void), data: *mut c_void) -> i32;
    fn rocx_guard_active() -> i32;
    fn rocx_guard_escape() -> !;
    fn rocx_guard_swap(with: *mut c_void) -> *mut c_void;
}

/// Why a call into Roc failed: the message it crashed with.
#[derive(Debug)]
pub struct Crash(pub String);

/// Runs `call`, which calls into Roc, guarded, adding what it allocates to `ring`: its result, or
/// the crash that ended it, after freeing everything in `ring`.
///
/// `call` must hold nothing that needs dropping while Roc runs (only references and the glue's
/// plain values): a crash skips its frame.
fn guarded<F: FnOnce() -> R, R>(ring: &Ring, call: F) -> Result<R, Crash> {
    guarded_freeing(ring, true, call)
}

/// `guarded`, freeing what `ring` holds when the call crashes only if `free` (a render's
/// computation keeps it for the page, `run_kept`).
fn guarded_freeing<F: FnOnce() -> R, R>(ring: &Ring, free: bool, call: F) -> Result<R, Crash> {
    struct Slot<F, R> {
        call: Option<F>,
        out: Option<R>,
    }
    // The trampoline, called with the jump target set: Roc runs from here (`preempt`), and
    // `rocx_guarded`'s own setting of the target, before it, is the host's.
    extern "C" fn run<F: FnOnce() -> R, R>(data: *mut c_void) {
        // SAFETY: `data` is the `Slot` `guarded_freeing` passed `rocx_guarded` below, alive on its
        // stack for this call, and nothing else uses it until `rocx_guarded` returns.
        let slot = unsafe { &mut *(data as *mut Slot<F, R>) };
        if let Some(call) = slot.call.take() {
            let was = preempt::enter_roc();
            slot.out = Some(call());
            preempt::restore(was);
        }
    }

    // A call may run inside another (a job's, from a worker's hosted `isolated!`): it has a list
    // and a jump target of its own, and the outer call's come back when it ends. A crash in it
    // jumps back to its own guard, inside the hosted function, which goes on.
    let outer = TRACKING.with(|tracking| tracking.replace(ring.sentinel()));
    let in_roc = preempt::in_roc();
    let mut slot = Slot { call: Some(call), out: None };
    // SAFETY: The guard: `rocx_guarded` calls `run` with `slot` once, its jump target set; a jump
    // skips only `run`'s, `call`'s and Roc's frames, which hold nothing to drop (`call`, this
    // function's contract).
    let crashed =
        unsafe { rocx_guarded(run::<F, R>, &mut slot as *mut Slot<F, R> as *mut c_void) } != 0;
    // A crash's jump skipped the trampoline's and the host functions' putting the flag back.
    preempt::restore(in_roc);
    TRACKING.with(|tracking| tracking.set(outer));

    if crashed {
        if free {
            ring.empty(true);
        }
        let message =
            CRASH.with(|slot| slot.borrow_mut().take()).unwrap_or_else(|| "crashed".into());
        return Err(Crash(message));
    }
    Ok(slot.out.take().expect("a call that returned has its result"))
}

/// A stream of events (a box holding the loop that sends it), which only Roc runs or releases, and
/// the allocations it holds. The host owns it alone, and moves it to the thread that sends it.
pub struct Feed {
    boxed: *mut abi::RespondForHostFeed,
    held: Ring,
}

// SAFETY: a feed is the host's alone (Rings): its box and its ring are used only by the call that
// has it, which moves them to the thread that sends the stream; Roc's counts are atomic.
unsafe impl Send for Feed {}

/// A page of components (a box holding its mount: run, it renders the page's markup, its holes
/// kept by the host, as JSON), which only Roc runs, and the allocations the answer holds. The host
/// owns it alone, on the thread that answers the request (`render::render_page`).
///
/// Its render keeps what it makes in that list too, and when the page is let go of
/// (`drop_page`), whatever is left in it is freed. A computation that fails or crashes may never
/// give back its reference to the box it ran (Roc's optimized code lets go of it after the
/// computation returns), and the list is how that box is freed anyway.
pub struct Page {
    callable: abi::RocErasedCallable,
    held: Ring,
}

// SAFETY: as `Feed`'s: the page's box and ring move with it, used by one thread at a time.
unsafe impl Send for Page {}

impl Page {
    /// Runs `render`, which mounts the page and runs its computations (the engine's, through
    /// `run_kept`): what each makes and still holds when it returns joins the answer's list.
    pub fn rendering<T>(&self, render: impl FnOnce() -> T) -> T {
        let outer = KEEPING.with(|keeping| keeping.replace(self.held.sentinel()));
        let rendered = render();
        KEEPING.with(|keeping| keeping.set(outer));
        rendered
    }
}

/// Lets go of a page: rendered (after the host released what the render registered), or not (an
/// answer to HEAD; a GET a page read, answered with one). Its box is released, and what the
/// answer and the render still hold is freed: the request is over, and nothing outlives it.
pub fn drop_page(page: Page) {
    release(page.callable);
    page.held.empty(true);
}

/// An answer to a request.
pub struct Answer {
    pub status: u16,
    /// A `name: value` a line.
    pub headers: String,
    /// Its text (or the page, rendered).
    pub body: String,
    /// Its bytes, if the answer sends bytes rather than text.
    pub bytes: Option<Vec<u8>>,
    /// Where its body comes from, if the host fetches it and sends it on (`Server.forward`).
    pub forward: Option<Upstream>,
    /// The object it sends, if it is one the host keeps (`Server.stored`): its root, its key, and
    /// what the request asks of it (its range and cache questions, a `name: value` a line).
    pub stored: Option<(String, String, String)>,
    /// The stream, if the answer is one (server-sent events).
    pub feed: Option<Feed>,
    /// The page, if the answer is one, for the host to render.
    pub page: Option<Page>,
}

/// The request a forwarded answer's body comes from (`Server.Upstream`), for the host to make.
pub struct Upstream {
    pub method: String,
    pub url: String,
    /// A `name: value` a line.
    pub headers: String,
}

fn copied(text: RocStr, host: &RocHost) -> String {
    let copy = text.as_str().to_owned();
    // SAFETY: Roc's ABI: the host owns this Str's reference (an answer's), let go of once.
    unsafe { text.decref(host) };
    copy
}

/// The app's context (`init!`'s, boxed: `context_for_host!`), kept from the start for as long as
/// the server runs. The host owns one reference to it and never lets it go; each call it is handed
/// to (a request, a plugin's call, a background loop, an actor's turn, the plugins' starts) gets one
/// more (`context_for_call`), which Roc lets go of as that call ends. Roc's reference counts are
/// atomic, so calls on every thread share it; nothing changes it (no Roc value is changed while
/// another holds it, and the host's reference means another always does). A call that crashes never
/// lets go of its reference: the count only grows, and the context, never freed anyway, stays. Null
/// for a context with nothing in it (`{}`, which Roc doesn't allocate), so whether it is made yet is
/// `CONTEXT_MADE`.
static CONTEXT: AtomicPtr<c_void> = AtomicPtr::new(ptr::null_mut());
static CONTEXT_MADE: AtomicBool = AtomicBool::new(false);

/// Why a call that runs the app's code can't, before its context is made: one the app's `init!`
/// started (an actor it asked; the platform's own calls need none, and run).
const NOT_MADE: &str = "the app's context isn't made yet: its init! is still running, and only the platform's own calls run before it returns (an actor's turn, a plugin's call, a loop wait for it)";

/// The app's context, with one more reference for the call it is handed to; none before the start
/// has made it.
fn context_for_call() -> Option<abi::RocBox> {
    if !CONTEXT_MADE.load(Ordering::Acquire) {
        return None;
    }
    let context = CONTEXT.load(Ordering::Acquire);
    // SAFETY: Roc's ABI: the context is the box `make_context` stored (Release, read with
    // Acquire once CONTEXT_MADE is), whose reference the host keeps for good: live to count again.
    unsafe { abi::incref_box(context, 1) };
    Some(context)
}

/// The app's answer to a request (`respond!`): the request handed over as one record
/// (`HostRequest`: its method, target, headers, body and the connection's address), and what the
/// server was started with. A call during another (a GET a component the host renders reads:
/// `render::in_process`) has a list and a guard of its own.
pub fn respond(asked: &hosted::Asked) -> Result<Answer, Crash> {
    let host = host();
    let host = &host;
    let Some(context) = context_for_call() else {
        return Err(Crash(NOT_MADE.to_string()));
    };
    let made = Ring::new();
    // SAFETY: Roc's ABI: the app's `respond_for_host!`, given a request of new Strs and bytes and the
    // context's reference for the call, inside `guarded`.
    let answer = guarded(&made, || unsafe {
        abi::roc_respond(
            abi::RespondForHostArg0 {
                method: RocStr::from_str(&asked.method, host),
                target: RocStr::from_str(&asked.target, host),
                headers: RocStr::from_str(&asked.headers, host),
                body: abi::RocListWith::from_slice(&asked.body, host),
                peer: RocStr::from_str(&asked.peer, host),
            },
            context,
        )
    })?;
    // The strings and bytes are copied out and freed (leaving `made`); what is left is the
    // stream's, or the page's. The box the answer doesn't send is released.
    let (headers, body) = (copied(answer.headers, host), copied(answer.text, host));
    let bytes = (answer.kind == BYTES).then(|| answer.bytes.as_slice().to_vec());
    // SAFETY: Roc's ABI: the answer's bytes are the host's reference, let go of once, after the copy.
    unsafe { answer.bytes.decref(host) };
    let upstream = Upstream {
        method: copied(answer.upstream.method, host),
        url: copied(answer.upstream.url, host),
        headers: copied(answer.upstream.headers, host),
    };
    // A stored object rides in the upstream's fields (`Server.for_host`): its root, its key.
    let stored = (answer.kind == STORED)
        .then(|| (upstream.method.clone(), upstream.url.clone(), upstream.headers.clone()));
    let forward = (answer.kind == FORWARD).then_some(upstream);
    let (feed, page) = match answer.kind {
        STREAM => {
            release(answer.page);
            (Some(Feed { boxed: answer.feed, held: made }), None)
        }
        PAGE => {
            // SAFETY: Roc's ABI: the answer's feed, the host's reference, let go of by the app's
            // own `drop_feed_for_host!` (a box only Roc knows how to release).
            unsafe { abi::roc_drop_feed(answer.feed) };
            (None, Some(Page { callable: answer.page, held: made }))
        }
        _ => {
            // SAFETY: as above.
            unsafe { abi::roc_drop_feed(answer.feed) };
            release(answer.page);
            (None, None)
        }
    };
    Ok(Answer { status: answer.status, headers, body, bytes, forward, stored, feed, page })
}

/// What an answer sends (`Server.for_host`'s `kind`): its text (0), its page, its stream, its
/// bytes, or a body fetched from elsewhere.
const PAGE: u8 = 1;
const STREAM: u8 = 2;
const BYTES: u8 = 3;
const FORWARD: u8 = 4;
const STORED: u8 = 5;

/// Sends a stream to its end (`stream_for_host!`, which runs the feed), on this thread: Roc writes
/// each event and waits between them through the hosted `send!` and `sleep!` (`hosted::call`, with
/// the response). If it crashes, everything it held, from before it began and since, is freed.
pub fn stream(feed: Feed) -> Result<(), Crash> {
    let Feed { boxed, held } = feed;
    // SAFETY: Roc's ABI: the app's `stream_for_host!`, given the feed's box (its reference moves
    // into the call), inside `guarded`.
    guarded(&held, || unsafe { abi::roc_stream(boxed) })
}

/// Lets go of a stream that won't be sent (an answer to HEAD).
pub fn drop_feed(feed: Feed) {
    // SAFETY: Roc's ABI: the feed's box, its reference let go of by the app's `drop_feed_for_host!`.
    unsafe { abi::roc_drop_feed(feed.boxed) }
}

/// The platform's part of the start (`init_for_host!`): the plugins checked, the migrations
/// applied. Ok, or why the server can't start. Alone, for a check of the app's SQL
/// (`--describe-sql`); a server then makes the app's context (`make_context`) and runs the rest
/// (`started`).
pub fn init() -> Result<Result<(), String>, Crash> {
    let host = host();
    let made = Ring::new();
    // SAFETY: Roc's ABI: the app's `init_for_host!`, inside `guarded`.
    let done = guarded(&made, || unsafe { abi::roc_init() })?;
    Ok(tried(done, &host))
}

/// The app's context (`context_for_host!`: its `init!`), kept (`CONTEXT`) for every call after.
/// What it made and still holds lives on, untracked, when `made` goes: the context is never freed.
/// Ok, or why the server can't start (its `Err`).
pub fn make_context() -> Result<Result<(), String>, Crash> {
    let host = host();
    let made = Ring::new();
    // SAFETY: Roc's ABI: the app's `context_for_host!`, inside `guarded`.
    let mut done = guarded(&made, || unsafe { abi::roc_context() })?;
    Ok(match done.tag {
        abi::ContextForHostResultTag::Ok => {
            // SAFETY: the tag says Ok, so the payload is the context.
            let context = unsafe { done.take_payload_ok_unchecked() };
            CONTEXT.store(context, Ordering::Release);
            CONTEXT_MADE.store(true, Ordering::Release);
            Ok(())
        }
        abi::ContextForHostResultTag::Err => {
            // SAFETY: the tag says Err, so `err` is the payload's field.
            Err(copied(unsafe { core::mem::ManuallyDrop::into_inner(done.payload.err) }, &host))
        }
    })
}

/// The last of the start (`started_for_host!`), given the app's context: the actors' timers set
/// again, the plugins' starts run. Ok, or why the server can't start.
pub fn started() -> Result<Result<(), String>, Crash> {
    let host = host();
    let Some(context) = context_for_call() else {
        return Ok(Err(NOT_MADE.to_string()));
    };
    let made = Ring::new();
    // SAFETY: Roc's ABI: the app's `started_for_host!`, given the context's reference for the call,
    // inside `guarded`.
    let done = guarded(&made, || unsafe { abi::roc_started(context) })?;
    Ok(tried(done, &host))
}

/// A start's `Try({}, Str)`, copied out.
fn tried(done: abi::InitForHostResult, host: &RocHost) -> Result<(), String> {
    match done.tag {
        abi::InitForHostResultTag::Ok => Ok(()),
        abi::InitForHostResultTag::Err => {
            // SAFETY: the tag says Err, so `err` is the payload's field.
            Err(copied(unsafe { core::mem::ManuallyDrop::into_inner(done.payload.err) }, host))
        }
    }
}

/// How many background loops the platform runs (the job workers, the schedules, the mail check).
pub fn background_count() -> Result<u64, Crash> {
    let made = Ring::new();
    // SAFETY: Roc's ABI: the app's `background_count_for_host!`, inside `guarded`.
    guarded(&made, || unsafe { abi::roc_background_count() })
}

/// Runs background loop `index` to its end, on this thread, given the app's context.
pub fn background(index: u64) -> Result<(), Crash> {
    let Some(context) = context_for_call() else {
        return Err(Crash(NOT_MADE.to_string()));
    };
    let made = Ring::new();
    // SAFETY: Roc's ABI: the app's `background_for_host!`, given the context's reference for the
    // call, inside `guarded`.
    guarded(&made, || unsafe { abi::roc_background(index, context) })
}

/// Runs a part of the app in a call of its own: a plugin's call (`isolated_for_host!`: a job), given
/// the app's context, or one of the platform's own (`rocx:…`, `platform_isolated_for_host!`), which
/// needs none and runs before the context is made too. Its answer, or why it failed; a crash in it
/// ends this call only, and frees what it allocated.
pub fn isolated(what: &str, input: &str) -> Result<Result<String, String>, Crash> {
    let host = host();
    let host = &host;
    let made = Ring::new();
    let done = if what.starts_with("rocx:") {
        // SAFETY: Roc's ABI: the app's `platform_isolated_for_host!`, given new Strs, inside
        // `guarded`.
        guarded(&made, || unsafe {
            abi::roc_platform_isolated(RocStr::from_str(what, host), RocStr::from_str(input, host))
        })?
    } else {
        let Some(context) = context_for_call() else {
            return Ok(Err(NOT_MADE.to_string()));
        };
        // SAFETY: Roc's ABI: the app's `isolated_for_host!`, given new Strs and the context's
        // reference for the call, inside `guarded`.
        guarded(&made, || unsafe {
            abi::roc_isolated(RocStr::from_str(what, host), RocStr::from_str(input, host), context)
        })?
    };
    Ok(answered(done, host))
}

/// Runs an actor's turn (`actor_for_host!`): its kind and key, its state as its last turn left it
/// (none: the turn reads it), and the message (JSON). Its next state and its reply (JSON), or why it
/// has none; a crash in it ends this call only, and frees what it allocated. Its `receive!` is
/// given the app's context.
pub fn actor(
    kind: &str,
    key: &str,
    kept: Option<&str>,
    message: &str,
) -> Result<Result<(String, String), String>, Crash> {
    let host = host();
    let host = &host;
    let Some(context) = context_for_call() else {
        return Ok(Err(NOT_MADE.to_string()));
    };
    let made = Ring::new();
    // SAFETY: Roc's ABI: the app's `actor_for_host!`, given new Strs and the context's reference for
    // the call, inside `guarded`.
    let done = guarded(&made, || unsafe {
        abi::roc_actor(
            RocStr::from_str(kind, host),
            RocStr::from_str(key, host),
            kept.is_some(),
            RocStr::from_str(kept.unwrap_or(""), host),
            RocStr::from_str(message, host),
            context,
        )
    })?;
    Ok(match done.tag {
        abi::ActorForHostResultTag::Ok => {
            // SAFETY: the tag says Ok, so `ok` is the payload's field.
            let answer = unsafe { core::mem::ManuallyDrop::into_inner(done.payload.ok) };
            Ok((copied(answer.state, host), copied(answer.reply, host)))
        }
        abi::ActorForHostResultTag::Err => {
            // SAFETY: the tag says Err, so `err` is the payload's field.
            Err(copied(unsafe { core::mem::ManuallyDrop::into_inner(done.payload.err) }, host))
        }
    })
}

/// An isolated call's answer, or why it failed, copied out and released.
fn answered(done: abi::IsolatedForHostResult, host: &RocHost) -> Result<String, String> {
    match done.tag {
        abi::IsolatedForHostResultTag::Ok => {
            // SAFETY: the tag says Ok, so `ok` is the payload's field.
            Ok(copied(unsafe { core::mem::ManuallyDrop::into_inner(done.payload.ok) }, host))
        }
        abi::IsolatedForHostResultTag::Err => {
            // SAFETY: the tag says Err, so `err` is the payload's field.
            Err(copied(unsafe { core::mem::ManuallyDrop::into_inner(done.payload.err) }, host))
        }
    }
}

/// Runs a box the host holds a reference to (D-151's intervals and stop hooks, `timers.rs`): its
/// answer, as JSON. What a crashed run made is freed; while a page renders, what it made and still
/// holds joins the page's list (`Page::rendering`).
pub fn run(callable: abi::RocErasedCallable) -> Result<String, Crash> {
    let host = host();
    let made = Ring::new();
    // SAFETY: Roc's ABI: the caller holds a reference to the box: live to count again, the new one
    // `run_for_host!` takes.
    unsafe { abi::incref_erased_callable(callable, 1) };
    // SAFETY: Roc's ABI: the app's `run_for_host!`, given the box with that reference, inside
    // `guarded`.
    let json = guarded(&made, || unsafe { abi::roc_run(callable) })?;
    let keeping = KEEPING.with(Cell::get);
    if !keeping.is_null() {
        made.move_into(keeping);
    }
    Ok(copied(json, &host))
}

/// Runs a computation the engine keeps for a page's render (`render.rs` hands the engine this): as
/// `run`, and what a run that crashed or failed made joins the page's list too, rather than being
/// freed at once. The engine lets go of what such a run handed it (its boxes, its signals) as it
/// does after a run in the browser, so none of that may be freed before the page is: the page frees
/// it all as it goes (`drop_page`). Outside a render (none is), a crash's are freed as `run`'s are.
pub fn run_kept(callable: abi::RocErasedCallable) -> Result<String, Crash> {
    let host = host();
    let made = Ring::new();
    let keeping = KEEPING.with(Cell::get);
    // SAFETY: Roc's ABI: as `run`'s.
    unsafe { abi::incref_erased_callable(callable, 1) };
    // SAFETY: Roc's ABI: as `run`'s.
    let json = guarded_freeing(&made, keeping.is_null(), || unsafe { abi::roc_run(callable) });
    // The page's list is the one this call began with (a pause in between puts it back).
    let keeping = KEEPING.with(Cell::get);
    if !keeping.is_null() {
        made.move_into(keeping);
    }
    Ok(copied(json?, &host))
}

/// The callable a page's box is (its mount, run by the engine as the render's root).
pub fn page_box(page: &Page) -> abi::RocErasedCallable {
    page.callable
}

/// Lets go of the host's reference to a box Roc gave it.
pub fn release(callable: abi::RocErasedCallable) {
    // SAFETY: Roc's ABI: each caller holds this reference to the box, let go of here.
    unsafe { abi::decref_erased_callable(callable, &host()) }
}
