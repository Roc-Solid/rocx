//! Reading and writing wasm, as far as the splitter needs: a linked module's sections, its symbols
//! (the `linking` section) and the relocations the linker kept (`reloc.CODE`, `reloc.DATA`).
//!
//! No instruction is ever decoded. What a function's body holds besides its own bytes (a
//! function's, a global's or a type's index, a table slot, an address) is a field a relocation
//! points at, five bytes wide whatever its value: `Reloc::read` and `Field` are all the reading of
//! code there is. Constant expressions (a global's value, a segment's offset) are the one place an
//! opcode is looked at.
//!
//! Text from the file becomes an enum here, once: a section's id, a relocation's type, a symbol's
//! and an export's kind. The rest of the crate matches on those.

use crate::Error;
use std::collections::BTreeMap;
use std::ops::Range;

/// A cursor over a module's bytes, up to `end`.
pub struct Reader<'a> {
    pub bytes: &'a [u8],
    pub at: usize,
    pub end: usize,
}

impl<'a> Reader<'a> {
    pub fn new(bytes: &'a [u8], range: Range<usize>) -> Self {
        Reader { bytes, at: range.start, end: range.end }
    }

    pub fn done(&self) -> bool {
        self.at >= self.end
    }

    fn short<T>(&self, what: &'static str) -> Result<T, Error> {
        Err(Error::Malformed { at: self.at, what })
    }

    pub fn byte(&mut self) -> Result<u8, Error> {
        if self.at >= self.end {
            return self.short("the module ends in the middle of a section");
        }
        self.at += 1;
        Ok(self.bytes[self.at - 1])
    }

    /// An unsigned LEB128 number of at most 64 bits.
    pub fn u64(&mut self) -> Result<u64, Error> {
        let mut result = 0u64;
        let mut shift = 0;
        loop {
            let byte = self.byte()?;
            if shift >= 64 {
                return self.short("a number of more than 64 bits");
            }
            result |= u64::from(byte & 0x7f) << shift;
            shift += 7;
            if byte < 0x80 {
                return Ok(result);
            }
        }
    }

    pub fn u32(&mut self) -> Result<u32, Error> {
        match u32::try_from(self.u64()?) {
            Ok(number) => Ok(number),
            Err(_) => self.short("a number of more than 32 bits"),
        }
    }

    /// A signed LEB128 number of at most 64 bits.
    pub fn s64(&mut self) -> Result<i64, Error> {
        let mut result = 0i64;
        let mut shift = 0;
        loop {
            let byte = self.byte()?;
            if shift >= 64 {
                return self.short("a number of more than 64 bits");
            }
            result |= i64::from(byte & 0x7f) << shift;
            shift += 7;
            if byte < 0x80 {
                if shift < 64 && byte & 0x40 != 0 {
                    result |= -1i64 << shift;
                }
                return Ok(result);
            }
        }
    }

    pub fn s32(&mut self) -> Result<i32, Error> {
        match i32::try_from(self.s64()?) {
            Ok(number) => Ok(number),
            Err(_) => self.short("a number of more than 32 bits"),
        }
    }

    pub fn take(&mut self, count: usize) -> Result<&'a [u8], Error> {
        if count > self.end - self.at {
            return self.short("the module ends in the middle of a section");
        }
        self.at += count;
        Ok(&self.bytes[self.at - count..self.at])
    }

    pub fn name(&mut self) -> Result<&'a str, Error> {
        let length = self.u32()? as usize;
        match std::str::from_utf8(self.take(length)?) {
            Ok(text) => Ok(text),
            Err(_) => self.short("a name that isn't UTF-8"),
        }
    }

    /// A table's or a memory's limits, which must be the plain kind: 32 bits, not shared.
    fn limits(&mut self) -> Result<Limits, Error> {
        match self.byte()? {
            0 => Ok(Limits { min: self.u32()?, max: None }),
            1 => Ok(Limits { min: self.u32()?, max: Some(self.u32()?) }),
            _ => Err(Error::Unsupported(Unsupported::Limits)),
        }
    }

    /// A constant expression, up to and with its `end`: its bytes, and whether it is one constant
    /// and nothing else (so a copy of it elsewhere means the same).
    fn constant(&mut self) -> Result<(&'a [u8], bool), Error> {
        let start = self.at;
        let mut instructions = 0;
        let mut plain = true;
        loop {
            match self.byte()? {
                0x0b => break,
                0x41 => drop(self.s32()?),
                0x42 => drop(self.s64()?),
                0x43 => drop(self.take(4)?),
                0x44 => drop(self.take(8)?),
                // `global.get`, `ref.null`: valid, but not a value a copy can stand for.
                0x23 => {
                    self.u32()?;
                    plain = false;
                }
                0xd0 => {
                    self.byte()?;
                    plain = false;
                }
                // `ref.func`: an index nothing here would renumber.
                0xd2 => return Err(Error::Unsupported(Unsupported::ConstantExpression)),
                // The extended constants' arithmetic, i32 and i64.
                0x6a..=0x6c | 0x7c..=0x7e => plain = false,
                0xfd => {
                    if self.u32()? != 12 {
                        return Err(Error::Unsupported(Unsupported::ConstantExpression));
                    }
                    self.take(16)?;
                }
                _ => return Err(Error::Unsupported(Unsupported::ConstantExpression)),
            }
            instructions += 1;
        }
        Ok((&self.bytes[start..self.at], plain && instructions == 1))
    }

    /// A segment's offset, which must be `i32.const`.
    fn offset(&mut self) -> Result<u32, Error> {
        if self.byte()? != 0x41 {
            return Err(Error::Unsupported(Unsupported::SegmentOffset));
        }
        let offset = self.s32()?;
        if self.byte()? != 0x0b {
            return Err(Error::Unsupported(Unsupported::SegmentOffset));
        }
        // An address or a slot past 2 GiB is written as a negative number.
        Ok(offset as u32)
    }
}

pub fn leb(out: &mut Vec<u8>, mut number: u32) {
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

pub fn sleb(out: &mut Vec<u8>, mut number: i32) {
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

pub fn name(out: &mut Vec<u8>, text: &str) {
    leb(out, text.len() as u32);
    out.extend_from_slice(text.as_bytes());
}

/// A section: its id, its length, its contents.
pub fn section(out: &mut Vec<u8>, id: u8, payload: &[u8]) {
    out.push(id);
    leb(out, payload.len() as u32);
    out.extend_from_slice(payload);
}

/// What the splitter refuses, having met it in a module: nothing a build of rocx's makes today.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Unsupported {
    /// A table or a memory that is shared, or of 64 bits.
    Limits,
    /// A constant expression with an instruction this doesn't read (`ref.func`, a vector's other
    /// instructions).
    ConstantExpression,
    /// A segment whose offset isn't `i32.const`.
    SegmentOffset,
    /// A type that isn't a function's, or a value type of more than one byte.
    Type,
    /// An import or an export of a tag.
    Tag,
    /// More than one table, or none; or the one there is isn't of functions.
    Tables,
    /// More than one memory, or none.
    Memories,
    /// An element segment that isn't an active list of functions in the table.
    ElementSegment,
    /// A data segment that isn't active in the memory (a passive one, which `memory.init` names by
    /// a number no relocation covers).
    DataSegment,
    /// A relocation of a type this doesn't know.
    Relocation(u8),
    /// A relocation's symbol isn't of the kind its type needs, or a relocation of code's kind is
    /// in data (or the other way round).
    RelocationSymbol(RelocKind),
    /// A call into another file that isn't a `call` or a `return_call` (the byte before the field).
    Call(u8),
    /// The module isn't an app's as rocx links it (`crate::app`): its memory or its table is its own,
    /// its stack pointer isn't its first global, or it has no `roc_mount` or `roc_run`.
    App,
    /// What an app runs over reaches into where the app is, or keeps its memory or its table to itself.
    Engine,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub min: u32,
    pub max: Option<u32>,
}

impl Limits {
    pub fn write(self, out: &mut Vec<u8>) {
        match self.max {
            None => {
                out.push(0);
                leb(out, self.min);
            }
            Some(max) => {
                out.push(1);
                leb(out, self.min);
                leb(out, max);
            }
        }
    }
}

/// What an import or an export is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Kind {
    Function,
    Table,
    Memory,
    Global,
}

impl Kind {
    fn read(byte: u8) -> Result<Kind, Error> {
        match byte {
            0 => Ok(Kind::Function),
            1 => Ok(Kind::Table),
            2 => Ok(Kind::Memory),
            3 => Ok(Kind::Global),
            _ => Err(Error::Unsupported(Unsupported::Tag)),
        }
    }

    pub fn byte(self) -> u8 {
        match self {
            Kind::Function => 0,
            Kind::Table => 1,
            Kind::Memory => 2,
            Kind::Global => 3,
        }
    }
}

pub struct Import<'a> {
    pub module: &'a str,
    pub field: &'a str,
    pub kind: Kind,
    /// A function's type; nothing for the others.
    pub type_index: u32,
}

/// A global, the module's own or an imported one.
#[derive(Debug, Clone, Copy)]
pub struct Global<'a> {
    pub value_type: u8,
    pub mutable: bool,
    /// Its value, a constant expression with its `end`; empty for an imported one.
    pub init: &'a [u8],
    /// Whether its value is one constant and nothing else (not another global's value).
    pub plain: bool,
}

impl Global<'_> {
    /// Whether another module may define a copy of it instead of importing it: it never changes
    /// and its value is one constant.
    pub fn constant(&self) -> bool {
        !self.mutable && self.plain
    }
}

pub struct Export<'a> {
    pub name: &'a str,
    pub kind: Kind,
    pub index: u32,
}

/// A function's body: where its bytes are in the module (after its size), and its type.
#[derive(Debug, Clone)]
pub struct Body {
    pub bytes: Range<usize>,
    pub type_index: u32,
}

/// A data segment: its address in memory and where its bytes are in the module.
#[derive(Debug, Clone)]
pub struct Segment {
    pub address: u32,
    pub bytes: Range<usize>,
}

/// A symbol of the linker's table. Only what the graph needs is kept.
#[derive(Debug, Clone, Copy)]
pub enum Symbol<'a> {
    /// A function by its index (imported ones first), and its name if it has one.
    Function {
        index: u32,
        name: Option<&'a str>,
        defined: bool,
    },
    /// A data object: where it is, unless it is undefined or the linker's own mark of an address
    /// (`__memory_base`, `__heap_base`), which is no object.
    Data {
        name: &'a str,
        place: Option<Place>,
    },
    Global {
        index: u32,
    },
    /// A section, a table, a tag.
    Other,
}

/// Where a data symbol is: in which segment, how far in, how long.
#[derive(Debug, Clone, Copy)]
pub struct Place {
    pub segment: u32,
    pub offset: u32,
    pub size: u32,
}

/// A relocation's type, of those a linked wasm32 module has.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RelocKind {
    /// A function's index: `call`'s operand.
    FunctionIndex,
    /// A function's slot in the table, as a constant in code.
    TableIndex,
    /// The same, less the linker's `__table_base` (position-independent code's; the base is a
    /// constant of the linked module's, so the field is as fixed as a slot).
    TableIndexRel,
    /// A function's slot in the table, four bytes in data.
    TableIndexData,
    /// An address as a load's or a store's offset.
    MemoryAddrOffset,
    /// An address as a constant in code.
    MemoryAddr,
    /// The same, less the linker's `__memory_base`.
    MemoryAddrRel,
    /// An address, four bytes in data.
    MemoryAddrData,
    /// A type's index: `call_indirect`'s.
    TypeIndex,
    /// A global's index: `global.get`'s and `global.set`'s. Its symbol is the global, or the
    /// function or data object whose address the global holds (the linker's GOT).
    GlobalIndex,
    /// The table's number: `call_indirect`'s.
    TableNumber,
}

impl RelocKind {
    fn read(byte: u8) -> Result<RelocKind, Error> {
        match byte {
            0 => Ok(RelocKind::FunctionIndex),
            1 => Ok(RelocKind::TableIndex),
            12 => Ok(RelocKind::TableIndexRel),
            2 => Ok(RelocKind::TableIndexData),
            3 => Ok(RelocKind::MemoryAddrOffset),
            4 => Ok(RelocKind::MemoryAddr),
            11 => Ok(RelocKind::MemoryAddrRel),
            5 => Ok(RelocKind::MemoryAddrData),
            6 => Ok(RelocKind::TypeIndex),
            7 => Ok(RelocKind::GlobalIndex),
            20 => Ok(RelocKind::TableNumber),
            _ => Err(Error::Unsupported(Unsupported::Relocation(byte))),
        }
    }

    /// Whether the entry has an addend after its index.
    fn addend(byte: u8) -> bool {
        matches!(byte, 3 | 4 | 5 | 8 | 9 | 11 | 14 | 15 | 16 | 17 | 21 | 22 | 23 | 25)
    }

    /// How the field is written in code; `None` for a field in data (four bytes as they are).
    pub fn field(self) -> Option<Field> {
        match self {
            RelocKind::FunctionIndex
            | RelocKind::MemoryAddrOffset
            | RelocKind::TypeIndex
            | RelocKind::GlobalIndex
            | RelocKind::TableNumber => Some(Field::Unsigned),
            RelocKind::TableIndex
            | RelocKind::TableIndexRel
            | RelocKind::MemoryAddr
            | RelocKind::MemoryAddrRel => Some(Field::Signed),
            RelocKind::TableIndexData | RelocKind::MemoryAddrData => None,
        }
    }
}

/// A relocated field in code: a LEB128 number padded to five bytes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Field {
    Unsigned,
    Signed,
}

/// How wide a relocated field is in code.
pub const FIELD: usize = 5;

impl Field {
    /// The field's value, or `None` if the five bytes aren't a padded number of 32 bits.
    pub fn read(self, bytes: &[u8]) -> Option<u32> {
        if bytes.len() != FIELD || bytes[..4].iter().any(|byte| byte & 0x80 == 0) {
            return None;
        }
        let low = bytes[..4]
            .iter()
            .enumerate()
            .fold(0u32, |sum, (i, byte)| sum | (u32::from(byte & 0x7f) << (7 * i)));
        match (self, bytes[4]) {
            (Field::Unsigned, last @ 0..=0x0f) => Some(low | (u32::from(last) << 28)),
            // The last byte's low four bits are the number's top four, and the three above them
            // repeat its sign.
            (Field::Signed, last @ (0..=0x07 | 0x78..=0x7f)) => {
                Some(low | (u32::from(last & 0x0f) << 28))
            }
            _ => None,
        }
    }

    /// The value in as few bytes as it takes.
    pub fn write(self, out: &mut Vec<u8>, value: u32) {
        match self {
            Field::Unsigned => leb(out, value),
            Field::Signed => sleb(out, value as i32),
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct Reloc {
    pub kind: RelocKind,
    /// Where the field is, from the start of its section's contents.
    pub offset: u32,
    /// The symbol's index (`TypeIndex`: the type's).
    pub index: u32,
    pub addend: i32,
}

impl Reloc {
    fn read(reader: &mut Reader) -> Result<Reloc, Error> {
        let byte = reader.byte()?;
        let offset = reader.u32()?;
        let index = reader.u32()?;
        let addend = if RelocKind::addend(byte) { reader.s32()? } else { 0 };
        Ok(Reloc { kind: RelocKind::read(byte)?, offset, index, addend })
    }
}

/// A linked module, read: every section the splitter writes again, the symbols and the
/// relocations.
pub struct Module<'a> {
    pub bytes: &'a [u8],
    /// Each type's bytes, as written.
    pub types: Vec<&'a [u8]>,
    pub imports: Vec<Import<'a>>,
    pub imported_functions: u32,
    pub imported_globals: u32,
    /// Whether the table and the memory are imports.
    pub imported_table: bool,
    pub imported_memory: bool,
    pub table: Limits,
    pub memory: Limits,
    /// Every global: the imported ones first.
    pub globals: Vec<Global<'a>>,
    pub exports: Vec<Export<'a>>,
    /// The start function's index.
    pub start: Option<u32>,
    /// The table's contents: each slot a segment fills, and the function in it.
    pub slots: BTreeMap<u32, u32>,
    /// Whether the module counts its data segments before its code (a section of its own).
    pub data_count: bool,
    /// The module's own functions, in order: function `imported_functions + i` is `bodies[i]`.
    pub bodies: Vec<Body>,
    /// Where the code section's contents start: a code relocation's offset is from here.
    pub code_at: usize,
    pub segments: Vec<Segment>,
    /// Where the data section's contents start.
    pub data_at: usize,
    /// The functions' names (the name section's), by index.
    pub names: BTreeMap<u32, &'a str>,
    /// Whether the module has its symbols and relocations (a `linking` section): without them it
    /// can be read, not split.
    pub linked: bool,
    pub symbols: Vec<Symbol<'a>>,
    /// The relocations, in the order of their offsets.
    pub code_relocs: Vec<Reloc>,
    pub data_relocs: Vec<Reloc>,
}

struct Section<'a> {
    id: u8,
    /// A custom section's name.
    name: &'a str,
    /// Its contents (after a custom section's name).
    range: Range<usize>,
    /// Where its contents start, the name included.
    payload: usize,
}

fn sections(bytes: &[u8]) -> Result<Vec<Section<'_>>, Error> {
    if bytes.len() < 8 || bytes[..8] != [0, b'a', b's', b'm', 1, 0, 0, 0] {
        return Err(Error::Malformed { at: 0, what: "not a wasm module" });
    }
    let mut reader = Reader::new(bytes, 8..bytes.len());
    let mut out = Vec::new();
    while !reader.done() {
        let id = reader.byte()?;
        let size = reader.u32()? as usize;
        let payload = reader.at;
        reader.take(size)?;
        let end = reader.at;
        let mut inner = Reader::new(bytes, payload..end);
        let name = if id == 0 { inner.name()? } else { "" };
        out.push(Section { id, name, range: inner.at..end, payload });
    }
    Ok(out)
}

/// The symbol table of a `linking` section.
fn symbols<'a>(bytes: &'a [u8], range: Range<usize>) -> Result<Vec<Symbol<'a>>, Error> {
    const UNDEFINED: u32 = 0x10;
    const EXPLICIT_NAME: u32 = 0x40;
    const ABSOLUTE: u32 = 0x200;
    let mut reader = Reader::new(bytes, range);
    if reader.u32()? != 2 {
        return Err(Error::Malformed {
            at: reader.at,
            what: "a linking section of another version",
        });
    }
    let mut out = Vec::new();
    while !reader.done() {
        let kind = reader.byte()?;
        let size = reader.u32()? as usize;
        let end = reader.at + size;
        // 8: the symbol table. The others (segments' names, constructors, comdats) say nothing
        // about what refers to what.
        if kind == 8 {
            let mut reader = Reader::new(bytes, reader.at..end);
            for _ in 0..reader.u32()? {
                let kind = reader.byte()?;
                let flags = reader.u32()?;
                let defined = flags & UNDEFINED == 0;
                out.push(match kind {
                    // A function, a global, a tag, a table: an index, and a name unless it is an
                    // import called by the import's own name.
                    0 | 2 | 4 | 5 => {
                        let index = reader.u32()?;
                        let name = (defined || flags & EXPLICIT_NAME != 0)
                            .then(|| reader.name())
                            .transpose()?;
                        match kind {
                            0 => Symbol::Function { index, name, defined },
                            2 => Symbol::Global { index },
                            _ => Symbol::Other,
                        }
                    }
                    1 => {
                        let name = reader.name()?;
                        let place = if defined {
                            let segment = reader.u32()?;
                            let offset = reader.u64()?;
                            let size = reader.u64()?;
                            (flags & ABSOLUTE == 0).then_some(Place {
                                segment,
                                offset: offset as u32,
                                size: size as u32,
                            })
                        } else {
                            None
                        };
                        Symbol::Data { name, place }
                    }
                    3 => {
                        reader.u32()?;
                        Symbol::Other
                    }
                    _ => {
                        return Err(Error::Malformed {
                            at: reader.at,
                            what: "a symbol of no kind",
                        });
                    }
                });
            }
        }
        reader.take(size)?;
    }
    Ok(out)
}

/// `object` with its undefined functions wanted, not weak: Roc's compiler marks the platform's hosted
/// functions weak, and a linker that has no definition of a weak function puts one that traps in its
/// place, where the app is to import it (`crate::app`).
pub fn wanted(object: &[u8]) -> Result<Vec<u8>, Error> {
    const WEAK: u32 = 1;
    const UNDEFINED: u32 = 0x10;
    const EXPLICIT_NAME: u32 = 0x40;
    let mut out = object.to_vec();
    for section in sections(object)?.iter().filter(|each| each.id == 0 && each.name == "linking") {
        let mut reader = Reader::new(object, section.range.clone());
        reader.u32()?;
        while !reader.done() {
            let kind = reader.byte()?;
            let size = reader.u32()? as usize;
            let end = reader.at + size;
            if kind == 8 {
                let mut reader = Reader::new(object, reader.at..end);
                for _ in 0..reader.u32()? {
                    let kind = reader.byte()?;
                    let at = reader.at;
                    let flags = reader.u32()?;
                    // The flags' first byte holds both bits, whatever the rest are.
                    if kind == 0 && flags & UNDEFINED != 0 {
                        out[at] &= !(WEAK as u8);
                    }
                    let named = flags & UNDEFINED == 0 || flags & EXPLICIT_NAME != 0;
                    match kind {
                        0 | 2 | 4 | 5 => {
                            reader.u32()?;
                            if named {
                                reader.name()?;
                            }
                        }
                        1 => {
                            reader.name()?;
                            if flags & UNDEFINED == 0 {
                                reader.u32()?;
                                reader.u64()?;
                                reader.u64()?;
                            }
                        }
                        _ => drop(reader.u32()?),
                    }
                }
            }
            reader.take(size)?;
        }
    }
    Ok(out)
}

/// The names of a module's custom sections, in order.
pub fn custom_sections(bytes: &[u8]) -> Result<Vec<&str>, Error> {
    Ok(sections(bytes)?
        .into_iter()
        .filter(|section| section.id == 0)
        .map(|section| section.name)
        .collect())
}

impl<'a> Module<'a> {
    pub fn read(bytes: &'a [u8]) -> Result<Module<'a>, Error> {
        let all = sections(bytes)?;
        let mut module = Module {
            bytes,
            types: Vec::new(),
            imports: Vec::new(),
            imported_functions: 0,
            imported_globals: 0,
            imported_table: false,
            imported_memory: false,
            table: Limits { min: 0, max: None },
            memory: Limits { min: 0, max: None },
            globals: Vec::new(),
            exports: Vec::new(),
            start: None,
            slots: BTreeMap::new(),
            data_count: false,
            bodies: Vec::new(),
            code_at: 0,
            segments: Vec::new(),
            data_at: 0,
            names: BTreeMap::new(),
            linked: false,
            symbols: Vec::new(),
            code_relocs: Vec::new(),
            data_relocs: Vec::new(),
        };
        let mut function_types = Vec::new();
        let (mut tables, mut memories) = (0, 0);
        let (mut code_section, mut data_section) = (None, None);
        for (index, section) in all.iter().enumerate() {
            let mut reader = Reader::new(bytes, section.range.clone());
            match section.id {
                1 => {
                    for _ in 0..reader.u32()? {
                        let start = reader.at;
                        if reader.byte()? != 0x60 {
                            return Err(Error::Unsupported(Unsupported::Type));
                        }
                        for _ in 0..2 {
                            let count = reader.u32()? as usize;
                            // Numbers, vectors, `funcref`, `externref`: one byte each.
                            if reader.take(count)?.iter().any(|byte| *byte < 0x6f) {
                                return Err(Error::Unsupported(Unsupported::Type));
                            }
                        }
                        module.types.push(&bytes[start..reader.at]);
                    }
                }
                2 => {
                    for _ in 0..reader.u32()? {
                        let (from, field) = (reader.name()?, reader.name()?);
                        let kind = Kind::read(reader.byte()?)?;
                        let mut type_index = 0;
                        match kind {
                            Kind::Function => {
                                type_index = reader.u32()?;
                                module.imported_functions += 1;
                            }
                            Kind::Table => {
                                if reader.byte()? != 0x70 {
                                    return Err(Error::Unsupported(Unsupported::Tables));
                                }
                                module.table = reader.limits()?;
                                module.imported_table = true;
                                tables += 1;
                            }
                            Kind::Memory => {
                                module.memory = reader.limits()?;
                                module.imported_memory = true;
                                memories += 1;
                            }
                            Kind::Global => {
                                let value_type = reader.byte()?;
                                let mutable = reader.byte()? == 1;
                                module.globals.push(Global {
                                    value_type,
                                    mutable,
                                    init: &[],
                                    plain: false,
                                });
                                module.imported_globals += 1;
                            }
                        }
                        module.imports.push(Import { module: from, field, kind, type_index });
                    }
                }
                3 => {
                    for _ in 0..reader.u32()? {
                        function_types.push(reader.u32()?);
                    }
                }
                4 => {
                    for _ in 0..reader.u32()? {
                        if reader.byte()? != 0x70 {
                            return Err(Error::Unsupported(Unsupported::Tables));
                        }
                        module.table = reader.limits()?;
                        tables += 1;
                    }
                }
                5 => {
                    for _ in 0..reader.u32()? {
                        module.memory = reader.limits()?;
                        memories += 1;
                    }
                }
                6 => {
                    for _ in 0..reader.u32()? {
                        let value_type = reader.byte()?;
                        let mutable = reader.byte()? == 1;
                        let (init, plain) = reader.constant()?;
                        module.globals.push(Global { value_type, mutable, init, plain });
                    }
                }
                7 => {
                    for _ in 0..reader.u32()? {
                        let name = reader.name()?;
                        let kind = Kind::read(reader.byte()?)?;
                        module.exports.push(Export { name, kind, index: reader.u32()? });
                    }
                }
                8 => module.start = Some(reader.u32()?),
                9 => {
                    for _ in 0..reader.u32()? {
                        // 0: active in table 0. 2: active in a table it names, with the kind of
                        // its elements (0: functions).
                        let named = match reader.u32()? {
                            0 => false,
                            2 if reader.u32()? == 0 => true,
                            _ => return Err(Error::Unsupported(Unsupported::ElementSegment)),
                        };
                        let offset = reader.offset()?;
                        if named && reader.byte()? != 0 {
                            return Err(Error::Unsupported(Unsupported::ElementSegment));
                        }
                        for slot in 0..reader.u32()? {
                            module.slots.insert(offset + slot, reader.u32()?);
                        }
                    }
                }
                10 => {
                    code_section = Some(index);
                    module.code_at = section.payload;
                    for _ in 0..reader.u32()? {
                        let size = reader.u32()? as usize;
                        let start = reader.at;
                        reader.take(size)?;
                        module.bodies.push(Body { bytes: start..reader.at, type_index: 0 });
                    }
                }
                11 => {
                    data_section = Some(index);
                    module.data_at = section.payload;
                    for _ in 0..reader.u32()? {
                        match reader.u32()? {
                            0 => {}
                            2 if reader.u32()? == 0 => {}
                            _ => return Err(Error::Unsupported(Unsupported::DataSegment)),
                        }
                        let address = reader.offset()?;
                        let size = reader.u32()? as usize;
                        let start = reader.at;
                        reader.take(size)?;
                        module.segments.push(Segment { address, bytes: start..reader.at });
                    }
                }
                12 => module.data_count = true,
                0 => match section.name {
                    "linking" => {
                        module.symbols = symbols(bytes, section.range.clone())?;
                        module.linked = true;
                    }
                    "name" => {
                        while !reader.done() {
                            let kind = reader.byte()?;
                            let size = reader.u32()? as usize;
                            let end = reader.at + size;
                            // 1: the functions' names.
                            if kind == 1 {
                                let mut reader = Reader::new(bytes, reader.at..end);
                                for _ in 0..reader.u32()? {
                                    let function = reader.u32()?;
                                    module.names.insert(function, reader.name()?);
                                }
                            }
                            reader.take(size)?;
                        }
                    }
                    "reloc.CODE" | "reloc.DATA" => {
                        let target = reader.u32()? as usize;
                        let into = if Some(target) == code_section {
                            &mut module.code_relocs
                        } else if Some(target) == data_section {
                            &mut module.data_relocs
                        } else {
                            return Err(Error::Malformed {
                                at: reader.at,
                                what: "relocations of a section that isn't the code or the data",
                            });
                        };
                        for _ in 0..reader.u32()? {
                            into.push(Reloc::read(&mut reader)?);
                        }
                    }
                    // Anything else (the producers, the target's features, debug info) is left
                    // behind: see `emit`.
                    _ => {}
                },
                13 => return Err(Error::Unsupported(Unsupported::Tag)),
                _ => {
                    return Err(Error::Malformed {
                        at: section.payload,
                        what: "a section of no kind",
                    });
                }
            }
        }
        if tables != 1 {
            return Err(Error::Unsupported(Unsupported::Tables));
        }
        if memories != 1 {
            return Err(Error::Unsupported(Unsupported::Memories));
        }
        if function_types.len() != module.bodies.len() {
            return Err(Error::Malformed {
                at: module.code_at,
                what: "as many bodies as functions",
            });
        }
        for (body, type_index) in module.bodies.iter_mut().zip(function_types) {
            body.type_index = type_index;
        }
        module.code_relocs.sort_by_key(|reloc| reloc.offset);
        module.data_relocs.sort_by_key(|reloc| reloc.offset);
        Ok(module)
    }

    /// The type of a function, imported or the module's own.
    pub fn type_of(&self, function: u32) -> u32 {
        match function.checked_sub(self.imported_functions) {
            Some(own) => self.bodies[own as usize].type_index,
            None => {
                let mut functions =
                    self.imports.iter().filter(|import| import.kind == Kind::Function);
                functions.nth(function as usize).map_or(0, |import| import.type_index)
            }
        }
    }
}
