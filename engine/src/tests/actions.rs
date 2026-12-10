//! Router actions (D-054, D-249): what `use_action!`'s function sends, and what its submissions
//! list holds as a handler clears it.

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
