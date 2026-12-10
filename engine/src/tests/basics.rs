//! Text, attributes and events: what a hole shows, patched in place when what it read changes.

use super::app::*;
use super::page::Page;

#[test]
fn a_text_hole_shows_its_value_and_is_patched_where_it_is() {
    let page = Page::phone(|| {
        let count = Signal::new(0);
        el(
            "div",
            vec![],
            vec![
                el(
                    "button",
                    vec![on("click", move || count.set(count.get() + 1))],
                    vec![text("Add")],
                ),
                el("p", vec![], vec![text("Count: "), text_of(move || count.get().to_string())]),
            ],
        )
    });
    assert_eq!(page.html(), "<div><button>Add</button><p>Count: 0</p></div>");
    let text = page.find("p");
    page.click("button");
    assert_eq!(page.text("p"), "Count: 1");
    page.click("button");
    assert_eq!(page.text("p"), "Count: 2");
    assert_eq!(page.find("p"), text, "the same element, its text patched");
}

#[test]
fn attributes_and_classes_follow_what_they_read() {
    let page = Page::phone(|| {
        let name = Signal::new("Ada".to_string());
        el(
            "form",
            vec![],
            vec![
                el(
                    "input",
                    vec![attr("name", "who"), on_value("input", move |typed| name.set(typed))],
                    vec![],
                ),
                el(
                    "p",
                    vec![
                        attr("class", "name"),
                        class_of("long", move || name.get().len() > 3),
                        attr_of("title", move || format!("Hello, {}", name.get())),
                    ],
                    vec![text_of(move || name.get())],
                ),
            ],
        )
    });
    assert_eq!(
        page.html(),
        r#"<form><input name="who"></input><p class="name" title="Hello, Ada">Ada</p></form>"#
    );
    page.input("input", "Grace");
    assert_eq!(page.text("p"), "Grace");
    assert_eq!(page.attr("p", "class").as_deref(), Some("name long"));
    assert_eq!(page.attr("p", "title").as_deref(), Some("Hello, Grace"));
    page.input("input", "Al");
    assert_eq!(page.attr("p", "class").as_deref(), Some("name"));
}

#[test]
fn a_handlers_writes_are_applied_together_once_it_is_done() {
    let seen = std::rc::Rc::new(core::cell::Cell::new(-1));
    let (page, (a, b)) = Page::phone_with(|| {
        let (a, b) = (Signal::new(0), Signal::new(0));
        let sum = text_of(move || (a.get() + b.get()).to_string());
        (el("p", vec![], vec![sum]), (a, b))
    });
    let runs = page.runs();
    page.act(move || {
        a.set(1);
        b.set(2);
    });
    assert_eq!(page.text("p"), "3");
    assert_eq!(page.runs() - runs, 1, "the hole that reads both runs once");
    // A read in the handler after its write is the value before it (D-094); `update!` composes.
    let read = seen.clone();
    page.act(move || {
        a.set(10);
        read.set(a.get());
    });
    assert_eq!(seen.get(), 1);
    page.act(move || {
        a.update(|n| n + 1);
        a.update(|n| n + 1);
    });
    assert_eq!(page.text("p"), "14", "two updates in one handler add two");
}

#[test]
fn a_write_is_compared_with_the_handlers_last_write_to_it() {
    // Roc's setter skips a write equal to what `signal_latest` answers (Solid.roc's `write!`): the
    // engine answers the handler's last write, not yet applied, so writing the value back after
    // another write is a write too.
    let (page, count) = Page::phone_with(|| {
        let count = Signal::new(5);
        (el("p", vec![], vec![text_of(move || count.get().to_string())]), count)
    });
    page.act(move || {
        count.set(6);
        count.set(5);
    });
    assert_eq!(page.text("p"), "5");
}

#[test]
fn a_memo_computed_again_to_the_same_value_tells_no_one() {
    let (page, count) = Page::phone_with(|| {
        let count = Signal::new(1u64);
        let even = memo(move || count.get().is_multiple_of(2));
        (el("p", vec![], vec![text_of(move || even.get().to_string())]), count)
    });
    assert_eq!(page.text("p"), "false");
    let runs = page.runs();
    page.act(move || count.set(3));
    assert_eq!(page.runs() - runs, 1, "the memo alone (D-109)");
    page.act(move || count.set(4));
    assert_eq!(page.runs() - runs, 3, "the memo, and the hole that reads it");
    assert_eq!(page.text("p"), "true");
}

#[test]
#[should_panic(expected = "a page is up on this thread already")]
fn a_second_page_on_one_thread_says_so_rather_than_wait_for_the_first() {
    let _first = Page::phone(|| el("p", vec![], vec![]));
    let _second = Page::phone(|| el("p", vec![], vec![]));
}
