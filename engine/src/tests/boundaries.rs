//! `<Loading>` and `<Errored>`: a read that waits shows the nearest `<Loading>`'s fallback until its
//! answer is in; a failure shows the nearest `<Errored>`'s, until it is tried again.

use super::app::*;
use super::page::Page;

#[test]
fn a_read_shows_its_loadings_fallback_until_its_answer_is_in() {
    for browser in [false, true] {
        let app = || {
            loading(
                el("p", vec![attr("class", "wait")], vec![text("Loading")]),
                vec![el("p", vec![attr("class", "name")], vec![text_of(|| read("/api/name"))])],
            )
        };
        let page = if browser { Page::browser(app) } else { Page::phone(app) };
        assert_eq!(page.texts("p.wait"), ["Loading"]);
        assert_eq!(
            page.texts("p.name"),
            Vec::<String>::new(),
            "nothing of it until its read is in"
        );
        assert_eq!(page.requests(), ["/api/name"]);
        page.answer("/api/name", 200, "Ada");
        assert_eq!(page.texts("p.wait"), Vec::<String>::new());
        assert_eq!(page.text("p.name"), "Ada");
        assert_eq!(page.requests(), Vec::<String>::new(), "asked once");
    }
}

#[test]
fn a_failure_shows_its_erroreds_fallback_until_it_is_tried_again() {
    let (page, broken) = Page::phone_with(|| {
        let broken = Signal::new(true);
        let markup = errored(
            |why, retry| {
                el(
                    "p",
                    vec![attr("class", "failed"), on("click", move || retry.retry())],
                    vec![text(why)],
                )
            },
            vec![el(
                "p",
                vec![attr("class", "fine")],
                vec![text_of(move || if broken.get() { fail("no luck") } else { "Fine".into() })],
            )],
        );
        (el("main", vec![], vec![markup]), broken)
    });
    assert_eq!(page.text("p.failed"), "no luck");
    assert_eq!(page.texts("p.fine"), Vec::<String>::new());
    page.act(move || broken.set(false));
    page.click("p.failed");
    assert_eq!(page.text("p.fine"), "Fine", "tried again, its inside made anew");
    assert_eq!(page.texts("p.failed"), Vec::<String>::new());
}
