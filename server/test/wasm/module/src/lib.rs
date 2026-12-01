//! A module as `Wasm.migrate!` and `Wasm.respond!` run them (server/host's wasm.rs), for
//! server/test/wasm.test.mjs: the contract's exports (server/README.md, "The module's contract":
//! `rocx_migrate`, `rocx_start`, `rocx_handle`, `rocx_input`, `rocx_output_ptr`,
//! `rocx_output_len`, `rocx_call`) and the host's imports, with no app. Its one migration writes a
//! mark in its database file (at byte 64); its start refuses (`2`, naming the migration) until the
//! mark is there. Each path asks one thing of the host:
//!
//! - `/hello`: an answer, the request's method and target in it.
//! - `/count`: a number in its database file, read and written under the host's locks (SHARED and
//!   RESERVED before reading, as SQLite's `BEGIN IMMEDIATE`; EXCLUSIVE to write), so requests at
//!   once on several instances each add one.
//! - `/crash`: a guarded call that escapes (a crash, caught): answered 500.
//! - `/spin`: a loop with no end, which the request's deadline or fuel ends.
//! - `/grow`: 256 MiB more memory, past the instance's cap: refused; `/grow?<pages>`, that many
//!   pages of 64 KiB: the old size in pages, or -1 when refused.
//! - `/sleep?<ms>`: holds its instance that long, then answers.
//! - `/fetch?<url>`: a GET through the host: its status, or -1 when it was refused.
//! - `/journal`: writes its journal file, then deletes it: whether it was there between.
//!
//! # Safety
//!
//! The unsafe blocks rest on two things, which their comments name:
//!
//! - **One call.** An instance runs one call at a time on its one thread (server/host's runner),
//!   and the host writes the request into `SCRATCH` (`rocx_input`'s room) only before
//!   `rocx_handle`, and reads `OUT` only after a call returns: while a call runs, these statics are
//!   its alone, and each `&`/`&mut` of one is taken where no other of the same is alive.
//! - **The host.** Each import is server/host's wasm.rs's, as declared: a pointer and length are a
//!   live part of this memory it reads or writes during the call alone; `guarded` calls
//!   `rocx_call(call, data)` with what it was given, and `escape` throws back to it.

#![no_std]

use core::ptr::addr_of_mut;

#[link(wasm_import_module = "rocx")]
unsafe extern "C" {
    fn file_read(id: i32, off: i64, ptr: *mut u8, len: i32) -> i32;
    fn file_write(id: i32, off: i64, ptr: *const u8, len: i32) -> i32;
    fn file_sync(id: i32) -> i32;
    fn file_delete(id: i32) -> i32;
    fn file_exists(id: i32) -> i32;
    fn lock(level: i32) -> i32;
    fn unlock(level: i32) -> i32;
    fn log_line(level: i32, ptr: *const u8, len: usize);
    fn guarded(call: usize, data: usize) -> i32;
    fn escape() -> !;
    fn http_fetch(method: *const u8, method_len: usize, url: *const u8, url_len: usize) -> i32;
    fn sleep_us(us: i64);
}

#[panic_handler]
fn panicked(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut SCRATCH: [u8; 16384] = [0; 16384];
static mut OUT: [u8; 16384] = [0; 16384];
static mut OUT_LEN: usize = 0;

/// Where the migration's mark is, and what it says.
const MARK_AT: i64 = 64;
const MARK: &[u8; 8] = b"migrated";

fn migrated() -> bool {
    let mut bytes = [0u8; 8];
    // SAFETY: The host: `file_read` writes at most 8 bytes, into `bytes`.
    unsafe { file_read(0, MARK_AT, bytes.as_mut_ptr(), 8) == 8 && &bytes == MARK }
}

/// The one migration: the mark, written under the exclusive lock.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_migrate() -> i32 {
    // SAFETY: The host: numbers, and the mark and a message, static bytes it reads.
    unsafe {
        while lock(1) != 0 || lock(2) != 0 || lock(4) != 0 {
            sleep_us(1000);
        }
        if !migrated() {
            file_write(0, MARK_AT, MARK.as_ptr(), 8);
            file_sync(0);
            let said = b"the test module migrated: test/0001";
            log_line(1, said.as_ptr(), said.len());
        }
        unlock(0);
    }
    // SAFETY: One call: the statics are this call's.
    unsafe { OUT_LEN = 0 };
    0
}

/// An instance's start: refused, naming the migration, until it has run.
#[unsafe(no_mangle)]
pub extern "C" fn rocx_start() -> i32 {
    if !migrated() {
        let names = b"test/0001";
        // SAFETY: One call: `OUT` is this call's, and 16 KiB holds the name.
        unsafe {
            core::ptr::copy_nonoverlapping(
                names.as_ptr(),
                addr_of_mut!(OUT) as *mut u8,
                names.len(),
            );
            OUT_LEN = names.len();
        }
        return 2;
    }
    let said = b"the test module started";
    // SAFETY: The host: static bytes it reads.
    unsafe { log_line(1, said.as_ptr(), said.len()) };
    0
}
#[unsafe(no_mangle)]
pub extern "C" fn rocx_input(_len: usize) -> *mut u8 {
    addr_of_mut!(SCRATCH) as *mut u8
}
#[unsafe(no_mangle)]
pub extern "C" fn rocx_output_ptr() -> *const u8 {
    addr_of_mut!(OUT) as *const u8
}
#[unsafe(no_mangle)]
pub extern "C" fn rocx_output_len() -> usize {
    // SAFETY: One call: read after the call that set it returned.
    unsafe { OUT_LEN }
}
#[unsafe(no_mangle)]
pub extern "C" fn rocx_call(call: usize, data: usize) {
    // SAFETY: The host: `call` is what `rocx_handle` gave `guarded` (`crashing`'s address), given
    // back as it was.
    let call: extern "C" fn(usize) = unsafe { core::mem::transmute(call) };
    call(data)
}

extern "C" fn crashing(_: usize) {
    // SAFETY: The host: called only inside `guarded` (`/crash`), whose call catches the throw; the
    // frames between hold nothing to drop.
    unsafe { escape() }
}

/// The `at`th field of the request: a u32 length, then its bytes.
fn field(at: usize) -> &'static [u8] {
    // SAFETY: One call: the host wrote the request before this call, and nothing writes `SCRATCH`
    // while it runs, so a shared reference for the call's length is sound.
    let scratch = unsafe { &*addr_of_mut!(SCRATCH) };
    let mut from = 0;
    for index in 0..=at {
        let len = u32::from_le_bytes([
            scratch[from],
            scratch[from + 1],
            scratch[from + 2],
            scratch[from + 3],
        ]) as usize;
        if index == at {
            return &scratch[from + 4..from + 4 + len];
        }
        from += 4 + len;
    }
    &[]
}

struct Out(usize);
impl Out {
    fn put(&mut self, bytes: &[u8]) {
        // SAFETY: One call: `OUT` is this call's, and no other reference to it is alive (the
        // request's fields are `SCRATCH`'s).
        let out = unsafe { &mut *addr_of_mut!(OUT) };
        out[self.0..self.0 + 4].copy_from_slice(&(bytes.len() as u32).to_le_bytes());
        out[self.0 + 4..self.0 + 4 + bytes.len()].copy_from_slice(bytes);
        self.0 += 4 + bytes.len();
    }
}

fn number(mut n: i64, buf: &mut [u8; 24]) -> &[u8] {
    let negative = n < 0;
    n = n.abs();
    let mut at = buf.len();
    loop {
        at -= 1;
        buf[at] = b'0' + (n % 10) as u8;
        n /= 10;
        if n == 0 {
            break;
        }
    }
    if negative {
        at -= 1;
        buf[at] = b'-';
    }
    &buf[at..]
}

fn answer(status: &[u8], body: &[&[u8]]) -> i32 {
    let mut out = Out(0);
    out.put(status);
    out.put(b"content-type: text/plain");
    let mut joined = [0u8; 4096];
    let mut at = 0;
    for part in body {
        joined[at..at + part.len()].copy_from_slice(part);
        at += part.len();
    }
    out.put(&joined[..at]);
    // SAFETY: One call: the statics are this call's.
    unsafe { OUT_LEN = out.0 };
    0
}

/// The decimal number `digits` say (0 for none).
fn parsed(digits: &[u8]) -> i64 {
    digits.iter().take_while(|b| b.is_ascii_digit()).fold(0, |n, b| n * 10 + (b - b'0') as i64)
}

#[unsafe(no_mangle)]
pub extern "C" fn rocx_handle() -> i32 {
    let (method, target) = (field(0), field(1));
    let path = target.split(|b| *b == b'?').next().unwrap_or(b"");
    let query = target.splitn(2, |b| *b == b'?').nth(1).unwrap_or(b"");
    let mut buf = [0u8; 24];
    match path {
        b"/hello" => answer(b"200", &[b"hello from the module: ", method, b" ", target]),
        // SAFETY: The host: numbers, and an 8-byte buffer of this frame's to read into or write from.
        b"/count" => unsafe {
            // As SQLite's `BEGIN IMMEDIATE`: RESERVED before reading, giving SHARED back when
            // another writer has it, so no two read the same number.
            loop {
                while lock(1) != 0 {
                    sleep_us(1000);
                }
                if lock(2) == 0 {
                    break;
                }
                unlock(0);
                sleep_us(1000);
            }
            let mut bytes = [0u8; 8];
            let got = file_read(0, 0, bytes.as_mut_ptr(), 8);
            let n = if got == 8 { i64::from_le_bytes(bytes) } else { 0 } + 1;
            while lock(4) != 0 {
                sleep_us(1000);
            }
            file_write(0, 0, n.to_le_bytes().as_ptr(), 8);
            file_sync(0);
            unlock(0);
            answer(b"200", &[number(n, &mut buf)])
        },
        b"/crash" => {
            // SAFETY: The host: `guarded` calls `rocx_call` with `crashing`, which escapes.
            let ended = unsafe { guarded(crashing as extern "C" fn(usize) as usize, 0) };
            answer(b"500", &[b"crashed, and caught: ", number(ended as i64, &mut buf)])
        }
        b"/spin" => {
            let mut n: u64 = 0;
            loop {
                n = core::hint::black_box(n.wrapping_add(1));
            }
        }
        b"/grow" => {
            let pages = if query.is_empty() { 4096 } else { parsed(query) as usize };
            let grown = core::arch::wasm32::memory_grow(0, pages);
            answer(b"200", &[b"grown: ", number(grown as i64, &mut buf)])
        }
        b"/sleep" => {
            let mut left = parsed(query) * 1000;
            while left > 0 {
                let now = left.min(1_000_000);
                // SAFETY: The host: a number alone.
                unsafe { sleep_us(now) };
                left -= now;
            }
            answer(b"200", &[b"slept"])
        }
        b"/fetch" => {
            // SAFETY: The host: two slices it reads, a static one and the request's.
            let status = unsafe { http_fetch(b"GET".as_ptr(), 3, query.as_ptr(), query.len()) };
            answer(b"200", &[b"fetched: ", number(status as i64, &mut buf)])
        }
        // SAFETY: The host: numbers, and static bytes it reads.
        b"/journal" => unsafe {
            file_write(1, 0, b"journal".as_ptr(), 7);
            let there = file_exists(1);
            file_delete(1);
            let gone = file_exists(1) == 0;
            answer(
                b"200",
                &[
                    b"journal there: ",
                    number(there as i64, &mut buf),
                    b", gone after: ",
                    number(gone as i64, &mut [0u8; 24]),
                ],
            )
        },
        _ => answer(b"404", &[b"no such path"]),
    }
}
