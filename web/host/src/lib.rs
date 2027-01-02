//! The browser's host: rocx-engine (engine/) for wasm32 (D-158), a wasm the app's runs over (D-279:
//! the app's has its Roc alone, over this one's memory, table and stack). Roc's hosted calls are the engine's (its `hosted` feature, as a phone's), so
//! a hole, a signal or a row costs no call out to JavaScript; the page is the engine's platform
//! (`Page`): its JavaScript (web/engine.js) applies the document's changes to the DOM (`Dom::ops`, a
//! batch a flush), hydrates the server's DOM by claiming its nodes for the engine's (`rocx_describe`),
//! passes events in and gets a verdict back at once (`rocx_event`, `rocx_submit`, `rocx_link`), and
//! does what only a browser can: fetch and streams, timers, the clock, history, focus and scroll,
//! `Browser.call!`'s page functions, transitions and glides (the engine says what enters, leaves or
//! moves; JavaScript animates).
//!
//! A call into Roc is guarded by a `try` in JavaScript (`js_guarded`): wasm has no setjmp, and a
//! crash or a read that waits ends the call with a throw through the wasm frames (`js_escape`), the
//! shadow stack put back.
//!
//! Text in from the page is written in the scratch (`rocx_scratch`) as fields, each its length in
//! bytes (u32, little-endian) then its UTF-8; text out goes as such fields too (`Out`), or as the
//! document's ops (strings' lengths in UTF-16 units, their bytes after the ops, decoded at once).
//!
//! # Safety
//!
//! The unsafe blocks here rest on three invariants, which their comments name:
//!
//! - **One thread.** The wasm has one thread (a build with wasm's threads is refused, below), so the
//!   host's state (`Global`) is never touched from two; within it, each is a `Cell` or a `RefCell`,
//!   so a borrow held across a call out to the page that calls back in is a panic, never two
//!   `&mut` of one value.
//! - **The page.** Each `js_*` is web/engine.js's, as declared below (wasm checks an import's
//!   types as the page instantiates the module; JavaScript's own are what engine.js does). A
//!   pointer and length passed are a live slice of the wasm's memory that the call only reads, or,
//!   `into`, the f32s it writes, there and then; nothing on the page keeps a pointer after its call.
//!   Back into the wasm, the page calls only the exports (`rocx_*`).
//! - **The guard.** A call into Roc runs inside `js_guarded`'s `try`, and a crash or a read that
//!   waits throws out of it through the wasm frames between (`js_escape`), as rocx-engine's
//!   `roc.rs` says of its guard: those frames hold nothing to drop.

#![no_std]

// One thread (above): the state is a plain static's, which wasm's threads would share.
#[cfg(target_feature = "atomics")]
compile_error!("the browser's host assumes the wasm has one thread: its state isn't locked");

extern crate alloc;

use alloc::format;
use alloc::rc::Rc;
use alloc::string::{String, ToString};
use alloc::vec;
use alloc::vec::Vec;
use core::cell::{Cell, RefCell};
use core::ffi::c_void;
#[cfg(feature = "nav")]
use rocx_engine::History;
use rocx_engine::dom::{Kind, NodeId};
#[cfg(feature = "files")]
use rocx_engine::forms::Picked;
use rocx_engine::json::{self, Value};
use rocx_engine::{Answered, Fault, Heard, Level, Platform, Request, engine, live, nav};

// Roc's memory and the engine's: rocx-memory's allocator (Zig's for wasm, ported).
#[global_allocator]
static MEMORY: rocx_memory::brk::Memory = rocx_memory::brk::Memory;

/// A panic (the engine's bug): said on the console, then a trap, which the page's call into the wasm
/// throws. With the `messages` feature (the default host, which `rocx dev` and the tests link) its
/// message and where; without (an app's release build, rocx build), that it panicked alone: reading
/// the message keeps every panic's formatting in the wasm (about 20 KB, 6 KB with brotli), and the
/// trap's stack still says where.
#[panic_handler]
fn panicked(info: &core::panic::PanicInfo) -> ! {
    #[cfg(feature = "messages")]
    let text = format!("rocx: the browser's engine panicked: {info}");
    #[cfg(not(feature = "messages"))]
    let text = {
        let _ = info;
        "rocx: the browser's engine panicked (this build says no more: `rocx dev`'s says why and where)"
    };
    // SAFETY: The page: `js_log` reads the message, a live slice, during the call.
    unsafe { js_log(3, text.as_ptr(), text.len()) };
    core::arch::wasm32::unreachable()
}

#[link(wasm_import_module = "env")]
unsafe extern "C" {
    fn js_log(level: u32, ptr: *const u8, len: usize);
    /// What went wrong that the app didn't handle (`Platform::fault`): a crash (0) or an error (1),
    /// and why; the page says it as a `rocx:error` event.
    fn js_fault(kind: u32, ptr: *const u8, len: usize);
    /// A flush's batch (`pump`): its ops, their strings, then what else the page is to do (JSON).
    fn js_apply(ptr: *const u8, len: usize);
    fn js_guarded(call: usize, data: usize) -> i32;
    fn js_escape() -> !;
    /// A request: its fields (method, url, body, retry, then each header's name and value).
    fn js_request(id: f64, ptr: *const u8, len: usize);
    #[cfg(feature = "live")]
    fn js_stream(id: f64, ptr: *const u8, len: usize);
    #[cfg(feature = "live")]
    fn js_stop_stream(id: f64);
    fn js_timer(id: f64, ms: f64, repeat: u32);
    fn js_clear_timer(id: f64);
    /// `rocx_fired(id)` once the page is idle after its next paint (`Platform::idle`).
    fn js_idle(id: f64);
    /// `performance.now()`; `Date.now()`; `performance.timeOrigin + performance.now()`; 64 bits of
    /// `crypto.getRandomValues`.
    fn js_now() -> f64;
    fn js_epoch() -> f64;
    fn js_epoch_precise() -> f64;
    fn js_random() -> u64;
    /// `Browser.call!`'s page function (its name and argument): whether there was one.
    fn js_call(ptr: *const u8, len: usize) -> u32;
    /// `Browser.ask!`'s page function (its name and argument), asked at once (D-159): its answer,
    /// as JSON, into the result (`rocx_result`), its length + 1 (0: nothing answered).
    fn js_ask(ptr: *const u8, len: usize) -> u32;
    fn js_open(ptr: *const u8, len: usize) -> u32;
    /// Whether a `<Lazy>` part's code is in (its name; D-254): 1, or 0 when its chunks are asked for
    /// now, their coming answered as request `id`'s (`rocx_answered`, `rocx_failed`).
    #[cfg(feature = "lazy")]
    fn js_part(id: f64, ptr: *const u8, len: usize) -> u32;
    /// A history entry: pushed (0), replaced (1) or gone back to (2), its index and address.
    #[cfg(feature = "nav")]
    fn js_history(kind: u32, index: u32, ptr: *const u8, len: usize);
    #[cfg(feature = "nav")]
    fn js_page_transition();
    /// A navigation is over (`Platform::navigated`).
    #[cfg(feature = "nav")]
    fn js_navigated();
    /// Where the page is scrolled to, written as two f32s at `into`.
    #[cfg(feature = "nav")]
    fn js_scroll(into: *mut f32);
    fn js_focus(node: u32) -> u32;
    /// `form.reset()` (D-122: a form the engine sent, emptied once it succeeded).
    #[cfg(feature = "forms")]
    fn js_reset(node: u32);
    #[cfg(feature = "files")]
    fn js_files(node: u32) -> u32;
    #[cfg(feature = "files")]
    fn js_file(ptr: *const u8, len: usize) -> u32;
    fn js_reveal(node: u32) -> u32;
    /// sessionStorage: a key's value into the result (`rocx_result`), its length + 1 (0: none); a
    /// key set (`value` given) or removed.
    #[cfg(feature = "live")]
    fn js_stored(ptr: *const u8, len: usize) -> u32;
    #[cfg(feature = "live")]
    fn js_store(ptr: *const u8, len: usize, remove: u32);
    /// An element's box (x, y, width, height: four f32s at `into`), if it is on the page.
    fn js_measure(node: u32, into: *mut f32) -> u32;
}

/// The host's state, one of each, for the wasm's one thread: a `Cell`, or a `RefCell` borrowed for
/// as long as it is used, so a call out to the page that came back in while one is borrowed (none
/// does) would panic rather than alias it.
struct Global<T>(T);

// SAFETY: One thread: no `Global` is ever touched from two threads, and within the one, `Cell` and
// `RefCell` keep each use sound.
unsafe impl<T> Sync for Global<T> {}

impl<T> core::ops::Deref for Global<T> {
    type Target = T;
    fn deref(&self) -> &T {
        &self.0
    }
}

// ---- Guarded calls into Roc ----

/// Calls into Roc being run, guarded (nested).
static DEPTH: Global<Cell<i32>> = Global(Cell::new(0));

#[unsafe(no_mangle)]
pub extern "C" fn rocx_guarded(call: extern "C" fn(*mut c_void), data: *mut c_void) -> i32 {
    DEPTH.set(DEPTH.get() + 1);
    // SAFETY: The page and The guard: `js_guarded` calls `rocx_call(call, data)` inside its `try`,
    // with the two as given, and answers whether it threw.
    let ended = unsafe { js_guarded(call as usize, data as usize) };
    DEPTH.set(DEPTH.get() - 1);
    ended
}

#[unsafe(no_mangle)]
pub extern "C" fn rocx_guard_active() -> i32 {
    (DEPTH.get() > 0) as i32
}

#[unsafe(no_mangle)]
pub extern "C" fn rocx_guard_escape() -> ! {
    // SAFETY: The guard: rocx-engine's `abort` and `roc_crashed` call this only inside a guarded
    // call (`rocx_guard_active`), whose `try` catches the throw; the frames it skips hold nothing
    // to drop.
    unsafe { js_escape() }
}

/// JavaScript's side of a guard (`js_guarded`): runs `call(data)` inside its `try`.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_call(call: usize, data: usize) {
    // SAFETY: The page: `call` is the function `rocx_guarded` gave `js_guarded`, given back as it
    // was (engine.js's `guarded`), so it is that function's address.
    let call: extern "C" fn(*mut c_void) = unsafe { core::mem::transmute(call) };
    call(data as *mut c_void);
}

// ---- Text in and out ----

static SCRATCH: Global<RefCell<Vec<u8>>> = Global(RefCell::new(Vec::new()));
static RESULT: Global<RefCell<Vec<u8>>> = Global(RefCell::new(Vec::new()));

/// Room for `len` bytes from the page: where to write them.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_scratch(len: usize) -> *mut u8 {
    let mut scratch = SCRATCH.borrow_mut();
    scratch.clear();
    scratch.resize(len, 0);
    scratch.as_mut_ptr()
}

/// Room for the page's answer to a question the engine asked it (`js_stored`): the result buffer,
/// its length first.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_result_room(len: usize) -> *mut u8 {
    let mut result = RESULT.borrow_mut();
    result.clear();
    result.extend_from_slice(&(len as u32).to_le_bytes());
    result.resize(4 + len, 0);
    // SAFETY: the buffer was just made `4 + len` bytes long, so 4 is inside it (or its end, for 0).
    unsafe { result.as_mut_ptr().add(4) }
}

/// The last answer that had text (`rocx_describe`, `rocx_document_request`): its length (u32), then it.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_result() -> *const u8 {
    RESULT.borrow().as_ptr()
}

/// The fields the page answered a question with (`js_files`, `js_file`), in the result buffer.
#[cfg(feature = "files")]
fn result_fields() -> Vec<String> {
    split_fields(RESULT.borrow().get(4..).unwrap_or_default())
}

/// Files the page answered as name, type, size and URL each.
#[cfg(feature = "files")]
fn picked(fields: &[String]) -> Vec<Picked> {
    fields
        .as_chunks::<4>()
        .0
        .iter()
        .map(|file| Picked {
            name: file[0].clone(),
            kind: file[1].clone(),
            size: file[2].parse().unwrap_or(0),
            path: file[3].clone(),
        })
        .collect()
}

/// The scratch's fields, in order.
fn fields() -> Vec<String> {
    split_fields(&SCRATCH.borrow())
}

/// Fields as the page writes them: each a u32 byte length, then its UTF-8.
fn split_fields(bytes: &[u8]) -> Vec<String> {
    let mut out = Vec::new();
    let mut at = 0;
    while at + 4 <= bytes.len() {
        let len =
            u32::from_le_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]]) as usize;
        at += 4;
        let end = (at + len).min(bytes.len());
        out.push(String::from_utf8_lossy(&bytes[at..end]).into_owned());
        at = end;
    }
    out
}

/// Fields for the page, each its byte length (u32) then its UTF-8.
#[derive(Default)]
struct Out(Vec<u8>);

impl Out {
    fn str(&mut self, text: &str) -> &mut Self {
        self.0.extend_from_slice(&(text.len() as u32).to_le_bytes());
        self.0.extend_from_slice(text.as_bytes());
        self
    }
}

/// Sets the result (`rocx_result`): its length first.
fn set_result(bytes: &[u8]) -> u32 {
    let mut result = RESULT.borrow_mut();
    result.clear();
    result.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
    result.extend_from_slice(bytes);
    bytes.len() as u32
}

fn log(level: Level, text: &str) {
    let level = match level {
        Level::Debug => 0,
        Level::Info => 1,
        Level::Warn => 2,
        Level::Error => 3,
    };
    // SAFETY: The page: `js_log` reads the text, a live slice, during the call.
    unsafe { js_log(level, text.as_ptr(), text.len()) }
}

// ---- The page, as the engine's platform ----

struct Page;

impl Platform for Page {
    fn ops(&self) -> bool {
        true
    }
    /// The browser does what follows an event's handlers itself (a link's navigation, a form's
    /// submit), asking the engine where the app has a say (`rocx_link`, `rocx_submit`).
    fn defaults(&self) -> bool {
        false
    }
    /// What a navigation can't render in place is loaded.
    fn loads_documents(&self) -> bool {
        true
    }
    fn epoch_ms(&self) -> u64 {
        // SAFETY: The page: a number, from nothing.
        unsafe { js_epoch() as u64 }
    }
    fn epoch_nanos(&self) -> u64 {
        // SAFETY: The page: a number, from nothing.
        (unsafe { js_epoch_precise() } * 1_000_000.0) as u64
    }
    fn now(&self) -> f64 {
        // SAFETY: The page: a number, from nothing.
        unsafe { js_now() }
    }
    fn random(&self) -> u64 {
        // SAFETY: The page: a number, from nothing.
        unsafe { js_random() }
    }
    fn log(&self, level: Level, text: &str) {
        log(level, text);
    }
    fn fault(&self, fault: Fault, why: &str) {
        let kind = match fault {
            Fault::Crash => 0,
            Fault::Error => 1,
        };
        // SAFETY: The page: `js_fault` reads why, a live slice, during the call.
        unsafe { js_fault(kind, why.as_ptr(), why.len()) }
    }
    fn request(&self, request: Request) {
        let mut out = Out::default();
        out.str(&request.method).str(&request.url).str(&request.body).str(if request.retry {
            "1"
        } else {
            ""
        });
        for (name, value) in &request.headers {
            out.str(name).str(value);
        }
        // SAFETY: The page: `js_request` reads the fields, a live slice, during the call.
        unsafe { js_request(request.id as f64, out.0.as_ptr(), out.0.len()) }
    }
    #[cfg(feature = "live")]
    fn stream(&self, id: u64, url: &str, headers: &[(String, String)]) {
        let mut out = Out::default();
        out.str(url);
        for (name, value) in headers {
            out.str(name).str(value);
        }
        // SAFETY: The page: `js_stream` reads the fields, a live slice, during the call.
        unsafe { js_stream(id as f64, out.0.as_ptr(), out.0.len()) }
    }
    #[cfg(feature = "live")]
    fn stop_stream(&self, id: u64) {
        // SAFETY: The page: a number alone.
        unsafe { js_stop_stream(id as f64) }
    }
    fn timer(&self, id: u64, ms: u64, repeat: bool) {
        // SAFETY: The page: numbers alone.
        unsafe { js_timer(id as f64, ms as f64, repeat as u32) }
    }
    fn clear_timer(&self, id: u64) {
        // SAFETY: The page: a number alone.
        unsafe { js_clear_timer(id as f64) }
    }
    fn idle(&self, id: u64) {
        // SAFETY: The page: a number alone.
        unsafe { js_idle(id as f64) }
    }
    fn call(&self, name: &str, arg: &str) -> bool {
        let mut out = Out::default();
        out.str(name).str(arg);
        // SAFETY: The page: `js_call` reads the fields, a live slice, during the call.
        unsafe { js_call(out.0.as_ptr(), out.0.len()) != 0 }
    }
    fn ask(&self, name: &str, arg: &str) -> Option<String> {
        let mut out = Out::default();
        out.str(name).str(arg);
        // SAFETY: The page: `js_ask` reads the fields, a live slice, and writes its answer through
        // `rocx_result_room`, during the call.
        let found = unsafe { js_ask(out.0.as_ptr(), out.0.len()) };
        if found == 0 {
            return None;
        }
        let result = RESULT.borrow();
        Some(String::from_utf8_lossy(result.get(4..).unwrap_or_default()).into_owned())
    }
    fn open(&self, url: &str) -> bool {
        // SAFETY: The page: `js_open` reads the URL, a live slice, during the call.
        unsafe { js_open(url.as_ptr(), url.len()) != 0 }
    }
    // `<Lazy>`'s parts (D-254) alone (the `lazy` feature): without it, the trait's default (in at
    // once), and the import and the page side's code for it go.
    #[cfg(feature = "lazy")]
    fn part(&self, request: u64, name: &str) -> bool {
        // SAFETY: The page: `js_part` reads the name, a live slice, during the call.
        unsafe { js_part(request as f64, name.as_ptr(), name.len()) != 0 }
    }
    // Navigating in place's alone (the `nav` feature): without it, the trait's defaults, and their
    // imports and the page side's code for them go.
    #[cfg(feature = "nav")]
    fn page_transition(&self) {
        // SAFETY: The page: no arguments.
        unsafe { js_page_transition() }
    }
    #[cfg(feature = "nav")]
    fn navigated(&self) {
        // SAFETY: The page: no arguments.
        unsafe { js_navigated() }
    }
    #[cfg(feature = "nav")]
    fn history(&self, change: History<'_>) {
        // Outside the engine's borrow: the entry the history is on now.
        let index = engine::with(|engine| engine.nav.index) as u32;
        let (kind, href) = match change {
            History::Push(href) => (0, href),
            History::Replace(href) => (1, href),
            History::Back => (2, ""),
        };
        // SAFETY: The page: `js_history` reads the address, a live slice, during the call.
        unsafe { js_history(kind, index, href.as_ptr(), href.len()) }
    }
    #[cfg(feature = "nav")]
    fn scroll(&self) -> (f32, f32) {
        let mut floats = [0.0f32; 2];
        // SAFETY: The page: `js_scroll` writes two f32s at `into`, this array, during the call.
        unsafe { js_scroll(floats.as_mut_ptr()) };
        (floats[0], floats[1])
    }
    fn focus(&self, node: NodeId) -> bool {
        // SAFETY: The page: a number alone.
        unsafe { js_focus(node as u32) != 0 }
    }
    // The tab's id, live updates' alone (the `live` feature).
    #[cfg(feature = "live")]
    fn stored(&self, key: &str) -> Option<String> {
        // SAFETY: The page: `js_stored` reads the key, a live slice, and writes its answer through
        // `rocx_result_room`, during the call.
        let found = unsafe { js_stored(key.as_ptr(), key.len()) };
        if found == 0 {
            return None;
        }
        let result = RESULT.borrow();
        Some(String::from_utf8_lossy(result.get(4..).unwrap_or_default()).into_owned())
    }
    #[cfg(feature = "live")]
    fn store(&self, key: &str, value: Option<&str>) {
        let mut out = Out::default();
        out.str(key).str(value.unwrap_or(""));
        // SAFETY: The page: `js_store` reads the fields, a live slice, during the call.
        unsafe { js_store(out.0.as_ptr(), out.0.len(), value.is_none() as u32) }
    }
    #[cfg(feature = "forms")]
    fn reset_form(&self, form: NodeId) {
        // SAFETY: The page: a number alone.
        unsafe { js_reset(form as u32) }
    }
    /// A file input's files, as the page keeps them: each by its `blob:` URL (`path`), which a
    /// form's body names and the page puts the bytes in place of as it sends it.
    #[cfg(feature = "files")]
    fn files(&self, node: NodeId) -> Vec<Picked> {
        // SAFETY: The page: a number; its answer comes through `rocx_result_room`, during the call.
        if unsafe { js_files(node as u32) } == 0 {
            return Vec::new();
        }
        picked(&result_fields())
    }
    /// The file a handler was given by its `blob:` URL, while the page keeps it.
    #[cfg(feature = "files")]
    fn file(&self, url: &str) -> Option<Picked> {
        // SAFETY: The page: `js_file` reads the URL, a live slice, and answers through
        // `rocx_result_room`, during the call.
        if unsafe { js_file(url.as_ptr(), url.len()) } == 0 {
            return None;
        }
        picked(&result_fields()).into_iter().next()
    }
    fn reveal(&self, node: NodeId) -> bool {
        // SAFETY: The page: a number alone.
        unsafe { js_reveal(node as u32) != 0 }
    }
    fn measure(&self, node: NodeId) -> Option<[f32; 4]> {
        let mut floats = [0.0f32; 4];
        // SAFETY: The page: `js_measure` writes four f32s at `into`, this array, during the call.
        (unsafe { js_measure(node as u32, floats.as_mut_ptr()) } != 0).then_some(floats)
    }
}

// ---- Starting ----

/// Whether the batch being made is the first, which hydrating doesn't apply (its nodes are the
/// server's, claimed: `rocx_describe`).
static CLAIMING: Global<Cell<bool>> = Global(Cell::new(false));

/// Whether the batch being made is the first since the app started.
static FIRST: Global<Cell<bool>> = Global(Cell::new(false));

/// Starts the app, with the scratch's fields: the origin, the path, the answers the document
/// carries (its `rocx-answers` script's JSON: `[[name, input, answer]]`), its flash (its
/// `rocx-flash` script's JSON, or nothing), which of the app's pages the document is (its
/// bootstrap's `data-page`, D-226, or nothing). `claim` (1): the document is the server's, and the
/// first batch's nodes are claimed from it (`rocx_describe`) rather than made.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_start(claim: u32) {
    linked_in();
    let mut given = fields().into_iter();
    let origin = given.next().unwrap_or_default();
    let path = given.next().unwrap_or_else(|| "/".into());
    let answers = given
        .next()
        .and_then(|text| json::parse(&text))
        .and_then(Value::into_array)
        .map(|list| {
            list.into_iter()
                .filter_map(|each| {
                    let each = each.into_array()?;
                    let (name, input, answer) =
                        (each.first()?.as_str()?, each.get(1)?.as_str()?, each.get(2)?.as_str()?);
                    Some((format!("{name}\n{input}"), answer.to_string()))
                })
                .collect()
        })
        .unwrap_or_default();
    let flash = given
        .next()
        .filter(|text| !text.is_empty())
        .and_then(|text| json::parse(&text))
        .and_then(|value| value.as_str().map(str::to_string));
    let page = given.next().and_then(|text| text.parse().ok()).and_then(engine::page_named);
    engine::init(Rc::new(Page), origin, path.clone());
    engine::with(|engine| engine.nav.page = page);
    // Hydrating: the effects' applies wait until the page is the engine's (`rocx_hydrated`), and
    // the first render's text holes are between the `x` comments the server wrote, for the page to
    // claim (`Engine::claiming`).
    engine::with(|engine| {
        engine.holding_effects = claim == 1;
        engine.claiming = claim == 1;
    });
    // 2: rendering as the server would, in Node (`renderToString`): <NoHydration>'s children built.
    engine::render_regions(claim == 2);
    CLAIMING.set(claim == 1);
    FIRST.set(true);
    nav::start_here(&path, answers, flash);
    pump();
    engine::with(|engine| engine.claiming = false);
    CLAIMING.set(false);
    FIRST.set(false);
}

/// Templates refused from now on: rows are built node by
/// node, as an element is (the tests compare the two, D-084).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_refuse_templates() {
    if engine::started() {
        engine::refuse_templates();
    }
}

// ---- A page rendered as the server does (the `render` feature: the tests' renderer in Node) ----

/// The platform of a page rendered as the server does: its reads answered from the answers the
/// server gave them (a page's answers script's: `GET <url>`, input, `{"status":…,"body":…}`); any
/// other a failure, as the server platform answers a read it has no route for. The clock and the
/// log are the page's.
#[cfg(feature = "render")]
struct Rendering {
    answers: Vec<(String, String, String)>,
    request: String,
}

#[cfg(feature = "render")]
impl Platform for Rendering {
    fn epoch_ms(&self) -> u64 {
        // SAFETY: The page: a number, from nothing.
        unsafe { js_epoch() as u64 }
    }
    fn now(&self) -> f64 {
        // SAFETY: The page: a number, from nothing.
        unsafe { js_now() }
    }
    fn random(&self) -> u64 {
        // SAFETY: The page: a number, from nothing.
        unsafe { js_random() }
    }
    fn log(&self, level: Level, text: &str) {
        log(level, text)
    }
    fn request(&self, _request: Request) {}
    fn stream(&self, _id: u64, _url: &str, _headers: &[(String, String)]) {}
    fn stop_stream(&self, _id: u64) {}
    fn timer(&self, _id: u64, _ms: u64, _repeat: bool) {}
    fn clear_timer(&self, _id: u64) {}
    fn read(&self, url: &str) -> Result<rocx_engine::platform::Read, String> {
        let label = format!("GET {url}");
        let Some((_, _, answer)) =
            self.answers.iter().find(|(name, input, _)| *name == label && input.is_empty())
        else {
            return Err(format!("599: GET {url} wasn't answered as the server rendered the page"));
        };
        let answer = json::parse(answer).unwrap_or_default();
        let status = answer.get("status").and_then(Value::as_u64).unwrap_or(200) as u16;
        let text = answer.get("body").and_then(Value::as_str).unwrap_or("").to_string();
        Ok(rocx_engine::platform::Read { status, text, redirect: None })
    }
    fn asked(&self) -> String {
        self.request.clone()
    }
}

/// Whether markup is a whole document (`<html>` after any comments and a doctype): one is written
/// as the server answers a page, anything else between `<!--app-->` and `<!--/app-->` (a component
/// app, hydrated in a container).
#[cfg(feature = "render")]
fn is_document(markup: &str) -> bool {
    let mut rest = markup.trim_start();
    loop {
        if let Some(after) = rest.strip_prefix("<!--") {
            let Some(end) = after.find("-->") else { return false };
            rest = after[end + 3..].trim_start();
        } else if rest.len() >= 9 && rest[..9].eq_ignore_ascii_case("<!doctype") {
            let Some(end) = rest.find('>') else { return false };
            rest = rest[end + 1..].trim_start();
        } else {
            break;
        }
    }
    rest.len() >= 6
        && rest[..5].eq_ignore_ascii_case("<html")
        && matches!(rest.as_bytes()[5], b' ' | b'\t' | b'\n' | b'\r' | b'\x0c' | b'>')
}

/// Renders a page as the server does (the engine's server mode, `rocx_engine::server`), with the
/// scratch's fields: its path (and query), the request `request!` gives (`GET <path>`, headers'
/// lines, an empty line, the body), the answers its reads get (a page's answers script's JSON), the
/// plugins' scripts (tags, written), D-148's version of the page's files ("" for none), which of
/// the app's pages it is, for a root that asks (D-226's number, "" for none), the chunks the page
/// loads as its document says them ("-" where it says none: the wasm is one file), and the split's
/// manifest, its lines with a newline between ("-" for none: a server's half, which writes the
/// chunks of the page its root said, as the server does from `rocx/pages.txt`), and the name of the
/// engine's wasm the server's document asks for early ("" for none). The result's
/// fields (`rocx_result`): what came of it (`page`: a document; `app`: a component app's markup
/// between `<!--app-->` and `<!--/app-->`; `redirect`: its status and headers; `failed`: why), then
/// the HTML (or the redirect's headers, or why), the answers the page noted (JSON), the status the
/// page said ("" for none), the names refused (D-079, one a line).
#[cfg(feature = "render")]
#[unsafe(no_mangle)]
pub extern "C" fn rocx_render() -> u32 {
    linked_in();
    let mut given = fields().into_iter();
    let path = given.next().unwrap_or_else(|| "/".into());
    let request = given.next().unwrap_or_default();
    let answers = given
        .next()
        .and_then(|text| json::parse(&text))
        .and_then(Value::into_array)
        .map(|list| {
            list.into_iter()
                .filter_map(|each| each.into_strings())
                .filter(|each| each.len() == 3)
                .map(|each| (each[0].clone(), each[1].clone(), each[2].clone()))
                .collect()
        })
        .unwrap_or_default();
    let scripts = given.next().unwrap_or_default();
    let version = given.next().filter(|version| !version.is_empty());
    let named = given.next().and_then(|text| text.parse().ok()).and_then(engine::page_named);
    // The chunks the server's document said this page loads (D-226), "-" for a wasm that is one
    // file: written on the bootstrap again. Or the manifest, for a server's half.
    let chunks = given.next().filter(|chunks| chunks != "-");
    let manifest: Option<Vec<String>> = given
        .next()
        .filter(|manifest| manifest != "-")
        .map(|manifest| manifest.split('\n').map(String::from).collect());
    // The engine's wasm the server's document asks for early, "" for none.
    let engine_wasm = given.next().filter(|name| !name.is_empty());
    let platform = Rc::new(Rendering { answers, request });
    let mut out = Out::default();
    match rocx_engine::server::render_markup(platform, path, core::ptr::null_mut(), named) {
        Err(why) => {
            out.str("failed").str(&why).str("[]").str("").str("");
        }
        Ok(Err((redirect, refused))) => {
            out.str("redirect")
                .str(&redirect.headers)
                .str("[]")
                .str(&format!("{}", redirect.status))
                .str(&refused.join("\n"));
        }
        Ok(Ok(made)) => {
            let mut recorded = String::from("[");
            for (at, answer) in made.notes.recorded.iter().enumerate() {
                if at > 0 {
                    recorded.push(',');
                }
                recorded.push('[');
                for (index, part) in answer.iter().enumerate() {
                    if index > 0 {
                        recorded.push(',');
                    }
                    json::quote(part, &mut recorded);
                }
                recorded.push(']');
            }
            recorded.push(']');
            let status = made.notes.status.map(|status| format!("{status}")).unwrap_or_default();
            let (outcome, html) = if is_document(&made.markup) {
                let around = rocx_engine::server::Around {
                    scripts: &scripts,
                    version: version.as_deref(),
                    engine: engine_wasm.as_deref(),
                    // One or the other: engine.js's `renderToString` refuses both.
                    chunks: match (&chunks, &manifest) {
                        (Some(chunks), _) => rocx_engine::server::Chunks::Given(chunks),
                        (None, Some(lines)) => rocx_engine::server::Chunks::Manifest(lines),
                        (None, None) => rocx_engine::server::Chunks::Whole,
                    },
                };
                ("page", rocx_engine::server::document_of(&made, &around))
            } else {
                ("app", format!("<!--app-->{}<!--/app-->", made.markup))
            };
            out.str(outcome).str(&html).str(&recorded).str(&status).str(&made.refused.join("\n"));
        }
    }
    set_result(&out.0)
}

/// The key of the row whose range opens with the engine's comment `node` (the result: the key; 0
/// when it opens no row), for an observer's row events.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_row_key(node: u32) -> u32 {
    if !engine::started() {
        return 0;
    }
    match engine::with(|engine| engine.row_key(node as usize)) {
        Some(key) => {
            let mut out = Out::default();
            out.str(&key);
            set_result(&out.0)
        }
        None => 0,
    }
}

/// Which of an `<img enhanced:src>`'s server-written attributes (rocx-engine's `ENHANCED`:
/// `srcset`, `sizes`, `width`, `height`, as bits) the element `node`'s markup doesn't write; 0 when it
/// isn't one (D-125): engine.js's `enhancedFrom`, after a navigation in place.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_enhanced(node: u32) -> u32 {
    if !engine::started() {
        return 0;
    }
    engine::with(|engine| engine.enhanced_of(node as usize)) as u32
}

/// The first wait after the channels' stream drops, in ms, for the tests.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_live_wait(ms: u32) {
    if engine::started() {
        engine::with(|engine| live::set_first_wait(engine, ms as u64));
    }
}

/// The submissions' states by their endpoint's URL, and whether a navigation is on its way, for the
/// tests: the result's fields, "1" or "0", then each URL and its states joined by commas.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_pending() -> u32 {
    if !engine::started() {
        return 0;
    }
    let (navigating, states) =
        engine::with(|engine| (engine.nav.navigating(), engine.submission_states()));
    let mut out = Out::default();
    out.str(if navigating { "1" } else { "0" });
    for (url, list) in states {
        let names: Vec<&str> = list.iter().map(|state| state.name()).collect();
        out.str(&url).str(&names.join(","));
    }
    set_result(&out.0)
}

/// What the engine has done and holds, for the tests (engine.js's `stats.runs`, `stats.aborts`,
/// `stats.selections`, `kept.size`, `timers.size`, `leaving.size`, `leaveListeners.size`): seven
/// numbers, as fields.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_counts() -> u32 {
    if !engine::started() {
        return 0;
    }
    // What is held once the garbage left for later is swept (a list emptied in one go).
    engine::sweep_garbage();
    let (counts, kept, timers, leaving, listeners) = engine::with(|engine| {
        (
            engine.counts,
            engine.kept_count(),
            engine.timer_count(),
            engine.leaving.len(),
            engine.nav.listeners.len(),
        )
    });
    let mut out = Out::default();
    for number in [
        counts.runs, counts.aborts, counts.selections, kept as u64, timers as u64, leaving as u64,
        listeners as u64,
    ] {
        out.str(&format!("{number}"));
    }
    set_result(&out.0)
}

/// The page is the engine's (hydrated: its nodes claimed): the effects held since it started run, in
/// a flush of their own, and their batch is applied (Solid's effects run after hydrating).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_hydrated() {
    if !engine::started() {
        return;
    }
    engine::hydrated();
    pump();
}

/// The engine's document, for the page to claim the server's nodes for (hydrating) or to make
/// (rendering `<body>` again): each tree from its root, a node at a time, depth first, then the
/// trees not on the page (kept for later), as items and their strings (`ops`' format):
///
/// ```text
/// trees (u32), then each node: kind (u8) id (u32), then
///   1 element: tag, attributes (u32), each name, flag (u8: 1 bare), value; children (u32)
///   2 text: data   3 comment: label   4 fragment: children (u32)
/// ```
///
/// Its length is the result (`rocx_result`: the items' length (u32), the items, then the strings).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_describe() -> u32 {
    // Nothing left for later is a tree of its own (`Dom::clear_inside`).
    engine::sweep_garbage();
    let (items, texts) = engine::with(|engine| {
        let dom = &engine.dom;
        let mut items: Vec<u8> = Vec::new();
        let mut texts: Vec<u8> = Vec::new();
        let str = |items: &mut Vec<u8>, texts: &mut Vec<u8>, text: &str| {
            let units = if text.is_ascii() { text.len() } else { text.encode_utf16().count() };
            items.extend_from_slice(&(units as u32).to_le_bytes());
            texts.extend_from_slice(text.as_bytes());
        };
        let mut roots = vec![dom.root];
        for (id, node) in dom.nodes.iter().enumerate() {
            if id != dom.root && node.parent().is_none() && !dom.is_gone(id) {
                roots.push(id);
            }
        }
        items.extend_from_slice(&(roots.len() as u32).to_le_bytes());
        for root in roots {
            let mut stack = vec![root];
            while let Some(node) = stack.pop() {
                let children: Vec<NodeId> = dom.children(node).collect();
                match &dom.nodes[node].kind {
                    Kind::Element { tag, .. } => {
                        items.push(1);
                        items.extend_from_slice(&(node as u32).to_le_bytes());
                        str(&mut items, &mut texts, tag);
                        let attributes = dom.attributes(node);
                        items.extend_from_slice(&(attributes.len() as u32).to_le_bytes());
                        for (name, value) in &attributes {
                            str(&mut items, &mut texts, name);
                            items.push(value.is_none() as u8);
                            str(&mut items, &mut texts, value.as_deref().unwrap_or(""));
                        }
                        items.extend_from_slice(&(children.len() as u32).to_le_bytes());
                    }
                    Kind::Text(data) => {
                        items.push(2);
                        items.extend_from_slice(&(node as u32).to_le_bytes());
                        str(&mut items, &mut texts, data);
                    }
                    Kind::Comment(label) => {
                        items.push(3);
                        items.extend_from_slice(&(node as u32).to_le_bytes());
                        str(&mut items, &mut texts, label);
                    }
                    Kind::Fragment => {
                        items.push(4);
                        items.extend_from_slice(&(node as u32).to_le_bytes());
                        items.extend_from_slice(&(children.len() as u32).to_le_bytes());
                    }
                }
                stack.extend(children.into_iter().rev());
            }
        }
        (items, texts)
    });
    let mut all = Vec::with_capacity(4 + items.len() + texts.len());
    all.extend_from_slice(&(items.len() as u32).to_le_bytes());
    all.extend_from_slice(&items);
    all.extend_from_slice(&texts);
    set_result(&all)
}

// ---- Events ----

/// An event on the engine's node `node` (the scratch: its name, its value), as the DOM has it: from
/// that node up (`bubbles` 1), or on it alone. Then a flush, and its batch. Whether a handler took
/// what the browser would do (`.prevent`, a key's handler, a submit's): 1, and the page prevents it.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_event(node: u32, bubbles: u32) -> u32 {
    if !engine::started() {
        return 0;
    }
    let given = fields();
    let (name, value) = (
        given.first().map(String::as_str).unwrap_or(""),
        given.get(1).map(String::as_str).unwrap_or(""),
    );
    // After the name and value, what `.files` and `.data` handlers are given (`(".files", JSON)`).
    let carried: Vec<(String, String)> = given
        .get(2..)
        .unwrap_or_default()
        .as_chunks::<2>()
        .0
        .iter()
        .map(|pair| (pair[0].clone(), pair[1].clone()))
        .collect();
    let prevented = if bubbles != 0 {
        engine::dispatch_given(node as usize, name, value, carried)
    } else {
        engine::fire(node as usize, name, value);
        false
    };
    pump();
    prevented as u32
}

/// Whether the engine's node `node` has a handler for the event the scratch names (a drag's zone: a
/// drop target, an element whose dragenter and dragleave are its own; one that starts drags).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_listens(node: u32) -> u32 {
    if !engine::started() {
        return 0;
    }
    let name = fields().into_iter().next().unwrap_or_default();
    engine::with(|engine| engine.listens(node as usize, &name)) as u32
}

/// What a drag of the engine's node carries and shows (`drag:data`, `drag:image`): the result's two
/// fields, its data (`[[type, value], …]` as JSON, "" for none) and its image (an element's id, ""
/// for none); 0 when it has neither.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_drag_of(node: u32) -> u32 {
    if !engine::DRAG || !engine::started() {
        return 0;
    }
    let Some(own) = engine::with(|engine| engine.drags.get(&(node as usize)).cloned()) else {
        return 0;
    };
    let mut out = Out::default();
    out.str(&own.data).str(&own.image);
    set_result(&out.0)
}

/// What a field holds now (the scratch: its value; a checkbox's or radio's `true` or `false`), as
/// the browser has it: what the engine sends of a form (before a submit, the page tells it each).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_value(node: u32) {
    if !engine::started() {
        return;
    }
    let value = fields().into_iter().next().unwrap_or_default();
    engine::with(|engine| {
        engine.dom.name_node(node as usize);
        engine.values.insert(node as usize, value);
    });
}

/// A form's `submit` (its button: `submitter`, its node + 1, or 0): its handlers, then sent by the
/// engine (an endpoint's submission, a GET in place). 1: the browser's own submit is stopped; 0: the
/// browser sends it (a document's post, a form that reloads).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_submit(form: u32, submitter: u32) -> u32 {
    if !engine::started() {
        return 0;
    }
    let submitter = submitter.checked_sub(1).map(|node| node as usize);
    let taken = engine::submit_event(form as usize, submitter);
    pump();
    taken as u32
}

/// A click on a link the page's handlers left alone (the scratch: its `href`; `replace` and
/// `noscroll` its attributes): 1 when it is one of the app's pages, navigated to in place (the
/// browser's navigation is stopped); 0 for anything the browser loads itself.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_link(replace: u32, noscroll: u32) -> u32 {
    if !engine::started() {
        return 0;
    }
    let href = fields().into_iter().next().unwrap_or_default();
    let taken = nav::link(&href, replace != 0, noscroll != 0);
    pump();
    taken as u32
}

/// `Router.navigate!` from the page (the scratch: where to; `replace`, `scroll`): navigated to as a
/// link is, in place if it is one of the app's pages, else loaded by the browser (`Platform::open`).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_navigate(replace: u32, scroll: u32) {
    if !engine::started() {
        return;
    }
    let to = fields().into_iter().next().unwrap_or_default();
    // A page's script navigating: its own loop to bound, not the app's (D-238).
    nav::asked_by_visitor();
    nav::navigate(
        &to,
        nav::Options { replace: replace != 0, scroll: scroll != 0, ..nav::Options::default() },
    );
    pump();
}

/// The visitor pressed a pointer or a key (a trusted `pointerdown` or `keydown`): a navigation the
/// app starts after it is theirs, not a loop's (`nav::asked_by_visitor`, D-238).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_visitor() {
    if engine::started() {
        nav::asked_by_visitor();
    }
}

/// The browser made an entry for a place on this page (the scratch: its hash, without `#`), the
/// page scrolled to `x`, `y` as it left the entry before: the app's history gets it too
/// (`nav::hashed`). The entry's index, for the browser's entry to carry.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_hashed(x: i32, y: i32) -> u32 {
    if !engine::started() {
        return 0;
    }
    let hash = fields().into_iter().next().unwrap_or_default();
    nav::hashed(&hash, (x as f32, y as f32)) as u32
}

/// The browser's back or forward to an entry the app has no index for (the scratch: its address):
/// the page there, in place (`nav::unknown_entry`). 1 when the engine took it.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_unknown_entry() -> u32 {
    if !engine::started() {
        return 0;
    }
    let href = fields().into_iter().next().unwrap_or_default();
    let taken = nav::unknown_entry(&href);
    pump();
    taken as u32
}

/// The browser's back or forward, to the app's history entry `index`: 1 when it is navigated to
/// (or is where the app is); 0 when its leave listeners stopped it (the page goes back where it was).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_popped(index: u32) -> u32 {
    if !engine::started() {
        return 1;
    }
    let went = nav::popped(index as usize);
    pump();
    went as u32
}

/// The browser's `beforeunload`: 1 when a leave listener would stop a load now (the browser asks
/// first), each asked as a handler whose writes are let go of.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_would_stop() -> u32 {
    if !engine::started() {
        return 0;
    }
    nav::would_stop() as u32
}

/// A page to prefetch (the scratch: a link's `href`): its document's address and headers as a
/// navigation asks for them (the result's fields: the address, then each header's name and value),
/// or nothing (0) when it isn't one of the app's pages.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_document_request() -> u32 {
    let href = fields().into_iter().next().unwrap_or_default();
    if !engine::started() || !nav::is_ours(&href) {
        return 0;
    }
    let Some((url, headers)) = nav::document_request(&href) else { return 0 };
    let mut out = Out::default();
    out.str(&url);
    for (name, value) in &headers {
        out.str(name).str(value);
    }
    set_result(&out.0)
}

// ---- What the page did ----

/// A request's answer (the scratch: the address it ended at, its headers as `name: value` lines, its
/// body).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_answered(id: f64, status: u32, redirected: u32) {
    let mut given = fields().into_iter();
    let url = given.next().unwrap_or_default();
    let headers = given.next().unwrap_or_default();
    let body = given.next().unwrap_or_default();
    let headers = headers
        .lines()
        .filter_map(|line| {
            line.split_once(": ")
                .map(|(name, value)| (name.to_ascii_lowercase(), value.to_string()))
        })
        .collect();
    engine::answered(
        id as u64,
        Ok(Answered { status: status as u16, headers, body, url, redirected: redirected != 0 }),
    );
    pump();
}

/// A request that couldn't be made (the scratch: why).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_failed(id: f64) {
    let why = fields().into_iter().next().unwrap_or_default();
    engine::answered(id as u64, Err(why));
    pump();
}

/// A stream's news: opened (0: its status, whether it is server-sent events, the scratch its body
/// if it isn't), an event (1: the scratch its name and data), closed (2: the scratch why, if it
/// failed).
#[unsafe(no_mangle)]
pub extern "C" fn rocx_heard(id: f64, kind: u32, status: u32, events: u32) {
    let mut given = fields().into_iter();
    let heard = match kind {
        0 => Heard::Opened {
            status: status as u16,
            events: events != 0,
            body: given.next().unwrap_or_default(),
        },
        1 => Heard::Event {
            name: given.next().unwrap_or_default(),
            data: given.next().unwrap_or_default(),
        },
        _ => Heard::Closed(given.next().filter(|why| !why.is_empty())),
    };
    live::heard(id as u64, heard);
    pump();
}

#[unsafe(no_mangle)]
pub extern "C" fn rocx_fired(id: f64) {
    engine::fired(id as u64);
    pump();
}

/// A frame of the display (`requestAnimationFrame`), at `now`: `on_frame!`'s handlers (D-183).
/// The elements named as running them (each one's component's first element) are the result's (u32
/// each), their count the answer.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_frame(now: f64) -> u32 {
    if !engine::FRAMES || !engine::started() {
        return 0;
    }
    let elements = engine::frame_elements();
    let (ran, _) = engine::frame(now);
    if ran {
        pump();
    } else {
        // Whether frames are still wanted is the batch's to say.
        send(Vec::new());
    }
    let bytes: Vec<u8> = elements.iter().flat_map(|node| (*node as u32).to_le_bytes()).collect();
    set_result(&bytes);
    elements.len() as u32
}

/// A leaving part's transitions are over: it is taken away.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_left(token: f64) {
    engine::left(token as u64);
    pump();
}

// ---- The batch ----

/// A flush, its requests sent, and its batch applied to the page: the document's ops, then what
/// else the page is to do.
/// Whether a leave listener would stop a load now (asked ahead, its writes dropped: `nav::would_stop`),
/// for the batch's `guard`: the page listens for `beforeunload` only then.
static WOULD_STOP: Global<Cell<bool>> = Global(Cell::new(false));

fn pump() {
    engine::flush();
    engine::with(nav::mark_links);
    engine::send_requests();
    WOULD_STOP.set(nav::would_stop());
    send(take_ops());
    // What the channels told their subscribers, and what was said (one post a flush): sent now, not
    // at the next event, with what telling them changed.
    live::reconcile();
    engine::flush();
    engine::send_requests();
    if engine::with(|engine| !engine.dom.ops.is_empty()) {
        engine::with(nav::mark_links);
        send(take_ops());
    }
}

/// The document's ops since the last batch: their length, their strings' length, them, their strings.
fn take_ops() -> Vec<u8> {
    engine::with(|engine| {
        let dom = &mut engine.dom;
        // The nodes the batch let go of: one FREE op, last.
        dom.flush_frees();
        let mut ops = Vec::with_capacity(8 + dom.ops.len() + dom.texts.len());
        ops.extend_from_slice(&(dom.ops.len() as u32).to_le_bytes());
        ops.extend_from_slice(&(dom.texts.len() as u32).to_le_bytes());
        ops.append(&mut dom.ops);
        ops.append(&mut dom.texts);
        // A big batch's room (a table of rows made) isn't kept for the small ones after it: what is
        // past `BATCH_ROOM` is let go of where it is (no copy), whole pages for whatever needs them
        // next, and the next big batch grows from there, not from nothing.
        dom.ops.shrink_to(BATCH_ROOM);
        dom.texts.shrink_to(BATCH_ROOM);
        ops
    })
}

/// The room the document's ops and their strings keep between batches, at most (`take_ops`).
const BATCH_ROOM: usize = 32 * 1024;

/// Sends a batch (its ops, or none), with what else the page is to do as JSON after them: the
/// events to listen for, the title, the head's elements, where to scroll, what plays a transition
/// in or out or glides, the calls of `Browser.call!` made meanwhile, and whether frames are wanted.
fn send(mut ops: Vec<u8>) {
    if ops.is_empty() {
        ops.extend_from_slice(&0u32.to_le_bytes());
        ops.extend_from_slice(&0u32.to_le_bytes());
    }
    let claiming = CLAIMING.get();
    let extras = engine::with(|engine| {
        let mut out = String::from("{");
        let mut first = true;
        let mut field = |out: &mut String, name: &str| {
            if !first {
                out.push(',');
            }
            first = false;
            json::quote(name, out);
            out.push(':');
        };
        if !engine.new_events.is_empty() {
            field(&mut out, "events");
            out.push('[');
            for (at, event) in core::mem::take(&mut engine.new_events).iter().enumerate() {
                if at > 0 {
                    out.push(',');
                }
                json::quote(event, &mut out);
            }
            out.push(']');
        }
        // Elements with an `on:viewport`, `on:inview` or `on:passing` handler, new since the last
        // batch, each with what it is watched for: the page watches them (`[[id,"viewport"],…]`).
        if !engine.new_views.is_empty() {
            field(&mut out, "views");
            out.push('[');
            for (at, (node, watch)) in core::mem::take(&mut engine.new_views).iter().enumerate() {
                if at > 0 {
                    out.push(',');
                }
                out.push_str(&format!("[{node},"));
                json::quote(watch.event(), &mut out);
                out.push(']');
            }
            out.push(']');
        }
        // Elements with an `on:<event>.point` handler: the page tells where the pointer is over them.
        if engine::POINT && !engine.new_points.is_empty() {
            field(&mut out, "points");
            out.push('[');
            for (at, (node, event)) in core::mem::take(&mut engine.new_points).iter().enumerate() {
                if at > 0 {
                    out.push(',');
                }
                out.push_str(&format!("[{node},"));
                json::quote(event, &mut out);
                out.push(']');
            }
            out.push(']');
        }
        field(&mut out, "title");
        match &engine.title {
            Some(title) => json::quote(title, &mut out),
            None => out.push_str("null"),
        }
        if let Some(heads) = engine::head_tags(engine) {
            field(&mut out, "heads");
            out.push('[');
            for (at, (key, markup)) in heads.iter().enumerate() {
                if at > 0 {
                    out.push(',');
                }
                out.push('[');
                json::quote(key, &mut out);
                out.push(',');
                json::quote(markup, &mut out);
                out.push(']');
            }
            out.push(']');
        }
        // The levels made anew for having read the location once (D-040 §4.3), for the observer.
        let remade = core::mem::take(&mut engine.remade);
        if !remade.is_empty() {
            field(&mut out, "remade");
            out.push('[');
            for (at, name) in remade.iter().enumerate() {
                if at > 0 {
                    out.push(',');
                }
                json::quote(name, &mut out);
            }
            out.push(']');
        }
        // Whether a leave listener would stop a load now (`use_before_leave!`, asked ahead with its
        // writes dropped as each batch is sent): the page listens for `beforeunload` only then.
        field(&mut out, "guard");
        out.push_str(if WOULD_STOP.get() { "true" } else { "false" });
        // In whole CSS pixels, as `scrollTo` takes them (and no float formatting in the wasm).
        if let Some((x, y)) = engine.nav.scroll_to.take() {
            field(&mut out, "scroll");
            out.push_str(&format!("[{},{}]", whole(x), whole(y)));
        }
        // Transitions in: each element's, once its part is on the page (not hydrating: the server's
        // page is shown as it is).
        let entering = core::mem::take(&mut engine.entering);
        if engine::MOTION && !claiming && !entering.is_empty() {
            let specs: Vec<(NodeId, String)> = entering
                .iter()
                .filter_map(|&node| {
                    Some((node, spec_json(engine.motions.get(&node)?.enter.as_ref()?)))
                })
                .collect();
            if !specs.is_empty() {
                field(&mut out, "enter");
                out.push('[');
                for (at, (node, spec)) in specs.iter().enumerate() {
                    if at > 0 {
                        out.push(',');
                    }
                    out.push_str(&format!("[{node},{spec}]"));
                }
                out.push(']');
            }
        }
        // What glides once this batch is applied: each element with a `transition:move` that is on
        // the page, measured before and after by the page (D-031), with the key it may be found by
        // in another list (none for what came with another page, D-295).
        let moved = engine::moved(engine);
        let first = FIRST.get();
        if engine::MOTION && ((moved.changed && !claiming) || first) {
            let gliding: Vec<(NodeId, String)> = engine
                .motions
                .iter()
                .filter_map(|(&node, own)| Some((node, spec_json(own.glide.as_ref()?))))
                .filter(|(node, _)| !engine.dom.is_gone(*node))
                .collect();
            if !gliding.is_empty() && !claiming {
                field(&mut out, "glide");
                out.push('[');
                for (at, (node, spec)) in gliding.iter().enumerate() {
                    if at > 0 {
                        out.push(',');
                    }
                    out.push_str(&format!("[{node},{spec},"));
                    match engine.keys.get(node).filter(|_| moved.pairs(engine, *node)) {
                        Some(key) => json::quote(key, &mut out),
                        None => out.push_str("null"),
                    }
                    out.push(']');
                }
                out.push(']');
            }
            // The elements that glide by a key (`key={…}`, D-031), for the page to find one in another
            // list next time: the one that left, by the one that came.
            field(&mut out, "keyed");
            out.push('[');
            let mut any = false;
            for (node, _) in &gliding {
                if let Some(key) = engine.keys.get(node) {
                    if any {
                        out.push(',');
                    }
                    any = true;
                    out.push_str(&format!("[{node},"));
                    json::quote(key, &mut out);
                    out.push(']');
                }
            }
            out.push(']');
        }
        out.push('}');
        out
    });
    // Parts on their way out: each element's transition out, played; the part taken away once all
    // are over (`rocx_left`).
    let leaving = if engine::MOTION { engine::leaving_now() } else { Vec::new() };
    let mut extras = extras;
    if !leaving.is_empty() {
        let parts: Vec<String> = leaving
            .iter()
            .map(|(token, outs)| {
                let outs: Vec<String> = engine::with(|engine| {
                    outs.iter()
                        .filter_map(|&node| {
                            Some(format!(
                                "[{node},{}]",
                                spec_json(engine.motions.get(&node)?.leave.as_ref()?)
                            ))
                        })
                        .collect()
                });
                format!("[{token},[{}]]", outs.join(","))
            })
            .collect();
        extras.pop();
        if extras.len() > 1 {
            extras.push(',');
        }
        extras.push_str(&format!("\"leave\":[{}]}}", parts.join(",")));
    }
    if engine::wants_frames() {
        extras.pop();
        if extras.len() > 1 {
            extras.push(',');
        }
        extras.push_str("\"frames\":true}");
    }
    engine::with(|engine| engine.dom.recycle());
    ops.extend_from_slice(extras.as_bytes());
    // SAFETY: The page: `js_apply` reads the batch, a live slice, during the call.
    unsafe { js_apply(ops.as_ptr(), ops.len()) }
}

/// `x` to the nearest whole number (core has no `round` without std).
fn whole(x: f32) -> i64 {
    if x >= 0.0 { (x + 0.5) as i64 } else { (x - 0.5) as i64 }
}

/// A transition as the page plays it: its hidden style's declarations, its length, delay, easing and
/// origin.
fn spec_json(spec: &rocx_engine::engine::Spec) -> String {
    let mut out = String::from("{\"h\":[");
    for (at, (name, value)) in spec.declarations().iter().enumerate() {
        if at > 0 {
            out.push(',');
        }
        out.push('[');
        json::quote(name, &mut out);
        out.push(',');
        json::quote(value, &mut out);
        out.push(']');
    }
    out.push_str(&format!(
        "],\"ms\":{},\"delay\":{},\"easing\":",
        spec.ms as u64, spec.delay as u64
    ));
    json::quote(&spec.easing, &mut out);
    // Its transform's origin, if it says one (engine.js's `play` sets it on both keyframes).
    if !spec.origin.is_empty() {
        out.push_str(",\"origin\":");
        json::quote(&spec.origin, &mut out);
    }
    out.push('}');
    out
}

// ---- For the tests ----

/// How many allocations Roc holds now.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_live() -> f64 {
    engine::sweep_garbage();
    rocx_memory::live() as f64
}

#[unsafe(no_mangle)]
pub extern "C" fn rocx_allocations() -> f64 {
    rocx_memory::allocated() as f64
}

#[unsafe(no_mangle)]
pub extern "C" fn rocx_notes_kept() -> u32 {
    rocx_memory::notes_kept()
}

#[unsafe(no_mangle)]
pub extern "C" fn rocx_notes_room() -> u32 {
    rocx_memory::notes_room()
}

/// The app is in (web/engine.js's `beside`): the places of its `roc_mount` and `roc_run` in the table
/// its wasm shares with this one.
#[cfg(not(feature = "whole"))]
#[unsafe(no_mangle)]
pub extern "C" fn rocx_entries(mount: usize, run: usize) {
    rocx_engine::roc::set_entries(mount, run);
}

/// The app linked with this host into one wasm (`whole`: the playground's, which the compiler links in
/// the page), its entries taken as the page starts.
fn linked_in() {
    #[cfg(feature = "whole")]
    rocx_engine::roc::set_entries(
        rocx_engine::abi::roc_mount as *const () as usize,
        rocx_engine::abi::roc_run as *const () as usize,
    );
}
