//! The CLI platform's host (`cli/platform`, which rocx is built on): Roc's memory, the program's
//! arguments, and the effects in `platform/Host.roc`. Threads of its own watch files (`watch`), wait
//! for children and read signals; each puts what it saw on one queue (`events`), which `Host.next!`
//! waits on. Roc runs on the main thread alone, and only it touches Roc's memory.
//!
//! The glue (`just glue`) names the result types after the first hosted function that returns
//! each, so adding one can rename them: the aliases below are the one place that follows.
//!
//! # Safety
//!
//! The unsafe blocks here and in the modules below rest on these, which their comments name:
//!
//! - **Roc's ABI.** The exports Roc calls (`roc_alloc` and its kin, `roc_dbg`,
//!   `roc_expect_failed`, `roc_crashed`, every `roc_host_*`) are called by the program's compiled
//!   Roc, on the main thread, with what its ABI promises: `bytes` readable for `len` bytes; to free
//!   or resize, what `roc_alloc` or `roc_realloc` gave, still allocated, with its alignment. A Str
//!   or list a hosted function is given comes with a reference the host owns, let go of once
//!   (`taken`, `taken_list`, `decref`); one the host makes for Roc (`roc_str`, `from_slice`) is
//!   handed over with its one reference.
//! - **C.** A C library call given plain numbers touches none of the host's memory; one given a
//!   pointer is given a live buffer of the length it says, or a NUL-terminated string, for the call.

// rustfmt leaves the glue as `just glue` writes it, which `just glue-check` compares.
#[rustfmt::skip]
#[path = "roc_platform_abi.rs"]
#[allow(clippy::all, clippy::undocumented_unsafe_blocks, unsafe_op_in_unsafe_fn)]
mod abi;
mod events;
mod http;
mod messages;
mod watch;
mod websocket;

use abi::{RocHost, RocList, RocStr};
use std::collections::HashMap;
use std::ffi::{CStr, c_char, c_int, c_void};
use std::io::{Read, Write};
use std::mem::ManuallyDrop;
use std::process::{Command, Stdio};
use std::ptr::NonNull;
use std::sync::{Mutex, OnceLock};
use std::time::{Instant, UNIX_EPOCH};

/// `Try({}, Str)`.
type UnitResult = abi::HostCopyResult;
type UnitPayload = abi::HostCopyResultPayload;
type UnitTag = abi::HostCopyResultTag;
/// `Try(Str, Str)`.
type TextResult = abi::HostReadResult;
type TextPayload = abi::HostReadResultPayload;
type TextTag = abi::HostReadResultTag;
/// `{ code : I32, out : Str, err : Str }`.
type Ran = abi::AnonStruct4789a1b2f954e45c;
/// `{ kind : U8, paths : List(Str), child : U64, code : I32, text : Str }`.
type Next = abi::HostNext;
/// `{ kind : U8, text : Str }`.
type Taken = abi::AnonStruct6c247d592941e0f4;

// ---- Roc's memory ----

fn host() -> RocHost {
    abi::make_roc_host(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_alloc(length: usize, alignment: usize) -> NonNull<c_void> {
    // SAFETY: Roc's ABI: Roc asks with a power-of-two alignment, and the glue's allocator checks
    // the size for overflow itself; it never reads the host context it is given (null).
    unsafe { abi::DefaultAllocators::roc_alloc(std::ptr::null_mut(), length, alignment) }
}

#[unsafe(no_mangle)]
#[allow(
    clippy::not_unsafe_ptr_arg_deref,
    reason = "Roc's allocator, called by Roc with what roc_alloc gave it"
)]
pub extern "C" fn roc_dealloc(ptr: *mut c_void, alignment: usize) {
    // SAFETY: Roc's ABI: `ptr` is what `roc_alloc` or `roc_realloc` gave, with its alignment.
    unsafe { abi::DefaultAllocators::roc_dealloc(std::ptr::null_mut(), ptr, alignment) }
}

#[unsafe(no_mangle)]
#[allow(
    clippy::not_unsafe_ptr_arg_deref,
    reason = "Roc's allocator, called by Roc with what roc_alloc gave it"
)]
pub extern "C" fn roc_realloc(
    ptr: *mut c_void,
    length: usize,
    alignment: usize,
) -> NonNull<c_void> {
    // SAFETY: Roc's ABI: `ptr` is what `roc_alloc` or `roc_realloc` gave, with its alignment.
    unsafe { abi::DefaultAllocators::roc_realloc(std::ptr::null_mut(), ptr, length, alignment) }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dbg(bytes: *const u8, len: usize) {
    eprintln!("[dbg] {}", text(bytes, len));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_expect_failed(bytes: *const u8, len: usize) {
    eprintln!("expect failed: {}", text(bytes, len));
}

/// A crash ends the program; its children end with it.
#[unsafe(no_mangle)]
pub extern "C" fn roc_crashed(bytes: *const u8, len: usize) {
    eprintln!("Roc crashed: {}", text(bytes, len));
    stop_children();
    std::process::exit(1);
}

fn text(bytes: *const u8, len: usize) -> String {
    // SAFETY: Roc's ABI: `bytes` is readable for `len` bytes for the call.
    String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(bytes, len) }).into_owned()
}

/// A Roc string's text, the string released (hosted arguments are the host's to release).
fn taken(value: RocStr) -> String {
    let owned = value.as_str().to_owned();
    // SAFETY: Roc's ABI: the hosted function owns this reference, let go of once, after the copy.
    unsafe { value.decref(&host()) };
    owned
}

fn taken_list(value: RocList<RocStr>) -> Vec<String> {
    let owned = value.as_slice().iter().map(|item| item.as_str().to_owned()).collect();
    // SAFETY: Roc's ABI: the hosted function owns this reference to the list (and so to its
    // Strs, which this lets go of with it), once, after the copies.
    unsafe { abi::decref_list_of_str(value, &host()) };
    owned
}

/// Bytes Roc handed over, copied, and Roc's released.
fn taken_bytes(bytes: abi::RocListWith<u8, false>) -> Vec<u8> {
    let copy = bytes.as_slice().to_vec();
    // SAFETY: Roc's ABI: the hosted function owns this reference to the list, let go of once,
    // after the copy.
    unsafe { bytes.decref(&host()) };
    copy
}

fn roc_str(value: &str) -> RocStr {
    RocStr::from_str(value, &host())
}

fn roc_list(values: &[String]) -> RocList<RocStr> {
    let items: Vec<RocStr> = values.iter().map(|value| roc_str(value)).collect();
    // SAFETY: a shallow copy, which `from_slice` asks to be the elements' only owner: each Str was
    // just made with one reference, which moves into the list (a `RocStr` has no `Drop`, so
    // `items` going lets go of none).
    unsafe { RocList::from_slice(&items, &host()) }
}

// ---- Starting and ending ----

/// The executable's entry: Roc links the program against this library, and the program has no
/// `main` of its own. Not under `cargo test`, whose harness has the `main`: the test executable keeps
/// nothing that calls into a program, so it links with none (`just test-engine` runs the host's
/// tests).
#[cfg_attr(not(test), unsafe(no_mangle))]
#[allow(
    clippy::not_unsafe_ptr_arg_deref,
    reason = "the process's entry, given its arguments by the C runtime"
)]
pub extern "C" fn main(argc: c_int, argv: *const *const c_char) -> c_int {
    events::catch_signals();
    let args: Vec<String> = (1..argc as isize)
        // SAFETY: the C runtime gives `main` `argc` NUL-terminated strings in `argv`, which live
        // as long as the process.
        .map(|i| unsafe { CStr::from_ptr(*argv.offset(i)) }.to_string_lossy().into_owned())
        .collect();
    // SAFETY: Roc's ABI: the program's `main!`, on the main thread, given a list it owns.
    let code = unsafe { abi::roc_main(roc_list(&args)) };
    let _ = std::io::stdout().flush();
    stop_children();
    code
}

// ---- Children ----

/// Children still running: their ids and process ids. A child's thread waits for it, takes it off,
/// and puts its end on the queue.
fn children() -> &'static Mutex<HashMap<u64, u32>> {
    static CHILDREN: OnceLock<Mutex<HashMap<u64, u32>>> = OnceLock::new();
    CHILDREN.get_or_init(|| Mutex::new(HashMap::new()))
}

/// SIGTERM to every child still running: none outlives the program.
fn stop_children() {
    for pid in children().lock().unwrap().values() {
        // SAFETY: C: numbers alone.
        unsafe { libc::kill(*pid as i32, libc::SIGTERM) };
    }
}

/// SIGTERM to every child still running, then a wait (up to `limit`) until each has ended: its
/// thread takes it off the list when it has.
fn stop_children_and_wait(limit: std::time::Duration) {
    stop_children();
    let until = Instant::now() + limit;
    while !children().lock().unwrap().is_empty() && Instant::now() < until {
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
}

fn exit_code(status: std::process::ExitStatus) -> i32 {
    use std::os::unix::process::ExitStatusExt;
    status.code().unwrap_or_else(|| 128 + status.signal().unwrap_or(0))
}

fn command(program: &str, args: &[String], cwd: &str, vars: &[String]) -> Command {
    let mut command = Command::new(program);
    command.args(args);
    if !cwd.is_empty() {
        command.current_dir(cwd);
    }
    // `NAME=value` adds a variable; an empty entry (`Cmd.clear_env`) clears what it has so far,
    // the server's own included, so only what comes after it is given.
    for var in vars {
        if var.is_empty() {
            command.env_clear();
        } else if let Some((name, value)) = var.split_once('=') {
            command.env(name, value);
        }
    }
    command
}

// ---- Hosted ----

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_write(to: u8, data: RocStr) {
    let data = taken(data);
    if to == 1 {
        let mut out = std::io::stdout().lock();
        let written = out.write_all(data.as_bytes()).and_then(|()| out.flush());
        // What reads rocx's output has gone (`rocx routes | head`): end as SIGPIPE ended rocx
        // before the host ignored it (128 + 13), its children with it, saying nothing.
        if matches!(&written, Err(error) if error.kind() == std::io::ErrorKind::BrokenPipe) {
            stop_children();
            std::process::exit(141);
        }
    } else {
        let _ = std::io::stderr().lock().write_all(data.as_bytes());
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_cwd() -> RocStr {
    roc_str(
        &std::env::current_dir().map(|dir| dir.to_string_lossy().into_owned()).unwrap_or_default(),
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_env_var(name: RocStr) -> RocStr {
    roc_str(&std::env::var(taken(name)).unwrap_or_default())
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_exe_path() -> RocStr {
    roc_str(
        &std::env::current_exe()
            .map(|path| path.to_string_lossy().into_owned())
            .unwrap_or_default(),
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_now_ms() -> u64 {
    static START: OnceLock<Instant> = OnceLock::new();
    START.get_or_init(Instant::now).elapsed().as_millis() as u64
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_now_ns() -> u64 {
    std::time::SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|since| since.as_nanos() as u64)
        .unwrap_or(0)
}

/// This program replaced by another; children stopped first. Only returns (why) when it couldn't.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_exec(
    program: RocStr,
    args: RocList<RocStr>,
    cwd: RocStr,
    vars: RocList<RocStr>,
) -> RocStr {
    use std::os::unix::process::CommandExt;
    let (program, args, cwd, vars) =
        (taken(program), taken_list(args), taken(cwd), taken_list(vars));
    stop_children_and_wait(std::time::Duration::from_secs(10));
    let _ = std::io::stdout().flush();
    let error = command(&program, &args, &cwd, &vars).exec();
    roc_str(&error.to_string())
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_sleep(ms: u64) {
    std::thread::sleep(std::time::Duration::from_millis(ms));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_stdin() -> RocStr {
    let mut input = Vec::new();
    let _ = std::io::stdin().lock().read_to_end(&mut input);
    roc_str(&String::from_utf8_lossy(&input))
}

/// One line of stdin, its line ending taken off; an error at the end of the input. Stdin's own
/// buffer keeps what was read past the line, for the next.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_stdin_line() -> TextResult {
    let mut line = Vec::new();
    let read = std::io::BufRead::read_until(&mut std::io::stdin().lock(), b'\n', &mut line);
    text_result(match read {
        Ok(0) => Err("the end of the input".to_string()),
        Ok(_) => {
            if line.ends_with(b"\n") {
                line.pop();
            }
            if line.ends_with(b"\r") {
                line.pop();
            }
            Ok(String::from_utf8_lossy(&line).into_owned())
        }
        Err(error) => Err(error.to_string()),
    })
}

/// Whether the file descriptor (0, 1, 2) is a terminal.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_is_terminal(fd: u8) -> bool {
    // SAFETY: C: a number alone.
    unsafe { libc::isatty(fd as c_int) == 1 }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_pid() -> u32 {
    std::process::id()
}

/// Whether the process is running: signal 0 checks it is there; one this user may not signal
/// (EPERM) is there too.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_alive(pid: u32) -> bool {
    // SAFETY: C: numbers alone.
    let sent = unsafe { libc::kill(pid as i32, 0) };
    sent == 0 || std::io::Error::last_os_error().raw_os_error() == Some(libc::EPERM)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_delete(path: RocStr) -> UnitResult {
    let path = taken(path);
    let path = std::path::Path::new(&path);
    unit_result(
        match std::fs::symlink_metadata(path) {
            Err(_) => Ok(()),
            Ok(meta) if meta.is_dir() => std::fs::remove_dir_all(path),
            Ok(_) => std::fs::remove_file(path),
        }
        .map_err(|error| error.to_string()),
    )
}

/// Makes the file only if nothing is there (`O_EXCL`): true when made, false when something was.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_create_new(path: RocStr, data: RocStr) -> abi::HostCreateNewResult {
    let (path, data) = (taken(path), taken(data));
    let made = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&path)
        .and_then(|mut file| file.write_all(data.as_bytes()));
    let (payload, tag) = match made {
        Ok(()) => (
            abi::HostCreateNewResultPayload { ok: ManuallyDrop::new(true) },
            abi::HostCreateNewResultTag::Ok,
        ),
        Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => (
            abi::HostCreateNewResultPayload { ok: ManuallyDrop::new(false) },
            abi::HostCreateNewResultTag::Ok,
        ),
        Err(error) => (
            abi::HostCreateNewResultPayload { err: ManuallyDrop::new(roc_str(&error.to_string())) },
            abi::HostCreateNewResultTag::Err,
        ),
    };
    abi::HostCreateNewResult { payload, tag }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_copy(from: RocStr, to: RocStr) -> UnitResult {
    let (from, to) = (taken(from), taken(to));
    unit_result(
        copy(std::path::Path::new(&from), std::path::Path::new(&to))
            .map_err(|error| error.to_string()),
    )
}

/// `File.brotli!` (D-229): `to` written as the file at `from` compressed by brotli at its best
/// (quality 11, a window of 2^22 bytes, as the `brotli` tool's default), beside it first and then
/// renamed into place, so a reader never sees half a copy.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_brotli(from: RocStr, to: RocStr) -> UnitResult {
    let (from, to) = (taken(from), taken(to));
    unit_result(brotli(std::path::Path::new(&from), std::path::Path::new(&to)))
}

fn brotli(from: &std::path::Path, to: &std::path::Path) -> Result<(), String> {
    let bytes = std::fs::read(from).map_err(|error| format!("{}: {error}", from.display()))?;
    let mut out = Vec::with_capacity(bytes.len() / 3);
    let params = brotli::enc::BrotliEncoderParams { quality: 11, lgwin: 22, ..Default::default() };
    brotli::BrotliCompress(&mut &bytes[..], &mut out, &params)
        .map_err(|error| error.to_string())?;
    let mut beside = to.as_os_str().to_owned();
    beside.push(".part");
    let beside = std::path::PathBuf::from(beside);
    std::fs::write(&beside, &out).map_err(|error| format!("{}: {error}", beside.display()))?;
    std::fs::rename(&beside, to).map_err(|error| format!("{}: {error}", to.display()))
}

/// `link` made a symbolic link to `target`: beside it first, then renamed over what is there (a
/// link or a file; a rename onto a directory fails, so one is never replaced).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_symlink(target: RocStr, link: RocStr) -> UnitResult {
    let (target, link) = (taken(target), taken(link));
    let partial = format!("{link}.{}.tmp", std::process::id());
    let _ = std::fs::remove_file(&partial);
    let made = std::os::unix::fs::symlink(&target, &partial).and_then(|()| {
        if std::fs::symlink_metadata(&link).is_ok_and(|meta| meta.is_dir()) {
            return Err(std::io::Error::other("a directory is there"));
        }
        std::fs::rename(&partial, &link)
    });
    if made.is_err() {
        let _ = std::fs::remove_file(&partial);
    }
    unit_result(made.map_err(|error| error.to_string()))
}

/// A file, or a directory and everything in it (a symbolic link as the link).
fn copy(from: &std::path::Path, to: &std::path::Path) -> std::io::Result<()> {
    let meta = std::fs::symlink_metadata(from)?;
    if meta.file_type().is_symlink() {
        let _ = std::fs::remove_file(to);
        return std::os::unix::fs::symlink(std::fs::read_link(from)?, to);
    }
    if meta.is_dir() {
        std::fs::create_dir_all(to)?;
        for entry in std::fs::read_dir(from)? {
            let entry = entry?;
            copy(&entry.path(), &to.join(entry.file_name()))?;
        }
        return Ok(());
    }
    if let Some(dir) = to.parent() {
        std::fs::create_dir_all(dir)?;
    }
    std::fs::copy(from, to).map(|_| ())
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_exists(path: RocStr) -> bool {
    std::path::Path::new(&taken(path)).exists()
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_is_dir(path: RocStr) -> bool {
    std::path::Path::new(&taken(path)).is_dir()
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_modified(path: RocStr) -> u64 {
    std::fs::metadata(taken(path))
        .and_then(|meta| meta.modified())
        .map(|at| at.duration_since(UNIX_EPOCH).map(|since| since.as_nanos() as u64).unwrap_or(0))
        .unwrap_or(0)
}

fn text_result(result: Result<String, String>) -> TextResult {
    match result {
        Ok(value) => TextResult {
            payload: TextPayload { ok: ManuallyDrop::new(roc_str(&value)) },
            tag: TextTag::Ok,
        },
        Err(why) => TextResult {
            payload: TextPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: TextTag::Err,
        },
    }
}

fn unit_result(result: Result<(), String>) -> UnitResult {
    match result {
        Ok(()) => UnitResult { payload: UnitPayload { ok: [] }, tag: UnitTag::Ok },
        Err(why) => UnitResult {
            payload: UnitPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: UnitTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_read(path: RocStr) -> TextResult {
    text_result(std::fs::read_to_string(taken(path)).map_err(|error| error.to_string()))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_read_bytes(path: RocStr) -> abi::HostReadBytesResult {
    match std::fs::read(taken(path)) {
        Ok(bytes) => abi::HostReadBytesResult {
            payload: abi::HostReadBytesResultPayload {
                // SAFETY: bytes are plain values: a shallow copy owns them outright.
                ok: ManuallyDrop::new(unsafe { abi::RocListWith::from_slice(&bytes, &host()) }),
            },
            tag: abi::HostReadBytesResultTag::Ok,
        },
        Err(error) => abi::HostReadBytesResult {
            payload: abi::HostReadBytesResultPayload {
                err: ManuallyDrop::new(roc_str(&error.to_string())),
            },
            tag: abi::HostReadBytesResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_real_path(path: RocStr) -> TextResult {
    text_result(
        std::fs::canonicalize(taken(path))
            .map(|real| real.to_string_lossy().into_owned())
            .map_err(|error| error.to_string()),
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_write_file(path: RocStr, data: RocStr) -> UnitResult {
    let (path, data) = (taken(path), taken(data));
    let path = std::path::Path::new(&path);
    unit_result(
        (|| {
            if let Some(dir) = path.parent().filter(|dir| !dir.as_os_str().is_empty()) {
                std::fs::create_dir_all(dir)?;
            }
            std::fs::write(path, data)
        })()
        .map_err(|error| error.to_string()),
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_write_bytes(
    path: RocStr,
    data: abi::RocListWith<u8, false>,
) -> UnitResult {
    let path = taken(path);
    let bytes = data.as_slice().to_vec();
    // SAFETY: Roc's ABI: the hosted function owns this reference, let go of once, after the copy.
    unsafe { data.decref(&host()) };
    let path = std::path::Path::new(&path);
    unit_result(
        (|| {
            if let Some(dir) = path.parent().filter(|dir| !dir.as_os_str().is_empty()) {
                std::fs::create_dir_all(dir)?;
            }
            std::fs::write(path, bytes)
        })()
        .map_err(|error| error.to_string()),
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_http_request(
    method: RocStr,
    url: RocStr,
    headers: RocList<RocStr>,
    body: abi::RocListWith<u8, false>,
) -> abi::HostHttpRequestResult {
    let (method, url, headers, body) =
        (taken(method), taken(url), taken_list(headers), taken_bytes(body));
    match http::request(&method, &url, &headers, &body) {
        Ok(answer) => abi::HostHttpRequestResult {
            payload: abi::HostHttpRequestResultPayload {
                ok: ManuallyDrop::new(abi::AnonStructD1699bdaa9628d69 {
                    // SAFETY: bytes are plain values: a shallow copy owns them outright.
                    body: unsafe { abi::RocListWith::from_slice(&answer.body, &host()) },
                    content_type: roc_str(&answer.content_type),
                    status: answer.status,
                }),
            },
            tag: abi::HostHttpRequestResultTag::Ok,
        },
        Err(why) => abi::HostHttpRequestResult {
            payload: abi::HostHttpRequestResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: abi::HostHttpRequestResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_free_port() -> abi::HostFreePortResult {
    match std::net::TcpListener::bind(("127.0.0.1", 0)).and_then(|listener| listener.local_addr()) {
        Ok(address) => abi::HostFreePortResult {
            payload: abi::HostFreePortResultPayload { ok: ManuallyDrop::new(address.port()) },
            tag: abi::HostFreePortResultTag::Ok,
        },
        Err(error) => abi::HostFreePortResult {
            payload: abi::HostFreePortResultPayload {
                err: ManuallyDrop::new(roc_str(&error.to_string())),
            },
            tag: abi::HostFreePortResultTag::Err,
        },
    }
}

/// Whether a server on this machine has `port`: one answers a connection on either loopback (a
/// server on [::1] alone, as some bind `localhost`, is where a browser's `localhost` goes first), or
/// 127.0.0.1 can't be bound, nor, when `everywhere` (a server for this network), 0.0.0.0 (std sets
/// SO_REUSEADDR, so a port only in TIME_WAIT counts as free).
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_port_taken(port: u16, everywhere: bool) -> bool {
    use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr, TcpListener, TcpStream};
    let wait = std::time::Duration::from_millis(300);
    let answers = |address: SocketAddr| TcpStream::connect_timeout(&address, wait).is_ok();
    answers((Ipv4Addr::LOCALHOST, port).into())
        || answers((Ipv6Addr::LOCALHOST, port).into())
        || TcpListener::bind((Ipv4Addr::LOCALHOST, port)).is_err()
        || (everywhere && TcpListener::bind((Ipv4Addr::UNSPECIFIED, port)).is_err())
}

/// The files this program holds locked (`File.lock!`), open until it ends: the lock is the open
/// descriptor's, so the system lets go of it when the program ends, however it ends. Never closed
/// before, so a lock is never let go of early; never deleted, so no other process can lock a new
/// file at the same path while this one holds the old one.
static LOCKED: Mutex<Vec<std::fs::File>> = Mutex::new(Vec::new());

/// `File.lock!`: an exclusive `flock` on the file at `path` (made when missing), taken without
/// waiting. std opens it with O_CLOEXEC, so no child the program starts holds it after its exec:
/// the lock ends with this program, not with a server it left running. Its number (one more than
/// its place in `LOCKED`); else `held` with the file's text, or why it can't be locked.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_lock(path: RocStr) -> abi::HostLockResult {
    use std::os::fd::AsRawFd;
    let path = taken(path);
    let failed = |held: bool, said: String| abi::HostLockResult {
        payload: abi::HostLockResultPayload {
            err: ManuallyDrop::new(abi::AnonStructFf9c1be4de8d45d4 { said: roc_str(&said), held }),
        },
        tag: abi::HostLockResultTag::Err,
    };
    let file = match std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(&path)
    {
        Ok(file) => file,
        Err(error) => return failed(false, error.to_string()),
    };
    // SAFETY: C: `flock` on a descriptor `file` owns and keeps open for this call; it reads or
    // writes no memory of ours.
    if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        let error = std::io::Error::last_os_error();
        if error.raw_os_error() == Some(libc::EWOULDBLOCK) {
            // Held: what the holder wrote, which may be half written or not yet there.
            let mut said = String::new();
            let _ = (&file).read_to_string(&mut said);
            return failed(true, said);
        }
        return failed(false, error.to_string());
    }
    let mut locked = LOCKED.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    locked.push(file);
    abi::HostLockResult {
        payload: abi::HostLockResultPayload { ok: ManuallyDrop::new(locked.len() as u64) },
        tag: abi::HostLockResultTag::Ok,
    }
}

/// `Lock.note!`: the text of the file locked as `id`, replaced through its locked descriptor.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_lock_note(id: u64, text: RocStr) -> UnitResult {
    use std::io::{Seek, SeekFrom};
    let text = taken(text);
    let locked = LOCKED.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let Some(mut file) = id.checked_sub(1).and_then(|at| locked.get(at as usize)) else {
        return unit_result(Err(format!("no lock {id}")));
    };
    unit_result(
        file.set_len(0)
            .and_then(|()| file.seek(SeekFrom::Start(0)))
            .and_then(|_| file.write_all(text.as_bytes()))
            .map_err(|error| error.to_string()),
    )
}

/// `Wasm.object!`: the app's object in the archive `roc build` wrote, ready to be linked alone (its
/// undefined functions imports), at `out`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_wasm_object(archive: RocStr, out: RocStr) -> UnitResult {
    let (archive, out) = (taken(archive), taken(out));
    unit_result(read_file(&archive).and_then(|bytes| {
        let object = rocx_split::app::object(&bytes)
            .and_then(rocx_split::wasm::wanted)
            .map_err(|error| error.to_string())?;
        write_file(std::path::Path::new(&out), &object)
    }))
}

/// `Wasm.app!` (D-226, D-279): the app's module at `linked` (its Roc, linked alone with its relocations
/// kept), written into `out` as `app.wasm`; where `paged`, cut by page and by `<Lazy>` part (D-254):
/// `app.wasm` is main then, each chunk `chunk-<hash>.wasm`, and the manifest `pages.txt`. Another
/// build's chunks and manifest there go. The answer is a line of what was made (`pages=72 parts=1
/// chunks=25 main=989085 moved=1873201`). An error says why it wasn't: nothing is written.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_wasm_app(linked: RocStr, out: RocStr, paged: bool) -> TextResult {
    let (linked, out) = (taken(linked), taken(out));
    text_result(app_wasm(&linked, std::path::Path::new(&out), paged))
}

/// `Wasm.engine!` (D-279): the engine's wasm at `linked` seen to leave the app its room, and copied into
/// `out` under its bytes' name, which is the answer (`engine-<hash>`). Another build's there goes.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_wasm_engine(linked: RocStr, out: RocStr) -> TextResult {
    let (linked, out) = (taken(linked), taken(out));
    text_result(read_file(&linked).and_then(|bytes| {
        let name = rocx_split::app::fits(&bytes).map_err(|error| error.to_string())?;
        put(std::path::Path::new(&out), "engine", &[(format!("{name}.wasm"), bytes)])?;
        Ok(name)
    }))
}

/// `Wasm.layout!`: `rocx_split::app::layout`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_wasm_layout() -> RocStr {
    roc_str(&rocx_split::app::layout())
}

fn read_file(path: &str) -> Result<Vec<u8>, String> {
    std::fs::read(path).map_err(|error| format!("{path}: {error}"))
}

/// Whole or not at all: what serves the file may be reading it.
fn write_file(path: &std::path::Path, bytes: &[u8]) -> Result<(), String> {
    let said = |error: std::io::Error| format!("{}: {error}", path.display());
    let mut partial = path.as_os_str().to_owned();
    partial.push(format!(".{}.tmp", std::process::id()));
    std::fs::write(&partial, bytes).map_err(said)?;
    std::fs::rename(&partial, path).map_err(said)
}

/// `files` in `out`, and no other `<kind>-<16 hex digits>.wasm`: another build's, which nothing of
/// this one names.
fn put(out: &std::path::Path, kind: &str, files: &[(String, Vec<u8>)]) -> Result<(), String> {
    std::fs::create_dir_all(out).map_err(|error| format!("{}: {error}", out.display()))?;
    for (name, bytes) in files {
        write_file(&out.join(name), bytes)?;
    }
    let stale = |name: &str| {
        name.strip_prefix(kind)
            .and_then(|rest| rest.strip_prefix('-')?.strip_suffix(".wasm"))
            .is_some_and(|hash| hash.len() == 16 && hash.bytes().all(|b| b.is_ascii_hexdigit()))
            && !files.iter().any(|(file, _)| file == name)
    };
    for entry in std::fs::read_dir(out).into_iter().flatten().flatten() {
        if entry.file_name().to_str().is_some_and(stale) {
            let _ = std::fs::remove_file(entry.path());
        }
    }
    Ok(())
}

fn app_wasm(linked: &str, out: &std::path::Path, paged: bool) -> Result<String, String> {
    let module = read_file(linked)?;
    let find: Option<rocx_split::pages::Finder> = paged.then_some(rocx_split::pages::listed);
    let made = rocx_split::split(&module, find, &rocx_split::Options::default())
        .map_err(|error| error.to_string())?;
    let moved: usize = made.chunks.iter().map(|chunk| chunk.bytes.len()).sum();
    put(out, "chunk", &made.files())?;
    if made.chunks.is_empty() {
        let _ = std::fs::remove_file(out.join("pages.txt"));
    }
    Ok(format!(
        "pages={} parts={} chunks={} main={} moved={moved}",
        made.pages.len(),
        made.parts.len(),
        made.chunks.len(),
        made.main.len()
    ))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_rename(from: RocStr, to: RocStr) -> UnitResult {
    let (from, to) = (taken(from), taken(to));
    unit_result(std::fs::rename(from, to).map_err(|error| error.to_string()))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_make_dirs(path: RocStr) -> UnitResult {
    unit_result(std::fs::create_dir_all(taken(path)).map_err(|error| error.to_string()))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_list(path: RocStr) -> abi::HostListResult {
    let listed = std::fs::read_dir(taken(path)).and_then(|entries| {
        let mut names = entries
            .map(|entry| entry.map(|entry| entry.file_name().to_string_lossy().into_owned()))
            .collect::<Result<Vec<_>, _>>()?;
        names.sort();
        Ok(names)
    });
    match listed {
        Ok(names) => abi::HostListResult {
            payload: abi::HostListResultPayload { ok: ManuallyDrop::new(roc_list(&names)) },
            tag: abi::HostListResultTag::Ok,
        },
        Err(error) => abi::HostListResult {
            payload: abi::HostListResultPayload {
                err: ManuallyDrop::new(roc_str(&error.to_string())),
            },
            tag: abi::HostListResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_run(
    program: RocStr,
    args: RocList<RocStr>,
    cwd: RocStr,
    vars: RocList<RocStr>,
    input: RocStr,
    mode: u8,
) -> abi::HostRunResult {
    let (program, args, cwd, vars, input) =
        (taken(program), taken_list(args), taken(cwd), taken_list(vars), taken(input));
    let ran = run(&program, &args, &cwd, &vars, input, mode);
    match ran {
        Ok((code, out, err)) => abi::HostRunResult {
            payload: abi::HostRunResultPayload {
                ok: ManuallyDrop::new(Ran { err: roc_str(&err), out: roc_str(&out), code }),
            },
            tag: abi::HostRunResultTag::Ok,
        },
        Err(error) => abi::HostRunResult {
            payload: abi::HostRunResultPayload {
                err: ManuallyDrop::new(roc_str(&error.to_string())),
            },
            tag: abi::HostRunResultTag::Err,
        },
    }
}

/// A command run to its end: its exit code, and its stdout and stderr (mode 0), both in one pipe
/// (1: `out`), or neither kept (2: this program's own). Its input is `input`, written by a thread of
/// its own while its output is read, so neither side waits on the other.
fn run(
    program: &str,
    args: &[String],
    cwd: &str,
    vars: &[String],
    input: String,
    mode: u8,
) -> std::io::Result<(i32, String, String)> {
    let mut command = command(program, args, cwd, vars);
    command.stdin(if input.is_empty() { Stdio::null() } else { Stdio::piped() });
    if mode == 2 {
        let mut child = command.spawn()?;
        feed(&mut child, input);
        return Ok((exit_code(child.wait()?), String::new(), String::new()));
    }
    if mode == 1 {
        // One pipe for stdout and stderr: what it wrote, in the order it wrote it.
        let (mut reader, writer) = std::io::pipe()?;
        command.stdout(writer.try_clone()?).stderr(writer);
        let mut child = command.spawn()?;
        // The pipe's write ends the command kept: reading ends when the child's do.
        drop(command);
        feed(&mut child, input);
        let mut output = Vec::new();
        reader.read_to_end(&mut output)?;
        return Ok((
            exit_code(child.wait()?),
            String::from_utf8_lossy(&output).into_owned(),
            String::new(),
        ));
    }
    command.stdout(Stdio::piped()).stderr(Stdio::piped());
    let mut child = command.spawn()?;
    feed(&mut child, input);
    let output = child.wait_with_output()?;
    Ok((
        exit_code(output.status),
        String::from_utf8_lossy(&output.stdout).into_owned(),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    ))
}

/// The child's input, written by a thread, then closed.
fn feed(child: &mut std::process::Child, input: String) {
    if let Some(mut stdin) = child.stdin.take() {
        std::thread::spawn(move || {
            let _ = stdin.write_all(input.as_bytes());
        });
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_spawn(
    program: RocStr,
    args: RocList<RocStr>,
    cwd: RocStr,
    vars: RocList<RocStr>,
    log: RocStr,
) -> abi::HostSpawnResult {
    let (program, args, cwd, vars, log) =
        (taken(program), taken_list(args), taken(cwd), taken_list(vars), taken(log));
    let mut command = command(&program, &args, &cwd, &vars);
    if !log.is_empty() {
        // Its stdout and stderr in one file, in the order it wrote them.
        let opened = std::fs::File::create(&log).and_then(|file| Ok((file.try_clone()?, file)));
        match opened {
            Ok((out, err)) => {
                command.stdout(out).stderr(err);
            }
            Err(error) => return spawn_failed(format!("{log}: {error}")),
        }
    }
    match command.spawn() {
        Ok(child) => {
            let id = next_child();
            wait_for(id, child);
            spawned(id)
        }
        Err(error) => spawn_failed(error.to_string()),
    }
}

fn next_child() -> u64 {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);
    NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}

/// The child on the list, and a thread that waits for it, takes it off and puts its end on the queue.
fn wait_for(id: u64, mut child: std::process::Child) {
    children().lock().unwrap().insert(id, child.id());
    std::thread::spawn(move || {
        let code = child.wait().map(exit_code).unwrap_or(-1);
        children().lock().unwrap().remove(&id);
        events::push(events::Event::Exited { child: id, code });
    });
}

fn spawned(id: u64) -> abi::HostSpawnResult {
    abi::HostSpawnResult {
        payload: abi::HostSpawnResultPayload { ok: ManuallyDrop::new(id) },
        tag: abi::HostSpawnResultTag::Ok,
    }
}

fn spawn_failed(why: String) -> abi::HostSpawnResult {
    abi::HostSpawnResult {
        payload: abi::HostSpawnResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
        tag: abi::HostSpawnResultTag::Err,
    }
}

/// A child whose stdin and stdout carry messages (`messages`): what it says comes as events, from
/// its id; its stderr goes to `log`, or nowhere.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_talk(
    program: RocStr,
    args: RocList<RocStr>,
    cwd: RocStr,
    vars: RocList<RocStr>,
    log: RocStr,
) -> abi::HostSpawnResult {
    let (program, args, cwd, vars, log) =
        (taken(program), taken_list(args), taken(cwd), taken_list(vars), taken(log));
    let mut command = command(&program, &args, &cwd, &vars);
    command.stdin(Stdio::piped()).stdout(Stdio::piped());
    if log.is_empty() {
        command.stderr(Stdio::null());
    } else {
        match std::fs::File::create(&log) {
            Ok(file) => {
                command.stderr(file);
            }
            Err(error) => return spawn_failed(format!("{log}: {error}")),
        }
    }
    match command.spawn() {
        Ok(mut child) => {
            let id = next_child();
            if let Some(input) = child.stdin.take() {
                messages::keep_input(id, input);
            }
            if let Some(output) = child.stdout.take() {
                messages::read_from(id, output);
            }
            wait_for(id, child);
            spawned(id)
        }
        Err(error) => spawn_failed(error.to_string()),
    }
}

/// One message: to this program's stdout (0), or to a talking child.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_say(to: u64, text: RocStr) -> UnitResult {
    unit_result(messages::say(to, &taken(text)))
}

/// This program's stdin, read as messages from 0 from now on.
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_listen() {
    messages::listen();
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_kill(id: u64, signal: i32) {
    if let Some(pid) = children().lock().unwrap().get(&id) {
        // SAFETY: C: numbers alone.
        unsafe { libc::kill(*pid as i32, signal) };
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_watch(dir: RocStr, skip: RocList<RocStr>) -> UnitResult {
    let (dir, skip) = (taken(dir), taken_list(skip));
    unit_result(watch::watch(&dir, skip))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_next(timeout_ms: u64) -> Next {
    let empty = || RocList::<RocStr>::empty();
    match events::next(timeout_ms) {
        None => Next { child: 0, paths: empty(), code: 0, kind: 0, text: RocStr::empty() },
        Some(events::Event::Changed(paths)) => {
            Next { child: 0, paths: roc_list(&paths), code: 0, kind: 1, text: RocStr::empty() }
        }
        Some(events::Event::Exited { child, code }) => {
            messages::forget(child);
            Next { child, paths: empty(), code, kind: 2, text: RocStr::empty() }
        }
        Some(events::Event::Signal(signal)) => {
            Next { child: 0, paths: empty(), code: signal, kind: 3, text: RocStr::empty() }
        }
        Some(events::Event::Message { from, text }) => {
            Next { child: from, paths: empty(), code: 0, kind: 4, text: roc_str(&text) }
        }
        Some(events::Event::Ended { from }) => {
            Next { child: from, paths: empty(), code: 0, kind: 5, text: RocStr::empty() }
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_ws_connect(url: RocStr) -> abi::HostSpawnResult {
    match websocket::connect(&taken(url)) {
        Ok(id) => abi::HostSpawnResult {
            payload: abi::HostSpawnResultPayload { ok: ManuallyDrop::new(id) },
            tag: abi::HostSpawnResultTag::Ok,
        },
        Err(why) => abi::HostSpawnResult {
            payload: abi::HostSpawnResultPayload { err: ManuallyDrop::new(roc_str(&why)) },
            tag: abi::HostSpawnResultTag::Err,
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_ws_send(socket: u64, text: RocStr) -> UnitResult {
    unit_result(websocket::send(socket, &taken(text)))
}

fn taken_message(got: websocket::Taken) -> Taken {
    match got {
        websocket::Taken::Message(text) => Taken { text: roc_str(&text), kind: 0 },
        websocket::Taken::Timeout => Taken { text: roc_str(""), kind: 1 },
        websocket::Taken::Closed(why) => Taken { text: roc_str(&why), kind: 2 },
        websocket::Taken::NotAnObject => Taken { text: roc_str(""), kind: 3 },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_ws_request(socket: u64, object: RocStr, timeout_ms: u64) -> Taken {
    taken_message(websocket::request(socket, &taken(object), timeout_ms))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_ws_receive(socket: u64, timeout_ms: u64) -> Taken {
    taken_message(websocket::receive(socket, timeout_ms))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_host_ws_close(socket: u64) {
    websocket::close(socket);
}
