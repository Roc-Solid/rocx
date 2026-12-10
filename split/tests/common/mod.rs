//! Small modules made from bytes, as wasm-ld writes one with `--emit-relocs`: every index and
//! address in code a five-byte field, a symbol for each function, data object and global, and a
//! relocation for each field. And a way to run a split in Node.
//!
//! A fixture has the shape of a paged root (D-226): `run(page)` in main reads the page's item from
//! a list, the item's static callable, the slot in it, and calls through the table. The list's
//! last item is a function nothing calls, whose body names the marker string.

#![allow(dead_code, reason = "each test file uses some of it")]

use rocx_split::{Split, pages};
use std::path::PathBuf;
use std::process::Command;

/// `() -> i32` and `(i32) -> i32`: a fixture's two types.
pub const NO_ARGS: u32 = 0;
pub const ONE_ARG: u32 = 1;

/// One piece of a function's body.
pub enum Op {
    /// Bytes as they are.
    Raw(Vec<u8>),
    /// `i32.const`, a plain number.
    Const(i32),
    /// `call` of a function, by its index.
    Call(u32),
    /// `i32.const` of a function's slot in the table.
    Slot(u32),
    /// `i32.const` of a data object's address, and so far into it.
    Addr(usize, i32),
    /// `global.get`.
    Get(u32),
    /// `global.set`.
    Set(u32),
    /// `call_indirect` of a type, through the table.
    Indirect(u32),
    /// `return_call` of a function, by its index.
    TailCall(u32),
    /// `global.get` of a global that holds a data object's address (an entry of the linker's
    /// GOT): its relocation names the object, not the global.
    GotData(u32, usize),
}

pub const ADD: u8 = 0x6a;
pub const DROP: u8 = 0x1a;
/// `i32.load` and `i32.store` of four aligned bytes at no offset.
pub const LOAD: [u8; 3] = [0x28, 2, 0];
pub const STORE: [u8; 3] = [0x36, 2, 0];

/// What code runs to show a part (`Fixture::part`): the slot in its callable, called through the
/// table, as `Html.lazy` opens its box once the part's code is in.
pub fn open(callable: usize) -> Vec<Op> {
    vec![Op::Addr(callable, 0), Op::Raw(LOAD.to_vec()), Op::Indirect(NO_ARGS)]
}

/// One piece of a data object.
pub enum Datum {
    Bytes(Vec<u8>),
    /// A function's slot, four bytes.
    Slot(u32),
    /// A data object's address, four bytes.
    Addr(usize),
}

pub struct Function {
    pub name: String,
    pub type_index: u32,
    pub ops: Vec<Op>,
}

pub struct Object {
    pub name: String,
    pub parts: Vec<Datum>,
    /// Zero bytes after it that no symbol covers.
    pub padding: usize,
}

pub struct Global {
    /// `None`: imported, from `env`, by this name.
    pub imported: Option<&'static str>,
    pub mutable: bool,
    pub value: i32,
    /// Its value is this data object's address instead.
    pub address_of: Option<usize>,
}

pub struct Fixture {
    /// Imported functions, from `env`: name and type. They come first in the functions' indices.
    pub imports: Vec<(&'static str, u32)>,
    pub functions: Vec<Function>,
    /// Imported globals first, as wasm numbers them.
    pub globals: Vec<Global>,
    /// Exported functions: name and index.
    pub exports: Vec<(&'static str, u32)>,
    pub start: Option<u32>,
    pub objects: Vec<Object>,
    /// The functions that are the host's, by name.
    pub host: Vec<&'static str>,
    /// Other custom sections: name and contents.
    pub customs: Vec<(&'static str, Vec<u8>)>,
    /// The string the list's last item names.
    pub marker: String,
}

/// The address the data starts at, and the object the list is.
const DATA: u32 = 1024;
pub const LIST: usize = 0;

fn leb(out: &mut Vec<u8>, mut number: u32) {
    loop {
        let byte = (number & 0x7f) as u8;
        number >>= 7;
        if number == 0 {
            out.push(byte);
            return;
        }
        out.push(byte | 0x80);
    }
}

fn sleb(out: &mut Vec<u8>, mut number: i32) {
    loop {
        let byte = (number & 0x7f) as u8;
        number >>= 7;
        if (number == 0 && byte & 0x40 == 0) || (number == -1 && byte & 0x40 != 0) {
            out.push(byte);
            return;
        }
        out.push(byte | 0x80);
    }
}

/// A number as a relocated field: five bytes, padded.
fn field(out: &mut Vec<u8>, number: u32, signed: bool) {
    for index in 0..4 {
        out.push(((number >> (7 * index)) & 0x7f) as u8 | 0x80);
    }
    let last = (number >> 28) as u8;
    out.push(if signed && number & 0x8000_0000 != 0 { last | 0x70 } else { last });
}

fn name(out: &mut Vec<u8>, text: &str) {
    leb(out, text.len() as u32);
    out.extend_from_slice(text.as_bytes());
}

fn section(out: &mut Vec<u8>, id: u8, payload: &[u8]) {
    out.push(id);
    leb(out, payload.len() as u32);
    out.extend_from_slice(payload);
}

fn custom(out: &mut Vec<u8>, title: &str, contents: &[u8]) {
    let mut payload = Vec::new();
    name(&mut payload, title);
    payload.extend_from_slice(contents);
    section(out, 0, &payload);
}

/// A relocation entry: its type, where, its symbol, its addend if its type has one.
struct Reloc {
    kind: u8,
    offset: u32,
    symbol: u32,
    addend: Option<i32>,
}

fn relocs(out: &mut Vec<u8>, title: &str, target: u32, entries: &[Reloc]) {
    let mut payload = Vec::new();
    leb(&mut payload, target);
    leb(&mut payload, entries.len() as u32);
    for entry in entries {
        payload.push(entry.kind);
        leb(&mut payload, entry.offset);
        leb(&mut payload, entry.symbol);
        if let Some(addend) = entry.addend {
            sleb(&mut payload, addend);
        }
    }
    custom(out, title, &payload);
}

impl Fixture {
    /// A root with no pages yet: `run` (function 0, the host's, exported), and the list, empty.
    pub fn new() -> Fixture {
        Fixture::importing(Vec::new())
    }

    /// A root whose host loads `<Lazy>` parts (D-254): it imports `env.js_part`, as web/host does
    /// with its `lazy` feature (`run`'s Node gives it one that answers 1).
    pub fn lazy() -> Fixture {
        Fixture::importing(vec![(pages::PART_IMPORT, NO_ARGS)])
    }

    /// The same, with functions imported from `env`: they take the first indices, `run` the next.
    pub fn importing(imports: Vec<(&'static str, u32)>) -> Fixture {
        let run = Function {
            name: "run".to_string(),
            type_index: ONE_ARG,
            ops: vec![
                Op::Addr(LIST, 0),
                // The page's number, times four, further in: its item, a callable's address.
                Op::Raw(vec![0x20, 0, 0x41, 4, 0x6c, ADD]),
                Op::Raw(LOAD.to_vec()),
                // The callable's one word: its function's slot.
                Op::Raw(LOAD.to_vec()),
                Op::Indirect(NO_ARGS),
            ],
        };
        Fixture {
            exports: vec![("run", imports.len() as u32)],
            imports,
            functions: vec![run],
            globals: Vec::new(),
            start: None,
            objects: vec![Object { name: "list".to_string(), parts: Vec::new(), padding: 0 }],
            host: vec!["run"],
            customs: Vec::new(),
            marker: pages::MARKER.to_string(),
        }
    }

    /// Adds a function; answers its index. Imports must be added first.
    pub fn function(&mut self, name: &str, type_index: u32, ops: Vec<Op>) -> u32 {
        self.functions.push(Function { name: name.to_string(), type_index, ops });
        (self.imports.len() + self.functions.len() - 1) as u32
    }

    /// Adds a function of no arguments that answers `value`.
    pub fn constant(&mut self, name: &str, value: i32) -> u32 {
        self.function(name, NO_ARGS, vec![Op::Const(value)])
    }

    pub fn object(&mut self, name: &str, parts: Vec<Datum>) -> usize {
        self.objects.push(Object { name: name.to_string(), parts, padding: 0 });
        self.objects.len() - 1
    }

    pub fn global(&mut self, global: Global) -> u32 {
        self.globals.push(global);
        self.globals.len() as u32 - 1
    }

    /// Makes `starters` the app's pages, in order: a static callable for each, their addresses in
    /// the list, and the last item with its marker.
    pub fn pages(&mut self, starters: &[u32]) {
        let marker = self.object("marker", vec![Datum::Bytes(self.marker.clone().into_bytes())]);
        let last = self.function("last", NO_ARGS, vec![Op::Addr(marker, 0)]);
        let mut items = Vec::new();
        for (number, starter) in starters.iter().chain([&last]).enumerate() {
            items.push(Datum::Addr(
                self.object(&format!("callable{number}"), vec![Datum::Slot(*starter)]),
            ));
        }
        self.objects[LIST].parts = items;
    }

    /// A mounted tree's pages (D-167), `starters`, in a list of their own after the app's: a static
    /// callable for each, and a last item whose marker says the number of the list's first page.
    pub fn tree_pages(&mut self, starters: &[u32], first: usize) {
        let text = format!("{}{first}", rocx_split::pages::TREE_MARKER);
        let marker =
            self.object(&format!("tree marker {first}"), vec![Datum::Bytes(text.into_bytes())]);
        let last = self.function(&format!("tree last {first}"), NO_ARGS, vec![Op::Addr(marker, 0)]);
        let mut items = Vec::new();
        for (number, starter) in starters.iter().chain([&last]).enumerate() {
            items.push(Datum::Addr(
                self.object(
                    &format!("tree callable {first} {number}"),
                    vec![Datum::Slot(*starter)],
                ),
            ));
        }
        self.object(&format!("tree list {first}"), items);
    }

    /// A `<Lazy>` part (D-254), as rocx writes one: a function that names the part's marker and
    /// then runs `ops`, and a static callable that holds its slot, which code that shows the part
    /// opens (`open`). Answers the callable.
    pub fn part(&mut self, name: &str, ops: Vec<Op>) -> usize {
        let text = format!("{}{name}", pages::PART_MARKER);
        let marker = self.object(&format!("part marker {name}"), vec![Datum::Bytes(text.into())]);
        let mut body = vec![Op::Addr(marker, 0), Op::Raw(vec![DROP])];
        body.extend(ops);
        let function = self.function(&format!("part {name}"), NO_ARGS, body);
        self.object(&format!("part callable {name}"), vec![Datum::Slot(function)])
    }

    /// The module, and the host's object (its functions' names in a symbol table).
    pub fn build(&self) -> (Vec<u8>, Vec<u8>) {
        let imported = self.imports.len() as u32;
        let imported_globals =
            self.globals.iter().filter(|global| global.imported.is_some()).count();
        // Symbols: each function (imports first), then each object, then each global.
        let function_symbol = |function: u32| function;
        let object_symbol = |object: usize| imported + (self.functions.len() + object) as u32;
        let global_symbol = |global: u32| object_symbol(self.objects.len()) + global;
        // Slots: each function whose slot is taken, in the order they are met, from 1.
        let mut table: Vec<u32> = Vec::new();
        let mut slot = |function: u32| match table.iter().position(|each| *each == function) {
            Some(index) => index as u32 + 1,
            None => {
                table.push(function);
                table.len() as u32
            }
        };
        // Addresses: the objects one after another, each with its padding.
        let mut addresses = Vec::new();
        let mut at = DATA;
        for object in &self.objects {
            addresses.push(at);
            let size: usize = object
                .parts
                .iter()
                .map(|part| match part {
                    Datum::Bytes(bytes) => bytes.len(),
                    _ => 4,
                })
                .sum();
            at += (size + object.padding) as u32;
        }

        let mut code = Vec::new();
        let mut code_relocs = Vec::new();
        leb(&mut code, self.functions.len() as u32);
        for function in &self.functions {
            let mut body = vec![0];
            let mut fields = Vec::new();
            for op in &function.ops {
                let mut put =
                    |body: &mut Vec<u8>, kind: u8, symbol: u32, addend: Option<i32>, value: u32| {
                        fields.push(Reloc { kind, offset: body.len() as u32, symbol, addend });
                        field(body, value, matches!(kind, 1 | 4));
                    };
                match op {
                    Op::Raw(bytes) => body.extend_from_slice(bytes),
                    Op::Const(value) => {
                        body.push(0x41);
                        sleb(&mut body, *value);
                    }
                    Op::Call(callee) | Op::TailCall(callee) => {
                        body.push(if matches!(op, Op::Call(_)) { 0x10 } else { 0x12 });
                        put(&mut body, 0, function_symbol(*callee), None, *callee);
                    }
                    Op::GotData(global, object) => {
                        body.push(0x23);
                        put(&mut body, 7, object_symbol(*object), None, *global);
                    }
                    Op::Slot(taken) => {
                        body.push(0x41);
                        let value = slot(*taken);
                        put(&mut body, 1, function_symbol(*taken), None, value);
                    }
                    Op::Addr(object, addend) => {
                        body.push(0x41);
                        let value = addresses[*object].wrapping_add_signed(*addend);
                        put(&mut body, 4, object_symbol(*object), Some(*addend), value);
                    }
                    Op::Get(global) | Op::Set(global) => {
                        body.push(if matches!(op, Op::Get(_)) { 0x23 } else { 0x24 });
                        put(&mut body, 7, global_symbol(*global), None, *global);
                    }
                    Op::Indirect(type_index) => {
                        body.push(0x11);
                        put(&mut body, 6, *type_index, None, *type_index);
                        // The table's number: its symbol is the last one.
                        put(&mut body, 20, global_symbol(self.globals.len() as u32), None, 0);
                    }
                }
            }
            body.push(0x0b);
            leb(&mut code, body.len() as u32);
            let start = code.len() as u32;
            code_relocs.extend(
                fields.into_iter().map(|each| Reloc { offset: start + each.offset, ..each }),
            );
            code.extend_from_slice(&body);
        }

        let mut data = vec![1, 0, 0x41];
        sleb(&mut data, DATA as i32);
        data.push(0x0b);
        leb(&mut data, at - DATA);
        let data_start = data.len() as u32;
        let mut data_relocs = Vec::new();
        for object in &self.objects {
            for part in &object.parts {
                let offset = data.len() as u32;
                match part {
                    Datum::Bytes(bytes) => data.extend_from_slice(bytes),
                    Datum::Slot(taken) => {
                        data_relocs.push(Reloc {
                            kind: 2,
                            offset,
                            symbol: function_symbol(*taken),
                            addend: None,
                        });
                        data.extend_from_slice(&slot(*taken).to_le_bytes());
                    }
                    Datum::Addr(other) => {
                        data_relocs.push(Reloc {
                            kind: 5,
                            offset,
                            symbol: object_symbol(*other),
                            addend: Some(0),
                        });
                        data.extend_from_slice(&addresses[*other].to_le_bytes());
                    }
                }
            }
            data.resize(data.len() + object.padding, 0);
        }
        assert_eq!(data.len() as u32 - data_start, at - DATA);

        let mut out = vec![0, b'a', b's', b'm', 1, 0, 0, 0];
        let mut sections = 0;
        let mut put = |out: &mut Vec<u8>, id: u8, payload: &[u8]| {
            section(out, id, payload);
            sections += 1;
            sections - 1
        };
        // Types: () -> i32, (i32) -> i32.
        put(&mut out, 1, &[2, 0x60, 0, 1, 0x7f, 0x60, 1, 0x7f, 1, 0x7f]);
        let mut payload = Vec::new();
        leb(&mut payload, (self.imports.len() + imported_globals) as u32);
        for (field, type_index) in &self.imports {
            name(&mut payload, "env");
            name(&mut payload, field);
            payload.push(0);
            leb(&mut payload, *type_index);
        }
        for global in &self.globals {
            if let Some(field) = global.imported {
                name(&mut payload, "env");
                name(&mut payload, field);
                payload.extend_from_slice(&[3, 0x7f, u8::from(global.mutable)]);
            }
        }
        if payload.len() > 1 {
            put(&mut out, 2, &payload);
        }
        payload.clear();
        leb(&mut payload, self.functions.len() as u32);
        self.functions.iter().for_each(|function| leb(&mut payload, function.type_index));
        put(&mut out, 3, &payload);
        payload = vec![1, 0x70, 1];
        leb(&mut payload, table.len() as u32 + 1);
        leb(&mut payload, table.len() as u32 + 1);
        put(&mut out, 4, &payload);
        put(&mut out, 5, &[1, 0, 1]);
        payload.clear();
        leb(&mut payload, (self.globals.len() - imported_globals) as u32);
        for global in self.globals.iter().filter(|global| global.imported.is_none()) {
            payload.extend_from_slice(&[0x7f, u8::from(global.mutable), 0x41]);
            sleb(
                &mut payload,
                global.address_of.map_or(global.value, |object| addresses[object] as i32),
            );
            payload.push(0x0b);
        }
        if self.globals.len() > imported_globals {
            put(&mut out, 6, &payload);
        }
        payload.clear();
        leb(&mut payload, self.exports.len() as u32 + 1);
        name(&mut payload, "memory");
        payload.extend_from_slice(&[2, 0]);
        for (exported, function) in &self.exports {
            name(&mut payload, exported);
            payload.push(0);
            leb(&mut payload, *function);
        }
        put(&mut out, 7, &payload);
        if let Some(start) = self.start {
            payload.clear();
            leb(&mut payload, start);
            put(&mut out, 8, &payload);
        }
        if !table.is_empty() {
            payload = vec![1, 0, 0x41, 1, 0x0b];
            leb(&mut payload, table.len() as u32);
            table.iter().for_each(|function| leb(&mut payload, *function));
            put(&mut out, 9, &payload);
        }
        let code_section = put(&mut out, 10, &code);
        let data_section = put(&mut out, 11, &data);

        // The symbol table, in the order the symbols' numbers above assume.
        let mut symbols = Vec::new();
        let count =
            self.imports.len() + self.functions.len() + self.objects.len() + self.globals.len() + 1;
        leb(&mut symbols, count as u32);
        for index in 0..imported {
            symbols.extend_from_slice(&[0, 0x10]);
            leb(&mut symbols, index);
        }
        for (index, function) in self.functions.iter().enumerate() {
            symbols.extend_from_slice(&[0, 0]);
            leb(&mut symbols, imported + index as u32);
            name(&mut symbols, &function.name);
        }
        for (index, object) in self.objects.iter().enumerate() {
            symbols.extend_from_slice(&[1, 0]);
            name(&mut symbols, &object.name);
            leb(&mut symbols, 0);
            leb(&mut symbols, addresses[index] - DATA);
            let next = addresses.get(index + 1).copied().unwrap_or(at);
            leb(&mut symbols, next - addresses[index] - object.padding as u32);
        }
        for (index, global) in self.globals.iter().enumerate() {
            symbols.extend_from_slice(&[2, if global.imported.is_some() { 0x10 } else { 0 }]);
            leb(&mut symbols, index as u32);
            if global.imported.is_none() {
                name(&mut symbols, &format!("global{index}"));
            }
        }
        symbols.extend_from_slice(&[5, 0, 0]);
        name(&mut symbols, "__indirect_function_table");
        let mut linking = vec![2];
        section(&mut linking, 8, &symbols);
        custom(&mut out, "linking", &linking);
        relocs(&mut out, "reloc.CODE", code_section, &code_relocs);
        relocs(&mut out, "reloc.DATA", data_section, &data_relocs);
        let mut names = Vec::new();
        leb(&mut names, self.functions.len() as u32);
        for (index, function) in self.functions.iter().enumerate() {
            leb(&mut names, imported + index as u32);
            name(&mut names, &function.name);
        }
        let mut named = Vec::new();
        section(&mut named, 1, &names);
        custom(&mut out, "name", &named);
        for (title, contents) in &self.customs {
            custom(&mut out, title, contents);
        }

        // The host's object: nothing but a symbol for each of its functions.
        let mut host = vec![0, b'a', b's', b'm', 1, 0, 0, 0];
        let mut symbols = Vec::new();
        leb(&mut symbols, self.host.len() as u32);
        for (index, function) in self.host.iter().enumerate() {
            symbols.extend_from_slice(&[0, 0]);
            leb(&mut symbols, index as u32);
            name(&mut symbols, function);
        }
        let mut linking = vec![2];
        section(&mut linking, 8, &symbols);
        custom(&mut host, "linking", &linking);
        (out, host)
    }
}

/// Whether Node is there to check a module with. Without it the tests that need it say so and
/// pass: the checks that read the files' bytes still run.
pub fn node() -> bool {
    let found =
        Command::new("node").arg("--version").output().is_ok_and(|output| output.status.success());
    if !found {
        eprintln!("no `node` on PATH: the outputs aren't compiled or run");
    }
    found
}

/// Writes a split's files to a directory of its own and answers it.
pub fn written(split: &Split, title: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("rocx-split-test-{}-{title}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("a directory for the test's files");
    for (name, bytes) in split.files() {
        std::fs::write(dir.join(name), bytes).expect("a file written");
    }
    dir
}

/// What `script` prints, run in Node on a split's files. The script has `main` (a function that
/// instantiates main with the `env` it is given and answers the instance), `load(instance, name)`
/// (instantiates a chunk over main's exports), `pages` (each page's chunks, from the manifest),
/// `parts` (for each page, the chunks of each part it may show, by the part's name) and
/// `traps(act)` (whether calling `act` traps).
pub fn run(split: &Split, title: &str, script: &str) -> String {
    let dir = written(split, title);
    let prelude = r#"
const fs = require("node:fs"), path = require("node:path");
const dir = process.argv[1];
const compiled = (name) => new WebAssembly.Module(fs.readFileSync(path.join(dir, name)));
const main = (env = {}) => new WebAssembly.Instance(compiled("app.wasm"), { env: { js_part: () => 1, ...env } });
const load = (instance, name) => new WebAssembly.Instance(compiled(name + ".wasm"), { main: instance.exports });
const lines = fs.readFileSync(path.join(dir, "pages.txt"), "utf8").split("\n").slice(0, -1);
const pages = lines.map((line) => line.split("|")[0].split(" ").filter(Boolean));
const parts = lines.map((line) => Object.fromEntries((line.split("|")[1] ?? "").split(" ").filter(Boolean).map((part) => [part.split(":")[0], part.split(":")[1].split(",").filter(Boolean)])));
const traps = (act) => { try { act(); return false; } catch (error) { return error instanceof WebAssembly.RuntimeError; } };
for (const file of fs.readdirSync(dir)) if (file.endsWith(".wasm")) compiled(file);
"#;
    let output = Command::new("node")
        .arg("-e")
        .arg(format!("{prelude}\n{script}"))
        .arg(&dir)
        .output()
        .expect("node runs");
    let _ = std::fs::remove_dir_all(&dir);
    assert!(output.status.success(), "node failed: {}", String::from_utf8_lossy(&output.stderr));
    String::from_utf8_lossy(&output.stdout).trim().to_string()
}

/// What must hold of any split, read from the files' bytes alone. `split` must have its names
/// (`Options::names`), which tell one function from another across files.
///
/// - Every function of the module is in exactly one file.
/// - Every slot of the table holds the function it held, written by the file that function is in;
///   the only other slots are the appended ones.
/// - Memory after main and every chunk are in is the module's, byte for byte; no two chunks write
///   the same byte, and where a chunk writes, main wrote nothing or zeros.
/// - No file has a custom section but its names.
pub fn invariants(module: &[u8], split: &Split) {
    use rocx_split::wasm::{Module, custom_sections};
    let whole = Module::read(module).expect("the module reads");
    let main = Module::read(&split.main).expect("main reads");
    let chunks: Vec<Module> = split
        .chunks
        .iter()
        .map(|chunk| Module::read(&chunk.bytes).expect("a chunk reads"))
        .collect();
    let files: Vec<&Module> = std::iter::once(&main).chain(&chunks).collect();
    let named = |file: &Module, function: u32| {
        file.names.get(&function).copied().unwrap_or("?").to_string()
    };
    let own = |file: &Module| -> Vec<String> {
        (0..file.bodies.len() as u32)
            .map(|index| named(file, file.imported_functions + index))
            .collect()
    };

    let mut before = own(&whole);
    let mut after: Vec<String> = files.iter().flat_map(|file| own(file)).collect();
    before.sort();
    after.sort();
    assert_eq!(before, after, "every function is in exactly one file");

    let mut written = 0;
    for file in &files {
        for (slot, function) in &file.slots {
            written += 1;
            match whole.slots.get(slot) {
                Some(original) => {
                    assert_eq!(named(file, *function), named(&whole, *original), "slot {slot}")
                }
                None => {
                    assert!(*slot >= whole.table.min, "slot {slot} is new, so past the old table")
                }
            }
        }
    }
    assert_eq!(
        written,
        whole.slots.len() + split.report.emit.slots_added,
        "each slot is written once"
    );
    assert_eq!(main.table.min, whole.table.min + split.report.emit.slots_added as u32);

    let low = whole.segments.iter().map(|segment| segment.address).min().unwrap_or(0) as usize;
    let high = whole.segments.iter().map(|s| s.address as usize + s.bytes.len()).max().unwrap_or(0);
    let image = |file: &Module, into: &mut Vec<Option<u8>>| {
        for segment in &file.segments {
            let at = segment.address as usize;
            assert!(
                at >= low && at + segment.bytes.len() <= high,
                "a segment outside the module's data"
            );
            for (offset, byte) in file.bytes[segment.bytes.clone()].iter().enumerate() {
                into[at - low + offset] = Some(*byte);
            }
        }
    };
    let mut expected = vec![None; high - low];
    image(&whole, &mut expected);
    let mut got = vec![None; high - low];
    image(&main, &mut got);
    let mut theirs = vec![false; high - low];
    for chunk in &chunks {
        let mut mine = vec![None; high - low];
        image(chunk, &mut mine);
        for (index, byte) in mine.iter().enumerate().filter(|(_, byte)| byte.is_some()) {
            assert!(
                !std::mem::replace(&mut theirs[index], true),
                "two chunks write byte {}",
                low + index
            );
            assert!(
                matches!(got[index], None | Some(0)),
                "a chunk writes over main's byte {}",
                low + index
            );
            got[index] = *byte;
        }
    }
    for index in 0..high - low {
        assert_eq!(
            got[index].unwrap_or(0),
            expected[index].unwrap_or(0),
            "memory at {}",
            low + index
        );
        assert!(
            expected[index].is_some() || got[index].is_none(),
            "a byte written past the module's data"
        );
    }

    for file in std::iter::once(&split.main).chain(split.chunks.iter().map(|chunk| &chunk.bytes)) {
        let customs = custom_sections(file).expect("a file's sections read");
        assert!(customs.iter().all(|name| *name == "name"), "custom sections left: {customs:?}");
    }
}
