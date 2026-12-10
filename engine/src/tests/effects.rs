//! Effects and cleanups, in Solid 2.0's order: an effect's `compute` with the render, its `apply`
//! once the markup is on the page; again, `compute`, then the last `apply`'s cleanups, then `apply`;
//! a part that goes takes what it owns first, then its own cleanups, the last first.

use super::app::*;
use super::page::Page;
use core::cell::RefCell;
use std::rc::Rc;

/// What the app said happened, in order (an app's function asserts nothing: `tests/mod.rs`).
#[derive(Clone, Default)]
struct Said(Rc<RefCell<Vec<String>>>);

impl Said {
    fn say(&self, what: impl Into<String>) {
        self.0.borrow_mut().push(what.into());
    }

    /// What was said since the last time this was asked.
    fn taken(&self) -> Vec<String> {
        core::mem::take(&mut *self.0.borrow_mut())
    }
}

#[test]
fn an_effect_applies_once_the_markup_is_on_the_page_then_cleans_up_before_the_next() {
    let said = Said::default();
    let app = {
        let said = said.clone();
        move || {
            let count = Signal::new(0);
            said.say("body");
            let (computed, applied) = (said.clone(), said.clone());
            effect(
                move || {
                    let n = count.get();
                    computed.say(format!("compute {n}"));
                    n
                },
                move |n| {
                    applied.say(format!("apply {n}"));
                    let cleaned = applied.clone();
                    on_cleanup(move || cleaned.say(format!("cleanup {n}")));
                },
            );
            let shown = said.clone();
            let markup = el(
                "p",
                vec![],
                vec![text_of(move || {
                    let n = count.get();
                    shown.say(format!("hole {n}"));
                    n.to_string()
                })],
            );
            (markup, count)
        }
    };
    let (page, count) = Page::phone_with(app);
    assert_eq!(said.taken(), ["body", "compute 0", "hole 0", "apply 0"]);
    page.act(move || count.set(1));
    assert_eq!(said.taken(), ["compute 1", "hole 1", "cleanup 0", "apply 1"]);
    assert_eq!(page.text("p"), "1");
}

#[test]
fn a_render_effect_applies_at_once_before_the_markup_is_built() {
    let said = Said::default();
    let app = {
        let said = said.clone();
        move || {
            let count = Signal::new(0);
            let (computed, applied, shown) = (said.clone(), said.clone(), said.clone());
            render_effect(
                move || {
                    computed.say("compute");
                    count.get()
                },
                move |n| applied.say(format!("apply {n}")),
            );
            let markup = el(
                "p",
                vec![],
                vec![text_of(move || {
                    shown.say("hole");
                    count.get().to_string()
                })],
            );
            (markup, count)
        }
    };
    let (page, count) = Page::phone_with(app);
    assert_eq!(said.taken(), ["compute", "apply 0", "hole"]);
    page.act(move || count.set(1));
    assert_eq!(said.taken(), ["compute", "apply 1", "hole"]);
}

#[test]
fn a_part_that_goes_takes_what_it_owns_first_then_its_cleanups_the_last_first() {
    let said = Said::default();
    let app = {
        let said = said.clone();
        move || {
            let shown = Signal::new(true);
            let said = said.clone();
            let part = branched(
                move || shown.get().then(|| "outer".to_string()),
                move || {
                    let said = said.clone();
                    component(move || {
                        let (first, second, inner) = (said.clone(), said.clone(), said.clone());
                        on_cleanup(move || first.say("outer's first cleanup"));
                        let applied = said.clone();
                        effect(
                            || (),
                            move |()| {
                                let cleaned = applied.clone();
                                on_cleanup(move || cleaned.say("outer's effect's cleanup"));
                            },
                        );
                        on_cleanup(move || second.say("outer's second cleanup"));
                        el(
                            "div",
                            vec![],
                            vec![component(move || {
                                let cleaned = inner.clone();
                                on_cleanup(move || cleaned.say("inner's cleanup"));
                                el("p", vec![], vec![text("Inner")])
                            })],
                        )
                    })
                },
            );
            (el("main", vec![], vec![part]), shown)
        }
    };
    let (page, shown) = Page::phone_with(app);
    assert_eq!(page.text("p"), "Inner");
    assert_eq!(said.taken(), Vec::<String>::new());
    page.act(move || shown.set(false));
    assert_eq!(page.html(), "<main><!--show--><!--/show--></main>");
    assert_eq!(
        said.taken(),
        [
            "inner's cleanup", "outer's effect's cleanup", "outer's second cleanup",
            "outer's first cleanup"
        ]
    );
}

#[test]
fn a_computations_cleanups_run_before_it_runs_again() {
    let said = Said::default();
    let app = {
        let said = said.clone();
        move || {
            let count = Signal::new(0);
            let said = said.clone();
            let hole = text_of(move || {
                let n = count.get();
                let cleaned = said.clone();
                on_cleanup(move || cleaned.say(format!("cleanup {n}")));
                said.say(format!("run {n}"));
                n.to_string()
            });
            (el("p", vec![], vec![hole]), count)
        }
    };
    let (page, count) = Page::phone_with(app);
    assert_eq!(said.taken(), ["run 0"]);
    page.act(move || count.set(1));
    page.act(move || count.set(2));
    assert_eq!(said.taken(), ["cleanup 0", "run 1", "cleanup 1", "run 2"]);
}
