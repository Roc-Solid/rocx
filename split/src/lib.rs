//! rocx-split: an app's browser wasm cut into a main file and a chunk for each set of pages
//! (D-226) and `<Lazy>` parts (D-254). The planner and the splitter together, reading and writing
//! wasm with code of its own.
//!
//! In: the app's module as rocx links it, alone (`app`), its relocations kept (wasm-ld's
//! `--emit-relocs`: the `linking` and `reloc.*` sections), and a way to find the app's pages in it
//! (`pages::listed` for a build of rocx's); its parts are found by their markers (`pages::parts`). Out (`Split`): main, the chunks named by their content, and the
//! manifest, line N of which is page N's chunks and the parts it may show with theirs.
//!
//! The steps, each a module:
//!
//! - `wasm`: the module read, as far as the splitter needs it. No instruction decoder: what a
//!   function refers to is in fields that relocations point at.
//! - `graph`: what refers to what, from the relocations.
//! - `pages`: each page's entries, and each part's.
//! - `plan`: which file each function and data object goes to.
//! - `proof`: that no page or part can come to something it hasn't loaded. A plan that fails is
//!   an error.
//! - `emit`: the files written.
//!
//! The same input gives the same bytes: nothing here depends on a hash map's order, the time, or
//! the machine.

pub mod app;
pub mod emit;
pub mod graph;
pub mod pages;
pub mod plan;
pub mod proof;
pub mod wasm;

use std::fmt;

/// Why a module wasn't split.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    /// The bytes aren't a wasm module, or one of its sections doesn't read as one: where in the
    /// file, and what was expected.
    Malformed { at: usize, what: &'static str },
    /// The module has no `linking` section: it wasn't linked with its relocations kept.
    NoRelocations,
    /// The module has something the splitter doesn't handle.
    Unsupported(wasm::Unsupported),
    /// A relocated field in the code isn't a number padded to five bytes: where in the code
    /// section. The splitter relies on every such field being one.
    Field { offset: u32, kind: wasm::RelocKind },
    /// A relocated field's value isn't what its relocation's symbol says: the relocations aren't
    /// this module's.
    Disagrees { offset: u32, kind: wasm::RelocKind },
    /// The pages weren't found.
    Pages(pages::Missing),
    /// The plan failed its proof: a bug in the planner.
    Proof(proof::Flaw),
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            Error::Malformed { at, what } => {
                write!(f, "the wasm doesn't read at byte {at}: {what}")
            }
            Error::NoRelocations => {
                write!(f, "the wasm has no relocations (it wasn't linked with --emit-relocs)")
            }
            Error::Unsupported(what) => {
                write!(f, "the wasm has something the splitter doesn't handle: {what:?}")
            }
            Error::Field { offset, kind } => {
                write!(
                    f,
                    "the relocated field at {offset} in the code ({kind:?}) isn't five bytes padded"
                )
            }
            Error::Disagrees { offset, kind } => {
                write!(f, "the relocated field at {offset} ({kind:?}) isn't what its symbol says")
            }
            Error::Pages(missing) => {
                write!(f, "the app's pages weren't found in the wasm: {missing:?}")
            }
            Error::Proof(flaw) => {
                write!(f, "the split's plan failed its proof (a bug in rocx): {flaw:?}")
            }
        }
    }
}

impl std::error::Error for Error {}

/// How to split.
#[derive(Debug, Clone, Copy, Default)]
pub struct Options {
    pub rules: plan::Rules,
    /// Whether each file gets its functions' names (a name section), for reading a trap's stack.
    pub names: bool,
}

/// One chunk.
pub struct Chunk {
    /// `chunk-<16 hex digits>`: its bytes' FNV-1a hash of 64 bits, as rocx names a stylesheet. The
    /// file is this with `.wasm`.
    pub name: String,
    pub bytes: Vec<u8>,
    /// The pages that load it, by number.
    pub pages: Vec<usize>,
    /// The parts that load it as they first show, by their number in `Split::parts`.
    pub parts: Vec<usize>,
}

/// A module, split.
pub struct Split {
    /// Main: `app.wasm`.
    pub main: Vec<u8>,
    pub chunks: Vec<Chunk>,
    /// The app's pages, in the manifest's order.
    pub pages: Vec<pages::Page>,
    /// The app's `<Lazy>` parts, in the order of their names.
    pub parts: Vec<pages::Page>,
    /// Each page's parts, by number: the ones it may show.
    pub shows: Vec<Vec<usize>>,
    pub report: Report,
}

/// What was found and done, for a build's line and for a report.
#[derive(Debug, Clone, Copy, Default)]
pub struct Report {
    /// Relocated fields in code, each five bytes padded.
    pub fields: usize,
    pub plan: plan::Counts,
    pub emit: emit::Counts,
    /// Relocations between chunks that D-226's rule, said of whole chunks, would refuse
    /// (`proof::loose`).
    pub loose: usize,
    /// `<Lazy>` markers that named no part, or whose host can't load a part (`pages::Parts::left`):
    /// their code loads with the code around them.
    pub parts_left: usize,
}

impl Split {
    /// The manifest, `pages.txt`: line N is page N's chunks, their names with a space between (an
    /// empty line for a page that loads main alone); then, where the page may show a `<Lazy>` part,
    /// `|` and each part's name and chunks, with a space between, a part whose code is in main or in
    /// the page's chunks named with none (`5d0e7a21:`): `chunk-a chunk-b | 3fa2b91c:chunk-c,chunk-d
    /// 5d0e7a21:`. The browser takes a part it isn't told of for a mistake (`partIn`).
    pub fn manifest(&self) -> String {
        let mut out = String::new();
        for page in 0..self.pages.len() {
            let mut line = self.chunk_names(|chunk| chunk.pages.contains(&page)).join(" ");
            let parts: Vec<String> = self.shows[page]
                .iter()
                .map(|part| {
                    let names = self.chunk_names(|chunk| chunk.parts.contains(part));
                    format!("{}:{}", self.parts[*part].name, names.join(","))
                })
                .collect();
            if !parts.is_empty() {
                line.push_str(if line.is_empty() { "| " } else { " | " });
                line.push_str(&parts.join(" "));
            }
            out.push_str(&line);
            out.push('\n');
        }
        out
    }

    /// The names of the chunks `wanted`, in order. Two chunks of the same bytes are one file,
    /// named once.
    fn chunk_names(&self, wanted: impl Fn(&Chunk) -> bool) -> Vec<&str> {
        let mut names: Vec<&str> = Vec::new();
        for chunk in self.chunks.iter().filter(|chunk| wanted(chunk)) {
            if !names.contains(&chunk.name.as_str()) {
                names.push(&chunk.name);
            }
        }
        names
    }

    /// Every file to write beside start.js: its name and its bytes.
    pub fn files(&self) -> Vec<(String, Vec<u8>)> {
        let mut files = vec![("app.wasm".to_string(), self.main.clone())];
        files.extend(
            self.chunks.iter().map(|chunk| (format!("{}.wasm", chunk.name), chunk.bytes.clone())),
        );
        // No chunks, no manifest: a page's document then names none.
        if !self.chunks.is_empty() {
            files.push(("pages.txt".to_string(), self.manifest().into_bytes()));
        }
        files
    }
}

/// FNV-1a, 64 bits.
fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, byte| {
        (hash ^ u64::from(*byte)).wrapping_mul(0x0100_0000_01b3)
    })
}

/// Makes an app's files of `module`, its wasm as rocx links it (`app`), its relocations kept. `find`:
/// how its pages are found (`pages::listed`); none, for an app that is one file: it is main then,
/// its `<Lazy>` parts' code in it.
pub fn split(
    module: &[u8],
    find: Option<pages::Finder>,
    options: &Options,
) -> Result<Split, Error> {
    let module = wasm::Module::read(module)?;
    let graph = graph::Graph::of(&module)?;
    let (pages, parts) = match find {
        Some(find) => (find(&module, &graph)?, pages::parts(&module, &graph)),
        None => (Vec::new(), pages::Parts::default()),
    };
    let plan = plan::plan(&module, &graph, &pages, &parts.found, options.rules);
    proof::prove(&graph, &pages, &parts.found, &plan).map_err(Error::Proof)?;
    let files = emit::emit(&module, &graph, &plan, options.names)?;
    let report = Report {
        fields: graph.fields,
        plan: plan.counts,
        emit: files.counts,
        loose: proof::loose(&graph, &plan),
        parts_left: parts.left,
    };
    let chunks = files
        .chunks
        .into_iter()
        .zip(&plan.chunks)
        .map(|(bytes, units)| Chunk {
            name: format!("chunk-{:016x}", hash(&bytes)),
            bytes,
            pages: units.units().filter(|unit| *unit < plan.pages).collect(),
            parts: units.units().filter_map(|unit| unit.checked_sub(plan.pages)).collect(),
        })
        .collect();
    Ok(Split { main: files.main, chunks, pages, parts: parts.found, shows: plan.shows, report })
}
