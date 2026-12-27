//! Finding the app's pages in its module: for each page, in the order of the pages' numbers, the
//! nodes main only follows once the page's chunks are in (its entries).
//!
//! `listed` is the way a build of rocx's is read (D-226): the generated root has one list, a boxed
//! function for each page, and the list's last item is a boxed function nothing calls whose body
//! names one string, `MARKER`. From the string: the function that refers to it, the static
//! callable that holds that function's slot, the list that holds the callable's address. The items
//! before it are the pages. A page's entries are its item's static callable and the function the
//! callable names.
//!
//! An app that mounts trees (D-167) has a list for each tree's root too, found the same way by
//! `TREE_MARKER` and the number after it, which is the number of the list's first page: the
//! tree's pages come after the app's own, in the order of those numbers.
//!
//! The app's `<Lazy>` parts (D-254, `parts`) are found by their own strings, whoever finds the
//! pages: each is a unit of loading as a page is, its code loaded when it first shows.

use crate::Error;
use crate::graph::{Graph, How, Ref};
use crate::wasm::{Kind, Module};
use std::collections::{BTreeMap, BTreeSet};

/// The string the body of the list's last item names. Longer than a small string (11 bytes on
/// wasm32), which the compiler would keep in the code as numbers instead of in the data.
pub const MARKER: &str = "rocx:pages, and nothing after them";

/// What the last item of a mounted tree's list names, before the number of the list's first
/// page (`rocx:pages of a mounted tree, from 7`). No part of `MARKER`, nor `MARKER` of it.
pub const TREE_MARKER: &str = "rocx:pages of a mounted tree, from ";

/// What a `<Lazy>` part's box names (D-254), before the part's name, eight hex digits:
/// `rocx:lazy part 3fa2b91c`, which rocx's transpiler writes (`Transpile.lazy_mark`). No part of
/// `MARKER` or `TREE_MARKER`, nor they of it.
pub const PART_MARKER: &str = "rocx:lazy part ";

/// The function a module imports from `env` where its host loads a part's code (web/host's
/// `js_part`): without it, nothing loads a part's chunks, so no part is cut out.
pub const PART_IMPORT: &str = "roc_part";

/// One page of the app, or one of its `<Lazy>` parts.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Page {
    /// What to call it: a page's number, for a report; a part's name, which the manifest says
    /// and the part asks for its code by (`Host.part!`).
    pub name: String,
    /// The nodes that start it.
    pub entries: Vec<u32>,
}

/// Why the pages weren't found.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Missing {
    /// No data object holds the marker string: the module isn't a paged root's.
    Marker,
    /// More than one does.
    Markers(usize),
    /// Not exactly one function refers to the marker string.
    Function(usize),
    /// Not exactly one static callable holds that function's slot.
    Callable(usize),
    /// Not exactly one data object holds that callable's address.
    List(usize),
    /// The list's item of this number isn't a static callable: it names no function.
    Item(usize),
    /// A mounted tree's list says its first page has this number, and the lists before it end
    /// at another: the numbers have a gap, or two lists say the same.
    Tree(usize),
}

/// A way to find the pages.
pub type Finder = fn(&Module, &Graph) -> Result<Vec<Page>, Error>;

/// The pages of a module built from rocx's paged root, in the order of their numbers: the app's
/// own list, then each mounted tree's.
pub fn listed(module: &Module, graph: &Graph) -> Result<Vec<Page>, Error> {
    listed_by(module, graph, MARKER)
}

/// `listed`, the app's own list by another marker string.
pub fn listed_by(module: &Module, graph: &Graph, marker: &str) -> Result<Vec<Page>, Error> {
    let index = Index::of(graph);
    let holders: Vec<u32> = (graph.functions..graph.nodes() as u32)
        .filter(|node| find(graph.bytes(module, *node), marker.as_bytes()).is_some())
        .collect();
    let own = match holders[..] {
        [] => return Err(Error::Pages(Missing::Marker)),
        [one] => one,
        _ => return Err(Error::Pages(Missing::Markers(holders.len()))),
    };
    let mut pages = list_ending(graph, &index, own, 0)?;
    // The trees' lists, by the numbers their last items say.
    let mut trees: Vec<(usize, u32)> = (graph.functions..graph.nodes() as u32)
        .filter_map(|node| {
            let bytes = graph.bytes(module, node);
            let at = find(bytes, TREE_MARKER.as_bytes())? + TREE_MARKER.len();
            let digits: String = bytes[at..]
                .iter()
                .take_while(|byte| byte.is_ascii_digit())
                .map(|byte| *byte as char)
                .collect();
            Some((digits.parse().ok()?, node))
        })
        .collect();
    trees.sort_unstable();
    for (first, holder) in trees {
        if first != pages.len() {
            return Err(Error::Pages(Missing::Tree(first)));
        }
        pages.extend(list_ending(graph, &index, holder, first)?);
    }
    Ok(pages)
}

/// The pages of the list whose last item's function refers to the string in `holder`, numbered
/// from `first`.
fn list_ending(
    graph: &Graph,
    index: &Index,
    holder: u32,
    first: usize,
) -> Result<Vec<Page>, Error> {
    let functions = index.functions_above(graph, &[holder]);
    let [last] = functions[..] else {
        return Err(Error::Pages(Missing::Function(functions.len())));
    };
    let callables = index.callables(graph, last);
    let [callable] = callables[..] else {
        return Err(Error::Pages(Missing::Callable(callables.len())));
    };
    let holders: Vec<&Ref> = index
        .to(graph, callable)
        .filter(|reference| reference.in_data && reference.how == How::Address)
        .collect();
    let [in_list] = holders[..] else {
        return Err(Error::Pages(Missing::List(holders.len())));
    };
    let Some(list) = in_list.from else {
        return Err(Error::Pages(Missing::List(0)));
    };
    // The list's items are addresses, four bytes each: back from the last, as far as they go.
    let items: BTreeMap<u32, u32> = index
        .from(graph, list)
        .filter(|reference| reference.in_data && reference.how == How::Address)
        .map(|reference| (reference.at, reference.to))
        .collect();
    let mut found = Vec::new();
    let mut at = in_list.at;
    while let Some(item) = at.checked_sub(4).and_then(|before| items.get(&before)) {
        found.push(*item);
        at -= 4;
    }
    found.reverse();
    let mut pages = Vec::new();
    for (number, item) in found.into_iter().enumerate() {
        let number = first + number;
        let mut entries = vec![item];
        entries.extend(
            index
                .from(graph, item)
                .filter(|reference| reference.how == How::Slot)
                .map(|reference| reference.to),
        );
        if entries.len() == 1 {
            return Err(Error::Pages(Missing::Item(number)));
        }
        entries.sort_unstable();
        entries.dedup();
        pages.push(Page { name: number.to_string(), entries });
    }
    Ok(pages)
}

/// The `<Lazy>` parts found (`parts`), and how many markers named no part.
#[derive(Debug, Clone, Default)]
pub struct Parts {
    /// In the order of their names.
    pub found: Vec<Page>,
    /// Markers whose part isn't of the shape below, or that a host which can't load a part's code was
    /// linked with: their code loads with the code around them.
    pub left: usize,
}

/// The app's `<Lazy>` parts (D-254). rocx writes a part as `Html.lazy(name, Box.box(|| { mark:
/// "rocx:lazy part <name>", children: … }))`: the box's function names the part's marker, and is
/// called only through its slot, once the part's code is in. A part's entries are that function
/// and the static callable that holds its slot (a box that captures nothing has one; one that
/// captures takes the slot in code).
///
/// A marker is a part only where that shape is certain: one marker in its data object, one
/// function that names it, called by nothing directly and no root, and each callable of it holding
/// that slot and nothing else (what the page reads of a callable before the part's code is in is
/// its refcount, which reads as static data while its bytes aren't there). Any other is left, and
/// its code loads with the code around it, as if it had no `<Lazy>`. So is every part of a module
/// whose host can't load one: it doesn't import `env.js_part` (web/host's `lazy` feature, which a
/// build turns on where it sees the app write `Html.lazy`).
pub fn parts(module: &Module, graph: &Graph) -> Parts {
    let index = Index::of(graph);
    let mut is_root = vec![false; graph.nodes()];
    graph.roots.iter().for_each(|root| is_root[*root as usize] = true);
    let mut found = Vec::new();
    let mut left = 0;
    for node in graph.functions..graph.nodes() as u32 {
        let names = part_names(graph.bytes(module, node));
        let [name] = names[..] else {
            left += names.len();
            continue;
        };
        let part = || -> Option<Page> {
            let [function] = index.functions_above(graph, &[node])[..] else { return None };
            let called = index.to(graph, function).any(|reference| reference.how == How::Call);
            if called || is_root[function as usize] {
                return None;
            }
            let callables = index.callables(graph, function);
            let only_it = |callable: &u32| index.from(graph, *callable).all(|r| r.to == function);
            if !callables.iter().all(only_it) {
                return None;
            }
            let mut entries = vec![function];
            entries.extend(callables);
            entries.sort_unstable();
            Some(Page { name: name.to_string(), entries })
        };
        match part() {
            Some(part) => found.push(part),
            None => left += 1,
        }
    }
    found.sort_by(|a, b| a.name.cmp(&b.name));
    // Two parts of one name (two copies of one marker) can't be told apart: neither is a part.
    let named = |name: &str| found.iter().filter(|part| part.name == name).count();
    let twice: Vec<String> =
        found.iter().filter(|part| named(&part.name) > 1).map(|part| part.name.clone()).collect();
    left += twice.len();
    found.retain(|part| !twice.contains(&part.name));
    let loads = module.imports.iter().any(|import| {
        import.module == "env"
            && import.field == PART_IMPORT
            && matches!(import.kind, Kind::Function)
    });
    if !loads {
        return Parts { left: left + found.len(), found: Vec::new() };
    }
    Parts { found, left }
}

/// The parts' names in a data object's bytes: what follows each `PART_MARKER`, eight lowercase hex
/// digits.
fn part_names(bytes: &[u8]) -> Vec<&str> {
    let marker = PART_MARKER.as_bytes();
    let mut names = Vec::new();
    let mut from = 0;
    while let Some(at) = find(&bytes[from..], marker) {
        let start = from + at + marker.len();
        let digits = bytes.get(start..start + 8).filter(|digits| {
            digits.iter().all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(byte))
        });
        if let Some(name) = digits.and_then(|digits| std::str::from_utf8(digits).ok()) {
            names.push(name);
        }
        from = start;
    }
    names
}

fn find(bytes: &[u8], wanted: &[u8]) -> Option<usize> {
    bytes.windows(wanted.len()).position(|window| window == wanted)
}

/// The graph's relocations by the node they point at and by the node they are in.
struct Index {
    to: Vec<Vec<u32>>,
    from: Vec<Vec<u32>>,
}

impl Index {
    fn of(graph: &Graph) -> Index {
        let mut index =
            Index { to: vec![Vec::new(); graph.nodes()], from: vec![Vec::new(); graph.nodes()] };
        for (number, reference) in graph.refs.iter().enumerate() {
            index.to[reference.to as usize].push(number as u32);
            if let Some(from) = reference.from {
                index.from[from as usize].push(number as u32);
            }
        }
        index
    }

    fn to<'a>(&'a self, graph: &'a Graph, node: u32) -> impl Iterator<Item = &'a Ref> {
        self.to[node as usize].iter().map(|number| &graph.refs[*number as usize])
    }

    fn from<'a>(&'a self, graph: &'a Graph, node: u32) -> impl Iterator<Item = &'a Ref> {
        self.from[node as usize].iter().map(|number| &graph.refs[*number as usize])
    }

    /// The functions that refer to any of `data`, directly or through other data objects (a
    /// string's bytes behind the string's own three words), a few steps up.
    fn functions_above(&self, graph: &Graph, data: &[u32]) -> Vec<u32> {
        let mut found = BTreeSet::new();
        let mut seen: BTreeSet<u32> = data.iter().copied().collect();
        let mut frontier: Vec<u32> = data.to_vec();
        for _ in 0..4 {
            let mut next = Vec::new();
            for node in frontier {
                for from in self.to(graph, node).filter_map(|reference| reference.from) {
                    if graph.is_function(from) {
                        found.insert(from);
                    } else if seen.insert(from) {
                        next.push(from);
                    }
                }
            }
            frontier = next;
        }
        found.into_iter().collect()
    }

    /// The data objects that hold `function`'s slot: its static callables.
    fn callables(&self, graph: &Graph, function: u32) -> Vec<u32> {
        let holders: BTreeSet<u32> = self
            .to(graph, function)
            .filter(|reference| reference.in_data && reference.how == How::Slot)
            .filter_map(|reference| reference.from)
            .collect();
        holders.into_iter().collect()
    }
}
