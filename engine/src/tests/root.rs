//! The app's root (D-251): `main!` runs once, as Solid's `render` runs its code, so a read in its
//! body is one read, as a component's is (D-052), and a dev build warns of it.

use super::app::*;
use super::page::Page;
use crate::platform::Level;
use core::cell::Cell;
use std::rc::Rc;

#[test]
fn the_root_runs_once_what_it_reads_in_its_body_untracked() {
    let runs = Rc::new(Cell::new(0));
    let page = Page::phone({
        let runs = runs.clone();
        move || {
            runs.set(runs.get() + 1);
            let typed = Signal::new("first".to_string());
            // Read in the root's body: once, as the root runs.
            let first = typed.get();
            el(
                "main",
                vec![],
                vec![
                    el(
                        "input",
                        vec![attr("value", first), on_value("input", move |text| typed.set(text))],
                        vec![],
                    ),
                    el("p", vec![], vec![text_of(move || typed.get())]),
                ],
            )
        }
    });
    let main = page.find("main");
    assert_eq!(runs.get(), 1);
    page.input("input", "first?");
    assert_eq!(runs.get(), 1, "typing doesn't run the root again");
    assert_eq!(page.text("p"), "first?", "its handler was given what was typed");
    assert_eq!(page.find("main"), main, "the page wasn't made again");
}

#[test]
fn a_dev_build_warns_of_a_read_in_the_roots_body() {
    let page = Page::phone(|| {
        let count = Signal::new(1u64);
        // A dev build's `Html.read_at!`: where the read is, in the app's source.
        let before = crate::engine::read_at("App.rocx:4:9".into());
        let first = count.get();
        crate::engine::read_at(before);
        el(
            "button",
            vec![on("click", move || count.set(count.get() + 1))],
            vec![text(first.to_string()), text_of(move || count.get().to_string())],
        )
    });
    page.click("button");
    let warnings = page.logs(Level::Warn);
    assert_eq!(warnings.len(), 1, "once, for the read in the body: {warnings:?}");
    assert!(
        warnings[0].starts_with("rocx: App.rocx:4:9 reads a value that changes (a signal, a memo or a prop) in a component's body"),
        "{}",
        warnings[0]
    );
}
