//! A hole's `if` and `match` (D-070): the part its case names, made anew when the name changes and
//! kept while it doesn't; a hole that shows text or markup (`Html.hole_of`); a component, made once
//! where it is rendered; a story's part, between comments of its own (`Html.story`, D-258).

use super::app::*;
use super::page::Page;
use core::cell::RefCell;
use std::rc::Rc;

/// `{if (on!()) <b>On</b> else <i>Off</i>}`, as rocx writes it.
fn switch(on: Signal<bool>) -> Html {
    branched(
        move || Some(if on.get() { "then" } else { "else" }.to_string()),
        move || {
            if on.get() {
                el("b", vec![], vec![text("On")])
            } else {
                el("i", vec![], vec![text("Off")])
            }
        },
    )
}

#[test]
fn an_ifs_part_is_made_anew_when_its_branch_changes() {
    for browser in [false, true] {
        let app = || {
            let on = Signal::new(false);
            (el("div", vec![], vec![switch(on)]), on)
        };
        let (page, on) = if browser { Page::browser_with(app) } else { Page::phone_with(app) };
        assert_eq!(page.html(), "<div><!--show--><i>Off</i><!--/show--></div>");
        page.act(move || on.set(true));
        assert_eq!(page.html(), "<div><!--show--><b>On</b><!--/show--></div>");
        page.act(move || on.set(false));
        assert_eq!(page.html(), "<div><!--show--><i>Off</i><!--/show--></div>");
    }
}

#[test]
fn a_matchs_part_is_kept_while_its_case_holds_and_its_holes_patched() {
    // `{match count!() { 0 => <p>None</p>, n => <p class="some">{n}</p> }}`
    let (page, count) = Page::phone_with(|| {
        let count = Signal::new(0u64);
        let part = branched(
            move || Some(if count.get() == 0 { "zero" } else { "some" }.to_string()),
            move || match count.get() {
                0 => el("p", vec![], vec![text("None")]),
                _ => el(
                    "p",
                    vec![attr("class", "some")],
                    vec![text_of(move || count.get().to_string())],
                ),
            },
        );
        (el("div", vec![], vec![part]), count)
    });
    assert_eq!(page.text("p"), "None");
    page.act(move || count.set(1));
    let some = page.find("p.some");
    let runs = page.runs();
    page.act(move || count.set(2));
    assert_eq!(page.text("p"), "2");
    assert_eq!(page.find("p.some"), some, "the same part, its hole patched");
    assert_eq!(page.runs() - runs, 2, "the case, and the part's hole: the part isn't made again");
    page.act(move || count.set(0));
    assert_eq!(page.html(), "<div><!--show--><p>None</p><!--/show--></div>");
}

#[test]
fn a_case_of_none_shows_nothing() {
    let (page, on) = Page::phone_with(|| {
        let on = Signal::new(false);
        let part = branched(
            move || on.get().then(|| "shown".to_string()),
            || el("b", vec![], vec![text("Here")]),
        );
        (el("div", vec![], vec![part]), on)
    });
    assert_eq!(page.html(), "<div><!--show--><!--/show--></div>");
    page.act(move || on.set(true));
    assert_eq!(page.html(), "<div><!--show--><b>Here</b><!--/show--></div>");
    page.act(move || on.set(false));
    assert_eq!(page.html(), "<div><!--show--><!--/show--></div>");
}

#[test]
fn a_part_made_anew_starts_afresh_and_the_old_ones_cleanups_run() {
    // Each branch is a component with a signal of its own and a cleanup: Solid's <Show> keyed.
    let said: Rc<RefCell<Vec<String>>> = Rc::default();
    let app = {
        let said = said.clone();
        move || {
            let shown = Signal::new(false);
            let said = said.clone();
            let part = branched(
                move || Some(shown.get().to_string()),
                move || {
                    let said = said.clone();
                    component(move || {
                        let clicks = Signal::new(0);
                        let which = if shown.get() { "on" } else { "off" };
                        let said = said.clone();
                        on_cleanup(move || said.borrow_mut().push(format!("{which} goes")));
                        el(
                            "button",
                            vec![on("click", move || clicks.set(clicks.get() + 1))],
                            vec![text(which), text_of(move || clicks.get().to_string())],
                        )
                    })
                },
            );
            (el("div", vec![], vec![part]), shown)
        }
    };
    let (page, on) = Page::phone_with(app);
    page.click("button");
    page.click("button");
    assert_eq!(page.text("button"), "off2");
    page.act(move || on.set(true));
    assert_eq!(page.text("button"), "on0", "a new part, its signal new");
    assert_eq!(*said.borrow(), ["off goes"]);
    page.act(move || on.set(false));
    assert_eq!(page.text("button"), "off0", "and the first made anew, not kept");
    assert_eq!(*said.borrow(), ["off goes", "on goes"]);
}

#[test]
fn a_hole_shows_text_alone_or_markup_and_turns_from_one_to_the_other() {
    // `{if (bold!()) <b>{word!()}</b> else word!()}`, a hole that reads what changes.
    for browser in [false, true] {
        let app = || {
            let bold = Signal::new(false);
            let word = Signal::new("plain".to_string());
            let hole = hole_of(move || {
                if bold.get() { el("b", vec![], vec![text(word.get())]) } else { text(word.get()) }
            });
            (el("p", vec![], vec![hole]), (bold, word))
        };
        let (page, (bold, word)) =
            if browser { Page::browser_with(app) } else { Page::phone_with(app) };
        assert_eq!(page.html(), "<p>plain</p>");
        page.act(move || word.set("still".into()));
        assert_eq!(page.html(), "<p>still</p>", "text alone, patched");
        page.act(move || bold.set(true));
        assert_eq!(page.html(), "<p><!--html--><b>still</b><!--/html--></p>");
        page.act(move || word.set("loud".into()));
        assert_eq!(page.html(), "<p><!--html--><b>loud</b><!--/html--></p>");
        page.act(move || bold.set(false));
        assert_eq!(page.text("p"), "loud");
    }
}

#[test]
fn a_component_runs_once_and_its_reads_are_not_tracked() {
    let bodies = Rc::new(RefCell::new(0));
    let app = {
        let bodies = bodies.clone();
        move || {
            let name = Signal::new("Ada".to_string());
            let bodies = bodies.clone();
            let greeting = component(move || {
                *bodies.borrow_mut() += 1;
                // Read in its body: the value now, which a change doesn't make the body run again for.
                let first = name.get();
                el("p", vec![], vec![text(format!("{first} / ")), text_of(move || name.get())])
            });
            (el("div", vec![], vec![greeting]), name)
        }
    };
    let (page, name) = Page::phone_with(app);
    assert_eq!(page.text("p"), "Ada / Ada");
    page.act(move || name.set("Grace".into()));
    assert_eq!(page.text("p"), "Ada / Grace", "the hole follows; the body read once");
    assert_eq!(*bodies.borrow(), 1);
}

#[test]
fn a_storys_part_is_made_between_comments_of_its_own() {
    for browser in [false, true] {
        let app = || {
            let count = Signal::new(1u64);
            el(
                "body",
                vec![],
                vec![
                    el("header", vec![], vec![text("Acme")]),
                    story(vec![el(
                        "button",
                        vec![on("click", move || count.set(count.get() + 1))],
                        vec![text_of(move || count.get().to_string())],
                    )]),
                ],
            )
        };
        let page = if browser { Page::browser(app) } else { Page::phone(app) };
        assert_eq!(
            page.html(),
            "<body><header>Acme</header><!--story--><button>1</button><!--/story--></body>"
        );
        page.click("button");
        assert_eq!(page.text("button"), "2", "what is in it lives as anywhere else");
    }
}

#[test]
fn a_static_hole_is_its_text_and_a_live_one_follows() {
    // A hole whose run reads and makes nothing that changes is static (D-052): no computation kept.
    let (page, count) = Page::phone_with(|| {
        let count = Signal::new(1);
        let markup = el(
            "p",
            vec![
                attr_of("title", || "fixed".into()),
                attr_of("data-n", move || count.get().to_string()),
            ],
            vec![text_of(|| "once".into()), text(" "), text_of(move || count.get().to_string())],
        );
        (markup, count)
    });
    assert_eq!(page.html(), r#"<p title="fixed" data-n="1">once 1</p>"#);
    let runs = page.runs();
    page.act(move || count.set(2));
    assert_eq!(page.html(), r#"<p title="fixed" data-n="2">once 2</p>"#);
    assert_eq!(page.runs() - runs, 2, "the two holes that read the count, no other");
}
