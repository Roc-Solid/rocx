//! The proof a plan must pass before anything is written (D-226): no page can come to a function
//! or a data object it hasn't loaded.
//!
//! The plan says, for each node, which pages may use it (`Plan::reach`) and which file it is in
//! (`Plan::home`). The proof takes neither on trust. It reads every relocation again and checks:
//!
//! 1. Every root is in main.
//! 2. Each page is among the pages of its own entries.
//! 3. Every relocation in a node points at a node that the same pages, or more, may use. The one
//!    exception is main's own way in: a node everybody uses may hold a page's entry, which it
//!    follows only once that page's chunks are in.
//! 4. Every node is in main, or in a chunk loaded by every page that may use it.
//!
//! From 2 and 3, whatever a page reaches from its entries is the page's to use; from 4, it is
//! loaded. This is D-226's rule (a relocation in a chunk points into main, the chunk itself, or a
//! chunk that every page loading this one loads too) said of pieces, not of chunks: once chunks
//! are merged, a chunk can hold a piece that refers to a chunk some of the merged chunk's pages
//! never load, and those pages never run that piece. `loose` counts such references.
//!
//! A plan that fails is a bug in the planner, and the build fails.

use crate::graph::Graph;
use crate::pages::Page;
use crate::plan::{EVERY, Home, Plan};

/// Where a plan fails.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Flaw {
    /// A root isn't in main, or isn't everybody's.
    Root { node: u32 },
    /// A page isn't among the pages of its own entry.
    Entry { page: usize, node: u32 },
    /// A relocation in `from` points at `to`, which a page that may use `from` may not.
    Reference { from: u32, to: u32 },
    /// A node is in a chunk that a page that may use it doesn't load.
    Home { node: u32 },
}

pub fn prove(graph: &Graph, pages: &[Page], plan: &Plan) -> Result<(), Flaw> {
    let everybody = |node: u32| plan.reach[node as usize] == EVERY;
    for root in &graph.roots {
        if !everybody(*root) || plan.home[*root as usize] != Home::Main {
            return Err(Flaw::Root { node: *root });
        }
    }
    let mut is_entry = vec![false; graph.nodes()];
    for (number, page) in pages.iter().enumerate() {
        for entry in &page.entries {
            is_entry[*entry as usize] = true;
            if !plan.sets[plan.reach[*entry as usize] as usize].has(number) {
                return Err(Flaw::Entry { page: number, node: *entry });
            }
        }
    }
    for reference in &graph.refs {
        // Data that is nobody's: its targets are roots, checked above.
        let Some(from) = reference.from else { continue };
        let (users, allowed) = (plan.reach[from as usize], plan.reach[reference.to as usize]);
        let follows = users == allowed
            || plan.sets[allowed as usize].holds(&plan.sets[users as usize])
            || (users == EVERY && is_entry[reference.to as usize]);
        if !follows {
            return Err(Flaw::Reference { from, to: reference.to });
        }
    }
    for node in 0..graph.nodes() {
        if let Home::Chunk(chunk) = plan.home[node]
            && !plan.chunks[chunk as usize].holds(&plan.sets[plan.reach[node] as usize])
        {
            return Err(Flaw::Home { node: node as u32 });
        }
    }
    Ok(())
}

/// How many relocations point from one chunk into another that some page loading the first
/// doesn't load: none before chunks are merged, and harmless after (see above), since a reference
/// between files is a number (a slot, an address), never an import.
pub fn loose(graph: &Graph, plan: &Plan) -> usize {
    let across = |from: u32, to: u32| match (plan.home[from as usize], plan.home[to as usize]) {
        (Home::Chunk(a), Home::Chunk(b)) => {
            a != b && !plan.chunks[b as usize].holds(&plan.chunks[a as usize])
        }
        _ => false,
    };
    graph.refs.iter().filter(|r| r.from.is_some_and(|from| across(from, r.to))).count()
}
