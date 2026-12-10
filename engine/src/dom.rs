//! The engine's own document: what the browser's DOM holds, built here instead (elements, text, the
//! comments that mark a hole's range, fragments), so the engine can follow the browser's step by
//! step. A phone never sees it: rocx-native's `native.rs` turns it into native views after each
//! flush. The browser's DOM backend applies its ops (`ops`), and the server writes it as HTML.
//!
//! So that the server's HTML and the browser's hydration build on it, it says what the server
//! writes (spike/one-engine/REPORT.md, "The server"):
//!
//! - **Each comment's label** (`Label`): a range opens with `x` (a live text hole), `html` or `list`
//!   (a markup hole), `show`, `for` (its `row`s, or its `fallback`), `loading`, `errored`
//!   (`errored:failed` while its fallback shows), `nohydration` (`nohydration:read`) or `story` (a
//!   dev build's story's part), and closes with `/` and the same (`/errored` for both of its). A static hole or `<Show>` (D-052: its run read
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
        "story" => "/story",
        _ => "",
    }
}

#[derive(Debug)]
pub enum Kind {
    /// Its tag and its attributes' names are shared (`Dom::name`), and a template's written values
    /// are its skeleton's: an element made, or a copy of a template, allocates no text of its own.
    /// `Extra::order`: the markup's order of its attributes, class and style, where its storage's
    /// isn't (one with computed attributes, flags, or class or style parts: `Dom::set_order`).
    Element {
        tag: Rc<str>,
        attrs: Vec<(Rc<str>, Rc<str>)>,
        /// What few elements have (`Extra`: `style:name`s, the markup's order), apart from the node.
        extra: Option<Box<Extra>>,
    },
    Text(String),
    /// A range's marker, and what the server writes in it (`<!--x-->`: `Label`).
    Comment(Label),
    /// A detached list of nodes, which moves its children where it is put (`DocumentFragment`).
    Fragment,
}

/// What few elements have, apart from the node (`Kind::Element`), so a node stays small: its
/// `style:name`s (`Dom::set_style`), and its markup's order (`Dom::set_order`).
#[derive(Debug, Default)]
pub struct Extra {
    pub styles: Vec<(String, String)>,
    pub order: Option<Order>,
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
///
/// A page has the most of these, so one is kept small: 64 bytes in a browser (the size checked
/// below), which makes a block of them (`Nodes`) one page of the wasm's memory.
#[derive(Debug)]
pub struct Node {
    pub kind: Kind,
    parent: Link,
    first: Link,
    last: Link,
    prev: Link,
    next: Link,
    /// Let go of (`free`): its id is used again once the next render is over (`recycle`).
    gone: bool,
    /// Named by the engine beside the document (a handler, a typed value, a class, a transition,
    /// a key, a drag, a part's range: `Dom::name_node`): what it forgets when the node goes.
    named: bool,
    /// The document's `version` when the node itself last changed (its attributes, its children,
    /// its text), and when anything in it did: a phone's render projects again only what changed
    /// since the last (native.rs, D-137).
    pub changed: u64,
    pub inside: u64,
}

impl Node {
    /// The node it is in, if it is in one.
    #[inline(always)]
    pub fn parent(&self) -> Option<NodeId> {
        self.parent.get()
    }
}

#[cfg(target_pointer_width = "32")]
const _: () = assert!(size_of::<Node>() <= 64);

/// A node's link to another (its parent, a child, a sibling), or none: the other's id in 32 bits
/// (an id is one already wherever it is sent: the page's ops, a phone's views), `u32::MAX` for
/// none, so five links take 20 bytes of a node, not 40 (80 on a 64-bit machine).
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
struct Link(u32);

impl Link {
    const NONE: Link = Link(u32::MAX);

    #[inline(always)]
    fn to(node: NodeId) -> Link {
        debug_assert!(node < u32::MAX as usize);
        Link(node as u32)
    }

    #[inline(always)]
    fn of(node: Option<NodeId>) -> Link {
        node.map_or(Link::NONE, Link::to)
    }

    #[inline(always)]
    fn get(self) -> Option<NodeId> {
        (self != Link::NONE).then_some(self.0 as usize)
    }

    /// What it linked to, linking to nothing from now on.
    #[inline(always)]
    fn take(&mut self) -> Option<NodeId> {
        core::mem::replace(self, Link::NONE).get()
    }
}

/// The document's nodes, by id: in blocks of `BLOCK`, so a page that grows (a table of ten thousand
/// rows) takes a block more at a time, and a full block is never moved. One list of them would
/// double as it grew, holding up to twice what its nodes need, and copy every node each time; in a
/// browser that memory is never given back. The first block grows as a list does until it is
/// full, so a small page (and a server's render, which has a document of its own) takes little;
/// each one after it is allocated whole.
pub struct Nodes {
    blocks: Vec<Vec<Node>>,
    len: usize,
}

/// How many nodes a block holds: 1,024, a page of the wasm's memory at 64 bytes a node.
const BLOCK_BITS: u32 = 10;
const BLOCK: usize = 1 << BLOCK_BITS;

impl Nodes {
    fn new() -> Nodes {
        Nodes { blocks: Vec::new(), len: 0 }
    }

    /// How many ids were given so far (those of nodes gone, until used again, among them).
    pub fn len(&self) -> usize {
        self.len
    }

    pub fn is_empty(&self) -> bool {
        self.len == 0
    }

    #[inline(always)]
    pub fn get(&self, id: NodeId) -> Option<&Node> {
        self.blocks.get(id >> BLOCK_BITS)?.get(id & (BLOCK - 1))
    }

    #[inline(always)]
    pub fn get_mut(&mut self, id: NodeId) -> Option<&mut Node> {
        self.blocks.get_mut(id >> BLOCK_BITS)?.get_mut(id & (BLOCK - 1))
    }

    /// Every node, by id, those gone among them.
    pub fn iter(&self) -> impl Iterator<Item = &Node> {
        self.blocks.iter().flatten()
    }

    fn push(&mut self, node: Node) {
        match self.blocks.last_mut() {
            Some(block) if block.len() < BLOCK => block.push(node),
            // The first block grows as it fills; each one after it is whole from the start.
            last => {
                let mut block = Vec::with_capacity(if last.is_some() { BLOCK } else { 0 });
                block.push(node);
                self.blocks.push(block);
            }
        }
        self.len += 1;
    }
}

impl core::ops::Index<NodeId> for Nodes {
    type Output = Node;

    #[inline(always)]
    fn index(&self, id: NodeId) -> &Node {
        &self.blocks[id >> BLOCK_BITS][id & (BLOCK - 1)]
    }
}

impl core::ops::IndexMut<NodeId> for Nodes {
    #[inline(always)]
    fn index_mut(&mut self, id: NodeId) -> &mut Node {
        &mut self.blocks[id >> BLOCK_BITS][id & (BLOCK - 1)]
    }
}

/// The nodes between two comments: what a markup or list hole, a <Show>, a <For>, a row or a
/// boundary shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Range {
    pub start: NodeId,
    pub end: NodeId,
}

pub struct Dom {
    pub nodes: Nodes,
    /// What the app's markup goes in: the screen.
    pub root: NodeId,
    /// Whether changes are recorded as ops (`ops`): a front end that applies them to a DOM of its
    /// own (the browser's, `Platform::ops`) has them; a phone reads the document itself.
    pub recording: bool,
    /// While `recording`: every change since the last flush, as ops for the page's JavaScript to
    /// make on its own DOM (web/host's `send`, web/engine.js's `applyBatch`):
    ///
    /// ```text
    /// 1 ELEMENT id tag   2 TEXT id data   3 COMMENT id label   4 FRAGMENT id
    /// 5 INSERT parent node before (u32::MAX: last)   6 DETACH node   7 SET_TEXT node data
    /// 8 ATTR node name value   9 REMOVE_ATTR node name   10 STYLE node name value ("": none)
    /// ```
    ///
    /// Ids are u32 little-endian; a string is its length in UTF-16 units (u32), its UTF-8 bytes in
    /// `texts`, in the ops' order, for the page to decode at once. 11 FREE runs (start count)…:
    /// the nodes with these ids are gone for good, each run `count` ids from `start` (their ids may
    /// name other nodes in a later batch); one op, last in a batch, for every node the batch let go
    /// of (`flush_frees`), as the page then only forgets them. 16 REMADE start: what a markup hole's
    /// range (opened by `start`) shows was made anew, for the page's observer alone.
    /// 17 RANGE fragment start end label closing: a fragment holding two comments, a range of its
    /// own (`make_range`), in one op.
    pub ops: Vec<u8>,
    pub texts: Vec<u8>,
    /// Nodes let go of since the last render, and the ids free to use again.
    freed: Vec<NodeId>,
    spare: Vec<NodeId>,
    /// While `recording`: the nodes let go of since the last FREE op, a bit each by id, and the
    /// least and greatest of them (`flush_frees` writes them as runs).
    unsent: Vec<u64>,
    unsent_from: usize,
    unsent_to: usize,
    /// While set (`quietly`), changes make no ops: what a CLONE op makes on the page at once.
    quiet: bool,
    /// The templates the page has been sent (TEMPLATE ops), by id.
    sent: Vec<bool>,
    /// Tags and attribute names, each kept once (`name`).
    names: HashSet<Rc<str>>,
    /// One more each time the document changes: a phone's render with nothing changed since the
    /// last is skipped (native.rs, D-137).
    pub version: u64,
    /// One more each time a front end has shown the document (`recycle`): what was taken off
    /// before the last one is on no screen any more (`let_go_seen`).
    pub renders: u64,
    /// A link's `href` was set or taken off since navigation last marked the links (`nav::mark_links`).
    pub links_changed: bool,
}

impl Dom {
    /// Whether changes are recorded as ops (`recording`): always in a browser's build
    /// (`crate::BROWSER`), so what a phone does instead is left out of it.
    #[inline(always)]
    pub fn records(&self) -> bool {
        crate::BROWSER || self.recording
    }

    pub fn new(recording: bool) -> Dom {
        let mut dom = Dom {
            nodes: Nodes::new(),
            root: 0,
            recording,
            ops: Vec::new(),
            texts: Vec::new(),
            freed: Vec::new(),
            spare: Vec::new(),
            unsent: Vec::new(),
            unsent_from: usize::MAX,
            unsent_to: 0,
            quiet: false,
            sent: Vec::new(),
            names: HashSet::default(),
            version: 0,
            renders: 0,
            links_changed: false,
        };
        dom.root = dom.element("rocx-root");
        dom
    }

    fn add(&mut self, kind: Kind) -> NodeId {
        self.version += 1;
        let node = Node {
            kind: Kind::Comment(""),
            parent: Link::NONE,
            first: Link::NONE,
            last: Link::NONE,
            prev: Link::NONE,
            next: Link::NONE,
            gone: false,
            named: false,
            changed: self.version,
            inside: self.version,
        };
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
        if self.records() {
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

    /// Everything between a range's comments taken off the page at once (15 CLEAR start end), for
    /// good: a list whose rows all went. The page is told now (FREE) and forgets them; the document
    /// keeps them, out of every tree, until the engine lets go of them (`let_go_told`, at an idle
    /// moment): the trees taken off. Nothing is walked but to tell the page their ids.
    pub fn clear_inside(&mut self, range: Range) -> Vec<NodeId> {
        let nodes = self.inside(range);
        if nodes.is_empty() {
            return nodes;
        }
        self.op(15, &[range.start as u32, range.end as u32], &[]);
        let mut stack = nodes.clone();
        while let Some(node) = stack.pop() {
            self.tell_freed(node);
            let mut child = self.nodes[node].first.get();
            while let Some(each) = child {
                child = self.nodes[each].next.get();
                stack.push(each);
            }
        }
        for &node in &nodes {
            let at = &mut self.nodes[node];
            at.parent = Link::NONE;
            at.prev = Link::NONE;
            at.next = Link::NONE;
        }
        self.nodes[range.start].next = Link::to(range.end);
        self.nodes[range.end].prev = Link::to(range.start);
        if let Some(parent) = self.nodes[range.start].parent.get() {
            self.touch(parent);
        }
        nodes
    }

    /// Detached nodes and everything inside them let go of for good (`free_range`): those among them
    /// the engine names beside the document (`name_node`), for it to forget.
    pub fn let_go(&mut self, nodes: Vec<NodeId>) -> Vec<NodeId> {
        self.letting_go(nodes, true)
    }

    /// The same, for trees the page was told are gone already (`clear_inside`).
    pub fn let_go_told(&mut self, nodes: Vec<NodeId>) -> Vec<NodeId> {
        self.letting_go(nodes, false)
    }

    /// The same, for trees the page was told are gone in a batch it has shown since (`clear_inside`
    /// in an earlier flush: `renders` has moved on): their ids may be used again at once, as
    /// `recycle` would let them be after the next render. So a list cleared and made again takes
    /// the ids (and the blocks of nodes) its rows had, not as many again.
    pub fn let_go_seen(&mut self, nodes: Vec<NodeId>) -> Vec<NodeId> {
        let waiting = core::mem::take(&mut self.freed);
        let named = self.letting_go(nodes, false);
        let seen = core::mem::replace(&mut self.freed, waiting);
        self.spare_more(seen);
        named
    }

    fn letting_go(&mut self, mut nodes: Vec<NodeId>, tell: bool) -> Vec<NodeId> {
        self.version += 1;
        let mut named = Vec::new();
        while let Some(node) = nodes.pop() {
            let at = &mut self.nodes[node];
            if at.gone {
                continue;
            }
            let mut child = at.first.get();
            at.gone = true;
            at.parent = Link::NONE;
            at.first = Link::NONE;
            at.last = Link::NONE;
            at.prev = Link::NONE;
            at.next = Link::NONE;
            at.kind = Kind::Comment("");
            if core::mem::take(&mut at.named) {
                named.push(node);
            }
            while let Some(each) = child {
                child = self.nodes[each].next.get();
                nodes.push(each);
            }
            self.freed.push(node);
            if tell {
                self.tell_freed(node);
            }
        }
        named
    }

    /// The engine names `node` beside the document (`Node::named`): `let_go` gives it back.
    pub fn name_node(&mut self, node: NodeId) {
        if let Some(at) = self.nodes.get_mut(node) {
            at.named = true;
        }
    }

    /// The page told a node is gone, at the batch's end (`flush_frees`).
    fn tell_freed(&mut self, node: NodeId) {
        if self.recording {
            let word = node / 64;
            if word >= self.unsent.len() {
                self.unsent.resize((word + 1).max(self.unsent.len() * 2), 0);
            }
            self.unsent[word] |= 1 << (node % 64);
            self.unsent_from = self.unsent_from.min(node);
            self.unsent_to = self.unsent_to.max(node);
        }
    }

    /// 11 FREE: every node let go of since the last one, as runs of ids, in one op: the end of a
    /// batch (the page forgets its nodes; a list of ten thousand rows cleared is one run or a few,
    /// not ten thousand ops). Before any id is used again (`recycle` writes it, if its batch didn't).
    pub fn flush_frees(&mut self) {
        if self.unsent_from > self.unsent_to {
            return;
        }
        let (from, to) = (self.unsent_from / 64, self.unsent_to / 64);
        self.unsent_from = usize::MAX;
        self.unsent_to = 0;
        let mut runs: Vec<u32> = Vec::new();
        let mut open: Option<usize> = None;
        let mut open_end = 0;
        for word in from..=to {
            let mut bits = core::mem::take(&mut self.unsent[word]);
            let base = word * 64;
            // Each word's runs of set bits, joined to the run before when nothing but nodes gone
            // already lies between (the page forgot those: forgetting them again changes nothing),
            // as a fragment's id between two rows' does.
            while bits != 0 {
                let first = bits.trailing_zeros() as usize;
                let ones = (!(bits >> first)).trailing_zeros() as usize;
                let (start, end) = (base + first, base + first + ones);
                match open {
                    Some(_)
                        if start - open_end <= 64
                            && (open_end..start).all(|id| self.nodes[id].gone) => {}
                    Some(at) => {
                        runs.extend_from_slice(&[at as u32, (open_end - at) as u32]);
                        open = Some(start);
                    }
                    None => open = Some(start),
                }
                open_end = end;
                bits = if first + ones >= 64 { 0 } else { bits & !(((1u64 << ones) - 1) << first) };
            }
        }
        if let Some(at) = open {
            runs.extend_from_slice(&[at as u32, (open_end - at) as u32]);
        }
        if !self.recording || runs.is_empty() {
            return;
        }
        self.ops.push(11);
        self.ops.extend_from_slice(&((runs.len() / 2) as u32).to_le_bytes());
        for value in runs {
            self.ops.extend_from_slice(&value.to_le_bytes());
        }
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
    /// which the page tells its observer of (a patch of its parent).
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
        if !self.records() || self.quiet {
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
        let Some(parent) = self.nodes[old].parent.get() else { return };
        self.op(14, &[old as u32, node as u32], &[]);
        self.quietly(|dom| {
            dom.insert_before(parent, node, Some(old));
            dom.unlink(old);
        });
    }

    /// The render after nodes were let go of is over: their ids may be used again (the page told
    /// first: a FREE op its batch didn't have opens the next one).
    pub fn recycle(&mut self) {
        self.renders += 1;
        self.flush_frees();
        let freed = core::mem::take(&mut self.freed);
        self.spare_more(freed);
    }

    /// Ids free to use again, among the spare ones.
    fn spare_more(&mut self, mut ids: Vec<NodeId>) {
        if ids.is_empty() {
            return;
        }
        // The spare ids greatest first, so `add` (taking the last) uses the least: what is made next
        // gets ids in a row, which a FREE op says in a few runs when it goes, and ids stay low, as
        // the page's list of nodes stays short (a list of a thousand rows cleared and made again).
        ids.sort_unstable_by(|a, b| b.cmp(a));
        if self.spare.is_empty() {
            self.spare = ids;
            return;
        }
        let (mut old, mut new) =
            (core::mem::take(&mut self.spare).into_iter().peekable(), ids.into_iter().peekable());
        let mut merged = Vec::with_capacity(old.len() + new.len());
        while let (Some(&a), Some(&b)) = (old.peek(), new.peek()) {
            merged.push(if a > b { old.next() } else { new.next() }.unwrap_or_default());
        }
        merged.extend(old);
        merged.extend(new);
        self.spare = merged;
    }

    /// An op for the browser's DOM (`ops`): its code, its ids, its strings.
    fn op(&mut self, code: u8, ids: &[u32], texts: &[&str]) {
        if !self.records() || self.quiet {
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
        // A browser's page is told each change as an op, and reads no stamp.
        if crate::BROWSER {
            return;
        }
        self.version += 1;
        let version = self.version;
        self.nodes[node].changed = version;
        let mut at = Some(node);
        while let Some(up) = at {
            if self.nodes[up].inside == version {
                break;
            }
            self.nodes[up].inside = version;
            at = self.nodes[up].parent.get();
        }
    }

    pub fn element(&mut self, tag: &str) -> NodeId {
        let tag = self.name(tag);
        self.add(Kind::Element { tag, attrs: Vec::new(), extra: None })
    }

    /// The same, its tag kept already (`name`): a template's copy looks nothing up.
    pub fn element_named(&mut self, tag: &Rc<str>) -> NodeId {
        self.add(Kind::Element { tag: tag.clone(), attrs: Vec::new(), extra: None })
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
        if self.nodes[node].parent.get().is_some() {
            self.op(6, &[node as u32], &[]);
        }
        self.unlink(node);
    }

    /// The same, said to no one: the node is put somewhere else at once (`insert_before`).
    fn unlink(&mut self, node: NodeId) {
        if let Some(parent) = self.nodes[node].parent.get() {
            self.touch(parent);
        }
        let Some(parent) = self.nodes[node].parent.take() else { return };
        let (prev, next) = (self.nodes[node].prev.take(), self.nodes[node].next.take());
        match prev {
            Some(prev) => self.nodes[prev].next = Link::of(next),
            None => self.nodes[parent].first = Link::of(next),
        }
        match next {
            Some(next) => self.nodes[next].prev = Link::of(prev),
            None => self.nodes[parent].last = Link::of(prev),
        }
    }

    /// A node's children, first to last.
    pub fn children(&self, node: NodeId) -> Children<'_> {
        Children { dom: self, at: self.nodes[node].first.get() }
    }

    pub fn first_child(&self, node: NodeId) -> Option<NodeId> {
        self.nodes[node].first.get()
    }

    /// The first element inside `node`, depth first (a component's, D-183): none if it holds none.
    pub fn first_element(&self, node: NodeId) -> Option<NodeId> {
        for child in self.children(node) {
            if matches!(self.nodes[child].kind, Kind::Element { .. }) {
                return Some(child);
            }
            if let Some(found) = self.first_element(child) {
                return Some(found);
            }
        }
        None
    }

    pub fn previous_sibling(&self, node: NodeId) -> Option<NodeId> {
        self.nodes[node].prev.get()
    }

    /// Puts comments around `node`, where it is: a range that holds it (a D-070 hole whose text
    /// turned into markup), labelled `label`.
    pub fn wrap_in_range(&mut self, node: NodeId, label: Label) -> Range {
        let (start, end) = (self.comment(label), self.comment(closing(label)));
        if let Some(parent) = self.nodes[node].parent.get() {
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
            // The page's fragment is put in place whole (one INSERT; its children move with it, as
            // the DOM's do), the document's children moved here one by one, saying nothing more. Not
            // into the root, which the page has as the document (or a test's container), and takes
            // only comments into.
            let before = before.filter(|&before| self.nodes[before].parent.get() == Some(parent));
            let whole = self.recording
                && !self.quiet
                && parent != self.root
                && self.nodes[node].first.get().is_some();
            if whole {
                self.op(
                    5,
                    &[parent as u32, node as u32, before.map_or(u32::MAX, |before| before as u32)],
                    &[],
                );
                self.quiet = true;
            }
            while let Some(child) = self.nodes[node].first.get() {
                self.unlink(child);
                self.insert_before(parent, child, before);
            }
            if whole {
                self.quiet = false;
            }
            // Empty now, and nothing puts anything in it again: it goes, as a page's fragment is
            // garbage once inserted (a row's, a part's, a hole's made anew stayed in the page's
            // nodes and the engine's, a thousand a list of a thousand rows).
            if parent != node {
                self.let_go(vec![node]);
            }
            return;
        }
        self.unlink(node);
        // A `before` that isn't `parent`'s child puts the node last, as it always has here.
        let before = before.filter(|&before| self.nodes[before].parent.get() == Some(parent));
        self.op(
            5,
            &[parent as u32, node as u32, before.map_or(u32::MAX, |before| before as u32)],
            &[],
        );
        let prev = match before {
            Some(before) => self.nodes[before].prev.get(),
            None => self.nodes[parent].last.get(),
        };
        self.nodes[node].parent = Link::to(parent);
        self.nodes[node].prev = Link::of(prev);
        self.nodes[node].next = Link::of(before);
        match prev {
            Some(prev) => self.nodes[prev].next = Link::to(node),
            None => self.nodes[parent].first = Link::to(node),
        }
        match before {
            Some(before) => self.nodes[before].prev = Link::to(node),
            None => self.nodes[parent].last = Link::to(node),
        }
    }

    pub fn append(&mut self, parent: NodeId, node: NodeId) {
        self.insert_before(parent, node, None);
    }

    pub fn next_sibling(&self, node: NodeId) -> Option<NodeId> {
        self.nodes[node].next.get()
    }

    /// A range of its own, in a fragment (`makeRange`), labelled `label`: the fragment, to put it
    /// where it goes.
    pub fn make_range(&mut self, label: Label) -> (Range, NodeId) {
        // The page is told of the three nodes, and where they are, in one op (17 RANGE), where each
        // made and put in its place would be five: a row has a range, and so has every hole.
        let (fragment, start, end) = self.quietly(|dom| {
            let fragment = dom.fragment();
            let (start, end) = (dom.comment(label), dom.comment(closing(label)));
            dom.append(fragment, start);
            dom.append(fragment, end);
            (fragment, start, end)
        });
        self.op(17, &[fragment as u32, start as u32, end as u32], &[label, closing(label)]);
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
        if let Some(parent) = self.nodes[range.end].parent.get() {
            self.insert_before(parent, content, Some(range.end));
        }
    }

    /// The same, what the range showed let go of for good (what made it is disposed: a part made
    /// anew, a markup hole run again): the nodes among them the engine names (`let_go`).
    pub fn replace_range_freeing(&mut self, range: Range, content: NodeId) -> Vec<NodeId> {
        let inside = self.inside(range);
        for &node in &inside {
            self.detach(node);
        }
        if let Some(parent) = self.nodes[range.end].parent.get() {
            self.insert_before(parent, content, Some(range.end));
        }
        self.let_go(inside)
    }

    /// A range and what it shows, moved before `before` in `parent`, node by node.
    pub fn move_range(&mut self, range: Range, parent: NodeId, before: Option<NodeId>) {
        let mut at = Some(range.start);
        while let Some(node) = at {
            let next = self.nodes[node].next.get();
            self.insert_before(parent, node, before);
            if node == range.end {
                break;
            }
            at = next;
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
            Kind::Element { attrs, .. } => {
                attrs.iter().find(|(named, _)| &**named == name).map(|(_, value)| &**value)
            }
            _ => None,
        }
    }

    /// Whether `name` on `node` is a link's `href` (`links_changed`).
    fn link_href(&self, node: NodeId, name: &str) -> bool {
        name == "href" && self.tag(node) == Some("a")
    }

    pub fn set_attr(&mut self, node: NodeId, name: &str, value: &str) {
        self.touch(node);
        self.op(8, &[node as u32], &[name, value]);
        self.links_changed |= self.link_href(node, name);
        if let Kind::Element { attrs, .. } = &mut self.nodes[node].kind
            && let Some(entry) = attrs.iter_mut().find(|(named, _)| &**named == name)
        {
            entry.1 = Rc::from(value);
            return;
        }
        let name = self.name(name);
        if let Kind::Element { attrs, .. } = &mut self.nodes[node].kind {
            // Its first: room for the one (most elements have a class and no more; a list's first
            // room would be for four).
            if attrs.capacity() == 0 {
                attrs.reserve_exact(1);
            }
            attrs.push((name, Rc::from(value)));
        }
    }

    /// Room for `count` attributes, exactly, on an element that has none yet: what a template's
    /// copy is about to be given.
    pub fn reserve_attrs(&mut self, node: NodeId, count: usize) {
        if let Kind::Element { attrs, .. } = &mut self.nodes[node].kind
            && attrs.capacity() == 0
        {
            attrs.reserve_exact(count);
        }
    }

    /// An attribute whose name and value are shared already (a template's written one).
    pub fn set_shared_attr(&mut self, node: NodeId, name: &Rc<str>, value: &Rc<str>) {
        self.touch(node);
        self.op(8, &[node as u32], &[name, value]);
        self.links_changed |= self.link_href(node, name);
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
        self.links_changed |= self.link_href(node, name);
        if let Kind::Element { attrs, .. } = &mut self.nodes[node].kind {
            attrs.retain(|(named, _)| &**named != name);
        }
    }

    pub fn has_class(&self, node: NodeId, name: &str) -> bool {
        self.attr(node, "class")
            .is_some_and(|classes| classes.split_whitespace().any(|class| class == name))
    }

    pub fn toggle_class(&mut self, node: NodeId, name: &str, on: bool) {
        // A `class:name` of the markup's: its part on or off, the class written in the markup's order.
        let part = self.order_mut(node).and_then(|order| {
            order.classes.iter_mut().find(|part| part.name.as_deref() == Some(name))
        });
        if let Some(part) = part {
            if part.on == on {
                return;
            }
            part.on = on;
            self.compose_class(node);
            return;
        }
        let mut classes: Vec<String> =
            self.attr(node, "class").unwrap_or("").split_whitespace().map(str::to_string).collect();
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
        self.styles(node)
            .iter()
            .find(|(named, _)| named == name)
            .map(|(_, value)| value.as_str())
            .unwrap_or("")
    }

    /// An element's `style:name`s, each with its value, in the order they were set (none for
    /// another node, or an element with none).
    pub fn styles(&self, node: NodeId) -> &[(String, String)] {
        match &self.nodes[node].kind {
            Kind::Element { extra: Some(extra), .. } => &extra.styles,
            _ => &[],
        }
    }

    pub fn set_style(&mut self, node: NodeId, name: &str, value: &str) {
        self.touch(node);
        self.op(10, &[node as u32], &[name, value]);
        if let Kind::Element { extra, .. } = &mut self.nodes[node].kind {
            // Nothing to take off an element with no styles (and no `Extra` made to hold none).
            if value.is_empty() && extra.is_none() {
                return;
            }
            let styles = &mut extra.get_or_insert_with(Box::default).styles;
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
        if let Kind::Element { extra, .. } = &mut self.nodes[node].kind {
            extra.get_or_insert_with(Box::default).order = Some(order);
        }
        if composes {
            self.compose_class(node);
        }
    }

    pub fn order(&self, node: NodeId) -> Option<&Order> {
        match &self.nodes[node].kind {
            Kind::Element { extra: Some(extra), .. } => extra.order.as_ref(),
            _ => None,
        }
    }

    fn order_mut(&mut self, node: NodeId) -> Option<&mut Order> {
        match &mut self.nodes[node].kind {
            Kind::Element { extra: Some(extra), .. } => extra.order.as_mut(),
            _ => None,
        }
    }

    /// A computed `class={…}`'s text now (`always`: written even empty); whether the element has
    /// such a part (else the caller keeps its class itself).
    pub fn set_class_part(&mut self, node: NodeId, text: &str) -> bool {
        let Some(part) = self.order_mut(node).and_then(|order| {
            order.classes.iter_mut().find(|part| part.name.is_none() && part.computed)
        }) else {
            return false;
        };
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
        if let Some(StylePart::Whole { text: at, .. }) = self.order_mut(node).and_then(|order| {
            order
                .styles
                .iter_mut()
                .find(|part| matches!(part, StylePart::Whole { computed: true, .. }))
        }) {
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
        let shown: Vec<&str> =
            order.classes.iter().filter(|part| part.on).map(|part| part.text.as_str()).collect();
        let any = !shown.is_empty();
        let mut whole = shown.join(" ");
        let known = |name: &str| {
            was.split_whitespace().any(|each| each == name)
                || order
                    .classes
                    .iter()
                    .any(|part| part.text.split_whitespace().any(|each| each == name))
        };
        let foreign: Vec<String> = self
            .attr(node, "class")
            .unwrap_or("")
            .split_whitespace()
            .filter(|name| !known(name))
            .map(str::to_string)
            .collect();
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
        let Kind::Element { attrs, .. } = &self.nodes[node].kind else {
            return String::new();
        };
        let (styles, order) = (self.styles(node), self.order(node));
        let mut parts: Vec<String> = Vec::new();
        let mut named: Vec<&str> = Vec::new();
        match order {
            Some(order) if !order.styles.is_empty() => {
                for part in &order.styles {
                    match part {
                        StylePart::Whole { text, .. } if !text.is_empty() => {
                            parts.push(text.clone())
                        }
                        StylePart::Whole { .. } => {}
                        StylePart::Named(name) => {
                            named.push(name);
                            if let Some((_, value)) =
                                styles.iter().find(|(each, _)| each == &**name)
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
        if !self.records() || self.quiet {
            return;
        }
        let Kind::Element { attrs, .. } = &self.nodes[node].kind else { return };
        if self.order(node).is_none() {
            return;
        }
        let styles = self.styles(node);
        let set: Vec<Rc<str>> = attrs.iter().map(|(name, _)| name.clone()).collect();
        let styled = !styles.is_empty();
        let wanted = self.attributes(node);
        if !styled
            && wanted.len() == set.len()
            && wanted.iter().zip(&set).all(|((name, _), each)| name == each)
        {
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
        let Kind::Element { attrs, .. } = &self.nodes[node].kind else { return Vec::new() };
        let order = self.order(node);
        let mut out: Vec<(Rc<str>, Option<String>)> = Vec::new();
        if let Some((name, value)) = attrs.iter().find(|(name, _)| &**name == "class") {
            out.push((name.clone(), Some(value.to_string())));
        }
        let plain = |name: &str| name != "class" && name != "style";
        let listed = order.map(|order| order.attrs.as_slice()).unwrap_or(&[]);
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
            out.push((
                self.names.get("style").cloned().unwrap_or_else(|| Rc::from("style")),
                Some(style),
            ));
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
            at = self.nodes[node].parent.get();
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
        self.at = self.dom.nodes[node].next.get();
        Some(node)
    }
}

#[cfg(test)]
impl Dom {
    /// `node` and the nodes under it, for a test to read: elements as the server writes them
    /// (attributes as `attributes` says, comments with their labels, the engine's own left out), but
    /// nothing escaped and every element with its end. `server::write` is the server's own.
    pub(crate) fn written(&self, node: NodeId, out: &mut String) {
        match &self.nodes[node].kind {
            Kind::Element { tag, .. } => {
                out.push_str(&format!("<{tag}"));
                for (name, value) in self.attributes(node) {
                    match value {
                        Some(value) => out.push_str(&format!(" {name}=\"{value}\"")),
                        None => out.push_str(&format!(" {name}")),
                    }
                }
                out.push('>');
                for child in self.children(node) {
                    self.written(child, out);
                }
                out.push_str(&format!("</{tag}>"));
            }
            Kind::Text(text) => out.push_str(text),
            Kind::Comment("") => {}
            Kind::Comment(label) => out.push_str(&format!("<!--{label}-->")),
            Kind::Fragment => {
                for child in self.children(node) {
                    self.written(child, out);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nodes_are_kept_in_blocks_that_never_move() {
        let mut dom = Dom::new(false);
        let list = dom.element("ul");
        // More than two blocks' worth, each with its place among its siblings.
        let count = 2 * BLOCK + 300;
        let mut made: Vec<NodeId> = Vec::new();
        let mut places: Option<(*const Node, *const Node)> = None;
        for at in 0..count {
            let text = dom.text(&at.to_string());
            dom.append(list, text);
            made.push(text);
            // The first block full and the second begun: where a node of each is.
            if text == BLOCK {
                places = Some((&dom.nodes[list], &dom.nodes[text]));
            }
        }
        assert_eq!(dom.nodes.len(), count + 2, "the root, the list and its texts");
        assert!(dom.nodes.get(count + 2).is_none() && dom.nodes.get(count + 1).is_some());
        assert_eq!(dom.nodes.iter().count(), count + 2);
        let now: (*const Node, *const Node) = (&dom.nodes[list], &dom.nodes[BLOCK]);
        assert_eq!(places, Some(now), "a full block, and one begun, stay where they are");
        let children: Vec<NodeId> = dom.children(list).collect();
        assert_eq!(children, made);
        for (at, &text) in made.iter().enumerate().step_by(97) {
            assert_eq!(dom.text_of(text), at.to_string());
            assert_eq!(dom.nodes[text].parent(), Some(list));
            assert_eq!(dom.previous_sibling(text), at.checked_sub(1).map(|before| made[before]));
            assert_eq!(dom.next_sibling(text), made.get(at + 1).copied());
        }
        // One taken out: its neighbours are each other's.
        dom.detach(made[BLOCK]);
        assert_eq!(dom.nodes[made[BLOCK]].parent(), None);
        assert_eq!(dom.next_sibling(made[BLOCK - 1]), Some(made[BLOCK + 1]));
        assert_eq!(dom.previous_sibling(made[BLOCK + 1]), Some(made[BLOCK - 1]));
    }

    #[test]
    fn what_a_render_has_seen_cleared_gives_its_ids_back_at_once() {
        let mut dom = Dom::new(true);
        let list = dom.element("ul");
        let (range, fragment) = dom.make_range("for");
        dom.append(list, fragment);
        let rows: Vec<NodeId> = (0..4)
            .map(|_| {
                let row = dom.element("li");
                dom.insert_before(list, row, Some(range.end));
                row
            })
            .collect();
        dom.recycle();
        // The id the range's fragment had, used: none is spare.
        dom.comment("");
        let before = dom.nodes.len();
        // Cleared in one render, let go of after it: the ids are free at once, the least first.
        let cleared = dom.clear_inside(range);
        assert_eq!(cleared, rows);
        dom.recycle();
        dom.let_go_seen(cleared);
        let again = dom.element("li");
        assert_eq!(again, rows[0], "what the page has shown gone is used again at once");
        assert_eq!(dom.nodes.len(), before, "no id more was given");
        dom.insert_before(list, again, Some(range.end));
        // Cleared and let go of in the same render: its id waits until that render is over.
        let cleared = dom.clear_inside(range);
        assert_eq!(cleared, [again]);
        dom.let_go_told(cleared);
        let other = dom.element("li");
        assert_eq!(other, rows[1], "an id no render has seen go isn't used again yet");
        assert!(dom.is_gone(again) && !dom.is_gone(other));
        dom.recycle();
        assert_eq!(dom.element("li"), again, "once the render is over, it is");
    }

    #[test]
    fn an_elements_styles_are_kept_apart_from_it() {
        let mut dom = Dom::new(false);
        let div = dom.element("div");
        assert!(dom.styles(div).is_empty() && dom.order(div).is_none());
        // Taking off a style it never had makes nothing to hold it.
        dom.set_style(div, "color", "");
        assert!(matches!(dom.nodes[div].kind, Kind::Element { extra: None, .. }));
        dom.set_style(div, "color", "red");
        dom.set_style(div, "width", "2px");
        dom.set_style(div, "color", "blue");
        assert_eq!((dom.style(div, "color"), dom.style(div, "width")), ("blue", "2px"));
        assert_eq!(dom.style_text(div), "color: blue; width: 2px");
        dom.set_style(div, "color", "");
        assert_eq!(dom.style_text(div), "width: 2px");
        assert_eq!(dom.style(dom.root, "color"), "");
    }

    #[test]
    fn a_range_is_one_op() {
        let mut dom = Dom::new(true);
        dom.ops.clear();
        dom.texts.clear();
        let (range, fragment) = dom.make_range("row");
        let ids = [fragment as u32, range.start as u32, range.end as u32];
        let mut wanted = vec![17];
        for value in ids.into_iter().chain([3, 4]) {
            wanted.extend_from_slice(&value.to_le_bytes());
        }
        assert_eq!(dom.ops, wanted, "17 RANGE fragment start end, its two labels' lengths");
        assert_eq!(dom.texts, b"row/row");
        assert_eq!(dom.children(fragment).collect::<Vec<_>>(), [range.start, range.end]);
        assert_eq!((dom.label(range.start), dom.label(range.end)), (Some("row"), Some("/row")));
        // What is put in it afterwards is said as ever.
        let text = dom.text("a");
        dom.insert_before(fragment, text, Some(range.end));
        assert_eq!(dom.ops[wanted.len()], 2, "TEXT");
        assert_eq!(dom.ops[wanted.len() + 9], 5, "INSERT");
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
        dom.written(p, &mut out);
        assert_eq!(out, "<p><!--show--><!--x-->3<!--/x--><!--/show--></p>");
        // A failed boundary, then a static <Show>: relabelled.
        assert_eq!(closing("errored:failed"), "/errored");
        dom.relabel(show, "");
        let mut out = String::new();
        dom.written(p, &mut out);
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
            attrs: vec![
                (dom.name("href"), false),
                (dom.name("title"), false),
                (dom.name("hidden"), true),
            ],
            classes: vec![
                ClassPart {
                    name: Some(dom.name("on")),
                    computed: true,
                    text: "on".into(),
                    on: false,
                    always: false,
                },
                ClassPart {
                    name: None,
                    computed: false,
                    text: "link".into(),
                    on: true,
                    always: true,
                },
            ],
            styles: vec![
                StylePart::Named(dom.name("color")),
                StylePart::Whole { computed: false, text: "margin: 0".into(), always: true },
            ],
        };
        dom.set_attr(a, "title", "t");
        dom.set_attr(a, "hidden", "");
        dom.set_attr(a, "style", "margin: 0");
        dom.set_order(a, order);
        dom.set_attr(a, "href", "/x");
        dom.set_style(a, "color", "red");
        dom.toggle_class(a, "on", true);
        let mut out = String::new();
        dom.written(a, &mut out);
        assert_eq!(
            out,
            "<a class=\"on link\" href=\"/x\" title=\"t\" hidden style=\"color: red; margin: 0\"></a>"
        );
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
                ClassPart {
                    name: Some(dom.name("big")),
                    computed: false,
                    text: "big".into(),
                    on: true,
                    always: false,
                },
                ClassPart {
                    name: None,
                    computed: true,
                    text: String::new(),
                    on: false,
                    always: false,
                },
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

    /// The FREE ops in a batch's ops, as their runs (`flush_frees`).
    fn free_runs(ops: &[u8]) -> Vec<(u32, u32)> {
        let u32_at = |at: usize| u32::from_le_bytes(ops[at..at + 4].try_into().unwrap());
        let mut runs = Vec::new();
        let mut at = 0;
        while at < ops.len() {
            let op = ops[at];
            at += 1;
            match op {
                11 => {
                    let count = u32_at(at) as usize;
                    at += 4;
                    for _ in 0..count {
                        runs.push((u32_at(at), u32_at(at + 4)));
                        at += 8;
                    }
                }
                1..=3 | 7 | 9 => at += 8,
                8 | 10 => at += 12,
                4 | 6 | 16 => at += 4,
                5 => at += 12,
                14 | 15 => at += 8,
                17 => at += 20,
                _ => panic!("op {op}"),
            }
        }
        runs
    }

    #[test]
    fn what_a_batch_lets_go_of_is_one_free_op_of_runs() {
        let mut dom = Dom::new(true);
        let root = dom.root;
        let ul = dom.element("ul");
        dom.append(root, ul);
        // A list of rows, each its range in a fragment put in place (the fragment goes once inserted).
        let mut rows = Vec::new();
        for _ in 0..100 {
            let (range, fragment) = dom.make_range("row");
            let li = dom.element("li");
            let text = dom.text("x");
            dom.append(li, text);
            dom.insert_before(fragment, li, Some(range.end));
            dom.insert_before(ul, fragment, None);
            assert!(dom.is_gone(fragment), "a fragment goes once what it held is in place");
            rows.push(range);
        }
        dom.flush_frees();
        dom.ops.clear();
        dom.recycle();
        // Every row but the first goes: one FREE op, its runs joined over the fragments' ids (gone
        // already, which the page forgot).
        for range in &rows[1..] {
            let named = dom.free_range(*range);
            assert!(named.is_empty(), "nothing in the rows was named beside the document");
        }
        dom.flush_frees();
        let runs = free_runs(&dom.ops);
        assert_eq!(runs.len(), 1, "one run: {runs:?}");
        let freed: usize = runs.iter().map(|(_, count)| *count as usize).sum();
        assert!(freed >= 99 * 4, "every row's four nodes: {freed}");
        // Their ids are used again, the least first, once the batch is over.
        dom.ops.clear();
        dom.recycle();
        let gone: Vec<NodeId> =
            (0..dom.nodes.len()).filter(|&id| dom.is_gone(id)).take(2).collect();
        assert_eq!([dom.text("y"), dom.text("z")], [gone[0], gone[1]]);
    }

    #[test]
    fn a_range_cleared_is_told_at_once_and_let_go_of_later() {
        let mut dom = Dom::new(true);
        let root = dom.root;
        let tbody = dom.element("tbody");
        dom.append(root, tbody);
        let (list, fragment) = dom.make_range("for");
        dom.append(tbody, fragment);
        let mut named = Vec::new();
        for _ in 0..10 {
            let tr = dom.element("tr");
            let a = dom.element("a");
            dom.append(tr, a);
            dom.name_node(a);
            named.push(a);
            dom.insert_before(tbody, tr, Some(list.end));
        }
        dom.flush_frees();
        dom.ops.clear();
        dom.recycle();
        let trees = dom.clear_inside(list);
        assert_eq!(trees.len(), 10);
        assert_eq!(dom.next_sibling(list.start), Some(list.end), "the range is empty at once");
        assert_eq!(dom.children(tbody).count(), 2);
        dom.flush_frees();
        assert_eq!(dom.ops[0], 15, "one CLEAR");
        let runs = free_runs(&dom.ops[9..]);
        assert_eq!(
            runs.iter().map(|(_, count)| *count).sum::<u32>(),
            20,
            "the page told of all twenty nodes: {runs:?}"
        );
        // The document lets go of them later: nothing told again, the named ones given back, and
        // their ids used again only after that.
        dom.ops.clear();
        dom.recycle();
        assert!(!dom.is_gone(trees[0]), "still the document's until it lets go");
        let mut back = dom.let_go_told(trees);
        back.sort();
        assert_eq!(back, named);
        dom.flush_frees();
        assert!(dom.ops.is_empty(), "the page isn't told twice");
    }
}
