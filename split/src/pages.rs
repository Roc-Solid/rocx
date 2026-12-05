//! Finding the app's pages in its module: for each page, in the route table's order, the nodes
//! main only follows once the page's chunks are in (its entries).
//!
//! `listed` is the way a build of rocx's is read (D-226): the generated root has one list, a boxed
//! function for each page, and the list's last item is a boxed function nothing calls whose body
//! names one string, `MARKER`. From the string: the function that refers to it, the static
//! callable that holds that function's slot, the list that holds the callable's address. The items
//! before it are the pages. A page's entries are its item's static callable and the function the
//! callable names.
//!
//! `marked` reads the builds the spike made (branch `wasm-split`, `split-client.py`), whose pages
//! each name a string of their own, `rocx-chunk:<page>`. It is here for trying the splitter until
//! the generated root writes the list, and goes then.

use crate::Error;
use crate::graph::{Graph, How, Ref};
use crate::wasm::Module;
use std::collections::{BTreeMap, BTreeSet};

/// The string the body of the list's last item names. Longer than a small string (11 bytes on
/// wasm32), which the compiler would keep in the code as numbers instead of in the data.
pub const MARKER: &str = "rocx:pages, and nothing after them";

/// One page of the app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Page {
    /// What to call it in a report: its marker's name in a spike's build, its number otherwise.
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
}

/// A way to find the pages.
pub type Finder = fn(&Module, &Graph) -> Result<Vec<Page>, Error>;

/// The pages of a module built from rocx's paged root, in the list's order.
pub fn listed(module: &Module, graph: &Graph) -> Result<Vec<Page>, Error> {
    listed_by(module, graph, MARKER)
}

/// `listed`, by another marker string.
pub fn listed_by(module: &Module, graph: &Graph, marker: &str) -> Result<Vec<Page>, Error> {
    let index = Index::of(graph);
    let holders: Vec<u32> = (graph.functions..graph.nodes() as u32)
        .filter(|node| find(graph.bytes(module, *node), marker.as_bytes()).is_some())
        .collect();
    let marker = match holders[..] {
        [] => return Err(Error::Pages(Missing::Marker)),
        [one] => one,
        _ => return Err(Error::Pages(Missing::Markers(holders.len()))),
    };
    let functions = index.functions_above(graph, &[marker]);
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

/// The pages of a spike's build: each by the function that refers to its `rocx-chunk:<page>`
/// string, with the static callables that hold that function's slot. In the order of the list that
/// holds those callables' addresses when there is one (the spike's last phase), else by name.
pub fn marked(module: &Module, graph: &Graph) -> Result<Vec<Page>, Error> {
    const PREFIX: &[u8] = b"rocx-chunk:";
    let index = Index::of(graph);
    let mut pages: BTreeMap<String, BTreeSet<u32>> = BTreeMap::new();
    for node in graph.functions..graph.nodes() as u32 {
        let bytes = graph.bytes(module, node);
        let mut from = 0;
        while let Some(found) = find(&bytes[from..], PREFIX) {
            let at = from + found;
            let name: String = bytes[at + PREFIX.len()..]
                .iter()
                .take_while(|byte| byte.is_ascii_alphanumeric() || **byte == b'_')
                .map(|byte| *byte as char)
                .collect();
            from = at + PREFIX.len();
            // What refers to the string itself, not to a neighbour in the same object.
            let near: Vec<&Ref> = index
                .to(graph, node)
                .filter(|reference| (at as i32 - 16..=at as i32).contains(&reference.within))
                .collect();
            let mut functions: Vec<u32> =
                near.iter().filter_map(|r| r.from).filter(|n| graph.is_function(*n)).collect();
            let data: Vec<u32> =
                near.iter().filter_map(|r| r.from).filter(|n| !graph.is_function(*n)).collect();
            functions.extend(index.functions_above(graph, &data));
            pages.entry(name).or_default().extend(functions);
        }
    }
    let mut pages: Vec<Page> = pages
        .into_iter()
        .map(|(name, functions)| {
            let mut entries = functions.clone();
            for function in &functions {
                entries.extend(index.callables(graph, *function));
            }
            Page { name, entries: entries.into_iter().collect() }
        })
        .collect();
    // The list, if there is one: the data object that holds the address of a callable of every
    // page. Its order is the pages'.
    let mut places: BTreeMap<u32, Vec<Option<u32>>> = BTreeMap::new();
    for (number, page) in pages.iter().enumerate() {
        for entry in page.entries.iter().filter(|entry| !graph.is_function(**entry)) {
            for reference in index.to(graph, *entry).filter(|r| r.in_data && r.how == How::Address)
            {
                if let Some(list) = reference.from {
                    let at = places.entry(list).or_insert_with(|| vec![None; pages.len()]);
                    at[number] = Some(at[number].map_or(reference.at, |old| old.min(reference.at)));
                }
            }
        }
    }
    let list = places.into_values().find(|at| at.iter().all(|at| at.is_some()));
    if let Some(list) = list.filter(|_| pages.len() > 1) {
        let mut order: Vec<usize> = (0..pages.len()).collect();
        order.sort_by_key(|number| list[*number]);
        pages = order.into_iter().map(|number| pages[number].clone()).collect();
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
