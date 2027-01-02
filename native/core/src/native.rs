//! The screen as native views, laid out, and what changed since the last flush as ops (D-063,
//! D-137).
//!
//! After each flush the engine's document is projected onto views (`project`), as CSS makes boxes
//! of the DOM: each element's styles are computed (css.rs), and its `display` says what it is. A
//! block (or a flex or grid item) is a view; one whose content is all inline (text, `span`,
//! `strong`, `a`…) is one text view, its text as styled runs (each run's colour, weight, size,
//! decoration and link), collapsed as its `white-space` says; inline content beside blocks gets an
//! anonymous text view, as CSS gives it an anonymous block. An inline box (`inline-block`,
//! `inline-flex`, an `<svg>`, an `<img>`, a field, a button) among text makes its block a line:
//! a flex row that wraps, standing in for CSS's line boxes. `display: contents` gives its
//! children to its parent; `::before` and `::after` with a `content` are runs or views of their
//! own. Fields and checkboxes are the platform's own; an `<svg>` is one view, drawn from the shapes
//! svg.rs makes of it. Absolutely positioned views are drawn in the stacking context their containing
//! block is in (laid out in the containing block) and fixed ones on the screen's layer, above the
//! scrolling page, as a browser paints them; siblings are ordered by `z-index`.
//!
//! The projection is compared with the last one sent (`render`): what changed is sent (one batch),
//! then the views are laid out (layout.rs: Taffy, text measured by the platform), and their frames
//! are sent (a second batch). What nothing changed in is taken again from the last projection: the
//! very views sent then, shared (`Rc`), which the comparison, the layout's tree and the frames pass
//! over, so a render costs what changed, not the page (D-154). A box that only lays its children
//! out (no paint or other property, no transform, nothing moving it, in the flow, nothing listening
//! on it, no `:active` rule for it, not a custom element) is `flat` (D-155): the host keeps it, but
//! the phone gets no view for it; its children are sent as its parent's, in its place, and their
//! frames moved by where it is (`lifts_of`), on the screen's pixels as the applier rounds them.
//!
//! ```text
//! 1 CREATE   id:u64 kind:str tag:str      a view (kind: box, scroll, text, input, textarea, checkbox, image, svg, layer)
//! 2 SET      id:u64 key:str value:str     a property: text, runs, value, placeholder, disabled, svg, click, a style's (`style.padding`)
//! 3 CHILDREN id:u64 count:u32 ids:u64…    a view's children, in drawing order
//! 4 DESTROY  id:u64                       a view that is gone
//! 5 ROOT     id:u64                       the screen's root view (the page, which scrolls)
//! 6 TITLE    text:str                     the screen's title (`<Title>`)
//! 7 FRAME    id:u64 x:f32 y:f32 w:f32 h:f32   where a view is in its parent, and its size (dp)
//! 8 EXTENT   id:u64 w:f32 h:f32           the size of what a scrolling view holds (the page's too)
//! 9 MOVE     id:u64 x:f32 y:f32 w:f32 h:f32   a frame mid-transition (D-142): the view placed there
//!                                          at once, its parent not laid out again
//! 10 SNAPSHOT id:u64 count:u32 ids:u64…   the screen as it is, a picture over it (view `id`), with
//!                                          holes where these views are (a page's change, D-142)
//! ```
//!
//! What moves (D-142: CSS transitions and animations, Roc's transition directives, glides) is
//! motion.rs's: the projection says what each view declares (`Moves`), the render starts what a
//! change starts, and the display's frames (`tick`) send each moving view's looks as these same
//! ops: `SET` of `style.opacity`, `style.transform`, `style.background`… and `MOVE`.
//!
//! Numbers are little-endian; a string is its UTF-8 length (u32) and its bytes. The Kotlin
//! applier (native/android) walks a batch in one JNI call.

use crate::controls;
use crate::css::{self, Computed, Pseudo, State};
use crate::dom::{Dom, Kind, NodeId};
use crate::engine::{self, Engine};
use crate::fx::HashMap;
use crate::json;
use crate::layout::{self, Content, Role};
use crate::media;
use crate::motion::{
    self, Animation, Easing, Fill, Keyframe, Kind as Moving, Motion, Timing, Track,
};
use crate::nav;
use crate::pointer;
use crate::svg;
use crate::values::{self, Ctx, Length};
use std::cell::RefCell;
use std::collections::BTreeMap;
use std::hash::{Hash, Hasher};
use std::rc::Rc;

/// The bits a view that isn't an element's has: anonymous text, an anonymous line, an element's
/// `::before` and `::after`, the screen's layer for fixed views. The low bits are the node it
/// starts at (or the element it belongs to).
const ANON: u64 = 1 << 40;
const LINE: u64 = 1 << 41;
const BEFORE: u64 = 1 << 42;
const AFTER: u64 = 1 << 43;
const MARKER: u64 = 1 << 44;
/// An inline element's margin at its start or end, a run of the text it is in.
const GAP: u64 = 1 << 46;
/// The screen's layer: what is `position: fixed`, over the scrolling page.
pub const LAYER: u64 = 1 << 45;
/// The picture of the page left (D-142: a navigation's view transition), over the new one.
pub const PAGE: u64 = 1 << 47;
const LOW: u64 = (1 << 40) - 1;

#[derive(Clone, PartialEq, Debug)]
pub struct View {
    pub kind: &'static str,
    pub tag: String,
    pub props: BTreeMap<String, String>,
    /// Its children as drawn: in-flow ones, then the absolutely positioned ones whose containing
    /// block it is, ordered by `z-index`.
    pub children: Vec<u64>,
    /// Its children as laid out (Taffy's): as the document has them, positioned ones too.
    pub flow: Vec<u64>,
    pub style: taffy::Style,
    pub content: Content,
    /// What waits for its frame: its transform (a translation can be a share of its size).
    pub transform: Option<values::Transform>,
    pub origin: (Length, Length),
    /// How it is ordered among its siblings: `z-index`, and whether it is positioned.
    pub z: (i32, bool),
    /// Its `order` in a flex or grid box.
    pub order: i32,
    /// It makes a stacking context (positioned with a `z-index`, fixed, sticky, translucent,
    /// transformed, or animated to be either): what is positioned in it is drawn in it, over its in-flow content.
    pub stacking: bool,
    /// For an absolutely positioned view drawn in a stacking context above its containing block:
    /// that containing block (its frame is Taffy's in it, moved into where it is drawn).
    pub hoisted_from: Option<u64>,
    /// It is a size container (`container-type`): `@container` queries ask its width.
    pub container: bool,
    /// A grid whose columns are its parent grid's (`grid-template-columns: subgrid`, D-141), and
    /// whether its column gap is its own: Taffy has no subgrids, so it takes a copy of the parent's
    /// tracks (each row sizes them for itself: they line up where the content does).
    pub subgrid: Option<bool>,
    /// What moves it (D-142): its CSS transitions and animations, Roc's transitions.
    pub motion: Option<Box<Moves>>,
    /// It has a `view-transition-name`: a page's change leaves it as it is (D-142).
    pub named: bool,
}

/// What may move a view (D-142), as its style and its element's directives say.
#[derive(Clone, PartialEq, Debug, Default)]
pub struct Moves {
    /// Each key's CSS transition (`motion::keys_of` of each property `transition-property` names).
    pub transitions: Vec<(String, Timing)>,
    /// The CSS animations `animation-name` names, their keyframes resolved for the element.
    pub animations: Vec<CssAnimation>,
    /// Roc's `transition:in` and `transition:out`: the hidden look and the pace.
    pub enter: Option<(Pose, Timing)>,
    pub leave: Option<(Pose, Timing)>,
    /// `transition:move`'s pace.
    pub glide: Option<Timing>,
}

/// A CSS animation on an element: its name, its place in the element's list, its timing and its
/// keyframes (each one's place, its segment's easing, its look).
#[derive(Clone, PartialEq, Debug)]
pub struct CssAnimation {
    pub name: String,
    pub index: usize,
    pub timing: Timing,
    pub easing: Easing,
    pub paused: bool,
    pub frames: Vec<(f64, Option<Easing>, Pose)>,
}

/// A look a keyframe or a hidden style gives an element: the keys it sets (motion.rs's), as the
/// projection writes them, its transform waiting for the element's frame (a translation can be a
/// share of its size).
#[derive(Clone, PartialEq, Debug, Default)]
pub struct Pose {
    pub looks: BTreeMap<String, String>,
    pub transform: Option<(values::Transform, (Length, Length))>,
}

impl Pose {
    /// Its looks, its transform resolved for a frame.
    fn resolve(&self, frame: [f32; 4]) -> BTreeMap<String, String> {
        let mut out = self.looks.clone();
        if let Some((transform, origin)) = &self.transform {
            out.insert("style.transform".into(), transform_look(transform, origin, frame));
        }
        out
    }
}

/// A transform as the applier takes it (`tx ty sx sy degrees ox oy`), for a frame.
fn transform_look(
    transform: &values::Transform,
    origin: &(Length, Length),
    frame: [f32; 4],
) -> String {
    let [tx, ty, sx, sy, rotate] = transform.resolve(frame[2], frame[3]);
    let ox = origin.0.px(frame[2]).unwrap_or(frame[2] / 2.0);
    let oy = origin.1.px(frame[3]).unwrap_or(frame[3] / 2.0);
    format!("{tx} {ty} {sx} {sy} {rotate} {ox} {oy}")
}

/// `transform-origin`, as a view's.
fn origin_of(c: &Computed) -> (Length, Length) {
    let origin = values::split(c.get("transform-origin").unwrap_or("50% 50%"), None);
    let axis = |word: Option<&String>| -> Length {
        match word.map(|w| w.as_str()) {
            Some("left") | Some("top") => Length::Percent(0.0),
            Some("right") | Some("bottom") => Length::Percent(100.0),
            Some("center") | None => Length::Percent(50.0),
            Some(other) => values::length(other, c.ctx).unwrap_or(Length::Percent(50.0)),
        }
    };
    let (first, second) = (origin.first(), origin.get(1));
    // `top left` and `left top` are one origin.
    let swapped = first.is_some_and(|w| w == "top" || w == "bottom")
        || second.is_some_and(|w| w == "left" || w == "right");
    if swapped { (axis(second), axis(first)) } else { (axis(first), axis(second)) }
}

impl View {
    fn new(kind: &'static str, tag: &str) -> View {
        View {
            kind,
            tag: tag.to_string(),
            props: BTreeMap::new(),
            children: Vec::new(),
            flow: Vec::new(),
            style: taffy::Style::default(),
            content: Content::None,
            transform: None,
            origin: (Length::Percent(50.0), Length::Percent(50.0)),
            z: (0, false),
            order: 0,
            stacking: false,
            hoisted_from: None,
            container: false,
            subgrid: None,
            motion: None,
            named: false,
        }
    }
}

thread_local! {
    static SHOWN: RefCell<Option<Shown>> = const { RefCell::new(None) };
    static TREE: RefCell<layout::Tree> = RefCell::new(layout::Tree::default());
    static SCREEN: RefCell<Screen> = const { RefCell::new(Screen { width: 412.0, height: 915.0, dark: false, reduced: false }) };
    /// How many `<use>`s deep the SVG being drawn is (`svg_element`).
    static USE_DEPTH: std::cell::Cell<u8> = const { std::cell::Cell::new(0) };
    /// What is moving (D-142), and the parts on their way out with how many of their elements'
    /// animations are still playing.
    static MOTION: RefCell<Motion> = RefCell::new(Motion::default());
    static OUTS: RefCell<HashMap<u64, usize>> = RefCell::new(HashMap::default());
    /// Where each view that glides was after the last render, on the page, by its id and its key.
    static GLIDERS: RefCell<(HashMap<u64, [f32; 4]>, HashMap<String, (u64, [f32; 4])>)> = RefCell::new((HashMap::default(), HashMap::default()));
    /// A navigation's view transition (D-142): asked for (`page_transition`), the animations its
    /// rules give the page left and the page coming, and whether the picture of the one left is up.
    static PAGE_WANTED: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static SETTLING: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// Whether the first page has been shown whole (no read on its way) since the app started: before,
    /// its renders are its first paint's, which a browser has from the server, and start no CSS
    /// transition (D-142).
    static WHOLE: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static PAGE_ANIMATIONS: RefCell<Option<(Vec<CssAnimation>, Vec<CssAnimation>)>> = const { RefCell::new(None) };
    static PAGE_PLAY: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static PAGE_SHOWN: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// Whether the page's CSS styles a pressed element (`:active`): a press is told to the engine then.
    static HAS_ACTIVE: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// The element the phone's focus is on (`:focus`), and the one being pressed (`:active`).
    static FOCUS: RefCell<(Option<NodeId>, Option<NodeId>)> = const { RefCell::new((None, None)) };
}

struct Shown {
    root: u64,
    views: HashMap<u64, Rc<View>>,
    title: Option<String>,
    frames: HashMap<u64, ([f32; 4], [f32; 2])>,
    transforms: HashMap<u64, String>,
    insets: HashMap<u64, [f32; 4]>,
    /// For a view drawn in layout-only (flat) views: how far their places move it in the view the
    /// phone has it in (its frame as sent is its frame here plus this).
    lifts: HashMap<u64, [f32; 2]>,
}

/// The screen's size in dp, as the phone says it (`viewport`), and its colour scheme.
#[derive(Clone, Copy, Debug)]
struct Screen {
    width: f32,
    height: f32,
    dark: bool,
    /// The phone's "remove animations" (D-142).
    reduced: bool,
}

/// The phone asks for less motion (Android's "remove animations", D-142): `prefers-reduced-motion:
/// reduce` holds, and Roc's transitions and glides don't play, as a browser's don't.
pub fn set_reduced_motion(reduced: bool) {
    SCREEN.with(|screen| screen.borrow_mut().reduced = reduced);
    LAST_KEY.with(|last| last.set(0));
}

/// A navigation is about to change the page (D-142): when the app
/// asked for view transitions (`<html data-rocx-transitions>`) and less motion isn't asked for, the
/// next render plays one: a picture of the page left fades as its `::view-transition-old(root)`
/// says, over the new page, whose views (but those with a `view-transition-name`, which stay) come
/// as `::view-transition-new(root)` says (a cross-fade without such rules, as a browser's).
pub fn page_transition() {
    let reduced = SCREEN.with(|screen| screen.borrow().reduced);
    let wanted = !reduced
        && engine::with(|engine| {
            let dom = &engine.dom;
            dom.children(dom.root)
                .find(|&child| dom.tag(child) == Some("html"))
                .is_some_and(|html| dom.attr(html, "data-rocx-transitions").is_some())
        });
    PAGE_WANTED.with(|page| page.set(wanted));
}

/// While the screen is projected again for its `@container` queries (D-142): the change is the same
/// style resolution's, and starts no CSS transition. Answers what it was.
pub fn settling(on: bool) -> bool {
    SETTLING.with(|settling| settling.replace(on))
}

/// Whether the page's CSS styles a pressed element (D-142: a press is worth a render only then).
pub fn styles_active() -> bool {
    HAS_ACTIVE.with(|has| has.get())
}

/// The screen's size changed (the activity's first layout, a rotation): media queries and
/// viewport units follow, and everything is laid out again.
pub fn set_viewport(width: f32, height: f32) -> bool {
    SCREEN.with(|screen| {
        let mut screen = screen.borrow_mut();
        let changed = (screen.width - width).abs() > 0.5 || (screen.height - height).abs() > 0.5;
        screen.width = width;
        screen.height = height;
        changed
    })
}

/// What the phone said happened to a view: its focus (`:focus`), a press (`:active`).
pub fn note(node: NodeId, event: &str) {
    FOCUS.with(|focus| {
        let mut focus = focus.borrow_mut();
        match event {
            "focus" => focus.0 = Some(node),
            "blur" if focus.0 == Some(node) => focus.0 = None,
            "pointerdown" | "active:1" => focus.1 = Some(node),
            "pointerup" | "pointercancel" | "click" | "active:0" => focus.1 = None,
            _ => {}
        }
    });
}

/// The element the phone's focus is on (D-142: a key goes to it).
pub fn focused() -> Option<NodeId> {
    FOCUS.with(|focus| focus.borrow().0)
}

fn native_id(node: NodeId) -> u64 {
    node as u64 + 1
}

/// The engine's node a native view shows (an anonymous one: the node it starts at; a pseudo-element:
/// its element).
pub fn node_of(id: u64) -> Option<NodeId> {
    let low = id & LOW;
    if low == 0 {
        return None;
    }
    Some((low - 1) as NodeId)
}

/// Whether a size container's width changed in the last layout: the screen is to be projected
/// again, its `@container` queries answered (`lib.rs`'s pump does, a few rounds at most).
pub fn take_rerender() -> bool {
    CONTAINERS_MOVED.with(|moved| moved.get()) && LAST_KEY.with(|last| last.get() == 0)
}

/// The next render projects the document again even if nothing changed (the Mac runner's bench).
pub fn invalidate() {
    LAST_KEY.with(|last| last.set(0));
}

/// The screen is sent again, whole, on the next render (a new activity).
pub fn forget_shown() {
    SHOWN.with(|shown| *shown.borrow_mut() = None);
    WHOLE.with(|whole| whole.set(false));
    MOTION.with(|motion| *motion.borrow_mut() = Motion::default());
    GLIDERS.with(|gliders| *gliders.borrow_mut() = Default::default());
    // Parts on their way out go at once: nothing plays their animations any more.
    let outs: Vec<u64> =
        OUTS.with(|outs| outs.borrow_mut().drain().map(|(token, _)| token).collect());
    DONE.with(|done| done.borrow_mut().extend(outs));
    CONTAINERS.with(|containers| containers.borrow_mut().clear());
    KEPT.with(|kept| *kept.borrow_mut() = Default::default());
    LAST_KEY.with(|last| last.set(0));
    TREE.with(|tree| *tree.borrow_mut() = layout::Tree::default());
}

/// An element of the engine's document, as selectors see it.
#[derive(Clone, Copy)]
struct El<'a> {
    dom: &'a Dom,
    node: NodeId,
    values: &'a crate::fx::HashMap<NodeId, String>,
    focus: (Option<NodeId>, Option<NodeId>),
}

impl<'a> El<'a> {
    fn at(&self, node: NodeId) -> El<'a> {
        El { node, ..*self }
    }
}

impl<'a> css::Elem<'a> for El<'a> {
    fn tag(self) -> &'a str {
        self.dom.tag(self.node).unwrap_or("")
    }
    fn attr(self, name: &str) -> Option<&'a str> {
        self.dom.attr(self.node, name)
    }
    fn parent(self) -> Option<Self> {
        let mut at = self.dom.nodes[self.node].parent();
        while let Some(up) = at {
            if up == self.dom.root {
                return None;
            }
            if self.dom.tag(up).is_some() {
                return Some(self.at(up));
            }
            at = self.dom.nodes[up].parent();
        }
        None
    }
    fn prev(self) -> Option<Self> {
        let mut at = self.dom.previous_sibling(self.node);
        while let Some(node) = at {
            if self.dom.tag(node).is_some() {
                return Some(self.at(node));
            }
            at = self.dom.previous_sibling(node);
        }
        None
    }
    fn next(self) -> Option<Self> {
        let mut at = self.dom.next_sibling(self.node);
        while let Some(node) = at {
            if self.dom.tag(node).is_some() {
                return Some(self.at(node));
            }
            at = self.dom.next_sibling(node);
        }
        None
    }
    fn first_child(self) -> Option<Self> {
        let mut at = self.dom.first_child(self.node);
        while let Some(node) = at {
            if self.dom.tag(node).is_some() {
                return Some(self.at(node));
            }
            at = self.dom.next_sibling(node);
        }
        None
    }
    fn is_empty(self) -> bool {
        self.dom.children(self.node).all(|child| match &self.dom.nodes[child].kind {
            Kind::Element { .. } => false,
            Kind::Text(text) => text.is_empty(),
            _ => true,
        })
    }
    fn state(self, state: State) -> bool {
        match state {
            State::Focus => self.focus.0 == Some(self.node),
            State::Active => self.focus.1.is_some_and(|pressed| {
                let mut at = Some(pressed);
                while let Some(node) = at {
                    if node == self.node {
                        return true;
                    }
                    at = self.dom.nodes[node].parent();
                }
                false
            }),
            State::Checked => self
                .values
                .get(&self.node)
                .map(|now| now == "true")
                .unwrap_or_else(|| self.dom.attr(self.node, "checked").is_some()),
            State::Blank => self
                .values
                .get(&self.node)
                .map(String::as_str)
                .or_else(|| self.dom.attr(self.node, "value"))
                .unwrap_or("")
                .is_empty(),
        }
    }
    fn is(self, other: Self) -> bool {
        self.node == other.node
    }
    fn container_width(self) -> Option<f32> {
        CONTAINERS.with(|containers| containers.borrow().get(&self.node).copied())
    }
}

/// The views the screen shows now (`project`), as the engine's document says; and whether a
/// stylesheet a `<link>` names is still on its way.
pub fn project(engine: &mut Engine) -> (u64, HashMap<u64, Rc<View>>, bool) {
    let (parts, loading) = stylesheet(engine);
    let screen = SCREEN.with(|screen| *screen.borrow());
    let media = css::Media {
        width: screen.width,
        height: screen.height,
        dark: screen.dark,
        reduced: screen.reduced,
    };
    // The app's stylesheets from their compiled tables (D-156), the rest parsed, in their order.
    let sheet = css::Sheet::of_parts(&parts, media);
    HAS_ACTIVE.with(|has| has.set(sheet.has_active()));
    for warning in sheet.warnings() {
        engine.warn_once(warning, &format!("rocx native: {warning}"));
    }
    let focus = FOCUS.with(|focus| *focus.borrow());
    let values = engine.values.clone();
    // What changed outside the document since the last projection (a field's text, the focus) is
    // marked on the document, and the last one's entries taken.
    let (old_kept, last, may_reuse) = KEPT.with(|kept| {
        let mut kept = kept.borrow_mut();
        let (entries, last, last_sheet, last_values, last_focus, last_media) = &mut *kept;
        for (node, value) in values.iter() {
            if last_values.get(node) != Some(value) && *node < engine.dom.nodes.len() {
                engine.dom.touch(*node);
            }
        }
        for node in last_values.keys() {
            if !values.contains_key(node) && *node < engine.dom.nodes.len() {
                engine.dom.touch(*node);
            }
        }
        for (was, now) in [(last_focus.0, focus.0), (last_focus.1, focus.1)] {
            if was != now {
                for node in [was, now].into_iter().flatten() {
                    if node < engine.dom.nodes.len() {
                        engine.dom.touch(node);
                    }
                }
            }
        }
        let containers_moved = CONTAINERS_MOVED.with(|moved| moved.replace(false));
        // A sheet serves every screen (D-156): one whose `@media` answers changed takes nothing again.
        let may_reuse = !containers_moved
            && last_sheet.as_ref().is_some_and(|last| Rc::ptr_eq(last, &sheet))
            && *last_media == Some(media)
            && SHOWN.with(|shown| shown.borrow().is_some());
        (std::mem::take(entries), *last, may_reuse)
    });
    let mut views = HashMap::default();
    let mut warnings = Vec::new();
    let empty = HashMap::default();
    let old_views = SHOWN
        .with(|shown| shown.borrow_mut().as_mut().map(|shown| std::mem::take(&mut shown.views)));
    let kept_now;
    let root = {
        let dom = &engine.dom;
        let html = dom.children(dom.root).find(|&child| dom.tag(child) == Some("html"));
        let mut projection = Projection {
            engine: &*engine,
            dom,
            sheet: &sheet,
            views: &mut views,
            values: &values,
            focus,
            warnings: &mut warnings,
            parents: HashMap::default(),
            last,
            old: old_views.as_ref().unwrap_or(&empty),
            old_kept,
            kept: crate::fx::HashMap::default(),
            made: Vec::new(),
            may_reuse,
        };
        let ctx = Ctx { em: 16.0, rem: 16.0, vw: screen.width, vh: screen.height };
        let top = Computed::root(ctx);
        let root = match html {
            Some(html) => projection.root(html, &top),
            None => projection.root(dom.root, &top),
        };
        projection.paint_tree(root);
        projection.subgrids();
        projection.flatten(root);
        if PAGE_WANTED.with(|page| page.get()) {
            let c = match html {
                Some(html) => projection.compute(html, &top),
                None => top.clone(),
            };
            let old = projection.page_animations("old", &c);
            let new = projection.page_animations("new", &c);
            PAGE_ANIMATIONS.with(|page| *page.borrow_mut() = Some((old, new)));
        }
        kept_now = std::mem::take(&mut projection.kept);
        root
    };
    // The last views back (the render compares with them), and this projection's entries kept.
    if let Some(old) = old_views {
        SHOWN.with(|shown| {
            if let Some(shown) = shown.borrow_mut().as_mut() {
                shown.views = old;
            }
        });
    }
    let version = engine.dom.version;
    KEPT.with(|kept| {
        *kept.borrow_mut() =
            (kept_now, version, Some(sheet.clone()), values.clone(), focus, Some(media))
    });
    for warning in warnings {
        engine.warn_once(&warning, &format!("rocx native: {warning}"));
    }
    (root, views, loading)
}

/// Every stylesheet the page has, in order: those its document's `<head>` linked (D-156: what the
/// server's render put there, which the phone's own document lacks when it is in a
/// `<NoHydration>`), then each `<style>`'s text and each `<link rel="stylesheet">` in the document
/// (the app's own is a file since D-040: `Styles.href`). A stylesheet the app has compiled
/// (`add_table`) comes as its table, nothing fetched or parsed, and so does another build's of it,
/// which a newer server links (`tables_of`); the rest as their text. And whether one is still on
/// its way (`Engine::sheet` asks the server for it).
fn stylesheet(engine: &mut Engine) -> (Vec<css::Part>, bool) {
    struct Found {
        parts: Vec<css::Part>,
        loading: bool,
        seen: Vec<String>,
    }
    fn link(href: String, engine: &mut Engine, found: &mut Found) {
        if found.seen.contains(&href) {
            return;
        }
        found.seen.push(href.clone());
        let own = tables_of(&href);
        if !own.is_empty() {
            for name in own {
                if !found.seen.contains(&name)
                    && let Some(table) = table_for(&name)
                {
                    found.seen.push(name);
                    found.parts.push(css::Part::Table(table));
                }
            }
            return;
        }
        match engine.sheet(&href) {
            engine::Sheet::Loaded(text) => found.parts.push(css::Part::Text(text)),
            engine::Sheet::Loading => found.loading = true,
            engine::Sheet::Failed => {}
        }
    }
    let mut found = Found { parts: Vec::new(), loading: false, seen: Vec::new() };
    // A sheet for another medium (`media="print"`) isn't the screen's, as a browser has it: the
    // head's as the document's below.
    let screen = SCREEN.with(|screen| {
        let screen = screen.borrow();
        css::Media {
            width: screen.width,
            height: screen.height,
            dark: screen.dark,
            reduced: screen.reduced,
        }
    });
    for sheet in applied(engine.nav.sheets.clone()) {
        if sheet.media.as_deref().is_some_and(|media| !css::media_applies(media, screen)) {
            continue;
        }
        link(sheet.href, engine, &mut found);
    }
    let mut stack = vec![engine.dom.root];
    while let Some(node) = stack.pop() {
        let dom = &engine.dom;
        match dom.tag(node) {
            Some("style") => {
                let mut text = String::new();
                for child in dom.children(node) {
                    text.push_str(dom.text_of(child));
                    text.push('\n');
                }
                found.parts.push(css::Part::Text(text));
                continue;
            }
            Some("link")
                if dom.attr(node, "rel").is_some_and(|rel| {
                    rel.split_whitespace().any(|each| each.eq_ignore_ascii_case("stylesheet"))
                }) =>
            {
                // A sheet for another medium (`media="print"`) isn't the screen's, as a browser has it.
                let screen = SCREEN.with(|screen| {
                    let screen = screen.borrow();
                    css::Media {
                        width: screen.width,
                        height: screen.height,
                        dark: screen.dark,
                        reduced: screen.reduced,
                    }
                });
                if dom.attr(node, "media").is_some_and(|media| !css::media_applies(media, screen)) {
                    continue;
                }
                if let Some(href) = dom.attr(node, "href").map(str::to_string) {
                    link(href, engine, &mut found);
                }
                continue;
            }
            Some("svg") => continue,
            _ => {}
        }
        let at = stack.len();
        stack.extend(engine.dom.children(node));
        stack[at..].reverse();
    }
    (found.parts, found.loading)
}

/// The app's compiled stylesheets (D-156, D-281), by file name (`styles-<hash>.css`,
/// `theme-<hash>.css`): the APK's, which the shell gives the host at start (`add_table`).
static TABLES: std::sync::Mutex<BTreeMap<String, std::sync::Arc<[u8]>>> =
    std::sync::Mutex::new(BTreeMap::new());

/// A compiled stylesheet of the app's (D-156), by its file's name: a `<link>` to that file is read
/// from it from now on, not fetched and parsed. False (and nothing kept) for a table this host
/// can't read (another version's): that stylesheet is fetched as before.
pub fn add_table(name: &str, table: Vec<u8>) -> bool {
    if !css::readable(&table) {
        return false;
    }
    if let Ok(mut tables) = TABLES.lock() {
        tables.insert(name.to_string(), std::sync::Arc::from(table));
    }
    true
}

/// The order the app's root layout has its stylesheets in (`set_order`).
static ORDER: std::sync::Mutex<Vec<nav::HeadSheet>> = std::sync::Mutex::new(Vec::new());

/// The tables given so far, and their order, forgotten: they were of an update that didn't start (D-268).
pub fn forget_tables() {
    if let Ok(mut tables) = TABLES.lock() {
        tables.clear();
    }
    if let Ok(mut order) = ORDER.lock() {
        order.clear();
    }
}

/// The stylesheets of the app's root layout, in its order (D-281): `rocx/sheets.txt`, which the build
/// writes beside the tables, a line each: its address, a tab, and its `media` (empty for none).
pub fn set_order(text: &str) {
    let order = text
        .lines()
        .filter_map(|line| line.split_once('\t'))
        .map(|(href, media)| nav::HeadSheet {
            href: href.to_string(),
            media: (!media.is_empty()).then(|| media.to_string()),
        })
        .collect();
    if let Ok(mut kept) = ORDER.lock() {
        *kept = order;
    }
}

/// The stylesheets every page of the app starts with, before any document says its own: those of
/// its root layout there are tables for, in the layout's order. A build without that file (an
/// update older than it) has one stylesheet, the app's own, which its pages link as `/rocx/<name>`.
/// A phone that draws its pages without their documents (D-160) styles them with these, whatever
/// the page's `<head>` says (a `<NoHydration>` the phone renders empty).
pub fn first_sheets() -> Vec<nav::HeadSheet> {
    let order = ORDER.lock().map(|order| order.clone()).unwrap_or_default();
    if order.is_empty() {
        return table_names()
            .into_iter()
            .map(|name| nav::HeadSheet { href: format!("/rocx/{name}"), media: None })
            .collect();
    }
    order.into_iter().filter(|sheet| table_for(&sheet.href).is_some()).collect()
}

thread_local! {
    /// The app's own stylesheets, in its root layout's order (`own_sheets`).
    static OWN: RefCell<Vec<nav::HeadSheet>> = const { RefCell::new(Vec::new()) };
}

/// The app's own stylesheets (`first_sheets`), as it starts: a newer server's documents link other
/// builds of them, which don't take their place (D-282).
pub fn own_sheets(sheets: Vec<nav::HeadSheet>) {
    OWN.with(|own| *own.borrow_mut() = sheets);
}

/// The stylesheets a document's `<head>` links (`linked`), as this app applies them. A document that
/// lacks one of the app's own is another build's (D-282): the app's come first then, in its own
/// order, and of the document's only those the app has no build of add to them (`tables_of`).
fn applied(linked: Vec<nav::HeadSheet>) -> Vec<nav::HeadSheet> {
    OWN.with(|own| {
        let own = own.borrow();
        if own.iter().all(|sheet| linked.iter().any(|each| each.href == sheet.href)) {
            return linked;
        }
        own.iter().cloned().chain(linked).collect()
    })
}

/// The compiled tables a stylesheet's URL is read from, by their files' names: its own, or, where
/// the app has another build of that file, the app's (D-282; `/theme-<another hash>.css`: the
/// server is newer than the app). None for one the app has none of: it is fetched.
fn tables_of(href: &str) -> Vec<String> {
    let path = href.split(['?', '#']).next().unwrap_or(href);
    let file = path.rsplit('/').next().unwrap_or(path);
    if table_for(href).is_some() {
        return vec![file.to_string()];
    }
    let Some(plain) = without_hash(path) else { return Vec::new() };
    OWN.with(|own| {
        own.borrow()
            .iter()
            .filter(|sheet| without_hash(&sheet.href).as_ref() == Some(&plain))
            .filter(|sheet| table_for(&sheet.href).is_some())
            .filter_map(|sheet| sheet.href.rsplit('/').next().map(str::to_string))
            .collect()
    })
}

/// `/css/theme.css` for `/css/theme-0123456789abcdef.css`: an address without the hash `rocx build`
/// puts in it (D-281). None for one with none.
fn without_hash(path: &str) -> Option<String> {
    let (lead, extension) = path.rsplit_once('.')?;
    let (name, hash) = lead.rsplit_once('-')?;
    let hashed =
        hash.len() == 16 && hash.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'));
    hashed.then(|| format!("{name}.{extension}"))
}

/// The names of the stylesheets compiled for the app (D-156).
fn table_names() -> Vec<String> {
    TABLES.lock().map(|tables| tables.keys().cloned().collect()).unwrap_or_default()
}

/// The compiled table for a stylesheet's URL, by its file's name.
fn table_for(href: &str) -> Option<std::sync::Arc<[u8]>> {
    let file = href.split(['?', '#']).next()?.rsplit('/').next()?;
    TABLES.lock().ok()?.get(file).cloned()
}

/// Tags whose element is replaced by what the phone shows (an inline box of its own).
const REPLACED: [&str; 12] = [
    "img", "svg", "input", "textarea", "select", "button", "video", "canvas", "iframe", "progress",
    "meter", "audio",
];

/// A piece of a line's inline content: text, with the style of the inline element it is in.
#[derive(Clone)]
struct Piece {
    /// The node it starts at (its id, for an anonymous view made of it).
    key: u64,
    text: String,
    style: Rc<Computed>,
    /// The element a tap on it goes to (a link, or one listening for clicks).
    link: Option<u64>,
    /// `text-decoration` of it and the inline elements it is in.
    decoration: Option<String>,
    /// For a gap (an inline element's horizontal margin, border and padding at its start or end):
    /// its width in px; its text is one object character the applier draws as that much room.
    gap: f32,
}

/// What a child is to its parent's layout.
enum Item {
    Pieces(Vec<Piece>),
    /// A box in the flow: a block (true), or an inline box (false).
    Box(u64, bool),
    /// A box out of the flow (absolute, fixed).
    Out(u64),
}

struct Projection<'a> {
    engine: &'a Engine,
    dom: &'a Dom,
    sheet: &'a css::Sheet,
    views: &'a mut HashMap<u64, Rc<View>>,
    values: &'a crate::fx::HashMap<NodeId, String>,
    focus: (Option<NodeId>, Option<NodeId>),
    warnings: &'a mut Vec<String>,
    /// Each view's layout parent.
    parents: HashMap<u64, u64>,
    /// What the last projection made, to take again what didn't change (`Kept`): the document's
    /// version then, its views, its elements' entries; this projection's entries; the views made
    /// so far, in order; whether the element being projected may take its children's again.
    last: u64,
    old: &'a HashMap<u64, Rc<View>>,
    old_kept: crate::fx::HashMap<NodeId, Kept>,
    kept: crate::fx::HashMap<NodeId, Kept>,
    made: Vec<u64>,
    may_reuse: bool,
}

/// What an element's projection made (D-137): its item, the views of it and everything in it, their
/// layout parents, its computed styles. Taken again as it is when nothing it comes from changed: its
/// subtree, its parent's styles and the context its selectors see (its siblings, its ancestors).
impl Projection<'_> {
    /// Boxes that only lay their children out made `flat`: the phone gets no view for them, their
    /// children go to the view above in their place, moved by where they are (as React Native's
    /// view flattening). A box keeps its view if anything of it is drawn or heard: a paint or any
    /// other property, a transform, what moves it, a view transition's name, a place out of the
    /// flow, a custom element's tag (its phone half draws in its view), a listener, or a rule that
    /// styles it pressed (`:active`: a press on its bare part would land on the view above).
    /// A view taken again from the last projection was decided then.
    fn flatten(&mut self, root: u64) {
        #[cfg(test)]
        if !FLATTEN.with(|on| on.get()) {
            return;
        }
        let ids: Vec<u64> =
            self.views.keys().copied().filter(|id| *id != root && *id & !LOW == 0).collect();
        for id in ids {
            let view = &self.views[&id];
            if view.kind != "box" || self.old.get(&id).is_some_and(|old| Rc::ptr_eq(old, view)) {
                continue;
            }
            if !view.props.is_empty()
                || view.transform.is_some()
                || view.motion.is_some()
                || view.named
                || view.style.position.is_out_of_flow()
                || view.tag.contains('-')
            {
                continue;
            }
            let Some(node) = node_of(id) else { continue };
            if self.engine.listens_any(node)
                || (self.sheet.has_active()
                    && self
                        .sheet
                        .styles_active(El { focus: (self.focus.0, Some(node)), ..self.el(node) }))
            {
                continue;
            }
            Rc::make_mut(self.views.get_mut(&id).expect("a view")).kind = "flat";
        }
    }

    /// Subgrids' columns (D-141): each takes its layout parent's tracks, their names, and its gap
    /// unless it has its own.
    fn subgrids(&mut self) {
        let wanted: Vec<(u64, u64, bool)> = self
            .views
            .iter()
            .filter_map(|(id, view)| {
                view.subgrid
                    .and_then(|own_gap| self.parents.get(id).map(|parent| (*id, *parent, own_gap)))
            })
            .collect();
        for (id, parent, own_gap) in wanted {
            let Some(from) = self.views.get(&parent) else { continue };
            let (columns, names, gap) = (
                from.style.grid_template_columns.clone(),
                from.style.grid_template_column_names.clone(),
                from.style.gap.width,
            );
            if let Some(view) = self.views.get_mut(&id) {
                let gap = if own_gap { view.style.gap.width } else { gap };
                if view.style.grid_template_columns != columns
                    || view.style.grid_template_column_names != names
                    || view.style.gap.width != gap
                {
                    let view = Rc::make_mut(view);
                    view.style.grid_template_columns = columns;
                    view.style.grid_template_column_names = names;
                    view.style.gap.width = gap;
                }
            }
        }
    }
}

struct Kept {
    items: bool,
    item: (u64, bool, bool),
    ids: Vec<u64>,
    parents: Vec<(u64, u64)>,
    computed: Rc<Computed>,
}

#[cfg(test)]
thread_local! {
    /// Whether layout-only boxes are made flat (the tests compare with them kept).
    static FLATTEN: std::cell::Cell<bool> = const { std::cell::Cell::new(true) };
}

thread_local! {
    /// The last projection's entries, the document's version then, its stylesheet, what fields
    /// held and where the focus was.
    static KEPT: RefCell<(crate::fx::HashMap<NodeId, Kept>, u64, Option<Rc<css::Sheet>>, crate::fx::HashMap<NodeId, String>, (Option<NodeId>, Option<NodeId>), Option<css::Media>)> = RefCell::new(Default::default());
}

impl<'a> Projection<'a> {
    /// A view made in this projection.
    fn put(&mut self, id: u64, view: View) {
        self.views.insert(id, Rc::new(view));
        self.made.push(id);
    }

    /// An element's views from the last projection, taken again; false if one is missing.
    fn take_again(&mut self, kept: &Kept) -> bool {
        for id in &kept.ids {
            let Some(view) = self.old.get(id) else { return false };
            self.views.insert(*id, view.clone());
            self.made.push(*id);
        }
        for (child, parent) in &kept.parents {
            self.parents.insert(*child, *parent);
        }
        // The entries of the elements inside it come along: a later change in one of them takes
        // the rest again too (without them, everything in it would be projected anew).
        for id in &kept.ids {
            if *id & !LOW == 0
                && let Some(node) = node_of(*id)
                && let Some(entry) = self.old_kept.remove(&node)
            {
                self.kept.insert(node, entry);
            }
        }
        true
    }

    fn el(&self, node: NodeId) -> El<'a> {
        El { dom: self.dom, node, values: self.values, focus: self.focus }
    }

    fn inline_style(&self, node: NodeId) -> &'a [(String, String)] {
        self.dom.styles(node)
    }

    fn compute(&self, node: NodeId, parent: &Computed) -> Computed {
        self.sheet.compute(self.el(node), parent, self.inline_style(node), None)
    }

    fn warn(&mut self, said: String) {
        if !self.warnings.contains(&said) {
            self.warnings.push(said);
        }
    }

    /// The root element's view (the page), its canvas colour on it.
    fn root(&mut self, node: NodeId, top: &Computed) -> u64 {
        let computed = Rc::new(self.compute(node, top));
        let id = self.element(node, computed.clone()).unwrap_or(native_id(node));
        self.keep(node, false, (id, true, false), 0, computed);
        // The canvas: the root element's background, or else the body's, under the whole screen.
        let background = |views: &HashMap<u64, Rc<View>>, id: u64| {
            views.get(&id).and_then(|view| view.props.get("style.background")).cloned()
        };
        let body = self.views.get(&id).and_then(|view| {
            view.flow
                .iter()
                .copied()
                .find(|child| self.views.get(child).is_some_and(|child| child.tag == "body"))
        });
        let canvas = background(self.views, id)
            .or_else(|| body.and_then(|body| background(self.views, body)));
        if let Some(view) = self.views.get_mut(&id) {
            let view = Rc::make_mut(view);
            view.props.insert("canvas".into(), canvas.unwrap_or_else(|| "#ffffffff".into()));
            view.props.remove("style.background");
        }
        id
    }

    /// Whether a box of this display holds its children as items (flex, grid).
    fn items_of(display: &str) -> bool {
        layout::lays_out_items(display)
    }

    /// An element's view (and its children's); none for one that shows nothing.
    fn element(&mut self, node: NodeId, computed: Rc<Computed>) -> Option<u64> {
        let tag = self.dom.tag(node)?.to_string();
        if computed.hidden() {
            return None;
        }
        let id = native_id(node);
        let attr = |name: &str| self.dom.attr(node, name).map(str::to_string);
        let mut view = View::new("box", &tag);
        let display = computed.display().to_string();
        let mut role = Role::Element;
        match tag.as_str() {
            "input" => {
                let kind = attr("type").unwrap_or_default().to_ascii_lowercase();
                if kind == "checkbox" || kind == "radio" {
                    view.kind = if kind == "radio" { "radio" } else { "checkbox" };
                    // `appearance: none`: the CSS draws it, not the platform (D-139).
                    if computed
                        .get("appearance")
                        .or_else(|| computed.get("-webkit-appearance"))
                        .is_some_and(|look| look == "none")
                    {
                        view.props.insert("appearance".into(), "none".into());
                    }
                    // A tap's state until the app sets it (`engine::dispatch`, D-138).
                    let checked = self
                        .engine
                        .values
                        .get(&node)
                        .map(|now| now == "true")
                        .unwrap_or_else(|| attr("checked").is_some());
                    view.props.insert("checked".into(), flag(checked));
                    view.props.insert("type".into(), kind);
                    // Its checked face's colour (D-141).
                    if let Some(accent) = computed
                        .get("accent-color")
                        .filter(|value| *value != "auto")
                        .and_then(css::colour)
                    {
                        view.props.insert("accent".into(), accent);
                    }
                    view.content = Content::Field { width: 13.0, height: 13.0 };
                } else if kind == "hidden" {
                    return None;
                } else if kind == "file" {
                    // D-139: a button that opens the system's picker (`controls::activation`), saying
                    // what it holds, as a browser's file input does.
                    let files = controls::files_of(node);
                    let said = match files.len() {
                        0 => if attr("multiple").is_some() {
                            "Choose files"
                        } else {
                            "Choose a file"
                        }
                        .to_string(),
                        1 => files[0].name.clone(),
                        n => format!("{n} files"),
                    };
                    view.kind = "text";
                    let piece = Piece {
                        key: native_id(node),
                        text: said,
                        style: computed.clone(),
                        link: None,
                        decoration: None,
                        gap: 0.0,
                    };
                    self.text_view(&mut view, &[piece], &computed, true, true);
                    view.props.insert("click".into(), "true".into());
                } else {
                    view.kind = "input";
                    view.props.insert(
                        "value".into(),
                        self.values
                            .get(&node)
                            .cloned()
                            .or_else(|| attr("value"))
                            .unwrap_or_default(),
                    );
                    view.props
                        .insert("placeholder".into(), attr("placeholder").unwrap_or_default());
                    view.props.insert("type".into(), kind);
                    self.field_props(node, &mut view);
                    self.placeholder(node, &computed, &mut view);
                    // A field's line is the font's own (`normal`), whatever its line-height, as a
                    // browser's is.
                    view.content = Content::Field {
                        width: computed.font_size * 10.0,
                        height: (computed.font_size * 1.2).ceil(),
                    };
                }
            }
            "select" => {
                // D-139: the chosen option's label, as text; a tap opens the phone's own list of
                // the options (`options`), and a choice is the select's `input` and `change`.
                view.kind = "select";
                let value = controls::value_of(self.dom, self.values, node);
                let mut options = Vec::new();
                let mut label = String::new();
                for option in controls::options_of(self.dom, node) {
                    let own = controls::option_value(self.dom, option);
                    let text = attr_of(self.dom, option, "label").unwrap_or_else(|| {
                        controls::text_of(self.dom, option)
                            .split_whitespace()
                            .collect::<Vec<_>>()
                            .join(" ")
                    });
                    let group = parent_tag(self.dom, option, "optgroup")
                        .and_then(|group| attr_of(self.dom, group, "label"))
                        .unwrap_or_default();
                    let disabled = self.dom.attr(option, "disabled").is_some()
                        || parent_tag(self.dom, option, "optgroup")
                            .is_some_and(|group| self.dom.attr(group, "disabled").is_some());
                    if label.is_empty() && own == value {
                        label = text.clone();
                    }
                    options.push(format!(
                        "{{\"label\":{},\"value\":{},\"group\":{},\"disabled\":{disabled}}}",
                        json::quoted(&text),
                        json::quoted(&own),
                        json::quoted(&group)
                    ));
                }
                view.props.insert("options".into(), format!("[{}]", options.join(",")));
                view.props.insert("value".into(), value);
                if label.is_empty() {
                    label = "\u{a0}".into();
                }
                let piece = Piece {
                    key: native_id(node),
                    text: label,
                    style: computed.clone(),
                    link: None,
                    decoration: None,
                    gap: 0.0,
                };
                self.text_view(&mut view, &[piece], &computed, true, true);
                view.props.insert("style.nowrap".into(), "true".into());
                self.field_props(node, &mut view);
            }
            "textarea" => {
                view.kind = "textarea";
                // What was typed, else its `value`, else its text: what a form sends.
                let value = controls::value_of(self.dom, self.values, node);
                view.props.insert("value".into(), value);
                view.props.insert("placeholder".into(), attr("placeholder").unwrap_or_default());
                self.field_props(node, &mut view);
                self.placeholder(node, &computed, &mut view);
                let rows = attr("rows").and_then(|rows| rows.parse::<f32>().ok()).unwrap_or(2.0);
                let line = computed.line_height().unwrap_or(computed.font_size * 1.2);
                view.content = Content::Field {
                    width: computed.font_size * 10.0,
                    height: (line * rows).ceil(),
                };
            }
            "img" => {
                // D-139: the source a browser on this screen picks, its file loaded off the main
                // thread; its size in pixels (over its density) is the element's natural size.
                view.kind = "image";
                view.props.insert("alt".into(), attr("alt").unwrap_or_default());
                let screen = SCREEN.with(|screen| *screen.borrow());
                let media = css::Media {
                    width: screen.width,
                    height: screen.height,
                    dark: screen.dark,
                    reduced: screen.reduced,
                };
                let picked = media::pick(
                    attr("src").as_deref(),
                    attr("srcset").as_deref(),
                    attr("sizes").as_deref(),
                    crate::density(),
                    media,
                );
                let mut natural = None;
                if let Some((url, density)) = picked {
                    match media::image(&self.resolve(&url), node) {
                        media::Image::Ready { path, width, height } => {
                            view.props.insert("src".into(), path);
                            natural = Some((width as f32 / density, height as f32 / density));
                            view.props.insert(
                                "natural".into(),
                                format!("{} {}", width as f32 / density, height as f32 / density),
                            );
                        }
                        // An SVG file (D-162): drawn as an inline <svg> is, its drawing made once as
                        // it loaded (`svg_image`), fitted into the box as the shells fit a viewBox.
                        media::Image::Svg(file) => {
                            view.kind = "svg";
                            view.props.insert("svg".into(), file.drawing.clone());
                            natural = Some((file.width / density, file.height / density));
                        }
                        _ => {}
                    }
                }
                view.props
                    .insert("fit".into(), computed.get("object-fit").unwrap_or("fill").to_string());
                view.props.insert(
                    "position".into(),
                    media::position(computed.get("object-position"), computed.ctx),
                );
                view.content = self.replaced_size(node, natural, None);
            }
            "video" => {
                // D-139: a native player; its poster (an image, loaded as an <img>'s) shown until it
                // plays, its natural size the video's once the player knows it, else the poster's.
                view.kind = "video";
                if let Some(src) =
                    attr("src").filter(|src| !src.is_empty()).or_else(|| self.source_of(node))
                {
                    view.props.insert("src".into(), self.resolve(&src));
                }
                let mut natural = None;
                if let Some(poster) = attr("poster").filter(|poster| !poster.is_empty())
                    && let media::Image::Ready { path, width, height } =
                        media::image(&self.resolve(&poster), node)
                {
                    view.props.insert("poster".into(), path);
                    natural = Some((width as f32, height as f32));
                }
                if let Some(src) = view.props.get("src")
                    && let Some((width, height)) = media::video_size(src)
                {
                    natural = Some((width as f32, height as f32));
                }
                for flag in ["controls", "muted", "loop", "autoplay"] {
                    if attr(flag).is_some() {
                        view.props.insert(flag.into(), "true".into());
                    }
                }
                view.props.insert(
                    "fit".into(),
                    computed.get("object-fit").unwrap_or("contain").to_string(),
                );
                view.content = self.replaced_size(node, natural, Some((300.0, 150.0)));
            }
            "svg" => {
                view.kind = "svg";
                let drawing = self.svg(node, &computed);
                let ratio = drawing.view_box.map(|[_, _, w, h]| if w > 0.0 { h / w } else { 0.0 });
                let size = |name: &str| {
                    attr(name).and_then(|value| {
                        css::length(&value, computed.font_size, 16.0)
                            .or_else(|| value.trim().parse::<f32>().ok())
                    })
                };
                let (width, height) = (size("width"), size("height"));
                let (width, height) = match (width, height, ratio) {
                    (Some(w), Some(h), _) => (w, h),
                    (Some(w), None, Some(r)) => (w, w * r),
                    (None, Some(h), Some(r)) if r > 0.0 => (h / r, h),
                    (Some(w), None, None) => (w, 150.0),
                    (None, Some(h), None) => (300.0, h),
                    _ => (300.0, ratio.map(|r| 300.0 * r).unwrap_or(150.0)),
                };
                view.content = Content::Fixed { width, height };
                view.props.insert("svg".into(), drawing.json());
            }
            _ => {}
        }
        // Its children's projections may be taken again if it, its children's attributes and its
        // styles didn't change (their selectors and inheritance see the same).
        let saved = self.may_reuse;
        self.may_reuse = saved
            && self.dom.nodes[node].changed <= self.last
            && self.old_kept.get(&node).is_some_and(|kept| *kept.computed == *computed)
            && !self.dom.children(node).any(|child| self.dom.nodes[child].changed > self.last)
            && !(self.dom.nodes[node].inside > self.last && self.sheet.has_context(self.el(node)));
        if view.kind == "box" {
            // A box: what it holds makes it a text view, a line of inline boxes, or a box of blocks.
            let items = self.items(node, &computed, Self::items_of(&display));
            let only_text = items.iter().all(|item| matches!(item, Item::Pieces(_)));
            let pieces: Vec<Piece> = items
                .iter()
                .filter_map(|item| {
                    if let Item::Pieces(pieces) = item { Some(pieces.clone()) } else { None }
                })
                .flatten()
                .collect();
            if only_text && !Self::items_of(&display) && has_text(&pieces, &computed) {
                view.kind = "text";
                self.text_view(&mut view, &pieces, &computed, true, true);
            } else if only_text && Self::items_of(&display) && has_text(&pieces, &computed) {
                // A flex or grid box of text alone: its text is one anonymous item.
                let anon = self.anonymous_text(&pieces, &computed, true, true);
                view.flow = anon.into_iter().collect();
            } else {
                let has_block = items.iter().any(|item| matches!(item, Item::Box(_, true)));
                let has_inline_box = items.iter().any(|item| matches!(item, Item::Box(_, false)));
                if Self::items_of(&display) {
                    view.flow = self.as_items(items, &computed);
                    // `order` (Taffy has none): the items laid out, and drawn, in its order.
                    view.flow.sort_by_key(|child| {
                        self.views.get(child).map(|child| child.order).unwrap_or(0)
                    });
                } else if !has_block && has_inline_box {
                    role = Role::Line;
                    view.flow = self.line(items, &computed);
                } else {
                    view.flow = self.blocks(items, &computed);
                }
                if is_scroller(&computed) {
                    // Its scroll told to the host (`scroll` events) when something listens.
                    // `on:inview` and `on:passing` (D-198): any scroll may move what watches its place.
                    if self.engine.listens(node, "scroll")
                        || self.engine.listens(node, "viewport")
                        || self.engine.places_watched
                    {
                        view.props.insert("watch".into(), "true".into());
                    }
                    view.kind = match (
                        scrolls(computed.get("overflow-x")),
                        scrolls(computed.get("overflow-y")),
                    ) {
                        (true, true) => "scrollxy",
                        (true, false) => "scrollx",
                        _ => "scrolly",
                    };
                }
            }
        }
        self.may_reuse = saved;
        if self.clickable(node, &tag) {
            view.props.insert("click".into(), "true".into());
        }
        // A finger's pointer events (pointer.rs), on the element or in its `<svg>`: how a finger
        // may scroll from it (`touch-action`).
        if pointer::heard(self.engine, node)
            || (view.kind == "svg" && !self.pointed_shapes(node).is_empty())
        {
            let action = self.touch_action(node, &computed);
            view.props.insert("pointer".into(), action);
        }
        // What a keyboard's Tab reaches (D-142): links, buttons, summaries, what has a `tabindex`.
        if matches!(view.kind, "box" | "text") && self.focusable(node, &tag) {
            view.props.insert("focusable".into(), "true".into());
        }
        // D-139: a double tap is a `dblclick` (after its two clicks, as a browser's).
        if self.engine.listens(node, "dblclick") {
            view.props.insert("click".into(), "true".into());
            view.props.insert("dblclick".into(), "true".into());
        }
        if attr("disabled").is_some() {
            view.props.insert("disabled".into(), "true".into());
        }
        view.style = layout::style(&computed, role, computed.get("text-align"));
        if computed.get("display") == Some("grid")
            && computed
                .get("grid-template-columns")
                .is_some_and(|tracks| tracks.trim() == "subgrid")
        {
            view.subgrid = Some(computed.get("column-gap").is_some_and(|gap| gap != "normal"));
        }
        // Replaced elements: a percentage size of theirs adds nothing to their container's
        // intrinsic size (CSS sizing's compressible rule), as a browser's.
        match view.kind {
            "svg" | "image" | "video" => view.style.item_is_replaced = true,
            "input" | "textarea" | "checkbox" | "radio" | "select" => {
                view.style.item_is_compressible_replaced = true
            }
            _ => {}
        }
        if matches!(view.kind, "svg" | "image" | "video")
            && view.style.aspect_ratio.is_none()
            && let Content::Fixed { width, height } = view.content
            && width > 0.0
            && height > 0.0
        {
            view.style.aspect_ratio = Some(width / height);
        }
        self.paint(&mut view, &computed);
        self.moves(node, &mut view, &computed);
        view.named = computed.get("view-transition-name").is_some_and(|name| name != "none");
        // A screen reader's name for the view (D-161: TalkBack's `contentDescription`, VoiceOver's
        // `accessibilityLabel`): its element's `aria-label`, on what a person reaches (a tap, the
        // keyboard, a control, an image, `role="img"`). A box that only lays out stays flat (D-155).
        if let Some(label) = attr("aria-label").filter(|label| !label.trim().is_empty())
            && (view.props.contains_key("click")
                || view.props.contains_key("focusable")
                || !matches!(view.kind, "box" | "text")
                || attr("role").as_deref() == Some("img"))
        {
            view.props.insert("label".into(), label);
        }
        // A tappable view's feedback while pressed (D-142): the platform's ripple, unless the page
        // gives one of its own.
        if view.props.get("click").is_some_and(|click| click == "true")
            && matches!(view.kind, "box" | "text")
            && let Some(colour) = self.press(node, &computed)
        {
            view.props.insert("press".into(), colour);
        }
        view.order = computed.get("order").and_then(|order| order.trim().parse().ok()).unwrap_or(0);
        view.container = computed
            .get("container-type")
            .or_else(|| computed.get("container"))
            .is_some_and(|kind| kind.contains("size"));
        if matches!(view.kind, "input" | "textarea") {
            view.props.extend(text_props(&computed));
        }
        for child in view.flow.clone() {
            self.parents.insert(child, id);
        }
        self.put(id, view);
        Some(id)
    }

    /// A field's attributes the phone's field follows (D-139): `maxlength`, `readonly`, `required`,
    /// `autofocus`, `inputmode`, `enterkeyhint`, `min`, `max`, `autocomplete`, `autocapitalize`, and the
    /// message a form that wasn't sent left beside it (`invalid`).
    fn field_props(&self, node: NodeId, view: &mut View) {
        for name in [
            "maxlength", "readonly", "required", "autofocus", "inputmode", "enterkeyhint", "min",
            "max", "autocomplete", "autocapitalize", "multiple",
        ] {
            if let Some(value) = self.dom.attr(node, name) {
                view.props.insert(
                    name.into(),
                    if value.is_empty() { "true".into() } else { value.to_string() },
                );
            }
        }
        if let Some(said) = controls::invalid_message(node) {
            view.props.insert("invalid".into(), said);
        }
    }

    /// A field's hint colour, from `::placeholder`.
    fn placeholder(&mut self, node: NodeId, computed: &Computed, view: &mut View) {
        let hint = self.sheet.compute(self.el(node), computed, &[], Some(Pseudo::Placeholder));
        if hint.get("color").is_some() {
            view.props.insert("style.hint".into(), values::argb(hint.color));
        }
    }

    /// A URL the page names (`src`, `poster`), as the phone asks for it: the page's server's for a
    /// path or a relative one, a picked file's (`blob:file://…`, without its `blob:`) or another site's as it is.
    fn resolve(&self, url: &str) -> String {
        let url = match url.strip_prefix("blob:") {
            Some(file) if file.starts_with("file://") => file,
            _ => url,
        };
        if url.starts_with("file://") || url.starts_with("http://") || url.starts_with("https://") {
            return url.to_string();
        }
        if url.starts_with('/') {
            return self.engine.full_url(url);
        }
        let page = self.engine.full_url(&self.engine.path);
        crate::url::Url::parse(&page)
            .and_then(|page| page.join(url))
            .map(|url| url.href())
            .unwrap_or_else(|| self.engine.full_url(url))
    }

    /// A `<video>`'s first `<source src>`.
    fn source_of(&self, node: NodeId) -> Option<String> {
        self.dom
            .children(node)
            .find(|&child| self.dom.tag(child) == Some("source"))
            .and_then(|source| self.dom.attr(source, "src"))
            .map(str::to_string)
    }

    /// A replaced element's size for layout: its `width` and `height` attributes (HTML's
    /// presentational hints, which CSS overrides), else its natural size (`natural`, once known),
    /// one side from the other by its ratio; `fallback` when neither says (a video's 300 by 150).
    fn replaced_size(
        &self,
        node: NodeId,
        natural: Option<(f32, f32)>,
        fallback: Option<(f32, f32)>,
    ) -> Content {
        let size = |name: &str| {
            self.dom
                .attr(node, name)
                .and_then(|value| value.trim().trim_end_matches("px").parse::<f32>().ok())
                .filter(|value| *value >= 0.0)
        };
        let ratio = match (size("width"), size("height")) {
            (Some(w), Some(h)) if w > 0.0 && h > 0.0 => Some(w / h),
            _ => natural.filter(|(w, h)| *w > 0.0 && *h > 0.0).map(|(w, h)| w / h),
        };
        let (width, height) = match (size("width"), size("height"), natural.or(fallback)) {
            (Some(w), Some(h), _) => (w, h),
            (Some(w), None, _) => (w, ratio.map(|r| w / r).unwrap_or(0.0)),
            (None, Some(h), _) => (ratio.map(|r| h * r).unwrap_or(0.0), h),
            (None, None, Some((w, h))) => (w, h),
            (None, None, None) => (0.0, 0.0),
        };
        Content::Fixed { width, height }
    }

    /// Whether the element takes the keyboard's focus (D-142, HTML's focusable areas): a link, a
    /// button, a summary, one with a `tabindex` of 0 or more; not a disabled one.
    fn focusable(&self, node: NodeId, tag: &str) -> bool {
        if self.dom.attr(node, "disabled").is_some() {
            return false;
        }
        match self.dom.attr(node, "tabindex").and_then(|index| index.trim().parse::<i32>().ok()) {
            Some(index) => index >= 0,
            None => {
                matches!(tag, "button" | "summary")
                    || (tag == "a" && self.dom.attr(node, "href").is_some())
            }
        }
    }

    /// The `<rect>`s of an `<svg>` that hear a finger themselves, in drawing order.
    fn pointed_shapes(&self, svg: NodeId) -> Vec<NodeId> {
        pointed_shapes(self.engine, svg)
    }

    /// Which way a finger on the element scrolls rather than points (`touch-action`): `pan-x`,
    /// `pan-y`, `none`, or `auto` for either. An `<svg>`'s is its first listening shape's, when it
    /// has none of its own.
    fn touch_action(&mut self, node: NodeId, computed: &Rc<Computed>) -> String {
        let mut said = computed.get("touch-action").map(str::to_string);
        if said.is_none()
            && let Some(&shape) = self.pointed_shapes(node).first()
        {
            let mut above = Vec::new();
            let mut at = self.dom.nodes[shape].parent();
            while let Some(up) = at.filter(|up| *up != node) {
                above.push(up);
                at = self.dom.nodes[up].parent();
            }
            let mut styles = computed.clone();
            for up in above.into_iter().rev().chain([shape]) {
                styles = Rc::new(self.compute(up, &styles));
            }
            said = styles.get("touch-action").map(str::to_string);
        }
        let said = said.unwrap_or_default();
        let has = |word: &str| said.split_whitespace().any(|each| each == word);
        match (has("pan-x"), has("pan-y")) {
            (true, false) => "pan-x",
            (false, true) => "pan-y",
            (false, false) if has("none") || has("pinch-zoom") => "none",
            _ => "auto",
        }
        .to_string()
    }

    /// Whether a tap on the element goes to it: a link, a button, a label, a summary, or an
    /// element with a click handler.
    fn clickable(&self, node: NodeId, tag: &str) -> bool {
        matches!(tag, "button" | "label" | "summary")
            || (tag == "a" && self.dom.attr(node, "href").is_some())
            || self.engine.listens(node, "click")
            || self.dom.attr(node, "role").is_some_and(|role| {
                matches!(
                    role,
                    "button" | "link" | "tab" | "menuitem" | "option" | "checkbox" | "switch"
                )
            })
    }

    /// An element's children as its layout sees them: runs of inline content, boxes in the flow
    /// (blocks, or inline boxes), and boxes out of it; `::before` first and `::after` last.
    /// `items`: the element lays its children out as items (flex, grid), each its own box.
    fn items(&mut self, node: NodeId, computed: &Rc<Computed>, items: bool) -> Vec<Item> {
        let mut out: Vec<Item> = Vec::new();
        let mut pieces: Vec<Piece> = Vec::new();
        if computed.is("display", "list-item") {
            self.marker(node, computed, &mut pieces);
        }
        self.pseudo(node, computed, Pseudo::Before, items, &mut pieces, &mut out);
        self.children_items(node, computed, items, &mut pieces, &mut out);
        self.pseudo(node, computed, Pseudo::After, items, &mut pieces, &mut out);
        if !pieces.is_empty() {
            out.push(Item::Pieces(pieces));
        }
        out
    }

    fn children_items(
        &mut self,
        node: NodeId,
        computed: &Rc<Computed>,
        items: bool,
        pieces: &mut Vec<Piece>,
        out: &mut Vec<Item>,
    ) {
        let children: Vec<NodeId> = self.dom.children(node).collect();
        for child in children {
            match &self.dom.nodes[child].kind {
                Kind::Text(text) => {
                    pieces.push(Piece {
                        key: native_id(child),
                        text: text.clone(),
                        style: computed.clone(),
                        link: None,
                        decoration: None,
                        gap: 0.0,
                    });
                    continue;
                }
                Kind::Element { .. } => {}
                Kind::Fragment => {
                    self.children_items(child, computed, items, pieces, out);
                    continue;
                }
                Kind::Comment(_) => continue,
            }
            let tag = self.dom.tag(child).unwrap_or("").to_string();
            if tag == "br" {
                pieces.push(Piece {
                    key: native_id(child),
                    text: "\u{2028}".into(),
                    style: computed.clone(),
                    link: None,
                    decoration: None,
                    gap: 0.0,
                });
                continue;
            }
            // Nothing it comes from changed: what the last projection made of it, again.
            if self.may_reuse
                && self.dom.nodes[child].inside <= self.last
                && let Some(kept) = self.old_kept.remove(&child)
            {
                if kept.items == items && self.take_again(&kept) {
                    if !pieces.is_empty() {
                        out.push(Item::Pieces(std::mem::take(pieces)));
                    }
                    let (id, block, positioned) = kept.item;
                    out.push(if positioned { Item::Out(id) } else { Item::Box(id, block) });
                    self.kept.insert(child, kept);
                    continue;
                }
                self.old_kept.insert(child, kept);
            }
            let child_computed = Rc::new(self.compute(child, computed));
            let display = child_computed.display().to_string();
            if display == "none" {
                continue;
            }
            if display == "contents" {
                let saved = std::mem::replace(&mut self.may_reuse, false);
                self.children_items(child, &child_computed, items, pieces, out);
                self.may_reuse = saved;
                continue;
            }
            let start = self.made.len();
            let positioned = matches!(child_computed.get("position"), Some("absolute" | "fixed"));
            let replaced = REPLACED.contains(&tag.as_str());
            let block_level = items || positioned || !display.starts_with("inline");
            let atomic = !block_level && (replaced || display != "inline");
            if !block_level && !atomic {
                // Inline: its content joins the line, unless it holds boxes (then it is one itself).
                match self.inline(child, &child_computed) {
                    Some(inline_pieces) => {
                        pieces.extend(inline_pieces);
                        continue;
                    }
                    None => {
                        let holds_blocks = self.holds_blocks(child, &child_computed);
                        if !pieces.is_empty() {
                            out.push(Item::Pieces(std::mem::take(pieces)));
                        }
                        if let Some(id) = self.element(child, child_computed.clone()) {
                            out.push(Item::Box(id, holds_blocks));
                            self.keep(
                                child,
                                items,
                                (id, holds_blocks, false),
                                start,
                                child_computed,
                            );
                        }
                        continue;
                    }
                }
            }
            if !pieces.is_empty() {
                out.push(Item::Pieces(std::mem::take(pieces)));
            }
            if let Some(id) = self.element(child, child_computed.clone()) {
                out.push(if positioned { Item::Out(id) } else { Item::Box(id, block_level) });
                if let Some(view) = self.views.get_mut(&id) {
                    let z = z_of(&child_computed);
                    if view.z != z {
                        Rc::make_mut(view).z = z;
                    }
                }
                self.keep(child, items, (id, block_level, positioned), start, child_computed);
            }
        }
    }

    /// What an element's projection made, kept for the next.
    fn keep(
        &mut self,
        node: NodeId,
        items: bool,
        item: (u64, bool, bool),
        start: usize,
        computed: Rc<Computed>,
    ) {
        let ids = self.made[start..].to_vec();
        let parents =
            ids.iter().filter_map(|id| self.parents.get(id).map(|parent| (*id, *parent))).collect();
        self.kept.insert(node, Kept { items, item, ids, parents, computed });
    }

    /// An inline element's content as pieces, when it is all inline (text, inline elements); none
    /// when it holds a box.
    fn inline(&mut self, node: NodeId, computed: &Rc<Computed>) -> Option<Vec<Piece>> {
        let mut out = Vec::new();
        let link = self.clickable(node, self.dom.tag(node).unwrap_or("")).then(|| native_id(node));
        let decoration =
            computed.get("text-decoration-line").filter(|line| *line != "none").map(|line| {
                format!(
                    "{line} {}",
                    values::argb(
                        computed.colour_of("text-decoration-color").unwrap_or(computed.color)
                    )
                )
            });
        // Its horizontal margin, border and padding: room at its start and end, as an inline box's.
        let room = |side: &str| {
            computed.px(&format!("margin-{side}"), 0.0).unwrap_or(0.0)
                + computed.px(&format!("padding-{side}"), 0.0).unwrap_or(0.0)
                + layout::border_width(computed, side)
        };
        let (start, end) = (room("left"), room("right"));
        if start > 0.5 {
            out.push(Piece {
                key: GAP | native_id(node),
                text: "\u{fffc}".into(),
                style: computed.clone(),
                link: None,
                decoration: None,
                gap: start,
            });
        }
        let before = self.pseudo_text(node, computed, Pseudo::Before);
        if let Some(piece) = before {
            out.push(piece);
        }
        if !self.inline_children(node, computed, &mut out) {
            return None;
        }
        if let Some(piece) = self.pseudo_text(node, computed, Pseudo::After) {
            out.push(piece);
        }
        if end > 0.5 {
            out.push(Piece {
                key: GAP | native_id(node),
                text: "\u{fffc}".into(),
                style: computed.clone(),
                link: None,
                decoration: None,
                gap: end,
            });
        }
        for piece in &mut out {
            if piece.link.is_none() {
                piece.link = link;
            }
            if piece.decoration.is_none() {
                piece.decoration = decoration.clone();
            }
        }
        Some(out)
    }

    fn inline_children(
        &mut self,
        node: NodeId,
        computed: &Rc<Computed>,
        out: &mut Vec<Piece>,
    ) -> bool {
        let children: Vec<NodeId> = self.dom.children(node).collect();
        for child in children {
            match &self.dom.nodes[child].kind {
                Kind::Text(text) => out.push(Piece {
                    key: native_id(child),
                    text: text.clone(),
                    style: computed.clone(),
                    link: None,
                    decoration: None,
                    gap: 0.0,
                }),
                Kind::Fragment => {
                    if !self.inline_children(child, computed, out) {
                        return false;
                    }
                }
                Kind::Comment(_) => {}
                Kind::Element { tag, .. } => {
                    if &**tag == "br" {
                        out.push(Piece {
                            key: native_id(child),
                            text: "\u{2028}".into(),
                            style: computed.clone(),
                            link: None,
                            decoration: None,
                            gap: 0.0,
                        });
                        continue;
                    }
                    let tag = tag.to_string();
                    let child_computed = Rc::new(self.compute(child, computed));
                    let display = child_computed.display();
                    if display == "none" {
                        continue;
                    }
                    if display == "contents" {
                        if !self.inline_children(child, &child_computed, out) {
                            return false;
                        }
                        continue;
                    }
                    if display != "inline"
                        || REPLACED.contains(&tag.as_str())
                        || matches!(child_computed.get("position"), Some("absolute" | "fixed"))
                    {
                        return false;
                    }
                    match self.inline(child, &child_computed) {
                        Some(pieces) => out.extend(pieces),
                        None => return false,
                    }
                }
            }
        }
        true
    }

    /// Whether an element holds a block-level box (an inline one that does is a block, here).
    fn holds_blocks(&self, node: NodeId, computed: &Computed) -> bool {
        self.dom.children(node).any(|child| match &self.dom.nodes[child].kind {
            Kind::Element { tag, .. } => {
                let c = self.compute(child, computed);
                let display = c.display();
                if display == "none" {
                    return false;
                }
                if display == "contents" {
                    return self.holds_blocks(child, &c);
                }
                !display.starts_with("inline")
                    && !REPLACED.contains(&&**tag)
                    && !matches!(c.get("position"), Some("absolute" | "fixed"))
            }
            Kind::Fragment => self.holds_blocks(child, computed),
            _ => false,
        })
    }

    /// A list item's marker, as text at the start of its line (`list-style-type`).
    fn marker(&mut self, node: NodeId, computed: &Rc<Computed>, pieces: &mut Vec<Piece>) {
        let kind = computed.get("list-style-type").unwrap_or("disc").to_string();
        let text = match kind.as_str() {
            "none" => return,
            "disc" => "• ".to_string(),
            "circle" => "◦ ".to_string(),
            "square" => "▪ ".to_string(),
            quoted if quoted.starts_with('"') || quoted.starts_with('\'') => {
                quoted.trim_matches(|c| c == '"' || c == '\'').to_string()
            }
            _ => {
                let el = self.el(node);
                let mut index = 1;
                let mut at = css::Elem::prev(el);
                while let Some(prev) = at {
                    if css::Elem::tag(prev) == "li" {
                        index += 1;
                    }
                    at = css::Elem::prev(prev);
                }
                format!("{index}. ")
            }
        };
        let style = Rc::new(self.sheet.compute(self.el(node), computed, &[], Some(Pseudo::Marker)));
        pieces.push(Piece {
            key: MARKER | native_id(node),
            text,
            style,
            link: None,
            decoration: None,
            gap: 0.0,
        });
    }

    /// A `::before` or `::after` with text and nothing else, as a piece of the line.
    fn pseudo_text(
        &mut self,
        node: NodeId,
        computed: &Rc<Computed>,
        which: Pseudo,
    ) -> Option<Piece> {
        let style = self.sheet.compute(self.el(node), computed, &[], Some(which));
        let text = content(style.get("content")?, self.el(node))?;
        if style.display() != "inline"
            || matches!(style.get("position"), Some("absolute" | "fixed"))
            || text.is_empty()
        {
            return None;
        }
        let bit = if which == Pseudo::Before { BEFORE } else { AFTER };
        Some(Piece {
            key: bit | native_id(node),
            text,
            style: Rc::new(style),
            link: None,
            decoration: None,
            gap: 0.0,
        })
    }

    /// An element's `::before` or `::after`: a piece of its line (text, inline), or a view of its
    /// own (a box: positioned, a block, or shaped by its CSS).
    fn pseudo(
        &mut self,
        node: NodeId,
        computed: &Rc<Computed>,
        which: Pseudo,
        items: bool,
        pieces: &mut Vec<Piece>,
        out: &mut Vec<Item>,
    ) {
        let style = self.sheet.compute(self.el(node), computed, &[], Some(which));
        let Some(text) = style.get("content").and_then(|value| content(value, self.el(node)))
        else {
            return;
        };
        if style.hidden() {
            return;
        }
        let bit = if which == Pseudo::Before { BEFORE } else { AFTER };
        let id = bit | native_id(node);
        let positioned = matches!(style.get("position"), Some("absolute" | "fixed"));
        let display = style.display().to_string();
        if !positioned && !items && display == "inline" && !text.is_empty() {
            pieces.push(Piece {
                key: id,
                text,
                style: Rc::new(style),
                link: None,
                decoration: None,
                gap: 0.0,
            });
            return;
        }
        let mut view =
            View::new("box", if which == Pseudo::Before { "::before" } else { "::after" });
        let style = Rc::new(style);
        if !text.is_empty() {
            view.kind = "text";
            let piece = Piece {
                key: id,
                text,
                style: style.clone(),
                link: None,
                decoration: None,
                gap: 0.0,
            };
            self.text_view(&mut view, &[piece], &style, true, true);
        }
        view.style = layout::style(&style, Role::Element, style.get("text-align"));
        self.paint(&mut view, &style);
        view.z = z_of(&style);
        self.put(id, view);
        if !pieces.is_empty() {
            out.push(Item::Pieces(std::mem::take(pieces)));
        }
        let block = items || positioned || !display.starts_with("inline");
        out.push(if positioned { Item::Out(id) } else { Item::Box(id, block) });
    }

    /// A flex or grid box's children: each box an item, each run of text one anonymous item.
    fn as_items(&mut self, items: Vec<Item>, computed: &Rc<Computed>) -> Vec<u64> {
        let mut out = Vec::new();
        for item in items {
            match item {
                Item::Pieces(pieces) => {
                    if has_text(&pieces, computed) {
                        out.extend(self.anonymous_text(&pieces, computed, true, true));
                    }
                }
                Item::Box(id, _) | Item::Out(id) => out.push(id),
            }
        }
        out
    }

    /// A line of inline boxes and text, its own children (the element is the line).
    fn line(&mut self, items: Vec<Item>, computed: &Rc<Computed>) -> Vec<u64> {
        let count = items.len();
        let mut out = Vec::new();
        let inline_box = |item: Option<&Item>| matches!(item, Some(Item::Box(_, false)));
        let items: Vec<Item> = items;
        for (at, item) in items.iter().enumerate() {
            match item {
                Item::Pieces(pieces) => {
                    if has_text(pieces, computed) {
                        out.extend(self.anonymous_text(pieces, computed, at == 0, at + 1 == count));
                    } else if at > 0
                        && inline_box(items.get(at - 1))
                        && inline_box(items.get(at + 1))
                        && pieces.iter().any(|piece| !piece.text.is_empty())
                    {
                        // Whitespace between two inline boxes: a space's width between them.
                        if let Some(first) = pieces.first() {
                            let id = ANON | first.key;
                            let mut space = View::new("box", "space");
                            space.style = layout::style(computed, Role::Anonymous, None);
                            space.style.size.width =
                                taffy::Dimension::length((first.style.font_size * 0.27).round());
                            space.style.flex_shrink = 0.0;
                            self.put(id, space);
                            out.push(id);
                        }
                    }
                }
                Item::Box(id, _) | Item::Out(id) => out.push(*id),
            }
        }
        out
    }

    /// A block box's children: blocks as they are, the inline content between them in anonymous
    /// boxes (text, or a line when it holds inline boxes).
    fn blocks(&mut self, items: Vec<Item>, computed: &Rc<Computed>) -> Vec<u64> {
        let mut out = Vec::new();
        let mut run: Vec<Item> = Vec::new();
        for item in items {
            match item {
                Item::Box(id, true) => {
                    self.flush_run(&mut run, computed, &mut out);
                    out.push(id);
                }
                Item::Out(id) => out.push(id),
                other => run.push(other),
            }
        }
        self.flush_run(&mut run, computed, &mut out);
        out
    }

    fn flush_run(&mut self, run: &mut Vec<Item>, computed: &Rc<Computed>, out: &mut Vec<u64>) {
        if run.is_empty() {
            return;
        }
        let items = std::mem::take(run);
        if items.iter().any(|item| matches!(item, Item::Box(_, false))) {
            let key = match &items[0] {
                Item::Pieces(pieces) => pieces.first().map(|p| p.key).unwrap_or(0),
                Item::Box(id, _) | Item::Out(id) => *id,
            };
            let id = LINE | (key & LOW) | (key & (BEFORE | AFTER | MARKER));
            let children = self.line(items, computed);
            let mut view = View::new("box", "anon");
            view.style = layout::style(computed, Role::AnonymousLine, computed.get("text-align"));
            for &child in &children {
                self.parents.insert(child, id);
            }
            view.flow = children;
            self.put(id, view);
            out.push(id);
        } else {
            let pieces: Vec<Piece> = items
                .into_iter()
                .filter_map(|item| if let Item::Pieces(p) = item { Some(p) } else { None })
                .flatten()
                .collect();
            if has_text(&pieces, computed) {
                out.extend(self.anonymous_text(&pieces, computed, true, true));
            }
        }
    }

    /// Text beside boxes: an anonymous text view of its own.
    fn anonymous_text(
        &mut self,
        pieces: &[Piece],
        computed: &Rc<Computed>,
        first: bool,
        last: bool,
    ) -> Option<u64> {
        let key = pieces.first()?.key;
        let id = ANON | key;
        let mut view = View::new("text", "anon");
        if !self.text_view(&mut view, pieces, computed, first, last) {
            return None;
        }
        view.style = layout::style(computed, Role::Anonymous, None);
        // Its element's `color` transition (D-142): the text inherits the colour as it moves, as a
        // browser's anonymous box does.
        let colour: Vec<(String, Timing)> = motion::transitions(
            computed.get("transition-property"),
            computed.get("transition-duration"),
            computed.get("transition-timing-function"),
            computed.get("transition-delay"),
        )
        .into_iter()
        .filter(|(property, _)| motion::keys_of(property).contains(&"style.color"))
        .map(|(_, timing)| ("style.color".to_string(), timing))
        .take(1)
        .collect();
        if !colour.is_empty() {
            view.motion = Some(Box::new(Moves { transitions: colour, ..Moves::default() }));
        }
        self.put(id, view);
        Some(id)
    }

    /// A text view's properties (its text, its runs, its look) and what layout measures; false
    /// when it shows nothing.
    fn text_view(
        &mut self,
        view: &mut View,
        pieces: &[Piece],
        computed: &Computed,
        first: bool,
        last: bool,
    ) -> bool {
        let white_space = computed.get("white-space").unwrap_or("normal").to_string();
        let (collapse_spaces, keep_breaks) = match white_space.as_str() {
            "pre" | "pre-wrap" | "break-spaces" => (false, true),
            "pre-line" => (true, true),
            _ => (true, false),
        };
        // The runs: each piece's text, transformed, whitespace collapsed across them.
        let mut runs: Vec<(String, &Piece)> = Vec::new();
        // A collapsed space goes where its whitespace was: the run it began in (an underlined
        // link's run doesn't take the space before it).
        let mut pending: Option<usize> = if first { None } else { Some(0) };
        let mut started = false;
        for piece in pieces {
            let transformed = transform_text(&piece.text, piece.style.get("text-transform"));
            let mut text = String::with_capacity(transformed.len());
            let here = runs.len();
            for ch in transformed.chars() {
                if ch == '\u{2028}' {
                    text.push('\n');
                    pending = None;
                    started = true;
                    continue;
                }
                if collapse_spaces
                    && (ch == ' ' || ch == '\t' || (ch == '\n' && !keep_breaks) || ch == '\r')
                {
                    if pending.is_none() && (started || !first) {
                        pending = Some(here);
                    }
                    continue;
                }
                if let Some(at) = pending.take()
                    && (started || !first)
                {
                    if at == here || runs.get(at).is_none() {
                        text.push(' ');
                    } else {
                        runs[at].0.push(' ');
                    }
                }
                started = true;
                text.push(ch);
            }
            runs.push((text, piece));
        }
        if let Some(at) = pending
            && !last
            && started
            && let Some((text, _)) = runs.get_mut(at).or(None)
        {
            text.push(' ');
        }
        let text: String = runs.iter().map(|(text, _)| text.as_str()).collect();
        if text.trim().is_empty() && !text.contains('\n') {
            return false;
        }
        // Runs whose look differs from the view's, as JSON for the applier.
        let base = text_style(computed);
        let mut json = String::from("[");
        let mut styled = false;
        let mut offset = 0;
        for (run_text, piece) in &runs {
            if run_text.is_empty() {
                continue;
            }
            let own = text_style(&piece.style);
            let mut fields = Vec::new();
            for (key, value) in &own {
                if base.get(key) != Some(value) {
                    fields.push(format!("\"{}\":{}", key, json::quoted(value)));
                }
            }
            // An inline element's background (the block's own is the view's paint).
            if !std::ptr::eq(&*piece.style, computed)
                && let Some(background) =
                    piece.style.colour_of("background-color").filter(|c| c >> 24 != 0)
            {
                fields.push(format!("\"bg\":\"{}\"", values::argb(background)));
            }
            if let Some(decoration) = &piece.decoration {
                fields.push(format!("\"deco\":\"{decoration}\""));
            }
            if let Some(link) = piece.link {
                fields.push(format!("\"k\":{link}"));
            }
            if piece.gap > 0.0 {
                fields.push(format!("\"gap\":{:.2}", piece.gap));
            }
            let length = run_text.encode_utf16().count();
            if !fields.is_empty() {
                styled = true;
                if json.len() > 1 {
                    json.push(',');
                }
                json.push_str(&format!(
                    "{{\"s\":{offset},\"e\":{},{}}}",
                    offset + length,
                    fields.join(",")
                ));
            }
            offset += length;
        }
        json.push(']');
        view.props.insert("text".into(), text.clone());
        if styled {
            view.props.insert("runs".into(), json);
        }
        for (key, value) in text_props(computed) {
            view.props.insert(key, value);
        }
        if let Some(decoration) =
            computed.get("text-decoration-line").filter(|line| *line != "none")
        {
            view.props.insert(
                "style.decoration".into(),
                format!(
                    "{decoration} {}",
                    values::argb(
                        computed.colour_of("text-decoration-color").unwrap_or(computed.color)
                    )
                ),
            );
        }
        let nowrap = matches!(white_space.as_str(), "nowrap" | "pre");
        if nowrap {
            view.props.insert("style.nowrap".into(), "true".into());
        }
        if !collapse_spaces || keep_breaks {
            view.props.insert("style.pre".into(), white_space.clone());
        }
        let clips = !matches!(computed.get("overflow-x").unwrap_or("visible"), "visible");
        if clips && computed.is("text-overflow", "ellipsis") {
            view.props.insert("style.ellipsis".into(), "true".into());
        }
        if let Some(lines) = computed.get("-webkit-line-clamp").and_then(|n| n.parse::<u32>().ok())
        {
            view.props.insert("style.maxLines".into(), lines.to_string());
            view.props.insert("style.ellipsis".into(), "true".into());
        }
        let mut hasher = std::collections::hash_map::DefaultHasher::new();
        for (key, value) in &view.props {
            if key == "text"
                || key == "runs"
                || key.starts_with("style.font")
                || matches!(
                    key.as_str(),
                    "style.lineHeight"
                        | "style.lineScale"
                        | "style.letterSpacing"
                        | "style.nowrap"
                        | "style.pre"
                        | "style.maxLines"
                        | "style.tabular"
                )
            {
                key.hash(&mut hasher);
                value.hash(&mut hasher);
            }
        }
        let words: Vec<usize> = text.split_whitespace().map(|word| word.chars().count()).collect();
        view.content = Content::Text {
            version: hasher.finish(),
            chars: words,
            font_size: computed.font_size,
            line_height: computed.line_height().unwrap_or(computed.font_size * 1.2),
            nowrap,
        };
        true
    }

    /// The paint of a view: its background, borders, corners, shadow, opacity, visibility, outline,
    /// clipping, transform; position: sticky's offset.
    fn paint(&mut self, view: &mut View, c: &Computed) {
        let props = &mut view.props;
        if let Some(background) = c.colour_of("background-color").filter(|color| color >> 24 != 0) {
            props.insert("style.background".into(), values::argb(background));
        }
        if let Some(image) = c.get("background-image").filter(|image| *image != "none") {
            // Each layer's gradient, the bottom one first (CSS lists the top one first).
            let mut layers = Vec::new();
            for layer in values::split(image, Some(',')).into_iter().rev() {
                match values::gradient(&layer, c.color, c.ctx) {
                    Some(gradient) => layers.push(gradient),
                    None if layer.starts_with("url(") => {}
                    None => self.warnings.push(format!(
                        "CSS background-image `{}` isn't on phones yet: ignored",
                        layer.chars().take(40).collect::<String>()
                    )),
                }
            }
            if !layers.is_empty() {
                props.insert("style.gradient".into(), layers.join(" | "));
            }
        }
        let sides = ["top", "right", "bottom", "left"];
        let widths: Vec<f32> = sides.iter().map(|side| layout::border_width(c, side)).collect();
        if widths.iter().any(|w| *w > 0.0) {
            let colours: Vec<String> = sides
                .iter()
                .map(|side| {
                    values::argb(c.colour_of(&format!("border-{side}-color")).unwrap_or(c.color))
                })
                .collect();
            props.insert(
                "style.border".into(),
                format!(
                    "{} {} {} {} {}",
                    widths[0],
                    widths[1],
                    widths[2],
                    widths[3],
                    colours.join(" ")
                ),
            );
            let dashed = sides.iter().find_map(|side| {
                c.get(&format!("border-{side}-style")).filter(|s| matches!(*s, "dashed" | "dotted"))
            });
            if let Some(dashed) = dashed {
                props.insert("style.borderStyle".into(), dashed.to_string());
            }
        }
        let corners: Vec<String> = ["top-left", "top-right", "bottom-right", "bottom-left"]
            .iter()
            .map(|corner| {
                match c
                    .get(&format!("border-{corner}-radius"))
                    .map(|value| values::split(value, None).first().cloned().unwrap_or_default())
                {
                    Some(value) if value.ends_with('%') => value,
                    Some(value) => values::px(&value, c.ctx)
                        .map(|px| format!("{px}"))
                        .unwrap_or_else(|| "0".into()),
                    None => "0".into(),
                }
            })
            .collect();
        if corners.iter().any(|corner| corner != "0") {
            props.insert("style.radius".into(), corners.join(" "));
        }
        if let Some(shadow) =
            c.get("box-shadow").and_then(|shadow| values::shadow(shadow, c.color, c.ctx))
        {
            props.insert("style.shadow".into(), shadow);
        }
        if let Some(ring) =
            c.get("box-shadow").and_then(|shadow| values::inset_shadow(shadow, c.color, c.ctx))
        {
            props.insert("style.ring".into(), ring);
        }
        if let Some(opacity) = c
            .get("opacity")
            .and_then(|o| {
                if let Some(p) = o.strip_suffix('%') {
                    p.trim().parse::<f32>().ok().map(|p| p / 100.0)
                } else {
                    values::number(o)
                }
            })
            .filter(|o| *o < 1.0)
        {
            props.insert("style.opacity".into(), format!("{}", opacity.max(0.0)));
        }
        // Clipped away whole (`clip-path: inset(50%)`, `clip: rect(0 0 0 0)`: a visually hidden
        // element's) shows nothing.
        let clipped_away =
            c.get("clip-path").is_some_and(|path| path.replace(' ', "").starts_with("inset(50%"))
                || c.get("clip").is_some_and(|clip| {
                    clip.replace([' ', ','], "") == "rect(0000)"
                        || clip.replace(' ', "") == "rect(0,0,0,0)"
                });
        if c.is("visibility", "hidden") || c.is("visibility", "collapse") || clipped_away {
            props.insert("style.visibility".into(), "hidden".into());
        }
        if c.get("outline-style").is_some_and(|style| style != "none") {
            let width = match c.get("outline-width").unwrap_or("medium") {
                "thin" => 1.0,
                "medium" => 3.0,
                "thick" => 5.0,
                _ => c.px("outline-width", 0.0).unwrap_or(3.0),
            };
            if width > 0.0 {
                let offset = c.px("outline-offset", 0.0).unwrap_or(0.0);
                let style = c
                    .get("outline-style")
                    .filter(|style| matches!(*style, "dashed" | "dotted"))
                    .unwrap_or("solid");
                props.insert(
                    "style.outline".into(),
                    format!(
                        "{width} {offset} {} {style}",
                        values::argb(c.colour_of("outline-color").unwrap_or(c.color))
                    ),
                );
            }
        }
        let clips = |axis: &str| {
            matches!(
                c.get(axis).unwrap_or("visible"),
                "hidden" | "clip" | "auto" | "scroll" | "overlay"
            )
        };
        if clips("overflow-x") || clips("overflow-y") {
            props.insert("style.clip".into(), "true".into());
        }
        if c.is("position", "sticky") {
            let offset = c
                .px("top", 0.0)
                .map(|top| format!("top {top}"))
                .or_else(|| c.px("bottom", 0.0).map(|bottom| format!("bottom {bottom}")));
            if let Some(offset) = offset {
                props.insert("style.sticky".into(), offset);
            }
        }
        if c.is("pointer-events", "none") {
            props.insert("style.untouchable".into(), "true".into());
        }
        let transform = values::transform(
            c.get("transform"),
            c.get("translate"),
            c.get("scale"),
            c.get("rotate"),
            c.ctx,
        );
        let position = c.get("position").unwrap_or("static");
        let z_index = c.get("z-index").is_some_and(|z| z.trim().parse::<i32>().is_ok());
        view.stacking = (position != "static" && z_index)
            || matches!(position, "fixed" | "sticky")
            || props.contains_key("style.opacity")
            || !transform.is_identity();
        if !transform.is_identity() {
            view.transform = Some(transform);
            view.origin = origin_of(c);
        }
    }

    /// What may move an element's view (D-142): its CSS transitions (each property's timing, by the
    /// keys it moves), its CSS animations (their keyframes resolved for it: its custom properties,
    /// its colour), and Roc's transition directives on it (their hidden looks).
    fn moves(&mut self, node: NodeId, view: &mut View, c: &Computed) {
        let mut moves = Moves::default();
        for (property, timing) in motion::transitions(
            c.get("transition-property"),
            c.get("transition-duration"),
            c.get("transition-timing-function"),
            c.get("transition-delay"),
        ) {
            for key in motion::keys_of(&property) {
                moves.transitions.retain(|(have, _)| have != key);
                moves.transitions.push((key.to_string(), timing.clone()));
            }
        }
        let get = |name: &str| c.get(name).map(str::to_string);
        for (index, named) in motion::animations(&get).into_iter().enumerate() {
            let Some(rules) = self.sheet.keyframes(&named.name).cloned() else {
                self.warn(format!("CSS animation `{}` has no @keyframes: ignored", named.name));
                continue;
            };
            let mut frames = Vec::new();
            for rule in rules.iter() {
                let easing = rule
                    .declarations
                    .iter()
                    .rev()
                    .find(|(name, _)| name == "animation-timing-function")
                    .and_then(|(_, value)| Easing::parse(value));
                let declarations: Vec<(String, String)> = rule
                    .declarations
                    .iter()
                    .filter(|(name, _)| !name.starts_with("animation"))
                    .cloned()
                    .collect();
                let pose = self.pose(c, &declarations);
                for at in &rule.at {
                    frames.push((*at, easing.clone(), pose.clone()));
                }
            }
            moves.animations.push(CssAnimation {
                name: named.name,
                index,
                timing: named.timing,
                easing: named.easing,
                paused: named.paused,
                frames,
            });
        }
        if let Some(own) = self.engine.motions.get(&node).cloned() {
            let pace = |spec: &engine::Spec, fill: Fill| {
                Timing::once(
                    spec.ms,
                    spec.delay,
                    Easing::parse(&spec.easing).unwrap_or(Easing::Cubic([0.0, 0.0, 0.58, 1.0])),
                    fill,
                )
            };
            if let Some(spec) = &own.enter {
                moves.enter =
                    Some((self.pose(c, &spec.declarations()), pace(spec, Fill::Backwards)));
            }
            if let Some(spec) = &own.leave {
                let timing =
                    Timing { direction: motion::Direction::Reverse, ..pace(spec, Fill::Forwards) };
                moves.leave = Some((self.pose(c, &spec.declarations()), timing));
            }
            if let Some(spec) = &own.glide {
                moves.glide = Some(pace(spec, Fill::Backwards));
            }
        }
        // What an animation that holds (or never ends) fades or moves is a stacking context, whatever
        // its own style says: a positioned part of it fades and moves with it.
        view.stacking |= moves.animations.iter().any(|animation| {
            (animation.timing.fill.forwards() || animation.timing.iterations.is_infinite())
                && animation.frames.iter().any(|(_, _, pose)| {
                    pose.transform.is_some() || pose.looks.contains_key("style.opacity")
                })
        });
        if moves != Moves::default() {
            view.motion = Some(Box::new(moves));
        }
    }

    /// The look `declarations` give an element over its own (a keyframe's, a hidden style's): the
    /// keys they set, as the projection writes them.
    fn pose(&mut self, c: &Computed, declarations: &[(String, String)]) -> Pose {
        let changed = c.with(declarations);
        let mut scratch = View::new("box", "");
        self.paint(&mut scratch, &changed);
        let mut pose = Pose::default();
        for (name, _) in declarations {
            let keys = motion::keys_of(name);
            if keys.is_empty() && !name.starts_with("--") {
                self.warn(format!("CSS `{name}` in an animation or a transition isn't on phones yet: it doesn't move"));
            }
            for key in keys {
                match *key {
                    "style.transform" => pose.transform = Some((values::transform(changed.get("transform"), changed.get("translate"), changed.get("scale"), changed.get("rotate"), changed.ctx), origin_of(&changed))),
                    "style.opacity" => {
                        pose.looks.insert(key.to_string(), scratch.props.get(*key).cloned().unwrap_or_else(|| "1".into()));
                    }
                    "style.shadow" => {
                        pose.looks.insert(key.to_string(), changed.get("box-shadow").and_then(|shadow| values::shadow_any(shadow, changed.color, changed.ctx)).unwrap_or_default());
                    }
                    "style.color" => {
                        pose.looks.insert(key.to_string(), values::argb(changed.color));
                    }
                    motion::FRAME => self.warn(format!("CSS `{name}` in an animation isn't on phones yet: it doesn't move (a transition of it does)")),
                    key => {
                        pose.looks.insert(key.to_string(), scratch.props.get(key).cloned().unwrap_or_default());
                    }
                }
            }
        }
        pose
    }

    /// A view transition's animations for the root's old or new picture (`part`), as its rules
    /// (`::view-transition-old(root)`…) say, its keyframes resolved for the page's root; a browser's
    /// own cross-fade (a quarter second, eased) without them.
    fn page_animations(&mut self, part: &str, c: &Computed) -> Vec<CssAnimation> {
        let declarations = self.sheet.view_transition(part, "root");
        if declarations.is_empty() {
            let mut pose = Pose::default();
            pose.looks.insert("style.opacity".into(), "0".into());
            let at = if part == "old" { 1.0 } else { 0.0 };
            return vec![CssAnimation {
                name: format!("-ua-view-transition-fade-{part}"),
                index: 0,
                timing: Timing {
                    fill: Fill::Both,
                    ..Timing::once(250.0, 0.0, Easing::Linear, Fill::Both)
                },
                easing: Easing::EASE,
                paused: false,
                frames: vec![(at, None, pose)],
            }];
        }
        let get = |name: &str| {
            declarations.iter().rev().find(|(have, _)| have == name).map(|(_, value)| value.clone())
        };
        let mut out = Vec::new();
        for (index, named) in motion::animations(&get).into_iter().enumerate() {
            let Some(rules) = self.sheet.keyframes(&named.name).cloned() else { continue };
            let mut frames = Vec::new();
            for rule in rules.iter() {
                let easing = rule
                    .declarations
                    .iter()
                    .rev()
                    .find(|(name, _)| name == "animation-timing-function")
                    .and_then(|(_, value)| Easing::parse(value));
                let declarations: Vec<(String, String)> = rule
                    .declarations
                    .iter()
                    .filter(|(name, _)| !name.starts_with("animation"))
                    .cloned()
                    .collect();
                let pose = self.pose(c, &declarations);
                for at in &rule.at {
                    frames.push((*at, easing.clone(), pose.clone()));
                }
            }
            out.push(CssAnimation {
                name: named.name,
                index,
                timing: named.timing,
                easing: named.easing,
                paused: named.paused,
                frames,
            });
        }
        out
    }

    /// A tappable element's pressed look (D-142): none when the page gives it one (an `:active` rule
    /// for it) or says none (`-webkit-tap-highlight-color: transparent`); `-webkit-tap-highlight-color`
    /// when it says one; else its own colour, faint (12%), as Material's pressed state is.
    fn press(&self, node: NodeId, c: &Computed) -> Option<String> {
        if let Some(highlight) = c.get("-webkit-tap-highlight-color") {
            return values::colour(highlight, c.color)
                .filter(|colour| colour >> 24 != 0)
                .map(values::argb);
        }
        let pressed = El { focus: (self.focus.0, Some(node)), ..self.el(node) };
        if self.sheet.styles_active(pressed) {
            return None;
        }
        Some(values::argb(0x1f00_0000 | (c.color & 0x00ff_ffff)))
    }

    /// The drawing tree: each view's children as they are drawn. A positioned (absolute) view goes
    /// to the view of the stacking context its containing block (the nearest positioned view above
    /// it, or the page) is in, a fixed one to the screen's layer; siblings are ordered by `z-index`,
    /// positioned ones over the rest.
    fn paint_tree(&mut self, root: u64) {
        let mut hoisted: HashMap<u64, Vec<u64>> = HashMap::default();
        let mut layer: Vec<u64> = Vec::new();
        let ids: Vec<u64> = self.views.keys().copied().collect();
        for &id in &ids {
            let position = self.views[&id].style.position;
            if !position.is_out_of_flow() {
                continue;
            }
            if position == taffy::Position::Fixed {
                layer.push(id);
                continue;
            }
            let mut at = self.parents.get(&id).copied();
            let mut block = root;
            while let Some(up) = at {
                if self
                    .views
                    .get(&up)
                    .is_some_and(|view| view.style.position != taffy::Position::Static)
                {
                    block = up;
                    break;
                }
                at = self.parents.get(&up).copied();
            }
            // Drawn in the nearest stacking context at or above its containing block (a header's
            // menu over the header's row beneath it, as CSS paints positioned boxes over in-flow
            // ones), not past a view that scrolls (it scrolls with what it is in).
            let mut stack = block;
            while stack != root {
                let Some(view) = self.views.get(&stack) else { break };
                if view.stacking
                    || view.kind.starts_with("scroll")
                    || view.props.contains_key("style.clip")
                {
                    break;
                }
                match self.parents.get(&stack) {
                    Some(up) => stack = *up,
                    None => break,
                }
            }
            if let Some(view) = self.views.get_mut(&id) {
                let from = (stack != block).then_some(block);
                if view.hoisted_from != from {
                    Rc::make_mut(view).hoisted_from = from;
                }
            }
            hoisted.entry(stack).or_default().push(id);
        }
        for &id in &ids {
            let view = &self.views[&id];
            // A view taken again from the last projection draws what it drew then: its subtree is
            // the same, and what is hoisted into it comes from that subtree alone.
            if self.old.get(&id).is_some_and(|old| Rc::ptr_eq(old, view)) {
                continue;
            }
            let mut children: Vec<u64> = view
                .flow
                .iter()
                .copied()
                .filter(|child| {
                    self.views
                        .get(child)
                        .is_some_and(|child| !child.style.position.is_out_of_flow())
                })
                .collect();
            if let Some(more) = hoisted.get(&id) {
                let mut more = more.clone();
                more.sort();
                children.extend(more);
            }
            self.order(&mut children);
            let view = self.views.get_mut(&id).expect("a view");
            if view.children != children {
                Rc::make_mut(view).children = children;
            }
        }
        layer.sort();
        self.order(&mut layer);
        let mut screen = View::new("layer", "layer");
        screen.children = layer;
        self.views.insert(LAYER, Rc::new(screen));
    }

    /// Siblings in drawing order: negative `z-index` first, then the rest as they come, then
    /// positioned ones, then positive `z-index`.
    fn order(&self, children: &mut [u64]) {
        children.sort_by_key(|child| {
            let (z, positioned) = self.views.get(child).map(|view| view.z).unwrap_or((0, false));
            if z < 0 {
                (0, z)
            } else if z > 0 {
                (3, z)
            } else if positioned {
                (2, 0)
            } else {
                (1, 0)
            }
        });
    }

    /// An `<svg>`'s shapes, its CSS resolved (svg.rs).
    pub(crate) fn svg(&mut self, node: NodeId, styles: &Computed) -> svg::Drawing {
        let mut drawing = svg::Drawing::default();
        drawing.view_box = self.dom.attr(node, "viewBox").and_then(svg::view_box);
        let mut style = svg::Style::initial(styles.colour(), styles.font_size());
        self.svg_paint(node, styles, &mut style);
        self.svg_children(node, svg::Matrix::IDENTITY, &style, styles, &mut drawing);
        drawing
    }

    /// An SVG element's paint: its presentation attributes, then its CSS (rules, then `style`).
    fn svg_paint(&mut self, node: NodeId, styles: &Computed, style: &mut svg::Style) {
        const PAINT: [&str; 14] = [
            "color", "fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin",
            "stroke-dasharray", "stroke-dashoffset", "fill-opacity", "stroke-opacity", "font-size",
            "font-weight", "text-anchor", "opacity",
        ];
        let mut warned = Vec::new();
        for from_css in [false, true] {
            for name in PAINT {
                let value = if from_css {
                    styles.get(name).map(str::to_string)
                } else {
                    self.dom.attr(node, name).map(str::to_string)
                };
                let Some(value) = value else { continue };
                if value.trim_start().starts_with("url(") {
                    warned.push(format!("SVG paint `{name}: {value}` (gradients and patterns) isn't on phones yet: drawn as none"));
                    style.set(name, "none", css::colour);
                } else if name == "opacity" {
                    if let Some(opacity) = svg::opacity(&value) {
                        style.opacity *= opacity;
                    }
                } else if name == "color" {
                    continue;
                } else {
                    let current = styles.color;
                    style.set(name, &value, |value| {
                        values::colour(value, current).map(values::argb)
                    });
                }
            }
        }
        for warning in warned {
            self.warn(warning);
        }
    }

    fn svg_children(
        &mut self,
        node: NodeId,
        matrix: svg::Matrix,
        style: &svg::Style,
        styles: &Computed,
        drawing: &mut svg::Drawing,
    ) {
        let children: Vec<NodeId> = self.dom.children(node).collect();
        for child in children {
            // What only a reference draws (`<use>`): `<defs>`' content and `<symbol>`s.
            if matches!(
                self.dom.tag(child),
                Some("title" | "desc" | "metadata" | "style" | "defs" | "symbol")
            ) {
                continue;
            }
            self.svg_element(child, matrix, style, styles, drawing);
        }
    }

    /// One SVG element's shapes, inside a parent drawn with `matrix`, `style` and `styles`.
    fn svg_element(
        &mut self,
        child: NodeId,
        matrix: svg::Matrix,
        style: &svg::Style,
        styles: &Computed,
        drawing: &mut svg::Drawing,
    ) {
        {
            let Some(tag) = self.dom.tag(child).map(str::to_string) else { return };
            let computed = self.compute(child, styles);
            if computed.hidden() {
                return;
            }
            let mut own = style.clone();
            own.color = computed.colour();
            self.svg_paint(child, &computed, &mut own);
            let attr = |name: &str| self.dom.attr(child, name).map(str::to_string);
            let number =
                |name: &str| attr(name).and_then(|value| svg::numbers(&value).first().copied());
            let at = |name: &str| number(name).unwrap_or(0.0);
            let matrix = match attr("transform") {
                Some(transform) => matrix.then(svg::transform(&transform)),
                None => matrix,
            };
            let d = match tag.as_str() {
                "g" | "a" | "svg" | "switch" | "symbol" => {
                    let matrix = if tag == "svg" {
                        matrix.then(svg::transform(&format!("translate({} {})", at("x"), at("y"))))
                    } else {
                        matrix
                    };
                    self.svg_children(child, matrix, &own, &computed, drawing);
                    return;
                }
                "use" => {
                    // `<use href="#id" x y>`: the element it names, drawn here moved by `x` and `y`,
                    // inheriting from the `<use>` (SVG 2's shadow tree); a few deep at most, so one
                    // that names its own ancestor ends.
                    let target = attr("href")
                        .or_else(|| attr("xlink:href"))
                        .and_then(|href| href.strip_prefix('#').map(str::to_string))
                        .and_then(|id| self.svg_by_id(child, &id));
                    let moved =
                        matrix.then(svg::transform(&format!("translate({} {})", at("x"), at("y"))));
                    match target {
                        Some(target) if USE_DEPTH.with(|depth| depth.get()) < 8 => {
                            USE_DEPTH.with(|depth| depth.set(depth.get() + 1));
                            self.svg_element(target, moved, &own, &computed, drawing);
                            USE_DEPTH.with(|depth| depth.set(depth.get() - 1));
                        }
                        Some(_) => self.warn(
                            "an SVG <use> nested too deep (it names its own ancestor?) is left out"
                                .into(),
                        ),
                        None => self.warn(
                            "an SVG <use> whose href names no element of its <svg> is left out"
                                .into(),
                        ),
                    }
                    return;
                }
                "path" => svg::path_data(&attr("d").unwrap_or_default()),
                "rect" => svg::rect(
                    at("x"),
                    at("y"),
                    at("width"),
                    at("height"),
                    number("rx")
                        .or_else(|| computed.get("rx").and_then(|rx| css::length(rx, 16.0, 16.0))),
                    number("ry"),
                ),
                "circle" => {
                    // CSS's geometry (`r: 6px`, a chart's dots) over the attribute.
                    let r = computed
                        .get("r")
                        .and_then(|r| css::length(r, 16.0, 16.0))
                        .unwrap_or(at("r"));
                    svg::ellipse(at("cx"), at("cy"), r, r)
                }
                "ellipse" => svg::ellipse(at("cx"), at("cy"), at("rx"), at("ry")),
                "line" => svg::line(at("x1"), at("y1"), at("x2"), at("y2")),
                "polyline" => svg::poly(&attr("points").unwrap_or_default(), false),
                "polygon" => svg::poly(&attr("points").unwrap_or_default(), true),
                "text" => {
                    let text = self.text_content(child);
                    let text = transform_text(&text, computed.get("text-transform"));
                    own.tabular = computed
                        .get("font-variant-numeric")
                        .is_some_and(|numeric| numeric.contains("tabular-nums"));
                    // Moved from there by `dx` and `dy` (`0.32em`, how a label is centred on a line).
                    let moved = |name: &str| {
                        attr(name).map_or(0.0, |value| svg::shift(&value, own.font_size))
                    };
                    let (x, y) = (at("x") + moved("dx"), at("y") + moved("dy"));
                    drawing.text(&text, x, y, matrix, &own);
                    return;
                }
                other => {
                    self.warn(format!("SVG <{other}> isn't on phones yet: left out"));
                    return;
                }
            };
            drawing.shape(&d, matrix, &own, number("pathLength"));
        }
    }

    /// The element with this `id` in the outermost `<svg>` around `from`, for a `<use>`.
    fn svg_by_id(&self, from: NodeId, id: &str) -> Option<NodeId> {
        let root = std::iter::successors(Some(from), |&node| {
            self.dom.nodes.get(node).and_then(|n| n.parent())
        })
        .filter(|&node| self.dom.tag(node) == Some("svg"))
        .last()?;
        let mut stack = vec![root];
        while let Some(node) = stack.pop() {
            if self.dom.attr(node, "id") == Some(id) && self.dom.tag(node).is_some() {
                return Some(node);
            }
            stack.extend(self.dom.children(node));
        }
        None
    }

    /// The text an element holds (`textContent`).
    fn text_content(&self, node: NodeId) -> String {
        match &self.dom.nodes[node].kind {
            Kind::Text(text) => text.clone(),
            _ => self.dom.children(node).map(|child| self.text_content(child)).collect(),
        }
    }
}

fn attr_of(dom: &Dom, node: NodeId, name: &str) -> Option<String> {
    dom.attr(node, name).map(str::to_string)
}

/// An SVG file an `<img>` shows (D-162), drawn: its shapes as svg.rs's JSON, and its natural size.
#[derive(Clone, Debug, PartialEq)]
pub struct SvgFile {
    pub drawing: String,
    pub width: f32,
    pub height: f32,
}

/// An SVG file drawn as a browser draws one an `<img>` shows: a document of its own, read with the
/// engine's reader (html.rs keeps SVG's names' case), styled by its own `<style>`s only, not the
/// page's, its `color` the initial black and its font 16px; then drawn as an inline `<svg>` is
/// (`Projection::svg`). Its natural size: its `width` and `height` (lengths, not percentages); else
/// one of them and its viewBox's ratio; else its viewBox's ratio fitted into 300 by 150 (CSS's
/// default object size); else 300 by 150.
pub fn svg_image(text: &str) -> Result<SvgFile, String> {
    let mut dom = Dom::new(false);
    let fragment = rocx_engine::html::read(&mut dom, text);
    let root = dom
        .children(fragment)
        .find(|&node| dom.tag(node) == Some("svg"))
        .ok_or_else(|| "it has no <svg> element".to_string())?;
    let mut styles = String::new();
    let mut stack = vec![root];
    while let Some(node) = stack.pop() {
        if dom.tag(node) == Some("style") {
            for child in dom.children(node) {
                if let Kind::Text(text) = &dom.nodes[child].kind {
                    styles.push_str(text);
                    styles.push('\n');
                }
            }
        }
        stack.extend(dom.children(node));
    }
    let styles = styles.replace("<![CDATA[", "").replace("]]>", "");
    let screen = SCREEN.with(|screen| *screen.borrow());
    let media = css::Media {
        width: screen.width,
        height: screen.height,
        dark: screen.dark,
        reduced: screen.reduced,
    };
    let sheet = css::Sheet::of(&styles, media);
    if !engine::started() {
        return Err("the engine isn't started".into());
    }
    let mut warnings = Vec::new();
    let drawing = engine::with(|engine| {
        let mut views = HashMap::default();
        let values = crate::fx::HashMap::default();
        let old = HashMap::default();
        let mut projection = Projection {
            engine: &*engine,
            dom: &dom,
            sheet: &sheet,
            views: &mut views,
            values: &values,
            focus: (None, None),
            warnings: &mut warnings,
            parents: HashMap::default(),
            last: 0,
            old: &old,
            old_kept: crate::fx::HashMap::default(),
            kept: crate::fx::HashMap::default(),
            made: Vec::new(),
            may_reuse: false,
        };
        let top = Computed::root(Ctx { em: 16.0, rem: 16.0, vw: screen.width, vh: screen.height });
        let computed = projection.compute(root, &top);
        projection.svg(root, &computed)
    });
    for warning in warnings {
        crate::log(crate::Level::Warn, &format!("rocx native: an SVG image: {warning}"));
    }
    let length = |name: &str| {
        let value = dom.attr(root, name)?.trim().to_string();
        if value.ends_with('%') {
            return None;
        }
        css::length(&value, 16.0, 16.0)
            .or_else(|| value.parse::<f32>().ok())
            .filter(|length| *length > 0.0)
    };
    let ratio =
        drawing.view_box.filter(|[_, _, w, h]| *w > 0.0 && *h > 0.0).map(|[_, _, w, h]| h / w);
    let (width, height) = match (length("width"), length("height"), ratio) {
        (Some(w), Some(h), _) => (w, h),
        (Some(w), None, Some(r)) => (w, w * r),
        (None, Some(h), Some(r)) => (h / r, h),
        (None, None, Some(r)) => {
            if r <= 0.5 {
                (300.0, 300.0 * r)
            } else {
                (150.0 / r, 150.0)
            }
        }
        (Some(w), None, None) => (w, 150.0),
        (None, Some(h), None) => (300.0, h),
        (None, None, None) => (300.0, 150.0),
    };
    Ok(SvgFile { drawing: drawing.json(), width, height })
}

/// The nearest element above `node` with this tag.
fn parent_tag(dom: &Dom, node: NodeId, tag: &str) -> Option<NodeId> {
    let mut at = dom.nodes.get(node)?.parent();
    while let Some(up) = at {
        if dom.tag(up) == Some(tag) {
            return Some(up);
        }
        at = dom.nodes.get(up)?.parent();
    }
    None
}

fn z_of(c: &Computed) -> (i32, bool) {
    let positioned = !matches!(c.get("position").unwrap_or("static"), "static");
    let z = c
        .get("z-index")
        .and_then(|z| z.trim().parse::<i32>().ok())
        .filter(|_| positioned || c.get("z-index").is_some())
        .unwrap_or(0);
    (z, positioned)
}

fn scrolls(value: Option<&str>) -> bool {
    matches!(value.unwrap_or("visible"), "auto" | "scroll" | "overlay")
}

/// Whether a box scrolls what it holds (`overflow: auto` or `scroll` on an axis).
fn is_scroller(c: &Computed) -> bool {
    scrolls(c.get("overflow-x")) || scrolls(c.get("overflow-y"))
}

/// Whether pieces show anything (whitespace alone doesn't, but under `white-space: pre`).
fn has_text(pieces: &[Piece], computed: &Computed) -> bool {
    let pre = matches!(computed.get("white-space"), Some("pre" | "pre-wrap" | "break-spaces"));
    pieces.iter().any(|piece| {
        if pre {
            !piece.text.is_empty()
        } else {
            !piece.text.trim().is_empty() || piece.text.contains('\u{2028}')
        }
    })
}

/// `content`'s text: strings, `attr(x)`, joined; none for `none`, `normal` and what isn't text.
fn content(value: &str, element: El) -> Option<String> {
    let value = value.trim();
    if matches!(value, "none" | "normal") {
        return None;
    }
    let mut out = String::new();
    for part in values::split(value, None) {
        if part == "/" {
            break;
        }
        if let Some(text) = part
            .strip_prefix('"')
            .and_then(|p| p.strip_suffix('"'))
            .or_else(|| part.strip_prefix('\'').and_then(|p| p.strip_suffix('\'')))
        {
            out.push_str(&unescape(text));
        } else if let Some(name) = part.strip_prefix("attr(").and_then(|p| p.strip_suffix(')')) {
            out.push_str(css::Elem::attr(element, name.trim()).unwrap_or(""));
        } else if part.starts_with("counter") || part.starts_with("url(") || part.contains("quote")
        {
            continue;
        } else {
            return None;
        }
    }
    Some(out)
}

/// CSS's string escapes (`\2022` is •).
fn unescape(text: &str) -> String {
    let mut out = String::new();
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        let mut hex = String::new();
        while hex.len() < 6 && chars.peek().is_some_and(|c| c.is_ascii_hexdigit()) {
            hex.push(chars.next().unwrap_or('0'));
        }
        if hex.is_empty() {
            if let Some(next) = chars.next() {
                out.push(next);
            }
        } else {
            if chars.peek() == Some(&' ') {
                chars.next();
            }
            if let Some(c) = u32::from_str_radix(&hex, 16).ok().and_then(char::from_u32) {
                out.push(c);
            }
        }
    }
    out
}

fn transform_text(text: &str, transform: Option<&str>) -> String {
    match transform {
        Some("uppercase") => text.to_uppercase(),
        Some("lowercase") => text.to_lowercase(),
        Some("capitalize") => {
            let mut out = String::with_capacity(text.len());
            let mut start = true;
            for c in text.chars() {
                if start && c.is_alphabetic() {
                    out.extend(c.to_uppercase());
                    start = false;
                } else {
                    out.push(c);
                    if c.is_whitespace() {
                        start = true;
                    } else if c.is_alphabetic() {
                        start = false;
                    }
                }
            }
            out
        }
        _ => text.to_string(),
    }
}

/// The font family a phone has for a CSS list: `mono`, `serif` or `sans`.
fn family(list: Option<&str>) -> &'static str {
    let Some(list) = list else { return "sans" };
    for name in list.split(',') {
        let name = name.trim().trim_matches(|c| c == '"' || c == '\'').to_ascii_lowercase();
        if name.contains("mono")
            || name.contains("menlo")
            || name.contains("consolas")
            || name.contains("courier")
            || name == "sf mono"
        {
            return "mono";
        }
        if name == "serif"
            || name == "ui-serif"
            || name.contains("georgia")
            || name.contains("times")
        {
            return "serif";
        }
        if name.contains("sans")
            || name.contains("system")
            || name.contains("rounded")
            || name.contains("roboto")
            || name.contains("helvetica")
            || name.contains("arial")
            || name.contains("inter")
            || name == "-apple-system"
        {
            return "sans";
        }
    }
    "sans"
}

/// A text's look, as runs compare it: size, colour, weight, italic, family, spacing.
fn text_style(c: &Computed) -> BTreeMap<&'static str, String> {
    let mut out = BTreeMap::new();
    out.insert("size", format!("{:.2}", c.font_size));
    out.insert("color", values::argb(c.color));
    out.insert("weight", c.weight().to_string());
    if matches!(c.get("font-style"), Some("italic" | "oblique")) {
        out.insert("italic", "true".into());
    }
    out.insert("family", family(c.get("font-family")).to_string());
    if let Some(spacing) =
        c.get("letter-spacing").filter(|s| *s != "normal").and_then(|s| values::px(s, c.ctx))
    {
        out.insert("spacing", format!("{spacing:.2}"));
    }
    if c.get("font-variant-numeric").is_some_and(|numeric| numeric.contains("tabular-nums")) {
        out.insert("tabular", "true".into());
    }
    out
}

/// The text's properties, for any view with text.
fn text_props(c: &Computed) -> BTreeMap<String, String> {
    let mut props = BTreeMap::new();
    props.insert("style.fontSize".into(), format!("{:.2}", c.font_size));
    props.insert("style.color".into(), values::argb(c.color));
    props.insert("style.fontWeight".into(), c.weight().to_string());
    if matches!(c.get("font-style"), Some("italic" | "oblique")) {
        props.insert("style.italic".into(), "true".into());
    }
    props.insert("style.fontFamily".into(), family(c.get("font-family")).into());
    // A unitless line-height scales with each run's size (a big run's line is taller); a length
    // is every line's.
    match c.get("line-height").filter(|line| *line != "normal").and_then(values::number) {
        Some(scale) => {
            props.insert("style.lineScale".into(), format!("{scale:.3}"));
        }
        None => {
            if let Some(line) = c.line_height() {
                props.insert("style.lineHeight".into(), format!("{line:.2}"));
            }
        }
    }
    if let Some(spacing) =
        c.get("letter-spacing").filter(|s| *s != "normal").and_then(|s| values::px(s, c.ctx))
    {
        props.insert("style.letterSpacing".into(), format!("{spacing:.2}"));
    }
    if let Some(align) =
        c.get("text-align").filter(|a| !matches!(*a, "start" | "left" | "-webkit-auto"))
    {
        props.insert("style.textAlign".into(), align.to_string());
    }
    if c.get("font-variant-numeric").is_some_and(|numeric| numeric.contains("tabular-nums")) {
        props.insert("style.tabular".into(), "true".into());
    }
    props
}

fn flag(on: bool) -> String {
    if on { "true".into() } else { "false".into() }
}

/// The ops that bring the screen from what was sent last to what the document says now: the
/// views' changes, applied by `apply` at once, then their layout, whose frames are returned.
pub fn render() -> Vec<u8> {
    let began = std::time::Instant::now();
    // Nothing that the views come from changed since the last render (the document, what fields
    // hold, the title, the focus, the screen, the stylesheets): nothing to send.
    let unchanged = engine::with(|engine| {
        let (parts, loading) = stylesheet(engine);
        let mut hasher = std::collections::hash_map::DefaultHasher::new();
        for part in &parts {
            match part {
                css::Part::Table(table) => (table.as_ptr() as usize).hash(&mut hasher),
                css::Part::Text(text) => text.len().hash(&mut hasher),
            }
        }
        engine.dom.version.hash(&mut hasher);
        let mut values: Vec<(&NodeId, &String)> = engine.values.iter().collect();
        values.sort();
        values.hash(&mut hasher);
        engine.title.hash(&mut hasher);
        FOCUS.with(|focus| focus.borrow().hash(&mut hasher));
        SCREEN.with(|screen| {
            let screen = screen.borrow();
            (screen.width.to_bits(), screen.height.to_bits(), screen.dark, screen.reduced)
                .hash(&mut hasher);
        });
        loading.hash(&mut hasher);
        let key = hasher.finish();
        let shown = SHOWN.with(|shown| shown.borrow().is_some());
        LAST_KEY.with(|last| {
            let same = shown && last.get() == key;
            last.set(key);
            same
        })
    });
    if unchanged {
        return Vec::new();
    }
    let (root, mut views, title, loading) = engine::with(|engine| {
        let (root, views, loading) = project(engine);
        (root, views, engine.title.clone(), loading)
    });
    let screen = SCREEN.with(|screen| *screen.borrow());
    // What a change starts moving (D-142): CSS transitions (view, key, from, timing), and the views
    // whose own size or transform their style changed (a transition of those is a change of style,
    // not of layout, as CSS's).
    let mut starts: Vec<(u64, String, String, Timing)> = Vec::new();
    let mut restyled: std::collections::HashSet<(u64, &'static str)> =
        std::collections::HashSet::new();
    let settling = SETTLING.with(|settling| settling.get()) || !WHOLE.with(|whole| whole.get());
    // The views sent last time and taken again unchanged (the layout's tree has them already).
    let mut same: crate::fx::HashSet<u64> = Default::default();
    // A view made flat or given its view again: what it holds moves between views.
    let mut kinds_changed = false;
    let first = SHOWN.with(|shown| {
        let mut shown = shown.borrow_mut();
        // Nothing shown yet and a stylesheet still on its way: the first frame waits for it, as a
        // browser's does for one in the <head> (no flash of unstyled views). One that fails, or one
        // a later frame names, doesn't hold the screen.
        if shown.is_none() && loading {
            return None;
        }
        let mut ops = Ops::default();
        let empty = HashMap::default();
        let (old_root, old, old_title) = match shown.as_ref() {
            Some(last) => (Some(last.root), &last.views, last.title.clone()),
            None => (None, &empty, None),
        };
        // A navigation's view transition (D-142): the page left pictured first, before anything of
        // it changes, with holes where its named views are (they stay, live).
        if PAGE_WANTED.with(|page| page.replace(false))
            && !old.is_empty()
            && PAGE_ANIMATIONS.with(|page| page.borrow().is_some())
        {
            let mut named: Vec<u64> =
                old.iter().filter(|(_, view)| view.named).map(|(id, _)| *id).collect();
            named.sort_unstable();
            ops.snapshot(PAGE, &named);
            PAGE_PLAY.with(|play| play.set(true));
            PAGE_SHOWN.with(|shown| shown.set(true));
        }
        let mut ids: Vec<&u64> = views.keys().collect();
        ids.sort();
        // A view whose kind changed is made again.
        for &id in &ids {
            if let Some(was) = old.get(id)
                && was.kind != views[id].kind
                && was.kind != "flat"
            {
                ops.destroy(*id);
            }
        }
        // Every view made first, then their properties, then their children: a box's children
        // may be newer than it.
        let was = |id: &u64, view: &View| old.get(id).filter(|was| was.kind == view.kind);
        for &id in &ids {
            if was(id, &views[id]).is_none() && views[id].kind != "flat" {
                ops.create(*id, views[id].kind, &views[id].tag);
            }
        }
        for &id in &ids {
            let view = &views[id];
            let was = was(id, view);
            // The very view sent last time (taken again by the projection): nothing to say of it.
            if was.is_some_and(|was| Rc::ptr_eq(was, view)) {
                same.insert(*id);
                continue;
            }
            if view.kind == "flat" {
                continue;
            }
            // A key that moves (D-142): a change to it with a transition starts one, from what is
            // shown; one an animation moves is the animation's to send.
            let mut changed = |key: &String, value: &str, ops: &mut Ops| {
                if let Some(was) = was
                    && motion::KEYS.contains(&key.as_str())
                {
                    if let Some(timing) = transition_of(view, key).filter(|_| !settling) {
                        let from = MOTION
                            .with(|motion| motion.borrow().shown(*id, key).map(str::to_string))
                            .or_else(|| was.props.get(key).cloned())
                            .unwrap_or_default();
                        starts.push((*id, key.clone(), from, timing));
                        return;
                    }
                    if MOTION.with(|motion| motion.borrow().drives(*id, key)) {
                        return;
                    }
                }
                ops.set(*id, key, value);
            };
            for (key, value) in &view.props {
                if was.and_then(|was| was.props.get(key)) != Some(value) {
                    changed(key, value, &mut ops);
                }
            }
            if let Some(was) = was {
                for key in was.props.keys() {
                    if !view.props.contains_key(key) {
                        changed(key, "", &mut ops);
                    }
                }
            }
            if let Some(was) = was
                && !settling
            {
                if was.transform != view.transform || was.origin != view.origin {
                    restyled.insert((*id, "style.transform"));
                }
                if was.style.size != view.style.size
                    || was.style.min_size != view.style.min_size
                    || was.style.max_size != view.style.max_size
                    || was.style.inset != view.style.inset
                {
                    restyled.insert((*id, motion::FRAME));
                }
            }
        }
        kinds_changed =
            views.iter().any(|(id, view)| old.get(id).is_some_and(|was| was.kind != view.kind));
        // A view made again (its kind changed) is put back in its parent: the parent's children are
        // sent again though their ids are the same.
        let remade: std::collections::HashSet<u64> = ids
            .iter()
            .filter(|id| old.get(**id).is_some_and(|was| was.kind != views[**id].kind))
            .map(|id| **id)
            .collect();
        for &id in &ids {
            let view = &views[id];
            let was = was(id, view);
            if view.kind == "flat" || was.is_some_and(|was| Rc::ptr_eq(was, view)) {
                continue;
            }
            // Its children as the phone has them: a flat one's own in its place.
            let now = drawn_children(&view.children, &views);
            let then = was.map(|was| drawn_children(&was.children, old));
            let moved = !remade.is_empty() && now.iter().any(|child| remade.contains(child));
            if (moved || then.as_deref() != Some(&*now))
                && (matches!(view.kind, "box" | "scrollx" | "scrolly" | "scrollxy" | "layer")
                    || was.is_some_and(|was| !was.children.is_empty()))
            {
                ops.children(*id, &now);
            }
        }
        let mut gone: Vec<&u64> = old.keys().filter(|id| !views.contains_key(*id)).collect();
        gone.sort();
        for &id in gone {
            if old[&id].kind != "flat" {
                ops.destroy(id);
            }
            // What moved it stops; a part on its way out it was in counts it gone.
            let ended = MOTION.with(|motion| motion.borrow_mut().forget(id));
            out_ended(ended);
        }
        for id in remade.iter() {
            let ended = MOTION.with(|motion| motion.borrow_mut().forget(*id));
            out_ended(ended);
        }
        if old_root != Some(root) || remade.contains(&root) {
            ops.root(root);
        }
        if title != old_title
            && let Some(title) = &title
        {
            ops.title(title);
        }
        // A view made again is sent its frame and transform again.
        let remade: Vec<u64> =
            views.iter().filter(|(id, view)| was(id, view).is_none()).map(|(id, _)| *id).collect();
        let (mut frames, mut transforms, mut insets, mut lifts) = match shown.take() {
            Some(last) => (last.frames, last.transforms, last.insets, last.lifts),
            None => {
                (HashMap::default(), HashMap::default(), HashMap::default(), HashMap::default())
            }
        };
        for id in remade {
            frames.remove(&id);
            transforms.remove(&id);
            insets.remove(&id);
            lifts.remove(&id);
        }
        *shown = Some(Shown {
            root,
            views: HashMap::default(),
            title,
            frames,
            transforms,
            insets,
            lifts,
        });
        Some(ops.bytes)
    });
    let Some(first) = first else { return Vec::new() };
    let projected = began.elapsed();
    if !first.is_empty() {
        crate::apply_now(&first);
    }
    let applied = began.elapsed();
    // The layout: the views' styles, children and texts given to Taffy, then laid out.
    let started = std::time::Instant::now();
    TREE.with(|tree| {
        let mut tree = tree.borrow_mut();
        tree.sync(
            root,
            views.iter().filter(|(id, _)| **id != LAYER).map(|(id, view)| {
                (
                    *id,
                    layout::Want {
                        style: &view.style,
                        children: &view.flow,
                        content: &view.content,
                        same: same.contains(id),
                    },
                )
            }),
        );
        tree.compute(root, screen.width, screen.height, &mut crate::PlatformMeasurer);
    });
    let laid_out = started.elapsed();
    let mut ops = Ops::default();
    SHOWN.with(|shown| {
        let mut shown = shown.borrow_mut();
        let Some(shown) = shown.as_mut() else { return };
        TREE.with(|tree| {
            let tree = tree.borrow();
            // Nothing laid out moved, and no view made flat or given its view again: only the views
            // that changed can have a new frame, inset or transform.
            let whole = tree.touched() || kinds_changed;
            let mut ids: Vec<u64> = if whole {
                views.keys().copied().collect()
            } else {
                views.keys().copied().filter(|id| !same.contains(id)).collect()
            };
            ids.sort();
            // Where flat views put what they hold, in the view the phone has it in.
            let lifts = whole.then(|| lifts_of(root, &views, &tree));
            // Each view's parent as drawn, for a hoisted view's frame (moved from its containing
            // block into the stacking context it is drawn in).
            let mut drawn_in: HashMap<u64, u64> = HashMap::default();
            if ids.iter().any(|id| views.get(id).is_some_and(|view| view.hoisted_from.is_some())) {
                for (id, view) in views.iter() {
                    for child in &view.children {
                        drawn_in.insert(*child, *id);
                    }
                }
            }
            let mut placed: HashMap<u64, [f32; 2]> = HashMap::default();
            fn place(
                id: u64,
                views: &HashMap<u64, Rc<View>>,
                drawn_in: &HashMap<u64, u64>,
                tree: &layout::Tree,
                placed: &mut HashMap<u64, [f32; 2]>,
                depth: u32,
            ) -> [f32; 2] {
                if let Some(at) = placed.get(&id) {
                    return *at;
                }
                let own =
                    tree.frame(id).map(|(frame, _)| [frame[0], frame[1]]).unwrap_or([0.0, 0.0]);
                let mut at = own;
                if let Some(block) = views.get(&id).and_then(|view| view.hoisted_from)
                    && depth < 64
                {
                    // Its containing block's place, in what it is drawn in.
                    let target = drawn_in.get(&id).copied();
                    let mut up = Some(block);
                    while let Some(view) = up {
                        if Some(view) == target {
                            break;
                        }
                        let offset = place(view, views, drawn_in, tree, placed, depth + 1);
                        at[0] += offset[0];
                        at[1] += offset[1];
                        up = drawn_in.get(&view).copied();
                    }
                }
                placed.insert(id, at);
                at
            }
            for id in ids {
                let frame = if id == LAYER {
                    Some(([0.0, 0.0, screen.width, screen.height], [screen.width, screen.height]))
                } else if views[&id].hoisted_from.is_some() {
                    tree.frame(id).map(|(frame, content)| {
                        let at = place(id, &views, &drawn_in, &tree, &mut placed, 0);
                        ([at[0], at[1], frame[2], frame[3]], content)
                    })
                } else {
                    tree.frame(id)
                };
                let Some(frame) = frame else { continue };
                // A flat view's frame is kept for what is placed in it; the phone has no view for it.
                if views[&id].kind == "flat" {
                    shown.frames.insert(id, frame);
                    continue;
                }
                let lift = match &lifts {
                    Some(lifts) => lifts.get(&id).copied(),
                    None => shown.lifts.get(&id).copied(),
                }
                .unwrap_or([0.0, 0.0]);
                let lifted = shown.lifts.get(&id).copied().unwrap_or([0.0, 0.0]) != lift;
                let known = shown.frames.contains_key(&id);
                let placed_anew = shown.frames.get(&id) != Some(&frame);
                if placed_anew || lifted {
                    // A size or place its style changed, with a transition (D-142): the view moves
                    // there; what that moves around it goes at once.
                    let timed = shown
                        .frames
                        .get(&id)
                        .filter(|old| old.0 != frame.0 && restyled.contains(&(id, motion::FRAME)))
                        .and_then(|old| {
                            transition_of(&views[&id], motion::FRAME).map(|timing| (old.0, timing))
                        });
                    if let Some((old, timing)) = timed {
                        let from = MOTION
                            .with(|motion| {
                                motion.borrow().shown(id, motion::FRAME).map(str::to_string)
                            })
                            .unwrap_or_else(|| frame_text(old));
                        starts.push((id, motion::FRAME.to_string(), from, timing));
                    } else if !MOTION.with(|motion| motion.borrow().drives(id, motion::FRAME)) {
                        ops.frame(id, lifted_frame(frame.0, lift));
                    }
                    if placed_anew && (views[&id].kind.starts_with("scroll") || id == root) {
                        ops.extent(id, frame.1);
                    }
                    shown.frames.insert(id, frame);
                }
                let view = &views[&id];
                if matches!(view.kind, "text" | "input" | "textarea" | "image" | "video" | "select")
                    && let Some(inset) = tree.inset(id)
                    && shown.insets.get(&id) != Some(&inset)
                {
                    ops.set(
                        id,
                        "style.inset",
                        &format!("{} {} {} {}", inset[0], inset[1], inset[2], inset[3]),
                    );
                    shown.insets.insert(id, inset);
                }
                let transform = match &view.transform {
                    Some(transform) => {
                        let [tx, ty, sx, sy, rotate] = transform.resolve(frame.0[2], frame.0[3]);
                        let ox = view.origin.0.px(frame.0[2]).unwrap_or(frame.0[2] / 2.0);
                        let oy = view.origin.1.px(frame.0[3]).unwrap_or(frame.0[3] / 2.0);
                        format!("{tx} {ty} {sx} {sy} {rotate} {ox} {oy}")
                    }
                    None => String::new(),
                };
                if shown.transforms.get(&id).map(String::as_str).unwrap_or("") != transform {
                    let timed = (known && restyled.contains(&(id, "style.transform")))
                        .then(|| transition_of(view, "style.transform"))
                        .flatten();
                    if let Some(timing) = timed {
                        let from = MOTION
                            .with(|motion| {
                                motion.borrow().shown(id, "style.transform").map(str::to_string)
                            })
                            .or_else(|| shown.transforms.get(&id).cloned())
                            .unwrap_or_default();
                        starts.push((id, "style.transform".into(), from, timing));
                    } else if !MOTION.with(|motion| motion.borrow().drives(id, "style.transform")) {
                        ops.set(id, "style.transform", &transform);
                    }
                    if transform.is_empty() {
                        shown.transforms.remove(&id);
                    } else {
                        shown.transforms.insert(id, transform);
                    }
                }
            }
            // `@container`: each size container's content width; one that changed has the screen
            // projected again (`take_rerender`), its queries answered by it.
            let mut widths: HashMap<NodeId, f32> = HashMap::default();
            for (id, _) in views.iter().filter(|(_, view)| view.container) {
                if let (Some(node), Some((frame, _)), Some(inset)) =
                    (node_of(*id), tree.frame(*id), tree.inset(*id))
                {
                    widths.insert(node, (frame[2] - inset[1] - inset[3]).max(0.0));
                }
            }
            CONTAINERS.with(|containers| {
                let mut containers = containers.borrow_mut();
                let moved = widths.iter().any(|(node, width)| {
                    containers.get(node).is_none_or(|was| (was - width).abs() > 0.5)
                }) || containers.len() != widths.len();
                if moved {
                    *containers = widths;
                    CONTAINERS_MOVED.with(|flag| flag.set(true));
                    LAST_KEY.with(|last| last.set(0));
                }
            });
            shown.frames.retain(|id, _| views.contains_key(id));
            shown.insets.retain(|id, _| views.contains_key(id));
            if let Some(lifts) = lifts {
                shown.lifts = lifts;
            }
        });
        // `on:viewport`: an element's scroll and its padding box's size, as a browser's tells it
        // (`scrollTop,scrollLeft,clientWidth,clientHeight`), when they changed.
        let listening: Vec<(u64, NodeId)> = engine::with(|engine| {
            views
                .keys()
                .filter(|id| **id & !LOW == 0)
                .filter_map(|id| node_of(*id).map(|node| (*id, node)))
                .filter(|(_, node)| engine.listens(*node, "viewport"))
                .collect()
        });
        if !listening.is_empty() {
            TREE.with(|tree| {
                let tree = tree.borrow();
                VIEWPORTS.with(|viewports| {
                    let mut viewports = viewports.borrow_mut();
                    for (id, node) in listening {
                        let Some((frame, _)) = shown.frames.get(&id) else { continue };
                        let border = tree.border(id).unwrap_or([0.0; 4]);
                        let (top, left) = SCROLLS
                            .with(|scrolls| scrolls.borrow().get(&node).copied())
                            .unwrap_or((0.0, 0.0));
                        let said = format!(
                            "{},{},{},{}",
                            top.round(),
                            left.round(),
                            (frame[2] - border[1] - border[3]).round(),
                            (frame[3] - border[0] - border[2]).round()
                        );
                        if viewports.0.get(&node) != Some(&said) {
                            viewports.0.insert(node, said.clone());
                            viewports.1.push((node, said));
                        }
                    }
                });
            });
        }
        shown.views = std::mem::take(&mut views);
        // What this render starts moving, and each moving view's look now (D-142).
        moves_after_layout(shown, std::mem::take(&mut starts), screen.reduced, &mut ops);
        if !engine::reading() {
            WHOLE.with(|whole| whole.set(true));
        }
    });
    LAST_LAYOUT.with(|last| last.set(laid_out.as_secs_f64() * 1000.0));
    let ms = |d: std::time::Duration| d.as_secs_f64() * 1000.0;
    let count =
        SHOWN.with(|shown| shown.borrow().as_ref().map(|shown| shown.views.len()).unwrap_or(0));
    let said = format!(
        "rocx: render of {count} views: projected and diffed in {:.2} ms, {} bytes applied in {:.2} ms, laid out in {:.2} ms, {} bytes of frames",
        ms(projected),
        first.len(),
        ms(applied - projected),
        ms(laid_out),
        ops.bytes.len()
    );
    RENDERS.with(|renders| {
        let n = renders.get();
        renders.set(n + 1);
        crate::log(if n < 3 { crate::Level::Info } else { crate::Level::Debug }, &said);
    });
    ops.bytes
}

/// A view's children as the phone has them: a flat child's own in its place (and so on down).
fn drawn_children<'a>(
    children: &'a [u64],
    views: &HashMap<u64, Rc<View>>,
) -> std::borrow::Cow<'a, [u64]> {
    if !children.iter().any(|child| views.get(child).is_some_and(|view| view.kind == "flat")) {
        return std::borrow::Cow::Borrowed(children);
    }
    fn walk(children: &[u64], views: &HashMap<u64, Rc<View>>, out: &mut Vec<u64>) {
        for &child in children {
            match views.get(&child) {
                Some(view) if view.kind == "flat" => walk(&view.children, views, out),
                _ => out.push(child),
            }
        }
    }
    let mut out = Vec::new();
    walk(children, views, &mut out);
    std::borrow::Cow::Owned(out)
}

/// For each view drawn in flat views: the sum of their places (a flat view is in the flow, so its
/// frame is Taffy's in the view it is drawn in). Each place is on the screen's pixels, as the
/// applier rounds a view's edges in its parent: the view lands on the very pixels it would have
/// with a view for each box.
fn lifts_of(
    root: u64,
    views: &HashMap<u64, Rc<View>>,
    tree: &layout::Tree,
) -> HashMap<u64, [f32; 2]> {
    let mut lifts = HashMap::default();
    if !views.values().any(|view| view.kind == "flat") {
        return lifts;
    }
    let density = crate::density();
    let snap = |dp: f32| ((dp * density + 0.5) as i32) as f32 / density;
    let mut stack: Vec<(u64, [f32; 2])> = vec![(root, [0.0, 0.0]), (LAYER, [0.0, 0.0])];
    while let Some((id, at)) = stack.pop() {
        let Some(view) = views.get(&id) else { continue };
        if view.kind == "flat" {
            let own = tree
                .frame(id)
                .map(|(frame, _)| [snap(frame[0]), snap(frame[1])])
                .unwrap_or([0.0, 0.0]);
            let at = [at[0] + own[0], at[1] + own[1]];
            stack.extend(view.children.iter().map(|child| (*child, at)));
        } else {
            if at != [0.0, 0.0] {
                lifts.insert(id, at);
            }
            stack.extend(view.children.iter().map(|child| (*child, [0.0, 0.0])));
        }
    }
    lifts
}

fn lifted_frame(frame: [f32; 4], lift: [f32; 2]) -> [f32; 4] {
    [frame[0] + lift[0], frame[1] + lift[1], frame[2], frame[3]]
}

/// A key's transition on a view, if its style has one (D-142).
fn transition_of(view: &View, key: &str) -> Option<Timing> {
    view.motion
        .as_ref()?
        .transitions
        .iter()
        .find(|(have, _)| have == key)
        .map(|(_, timing)| timing.clone())
}

fn frame_text(frame: [f32; 4]) -> String {
    format!("{} {} {} {}", frame[0], frame[1], frame[2], frame[3])
}

/// A key's value as the view has it on its own (what an animation moves over), and its frame.
fn under_of(shown: &Shown, id: u64, key: &str) -> (Option<String>, [f32; 4]) {
    let frame = shown.frames.get(&id).map(|frame| frame.0).unwrap_or([0.0; 4]);
    let own = match key {
        "style.transform" => shown.transforms.get(&id).cloned(),
        motion::FRAME => Some(frame_text(frame)),
        key => shown.views.get(&id).and_then(|view| view.props.get(key).cloned()),
    };
    (own, frame)
}

/// A CSS animation as motion.rs plays it: a track a key its keyframes set, each keyframe's segment
/// eased by its own timing function or the animation's, an implicit first keyframe the element's own.
fn css_animation(animation: &CssAnimation, frame: [f32; 4]) -> Animation {
    let resolved: Vec<(f64, Option<Easing>, BTreeMap<String, String>)> = animation
        .frames
        .iter()
        .map(|(at, easing, pose)| (*at, easing.clone(), pose.resolve(frame)))
        .collect();
    let mut keys: Vec<String> = Vec::new();
    for (_, _, looks) in &resolved {
        for key in looks.keys() {
            if !keys.contains(key) {
                keys.push(key.clone());
            }
        }
    }
    let tracks = keys
        .iter()
        .map(|key| {
            let mut frames: Vec<Keyframe> = resolved
                .iter()
                .filter_map(|(at, easing, looks)| {
                    looks.get(key).map(|look| Keyframe {
                        at: *at,
                        look: Some(look.clone()),
                        easing: Some(easing.clone().unwrap_or_else(|| animation.easing.clone())),
                    })
                })
                .collect();
            if !frames.iter().any(|frame| frame.at <= 0.0) {
                frames.insert(
                    0,
                    Keyframe { at: 0.0, look: None, easing: Some(animation.easing.clone()) },
                );
            }
            Track::new(key, frames)
        })
        .collect();
    let mut played = Animation::new(
        Moving::Css(animation.name.clone(), animation.index),
        animation.timing.clone(),
        tracks,
    );
    if animation.paused {
        played.paused_at = Some(0.0);
    }
    played
}

/// Parts on their way out whose elements' animations are over (or never started): taken away by
/// the next pump (`take_done`).
fn out_ended(tokens: Vec<u64>) {
    if tokens.is_empty() {
        return;
    }
    OUTS.with(|outs| {
        let mut outs = outs.borrow_mut();
        for token in tokens {
            if let Some(left) = outs.get_mut(&token) {
                *left = left.saturating_sub(1);
                if *left == 0 {
                    outs.remove(&token);
                    DONE.with(|done| done.borrow_mut().push(token));
                }
            }
        }
    });
}

/// The parts whose transitions out are over, taken (lib.rs takes them away, `engine::left`).
pub fn take_done() -> Vec<u64> {
    DONE.with(|done| std::mem::take(&mut *done.borrow_mut()))
}

/// What a render starts moving (D-142), after its layout: the CSS transitions its changes started
/// (from what was shown to the view's own); the CSS animations each view's style names now; Roc's
/// transitions in of what came and out of what is going; the glides of what a change of the page
/// moved; then every moving view's look as it is now, into `ops`.
fn moves_after_layout(
    shown: &Shown,
    starts: Vec<(u64, String, String, Timing)>,
    reduced: bool,
    ops: &mut Ops,
) {
    let frame_of = |id: u64| shown.frames.get(&id).map(|frame| frame.0).unwrap_or([0.0; 4]);
    let moves_of = |id: u64| shown.views.get(&id).and_then(|view| view.motion.as_deref());
    let entering = engine::with(|engine| std::mem::take(&mut engine.entering));
    let leaving = engine::leaving_now();
    let moved = engine::with(engine::moved);
    MOTION.with(|motion| {
        let mut motion = motion.borrow_mut();
        for (id, key, from, timing) in starts {
            let track = Track::new(
                &key,
                vec![
                    Keyframe { at: 0.0, look: Some(from), easing: None },
                    Keyframe { at: 1.0, look: None, easing: None },
                ],
            );
            motion.play(id, Animation::new(Moving::Transition(key), timing, vec![track]));
        }
        // CSS animations: each view's declared now, and those that had some.
        let mut animated: Vec<u64> = shown
            .views
            .iter()
            .filter(|(_, view)| {
                view.motion.as_ref().is_some_and(|moves| !moves.animations.is_empty())
            })
            .map(|(id, _)| *id)
            .collect();
        let had: Vec<u64> = motion
            .running
            .iter()
            .filter(|(id, list)| {
                !animated.contains(id)
                    && list.iter().any(|animation| matches!(animation.kind, Moving::Css(..)))
            })
            .map(|(id, _)| *id)
            .collect();
        animated.extend(had);
        for id in animated {
            let declared = moves_of(id)
                .map(|moves| {
                    moves
                        .animations
                        .iter()
                        .map(|animation| css_animation(animation, frame_of(id)))
                        .collect()
                })
                .unwrap_or_default();
            motion.declare(id, declared);
        }
        // Roc's: what came plays from its hidden look to its own; what goes from its own to its
        // hidden look, held there until its part is taken away. None for less motion.
        for node in entering {
            let id = native_id(node);
            let Some((pose, timing)) = moves_of(id).and_then(|moves| moves.enter.clone()) else {
                continue;
            };
            if reduced {
                continue;
            }
            let tracks = pose
                .resolve(frame_of(id))
                .into_iter()
                .map(|(key, look)| {
                    Track::new(&key, vec![Keyframe { at: 0.0, look: Some(look), easing: None }])
                })
                .collect();
            motion.play(id, Animation::new(Moving::In, timing, tracks));
        }
        for (token, outs) in leaving {
            let mut started = 0;
            for node in outs {
                let id = native_id(node);
                let Some((pose, timing)) = moves_of(id).and_then(|moves| moves.leave.clone())
                else {
                    continue;
                };
                if reduced {
                    continue;
                }
                let tracks = pose
                    .resolve(frame_of(id))
                    .into_iter()
                    .map(|(key, look)| {
                        Track::new(&key, vec![Keyframe { at: 0.0, look: Some(look), easing: None }])
                    })
                    .collect();
                motion.play(id, Animation::new(Moving::Out(token), timing, tracks));
                started += 1;
            }
            if started == 0 {
                DONE.with(|done| done.borrow_mut().push(token));
            } else {
                OUTS.with(|outs| outs.borrow_mut().insert(token, started));
            }
        }
        glide(shown, &mut motion, &moved, reduced);
        if PAGE_PLAY.with(|play| play.replace(false))
            && let Some((old, new)) = PAGE_ANIMATIONS.with(|page| page.borrow_mut().take())
        {
            play_page(shown, &mut motion, &old, &new);
        }
        let now = motion.clock;
        let frame = motion.frame(now, false, &|id, key| under_of(shown, id, key));
        for (id, key, value) in frame.sets {
            if key == motion::FRAME {
                let n: Vec<f32> =
                    value.split_whitespace().filter_map(|word| word.parse().ok()).collect();
                if n.len() == 4 {
                    ops.moved(
                        id,
                        lifted_frame(
                            [n[0], n[1], n[2], n[3]],
                            shown.lifts.get(&id).copied().unwrap_or([0.0, 0.0]),
                        ),
                    );
                }
            } else {
                ops.set(id, &key, &value);
            }
        }
    });
}

/// A view transition's animations (D-142): the old page's on its picture (`PAGE`), the new page's on
/// each of its outermost views that hold no named one (a named one stays as it is, as its own group
/// in a browser's).
fn play_page(shown: &Shown, motion: &mut Motion, old: &[CssAnimation], new: &[CssAnimation]) {
    let screen = SCREEN.with(|screen| *screen.borrow());
    let as_page = |animation: &CssAnimation, frame: [f32; 4]| {
        let mut played = css_animation(animation, frame);
        played.kind = Moving::Page;
        played
    };
    for animation in old {
        motion.play(PAGE, as_page(animation, [0.0, 0.0, screen.width, screen.height]));
    }
    // What holds a named view: walked into; what doesn't: animated whole.
    let mut parents: HashMap<u64, u64> = HashMap::default();
    for (id, view) in shown.views.iter() {
        for child in &view.children {
            parents.insert(*child, *id);
        }
    }
    let mut holding: std::collections::HashSet<u64> = std::collections::HashSet::new();
    for (id, _) in shown.views.iter().filter(|(_, view)| view.named) {
        let mut at = parents.get(id);
        while let Some(parent) = at {
            if !holding.insert(*parent) {
                break;
            }
            at = parents.get(parent);
        }
    }
    let mut tops = Vec::new();
    let mut stack = vec![shown.root, LAYER];
    while let Some(id) = stack.pop() {
        let Some(view) = shown.views.get(&id) else { continue };
        if view.named || (id == LAYER && view.children.is_empty()) {
            continue;
        }
        // A flat view has no view of its own to animate: what it holds is animated instead.
        if holding.contains(&id) || view.kind == "flat" {
            stack.extend(view.children.iter().copied());
        } else {
            tops.push(id);
        }
    }
    for id in tops {
        let frame = shown.frames.get(&id).map(|frame| frame.0).unwrap_or([0.0; 4]);
        for animation in new {
            motion.play(id, as_page(animation, frame));
        }
    }
}

/// `transition:move` (D-031): each view that glides and that a
/// change of the page moved (`moved`) plays from where it was after the last render to where it is
/// (FLIP), its size too; one with a key that came as one with the same key went glides from the
/// other's place, plays no transition in, and the other's part goes at once: not one that came with
/// another page (D-295). One inside another that glides moves with it. Places are on the page, as
/// laid out. None for less motion (`reduced`).
fn glide(shown: &Shown, motion: &mut Motion, moved: &engine::Moved, reduced: bool) {
    let gliders: Vec<(u64, Timing, Option<String>, bool)> = shown
        .views
        .iter()
        .filter_map(|(id, view)| {
            let timing = view.motion.as_ref()?.glide.clone()?;
            let node = node_of(*id)?;
            let (key, leaving) = engine::with(|engine| {
                (engine.keys.get(&node).cloned(), engine::is_leaving(engine, node))
            });
            Some((*id, timing, key, leaving))
        })
        .collect();
    GLIDERS.with(|last| {
        let mut last = last.borrow_mut();
        if gliders.is_empty() && last.0.is_empty() {
            return;
        }
        // Each view's parent as drawn, for its place on the page.
        let mut parents: HashMap<u64, u64> = HashMap::default();
        for (id, view) in shown.views.iter() {
            for child in &view.children {
                parents.insert(*child, *id);
            }
        }
        let page_box = |id: u64| -> Option<[f32; 4]> {
            let frame = shown.frames.get(&id)?.0;
            let (mut x, mut y) = (frame[0], frame[1]);
            let mut at = parents.get(&id);
            while let Some(parent) = at {
                if let Some(up) = shown.frames.get(parent) {
                    x += up.0[0];
                    y += up.0[1];
                }
                at = parents.get(parent);
            }
            Some([x, y, frame[2], frame[3]])
        };
        let boxes: HashMap<u64, [f32; 4]> =
            gliders.iter().filter_map(|(id, ..)| page_box(*id).map(|place| (*id, place))).collect();
        if moved.changed && !reduced {
            let staying: std::collections::HashSet<u64> =
                gliders.iter().filter(|glider| !glider.3).map(|glider| glider.0).collect();
            // The keyed ones that went (taken away, or on their way out): where they were.
            let went: HashMap<&String, (u64, [f32; 4])> = last
                .1
                .iter()
                .filter(|(_, (id, _))| !staying.contains(id))
                .map(|(key, place)| (key, *place))
                .collect();
            let mut moving: Vec<(u64, [f32; 4], [f32; 4], Timing)> = Vec::new();
            for (id, timing, key, leaving) in &gliders {
                if *leaving {
                    continue;
                }
                let Some(to) = boxes.get(id).copied() else { continue };
                let from = match last.0.get(id) {
                    // Where it is seen: a glide playing has it away from its place (a browser reads
                    // the box with its glide's translation, and the next glide starts there).
                    Some(from) => {
                        let seen = |text: Option<&str>| -> [f32; 2] {
                            let n: Vec<f32> = text
                                .unwrap_or("")
                                .split_whitespace()
                                .filter_map(|word| word.parse().ok())
                                .collect();
                            if n.len() == 7 { [n[0], n[1]] } else { [0.0, 0.0] }
                        };
                        let (shown_at, own) = (
                            seen(motion.shown(*id, "style.transform")),
                            seen(shown.transforms.get(id).map(String::as_str)),
                        );
                        let away = if motion.drives(*id, "style.transform") {
                            [shown_at[0] - own[0], shown_at[1] - own[1]]
                        } else {
                            [0.0, 0.0]
                        };
                        [from[0] + away[0], from[1] + away[1], from[2], from[3]]
                    }
                    None => {
                        let pairs = node_of(*id)
                            .is_some_and(|node| engine::with(|engine| moved.pairs(engine, node)));
                        let Some((other, from)) =
                            key.as_ref().filter(|_| pairs).and_then(|key| went.get(key)).copied()
                        else {
                            continue;
                        };
                        // A pair: no transition in for it, and the other's part gone at once.
                        motion.stop(*id, |kind| matches!(kind, Moving::In));
                        if let Some(token) = node_of(other).and_then(engine::leaving_token_of) {
                            DONE.with(|done| done.borrow_mut().push(token));
                        }
                        from
                    }
                };
                let resized = (from[2] - to[2]).abs() >= 0.5 || (from[3] - to[3]).abs() >= 0.5;
                if (from[0] - to[0]).abs() >= 0.5 || (from[1] - to[1]).abs() >= 0.5 || resized {
                    moving.push((*id, from, to, timing.clone()));
                }
            }
            let ids: std::collections::HashSet<u64> = moving.iter().map(|each| each.0).collect();
            for (id, from, to, timing) in moving {
                let mut carried = false;
                let mut at = parents.get(&id);
                while let Some(parent) = at {
                    if ids.contains(parent) {
                        carried = true;
                        break;
                    }
                    at = parents.get(parent);
                }
                if carried {
                    continue;
                }
                let scale = |a: f32, b: f32| if b > 0.0 { a / b } else { 1.0 };
                if std::env::var("ROCX_TRACE_GLIDES").is_ok() {
                    crate::log(
                        crate::Level::Info,
                        &format!("rocx: glide #{id} from {from:?} to {to:?}"),
                    );
                }
                motion.play(
                    id,
                    Animation::new(
                        Moving::Glide([
                            from[0] - to[0],
                            from[1] - to[1],
                            scale(from[2], to[2]),
                            scale(from[3], to[3]),
                        ]),
                        timing,
                        Vec::new(),
                    ),
                );
            }
        }
        let keyed: HashMap<String, (u64, [f32; 4])> = gliders
            .iter()
            .filter(|glider| !glider.3)
            .filter_map(|(id, _, key, _)| Some((key.clone()?, (*id, *boxes.get(id)?))))
            .collect();
        *last = (boxes, keyed);
    });
}

/// The display's frame at `now` (ms, D-142): every moving view's look, as ops; the parts whose
/// transitions out ended are noted (`take_done`), and the events animations ended with
/// (`animationend`, `transitionend`), by element.
pub fn tick(now: f64) -> (Vec<u8>, Vec<(NodeId, &'static str, String)>) {
    let mut ops = Ops::default();
    let frame = SHOWN.with(|shown| {
        let shown = shown.borrow();
        let shown = shown.as_ref()?;
        Some(MOTION.with(|motion| {
            motion.borrow_mut().frame(now, true, &|id, key| under_of(shown, id, key))
        }))
    });
    let Some(frame) = frame else { return (Vec::new(), Vec::new()) };
    // The old page's picture goes once its animation is over.
    if PAGE_SHOWN.with(|page| page.get())
        && !MOTION.with(|motion| motion.borrow().running.contains_key(&PAGE))
    {
        PAGE_SHOWN.with(|page| page.set(false));
        MOTION.with(|motion| motion.borrow_mut().forget(PAGE));
        ops.destroy(PAGE);
    }
    for (id, key, value) in frame.sets {
        if key == motion::FRAME {
            let n: Vec<f32> =
                value.split_whitespace().filter_map(|word| word.parse().ok()).collect();
            if n.len() == 4 {
                let lift = SHOWN
                    .with(|shown| {
                        shown.borrow().as_ref().and_then(|shown| shown.lifts.get(&id).copied())
                    })
                    .unwrap_or([0.0, 0.0]);
                ops.moved(id, lifted_frame([n[0], n[1], n[2], n[3]], lift));
            }
        } else {
            ops.set(id, &key, &value);
        }
    }
    out_ended(frame.ended);
    let events = frame
        .events
        .into_iter()
        .filter(|(id, ..)| *id & !LOW == 0)
        .filter_map(|(id, name, value)| Some((node_of(id)?, name, value)))
        .collect();
    (ops.bytes, events)
}

/// Whether anything moves (the display's frames are wanted).
pub fn moving() -> bool {
    MOTION.with(|motion| motion.borrow().moving())
}

thread_local! {
    /// The parts on their way out whose animations are over: taken away after the render.
    static DONE: RefCell<Vec<u64>> = const { RefCell::new(Vec::new()) };
    static LAST_LAYOUT: std::cell::Cell<f64> = const { std::cell::Cell::new(0.0) };
    static RENDERS: std::cell::Cell<u32> = const { std::cell::Cell::new(0) };
    /// What the last render came from (`render`'s fingerprint).
    static LAST_KEY: std::cell::Cell<u64> = const { std::cell::Cell::new(0) };
    /// Each size container's content width as last laid out (`@container` queries), and whether a
    /// change to one wants the screen projected again, whole.
    static CONTAINERS: RefCell<HashMap<NodeId, f32>> = RefCell::new(HashMap::default());
    static CONTAINERS_MOVED: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// `on:viewport`'s: what each element was last told (`top,left,width,height`), and what it is
    /// to be told after this render.
    static VIEWPORTS: RefCell<(HashMap<NodeId, String>, Vec<(NodeId, String)>)> = RefCell::new((HashMap::default(), Vec::new()));
    /// How far each scrolling view is scrolled (its `scroll` events'), `top,left` in dp.
    static SCROLLS: RefCell<HashMap<NodeId, (f32, f32)>> = RefCell::new(HashMap::default());
    /// `on:inview`'s and `on:passing`'s (D-198): what each element was last told.
    static PLACES: RefCell<(HashMap<NodeId, bool>, HashMap<NodeId, String>)> = RefCell::new((HashMap::default(), HashMap::default()));
}

/// What `on:inview` and `on:passing` handlers are to be told now (D-198), with the event: where
/// each element that listens is on the screen, from its view's frame and those of the views it is
/// drawn in (each frame in its parent's), less the scroll of each scroll view above it and the
/// screen's (`screen_top`, dp), told when what it says changed. Like a browser's, an element is in
/// view when any of it is on the screen.
pub fn places(screen_top: f32) -> Vec<(NodeId, &'static str, String)> {
    let listening: Vec<(u64, NodeId, bool, bool)> = engine::with(|engine| {
        if !engine.places_watched {
            return Vec::new();
        }
        SHOWN.with(|shown| {
            let shown = shown.borrow();
            let Some(shown) = shown.as_ref() else { return Vec::new() };
            shown
                .views
                .keys()
                .filter(|id| **id & !LOW == 0)
                .filter_map(|id| node_of(*id).map(|node| (*id, node)))
                .map(|(id, node)| {
                    (id, node, engine.listens(node, "inview"), engine.listens(node, "passing"))
                })
                .filter(|(_, _, sight, passing)| *sight || *passing)
                .collect()
        })
    });
    if listening.is_empty() {
        return Vec::new();
    }
    let screen = SCREEN.with(|screen| screen.borrow().height);
    SHOWN.with(|shown| {
        let shown = shown.borrow();
        let Some(shown) = shown.as_ref() else { return Vec::new() };
        let mut drawn_in: HashMap<u64, u64> = HashMap::default();
        for (id, view) in &shown.views {
            for child in &view.children {
                drawn_in.insert(*child, *id);
            }
        }
        let scrolls = SCROLLS.with(|scrolls| scrolls.borrow().clone());
        PLACES.with(|places| {
            let mut places = places.borrow_mut();
            let mut told = Vec::new();
            for (id, node, sight, passing) in listening {
                let Some((frame, _)) = shown.frames.get(&id) else { continue };
                let mut top = frame[1];
                let mut up = drawn_in.get(&id).copied();
                while let Some(view) = up {
                    if let Some((frame, _)) = shown.frames.get(&view) {
                        top += frame[1];
                    }
                    if shown.views.get(&view).is_some_and(|view| view.kind.starts_with("scroll"))
                        && let Some(scroll) = node_of(view).and_then(|node| scrolls.get(&node))
                    {
                        top -= scroll.0;
                    }
                    up = drawn_in.get(&view).copied();
                }
                top -= screen_top;
                let height = frame[3];
                if sight {
                    let shows = top < screen && top + height > 0.0;
                    if places.0.get(&node) != Some(&shows) {
                        places.0.insert(node, shows);
                        told.push((node, "inview", shows.to_string()));
                    }
                }
                if passing {
                    let now = passing_of(top, height, screen);
                    if places.1.get(&node) != Some(&now) {
                        places.1.insert(node, now.clone());
                        told.push((node, "passing", now));
                    }
                }
            }
            told
        })
    })
}

/// How far a box `height` high, its top `top` from the screen's, has gone through a screen
/// `screen` high (D-198, web/engine.js's `passingOf`): `through,within` in ten-thousandths.
pub fn passing_of(top: f32, height: f32, screen: f32) -> String {
    let share = |part: f32, whole: f32| -> u32 {
        if whole > 0.0 {
            ((part / whole).clamp(0.0, 1.0) * 10000.0).round() as u32
        } else if part >= 0.0 {
            10000
        } else {
            0
        }
    };
    let through = share(screen - top, screen + height);
    let within = if height > screen {
        share(-top, height - screen)
    } else if height < screen {
        share(screen - top - height, screen - height)
    } else {
        share(-top, 0.0)
    };
    format!("{through},{within}")
}

/// A scrolling view's scroll (its `scroll` event's value, `top,left`).
pub fn scrolled(node: NodeId, value: &str) {
    let mut parts = value.split(',').map(|part| part.trim().parse::<f32>().unwrap_or(0.0));
    let (top, left) = (parts.next().unwrap_or(0.0), parts.next().unwrap_or(0.0));
    SCROLLS.with(|scrolls| scrolls.borrow_mut().insert(node, (top, left)));
    // Its `on:viewport`, if it was told of its box before: a scroll alone changes nothing the views
    // come from, so no render follows that would say it.
    VIEWPORTS.with(|viewports| {
        let (told, news) = &mut *viewports.borrow_mut();
        let Some(last) = told.get_mut(&node) else { return };
        let Some(size) = last.splitn(3, ',').nth(2) else { return };
        let said = format!("{},{},{size}", top.round(), left.round());
        if *last != said {
            last.clone_from(&said);
            news.retain(|(other, _)| *other != node);
            news.push((node, said));
        }
    });
}

/// What `on:viewport` handlers are to be told now (their element's scroll or size changed), taken.
pub fn viewports() -> Vec<(NodeId, String)> {
    VIEWPORTS.with(|viewports| std::mem::take(&mut viewports.borrow_mut().1))
}

/// How long the last layout took, in ms (the log's).
pub fn last_layout_ms() -> f64 {
    LAST_LAYOUT.with(|last| last.get())
}

#[derive(Default)]
struct Ops {
    bytes: Vec<u8>,
}

impl Ops {
    fn id(&mut self, id: u64) {
        self.bytes.extend_from_slice(&id.to_le_bytes());
    }
    fn text(&mut self, text: &str) {
        self.bytes.extend_from_slice(&(text.len() as u32).to_le_bytes());
        self.bytes.extend_from_slice(text.as_bytes());
    }
    fn create(&mut self, id: u64, kind: &str, tag: &str) {
        self.bytes.push(1);
        self.id(id);
        self.text(kind);
        self.text(tag);
    }
    fn set(&mut self, id: u64, key: &str, value: &str) {
        self.bytes.push(2);
        self.id(id);
        self.text(key);
        self.text(value);
    }
    fn children(&mut self, id: u64, children: &[u64]) {
        self.bytes.push(3);
        self.id(id);
        self.bytes.extend_from_slice(&(children.len() as u32).to_le_bytes());
        for &child in children {
            self.id(child);
        }
    }
    fn destroy(&mut self, id: u64) {
        self.bytes.push(4);
        self.id(id);
    }
    fn root(&mut self, id: u64) {
        self.bytes.push(5);
        self.id(id);
    }
    fn title(&mut self, title: &str) {
        self.bytes.push(6);
        self.text(title);
    }
    fn frame(&mut self, id: u64, frame: [f32; 4]) {
        self.bytes.push(7);
        self.id(id);
        for value in frame {
            self.bytes.extend_from_slice(&value.to_le_bytes());
        }
    }
    /// The screen pictured, holes where `holes` are (D-142).
    fn snapshot(&mut self, id: u64, holes: &[u64]) {
        self.bytes.push(10);
        self.id(id);
        self.bytes.extend_from_slice(&(holes.len() as u32).to_le_bytes());
        for hole in holes {
            self.id(*hole);
        }
    }

    /// A frame mid-transition (D-142).
    fn moved(&mut self, id: u64, frame: [f32; 4]) {
        self.bytes.push(9);
        self.id(id);
        for value in frame {
            self.bytes.extend_from_slice(&value.to_le_bytes());
        }
    }

    fn extent(&mut self, id: u64, size: [f32; 2]) {
        self.bytes.push(8);
        self.id(id);
        for value in size {
            self.bytes.extend_from_slice(&value.to_le_bytes());
        }
    }
}

/// A batch of ops, as text, one a line (the Mac runner's and the tests').
pub fn describe(ops: &[u8]) -> Vec<String> {
    let mut out = Vec::new();
    let mut at = 0;
    let id = |at: &mut usize| {
        let value = u64::from_le_bytes(ops[*at..*at + 8].try_into().unwrap_or_default());
        *at += 8;
        value
    };
    let float = |at: &mut usize| {
        let value = f32::from_le_bytes(ops[*at..*at + 4].try_into().unwrap_or_default());
        *at += 4;
        value
    };
    let text = |at: &mut usize| {
        let len = u32::from_le_bytes(ops[*at..*at + 4].try_into().unwrap_or_default()) as usize;
        *at += 4;
        let value = String::from_utf8_lossy(&ops[*at..*at + len]).into_owned();
        *at += len;
        value
    };
    while at < ops.len() {
        let op = ops[at];
        at += 1;
        match op {
            1 => {
                let (view, kind, tag) = (id(&mut at), text(&mut at), text(&mut at));
                out.push(format!("create {view} {kind} <{tag}>"));
            }
            2 => {
                let (view, key, value) = (id(&mut at), text(&mut at), text(&mut at));
                out.push(format!("set {view} {key}={value:?}"));
            }
            3 => {
                let view = id(&mut at);
                let count =
                    u32::from_le_bytes(ops[at..at + 4].try_into().unwrap_or_default()) as usize;
                at += 4;
                let children: Vec<String> = (0..count).map(|_| id(&mut at).to_string()).collect();
                out.push(format!("children {view} [{}]", children.join(", ")));
            }
            4 => out.push(format!("destroy {}", id(&mut at))),
            5 => out.push(format!("root {}", id(&mut at))),
            6 => out.push(format!("title {:?}", text(&mut at))),
            7 => {
                let view = id(&mut at);
                let (x, y, w, h) = (float(&mut at), float(&mut at), float(&mut at), float(&mut at));
                out.push(format!("frame {view} {x} {y} {w} {h}"));
            }
            8 => {
                let view = id(&mut at);
                let (w, h) = (float(&mut at), float(&mut at));
                out.push(format!("extent {view} {w} {h}"));
            }
            9 => {
                let view = id(&mut at);
                let (x, y, w, h) = (float(&mut at), float(&mut at), float(&mut at), float(&mut at));
                out.push(format!("move {view} {x} {y} {w} {h}"));
            }
            10 => {
                let view = id(&mut at);
                let count =
                    u32::from_le_bytes(ops[at..at + 4].try_into().unwrap_or_default()) as usize;
                at += 4;
                let holes: Vec<String> = (0..count).map(|_| id(&mut at).to_string()).collect();
                out.push(format!("snapshot {view} [{}]", holes.join(", ")));
            }
            other => {
                out.push(format!("? op {other}"));
                break;
            }
        }
    }
    out
}

/// The screen as an outline (the Mac runner's): each view, its kind, its frame, its text or value.
pub fn outline() -> String {
    SHOWN.with(|shown| {
        let shown = shown.borrow();
        let Some(shown) = shown.as_ref() else { return String::new() };
        let mut out = String::new();
        fn walk(shown: &Shown, id: u64, depth: usize, out: &mut String) {
            let Some(view) = shown.views.get(&id) else { return };
            let said = view
                .props
                .get("text")
                .or_else(|| view.props.get("value"))
                .map(|text| format!(" {text:?}"))
                .unwrap_or_default();
            let frame = shown
                .frames
                .get(&id)
                .map(|(f, _)| format!(" [{} {} {}x{}]", f[0], f[1], f[2], f[3]))
                .unwrap_or_default();
            out.push_str(&format!(
                "{}{} <{}> #{id}{frame}{said}\n",
                "  ".repeat(depth),
                view.kind,
                view.tag
            ));
            for &child in &view.children {
                walk(shown, child, depth + 1, out);
            }
        }
        walk(shown, shown.root, 0, &mut out);
        if shown.views.get(&LAYER).is_some_and(|layer| !layer.children.is_empty()) {
            out.push_str("fixed:\n");
            walk(shown, LAYER, 1, &mut out);
        }
        out
    })
}

/// Every element's view as `tag class x y w h` (on the page, not in its parent), one a line in
/// drawing order: the Mac runner's `boxes`, to compare with a browser's boxes.
pub fn boxes() -> String {
    SHOWN.with(|shown| {
        let shown = shown.borrow();
        let Some(shown) = shown.as_ref() else { return String::new() };
        let mut out = String::new();
        fn walk(shown: &Shown, id: u64, at: (f32, f32), out: &mut String) {
            let Some(view) = shown.views.get(&id) else { return };
            let frame = shown.frames.get(&id).map(|(f, _)| *f).unwrap_or([0.0; 4]);
            let here = (at.0 + frame[0], at.1 + frame[1]);
            if id & !LOW == 0 {
                let class = engine::with(|engine| {
                    node_of(id)
                        .and_then(|node| engine.dom.attr(node, "class"))
                        .unwrap_or("")
                        .to_string()
                });
                out.push_str(&format!(
                    "{}\t{}\t{}\t{}\t{}\t{}\t{}\n",
                    view.tag,
                    class,
                    here.0,
                    here.1,
                    frame[2],
                    frame[3],
                    view.props
                        .get("text")
                        .map(|t| t.chars().take(30).collect::<String>())
                        .unwrap_or_default()
                        .replace('\n', " ")
                ));
            }
            for &child in &view.children {
                walk(shown, child, here, out);
            }
        }
        walk(shown, shown.root, (0.0, 0.0), &mut out);
        out
    })
}

/// A view's box on the page as laid out (`[x, y, w, h]`, dp, not scrolled): its frame and those of
/// the views it is drawn in, flat ones too (`Element.box`, D-155).
pub fn page_box(id: u64) -> Option<[f32; 4]> {
    SHOWN.with(|shown| {
        let shown = shown.borrow();
        let shown = shown.as_ref()?;
        let frame = shown.frames.get(&id)?.0;
        let mut parents: HashMap<u64, u64> = HashMap::default();
        for (parent, view) in shown.views.iter() {
            for child in &view.children {
                parents.insert(*child, *parent);
            }
        }
        let (mut x, mut y) = (frame[0], frame[1]);
        let mut at = parents.get(&id);
        while let Some(parent) = at {
            if let Some(up) = shown.frames.get(parent) {
                x += up.0[0];
                y += up.0[1];
            }
            at = parents.get(parent);
        }
        Some([x, y, frame[2], frame[3]])
    })
}

/// The `<rect>`s under an `<svg>` that hear a finger themselves (pointer.rs), in drawing order.
fn pointed_shapes(engine: &Engine, svg: NodeId) -> Vec<NodeId> {
    fn walk(engine: &Engine, node: NodeId, out: &mut Vec<NodeId>) {
        for child in engine.dom.children(node) {
            match engine.dom.tag(child) {
                Some("rect") if pointer::heard(engine, child) => out.push(child),
                Some(_) => walk(engine, child, out),
                None => {}
            }
        }
    }
    let mut out = Vec::new();
    walk(engine, svg, &mut out);
    out
}

/// A `<rect>`'s box in its `<svg>`'s view, `size` big: through the `transform`s above it, then the
/// viewBox, fitted and centred as the drawing is (`xMidYMid meet`).
fn shape_box(dom: &Dom, svg: NodeId, shape: NodeId, size: (f32, f32)) -> [f32; 4] {
    let number = |name: &str| {
        dom.attr(shape, name).and_then(|value| svg::numbers(value).first().copied()).unwrap_or(0.0)
    };
    let mut matrix = svg::Matrix::IDENTITY;
    let mut at = Some(shape);
    while let Some(node) = at.filter(|node| *node != svg) {
        if let Some(transform) = dom.attr(node, "transform") {
            matrix = svg::transform(transform).then(matrix);
        }
        at = dom.nodes[node].parent();
    }
    if let Some([x, y, w, h]) = dom.attr(svg, "viewBox").and_then(svg::view_box)
        && w > 0.0
        && h > 0.0
    {
        let scale = (size.0 / w).min(size.1 / h);
        let (left, top) = ((size.0 - w * scale) / 2.0, (size.1 - h * scale) / 2.0);
        matrix =
            svg::Matrix([scale, 0.0, 0.0, scale, left - x * scale, top - y * scale]).then(matrix);
    }
    let (x, y, w, h) = (number("x"), number("y"), number("width"), number("height"));
    let [a, b, c, d, e, f] = matrix.0;
    let corners = [(x, y), (x + w, y), (x, y + h), (x + w, y + h)]
        .map(|(x, y)| (a * x + c * y + e, b * x + d * y + f));
    let least = |pick: fn(&(f32, f32)) -> f32| corners.iter().map(pick).fold(f32::MAX, f32::min);
    let most = |pick: fn(&(f32, f32)) -> f32| corners.iter().map(pick).fold(f32::MIN, f32::max);
    let (left, top) = (least(|at| at.0), least(|at| at.1));
    [left, top, most(|at| at.0) - left, most(|at| at.1) - top]
}

/// What a finger at `at` (dp, from view `id`'s corner) came down on: the last drawn `<rect>` there
/// that listens in an `<svg>`, else the view's element.
pub fn pointed(id: u64, at: (f32, f32)) -> Option<NodeId> {
    let node = node_of(id)?;
    let frame = frame_of(id)?;
    engine::with(|engine| {
        if engine.dom.tag(node) != Some("svg") {
            return Some(node);
        }
        let within = |on: [f32; 4]| {
            at.0 >= on[0] && at.1 >= on[1] && at.0 < on[0] + on[2] && at.1 < on[1] + on[3]
        };
        let shapes = pointed_shapes(engine, node);
        let found = shapes
            .into_iter()
            .rev()
            .find(|&shape| within(shape_box(&engine.dom, node, shape, (frame[2], frame[3]))));
        Some(found.unwrap_or(node))
    })
}

/// `target` and the elements it is in that hear a pointer, the innermost first, each with its box
/// from view `id`'s corner (as laid out: a scroll view between them isn't counted).
pub fn pointer_path(id: u64, target: NodeId) -> Vec<(NodeId, [f32; 4])> {
    let (Some(view), Some(frame), Some(page)) = (node_of(id), frame_of(id), page_box(id)) else {
        return Vec::new();
    };
    let heard: Vec<(NodeId, Option<[f32; 4]>)> = engine::with(|engine| {
        let mut out = Vec::new();
        let mut at = Some(target);
        let mut inside = target != view;
        while let Some(node) = at {
            if node == view {
                inside = false;
            }
            if pointer::heard(engine, node) {
                let own = inside.then(|| shape_box(&engine.dom, view, node, (frame[2], frame[3])));
                out.push((node, own));
            }
            at = engine.dom.nodes.get(node).and_then(|node| node.parent());
        }
        out
    });
    heard
        .into_iter()
        .filter_map(|(node, own)| {
            let on = match own {
                Some(own) => own,
                None => {
                    let [x, y, w, h] = page_box(native_id(node))?;
                    [x - page[0], y - page[1], w, h]
                }
            };
            Some((node, on))
        })
        .collect()
}

/// The views shown now, by id (the Mac runner's, to find one to tap).
pub fn shown_views() -> std::collections::HashMap<u64, Rc<View>> {
    SHOWN.with(|shown| {
        shown
            .borrow()
            .as_ref()
            .map(|shown| shown.views.iter().map(|(id, view)| (*id, view.clone())).collect())
            .unwrap_or_default()
    })
}

/// A view's frame as last sent (the Mac runner's and tests').
pub fn frame_of(id: u64) -> Option<[f32; 4]> {
    SHOWN.with(|shown| {
        shown.borrow().as_ref().and_then(|shown| shown.frames.get(&id).map(|(frame, _)| *frame))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A document of the engine's own, from a tree of (tag, attributes, children or text): the
    /// projection's input, as markup builds it.
    enum Make<'a> {
        El(&'a str, &'a [(&'a str, &'a str)], Vec<Make<'a>>),
        Text(&'a str),
    }

    fn build(dom: &mut Dom, parent: NodeId, make: &Make) {
        match make {
            Make::El(tag, attrs, children) => {
                let node = dom.element(tag);
                for (name, value) in attrs.iter() {
                    dom.set_attr(node, name, value);
                }
                dom.append(parent, node);
                for child in children {
                    build(dom, node, child);
                }
            }
            Make::Text(text) => {
                let node = dom.text(text);
                dom.append(parent, node);
            }
        }
    }

    /// The screen a document shows, with `css`, laid out on a 400 dp wide screen.
    fn screen(css: &str, body: Vec<Make>) -> std::collections::HashMap<u64, Rc<View>> {
        engine::init(std::rc::Rc::new(crate::Phone), "http://localhost:1".into(), "/".into());
        forget_shown();
        set_viewport(400.0, 800.0);
        engine::with(|engine| {
            let root = engine.dom.root;
            let page = Make::El(
                "html",
                &[],
                vec![
                    Make::El("head", &[], vec![Make::El("style", &[], vec![Make::Text(css)])]),
                    Make::El("body", &[], body),
                ],
            );
            build(&mut engine.dom, root, &page);
        });
        render();
        shown_views()
    }

    fn find<'a>(
        views: &'a std::collections::HashMap<u64, Rc<View>>,
        kind: &str,
        text: &str,
    ) -> (u64, &'a View) {
        let mut ids: Vec<&u64> = views.keys().collect();
        ids.sort();
        let id = **ids
            .iter()
            .find(|id| {
                views[id].kind == kind
                    && views[id].props.get("text").is_some_and(|said| said == text)
            })
            .unwrap_or_else(|| panic!("no {kind} says {text:?}"));
        (id, &views[&id])
    }

    #[test]
    fn an_svg_file_is_drawn_as_its_own_document_with_its_natural_size() {
        engine::init(std::rc::Rc::new(crate::Phone), "http://localhost:1".into(), "/".into());
        // Its viewBox alone: the ratio fitted into 300 by 150, as CSS's default object size.
        let mark = svg_image("<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 64 64\"><circle cx=\"32\" cy=\"32\" r=\"30\" fill=\"#a3381c\"/></svg>").expect("drawn");
        assert_eq!((mark.width, mark.height), (150.0, 150.0));
        assert!(mark.drawing.starts_with("{\"box\":[0,0,64,64]"), "{}", mark.drawing);
        let wide =
            svg_image("<svg viewBox=\"0 0 1200 630\"><rect width=\"1200\" height=\"630\"/></svg>")
                .unwrap();
        assert!(
            (wide.width - 285.714).abs() < 0.01 && wide.height == 150.0,
            "{} {}",
            wide.width,
            wide.height
        );
        let sized =
            svg_image("<svg width=\"36\" height=\"24px\" viewBox=\"0 0 64 64\"></svg>").unwrap();
        assert_eq!((sized.width, sized.height), (36.0, 24.0));
        let half = svg_image("<svg width=\"100\" viewBox=\"0 0 200 50\"></svg>").unwrap();
        assert_eq!((half.width, half.height), (100.0, 25.0), "a width and the viewBox's ratio");
        assert_eq!(
            svg_image("<p>not an svg</p>").map(|_| ()),
            Err("it has no <svg> element".to_string())
        );
        // Its own <style> applies, and its <use>s draw what they name, moved.
        let styled = svg_image("<svg viewBox=\"0 0 10 10\"><style>.a { fill: #ff0000 }</style><rect class=\"a\" width=\"10\" height=\"10\"/></svg>").unwrap();
        assert!(styled.drawing.contains("ffff0000"), "{}", styled.drawing);
        let used = svg_image("<svg viewBox=\"0 0 100 100\"><defs><g id=\"dot\"><circle r=\"5\" fill=\"#00ff00\"/></g></defs><use href=\"#dot\" x=\"10\"/><use xlink:href=\"#dot\" x=\"20\" y=\"30\"/><use href=\"#nothing\"/></svg>").unwrap();
        assert_eq!(
            used.drawing.matches("ff00ff00").count(),
            2,
            "two copies of the dot, and none for <defs> itself or a <use> of nothing: {}",
            used.drawing
        );
        assert!(
            used.drawing.contains("\"m\":[1,0,0,1,20,30]"),
            "the second moved by x and y: {}",
            used.drawing
        );
        let looped = svg_image("<svg viewBox=\"0 0 10 10\"><g id=\"g\"><use href=\"#g\"/><rect width=\"1\" height=\"1\"/></g></svg>").unwrap();
        assert!(
            looped.drawing.matches("\"d\"").count() <= 9,
            "a <use> of its own ancestor ends: {}",
            looped.drawing
        );
    }

    #[test]
    fn an_img_of_an_svg_file_is_an_svg_view_sized_as_a_replaced_element() {
        use Make::*;
        engine::init(std::rc::Rc::new(crate::Phone), "http://localhost:1".into(), "/".into());
        let file = svg_image("<svg viewBox=\"0 0 1200 630\"><rect width=\"1200\" height=\"630\" fill=\"#d8c3a2\"/></svg>").unwrap();
        media::known("https://example.com/cover.svg", media::Image::Svg(file.clone()));
        media::known(
            "https://example.com/mark.svg",
            media::Image::Svg(
                svg_image("<svg viewBox=\"0 0 64 64\"><circle r=\"30\"/></svg>").unwrap(),
            ),
        );
        let views = screen(
            "body { margin: 0; } .cover { display: block; width: 240px; }",
            vec![
                El(
                    "img",
                    &[
                        ("class", "cover"),
                        ("src", "https://example.com/cover.svg"),
                        ("alt", "A cover"),
                    ],
                    vec![],
                ),
                El(
                    "img",
                    &[
                        ("src", "https://example.com/mark.svg"),
                        ("width", "36"),
                        ("height", "36"),
                        ("alt", ""),
                    ],
                    vec![],
                ),
            ],
        );
        let svgs: Vec<(u64, &View)> = views
            .iter()
            .filter(|(_, view)| view.kind == "svg")
            .map(|(id, view)| (*id, &**view))
            .collect();
        assert_eq!(svgs.len(), 2, "both images are svg views");
        let (cover_id, cover) = *svgs
            .iter()
            .find(|(_, view)| view.props.get("svg") == Some(&file.drawing))
            .expect("the cover's drawing");
        assert_eq!(cover.props.get("alt").map(String::as_str), Some("A cover"));
        let [_, _, w, h] = frame_of(cover_id).expect("laid out");
        assert!(
            (w - 240.0).abs() < 0.5 && (h - 126.0).abs() < 0.5,
            "its CSS width, its height by the file's ratio: {w} by {h}"
        );
        let (mark_id, _) =
            *svgs.iter().find(|(_, view)| view.props.get("svg") != Some(&file.drawing)).unwrap();
        let [_, _, w, h] = frame_of(mark_id).unwrap();
        assert_eq!([w, h], [36.0, 36.0], "its width and height attributes");
    }

    #[test]
    fn a_textarea_shows_its_value_else_its_text() {
        use Make::*;
        let views = screen(
            "",
            vec![
                El("textarea", &[("value", "given")], vec![]),
                El("textarea", &[], vec![Text("written")]),
            ],
        );
        let mut ids: Vec<&u64> = views.keys().collect();
        ids.sort();
        let shown: Vec<&str> = ids
            .iter()
            .filter(|id| views[id].kind == "textarea")
            .filter_map(|id| views[id].props.get("value").map(String::as_str))
            .collect();
        assert_eq!(shown, ["given", "written"]);
    }

    #[test]
    fn inline_content_is_one_text_view_of_runs() {
        use Make::*;
        let views = screen(
            "body { margin: 0; color: #111; } strong { color: #f00; } a { text-decoration: underline; } .pill { background: #eee; }",
            vec![El(
                "p",
                &[],
                vec![
                    Text("Read   the "),
                    El("strong", &[], vec![Text("terms")]),
                    Text(" and "),
                    El("a", &[("href", "/x")], vec![Text("more")]),
                    Text(" "),
                    El("span", &[("class", "pill")], vec![Text("new")]),
                ],
            )],
        );
        let (_, p) = find(&views, "text", "Read the terms and more new");
        assert_eq!(p.tag, "p");
        let runs = p.props.get("runs").expect("runs");
        assert!(
            runs.contains("\"s\":9,\"e\":14,\"color\":\"#ffff0000\""),
            "strong's run, red: {runs}"
        );
        assert!(runs.contains("\"deco\":\"underline"), "the link's underline: {runs}");
        assert!(runs.contains("\"k\":"), "the link's run is tappable: {runs}");
        assert!(runs.contains("\"bg\":\"#ffeeeeee\""), "an inline element's background: {runs}");
    }

    #[test]
    fn displays_make_their_boxes() {
        use Make::*;
        let views = screen(
            ".row { display: flex; } .hidden { display: none; } .contents { display: contents; } .chip { display: inline-block; padding: 2px; } .abs { position: absolute; } .box { position: relative; z-index: 1; } li { list-style: none; } p::before { content: '★ '; } .deco::after { content: ''; position: absolute; inset: 0; }",
            vec![
                El(
                    "div",
                    &[("class", "row")],
                    vec![Text("text alone "), El("span", &[], vec![Text("an item")])],
                ),
                El("div", &[("class", "hidden")], vec![Text("gone")]),
                El("div", &[("class", "contents")], vec![El("p", &[], vec![Text("lifted")])]),
                El(
                    "div",
                    &[],
                    vec![
                        Text("before "),
                        El("span", &[("class", "chip")], vec![Text("chip")]),
                        Text(" after"),
                    ],
                ),
                El(
                    "div",
                    &[("class", "box deco")],
                    vec![
                        El("span", &[("class", "abs")], vec![Text("floating")]),
                        El("p", &[], vec![Text("in flow")]),
                    ],
                ),
            ],
        );
        let (item, _) = find(&views, "text", "an item");
        let row = *views.iter().find(|(_, view)| view.flow.contains(&item)).expect("the row").0;
        let row_flow: Vec<String> = views[&row]
            .flow
            .iter()
            .map(|id| format!("{} {:?}", views[id].tag, views[id].props.get("text")))
            .collect();
        assert_eq!(views[&row].flow.len(), 2, "text and an item, each a flex item: {row_flow:?}");
        assert!(
            !views.values().any(|view| view.props.get("text").is_some_and(|text| text == "gone"))
        );
        let (_, lifted) = find(&views, "text", "★ lifted");
        assert_eq!(
            lifted.tag, "p",
            "display: contents gives its child to its parent; ::before is a run"
        );
        let (chip, _) = find(&views, "text", "chip");
        let line = views.values().find(|view| view.flow.contains(&chip)).expect("the chip's line");
        assert_eq!(
            line.style.flex_wrap,
            taffy::FlexWrap::Wrap,
            "an inline box among text makes a line: {} {:?}",
            line.tag,
            line.style.display
        );
        assert_eq!(line.flow.len(), 3);
        let (floating, _) = find(&views, "text", "floating");
        let block = views
            .values()
            .find(|view| view.children.contains(&floating))
            .expect("its containing block");
        assert!(
            block.flow.contains(&floating) && block.tag == "div",
            "drawn in its containing block"
        );
        assert!(
            block.children.iter().any(|child| *child & AFTER != 0),
            "a decorative ::after is a box of its own"
        );
        let (_, in_flow) = find(&views, "text", "★ in flow");
        assert_eq!(in_flow.kind, "text");
    }

    #[test]
    fn a_subgrid_lays_its_items_in_its_parent_grids_columns() {
        use Make::*;
        let css = "body { margin: 0; } ul { display: grid; grid-template-columns: 20px minmax(0, 1fr) 60px; gap: 4px 10px; margin: 0; padding: 0; } li { display: grid; grid-column: 1 / -1; grid-template-columns: subgrid; } span { display: block; }";
        let row = |label: &'static str, value: &'static str| {
            El(
                "li",
                &[],
                vec![
                    El("span", &[], vec![Text("■")]),
                    El("span", &[], vec![Text(label)]),
                    El("span", &[], vec![Text(value)]),
                ],
            )
        };
        let views =
            screen(css, vec![El("ul", &[], vec![row("Facebook", "253"), row("LinkedIn", "198")])]);
        let (label, _) = find(&views, "text", "Facebook");
        let (value, _) = find(&views, "text", "253");
        let (other, _) = find(&views, "text", "198");
        let (label, value, other) =
            (frame_of(label).unwrap(), frame_of(value).unwrap(), frame_of(other).unwrap());
        assert_eq!(label[1], value[1], "one row, not stacked");
        assert_eq!(label[0], 30.0, "the second column, after the first and the parent's gap");
        assert_eq!(value[0], 340.0, "the last column, at the parent's place for it");
        assert_eq!(value[0], other[0], "lined up across the rows");
    }

    #[test]
    fn what_an_animation_holds_moves_with_all_it_has() {
        use Make::*;
        // The shell fades and stays gone: the drawing placed in it is drawn in it, not beside it.
        let css = "body { margin: 0; } .egg { position: relative; z-index: 1; width: 80px; height: 100px; } .shell { position: absolute; inset: 0; animation: gone 1s linear both; } .still { position: absolute; inset: 0; animation: gone 1s linear; } .drawn { position: absolute; inset: 0; } @keyframes gone { to { opacity: 0; } }";
        let views = screen(
            css,
            vec![El(
                "div",
                &[("class", "egg")],
                vec![
                    El(
                        "div",
                        &[("class", "shell")],
                        vec![El("p", &[("class", "drawn")], vec![Text("shell")])],
                    ),
                    El(
                        "div",
                        &[("class", "still")],
                        vec![El("p", &[("class", "drawn")], vec![Text("still")])],
                    ),
                ],
            )],
        );
        let holder = |text: &str| {
            let (drawn, _) = find(&views, "text", text);
            views.iter().find(|(_, view)| view.children.contains(&drawn)).map(|(id, _)| *id)
        };
        let id = |class: &str| {
            native_id(engine::with(|engine| {
                (0..engine.dom.nodes.len())
                    .find(|&node| engine.dom.attr(node, "class") == Some(class))
                    .unwrap()
            }))
        };
        assert_eq!(holder("shell"), Some(id("shell")));
        assert_eq!(holder("still"), Some(id("egg")), "one that ends as it was is none, once over");
    }

    #[test]
    fn a_menu_is_drawn_in_its_stacking_context_over_what_follows() {
        use Make::*;
        let css = "body { margin: 0; } header { position: sticky; top: 0; z-index: 10; } details { position: relative; } .menu { position: absolute; top: 30px; left: 8px; width: 100px; } nav { height: 20px; }";
        let views = screen(
            css,
            vec![El(
                "header",
                &[],
                vec![
                    El(
                        "form",
                        &[],
                        vec![El(
                            "details",
                            &[("open", "")],
                            vec![
                                El("summary", &[], vec![Text("Org")]),
                                El("div", &[("class", "menu")], vec![Text("menu")]),
                            ],
                        )],
                    ),
                    El("nav", &[], vec![Text("links")]),
                ],
            )],
        );
        let (menu, _) = find(&views, "text", "menu");
        let (header, _) = views
            .iter()
            .find(|(_, view)| view.tag == "header")
            .map(|(id, view)| (*id, view))
            .unwrap();
        assert!(
            views[&header].children.contains(&menu),
            "drawn in the header (a stacking context), not in its details"
        );
        assert_eq!(views[&header].children.last(), Some(&menu), "over the nav that follows");
        let (summary, _) = find(&views, "text", "Org");
        let details =
            views.iter().find(|(_, view)| view.flow.contains(&summary)).map(|(id, _)| *id).unwrap();
        let at = frame_of(details).unwrap();
        let form =
            frame_of(views.iter().find(|(_, view)| view.tag == "form").map(|(id, _)| *id).unwrap())
                .unwrap();
        assert_eq!(
            frame_of(menu).map(|f| [f[0], f[1]]),
            Some([form[0] + at[0] + 8.0, form[1] + at[1] + 30.0]),
            "where its containing block puts it"
        );
    }

    #[test]
    fn transitions_a_view_can_make() {
        use Make::*;
        let views = screen(
            ".a { transition: opacity 0.15s ease, color 120ms; } .b { transition: transform 200ms 50ms; } .c { transition: background 120ms; } .d { transition: width 200ms; }",
            vec![
                El("p", &[("class", "a")], vec![Text("a")]),
                El("p", &[("class", "b")], vec![Text("b")]),
                El("p", &[("class", "c")], vec![Text("c")]),
                El("p", &[("class", "d")], vec![Text("d")]),
            ],
        );
        let keys = |text: &str| -> Vec<(String, f64, f64)> {
            find(&views, "text", text)
                .1
                .motion
                .as_ref()
                .map(|moves| {
                    moves
                        .transitions
                        .iter()
                        .map(|(key, timing)| (key.clone(), timing.duration, timing.delay))
                        .collect()
                })
                .unwrap_or_default()
        };
        assert_eq!(
            keys("a"),
            vec![("style.opacity".into(), 150.0, 0.0), ("style.color".into(), 120.0, 0.0)]
        );
        assert_eq!(keys("b"), vec![("style.transform".into(), 200.0, 50.0)]);
        assert_eq!(
            keys("c"),
            vec![("style.background".into(), 120.0, 0.0)],
            "a colour's too, since D-142"
        );
        assert_eq!(keys("d"), vec![(motion::FRAME.into(), 200.0, 0.0)], "a size's: its frame");
    }

    /// The ops a frame of the display at `now` sends, as the Mac runner prints them.
    fn tick_at(now: f64) -> Vec<String> {
        describe(&tick(now).0)
    }

    #[test]
    fn a_change_with_a_transition_moves_from_what_was_shown() {
        use Make::*;
        let css = "body { margin: 0; } .c { background: #ffffff; transition: background-color 100ms linear, width 100ms linear; width: 100px; height: 10px; } .c.on { background: #000000; width: 200px; }";
        screen(css, vec![El("div", &[("class", "c")], vec![])]);
        let node = engine::with(|engine| {
            (0..engine.dom.nodes.len())
                .find(|&node| engine.dom.attr(node, "class") == Some("c"))
                .unwrap()
        });
        let id = native_id(node);
        tick_at(1000.0);
        engine::with(|engine| engine.dom.set_attr(node, "class", "c on"));
        let ops = render();
        assert!(
            !describe(&ops).iter().any(|op| op.starts_with(&format!("frame {id} "))),
            "its new width isn't sent at once: {:?}",
            describe(&ops)
        );
        assert!(moving());
        assert!(tick_at(1016.0).is_empty(), "started at this frame, still where it was");
        let half = tick_at(1066.0);
        assert!(half.contains(&format!("set {id} style.background=\"#ff808080\"")), "{half:?}");
        assert!(half.contains(&format!("move {id} 0 0 150 10")), "{half:?}");
        let end = tick_at(1120.0);
        assert!(
            end.contains(&format!("set {id} style.background=\"#ff000000\""))
                && end.contains(&format!("move {id} 0 0 200 10")),
            "{end:?}"
        );
        assert!(!moving());
    }

    #[test]
    fn a_page_change_pictures_the_page_left_and_brings_the_new_one() {
        use Make::*;
        let css = "body { margin: 0; } header { view-transition-name: header; height: 40px; } main { height: 100px; } ::view-transition-old(root) { animation: 120ms ease-in both page-leave; } ::view-transition-new(root) { animation: 200ms linear 40ms both page-enter; } @keyframes page-leave { to { opacity: 0; } } @keyframes page-enter { from { opacity: 0; transform: translateY(8px); } }";
        screen(
            css,
            vec![El(
                "div",
                &[("class", "app")],
                vec![El("header", &[], vec![Text("Acme")]), El("main", &[], vec![Text("first")])],
            )],
        );
        let node = |tag: &str| {
            engine::with(|engine| {
                (0..engine.dom.nodes.len()).find(|&node| engine.dom.tag(node) == Some(tag)).unwrap()
            })
        };
        let (html, header, main) = (node("html"), node("header"), node("main"));
        engine::with(|engine| engine.dom.set_attr(html, "data-rocx-transitions", ""));
        render();
        tick_at(0.0);
        page_transition();
        engine::with(|engine| {
            let text = engine.dom.first_child(main).unwrap();
            engine.dom.set_text(text, "second");
        });
        let ops = describe(&render());
        assert!(
            PAGE_SHOWN.with(|page| page.get()),
            "the page left pictured (its SNAPSHOT op first in the render's first batch)"
        );
        assert!(ops.contains(&format!("set {PAGE} style.opacity=\"1\"")), "{ops:?}");
        assert!(
            ops.contains(&format!("set {} style.opacity=\"0\"", native_id(main))),
            "the new page's main comes from hidden: {ops:?}"
        );
        assert!(
            !ops.iter()
                .any(|op| op.starts_with(&format!("set {} style.opacity", native_id(header)))),
            "the named header stays: {ops:?}"
        );
        tick_at(16.0);
        let half = tick_at(16.0 + 60.0);
        assert!(
            half.iter().any(|op| op.starts_with(&format!("set {PAGE} style.opacity="))),
            "{half:?}"
        );
        let over = tick_at(400.0);
        assert!(over.contains(&format!("destroy {PAGE}")), "the picture goes once faded: {over:?}");
        assert!(!moving());
    }

    #[test]
    fn keyframes_play_resolved_for_their_element() {
        use Make::*;
        let css = "body { margin: 0; } .dot { --tone: #ff0000; width: 10px; height: 10px; animation: pulse 1s linear infinite; } @keyframes pulse { 0% { box-shadow: 0 0 0 0 var(--tone); } 100% { box-shadow: 0 0 0 8px transparent; } } .toast { width: 10px; height: 10px; animation: toast-in 200ms linear; } @keyframes toast-in { from { opacity: 0; translate: 0 24px; } }";
        screen(
            css,
            vec![El("div", &[("class", "dot")], vec![]), El("div", &[("class", "toast")], vec![])],
        );
        let id = |class: &str| {
            native_id(engine::with(|engine| {
                (0..engine.dom.nodes.len())
                    .find(|&node| engine.dom.attr(node, "class") == Some(class))
                    .unwrap()
            }))
        };
        let (dot, toast) = (id("dot"), id("toast"));
        assert!(moving());
        tick_at(0.0);
        let half = tick_at(100.0);
        assert!(half.contains(&format!("set {toast} style.opacity=\"0.5\"")), "{half:?}");
        assert!(
            half.contains(&format!("set {toast} style.transform=\"0 12 1 1 0 5 5\"")),
            "{half:?}"
        );
        let pulse = tick_at(500.0);
        assert!(
            pulse.contains(&format!("set {dot} style.shadow=\"0 0 0 4 #80ff0000\"")),
            "its tone, from its custom property: {pulse:?}"
        );
        assert!(
            pulse.contains(&format!("set {toast} style.opacity=\"\"")),
            "the toast back to its own once over: {pulse:?}"
        );
        assert!(moving(), "the pulse goes on");
    }

    #[test]
    fn an_animation_waits_as_long_as_calc_says() {
        use Make::*;
        // A delay after another's: what an element's custom property says, and its own on top.
        let css = "body { margin: 0; } .egg { --delay: 0.5s; } .shell { display: block; width: 10px; height: 10px; animation: gone 0.01s linear both; animation-delay: calc(var(--delay) + 1.5s); } .light { display: block; width: 10px; height: 10px; animation: gone calc(0.1s * 2) linear calc(0.5s - 100ms) both; } @keyframes gone { from { opacity: 1; } to { opacity: 0; } }";
        screen(
            css,
            vec![El(
                "div",
                &[("class", "egg")],
                vec![
                    El("span", &[("class", "shell")], vec![]),
                    El("span", &[("class", "light")], vec![]),
                ],
            )],
        );
        let id = |class: &str| {
            native_id(engine::with(|engine| {
                (0..engine.dom.nodes.len())
                    .find(|&node| engine.dom.attr(node, "class") == Some(class))
                    .unwrap()
            }))
        };
        let (shell, light) = (id("shell"), id("light"));
        let opacity = |ops: &[String], id: u64| {
            ops.iter().any(|op| op.starts_with(&format!("set {id} style.opacity=")))
        };
        tick_at(0.0);
        let before = tick_at(390.0);
        assert!(!opacity(&before, shell) && !opacity(&before, light), "{before:?}");
        let half = tick_at(500.0);
        assert!(half.contains(&format!("set {light} style.opacity=\"0.5\"")), "{half:?}");
        assert!(!opacity(&half, shell), "{half:?}");
        assert!(moving(), "the shell's is still to come");
        let over = tick_at(2100.0);
        assert!(over.contains(&format!("set {shell} style.opacity=\"0\"")), "{over:?}");
    }

    #[test]
    fn an_inline_elements_margins_are_room_in_its_line() {
        use Make::*;
        let views = screen(
            ".sep { margin: 0 8px; }",
            vec![El(
                "p",
                &[],
                vec![
                    Text("to accept"),
                    El("span", &[("class", "sep")], vec![Text("·")]),
                    El("a", &[("href", "#x")], vec![Text("Review")]),
                ],
            )],
        );
        let (_, p) = find(&views, "text", "to accept\u{fffc}·\u{fffc}Review");
        let runs = p.props.get("runs").expect("runs");
        assert!(
            runs.contains("{\"s\":9,\"e\":10,\"gap\":8.00}")
                && runs.contains("{\"s\":11,\"e\":12,\"gap\":8.00}"),
            "{runs}"
        );
    }

    #[test]
    fn container_queries_ask_their_container() {
        use Make::*;
        let css = "body { margin: 0; } .tools { container-type: inline-size; width: 300px; display: flex; } @container (max-width: 350px) { .page { display: none; } } @media (max-width: 350px) { .wide { display: none; } }";
        screen(
            css,
            vec![El(
                "div",
                &[("class", "tools")],
                vec![
                    El("span", &[("class", "page")], vec![Text("dates")]),
                    El("span", &[("class", "wide")], vec![Text("presets")]),
                ],
            )],
        );
        assert!(take_rerender(), "the container's width was learned");
        render();
        let views = shown_views();
        assert!(
            !views.values().any(|view| view.props.get("text").is_some_and(|text| text == "dates")),
            "the container is 300 wide"
        );
        find(&views, "text", "presets");
        assert!(!take_rerender());
    }

    #[test]
    fn whitespace_between_inline_boxes_is_a_space() {
        use Make::*;
        let views = screen(
            ".chip { display: inline-block; }",
            vec![El(
                "div",
                &[],
                vec![
                    El("span", &[("class", "chip")], vec![Text("a")]),
                    Text(" "),
                    El("span", &[("class", "chip")], vec![Text("b")]),
                ],
            )],
        );
        let (a, _) = find(&views, "text", "a");
        let line = views.values().find(|view| view.flow.contains(&a)).expect("the line");
        assert_eq!(line.flow.len(), 3, "a, a space, b");
        assert_eq!(views[&line.flow[1]].tag, "space");
        assert_eq!(
            frame_of(line.flow[1]).map(|frame| frame[2]),
            Some(4.0),
            "about a quarter of the font's size"
        );
    }

    #[test]
    fn what_changed_is_projected_again_and_the_rest_taken() {
        use Make::*;
        let css = ".on { background: #00ff00; } .on + .card { color: #ff0000; } .list:has(.on) .head { color: #0000ff; } .card { padding: 4px; }";
        let views = screen(
            css,
            vec![
                El("p", &[("class", "head")], vec![Text("head")]),
                El(
                    "div",
                    &[("class", "list")],
                    vec![
                        El("div", &[("class", "card")], vec![Text("one")]),
                        El("div", &[("class", "card")], vec![Text("two")]),
                        El("div", &[("class", "card")], vec![El("span", &[], vec![Text("three")])]),
                    ],
                ),
            ],
        );
        let (one, _) = find(&views, "text", "one");
        assert_eq!(views[&one].props.get("style.background"), None);
        // A class put on the first card: its paint, its next sibling's colour.
        engine::with(|engine| engine.dom.set_attr(node_of(one).unwrap(), "class", "card on"));
        render();
        let views = shown_views();
        let (one, _) = find(&views, "text", "one");
        assert_eq!(
            views[&one].props.get("style.background").map(String::as_str),
            Some("#ff00ff00")
        );
        let (two, _) = find(&views, "text", "two");
        assert_eq!(
            views[&two].props.get("style.color").map(String::as_str),
            Some("#ffff0000"),
            "a sibling's selector sees the change"
        );
        // `.list:has(.on) .card`: what is in the list depends on its descendants.
        let css = ".list:has(.on) .card { color: #0000ff; }";
        let views = screen(
            css,
            vec![El(
                "div",
                &[("class", "list")],
                vec![
                    El("div", &[("class", "card")], vec![Text("first")]),
                    El("div", &[("class", "card")], vec![Text("second")]),
                ],
            )],
        );
        let (first, _) = find(&views, "text", "first");
        engine::with(|engine| engine.dom.set_attr(node_of(first).unwrap(), "class", "card on"));
        render();
        let views = shown_views();
        let (second, _) = find(&views, "text", "second");
        assert_eq!(
            views[&second].props.get("style.color").map(String::as_str),
            Some("#ff0000ff"),
            "a :has() left of the subject sees the change"
        );
        let css =
            ".on { background: #00ff00; } .on + .card { color: #ff0000; } .card { padding: 4px; }";
        let views = screen(
            css,
            vec![El(
                "div",
                &[("class", "list")],
                vec![
                    El("div", &[("class", "card")], vec![Text("one")]),
                    El("div", &[("class", "card on")], vec![Text("two")]),
                    El("div", &[("class", "card")], vec![El("span", &[], vec![Text("three")])]),
                ],
            )],
        );
        let (two, _) = find(&views, "text", "two");
        assert_eq!(
            views[&two].props.get("style.background").map(String::as_str),
            Some("#ff00ff00")
        );
        // A text deep in the third card changed: only it.
        let (three, _) = find(&views, "text", "three");
        let text = engine::with(|engine| {
            engine
                .dom
                .first_child(engine.dom.first_child(node_of(three).unwrap()).unwrap())
                .unwrap()
        });
        engine::with(|engine| engine.dom.set_text(text, "three!"));
        render();
        let views = shown_views();
        let (three, _) = find(&views, "text", "three!");
        assert_eq!(
            views[&three].props.get("style.color").map(String::as_str),
            Some("#ffff0000"),
            "projected again, its sibling's rule kept"
        );
        let (two, _) = find(&views, "text", "two");
        assert_eq!(
            views[&two].props.get("style.background").map(String::as_str),
            Some("#ff00ff00"),
            "taken again as it was"
        );
    }

    #[test]
    fn a_shape_is_found_where_its_drawing_puts_it() {
        // A chart's plot: 640 by 320 drawn in a view 320 wide and 200 high, so half as big and
        // centred, 20 from the top (pointer.rs).
        let mut dom = Dom::new(false);
        let root = dom.root;
        let rect: &[(&str, &str)] =
            &[("x", "40"), ("y", "16"), ("width", "560"), ("height", "272")];
        let group = Make::El(
            "g",
            &[("transform", "translate(20 0)")],
            vec![Make::El("rect", rect, vec![])],
        );
        build(&mut dom, root, &Make::El("svg", &[("viewBox", "0 0 640 320")], vec![group]));
        let svg = dom.children(root).next().unwrap();
        let group = dom.children(svg).next().unwrap();
        let shape = dom.children(group).next().unwrap();
        assert_eq!(shape_box(&dom, svg, shape, (320.0, 200.0)), [30.0, 28.0, 280.0, 136.0]);
    }

    #[test]
    fn how_far_a_box_has_gone_through_the_screen() {
        // A box 300 high on a screen 600 high (D-198), as web/engine.js's `passingOf` says it.
        assert_eq!(super::passing_of(600.0, 300.0, 600.0), "0,0", "its top at the screen's bottom");
        assert_eq!(
            super::passing_of(0.0, 300.0, 600.0),
            "6667,10000",
            "its top at the top: all of it shows"
        );
        assert_eq!(super::passing_of(450.0, 300.0, 600.0), "1667,0", "half of it in");
        assert_eq!(super::passing_of(-300.0, 300.0, 600.0), "10000,10000", "gone above");
        // Taller than the screen: within while it covers it.
        assert_eq!(
            super::passing_of(-700.0, 1000.0, 600.0),
            "8125,10000",
            "its bottom at the bottom"
        );
        assert_eq!(
            super::passing_of(-200.0, 1000.0, 600.0),
            "5000,5000",
            "half way through covering it"
        );
        assert_eq!(
            super::passing_of(-1.0, 600.0, 600.0),
            "5008,10000",
            "as tall as the screen, past its top"
        );
    }

    #[test]
    fn scrolling_rows_and_fixed_views() {
        use Make::*;
        let css = "body { margin: 0; } .row { display: flex; gap: 10px; overflow-x: auto; } .card { flex: none; width: 150px; height: 40px; } .bar { position: fixed; left: 0; right: 0; bottom: 0; height: 50px; } .page { height: 2000px; }";
        let cards: Vec<Make> = (0..5).map(|_| El("div", &[("class", "card")], vec![])).collect();
        let views = screen(
            css,
            vec![
                El("div", &[("class", "row")], cards),
                El("div", &[("class", "page")], vec![]),
                El("nav", &[("class", "bar")], vec![Text("tabs")]),
            ],
        );
        let (row, view) = views
            .iter()
            .find(|(_, view)| view.kind == "scrollx")
            .map(|(id, view)| (*id, view))
            .expect("a row that scrolls across");
        assert_eq!(view.children.len(), 5);
        let (frame, extent) = TREE.with(|tree| tree.borrow().frame(row)).unwrap();
        assert_eq!(frame[2], 400.0, "as wide as the screen");
        assert_eq!(extent[0], 5.0 * 150.0 + 4.0 * 10.0, "what it holds, wider");
        let (bar, _) = find(&views, "text", "tabs");
        assert!(views[&LAYER].children.contains(&bar), "a fixed view is on the screen's layer");
        assert_eq!(
            frame_of(bar),
            Some([0.0, 750.0, 400.0, 50.0]),
            "at the screen's bottom, not the page's"
        );
    }

    #[test]
    fn a_scroll_alone_is_told_to_on_viewport() {
        use Make::*;
        let css = "body { margin: 0; } .row { display: flex; overflow-x: auto; } .card { flex: none; width: 1000px; height: 40px; }";
        screen(
            css,
            vec![El("div", &[("class", "row")], vec![El("div", &[("class", "card")], vec![])])],
        );
        let row = SHOWN
            .with(|shown| {
                let shown = shown.borrow();
                let views = &shown.as_ref().unwrap().views;
                views
                    .iter()
                    .find(|(_, view)| view.kind == "scrollx")
                    .and_then(|(id, _)| node_of(*id))
            })
            .expect("a row that scrolls across");
        // Nothing listens: a scroll has no one to tell.
        scrolled(row, "0,120");
        assert_eq!(viewports(), vec![]);
        // What a render told a listener last: only the scroll in it changes.
        VIEWPORTS.with(|viewports| {
            viewports.borrow_mut().0.insert(row, "0,0,400,40".into());
        });
        scrolled(row, "0,250.4");
        scrolled(row, "0,300.4");
        assert_eq!(viewports(), vec![(row, "0,300,400,40".to_string())], "the last place, once");
        scrolled(row, "0,300.1");
        assert_eq!(viewports(), vec![], "the same to the pixel");
    }

    /// The screen as the phone has it: what the ops sent so far made (the applier's model).
    #[derive(Default, Debug, PartialEq, Clone)]
    struct Model {
        views: BTreeMap<u64, Shape>,
        root: Option<u64>,
        title: Option<String>,
    }

    #[derive(Default, Debug, PartialEq, Clone)]
    struct Shape {
        kind: String,
        tag: String,
        props: BTreeMap<String, String>,
        children: Vec<u64>,
        frame: Option<[f32; 4]>,
        extent: Option<[f32; 2]>,
    }

    impl Model {
        fn apply(&mut self, ops: &[u8]) {
            let mut at = 0;
            let id = |at: &mut usize| {
                *at += 8;
                u64::from_le_bytes(ops[*at - 8..*at].try_into().unwrap())
            };
            let float = |at: &mut usize| {
                *at += 4;
                f32::from_le_bytes(ops[*at - 4..*at].try_into().unwrap())
            };
            let count = |at: &mut usize| {
                *at += 4;
                u32::from_le_bytes(ops[*at - 4..*at].try_into().unwrap()) as usize
            };
            let text = |at: &mut usize| {
                let len = count(at);
                *at += len;
                String::from_utf8(ops[*at - len..*at].to_vec()).unwrap()
            };
            while at < ops.len() {
                let code = ops[at];
                at += 1;
                match code {
                    1 => {
                        let view = id(&mut at);
                        let (kind, tag) = (text(&mut at), text(&mut at));
                        self.views.insert(view, Shape { kind, tag, ..Default::default() });
                    }
                    2 => {
                        let view = id(&mut at);
                        let (key, value) = (text(&mut at), text(&mut at));
                        let shape = self
                            .views
                            .get_mut(&view)
                            .unwrap_or_else(|| panic!("SET {key} on a view never made: {view:#x}"));
                        if value.is_empty() {
                            shape.props.remove(&key);
                        } else {
                            shape.props.insert(key, value);
                        }
                    }
                    3 => {
                        let view = id(&mut at);
                        let n = count(&mut at);
                        let children = (0..n).map(|_| id(&mut at)).collect();
                        self.views
                            .get_mut(&view)
                            .unwrap_or_else(|| panic!("CHILDREN of a view never made: {view:#x}"))
                            .children = children;
                    }
                    4 => {
                        let view = id(&mut at);
                        self.views.remove(&view);
                    }
                    5 => self.root = Some(id(&mut at)),
                    6 => self.title = Some(text(&mut at)),
                    7 | 9 => {
                        let view = id(&mut at);
                        let frame =
                            [float(&mut at), float(&mut at), float(&mut at), float(&mut at)];
                        self.views
                            .get_mut(&view)
                            .unwrap_or_else(|| panic!("FRAME of a view never made: {view:#x}"))
                            .frame = Some(frame);
                    }
                    8 => {
                        let view = id(&mut at);
                        let size = [float(&mut at), float(&mut at)];
                        self.views
                            .get_mut(&view)
                            .unwrap_or_else(|| panic!("EXTENT of a view never made: {view:#x}"))
                            .extent = Some(size);
                    }
                    10 => {
                        id(&mut at);
                        let n = count(&mut at);
                        at += 8 * n;
                    }
                    other => panic!("op {other}"),
                }
            }
        }

        /// What can be seen: the views reachable from the root and the screen's layer.
        fn seen(&self) -> BTreeMap<u64, Shape> {
            let mut out = BTreeMap::new();
            let mut stack: Vec<u64> = self.root.into_iter().chain([LAYER]).collect();
            while let Some(view) = stack.pop() {
                if let Some(shape) = self.views.get(&view)
                    && out.insert(view, shape.clone()).is_none()
                {
                    stack.extend(shape.children.iter().copied());
                }
            }
            out
        }
    }

    /// A render's batches, applied to the model.
    fn render_into(model: &mut Model) {
        crate::APPLIED.with(|applied| applied.borrow_mut().clear());
        let frames = render();
        for batch in crate::APPLIED.with(|applied| std::mem::take(&mut *applied.borrow_mut())) {
            model.apply(&batch);
        }
        model.apply(&frames);
    }

    /// The same document rendered from nothing, on a fresh screen.
    fn fresh() -> Model {
        forget_shown();
        let mut model = Model::default();
        render_into(&mut model);
        model
    }

    /// The page `an_update_leaves_the_screen_as_a_fresh_render_would` changes, step by step.
    fn changing_page() -> Vec<(&'static str, Box<dyn Fn()>)> {
        use Make::*;
        let css = "body { margin: 0; } .head { position: relative; z-index: 1; display: flex; gap: 8px; padding: 8px; }
            .menu { position: absolute; top: 100%; left: 0; width: 120px; background: #fff; } .closed { display: none; }
            .wrap { padding: 4px; } .wrap.anchor { position: relative; } .abs { position: absolute; right: 0; top: 0; width: 20px; height: 20px; }
            .grid { display: grid; grid-template-columns: 1fr 1fr; gap: 6px; } .card { padding: 4px; } .on { background: #00ff00; } .on + .card { color: #ff0000; }
            .moved { transform: translateX(10px); } .tall { height: 80px; }";
        let cards: Vec<Make> = (0..6)
            .map(|_| El("div", &[("class", "card")], vec![El("span", &[], vec![Text("card")])]))
            .collect();
        screen(
            css,
            vec![
                El(
                    "header",
                    &[("class", "head")],
                    vec![
                        El("a", &[("href", "/")], vec![Text("Home")]),
                        El(
                            "div",
                            &[("class", "menu closed")],
                            vec![El("p", &[], vec![Text("menu item")])],
                        ),
                    ],
                ),
                El(
                    "div",
                    &[("class", "wrap")],
                    vec![El(
                        "div",
                        &[("class", "box")],
                        vec![Text("box"), El("i", &[("class", "abs")], vec![])],
                    )],
                ),
                El("div", &[("class", "grid")], cards),
                El("p", &[("class", "foot")], vec![Text("foot")]),
            ],
        );
        let node = |tag: &'static str, class: Option<&'static str>| {
            engine::with(|engine| {
                let dom = &engine.dom;
                let mut stack = vec![dom.root];
                while let Some(at) = stack.pop() {
                    if dom.tag(at) == Some(tag)
                        && class.is_none_or(|class| {
                            dom.attr(at, "class")
                                .is_some_and(|have| have.split(' ').any(|c| c == class))
                        })
                    {
                        return at;
                    }
                    stack.extend(dom.children(at));
                }
                panic!("no {tag}");
            })
        };
        let grid = node("div", Some("grid"));
        let cards: Vec<NodeId> = engine::with(|engine| engine.dom.children(grid).collect());
        let (c0, c1, c3, c4) = (cards[0], cards[1], cards[3], cards[4]);
        let foot = node("p", Some("foot"));
        let foot = engine::with(|engine| engine.dom.first_child(foot).unwrap());
        let (menu, wrap) = (node("div", Some("menu")), node("div", Some("wrap")));
        vec![
            (
                "a text far from everything",
                Box::new(move || engine::with(|engine| engine.dom.set_text(foot, "foot, changed"))),
            ),
            (
                "the menu opened (hoisted into the header's stacking context)",
                Box::new(move || engine::with(|engine| engine.dom.set_attr(menu, "class", "menu"))),
            ),
            (
                "a text outside the header, the menu staying open",
                Box::new(move || engine::with(|engine| engine.dom.set_text(foot, "foot, again"))),
            ),
            (
                "an ancestor of a kept box made positioned (its absolute child's containing block)",
                Box::new(move || {
                    engine::with(|engine| engine.dom.set_attr(wrap, "class", "wrap anchor"))
                }),
            ),
            (
                "a sibling's selector",
                Box::new(move || {
                    engine::with(|engine| engine.dom.set_attr(c1, "class", "card on"))
                }),
            ),
            (
                "a transform",
                Box::new(move || {
                    engine::with(|engine| engine.dom.set_attr(c3, "class", "card moved"))
                }),
            ),
            (
                "a size that moves what follows",
                Box::new(move || {
                    engine::with(|engine| engine.dom.set_attr(c0, "class", "card tall"))
                }),
            ),
            ("a card taken out", Box::new(move || engine::with(|engine| engine.dom.detach(c4)))),
            (
                "the menu closed again",
                Box::new(move || {
                    engine::with(|engine| engine.dom.set_attr(menu, "class", "menu closed"))
                }),
            ),
            ("nothing", Box::new(invalidate)),
        ]
    }

    #[test]
    fn an_update_leaves_the_screen_as_a_fresh_render_would() {
        // Each step rendered after the last, as the phone gets them...
        let steps = changing_page();
        let mut model = fresh();
        let mut seen = Vec::new();
        for (what, step) in &steps {
            step();
            render_into(&mut model);
            seen.push((*what, model.seen()));
        }
        // ...is what a fresh render of the page, changed as far, shows.
        for (k, (what, now)) in seen.iter().enumerate() {
            let steps = changing_page();
            for (_, step) in &steps[..=k] {
                step();
            }
            let whole = fresh().seen();
            for (id, shape) in &whole {
                assert_eq!(now.get(id), Some(shape), "after {what}: view {id:#x}");
            }
            assert_eq!(now.len(), whole.len(), "after {what}: the views seen");
        }
    }

    /// Each view the phone has, where it is on the page, in drawing order (`[x, y, w, h]`).
    fn on_page(model: &Model) -> Vec<(u64, [f32; 4])> {
        // As the applier places a view: its edges on whole pixels in its parent (density 1 here).
        fn walk(model: &Model, id: u64, at: [f32; 2], out: &mut Vec<(u64, [f32; 4])>) {
            let Some(shape) = model.views.get(&id) else { return };
            let frame = shape.frame.unwrap_or([0.0; 4]);
            let px = |dp: f32| (dp + 0.5) as i32 as f32;
            let (left, top) = (px(frame[0]), px(frame[1]));
            let (width, height) = (px(frame[0] + frame[2]) - left, px(frame[1] + frame[3]) - top);
            let here = [at[0] + left, at[1] + top];
            out.push((id, [here[0], here[1], width, height]));
            for &child in &shape.children {
                walk(model, child, here, out);
            }
        }
        let mut out = Vec::new();
        if let Some(root) = model.root {
            walk(model, root, [0.0, 0.0], &mut out);
        }
        walk(model, LAYER, [0.0, 0.0], &mut out);
        out
    }

    #[test]
    fn layout_only_boxes_get_no_view_and_nothing_moves() {
        use Make::*;
        let pages: Vec<(&str, Vec<Make>)> = vec![
            (
                "body { margin: 0; } .page { padding: 12px; } .row { display: flex; gap: 8px; margin-top: 10px; } .cell { padding: 4px; } .cell b { color: #f00; }
                 .card { background: #eee; padding: 6px; } .tap:active { background: #ccc; } my-chip { display: block; padding: 2px; } .lifted { position: relative; top: 5px; }
                 .grid { display: grid; grid-template-columns: 1fr 1fr; gap: 4px; } .menu-holder { position: relative; } .menu { position: absolute; top: 20px; left: 4px; width: 50px; height: 30px; background: #fff; }",
                vec![El("div", &[("class", "page")], vec![
                    El("div", &[("class", "row")], vec![El("div", &[("class", "cell")], vec![El("b", &[], vec![Text("one")])]), El("div", &[("class", "cell")], vec![Text("two")])]),
                    El("div", &[("class", "card")], vec![El("div", &[("class", "row lifted")], vec![El("div", &[("class", "cell tap")], vec![El("div", &[], vec![Text("pressable")])]), El("my-chip", &[], vec![El("div", &[], vec![Text("chip")])])])]),
                    El("div", &[("class", "grid")], vec![El("div", &[], vec![El("div", &[("class", "menu-holder")], vec![Text("holder"), El("div", &[("class", "menu")], vec![Text("menu")])])]), El("div", &[], vec![Text("b")])]),
                ])],
            ),
        ];
        for (css, page) in pages {
            FLATTEN.with(|on| on.set(false));
            screen(css, page.iter().map(|each| copy_make(each)).collect());
            let kept = fresh();
            FLATTEN.with(|on| on.set(true));
            let flat = fresh();
            FLATTEN.with(|on| on.set(true));
            let (kept_boxes, flat_boxes) = (on_page(&kept), on_page(&flat));
            let flattened: Vec<u64> =
                kept.views.keys().filter(|id| !flat.views.contains_key(id)).copied().collect();
            assert!(!flattened.is_empty(), "some boxes only lay out");
            // Each flattened one only laid out: a box with no properties.
            for id in &flattened {
                assert!(
                    kept.views[id].props.is_empty() && kept.views[id].kind == "box",
                    "{id:#x} drew something: {:?}",
                    kept.views[id]
                );
            }
            // What stays is where it was on the page, and drawn in the same order.
            let flat_order: Vec<(u64, [f32; 4])> =
                kept_boxes.iter().filter(|(id, _)| !flattened.contains(id)).copied().collect();
            assert_eq!(flat_boxes, flat_order);
            // A box styled while pressed and a custom element keep their views; plain boxes don't.
            let element = |tag: &str, class: Option<&str>| {
                engine::with(|engine| {
                    let dom = &engine.dom;
                    (0..dom.nodes.len())
                        .find(|&at| {
                            dom.tag(at) == Some(tag)
                                && class.is_none_or(|class| dom.attr(at, "class") == Some(class))
                        })
                        .map(native_id)
                        .expect("the element")
                })
            };
            assert!(
                flat.views.contains_key(&element("div", Some("cell tap"))),
                "styled while pressed"
            );
            assert!(flat.views.contains_key(&element("my-chip", None)), "a custom element");
            assert!(
                !flat.views.contains_key(&element("div", Some("row"))),
                "a flex row that only lays out"
            );
            // A flat box still has its box on the page (`Element.box`), where its view was.
            let row = element("div", Some("row lifted"));
            let was = kept_boxes
                .iter()
                .find(|(id, _)| *id == row)
                .map(|(_, at)| *at)
                .expect("its view, kept");
            let now = page_box(row).expect("its box");
            assert!(
                was.iter().zip(now.iter()).all(|(a, b)| (a - b).abs() <= 1.0),
                "{was:?} {now:?}"
            );
        }
    }

    #[test]
    fn stylesheets_apply_in_the_documents_order() {
        use Make::*;
        let page = || vec![El("div", &[("class", "card")], vec![Text("title")])];
        let shade = |model: &Model| {
            model
                .seen()
                .into_iter()
                .find_map(|(_, shape)| shape.props.get("style.background").cloned())
                .expect("the card's background")
        };
        let alone = |color: &str| {
            screen(&format!(".card {{ background: {color}; }}"), page());
            shade(&fresh())
        };
        let (red, blue) = (alone("#f00"), alone("#00f"));
        assert_ne!(red, blue);
        for (name, css) in [
            ("theme-0123456789abcdef.css", ".card { background: #f00; }"),
            ("styles-order001.css", ".card { background: #00f; }"),
        ] {
            assert!(add_table(name, css::compile(css).0));
        }
        let shown = |sheets: &[&str]| {
            screen("", page());
            let sheets = sheets.iter().map(|&href| href.into()).collect();
            engine::with(|engine| engine.nav.sheets = sheets);
            let shade = shade(&fresh());
            assert!(engine::with(|engine| engine.sheets_asked()).is_empty(), "nothing fetched");
            shade
        };
        // Two tables, each way round (D-281).
        assert_eq!(shown(&["/theme-0123456789abcdef.css", "/rocx/styles-order001.css"]), blue);
        assert_eq!(shown(&["/rocx/styles-order001.css", "/theme-0123456789abcdef.css"]), red);
        // A `<style>` after them still wins.
        screen(".card { background: #f00; }", page());
        engine::with(|engine| engine.nav.sheets = vec!["/rocx/styles-order001.css".into()]);
        assert_eq!(shade(&fresh()), red);
        // What the build says of the root layout's: its order and `media`, and only those with a table.
        set_order("/theme-0123456789abcdef.css\t\n/rocx/styles-order001.css\tprint\n/gone.css\t\n");
        let first: Vec<(String, Option<String>)> =
            first_sheets().into_iter().map(|sheet| (sheet.href, sheet.media)).collect();
        assert_eq!(
            first,
            [
                ("/theme-0123456789abcdef.css".to_string(), None),
                ("/rocx/styles-order001.css".to_string(), Some("print".to_string())),
            ]
        );
        set_order("");
    }

    #[test]
    fn a_newer_servers_stylesheets_dont_take_the_apps_own_place() {
        use Make::*;
        let page = |link: Option<&'static str>| {
            let mut all = vec![El("div", &[("class", "card")], vec![Text("title")])];
            // What a `<NoHydration>` filled from the server's document leaves in the page's own.
            if link.is_some() {
                all.push(El(
                    "link",
                    &[("rel", "stylesheet"), ("href", "/rocx/own-bbbbbbbbbbbbbbbb.css")],
                    vec![],
                ));
            }
            all
        };
        let shade = |model: &Model| {
            model
                .seen()
                .into_iter()
                .find_map(|(_, shape)| shape.props.get("style.background").cloned())
                .expect("the card's background")
        };
        screen(".card { background: #00f; }", page(None));
        let blue = shade(&fresh());
        for (name, css) in [
            ("brand-aaaaaaaaaaaaaaaa.css", ".card { background: #f00; }"),
            ("own-aaaaaaaaaaaaaaaa.css", ".card { background: #00f; }"),
        ] {
            assert!(add_table(name, css::compile(css).0));
        }
        let shown = |sheets: &[&str], link| {
            own_sheets(vec![
                "/brand-aaaaaaaaaaaaaaaa.css".into(),
                "/rocx/own-aaaaaaaaaaaaaaaa.css".into(),
            ]);
            // The app's first frame, then the server's stylesheets: one of them still on its way
            // holds no later frame.
            screen("", page(link));
            let mut model = fresh();
            let sheets = sheets.iter().map(|&href| href.into()).collect();
            engine::with(|engine| {
                engine.nav.sheets = sheets;
                engine.dom.version += 1;
            });
            render_into(&mut model);
            let shade = shade(&model);
            let asked = engine::with(|engine| engine.sheets_asked());
            own_sheets(Vec::new());
            (shade, asked)
        };
        let none: Vec<String> = Vec::new();
        let own = ["/brand-aaaaaaaaaaaaaaaa.css", "/rocx/own-aaaaaaaaaaaaaaaa.css"];
        // In a `<NoHydration>`: the newer build's own.css, whose place this app's has.
        assert_eq!(shown(&own, Some("newer")), (blue.clone(), none.clone()));
        // A newer server's whole `<head>` (a form's post), in another order too: this app's, in its own.
        let newer = ["/rocx/own-bbbbbbbbbbbbbbbb.css", "/brand-bbbbbbbbbbbbbbbb.css"];
        assert_eq!(shown(&newer, None), (blue.clone(), none.clone()));
        // One that build renamed: this app's stays, and the one this app hasn't is fetched.
        let renamed = ["/look-bbbbbbbbbbbbbbbb.css", "/rocx/own-aaaaaaaaaaaaaaaa.css"];
        assert_eq!(
            shown(&renamed, None),
            (blue.clone(), vec!["/look-bbbbbbbbbbbbbbbb.css".to_string()])
        );
        // The same name in another folder, or at another site, is another stylesheet.
        for other in
            ["/admin/brand-bbbbbbbbbbbbbbbb.css", "https://a.example/brand-bbbbbbbbbbbbbbbb.css"]
        {
            let (shade, asked) = shown(&[own[0], own[1], other], None);
            assert_eq!((shade, asked), (blue.clone(), vec![other.to_string()]));
        }
    }

    fn copy_make<'a>(make: &Make<'a>) -> Make<'a> {
        match make {
            Make::El(tag, attrs, children) => {
                Make::El(tag, attrs, children.iter().map(copy_make).collect())
            }
            Make::Text(text) => Make::Text(text),
        }
    }

    #[test]
    fn a_compiled_stylesheet_is_read_not_fetched() {
        use Make::*;
        let css = "body { margin: 0; } .card { padding: 12px; background: #eee; border-radius: 8px; } .card h3 { margin: 0; color: #c00; } @media (min-width: 600px) { .card { padding: 30px; } }";
        let page = || {
            vec![El(
                "div",
                &[("class", "card")],
                vec![El("h3", &[], vec![Text("title")]), El("p", &[], vec![Text("body")])],
            )]
        };
        // Parsed from a <style>, as before.
        screen(css, page());
        let parsed = fresh();
        // The app's stylesheet compiled, linked by the server's document (in a <NoHydration> the
        // phone's own document lacks): read from its table, nothing asked of the server.
        assert!(add_table("styles-test0001.css", css::compile(css).0));
        screen("", page());
        engine::with(|engine| engine.nav.sheets = vec!["/rocx/styles-test0001.css".into()]);
        let read = fresh();
        assert_eq!(read.seen(), parsed.seen());
        assert!(engine::with(|engine| engine.sheets_asked()).is_empty(), "nothing fetched");
        // A rotation answers `@media` again, with nothing parsed or fetched.
        let card = |model: &Model| {
            model
                .seen()
                .into_iter()
                .find(|(_, shape)| {
                    shape.tag == "div" && shape.props.contains_key("style.background")
                })
                .and_then(|(_, shape)| shape.frame)
                .expect("the card")
        };
        let narrow = card(&read);
        set_viewport(800.0, 400.0);
        let mut turned = read.clone();
        render_into(&mut turned);
        assert_eq!(
            card(&turned)[3],
            narrow[3] + 2.0 * (30.0 - 12.0),
            "its padding 30px on a wide screen"
        );
        assert!(engine::with(|engine| engine.sheets_asked()).is_empty());
        // A stylesheet with no table is fetched, as before.
        screen("", page());
        engine::with(|engine| engine.nav.sheets = vec!["/rocx/styles-other.css".into()]);
        render();
        assert_eq!(
            engine::with(|engine| engine.sheets_asked()),
            vec!["/rocx/styles-other.css".to_string()]
        );
        // One for another medium (`media="print"`, as examples/journal's head links) isn't the
        // screen's: neither fetched nor applied.
        screen("", page());
        engine::with(|engine| {
            engine.nav.sheets = vec![crate::nav::HeadSheet {
                href: "/print.css".into(),
                media: Some("print".into()),
            }]
        });
        render();
        assert!(
            !engine::with(|engine| engine.sheets_asked()).contains(&"/print.css".to_string()),
            "not the screen's"
        );
    }

    /// A page of about a thousand views: how long a render (the projection and its layout) takes.
    /// `cargo test --release -p rocx-native thousand -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn thousand_views() {
        use Make::*;
        let css = ":root { --gap: 12px; --fg: #111; } body { margin: 0; font: 16px/1.5 system-ui; color: var(--fg); } .list { display: grid; gap: var(--gap); padding: 0 20px; }
            .card { display: flex; flex-direction: column; gap: 8px; padding: 16px; border-radius: 16px; background: #fafafa; box-shadow: 0 1px 2px rgb(0 0 0 / 10%); }
            .card h3 { margin: 0; font-size: 18px; font-weight: 700; } .card p { margin: 0; color: color-mix(in srgb, var(--fg) 70%, transparent); }
            .row { display: flex; align-items: center; gap: 8px; } .badge { padding: 2px 8px; border-radius: 999px; background: #e0f7f1; font-size: 12px; }
            .row a { margin-left: auto; color: #0a7; } .card:first-child { border: 1px solid #0a7; } .card:nth-child(2n) { background: #f4f4f4; }";
        let cards: Vec<Make> = (0..200)
            .map(|_| El("article", &[("class", "card")], vec![El("h3", &[], vec![Text("A post's title")]), El("p", &[], vec![Text("Its caption, long enough to wrap onto a second line on a phone's screen.")]), El("div", &[("class", "row")], vec![El("span", &[("class", "badge")], vec![Text("Scheduled")]), El("a", &[("href", "/post")], vec![Text("Open")])])]))
            .collect();
        let started = std::time::Instant::now();
        let views = screen(css, vec![El("main", &[("class", "list")], cards)]);
        let first = started.elapsed();
        let mut again = std::time::Duration::ZERO;
        let rounds: u32 = std::env::var("ROUNDS").ok().and_then(|n| n.parse().ok()).unwrap_or(20);
        for _ in 0..rounds {
            invalidate();
            let at = std::time::Instant::now();
            render();
            again += at.elapsed();
        }
        // One text in the middle of the page changed each round: a tap's render.
        let text = engine::with(|engine| {
            let dom = &engine.dom;
            let html = dom
                .children(dom.root)
                .find(|&child| dom.tag(child) == Some("html"))
                .unwrap_or(dom.root);
            let body = dom.children(html).find(|&child| dom.tag(child) == Some("body")).unwrap();
            let main = dom.first_child(body).unwrap();
            let card = dom.children(main).nth(100).unwrap();
            let h3 = dom.first_child(card).unwrap();
            dom.first_child(h3).unwrap()
        });
        let mut changed = std::time::Duration::ZERO;
        for round in 0..rounds {
            engine::with(|engine| {
                engine.dom.set_text(
                    text,
                    if round % 2 == 0 { "A post's new title" } else { "A post's title" },
                )
            });
            let at = std::time::Instant::now();
            render();
            changed += at.elapsed();
        }
        let flat = views.values().filter(|view| view.kind == "flat").count();
        eprintln!(
            "{} views ({flat} flat, no view on the phone): first render {:.2} ms, again {:.2} ms each, one text changed {:.2} ms each, last layout {:.2} ms",
            views.len(),
            first.as_secs_f64() * 1000.0,
            again.as_secs_f64() * 1000.0 / rounds as f64,
            changed.as_secs_f64() * 1000.0 / rounds as f64,
            last_layout_ms()
        );
        assert!(views.len() > 1000);
    }
}
