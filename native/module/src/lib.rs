//! What an app's Roc runs over on a phone (D-267, D-279): its wasm, the browser's file, has the app's
//! code alone, and takes from this one its memory, its table, its stack and its hosted functions, as in a
//! browser it takes them from the engine's. The phone's native host has this module in it and runs both in an
//! interpreter (native/core's `machine.rs`): the engine, the document and the views are the host's.
//!
//! - Roc's memory: rocx-memory's, with Zig's allocator for wasm, as in a browser. Each call into Roc
//!   runs in a frame, so what one that ends early held is freed (`rocx_unwound`, `rocx_reclaim`).
//! - The hosted functions (`hosted`, written by native/bridge from the engine's): each passes what
//!   it is given on to the host, as numbers.
//! - The host's ways in: `rocx_mount`, `rocx_run`, `rocx_release`, `rocx_unwound`, `rocx_reclaim`
//!   (rocx-cli/Hosts.roc's `half_exports` names them for the linker), and `rocx_entries`, once the app is in.
//!
//! # Safety
//!
//! The unsafe blocks rest on two invariants, which their comments name:
//!
//! - **Roc's ABI**, as engine/src/roc.rs says it: what Roc gives is readable for the call, what it
//!   frees was allocated here, and a Str or box it hands over comes with a reference let go of once.
//! - **The host.** An import reads what it is given during the call and keeps no address of it but
//!   a box's, whose reference it holds; it writes only where, and as much as, it is told to.
#![no_std]
#![allow(
    clippy::not_unsafe_ptr_arg_deref,
    reason = "the exported functions are called by Roc's code and the host alone, by their C names"
)]

extern crate alloc;

#[allow(
    dead_code,
    unused,
    improper_ctypes_definitions,
    non_snake_case,
    non_camel_case_types,
    clippy::all,
    clippy::undocumented_unsafe_blocks,
    reason = "Roc's glue, as generated"
)]
#[path = "../../../engine/src/roc_platform_abi.rs"]
mod abi;

use abi::{
    AnonStruct5ad982a8d886ce7 as DragItem, AnonStruct17773ecc5f130c92 as FileGiven,
    RocErasedCallable as Callable, RocHost, RocList, RocStr,
};
use alloc::vec::Vec;
use core::cell::RefCell;
use core::ffi::c_void;
use core::ptr::NonNull;

#[global_allocator]
static MEMORY: rocx_memory::brk::Memory = rocx_memory::brk::Memory;

/// A panic is this crate's bug: a trap, which the host says and shows as the app's crash.
#[panic_handler]
fn panicked(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

/// The hosted functions, written by native/bridge.
#[allow(
    clippy::undocumented_unsafe_blocks,
    clippy::missing_safety_doc,
    clippy::let_and_return,
    unused_variables,
    reason = "generated: each block passes on what Roc gave (Roc's ABI) to an import (The host)"
)]
mod hosted {
    use super::{Callable, RocStr, abi, drop_str, given};
    include!(concat!(env!("OUT_DIR"), "/hosted.rs"));
}

mod to {
    #[link(wasm_import_module = "rocx")]
    unsafe extern "C" {
        /// What `rocx_mount` or `rocx_run` answers: a Str's bytes, read during the call.
        pub fn answer(at: *const u8, len: usize);
        /// What the last import answered, copied to `at`, as many bytes as it said.
        pub fn take(at: *mut u8);
        pub fn crashed(at: *const u8, len: usize) -> !;
        pub fn dbg(at: *const u8, len: usize);
        pub fn expect_failed(at: *const u8, len: usize);
        /// The keys as `fields`: 0 when each is there once, else the length of those made of them.
        pub fn row_keys(at: *const u8, len: usize) -> usize;
        pub fn event_drag_items() -> usize;
        pub fn event_files() -> usize;
    }
}

// ---- Roc's memory ----

#[unsafe(no_mangle)]
pub extern "C" fn roc_alloc(length: usize, alignment: usize) -> NonNull<c_void> {
    NonNull::new(rocx_memory::alloc_for_roc(length, alignment).cast())
        .unwrap_or_else(|| core::arch::wasm32::unreachable())
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dealloc(ptr: *mut c_void, alignment: usize) {
    if !ptr.is_null() {
        // SAFETY: Roc's ABI: `ptr` was allocated here, with this alignment, and is still held.
        unsafe { rocx_memory::dealloc_for_roc(ptr.cast(), alignment) }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_realloc(
    ptr: *mut c_void,
    length: usize,
    alignment: usize,
) -> NonNull<c_void> {
    if ptr.is_null() {
        return roc_alloc(length, alignment);
    }
    // SAFETY: Roc's ABI: `ptr` was allocated here, with this alignment, and is still held.
    let moved = unsafe { rocx_memory::realloc_for_roc(ptr.cast(), length, alignment) };
    NonNull::new(moved.cast()).unwrap_or_else(|| core::arch::wasm32::unreachable())
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dbg(at: *const u8, len: usize) {
    // SAFETY: Roc's ABI (readable for the call); The host.
    unsafe { to::dbg(at, len) }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_expect_failed(at: *const u8, len: usize) {
    // SAFETY: Roc's ABI (readable for the call); The host.
    unsafe { to::expect_failed(at, len) }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_crashed(at: *const u8, len: usize) {
    // SAFETY: Roc's ABI (readable for the call); The host, which ends the call: it never returns.
    unsafe { to::crashed(at, len) }
}

extern "C" fn host_alloc(_: *mut RocHost, length: usize, alignment: usize) -> NonNull<c_void> {
    roc_alloc(length, alignment)
}
extern "C" fn host_dealloc(_: *mut RocHost, ptr: *mut c_void, alignment: usize) {
    roc_dealloc(ptr, alignment)
}
extern "C" fn host_realloc(
    _: *mut RocHost,
    ptr: *mut c_void,
    length: usize,
    alignment: usize,
) -> NonNull<c_void> {
    roc_realloc(ptr, length, alignment)
}
extern "C" fn host_dbg(_: *mut RocHost, at: *const u8, len: usize) {
    roc_dbg(at, len)
}
extern "C" fn host_expect_failed(_: *mut RocHost, at: *const u8, len: usize) {
    roc_expect_failed(at, len)
}
extern "C" fn host_crashed(_: *mut RocHost, at: *const u8, len: usize) {
    roc_crashed(at, len)
}

/// The context the glue's helpers take: the same allocator.
fn host() -> RocHost {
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

// ---- Strs ----

/// Lets go of a Str Roc gave. A literal may sit at an address no allocation has, where the glue's
/// `decref` would read a count that isn't one (engine/src/roc.rs's `in_read_only_data`): it is never
/// let go of.
fn drop_str(text: RocStr) {
    let small = text.is_small_str();
    let slice = !small && text.capacity_or_alloc_ptr & 1 != 0;
    let at = if slice { text.capacity_or_alloc_ptr & !1 } else { text.bytes as usize };
    if small || at.is_multiple_of(align_of::<usize>()) {
        // SAFETY: Roc's ABI: the reference this function was given, let go of once.
        unsafe { text.decref(&host()) }
    }
}

/// What the last import answered, `len` bytes of it.
fn answered(len: usize) -> Vec<u8> {
    let mut room = alloc::vec![0u8; len];
    // SAFETY: The host: it writes the `len` bytes it said, the room's size.
    unsafe { to::take(room.as_mut_ptr()) };
    room
}

/// A Str of what the last import answered, its one reference Roc's.
fn given(len: usize) -> RocStr {
    RocStr::from_slice(&answered(len), &host())
}

/// Texts one after another, each its length (four bytes, little-endian) and its bytes: how a list of
/// Strs crosses.
fn fields<'a>(texts: impl Iterator<Item = &'a [u8]>) -> Vec<u8> {
    let mut out = Vec::new();
    for text in texts {
        out.extend_from_slice(&(text.len() as u32).to_le_bytes());
        out.extend_from_slice(text);
    }
    out
}

/// The texts of `fields`, in order.
struct Fields<'a>(&'a [u8]);

impl<'a> Iterator for Fields<'a> {
    type Item = &'a [u8];
    fn next(&mut self) -> Option<&'a [u8]> {
        let (length, rest) = self.0.split_first_chunk::<4>()?;
        let (text, rest) = rest.split_at(u32::from_le_bytes(*length) as usize);
        self.0 = rest;
        Some(text)
    }
}

// ---- The hosted functions that take or answer a list ----

/// A `.map`'s keys, each once (the engine's `row_keys`): Roc's own list back when no two are equal.
#[unsafe(no_mangle)]
pub extern "C" fn roc_row_keys(keys: RocList<RocStr>) -> RocList<RocStr> {
    let sent = fields(keys.as_slice().iter().map(RocStr::as_slice));
    // SAFETY: The host: it reads `sent` during the call.
    let len = unsafe { to::row_keys(sent.as_ptr(), sent.len()) };
    if len == 0 {
        return keys;
    }
    let made = answered(len);
    let texts: Vec<RocStr> = Fields(&made).map(|text| RocStr::from_slice(text, &host())).collect();
    // SAFETY: Roc's ABI: the new list takes over each new Str's one reference, and the list Roc gave
    // is let go of once, with its Strs.
    unsafe {
        let answer = RocList::from_slice(&texts, &host());
        keys.release_with::<abi::RocStrRelease>(&host());
        answer
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_event_drag_items() -> RocList<DragItem> {
    // SAFETY: The host: its answer's length.
    let made = answered(unsafe { to::event_drag_items() });
    let mut texts = Fields(&made).map(|text| RocStr::from_slice(text, &host()));
    let mut items = Vec::new();
    while let (Some(r#type), Some(value)) = (texts.next(), texts.next()) {
        items.push(DragItem { r#type, value });
    }
    // SAFETY: Roc's ABI: the list takes over each Str's one reference.
    unsafe { RocList::from_slice(&items, &host()) }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_event_files() -> RocList<FileGiven> {
    // SAFETY: The host: its answer's length.
    let made = answered(unsafe { to::event_files() });
    let mut all = Fields(&made);
    let mut files = Vec::new();
    while let (Some(name), Some(kind), Some(url), Some(size)) =
        (all.next(), all.next(), all.next(), all.next())
    {
        let text = |bytes| RocStr::from_slice(bytes, &host());
        let size = u64::from_le_bytes(size.try_into().unwrap_or_default());
        files.push(FileGiven { size, name: text(name), r#type: text(kind), url: text(url) });
    }
    // SAFETY: Roc's ABI: the list takes over each Str's one reference.
    unsafe { RocList::from_slice(&files, &host()) }
}

// ---- The app's entries ----

/// The app's `roc_mount` and `roc_run`, by their places in the table it shares with this module.
mod entries {
    use super::{Callable, RocStr};
    use core::sync::atomic::{AtomicUsize, Ordering::Relaxed};

    static MOUNT: AtomicUsize = AtomicUsize::new(0);
    static RUN: AtomicUsize = AtomicUsize::new(0);

    /// The app is in (native/core's machine.rs): its entries' places. Before it a call is a trap:
    /// the table's first place is empty.
    #[unsafe(no_mangle)]
    pub extern "C" fn rocx_entries(mount: usize, run: usize) {
        MOUNT.store(mount, Relaxed);
        RUN.store(run, Relaxed);
    }

    /// # Safety
    ///
    /// The host gave the place of the app's `roc_mount` (`rocx_entries`), of this type.
    pub unsafe fn mount() -> RocStr {
        // SAFETY: as this function's.
        let mount: extern "C" fn() -> RocStr = unsafe { core::mem::transmute(MOUNT.load(Relaxed)) };
        mount()
    }

    /// # Safety
    ///
    /// The host gave the place of the app's `roc_run` (`rocx_entries`), of this type; the box comes
    /// with a reference for it.
    pub unsafe fn run(callable: Callable) -> RocStr {
        // SAFETY: as this function's.
        let run: extern "C" fn(Callable) -> RocStr =
            unsafe { core::mem::transmute(RUN.load(Relaxed)) };
        run(callable)
    }
}

// ---- The host's ways in ----

/// The frames of the calls running now, the innermost last.
struct Frames(RefCell<Vec<u32>>);
// SAFETY: a phone's module has one thread (no shared memory: the host makes the only one).
unsafe impl Sync for Frames {}
static FRAMES: Frames = Frames(RefCell::new(Vec::new()));

/// A call into Roc in a frame of its own, its answer given to the host. One that ends early (a
/// trap, an import that ended it) comes back to none of this: the host then calls `rocx_unwound`.
fn framed(call: impl FnOnce() -> RocStr) {
    FRAMES.0.borrow_mut().push(rocx_memory::frame_begin());
    let text = call();
    let frame = FRAMES.0.borrow_mut().pop();
    rocx_memory::frame_end(frame.unwrap_or(0));
    // SAFETY: The host: it reads the Str's bytes during the call.
    unsafe { to::answer(text.as_slice().as_ptr(), text.as_slice().len()) };
    drop_str(text);
}

/// The app's markup.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_mount() {
    // SAFETY: Roc's ABI: the app's entry.
    framed(|| unsafe { entries::mount() })
}

/// Runs a box the host keeps, which has taken a reference for the run.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_run(callable: Callable) {
    // SAFETY: Roc's ABI: the app's entry, given a box with a reference for it.
    framed(|| unsafe { entries::run(callable) })
}

/// The host lets go of its last reference to a box.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_release(callable: Callable) {
    // SAFETY: Roc's ABI: a reference the host held, let go of once.
    unsafe { abi::decref_erased_callable(callable, &host()) }
}

/// The innermost call ended early: its frame, which waits for `rocx_reclaim`.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_unwound() -> u32 {
    let frame = FRAMES.0.borrow_mut().pop().unwrap_or(0);
    rocx_memory::frame_unwound(frame);
    frame
}

/// The engine has let go of what a call that ended early handed it: the rest of it is freed.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_reclaim(frame: u32) {
    rocx_memory::reclaim(frame)
}
