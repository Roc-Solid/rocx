//! What a form sends, decided on the engine's document the same way under every front end: its
//! fields, wherever they are (`elements`, by HTML's form owner: `owner`), a field's value
//! (`value_of`), a form's body with files (`multipart`), and the kinds a front end's
//! controls answer the engine with (`Activation`, `Picked`). Where the browser leaves the rest to its
//! DOM, a phone does it in rocx-native's `controls.rs` (a label's tap, constraint validation, the
//! files a picker gave), asked through the platform (`Platform::activation`, `invalid`, `files`).

use crate::dom::{Dom, Kind, NodeId};
use crate::fx::HashMap as Values;
use crate::prelude::*;

/// A tap's default action.
#[derive(Debug, PartialEq)]
pub enum Activation {
    /// A `<details>`' `open` toggled (its `<summary>` tapped).
    Toggle(NodeId),
    /// A label's control: a checkbox or radio toggled, a field focused, a file input's picker.
    Label(NodeId),
    /// A file input's picker opened.
    Pick(NodeId),
}

/// A file a file input was given (a phone's picker copies it into the app's cache): its name, type,
/// size, and where the front end keeps its bytes (`path`: a phone's file, read as the request is sent).
#[derive(Clone, Debug, PartialEq)]
pub struct Picked {
    pub name: String,
    pub kind: String,
    pub size: u64,
    pub path: String,
}

impl Picked {
    /// Its URL, as a handler is given it (`Html.File`'s `url`): a `blob:` one, as a browser's is, so a
    /// page may show it as a picture (`Html.safe_value`), of the file's own.
    pub fn url(&self) -> String {
        format!(
            "blob:file://{}",
            self.path
                .split('/')
                .map(|part| part
                    .replace('%', "%25")
                    .replace(' ', "%20")
                    .replace('#', "%23")
                    .replace('?', "%3F"))
                .collect::<Vec<_>>()
                .join("/")
        )
    }
}

/// Elements under `node` (fragments looked through), in document order.
pub fn descendants(dom: &Dom, node: NodeId) -> Vec<NodeId> {
    let mut out = Vec::new();
    let mut stack: Vec<NodeId> = dom.children(node).collect();
    stack.reverse();
    while let Some(at) = stack.pop() {
        if dom.tag(at).is_some() {
            out.push(at);
        }
        let mut children: Vec<NodeId> = dom.children(at).collect();
        children.reverse();
        stack.extend(children);
    }
    out
}

/// The top of the tree `node` is in: the document, or a piece not yet in it.
pub fn root_of(dom: &Dom, node: NodeId) -> NodeId {
    let mut at = node;
    while let Some(up) = dom.nodes.get(at).and_then(|each| each.parent()) {
        at = up;
    }
    at
}

/// The element `id` names in `node`'s tree, as `getElementById` finds it: the first in document
/// order.
pub fn by_id(dom: &Dom, node: NodeId, id: &str) -> Option<NodeId> {
    descendants(dom, root_of(dom, node)).into_iter().find(|&at| dom.attr(at, "id") == Some(id))
}

/// The form a field or button is part of, as HTML's form owner: the `<form>` its `form` attribute
/// names (none, when that names no form), else the nearest `<form>` around it.
pub fn owner(dom: &Dom, node: NodeId) -> Option<NodeId> {
    match dom.attr(node, "form") {
        Some(id) => by_id(dom, node, id).filter(|&form| dom.tag(form) == Some("form")),
        None => around(dom, node),
    }
}

/// The nearest `<form>` around `node`.
fn around(dom: &Dom, node: NodeId) -> Option<NodeId> {
    let mut at = dom.nodes.get(node).and_then(|each| each.parent());
    while let Some(up) = at {
        if dom.tag(up) == Some("form") {
            return Some(up);
        }
        at = dom.nodes.get(up).and_then(|each| each.parent());
    }
    None
}

/// A form's fields and buttons (its `elements`), in document order: those inside it, and those
/// elsewhere that name it (`form="…"`), but not those inside it that name another form.
pub fn elements(dom: &Dom, form: NodeId) -> Vec<NodeId> {
    let id = dom.attr(form, "id");
    // A field elsewhere names it when it is the first element with its id; else its own are inside.
    let named = id.is_some_and(|id| by_id(dom, form, id) == Some(form));
    let within = if named { root_of(dom, form) } else { form };
    descendants(dom, within)
        .into_iter()
        .filter(|&node| {
            matches!(dom.tag(node), Some("input" | "select" | "textarea" | "button"))
                && match dom.attr(node, "form") {
                    Some(names) => named && Some(names) == id,
                    None => around(dom, node) == Some(form),
                }
        })
        .collect()
}

/// An `<option>`'s value: its `value`, else its text, its whitespace collapsed.
pub fn option_value(dom: &Dom, option: NodeId) -> String {
    match dom.attr(option, "value") {
        Some(value) => value.to_string(),
        None => text_of(dom, option).split_whitespace().collect::<Vec<_>>().join(" "),
    }
}

/// An element's text (`textContent`).
pub fn text_of(dom: &Dom, node: NodeId) -> String {
    match &dom.nodes[node].kind {
        Kind::Text(text) => text.clone(),
        _ => dom.children(node).map(|child| text_of(dom, child)).collect(),
    }
}

/// A `<select>`'s options (in `<optgroup>`s too), in order.
pub fn options_of(dom: &Dom, select: NodeId) -> Vec<NodeId> {
    descendants(dom, select).into_iter().filter(|&node| dom.tag(node) == Some("option")).collect()
}

/// What a field holds now, as a form sends it: what was typed or chosen (`values`), else its
/// markup's: a `<select>`'s last `selected` option, else its first that isn't disabled; a
/// `<textarea>`'s `value`, else its text; an `<input>`'s `value`.
pub fn value_of(dom: &Dom, values: &Values<NodeId, String>, node: NodeId) -> String {
    if let Some(now) = values.get(&node) {
        return now.clone();
    }
    match dom.tag(node) {
        Some("select") => {
            let options = options_of(dom, node);
            let chosen = options
                .iter()
                .rev()
                .find(|&&option| dom.attr(option, "selected").is_some())
                .or_else(|| options.iter().find(|&&option| dom.attr(option, "disabled").is_none()));
            chosen.map(|&option| option_value(dom, option)).unwrap_or_default()
        }
        Some("textarea") => {
            dom.attr(node, "value").map(str::to_string).unwrap_or_else(|| text_of(dom, node))
        }
        _ => dom.attr(node, "value").unwrap_or("").to_string(),
    }
}

/// An address as a browser's `type="email"` checks one: something, an `@`, a domain of labels.
pub fn is_email(value: &str) -> bool {
    let Some((local, domain)) = value.split_once('@') else { return false };
    !local.is_empty()
        && !local.contains(char::is_whitespace)
        && !domain.is_empty()
        && domain.split('.').all(|label| {
            !label.is_empty() && label.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
        })
}

// ---- Bodies with files ----

/// A part of a form's body: a field's text, or a file.
pub enum Part {
    Text(String),
    File(Picked),
}

/// Where a file's bytes go in a body's text, read when it is sent (a phone's `controls::expand`).
pub const FILE: char = '\u{0}';

/// Fields and files as `multipart/form-data`: its content type (with its boundary) and its body,
/// a file's bytes a token in it (`FILE`, its `path`, `FILE`) until the front end sends it, so a
/// submission's body stays text (sent again as it was by `retry!`).
pub fn multipart(parts: &[(String, Part)], boundary: &str) -> (String, String) {
    let mut body = String::new();
    for (name, part) in parts {
        body.push_str(&format!("--{boundary}\r\n"));
        match part {
            Part::Text(text) => body.push_str(&format!(
                "content-disposition: form-data; name=\"{}\"\r\n\r\n{text}\r\n",
                escape_name(name)
            )),
            Part::File(file) => {
                let kind =
                    if file.kind.is_empty() { "application/octet-stream" } else { &file.kind };
                body.push_str(&format!("content-disposition: form-data; name=\"{}\"; filename=\"{}\"\r\ncontent-type: {kind}\r\n\r\n{FILE}{}{FILE}\r\n", escape_name(name), escape_name(&file.name), file.path));
            }
        }
    }
    body.push_str(&format!("--{boundary}--\r\n"));
    (format!("multipart/form-data; boundary={boundary}"), body)
}

/// A boundary that no part holds (`----rocx` and a number from the clock, `nanos`).
pub fn boundary(nanos: u64) -> String {
    format!("----rocx{nanos:x}")
}

/// A field's name in a part's header, as browsers write it (quotes and line breaks escaped).
fn escape_name(name: &str) -> String {
    name.replace('"', "%22").replace('\r', "%0D").replace('\n', "%0A")
}
