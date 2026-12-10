//! The planner (D-226): which file each function and data object goes to.
//!
//! The units of loading are the pages and the `<Lazy>` parts (D-254): a page's code loads with the
//! page, a part's when it first shows. Main is what the roots reach without passing a unit's
//! entry, and what every unit reaches. Every other node belongs to the exact set of units that
//! reach it, less each part that only pages in it show (what those pages load is in whenever the
//! part shows), and the nodes of one set are a piece. A page's or a part's reach stops at main, and
//! at the entries of the parts it shows; it passes through a page's entry it refers to. To begin
//! with each piece is a chunk; then chunks are merged until none is small and a unit loads at most
//! `Rules::most` of them. A chunk's units are then all the units of its pieces: a unit may load a
//! piece it doesn't need, never miss one it does. A chunk that every page has come to load is no
//! chunk: its pieces are main's, and no page asks for a file all of them need.
//!
//! A page names the parts it may show (`Plan::shows`): those its code refers to, those main's
//! does, and those a part it may show does.
//!
//! The same module and the same units give the same plan: every choice among equals goes by the
//! chunks' sets, in order.

use crate::graph::Graph;
use crate::pages::Page;
use crate::wasm::Module;
use std::collections::{BTreeMap, BTreeSet};

/// A set of units (pages, then parts), a bit each.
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

    /// Whether every unit of `other` is in this one.
    pub fn holds(&self, other: &Set) -> bool {
        self.0.iter().zip(&other.0).all(|(mine, theirs)| theirs & !mine == 0)
    }

    /// How many units of this set are in `other`.
    fn within(&self, other: &Set) -> usize {
        self.0
            .iter()
            .zip(&other.0)
            .map(|(mine, theirs)| (mine & theirs).count_ones() as usize)
            .sum()
    }

    /// How many units of this set aren't in `other`.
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

    pub fn units(&self) -> impl Iterator<Item = usize> + '_ {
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
    /// The most chunks a page loads besides main, and a part.
    pub most: usize,
}

impl Default for Rules {
    fn default() -> Rules {
        Rules { smallest: 2048, most: 3 }
    }
}

/// `Plan::sets`'s first: every unit.
pub const EVERY: u32 = 0;

pub struct Plan {
    /// How many pages the app has: the sets' first units, in the pages' order.
    pub pages: usize,
    /// How many `<Lazy>` parts: the units after the pages, in the parts' order.
    pub parts: usize,
    /// The sets of units nodes are reached by; `sets[EVERY]` is all of them.
    pub sets: Vec<Set>,
    /// Each node's set, in `sets`: the units that may use it. What the roots reach is everybody's.
    pub reach: Vec<u32>,
    pub home: Vec<Home>,
    /// Each chunk's units: the pages that load it, and the parts that load it as they first show.
    pub chunks: Vec<Set>,
    /// Each page's parts, by their number among the parts: the ones it may show.
    pub shows: Vec<Vec<usize>>,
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
    /// The pieces: the distinct sets of units, short of all, that reach some node.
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

/// The pages that show each part, by its number among the parts (`Plan::shows` turned round).
pub fn shown_on(shows: &[Vec<usize>], parts: usize) -> Vec<Vec<u32>> {
    let mut on = vec![Vec::new(); parts];
    for (page, shown) in shows.iter().enumerate() {
        shown.iter().for_each(|part| on[*part].push(page as u32));
    }
    on
}

/// `pages`, then `parts`: the units, each with its entries.
pub fn plan(module: &Module, graph: &Graph, pages: &[Page], parts: &[Page], rules: Rules) -> Plan {
    let nodes = graph.nodes();
    let units: Vec<&Page> = pages.iter().chain(parts).collect();
    let count = units.len();
    let mut is_root = vec![false; nodes];
    graph.roots.iter().for_each(|root| is_root[*root as usize] = true);
    // An entry that is a root too is main's, and so is all it reaches.
    let mut is_entry = vec![false; nodes];
    for entry in units.iter().flat_map(|unit| &unit.entries) {
        is_entry[*entry as usize] = !is_root[*entry as usize];
    }
    let mut part_of = vec![None; nodes];
    for (number, part) in parts.iter().enumerate() {
        for entry in part.entries.iter().filter(|entry| is_entry[**entry as usize]) {
            part_of[*entry as usize] = Some(number);
        }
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

    // Each node's units, and the parts each unit refers to. A unit's reach stops at main, and at
    // another part's entry; if it refers to a page's entry, it reaches that too.
    let mut reached_by: Vec<Vec<u32>> = vec![Vec::new(); nodes];
    let mut seen_by = vec![usize::MAX; nodes];
    let mut refers: Vec<BTreeSet<usize>> = vec![BTreeSet::new(); count];
    for (number, unit) in units.iter().enumerate() {
        let mut todo: Vec<u32> = unit.entries.clone();
        while let Some(node) = todo.pop() {
            if core[node as usize]
                || std::mem::replace(&mut seen_by[node as usize], number) == number
            {
                continue;
            }
            reached_by[node as usize].push(number as u32);
            for next in &graph.edges[node as usize] {
                match part_of[*next as usize] {
                    Some(part) if !unit.entries.contains(next) => drop(refers[number].insert(part)),
                    _ => todo.push(*next),
                }
            }
        }
    }
    // The parts each page may show: those its code refers to, main's does, and those parts do.
    let mains: Vec<usize> = (0..nodes)
        .filter(|node| core[*node])
        .flat_map(|node| graph.edges[node].iter().filter_map(|next| part_of[*next as usize]))
        .collect();
    let shows: Vec<Vec<usize>> = (0..pages.len())
        .map(|page| {
            let mut shown = BTreeSet::new();
            let mut todo: Vec<usize> = refers[page].iter().chain(&mains).copied().collect();
            while let Some(part) = todo.pop() {
                if shown.insert(part) {
                    todo.extend(&refers[pages.len() + part]);
                }
            }
            shown.into_iter().collect()
        })
        .collect();
    // What every page that shows a part reaches is in whenever the part shows: the part needs no
    // chunk of its own for it. (Else a part, which reaches much that pages share, would have its
    // share of each in pieces of their own, which its few chunks would then merge, into main.)
    let shown_on = shown_on(&shows, parts.len());
    for by in &mut reached_by {
        let theirs = |part: usize| {
            !shown_on[part].is_empty() && shown_on[part].iter().all(|page| by.contains(page))
        };
        let mine: Vec<u32> = by
            .iter()
            .copied()
            .filter(|unit| {
                (*unit as usize).checked_sub(pages.len()).is_none_or(|part| !theirs(part))
            })
            .collect();
        *by = mine;
    }

    let mut sets = vec![Set::every(count)];
    let every: Vec<u32> = (0..count as u32).collect();
    let mut numbers: BTreeMap<&[u32], u32> = BTreeMap::from([(every.as_slice(), EVERY)]);
    let mut reach_of = vec![EVERY; nodes];
    for node in (0..nodes).filter(|node| !core[*node]) {
        let by = reached_by[node].as_slice();
        reach_of[node] = *numbers.entry(by).or_insert_with(|| {
            let mut set = Set::none(count);
            by.iter().for_each(|unit| set.add(*unit as usize));
            sets.push(set);
            sets.len() as u32 - 1
        });
        counts.shared += usize::from(reach_of[node] == EVERY);
    }
    counts.pieces = sets.len() - 1;

    // Whether a set has every page, and how many pages it has: what main is measured by (a part
    // is loaded on demand, and main by every page).
    let mut all_pages = Set::none(count);
    (0..pages.len()).for_each(|page| all_pages.add(page));
    let everyones = |set: &Set| set.holds(&all_pages);
    let pages_in = |set: &Set| set.within(&all_pages);

    // Every piece a chunk of its own, by its units.
    let mut weights = vec![0; sets.len()];
    for node in 0..nodes {
        weights[reach_of[node] as usize] += weight(module, graph, node as u32);
    }
    let mut chunks: BTreeMap<Set, Chunk> = (1..sets.len())
        .map(|piece| {
            let wide = pages_in(&sets[piece]) * 2 >= pages.len();
            (
                sets[piece].clone(),
                Chunk { weight: weights[piece], pieces: vec![piece as u32], wide },
            )
        })
        .collect();

    // What a merge costs: the bytes units then load that they don't need.
    let cost = |a: (&Set, &Chunk), b: (&Set, &Chunk)| {
        b.0.beyond(a.0) * a.1.weight + a.0.beyond(b.0) * b.1.weight
    };
    let into_main = |a: (&Set, &Chunk)| (pages.len() - pages_in(a.0)) * a.1.weight;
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
    // a unit's count, though a small piece may still join it, at what joining main costs.)
    loop {
        let small = chunks
            .iter()
            .filter(|(units, chunk)| chunk.weight < rules.smallest && !everyones(units));
        let Some(a) = small.min_by_key(|(_, chunk)| chunk.weight).map(|(units, _)| units.clone())
        else {
            break;
        };
        let first = (&a, &chunks[&a]);
        let others = chunks.iter().filter(|(units, _)| **units != a);
        let Some(b) =
            others.min_by_key(|other| cost(first, *other)).map(|(units, _)| units.clone())
        else {
            break;
        };
        merge(&mut chunks, &a, &b);
    }
    // No unit with too many: of its chunks, the pair that costs least to merge, or the wide one
    // that costs least to put in main. (A merge never gives a unit more chunks, so one pass over
    // the units is enough.)
    for unit in 0..count {
        loop {
            let mine: Vec<(&Set, &Chunk)> =
                chunks.iter().filter(|(units, _)| units.has(unit)).collect();
            if mine.iter().filter(|(units, _)| !everyones(units)).count() <= rules.most {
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
    // in a chunk is a slot or an address, and the units that run it load that chunk.)
    chunks.retain(|units, chunk| {
        let everyones = everyones(units);
        counts.everyones += if everyones { chunk.pieces.len() } else { 0 };
        !everyones
    });

    let mut home_of_piece = vec![Home::Main; sets.len()];
    let mut chunk_units = Vec::new();
    for (number, (units, chunk)) in chunks.into_iter().enumerate() {
        for piece in chunk.pieces {
            home_of_piece[piece as usize] = Home::Chunk(number as u32);
        }
        chunk_units.push(units);
    }
    let home = reach_of.iter().map(|piece| home_of_piece[*piece as usize]).collect();
    Plan {
        pages: pages.len(),
        parts: parts.len(),
        sets,
        reach: reach_of,
        home,
        chunks: chunk_units,
        shows,
        counts,
    }
}
