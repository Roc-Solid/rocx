//! What the app asks of the platform: timers (`set_interval!`, `set_timeout!`), each run as a
//! handler; `Browser.call!`, a handler's; and what went wrong that the app didn't take itself
//! (`Platform::fault`).

use super::app::*;
use super::page::Page;
use crate::platform::{Fault, Level};

#[test]
fn an_interval_ticks_as_a_handler_until_the_part_that_started_it_goes() {
    let (page, shown) = Page::phone_with(|| {
        let shown = Signal::new(true);
        let ticker = branched(
            move || shown.get().then(|| "ticker".to_string()),
            || {
                component(|| {
                    let ticks = Signal::new(0);
                    let _ = interval(1000, move || ticks.set(ticks.get() + 1));
                    el("p", vec![], vec![text_of(move || ticks.get().to_string())])
                })
            },
        );
        (el("main", vec![], vec![ticker]), shown)
    });
    let [(id, 1000, true)] = page.timers()[..] else { panic!("one interval: {:?}", page.timers()) };
    let runs = page.runs();
    page.fire_timer(id);
    page.fire_timer(id);
    assert_eq!(page.text("p"), "2");
    assert_eq!(page.runs() - runs, 2, "each tick the hole alone");
    page.act(move || shown.set(false));
    assert_eq!(page.timers(), [], "cleared with its part's cleanups");
}

#[test]
fn a_timeout_runs_once_and_lets_go_of_its_handler_and_its_clear_calls_it_off() {
    let (page, said) = Page::phone_with(|| {
        let said = Signal::new(String::new());
        let later = on("click", move || {
            let _ = timeout(400, move || said.set("later".into()));
        });
        let off = on("click", move || {
            let clear = timeout(400, move || said.set("never".into()));
            clear();
        });
        let markup = el(
            "div",
            vec![],
            vec![
                el("button", vec![attr("class", "later"), later], vec![]),
                el("button", vec![attr("class", "off"), off], vec![]),
                el("p", vec![], vec![text_of(move || said.get())]),
            ],
        );
        (markup, said)
    });
    let live = page.live();
    page.click("button.later");
    let [(id, 400, false)] = page.timers()[..] else { panic!("one timeout: {:?}", page.timers()) };
    assert_eq!(page.text("p"), "");
    page.fire_timer(id);
    assert_eq!(page.text("p"), "later");
    assert_eq!(page.live(), live, "its handler let go of once it ran");
    page.click("button.off");
    assert_eq!(page.timers(), []);
    assert_eq!(page.live(), live, "its handler let go of once it was called off");
    assert_eq!(said.get(), "later");
}

#[test]
fn a_browser_call_goes_out_once_the_handler_is_done() {
    let page = Page::phone(|| {
        let copied = Signal::new(false);
        let copy = on("click", move || {
            call("clipboard.write", r#"{"text":"Hi"}"#);
            copied.set(true);
        });
        let label = text_of(move || if copied.get() { "Copied" } else { "Copy" }.to_string());
        el("button", vec![copy], vec![label])
    });
    assert_eq!(page.calls(), []);
    page.click("button");
    assert_eq!(page.calls(), [("clipboard.write".to_string(), r#"{"text":"Hi"}"#.to_string())]);
    assert_eq!(page.text("button"), "Copied");
}

#[test]
fn a_computation_that_fails_with_no_boundary_is_a_fault_and_the_rest_goes_on() {
    let (page, (broken, count)) = Page::phone_with(|| {
        let broken = Signal::new(false);
        let count = Signal::new(0);
        let fragile = text_of(move || {
            if broken.get() {
                fail("no luck");
            }
            "fine".to_string()
        });
        let markup = el(
            "div",
            vec![],
            vec![
                el("p", vec![], vec![fragile]),
                el("b", vec![], vec![text_of(move || count.get().to_string())]),
            ],
        );
        (markup, (broken, count))
    });
    assert_eq!(page.faults(), []);
    page.act(move || broken.set(true));
    assert_eq!(page.faults(), [Fault::Error]);
    assert!(
        page.logs(Level::Error).iter().any(|line| line.contains("no luck")),
        "{:?}",
        page.logs(Level::Debug)
    );
    page.act(move || count.set(1));
    assert_eq!(page.text("b"), "1");
}
