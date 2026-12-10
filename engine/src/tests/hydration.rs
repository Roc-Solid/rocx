//! Hydration (D-112): a browser claims the server's render node for node (web/engine.js's cursor), so
//! the document the engine makes while it claims is the server's markup, comments and all; the page
//! asks the server for nothing its document answered, holds its effects until it is the engine's,
//! and is live after.

use super::app::*;
use super::page::Page;
use core::cell::RefCell;
use std::rc::Rc;

#[derive(Clone, PartialEq)]
struct Item {
    id: u64,
    label: String,
}

/// A page with a bit of everything a server renders: static and live text and attributes, a
/// class, an `if`'s part, a hole showing markup, a `.map`'s rows, a read, a boundary of each kind.
fn everything() -> Html {
    let count = Signal::new(2u64);
    let rows = Signal::new(vec![
        Item { id: 1, label: "One".into() },
        Item { id: 2, label: "Two & more".into() },
    ]);
    let list = rows_of(
        move || rows.get(),
        |item| item.id.to_string(),
        |item| {
            el("li", vec![key(item.get().id.to_string())], vec![text_of(move || item.get().label)])
        },
    );
    let part = branched(
        move || Some(if count.get() > 1 { "many" } else { "few" }.to_string()),
        move || {
            if count.get() > 1 {
                el("b", vec![], vec![text("Many")])
            } else {
                el("i", vec![], vec![text("Few")])
            }
        },
    );
    let hole = hole_of(move || el("em", vec![], vec![text_of(move || count.get().to_string())]));
    el(
        "main",
        vec![attr("class", "page")],
        vec![
            el(
                "button",
                vec![
                    class_of("many", move || count.get() > 1),
                    attr_of("title", move || format!("{} < 10", count.get())),
                    on("click", move || count.set(count.get() + 1)),
                ],
                vec![text("Count "), text_of(move || count.get().to_string())],
            ),
            el("p", vec![], vec![text_of(|| "static".into()), part, hole]),
            el("ul", vec![], vec![list]),
            loading(
                el("p", vec![], vec![text("Loading")]),
                vec![el("p", vec![attr("class", "name")], vec![text_of(|| read("/api/name"))])],
            ),
            errored(
                |why, _| el("p", vec![attr("class", "failed")], vec![text(why)]),
                vec![el("p", vec![], vec![text_of(|| fail("broken"))])],
            ),
            el("input", vec![attr("value", "typed")], vec![]),
        ],
    )
}

#[test]
fn a_claimed_page_is_the_servers_render_node_for_node() {
    let (page, server) = Page::hydrating(everything, &[("/api/name", 200, "Ada")]);
    assert!(
        server.contains("<!--for--><!--row--><li><!--x-->One<!--/x--></li><!--/row-->"),
        "the server wrote the rows: {server}"
    );
    assert!(server.contains("Two &amp; more"), "escaped: {server}");
    assert!(
        server.contains("<!--x-->2<!--/x-->"),
        "a live text hole between its comments: {server}"
    );
    assert!(server.contains("<p class=\"failed\">broken</p>"), "the failure's fallback: {server}");
    assert_eq!(page.server_html(), server);
    assert_eq!(page.requests(), Vec::<String>::new(), "the read answered from the document");
    assert_eq!(page.text("p.name"), "Ada");
}

#[test]
fn a_claimed_page_is_live_once_hydrated() {
    let (page, _) = Page::hydrating(everything, &[("/api/name", 200, "Ada")]);
    page.hydrated();
    page.click("button");
    assert_eq!(page.text("button"), "Count 3");
    assert_eq!(page.attr("button", "title").as_deref(), Some("3 < 10"));
    assert_eq!(page.text("em"), "3");
    page.click("button");
    assert_eq!(page.text("button"), "Count 4");
    assert_eq!(page.text("em"), "4");
    assert_eq!(page.texts("li"), ["One", "Two & more"]);
}

#[test]
fn effects_wait_until_the_page_is_the_engines() {
    let said: Rc<RefCell<Vec<String>>> = Rc::default();
    let app = {
        let said = said.clone();
        move || {
            let (computed, applied) = (said.clone(), said.clone());
            effect(
                move || computed.borrow_mut().push("compute".into()),
                move |()| applied.borrow_mut().push("apply".into()),
            );
            el("p", vec![], vec![text("Hi")])
        }
    };
    let (page, server) = Page::hydrating(app, &[]);
    assert_eq!(server, "<p>Hi</p>");
    assert_eq!(
        *said.borrow(),
        ["compute"],
        "the server runs neither half; the browser computes as it claims"
    );
    page.hydrated();
    assert_eq!(*said.borrow(), ["compute", "apply"]);
}

#[test]
fn a_textareas_value_is_its_text_in_the_servers_markup_carriage_returns_kept() {
    let (page, server) = Page::hydrating(
        || {
            // What a plain form posts: its lines ended with `\r\n`.
            let draft = Signal::new("\r\nPosted\r\nby a form".to_string());
            el(
                "form",
                vec![],
                vec![
                    el(
                        "textarea",
                        vec![attr("class", "note"), attr("value", "\nA <note> & more")],
                        vec![text("left out")],
                    ),
                    el(
                        "textarea",
                        vec![
                            attr("class", "draft"),
                            attr_of("value", move || draft.get()),
                            on_value("input", move |typed| draft.set(typed)),
                        ],
                        vec![],
                    ),
                    el("textarea", vec![attr("class", "plain")], vec![text("written")]),
                    el(
                        "button",
                        vec![on("click", move || draft.set("Set\r\nby the app".into()))],
                        vec![text("Set")],
                    ),
                ],
            )
        },
        &[],
    );
    // Its value as its text, never an attribute; a newline more where it starts with one (the parser
    // drops the first); a carriage return as `&#13;`, which the parser keeps (it reads one written
    // as it is as a line feed, and the browser's text would no longer be the value).
    assert_eq!(
        server,
        "<form><textarea class=\"note\">\n\nA &lt;note&gt; &amp; more</textarea><textarea class=\"draft\">&#13;\nPosted&#13;\nby a form</textarea><textarea class=\"plain\">written</textarea><button>Set</button></form>"
    );
    assert_eq!(page.server_html(), server, "the claimed page is the server's markup");
    page.hydrated();
    page.click("button");
    assert!(
        page.server_html().contains("<textarea class=\"draft\">Set&#13;\nby the app</textarea>"),
        "the app's value, written again: {}",
        page.server_html()
    );
}

#[test]
fn a_storys_part_is_between_comments_the_server_writes_and_the_browser_claims() {
    let app = || {
        let count = Signal::new(1u64);
        el(
            "body",
            vec![],
            vec![
                el("header", vec![], vec![text("Acme")]),
                story(vec![
                    el(
                        "button",
                        vec![on("click", move || count.set(count.get() + 1))],
                        vec![text_of(move || count.get().to_string())],
                    ),
                    el("p", vec![], vec![text("Second")]),
                ]),
            ],
        )
    };
    let (page, server) = Page::hydrating(app, &[]);
    assert_eq!(
        server,
        "<body><header>Acme</header><!--story--><button><!--x-->1<!--/x--></button><p>Second</p><!--/story--></body>",
        "the story's part alone between its comments, the layout's outside them"
    );
    assert_eq!(page.server_html(), server, "the claimed page is the server's markup");
    page.hydrated();
    page.click("button");
    assert_eq!(page.text("button"), "2");
}
