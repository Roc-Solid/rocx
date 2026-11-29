//! The browser's half of spike/wasm-engine (the `web` feature, wasm32): the engine run in the page's
//! wasm, its document's changes sent to the page's JavaScript as one batch of ops a flush
//! (`Dom::ops`), which makes them on the real DOM (spike/wasm-engine/engine.js). A call into Roc is
//! guarded by a `try` in JavaScript (`js_guarded`), as web/runtime.js guards one: wasm has no setjmp,
//! and a crash or a read that waits ends the call with a throw through the wasm frames (`js_escape`).
//!
//! The page is a small platform here: logs and ops. Requests, timers and the clock aren't asked of
//! the page yet (the spike's benchmark page needs none); the browser's workstream grows them, with
//! hydration, into web/host (spike/one-runtime/README.md).

use crate::prelude::*;
use crate::{Level, Platform, Request, engine};
use core::cell::RefCell;
use core::ffi::c_void;
use core::sync::atomic::{AtomicI32, Ordering};

// The browser's host's allocator (rocx-memory's, Zig's for wasm ported): fast and small, where
// Rust's default for wasm is dlmalloc.
#[global_allocator]
static MEMORY: rocx_memory::brk::Memory = rocx_memory::brk::Memory;

#[cfg(not(feature = "std"))]
#[panic_handler]
fn panicked(info: &core::panic::PanicInfo) -> ! {
    let text = format!("rocx engine panicked: {info}");
    unsafe { js_log(3, text.as_ptr(), text.len()) };
    core::arch::wasm32::unreachable()
}

#[link(wasm_import_module = "env")]
unsafe extern "C" {
    fn js_log(level: u32, ptr: *const u8, len: usize);
    fn js_apply(ptr: *const u8, len: usize);
    fn js_guarded(call: usize, data: usize) -> i32;
    fn js_escape() -> !;
}

/// Calls into Roc being run, guarded (`rocx_guarded`, nested).
static DEPTH: AtomicI32 = AtomicI32::new(0);

#[unsafe(no_mangle)]
pub extern "C" fn rocx_guarded(call: extern "C" fn(*mut c_void), data: *mut c_void) -> i32 {
    DEPTH.fetch_add(1, Ordering::Relaxed);
    let ended = unsafe { js_guarded(call as usize, data as usize) };
    DEPTH.fetch_sub(1, Ordering::Relaxed);
    ended
}

#[unsafe(no_mangle)]
pub extern "C" fn rocx_guard_active() -> i32 {
    (DEPTH.load(Ordering::Relaxed) > 0) as i32
}

#[unsafe(no_mangle)]
pub extern "C" fn rocx_guard_escape() -> ! {
    unsafe { js_escape() }
}

/// JavaScript's side of a guard (`js_guarded`): runs `call(data)` inside its `try`.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_call(call: usize, data: usize) {
    let call: extern "C" fn(*mut c_void) = unsafe { core::mem::transmute(call) };
    call(data as *mut c_void);
}

local! {
    /// Where the page writes text for the engine (a path, an event's name and value).
    static SCRATCH: RefCell<Vec<u8>> = RefCell::new(Vec::new());
}

/// Room for `len` bytes of text from the page: where to write them.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_scratch(len: usize) -> *mut u8 {
    SCRATCH.with(|scratch| {
        let mut scratch = scratch.borrow_mut();
        scratch.resize(len, 0);
        scratch.as_mut_ptr()
    })
}

fn scratch_text(from: usize, len: usize) -> String {
    SCRATCH.with(|scratch| String::from_utf8_lossy(&scratch.borrow()[from..from + len]).into_owned())
}

/// The page, as the engine's platform: its DOM takes the document's ops, its console the logs.
struct Page;

impl Platform for Page {
    fn ops(&self) -> bool {
        true
    }
    fn epoch_ms(&self) -> u64 {
        0
    }
    fn now(&self) -> f64 {
        0.0
    }
    fn random(&self) -> u64 {
        0x5eed
    }
    fn log(&self, level: Level, text: &str) {
        let level = match level {
            Level::Debug => 0,
            Level::Info => 1,
            Level::Warn => 2,
            Level::Error => 3,
        };
        unsafe { js_log(level, text.as_ptr(), text.len()) }
    }
    fn request(&self, request: Request) {
        self.log(Level::Warn, &format!("rocx engine (wasm-engine spike): {} {} isn't asked of the page yet", request.method, request.url));
    }
    fn stream(&self, _id: u64, url: &str, _headers: &[(String, String)]) {
        self.log(Level::Warn, &format!("rocx engine (wasm-engine spike): the stream {url} isn't asked of the page yet"));
    }
    fn stop_stream(&self, _id: u64) {}
    fn timer(&self, _id: u64, _ms: u64, _repeat: bool) {
        self.log(Level::Warn, "rocx engine (wasm-engine spike): timers aren't asked of the page yet");
    }
    fn clear_timer(&self, _id: u64) {}
}

/// Starts the app at the path the page wrote (`rocx_scratch`, `len` bytes): mounted, its first
/// ops sent.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_start(len: usize) {
    #[cfg(feature = "std")]
    std::panic::set_hook(Box::new(|info| {
        let text = format!("rocx engine panicked: {info}");
        unsafe { js_log(3, text.as_ptr(), text.len()) }
    }));
    let path = scratch_text(0, len);
    engine::init(Rc::new(Page), String::new(), path);
    // The page is the document already.
    engine::mount();
    pump();
}

/// An event on the engine's node `node` (its name, then its value, in the scratch), handled as the
/// DOM's: from that node up. Then a flush, and its ops.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_event(node: u32, name_len: usize, value_len: usize) {
    let name = scratch_text(0, name_len);
    let value = scratch_text(name_len, value_len);
    engine::dispatch(node as usize, &name, &value);
    pump();
}

/// A flush, its requests sent, and its ops applied to the page's DOM.
fn pump() {
    engine::flush();
    engine::with(crate::nav::mark_links);
    engine::send_requests();
    let ops = ops();
    engine::with(|engine| engine.dom.recycle());
    if !ops.is_empty() {
        unsafe { js_apply(ops.as_ptr(), ops.len()) }
    }
    crate::live::reconcile();
}

/// Each flush's ops, from the engine's document (`Dom::ops`): the ops' length (u32), the ops, then
/// their strings.
fn ops() -> Vec<u8> {
    engine::with(|engine| {
        let dom = &mut engine.dom;
        if dom.ops.is_empty() {
            return Vec::new();
        }
        let mut batch = Vec::with_capacity(4 + dom.ops.len() + dom.texts.len());
        batch.extend_from_slice(&(dom.ops.len() as u32).to_le_bytes());
        batch.append(&mut dom.ops);
        batch.append(&mut dom.texts);
        batch
    })
}
