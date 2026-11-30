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
//! A module is loaded once (again when its file changes) and kept: a `.cwasm`, made by this
//! server's `--precompile`, is mapped as it is; a `.wasm` is compiled here. An instance is started
//! and kept, idle, for the next request to the same module and directory; one that traps (a crash
//! it couldn't catch, its time or fuel run out) is thrown away, and the locks it held with it.
//! Each instance has a memory cap, fuel for each call, and a deadline (an epoch, ticked by a thread
//! of its own).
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
use wasmtime::{Caller, Config, Engine, Error, Linker, Memory, Module, Store, StoreLimits, StoreLimitsBuilder, TypedFunc};

/// What one instance may hold.
const MEMORY_CAP: usize = 128 << 20;
/// What one request may compute (wasmtime's fuel: about an instruction each).
const FUEL: u64 = 20_000_000_000;
/// How long one request may run, in the epoch's ticks.
const TICK: Duration = Duration::from_millis(10);
const DEADLINE_TICKS: u64 = 1_000;
/// Idle instances kept for one module and directory.
const IDLE_EACH: usize = 4;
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

/// Why a module gave no answer.
pub enum Refused {
    /// Its directory hasn't had this build's migrations (`Wasm.migrate!`): their names, a line each.
    NotMigrated(String),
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
        let main = OpenOptions::new().read(true).write(true).create(true).truncate(false).open(dir.join("app.db")).map_err(|e| format!("{}: {e}", dir.display()))?;
        Ok(Project { main, journal_path: dir.join("app.db-journal"), journal: Mutex::new(None), locks: Mutex::new(Locks::default()), freed: Condvar::new() })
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
            *j = Some(OpenOptions::new().read(true).write(true).create(true).truncate(false).open(&self.journal_path).ok()?);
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
        let (p, l) = (self.out_ptr.call(&mut self.store, ())?, self.out_len.call(&mut self.store, ())?);
        Ok(self.memory.data(&self.store).get(p as usize..(p + l) as usize).unwrap_or(&[]).to_vec())
    }

    /// A request, as fields (method, target, headers, body); its answer's (status, headers, body),
    /// or why there is none. `Err` of the outer result: the instance trapped, and is done.
    fn request(&mut self, asked: &Asked) -> Result<Result<Answered, String>, Error> {
        let mut fields = Vec::new();
        for field in [asked.method.as_bytes(), asked.target.as_bytes(), asked.headers.as_bytes(), &asked.body] {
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
        let text = |i: usize| parts.get(i).map(|p| String::from_utf8_lossy(p).into_owned()).unwrap_or_default();
        Ok(Ok(Answered { status: text(0).parse().unwrap_or(500), headers: text(1), body: parts.get(2).cloned().unwrap_or_default() }))
    }
}

// ---- The runner ----

struct Runner {
    engine: Engine,
    linker: Linker<State>,
    modules: Mutex<HashMap<PathBuf, (SystemTime, Module)>>,
    projects: Mutex<HashMap<PathBuf, Arc<Project>>>,
    idle: Mutex<HashMap<(PathBuf, PathBuf), Vec<Instance>>>,
}

static RUNNER: LazyLock<Result<Runner, String>> = LazyLock::new(runner);

/// How modules are compiled and run, the same for `--precompile` and the runner: a `.cwasm` loads
/// only into an engine configured as the one that made it.
fn config() -> Config {
    let mut config = Config::new();
    config.consume_fuel(true).epoch_interruption(true).signals_based_traps(false);
    // Without signals, bounds are checked in the code itself; the mitigations that rely on a fault
    // can't be had (wasmtime's documentation of `signals_based_traps`).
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
        .spawn(move || loop {
            std::thread::sleep(TICK);
            ticker.increment_epoch();
        })
        .map_err(|e| e.to_string())?;
    let linker = imports(&engine).map_err(|e| format!("wasm: {e}"))?;
    Ok(Runner { engine, linker, modules: Mutex::default(), projects: Mutex::default(), idle: Mutex::default() })
}

/// `--precompile IN OUT`: the module at `input` compiled for this server, written to `output` (a
/// `.cwasm`), which the runner then maps rather than compiles: no compiler's memory in the server.
pub fn precompile(input: &Path, output: &Path) -> Result<(), String> {
    let engine = Engine::new(&config()).map_err(|e| format!("wasm: {e}"))?;
    let bytes = fs::read(input).map_err(|e| format!("{}: {e}", input.display()))?;
    let compiled = engine.precompile_module(&bytes).map_err(|e| format!("{}: {e}", input.display()))?;
    fs::write(output, compiled).map_err(|e| format!("{}: {e}", output.display()))
}

/// The module at `path`, loaded once and kept until its file changes: a `.cwasm` mapped, anything
/// else compiled.
fn module_of(runner: &Runner, path: &str) -> Result<(PathBuf, SystemTime, Module), String> {
    let module_path = fs::canonicalize(path).map_err(|e| format!("{path}: {e}"))?;
    let version = fs::metadata(&module_path).and_then(|m| m.modified()).map_err(|e| format!("{path}: {e}"))?;
    let mut modules = runner.modules.lock().unwrap_or_else(|p| p.into_inner());
    if let Some((at, module)) = modules.get(&module_path)
        && *at == version
    {
        return Ok((module_path, version, module.clone()));
    }
    let started = Instant::now();
    let precompiled = module_path.extension().is_some_and(|extension| extension == "cwasm");
    let module = if precompiled {
        // A precompiled module is native code, mapped and run as it is: wasmtime checks that it was
        // made by this wasmtime with this configuration, not what it does. Only the embedding
        // app's own build makes these files (`--precompile`), and it names them, as it names the
        // server's own binary: a module's sandbox is its wasm, compiled by us; whoever can write a
        // `.cwasm` the app loads could as well write the server.
        unsafe { Module::deserialize_file(&runner.engine, &module_path) }
    } else {
        Module::from_file(&runner.engine, &module_path)
    }
    .map_err(|e| format!("{path}: {e}"))?;
    crate::logging::info(if precompiled { "wasm: loaded" } else { "wasm: compiled" }, &[("module", Value::from(path.to_string())), ("duration_ms", Value::from(started.elapsed().as_millis() as u64))]);
    modules.insert(module_path.clone(), (version, module.clone()));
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
pub fn migrate(module: &str, data: &str, http: Vec<String>, runtime: tokio::runtime::Handle) -> Result<(), String> {
    let runner = RUNNER.as_ref().map_err(Clone::clone)?;
    let (_, version, compiled) = module_of(runner, module)?;
    let (_, project) = project_of(runner, data)?;
    let mut instance = instantiate(runner, &compiled, version, project, module, http, runtime)?;
    let failed = |e: Error| format!("{module}: its migrations stopped: {}", stopped(&e));
    let step: TypedFunc<(), i32> = instance.instance.get_typed_func(&mut instance.store, MIGRATE).map_err(|e| format!("{module}: {e}"))?;
    if step.call(&mut instance.store, ()).map_err(failed)? != DONE {
        let why = instance.out().map_err(failed)?;
        return Err(format!("{module}: its migrations failed: {}", String::from_utf8_lossy(&why)));
    }
    Ok(())
}

/// Answers `asked` with its module, on its directory. Blocks: run it on a thread for blocking work.
pub fn respond(asked: Asked, runtime: tokio::runtime::Handle) -> Result<Answered, Refused> {
    let runner = RUNNER.as_ref().map_err(|why| Refused::Failed(why.clone()))?;
    let (module_path, version, module) = module_of(runner, &asked.module).map_err(Refused::Failed)?;
    let (data_path, project) = project_of(runner, &asked.data).map_err(Refused::Failed)?;
    let key = (module_path, data_path);
    let kept = {
        let mut idle = runner.idle.lock().unwrap_or_else(|p| p.into_inner());
        let list = idle.entry(key.clone()).or_default();
        list.retain(|instance| instance.version == version);
        list.pop()
    };
    let mut instance = match kept {
        Some(instance) => instance,
        None => start(runner, &module, version, project, &asked, runtime)?,
    };
    instance.store.data_mut().http = asked.http.clone();
    match instance.request(&asked) {
        Ok(answer) => {
            let mut idle = runner.idle.lock().unwrap_or_else(|p| p.into_inner());
            let list = idle.entry(key).or_default();
            if list.len() < IDLE_EACH {
                list.push(instance);
            }
            answer.map_err(Refused::Failed)
        }
        // A trap: the instance is done (its locks are given back as it goes).
        Err(trap) => Err(Refused::Failed(format!("{}: the app stopped: {}", asked.module, stopped(&trap)))),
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
fn instantiate(runner: &Runner, module: &Module, version: SystemTime, project: Arc<Project>, name: &str, http: Vec<String>, runtime: tokio::runtime::Handle) -> Result<Instance, String> {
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
fn start(runner: &Runner, module: &Module, version: SystemTime, project: Arc<Project>, asked: &Asked, runtime: tokio::runtime::Handle) -> Result<Instance, Refused> {
    let mut made = instantiate(runner, module, version, project, &asked.module, asked.http.clone(), runtime).map_err(Refused::Failed)?;
    let failed = |e: Error| Refused::Failed(format!("{}: its start stopped: {}", asked.module, stopped(&e)));
    made.store.set_fuel(FUEL).map_err(|e| failed(e))?;
    made.store.set_epoch_deadline(DEADLINE_TICKS);
    let step: TypedFunc<(), i32> = made.instance.get_typed_func(&mut made.store, START).map_err(|e| Refused::Failed(format!("{}: {e}", asked.module)))?;
    let code = step.call(&mut made.store, ()).map_err(|e| failed(e))?;
    if code == DONE {
        return Ok(made);
    }
    let said = String::from_utf8_lossy(&made.out().map_err(|e| failed(e))?).into_owned();
    if code == NOT_MIGRATED {
        Err(Refused::NotMigrated(said))
    } else {
        Err(Refused::Failed(format!("{}: its start failed: {said}", asked.module)))
    }
}

// ---- The imports ----

fn memory(c: &mut Caller<'_, State>) -> Result<Memory, Error> {
    c.get_export("memory").and_then(|e| e.into_memory()).ok_or_else(|| Error::msg("the module has no memory"))
}

fn text(c: &mut Caller<'_, State>, ptr: i32, len: i32) -> Result<String, Error> {
    let m = memory(c)?;
    let bytes = m.data(&*c).get(ptr as usize..(ptr as usize).saturating_add(len as usize)).ok_or_else(|| Error::msg("out of bounds"))?;
    Ok(String::from_utf8_lossy(bytes).into_owned())
}

fn imports(engine: &Engine) -> Result<Linker<State>, Error> {
    let mut l = Linker::new(engine);
    l.func_wrap("rocx", "file_read", |mut c: Caller<'_, State>, id: i32, off: i64, ptr: i32, len: i32| -> Result<i32, Error> {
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
            let to = m.data_mut(&mut c).get_mut(ptr as usize..ptr as usize + got as usize).ok_or_else(|| Error::msg("out of bounds"))?;
            to.copy_from_slice(&buf[..got as usize]);
        }
        Ok(got)
    })?;
    l.func_wrap("rocx", "file_write", |mut c: Caller<'_, State>, id: i32, off: i64, ptr: i32, len: i32| -> Result<i32, Error> {
        let m = memory(&mut c)?;
        let bytes = m.data(&c).get(ptr as usize..ptr as usize + len.max(0) as usize).ok_or_else(|| Error::msg("out of bounds"))?.to_vec();
        Ok(c.data().project.with_file(id, true, |f| f.write_all_at(&bytes, off as u64).is_err() as i32).unwrap_or(1))
    })?;
    l.func_wrap("rocx", "file_size", |c: Caller<'_, State>, id: i32| -> i64 {
        c.data().project.with_file(id, false, |f| f.metadata().map(|m| m.len() as i64).unwrap_or(-1)).unwrap_or(0)
    })?;
    l.func_wrap("rocx", "file_truncate", |c: Caller<'_, State>, id: i32, size: i64| -> i32 {
        c.data().project.with_file(id, true, |f| f.set_len(size as u64).is_err() as i32).unwrap_or(1)
    })?;
    l.func_wrap("rocx", "file_sync", |c: Caller<'_, State>, id: i32| -> i32 { c.data().project.with_file(id, false, |f| f.sync_all().is_err() as i32).unwrap_or(0) })?;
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
    l.func_wrap("rocx", "file_exists", |c: Caller<'_, State>, id: i32| -> i32 { if id == 0 { 1 } else { c.data().project.journal_path.exists() as i32 } })?;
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
    l.func_wrap("rocx", "check_reserved", |c: Caller<'_, State>| -> i32 { c.data().project.check_reserved() })?;
    l.func_wrap("rocx", "sleep_us", |_c: Caller<'_, State>, us: i64| std::thread::sleep(Duration::from_micros(us.clamp(0, 1_000_000) as u64)))?;
    l.func_wrap("rocx", "now_ms", |_c: Caller<'_, State>| -> i64 { SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0) })?;
    l.func_wrap("rocx", "random", |mut c: Caller<'_, State>, ptr: i32, len: i32| -> Result<(), Error> {
        use ring::rand::SecureRandom;
        let m = memory(&mut c)?;
        let to = m.data_mut(&mut c).get_mut(ptr as usize..ptr as usize + len.max(0) as usize).ok_or_else(|| Error::msg("out of bounds"))?;
        ring::rand::SystemRandom::new().fill(to).map_err(|_| Error::msg("no random bytes"))
    })?;
    l.func_wrap("rocx", "log_line", |mut c: Caller<'_, State>, level: i32, ptr: i32, len: i32| -> Result<(), Error> {
        let line = text(&mut c, ptr, len)?;
        let fields = [("module", Value::from(c.data().module.clone()))];
        match level {
            3.. => crate::logging::error(&line, &fields),
            2 => crate::logging::warn(&line, &fields),
            1 => crate::logging::info(&line, &fields),
            _ => crate::logging::debug(&line, &fields),
        }
        Ok(())
    })?;
    l.func_wrap("rocx", "guarded", |mut c: Caller<'_, State>, call: i32, data: i32| -> Result<i32, Error> {
        let sp = c.get_export("__stack_pointer").and_then(|e| e.into_global()).ok_or_else(|| Error::msg("the module has no stack pointer"))?;
        let before = sp.get(&mut c);
        let run = c.get_export(CALL).and_then(|e| e.into_func()).ok_or_else(|| Error::msg("the module has no rocx_call"))?.typed::<(i32, i32), ()>(&c)?;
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
    })?;
    l.func_wrap("rocx", "escape", |_c: Caller<'_, State>| -> Result<(), Error> { Err(Error::msg("escape")) })?;
    l.func_wrap("rocx", "http_fetch", |mut c: Caller<'_, State>, mp: i32, ml: i32, up: i32, ul: i32| -> Result<i32, Error> {
        let method = text(&mut c, mp, ml)?;
        let url = text(&mut c, up, ul)?;
        let fetched = fetch(&method, &url, &c.data().http, &c.data().runtime);
        Ok(match fetched {
            Ok((status, body)) => {
                c.data_mut().http_body = body;
                status as i32
            }
            Err(why) => {
                crate::logging::warn("wasm: a fetch refused", &[("module", Value::from(c.data().module.clone())), ("url", Value::from(url)), ("why", Value::from(why))]);
                -1
            }
        })
    })?;
    l.func_wrap("rocx", "http_len", |c: Caller<'_, State>| -> i32 { c.data().http_body.len() as i32 })?;
    l.func_wrap("rocx", "http_take", |mut c: Caller<'_, State>, ptr: i32| -> Result<(), Error> {
        let m = memory(&mut c)?;
        let body = std::mem::take(&mut c.data_mut().http_body);
        let to = m.data_mut(&mut c).get_mut(ptr as usize..ptr as usize + body.len()).ok_or_else(|| Error::msg("out of bounds"))?;
        to.copy_from_slice(&body);
        Ok(())
    })?;
    // The browser's start, which an app's server half never calls.
    l.func_wrap("env", "roc_mount", |_c: Caller<'_, State>, _out: i32| -> Result<(), Error> { Err(Error::msg("roc_mount isn't the server's")) })?;
    Ok(l)
}

/// Whether `ip` is one no fetch may reach unless its URL is allowed by address.
fn private(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => v4.is_private() || v4.is_loopback() || v4.is_link_local() || v4.is_unspecified() || v4.is_broadcast() || v4.octets()[0] == 100 && (v4.octets()[1] & 0xc0) == 64,
        IpAddr::V6(v6) => v6.is_loopback() || v6.is_unspecified() || (v6.segments()[0] & 0xfe00) == 0xfc00 || (v6.segments()[0] & 0xffc0) == 0xfe80 || v6.to_ipv4_mapped().is_some_and(|v4| private(IpAddr::V4(v4))),
    }
}

/// A module's fetch: a GET of a URL one of `allowed` begins, to an address that isn't private
/// unless the URL names it as an address; redirects are answers, not followed.
fn fetch(method: &str, url: &str, allowed: &[String], runtime: &tokio::runtime::Handle) -> Result<(u16, Vec<u8>), String> {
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
        let addresses: Vec<_> = runtime.block_on(tokio::net::lookup_host((name, port))).map_err(|e| e.to_string())?.collect();
        if addresses.iter().any(|a| private(a.ip())) {
            return Err(format!("{name} is a private address"));
        }
    }
    let outbound = client::Outbound::new(method, url, "", Vec::new())?;
    let fetched = runtime.block_on(client::fetch(outbound, Some(Duration::from_secs(10)), Some(8 << 20), false));
    match fetched {
        Ok(answer) => Ok((answer.status, answer.body)),
        Err(client::Failure::Http(why)) => Err(why),
        Err(client::Failure::TimedOut) => Err("timed out".into()),
        Err(client::Failure::TooLarge) => Err("too large".into()),
    }
}
