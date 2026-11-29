//! The engine's document as JSON, and events on its nodes, for the conformance harness
//! (test/conformance): what a browser's DOM (runtime.js's, the reference) is compared with after
//! each step.
//!
//! `dom` prints one line, `<<dom ` and the root's children as JSON: an element is
//! `{"id":n,"tag":"p","attrs":[["class","a"],["hidden",null]],"live":"typed","kids":[…]}` (its
//! attributes as `Dom::attributes` gives them, the server's order; `live` what was typed into a field
//! or whether a checkbox was ticked, the engine's `values`, when it has one), a text node is
//! `{"text":"…"}`, a comment `{"comment":"x"}` (its label; the engine's own, `""`, left out).
//!
//! `fire:<kind>|<node>|<value>` sends an event to a node (an id from the last `dom`): `click`, `input`
//! (the field's whole value), `change`, `check` (a checkbox's or radio's tap: whether it is ticked
//! now, then its change), `enter` (the Enter key in a field), `focus`, `blur`, or any other name
//! with the value as given.

use rocx_native::dom::{Kind, NodeId};
use rocx_native::engine;

fn escape(text: &str, out: &mut String) {
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
}

fn node(engine: &engine::Engine, id: NodeId, out: &mut String) -> bool {
    let dom = &engine.dom;
    match &dom.nodes[id].kind {
        Kind::Text(text) => {
            out.push_str("{\"text\":");
            escape(text, out);
            out.push('}');
        }
        Kind::Comment(label) => {
            if label.is_empty() {
                return false;
            }
            out.push_str("{\"comment\":");
            escape(label, out);
            out.push('}');
        }
        Kind::Fragment => {
            // A fragment on the page is not one: its children stand where it is.
            return kids(engine, id, out, true);
        }
        Kind::Element { tag, .. } => {
            out.push_str(&format!("{{\"id\":{id},\"tag\":"));
            escape(tag, out);
            out.push_str(",\"attrs\":[");
            for (at, (name, value)) in dom.attributes(id).into_iter().enumerate() {
                if at > 0 {
                    out.push(',');
                }
                out.push('[');
                escape(&name, out);
                out.push(',');
                match value {
                    Some(value) => escape(&value, out),
                    None => out.push_str("null"),
                }
                out.push(']');
            }
            out.push(']');
            if let Some(live) = engine.values.get(&id) {
                out.push_str(",\"live\":");
                escape(live, out);
            }
            out.push_str(",\"kids\":[");
            kids(engine, id, out, false);
            out.push_str("]}");
        }
    }
    true
}

/// `id`'s children, comma-separated; `more`: whether something was written before them already.
fn kids(engine: &engine::Engine, id: NodeId, out: &mut String, more: bool) -> bool {
    let mut wrote = more;
    let children: Vec<NodeId> = engine.dom.children(id).collect();
    for child in children {
        let mark = out.len();
        if wrote {
            out.push(',');
        }
        if node(engine, child, out) {
            wrote = true;
        } else {
            out.truncate(mark);
        }
    }
    wrote
}

/// The document under the root, as one line of JSON.
pub fn json() -> String {
    engine::with(|engine| {
        let mut out = String::from("[");
        kids(engine, engine.dom.root, &mut out, false);
        out.push(']');
        out
    })
}

/// `fire:<kind>|<node>|<value>`.
pub fn fire(value: &str) {
    let mut parts = value.splitn(3, '|');
    let kind = parts.next().unwrap_or("");
    let node: NodeId = parts.next().unwrap_or("").parse().unwrap_or(usize::MAX);
    let value = parts.next().unwrap_or("");
    let known = engine::with(|engine| engine.dom.nodes.get(node).is_some_and(|_| engine.dom.connected(node)));
    if !known {
        println!("fire {kind}: no node {node}");
        return;
    }
    let view = node as u64 + 1;
    match kind {
        "check" => {
            let now = engine::with(|engine| match engine.values.get(&node) {
                Some(live) => live != "true",
                None => engine.dom.attr(node, "checked").is_none(),
            });
            rocx_native::event(view, "click", &now.to_string());
            rocx_native::event(view, "change", &now.to_string());
        }
        "enter" => rocx_native::event(view, "keydown", "Enter"),
        other => rocx_native::event(view, other, value),
    }
    println!("fire {kind} #{node}");
}
