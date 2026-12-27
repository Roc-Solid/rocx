//! An app's wasm as rocx links it: the app's Roc alone, over the memory, the table and the stack of
//! what runs it (a browser's engine.wasm; on a phone, native/module's wasm), which the page side
//! (web/engine.js's `beside`) and the phones' host (native/core's machine.rs) load first.
//!
//! - **Where it is.** The linker gives it fixed places (`DATA_AT`, `SLOTS_AT`): below them is what
//!   runs it, above them memory it may take. So the app's code holds plain addresses and slots, and
//!   its chunks (D-226) are written where they were.
//! - **What it says of itself** (`SECTION`, a custom section): how many pages of memory and places in
//!   the table there must be before it is instantiated, and the places of its two entries,
//!   `roc_mount` and `roc_run`, which what runs it calls through the table.
//! - **Its stack** is what runs it's: the linker gives it a stack pointer of its own, its first
//!   global, which `emit` makes an import.

use crate::Error;
use crate::wasm::{self, Kind, Module, Unsupported};

/// Where the app's data starts: past what runs it, whose stack is the first MiB.
pub const DATA_AT: u32 = 2 << 20;
/// The app's first place in the table.
pub const SLOTS_AT: u32 = 4096;
/// The custom section that says what the app needs: four numbers (LEB128), the memory's pages, the
/// table's places, and the places of `roc_mount` and `roc_run`.
pub const SECTION: &str = "rocx.app";
/// The stack pointer's name, its export by the linker and its import from `ENV`.
pub const STACK: &str = "__stack_pointer";
pub const ENV: &str = "env";

/// The app's entries, functions by index: `roc_mount`, `roc_run`.
pub fn entries(module: &Module) -> Result<[u32; 2], Error> {
    let named = |name: &str, kind: Kind| {
        module.exports.iter().find(|export| export.kind == kind && export.name == name)
    };
    let stack = named(STACK, Kind::Global).is_some_and(|stack| {
        let global = module.globals[stack.index as usize];
        stack.index == 0 && global.mutable && global.value_type == 0x7f
    });
    let own = module.imported_globals == 0 && module.imported_memory && module.imported_table;
    match (named("roc_mount", Kind::Function), named("roc_run", Kind::Function)) {
        (Some(mount), Some(run)) if stack && own => Ok([mount.index, run.index]),
        _ => Err(Error::Unsupported(Unsupported::App)),
    }
}

/// `SECTION`'s contents, its name first.
pub fn said(pages: u32, places: u32, entries: [u32; 2]) -> Vec<u8> {
    let mut out = Vec::new();
    wasm::name(&mut out, SECTION);
    [pages, places, entries[0], entries[1]].into_iter().for_each(|each| wasm::leb(&mut out, each));
    out
}

/// The object in the archive `roc build` writes for an app (its platform's wasm32 output, `Archive`):
/// the first member that is a wasm. An archive is `!<arch>`, then each member's header of 60 bytes and
/// its contents, to an even length; BSD's `#1/<n>` puts a name of n bytes before the contents.
pub fn object(archive: &[u8]) -> Result<&[u8], Error> {
    const HEADER: usize = 60;
    let wrong = |at: usize| Error::Malformed { at, what: "an archive with the app's object in it" };
    let mut at = 8;
    if !archive.starts_with(b"!<arch>\n") {
        return Err(wrong(0));
    }
    while let Some(header) = archive.get(at..at + HEADER) {
        let number = |text: &[u8]| {
            std::str::from_utf8(text).ok().and_then(|text| text.trim_end().parse::<usize>().ok())
        };
        let size = number(&header[48..58]).ok_or(wrong(at))?;
        let contents = archive.get(at + HEADER..at + HEADER + size).ok_or(wrong(at))?;
        let named = header.strip_prefix(b"#1/").and_then(|rest| number(&rest[..13])).unwrap_or(0);
        let contents = contents.get(named..).ok_or(wrong(at))?;
        if contents.starts_with(b"\0asm") {
            return Ok(contents);
        }
        at += HEADER + size.next_multiple_of(2);
    }
    Err(wrong(at))
}

/// Sees that `engine`, what an app runs over, linked, ends below the app (`DATA_AT`, `SLOTS_AT`), and
/// that it exports its memory and its table. Its name by its bytes: `engine-<16 hex digits>`.
pub fn fits(engine: &[u8]) -> Result<String, Error> {
    let module = Module::read(engine)?;
    let exported = |kind: Kind| module.exports.iter().any(|export| export.kind == kind);
    let below = module.memory.min <= DATA_AT / 65536 && module.table.min <= SLOTS_AT;
    if !below || !exported(Kind::Memory) || !exported(Kind::Table) {
        return Err(Error::Unsupported(Unsupported::Engine));
    }
    Ok(format!("engine-{:016x}", crate::hash(engine)))
}

/// Where an app is and what it says, as text: another layout is another contract between an app and
/// what runs it, which an app installed on a phone keeps for its updates (`Updates.host!`).
pub fn layout() -> String {
    format!("{SECTION} {DATA_AT} {SLOTS_AT}")
}
