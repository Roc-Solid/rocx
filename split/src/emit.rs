//! The splitter (D-226): a module and a plan in, main and the chunks out.
//!
//! - One table, its slots unchanged, since data and code hold slots as numbers. Main's element
//!   segments list only main's functions; each chunk writes its own functions into their slots as
//!   it is instantiated. A slot whose chunk isn't loaded is empty, and a call through it traps.
//! - Data stays at its addresses. Main's segments leave out what moved; each chunk writes its
//!   own objects where they were (active segments).
//! - A chunk imports from main, by name (`MAIN`, then the export's name): the memory, the table,
//!   the globals that can change, and the functions of main it calls. A global that never changes
//!   and is one constant (the linker's GOT entries, which are most of them) is defined again in
//!   the chunk instead. Main exports what the chunks import, under short names of its own making
//!   where it had no export.
//! - A call into another chunk, or from main into a chunk, goes through the table: the `call` and
//!   its operand become a constant (the callee's slot) and a `call_indirect`. A callee that had no
//!   slot gets one, appended to the table. Nothing is imported from a chunk, so chunks can be
//!   instantiated in any order and a chunk never fails to link because another isn't there.
//! - A function is moved by copying its bytes and writing its relocated fields again, each in as
//!   few bytes as its value takes (the linker left them five wide). Nothing in a function's body
//!   counts bytes, so its instructions may shrink; only the `call`s above are ever replaced.
//! - Custom sections are left behind: the symbols and the relocations are true of the input alone,
//!   and a release has no others. With `names`, each file gets its functions' names.
//!
//! A module with nothing to move comes out as main alone: the same functions, table, memory and
//! data, in one valid file.

use crate::Error;
use crate::app;
use crate::graph::Graph;
use crate::plan::{Home, Plan};
use crate::proof::Flaw;
use crate::wasm::{self, FIELD, Kind, Limits, Module, Reloc, RelocKind, Unsupported};
use std::collections::{BTreeMap, BTreeSet};
use std::ops::Range;

/// The module name of everything a chunk imports: the loader instantiates a chunk with main's
/// exports under this name.
pub const MAIN: &str = "main";

/// A hole in main's data, where an object moved out, is cut out of its segment when it is at
/// least this long, and written as zeros when it is shorter (a segment's header costs about as
/// much).
const HOLE: u32 = 16;

pub struct Files {
    pub main: Vec<u8>,
    /// The chunks, in the order of `Plan::chunks`.
    pub chunks: Vec<Vec<u8>>,
    pub counts: Counts,
}

/// What the splitter did, for a report.
#[derive(Debug, Clone, Copy, Default)]
pub struct Counts {
    /// Functions and data objects left in main, and moved.
    pub kept: usize,
    pub moved: usize,
    /// Direct calls from a chunk into main: imports.
    pub calls_into_main: usize,
    /// Direct calls from main into a chunk, and from a chunk into another: through the table.
    pub calls_from_main: usize,
    pub calls_between_chunks: usize,
    /// Slots appended to the table for those calls' callees that had none.
    pub slots_added: usize,
    /// Exports added to main for the chunks' imports.
    pub exports_added: usize,
    /// Globals of main's that went with the functions that used them.
    pub globals_dropped: usize,
}

/// What a relocated field becomes.
enum New {
    Value(u32),
    /// A call through the table.
    Through {
        slot: u32,
        type_index: u32,
    },
}

/// What one chunk needs of main, by main's old indices.
#[derive(Default)]
struct Needs {
    functions: BTreeSet<u32>,
    globals: BTreeSet<u32>,
    types: BTreeSet<u32>,
}

fn position(sorted: &[u32], wanted: u32) -> u32 {
    sorted.partition_point(|each| *each < wanted) as u32
}

/// A function's body with its fields written again, its size first.
fn body(
    module: &Module,
    index: usize,
    relocs: &[Reloc],
    out: &mut Vec<u8>,
    resolve: impl Fn(RelocKind, u32) -> Result<New, Error>,
) -> Result<(), Error> {
    let bytes = module.bodies[index].bytes.clone();
    let mut made = Vec::with_capacity(bytes.len());
    let mut cursor = bytes.start;
    for reloc in relocs {
        let at = module.code_at + reloc.offset as usize;
        let value = reloc.kind.field().and_then(|field| field.read(&module.bytes[at..at + FIELD]));
        let (Some(field), Some(value)) = (reloc.kind.field(), value) else {
            return Err(Error::Field { offset: reloc.offset, kind: reloc.kind });
        };
        made.extend_from_slice(&module.bytes[cursor..at]);
        match resolve(reloc.kind, value)? {
            New::Value(value) => field.write(&mut made, value),
            New::Through { slot, type_index } => {
                // The byte before a function's index is its instruction.
                let indirect = match (at > cursor).then(|| made.pop()).flatten() {
                    Some(0x10) => 0x11,
                    Some(0x12) => 0x13,
                    other => return Err(Error::Unsupported(Unsupported::Call(other.unwrap_or(0)))),
                };
                made.push(0x41);
                wasm::sleb(&mut made, slot as i32);
                made.push(indirect);
                wasm::leb(&mut made, type_index);
                made.push(0);
            }
        }
        cursor = at + FIELD;
    }
    made.extend_from_slice(&module.bytes[cursor..bytes.end]);
    wasm::leb(out, made.len() as u32);
    out.extend_from_slice(&made);
    Ok(())
}

/// Active element segments for `pairs` (slot, function), one for each run of neighbouring slots:
/// an element section's contents.
fn elements(pairs: &mut [(u32, u32)]) -> Vec<u8> {
    pairs.sort_unstable();
    let mut runs: Vec<(u32, Vec<u32>)> = Vec::new();
    for (slot, function) in pairs.iter() {
        match runs.last_mut() {
            Some((start, functions)) if *start + functions.len() as u32 == *slot => {
                functions.push(*function)
            }
            _ => runs.push((*slot, vec![*function])),
        }
    }
    let mut out = Vec::new();
    wasm::leb(&mut out, runs.len() as u32);
    for (start, functions) in runs {
        out.extend_from_slice(&[0, 0x41]);
        wasm::sleb(&mut out, start as i32);
        out.push(0x0b);
        wasm::leb(&mut out, functions.len() as u32);
        functions.into_iter().for_each(|function| wasm::leb(&mut out, function));
    }
    out
}

/// Active data segments for `runs` (address, bytes): a data section's contents.
fn data(runs: &[(u32, Vec<u8>)]) -> Vec<u8> {
    let mut out = Vec::new();
    wasm::leb(&mut out, runs.len() as u32);
    for (address, bytes) in runs {
        out.extend_from_slice(&[0, 0x41]);
        wasm::sleb(&mut out, *address as i32);
        out.push(0x0b);
        wasm::leb(&mut out, bytes.len() as u32);
        out.extend_from_slice(bytes);
    }
    out
}

/// A name section's contents for `named` (function, name), in order of the functions.
fn names(named: &[(u32, &str)]) -> Vec<u8> {
    let mut functions = Vec::new();
    wasm::leb(&mut functions, named.len() as u32);
    for (function, name) in named {
        wasm::leb(&mut functions, *function);
        wasm::name(&mut functions, name);
    }
    let mut out = Vec::new();
    wasm::name(&mut out, "name");
    wasm::section(&mut out, 1, &functions);
    out
}

/// The `count`th short name: `a` to `z`, `A` to `Z`, then two letters, and so on.
fn short(mut count: usize) -> String {
    const LETTERS: &[u8] = b"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    let mut name = Vec::new();
    loop {
        name.push(LETTERS[count % LETTERS.len()]);
        count /= LETTERS.len();
        if count == 0 {
            break;
        }
        count -= 1;
    }
    name.reverse();
    name.into_iter().map(char::from).collect()
}

pub fn emit(module: &Module, graph: &Graph, plan: &Plan, with_names: bool) -> Result<Files, Error> {
    let imported = module.imported_functions;
    let own = module.bodies.len();
    let all = imported + own as u32;
    let home = |function: u32| match function.checked_sub(imported) {
        Some(own) => plan.home[own as usize],
        None => Home::Main,
    };
    let mut counts = Counts::default();
    for home in &plan.home {
        match home {
            Home::Main => counts.kept += 1,
            Home::Chunk(_) => counts.moved += 1,
        }
    }

    // Each function's place among its file's own functions, and each body's relocations.
    let mut in_file = vec![0u32; own];
    let mut main_functions = 0u32;
    let mut chunk_functions = vec![0u32; plan.chunks.len()];
    for function in 0..own {
        let count = match plan.home[function] {
            Home::Main => &mut main_functions,
            Home::Chunk(chunk) => &mut chunk_functions[chunk as usize],
        };
        in_file[function] = *count;
        *count += 1;
    }
    let mut relocs: Vec<Range<usize>> = Vec::with_capacity(own);
    let mut next = 0;
    for body in &module.bodies {
        let start = next;
        while module
            .code_relocs
            .get(next)
            .is_some_and(|r| module.code_at + (r.offset as usize) < body.bytes.end)
        {
            next += 1;
        }
        relocs.push(start..next);
    }

    // What each file needs: a chunk's imports and types, main's globals, the slots to add.
    let mut needs: Vec<Needs> = plan.chunks.iter().map(|_| Needs::default()).collect();
    let mut main_uses_global = vec![false; module.globals.len()];
    let mut through: BTreeSet<u32> = BTreeSet::new();
    for function in 0..own {
        let here = plan.home[function];
        if let Home::Chunk(chunk) = here {
            needs[chunk as usize].types.insert(module.bodies[function].type_index);
        }
        for reloc in &module.code_relocs[relocs[function].clone()] {
            let at = module.code_at + reloc.offset as usize;
            let value =
                reloc.kind.field().and_then(|field| field.read(&module.bytes[at..at + FIELD]));
            let Some(value) = value else {
                return Err(Error::Field { offset: reloc.offset, kind: reloc.kind });
            };
            match (reloc.kind, here) {
                (RelocKind::FunctionIndex, _) => {
                    if value >= all {
                        return Err(Error::Disagrees { offset: reloc.offset, kind: reloc.kind });
                    }
                    let there = home(value);
                    match (here, there) {
                        _ if here == there => {}
                        (Home::Chunk(chunk), Home::Main) => {
                            needs[chunk as usize].functions.insert(value);
                            needs[chunk as usize].types.insert(module.type_of(value));
                            counts.calls_into_main += 1;
                        }
                        (Home::Chunk(chunk), Home::Chunk(_)) => {
                            through.insert(value);
                            needs[chunk as usize].types.insert(module.type_of(value));
                            counts.calls_between_chunks += 1;
                        }
                        (Home::Main, _) => {
                            through.insert(value);
                            counts.calls_from_main += 1;
                        }
                    }
                }
                (RelocKind::GlobalIndex, Home::Main) => main_uses_global[value as usize] = true,
                (RelocKind::GlobalIndex, Home::Chunk(chunk)) => {
                    needs[chunk as usize].globals.insert(value);
                }
                (RelocKind::TypeIndex, Home::Chunk(chunk)) => {
                    needs[chunk as usize].types.insert(value);
                }
                _ => {}
            }
        }
    }

    // The table: every function's slots, with one more for each callee that had none.
    let mut slots: Vec<Vec<u32>> = vec![Vec::new(); all as usize];
    for (slot, function) in &module.slots {
        slots[*function as usize].push(*slot);
    }
    let mut table = module.table;
    // What runs the app calls its entries through the table.
    let entries = app::entries(module)?;
    through.extend(entries);
    let mut free = module.slots.keys().next_back().map_or(0, |last| last + 1).max(table.min);
    for function in &through {
        if slots[*function as usize].is_empty() {
            slots[*function as usize].push(free);
            free += 1;
            counts.slots_added += 1;
        }
    }
    let grown = free.saturating_sub(table.min);
    table = Limits { min: table.min + grown, max: table.max.map(|max| max + grown) };

    // Main's globals: all of them, but the constants nothing in main uses any more.
    let renumber = module.globals.iter().all(|global| global.init.is_empty() || global.plain);
    let mut exported_global = vec![false; module.globals.len()];
    for export in module.exports.iter().filter(|export| export.kind == Kind::Global) {
        exported_global[export.index as usize] = true;
    }
    let mut main_global = vec![None; module.globals.len()];
    let mut kept_globals = 0;
    for (index, global) in module.globals.iter().enumerate() {
        let needed = !global.constant() || main_uses_global[index] || exported_global[index];
        if needed || !renumber {
            main_global[index] = Some(kept_globals);
            kept_globals += 1;
        } else {
            counts.globals_dropped += 1;
        }
    }
    let main_function = |function: u32| match function.checked_sub(imported) {
        Some(own) => imported + in_file[own as usize],
        None => function,
    };

    // The names main is imported by: an export it has already, or a new short one.
    let mut exports: BTreeMap<(Kind, u32), String> = BTreeMap::new();
    let mut taken: BTreeSet<&str> = BTreeSet::new();
    for export in &module.exports {
        exports.entry((export.kind, export.index)).or_insert_with(|| export.name.to_string());
        taken.insert(export.name);
    }
    let mut wanted: BTreeSet<(Kind, u32)> = BTreeSet::from([(Kind::Memory, 0), (Kind::Table, 0)]);
    for chunk in &needs {
        wanted.extend(chunk.functions.iter().map(|function| (Kind::Function, *function)));
        let changing =
            chunk.globals.iter().filter(|global| !module.globals[**global as usize].constant());
        wanted.extend(changing.map(|global| (Kind::Global, *global)));
    }
    // With nothing moved, nothing imports main: it keeps the exports it had.
    if plan.chunks.is_empty() {
        wanted.clear();
    }
    let mut added: Vec<(Kind, u32)> = Vec::new();
    let mut count = 0;
    for item in &wanted {
        if exports.contains_key(item) {
            continue;
        }
        let name = loop {
            let name = short(count);
            count += 1;
            if !taken.contains(name.as_str()) {
                break name;
            }
        };
        exports.insert(*item, name);
        added.push(*item);
    }
    counts.exports_added = added.len();

    // ---- Main ----
    let mut main = vec![0, b'a', b's', b'm', 1, 0, 0, 0];
    let mut payload = Vec::new();
    wasm::leb(&mut payload, module.types.len() as u32);
    module.types.iter().for_each(|each| payload.extend_from_slice(each));
    wasm::section(&mut main, 1, &payload);
    // Its imports, the stack pointer among them (`crate::app`): its first global, as it was.
    payload.clear();
    wasm::leb(&mut payload, module.imports.len() as u32 + 1);
    for import in &module.imports {
        wasm::name(&mut payload, import.module);
        wasm::name(&mut payload, import.field);
        payload.push(import.kind.byte());
        match import.kind {
            Kind::Function => wasm::leb(&mut payload, import.type_index),
            Kind::Table => {
                payload.push(0x70);
                Limits { min: table.min, max: None }.write(&mut payload);
            }
            Kind::Memory => module.memory.write(&mut payload),
            // None: `app::entries` saw to it.
            Kind::Global => {}
        }
    }
    wasm::name(&mut payload, app::ENV);
    wasm::name(&mut payload, app::STACK);
    payload.extend_from_slice(&[Kind::Global.byte(), 0x7f, 1]);
    wasm::section(&mut main, 2, &payload);
    payload.clear();
    wasm::leb(&mut payload, main_functions);
    for function in (0..own).filter(|function| plan.home[*function] == Home::Main) {
        wasm::leb(&mut payload, module.bodies[function].type_index);
    }
    wasm::section(&mut main, 3, &payload);
    payload.clear();
    wasm::leb(&mut payload, kept_globals - 1);
    for (index, global) in module.globals.iter().enumerate().skip(1) {
        if main_global[index].is_some() {
            payload.extend_from_slice(&[global.value_type, u8::from(global.mutable)]);
            payload.extend_from_slice(global.init);
        }
    }
    if kept_globals > 1 {
        wasm::section(&mut main, 6, &payload);
    }
    payload.clear();
    wasm::leb(&mut payload, (module.exports.len() + added.len()) as u32);
    let olds = module.exports.iter().map(|export| (export.name, export.kind, export.index));
    let news = added.iter().map(|item| (exports[item].as_str(), item.0, item.1));
    for (name, kind, index) in olds.chain(news) {
        let index = match kind {
            Kind::Function if home(index) != Home::Main => {
                return Err(Error::Proof(Flaw::Root { node: index - imported }));
            }
            Kind::Function => main_function(index),
            Kind::Global => main_global[index as usize].unwrap_or(0),
            Kind::Table | Kind::Memory => index,
        };
        wasm::name(&mut payload, name);
        payload.push(kind.byte());
        wasm::leb(&mut payload, index);
    }
    wasm::section(&mut main, 7, &payload);
    if let Some(start) = module.start {
        if home(start) != Home::Main {
            return Err(Error::Proof(Flaw::Root { node: start - imported }));
        }
        payload.clear();
        wasm::leb(&mut payload, main_function(start));
        wasm::section(&mut main, 8, &payload);
    }
    let mut pairs: Vec<(u32, u32)> = Vec::new();
    for (function, slots) in (0..).zip(&slots) {
        if !slots.is_empty() && home(function) == Home::Main {
            pairs.extend(slots.iter().map(|slot| (*slot, main_function(function))));
        }
    }
    if !pairs.is_empty() {
        wasm::section(&mut main, 9, &elements(&mut pairs));
    }
    // Main's data: each segment without the objects that moved.
    let mut moved_atoms: Vec<Vec<u32>> = vec![Vec::new(); plan.chunks.len()];
    let mut holes: Vec<Vec<(u32, u32)>> = vec![Vec::new(); module.segments.len()];
    for node in graph.functions..graph.nodes() as u32 {
        if let Home::Chunk(chunk) = plan.home[node as usize] {
            let atom = graph.atom(node);
            moved_atoms[chunk as usize].push(node);
            holes[atom.segment as usize].push((atom.address, atom.address + atom.size));
        }
    }
    let mut runs: Vec<(u32, Vec<u8>)> = Vec::new();
    for (segment, holes) in module.segments.iter().zip(&holes) {
        let bytes = &module.bytes[segment.bytes.clone()];
        let end = segment.address + bytes.len() as u32;
        let within = |from: u32, to: u32| {
            &bytes[(from - segment.address) as usize..(to - segment.address) as usize]
        };
        let mut kept: Vec<(u32, u32)> = Vec::new();
        let mut at = segment.address;
        for (from, to) in holes.iter().copied().chain([(end, end)]) {
            if from > at {
                kept.push((at, from));
            }
            at = at.max(to);
        }
        // A short hole between kept bytes is zeros in the same run.
        let mut before: Option<u32> = None;
        for (from, to) in kept {
            match (before, runs.last_mut()) {
                (Some(before), Some((_, run))) if from - before < HOLE => {
                    run.resize(run.len() + (from - before) as usize, 0);
                    run.extend_from_slice(within(from, to));
                }
                _ => runs.push((from, within(from, to).to_vec())),
            }
            before = Some(to);
        }
    }
    if module.data_count {
        payload.clear();
        wasm::leb(&mut payload, runs.len() as u32);
        wasm::section(&mut main, 12, &payload);
    }
    payload.clear();
    wasm::leb(&mut payload, main_functions);
    for function in (0..own).filter(|function| plan.home[*function] == Home::Main) {
        body(
            module,
            function,
            &module.code_relocs[relocs[function].clone()],
            &mut payload,
            |kind, value| {
                Ok(match kind {
                    RelocKind::FunctionIndex if home(value) == Home::Main => {
                        New::Value(main_function(value))
                    }
                    RelocKind::FunctionIndex => New::Through {
                        slot: slots[value as usize][0],
                        type_index: module.type_of(value),
                    },
                    RelocKind::GlobalIndex => New::Value(main_global[value as usize].unwrap_or(0)),
                    _ => New::Value(value),
                })
            },
        )?;
    }
    wasm::section(&mut main, 10, &payload);
    if !runs.is_empty() {
        wasm::section(&mut main, 11, &data(&runs));
    }
    let place = |entry: u32| slots[entry as usize][0];
    let said = app::said(module.memory.min, table.min, entries.map(place));
    wasm::section(&mut main, 0, &said);
    if with_names {
        let named: Vec<(u32, &str)> = module
            .names
            .iter()
            .filter(|(function, _)| **function < all && home(**function) == Home::Main)
            .map(|(function, name)| (main_function(*function), *name))
            .collect();
        wasm::section(&mut main, 0, &names(&named));
    }

    // ---- The chunks ----
    let mut chunks = Vec::new();
    for (chunk, needs) in needs.iter().enumerate() {
        let here = Home::Chunk(chunk as u32);
        let types: Vec<u32> = needs.types.iter().copied().collect();
        let functions: Vec<u32> = needs.functions.iter().copied().collect();
        let constant = |global: &&u32| module.globals[**global as usize].constant();
        let copied: Vec<u32> = needs.globals.iter().filter(constant).copied().collect();
        let changing: Vec<u32> =
            needs.globals.iter().filter(|global| !constant(global)).copied().collect();
        let mine: Vec<usize> = (0..own).filter(|function| plan.home[*function] == here).collect();
        let function_here = |function: u32| match home(function) == here {
            true => functions.len() as u32 + in_file[(function - imported) as usize],
            false => position(&functions, function),
        };
        let global_here = |global: u32| match module.globals[global as usize].constant() {
            true => changing.len() as u32 + position(&copied, global),
            false => position(&changing, global),
        };

        let mut out = vec![0, b'a', b's', b'm', 1, 0, 0, 0];
        if !types.is_empty() {
            payload.clear();
            wasm::leb(&mut payload, types.len() as u32);
            types.iter().for_each(|each| payload.extend_from_slice(module.types[*each as usize]));
            wasm::section(&mut out, 1, &payload);
        }

        payload.clear();
        wasm::leb(&mut payload, (2 + changing.len() + functions.len()) as u32);
        let import = |payload: &mut Vec<u8>, kind: Kind, index: u32| {
            wasm::name(payload, MAIN);
            wasm::name(payload, &exports[&(kind, index)]);
            payload.push(kind.byte());
        };
        import(&mut payload, Kind::Memory, 0);
        Limits { min: 0, max: None }.write(&mut payload);
        import(&mut payload, Kind::Table, 0);
        payload.push(0x70);
        Limits { min: 0, max: None }.write(&mut payload);
        for global in &changing {
            import(&mut payload, Kind::Global, *global);
            let global = module.globals[*global as usize];
            payload.extend_from_slice(&[global.value_type, u8::from(global.mutable)]);
        }
        for function in &functions {
            import(&mut payload, Kind::Function, *function);
            wasm::leb(&mut payload, position(&types, module.type_of(*function)));
        }
        wasm::section(&mut out, 2, &payload);

        if !mine.is_empty() {
            payload.clear();
            wasm::leb(&mut payload, mine.len() as u32);
            for function in &mine {
                wasm::leb(&mut payload, position(&types, module.bodies[*function].type_index));
            }
            wasm::section(&mut out, 3, &payload);
        }
        if !copied.is_empty() {
            payload.clear();
            wasm::leb(&mut payload, copied.len() as u32);
            for global in &copied {
                let global = module.globals[*global as usize];
                payload.extend_from_slice(&[global.value_type, 0]);
                payload.extend_from_slice(global.init);
            }
            wasm::section(&mut out, 6, &payload);
        }
        let mut pairs: Vec<(u32, u32)> = Vec::new();
        for function in &mine {
            let function = imported + *function as u32;
            pairs.extend(
                slots[function as usize].iter().map(|slot| (*slot, function_here(function))),
            );
        }
        if !pairs.is_empty() {
            wasm::section(&mut out, 9, &elements(&mut pairs));
        }
        if !mine.is_empty() {
            payload.clear();
            wasm::leb(&mut payload, mine.len() as u32);
            for function in &mine {
                body(
                    module,
                    *function,
                    &module.code_relocs[relocs[*function].clone()],
                    &mut payload,
                    |kind, value| {
                        Ok(match kind {
                            RelocKind::FunctionIndex
                                if home(value) == here || home(value) == Home::Main =>
                            {
                                New::Value(function_here(value))
                            }
                            RelocKind::FunctionIndex => New::Through {
                                slot: slots[value as usize][0],
                                type_index: position(&types, module.type_of(value)),
                            },
                            RelocKind::GlobalIndex => New::Value(global_here(value)),
                            RelocKind::TypeIndex => New::Value(position(&types, value)),
                            _ => New::Value(value),
                        })
                    },
                )?;
            }
            wasm::section(&mut out, 10, &payload);
        }
        // Its data: its objects where they were, neighbours in one segment.
        let mut runs: Vec<(u32, Vec<u8>)> = Vec::new();
        let mut last: Option<(u32, u32)> = None;
        for node in &moved_atoms[chunk] {
            let atom = graph.atom(*node);
            match runs.last_mut() {
                Some((_, run)) if last == Some((atom.segment, atom.address)) => {
                    run.extend_from_slice(graph.bytes(module, *node));
                }
                _ => runs.push((atom.address, graph.bytes(module, *node).to_vec())),
            }
            last = Some((atom.segment, atom.address + atom.size));
        }
        if !runs.is_empty() {
            wasm::section(&mut out, 11, &data(&runs));
        }
        if with_names {
            let imports =
                functions.iter().enumerate().map(|(index, function)| (index as u32, *function));
            let owns = mine
                .iter()
                .map(|function| imported + *function as u32)
                .map(|f| (function_here(f), f));
            let named: Vec<(u32, &str)> = imports
                .chain(owns)
                .filter_map(|(index, function)| {
                    module.names.get(&function).map(|name| (index, *name))
                })
                .collect();
            wasm::section(&mut out, 0, &names(&named));
        }
        chunks.push(out);
    }
    Ok(Files { main, chunks, counts })
}
