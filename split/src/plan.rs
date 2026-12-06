//! The planner (D-226): which file each function and data object goes to.
//!
//! Main is what the roots reach without passing a page's entry, and what every page reaches. Every
//! other node belongs to the exact set of pages that reach it, and the nodes of one set are a
//! piece. To begin with each piece is a chunk; then chunks are merged until none is small and a
//! page loads at most `Rules::most` of them. A chunk's pages are then all the pages of its pieces:
//! a page may load a piece it doesn't need, never miss one it does. A chunk that every page has
//! come to load is no chunk: its pieces are main's, and no page asks for a file all of them need.
//!
//! The same module and the same pages give the same plan: every choice among equals goes by the
//! chunks' page sets, in order.

use crate::graph::Graph;
use crate::pages::Page;
use crate::wasm::Module;
use std::collections::BTreeMap;

/// A set of pages, a bit each.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct Set(Vec<u64>);

impl Set {
    fn none(pages: usize) -> Set {
        Set(vec![0; pages.div_ceil(64)])
    }

    fn every(pages: usize) -> Set {
        let mut set = Set::none(pages);
        (0..pages).for_each(|page| set.add(page));
        set
    }

    fn add(&mut self, page: usize) {
        self.0[page / 64] |= 1 << (page % 64);
    }

    pub fn has(&self, page: usize) -> bool {
        self.0[page / 64] & (1 << (page % 64)) != 0
    }

    pub fn len(&self) -> usize {
        self.0.iter().map(|word| word.count_ones() as usize).sum()
    }

    pub fn is_empty(&self) -> bool {
        self.0.iter().all(|word| *word == 0)
    }

    /// Whether every page of `other` is in this one.
    pub fn holds(&self, other: &Set) -> bool {
        self.0.iter().zip(&other.0).all(|(mine, theirs)| theirs & !mine == 0)
    }

    /// How many pages of this set aren't in `other`.
    fn beyond(&self, other: &Set) -> usize {
        self.0
            .iter()
            .zip(&other.0)
            .map(|(mine, theirs)| (mine & !theirs).count_ones() as usize)
            .sum()
    }

    fn union(&self, other: &Set) -> Set {
        Set(self.0.iter().zip(&other.0).map(|(mine, theirs)| mine | theirs).collect())
    }

    pub fn pages(&self) -> impl Iterator<Item = usize> + '_ {
        (0..self.0.len() * 64).filter(|page| self.has(*page))
    }
}

/// Where a node goes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Home {
    Main,
    /// A chunk, by its number in `Plan::chunks`.
    Chunk(u32),
}

/// The planner's numbers (D-226's).
#[derive(Debug, Clone, Copy)]
pub struct Rules {
    /// A chunk estimated to compress to fewer bytes than this is always merged.
    pub smallest: usize,
    /// The most chunks a page loads, besides main.
    pub most: usize,
}

impl Default for Rules {
    fn default() -> Rules {
        Rules { smallest: 2048, most: 3 }
    }
}

/// `Plan::sets`'s first: every page.
pub const EVERY: u32 = 0;

pub struct Plan {
    /// How many pages the app has.
    pub pages: usize,
    /// The sets of pages nodes are reached by; `sets[EVERY]` is all of them.
    pub sets: Vec<Set>,
    /// Each node's set, in `sets`: the pages that may use it. What the roots reach is everybody's.
    pub reach: Vec<u32>,
    pub home: Vec<Home>,
    /// Each chunk's pages: the pages that load it.
    pub chunks: Vec<Set>,
    pub counts: Counts,
}

/// What the plan was made of, for a report.
#[derive(Debug, Clone, Copy, Default)]
pub struct Counts {
    /// Nodes the roots reach without passing an entry.
    pub core: usize,
    /// Nodes every page reaches, the roots don't.
    pub shared: usize,
    /// Nodes neither the roots nor any page reaches, kept in main as roots: none, if the
    /// relocations show every reference.
    pub unreached: usize,
    /// The pieces: the distinct sets of pages, short of all, that reach some node.
    pub pieces: usize,
    /// The pieces that joined main: each small, and reached by half the pages or more.
    pub joined_main: usize,
    /// The pieces of a merged chunk every page would load, which are main's instead.
    pub everyones: usize,
}

/// A node's weight in the planner's sums: about what its bytes come to compressed (a quarter of
/// code, a third of data, as brotli does on the builds measured). It depends on the node alone,
/// not on where the linker put it, so two builds of one app plan alike.
fn weight(module: &Module, graph: &Graph, node: u32) -> usize {
    match graph.is_function(node) {
        true => graph.size(module, node) / 4,
        false => (graph.atom(node).size - graph.atom(node).padding) as usize / 3,
    }
}

/// What `from` reaches, itself included, without passing a node of `stop`.
fn reach(graph: &Graph, from: impl Iterator<Item = u32>, stop: &[bool]) -> Vec<bool> {
    let mut seen = vec![false; graph.nodes()];
    let mut todo: Vec<u32> = from.filter(|node| !stop[*node as usize]).collect();
    while let Some(node) = todo.pop() {
        if std::mem::replace(&mut seen[node as usize], true) {
            continue;
        }
        todo.extend(graph.edges[node as usize].iter().filter(|next| !stop[**next as usize]));
    }
    seen
}

struct Chunk {
    weight: usize,
    /// The pieces in it, by their set's number.
    pieces: Vec<u32>,
    /// Whether each of its pieces is reached by at least half the pages: only such a chunk may
    /// join main. (Small pieces merged together soon have half the pages between them, and main
    /// would grow with the app.)
    wide: bool,
}

pub fn plan(module: &Module, graph: &Graph, pages: &[Page], rules: Rules) -> Plan {
    let nodes = graph.nodes();
    let count = pages.len();
    let mut is_root = vec![false; nodes];
    graph.roots.iter().for_each(|root| is_root[*root as usize] = true);
    // An entry that is a root too is main's, and so is all it reaches.
    let mut is_entry = vec![false; nodes];
    for entry in pages.iter().flat_map(|page| &page.entries) {
        is_entry[*entry as usize] = !is_root[*entry as usize];
    }
    // What nothing reaches is kept by the linker for a reason the relocations don't show: a root.
    let nothing = vec![false; nodes];
    let entries = (0..nodes as u32).filter(|node| is_entry[*node as usize]);
    let reached = reach(graph, graph.roots.iter().copied().chain(entries), &nothing);
    let mut counts = Counts::default();
    for node in 0..nodes {
        if !reached[node] {
            is_root[node] = true;
            counts.unreached += 1;
        }
    }
    let core = reach(graph, (0..nodes as u32).filter(|node| is_root[*node as usize]), &is_entry);
    counts.core = core.iter().filter(|core| **core).count() - counts.unreached;

    // Each node's pages. A page's reach stops at main alone: if it refers to another page's
    // entry, it reaches that too.
    let mut reached_by: Vec<Vec<u32>> = vec![Vec::new(); nodes];
    let mut seen_by = vec![usize::MAX; nodes];
    for (number, page) in pages.iter().enumerate() {
        let mut todo: Vec<u32> = page.entries.clone();
        while let Some(node) = todo.pop() {
            if core[node as usize]
                || std::mem::replace(&mut seen_by[node as usize], number) == number
            {
                continue;
            }
            reached_by[node as usize].push(number as u32);
            todo.extend(&graph.edges[node as usize]);
        }
    }
    let mut sets = vec![Set::every(count)];
    let every: Vec<u32> = (0..count as u32).collect();
    let mut numbers: BTreeMap<&[u32], u32> = BTreeMap::from([(every.as_slice(), EVERY)]);
    let mut reach_of = vec![EVERY; nodes];
    for node in (0..nodes).filter(|node| !core[*node]) {
        let by = reached_by[node].as_slice();
        reach_of[node] = *numbers.entry(by).or_insert_with(|| {
            let mut set = Set::none(count);
            by.iter().for_each(|page| set.add(*page as usize));
            sets.push(set);
            sets.len() as u32 - 1
        });
        counts.shared += usize::from(reach_of[node] == EVERY);
    }
    counts.pieces = sets.len() - 1;

    // Every piece a chunk of its own, by its pages.
    let mut weights = vec![0; sets.len()];
    for node in 0..nodes {
        weights[reach_of[node] as usize] += weight(module, graph, node as u32);
    }
    let mut chunks: BTreeMap<Set, Chunk> = (1..sets.len())
        .map(|piece| {
            let wide = sets[piece].len() * 2 >= count;
            (
                sets[piece].clone(),
                Chunk { weight: weights[piece], pieces: vec![piece as u32], wide },
            )
        })
        .collect();

    // What a merge costs: the bytes pages then load that they don't need.
    let cost = |a: (&Set, &Chunk), b: (&Set, &Chunk)| {
        b.0.beyond(a.0) * a.1.weight + a.0.beyond(b.0) * b.1.weight
    };
    let into_main = |a: (&Set, &Chunk)| (count - a.0.len()) * a.1.weight;
    let merge = |chunks: &mut BTreeMap<Set, Chunk>, a: &Set, b: &Set| {
        let (Some(first), Some(second)) = (chunks.remove(a), chunks.remove(b)) else { return };
        let merged =
            chunks.entry(a.union(b)).or_insert(Chunk { weight: 0, pieces: Vec::new(), wide: true });
        merged.weight += first.weight + second.weight;
        merged.wide &= first.wide && second.wide;
        merged.pieces.extend(first.pieces.into_iter().chain(second.pieces));
    };

    // No small chunk. A small piece that half the pages reach joins main; then the smallest of
    // the others, again and again, joins the chunk it costs least to be in.
    let small_and_wide = |chunk: &Chunk| chunk.weight < rules.smallest && chunk.wide;
    counts.joined_main = chunks.values().filter(|chunk| small_and_wide(chunk)).count();
    chunks.retain(|_, chunk| !small_and_wide(chunk));
    // (A chunk that has come to hold every page is main's, below: it is neither small nor one of
    // a page's count, though a small piece may still join it, at what joining main costs.)
    loop {
        let small = chunks
            .iter()
            .filter(|(pages, chunk)| chunk.weight < rules.smallest && pages.len() < count);
        let Some(a) = small.min_by_key(|(_, chunk)| chunk.weight).map(|(pages, _)| pages.clone())
        else {
            break;
        };
        let first = (&a, &chunks[&a]);
        let others = chunks.iter().filter(|(pages, _)| **pages != a);
        let Some(b) =
            others.min_by_key(|other| cost(first, *other)).map(|(pages, _)| pages.clone())
        else {
            break;
        };
        merge(&mut chunks, &a, &b);
    }
    // No page with too many: of its chunks, the pair that costs least to merge, or the wide one
    // that costs least to put in main. (A merge never gives a page more chunks, so one pass over
    // the pages is enough.)
    for page in 0..count {
        loop {
            let mine: Vec<(&Set, &Chunk)> =
                chunks.iter().filter(|(pages, _)| pages.has(page)).collect();
            if mine.iter().filter(|(pages, _)| pages.len() < count).count() <= rules.most {
                break;
            }
            let mut best: Option<(usize, Set, Option<Set>)> = None;
            for (index, a) in mine.iter().enumerate() {
                if a.1.wide && best.as_ref().is_none_or(|best| into_main(*a) < best.0) {
                    best = Some((into_main(*a), a.0.clone(), None));
                }
                for b in &mine[index + 1..] {
                    if best.as_ref().is_none_or(|best| cost(*a, *b) < best.0) {
                        best = Some((cost(*a, *b), a.0.clone(), Some(b.0.clone())));
                    }
                }
            }
            match best {
                Some((_, a, Some(b))) => merge(&mut chunks, &a, &b),
                Some((_, a, None)) => {
                    counts.joined_main += chunks.remove(&a).map_or(0, |chunk| chunk.pieces.len());
                }
                None => break,
            }
        }
    }

    // No chunk every page loads: merged, small pieces of a few pages each can have every page
    // between them, and then the chunk is a second file on every page's first load, for bytes
    // main would hold at the same cost to each. (Main may hold any piece: what a piece refers to
    // in a chunk is a slot or an address, and the pages that run it load that chunk.)
    chunks.retain(|pages, chunk| {
        let everyones = pages.len() == count;
        counts.everyones += if everyones { chunk.pieces.len() } else { 0 };
        !everyones
    });

    let mut home_of_piece = vec![Home::Main; sets.len()];
    let mut chunk_pages = Vec::new();
    for (number, (pages, chunk)) in chunks.into_iter().enumerate() {
        for piece in chunk.pieces {
            home_of_piece[piece as usize] = Home::Chunk(number as u32);
        }
        chunk_pages.push(pages);
    }
    let home = reach_of.iter().map(|piece| home_of_piece[*piece as usize]).collect();
    Plan { pages: count, sets, reach: reach_of, home, chunks: chunk_pages, counts }
}
