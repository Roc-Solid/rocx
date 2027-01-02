//! What glides (`transition:move`, D-031): which of the elements that came may be taken for one that
//! went with the same key. Where each is seen, and how it gets there, is each front end's.

use super::app::*;
use super::page::Page;
use crate::dom::NodeId;
use crate::engine::{self, Moved};

/// A card that glides, by its key.
fn card(class: &'static str, id: &str) -> Html {
    el("p", vec![literal("class", class), key(id.to_string()), transition("move")], vec![text(id)])
}

/// What a front end takes after the flush.
fn taken() -> Moved {
    engine::with(engine::moved)
}

/// Whether the element may be taken for one with its key that went.
fn pairs(moved: &Moved, node: NodeId) -> bool {
    engine::with(|engine| moved.pairs(engine, node))
}

#[test]
fn a_card_in_another_list_of_its_page_is_the_one_that_left() {
    let (page, second) = Page::browser_with(|| {
        let second = Signal::new(false);
        let shown = move |on: bool, class: &'static str| {
            branched(
                move || (second.get() == on).then(|| "card".to_string()),
                move || card(class, "1"),
            )
        };
        (el("div", vec![], vec![shown(false, "first"), shown(true, "second")]), second)
    });
    taken();
    page.act(move || second.set(true));
    let moved = taken();
    assert!(moved.changed);
    assert!(pairs(&moved, page.find(".second")));
}

#[test]
fn a_card_that_comes_with_another_page_is_new() {
    let (page, route) = Page::browser_with(|| {
        let route = Signal::new("analytics");
        let at = move || route.get().to_string();
        let page = level(at, move || match route.get() {
            "analytics" => el("ol", vec![], vec![card("top", "1")]),
            _ => el("div", vec![], vec![el("div", vec![], vec![card("chip", "1")])]),
        });
        (el("main", vec![], vec![card("kept", "0"), page]), route)
    });
    assert!(pairs(&taken(), page.find(".top")), "the first page took no other's place");
    page.act(move || route.set("plan"));
    let moved = taken();
    assert!(moved.changed, "the layout's own elements still glide where the page moved them");
    assert!(!pairs(&moved, page.find(".chip")), "the plan's card isn't the one analytics had");
    assert!(pairs(&moved, page.find(".kept")), "nor is the layout's touched");
    // Once the page is there, its cards are its own again.
    page.act(move || {});
    assert!(pairs(&taken(), page.find(".chip")));
}

#[test]
fn a_page_on_its_way_out_gives_its_place_to_none() {
    let (page, (route, read)) = Page::browser_with(|| {
        let (route, read) = (Signal::new("analytics"), Signal::new(false));
        let at = move || route.get().to_string();
        let page = level(at, move || match route.get() {
            "analytics" => el("ol", vec![transition("out")], vec![card("top", "1")]),
            _ => branched(move || read.get().then(|| "read".to_string()), || card("chip", "1")),
        });
        (el("main", vec![], vec![page]), (route, read))
    });
    page.act(move || route.set("plan"));
    taken();
    let left = page.find(".top");
    assert!(engine::with(|engine| engine::is_leaving(engine, left)), "it fades out where it was");
    // What the plan shows comes later, while analytics still fades.
    page.act(move || read.set(true));
    let chip = page.find(".chip");
    assert!(pairs(&taken(), chip), "it came into a page that is there");
    let named = |node| engine::with(|engine| engine.keys.contains_key(&node));
    assert!(named(chip) && !named(left), "the one left has no name for it to be found by");
}
