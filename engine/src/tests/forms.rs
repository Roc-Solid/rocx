//! A form's own fields, as HTML's form owner has them: those inside it, and those elsewhere on the
//! page that name it by `form="…"`; not those inside it that name another form. What it sends,
//! what it empties once sent, a radio group, and on a phone its button and the keyboard's Enter.

use super::app::*;
use super::page::Page;

const APPROVE: &str = "/api/approve";

/// A choice before the form that names it, and a field inside it that names another form.
fn approve() -> Html {
    action(APPROVE);
    el(
        "main",
        vec![],
        vec![
            el(
                "select",
                vec![attr("name", "org"), attr("form", "approve")],
                vec![
                    el("option", vec![attr("value", "a")], vec![text("Acme")]),
                    el(
                        "option",
                        vec![attr("value", "b"), attr("selected", "")],
                        vec![text("Bolt")],
                    ),
                ],
            ),
            el(
                "input",
                vec![attr("class", "title"), attr("name", "title"), attr("form", "approve")],
                vec![],
            ),
            el(
                "form",
                vec![attr("id", "approve"), attr("method", "post"), attr("action", APPROVE)],
                vec![
                    el(
                        "input",
                        vec![attr("type", "hidden"), attr("name", "params"), attr("value", "x")],
                        vec![],
                    ),
                    el("input", vec![attr("name", "note"), attr("form", "other")], vec![]),
                    el("button", vec![attr("class", "inside")], vec![text("Approve")]),
                ],
            ),
            el(
                "button",
                vec![
                    attr("class", "outside"),
                    attr("form", "approve"),
                    attr("name", "go"),
                    attr("value", "now"),
                ],
                vec![text("Approve now")],
            ),
            el("form", vec![attr("id", "other")], vec![]),
        ],
    )
}

#[test]
fn a_field_that_names_its_form_goes_with_it_wherever_it_is() {
    let page = Page::phone(approve);
    page.input("input.title", "Sea");
    page.click("button.inside");
    assert_eq!(page.sent(APPROVE).body, "org=b&title=Sea&params=x", "in document order");
}

#[test]
fn a_browsers_submit_sends_the_fields_that_name_its_form() {
    let page = Page::browser(approve);
    crate::engine::submit_event(page.find("form"), None);
    page.pump();
    assert_eq!(page.sent(APPROVE).body, "org=b&title=&params=x");
}

#[test]
fn a_button_outside_its_form_sends_it_on_a_phone() {
    let page = Page::phone(approve);
    page.click("button.outside");
    assert_eq!(page.sent(APPROVE).body, "org=b&title=&params=x&go=now");
}

#[test]
fn enter_in_a_field_outside_its_form_sends_it_on_a_phone() {
    let page = Page::phone(approve);
    page.input("input.title", "Sea");
    page.fire(page.find("input.title"), "keydown", "Enter");
    assert_eq!(page.sent(APPROVE).body, "org=b&title=Sea&params=x");
}

#[test]
fn a_form_sent_empties_the_fields_that_name_it() {
    let page = Page::phone(approve);
    page.input("input.title", "Sea");
    page.click("button.inside");
    page.answer(APPROVE, 200, "{}");
    page.click("button.inside");
    assert_eq!(page.sent(APPROVE).body, "org=b&title=&params=x", "what was typed is forgotten");
}

#[test]
fn a_radio_group_is_its_forms() {
    const PICK: &str = "/api/pick";
    let radio = |class: &'static str, value: &'static str, form: Option<&'static str>| {
        let mut attrs = vec![
            attr("class", class),
            attr("type", "radio"),
            attr("name", "size"),
            attr("value", value),
        ];
        attrs.extend(form.map(|form| attr("form", form)));
        el("input", attrs, vec![])
    };
    let page = Page::phone(move || {
        action(PICK);
        el(
            "main",
            vec![],
            vec![
                el(
                    "form",
                    vec![
                        attr("class", "one"),
                        attr("id", "one"),
                        attr("method", "post"),
                        attr("action", PICK),
                    ],
                    vec![
                        radio("small", "s", None),
                        el("button", vec![attr("class", "one")], vec![]),
                    ],
                ),
                radio("large", "l", Some("one")),
                el(
                    "form",
                    vec![attr("class", "two"), attr("method", "post"), attr("action", PICK)],
                    vec![
                        el(
                            "input",
                            vec![
                                attr("type", "radio"),
                                attr("name", "size"),
                                attr("value", "m"),
                                attr("checked", ""),
                            ],
                            vec![],
                        ),
                        el("button", vec![attr("class", "two")], vec![]),
                    ],
                ),
            ],
        )
    });
    page.fire(page.find("input.small"), "click", "true");
    page.fire(page.find("input.large"), "click", "true");
    page.click("button.one");
    assert_eq!(page.sent(PICK).body, "size=l", "the one inside its form unticked");
    page.answer(PICK, 200, "{}");
    page.click("button.two");
    assert_eq!(page.sent(PICK).body, "size=m", "another form's group left alone");
}
