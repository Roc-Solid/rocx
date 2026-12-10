//! `<Lazy>` (D-254): a part rendered once its code is in. Where the app's wasm is one file (a phone,
//! `rocx dev`, the server) that is at once; where it is split, its chunks are asked for as it first
//! renders, and it waits as a read does, through the nearest `<Loading>`, and fails into the
//! nearest `<Errored>`.

use super::app::*;
use super::page::Page;

/// A counter inside a part, under a `<Loading>` and an `<Errored>`.
fn counter() -> Html {
    errored(
        |why, retry| {
            el(
                "p",
                vec![attr("class", "failed"), on("click", move || retry.retry())],
                vec![text(why)],
            )
        },
        vec![loading(
            el("p", vec![attr("class", "wait")], vec![text("Loading the counter")]),
            vec![lazy("0a1b2c3d", || {
                let count = Signal::new(0);
                vec![el(
                    "button",
                    vec![on("click", move || count.set(count.get() + 1))],
                    vec![text_of(move || count.get().to_string())],
                )]
            })],
        )],
    )
}

#[test]
fn a_part_whose_code_is_there_renders_at_once() {
    for browser in [false, true] {
        let page = if browser { Page::browser(counter) } else { Page::phone(counter) };
        assert_eq!(page.text("button"), "0");
        assert_eq!(page.texts("p.wait"), Vec::<String>::new());
        assert_eq!(page.parts(), Vec::<String>::new(), "nothing asked for");
        page.click("button");
        assert_eq!(page.text("button"), "1");
    }
}

#[test]
fn a_part_waits_for_its_code_through_the_nearest_loading() {
    let page = Page::split(counter);
    assert_eq!(page.texts("p.wait"), ["Loading the counter"]);
    assert_eq!(page.texts("button"), Vec::<String>::new(), "nothing of it until its code is in");
    assert_eq!(page.parts(), ["0a1b2c3d"]);
    page.part_in("0a1b2c3d");
    assert_eq!(page.texts("p.wait"), Vec::<String>::new());
    assert_eq!(page.text("button"), "0");
    page.click("button");
    assert_eq!(page.text("button"), "1", "and it works");
    assert_eq!(page.parts(), Vec::<String>::new(), "asked once");
}

#[test]
fn a_part_whose_code_cant_be_had_fails_into_the_nearest_errored_and_is_asked_for_again() {
    let page = Page::split(counter);
    page.part_failed("0a1b2c3d", "rocx: the code of the <Lazy> part 0a1b2c3d couldn't be loaded");
    assert_eq!(
        page.text("p.failed"),
        "rocx: the code of the <Lazy> part 0a1b2c3d couldn't be loaded"
    );
    assert_eq!(page.texts("button"), Vec::<String>::new());
    page.click("p.failed");
    assert_eq!(page.parts(), ["0a1b2c3d"], "tried again: asked for again");
    page.part_in("0a1b2c3d");
    assert_eq!(page.text("button"), "0");
    assert_eq!(page.texts("p.failed"), Vec::<String>::new());
}

#[test]
fn a_part_shown_later_asks_for_its_code_then() {
    let (page, shown) = Page::split_with(|| {
        let shown = Signal::new(false);
        let markup = el(
            "main",
            vec![],
            vec![branched(
                move || shown.get().then(|| "shown".to_string()),
                || {
                    loading(
                        el("p", vec![attr("class", "wait")], vec![text("Loading")]),
                        vec![lazy("4e5f6071", || {
                            vec![el("p", vec![attr("class", "heavy")], vec![text("Heavy")])]
                        })],
                    )
                },
            )],
        );
        (markup, shown)
    });
    assert_eq!(page.parts(), Vec::<String>::new(), "not asked for while it isn't shown");
    page.act(move || shown.set(true));
    assert_eq!(page.texts("p.wait"), ["Loading"]);
    assert_eq!(page.parts(), ["4e5f6071"]);
    page.part_in("4e5f6071");
    assert_eq!(page.text("p.heavy"), "Heavy");
    page.act(move || shown.set(false));
    page.act(move || shown.set(true));
    assert_eq!(page.text("p.heavy"), "Heavy", "in, so shown again at once");
    assert_eq!(page.parts(), Vec::<String>::new());
}

#[cfg(feature = "render")]
#[test]
fn the_server_renders_a_part_and_notes_it_for_the_document() {
    let made = Page::served(counter);
    assert!(
        made.markup.contains("<button><!--x-->0<!--/x--></button>"),
        "in full: {}",
        made.markup
    );
    assert_eq!(made.notes.parts, ["0a1b2c3d"], "noted, for the chunks the document names");
    assert!(!made.markup.contains("<!--show"), "static, with no comments: {}", made.markup);
}

#[cfg(feature = "render")]
#[test]
fn a_part_the_server_rendered_hydrates_with_the_page() {
    let (page, markup) = Page::hydrating(counter, &[]);
    assert!(markup.contains("<button><!--x-->0<!--/x--></button>"), "{markup}");
    assert_eq!(page.text("button"), "0", "its code in with the page's, so claimed as it is");
    page.click("button");
    assert_eq!(page.text("button"), "1");
    assert_eq!(page.parts(), Vec::<String>::new());
}
