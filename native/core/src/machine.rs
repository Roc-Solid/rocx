//! The app's Roc on a phone (D-267): a WebAssembly module, run by an interpreter (wasmi) under the
//! native engine. The app is what `rocx build --android` and `--ios` put in the app and what `rocx
//! dev --android` serves: its compiled Roc alone, `app.wasm`, as a browser has it (D-279). It runs over
//! this host's half of it, native/module (`HALF`), which has its memory, its table and its stack and
//! passes each hosted function on. The two are one module here.
//!
//! A call into Roc is a call into the module (`rocx_mount`, `rocx_run`); each hosted function comes
//! back as an import from `rocx`, written by native/bridge over the engine's (`imports`). A box
//! stays in the module's memory and the engine holds its address; a Str is copied across. What a
//! module gives is never trusted for memory's sake: every address is checked, and one that isn't
//! right ends the call as a trap does.
//!
//! Calls nest: Roc asks the engine for a memo, which runs Roc to compute it. The interpreter has one
//! store, which the innermost call holds: `NOW` is where that call has it while the engine runs.
//!
//! A call ends early by a hosted function (`roc::ending`: a read that waits, a failure), by Roc's
//! crash (`rocx.crashed`), or by a trap (the stack's end, no memory left): the interpreter unwinds
//! the module and answers an error, the stack pointer is put back, and the call's frame waits for
//! `reclaim`, as in the browser.
//!
//! # Safety
//!
//! **The store.** `NOW` holds the address of a `StoreContextMut` on the stack of `entered`, which
//! is suspended in the engine's call while it is there: it takes the address back out before it
//! returns, and `Module::with` takes it out while it uses it, so one reference to it is live at a
//! time. All of it is on one thread (`thread_local`).

use rocx_engine::abi::{self, RocErasedCallable as Callable, RocStr};
use rocx_engine::hosted as engine;
use rocx_engine::roc::{self, Abort, Machine, Unwound, given, taken};
use std::cell::{Cell, RefCell};
use std::ptr::NonNull;
use std::rc::Rc;
use wasmi::{
    AsContextMut, Caller, CompilationMode, Config, Engine, Global, Linker, Memory, Store,
    StoreContextMut, TypedFunc,
};

/// How deep Roc's calls may go, and how much the interpreter's stack may hold (bytes) for them:
/// about what a browser allows. wasmi's own limit is 1,000 calls, which a recursive function over a
/// long list passes. Roc's own stack, in the module's memory, is 1 MiB (web/platform/main.roc).
const DEEPEST: usize = 100_000;
const STACK: usize = 64 << 20;

/// What crosses beside a call's numbers, kept in the store.
#[derive(Default)]
struct Passed {
    memory: Option<Memory>,
    /// What `rocx_mount` or `rocx_run` answered, until the call returns.
    answer: Option<String>,
    /// What an import answered, until the module takes it (`rocx.take`).
    stash: Vec<u8>,
}

type Now = StoreContextMut<'static, Passed>;

/// native/module, linked into a wasm of its own (rocx-cli/Hosts.roc's `half!`): build.rs takes it in,
/// empty where cargo alone built this crate (its tests).
static HALF: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/half.wasm"));

thread_local! {
    static NOW: Cell<Option<NonNull<Now>>> = const { Cell::new(None) };
}

struct Module {
    store: RefCell<Store<Passed>>,
    memory: Memory,
    stack: Global,
    mount: TypedFunc<(), ()>,
    run: TypedFunc<u32, ()>,
    release: TypedFunc<u32, ()>,
    unwound: TypedFunc<(), u32>,
    reclaim: TypedFunc<u32, ()>,
}

/// Loads an app's module, for `start` or `restart` to run: in place of the last one, whose engine
/// must be gone (`restart` lets go of it first). Why not, when it isn't an app this host runs.
pub(crate) fn load(wasm: &[u8]) -> Result<(), String> {
    if HALF.is_empty() {
        return Err(
            "this host was built without its half of an app: rocx builds it (`rocx self-build \
                    --host phone`), then this host"
                .into(),
        );
    }
    let module =
        Module::load(HALF, wasm).map_err(|why| format!("the app's module didn't load: {why}"))?;
    roc::set_machine(Rc::new(module));
    Ok(())
}

/// What an app says it needs (its section `rocx.app`, split/src/app.rs): the memory's pages, the
/// table's places, and the places of `roc_mount` and `roc_run`, each a LEB128 number.
fn said(app: &wasmi::Module) -> Option<[u32; 4]> {
    let section = app.custom_sections().find(|section| section.name() == "rocx.app")?;
    let mut bytes = section.data().iter();
    let mut numbers = [0u32; 4];
    for number in &mut numbers {
        let mut shift = 0;
        loop {
            let byte = *bytes.next()?;
            *number |= u32::from(byte & 127).checked_shl(shift)?;
            shift += 7;
            if byte & 128 == 0 {
                break;
            }
        }
    }
    Some(numbers)
}

/// The app in, over `half`: its memory and table grown to what the app says it needs before
/// anything of `half`'s runs (its allocator takes the memory after what is there), then the app with
/// `half`'s exports, and its entries' places given to `half`.
fn beside(
    store: &mut Store<Passed>,
    linker: &mut Linker<Passed>,
    half: wasmi::Instance,
    memory: Memory,
    app: &wasmi::Module,
) -> Result<(), wasmi::Error> {
    let [pages, places, mount, run] = said(app).ok_or_else(|| {
        wasmi::Error::new("it isn't one this version of rocx runs: another version's built it")
    })?;
    let table = half
        .get_table(&*store, "__indirect_function_table")
        .ok_or_else(|| wasmi::Error::new("its half has no table"))?;
    let more = u64::from(pages).saturating_sub(memory.size(&*store));
    memory.grow(&mut *store, more)?;
    let more = u64::from(places).saturating_sub(table.size(&*store));
    table.grow(&mut *store, more, wasmi::Ref::Func(wasmi::Nullable::Null))?;
    let given: Vec<(String, wasmi::Extern)> = half
        .exports(&*store)
        .map(|export| (export.name().to_string(), export.into_extern()))
        .collect();
    for (name, item) in given {
        linker.define("env", &name, item)?;
    }
    linker.instantiate_and_start(&mut *store, app)?;
    half.get_typed_func::<(u32, u32), ()>(&*store, "rocx_entries")?.call(&mut *store, (mount, run))
}

impl Module {
    fn load(half: &[u8], app: &[u8]) -> Result<Module, wasmi::Error> {
        let mut config = Config::default();
        config
            // Each function made ready when it is first called: an app starts with few of its own.
            .compilation_mode(CompilationMode::Lazy)
            .set_max_recursion_depth(DEEPEST)
            .set_max_stack_height(STACK);
        let engine = Engine::new(&config);
        let app = wasmi::Module::new(&engine, app)?;
        let half = wasmi::Module::new(&engine, half)?;
        let mut linker = Linker::new(&engine);
        by_hand(&mut linker)?;
        imports::link(&mut linker)?;
        let mut store = Store::new(&engine, Passed::default());
        let instance = linker.instantiate_and_start(&mut store, &half)?;
        let missing = |what: &str| wasmi::Error::new(format!("it has no {what}"));
        let memory = instance.get_memory(&store, "memory").ok_or_else(|| missing("memory"))?;
        let stack = instance
            .get_global(&store, "__stack_pointer")
            .ok_or_else(|| missing("__stack_pointer"))?;
        store.data_mut().memory = Some(memory);
        beside(&mut store, &mut linker, instance, memory, &app)?;
        Ok(Module {
            memory,
            stack,
            mount: instance.get_typed_func(&store, "rocx_mount")?,
            run: instance.get_typed_func(&store, "rocx_run")?,
            release: instance.get_typed_func(&store, "rocx_release")?,
            unwound: instance.get_typed_func(&store, "rocx_unwound")?,
            reclaim: instance.get_typed_func(&store, "rocx_reclaim")?,
            store: RefCell::new(store),
        })
    }

    /// `f` with the store, as the innermost call has it, or, with none running, this one's own.
    fn with<R>(&self, f: impl FnOnce(&mut StoreContextMut<'_, Passed>) -> R) -> R {
        match NOW.take() {
            Some(mut now) => {
                // SAFETY: The store: `now` is `entered`'s, suspended below this call; it was just
                // taken out, so this is the one reference to it until it is put back.
                let answer = f(unsafe { now.as_mut() });
                NOW.set(Some(now));
                answer
            }
            None => f(&mut self.store.borrow_mut().as_context_mut()),
        }
    }

    /// A call into Roc: its answer, or why it ended and its frame.
    fn call(
        &self,
        call: impl FnOnce(&mut StoreContextMut<'_, Passed>) -> Result<(), wasmi::Error>,
    ) -> Result<String, (Abort, Unwound)> {
        self.with(|now| {
            let stack = self.stack.get(&*now);
            let trapped = match call(now) {
                Ok(()) => match now.data_mut().answer.take() {
                    Some(answer) => return Ok(answer),
                    None => "the module answered nothing".to_string(),
                },
                Err(why) => why.to_string(),
            };
            let why =
                roc::ended().unwrap_or_else(|| Abort::Crash(format!("Roc stopped: {trapped}")));
            let _ = self.stack.set(&mut *now, stack);
            // 0: a frame never freed, a leak and no more.
            let frame = self.unwound.call(&mut *now, ()).unwrap_or(0);
            Err((why, Unwound::new(frame)))
        })
    }

    /// A box's count of references, just before its address, and where it is; none for an address that is no box's.
    fn count(&self, now: &StoreContextMut<'_, Passed>, callable: Callable) -> Option<(usize, i32)> {
        let at = (callable as usize).checked_sub(4)?;
        let bytes = self.memory.data(now).get(at..at + 4)?;
        Some((at, i32::from_le_bytes(bytes.try_into().ok()?)))
    }

    fn recount(&self, now: &mut StoreContextMut<'_, Passed>, at: usize, count: i32) {
        self.memory.data_mut(now)[at..at + 4].copy_from_slice(&count.to_le_bytes());
    }

    /// A call that frees, which has nothing to answer: one that traps leaks, and is said.
    fn free(
        &self,
        now: &mut StoreContextMut<'_, Passed>,
        call: &TypedFunc<u32, ()>,
        given: u32,
        what: &str,
    ) {
        let stack = self.stack.get(&*now);
        if let Err(why) = call.call(&mut *now, given) {
            let _ = self.stack.set(&mut *now, stack);
            // What Roc's crash noted: this call's, which has ended.
            let _ = roc::ended();
            rocx_engine::log(rocx_engine::Level::Error, &format!("rocx native: {what}: {why}"));
        }
    }
}

impl Machine for Module {
    fn mount(&self) -> Result<String, (Abort, Unwound)> {
        self.call(|now| self.mount.call(now, ()))
    }

    fn run(&self, callable: Callable) -> Result<String, (Abort, Unwound)> {
        self.call(|now| self.run.call(now, box_out(callable)))
    }

    // Counted here, as the glue's `incref` does it (a count of 0 is never counted: a constant),
    // without a call into the module: each run of a computation takes one.
    fn retain(&self, callable: Callable) {
        self.with(|now| match self.count(now, callable) {
            Some((at, count)) if count != 0 => self.recount(now, at, count + 1),
            _ => {}
        })
    }

    fn release(&self, callable: Callable) {
        self.with(|now| match self.count(now, callable) {
            Some((_, 1)) => {
                self.free(now, &self.release, box_out(callable), "a box wasn't let go of");
            }
            Some((at, count)) if count != 0 => self.recount(now, at, count - 1),
            _ => {}
        })
    }

    fn reclaim(&self, frame: u32) {
        self.with(|now| self.free(now, &self.reclaim, frame, "what a call held wasn't freed"))
    }
}

// ---- What the imports are written with ----

/// The engine's half of a hosted function, `call`, run with the store where a call back into Roc
/// finds it. An error when it ended the call into Roc it was made in.
fn entered<R>(app: &mut Caller<'_, Passed>, call: impl FnOnce() -> R) -> Result<R, wasmi::Error> {
    let mut now = app.as_context_mut();
    let outer = NOW.replace(Some(NonNull::from(&mut now).cast::<Now>()));
    let answer = call();
    NOW.set(outer);
    if roc::ending() { Err(wasmi::Error::new("ended by the host")) } else { Ok(answer) }
}

fn range(at: u32, len: u32) -> std::ops::Range<usize> {
    at as usize..at as usize + len as usize
}

fn outside(what: &str) -> wasmi::Error {
    wasmi::Error::new(format!("{what} outside the module's memory"))
}

fn bytes_in<'a>(app: &'a Caller<'_, Passed>, at: u32, len: u32) -> Result<&'a [u8], wasmi::Error> {
    let memory = app.data().memory.ok_or_else(|| outside("a call before there was any, bytes"))?;
    memory.data(app).get(range(at, len)).ok_or_else(|| outside("bytes"))
}

fn bytes_out(app: &mut Caller<'_, Passed>, at: u32, bytes: &[u8]) -> Result<(), wasmi::Error> {
    let memory = app.data().memory.ok_or_else(|| outside("a call before there was any, room"))?;
    let room = memory.data_mut(app).get_mut(range(at, bytes.len() as u32));
    room.ok_or_else(|| outside("room"))?.copy_from_slice(bytes);
    Ok(())
}

fn text_in(app: &Caller<'_, Passed>, at: u32, len: u32) -> Result<String, wasmi::Error> {
    Ok(String::from_utf8_lossy(bytes_in(app, at, len)?).into_owned())
}

/// A Str of the module's, copied: the engine's function lets go of the copy.
fn str_in(app: &Caller<'_, Passed>, at: u32, len: u32) -> Result<RocStr, wasmi::Error> {
    Ok(given(&String::from_utf8_lossy(bytes_in(app, at, len)?)))
}

/// Kept for the module to take: its length.
fn stash(app: &mut Caller<'_, Passed>, bytes: Vec<u8>) -> u32 {
    let len = bytes.len() as u32;
    app.data_mut().stash = bytes;
    len
}

/// A box's address in the module's memory, as the engine holds it: never followed here.
fn box_in(at: u32) -> Callable {
    std::ptr::without_provenance_mut(at as usize)
}

fn box_out(callable: Callable) -> u32 {
    callable as usize as u32
}

/// A record of numbers alone, whose layout the glue checks is one on both sides.
trait Record: Copy {}
impl Record for abi::AnonStruct59543370d1cc3bb6 {}
impl Record for abi::AnonStruct59a8ce93a5782942 {}
impl Record for abi::AnonStruct5f84d6d5d59cb0ba {}
impl Record for abi::AnonStruct94df735d0bdcd4a4 {}

fn record_out<T: Record>(
    app: &mut Caller<'_, Passed>,
    into: u32,
    size: u32,
    record: &T,
) -> Result<(), wasmi::Error> {
    if size as usize != size_of::<T>() {
        return Err(wasmi::Error::new("a record of another shape: the app is another rocx's"));
    }
    // SAFETY: `record` is a live `T`, read as its bytes; a `Record` is whole numbers of 8 or 16
    // bytes, all of them alike, so it has no padding.
    let bytes = unsafe { std::slice::from_raw_parts((record as *const T).cast(), size_of::<T>()) };
    bytes_out(app, into, bytes)
}

/// Texts one after another, each its length (four bytes, little-endian) and its bytes: how a list
/// crosses (native/module's `fields`).
fn fields<'a>(texts: impl Iterator<Item = &'a [u8]>) -> Vec<u8> {
    let mut out = Vec::new();
    for text in texts {
        out.extend_from_slice(&(text.len() as u32).to_le_bytes());
        out.extend_from_slice(text);
    }
    out
}

fn fields_in(mut rest: &[u8]) -> Option<Vec<&str>> {
    let mut out = Vec::new();
    while let Some((length, after)) = rest.split_first_chunk::<4>() {
        let (text, next) = after.split_at_checked(u32::from_le_bytes(*length) as usize)?;
        out.push(std::str::from_utf8(text).ok()?);
        rest = next;
    }
    Some(out)
}

/// The imports native/bridge doesn't write: the calls' answers, Roc's words, and the lists.
fn by_hand(linker: &mut Linker<Passed>) -> Result<(), wasmi::Error> {
    type App<'a> = Caller<'a, Passed>;
    linker.func_wrap("rocx", "answer", |mut app: App, at: u32, len: u32| {
        let answer = text_in(&app, at, len)?;
        app.data_mut().answer = Some(answer);
        Ok::<(), wasmi::Error>(())
    })?;
    linker.func_wrap("rocx", "take", |mut app: App, at: u32| {
        let stash = std::mem::take(&mut app.data_mut().stash);
        bytes_out(&mut app, at, &stash)
    })?;
    linker.func_wrap("rocx", "crashed", |app: App, at: u32, len: u32| {
        roc::end(Abort::Crash(text_in(&app, at, len)?));
        Err::<(), _>(wasmi::Error::new("Roc crashed"))
    })?;
    linker.func_wrap("rocx", "dbg", |app: App, at: u32, len: u32| {
        let said = format!("dbg: {}", text_in(&app, at, len)?);
        rocx_engine::log(rocx_engine::Level::Debug, &said);
        Ok::<(), wasmi::Error>(())
    })?;
    linker.func_wrap("rocx", "expect_failed", |app: App, at: u32, len: u32| {
        let said = format!("expect failed: {}", text_in(&app, at, len)?);
        rocx_engine::log(rocx_engine::Level::Error, &said);
        Ok::<(), wasmi::Error>(())
    })?;
    linker.func_wrap("rocx", "row_keys", |mut app: App, at: u32, len: u32| {
        let keys = fields_in(bytes_in(&app, at, len)?).ok_or_else(|| outside("a list's keys"))?;
        let Some(made) = rocx_engine::engine::row_keys(&keys) else { return Ok(0) };
        Ok::<u32, wasmi::Error>(stash(&mut app, fields(made.iter().map(|key| key.as_bytes()))))
    })?;
    linker.func_wrap("rocx", "event_drag_items", |mut app: App| {
        let items = engine::drag_items();
        stash(&mut app, fields(items.iter().flat_map(|(texts, _)| texts).map(String::as_bytes)))
    })?;
    linker.func_wrap("rocx", "event_files", |mut app: App| {
        let mut out = Vec::new();
        for (texts, size) in engine::files_given() {
            out.extend(fields(texts.iter().map(String::as_bytes)));
            out.extend(fields(std::iter::once(&size[0].to_le_bytes()[..])));
        }
        stash(&mut app, out)
    })?;
    Ok(())
}

/// The other hosted functions, written by native/bridge.
#[allow(clippy::needless_question_mark, reason = "generated: each import is written one way")]
mod imports {
    use super::{
        Caller, Linker, Passed, abi, box_in, box_out, engine, entered, record_out, stash, str_in,
        taken,
    };
    include!(concat!(env!("OUT_DIR"), "/hosted.rs"));
}

#[cfg(test)]
mod tests {
    use super::*;

    /// An app that does nothing, and needs a page of memory and a place in the table.
    const NO_APP: &str = r#"(module (@custom "rocx.app" "\01\01\00\00"))"#;

    fn wasm(text: &str) -> Vec<u8> {
        wat::parse_str(text).unwrap()
    }

    /// A half that stands in for native/module: `mount` and `run` are the bodies of its two calls
    /// (`run`'s box is `$box`), beside what the half has.
    fn stand_in(mount: &str, run: &str) -> Module {
        Module::load(&wasm(&half(mount, run)), &wasm(NO_APP)).unwrap()
    }

    fn half(mount: &str, run: &str) -> String {
        format!(
            r#"(module
                (import "rocx" "answer" (func $answer (param i32 i32)))
                (import "rocx" "crashed" (func $crashed (param i32 i32)))
                (import "rocx" "take" (func $take (param i32)))
                (memory (export "memory") 1)
                (table (export "__indirect_function_table") 1 funcref)
                (type $entry (func (result i32)))
                (global $entry (mut i32) (i32.const 0))
                (func (export "rocx_entries") (param i32 i32) (global.set $entry (local.get 0)))
                (func (export "roc_eight") (result i32) (i32.const 8))
                (global $sp (export "__stack_pointer") (mut i32) (i32.const 4096))
                (global $let_go (export "let_go") (mut i32) (i32.const 0))
                (data (i32.const 8) "hello")
                (data (i32.const 64) "\02\00\00\00")
                (func $down (param $left i32) (result i32)
                    (if (result i32) (local.get $left)
                        (then (i32.add (i32.const 1) (call $down (i32.sub (local.get $left) (i32.const 1)))))
                        (else (i32.const 0))))
                (func (export "rocx_mount") {mount})
                (func (export "rocx_run") (param $box i32) {run})
                (func (export "rocx_release") (param i32)
                    (global.set $let_go (local.get 0))
                    (global.set $sp (i32.const 1))
                    unreachable)
                (func (export "rocx_unwound") (result i32) (i32.const 7))
                (func (export "rocx_reclaim") (param i32) (global.set $let_go (local.get 0))))"#
        )
    }

    #[test]
    fn an_app_runs_over_its_half() {
        // The app writes in a page past the half's own, puts its entry in a place past the half's, and
        // calls what the half gives it.
        let app = r#"(module
            (import "env" "memory" (memory 3))
            (import "env" "__indirect_function_table" (table 200 funcref))
            (import "env" "__stack_pointer" (global (mut i32)))
            (import "env" "roc_eight" (func $eight (result i32)))
            (elem (i32.const 199) func $mount)
            (data (i32.const 131080) "the app's")
            (func $mount (result i32) (i32.add (i32.const 131072) (call $eight)))
            (@custom "rocx.app" "\03\c8\01\c7\01\00"))"#;
        let mount =
            "(call $answer (call_indirect (type $entry) (global.get $entry)) (i32.const 9))";
        let module = Module::load(&wasm(&half(mount, "")), &wasm(app)).unwrap();
        assert_eq!(module.mount().ok().unwrap(), "the app's");
    }

    const HELLO: &str = "(call $answer (i32.const 8) (i32.const 5))";

    fn crash(ended: Result<String, (Abort, Unwound)>) -> String {
        match ended {
            Err((Abort::Crash(why), _)) => why,
            Err(_) => panic!("it ended, but not by a crash"),
            Ok(answer) => panic!("it answered {answer:?}"),
        }
    }

    fn stack_of(module: &Module) -> i32 {
        module.with(|now| module.stack.get(&*now).i32().unwrap())
    }

    #[test]
    fn a_call_answers() {
        assert_eq!(stand_in(HELLO, "").mount().ok().unwrap(), "hello");
        assert_eq!(crash(stand_in("", "").mount()), "Roc stopped: the module answered nothing");
    }

    #[test]
    fn a_trap_ends_the_call_and_the_next_one_runs() {
        let module = stand_in(HELLO, "(global.set $sp (i32.const 16)) unreachable");
        assert!(crash(module.run(box_in(68))).starts_with("Roc stopped: "));
        assert_eq!(stack_of(&module), 4096);
        assert_eq!(module.mount().ok().unwrap(), "hello");
    }

    #[test]
    fn a_crash_says_rocs_words() {
        let module = stand_in(HELLO, "(call $crashed (i32.const 8) (i32.const 5))");
        assert_eq!(crash(module.run(box_in(68))), "hello");
        assert_eq!(module.mount().ok().unwrap(), "hello");
    }

    /// wasmi's own limit is 1,000 calls. A recursion with no end is a crash of the app's, not the
    /// phone's process gone.
    #[test]
    fn a_deep_recursion_runs_and_an_endless_one_is_a_crash() {
        let module = stand_in(
            &format!("(drop (call $down (i32.const 50000))) {HELLO}"),
            "(drop (call $down (i32.const -1)))",
        );
        assert_eq!(module.mount().ok().unwrap(), "hello");
        assert!(crash(module.run(box_in(68))).starts_with("Roc stopped: "));
        assert_eq!(module.mount().ok().unwrap(), "hello");
    }

    #[test]
    fn an_address_outside_its_memory_is_a_crash() {
        for run in [
            "(call $answer (i32.const 65530) (i32.const 100))",
            "(call $answer (i32.const -1) (i32.const -1))",
            "(drop (i32.load (i32.const 65536)))",
        ] {
            let why = crash(stand_in("", run).run(box_in(68)));
            assert!(why.starts_with("Roc stopped: "), "{why}");
        }
        // A box that is none: nothing to count, and nothing read.
        let module = stand_in("", "");
        for at in [0, 3, 65_537, u32::MAX] {
            module.retain(box_in(at));
            module.release(box_in(at));
        }
    }

    #[test]
    fn a_box_is_counted_and_the_last_reference_is_the_modules_to_free() {
        let module = stand_in("", "");
        let callable = box_in(68);
        let count = || module.with(|now| module.count(now, callable).unwrap().1);
        module.retain(callable);
        assert_eq!(count(), 3);
        module.release(callable);
        module.release(callable);
        assert_eq!(count(), 1);
        // This one's `rocx_release` traps with the stack moved: it is said, and the stack put back.
        module.release(callable);
        assert_eq!(stack_of(&module), 4096);
    }

    #[test]
    fn what_isnt_an_app_isnt_loaded() {
        let refused = |app: &[u8]| match Module::load(&wasm(&half("", "")), app) {
            Err(why) => why.to_string(),
            Ok(_) => panic!("it loaded"),
        };
        refused(b"not a module");
        let other = refused(&wasm(r#"(module (memory (export "memory") 1))"#));
        assert!(other.contains("it isn't one this version of rocx runs"), "{other}");
        let asks =
            r#"(module (import "env" "no_such" (func)) (@custom "rocx.app" "\01\01\00\00"))"#;
        assert!(refused(&wasm(asks)).contains("no_such"));
    }
}
