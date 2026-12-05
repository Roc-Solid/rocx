//! What refers to what in a linked module, from its relocations alone: which function calls
//! which, which holds which function's slot in the table or which data object's address (in code,
//! in data, through one of the linker's GOT globals). Nothing is guessed from constants.
//!
//! A node is one of the module's own functions or a data object. A data object is what a data
//! symbol covers; symbols that overlap are one object, and an object takes the zero padding after
//! it, so objects that were neighbours stay neighbours when they move. Data no symbol covers is
//! nobody's: it stays in main, and what it refers to is a root.
//!
//! Reading the relocations also checks what the splitter relies on (`Error::Field`,
//! `Error::Disagrees`): every relocated field in code is five bytes of padded LEB128, and its
//! value is what its symbol says.

use crate::Error;
use crate::wasm::{FIELD, Module, Place, RelocKind, Symbol, Unsupported};
use std::collections::BTreeSet;

/// A data object: its address, its length (with the padding it took), its segment.
#[derive(Debug, Clone, Copy)]
pub struct Atom {
    pub address: u32,
    pub size: u32,
    pub segment: u32,
    /// How many of its last bytes are padding it took: they depend on where the linker put it,
    /// so the planner doesn't weigh them.
    pub padding: u32,
}

/// How a relocation refers to its target.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum How {
    /// A direct call.
    Call,
    /// A function's slot in the table, as a number.
    Slot,
    /// A data object's address, as a number.
    Address,
    /// Through a global that holds the slot or the address.
    Got,
}

/// One relocation that points at a node.
#[derive(Debug, Clone, Copy)]
pub struct Ref {
    /// The node the field is in; `None` for data no symbol covers.
    pub from: Option<u32>,
    pub to: u32,
    pub how: How,
    /// Where the field is: an address for a field in data, an offset in the code section for one
    /// in code.
    pub at: u32,
    /// For a data object: how far into it the reference points.
    pub within: i32,
    /// Whether the field is in data.
    pub in_data: bool,
}

pub struct Graph {
    /// How many of the nodes are functions: node `i` below this is the module's own function
    /// `i`; node `functions + j` is `atoms[j]`.
    pub functions: u32,
    pub atoms: Vec<Atom>,
    pub refs: Vec<Ref>,
    /// Each node's targets, in order, each once.
    pub edges: Vec<Vec<u32>>,
    /// What is main's whatever the pages are: the exports, the start function, the host's
    /// functions, the functions no symbol names (the linker's own), and what data that is nobody's
    /// refers to.
    pub roots: Vec<u32>,
    /// How many relocated fields in code were read, each five bytes padded.
    pub fields: usize,
}

/// Padding an object takes with it: fewer zero bytes than this, up to the next object.
const PADDING: u32 = 16;

impl Graph {
    /// `host`: the names of the host's functions (`wasm::defined_functions` of its object).
    pub fn of(module: &Module, host: &BTreeSet<&str>) -> Result<Graph, Error> {
        if !module.linked {
            return Err(Error::NoRelocations);
        }
        let functions = module.bodies.len() as u32;
        let atoms = atoms(module)?;
        // The object a symbol is in. (A symbol of no length is in the object at its address, if
        // there is one: a reference through it is still a reference to those bytes.)
        let node_of = |place: Place| -> Option<u32> {
            let segment = module.segments.get(place.segment as usize)?;
            let address = segment.address + place.offset;
            let index = atoms.partition_point(|atom| atom.address <= address).checked_sub(1)?;
            let atom = atoms[index];
            (address < atom.address + atom.size).then_some(functions + index as u32)
        };
        let address_of = |place: Place| -> Option<u32> {
            module
                .segments
                .get(place.segment as usize)
                .map(|segment| segment.address + place.offset)
        };
        let mut slots = vec![None; (module.imported_functions + functions) as usize];
        for (slot, function) in module.slots.iter().rev() {
            match slots.get_mut(*function as usize) {
                Some(entry) => *entry = Some(*slot),
                None => {
                    return Err(Error::Malformed { at: 0, what: "a table slot of no function" });
                }
            }
        }

        let mut refs = Vec::new();
        let mut fields = 0;
        // Code: each relocation is in the body its offset falls in.
        let mut body = 0;
        for reloc in &module.code_relocs {
            let at = module.code_at + reloc.offset as usize;
            while body < module.bodies.len() && at >= module.bodies[body].bytes.end {
                body += 1;
            }
            let inside = module
                .bodies
                .get(body)
                .filter(|b| b.bytes.start <= at && at + FIELD <= b.bytes.end);
            if inside.is_none() {
                return Err(Error::Malformed {
                    at,
                    what: "a code relocation in no function's body",
                });
            }
            let Some(field) = reloc.kind.field() else {
                return Err(Error::Unsupported(Unsupported::RelocationSymbol(reloc.kind)));
            };
            let Some(value) = field.read(&module.bytes[at..at + FIELD]) else {
                return Err(Error::Field { offset: reloc.offset, kind: reloc.kind });
            };
            fields += 1;
            if matches!(reloc.kind, RelocKind::TypeIndex | RelocKind::TableNumber) {
                let known = match reloc.kind {
                    RelocKind::TypeIndex => {
                        value == reloc.index && (value as usize) < module.types.len()
                    }
                    _ => value == 0,
                };
                if !known {
                    return Err(Error::Disagrees { offset: reloc.offset, kind: reloc.kind });
                }
                continue;
            }
            let Some(symbol) = module.symbols.get(reloc.index as usize) else {
                return Err(Error::Malformed { at, what: "a relocation of no symbol" });
            };
            let (to, how, expected, within) = match (reloc.kind, *symbol) {
                (RelocKind::FunctionIndex, Symbol::Function { index, .. }) => {
                    (index.checked_sub(module.imported_functions), How::Call, Some(index), 0)
                }
                (RelocKind::TableIndex, Symbol::Function { index, .. }) => {
                    // A function whose slot is taken has one.
                    let Some(slot) = slots.get(index as usize).copied().flatten() else {
                        return Err(Error::Disagrees { offset: reloc.offset, kind: reloc.kind });
                    };
                    (index.checked_sub(module.imported_functions), How::Slot, Some(slot), 0)
                }
                (RelocKind::TableIndexRel, Symbol::Function { index, .. }) => {
                    (index.checked_sub(module.imported_functions), How::Slot, None, 0)
                }
                (RelocKind::GlobalIndex, Symbol::Function { index, .. }) => {
                    (index.checked_sub(module.imported_functions), How::Got, None, 0)
                }
                (RelocKind::GlobalIndex, Symbol::Data { place, .. }) => {
                    (place.and_then(node_of), How::Got, None, 0)
                }
                (RelocKind::GlobalIndex, Symbol::Global { index }) => {
                    (None, How::Got, Some(index), 0)
                }
                (
                    RelocKind::MemoryAddr | RelocKind::MemoryAddrRel | RelocKind::MemoryAddrOffset,
                    Symbol::Data { place, .. },
                ) => {
                    let node = place.and_then(node_of);
                    let address = place.and_then(address_of);
                    let expected = address
                        .filter(|_| reloc.kind != RelocKind::MemoryAddrRel)
                        .map(|address| address.wrapping_add_signed(reloc.addend));
                    let within = match (node, address) {
                        (Some(node), Some(address)) => {
                            let atom = atoms[(node - functions) as usize];
                            (address - atom.address) as i32 + reloc.addend
                        }
                        _ => 0,
                    };
                    (node, How::Address, expected, within)
                }
                _ => return Err(Error::Unsupported(Unsupported::RelocationSymbol(reloc.kind))),
            };
            if expected.is_some_and(|expected| expected != value) {
                return Err(Error::Disagrees { offset: reloc.offset, kind: reloc.kind });
            }
            if reloc.kind == RelocKind::GlobalIndex && value as usize >= module.globals.len() {
                return Err(Error::Disagrees { offset: reloc.offset, kind: reloc.kind });
            }
            if let Some(to) = to {
                refs.push(Ref {
                    from: Some(body as u32),
                    to,
                    how,
                    at: reloc.offset,
                    within,
                    in_data: false,
                });
            }
        }
        // Data: each relocation is in the object its address falls in, if any.
        for reloc in &module.data_relocs {
            let at = module.data_at + reloc.offset as usize;
            let index = module.segments.partition_point(|segment| segment.bytes.start <= at);
            let segment = index.checked_sub(1).map(|index| &module.segments[index]);
            let Some(segment) = segment.filter(|segment| at + 4 <= segment.bytes.end) else {
                return Err(Error::Malformed { at, what: "a data relocation in no segment" });
            };
            let address = segment.address + (at - segment.bytes.start) as u32;
            let from = {
                let index = atoms.partition_point(|atom| atom.address <= address);
                index
                    .checked_sub(1)
                    .filter(|index| address < atoms[*index].address + atoms[*index].size)
                    .map(|index| functions + index as u32)
            };
            let value = u32::from_le_bytes([
                module.bytes[at],
                module.bytes[at + 1],
                module.bytes[at + 2],
                module.bytes[at + 3],
            ]);
            let Some(symbol) = module.symbols.get(reloc.index as usize) else {
                return Err(Error::Malformed { at, what: "a relocation of no symbol" });
            };
            let (to, how, expected, within) = match (reloc.kind, *symbol) {
                (RelocKind::TableIndexData, Symbol::Function { index, .. }) => {
                    let Some(slot) = slots.get(index as usize).copied().flatten() else {
                        return Err(Error::Disagrees { offset: reloc.offset, kind: reloc.kind });
                    };
                    (index.checked_sub(module.imported_functions), How::Slot, Some(slot), 0)
                }
                (RelocKind::MemoryAddrData, Symbol::Data { place, .. }) => {
                    let node = place.and_then(node_of);
                    let target = place.and_then(address_of);
                    let expected = target.map(|target| target.wrapping_add_signed(reloc.addend));
                    let within = match (node, target) {
                        (Some(node), Some(target)) => {
                            let atom = atoms[(node - functions) as usize];
                            (target - atom.address) as i32 + reloc.addend
                        }
                        _ => 0,
                    };
                    (node, How::Address, expected, within)
                }
                _ => return Err(Error::Unsupported(Unsupported::RelocationSymbol(reloc.kind))),
            };
            if expected.is_some_and(|expected| expected != value) {
                return Err(Error::Disagrees { offset: reloc.offset, kind: reloc.kind });
            }
            if let Some(to) = to {
                refs.push(Ref { from, to, how, at: address, within, in_data: true });
            }
        }

        let nodes = functions as usize + atoms.len();
        let mut edges = vec![Vec::new(); nodes];
        let mut roots = BTreeSet::new();
        for reference in &refs {
            match reference.from {
                Some(from) => edges[from as usize].push(reference.to),
                None => drop(roots.insert(reference.to)),
            }
        }
        for targets in &mut edges {
            targets.sort_unstable();
            targets.dedup();
        }
        let own = |function: u32| function.checked_sub(module.imported_functions);
        for export in &module.exports {
            if export.kind == crate::wasm::Kind::Function {
                roots.extend(own(export.index));
            }
        }
        roots.extend(module.start.and_then(own));
        // A function is the host's if the host's object defines one of its names; one that no
        // symbol names is the linker's own. Neither is ever moved.
        let mut named = vec![false; functions as usize];
        for symbol in &module.symbols {
            if let Symbol::Function { index, name, defined: true } = symbol
                && let Some(node) = own(*index)
            {
                named[node as usize] = true;
                if name.is_some_and(|name| host.contains(name)) {
                    roots.insert(node);
                }
            }
        }
        roots.extend((0..functions).filter(|node| !named[*node as usize]));
        Ok(Graph { functions, atoms, refs, edges, roots: roots.into_iter().collect(), fields })
    }

    pub fn nodes(&self) -> usize {
        self.edges.len()
    }

    pub fn is_function(&self, node: u32) -> bool {
        node < self.functions
    }

    /// A data node's object.
    pub fn atom(&self, node: u32) -> Atom {
        self.atoms[(node - self.functions) as usize]
    }

    /// A data node's bytes in the module.
    pub fn bytes<'a>(&self, module: &Module<'a>, node: u32) -> &'a [u8] {
        let atom = self.atom(node);
        let segment = &module.segments[atom.segment as usize];
        let start = segment.bytes.start + (atom.address - segment.address) as usize;
        &module.bytes[start..start + atom.size as usize]
    }

    /// How many bytes a node is in the module: a function's body, a data object's bytes.
    pub fn size(&self, module: &Module, node: u32) -> usize {
        match self.is_function(node) {
            true => module.bodies[node as usize].bytes.len(),
            false => self.atom(node).size as usize,
        }
    }
}

/// The data objects: what the data symbols cover, overlapping ones joined, in order of address,
/// each with the zero padding after it.
fn atoms(module: &Module) -> Result<Vec<Atom>, Error> {
    let mut ranges = Vec::new();
    for symbol in &module.symbols {
        // A symbol of a segment that isn't in the file (zeroed memory the linker only reserves)
        // has no bytes to move.
        if let Symbol::Data { place: Some(place), .. } = symbol
            && place.size > 0
            && let Some(segment) = module.segments.get(place.segment as usize)
        {
            if (place.offset as usize).saturating_add(place.size as usize) > segment.bytes.len() {
                return Err(Error::Malformed {
                    at: segment.bytes.start,
                    what: "a data symbol past its segment's end",
                });
            }
            ranges.push((segment.address + place.offset, place.size, place.segment));
        }
    }
    ranges.sort_unstable();
    let mut atoms: Vec<Atom> = Vec::new();
    for (address, size, segment) in ranges {
        match atoms.last_mut() {
            Some(last) if last.segment == segment && address < last.address + last.size => {
                last.size = last.size.max(address + size - last.address);
            }
            _ => atoms.push(Atom { address, size, segment, padding: 0 }),
        }
    }
    for index in 1..atoms.len() {
        let (before, after) = (atoms[index - 1], atoms[index]);
        let end = before.address + before.size;
        if before.segment != after.segment || after.address - end >= PADDING || after.address == end
        {
            continue;
        }
        let segment = &module.segments[before.segment as usize];
        let start = segment.bytes.start + (end - segment.address) as usize;
        let gap = &module.bytes[start..start + (after.address - end) as usize];
        if gap.iter().all(|byte| *byte == 0) {
            atoms[index - 1].size += gap.len() as u32;
            atoms[index - 1].padding = gap.len() as u32;
        }
    }
    Ok(atoms)
}
