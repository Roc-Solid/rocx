//! Templates (the `templates` feature, D-084): a list's row made as a copy of its skeleton
//! (`Html.template`, which `rocx generate` writes for a row's static parts), compiled once and copied
//! with the row's parts put in. A part of the engine (a module of engine.rs): it reads and writes the
//! engine's state as engine.rs does.

use super::*;

/// A template (D-084): its skeleton, compiled once (`compile`), and its markup for the page.
pub(crate) struct Template {
    pub(super) root: Skel,
    pub(super) html: String,
    /// How many nodes and slots a copy has (`skeletal`'s lists are made for as many).
    nodes: usize,
    slots: usize,
}

impl Template {
    pub(super) fn of(root: Skel, html: String) -> Template {
        let (nodes, slots) = root.sizes();
        Template { root, html, nodes, slots }
    }
}

impl Skel {
    /// How many nodes `skeletal` makes of it, and how many slots it has.
    fn sizes(&self) -> (usize, usize) {
        match self {
            Skel::Text(text) => (usize::from(!text.is_empty()), 0),
            Skel::Slot { .. } => (1, 1),
            Skel::Element { parts, children, .. } => children
                .iter()
                .map(Skel::sizes)
                .fold((1, usize::from(*parts)), |sum, each| (sum.0 + each.0, sum.1 + each.1)),
        }
    }
}

/// A skeleton's node, ready to copy: an element's tag and written attributes shared, its attributes
/// in the markup's order (`None` where a part goes), the text written in the file, a slot.
pub(super) enum Skel {
    Text(Rc<str>),
    Element {
        tag: Rc<str>,
        written: Vec<(Rc<str>, Rc<str>)>,
        attrs: Vec<Option<Vec<Value>>>,
        parts: bool,
        children: Vec<Skel>,
    },
    /// Where a part that is a child goes. `text`: its placeholder is a text node (`SLOT_TEXT`),
    /// which a part that is text alone fills where it stands (`build_in`); else a comment.
    Slot {
        text: bool,
    },
}

/// Whether the child slot at `at` among an element's children (their JSON) is held by a text node:
/// where the page's parser keeps a text of one space as a node of its own, in its place, so the
/// copy's nodes are the skeleton's, one for one. So not beside a text or another slot (two texts
/// side by side are one to the parser), and not in an element whose content isn't parsed as markup
/// or that drops space (`<html>` before its `<head>`). `compile` and `template_html` both ask.
fn text_slot(tag: &str, kids: &[&Value], at: usize) -> bool {
    let element = |kid: Option<&&Value>| {
        kid.is_none_or(|kid| kid.get("t").and_then(Value::as_str) == Some("e"))
    };
    !matches!(
        tag,
        "html" | "frameset" | "noscript" | "iframe" | "noembed" | "noframes" | "plaintext" | "xmp"
    ) && element(at.checked_sub(1).and_then(|before| kids.get(before)))
        && element(kids.get(at + 1))
}

/// A skeleton's JSON (`Html.skeleton`), compiled: what `skeletal` copies.
pub(super) fn compile(dom: &mut Dom, node: &Value) -> Skel {
    match node.get("t").and_then(Value::as_str) {
        Some("s") => Skel::Text(Rc::from(node.get("v").and_then(Value::as_str).unwrap_or(""))),
        Some("e") => {
            let attrs: Vec<Option<Vec<Value>>> = node
                .get("a")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .filter_map(Value::as_array)
                .map(|attr| {
                    (attr.first().and_then(Value::as_str) != Some("?")).then(|| attr.clone())
                })
                .collect();
            let field = |attr: &Vec<Value>, at: usize| {
                attr.get(at).and_then(Value::as_str).unwrap_or("").to_string()
            };
            let written: Vec<&Vec<Value>> = attrs.iter().flatten().collect();
            // The classes first, then the others, as `fill` sets them.
            let classes: Vec<String> = written
                .iter()
                .filter(|attr| field(attr, 1) == "class")
                .map(|attr| field(attr, 2))
                .collect();
            let mut shared = Vec::new();
            if !classes.is_empty() {
                shared.push((dom.name("class"), Rc::from(classes.join(" "))));
            }
            for attr in &written {
                if field(attr, 1) != "class" {
                    shared.push((dom.name(&field(attr, 1)), Rc::from(field(attr, 2))));
                }
            }
            let parts = attrs.iter().any(Option::is_none);
            let tag = node.get("tag").and_then(Value::as_str).unwrap_or("div");
            let kids: Vec<&Value> = children(node).collect();
            let children = kids
                .iter()
                .enumerate()
                .map(|(at, child)| match compile(dom, child) {
                    Skel::Slot { .. } => Skel::Slot { text: text_slot(tag, &kids, at) },
                    other => other,
                })
                .collect();
            Skel::Element { tag: dom.name(tag), written: shared, attrs, parts, children }
        }
        _ => Skel::Slot { text: false },
    }
}

/// A template's slot, in its parts' order: an element whose attributes include parts (its
/// attributes, `None` where each part goes), or the placeholder where a child goes.
enum Slot<'a> {
    Attrs(NodeId, &'a [Option<Vec<Value>>]),
    /// The placeholder, and whether it is a text node (`Skel::Slot`).
    Child(NodeId, bool),
}

/// A copy of template `id`'s skeleton with a row's parts put in: the skeleton built quietly here
/// and copied on the page at once (a CLONE op, its markup sent the first time: TEMPLATE), then each
/// slot filled in its parts' order, an element's attribute parts as `element` sets and binds them,
/// a child built where its placeholder was.
pub(super) fn instantiate(
    id: usize,
    template: &Template,
    parts: &[Value],
    owner: Option<u64>,
    scope: &Scope,
) -> NodeId {
    let mut slots = Vec::with_capacity(template.slots);
    let root = with(|engine| {
        if engine.dom.records() && !engine.dom.template_sent(id) {
            engine.dom.template_op(id, &template.html);
        }
        let mut nodes = Vec::with_capacity(template.nodes);
        let root = engine.dom.quietly(|dom| skeletal(dom, &template.root, &mut nodes, &mut slots));
        engine.dom.clone_op(id, &nodes);
        root
    });
    let mut at = 0;
    for slot in slots {
        match slot {
            Slot::Attrs(element, attrs) => {
                let (mut all, mut own) = (Vec::new(), Vec::new());
                for attr in attrs {
                    match attr {
                        Some(written) => all.push(written),
                        None => {
                            if let Some(part) = parts.get(at).and_then(Value::as_array) {
                                let (kind, name) = (text_at(part, 0), text_at(part, 1));
                                // A part's name markup can't have (D-079) is left out, as `element`
                                // leaves it out.
                                if names::named_kind(kind) && !names::plain_attribute(name) {
                                    with(|engine| {
                                        let what = format!(
                                            "{name} on <{}>",
                                            engine.dom.tag(element).unwrap_or("")
                                        );
                                        engine.warn_once(
                                            &format!("d079 {what}"),
                                            &names::refusal(&what),
                                        );
                                        if kind.len() == 2 {
                                            engine.release_kept(
                                                part.get(2).and_then(Value::as_u64).unwrap_or(0),
                                            );
                                        }
                                    });
                                } else {
                                    all.push(part);
                                    own.push(part);
                                }
                            }
                            at += 1;
                        }
                    }
                }
                fill(element, &all, &own, owner, scope);
            }
            Slot::Child(placeholder, text) => {
                let part = parts.get(at).unwrap_or(&Value::Null);
                at += 1;
                // Text alone in a text slot fills the slot's node; anything else takes its place.
                let built = build_in(part, owner, scope, text.then_some(placeholder));
                if built != placeholder {
                    with(|engine| {
                        engine.dom.replace(placeholder, built);
                        engine.dom.let_go(vec![placeholder]);
                    });
                }
            }
        }
    }
    root.unwrap_or_else(|| with(|engine| engine.dom.fragment()))
}

/// A skeleton's nodes, made (quietly): an element with the attributes written in the file, the
/// text written in the file (but empty text, which markup can't hold), and a placeholder where
/// each other child goes (a comment, or a text of one space: `Skel::Slot`); each node in document
/// order (`nodes`), each slot in its parts' order (`slots`).
fn skeletal<'a>(
    dom: &mut Dom,
    node: &'a Skel,
    nodes: &mut Vec<NodeId>,
    slots: &mut Vec<Slot<'a>>,
) -> Option<NodeId> {
    match node {
        Skel::Text(text) => {
            if text.is_empty() {
                return None;
            }
            let made = dom.text(text);
            nodes.push(made);
            Some(made)
        }
        Skel::Element { tag, written, attrs, parts, children } => {
            let element = dom.element_named(tag);
            nodes.push(element);
            dom.reserve_attrs(element, written.len());
            for (name, value) in written {
                dom.set_shared_attr(element, name, value);
            }
            if *parts {
                slots.push(Slot::Attrs(element, attrs));
            }
            for child in children {
                if let Some(made) = skeletal(dom, child, nodes, slots) {
                    dom.append(element, made);
                }
            }
            Some(element)
        }
        Skel::Slot { text } => {
            let placeholder = if *text { dom.text(SLOT_TEXT) } else { dom.comment("") };
            nodes.push(placeholder);
            slots.push(Slot::Child(placeholder, *text));
            Some(placeholder)
        }
    }
}

/// A skeleton as markup, for the page's copy (TEMPLATE): what `skeletal` makes, node for node.
pub(super) fn template_html(node: &Value, out: &mut String) {
    match node.get("t").and_then(Value::as_str) {
        Some("s") => html::escape(node.get("v").and_then(Value::as_str).unwrap_or(""), out),
        Some("e") => {
            let tag = node.get("tag").and_then(Value::as_str).unwrap_or("div");
            let written: Vec<&Vec<Value>> = node
                .get("a")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .filter_map(Value::as_array)
                .filter(|attr| attr.first().and_then(Value::as_str) != Some("?"))
                .collect();
            let field = |attr: &Vec<Value>, at: usize| {
                attr.get(at).and_then(Value::as_str).unwrap_or("").to_string()
            };
            out.push('<');
            out.push_str(tag);
            let classes: Vec<String> = written
                .iter()
                .filter(|attr| field(attr, 1) == "class")
                .map(|attr| field(attr, 2))
                .collect();
            if !classes.is_empty() {
                out.push_str(" class=\"");
                html::escape(&classes.join(" "), out);
                out.push('"');
            }
            for attr in &written {
                let name = field(attr, 1);
                if name != "class" {
                    out.push(' ');
                    out.push_str(&name);
                    out.push_str("=\"");
                    html::escape(&field(attr, 2), out);
                    out.push('"');
                }
            }
            out.push('>');
            if matches!(
                tag,
                "area"
                    | "base"
                    | "br"
                    | "col"
                    | "embed"
                    | "hr"
                    | "img"
                    | "input"
                    | "link"
                    | "meta"
                    | "source"
                    | "track"
                    | "wbr"
            ) {
                return;
            }
            let kids: Vec<&Value> = children(node).collect();
            for (at, child) in kids.iter().enumerate() {
                match child.get("t").and_then(Value::as_str) {
                    Some("s" | "e") => template_html(child, out),
                    _ if text_slot(tag, &kids, at) => out.push_str(SLOT_TEXT),
                    _ => template_html(child, out),
                }
            }
            out.push_str("</");
            out.push_str(tag);
            out.push('>');
        }
        _ => out.push_str("<!---->"),
    }
}

/// A template's state, by its site (D-084): its id times two, plus one
/// once its skeleton is here. Ids start at 1: 0 says "no template".
pub fn template(site: String) -> u32 {
    if !TEMPLATES {
        return 0;
    }
    with(|engine| {
        let next = engine.templates.len();
        let id = *engine.template_ids.entry(site).or_insert(next);
        if id == engine.templates.len() {
            engine.templates.push(None);
        }
        if engine.templates_refused {
            return 0;
        }
        (id * 2 + usize::from(engine.templates[id].is_some())) as u32
    })
}

/// Templates refused from now on (which its tests set): a
/// row is built node by node, as `element` builds one, so the two can be compared.
pub fn refuse_templates() {
    with(|engine| engine.templates_refused = true);
}
