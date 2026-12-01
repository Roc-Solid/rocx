//! Other apps' server halves, run in this server (`Wasm.respond!`, the `wasm` feature): each a wasm
//! module (an app built for wasm32 with a host of its own inside: its Roc, the engine, SQLite), each
//! on a data directory of its own. A module can do only what its imports let it: read and write two
//! files of its directory (its database and that database's journal) by number, never by path; take
//! and give back the database's locks, which this host keeps for the directory, so several instances
//! of an app share one file; log; read the clock and chance; sleep; and fetch over HTTP the URLs its
//! caller allows (`http`), never a private address unless one of those names it.
//!
//! A module's life on a directory has three steps, each an export (server/README.md, "The module's
//! contract"): `rocx_migrate`, once a build for each directory (`Wasm.migrate!`: the platform's
//! start, its migrations); `rocx_start`, once an instance (the app's context, refused with
//! `NOT_MIGRATED` while the directory's migrations aren't the build's); `rocx_handle`, a request.
//! A module is loaded when first asked for (again when its file changes): a `.cwasm`, made by this
//! server's `--precompile`, is mapped as it is; a `.wasm` is compiled here. A module and directory
//! (a space) have one instance at most, started for the first request and kept for the next; a
//! request that finds it busy waits for it, up to a limit, then is refused as busy. One that traps
//! (a crash it couldn't catch, its time or fuel run out) is thrown away, and the locks it held with
//! it. Each instance has a memory cap, fuel for each call, and a deadline (an epoch, ticked by a
//! thread of its own).
//!
//! What isn't used goes, swept every few seconds by a thread of its own (`sweep`): an instance idle
//! for a while (its app's data is in its database, so nothing is lost: the next request starts
//! another), then a module with no instance and unused for longer (and the least recently used past
//! a count), then a directory nothing holds. Each is said on the log. Which goes is decided by plain
//! functions of the time now and when each was last used (`instance_goes`, `modules_to_unload`,
//! `directory_closes`), against the limits below.
//!
//! A module's crashes are caught inside it: its engine calls the host's `guarded`, which calls back
//! into the module (`rocx_call`) and answers 1 if that call trapped (the module's `escape`), putting
//! the module's stack pointer back, as a trap skips the frames that would.
//!
//! wasmtime's traps don't use signals here (`signals_based_traps(false)`): the host has handlers of
//! its own (the coroutines' stacks), and a wasm call runs on a thread for blocking work.

use crate::client;
use serde_json::Value;
use std::collections::HashMap;
use std::fs::{self, File, OpenOptions};
use std::net::IpAddr;
use std::os::unix::fs::FileExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Condvar, LazyLock, Mutex};
use std::time::{Duration, Instant, SystemTime};
use wasmtime::{
    Caller, Config, Engine, Error, Linker, Memory, Module, Store, StoreLimits, StoreLimitsBuilder,
    TypedFunc,
};

/// What one request may compute (wasmtime's fuel: about an instruction each).
const FUEL: u64 = 20_000_000_000;
/// How long one request may run, in the epoch's ticks.
const TICK: Duration = Duration::from_millis(10);
const DEADLINE_TICKS: u64 = 1_000;
/// How long a lock is waited for before SQLite is told the database is busy.
const LOCK_WAIT: Duration = Duration::from_secs(2);

/// The module's exports (the contract): its three steps, the guard's way back in, and where text
/// goes in and comes out.
const MIGRATE: &str = "rocx_migrate";
const START: &str = "rocx_start";
const HANDLE: &str = "rocx_handle";
const INPUT: &str = "rocx_input";
const OUTPUT_PTR: &str = "rocx_output_ptr";
const OUTPUT_LEN: &str = "rocx_output_len";
const CALL: &str = "rocx_call";
/// What a step answers: done, failed (its output says why), or (`rocx_start` alone) not migrated
/// (its output names the migrations the directory hasn't had).
const DONE: i32 = 0;
const NOT_MIGRATED: i32 = 2;

/// What one instance may hold.
const MEMORY_CAP: usize = 64 << 20;
/// How long a request waits for its space's instance while another request uses it.
const WAIT: Duration = Duration::from_secs(10);
/// An instance unused this long is let go of.
const INSTANCE_IDLE: Duration = Duration::from_secs(120);
/// A module with no instance, unused this long, is unloaded.
const MODULE_IDLE: Duration = Duration::from_secs(900);
/// Past this many modules loaded, the least recently used with no instance is unloaded.
const MODULES_MAX: usize = 256;
/// How often the sweep looks.
const SWEEP: Duration = Duration::from_secs(10);

/// Why a module gave no answer.
pub enum Refused {
    /// Its directory hasn't had this build's migrations (`Wasm.migrate!`): their names, a line each.
    NotMigrated(String),
    /// Its space's instance stayed busy with other requests for as long as a request waits (`WAIT`).
    Busy,
    /// Anything else: no such module, a start that failed, its time, fuel or memory run out.
    Failed(String),
}

/// A request for a module, and what it may fetch.
pub struct Asked {
    pub module: String,
    pub data: String,
    pub http: Vec<String>,
    pub method: String,
    pub target: String,
    pub headers: String,
    pub body: Vec<u8>,
}

/// Its answer.
pub struct Answered {
    pub status: u16,
    /// A header a line, `name: value`.
    pub headers: String,
    pub body: Vec<u8>,
}

// ---- A data directory: its files and its locks ----

const NONE: i32 = 0;
const SHARED: i32 = 1;
const RESERVED: i32 = 2;
const PENDING: i32 = 3;
const EXCLUSIVE: i32 = 4;
const BUSY: i32 = 5;

#[derive(Default)]
struct Locks {
    shared: u32,
    reserved: Option<u64>,
    pending: Option<u64>,
    exclusive: Option<u64>,
}

struct Project {
    main: File,
    journal_path: PathBuf,
    journal: Mutex<Option<File>>,
    locks: Mutex<Locks>,
    freed: Condvar,
}

impl Project {
    fn open(dir: &Path) -> Result<Project, String> {
        fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
        let main = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(dir.join("app.db"))
            .map_err(|e| format!("{}: {e}", dir.display()))?;
        Ok(Project {
            main,
            journal_path: dir.join("app.db-journal"),
            journal: Mutex::new(None),
            locks: Mutex::new(Locks::default()),
            freed: Condvar::new(),
        })
    }

    /// SQLite's lock protocol for holder `who` at `held`, asking for `level`. A reader asking for
    /// SHARED, and a writer holding PENDING while the readers finish, wait here for an unlock;
    /// RESERVED never waits (two would-be writers each holding SHARED would wait for each other).
    fn lock(&self, who: u64, held: &mut i32, level: i32) -> i32 {
        let deadline = Instant::now() + LOCK_WAIT;
        let mut l = self.locks.lock().unwrap_or_else(|p| p.into_inner());
        if *held >= level {
            return 0;
        }
        loop {
            let ready = match level {
                SHARED => l.pending.is_none() && l.exclusive.is_none(),
                RESERVED => {
                    if l.reserved.is_some_and(|r| r != who) {
                        return BUSY;
                    }
                    true
                }
                EXCLUSIVE => {
                    if l.pending.is_some_and(|p| p != who) {
                        return BUSY;
                    }
                    l.pending = Some(who);
                    *held = PENDING;
                    l.shared == 1
                }
                _ => return BUSY,
            };
            if ready {
                match level {
                    SHARED => l.shared += 1,
                    RESERVED => l.reserved = Some(who),
                    _ => l.exclusive = Some(who),
                }
                *held = level;
                return 0;
            }
            let now = Instant::now();
            if now >= deadline {
                return BUSY;
            }
            l = self.freed.wait_timeout(l, deadline - now).unwrap_or_else(|p| p.into_inner()).0;
        }
    }

    fn unlock(&self, who: u64, held: &mut i32, level: i32) {
        let mut l = self.locks.lock().unwrap_or_else(|p| p.into_inner());
        if *held >= RESERVED {
            if l.reserved == Some(who) {
                l.reserved = None;
            }
            if l.pending == Some(who) {
                l.pending = None;
            }
            if l.exclusive == Some(who) {
                l.exclusive = None;
            }
        }
        if level == NONE && *held >= SHARED {
            l.shared -= 1;
        }
        *held = level.min(*held);
        self.freed.notify_all();
    }

    fn check_reserved(&self) -> i32 {
        let l = self.locks.lock().unwrap_or_else(|p| p.into_inner());
        (l.reserved.is_some() || l.pending.is_some() || l.exclusive.is_some()) as i32
    }

    /// File `id` (0 the database, 1 its journal): the journal is made when written first.
    fn with_file<R>(&self, id: i32, create: bool, f: impl FnOnce(&File) -> R) -> Option<R> {
        if id == 0 {
            return Some(f(&self.main));
        }
        let mut j = self.journal.lock().unwrap_or_else(|p| p.into_inner());
        if j.is_none() {
            if !create && !self.journal_path.exists() {
                return None;
            }
            *j = Some(
                OpenOptions::new()
                    .read(true)
                    .write(true)
                    .create(true)
                    .truncate(false)
                    .open(&self.journal_path)
                    .ok()?,
            );
        }
        j.as_ref().map(f)
    }
}

// ---- An instance ----

static NEXT_HOLDER: AtomicU64 = AtomicU64::new(1);

struct State {
    project: Arc<Project>,
    module: String,
    who: u64,
    held: i32,
    limits: StoreLimits,
    http: Vec<String>,
    http_body: Vec<u8>,
    runtime: tokio::runtime::Handle,
}

impl Drop for State {
    // An instance gone (thrown away after a trap, or let go of) gives its locks back.
    fn drop(&mut self) {
        let mut held = self.held;
        self.project.unlock(self.who, &mut held, NONE);
    }
}

struct Instance {
    instance: wasmtime::Instance,
    store: Store<State>,
    memory: Memory,
    scratch: TypedFunc<i32, i32>,
    handle: TypedFunc<(), i32>,
    out_ptr: TypedFunc<(), i32>,
    out_len: TypedFunc<(), i32>,
    /// The module's version it runs (its file's time).
    version: SystemTime,
}

impl Instance {
    fn out(&mut self) -> Result<Vec<u8>, Error> {
        let (p, l) =
            (self.out_ptr.call(&mut self.store, ())?, self.out_len.call(&mut self.store, ())?);
        Ok(self.memory.data(&self.store).get(p as usize..(p + l) as usize).unwrap_or(&[]).to_vec())
    }

    /// A request, as fields (method, target, headers, body); its answer's (status, headers, body),
    /// or why there is none. `Err` of the outer result: the instance trapped, and is done.
    fn request(&mut self, asked: &Asked) -> Result<Result<Answered, String>, Error> {
        let mut fields = Vec::new();
        for field in [
            asked.method.as_bytes(),
            asked.target.as_bytes(),
            asked.headers.as_bytes(),
            &asked.body,
        ] {
            fields.extend_from_slice(&(field.len() as u32).to_le_bytes());
            fields.extend_from_slice(field);
        }
        self.store.set_fuel(FUEL)?;
        self.store.set_epoch_deadline(DEADLINE_TICKS);
        let at = self.scratch.call(&mut self.store, fields.len() as i32)? as usize;
        self.memory.data_mut(&mut self.store)[at..at + fields.len()].copy_from_slice(&fields);
        let code = self.handle.call(&mut self.store, ())?;
        let out = self.out()?;
        if code != 0 {
            return Ok(Err(String::from_utf8_lossy(&out).into_owned()));
        }
        let mut parts = Vec::new();
        let mut at = 0;
        while at + 4 <= out.len() {
            let n = u32::from_le_bytes([out[at], out[at + 1], out[at + 2], out[at + 3]]) as usize;
            parts.push(out[at + 4..at + 4 + n].to_vec());
            at += 4 + n;
        }
        let text = |i: usize| {
            parts.get(i).map(|p| String::from_utf8_lossy(p).into_owned()).unwrap_or_default()
        };
        Ok(Ok(Answered {
            status: text(0).parse().unwrap_or(500),
            headers: text(1),
            body: parts.get(2).cloned().unwrap_or_default(),
        }))
    }
}

// ---- The runner ----

/// A module loaded: its file's time, the module, and when a request last asked for it.
struct Loaded {
    version: SystemTime,
    module: Module,
    used: Instant,
}

/// A space's one instance: none yet (or let go of), idle, or `busy` with a request; and when it
/// was last used.
struct Slot {
    instance: Option<Instance>,
    busy: bool,
    used: Instant,
}

struct Runner {
    engine: Engine,
    linker: Linker<State>,
    modules: Mutex<HashMap<PathBuf, Loaded>>,
    projects: Mutex<HashMap<PathBuf, Arc<Project>>>,
    /// Each space's instance, by module and directory; `freed` tells a waiting request one is free.
    slots: Mutex<HashMap<(PathBuf, PathBuf), Slot>>,
    freed: Condvar,
}

static RUNNER: LazyLock<Result<Runner, String>> = LazyLock::new(runner);

/// How modules are compiled and run, the same for `--precompile` and the runner: a `.cwasm` loads
/// only into an engine configured as the one that made it.
fn config() -> Config {
    let mut config = Config::new();
    config.consume_fuel(true).epoch_interruption(true).signals_based_traps(false);
    // Without signals, bounds are checked in the code itself; the mitigations that rely on a fault
    // can't be had (wasmtime's documentation of `signals_based_traps`).
    // SAFETY: wasmtime's condition for these flags is that they keep the code sound: a heap's and
    // a table's bounds are still checked in the code (no signals-based traps), and what the
    // mitigations would add is against speculation, not memory safety.
    unsafe {
        config.cranelift_flag_set("enable_heap_access_spectre_mitigation", "false");
        config.cranelift_flag_set("enable_table_access_spectre_mitigation", "false");
    }
    config
}

fn runner() -> Result<Runner, String> {
    let engine = Engine::new(&config()).map_err(|e| format!("wasm: {e}"))?;
    let ticker = engine.clone();
    std::thread::Builder::new()
        .name("rocx-wasm-epoch".into())
        .spawn(move || {
            loop {
                std::thread::sleep(TICK);
                ticker.increment_epoch();
            }
        })
        .map_err(|e| e.to_string())?;
    std::thread::Builder::new()
        .name("rocx-wasm-sweep".into())
        .spawn(move || {
            loop {
                std::thread::sleep(SWEEP);
                if let Ok(runner) = RUNNER.as_ref() {
                    sweep(runner);
                }
            }
        })
        .map_err(|e| e.to_string())?;
    let linker = imports(&engine).map_err(|e| format!("wasm: {e}"))?;
    Ok(Runner {
        engine,
        linker,
        modules: Mutex::default(),
        projects: Mutex::default(),
        slots: Mutex::default(),
        freed: Condvar::new(),
    })
}

/// Whether a space's instance goes: idle (not answering a request) and unused for `INSTANCE_IDLE`.
fn instance_goes(now: Instant, busy: bool, used: Instant) -> bool {
    !busy && now.saturating_duration_since(used) >= INSTANCE_IDLE
}

/// Which modules to unload, with why, given each one's path, when it was last asked for, and
/// whether a space has an instance of it (`live`): each with no instance unused for `MODULE_IDLE`;
/// then, while more than `MODULES_MAX` stay loaded, the least recently used with no instance.
fn modules_to_unload(
    now: Instant,
    modules: &[(PathBuf, Instant, bool)],
) -> Vec<(PathBuf, &'static str)> {
    let mut going: Vec<(PathBuf, &'static str)> = modules
        .iter()
        .filter(|(_, used, live)| !live && now.saturating_duration_since(*used) >= MODULE_IDLE)
        .map(|(path, _, _)| (path.clone(), "unused"))
        .collect();
    let mut rest: Vec<&(PathBuf, Instant, bool)> =
        modules.iter().filter(|(path, _, _)| !going.iter().any(|(gone, _)| gone == path)).collect();
    rest.sort_by_key(|(_, used, _)| *used);
    let mut left = rest.len();
    for (path, _, live) in rest {
        if left <= MODULES_MAX {
            break;
        }
        if !live {
            going.push((path.clone(), "too many loaded"));
            left -= 1;
        }
    }
    going
}

/// Whether a directory closes: nothing holds it but the runner's list (`holders`, its references,
/// that one among them): no instance, request or migration.
fn directory_closes(holders: usize) -> bool {
    holders == 1
}

/// What isn't used goes, as the functions above decide: idle instances, then modules, then
/// directories; each said on the log. What is let go of is dropped after the lists' locks are let
/// go of, so a request isn't held up by it.
fn sweep(runner: &Runner) {
    let now = Instant::now();
    let mut asleep = Vec::new();
    let live: Vec<PathBuf> = {
        let mut slots = runner.slots.lock().unwrap_or_else(|p| p.into_inner());
        for ((module, data), slot) in slots.iter_mut() {
            if instance_goes(now, slot.busy, slot.used)
                && let Some(mut instance) = slot.instance.take()
            {
                let bytes = instance.memory.data_size(&mut instance.store);
                asleep.push((module.clone(), data.clone(), bytes, instance));
            }
        }
        slots.retain(|_, slot| slot.busy || slot.instance.is_some());
        slots.keys().map(|(module, _)| module.clone()).collect()
    };
    for (module, data, bytes, instance) in asleep {
        drop(instance);
        crate::logging::info(
            "wasm: an idle instance let go of",
            &[
                ("module", Value::from(module.display().to_string())),
                ("data", Value::from(data.display().to_string())),
                ("memory_bytes", Value::from(bytes as u64)),
            ],
        );
    }
    let mut unloaded = Vec::new();
    {
        let mut modules = runner.modules.lock().unwrap_or_else(|p| p.into_inner());
        let known: Vec<(PathBuf, Instant, bool)> = modules
            .iter()
            .map(|(path, loaded)| (path.clone(), loaded.used, live.contains(path)))
            .collect();
        for (path, why) in modules_to_unload(now, &known) {
            if let Some(loaded) = modules.remove(&path) {
                unloaded.push((path, why, loaded));
            }
        }
    }
    for (path, why, loaded) in unloaded {
        drop(loaded);
        crate::logging::info(
            "wasm: a module unloaded",
            &[("module", Value::from(path.display().to_string())), ("why", Value::from(why))],
        );
    }
    let closed: Vec<PathBuf> = {
        let mut projects = runner.projects.lock().unwrap_or_else(|p| p.into_inner());
        // A request about to use a directory takes it from this list, under this lock, so none can
        // be between the count and the close.
        let idle: Vec<PathBuf> = projects
            .iter()
            .filter(|(_, project)| directory_closes(Arc::strong_count(project)))
            .map(|(path, _)| path.clone())
            .collect();
        for path in &idle {
            projects.remove(path);
        }
        idle
    };
    for data in closed {
        crate::logging::info(
            "wasm: a directory closed",
            &[("data", Value::from(data.display().to_string()))],
        );
    }
}

/// `--precompile IN OUT`: the module at `input` compiled for this server, written to `output` (a
/// `.cwasm`), which the runner then maps rather than compiles: no compiler's memory in the server.
pub fn precompile(input: &Path, output: &Path) -> Result<(), String> {
    let engine = Engine::new(&config()).map_err(|e| format!("wasm: {e}"))?;
    let bytes = fs::read(input).map_err(|e| format!("{}: {e}", input.display()))?;
    let compiled =
        engine.precompile_module(&bytes).map_err(|e| format!("{}: {e}", input.display()))?;
    fs::write(output, compiled).map_err(|e| format!("{}: {e}", output.display()))
}

/// The module at `path`, loaded once and kept until its file changes: a `.cwasm` mapped, anything
/// else compiled.
fn module_of(runner: &Runner, path: &str) -> Result<(PathBuf, SystemTime, Module), String> {
    let module_path = fs::canonicalize(path).map_err(|e| format!("{path}: {e}"))?;
    let version = fs::metadata(&module_path)
        .and_then(|m| m.modified())
        .map_err(|e| format!("{path}: {e}"))?;
    let mut modules = runner.modules.lock().unwrap_or_else(|p| p.into_inner());
    if let Some(loaded) = modules.get_mut(&module_path)
        && loaded.version == version
    {
        loaded.used = Instant::now();
        return Ok((module_path, version, loaded.module.clone()));
    }
    let started = Instant::now();
    let precompiled = module_path.extension().is_some_and(|extension| extension == "cwasm");
    let module = if precompiled {
        // A precompiled module is native code, mapped and run as it is: wasmtime checks that it was
        // made by this wasmtime with this configuration, not what it does. Only the embedding
        // app's own build makes these files (`--precompile`), and it names them, as it names the
        // server's own binary: a module's sandbox is its wasm, compiled by us; whoever can write a
        // `.cwasm` the app loads could as well write the server.
        // SAFETY: wasmtime's condition: the file is one it serialized (this wasmtime and
        // configuration, which it checks), not altered since: the app's own build made it, as above.
        unsafe { Module::deserialize_file(&runner.engine, &module_path) }
    } else {
        Module::from_file(&runner.engine, &module_path)
    }
    .map_err(|e| format!("{path}: {e}"))?;
    crate::logging::info(
        if precompiled { "wasm: loaded" } else { "wasm: compiled" },
        &[
            ("module", Value::from(path.to_string())),
            ("duration_ms", Value::from(started.elapsed().as_millis() as u64)),
        ],
    );
    modules.insert(
        module_path.clone(),
        Loaded { version, module: module.clone(), used: Instant::now() },
    );
    Ok((module_path, version, module))
}

/// The directory at `data` (made if missing), its files and locks kept for every module using it.
fn project_of(runner: &Runner, data: &str) -> Result<(PathBuf, Arc<Project>), String> {
    fs::create_dir_all(data).map_err(|e| format!("{data}: {e}"))?;
    let data_path = fs::canonicalize(data).map_err(|e| format!("{data}: {e}"))?;
    let mut projects = runner.projects.lock().unwrap_or_else(|p| p.into_inner());
    let project = match projects.get(&data_path) {
        Some(project) => project.clone(),
        None => {
            let project = Arc::new(Project::open(&data_path)?);
            projects.insert(data_path.clone(), project.clone());
            project
        }
    };
    Ok((data_path, project))
}

/// Migrates directory `data` for module `module` (`Wasm.migrate!`): the module's platform starts
/// in an instance of its own (`rocx_migrate`: its checks, its migrations), which is then let go of.
/// Blocks: run it on a thread for blocking work.
pub fn migrate(
    module: &str,
    data: &str,
    http: Vec<String>,
    runtime: tokio::runtime::Handle,
) -> Result<(), String> {
    let runner = RUNNER.as_ref().map_err(Clone::clone)?;
    let (_, version, compiled) = module_of(runner, module)?;
    let (_, project) = project_of(runner, data)?;
    let mut instance = instantiate(runner, &compiled, version, project, module, http, runtime)?;
    let failed = |e: Error| format!("{module}: its migrations stopped: {}", stopped(&e));
    let step: TypedFunc<(), i32> = instance
        .instance
        .get_typed_func(&mut instance.store, MIGRATE)
        .map_err(|e| format!("{module}: {e}"))?;
    if step.call(&mut instance.store, ()).map_err(failed)? != DONE {
        let why = instance.out().map_err(failed)?;
        return Err(format!("{module}: its migrations failed: {}", String::from_utf8_lossy(&why)));
    }
    Ok(())
}

/// A space's instance, taken for one request: given back when it is done (`keep`), or, when it
/// isn't (a trap, a start that failed, a panic), its slot freed with no instance, so the next
/// request starts one.
struct Taken<'a> {
    runner: &'a Runner,
    key: (PathBuf, PathBuf),
    kept: Option<Instance>,
}

impl Taken<'_> {
    fn keep(mut self, instance: Instance) {
        self.kept = Some(instance);
    }
}

impl Drop for Taken<'_> {
    fn drop(&mut self) {
        let mut slots = self.runner.slots.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(slot) = slots.get_mut(&self.key) {
            slot.instance = self.kept.take();
            slot.busy = false;
            slot.used = Instant::now();
        }
        drop(slots);
        self.runner.freed.notify_all();
    }
}

/// Takes the space's instance for a request: at once if it is free (none yet, `None`, or the idle
/// one, unless it runs an older build of the module), else after waiting for it, up to `WAIT`.
fn take(
    runner: &Runner,
    key: (PathBuf, PathBuf),
    version: SystemTime,
) -> Result<(Taken<'_>, Option<Instance>), Refused> {
    let kept = claim(&runner.slots, &runner.freed, &key, version, Instant::now() + WAIT)?;
    Ok((Taken { runner, key, kept: None }, kept))
}

/// Marks the slot at `key` busy for one request, waiting while another has it, until `deadline`,
/// then refused busy; its kept instance, if it runs `version`. `take`'s, apart, so its waiting can
/// be tested with a deadline of the test's own.
fn claim(
    slots: &Mutex<HashMap<(PathBuf, PathBuf), Slot>>,
    freed: &Condvar,
    key: &(PathBuf, PathBuf),
    version: SystemTime,
    deadline: Instant,
) -> Result<Option<Instance>, Refused> {
    let mut slots = slots.lock().unwrap_or_else(|p| p.into_inner());
    loop {
        let slot = slots.entry(key.clone()).or_insert_with(|| Slot {
            instance: None,
            busy: false,
            used: Instant::now(),
        });
        if !slot.busy {
            slot.busy = true;
            return Ok(slot.instance.take().filter(|instance| instance.version == version));
        }
        let now = Instant::now();
        if now >= deadline {
            return Err(Refused::Busy);
        }
        slots = freed.wait_timeout(slots, deadline - now).unwrap_or_else(|p| p.into_inner()).0;
    }
}

/// Answers `asked` with its module, on its directory, in the space's one instance. Blocks: run it
/// on a thread for blocking work.
pub fn respond(asked: Asked, runtime: tokio::runtime::Handle) -> Result<Answered, Refused> {
    let runner = RUNNER.as_ref().map_err(|why| Refused::Failed(why.clone()))?;
    let (module_path, version, module) =
        module_of(runner, &asked.module).map_err(Refused::Failed)?;
    let (data_path, project) = project_of(runner, &asked.data).map_err(Refused::Failed)?;
    let (taken, kept) = take(runner, (module_path, data_path), version)?;
    let mut instance = match kept {
        Some(instance) => instance,
        None => start(runner, &module, version, project, &asked, runtime)?,
    };
    instance.store.data_mut().http = asked.http.clone();
    match instance.request(&asked) {
        Ok(answer) => {
            taken.keep(instance);
            answer.map_err(Refused::Failed)
        }
        // A trap: the instance is done (its locks are given back as it goes).
        Err(trap) => {
            Err(Refused::Failed(format!("{}: the app stopped: {}", asked.module, stopped(&trap))))
        }
    }
}

/// Why an instance stopped, as a person reads it.
fn stopped(trap: &Error) -> String {
    match trap.downcast_ref::<wasmtime::Trap>() {
        Some(wasmtime::Trap::OutOfFuel) => "it ran out of fuel".into(),
        Some(wasmtime::Trap::Interrupt) => "it ran out of time".into(),
        Some(code) => format!("{code}"),
        None => trap.root_cause().to_string(),
    }
}

/// An instance of `module` on `project`, nothing in it run yet.
fn instantiate(
    runner: &Runner,
    module: &Module,
    version: SystemTime,
    project: Arc<Project>,
    name: &str,
    http: Vec<String>,
    runtime: tokio::runtime::Handle,
) -> Result<Instance, String> {
    let state = State {
        project,
        module: name.to_string(),
        who: NEXT_HOLDER.fetch_add(1, Ordering::Relaxed),
        held: NONE,
        limits: StoreLimitsBuilder::new().memory_size(MEMORY_CAP).instances(1).build(),
        http,
        http_body: Vec::new(),
        runtime,
    };
    let mut store = Store::new(&runner.engine, state);
    store.limiter(|s| &mut s.limits);
    let failed = |e: Error| format!("{name}: {e}");
    store.set_fuel(FUEL).map_err(failed)?;
    store.set_epoch_deadline(DEADLINE_TICKS);
    let instance = runner.linker.instantiate(&mut store, module).map_err(failed)?;
    Ok(Instance {
        memory: instance.get_memory(&mut store, "memory").ok_or("the module has no memory")?,
        scratch: instance.get_typed_func(&mut store, INPUT).map_err(failed)?,
        handle: instance.get_typed_func(&mut store, HANDLE).map_err(failed)?,
        out_ptr: instance.get_typed_func(&mut store, OUTPUT_PTR).map_err(failed)?,
        out_len: instance.get_typed_func(&mut store, OUTPUT_LEN).map_err(failed)?,
        instance,
        store,
        version,
    })
}

/// An instance started (`rocx_start`: the app's context), for requests.
fn start(
    runner: &Runner,
    module: &Module,
    version: SystemTime,
    project: Arc<Project>,
    asked: &Asked,
    runtime: tokio::runtime::Handle,
) -> Result<Instance, Refused> {
    let mut made =
        instantiate(runner, module, version, project, &asked.module, asked.http.clone(), runtime)
            .map_err(Refused::Failed)?;
    let failed =
        |e: Error| Refused::Failed(format!("{}: its start stopped: {}", asked.module, stopped(&e)));
    made.store.set_fuel(FUEL).map_err(&failed)?;
    made.store.set_epoch_deadline(DEADLINE_TICKS);
    let step: TypedFunc<(), i32> = made
        .instance
        .get_typed_func(&mut made.store, START)
        .map_err(|e| Refused::Failed(format!("{}: {e}", asked.module)))?;
    let code = step.call(&mut made.store, ()).map_err(&failed)?;
    if code == DONE {
        return Ok(made);
    }
    let said = String::from_utf8_lossy(&made.out().map_err(failed)?).into_owned();
    if code == NOT_MIGRATED {
        Err(Refused::NotMigrated(said))
    } else {
        Err(Refused::Failed(format!("{}: its start failed: {said}", asked.module)))
    }
}

// ---- The imports ----

fn memory(c: &mut Caller<'_, State>) -> Result<Memory, Error> {
    c.get_export("memory")
        .and_then(|e| e.into_memory())
        .ok_or_else(|| Error::msg("the module has no memory"))
}

fn text(c: &mut Caller<'_, State>, ptr: i32, len: i32) -> Result<String, Error> {
    let m = memory(c)?;
    let bytes = m
        .data(&*c)
        .get(ptr as usize..(ptr as usize).saturating_add(len as usize))
        .ok_or_else(|| Error::msg("out of bounds"))?;
    Ok(String::from_utf8_lossy(bytes).into_owned())
}

fn imports(engine: &Engine) -> Result<Linker<State>, Error> {
    let mut l = Linker::new(engine);
    l.func_wrap(
        "rocx",
        "file_read",
        |mut c: Caller<'_, State>, id: i32, off: i64, ptr: i32, len: i32| -> Result<i32, Error> {
            let m = memory(&mut c)?;
            let project = c.data().project.clone();
            let mut buf = vec![0u8; len.max(0) as usize];
            let got = project
                .with_file(id, false, |f| {
                    let mut got = 0;
                    while got < buf.len() {
                        match f.read_at(&mut buf[got..], off as u64 + got as u64) {
                            Ok(0) => break,
                            Ok(k) => got += k,
                            Err(_) => return -1,
                        }
                    }
                    got as i32
                })
                .unwrap_or(0);
            if got > 0 {
                let to = m
                    .data_mut(&mut c)
                    .get_mut(ptr as usize..ptr as usize + got as usize)
                    .ok_or_else(|| Error::msg("out of bounds"))?;
                to.copy_from_slice(&buf[..got as usize]);
            }
            Ok(got)
        },
    )?;
    l.func_wrap(
        "rocx",
        "file_write",
        |mut c: Caller<'_, State>, id: i32, off: i64, ptr: i32, len: i32| -> Result<i32, Error> {
            let m = memory(&mut c)?;
            let bytes = m
                .data(&c)
                .get(ptr as usize..ptr as usize + len.max(0) as usize)
                .ok_or_else(|| Error::msg("out of bounds"))?
                .to_vec();
            Ok(c.data()
                .project
                .with_file(id, true, |f| f.write_all_at(&bytes, off as u64).is_err() as i32)
                .unwrap_or(1))
        },
    )?;
    l.func_wrap("rocx", "file_size", |c: Caller<'_, State>, id: i32| -> i64 {
        c.data()
            .project
            .with_file(id, false, |f| f.metadata().map(|m| m.len() as i64).unwrap_or(-1))
            .unwrap_or(0)
    })?;
    l.func_wrap("rocx", "file_truncate", |c: Caller<'_, State>, id: i32, size: i64| -> i32 {
        c.data()
            .project
            .with_file(id, true, |f| f.set_len(size as u64).is_err() as i32)
            .unwrap_or(1)
    })?;
    l.func_wrap("rocx", "file_sync", |c: Caller<'_, State>, id: i32| -> i32 {
        c.data().project.with_file(id, false, |f| f.sync_all().is_err() as i32).unwrap_or(0)
    })?;
    l.func_wrap("rocx", "file_delete", |c: Caller<'_, State>, id: i32| -> i32 {
        if id != 1 {
            return 1;
        }
        let project = &c.data().project;
        *project.journal.lock().unwrap_or_else(|p| p.into_inner()) = None;
        match fs::remove_file(&project.journal_path) {
            Ok(()) => 0,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => 0,
            Err(_) => 1,
        }
    })?;
    l.func_wrap("rocx", "file_exists", |c: Caller<'_, State>, id: i32| -> i32 {
        if id == 0 { 1 } else { c.data().project.journal_path.exists() as i32 }
    })?;
    l.func_wrap("rocx", "lock", |mut c: Caller<'_, State>, level: i32| -> i32 {
        let s = c.data_mut();
        let project = s.project.clone();
        project.lock(s.who, &mut s.held, level)
    })?;
    l.func_wrap("rocx", "unlock", |mut c: Caller<'_, State>, level: i32| -> i32 {
        let s = c.data_mut();
        let project = s.project.clone();
        project.unlock(s.who, &mut s.held, level);
        0
    })?;
    l.func_wrap("rocx", "check_reserved", |c: Caller<'_, State>| -> i32 {
        c.data().project.check_reserved()
    })?;
    l.func_wrap("rocx", "sleep_us", |_c: Caller<'_, State>, us: i64| {
        std::thread::sleep(Duration::from_micros(us.clamp(0, 1_000_000) as u64))
    })?;
    l.func_wrap("rocx", "now_ms", |_c: Caller<'_, State>| -> i64 {
        SystemTime::now()
            .duration_since(SystemTime::UNIX_EPOCH)
            .map(|d| d.as_millis() as i64)
            .unwrap_or(0)
    })?;
    l.func_wrap(
        "rocx",
        "random",
        |mut c: Caller<'_, State>, ptr: i32, len: i32| -> Result<(), Error> {
            use ring::rand::SecureRandom;
            let m = memory(&mut c)?;
            let to = m
                .data_mut(&mut c)
                .get_mut(ptr as usize..ptr as usize + len.max(0) as usize)
                .ok_or_else(|| Error::msg("out of bounds"))?;
            ring::rand::SystemRandom::new().fill(to).map_err(|_| Error::msg("no random bytes"))
        },
    )?;
    l.func_wrap(
        "rocx",
        "log_line",
        |mut c: Caller<'_, State>, level: i32, ptr: i32, len: i32| -> Result<(), Error> {
            let line = text(&mut c, ptr, len)?;
            let fields = [("module", Value::from(c.data().module.clone()))];
            match level {
                3.. => crate::logging::error(&line, &fields),
                2 => crate::logging::warn(&line, &fields),
                1 => crate::logging::info(&line, &fields),
                _ => crate::logging::debug(&line, &fields),
            }
            Ok(())
        },
    )?;
    l.func_wrap(
        "rocx",
        "guarded",
        |mut c: Caller<'_, State>, call: i32, data: i32| -> Result<i32, Error> {
            let sp = c
                .get_export("__stack_pointer")
                .and_then(|e| e.into_global())
                .ok_or_else(|| Error::msg("the module has no stack pointer"))?;
            let before = sp.get(&mut c);
            let run = c
                .get_export(CALL)
                .and_then(|e| e.into_func())
                .ok_or_else(|| Error::msg("the module has no rocx_call"))?
                .typed::<(i32, i32), ()>(&c)?;
            match run.call(&mut c, (call, data)) {
                Ok(()) => Ok(0),
                Err(trap) => {
                    // Out of fuel or time is the whole request's end, not the guarded call's.
                    if let Some(code) = trap.downcast_ref::<wasmtime::Trap>()
                        && matches!(code, wasmtime::Trap::OutOfFuel | wasmtime::Trap::Interrupt)
                    {
                        return Err(trap);
                    }
                    sp.set(&mut c, before)?;
                    Ok(1)
                }
            }
        },
    )?;
    l.func_wrap("rocx", "escape", |_c: Caller<'_, State>| -> Result<(), Error> {
        Err(Error::msg("escape"))
    })?;
    l.func_wrap(
        "rocx",
        "http_fetch",
        |mut c: Caller<'_, State>, mp: i32, ml: i32, up: i32, ul: i32| -> Result<i32, Error> {
            let method = text(&mut c, mp, ml)?;
            let url = text(&mut c, up, ul)?;
            let fetched = fetch(&method, &url, &c.data().http, &c.data().runtime);
            Ok(match fetched {
                Ok((status, body)) => {
                    c.data_mut().http_body = body;
                    status as i32
                }
                Err(why) => {
                    crate::logging::warn(
                        "wasm: a fetch refused",
                        &[
                            ("module", Value::from(c.data().module.clone())),
                            ("url", Value::from(url)),
                            ("why", Value::from(why)),
                        ],
                    );
                    -1
                }
            })
        },
    )?;
    l.func_wrap("rocx", "http_len", |c: Caller<'_, State>| -> i32 {
        c.data().http_body.len() as i32
    })?;
    l.func_wrap("rocx", "http_take", |mut c: Caller<'_, State>, ptr: i32| -> Result<(), Error> {
        let m = memory(&mut c)?;
        let body = std::mem::take(&mut c.data_mut().http_body);
        let to = m
            .data_mut(&mut c)
            .get_mut(ptr as usize..ptr as usize + body.len())
            .ok_or_else(|| Error::msg("out of bounds"))?;
        to.copy_from_slice(&body);
        Ok(())
    })?;
    // The browser's start, which an app's server half never calls.
    l.func_wrap("env", "roc_mount", |_c: Caller<'_, State>, _out: i32| -> Result<(), Error> {
        Err(Error::msg("roc_mount isn't the server's"))
    })?;
    Ok(l)
}

/// Whether `ip` is one no fetch may reach unless its URL is allowed by address.
fn private(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => {
            v4.is_private()
                || v4.is_loopback()
                || v4.is_link_local()
                || v4.is_unspecified()
                || v4.is_broadcast()
                || v4.octets()[0] == 100 && (v4.octets()[1] & 0xc0) == 64
        }
        IpAddr::V6(v6) => {
            v6.is_loopback()
                || v6.is_unspecified()
                || (v6.segments()[0] & 0xfe00) == 0xfc00
                || (v6.segments()[0] & 0xffc0) == 0xfe80
                || v6.to_ipv4_mapped().is_some_and(|v4| private(IpAddr::V4(v4)))
        }
    }
}

/// A module's fetch: a GET of a URL one of `allowed` begins, to an address that isn't private
/// unless the URL names it as an address; redirects are answers, not followed.
fn fetch(
    method: &str,
    url: &str,
    allowed: &[String],
    runtime: &tokio::runtime::Handle,
) -> Result<(u16, Vec<u8>), String> {
    if !allowed.iter().any(|prefix| !prefix.is_empty() && url.starts_with(prefix.as_str())) {
        return Err("not an allowed URL".into());
    }
    let rest = url.split_once("://").map(|(_, rest)| rest).ok_or("not a URL")?;
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    let host = authority.rsplit_once('@').map(|(_, h)| h).unwrap_or(authority);
    let (name, port) = match host.strip_prefix('[') {
        Some(v6) => (v6.split(']').next().unwrap_or(""), 443),
        None => match host.rsplit_once(':') {
            Some((name, port)) => (name, port.parse().unwrap_or(443)),
            None => (host, if url.starts_with("http://") { 80 } else { 443 }),
        },
    };
    if name.parse::<IpAddr>().is_err() {
        let addresses: Vec<_> = runtime
            .block_on(tokio::net::lookup_host((name, port)))
            .map_err(|e| e.to_string())?
            .collect();
        if addresses.iter().any(|a| private(a.ip())) {
            return Err(format!("{name} is a private address"));
        }
    }
    let outbound = client::Outbound::new(method, url, "", Vec::new())?;
    let fetched = runtime.block_on(client::fetch(
        outbound,
        Some(Duration::from_secs(10)),
        Some(8 << 20),
        false,
    ));
    match fetched {
        Ok(answer) => Ok((answer.status, answer.body)),
        Err(client::Failure::Http(why)) => Err(why),
        Err(client::Failure::TimedOut) => Err("timed out".into()),
        Err(client::Failure::TooLarge) => Err("too large".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(start: Instant, seconds: u64) -> Instant {
        start + Duration::from_secs(seconds)
    }

    #[test]
    fn an_instance_goes_once_idle_for_long_enough_and_never_while_busy() {
        let used = Instant::now();
        assert!(!instance_goes(at(used, 119), false, used));
        assert!(instance_goes(at(used, 120), false, used));
        assert!(instance_goes(at(used, 3600), false, used));
        assert!(!instance_goes(at(used, 3600), true, used));
        // A clock read before the last use (another thread's) counts as no time.
        assert!(!instance_goes(used, false, at(used, 5)));
    }

    #[test]
    fn a_module_goes_once_unused_with_no_instance() {
        let start = Instant::now();
        let now = at(start, 1000);
        let modules = vec![
            (PathBuf::from("old.cwasm"), at(start, 50), false),
            (PathBuf::from("old-but-live.cwasm"), at(start, 50), true),
            (PathBuf::from("recent.cwasm"), at(start, 500), false),
        ];
        assert_eq!(modules_to_unload(now, &modules), vec![(PathBuf::from("old.cwasm"), "unused")]);
        assert!(modules_to_unload(at(start, 900), &modules).is_empty());
    }

    #[test]
    fn past_the_most_loaded_the_least_recently_used_with_no_instance_goes() {
        let start = Instant::now();
        let now = at(start, 10);
        // MODULES_MAX + 3 loaded, all recent: the three least recently used with no instance go,
        // skipping the oldest, which has one.
        let mut modules: Vec<(PathBuf, Instant, bool)> = (0..MODULES_MAX + 3)
            .map(|i| {
                (
                    PathBuf::from(format!("m{i}.cwasm")),
                    start + Duration::from_millis(i as u64),
                    i == 0,
                )
            })
            .collect();
        modules.reverse();
        let going = modules_to_unload(now, &modules);
        assert_eq!(
            going,
            vec![
                (PathBuf::from("m1.cwasm"), "too many loaded"),
                (PathBuf::from("m2.cwasm"), "too many loaded"),
                (PathBuf::from("m3.cwasm"), "too many loaded")
            ]
        );
        // Every one live: none goes, however many.
        let live: Vec<_> =
            modules.iter().map(|(path, used, _)| (path.clone(), *used, true)).collect();
        assert!(modules_to_unload(now, &live).is_empty());
        // Unused ones count toward the most first: no module goes twice.
        let mut mixed = modules.clone();
        mixed.push((PathBuf::from("stale.cwasm"), start, false));
        let going = modules_to_unload(at(start, 1000), &mixed);
        assert_eq!(
            going.iter().filter(|(path, _)| path == &PathBuf::from("stale.cwasm")).count(),
            1
        );
    }

    /// The slots of one space whose instance a request is using now.
    fn busy_space() -> (Arc<(Mutex<HashMap<(PathBuf, PathBuf), Slot>>, Condvar)>, (PathBuf, PathBuf))
    {
        let key = (PathBuf::from("app.cwasm"), PathBuf::from("data"));
        let slots = HashMap::from([(
            key.clone(),
            Slot { instance: None, busy: true, used: Instant::now() },
        )]);
        (Arc::new((Mutex::new(slots), Condvar::new())), key)
    }

    #[test]
    fn a_request_waits_for_its_busy_space_and_past_its_deadline_is_refused_busy() {
        let (space, key) = busy_space();
        let started = Instant::now();
        let refused = claim(
            &space.0,
            &space.1,
            &key,
            SystemTime::UNIX_EPOCH,
            started + Duration::from_millis(150),
        );
        assert!(matches!(refused, Err(Refused::Busy)));
        assert!(started.elapsed() >= Duration::from_millis(150), "refused only at its deadline");
        // Still the other request's: a refusal takes nothing.
        assert!(space.0.lock().unwrap()[&key].busy);
    }

    #[test]
    fn a_request_waiting_for_its_busy_space_takes_it_once_freed() {
        let (space, key) = busy_space();
        let freeing = space.clone();
        let (freeing_key, started) = (key.clone(), Instant::now());
        let other = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(100));
            freeing.0.lock().unwrap().get_mut(&freeing_key).unwrap().busy = false;
            freeing.1.notify_all();
        });
        let taken = claim(
            &space.0,
            &space.1,
            &key,
            SystemTime::UNIX_EPOCH,
            Instant::now() + Duration::from_secs(30),
        );
        other.join().unwrap();
        assert!(matches!(taken, Ok(None)));
        assert!(started.elapsed() >= Duration::from_millis(100), "waited for it");
        assert!(space.0.lock().unwrap()[&key].busy, "now this request's");
    }

    #[test]
    fn a_free_space_is_taken_at_once() {
        let (space, key) = busy_space();
        space.0.lock().unwrap().get_mut(&key).unwrap().busy = false;
        assert!(matches!(
            claim(&space.0, &space.1, &key, SystemTime::UNIX_EPOCH, Instant::now()),
            Ok(None)
        ));
        // A space nobody has asked for yet is made, and taken.
        let new = (PathBuf::from("other.cwasm"), PathBuf::from("data"));
        assert!(matches!(
            claim(&space.0, &space.1, &new, SystemTime::UNIX_EPOCH, Instant::now()),
            Ok(None)
        ));
        assert!(space.0.lock().unwrap()[&new].busy);
    }

    #[test]
    fn a_directory_closes_when_only_the_list_holds_it() {
        assert!(directory_closes(1));
        assert!(!directory_closes(2));
    }
}
