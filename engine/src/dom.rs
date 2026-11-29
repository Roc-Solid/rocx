//! The engine's own document: what `web/runtime.js` builds in the browser's DOM, built here instead
//! (elements, text, the comments that mark a hole's range, fragments), so the engine can follow the
//! browser's step by step. A phone never sees it: rocx-native's `native.rs` turns it into native
//! views after each flush. The browser's DOM backend applies its ops (`ops`), and the server writes
//! it as HTML.
//!
//! So that the server's HTML and the browser's hydration build on it, it says what the server
//! writes (spike/one-engine/REPORT.md, "The server"):
//!
//! - **Each comment's label** (`Label`): a range opens with `x` (a live text hole), `html` or `list`
//!   (a markup hole), `show`, `for` (its `row`s, or its `fallback`), `loading`, `errored`
//!   (`errored:failed` while its fallback shows) or `nohydration` (`nohydration:read`), and closes
//!   with `/` and the same (`/errored` for both of its). A static hole or `<Show>` (D-052: its run read
//!   and made nothing that changes) has none: its comments are the engine's own, labelled `""`, as
//!   are those inside RCDATA (`<title>`, `<textarea>`), which the server doesn't write.
//! - **Attributes in the markup's order** (`attributes`, `Order`): the class first (its parts in the
//!   markup's order: written, computed, `class:name`s), then the markup's attributes as it lists them
//!   (a flag bare), then any added since, then the style (its parts in the markup's order, `; `
//!   between). The engine's own storage appends a computed attribute after the written ones; the
//!   order is kept beside it for an element that needs it.

use crate::fx::HashSet;
use crate::prelude::*;

pub type NodeId = usize;

/// What a comment says (`<!--show-->`): a range's opening or closing label, or `""`, a marker of the
/// engine's own that the server never writes and hydration passes over.
pub type Label = &'static str;

/// The label that closes a range opened with `label` (`show` → `/show`, `errored:failed` →
/// `/errored`); `""` for the engine's own.
pub fn closing(label: Label) -> Label {
    match label.split(':').next().unwrap_or("") {
        "x" => "/x",
        "html" => "/html",
        "list" => "/list",
        "show" => "/show",
        "for" => "/for",
        "row" => "/row",
        "fallback" => "/fallback",
        "loading" => "/loading",
        "errored" => "/errored",
        "nohydration" => "/nohydration",
        _ => "",
    }
}

#[derive(Debug)]
pub enum Kind {
    /// Its tag and its attributes' names are shared (`Dom::name`), and a template's written values
    /// are its skeleton's: an element made, or a copy of a template, allocates no text of its own.
    /// `order`: the markup's order of its attributes, class and style, where its storage's isn't
    /// (one with computed attributes, flags, or class or style parts: `Dom::set_order`).
    Element { tag: Rc<str>, attrs: Vec<(Rc<str>, Rc<str>)>, styles: Vec<(String, String)>, order: Option<Box<Order>> },
    Text(String),
    /// A range's marker, and what the server writes in it (`<!--x-->`: `Label`).
    Comment(Label),
    /// A detached list of nodes, which moves its children where it is put (`DocumentFragment`).
    Fragment,
}

/// An element's attributes as its markup has them, for what writes them as the server does
/// (`Dom::attributes`): its attributes' names in order (a flag's marked: written bare), and its
/// class's and style's parts in order.
#[derive(Debug, Default, Clone)]
pub struct Order {
    pub attrs: Vec<(Rc<str>, bool)>,
    pub classes: Vec<ClassPart>,
    pub styles: Vec<StylePart>,
}

/// A part of an element's class: written (`class="a b"`) or computed (`class={…}`), its text
/// (`name` none), or a `class:name` (`name`, on or off).
#[derive(Debug, Clone)]
pub struct ClassPart {
    pub name: Option<Rc<str>>,
    pub computed: bool,
    pub text: String,
    pub on: bool,
    /// Written even when empty (a computed `class={…}`'s: the server writes it whatever it is).
    pub always: bool,
}

/// A part of an element's style: written or computed text (`style="…"`, `style={…}`), or a
/// `style:name` (its value is the element's `styles`'). `always`: the server writes it even when
/// empty (a `style="…"` or `style={…}`; an own one that may be empty only when it isn't).
#[derive(Debug, Clone)]
pub enum StylePart {
    Whole { computed: bool, text: String, always: bool },
    Named(Rc<str>),
}

/// A node, linked to its parent, its first and last child and its siblings: a child is put in,
/// taken out or moved in constant time, as the DOM's are, however many its parent has (a table of
/// 10,000 rows).
#[derive(Debug)]
pub struct Node {
    pub kind: Kind,
    pub parent: Option<NodeId>,
    first: Option<NodeId>,
    last: Option<NodeId>,
    prev: Option<NodeId>,
    next: Option<NodeId>,
    /// Let go of (`free`): its id is used again once the next render is over (`recycle`).
    gone: bool,
    /// The document's `version` when the node itself last changed (its attributes, its children,
    /// its text), and when anything in it did: a phone's render projects again only what changed
    /// since the last (native.rs, D-137).
    pub changed: u64,
    pub inside: u64,
}

/// The nodes between two comments: what a markup or list hole, a <Show>, a <For>, a row or a
/// boundary shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Range {
    pub start: NodeId,
    pub end: NodeId,
}

pub struct Dom {
    pub nodes: Vec<Node>,
    /// What the app's markup goes in: the screen.
    pub root: NodeId,
    /// Whether changes are recorded as ops (`ops`): a front end that applies them to a DOM of its
    /// own (the browser's, `Platform::ops`) has them; a phone reads the document itself.
    pub recording: bool,
    /// While `recording`: every change since the last flush, as ops for the page's JavaScript to
    /// make on its own DOM (`web.rs`):
    ///
    /// ```text
    /// 1 ELEMENT id tag   2 TEXT id data   3 COMMENT id label   4 FRAGMENT id
    /// 5 INSERT parent node before (u32::MAX: last)   6 DETACH node   7 SET_TEXT node data
    /// 8 ATTR node name value   9 REMOVE_ATTR node name   10 STYLE node name value ("": none)
    /// ```
    ///
    /// Ids are u32 little-endian; a string is its length in UTF-16 units (u32), its UTF-8 bytes in
    /// `texts`, in the ops' order, for the page to decode at once. 11 FREE node: the node is gone
    /// for good (its id may name another node in a later batch). 16 REMADE start: what a markup
    /// hole's range (opened by `start`) shows was made anew, for the page's observer alone.
    pub ops: Vec<u8>,
    pub texts: Vec<u8>,
    /// Nodes let go of since the last render, and the ids free to use again.
    freed: Vec<NodeId>,
    spare: Vec<NodeId>,
    /// While set (`quietly`), changes make no ops: what a CLONE op makes on the page at once.
    quiet: bool,
    /// The templates the page has been sent (TEMPLATE ops), by id.
    sent: Vec<bool>,
    /// Tags and attribute names, each kept once (`name`).
    names: HashSet<Rc<str>>,
    /// One more each time the document changes: a phone's render with nothing changed since the
    /// last is skipped (native.rs, D-137).
    pub version: u64,
}

impl Dom {
    pub fn new(recording: bool) -> Dom {
        let mut dom = Dom { nodes: Vec::new(), root: 0, recording, ops: Vec::new(), texts: Vec::new(), freed: Vec::new(), spare: Vec::new(), quiet: false, sent: Vec::new(), names: HashSet::default(), version: 0 };
        dom.root = dom.element("rocx-root");
        dom
    }

    fn add(&mut self, kind: Kind) -> NodeId {
        self.version += 1;
        let node = Node { kind: Kind::Comment(""), parent: None, first: None, last: None, prev: None, next: None, gone: false, changed: self.version, inside: self.version };
        let id = match self.spare.pop() {
            Some(id) => {
                self.nodes[id] = node;
                id
            }
            None => {
                self.nodes.push(node);
                self.nodes.len() - 1
            }
        };
        if self.recording {
            let id = id as u32;
            match &kind {
                Kind::Element { tag, .. } => self.op(1, &[id], &[tag]),
                Kind::Text(data) => self.op(2, &[id], &[data]),
                Kind::Comment(label) => self.op(3, &[id], &[label]),
                Kind::Fragment => self.op(4, &[id], &[]),
            }
        }
        self.nodes[id].kind = kind;
        id
    }

    /// A range's nodes and everything inside them, taken off the page and let go of for good (a
    /// list's row gone, its computations disposed): the nodes it held; their ids are used again
    /// after the next render, so a render never sees an id name two nodes.
    pub fn free_range(&mut self, range: Range) -> Vec<NodeId> {
        let mut nodes = vec![range.start];
        nodes.extend(self.inside(range));
        nodes.push(range.end);
        for &node in &nodes {
            self.detach(node);
        }
        self.let_go(nodes)
    }

    /// Everything between a range's comments taken off the page at once (15 CLEAR start end) and
    /// let go of for good: a list whose rows all went.
    pub fn free_inside(&mut self, range: Range) -> Vec<NodeId> {
        let nodes = self.inside(range);
        if nodes.is_empty() {
            return nodes;
        }
        self.op(15, &[range.start as u32, range.end as u32], &[]);
        for &node in &nodes {
            self.unlink(node);
        }
        self.let_go(nodes)
    }

    /// Detached nodes and everything inside them let go of for good (`free_range`).
    pub fn let_go(&mut self, mut nodes: Vec<NodeId>) -> Vec<NodeId> {
        self.version += 1;
        let mut gone = Vec::new();
        while let Some(node) = nodes.pop() {
            if self.nodes[node].gone {
                continue;
            }
            nodes.extend(self.children(node));
            self.nodes[node].gone = true;
            self.nodes[node].parent = None;
            self.nodes[node].first = None;
            self.nodes[node].last = None;
            self.nodes[node].prev = None;
            self.nodes[node].next = None;
            self.nodes[node].kind = Kind::Comment("");
            self.op(11, &[node as u32], &[]);
            self.freed.push(node);
            gone.push(node);
        }
        gone
    }

    /// Runs `f` with no ops made: the page makes what it changes another way (a CLONE op).
    pub fn quietly<R>(&mut self, f: impl FnOnce(&mut Dom) -> R) -> R {
        let was = core::mem::replace(&mut self.quiet, true);
        let answer = f(self);
        self.quiet = was;
        answer
    }

    /// Whether the page has template `id` (a TEMPLATE op), saying it has from now on.
    pub fn template_sent(&mut self, id: usize) -> bool {
        if self.sent.len() <= id {
            self.sent.resize(id + 1, false);
        }
        core::mem::replace(&mut self.sent[id], true)
    }

    /// 16 REMADE start: what the range `start` opens shows was made anew (a markup hole run again),
    /// which the page tells its observer of as runtime.js told it (a patch of its parent).
    pub fn remade_op(&mut self, start: NodeId) {
        self.op(16, &[start as u32], &[]);
    }

    /// 12 TEMPLATE id html: a template's skeleton, as markup, for the page to copy.
    pub fn template_op(&mut self, id: usize, html: &str) {
        self.op(12, &[id as u32], &[html]);
    }

    /// 13 CLONE template count ids…: a copy of a template's skeleton, its nodes (in document order,
    /// its root first) these, made quietly here.
    pub fn clone_op(&mut self, template: usize, nodes: &[NodeId]) {
        if !self.recording || self.quiet {
            return;
        }
        self.ops.push(13);
        self.ops.extend_from_slice(&(template as u32).to_le_bytes());
        self.ops.extend_from_slice(&(nodes.len() as u32).to_le_bytes());
        for &node in nodes {
            self.ops.extend_from_slice(&(node as u32).to_le_bytes());
        }
    }

    /// `old` replaced by `node` (a fragment: its children) where it is, and taken off the page: 14
    /// REPLACE old node.
    pub fn replace(&mut self, old: NodeId, node: NodeId) {
        let Some(parent) = self.nodes[old].parent else { return };
        self.op(14, &[old as u32, node as u32], &[]);
        self.quietly(|dom| {
            dom.insert_before(parent, node, Some(old));
            dom.unlink(old);
        });
    }

    /// The render after nodes were let go of is over: their ids may be used again.
    pub fn recycle(&mut self) {
        self.spare.append(&mut self.freed);
    }

    /// An op for the browser's DOM (`ops`): its code, its ids, its strings.
    fn op(&mut self, code: u8, ids: &[u32], texts: &[&str]) {
        if !self.recording || self.quiet {
            return;
        }
        self.ops.push(code);
        for id in ids {
            self.ops.extend_from_slice(&id.to_le_bytes());
        }
        for text in texts {
            let units = if text.is_ascii() { text.len() } else { text.encode_utf16().count() };
            self.ops.extend_from_slice(&(units as u32).to_le_bytes());
            self.texts.extend_from_slice(text.as_bytes());
        }
    }

    /// A node changed (its attributes, its children, its text, what the phone says of it: its
    /// focus, what a field holds): it, and everything above it, is projected again.
    pub fn touch(&mut self, node: NodeId) {
        self.version += 1;
        let version = self.version;
        self.nodes[node].changed = version;
        let mut at = Some(node);
        while let Some(up) = at {
            if self.nodes[up].inside == version {
                break;
            }
            self.nodes[up].inside = version;
            at = self.nodes[up].parent;
        }
    }

    pub fn element(&mut self, tag: &str) -> NodeId {
        let tag = self.name(tag);
        self.add(Kind::Element { tag, attrs: Vec::new(), styles: Vec::new(), order: None })
    }

    /// A tag or an attribute's name, kept once: the same text, shared.
    pub fn name(&mut self, text: &str) -> Rc<str> {
        if let Some(name) = self.names.get(text) {
            return name.clone();
        }
        let name: Rc<str> = Rc::from(text);
        self.names.insert(name.clone());
        name
    }

    pub fn text(&mut self, data: &str) -> NodeId {
        self.add(Kind::Text(data.to_string()))
    }

    pub fn comment(&mut self, label: Label) -> NodeId {
        self.add(Kind::Comment(label))
    }

    /// What a comment says (none for another node).
    pub fn label(&self, node: NodeId) -> Option<Label> {
        match self.nodes[node].kind {
            Kind::Comment(label) => Some(label),
            _ => None,
        }
    }

    /// A range's comments say `label` from now on (`errored` → `errored:failed`; a static `<Show>`'s
    /// the engine's own, `""`).
    pub fn relabel(&mut self, range: Range, label: Label) {
        if let Kind::Comment(at) = &mut self.nodes[range.start].kind {
            *at = label;
        }
        if let Kind::Comment(at) = &mut self.nodes[range.end].kind {
            *at = closing(label);
        }
        // The browser's comments say it too (7 SET_TEXT on a comment sets its data).
        self.op(7, &[range.start as u32], &[label]);
        self.op(7, &[range.end as u32], &[closing(label)]);
    }

    pub fn fragment(&mut self) -> NodeId {
        self.add(Kind::Fragment)
    }

    pub fn is_fragment(&self, node: NodeId) -> bool {
        matches!(self.nodes[node].kind, Kind::Fragment)
    }

    pub fn tag(&self, node: NodeId) -> Option<&str> {
        match &self.nodes[node].kind {
            Kind::Element { tag, .. } => Some(&**tag),
            _ => None,
        }
    }

    /// Takes a node out of its parent, if it has one.
    pub fn detach(&mut self, node: NodeId) {
        if self.nodes[node].parent.is_some() {
            self.op(6, &[node as u32], &[]);
        }
        self.unlink(node);
    }

    /// The same, said to no one: the node is put somewhere else at once (`insert_before`).
    fn unlink(&mut self, node: NodeId) {
        if let Some(parent) = self.nodes[node].parent {
            self.touch(parent);
        }
        let Some(parent) = self.nodes[node].parent.take() else { return };
        let (prev, next) = (self.nodes[node].prev.take(), self.nodes[node].next.take());
        match prev {
            Some(prev) => self.nodes[prev].next = next,
            None => self.nodes[parent].first = next,
        }
        match next {
            Some(next) => self.nodes[next].prev = prev,
            None => self.nodes[parent].last = prev,
        }
    }

    /// A node's children, first to last.
    pub fn children(&self, node: NodeId) -> Children<'_> {
        Children { dom: self, at: self.nodes[node].first }
    }

    pub fn first_child(&self, node: NodeId) -> Option<NodeId> {
        self.nodes[node].first
    }

    pub fn last_child(&self, node: NodeId) -> Option<NodeId> {
        self.nodes[node].last
    }

    pub fn previous_sibling(&self, node: NodeId) -> Option<NodeId> {
        self.nodes[node].prev
    }

    /// Puts comments around `node`, where it is: a range that holds it (a D-070 hole whose text
    /// turned into markup), labelled `label`.
    pub fn wrap_in_range(&mut self, node: NodeId, label: Label) -> Range {
        let (start, end) = (self.comment(label), self.comment(closing(label)));
        if let Some(parent) = self.nodes[node].parent {
            let after = self.next_sibling(node);
            self.insert_before(parent, start, Some(node));
            self.insert_before(parent, end, after);
        }
        Range { start, end }
    }

    /// Puts `node` in `parent` before `before` (last with none). A fragment moves its children
    /// there, and is left empty.
    pub fn insert_before(&mut self, parent: NodeId, node: NodeId, before: Option<NodeId>) {
        self.touch(parent);
        if self.is_fragment(node) {
            while let Some(child) = self.nodes[node].first {
                self.unlink(child);
                self.insert_before(parent, child, before);
            }
            return;
        }
        self.unlink(node);
        // A `before` that isn't `parent`'s child puts the node last, as it always has here.
        let before = before.filter(|&before| self.nodes[before].parent == Some(parent));
        self.op(5, &[parent as u32, node as u32, before.map_or(u32::MAX, |before| before as u32)], &[]);
        let prev = match before {
            Some(before) => self.nodes[before].prev,
            None => self.nodes[parent].last,
        };
        self.nodes[node].parent = Some(parent);
        self.nodes[node].prev = prev;
        self.nodes[node].next = before;
        match prev {
            Some(prev) => self.nodes[prev].next = Some(node),
            None => self.nodes[parent].first = Some(node),
        }
        match before {
            Some(before) => self.nodes[before].prev = Some(node),
            None => self.nodes[parent].last = Some(node),
        }
    }

    pub fn append(&mut self, parent: NodeId, node: NodeId) {
        self.insert_before(parent, node, None);
    }

    pub fn next_sibling(&self, node: NodeId) -> Option<NodeId> {
        self.nodes[node].next
    }

    /// A range of its own, in a fragment (`makeRange`), labelled `label`: the fragment, to put it
    /// where it goes.
    pub fn make_range(&mut self, label: Label) -> (Range, NodeId) {
        let fragment = self.fragment();
        let (start, end) = (self.comment(label), self.comment(closing(label)));
        self.append(fragment, start);
        self.append(fragment, end);
        (Range { start, end }, fragment)
    }

    /// The nodes strictly between a range's comments.
    pub fn inside(&self, range: Range) -> Vec<NodeId> {
        let mut out = Vec::new();
        let mut at = self.next_sibling(range.start);
        while let Some(node) = at {
            if node == range.end {
                break;
            }
            out.push(node);
            at = self.next_sibling(node);
        }
        out
    }

    /// What a range shows, replaced with `content` (a node or a fragment), as `replaceRange`.
    pub fn replace_range(&mut self, range: Range, content: NodeId) {
        for node in self.inside(range) {
            self.detach(node);
        }
        match self.nodes[range.end].parent {
            Some(parent) => self.insert_before(parent, content, Some(range.end)),
            None => {}
        }
    }

    /// A range and what it shows, moved into a fragment (`collectRange`).
    pub fn collect_range(&mut self, range: Range) -> NodeId {
        let fragment = self.fragment();
        let mut nodes = vec![range.start];
        nodes.extend(self.inside(range));
        nodes.push(range.end);
        for node in nodes {
            self.append(fragment, node);
        }
        fragment
    }

    /// A range and what it shows, moved before `before` in `parent`, node by node.
    pub fn move_range(&mut self, range: Range, parent: NodeId, before: Option<NodeId>) {
        let mut at = Some(range.start);
        while let Some(node) = at {
            let next = self.nodes[node].next;
            self.insert_before(parent, node, before);
            if node == range.end {
                break;
            }
            at = next;
        }
    }

    /// A range and what it shows, taken off the page (`removeRange`).
    pub fn remove_range(&mut self, range: Range) {
        let mut nodes = vec![range.start];
        nodes.extend(self.inside(range));
        nodes.push(range.end);
        for node in nodes {
            self.detach(node);
        }
    }

    pub fn set_text(&mut self, node: NodeId, data: &str) {
        self.touch(node);
        self.op(7, &[node as u32], &[data]);
        if let Kind::Text(text) = &mut self.nodes[node].kind {
            text.clear();
            text.push_str(data);
        }
    }

    pub fn text_of(&self, node: NodeId) -> &str {
        match &self.nodes[node].kind {
            Kind::Text(text) => text,
            _ => "",
        }
    }

    pub fn attr(&self, node: NodeId, name: &str) -> Option<&str> {
        match &self.nodes[node].kind {
            Kind::Element { attrs, .. } => attrs.iter().find(|(named, _)| &**named == name).map(|(_, value)| &**value),
            _ => None,
        }
    }

    pub fn set_attr(&mut self, node: NodeId, name: &str, value: &str) {
        self.touch(node);
        self.op(8, &[node as u32], &[name, value]);
        if let Kind::Element { attrs, .. } = &mut self.nodes[node].kind
            && let Some(entry) = attrs.iter_mut().find(|(named, _)| &**named == name)
        {
            entry.1 = Rc::from(value);
            return;
        }
        let name = self.name(name);
        if let Kind::Element { attrs, .. } = &mut self.nodes[node].kind {
            attrs.push((name, Rc::from(value)));
        }
    }

    /// An attribute whose name and value are shared already (a template's written one).
    pub fn set_shared_attr(&mut self, node: NodeId, name: &Rc<str>, value: &Rc<str>) {
        self.touch(node);
        self.op(8, &[node as u32], &[name, value]);
        if let Kind::Element { attrs, .. } = &mut self.nodes[node].kind {
            match attrs.iter_mut().find(|(named, _)| named == name) {
                Some(entry) => entry.1 = value.clone(),
                None => attrs.push((name.clone(), value.clone())),
            }
        }
    }

    pub fn remove_attr(&mut self, node: NodeId, name: &str) {
        self.touch(node);
        self.op(9, &[node as u32], &[name]);
        if let Kind::Element { attrs, .. } = &mut self.nodes[node].kind {
            attrs.retain(|(named, _)| &**named != name);
        }
    }

    pub fn has_class(&self, node: NodeId, name: &str) -> bool {
        self.attr(node, "class").is_some_and(|classes| classes.split_whitespace().any(|class| class == name))
    }

    pub fn toggle_class(&mut self, node: NodeId, name: &str, on: bool) {
        // A `class:name` of the markup's: its part on or off, the class written in the markup's order.
        let part = self.order_mut(node).and_then(|order| order.classes.iter_mut().find(|part| part.name.as_deref() == Some(name)));
        if let Some(part) = part {
            if part.on == on {
                return;
            }
            part.on = on;
            self.compose_class(node);
            return;
        }
        let mut classes: Vec<String> = self.attr(node, "class").unwrap_or("").split_whitespace().map(str::to_string).collect();
        let has = classes.iter().any(|class| class == name);
        if on && !has {
            classes.push(name.to_string());
        } else if !on && has {
            classes.retain(|class| class != name);
        } else {
            return;
        }
        self.set_attr(node, "class", &classes.join(" "));
    }

    pub fn style(&self, node: NodeId, name: &str) -> &str {
        match &self.nodes[node].kind {
            Kind::Element { styles, .. } => styles.iter().find(|(named, _)| named == name).map(|(_, value)| value.as_str()).unwrap_or(""),
            _ => "",
        }
    }

    pub fn set_style(&mut self, node: NodeId, name: &str, value: &str) {
        self.touch(node);
        self.op(10, &[node as u32], &[name, value]);
        if let Kind::Element { styles, .. } = &mut self.nodes[node].kind {
            // Where it was, if it was: a changed style keeps its place (the server writes the
            // markup's order, `Order::styles`).
            match styles.iter().position(|(named, _)| named == name) {
                Some(at) if value.is_empty() => {
                    styles.remove(at);
                }
                Some(at) => styles[at].1 = value.to_string(),
                None if !value.is_empty() => styles.push((name.to_string(), value.to_string())),
                None => {}
            }
        }
    }

    // ---- The markup's order (`Order`) ----

    /// The markup's order of an element's attributes, class and style (`fill`'s), and its class
    /// written from its parts.
    pub fn set_order(&mut self, node: NodeId, order: Order) {
        let composes = !order.classes.is_empty();
        if let Kind::Element { order: slot, .. } = &mut self.nodes[node].kind {
            *slot = Some(Box::new(order));
        }
        if composes {
            self.compose_class(node);
        }
    }

    pub fn order(&self, node: NodeId) -> Option<&Order> {
        match &self.nodes[node].kind {
            Kind::Element { order, .. } => order.as_deref(),
            _ => None,
        }
    }

    fn order_mut(&mut self, node: NodeId) -> Option<&mut Order> {
        match &mut self.nodes[node].kind {
            Kind::Element { order, .. } => order.as_deref_mut(),
            _ => None,
        }
    }

    /// A computed `class={…}`'s text now (`always`: written even empty); whether the element has
    /// such a part (else the caller keeps its class itself).
    pub fn set_class_part(&mut self, node: NodeId, text: &str) -> bool {
        let Some(part) = self.order_mut(node).and_then(|order| order.classes.iter_mut().find(|part| part.name.is_none() && part.computed)) else { return false };
        if part.text == text && part.on == (part.always || !text.is_empty()) {
            return true;
        }
        let was = core::mem::replace(&mut part.text, text.to_string());
        part.on = part.always || !text.is_empty();
        self.compose_class_without(node, &was);
        true
    }

    /// A computed `style={…}`'s text now, for the style the server writes (`style_text`).
    pub fn set_style_part(&mut self, node: NodeId, text: &str) {
        if let Some(StylePart::Whole { text: at, .. }) = self.order_mut(node).and_then(|order| order.styles.iter_mut().find(|part| matches!(part, StylePart::Whole { computed: true, .. }))) {
            at.clear();
            at.push_str(text);
        }
    }

    /// The class from its parts, in the markup's order (each part's text as written, a space
    /// between), then any name added another way (a page's script's) as it is; none when nothing is.
    fn compose_class(&mut self, node: NodeId) {
        self.compose_class_without(node, "");
    }

    /// The same, the names of `was` (a computed part's text before it changed) not counted as
    /// added another way.
    fn compose_class_without(&mut self, node: NodeId, was: &str) {
        let Some(order) = self.order(node) else { return };
        let shown: Vec<&str> = order.classes.iter().filter(|part| part.on).map(|part| part.text.as_str()).collect();
        let any = !shown.is_empty();
        let mut whole = shown.join(" ");
        let known = |name: &str| was.split_whitespace().any(|each| each == name) || order.classes.iter().any(|part| part.text.split_whitespace().any(|each| each == name));
        let foreign: Vec<String> = self.attr(node, "class").unwrap_or("").split_whitespace().filter(|name| !known(name)).map(str::to_string).collect();
        for name in &foreign {
            if !whole.is_empty() {
                whole.push(' ');
            }
            whole.push_str(name);
        }
        let now = self.attr(node, "class").map(str::to_string);
        if !any && foreign.is_empty() {
            if now.is_some() {
                self.remove_attr(node, "class");
            }
        } else if now.as_deref() != Some(whole.as_str()) {
            self.set_attr(node, "class", &whole);
        }
    }

    /// The style as the server writes it: its parts in the markup's order (written or computed text
    /// as it is, a `style:name` as `name: value`), then any set another way, `; ` between; "" for
    /// none.
    pub fn style_text(&self, node: NodeId) -> String {
        let Kind::Element { attrs, styles, order, .. } = &self.nodes[node].kind else { return String::new() };
        let mut parts: Vec<String> = Vec::new();
        let mut named: Vec<&str> = Vec::new();
        match order.as_deref() {
            Some(order) if !order.styles.is_empty() => {
                for part in &order.styles {
                    match part {
                        StylePart::Whole { text, .. } if !text.is_empty() => parts.push(text.clone()),
                        StylePart::Whole { .. } => {}
                        StylePart::Named(name) => {
                            named.push(name);
                            if let Some((_, value)) = styles.iter().find(|(each, _)| each == &**name)
                                && !value.is_empty()
                            {
                                parts.push(format!("{name}: {value}"));
                            }
                        }
                    }
                }
            }
            _ => {
                if let Some((_, text)) = attrs.iter().find(|(name, _)| &**name == "style")
                    && !text.is_empty()
                {
                    parts.push(text.to_string());
                }
            }
        }
        for (name, value) in styles {
            if !named.contains(&name.as_str()) && !value.is_empty() {
                parts.push(format!("{name}: {value}"));
            }
        }
        parts.join("; ")
    }

    /// An element's attributes as the server writes them (`Order`): its class first, then the
    /// markup's attributes in its order, then those added since in theirs, then its style (each
    /// with its value: `None` for a flag, written bare). Its values unescaped: escaping is the
    /// writer's.
    /// A new element's attributes, for a DOM backend, in the order the server writes them
    /// (`attributes`: the class first, the markup's order, the style's text last) rather than the
    /// order they were set in (written ones, then computed ones, a style's parts one by one): each
    /// taken off and set again, when the two differ. Nothing when nothing is recorded (a phone).
    pub fn reorder(&mut self, node: NodeId) {
        if !self.recording || self.quiet {
            return;
        }
        let Kind::Element { attrs, styles, order, .. } = &self.nodes[node].kind else { return };
        if order.is_none() {
            return;
        }
        let set: Vec<Rc<str>> = attrs.iter().map(|(name, _)| name.clone()).collect();
        let styled = !styles.is_empty();
        let wanted = self.attributes(node);
        if !styled && wanted.len() == set.len() && wanted.iter().zip(&set).all(|((name, _), each)| name == each) {
            return;
        }
        for name in set.iter().map(|name| &**name).chain(styled.then_some("style")) {
            self.op(9, &[node as u32], &[name]);
        }
        for (name, value) in &wanted {
            self.op(8, &[node as u32], &[name, value.as_deref().unwrap_or("")]);
        }
    }

    pub fn attributes(&self, node: NodeId) -> Vec<(Rc<str>, Option<String>)> {
        let Kind::Element { attrs, order, .. } = &self.nodes[node].kind else { return Vec::new() };
        let mut out: Vec<(Rc<str>, Option<String>)> = Vec::new();
        if let Some((name, value)) = attrs.iter().find(|(name, _)| &**name == "class") {
            out.push((name.clone(), Some(value.to_string())));
        }
        let plain = |name: &str| name != "class" && name != "style";
        let listed = order.as_deref().map(|order| order.attrs.as_slice()).unwrap_or(&[]);
        for (name, flag) in listed {
            if !plain(name) {
                continue;
            }
            if let Some((_, value)) = attrs.iter().find(|(each, _)| each == name) {
                out.push((name.clone(), if *flag { None } else { Some(value.to_string()) }));
            }
        }
        for (name, value) in attrs {
            if plain(name) && !listed.iter().any(|(each, _)| each == name) {
                out.push((name.clone(), Some(value.to_string())));
            }
        }
        let style = self.style_text(node);
        if !style.is_empty() {
            out.push((self.names.get("style").cloned().unwrap_or_else(|| Rc::from("style")), Some(style)));
        }
        out
    }

    /// Whether `node` is on the screen: inside the root.
    /// Whether a node was let go of (`let_go`): its id names nothing until it is used again.
    pub fn is_gone(&self, node: NodeId) -> bool {
        self.nodes.get(node).is_none_or(|each| each.gone)
    }

    pub fn connected(&self, node: NodeId) -> bool {
        let mut at = Some(node);
        while let Some(node) = at {
            if node == self.root {
                return true;
            }
            at = self.nodes[node].parent;
        }
        false
    }
}

/// A node's children, first to last (`Dom::children`).
pub struct Children<'a> {
    dom: &'a Dom,
    at: Option<NodeId>,
}

impl Iterator for Children<'_> {
    type Item = NodeId;

    fn next(&mut self) -> Option<NodeId> {
        let node = self.at?;
        self.at = self.dom.nodes[node].next;
        Some(node)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The document's nodes under `node`, as the server writes them (comments with their labels,
    /// the engine's own left out; attributes as `attributes` says), for the tests.
    fn written(dom: &Dom, node: NodeId, out: &mut String) {
        match &dom.nodes[node].kind {
            Kind::Element { tag, .. } => {
                out.push_str(&format!("<{tag}"));
                for (name, value) in dom.attributes(node) {
                    match value {
                        Some(value) => out.push_str(&format!(" {name}=\"{value}\"")),
                        None => out.push_str(&format!(" {name}")),
                    }
                }
                out.push('>');
                for child in dom.children(node) {
                    written(dom, child, out);
                }
                out.push_str(&format!("</{tag}>"));
            }
            Kind::Text(text) => out.push_str(text),
            Kind::Comment("") => {}
            Kind::Comment(label) => out.push_str(&format!("<!--{label}-->")),
            Kind::Fragment => {
                for child in dom.children(node) {
                    written(dom, child, out);
                }
            }
        }
    }

    #[test]
    fn ranges_are_labelled_as_the_server_writes_them() {
        let mut dom = Dom::new(false);
        let p = dom.element("p");
        let (show, fragment) = dom.make_range("show");
        dom.append(p, fragment);
        let (x, inner) = dom.make_range("x");
        let text = dom.text("3");
        dom.insert_before(inner, text, Some(x.end));
        dom.insert_before(p, inner, Some(show.end));
        let mut out = String::new();
        written(&dom, p, &mut out);
        assert_eq!(out, "<p><!--show--><!--x-->3<!--/x--><!--/show--></p>");
        // A failed boundary, then a static <Show>: relabelled.
        assert_eq!(closing("errored:failed"), "/errored");
        dom.relabel(show, "");
        let mut out = String::new();
        written(&dom, p, &mut out);
        assert_eq!(out, "<p><!--x-->3<!--/x--></p>", "the engine's own comments aren't written");
        assert_eq!(dom.label(x.start), Some("x"));
        assert_eq!(dom.label(text), None);
    }

    #[test]
    fn attributes_come_in_the_markups_order() {
        let mut dom = Dom::new(false);
        let a = dom.element("a");
        // `<a href={…} class:on={…} title="t" class="link" hidden style:color={…} style="margin: 0">`,
        // set as the engine sets them: written ones first, computed ones after.
        let order = Order {
            attrs: vec![(dom.name("href"), false), (dom.name("title"), false), (dom.name("hidden"), true)],
            classes: vec![
                ClassPart { name: Some(dom.name("on")), computed: true, text: "on".into(), on: false, always: false },
                ClassPart { name: None, computed: false, text: "link".into(), on: true, always: true },
            ],
            styles: vec![StylePart::Named(dom.name("color")), StylePart::Whole { computed: false, text: "margin: 0".into(), always: true }],
        };
        dom.set_attr(a, "title", "t");
        dom.set_attr(a, "hidden", "");
        dom.set_attr(a, "style", "margin: 0");
        dom.set_order(a, order);
        dom.set_attr(a, "href", "/x");
        dom.set_style(a, "color", "red");
        dom.toggle_class(a, "on", true);
        let mut out = String::new();
        written(&dom, a, &mut out);
        assert_eq!(out, "<a class=\"on link\" href=\"/x\" title=\"t\" hidden style=\"color: red; margin: 0\"></a>");
        // Off and on again: back in its place, not last; a class a script added stays after.
        dom.toggle_class(a, "on", false);
        assert_eq!(dom.attr(a, "class"), Some("link"));
        let classes = format!("{} added", dom.attr(a, "class").unwrap_or(""));
        dom.set_attr(a, "class", &classes);
        dom.toggle_class(a, "on", true);
        assert_eq!(dom.attr(a, "class"), Some("on link added"));
        // A changed style keeps its place.
        dom.set_style(a, "width", "1px");
        dom.set_style(a, "color", "blue");
        assert_eq!(dom.style_text(a), "color: blue; margin: 0; width: 1px");
    }

    #[test]
    fn a_computed_class_is_its_part() {
        let mut dom = Dom::new(false);
        let div = dom.element("div");
        let order = Order {
            attrs: Vec::new(),
            classes: vec![
                ClassPart { name: Some(dom.name("big")), computed: false, text: "big".into(), on: true, always: false },
                ClassPart { name: None, computed: true, text: String::new(), on: false, always: false },
            ],
            styles: Vec::new(),
        };
        dom.set_order(div, order);
        assert_eq!(dom.attr(div, "class"), Some("big"));
        assert!(dom.set_class_part(div, "tile wide"));
        assert_eq!(dom.attr(div, "class"), Some("big tile wide"));
        dom.toggle_class(div, "big", false);
        assert!(dom.set_class_part(div, ""));
        assert_eq!(dom.attr(div, "class"), None, "nothing on: no class, as the server writes none");
        let bare = dom.element("div");
        assert!(!dom.set_class_part(bare, "x"), "an element with no order keeps its class itself");
    }
}
