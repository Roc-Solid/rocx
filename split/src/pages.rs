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

use crate::Error;
use crate::graph::{Graph, How, Ref};
use crate::wasm::Module;
use std::collections::{BTreeMap, BTreeSet};

/// The string the body of the list's last item names. Longer than a small string (11 bytes on
/// wasm32), which the compiler would keep in the code as numbers instead of in the data.
pub const MARKER: &str = "rocx:pages, and nothing after them";

/// What the last item of a mounted tree's list names, before the number of the list's first
/// page (`rocx:pages of a mounted tree, from 7`). No part of `MARKER`, nor `MARKER` of it.
pub const TREE_MARKER: &str = "rocx:pages of a mounted tree, from ";

/// One page of the app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Page {
    /// What to call it in a report: its number.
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
