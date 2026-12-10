//! The proof a plan must pass before anything is written (D-226): no page or `<Lazy>` part
//! (D-254) can come to a function or a data object it hasn't loaded.
//!
//! The plan says, for each node, which units (pages, then parts) may use it (`Plan::reach`), which
//! file it is in (`Plan::home`), and which parts each page may show (`Plan::shows`). The proof
//! takes none of it on trust. It reads every relocation again and checks:
//!
//! 1. Every root is in main.
//! 2. Each unit is among the units of its own entries.
//! 3. Every relocation in a node points at a node that the same units, or more, may use, a part
//!    counting as used where every page that shows it may use the node (what those pages load is
//!    in whenever the part shows; a page shows a part its code, main's, or a part it shows refers
//!    to, which the planner works out and the proof takes on trust: rule 3 itself says where a
//!    reference to a part may stand). There are
//!    two ways in, followed only once a unit's chunks are in: a node everybody uses may hold a
//!    page's entry (main's router), and any node may hold a part's entry (the part's box, which
//!    `Html.lazy` opens once `Host.part!` says its code is in), where every page that may run the
//!    node shows the part (it names the part's chunks, by which the browser loads them).
//! 4. Every node is in main, or in a chunk loaded by every unit that may use it.
//!
//! From 2 and 3, whatever a unit reaches from its entries is the unit's to use; from 4, it is
//! loaded. This is D-226's rule (a relocation in a chunk points into main, the chunk itself, or a
//! chunk that every page loading this one loads too) said of pieces, not of chunks: once chunks
//! are merged, a chunk can hold a piece that refers to a chunk some of the merged chunk's pages
//! never load, and those pages never run that piece. `loose` counts such references.
//!
//! A plan that fails is a bug in the planner, and the build fails.

use crate::graph::Graph;
use crate::pages::Page;
use crate::plan::{EVERY, Home, Plan, shown_on};

/// Where a plan fails.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Flaw {
    /// A root isn't in main, or isn't everybody's.
    Root { node: u32 },
    /// A unit (a page, or a part after the pages) isn't among the units of its own entry.
    Entry { page: usize, node: u32 },
    /// A relocation in `from` points at `to`, which a unit that may use `from` may not, or which
    /// is the entry of a part that a page that may use `from` doesn't show.
    Reference { from: u32, to: u32 },
    /// A node is in a chunk that a unit that may use it doesn't load.
    Home { node: u32 },
}

/// `pages`, then `parts`: the units the plan was made for.
pub fn prove(graph: &Graph, pages: &[Page], parts: &[Page], plan: &Plan) -> Result<(), Flaw> {
    let everybody = |node: u32| plan.reach[node as usize] == EVERY;
    for root in &graph.roots {
        if !everybody(*root) || plan.home[*root as usize] != Home::Main {
            return Err(Flaw::Root { node: *root });
        }
    }
    let mut is_entry = vec![false; graph.nodes()];
    let mut part_of = vec![None; graph.nodes()];
    for (number, unit) in pages.iter().chain(parts).enumerate() {
        for entry in &unit.entries {
            match number.checked_sub(pages.len()) {
                Some(part) => part_of[*entry as usize] = Some(part),
                None => is_entry[*entry as usize] = true,
            }
            if !plan.sets[plan.reach[*entry as usize] as usize].has(number) {
                return Err(Flaw::Entry { page: number, node: *entry });
            }
        }
    }
    let shown = |page: usize, part: usize| plan.shows[page].contains(&part);
    let shown_on = shown_on(&plan.shows, parts.len());
    // Whether the units of `set` may use what `unit` uses: it is one of them, or a part every page
    // that shows it is.
    let covers = |set: u32, unit: usize| {
        let set = &plan.sets[set as usize];
        set.has(unit)
            || unit.checked_sub(pages.len()).is_some_and(|part| {
                !shown_on[part].is_empty()
                    && shown_on[part].iter().all(|page| set.has(*page as usize))
            })
    };
    // Whether every page that may run a node of `users` shows `part`: each of its pages, and each
    // page that shows one of its parts.
    let shown_by = |users: u32, part: usize| {
        plan.sets[users as usize].units().all(|unit| match unit.checked_sub(pages.len()) {
            None => shown(unit, part),
            Some(by) => (0..pages.len()).all(|page| !shown(page, by) || shown(page, part)),
        })
    };
    for reference in &graph.refs {
        // Data that is nobody's: its targets are roots, checked above.
        let Some(from) = reference.from else { continue };
        let (users, allowed) = (plan.reach[from as usize], plan.reach[reference.to as usize]);
        let follows = users == allowed
            || plan.sets[users as usize].units().all(|unit| covers(allowed, unit))
            || (users == EVERY && is_entry[reference.to as usize])
            || part_of[reference.to as usize].is_some_and(|part| shown_by(users, part));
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
