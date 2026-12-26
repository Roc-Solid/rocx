//! Router actions (D-054, D-249): what an action's `send!` sends, what its submissions list holds as
//! a handler clears it, and what runs as each is sent (`on_submit!`, D-266).

use super::app::*;
use super::page::Page;
use crate::forms::Picked;

const ADD: &str = "/api/add";

#[test]
fn a_clear_forgets_the_submission_its_handler_saw_not_the_one_it_sent() {
    let page = Page::browser(|| {
        action(ADD);
        let first = on("click", || submit(ADD, "application/json", "{\"n\":1}", "{\"n\":1}"));
        // As a form that sends its typed arg, then starts afresh (`LiveForm`'s `reset!`).
        let again = on("click", || {
            submit(ADD, "application/json", "{\"n\":2}", "{\"n\":2}");
            submission_clear(ADD);
        });
        el(
            "main",
            vec![],
            vec![
                el("button", vec![attr("class", "first"), first], vec![]),
                el("button", vec![attr("class", "again"), again], vec![]),
                el("p", vec![], vec![text_of(|| submissions(ADD))]),
            ],
        )
    });
    page.click("button.first");
    page.answer(ADD, 200, "1");
    assert_eq!(page.text("p"), "{\"n\":1}:Done");
    page.click("button.again");
    assert_eq!(
        page.text("p"),
        "{\"n\":2}:Pending",
        "the one its handler saw gone, the one it sent kept"
    );
    page.answer(ADD, 200, "2");
    assert_eq!(page.text("p"), "{\"n\":2}:Done");
}

#[test]
fn an_actions_form_fields_naming_a_file_go_as_a_form_with_files() {
    let page = Page::browser(|| {
        action(ADD);
        let send = on("click", || {
            let body = "title=Sea%20view&photo=blob%3Ahttp%3A%2F%2Fhere%2F1&tag=a&tag=b";
            submit(ADD, "application/x-www-form-urlencoded", body, "{}");
        });
        el("button", vec![send], vec![])
    });
    let picked =
        Picked { name: "sea.png".into(), kind: "image/png".into(), size: 4, path: "1".into() };
    page.give_file("blob:http://here/1", picked);
    page.click("button");
    let sent = page.sent(ADD);
    let kind = sent.headers.iter().find(|(name, _)| name == "content-type").map(|(_, kind)| kind);
    let boundary = kind.and_then(|kind| kind.strip_prefix("multipart/form-data; boundary="));
    let Some(boundary) = boundary else { panic!("sent as {kind:?}") };
    let part = |head: &str, value: &str| format!("--{boundary}\r\n{head}\r\n\r\n{value}\r\n");
    let text = |name: &str, value: &str| {
        part(&format!("content-disposition: form-data; name=\"{name}\""), value)
    };
    let file = part(
        "content-disposition: form-data; name=\"photo\"; filename=\"sea.png\"\r\ncontent-type: image/png",
        "\u{0}1\u{0}",
    );
    let fields = [text("title", "Sea view"), file, text("tag", "a"), text("tag", "b")];
    assert_eq!(sent.body, format!("{}--{boundary}--\r\n", fields.concat()));
}

#[test]
fn an_actions_form_fields_naming_no_file_go_as_they_are() {
    let page = Page::browser(|| {
        action(ADD);
        let send = on("click", || {
            submit(ADD, "application/x-www-form-urlencoded", "title=blob%3Anone", "{}");
        });
        el("button", vec![send], vec![])
    });
    page.click("button");
    let sent = page.sent(ADD);
    let kind = sent.headers.iter().find(|(name, _)| name == "content-type");
    assert_eq!(kind.map(|(_, kind)| kind.as_str()), Some("application/x-www-form-urlencoded"));
    assert_eq!(sent.body, "title=blob%3Anone");
}

#[test]
fn a_guess_goes_with_its_answer_though_the_submission_was_forgotten() {
    let page = Page::browser(|| {
        action(ADD);
        let shown = Optimistic::new(Signal::new(1));
        let send = on("click", move || {
            shown.set(2);
            submit(ADD, "application/json", "{}", "{}");
        });
        let forget = on("click", || {
            for id in submission_ids(ADD) {
                submission_drop(ADD, id);
            }
        });
        el(
            "main",
            vec![],
            vec![
                el("button", vec![attr("class", "send"), send], vec![]),
                el("button", vec![attr("class", "forget"), forget], vec![]),
                el("p", vec![], vec![text_of(move || shown.get().to_string())]),
            ],
        )
    });
    page.click("button.send");
    page.click("button.forget");
    assert_eq!(page.text("p"), "2", "the server may still take it");
    page.answer(ADD, 409, "no");
    assert_eq!(page.text("p"), "1", "answered: the server's again");
}

/// A page of two names, each with a hook that writes what is sent as its guess, the button that
/// sends both in one handler, a form that posts the first, and one that sends the first again.
fn names() -> Page {
    Page::browser(|| {
        let names = [NAME, OTHER].map(|url| {
            action(url);
            let shown = Optimistic::new(Signal::new(0));
            on_submit(url, move |input| {
                let sent = input.rsplit('=').next().and_then(|n| n.parse().ok());
                shown.set(sent.unwrap_or(99));
            });
            el("p", vec![], vec![text_of(move || shown.get().to_string())])
        });
        let both = on("click", || {
            submit(NAME, "application/json", "1", "1");
            submit(OTHER, "application/json", "2", "2");
        });
        let again = on("click", || submission_retry(NAME));
        let field = el("input", vec![attr("name", "n"), attr("value", "7")], vec![]);
        let form = vec![attr("method", "post"), attr("action", NAME)];
        let mut parts = vec![
            el("button", vec![attr("class", "both"), both], vec![]),
            el("button", vec![attr("class", "again"), again], vec![]),
            el("form", form, vec![field]),
        ];
        parts.extend(names);
        el("main", vec![], parts)
    })
}

const NAME: &str = "/api/name";
const OTHER: &str = "/api/other";

#[test]
fn a_hooks_guess_is_its_own_submissions_though_one_handler_sent_two() {
    let page = names();
    page.click("button.both");
    assert_eq!(page.texts("p"), ["1", "2"]);
    page.answer(NAME, 409, "no");
    assert_eq!(page.texts("p"), ["0", "2"], "the other is still on its way");
    page.answer(OTHER, 409, "no");
    assert_eq!(page.texts("p"), ["0", "0"]);
}

#[test]
fn a_hook_guesses_for_a_form_the_engine_sends_and_for_one_sent_again() {
    let page = names();
    assert!(crate::engine::submit_event(page.find("form"), None), "the engine's to send");
    page.pump();
    assert_eq!(page.texts("p"), ["7", "0"]);
    page.answer(NAME, 500, "no");
    assert_eq!(page.texts("p"), ["0", "0"]);
    page.click("button.again");
    assert_eq!(page.texts("p"), ["7", "0"]);
    page.answer(NAME, 200, "7");
    assert_eq!(page.texts("p"), ["0", "0"], "the server's, which hasn't it here");
}

#[test]
fn a_hook_that_clears_forgets_what_came_before_the_submission_not_the_submission() {
    let page = Page::browser(|| {
        action(ADD);
        on_submit(ADD, |_| submission_clear(ADD));
        let send = on("click", || submit(ADD, "application/json", "1", "1"));
        let again = on("click", || submission_retry(ADD));
        el(
            "main",
            vec![],
            vec![
                el("button", vec![attr("class", "send"), send], vec![]),
                el("button", vec![attr("class", "again"), again], vec![]),
                el("p", vec![], vec![text_of(|| submissions(ADD))]),
            ],
        )
    });
    page.click("button.send");
    page.answer(ADD, 409, "no");
    assert_eq!(page.text("p"), "1:Done");
    page.click("button.send");
    assert_eq!(page.text("p"), "1:Pending", "the refused one gone, this one sent");
    page.answer(ADD, 409, "no");
    page.click("button.again");
    assert_eq!(page.text("p"), "1:Pending", "sent again, and still there");
}

#[test]
fn a_hook_that_waited_past_its_answer_guesses_nothing() {
    let page = Page::browser(|| {
        action(ADD);
        let shown = Optimistic::new(Signal::new(0));
        on_submit(ADD, move |_| {
            read("/api/late");
            shown.set(1);
        });
        let send = on("click", || submit(ADD, "application/json", "1", "1"));
        el(
            "main",
            vec![],
            vec![
                el("button", vec![send], vec![]),
                el("p", vec![], vec![text_of(move || shown.get().to_string())]),
            ],
        )
    });
    page.click("button");
    page.answer(ADD, 409, "no");
    page.answer("/api/late", 200, "1");
    assert_eq!(page.text("p"), "0");
    page.click("button");
    page.answer("/api/late", 200, "1");
    assert_eq!(page.text("p"), "1", "in time: held");
    page.answer(ADD, 409, "no");
    assert_eq!(page.text("p"), "0");
}

#[test]
fn a_hook_goes_with_what_made_it() {
    let (page, open) = Page::browser_with(|| {
        let open = Signal::new(true);
        let calls = Signal::new(0u64);
        action(ADD);
        let send = on("click", || submit(ADD, "application/json", "1", "1"));
        let part = hole_of(move || {
            if open.get() {
                component(move || {
                    on_submit(ADD, move |_| calls.update(|n| n + 1));
                    text("open")
                })
            } else {
                text("shut")
            }
        });
        let parts = vec![
            el("button", vec![send], vec![]),
            el("p", vec![], vec![text_of(move || calls.get().to_string())]),
            part,
        ];
        (el("main", vec![], parts), open)
    });
    page.click("button");
    assert_eq!(page.text("p"), "1");
    page.act(move || open.set(false));
    page.click("button");
    assert_eq!(page.text("p"), "1", "its component gone, it isn't run");
}
