//! The reactive engine, building the engine's own document (`dom.rs`) where the browser builds the
//! DOM. Roc builds markup whose holes are computations (boxes the engine keeps by id); this runs
//! them, tracks what each reads, runs it again when that changes, and patches only its own node. A
//! read whose value isn't in yet ends its computation (`roc::Abort::Wait`): the nearest <Loading>
//! shows its fallback until the first values are in, and the computation runs again once its value
//! is. A failure shows the nearest <Errored>. Handlers run with their writes applied when they are
//! done; one that waits for an answer runs again once it is in. web/runtime.js was the browser's
//! runtime until this engine took its place in every front end (D-158); it is in git's history
//! (`git show c3ac2a0:web/runtime.js`). What the browser did with it is the conformance suite's
//! reference (test/conformance): where the engine does otherwise, the reference is right, unless
//! the page is recorded again as the engine's way.
//!
//! Three of its parts are modules of this one, in engine/, reading and writing its state as this
//! file does: submissions, optimistic values and stores (`submissions.rs`), templates
//! (`templates.rs`), and Roc's transition directives and `on_frame!`'s frames (`motion.rs`, D-142,
//! D-183; what moves on the screen is each front end's: web/engine.js, native/core's motion.rs).
//! Navigation is nav.rs's (D-138) and live updates live.rs's (D-140), each reaching in through the
//! `pub(crate)` functions here. What isn't the engine's own is asked of its platform
//! (`Engine::platform`, `platform.rs`): requests, timers, the clock, what a browser does by itself.
//!
//! The engine's state is one `Engine`, the thread's current one (`with`): made by `init` (or `new`
//! and `put`), taken out and put back by `take` and `put` (a server's renders interleave on one
//! thread, each its own engine). Glides' keys and the keyboard's keys (D-142) are here.

use crate::abi::RocErasedCallable as Callable;
use crate::dom::{Dom, Label, NodeId, Range};
use crate::forms::{self, Activation, Part};
use crate::fx::{HashMap, HashSet};
use crate::html;
use crate::json::{self, Value};
use crate::names;
use crate::platform::{Answered, Fault, Platform, Request, Said};
use crate::prelude::*;
use crate::roc::{self, Abort, Wait};
use crate::{Level, log};
use alloc::collections::{BTreeSet, VecDeque};
use core::cell::RefCell;

mod motion;
mod submissions;
mod templates;

pub use motion::{
    Leaving, Moved, Own, Spec, frame, frame_elements, frames_new, is_leaving, leaving_now,
    leaving_token_of, left, moved, wants_frames,
};
use motion::{entered, keeping_inside, leave, nameless, set_transition, transitioned};
pub(crate) use submissions::submission_redirected;
pub use submissions::{
    action, app, on_submit, submission, submission_clear, submission_drop, submit,
};
use submissions::{
    end_transition, fail_around, hold, hold_guess, retry_submission, revalidate, revalidated,
    send_action, submission_done, submission_redirect, submitted, unread,
};
use templates::{Template, compile, instantiate, template_html};
pub use templates::{refuse_templates, template};

/// Whether Roc's transitions play (the `motion` feature): an element's `transition:in`, `out`, both,
/// and `move`'s glides (D-031, D-142). Always on a phone and the server; in a browser's build, when
/// rocx build found the app writing one (rocx-cli/Static.roc's `features!`). Without it, a part
/// comes and goes at once, nothing glides, and what plays them is left out of the build.
pub const MOTION: bool = cfg!(feature = "motion");

/// Whether an element's drag carries or shows what the app says (the `drag` feature: `drag:data`,
/// `drag:image`, D-055). Drop targets are plain handlers, always there.
pub const DRAG: bool = cfg!(feature = "drag");

/// Whether a handler is told where the pointer is over its element (the `point` feature:
/// `on:<event>.point`, D-055), or how far the wheel turned over it (`on:wheel.turn`, D-227).
pub const POINT: bool = cfg!(feature = "point");

/// Whether `on_frame!`'s handlers run each frame of the display (the `frames` feature, D-142,
/// D-183).
pub const FRAMES: bool = cfg!(feature = "frames");

/// Whether a form's submit is sent by the engine (the `forms` feature, D-117 to D-124): an
/// endpoint's form as a submission, a GET form navigated to. Without it the browser sends a form
/// itself (its handlers run first, and one may take it).
pub const FORMS: bool = cfg!(feature = "forms");

/// Whether files go with what the app sends (the `files` feature, D-054, D-139): a form's file
/// inputs, an action's field naming a picked file, `multipart/form-data`.
pub const FILES: bool = cfg!(feature = "files");

/// Whether a list's rows are copies of a template (the `templates` feature, D-084: `Html.template`,
/// which `rocx generate` writes for a row's static parts). Without it every row is built node by
/// node, as a refused template's are (`template` answers 0).
pub const TEMPLATES: bool = cfg!(feature = "templates");

/// Says once, on the console, that the app used a feature its build left out (rocx build didn't
/// find it in the app's code): what doesn't work then shows at once.
fn left_out(engine: &mut Engine, feature: &str, what: &str) {
    engine.warn_once(feature, &format!("rocx: {what} were left out of this app's build (rocx build didn't find them in the app's code)"));
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum CompKind {
    Root,
    Text,
    Attr,
    Flag,
    Class,
    Optional,
    Style,
    Html,
    Show,
    For,
    Memo,
    /// `create_selector!`: its run answers its source's key, kept in `holds`.
    Selector,
    Reaction,
    Component,
    Boundary,
    /// `transition:…={…}` computed (`tro`, D-142): its run answers the transition.
    Motion,
    /// `key={…}` computed (`ko`): its run answers the element's name on the page.
    Key,
    /// `drag:data={…}` or `drag:image={…}` computed (`ddo`): what the element's drag carries
    /// (`[[type, value], …]` as JSON) or shows (an element's id).
    Drag,
}

/// What a computation reads: a signal, a memo, a memo's pending state (`is_pending!`), a row's
/// index or item, an endpoint's submissions, whether a selector's key is one key.
#[derive(Clone, PartialEq, Eq, Hash, Debug)]
pub enum Source {
    Signal(u64),
    Memo(u64),
    Pending(u64),
    Index(u64, String),
    Item(u64, String),
    Submission(String),
    Selector(u64, String),
    /// Where the app is (`Router.location!`, D-138): a navigation runs again what read it.
    Location,
    /// Whether a navigation is on its way (`Router.is_routing!`).
    Routing,
}

/// The contexts provided above, and the boundaries around: what a computation is made in.
#[derive(Clone, Default)]
pub struct Scope {
    contexts: Rc<HashMap<String, u64>>,
    loading: Option<u64>,
    errored: Option<u64>,
    /// The level it is in (D-040: a route's keyed part, made anew when a read of the location in it
    /// won't follow a navigation: `nav::read_once`).
    level: Option<u64>,
    /// Inside an element whose text the HTML parser reads as text (RCDATA: `<title>`, `<textarea>`):
    /// its ranges' comments are the engine's own (`""`), as the server writes none there.
    rcdata: bool,
    /// Inside a `<NoHydration>` (the server's render alone): no comments either, what is read isn't
    /// noted for the page, and a handler is refused.
    pub(crate) region: bool,
}

impl Scope {
    /// What a range made here is labelled: `label`, or the engine's own (`""`) inside RCDATA or a
    /// `<NoHydration>`.
    fn label(&self, label: Label) -> Label {
        if self.rcdata || self.region { "" } else { label }
    }
}

/// What runs when an owner runs again or goes: a box Roc kept (`on_cleanup!`), or the engine's own.
enum Cleanup {
    Kept(u64),
    Timer(u64),
    Title(u64),
    /// A `<Meta>`, `<Link>` or `<Style>`'s hole's element (D-054), gone with its owner.
    Head(u64),
    Action(String),
    /// An `on_submit!` hook (D-266), gone with its owner.
    Hook(u64),
    /// A `use_before_leave!` listener (D-138), gone with its owner.
    Leave(u64),
    /// A `listen!`'s stream or a channel's subscriber (D-140), stopped with its owner.
    #[cfg_attr(not(feature = "live"), allow(dead_code))]
    Live(u64),
    /// An `on_frame!` handler (D-183): its frames stop with its owner.
    Frame(u64),
}

#[derive(Clone)]
struct Query {
    probe: u64,
    memos: Vec<u64>,
    answer: bool,
}

/// What a run makes, as it makes it.
#[derive(Default)]
struct Made {
    children: Vec<u64>,
    kept: Vec<u64>,
    sources: Vec<Source>,
    signals: Vec<u64>,
    cleanups: Vec<Cleanup>,
    queries: Vec<Query>,
    live: bool,
    untracked: u32,
}

impl Made {
    /// Read and made nothing that changes (D-052): a hole whose run is inert is static.
    fn inert(&self) -> bool {
        !self.live
            && self.sources.is_empty()
            && self.children.is_empty()
            && self.signals.is_empty()
            && self.cleanups.is_empty()
            && self.queries.is_empty()
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum MemoState {
    Pending,
    Ok,
    Failed,
}

#[derive(Clone, Copy, Debug)]
enum Target {
    None,
    Node(NodeId),
    Range(Range),
}

/// A computation. A page has the most of these (a hole each, a row each), so it is kept small: in a
/// browser it fits a slot of 256 bytes (the size checked below), and what only some computations
/// have is apart, in `Rare`.
struct Comp {
    kind: CompKind,
    runner: Callable,
    scope: Scope,
    target: Target,
    /// What it patches (an attribute's name, a class's, a style's), shared with the document's
    /// names (`Dom::name`).
    name: Rc<str>,
    sources: Vec<Source>,
    made: Made,
    /// What the run going on makes, while it runs: boxed, as it is there only then.
    making: Option<Box<Made>>,
    disposed: bool,
    /// Its run depends on nothing it reads: a function child's, and the root's, which runs once, as
    /// Solid's `render` runs its code (a read in its body, a component's when `main!` calls a view,
    /// doesn't make the app again).
    untracked: bool,
    recheck: bool,
    // A memo's.
    state: MemoState,
    value: Callable,
    next: Callable,
    error: String,
    refreshing: bool,
    stale: bool,
    /// Its run's value is the one it had (a store's selection, D-053): its readers aren't told.
    same: bool,
    // A <For>'s.
    settled: bool,
    // A markup hole's first run (`peek`), before its place is known: what it answered is kept for
    // `build` to take (`Engine::peeked`).
    peek: bool,
    // A D-070 hole while it shows text alone: its target a text node, patched as a text hole's.
    hole_text: bool,
    /// What made it (`owner`), and whether it is an `if`'s or `match`'s part picking its branch.
    owner: Option<u64>,
    choosing: bool,
    /// A component's first element, once its markup is built (with the `frames` feature): the
    /// element named as running its `on_frame!`s' frames (D-183).
    first: Option<NodeId>,
    /// What few computations have (`Rare`): read with `rare`, written with `rare_mut`.
    rare: Option<Box<Rare>>,
}

/// What few computations have, apart from the computation (`Comp::rare`) and made when one of
/// them is first written: a part's (a `<Show>`, a `<For>`, a selector), an effect's, the requests
/// and `is_pending!` answers of one that asks, an `<Errored>` fallback's boundary, a title's
/// place. One that has none reads as `BLANK`.
#[derive(Default)]
struct Rare {
    /// Its requests' answers, by method, URL and body (`fetchFor`).
    calls: HashMap<String, u64>,
    used: HashSet<String>,
    queries: Vec<Query>,
    /// Submissions waiting for it to read again (`revalidate`).
    revalidating: Vec<u64>,
    // A <Show>'s and a <For>'s.
    node: Option<Rc<Value>>,
    /// What its condition answered last (`true`, `false`, or a keyed one's case, `"#…"`).
    holds: Option<String>,
    part: Option<u64>,
    list: Option<u64>,
    fallback_range: Option<Range>,
    /// A D-070 hole showing text alone: the `x` range its text is in (made `html` if it turns into
    /// markup).
    text_range: Option<Range>,
    // An effect's.
    cleanups: Vec<Cleanup>,
    apply: u64,
    render: bool,
    on_error: u64,
    failure: Option<String>,
    /// An <Errored>'s fallback: the boundary.
    boundary: Option<u64>,
    title_seq: u64,
}

/// The `Rare` of a computation that has none (`Comp::rare`): nothing in it, never written.
struct Blank(Rare);

// SAFETY: `BLANK` is only ever read (`Comp::rare` hands out `&Rare`; `rare_mut` makes a
// computation its own instead), and what it holds is empty: no `Rc`, no box of Roc's, nothing
// with a cell inside. Sharing it between threads shares nothing that changes.
unsafe impl Sync for Blank {}

static BLANK: Blank = Blank(Rare {
    calls: HashMap::with_hasher(crate::fx::BUILD),
    used: HashSet::with_hasher(crate::fx::BUILD),
    queries: Vec::new(),
    revalidating: Vec::new(),
    node: None,
    holds: None,
    part: None,
    list: None,
    fallback_range: None,
    text_range: None,
    cleanups: Vec::new(),
    apply: 0,
    render: false,
    on_error: 0,
    failure: None,
    boundary: None,
    title_seq: 0,
});

// A computation's slot in a browser (rocx-memory's `brk` gives sizes that are powers of two): one
// byte past 256 and each takes 512, as many again for every hole on the page. What is added goes
// in `Rare` unless most computations have it.
#[cfg(target_pointer_width = "32")]
const _: () = assert!(size_of::<Comp>() <= 256);

impl Comp {
    fn new(kind: CompKind, runner: Callable, scope: Scope, target: Target, name: Rc<str>) -> Comp {
        Comp {
            kind,
            runner,
            scope,
            target,
            name,
            sources: Vec::new(),
            made: Made::default(),
            making: None,
            disposed: false,
            untracked: kind == CompKind::Root,
            recheck: false,
            state: MemoState::Pending,
            value: core::ptr::null_mut(),
            next: core::ptr::null_mut(),
            error: String::new(),
            refreshing: false,
            stale: false,
            same: false,
            settled: false,
            peek: false,
            hole_text: false,
            owner: None,
            choosing: false,
            first: None,
            rare: None,
        }
    }

    /// What few computations have (`Rare`), to read: a blank one's for a computation with none.
    fn rare(&self) -> &Rare {
        match &self.rare {
            Some(rare) => rare,
            None => &BLANK.0,
        }
    }

    /// The same to write, made if it has none: only for what is being set (a write of nothing to a
    /// computation with none would make one for nothing: such a write looks at `rare` first).
    fn rare_mut(&mut self) -> &mut Rare {
        self.rare.get_or_insert_with(Box::default)
    }
}

struct Loading {
    waiting: HashSet<u64>,
    revealed: bool,
    built: bool,
    range: Range,
    children: NodeId,
}

struct Errored {
    runner: Callable,
    nodes: Vec<Value>,
    owner: Option<u64>,
    scope: Scope,
    range: Range,
    failed: Option<String>,
    memos: Vec<u64>,
    inside: Option<u64>,
    fallback: Option<u64>,
}

struct Row {
    runner: u64,
    range: Range,
    comp: u64,
    /// Made by this settle, still in its own fragment.
    fresh: Option<NodeId>,
}

#[derive(Default)]
struct List {
    order: Vec<String>,
    rows: HashMap<String, Row>,
    indexes: HashMap<String, u64>,
    items: HashMap<String, Callable>,
}

/// A handler running, or waiting to run again.
struct Handler {
    runner: u64,
    calls: HashMap<String, u64>,
    writes: Vec<Write>,
    event: String,
    scope: Scope,
    owner: Option<u64>,
    /// An effect's apply: the effect, where what it starts goes.
    cleanups_of: Option<u64>,
    /// A timeout's box, let go of once it has run.
    release: Option<u64>,
    /// How many `Solid.update!`s it is inside now, whose reads of signals give its writes (D-094).
    own: u32,
    /// Its writes let go of, not applied (`handle_quietly`: a leave listener asked about a load).
    quiet: bool,
    /// An `on_submit!` hook's: the transition of the submission it runs for, which holds its
    /// optimistic writes (D-266).
    held_by: Option<u64>,
}

struct Probe {
    memos: Vec<u64>,
    calls: HashMap<String, u64>,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Current {
    Comp(u64),
    Handler(u64),
    Probe(u64),
}

/// A handler's writes, applied together once it is done.
enum Write {
    Signal(u64, Callable),
    Refresh(u64),
    Retry(u64),
    Effect(String, String),
    /// `Action.clear!`: the endpoint's key, and its submissions as the handler saw them.
    Cleared(String, submissions::Seen),
    Dropped(String, u64),
    Submit {
        method: String,
        url: String,
        /// The body's `content-type`: JSON, or a checked endpoint's form fields (D-249).
        content_type: String,
        body: String,
        input: String,
    },
    /// `create_optimistic!`'s write (D-054): held by the transition the handler's writes open.
    Optimistic(u64, Callable),
    /// `create_optimistic_store!`'s write (D-181), a store's guess: held by that transition too.
    Guess(u64, Callable),
    /// `Router.revalidate!` (D-054): the reads of a GET whose URL is one of these, read again.
    Revalidate(Vec<String>),
    /// `retry!` (D-054): a submission (its endpoint, its id or 0 for the latest) sent again.
    Retried(String, u64),
    /// `Router.navigate!` (D-040, D-138): once the handler is done.
    Navigate {
        to: String,
        replace: bool,
        scroll: bool,
    },
    /// `Leave.retry!`: a leave let go after all.
    LeaveRetry(u64, bool),
}

#[derive(Clone, Copy)]
enum Waiter {
    Comp(u64),
    Handler(u64),
}

/// A request's answer: on its way, in (`{"status":…,"body":…}`), or none (why).
#[derive(Clone)]
enum Answer {
    Pending,
    Ok(String),
    Failed(String),
}

struct Listener {
    /// The event's name, shared with the document's names (`Dom::name`).
    event: Rc<str>,
    kind: Heard,
    runner: u64,
    wanted: Option<String>,
    scope: Scope,
    owner: Option<u64>,
}

/// How a handler takes its event, as its attribute says it (`on`, `onp`, `onk`).
#[derive(Clone, Copy, PartialEq, Eq)]
enum Heard {
    /// `on:<event>`: given the event's value.
    On,
    /// `onp`: the same, and the event's default is prevented.
    Prevented,
    /// `onk` (`.keys`, `Html.on_keys`): given the key and the modifier keys held.
    Keys,
}

impl Heard {
    /// A handler attribute's kind, as the markup's JSON says it: read here, once.
    fn of(kind: &str) -> Heard {
        match kind {
            "onp" => Heard::Prevented,
            "onk" => Heard::Keys,
            _ => Heard::On,
        }
    }
}

impl Engine {
    /// A handler bound to `element`. An element's handlers are a list made for as many as it has
    /// (one, mostly: a list's first room would be for four, in every row of a table).
    fn listen(&mut self, element: NodeId, listener: Listener) {
        self.dom.name_node(element);
        match self.listeners.get_mut(&element) {
            Some(listeners) => listeners.push(listener),
            None => {
                self.listeners.insert(element, vec![listener]);
            }
        }
    }
}

/// A key's event as the phone sends it (D-142): the modifier keys (`<shift><ctrl><alt><meta>
/// <mod>`, each `1` or `0`), then the key, as `KeyboardEvent.key` names it, a tab and the key's
/// `code` (`KeyK`); or the key alone (the soft keyboard's Enter in a field).
#[derive(Clone, Debug, PartialEq)]
pub struct KeyPress {
    pub shift: bool,
    pub ctrl: bool,
    pub alt: bool,
    pub meta: bool,
    /// The fifth flag, Mod: Meta on macOS, Ctrl elsewhere (a browser says which it held; a phone
    /// sends its Ctrl).
    pub modifier: bool,
    pub key: String,
    pub code: String,
}

impl KeyPress {
    pub fn of(value: &str) -> KeyPress {
        let (head, code) = value.split_once('\t').unwrap_or((value, ""));
        let flags: Vec<char> = head.chars().take(5).collect();
        if head.len() > 5 && flags.len() == 5 && flags.iter().all(|flag| matches!(flag, '0' | '1'))
        {
            let on = |at: usize| flags[at] == '1';
            return KeyPress {
                shift: on(0),
                ctrl: on(1),
                alt: on(2),
                meta: on(3),
                modifier: on(4),
                key: head[5..].to_string(),
                code: code.to_string(),
            };
        }
        KeyPress {
            shift: false,
            ctrl: false,
            alt: false,
            meta: false,
            modifier: false,
            key: head.to_string(),
            code: code.to_string(),
        }
    }

    /// As `.keys` gives it to Roc (`keysOf`): the flags, Mod (Ctrl on a phone, as on Linux and
    /// Windows) last, then the key.
    pub fn keys(&self) -> String {
        let flag = |on: bool| if on { '1' } else { '0' };
        format!(
            "{}{}{}{}{}{}",
            flag(self.shift),
            flag(self.ctrl),
            flag(self.alt),
            flag(self.meta),
            flag(self.modifier),
            self.key
        )
    }

    /// Whether it is the key a handler is for (`Enter`, `Shift+Enter`, `Mod+K`), with exactly those
    /// modifier keys held: a letter or digit in either case, or the key in
    /// its place (`code`) where the layout types something else.
    pub fn matches(&self, wanted: &str) -> bool {
        let mut parts: Vec<&str> = wanted.split('+').collect();
        let key = if wanted.ends_with("++") || wanted == "+" {
            parts.retain(|part| !part.is_empty());
            "+"
        } else {
            parts.pop().unwrap_or("")
        };
        // Mod is held when the front end says so (its fifth flag), and is then Meta where Meta is what
        // is down (a browser on macOS), else Ctrl: Ctrl+K on a Mac isn't Mod+K.
        if parts.contains(&"Mod") && !self.modifier {
            return false;
        }
        let mod_key = if self.modifier && self.meta && !self.ctrl { "Meta" } else { "Ctrl" };
        let held: Vec<&str> =
            parts.iter().map(|name| if *name == "Mod" { mod_key } else { *name }).collect();
        let single = key.len() == 1 && key.chars().all(|c| c.is_ascii_alphanumeric());
        let same_key = if single {
            if self.key.len() == 1 && self.key.chars().all(|c| c.is_ascii_alphanumeric()) {
                self.key.eq_ignore_ascii_case(key)
            } else {
                let code = if key.chars().all(|c| c.is_ascii_digit()) {
                    format!("Digit{key}")
                } else {
                    format!("Key{}", key.to_ascii_uppercase())
                };
                self.code == code
            }
        } else {
            self.key == key
        };
        if !same_key {
            return false;
        }
        [("Shift", self.shift), ("Ctrl", self.ctrl), ("Alt", self.alt), ("Meta", self.meta)]
            .iter()
            .all(|(name, on)| {
                let own = match *name {
                    "Ctrl" => "Control",
                    other => other,
                };
                key == own || *on == held.contains(name)
            })
    }
}

/// An `on_frame!` handler (D-142, D-183): run each frame of the display while its owner lives,
/// once its component's markup is on the page. `component`: the component it was made in, whose
/// first element is named as the one that ran it.
struct FrameListener {
    runner: u64,
    scope: Scope,
    owner: Option<u64>,
    component: Option<u64>,
    shown: bool,
    last: Option<f64>,
}

/// A `<Document>`'s or `<Window>`'s handler (D-142): the events no element
/// stopped, after the page's own.
struct DocumentListener {
    event: String,
    kind: Heard,
    runner: u64,
    wanted: Option<String>,
    scope: Scope,
    owner: Option<u64>,
}

struct Timer {
    repeat: bool,
    scope: Scope,
    owner: Option<u64>,
}

/// Where a submission is: on its way, answered, or forgotten (`Action.clear!`, the latest
/// alone). Roc reads it as the tag of the same name (`Submitted.State`).
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum SubmissionState {
    Pending,
    Done,
    Cleared,
}

impl SubmissionState {
    /// As Roc's `Json` writes the tag (`Pending`), which `Submitted.Entry`'s `state` reads.
    pub fn name(self) -> &'static str {
        match self {
            SubmissionState::Pending => "Pending",
            SubmissionState::Done => "Done",
            SubmissionState::Cleared => "Cleared",
        }
    }
}

struct Submission {
    id: u64,
    state: SubmissionState,
    input: String,
    json: bool,
    status: u16,
    body: String,
    /// What was sent, for `retry!`.
    sent: Sent,
    /// A form nothing on the page reads, sent as the browser would post it (D-118), and the form it
    /// came from (emptied once it succeeds, D-122; its failure shown around it, D-121).
    plain: bool,
    form: Option<NodeId>,
    /// Whether its form was emptied once it succeeded (D-122): `Submission.emptied!`, so what a page
    /// keeps of the form's fields (packages/forms' `LiveForm`, `field!`) follows its inputs.
    emptied: bool,
    /// How many navigations were committed when it was sent: its redirect is followed only if none
    /// was since (D-138).
    navigations: u64,
}

/// What runs as each submission to an endpoint is sent (`Action.on_submit!`, D-266).
struct Hook {
    id: u64,
    url: String,
    runner: u64,
    scope: Scope,
    owner: u64,
}

#[derive(Clone, Default)]
struct Sent {
    method: String,
    /// Where it goes, when not its endpoint's path (a form's URL with fields in its query).
    url: Option<String>,
    headers: Vec<(String, String)>,
    body: String,
}

/// A handler's optimistic writes (`create_optimistic!`, D-054) and stores' guesses
/// (`create_optimistic_store!`, D-181), held until the submissions sent with them are done, or, with
/// none, until the flush is over.
#[derive(Default)]
struct Transition {
    pending: usize,
    sent: bool,
    signals: Vec<u64>,
    stores: Vec<u64>,
}

/// A signal's optimistic writes, each with its transition, and its value before them (`hold`).
/// While held, the signal shows the latest write; it is let go of once every transition that wrote
/// it is over (`end_transition`).
struct Held {
    base: Callable,
    writes: Vec<(Callable, u64)>,
}

#[derive(Default)]
struct Submissions {
    list: Vec<Submission>,
    cleared: bool,
}

/// What a request was made for: a computation's or handler's read, or a submission.
pub enum Asked {
    Read,
    Submission {
        key: String,
        id: u64,
    },
    /// A stylesheet a `<link rel="stylesheet">` names (the app's, a file since D-040).
    Sheet(String),
    /// A navigation's document (D-138: `nav::answered`).
    Navigation(u64),
    /// A page's document asked for in the background, by the page drawn without it (D-160:
    /// `nav::backgrounded`): its `<NoHydration>` parts, maybe its stylesheets.
    Document(String),
    /// What the app said on its channels, and asked of them (D-140: `live::sent`): the items, and
    /// the stream it named.
    LiveSend(Vec<(String, Option<u64>)>, Option<u64>),
    /// The platform's own (a phone's transfer ticket before a browser tab is opened to sign in
    /// through, D-144; the client id and a nonce before Google's own account sheet is shown,
    /// D-150): its answer goes back to it (`Platform::answered`).
    Platform,
    /// A `<Lazy>` part's code (D-254: `lazy_part`), which the platform loads: in when it answers.
    Part,
}

/// A linked stylesheet: on its way, in (its text), or not to be had.
#[derive(Clone)]
pub enum Sheet {
    Loading,
    Loaded(String),
    Failed,
}

/// A submission's result reading the page's reads again: how many are left, and the submission.
struct Revalidation {
    left: usize,
    /// What is done once the reads are in.
    then: Finish,
}

/// What a revalidation does once its reads are in (`revalidate`'s `done`).
#[derive(Clone)]
enum Finish {
    /// `Router.revalidate!`'s: nothing.
    Nothing,
    /// A submission's result: it is done, its form emptied (D-122).
    Result { key: String, entry: u64, status: u16, body: String },
    /// A submission whose answer was a redirect, followed (D-138): done with no result; a plain
    /// form's (D-118) leaves the list, its flash saying what happened.
    Redirected { key: String, entry: u64, plain: bool },
}

/// What happens later, after what is running now.
enum Task {
    Fallback(u64),
    ReleaseKept(u64),
    /// A handler whose answer is in, run again.
    Wake(u64),
    /// `Router.navigate!`, once the handler that called it is done (D-138).
    Navigate {
        to: String,
        replace: bool,
        scroll: bool,
    },
    /// `Leave.retry!`, likewise.
    LeaveRetry(u64, bool),
}

pub struct Engine {
    /// Which engine this is (one more for each made on this thread): a message for an engine taken
    /// out (`take`) names it.
    pub instance: u64,
    /// What the engine asks of the front end it runs under (`platform.rs`).
    pub platform: Rc<dyn Platform>,
    ids: u64,
    pub dom: Dom,
    /// What the app's server is: requests to a path go there (`http://10.0.2.2:8080`).
    pub origin: String,
    /// Where the app is (`Router.location!`): its path and query, as a navigation committed it.
    pub path: String,
    /// Navigation (D-138): the route table, the history, the document being committed.
    pub nav: crate::nav::Nav,
    /// The root's computation (`mount`).
    root: Option<u64>,
    /// Live updates (D-140): `listen!`'s streams, the channels and their stream.
    pub live: crate::live::Live,
    kept: HashMap<u64, Callable>,
    signals: HashMap<u64, Callable>,
    /// Each computation, boxed: the table holds a pointer, not the computation (a quarter of a
    /// kilobyte), so growing it moves little, and a table grown for many rows once keeps only
    /// pointers' room.
    comps: HashMap<u64, Box<Comp>>,
    /// The name of a computation that patches nothing by name (`Comp::name`), shared.
    unnamed: Rc<str>,
    /// What a markup hole's first run answered (`Comp::peek`), by the hole, until `build` takes it.
    peeked: HashMap<u64, Vec<Value>>,
    observers: HashMap<Source, Vec<u64>>,
    lists: HashMap<u64, List>,
    boundaries: HashMap<u64, Errored>,
    loadings: HashMap<u64, Loading>,
    handlers: HashMap<u64, Handler>,
    probes: HashMap<u64, Probe>,
    current: Option<Current>,
    dirty: BTreeSet<u64>,
    due: BTreeSet<u64>,
    tasks: VecDeque<Task>,
    waiters: HashMap<Wait, Vec<Waiter>>,
    requests: HashMap<u64, Answer>,
    asked: HashMap<u64, Asked>,
    readers: HashSet<u64>,
    listeners: HashMap<NodeId, Vec<Listener>>,
    /// What an `<input>` shows now (its `value` property), once it was typed in or patched.
    pub values: HashMap<NodeId, String>,
    /// What an element's computed `class` (`class={…}`) last was: a new one keeps the `class:name`s
    /// that are on beside it (`whole_class`).
    classes: HashMap<NodeId, String>,
    timers: HashMap<u64, Timer>,
    titles: HashMap<u64, (u64, String)>,
    title_seqs: u64,
    pub title: Option<String>,
    /// The `<Meta>`, `<Link>` and `<Style>` elements the page's holes say (D-054), by the
    /// computation that said each: its place (the first run's), its key and its markup; and whether
    /// they changed since a front end last showed them (`head_tags`).
    heads: HashMap<u64, (u64, String, String)>,
    head_seqs: u64,
    pub head_changed: bool,
    calling: Vec<(String, String)>,
    place: String,
    actions: HashMap<String, u32>,
    /// The paths of the app's endpoints that take a POST (the route table's, D-095), whose forms
    /// are sent whoever asks for their submissions.
    posts: Vec<String>,
    submissions: HashMap<String, Submissions>,
    /// The `on_submit!` hooks of the actions on the page (D-266), in the order they were made.
    submit_hooks: Vec<Hook>,
    /// The transitions each submission on its way holds open, by its id: kept though it is
    /// forgotten (`forget!`), until it is answered.
    holds: HashMap<u64, Vec<u64>>,
    revalidations: HashMap<u64, Revalidation>,
    /// The transition a handler's optimistic writes opened, open until the flush is over (a
    /// submission sent meanwhile joins it); the transitions not over; each held signal's writes.
    transition: Option<u64>,
    transitions: HashMap<u64, Transition>,
    held: HashMap<u64, Held>,
    /// Each optimistic store's guesses (D-181), by its signal: each write with the transition that
    /// holds it, in the order written, each let go of when its own transition ends.
    guesses: HashMap<u64, Vec<(Callable, u64)>>,
    /// The stylesheets `<link>`s name, by their `href`.
    sheets: HashMap<String, Sheet>,
    warned: HashSet<String>,
    /// Templates (D-084): each site's id, and each id's skeleton once it is here (`None` before,
    /// and for id 0, which says "no template").
    template_ids: HashMap<String, usize>,
    templates: Vec<Option<Rc<Template>>>,
    /// A request to send: made in a run, sent once the engine is let go of (`send_requests`).
    outbox: Vec<(u64, String, String, Vec<(String, String)>, String)>,
    /// Roc's transition directives by element (D-142), and whether any comes or goes with one.
    pub motions: HashMap<NodeId, Own>,
    animates: bool,
    /// Each element's name on the page (`key={…}`), for a glide between two lists.
    pub keys: HashMap<NodeId, String>,
    /// While a browser hydrates (claim mode): effects' applies wait until the page is the engine's
    /// (`hydrated`), as Solid's run in the flush after hydrating.
    pub holding_effects: bool,
    /// Whether a live text hole is made between `x` comments, as the server writes one: while a
    /// browser claims the server's page (whose comments its cursor reads). A render no server wrote
    /// (a mount, a phone, a part made once the page is up) makes the text alone:
    /// two nodes fewer a hole, a row's holes too (`marks_holes`).
    pub claiming: bool,
    /// Templates refused: rows are built node by node, as
    /// `element` builds them (`refuse_templates`).
    templates_refused: bool,
    /// How many runs computations and components made, how many of them (and of handlers') ended
    /// waiting, and how many runs a store's selections made (`memo_last`): engine.js's
    /// `stats`, which the tests read.
    pub counts: Counts,
    /// The levels made anew since a front end last asked, for having read the location once (D-040
    /// §4.3): each its name (its route file), which a browser tells its observer (`remade`).
    pub remade: Vec<String>,
    /// What an element's drag carries (`drag:data`: `[[type, value], …]` as JSON) and shows
    /// (`drag:image`: an element's id), by element: a browser puts them on its drag as it starts.
    /// An element with either starts drags.
    pub drags: HashMap<NodeId, Dragged>,
    /// Each `<img enhanced:src>` (D-125): which of what the server may write beside its markup
    /// (`ENHANCED`: its copies' `srcset`, the `sizes`, `width` and `height`) its markup doesn't write,
    /// as bits. Another photo takes them off (`photo_changed`); a page reached in place gets them from
    /// its document (`Engine::enhanced_of`, engine.js's `enhancedFrom`).
    pub enhanced: HashMap<NodeId, u8>,
    /// Elements whose transition in plays once this flush is on the screen.
    pub entering: Vec<NodeId>,
    /// Parts on their way out, by token.
    pub leaving: HashMap<u64, Leaving>,
    /// The ranges of the parts a walk for transitions passes over (a <Show>'s, a <For>'s, one
    /// leaving), by their start: their end.
    parts: HashMap<NodeId, NodeId>,
    /// While a leaving part is disposed: what is in it stays on the page, to go with it.
    keeping: bool,
    /// Whether this flush changed the page's structure (a row came, went or moved; a part switched;
    /// markup made anew): what glides is measured against the last render (D-031).
    moved: bool,
    /// The pages (routes' levels) this flush made in place of others: what is in them is new, not
    /// another page's moved (D-295, `motion::moved`).
    pages: Vec<Range>,
    frames: Vec<FrameListener>,
    documents: Vec<DocumentListener>,
    /// The button a `submit` being dispatched was sent by (the platform's `before` is told it).
    submitter: Option<NodeId>,
    /// The events the page's handlers take, each named once (`note_event`), and those named since a
    /// front end last asked (`new_events`): a browser listens for each on its document.
    events: HashSet<String>,
    pub new_events: Vec<String>,
    /// Elements given an `on:viewport`, `on:inview` or `on:passing` handler since a front end last
    /// asked (D-048, D-198), with which: a browser watches each (a phone's layout says them).
    pub new_views: Vec<(NodeId, Watch)>,
    /// Whether an element has watched where it is on the screen (`on:inview`, `on:passing`, D-198)
    /// since the engine started: a phone then tells every scroll view's scroll, which moves it.
    pub places_watched: bool,
    /// Elements given an `on:<event>.point` handler since a front end last asked, with the event.
    pub new_points: Vec<(NodeId, String)>,
    /// What a list emptied or replaced in one go left to let go of (`sweep_later`), and the idle call that
    /// sweeps it, once asked for.
    garbage: Garbage,
    garbage_call: Option<u64>,
    /// The document's `renders` when that garbage was left: once it has moved on, the page has
    /// shown the document without the garbage's nodes, and their ids may be used again as soon as
    /// they are let go of (`Dom::let_go_seen`).
    garbage_at: u64,
    /// A server's render (`server.rs`): what it notes beside the document. None elsewhere.
    #[cfg(feature = "render")]
    pub server: Option<Box<crate::server::Render>>,
}

local! {
    /// The thread's current engine (`with`), and its platform, kept beside it so that saying
    /// something (`log`) never borrows the engine.
    static ENGINE: RefCell<Option<Engine>> = RefCell::new(None);
}

local! {
    static PLATFORM: RefCell<Option<Rc<dyn Platform>>> = RefCell::new(None);
}

local! {
    static INSTANCES: core::cell::Cell<u64> = core::cell::Cell::new(0);
}

/// Runs `f` with the engine. Never call Roc, or anything that does, inside: a hosted function
/// borrows it too.
pub fn with<R>(f: impl FnOnce(&mut Engine) -> R) -> R {
    ENGINE.with(|engine| {
        let mut engine = engine.borrow_mut();
        match engine.as_mut() {
            Some(engine) => f(engine),
            None => crate::die("rocx: the engine isn't started"),
        }
    })
}

/// The current engine's platform, without borrowing the engine (`Engine::platform` inside `with`).
pub fn platform() -> Rc<dyn Platform> {
    match platform_now() {
        Some(platform) => platform,
        None => crate::die("rocx: the engine isn't started"),
    }
}

/// The current engine's platform, if there is an engine.
pub fn platform_now() -> Option<Rc<dyn Platform>> {
    PLATFORM.with(|platform| platform.borrow().clone())
}

/// Lets go of the engine (a dev client's new build replaces it): its timers and streams stopped,
/// and nothing of Roc's released, since what releases it is the last build's code.
pub fn reset() {
    let Some(engine) = take() else { return };
    for id in engine.timers.keys() {
        engine.platform.clear_timer(*id);
    }
    crate::live::stop_all(&engine.live, &*engine.platform);
}

pub fn started() -> bool {
    ENGINE.with(|engine| engine.borrow().is_some())
}

/// The thread's engine, taken out (a render that pauses, `stash`): `with` has none until one is put
/// back. Its timers, requests and streams stay its own: what comes back for it waits until it is.
pub fn take() -> Option<Engine> {
    let engine = ENGINE.with(|engine| engine.borrow_mut().take());
    PLATFORM.with(|platform| *platform.borrow_mut() = None);
    engine
}

/// `engine` made the thread's current one (a render that resumes, `unstash`); the one it replaces,
/// if any, is answered.
pub fn put(engine: Engine) -> Option<Engine> {
    let platform = engine.platform.clone();
    let before = ENGINE.with(|slot| slot.borrow_mut().replace(engine));
    PLATFORM.with(|slot| *slot.borrow_mut() = Some(platform));
    before
}

/// Whether the current engine is `instance` (a message for another waits, or is dropped).
pub fn is(instance: u64) -> bool {
    ENGINE.with(|engine| engine.borrow().as_ref().is_some_and(|engine| engine.instance == instance))
}

/// A new engine, the thread's current one: the app's server at `origin` (a path's requests go there;
/// "" in a browser, whose paths are the page's), the app at `path`, `platform` what it asks.
pub fn init(platform: Rc<dyn Platform>, origin: String, path: String) {
    let engine = new(platform, origin, path);
    let _ = put(engine);
}

/// A new engine, not yet any thread's (`put` makes it current).
pub fn new(platform: Rc<dyn Platform>, origin: String, path: String) -> Engine {
    let instance = INSTANCES.with(|count| {
        count.set(count.get() + 1);
        count.get()
    });
    let recording = platform.ops();
    Engine {
        instance,
        platform,
        ids: 0,
        dom: Dom::new(recording),
        origin,
        path,
        nav: crate::nav::Nav::default(),
        root: None,
        live: crate::live::Live::default(),
        kept: HashMap::default(),
        signals: HashMap::default(),
        comps: HashMap::default(),
        unnamed: Rc::from(""),
        peeked: HashMap::default(),
        observers: HashMap::default(),
        lists: HashMap::default(),
        boundaries: HashMap::default(),
        loadings: HashMap::default(),
        handlers: HashMap::default(),
        probes: HashMap::default(),
        current: None,
        dirty: BTreeSet::new(),
        due: BTreeSet::new(),
        tasks: VecDeque::new(),
        waiters: HashMap::default(),
        requests: HashMap::default(),
        asked: HashMap::default(),
        readers: HashSet::default(),
        listeners: HashMap::default(),
        values: HashMap::default(),
        classes: HashMap::default(),
        timers: HashMap::default(),
        titles: HashMap::default(),
        title_seqs: 0,
        title: None,
        calling: Vec::new(),
        place: String::new(),
        actions: HashMap::default(),
        posts: Vec::new(),
        submissions: HashMap::default(),
        submit_hooks: Vec::new(),
        holds: HashMap::default(),
        revalidations: HashMap::default(),
        transition: None,
        transitions: HashMap::default(),
        held: HashMap::default(),
        guesses: HashMap::default(),
        sheets: HashMap::default(),
        warned: HashSet::default(),
        template_ids: HashMap::default(),
        templates: vec![None],
        outbox: Vec::new(),
        motions: HashMap::default(),
        animates: false,
        keys: HashMap::default(),
        drags: HashMap::default(),
        enhanced: HashMap::default(),
        holding_effects: false,
        claiming: false,
        templates_refused: false,
        counts: Counts::default(),
        remade: Vec::new(),
        entering: Vec::new(),
        leaving: HashMap::default(),
        parts: HashMap::default(),
        keeping: false,
        moved: false,
        pages: Vec::new(),
        frames: Vec::new(),
        documents: Vec::new(),
        submitter: None,
        events: HashSet::default(),
        new_events: Vec::new(),
        new_views: Vec::new(),
        places_watched: false,
        new_points: Vec::new(),
        heads: HashMap::default(),
        head_seqs: 0,
        head_changed: false,
        garbage: Garbage::default(),
        garbage_call: None,
        garbage_at: 0,
        #[cfg(feature = "render")]
        server: None,
    }
}

impl Engine {
    /// A handler for `event` was bound: a front end that listens for events by name (a browser's
    /// document) is told of one it hasn't seen (`new_events`).
    pub fn note_event(&mut self, event: &str) {
        if !self.events.contains(event) {
            self.events.insert(event.to_string());
            self.new_events.push(event.to_string());
        }
    }

    fn id(&mut self) -> u64 {
        self.ids += 1;
        self.ids
    }

    pub(crate) fn next_id(&mut self) -> u64 {
        self.id()
    }

    /// A request of the host's own (a navigation's document, a stream's), sent once the engine is
    /// let go of; its answer goes where `asked` says (`answered`). Its id.
    pub fn ask(
        &mut self,
        asked: Asked,
        method: &str,
        url: String,
        headers: Vec<(String, String)>,
        body: String,
    ) -> u64 {
        let request = self.id();
        self.asked.insert(request, asked);
        self.outbox.push((request, method.to_string(), url, headers, body));
        request
    }

    /// Answers no read holds any more, let go of (a computation gone, a call it no longer makes, a
    /// handler done): a page's answers don't outlive it (D-138).
    fn forget_requests(&mut self, requests: &[u64]) {
        for request in requests {
            self.requests.remove(request);
        }
    }

    /// A handler done: taken out, its requests' answers let go of.
    fn end_handler(&mut self, id: u64) -> Option<Handler> {
        let handler = self.handlers.remove(&id)?;
        let requests: Vec<u64> = handler.calls.values().copied().collect();
        self.forget_requests(&requests);
        Some(handler)
    }

    /// How many answers the engine keeps now (the Mac runner's `where`).
    pub fn answers_kept(&self) -> usize {
        self.requests.len()
    }

    pub(crate) fn has_kept(&self, id: u64) -> bool {
        self.kept.contains_key(&id)
    }

    /// A path the app gives, as the phone asks for it (`under`): the server's.
    pub fn full_url(&self, url: &str) -> String {
        self.under(url)
    }

    /// Whether an element has a handler for `event` (a view to make tappable, D-138).
    /// The key of the row whose range opens with `start` (a `<!--row-->` comment), for an observer's
    /// row events.
    pub fn row_key(&self, start: NodeId) -> Option<String> {
        self.lists.values().find_map(|list| {
            list.rows.iter().find(|(_, row)| row.range.start == start).map(|(key, _)| key.clone())
        })
    }

    /// Which of an `<img enhanced:src>`'s server-written attributes (`ENHANCED`, as bits) its markup
    /// doesn't write: 0 for an element that isn't one (engine.js's `enhancedFrom`).
    pub fn enhanced_of(&self, node: NodeId) -> u8 {
        self.enhanced.get(&node).copied().unwrap_or(0)
    }

    /// How many boxes of Roc's it keeps (for the tests).
    pub fn kept_count(&self) -> usize {
        self.kept.len()
    }

    /// Each endpoint's submissions' states, by its URL (for the tests).
    pub fn submission_states(&self) -> Vec<(String, Vec<SubmissionState>)> {
        self.submissions
            .iter()
            .map(|(url, source)| {
                (url.clone(), source.list.iter().map(|entry| entry.state).collect())
            })
            .collect()
    }

    /// How many timers run (for the tests).
    pub fn timer_count(&self) -> usize {
        self.timers.len()
    }

    pub fn listens(&self, node: NodeId, event: &str) -> bool {
        self.listeners
            .get(&node)
            .is_some_and(|listeners| listeners.iter().any(|listener| &*listener.event == event))
            || (DRAG && event == "dragstart" && self.drags.contains_key(&node))
    }

    /// The stylesheets asked of the server so far (rocx-native's tests').
    #[doc(hidden)]
    pub fn sheets_asked(&self) -> Vec<String> {
        self.sheets.keys().cloned().collect()
    }

    /// Whether anything listens on the element at all (D-155: a phone keeps its view); one whose
    /// drag carries or shows something starts drags (`listens`).
    pub fn listens_any(&self, node: NodeId) -> bool {
        self.listeners.get(&node).is_some_and(|listeners| !listeners.is_empty())
            || self.drags.contains_key(&node)
    }

    fn comp(&mut self, id: u64) -> Option<&mut Comp> {
        self.comps.get_mut(&id).map(|comp| &mut **comp)
    }

    /// The running computation's run, if it is one that makes things.
    fn making(&mut self) -> Option<&mut Made> {
        match self.current {
            Some(Current::Comp(id)) => self.comps.get_mut(&id)?.making.as_deref_mut(),
            _ => None,
        }
    }

    /// A new computation, adopted by its owner's run (or its last run's).
    fn new_comp(
        &mut self,
        kind: CompKind,
        runner: Callable,
        owner: Option<u64>,
        scope: Scope,
        target: Target,
        name: &str,
    ) -> u64 {
        let id = self.id();
        // No name (most computations: a text hole, a part, a memo) is one shared empty text.
        let name = if name.is_empty() { self.unnamed.clone() } else { self.dom.name(name) };
        let mut comp = Comp::new(kind, runner, scope, target, name);
        comp.owner = owner;
        self.comps.insert(id, Box::new(comp));
        if let Some(owner) = owner
            && let Some(owner) = self.comps.get_mut(&owner)
        {
            match owner.making.as_mut() {
                Some(making) => making.children.push(id),
                None => owner.made.children.push(id),
            }
        }
        id
    }

    /// A read in the running computation: it runs again when what it read changes (`track`). A dev
    /// build says where a component's body reads one (`Html.read_at!`'s place), once a place, as
    /// Solid 2.0's dev build says it; `untrack!` silences it.
    fn track(&mut self, source: Source) {
        let Some(making) = self.making() else { return };
        if making.untracked > 0 {
            return;
        }
        if !making.sources.contains(&source) {
            // Room for one more, exactly, up to four (most runs read one source or two, and a list's
            // first room would be for four); past that it doubles, as a list does.
            if making.sources.len() == making.sources.capacity() && making.sources.len() < 4 {
                making.sources.reserve_exact(1);
            }
            making.sources.push(source);
        }
        let component = matches!(self.current, Some(Current::Comp(id)) if self.comps.get(&id).is_some_and(|comp| matches!(comp.kind, CompKind::Component | CompKind::Root)));
        if component && !self.place.is_empty() && !self.serving() {
            let place = self.place.clone();
            self.warn_once(
                &format!("read {place}"),
                &format!("rocx: {place} reads a value that changes (a signal, a memo or a prop) in a component's body, once, as the component runs: what it shows won't follow it. Read it where it is used (in markup, a memo, an effect's compute or a handler), or, if one read is what you want, say so: untrack!(|| …)"),
            );
        }
    }

    /// The running computation read or made something that changes (`touch`).
    pub fn touch(&mut self, read: bool) {
        if let Some(making) = self.making()
            && !(read && making.untracked > 0)
        {
            making.live = true;
        }
    }

    fn observe(&mut self, source: &Source, id: u64) {
        // The source copied (its key's text) only the first time something reads it.
        match self.observers.get_mut(source) {
            Some(list) => {
                if !list.contains(&id) {
                    list.push(id);
                }
            }
            None => {
                self.observers.insert(source.clone(), vec![id]);
            }
        }
    }

    fn unobserve(&mut self, source: &Source, id: u64) {
        // Found once: the last reader gone takes the entry with it.
        if let hashbrown::hash_map::EntryRef::Occupied(mut entry) = self.observers.entry_ref(source)
        {
            let list = entry.get_mut();
            list.retain(|&each| each != id);
            if list.is_empty() {
                entry.remove();
            }
        }
    }

    fn observers_of(&self, source: &Source) -> Vec<u64> {
        self.observers.get(source).cloned().unwrap_or_default()
    }

    fn schedule(&mut self, id: u64) {
        let Some(comp) = self.comps.get_mut(&id) else { return };
        if comp.disposed {
            return;
        }
        comp.recheck = false;
        self.dirty.insert(id);
    }

    fn schedule_observers(&mut self, source: &Source) {
        for id in self.observers_of(source) {
            self.schedule(id);
        }
    }

    fn keep(&mut self, callable: Callable) -> u64 {
        let id = self.id();
        self.kept.insert(id, callable);
        id
    }

    /// Lets go of a kept box.
    fn release_kept(&mut self, id: u64) {
        if let Some(callable) = self.kept.remove(&id) {
            roc::release(callable);
        }
    }

    /// The current handler's, if it is one: in a handler, applied when it is done; elsewhere, now.
    fn handler(&mut self) -> Option<&mut Handler> {
        match self.current {
            Some(Current::Handler(id)) => self.handlers.get_mut(&id),
            _ => None,
        }
    }

    /// Says something once (`warned`).
    /// A stylesheet a `<link>` names: asked of the server the first time (as a browser fetches
    /// one), its text once it is in.
    pub fn sheet(&mut self, href: &str) -> Sheet {
        if let Some(sheet) = self.sheets.get(href) {
            return sheet.clone();
        }
        self.sheets.insert(href.to_string(), Sheet::Loading);
        let request = self.id();
        self.asked.insert(request, Asked::Sheet(href.to_string()));
        let full = self.under(href);
        self.outbox.push((
            request,
            "GET".into(),
            full,
            vec![("accept".into(), "text/css".into())],
            String::new(),
        ));
        Sheet::Loading
    }

    pub fn warn_once(&mut self, key: &str, message: &str) {
        if self.warned.insert(key.to_string()) {
            log(Level::Warn, message);
        }
    }

    /// The scope the running computation or handler is in.
    fn current_scope(&self) -> Scope {
        match self.current {
            Some(Current::Comp(id)) => {
                self.comps.get(&id).map(|comp| comp.scope.clone()).unwrap_or_default()
            }
            Some(Current::Handler(id)) => {
                self.handlers.get(&id).map(|handler| handler.scope.clone()).unwrap_or_default()
            }
            _ => Scope::default(),
        }
    }

    /// Whether what runs now is inside a `<NoHydration>` (a server's render).
    #[cfg_attr(not(feature = "render"), allow(dead_code))]
    pub(crate) fn current_region(&self) -> bool {
        match self.current {
            Some(Current::Comp(id)) => self.comps.get(&id).is_some_and(|comp| comp.scope.region),
            _ => false,
        }
    }

    /// Whether this engine renders for a server (`server.rs`).
    #[inline]
    pub(crate) fn serving(&self) -> bool {
        #[cfg(feature = "render")]
        return self.server.is_some();
        #[cfg(not(feature = "render"))]
        false
    }

    /// Whether a live text hole is made between `x` comments (`claiming`): what the server writes,
    /// in a server's render, in the browser's build rendering as the server would (`render_regions`),
    /// and while a browser claims the server's page.
    pub(crate) fn marks_holes(&self) -> bool {
        self.claiming || self.serving() || REGIONS.with(|on| on.get())
    }

    /// In a server's render, whether what is made in `scope` is not to run: the render stopped, or
    /// an `<Errored>` around it failed (what is after the failure inside the boundary never
    /// runs).
    pub(crate) fn halted(&self, scope: &Scope) -> bool {
        #[cfg(feature = "render")]
        {
            let Some(render) = self.server.as_deref() else { return false };
            if render.stopped.is_some() {
                return true;
            }
            let mut at = scope.errored;
            while let Some(boundary) = at {
                let Some(errored) = self.boundaries.get(&boundary) else { return false };
                if errored.failed.is_some() {
                    return true;
                }
                at = errored.scope.errored;
            }
            false
        }
        #[cfg(not(feature = "render"))]
        {
            let _ = scope;
            false
        }
    }

    /// What runs now belongs to (`owner()`): a computation, itself; a handler, the one that made it.
    fn owner(&self) -> Option<u64> {
        match self.current {
            Some(Current::Comp(id))
                if self.comps.get(&id).is_some_and(|comp| comp.making.is_some()) =>
            {
                Some(id)
            }
            Some(Current::Handler(id)) => self.handlers.get(&id).and_then(|handler| handler.owner),
            _ => None,
        }
    }

    /// Where a cleanup made now goes (`cleanupsOf`): the running computation's run, or an effect's
    /// apply. False with neither.
    fn push_cleanup(&mut self, cleanup: Cleanup) -> Result<(), Cleanup> {
        match self.current {
            Some(Current::Comp(id)) => {
                match self.comps.get_mut(&id).and_then(|comp| comp.making.as_mut()) {
                    Some(making) => {
                        making.cleanups.push(cleanup);
                        Ok(())
                    }
                    None => Err(cleanup),
                }
            }
            Some(Current::Handler(id)) => {
                match self.handlers.get(&id).and_then(|handler| handler.cleanups_of) {
                    Some(effect) => match self.comps.get_mut(&effect) {
                        Some(effect) => {
                            effect.rare_mut().cleanups.push(cleanup);
                            Ok(())
                        }
                        None => Err(cleanup),
                    },
                    None => Err(cleanup),
                }
            }
            _ => Err(cleanup),
        }
    }

    /// A URL the app gives, as the phone asks for it: a path is the server's.
    fn under(&self, url: &str) -> String {
        if url.starts_with('/') && !url.starts_with("//") {
            format!("{}{url}", self.origin.trim_end_matches('/'))
        } else {
            url.to_string()
        }
    }

    fn submissions_changed(&mut self, key: &str) {
        self.schedule_observers(&Source::Submission(key.to_string()));
    }
}

// ---- Running ----

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Outcome {
    Ok,
    Pending,
    Failed,
}

/// Runs a computation (`run`). A complete run replaces what the last one made; one that waits or
/// fails keeps it. The last complete run's cleanups run first.
pub fn run(id: u64) -> Option<Outcome> {
    let (recheck, kind, runner) = with(|engine| {
        let comp = engine.comps.get(&id)?;
        // A server's render: nothing runs once it stopped, or inside an <Errored> that failed.
        if comp.disposed || engine.halted(&comp.scope) {
            return None;
        }
        let comp = engine.comp(id)?;
        Some((core::mem::take(&mut comp.recheck), comp.kind, comp.runner))
    })?;
    if recheck && !answers_changed(id) {
        return None;
    }
    with(|engine| engine.counts.runs += 1);
    let cleanups = with(|engine| {
        engine.comp(id).map(|comp| core::mem::take(&mut comp.made.cleanups)).unwrap_or_default()
    });
    clean_up(cleanups);
    let previous = with(|engine| {
        let comp = engine.comp(id)?;
        // A run again reads what it read, mostly: room for as many sources, exactly.
        let mut making = Box::<Made>::default();
        making.sources.reserve_exact(comp.sources.len());
        comp.making = Some(making);
        if let Some(rare) = &mut comp.rare {
            rare.used.clear();
        }
        Some(engine.current.replace(Current::Comp(id)))
    })?;
    // A phone's and a browser's root is the app's mount; a server's, its page's box (`mount_page`).
    let result =
        if kind == CompKind::Root && runner.is_null() { roc::mount() } else { roc::run(runner) };
    let serving = with(|engine| {
        engine.current = previous;
        engine.serving()
    });
    // A run that waits or fails: its frame, reclaimed once what it made is let go of (a crash's
    // isn't, as the browser's isn't).
    let mut unwound = None;
    let (outcome, out, failure) = match result {
        Ok(out) => (Outcome::Ok, Some(out), None),
        Err((Abort::Wait(wait), frame)) => {
            with(|engine| {
                engine.counts.aborts += 1;
                engine.waiters.entry(wait).or_default().push(Waiter::Comp(id))
            });
            unwound = Some(frame);
            (Outcome::Pending, None, None)
        }
        Err((Abort::Failed(why, memo), frame)) => {
            unwound = Some(frame);
            (Outcome::Failed, None, Some((why, memo, Fault::Error)))
        }
        // A server's render ends at a crash (a 500).
        Err((Abort::Crash(why), _)) if serving => {
            with(|engine| stop_render(engine, why, true));
            (Outcome::Failed, None, None)
        }
        Err((Abort::Crash(why), _)) => {
            log(Level::Error, &format!("rocx native: Roc crashed: {why}"));
            faulted(Fault::Crash, &why);
            (Outcome::Failed, None, Some((format!("crashed: {why}"), None, Fault::Crash)))
        }
    };
    // What it reads now is what it depends on, whatever the outcome; an untracked run depends on
    // nothing (a read that waits runs it again). A server's render tracks nothing: nothing runs again.
    with(|engine| {
        if serving {
            return;
        }
        let Some(comp) = engine.comps.get_mut(&id) else { return };
        let old = core::mem::take(&mut comp.sources);
        // What it read, moved rather than copied: what was read still makes the run live (`inert`).
        let read = comp.making.as_mut().map(|making| {
            making.live |= !making.sources.is_empty();
            core::mem::take(&mut making.sources)
        });
        let sources = if comp.untracked { Vec::new() } else { read.unwrap_or_default() };
        // Only what changed is unobserved or observed (a run again reads what it read, mostly); past a
        // few sources, all of them, rather than compare each with each.
        let few = old.len() <= 8 && sources.len() <= 8;
        for source in &old {
            if !few || !sources.contains(source) {
                engine.unobserve(source, id);
            }
        }
        for source in &sources {
            if !few || !old.contains(source) {
                engine.observe(source, id);
            }
        }
        if let Some(comp) = engine.comps.get_mut(&id) {
            comp.sources = sources;
        }
    });
    if outcome == Outcome::Ok {
        settle(id, out.unwrap_or_default());
        let old = with(|engine| {
            let comp = engine.comp(id)?;
            let making = comp.making.take().unwrap_or_default();
            let old = core::mem::replace(&mut comp.made, *making);
            // What only one that asks has (`Rare`): its `is_pending!` answers, and the requests
            // this run didn't make again, forgotten.
            let mut dropped = Vec::new();
            if !comp.made.queries.is_empty() || !comp.rare().queries.is_empty() {
                comp.rare_mut().queries = comp.made.queries.clone();
            }
            if let Some(rare) = &mut comp.rare
                && !rare.calls.is_empty()
            {
                let used = core::mem::take(&mut rare.used);
                dropped.extend(
                    rare.calls
                        .iter()
                        .filter(|(key, _)| !used.contains(*key))
                        .map(|(_, &request)| request),
                );
                rare.calls.retain(|key, _| used.contains(key));
            }
            engine.forget_requests(&dropped);
            Some(old)
        });
        if let Some(old) = old {
            drop_made(old);
        }
        loading_done(id);
    } else {
        let making = with(|engine| {
            let comp = engine.comp(id)?;
            let making = comp.making.take();
            if comp.kind == CompKind::Memo {
                let next = core::mem::replace(&mut comp.next, core::ptr::null_mut());
                roc::release(next);
            }
            making
        });
        if let Some(making) = making {
            drop_made(*making);
        }
        if let Some(frame) = unwound {
            frame.reclaim();
        }
        if outcome == Outcome::Pending {
            if kind == CompKind::Root && !with(crate::nav::waited_outside_markup) {
                log(
                    Level::Error,
                    "rocx: a component read a value that isn't in yet outside its markup: read it in a hole ({…}), which waits",
                );
            }
            if kind != CompKind::Reaction {
                loading_wait(id);
            }
        } else if let Some((why, memo, fault)) = failure {
            failed(id, why, memo, fault);
        }
    }
    if kind == CompKind::Memo {
        with(|engine| {
            if let Some(comp) = engine.comp(id) {
                comp.refreshing = outcome == Outcome::Pending
                    && !comp.value.is_null()
                    && comp.state != MemoState::Failed;
            }
        });
        restale(id);
        if outcome != Outcome::Pending {
            recheck_readers(id);
        }
    }
    if outcome != Outcome::Pending {
        revalidated(id);
    }
    Some(outcome)
}

/// Whether a memo, or one it reads, has a value and waits for a new one (`restale`).
fn restale(id: u64) {
    let changed = with(|engine| {
        let comp = engine.comps.get(&id)?;
        if comp.disposed {
            return None;
        }
        let mut stale = comp.refreshing;
        if comp.state != MemoState::Failed {
            for source in &comp.sources {
                if let Source::Memo(memo) = source
                    && engine.comps.get(memo).is_some_and(|memo| memo.stale)
                {
                    stale = true;
                }
            }
        }
        let comp = engine.comps.get_mut(&id)?;
        if stale == comp.stale {
            return None;
        }
        comp.stale = stale;
        Some(
            engine
                .observers_of(&Source::Memo(id))
                .into_iter()
                .filter(|observer| {
                    engine.comps.get(observer).is_some_and(|comp| comp.kind == CompKind::Memo)
                })
                .collect::<Vec<_>>(),
        )
    });
    if let Some(memos) = changed {
        recheck_readers(id);
        for memo in memos {
            restale(memo);
        }
    }
}

/// The computations whose `is_pending!` read the memo, rechecked in the flush.
fn recheck_readers(memo: u64) {
    with(|engine| {
        for reader in engine.observers_of(&Source::Pending(memo)) {
            if engine.dirty.contains(&reader) {
                continue;
            }
            let Some(comp) = engine.comps.get_mut(&reader) else { continue };
            if comp.disposed {
                continue;
            }
            comp.recheck = true;
            engine.dirty.insert(reader);
        }
    });
}

fn pending(memos: &[u64]) -> bool {
    with(|engine| memos.iter().any(|memo| engine.comps.get(memo).is_some_and(|memo| memo.stale)))
}

/// Whether an `is_pending!` the computation's last run called answers otherwise now.
fn answers_changed(id: u64) -> bool {
    let queries = with(|engine| {
        engine
            .comps
            .get(&id)
            .map(|comp| {
                comp.rare()
                    .queries
                    .iter()
                    .map(|query| {
                        (engine.kept.get(&query.probe).copied(), query.memos.clone(), query.answer)
                    })
                    .collect::<Vec<_>>()
            })
            .unwrap_or_default()
    });
    for (probe_box, memos, answer) in queries {
        let Some(probe_box) = probe_box else { return true };
        let now = probe(probe_box);
        if pending(&now) != answer || now != memos {
            return true;
        }
    }
    false
}

/// Runs an accessor once, its reads untracked: the memos it reads, in order (`probe`).
pub fn probe(callable: Callable) -> Vec<u64> {
    let (id, previous) = with(|engine| {
        let id = engine.id();
        engine.probes.insert(id, Probe { memos: Vec::new(), calls: HashMap::default() });
        (id, engine.current.replace(Current::Probe(id)))
    });
    let result = roc::run(callable);
    match result {
        Err((Abort::Crash(why), _)) => {
            log(Level::Error, &format!("rocx native: Roc crashed in a probe: {why}"));
            faulted(Fault::Crash, &why);
        }
        Err((_, frame)) => frame.reclaim(),
        Ok(_) => {}
    }
    with(|engine| {
        engine.current = previous;
        engine.probes.remove(&id).map(|probe| probe.memos).unwrap_or_default()
    })
}

/// A server's render stops (`server::Stop`): a crash, or a failure nothing caught.
fn stop_render(engine: &mut Engine, why: String, crashed: bool) {
    #[cfg(feature = "render")]
    if crashed {
        crate::server::stop_crashed(engine, why)
    } else {
        crate::server::stop_failed(engine, why)
    }
    #[cfg(not(feature = "render"))]
    let _ = (engine, why, crashed);
}

/// A complete run's answer, applied: the node patched, or the memo's value set (`settle`).
fn settle(id: u64, out: String) {
    let Some((kind, target, name)) = with(|engine| {
        engine.comps.get(&id).map(|comp| (comp.kind, comp.target, comp.name.clone()))
    }) else {
        return;
    };
    match kind {
        CompKind::Memo => {
            let waiters = with(|engine| {
                let comp = engine.comp(id)?;
                // A store's selection whose part is the one it had, an answer it had (D-053), keeps
                // quiet: its readers aren't told. It keeps the newest value all the same.
                let quiet = comp.same && comp.state == MemoState::Ok && !comp.value.is_null();
                comp.same = false;
                let old = core::mem::replace(&mut comp.value, core::ptr::null_mut());
                roc::release(old);
                comp.value = core::mem::replace(&mut comp.next, core::ptr::null_mut());
                comp.state = MemoState::Ok;
                if !quiet {
                    engine.schedule_observers(&Source::Memo(id));
                }
                engine.waiters.remove(&Wait::Memo(id))
            });
            wake(waiters.unwrap_or_default());
        }
        CompKind::Selector => {
            // Only the readers of the key it had and of the key it has run again.
            let waiters = with(|engine| {
                let comp = engine.comp(id)?;
                let was = comp.rare_mut().holds.replace(out.clone());
                if let Some(was) = was
                    && was != out
                {
                    engine.schedule_observers(&Source::Selector(id, was));
                    engine.schedule_observers(&Source::Selector(id, out));
                }
                engine.waiters.remove(&Wait::Memo(id))
            });
            wake(waiters.unwrap_or_default());
        }
        CompKind::Reaction => {
            let render = with(|engine| {
                let comp = engine.comp(id)?;
                let rare = comp.rare_mut();
                rare.apply = out.trim_matches('"').parse().unwrap_or(0);
                rare.failure = None;
                let render = rare.render;
                if render {
                    engine.due.remove(&id);
                } else {
                    engine.due.insert(id);
                }
                Some(render)
            });
            if render == Some(true) {
                apply_reaction(id);
            }
        }
        CompKind::Show => settle_show(id, out),
        CompKind::For => {
            let entries = json::parse(&out).and_then(Value::into_array).unwrap_or_default();
            settle_for(id, entries)
        }
        // D-142: a computed transition, or key; what a drag carries or shows.
        CompKind::Motion | CompKind::Key | CompKind::Drag => {
            let Target::Node(node) = target else { return };
            let value = json::parse(&out).unwrap_or(Value::Null);
            if kind == CompKind::Drag {
                with(|engine| set_drag(engine, node, &name, value.as_str().unwrap_or("")));
            } else if kind == CompKind::Key {
                with(|engine| {
                    engine.dom.name_node(node);
                    engine.keys.insert(node, value.as_str().unwrap_or("").to_string())
                });
            } else {
                let spec = value.as_str().and_then(json::parse).unwrap_or(value);
                set_transition(node, &name, &spec);
            }
        }
        CompKind::Text
        | CompKind::Attr
        | CompKind::Optional
        | CompKind::Style
        | CompKind::Flag
        | CompKind::Class => {
            let Target::Node(node) = target else { return };
            let value = json::parse(&out).unwrap_or(Value::Null);
            with(|engine| {
                // A server writes what JS's `String(value)` and truthiness make of any value; the
                // engine elsewhere takes a string and a bool.
                #[cfg(feature = "render")]
                if engine.serving() {
                    let value = match kind {
                        CompKind::Flag | CompKind::Class => {
                            Value::Bool(crate::server::truthy(&value))
                        }
                        _ => Value::String(crate::server::shown(&out, &value).into()),
                    };
                    return patch(engine, kind, node, &name, &value);
                }
                patch(engine, kind, node, &name, &value)
            });
        }
        CompKind::Html | CompKind::Root => {
            let parsed = json::parse(&out).unwrap_or(Value::Null);
            // D-070's hole answers text alone as a JSON string, as a text hole's run answers.
            let nodes = match parsed {
                Value::Array(nodes) => nodes,
                Value::String(text) => vec![Value::text_node(text)],
                other => vec![other],
            };
            // A markup hole's first run, its place not known yet: what it answered is `build`'s to
            // take (not copied for it).
            match with(|engine| engine.comp(id).map(|comp| comp.peek)) {
                Some(false) => {}
                Some(true) => {
                    with(|engine| engine.peeked.insert(id, nodes));
                    return;
                }
                None => return,
            }
            // D-070's hole while it shows text alone: its text patched; markup now, its text's place a
            // range from here on.
            let target = match target {
                Target::Node(text)
                    if with(|engine| engine.comps.get(&id).is_some_and(|comp| comp.hole_text)) =>
                {
                    if let Some(value) = lone_text(&nodes) {
                        with(|engine| {
                            if engine.dom.text_of(text) != value {
                                engine.dom.set_text(text, &value);
                            }
                        });
                        return;
                    }
                    with(|engine| {
                        let (kept, label) = engine
                            .comps
                            .get(&id)
                            .map(|comp| (comp.rare().text_range, comp.scope.label("html")))
                            .unwrap_or((None, ""));
                        // Its text's `x` range, a markup hole's from now on (`html`).
                        let range = match kept {
                            Some(range) => {
                                engine.dom.relabel(range, label);
                                range
                            }
                            None => engine.dom.wrap_in_range(text, label),
                        };
                        if let Some(made) = engine.comp(id) {
                            made.target = Target::Range(range);
                            made.hole_text = false;
                            if let Some(rare) = &mut made.rare {
                                rare.text_range = None;
                            }
                        }
                        Target::Range(range)
                    })
                }
                other => other,
            };
            let Target::Range(range) = target else { return };
            // Markup made anew moves what is around it: what glides, measured (D-031).
            with(|engine| engine.moved = true);
            let scope = with(|engine| {
                engine.comps.get(&id).map(|comp| comp.scope.clone()).unwrap_or_default()
            });
            // One node (a row's, mostly) goes in as it is; more, through a fragment.
            let fragment = match nodes.as_slice() {
                [only] => build(only, Some(id), &scope),
                _ => {
                    let fragment = with(|engine| engine.dom.fragment());
                    for node in &nodes {
                        let built = build(node, Some(id), &scope);
                        with(|engine| engine.dom.append(fragment, built));
                    }
                    fragment
                }
            };
            with(|engine| {
                // What it showed goes for good: what made it goes once this run is settled (`run`).
                replace_freeing(engine, range, fragment);
                // A browser's observer is told a markup hole was made anew: one
                // on the page (a row made in its own fragment isn't, and is told as a row).
                if engine.dom.recording && engine.dom.connected(range.start) {
                    engine.dom.remade_op(range.start);
                }
            });
        }
        _ => {}
    }
}

/// What D-070's hole shows, when it is text alone (one text node's JSON): that text.
fn lone_text(nodes: &[Value]) -> Option<String> {
    match nodes {
        [only] if only.get("t").and_then(Value::as_str) == Some("s") => {
            Some(only.get("v").and_then(Value::as_str).unwrap_or("").to_string())
        }
        _ => None,
    }
}

/// A node's text, attribute, flag, class or style, set when it differs.
fn patch(engine: &mut Engine, kind: CompKind, node: NodeId, name: &str, value: &Value) {
    let text = value.as_str().unwrap_or("").to_string();
    let on = value.as_bool().unwrap_or(false);
    match kind {
        CompKind::Text => {
            if engine.dom.text_of(node) != text {
                engine.dom.set_text(node, &text);
            }
        }
        // A computed `class`: its part, in the markup's order (`Dom::set_class_part`); or, on an element
        // with no order kept, the `class:name`s that are on beside it stay.
        CompKind::Attr | CompKind::Optional
            if name == "class" && engine.dom.set_class_part(node, &text) => {}
        CompKind::Attr | CompKind::Optional if name == "class" => {
            engine.dom.name_node(node);
            let old = engine.classes.insert(node, text.clone()).unwrap_or_default();
            let now = engine.dom.attr(node, "class");
            let whole = whole_class(now.unwrap_or(""), &old, &text);
            if whole.is_empty() && kind == CompKind::Optional {
                if now.is_some() {
                    engine.dom.remove_attr(node, "class");
                }
            } else if now != Some(whole.as_str()) {
                engine.dom.set_attr(node, "class", &whole);
            }
        }
        CompKind::Attr => {
            if name == "style" {
                engine.dom.set_style_part(node, &text);
            }
            if name == "value" {
                // What a field shows is its property once someone has typed in it.
                let now = engine
                    .values
                    .get(&node)
                    .cloned()
                    .or_else(|| engine.dom.attr(node, "value").map(str::to_string));
                if now.as_deref() != Some(text.as_str()) {
                    engine.dom.set_attr(node, name, &text);
                    engine.dom.name_node(node);
                    engine.values.insert(node, text);
                }
            } else if engine.dom.attr(node, name) != Some(text.as_str()) {
                photo_changed(engine, node, name);
                engine.dom.set_attr(node, name, &text);
            }
        }
        CompKind::Optional => {
            if name == "style" {
                engine.dom.set_style_part(node, &text);
            }
            if engine.dom.attr(node, name) != Some(text.as_str()) {
                photo_changed(engine, node, name);
            }
            if text.is_empty() {
                engine.dom.remove_attr(node, name);
            } else {
                engine.dom.set_attr(node, name, &text);
            }
        }
        CompKind::Style => engine.dom.set_style(node, name, &text),
        CompKind::Class => engine.dom.toggle_class(node, name, on),
        CompKind::Flag => {
            // The app says whether it is checked: a tap's state gives way.
            if name == "checked" {
                engine.values.remove(&node);
            }
            if on {
                engine.dom.set_attr(node, name, "");
            } else {
                engine.dom.remove_attr(node, name);
            }
        }
        _ => {}
    }
}

/// An element's `class` when its computed one becomes `new` (it was `old`): `new`'s names, then the
/// ones it has now that weren't `old`'s (`class:name`s that are on, static ones), as they are.
fn whole_class(now: &str, old: &str, new: &str) -> String {
    let mut names: Vec<&str> = new.split_whitespace().collect();
    for name in now.split_whitespace() {
        if !old.split_whitespace().any(|was| was == name) && !names.contains(&name) {
            names.push(name);
        }
    }
    names.join(" ")
}

/// What failed in a computation: a memo fails, an effect with an error handler is told, anything
/// else shows the nearest <Errored> (`failed`), and is the platform's to report (`faulted`): a
/// crash already was, as it happened.
fn failed(id: u64, why: String, memo: Option<u64>, fault: Fault) {
    loading_done(id);
    let (kind, errored, on_error) = match with(|engine| {
        engine.comps.get(&id).map(|comp| (comp.kind, comp.scope.errored, comp.rare().on_error))
    }) {
        Some(found) => found,
        None => return,
    };
    if kind == CompKind::Memo {
        let waiters = with(|engine| {
            let comp = engine.comp(id)?;
            comp.state = MemoState::Failed;
            comp.error = why.clone();
            engine.schedule_observers(&Source::Memo(id));
            engine.waiters.remove(&Wait::Memo(id))
        });
        wake(waiters.unwrap_or_default());
        return;
    }
    if kind == CompKind::Reaction && on_error != 0 {
        with(|engine| {
            if let Some(comp) = engine.comp(id) {
                comp.rare_mut().failure = Some(why.clone());
            }
            engine.due.insert(id);
        });
        return;
    }
    let memo = if kind == CompKind::Memo { Some(id) } else { memo };
    if fault == Fault::Error {
        faulted(Fault::Error, &why);
    }
    match errored {
        Some(boundary) => errored_fail(boundary, why, memo),
        // A server's render: a failure nothing catches is the page's (a 500).
        None if with(|engine| engine.serving()) => with(|engine| stop_render(engine, why, false)),
        None => log(Level::Error, &format!("rocx: {why} (no <Errored> around it)")),
    }
}

/// Tells the platform what went wrong that the app didn't handle (`Platform::fault`), once it is
/// on the log; a server's render says it with its answer instead.
fn faulted(fault: Fault, why: &str) {
    if with(|engine| engine.serving()) {
        return;
    }
    if let Some(platform) = platform_now() {
        platform.fault(fault, why);
    }
}

/// Lets go of what a run made (`drop`): its computations stop (the last made first), its cleanups
/// run (the last first), and its boxes and signals are released.
fn drop_made(made: Made) {
    let mut garbage = Garbage::default();
    retire_made(made, &mut garbage);
    sweep(garbage);
}

/// What disposing leaves to let go of (`sweep`): computations stopped for good (their sources still
/// observed, their boxes and values still held), boxes, signals, rows' items, and trees of nodes the
/// page was told are gone that the document still holds. A part going, or a row, is swept at once
/// (`dispose`); a list of many rows emptied or replaced in one go leaves its rows' for the next idle
/// moment (`Engine::garbage`, `sweep_later`), so a click that clears a thousand rows does only
/// what can't wait.
#[derive(Default)]
pub struct Garbage {
    comps: Vec<u64>,
    kept: Vec<u64>,
    signals: Vec<u64>,
    items: Vec<Callable>,
    nodes: Vec<NodeId>,
}

impl Garbage {
    fn is_empty(&self) -> bool {
        self.comps.is_empty()
            && self.kept.is_empty()
            && self.signals.is_empty()
            && self.items.is_empty()
            && self.nodes.is_empty()
    }
}

pub fn dispose(id: u64) {
    let mut garbage = Garbage::default();
    retire(id, &mut garbage);
    sweep(garbage);
}

/// The half of disposing that can't wait (`dispose`): it never runs again, nothing waits for it
/// (requests, a <Loading>, a revalidation, the flush), its effect's cleanups and its cleanups run,
/// its timers stop, and what it made and shows is retired too, the last made first. What is left to
/// let go of goes in `garbage`.
fn retire(id: u64, garbage: &mut Garbage) {
    let found = with(|engine| {
        let comp = engine.comp(id)?;
        if comp.disposed {
            return None;
        }
        comp.disposed = true;
        let kind = comp.kind;
        let made = core::mem::take(&mut comp.made);
        let loading = comp.scope.loading.is_some();
        // What only some have (`Rare`), looked at here once rather than looked up again below (a
        // list of a thousand rows cleared retires four thousand).
        let (mut cleanups, mut part, mut list, mut revalidating) = (Vec::new(), None, None, false);
        let mut requests = Vec::new();
        if let Some(rare) = &mut comp.rare {
            if kind == CompKind::Reaction {
                cleanups = core::mem::take(&mut rare.cleanups);
            }
            part = rare.part.take();
            list = rare.list;
            revalidating = !rare.revalidating.is_empty();
            requests.extend(rare.calls.drain().map(|(_, request)| request));
        }
        engine.forget_requests(&requests);
        if !engine.readers.is_empty() {
            engine.readers.remove(&id);
        }
        if !engine.due.is_empty() {
            engine.due.remove(&id);
        }
        if !engine.dirty.is_empty() {
            engine.dirty.remove(&id);
        }
        Some((kind, cleanups, made, part, list, revalidating, loading))
    });
    let Some((kind, cleanups, made, part, list, revalidating, loading)) = found else { return };
    garbage.comps.push(id);
    if revalidating {
        revalidated(id);
    }
    if loading {
        loading_done(id);
    }
    if kind == CompKind::Reaction {
        clean_up(cleanups);
    }
    retire_made(made, garbage);
    if let Some(part) = part {
        retire(part, garbage);
    }
    if let Some(list) = list {
        retire_list(list, garbage);
    }
}

/// What a run made, retired (`retire`): its computations (the last made first), its cleanups run,
/// its timers stopped; its boxes and signals left in `garbage`.
fn retire_made(made: Made, garbage: &mut Garbage) {
    for child in made.children.iter().rev() {
        retire(*child, garbage);
    }
    if !made.cleanups.is_empty() {
        clean_up(made.cleanups);
    }
    if !made.kept.is_empty() {
        with(|engine| {
            if !engine.timers.is_empty() {
                for &id in &made.kept {
                    stop_timer(engine, id);
                }
            }
        });
        garbage.kept.extend(made.kept);
    }
    garbage.signals.extend(made.signals);
}

/// Lets go of what retiring left (`retire`): each computation unobserved and forgotten, with its own
/// boxes; the boxes, signals and items; the trees of nodes, forgotten.
fn sweep(garbage: Garbage) {
    sweep_nodes(garbage, false)
}

/// The same; `seen`: the page has shown the document since the garbage's nodes were taken off it
/// (garbage left for later, `sweep_kept`), so their ids are free at once.
fn sweep_nodes(garbage: Garbage, seen: bool) {
    if garbage.is_empty() {
        return;
    }
    let many = garbage.comps.len() >= SLIM;
    with(|engine| {
        for id in garbage.comps {
            let Some(comp) = engine.comps.remove(&id) else { continue };
            for source in &comp.sources {
                engine.unobserve(source, id);
            }
            // A memo's, a selector's and an effect's computation is its own box (not one kept for
            // markup).
            if matches!(comp.kind, CompKind::Memo | CompKind::Selector | CompKind::Reaction) {
                roc::release(comp.runner);
            }
            roc::release(comp.value);
            roc::release(comp.next);
        }
        for id in garbage.kept {
            engine.release_kept(id);
        }
        for id in garbage.signals {
            let value = engine.signals.remove(&id);
            // An optimistic store's (D-181): its guesses go with it.
            for (write, _) in engine.guesses.remove(&id).unwrap_or_default() {
                roc::release(write);
            }
            // Held (optimistic writes): it shows the latest write, so each write and its value
            // before them are let go of instead.
            match engine.held.remove(&id) {
                Some(held) => {
                    roc::release(held.base);
                    for (write, _) in held.writes {
                        roc::release(write);
                    }
                }
                None => {
                    if let Some(value) = value {
                        roc::release(value);
                    }
                }
            }
        }
        for item in garbage.items {
            roc::release(item);
        }
        if !garbage.nodes.is_empty() {
            let named = if seen {
                engine.dom.let_go_seen(garbage.nodes)
            } else {
                engine.dom.let_go_told(garbage.nodes)
            };
            for node in named {
                forget_node(engine, node);
            }
        }
        if many {
            engine.slim();
        }
    });
}

/// A table of this many entries' room or more gives it back once a sweep of as many computations
/// left it mostly empty (`Engine::slim`): a list of ten thousand rows cleared, not one of a
/// thousand, whose tables are worth more kept for the rows made next.
const SLIM: usize = 16 * 1024;

/// `map`'s room given back, when it has `SLIM` entries' or more and an eighth of it at most is used:
/// room for twice what it holds is kept.
fn slim<K: Eq + core::hash::Hash, V>(map: &mut HashMap<K, V>) {
    if map.capacity() >= SLIM && map.len() <= map.capacity() / 8 {
        map.shrink_to(map.len() * 2);
    }
}

impl Engine {
    /// The tables a long list filled, after it went: each one's room given back (`slim`), for
    /// whatever asks for memory next. A wasm's memory never shrinks, so without this what ten
    /// thousand rows' tables took (about 3 MB) serves only tables as big again.
    fn slim(&mut self) {
        // The two that grow with every row and are never made anew (measured with 10,000 rows:
        // the lists' own maps are, and the rest stay small).
        slim(&mut self.comps);
        slim(&mut self.kept);
    }
}

/// Garbage left for later (`Garbage`): swept at once while the server renders, or when there is
/// little of it; else kept, and swept when the front end is next idle (`Platform::idle`).
fn sweep_later(garbage: Garbage) {
    let now = garbage.comps.len() < 64 || with(|engine| engine.serving());
    if now {
        return sweep(garbage);
    }
    // What an earlier one left, if the front end wasn't idle since: swept now, so what waits is one
    // list's at most (a list made and cleared again and again, faster than the page is idle).
    sweep_kept();
    with(|engine| {
        engine.garbage = garbage;
        engine.garbage_at = engine.dom.renders;
        if engine.garbage_call.is_none() {
            let id = engine.id();
            engine.garbage_call = Some(id);
            engine.platform.idle(id);
        }
    });
}

/// Sweeps the garbage left for later now (`sweep_later`): when the front end is idle, and before what
/// counts what the engine holds (the tests' counts, a description of the document).
pub fn sweep_garbage() {
    if !started() {
        return;
    }
    with(|engine| engine.garbage_call = None);
    sweep_kept();
}

/// Sweeps the garbage left for later, if there is any: at an idle moment (`sweep_garbage`), before
/// more is left (`sweep_later`), and before a list makes rows (`settle_for`).
fn sweep_kept() {
    let (garbage, seen) = with(|engine| {
        (core::mem::take(&mut engine.garbage), engine.dom.renders > engine.garbage_at)
    });
    sweep_nodes(garbage, seen);
}

/// Runs cleanups, the last first (`cleanUp`): a kept box as a handler (it may write signals), then
/// let go of.
fn clean_up(cleanups: Vec<Cleanup>) {
    for cleanup in cleanups.into_iter().rev() {
        match cleanup {
            Cleanup::Kept(id) => {
                if with(|engine| engine.kept.contains_key(&id)) {
                    handle(id, String::new(), Scope::default(), None, None, None);
                    with(|engine| engine.release_kept(id));
                }
            }
            Cleanup::Timer(id) => with(|engine| {
                stop_timer(engine, id);
                engine.release_kept(id);
            }),
            Cleanup::Title(owner) => with(|engine| {
                engine.titles.remove(&owner);
                show_title(engine);
            }),
            Cleanup::Head(owner) => with(|engine| {
                if engine.heads.remove(&owner).is_some() {
                    engine.head_changed = true;
                }
            }),
            Cleanup::Live(id) => crate::live::cleanup(id),
            Cleanup::Frame(id) => with(|engine| {
                engine.frames.retain(|listener| listener.runner != id);
                engine.release_kept(id);
            }),
            Cleanup::Leave(id) => with(|engine| {
                if let Some(at) = engine.nav.listeners.iter().position(|listener| listener.id == id)
                {
                    let listener = engine.nav.listeners.remove(at);
                    engine.release_kept(listener.runner);
                }
            }),
            Cleanup::Hook(id) => with(|engine| {
                if let Some(at) = engine.submit_hooks.iter().position(|hook| hook.id == id) {
                    let hook = engine.submit_hooks.remove(at);
                    engine.release_kept(hook.runner);
                }
            }),
            Cleanup::Action(key) => with(|engine| {
                let left = engine.actions.get(&key).copied().unwrap_or(1).saturating_sub(1);
                if left > 0 {
                    engine.actions.insert(key, left);
                } else {
                    engine.actions.remove(&key);
                }
            }),
        }
    }
}

/// Wakes what waited for something now in: a computation runs again, a handler too.
fn wake(waiters: Vec<Waiter>) {
    for waiter in waiters {
        match waiter {
            Waiter::Comp(id) => with(|engine| engine.schedule(id)),
            Waiter::Handler(id) => with(|engine| engine.tasks.push_back(Task::Wake(id))),
        }
    }
}

/// Runs what is dirty, oldest first, then the effects whose apply is due, then what waits for
/// after them (`flush`).
pub fn flush() {
    loop {
        let next = with(|engine| {
            if let Some(id) = engine.dirty.pop_first() {
                return Some(Step::Run(id));
            }
            if !engine.holding_effects
                && let Some(id) = engine.due.pop_first()
            {
                return Some(Step::Apply(id));
            }
            engine.tasks.pop_front().map(Step::Task)
        });
        match next {
            Some(Step::Run(id)) => {
                run(id);
            }
            Some(Step::Apply(id)) => apply_reaction(id),
            Some(Step::Task(Task::Fallback(id))) => errored_fallback(id),
            Some(Step::Task(Task::ReleaseKept(id))) => with(|engine| engine.release_kept(id)),
            Some(Step::Task(Task::Navigate { to, replace, scroll })) => crate::nav::navigate(
                &to,
                crate::nav::Options { replace, scroll, ..Default::default() },
            ),
            Some(Step::Task(Task::LeaveRetry(id, force))) => crate::nav::retry(id, force),
            Some(Step::Task(Task::Wake(id))) => {
                let runs = with(|engine| {
                    engine
                        .handlers
                        .get(&id)
                        .is_some_and(|handler| engine.kept.contains_key(&handler.runner))
                });
                if runs {
                    go(id);
                } else {
                    with(|engine| engine.handlers.remove(&id));
                }
            }
            None => {
                // The flush is over: a transition open since a handler's optimistic writes is
                // closed, and ends now if no submission joined it (Solid 2.0 undoes an optimistic
                // write outside a transition); the undo runs in this flush.
                let unsent = with(|engine| {
                    engine.transition.take().filter(|id| {
                        engine
                            .transitions
                            .get(id)
                            .is_some_and(|transition| !transition.sent || transition.pending == 0)
                    })
                });
                match unsent {
                    Some(id) => end_transition(id),
                    None => break,
                }
            }
        }
    }
    let calls = with(|engine| core::mem::take(&mut engine.calling));
    for (name, arg) in calls {
        call(&name, &arg);
    }
}

enum Step {
    Run(u64),
    Apply(u64),
    Task(Task),
}

/// The page is the engine's (a browser hydrated it): the effects' applies held since it started run
/// now, in a flush of their own (`holding_effects`).
pub fn hydrated() {
    with(|engine| engine.holding_effects = false);
    flush();
}

/// An effect's apply (`applyReaction`): its last apply's cleanups first, then the box its compute
/// kept, as a handler; a failed compute's error handler instead, given why.
fn apply_reaction(id: u64) {
    let found = with(|engine| {
        let comp = engine.comp(id)?;
        if comp.disposed {
            return None;
        }
        let rare = comp.rare_mut();
        let failure = rare.failure.take();
        let runner = if failure.is_some() { rare.on_error } else { rare.apply };
        let cleanups = core::mem::take(&mut rare.cleanups);
        let scope = comp.scope.clone();
        if !engine.kept.contains_key(&runner) {
            if let Some(comp) = engine.comp(id) {
                comp.rare_mut().cleanups = cleanups;
            }
            return None;
        }
        Some((failure, runner, cleanups, scope))
    });
    let Some((failure, runner, cleanups, scope)) = found else { return };
    clean_up(cleanups);
    handle(runner, failure.unwrap_or_default(), scope, Some(id), Some(id), None);
}

/// Computes a memo again, asking the server again (`refresh`).
fn refresh(memo: u64) {
    with(|engine| {
        if let Some(comp) = engine.comp(memo) {
            let dropped: Vec<u64> = match &mut comp.rare {
                Some(rare) => rare.calls.drain().map(|(_, request)| request).collect(),
                None => Vec::new(),
            };
            engine.forget_requests(&dropped);
            let Some(comp) = engine.comp(memo) else { return };
            if comp.state == MemoState::Failed {
                comp.state = MemoState::Pending;
                comp.error.clear();
            }
        }
        engine.schedule(memo);
    });
}

/// Writes a handler made, applied together once it is done (`apply`).
fn apply(writes: Vec<Write>, held_by: Option<u64>) {
    // An `on_submit!` hook's (D-266): held by its submission's transition, and by none if that was
    // answered while the hook waited (`hold` then lets go of them).
    if let Some(own) = held_by {
        let before = with(|engine| {
            let open = engine.transitions.contains_key(&own).then_some(own);
            core::mem::replace(&mut engine.transition, open)
        });
        write_all(writes);
        with(|engine| engine.transition = before);
        return;
    }
    // Optimistic writes (D-054) and stores' guesses (D-181) open a transition the submissions sent
    // with them join.
    if writes.iter().any(|write| matches!(write, Write::Optimistic(..) | Write::Guess(..))) {
        with(|engine| {
            let id = engine.id();
            engine.transitions.insert(id, Transition::default());
            engine.transition = Some(id);
        });
    }
    write_all(writes);
}

/// Each of a handler's writes, in the order made, its optimistic ones held by the open transition.
fn write_all(writes: Vec<Write>) {
    for write in writes {
        match write {
            Write::Signal(id, value) => with(|engine| {
                // Held by a transition: the value under its optimistic writes, shown once they end.
                if let Some(held) = engine.held.get_mut(&id) {
                    let old = core::mem::replace(&mut held.base, value);
                    roc::release(old);
                    return;
                }
                // Its part went away while the handler ran: nothing reads it.
                match engine.signals.get_mut(&id) {
                    Some(slot) => {
                        let old = core::mem::replace(slot, value);
                        roc::release(old);
                        engine.schedule_observers(&Source::Signal(id));
                    }
                    None => roc::release(value),
                }
            }),
            Write::Optimistic(id, value) => hold(id, value),
            Write::Guess(id, value) => hold_guess(id, value),
            Write::Revalidate(keys) => revalidate(Finish::Nothing, Some(keys), None),
            Write::Navigate { to, replace, scroll } => {
                with(|engine| engine.tasks.push_back(Task::Navigate { to, replace, scroll }))
            }
            Write::LeaveRetry(id, force) => {
                with(|engine| engine.tasks.push_back(Task::LeaveRetry(id, force)))
            }
            Write::Retried(key, id) => retry_submission(&key, id),
            Write::Refresh(memo) => refresh(memo),
            Write::Retry(boundary) => errored_retry(boundary),
            Write::Effect(name, arg) => with(|engine| engine.calling.push((name, arg))),
            Write::Cleared(key, seen) => with(|engine| {
                engine.submissions.entry(key.clone()).or_default().clear(seen);
                engine.submissions_changed(&key);
            }),
            Write::Dropped(key, id) => with(|engine| {
                let source = engine.submissions.entry(key.clone()).or_default();
                source.list.retain(|entry| entry.id != id);
                engine.submissions_changed(&key);
            }),
            Write::Submit { method, url, content_type, body, input } => {
                send_action(&method, &url, &content_type, &body, &input)
            }
        }
    }
}

fn later(write: Write) {
    let now = with(|engine| match engine.handler() {
        Some(handler) => {
            handler.writes.push(write);
            None
        }
        None => Some(write),
    });
    if let Some(write) = now {
        apply(vec![write], None);
    }
}

/// Runs a handler, a box the engine keeps (`handle`). If it waits for an answer from the server,
/// its writes are dropped, and it runs again once the answer is in. `owner`: what a timer it starts
/// belongs to; `cleanups_of`: an effect whose apply it is; `release`: a box let go of once it ran.
pub fn handle(
    runner: u64,
    event: String,
    scope: Scope,
    owner: Option<u64>,
    cleanups_of: Option<u64>,
    release: Option<u64>,
) {
    start(Handler {
        runner,
        calls: HashMap::default(),
        writes: Vec::new(),
        event,
        scope,
        owner,
        cleanups_of,
        release,
        own: 0,
        quiet: false,
        held_by: None,
    });
}

/// An `on_submit!` hook run as a handler, its optimistic writes held by `held_by`, its submission's
/// transition (D-266).
fn handle_held(runner: u64, event: String, scope: Scope, owner: Option<u64>, held_by: Option<u64>) {
    start(Handler {
        runner,
        calls: HashMap::default(),
        writes: Vec::new(),
        event,
        scope,
        owner,
        cleanups_of: None,
        release: None,
        own: 0,
        quiet: false,
        held_by,
    });
}

fn start(handler: Handler) -> u64 {
    let id = with(|engine| {
        let id = engine.id();
        engine.handlers.insert(id, handler);
        id
    });
    go(id);
    id
}

/// A handler run for what it says, its writes let go of rather than applied (a leave
/// listener asked whether it would stop a load, the browser's `beforeunload`). One that waits is
/// dropped.
pub fn handle_quietly(runner: u64, event: String, scope: Scope, owner: Option<u64>) {
    let id = start(Handler {
        runner,
        calls: HashMap::default(),
        writes: Vec::new(),
        event,
        scope,
        owner,
        cleanups_of: None,
        release: None,
        own: 0,
        quiet: true,
        held_by: None,
    });
    with(|engine| {
        engine.handlers.remove(&id);
        engine.waiters.values_mut().for_each(|waiters| {
            waiters.retain(|waiter| !matches!(waiter, Waiter::Handler(each) if *each == id))
        });
    });
}

fn go(id: u64) {
    let found = with(|engine| {
        let handler = engine.handlers.get_mut(&id)?;
        handler.writes.clear();
        handler.own = 0;
        let runner = handler.runner;
        let effect = handler.cleanups_of;
        let callable = engine.kept.get(&runner).copied()?;
        let mark = effect
            .and_then(|effect| engine.comps.get(&effect))
            .map(|effect| effect.rare().cleanups.len())
            .unwrap_or(0);
        Some((callable, effect, mark, engine.current.replace(Current::Handler(id))))
    });
    let Some((callable, effect, mark, previous)) = found else {
        with(|engine| engine.handlers.remove(&id));
        return;
    };
    let result = roc::run(callable);
    with(|engine| engine.current = previous);
    match result {
        Ok(_) => {
            let Some(Handler { writes, release, quiet, held_by, .. }) =
                with(|engine| engine.end_handler(id))
            else {
                return;
            };
            if quiet {
                for write in writes {
                    if let Write::Signal(_, value)
                    | Write::Optimistic(_, value)
                    | Write::Guess(_, value) = write
                    {
                        roc::release(value);
                    }
                }
                return;
            }
            apply(writes, held_by);
            if let Some(kept) = release {
                with(|engine| engine.release_kept(kept));
            }
        }
        Err((why, frame)) => {
            let dropped = with(|engine| {
                let writes = engine
                    .handlers
                    .get_mut(&id)
                    .map(|handler| core::mem::take(&mut handler.writes))
                    .unwrap_or_default();
                for write in writes {
                    if let Write::Signal(_, value)
                    | Write::Optimistic(_, value)
                    | Write::Guess(_, value) = write
                    {
                        roc::release(value);
                    }
                }
                effect
                    .and_then(|effect| engine.comp(effect))
                    .and_then(|effect| effect.rare.as_mut())
                    .map(|effect| effect.cleanups.split_off(mark.min(effect.cleanups.len())))
                    .unwrap_or_default()
            });
            clean_up(dropped);
            if !matches!(why, Abort::Crash(_)) {
                frame.reclaim();
            }
            let fault = if matches!(why, Abort::Crash(_)) { Fault::Crash } else { Fault::Error };
            match why {
                Abort::Wait(wait) => with(|engine| {
                    engine.counts.aborts += 1;
                    engine.waiters.entry(wait).or_default().push(Waiter::Handler(id))
                }),
                Abort::Failed(why, _) | Abort::Crash(why) => {
                    faulted(fault, &why);
                    // An effect's error handler that fails (its `Err(why)`) passes it on to the
                    // nearest <Errored> around the effect, as Solid's rethrow does (D-052); any other
                    // handler's failure is its own, said on the log.
                    let passed = with(|engine| {
                        let handler = engine.handlers.get(&id)?;
                        let effect = engine.comps.get(&handler.cleanups_of?)?;
                        let on_error = effect.rare().on_error;
                        (on_error != 0 && on_error == handler.runner)
                            .then_some(handler.scope.errored)
                    });
                    match passed {
                        Some(Some(boundary)) => errored_fail(boundary, why, None),
                        Some(None) => log(
                            Level::Error,
                            &format!(
                                "rocx: {why} (passed on by an effect's error handler, with no <Errored> around it)"
                            ),
                        ),
                        None => log(Level::Error, &format!("rocx: a handler failed: {why}")),
                    }
                    let release =
                        with(|engine| engine.end_handler(id).and_then(|handler| handler.release));
                    if let Some(kept) = release {
                        with(|engine| engine.release_kept(kept));
                    }
                }
            }
        }
    }
}

// ---- Boundaries ----

fn loading_wait(id: u64) {
    with(|engine| {
        let Some(loading) = engine.comps.get(&id).and_then(|comp| comp.scope.loading) else {
            return;
        };
        if let Some(loading) = engine.loadings.get_mut(&loading)
            && !loading.revealed
        {
            loading.waiting.insert(id);
        }
    });
}

/// A computation inside a <Loading> has its value (or failed, or went): the <Loading> shows what is
/// inside once everything has (`Loading.done`).
fn loading_done(id: u64) {
    with(|engine| {
        let Some(at) = engine.comps.get(&id).and_then(|comp| comp.scope.loading) else { return };
        let Some(loading) = engine.loadings.get_mut(&at) else { return };
        loading.waiting.remove(&id);
        if !loading.revealed && loading.built && loading.waiting.is_empty() {
            reveal(engine, at);
        }
    });
}

fn reveal(engine: &mut Engine, at: u64) {
    let Some(loading) = engine.loadings.get_mut(&at) else { return };
    loading.revealed = true;
    let (range, children) = (loading.range, loading.children);
    engine.dom.replace_range(range, children);
}

/// Builds what is inside an <Errored>, owned by a computation of its own (`Errored.build`).
fn errored_build(boundary: u64) -> NodeId {
    let (nodes, scope) = with(|engine| {
        let errored = engine.boundaries.get(&boundary).expect("an <Errored> it builds");
        let (owner, scope, nodes) = (errored.owner, errored.scope.clone(), errored.nodes.clone());
        let inner = Scope { errored: Some(boundary), ..scope };
        let inside = engine.new_comp(
            CompKind::Boundary,
            core::ptr::null_mut(),
            owner,
            inner.clone(),
            Target::None,
            "",
        );
        if let Some(errored) = engine.boundaries.get_mut(&boundary) {
            errored.inside = Some(inside);
        }
        (nodes, (inside, inner))
    });
    let fragment = with(|engine| engine.dom.fragment());
    for node in &nodes {
        let built = build(node, Some(scope.0), &scope.1);
        with(|engine| engine.dom.append(fragment, built));
    }
    fragment
}

/// Something inside failed: once what failed is done, the fallback shows instead (`Errored.fail`).
fn errored_fail(boundary: u64, problem: String, memo: Option<u64>) {
    with(|engine| {
        let Some(errored) = engine.boundaries.get_mut(&boundary) else { return };
        if let Some(memo) = memo
            && !errored.memos.contains(&memo)
        {
            errored.memos.push(memo);
        }
        if errored.failed.is_some() {
            return;
        }
        errored.failed = Some(problem);
        // A server's render shows the fallback where the boundary is, once what is inside is built
        // (`build`'s "errored").
        if !engine.serving() {
            engine.tasks.push_back(Task::Fallback(boundary));
        }
    });
}

fn errored_fallback(boundary: u64) {
    let found = with(|engine| {
        let errored = engine.boundaries.get(&boundary)?;
        errored.failed.as_ref()?;
        Some((errored.inside, errored.runner, errored.owner, errored.scope.clone(), errored.range))
    });
    let Some((inside, runner, owner, scope, range)) = found else { return };
    if let Some(inside) = inside {
        dispose(inside);
    }
    // Its fallback shows: `<!--errored:failed-->`, as the server writes it.
    with(|engine| engine.dom.relabel(range, scope.label("errored:failed")));
    let fallback = with(|engine| {
        let fallback =
            engine.new_comp(CompKind::Html, runner, owner, scope, Target::Range(range), "fallback");
        if let Some(comp) = engine.comp(fallback) {
            comp.rare_mut().boundary = Some(boundary);
        }
        if let Some(errored) = engine.boundaries.get_mut(&boundary) {
            errored.fallback = Some(fallback);
        }
        fallback
    });
    run(fallback);
}

/// Shows what is inside again, and reads again what failed (`Errored.retry`).
fn errored_retry(boundary: u64) {
    let found = with(|engine| {
        let errored = engine.boundaries.get_mut(&boundary)?;
        errored.failed.as_ref()?;
        errored.failed = None;
        let memos = core::mem::take(&mut errored.memos);
        Some((errored.fallback.take(), memos, errored.range))
    });
    let Some((fallback, memos, range)) = found else { return };
    if let Some(fallback) = fallback {
        dispose(fallback);
    }
    with(|engine| {
        let label =
            if engine.dom.label(range.start).unwrap_or("").is_empty() { "" } else { "errored" };
        engine.dom.relabel(range, label);
    });
    let failed = with(|engine| {
        let mut failed = memos.clone();
        let mut at = 0;
        while at < failed.len() {
            if let Some(memo) = engine.comps.get(&failed[at]) {
                for source in &memo.sources {
                    if let Source::Memo(up) = source
                        && engine.comps.get(up).is_some_and(|up| up.state == MemoState::Failed)
                        && !failed.contains(up)
                    {
                        failed.push(*up);
                    }
                }
            }
            at += 1;
        }
        failed
    });
    for memo in failed {
        refresh(memo);
    }
    let built = errored_build(boundary);
    // The fallback (disposed above) goes for good.
    with(|engine| replace_freeing(engine, range, built));
}

// ---- <Show> and <For> ----

/// A part of the markup, built in `range`, owned by a computation of its own (`part`).
fn part(nodes: &[Value], scope: &Scope, range: Range) -> u64 {
    let owner = with(|engine| {
        engine.new_comp(
            CompKind::Boundary,
            core::ptr::null_mut(),
            None,
            scope.clone(),
            Target::None,
            "",
        )
    });
    let fragment = with(|engine| engine.dom.fragment());
    for node in nodes {
        let built = build(node, Some(owner), scope);
        with(|engine| engine.dom.append(fragment, built));
    }
    // What the range showed (its part disposed already) goes for good.
    with(|engine| replace_freeing(engine, range, fragment));
    owner
}

/// A <Show>: only a change of what its condition answers switches what it shows (`settleShow`):
/// whether it holds, or, keyed (a `<Switch>`, a keyed `<Show>`, a route's level: `Html.switched`,
/// D-053, D-040), its case's name (`"#…"`), a new one making it anew.
fn settle_show(id: u64, answer: String) {
    #[cfg(feature = "render")]
    let holds = if with(|engine| engine.serving()) {
        json::parse(&answer).is_some_and(|value| crate::server::truthy(&value))
    } else {
        !matches!(answer.as_str(), "false" | "null" | "\"\"" | "0")
    };
    #[cfg(not(feature = "render"))]
    let holds = !matches!(answer.as_str(), "false" | "null" | "\"\"" | "0");
    let found = with(|engine| {
        let comp = engine.comp(id)?;
        if comp.rare().holds.as_deref() == Some(answer.as_str()) {
            return None;
        }
        let rare = comp.rare_mut();
        let first = rare.holds.is_none();
        rare.holds = Some(answer);
        let Target::Range(range) = comp.target else { return None };
        let rare = comp.rare_mut();
        Some((rare.part.take(), rare.node.clone()?, range, comp.scope.clone(), first))
    });
    let Some((old, node, mut range, scope, first)) = found else { return };
    with(|engine| {
        engine.dom.name_node(range.start);
        engine.parts.insert(range.start, range.end);
        // What it showed switching moves what is around it (D-031); its first time, nothing.
        if !first {
            engine.moved = true;
        }
    });
    // An `if`'s or `match`'s part (D-070, `"b"`), which belongs to the level around it, or a level.
    let choosing_part = node.get("b").is_some();
    // What it showed goes at once, or, with transitions out in it, stays (a range of its own before
    // the <Show>'s) until they are over (D-142).
    let outs = if first { Vec::new() } else { transitioned(range, true) };
    if MOTION && !outs.is_empty() {
        let going = with(|engine| {
            // The leaving part's range is the engine's own; the <Show>'s goes on, labelled as it was.
            let label = engine.dom.label(range.start).unwrap_or("");
            let (end, start) = (engine.dom.comment(""), engine.dom.comment(label));
            if let Some(parent) = engine.dom.nodes[range.end].parent() {
                engine.dom.insert_before(parent, end, Some(range.end));
                engine.dom.insert_before(parent, start, Some(range.end));
            }
            let going = Range { start: range.start, end };
            engine.dom.relabel(going, "");
            range = Range { start, end: range.end };
            engine.parts.remove(&going.start);
            engine.dom.name_node(range.start);
            engine.parts.insert(range.start, range.end);
            if let Some(comp) = engine.comp(id) {
                comp.target = Target::Range(range);
            }
            going
        });
        if let Some(old) = old {
            keeping_inside(|| dispose(old));
        }
        leave(going, outs);
        if !choosing_part {
            nameless(going);
        }
    } else if let Some(old) = old {
        dispose(old);
    }
    // What it makes is a level (D-040): a read of the location once, in it, makes it anew.
    if MOTION && !first && !choosing_part {
        with(|engine| engine.pages.push(range));
    }
    let scope = if choosing_part { scope } else { Scope { level: Some(id), ..scope } };
    let with_box = node.get("with").and_then(Value::as_u64);
    let made = if holds && let Some(with_box) = with_box {
        // A function child: made when it shows, by its own computation, once, untracked.
        let made = with(|engine| {
            let runner = engine.kept.get(&with_box).copied().unwrap_or(core::ptr::null_mut());
            let made = engine.new_comp(
                CompKind::Html,
                runner,
                None,
                scope.clone(),
                Target::Range(range),
                "",
            );
            if let Some(comp) = engine.comp(made) {
                comp.untracked = true;
                comp.choosing = choosing_part;
                comp.owner = Some(id);
            }
            made
        });
        run(made);
        made
    } else {
        let nodes: Vec<Value> = if holds {
            node.get("c").and_then(Value::as_array).cloned().unwrap_or_default()
        } else {
            node.get("fallback").cloned().into_iter().collect()
        };
        part(&nodes, &scope, range)
    };
    with(|engine| {
        if let Some(comp) = engine.comp(id) {
            comp.rare_mut().part = Some(made);
        }
    });
    // What it shows now plays its transitions in, once on the screen.
    if !first {
        entered(range);
    }
}

/// A <For>'s rows, from what its list says now (`settleFor`): a row whose key is still there is
/// kept and moved, a new key gets a new row, a key that is gone takes its row and item with it.
fn settle_for(id: u64, entries: Vec<Value>) {
    let Some((list, range, scope, node, later)) = with(|engine| {
        let comp = engine.comp(id)?;
        // Rows made its first time come with the page, the row or the part it is in: no transition.
        let later = comp.settled;
        comp.settled = true;
        let Target::Range(range) = comp.target else { return None };
        let rare = comp.rare();
        let found = (rare.list?, range, comp.scope.clone(), rare.node.clone()?, later);
        engine.dom.name_node(range.start);
        engine.parts.insert(range.start, range.end);
        Some(found)
    }) else {
        return;
    };
    // The rows' boxes aren't the run's to let go of: each is its row's, or let go of below. Taken out
    // of what the run keeps in one pass (one search a row was quadratic in the rows: 50 million
    // comparisons making ten thousand).
    let runners: HashSet<u64> =
        entries.iter().filter_map(|entry| entry.get("r").and_then(Value::as_u64)).collect();
    if !runners.is_empty() {
        with(|engine| {
            if let Some(making) = engine.comp(id).and_then(|comp| comp.making.as_mut()) {
                making.kept.retain(|kept| !runners.contains(kept));
            }
        });
    }
    // Rows about to be made while what a list emptied left is still held (the page wasn't idle
    // since): that is swept first, so the new rows take the room and the ids the old ones had, and
    // the page holds one list's rows at its busiest, not two.
    let sweeps = with(|engine| {
        !engine.garbage.is_empty()
            && engine.lists.get(&list).is_some_and(|list| {
                entries.iter().any(|entry| !list.indexes.contains_key(entry_key(entry)))
            })
    });
    if sweeps {
        sweep_kept();
    }
    let mut made = Vec::new();
    let mut made_now = 0;
    // The order the rows were in: for the moves below, and the list's still when this settle says
    // the same keys in the same order (an item changed, a row selected: most settles of a long
    // list), so no key is copied for it. `changed`: the new order, from the first key that isn't
    // where it was; until one isn't, the new order is the first `count` of `was`.
    let mut was =
        with(|engine| engine.lists.get_mut(&list).map(|list| core::mem::take(&mut list.order)))
            .unwrap_or_default();
    let mut changed: Option<Vec<String>> = None;
    let mut count = 0;
    // The keys are the entries' own text: none is copied to know it was seen.
    let mut seen: HashSet<&str> =
        HashSet::with_capacity_and_hasher(entries.len(), Default::default());
    // Whether a row kept moved to another index, and whether the rows kept are in the order they
    // were (each one's index before greater than the one's before it): then none moves on the page.
    let mut shifted = false;
    let mut in_order = true;
    let mut last: Option<u64> = None;
    // A row's index as a source, to ask who reads it: one, its key written over for each row that
    // moved (a row taken out of a thousand moves every row after it).
    let mut index_of = Source::Index(list, String::new());
    for (index, entry) in entries.iter().enumerate() {
        let key = entry_key(entry);
        let runner = entry.get("r").and_then(Value::as_u64).unwrap_or(0);
        let fresh = with(|engine| {
            let was = engine
                .lists
                .get_mut(&list)
                .and_then(|list| list.indexes.get_mut(key))
                .map(|at| core::mem::replace(at, index as u64));
            if let Some(was) = was {
                // Still there: the box this run made for it isn't needed.
                if runner != 0 {
                    engine.release_kept(runner);
                }
                if last.is_some_and(|last| last >= was) {
                    in_order = false;
                }
                last = Some(was);
                if was != index as u64 {
                    shifted = true;
                    if let Source::Index(_, of) = &mut index_of {
                        of.clear();
                        of.push_str(key);
                    }
                    engine.schedule_observers(&index_of);
                }
                return None;
            }
            let (row_range, fragment) = engine.dom.make_range(scope.label("row"));
            let callable = engine.kept.get(&runner).copied().unwrap_or(core::ptr::null_mut());
            let comp = engine.new_comp(
                CompKind::Html,
                callable,
                None,
                scope.clone(),
                Target::Range(row_range),
                "",
            );
            if let Some(row) = engine.comp(comp) {
                row.untracked = true;
            }
            let list = engine.lists.get_mut(&list)?;
            list.indexes.insert(key.to_string(), index as u64);
            list.rows.insert(
                key.to_string(),
                Row { runner, range: row_range, comp, fresh: Some(fragment) },
            );
            Some(comp)
        });
        if let Some(comp) = fresh {
            run(comp);
            made_now += 1;
            if later {
                made.push(key.to_string());
            }
        }
        if seen.insert(key) {
            match &mut changed {
                Some(order) => order.push(key.to_string()),
                None if was.get(count).is_some_and(|at| at == key) => {}
                None => {
                    let mut order = Vec::with_capacity(entries.len());
                    order.extend_from_slice(&was[..count]);
                    order.push(key.to_string());
                    changed = Some(order);
                }
            }
            count += 1;
        }
    }
    let order: &[String] = match &changed {
        Some(order) => order,
        None => &was[..count],
    };
    // Rows whose key is gone: none when there are as many rows as keys seen (every key seen has
    // its row), which is so for most settles; else each row's key is asked for.
    let gone: Vec<String> = with(|engine| {
        engine.lists.get(&list).filter(|list| list.rows.len() != seen.len()).map(|list| {
            list.rows.keys().filter(|key| !seen.contains(key.as_str())).cloned().collect()
        })
    })
    .unwrap_or_default();
    let gone_none = gone.is_empty();
    // Every row there was going at once (the list emptied, or every row replaced by new ones), none
    // with a transition out, nothing on its way out anywhere: the rows' nodes taken off in one go (as
    // vanillajs clears), not row by row. The new rows aren't in the range yet (each in its fragment).
    let quietly = gone.len() > 1
        && with(|engine| {
            !engine.keeping
                && engine.leaving.is_empty()
                && engine
                    .lists
                    .get(&list)
                    .is_some_and(|list| list.rows.len() - made_now == gone.len())
        })
        && (!MOTION
            || !gone.iter().any(|key| {
                with(|engine| {
                    engine.lists.get(&list).and_then(|list| list.rows.get(key)).map(|row| row.range)
                })
                .is_some_and(|range| !transitioned(range, true).is_empty())
            }));
    // The items of keys that are gone, with the rows (left for later when they go quietly).
    let mut garbage = Garbage::default();
    with(|engine| {
        let Some(list) = engine.lists.get_mut(&list) else { return };
        if seen.is_empty() {
            garbage.items.extend(list.items.drain().map(|(_, item)| item));
        } else {
            let items = &mut garbage.items;
            list.items.retain(|key, item| {
                let kept = seen.contains(key.as_str());
                if !kept {
                    items.push(*item);
                }
                kept
            });
        }
    });
    if quietly {
        // Each row retired (it runs no more, its cleanups have run), then the nodes of all of them
        // taken off the page at once; what is left to let go of, at the next idle moment.
        for key in &gone {
            let row = with(|engine| {
                let list = engine.lists.get_mut(&list)?;
                list.indexes.remove(key);
                list.rows.remove(key)
            });
            if let Some(row) = row {
                retire(row.comp, &mut garbage);
                garbage.kept.push(row.runner);
            }
        }
        with(|engine| garbage.nodes.extend(engine.dom.clear_inside(range)));
        sweep_later(garbage);
    } else {
        sweep(garbage);
        for key in gone {
            drop_row(list, &key, true);
        }
    }
    // Rows that go, come or move change the page: what glides is measured (D-031).
    if later && (shifted || made_now > 0 || !gone_none) {
        with(|engine| engine.moved = true);
    }
    // The fallback while there are no rows.
    let (part_now, fallback_range) = with(|engine| {
        engine
            .comps
            .get(&id)
            .map(|comp| (comp.rare().part, comp.rare().fallback_range))
            .unwrap_or_default()
    });
    if !order.is_empty() {
        if let Some(part) = part_now {
            dispose(part);
        }
        with(|engine| {
            if let Some(rare) = engine.comp(id).and_then(|comp| comp.rare.as_mut()) {
                rare.part = None;
                if let Some(fallback) = rare.fallback_range.take() {
                    // Its part disposed above: its nodes go for good.
                    free_nodes(engine, fallback);
                }
            }
        });
    } else if fallback_range.is_none() {
        let fallback = with(|engine| {
            let (fallback, fragment) = engine.dom.make_range(scope.label("fallback"));
            if let Some(parent) = engine.dom.nodes[range.end].parent() {
                engine.dom.insert_before(parent, fragment, Some(range.end));
            }
            fallback
        });
        let nodes: Vec<Value> = node.get("fallback").cloned().into_iter().collect();
        let made = part(&nodes, &scope, fallback);
        with(|engine| {
            if let Some(comp) = engine.comp(id) {
                let rare = comp.rare_mut();
                rare.part = Some(made);
                rare.fallback_range = Some(fallback);
            }
        });
    }
    // Rows in order: the longest run of rows already in order stays where it is, and the others
    // move (or arrive) around it, last to first, each before the row after it. A swap moves two
    // rows. None new and those kept in the order they were (an update, a row removed): nothing
    // moves.
    with(|engine| {
        if made_now == 0 && in_order {
            return;
        }
        let Some(parent) = engine.dom.nodes[range.start].parent() else { return };
        let Some(rows) = engine.lists.get(&list).map(|list| &list.rows) else { return };
        let position: HashMap<&str, usize> =
            was.iter().enumerate().map(|(at, key)| (key.as_str(), at)).collect();
        let places: Vec<Option<usize>> = order
            .iter()
            .map(|key| match rows.get(key) {
                Some(row) if row.fresh.is_none() => position.get(key.as_str()).copied(),
                _ => None,
            })
            .collect();
        let stays = steady(&places);
        let mut before = range.end;
        for (at, key) in order.iter().enumerate().rev() {
            let Some(row) = engine.lists.get_mut(&list).and_then(|list| list.rows.get_mut(key))
            else {
                continue;
            };
            let (row_range, fresh) = (row.range, row.fresh.take());
            if !stays[at] {
                match fresh {
                    Some(fragment) => engine.dom.insert_before(parent, fragment, Some(before)),
                    None => engine.dom.move_range(row_range, parent, Some(before)),
                }
            }
            before = row_range.start;
        }
    });
    // The new order is the list's: the one it had (its first `count` keys), or the one made.
    let order = changed.unwrap_or_else(|| {
        was.truncate(count);
        was
    });
    with(|engine| {
        if let Some(list) = engine.lists.get_mut(&list) {
            list.order = order;
        }
    });
    // The rows that came play their transitions in (D-142).
    for key in made {
        if let Some(range) = with(|engine| {
            engine.lists.get(&list).and_then(|list| list.rows.get(&key)).map(|row| row.range)
        }) {
            entered(range);
        }
    }
}

/// The key of one of a list's entries, as `Html.each` writes them: a row the page shows already is
/// its key alone (`"7"`), a new one its key and the box that makes it (`{"k":"7","r":…}`).
fn entry_key(entry: &Value) -> &str {
    entry.as_str().or_else(|| entry.get("k").and_then(Value::as_str)).unwrap_or("")
}

/// Which of the rows, by where each was (`None`: new), stay where they are: a longest run of them
/// in the order they were in (a longest increasing subsequence, in n log n).
fn steady(places: &[Option<usize>]) -> Vec<bool> {
    let mut stays = vec![false; places.len()];
    // The run of each length so far whose last place is least, by its last row; each row's row
    // before it in its run.
    let mut ends: Vec<usize> = Vec::new();
    let mut before = vec![usize::MAX; places.len()];
    for (at, place) in places.iter().enumerate() {
        let Some(place) = *place else { continue };
        let length = ends.partition_point(|&end| places[end].is_some_and(|end| end < place));
        if length > 0 {
            before[at] = ends[length - 1];
        }
        if length == ends.len() {
            ends.push(at);
        } else {
            ends[length] = at;
        }
    }
    let mut at = ends.last().copied();
    while let Some(row) = at {
        stays[row] = true;
        at = (before[row] != usize::MAX).then_some(before[row]);
    }
    stays
}

/// A row goes (`dropRow`): at once, or (`animated`, its key gone from the list) once the transitions
/// out of what is in it are over (D-142). Inside a part that is leaving, it stays, to go with it.
fn drop_row(list: u64, key: &str, animated: bool) {
    let row = with(|engine| {
        let list = engine.lists.get_mut(&list)?;
        list.indexes.remove(key);
        list.rows.remove(key)
    });
    let Some(row) = row else { return };
    let keeping = with(|engine| engine.keeping);
    let outs =
        if MOTION && animated && !keeping { transitioned(row.range, true) } else { Vec::new() };
    if !MOTION || outs.is_empty() {
        dispose(row.comp);
    } else {
        keeping_inside(|| dispose(row.comp));
    }
    with(|engine| engine.release_kept(row.runner));
    if MOTION && !outs.is_empty() {
        leave(row.range, outs);
    } else if !keeping {
        with(|engine| free_nodes(engine, row.range));
    }
}

/// A range's nodes let go of for good, and what named them (handlers, typed values, classes, Roc's
/// transitions, keys).
fn free_nodes(engine: &mut Engine, range: Range) {
    engine.parts.remove(&range.start);
    // Its computations disposed, nothing names its nodes but their handlers and typed values.
    for node in engine.dom.free_range(range) {
        forget_node(engine, node);
    }
}

/// An element or comment let go of (`Dom::let_go`), forgotten wherever the engine names one: each
/// map asked only when it has anything (most are empty: a list of a thousand rows cleared asks a
/// few thousand times, not seven times a node).
fn forget_node(engine: &mut Engine, node: NodeId) {
    if !engine.listeners.is_empty() {
        engine.listeners.remove(&node);
    }
    if !engine.values.is_empty() {
        engine.values.remove(&node);
    }
    if !engine.classes.is_empty() {
        engine.classes.remove(&node);
    }
    if !engine.motions.is_empty() {
        engine.motions.remove(&node);
    }
    if !engine.keys.is_empty() {
        engine.keys.remove(&node);
    }
    if !engine.drags.is_empty() {
        engine.drags.remove(&node);
    }
    if !engine.enhanced.is_empty() {
        engine.enhanced.remove(&node);
    }
    if !engine.parts.is_empty()
        && engine.parts.remove(&node).is_some()
        && !engine.leaving.is_empty()
    {
        // A part on its way out that went with what it was in: nothing waits for its end (its ids
        // name other nodes once this render is over).
        engine.leaving.retain(|_, leaving| leaving.range.start != node);
    }
}

/// What the server may write on an `<img enhanced:src>` beside its markup (D-125), by bit: its
/// photo's copies and the size the markup doesn't say (`Engine::enhanced`).
pub const ENHANCED: [&str; 4] = ["srcset", "sizes", "width", "height"];

/// Another photo in an `<img enhanced:src>` (its `src` changing from one it had): the copies and
/// size the server wrote are the last one's. The new photo shows from
/// its `src`; a page the server renders has its own. The page is told even where the engine's
/// document never had them (the server's, kept as the page was claimed).
fn photo_changed(engine: &mut Engine, node: NodeId, name: &str) {
    if name != "src" || engine.enhanced.is_empty() || engine.dom.attr(node, "src").is_none() {
        return;
    }
    let mask = engine.enhanced_of(node);
    for (bit, added) in ENHANCED.iter().enumerate() {
        if mask & (1 << bit) != 0 {
            engine.dom.remove_attr(node, added);
        }
    }
}

/// What a range shows, replaced with `content`, and let go of for good, forgotten (`forget_node`).
fn replace_freeing(engine: &mut Engine, range: Range, content: NodeId) {
    for node in engine.dom.replace_range_freeing(range, content) {
        forget_node(engine, node);
    }
}

/// What an element's drag carries (`drag:data`, `name` "data": `[[type, value], …]` as JSON) or
/// shows (`drag:image`, `name` "image": an element's id).
fn set_drag(engine: &mut Engine, node: NodeId, name: &str, value: &str) {
    if !DRAG {
        return left_out(engine, "drag", "drags' data and images (drag:data, drag:image)");
    }
    engine.dom.name_node(node);
    let own = engine.drags.entry(node).or_default();
    if name == "data" {
        own.data = value.to_string();
    } else {
        own.image = value.to_string();
    }
}

/// What the engine has done, counted (`Engine::counts`).
#[derive(Clone, Copy, Default, Debug)]
pub struct Counts {
    pub runs: u64,
    pub aborts: u64,
    pub selections: u64,
}

/// What an element's drag carries and shows (`Engine::drags`).
#[derive(Clone, Default, Debug)]
pub struct Dragged {
    pub data: String,
    pub image: String,
}

/// `items` in the order of their keys, each key one item's alone (a token, a sequence number), with
/// one sort's code for every caller: a sort is a few KB of a browser's wasm for each type it sorts,
/// so the keys and places are sorted (always `(u64, usize)`), and the items put in that order.
fn sorted_by<T>(items: Vec<T>, key: impl Fn(&T) -> u64) -> Vec<T> {
    let mut order: Vec<(u64, usize)> =
        items.iter().enumerate().map(|(at, item)| (key(item), at)).collect();
    order.sort_unstable();
    let mut slots: Vec<Option<T>> = items.into_iter().map(Some).collect();
    order.into_iter().filter_map(|(_, at)| slots[at].take()).collect()
}

/// The page's `<body>` (a key with no element focused goes to it, D-142), or its root.
pub fn body() -> Option<NodeId> {
    with(|engine| {
        let dom = &engine.dom;
        let html = dom.children(dom.root).find(|&child| dom.tag(child) == Some("html"));
        let body =
            html.and_then(|html| dom.children(html).find(|&child| dom.tag(child) == Some("body")));
        Some(body.unwrap_or(dom.root))
    })
}

/// Whether a read (or a stylesheet) is on its way: the page isn't whole yet (D-142).
pub fn reading() -> bool {
    started()
        && with(|engine| {
            engine.asked.values().any(|asked| {
                matches!(
                    asked,
                    Asked::Read
                        | Asked::Sheet(_)
                        | Asked::Navigation(_)
                        | Asked::Document(_)
                        | Asked::Part
                )
            })
        })
}

/// A `.map`'s rows retired with what made them (`dropList`): each row's computations, its box, and
/// its nodes (but inside a part leaving, which they go with); its items left in `garbage`.
fn retire_list(list: u64, garbage: &mut Garbage) {
    let rows: Vec<Row> = with(|engine| {
        let Some(list) = engine.lists.get_mut(&list) else { return Vec::new() };
        list.indexes.clear();
        list.order.clear();
        garbage.items.extend(list.items.drain().map(|(_, item)| item));
        list.rows.drain().map(|(_, row)| row).collect()
    });
    for row in rows {
        retire(row.comp, garbage);
        garbage.kept.push(row.runner);
        with(|engine| {
            if !engine.keeping {
                free_nodes(engine, row.range);
            }
        });
    }
}

// ---- Building ----

fn kept_box(id: Option<u64>) -> Callable {
    with(|engine| id.and_then(|id| engine.kept.get(&id).copied()).unwrap_or(core::ptr::null_mut()))
}

/// A static hole's computation, let go of: nothing will run it (`forget`).
fn forget(id: u64, owner: Option<u64>) {
    with(|engine| {
        if engine.comps.get(&id).is_none_or(|comp| !comp.made.kept.is_empty()) {
            return;
        }
        if let Some(owner) = owner.and_then(|owner| engine.comps.get_mut(&owner)) {
            let children = match owner.making.as_mut() {
                Some(making) => &mut making.children,
                None => &mut owner.made.children,
            };
            if children.last() == Some(&id) {
                children.pop();
            }
        }
        engine.comps.remove(&id);
    });
}

fn is_static(id: u64, outcome: Option<Outcome>) -> bool {
    outcome == Some(Outcome::Ok)
        && with(|engine| engine.comps.get(&id).is_some_and(|comp| comp.made.inert()))
}

/// Builds a node of the markup's JSON (`build`): a node of the engine's document, or a fragment.
pub fn build(node: &Value, owner: Option<u64>, scope: &Scope) -> NodeId {
    build_in(node, owner, scope, None)
}

/// The text a template's copy's text slot holds until its part is put in (`templates::skeletal`): a
/// space, which markup can hold (an empty text it can't).
pub(crate) const SLOT_TEXT: &str = " ";

/// `spare`'s text made `value`, where it isn't.
fn fill_spare(engine: &mut Engine, spare: NodeId, value: &str) -> NodeId {
    if engine.dom.text_of(spare) != value {
        engine.dom.set_text(spare, value);
    }
    spare
}

/// `build`, where a text node stands already in the place of what is built (`spare`: a template's
/// copy's text slot): text alone (a text, a text hole, a hole showing text) is put in that node,
/// which is answered, so nothing is made and nothing replaced; anything else is built as ever, and
/// what is answered isn't `spare`. Not where a live text hole is made between comments
/// (`marks_holes`): no template is copied there.
fn build_in(node: &Value, owner: Option<u64>, scope: &Scope, spare: Option<NodeId>) -> NodeId {
    let kind = node.get("t").and_then(Value::as_str).unwrap_or("");
    let reference = node.get("r").and_then(Value::as_u64);
    #[cfg(feature = "render")]
    if let Some(built) = server_build(node, kind, owner, scope) {
        return built;
    }
    let spare = spare.filter(|_| with(|engine| !engine.marks_holes()));
    match kind {
        "s" | "raw" => with(|engine| {
            let value = node.get("v").and_then(Value::as_str).unwrap_or("");
            match spare.filter(|_| kind == "s") {
                Some(spare) => fill_spare(engine, spare, value),
                None => engine.dom.text(value),
            }
        }),
        "x" => {
            let (text, comp) = with(|engine| {
                let text = match spare {
                    Some(spare) => spare,
                    None => engine.dom.text(""),
                };
                let runner = reference
                    .and_then(|id| engine.kept.get(&id).copied())
                    .unwrap_or(core::ptr::null_mut());
                (
                    text,
                    engine.new_comp(
                        CompKind::Text,
                        runner,
                        owner,
                        scope.clone(),
                        Target::Node(text),
                        "",
                    ),
                )
            });
            let outcome = run(comp);
            // A slot's text is a space until its hole says its own: nothing while the hole waits.
            if spare.is_some() && outcome != Some(Outcome::Ok) {
                with(|engine| {
                    if engine.dom.text_of(text) == SLOT_TEXT {
                        engine.dom.set_text(text, "");
                    }
                });
            }
            if is_static(comp, outcome) {
                forget(comp, owner);
                return text;
            }
            // A live text hole is its text between `x` comments, as the server writes it; where no
            // server wrote the page, the text alone (`marks_holes`).
            with(|engine| {
                if !engine.marks_holes() {
                    return text;
                }
                let (range, fragment) = engine.dom.make_range(scope.label("x"));
                engine.dom.insert_before(fragment, text, Some(range.end));
                fragment
            })
        }
        "h" | "l" => {
            let runner = kept_box(reference);
            let comp = with(|engine| {
                let comp =
                    engine.new_comp(CompKind::Html, runner, owner, scope.clone(), Target::None, "");
                if let Some(made) = engine.comp(comp) {
                    made.peek = true;
                }
                comp
            });
            let outcome = run(comp);
            let nodes = with(|engine| {
                engine.comp(comp)?.peek = false;
                engine.peeked.remove(&comp)
            });
            if is_static(comp, outcome) {
                let fragment = with(|engine| engine.dom.fragment());
                for child in nodes.unwrap_or_default() {
                    let built = build(&child, Some(comp), scope);
                    with(|engine| engine.dom.append(fragment, built));
                }
                return fragment;
            }
            let (range, fragment) = with(|engine| {
                let (range, fragment) =
                    engine.dom.make_range(scope.label(if kind == "h" { "html" } else { "list" }));
                if let Some(made) = engine.comp(comp) {
                    made.target = Target::Range(range);
                }
                (range, fragment)
            });
            if let Some(nodes) = nodes {
                for child in nodes {
                    let built = build(&child, Some(comp), scope);
                    with(|engine| engine.dom.insert_before(fragment, built, Some(range.end)));
                }
            }
            fragment
        }
        // A hole of either kind (D-070): while it shows text alone, a text node patched as a text
        // hole's; markup, a range as a markup hole's (text that turns into markup turns into one).
        "hx" => {
            let runner = kept_box(reference);
            let comp = with(|engine| {
                let comp =
                    engine.new_comp(CompKind::Html, runner, owner, scope.clone(), Target::None, "");
                if let Some(made) = engine.comp(comp) {
                    made.peek = true;
                }
                comp
            });
            let outcome = run(comp);
            let nodes = with(|engine| {
                engine.comp(comp)?.peek = false;
                engine.peeked.remove(&comp)
            });
            if is_static(comp, outcome) {
                // Static text alone, in a slot: the slot's node is the text.
                if let (Some(spare), Some(value)) = (spare, nodes.as_deref().and_then(lone_text)) {
                    return with(|engine| fill_spare(engine, spare, &value));
                }
                let fragment = with(|engine| engine.dom.fragment());
                for child in nodes.unwrap_or_default() {
                    let built = build(&child, Some(comp), scope);
                    with(|engine| engine.dom.append(fragment, built));
                }
                return fragment;
            }
            if let Some(value) = nodes.as_deref().and_then(lone_text) {
                // Text alone, live: between `x` comments, as the server writes a text hole (where no
                // server wrote the page, the text alone: its range made if it turns into markup).
                return with(|engine| {
                    let text = match spare {
                        Some(spare) => fill_spare(engine, spare, &value),
                        None => engine.dom.text(&value),
                    };
                    if !engine.marks_holes() {
                        if let Some(made) = engine.comp(comp) {
                            made.target = Target::Node(text);
                            made.hole_text = true;
                        }
                        return text;
                    }
                    let (range, fragment) = engine.dom.make_range(scope.label("x"));
                    engine.dom.insert_before(fragment, text, Some(range.end));
                    if let Some(made) = engine.comp(comp) {
                        made.target = Target::Node(text);
                        made.hole_text = true;
                        made.rare_mut().text_range = Some(range);
                    }
                    fragment
                });
            }
            let (range, fragment) = with(|engine| {
                let (range, fragment) = engine.dom.make_range(scope.label("html"));
                if let Some(made) = engine.comp(comp) {
                    made.target = Target::Range(range);
                }
                (range, fragment)
            });
            if let Some(nodes) = nodes {
                for child in nodes {
                    let built = build(&child, Some(comp), scope);
                    with(|engine| engine.dom.insert_before(fragment, built, Some(range.end)));
                }
            }
            fragment
        }
        "f" => {
            let fragment = with(|engine| engine.dom.fragment());
            for child in children(node) {
                let built = build(child, owner, scope);
                with(|engine| engine.dom.append(fragment, built));
            }
            fragment
        }
        // A story a dev build shows (`Html.story`, D-258): its part between comments of its own, which
        // the server writes, so a story's test finds where it starts and ends in the page.
        "story" => {
            let (range, fragment) = with(|engine| engine.dom.make_range(scope.label("story")));
            for child in children(node) {
                let built = build(child, owner, scope);
                with(|engine| engine.dom.insert_before(fragment, built, Some(range.end)));
            }
            fragment
        }
        "e" => element(node, owner, scope),
        // A template (D-084): its skeleton the first time, kept; then the skeleton built with the
        // row's parts put in, in its slots' order, as the markup they make up would be.
        "tpl" if !TEMPLATES => with(|engine| {
            left_out(engine, "templates", "templates (Html.template)");
            engine.dom.fragment()
        }),
        "tpl" => {
            let id = node.get("s").and_then(Value::as_u64).unwrap_or(0) as usize;
            let template = with(|engine| {
                if let Some(skeleton) = node.get("k")
                    && id < engine.templates.len()
                {
                    let mut html = String::new();
                    template_html(skeleton, &mut html);
                    let root = compile(&mut engine.dom, skeleton);
                    engine.templates[id] = Some(Rc::new(Template::of(root, html)));
                }
                engine.templates.get(id).cloned().flatten()
            });
            let Some(template) = template else {
                return with(|engine| {
                    engine.warn_once(
                        "tpl",
                        "rocx native: a template's copy came before its skeleton: left out",
                    );
                    engine.dom.fragment()
                });
            };
            let parts = node.get("p").and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[]);
            instantiate(id, &template, parts, owner, scope)
        }
        "loading" => {
            let (at, range, fragment, inner) = with(|engine| {
                let at = engine.id();
                let (range, fragment) = engine.dom.make_range(scope.label("loading"));
                let children = engine.dom.fragment();
                engine.loadings.insert(
                    at,
                    Loading {
                        waiting: HashSet::default(),
                        revealed: false,
                        built: false,
                        range,
                        children,
                    },
                );
                (at, range, fragment, Scope { loading: Some(at), ..scope.clone() })
            });
            for child in children(node) {
                let built = build(child, owner, &inner);
                with(|engine| {
                    let children = engine.loadings[&at].children;
                    engine.dom.append(children, built)
                });
            }
            let waiting = with(|engine| {
                let loading = engine.loadings.get_mut(&at)?;
                loading.built = true;
                Some(!loading.waiting.is_empty())
            });
            if waiting == Some(true) {
                let fallback = node.get("fallback").cloned().unwrap_or(Value::Null);
                let built = build(&fallback, owner, scope);
                with(|engine| engine.dom.replace_range(range, built));
            } else {
                with(|engine| {
                    if !engine.loadings[&at].revealed {
                        reveal(engine, at)
                    }
                });
            }
            fragment
        }
        "show" | "for" => {
            let runner = kept_box(reference);
            let shared = Rc::new(node.clone());
            let (comp, fragment) = with(|engine| {
                let (range, fragment) =
                    engine.dom.make_range(scope.label(if kind == "show" { "show" } else { "for" }));
                let comp = engine.new_comp(
                    if kind == "show" { CompKind::Show } else { CompKind::For },
                    runner,
                    owner,
                    scope.clone(),
                    Target::Range(range),
                    "",
                );
                let list = node.get("id").and_then(Value::as_u64);
                if let Some(list) = list {
                    engine.lists.entry(list).or_default();
                }
                if let Some(made) = engine.comp(comp) {
                    let rare = made.rare_mut();
                    rare.node = Some(shared);
                    if kind == "for" {
                        rare.list = list;
                    }
                }
                (comp, fragment)
            });
            let outcome = run(comp);
            // A <Show> whose case read nothing that changes is static (D-052, D-070): the server
            // writes no comments around it, so its range is the engine's own.
            if kind == "show" && is_static(comp, outcome) {
                with(|engine| {
                    if let Some(Target::Range(range)) =
                        engine.comps.get(&comp).map(|comp| comp.target)
                    {
                        engine.dom.relabel(range, "");
                    }
                });
            }
            fragment
        }
        "errored" => {
            let runner = kept_box(reference);
            let (boundary, range, fragment) = with(|engine| {
                let (range, fragment) = engine.dom.make_range(scope.label("errored"));
                let boundary = engine.id();
                engine.boundaries.insert(
                    boundary,
                    Errored {
                        runner,
                        nodes: children(node).cloned().collect(),
                        owner,
                        scope: scope.clone(),
                        range,
                        failed: None,
                        memos: Vec::new(),
                        inside: None,
                        fallback: None,
                    },
                );
                (boundary, range, fragment)
            });
            let built = errored_build(boundary);
            with(|engine| engine.dom.insert_before(fragment, built, Some(range.end)));
            // A server's render: the fallback where the boundary is, now that what is inside is
            // built (`errored_fail` queues nothing there).
            if with(|engine| {
                engine.serving()
                    && engine
                        .boundaries
                        .get(&boundary)
                        .is_some_and(|errored| errored.failed.is_some())
            }) {
                errored_fallback(boundary);
            }
            fragment
        }
        "c" => {
            let (comp, nodes) = component(reference, owner, scope);
            let fragment = with(|engine| engine.dom.fragment());
            for child in &nodes {
                let built = build(child, comp, scope);
                with(|engine| engine.dom.append(fragment, built));
            }
            // Its first element, named as the one that ran its frames (`on_frame!`, D-183).
            if FRAMES && let Some(comp) = comp {
                with(|engine| {
                    let first = engine.dom.first_element(fragment);
                    if let Some(made) = engine.comps.get_mut(&comp) {
                        made.first = first;
                    }
                });
            }
            fragment
        }
        "ctx" => {
            let mut contexts = (*scope.contexts).clone();
            if let (Some(name), Some(value)) =
                (node.get("n").and_then(Value::as_str), node.get("v").and_then(Value::as_u64))
            {
                contexts.insert(name.to_string(), value);
            }
            let inner = Scope { contexts: Rc::new(contexts), ..scope.clone() };
            let fragment = with(|engine| engine.dom.fragment());
            for child in children(node) {
                let built = build(child, owner, &inner);
                with(|engine| engine.dom.append(fragment, built));
            }
            fragment
        }
        "doctype" => with(|engine| engine.dom.fragment()),
        // Rendering as the server would where there is no server (the browser's build in Node,
        // `render_regions`): the region's children built between its comments, as the server writes
        // them (the server's half of an app has them; the browser's copy has none).
        "nh" if REGIONS.with(|on| on.get()) && !scope.rcdata => {
            let (range, fragment) = with(|engine| engine.dom.make_range("nohydration"));
            for child in children(node) {
                let built = build(child, owner, scope);
                with(|engine| engine.dom.insert_before(fragment, built, Some(range.end)));
            }
            fragment
        }
        // The server's alone (the browser's copy of the app has nothing inside it): a range labelled
        // as the server writes it. A browser's document (one recording ops) keeps the server's
        // markup between its comments (hydrating, rendering <body> again, a navigation's document);
        // a phone fills it with the region the page's document has there (nav.rs's
        // `fill_regions`). Inside RCDATA, nothing (a region in a region is its markup).
        "nh" => with(|engine| {
            if scope.rcdata {
                return engine.dom.fragment();
            }
            let (range, fragment) = engine.dom.make_range("nohydration");
            if !engine.dom.records() {
                engine.nav.regions.push((range, String::new()));
            }
            fragment
        }),
        // `<Document on:keydown.Mod+K={…} />`, `<Window …>` (D-142): handlers
        // for the events that reach the page, after its elements' own, while their owner lasts.
        "listen" => with(|engine| {
            for attr in node
                .get("a")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .filter_map(Value::as_array)
            {
                let kind = text_at(attr, 0);
                if !matches!(kind, "on" | "onp" | "onk") {
                    continue;
                }
                let runner = attr.get(2).and_then(Value::as_u64).unwrap_or(0);
                let wanted = attr.get(3).and_then(Value::as_str).map(str::to_string);
                engine.note_event(text_at(attr, 1));
                engine.documents.push(DocumentListener {
                    event: text_at(attr, 1).to_string(),
                    kind: Heard::of(kind),
                    runner,
                    wanted,
                    scope: scope.clone(),
                    owner,
                });
            }
            engine.dom.fragment()
        }),
        other => with(|engine| {
            engine.warn_once(
                &format!("node {other}"),
                &format!("rocx native: unknown node {other}: ignored"),
            );
            engine.dom.fragment()
        }),
    }
}

fn children(node: &Value) -> impl Iterator<Item = &Value> {
    node.get("c").and_then(Value::as_array).into_iter().flatten()
}

/// What a server's render builds its own way (`server.rs`), or `None` for what it builds as every
/// front end does: nothing once the render stopped or an `<Errored>` around failed; a `<script>`'s
/// or `<style>`'s text and the doctype written as they are; a `<NoHydration>`'s markers and what is
/// inside without any; `<Document>`/`<Window>` as nothing (refused inside a `<NoHydration>`); an
/// element as `server_element` writes one.
#[cfg(feature = "render")]
fn server_build(node: &Value, kind: &str, owner: Option<u64>, scope: &Scope) -> Option<NodeId> {
    use crate::server;
    let (serving, halted) =
        with(|engine| (engine.serving(), engine.serving() && engine.halted(scope)));
    if !serving {
        return None;
    }
    if halted {
        return Some(with(|engine| engine.dom.fragment()));
    }
    match kind {
        "raw" | "doctype" => Some(with(|engine| {
            let text = if kind == "doctype" {
                "<!doctype html>"
            } else {
                node.get("v").and_then(Value::as_str).unwrap_or("")
            };
            let made = engine.dom.text(text);
            if let Some(render) = engine.server.as_deref_mut() {
                render.raw.insert(made);
            }
            made
        })),
        "nh" => {
            if scope.region || scope.rcdata {
                let fragment = with(|engine| engine.dom.fragment());
                for child in children(node) {
                    let built = build(child, owner, scope);
                    with(|engine| engine.dom.append(fragment, built));
                }
                return Some(fragment);
            }
            let inner = Scope { region: true, ..scope.clone() };
            let (range, fragment, before) = with(|engine| {
                let (range, fragment) = engine.dom.make_range("nohydration");
                (range, fragment, engine.server.as_deref().map_or(0, |render| render.region_reads))
            });
            for child in children(node) {
                let built = build(child, owner, &inner);
                with(|engine| engine.dom.insert_before(fragment, built, Some(range.end)));
            }
            // What is inside read an endpoint (D-120): the server's data, taken again by the browser
            // from the page's document after a form's result.
            with(|engine| {
                if engine.server.as_deref().is_some_and(|render| render.region_reads > before) {
                    engine.dom.relabel(range, "nohydration:read");
                }
            });
            Some(fragment)
        }
        "listen" => Some(with(|engine| {
            let first = node
                .get("a")
                .and_then(Value::as_array)
                .and_then(|handlers| handlers.first())
                .and_then(Value::as_array)
                .and_then(|handler| handler.get(1))
                .and_then(Value::as_str);
            if let Some(event) = first
                && scope.region
            {
                let tag = if node.get("to").and_then(Value::as_str) == Some("window") {
                    "Window"
                } else {
                    "Document"
                };
                server::stop_crashed(engine, server::in_region(tag, event));
            }
            engine.dom.fragment()
        })),
        "e" => Some(server_element(node, owner, scope)),
        _ => None,
    }
}

/// An element as the server writes it: a tag or attribute name markup may not have never written
/// (D-079, noted for the log); its handlers, transitions and keys the browser's (refused inside a
/// `<NoHydration>`, where nothing would run them); its attributes set and computed as every front
/// end does, in the markup's order; a password field's name noted (the flash's note leaves it
/// out); and after its style, a photo's copies (D-125) and a same-app link's `aria-current` (D-086).
#[cfg(feature = "render")]
fn server_element(node: &Value, owner: Option<u64>, scope: &Scope) -> NodeId {
    use crate::server;
    let tag = node.get("tag").and_then(Value::as_str).unwrap_or("");
    if !server::written_element(tag, node) {
        return with(|engine| {
            server::refused(engine, format!("<{tag}>"));
            engine.dom.fragment()
        });
    }
    let mut kept: Vec<&Vec<Value>> = Vec::new();
    let (mut secret, mut named, mut authored, mut enhanced) = (false, String::new(), false, false);
    let mut refused: Vec<String> = Vec::new();
    for attr in
        node.get("a").and_then(Value::as_array).into_iter().flatten().filter_map(Value::as_array)
    {
        let (kind, name) = (text_at(attr, 0), text_at(attr, 1));
        if name.eq_ignore_ascii_case("aria-current") {
            authored = true;
        }
        if kind == "v" {
            let value = attr.get(2).map(|value| server::shown("", value)).unwrap_or_default();
            match name {
                "type" => secret = value.eq_ignore_ascii_case("password"),
                "name" => named = value,
                _ => {}
            }
        }
        if matches!(kind, "v" | "o" | "oo" | "vo" | "f" | "fo") && !server::plain_attribute(name) {
            refused.push(format!("{name} on <{tag}>"));
            continue;
        }
        match kind {
            "on" | "onp" | "onk" | "view" if scope.region => {
                return with(|engine| {
                    for each in refused {
                        server::refused(engine, each);
                    }
                    server::stop_crashed(engine, server::in_region(tag, name));
                    engine.dom.fragment()
                });
            }
            "e" => enhanced = true,
            "v" | "o" | "oo" | "vo" | "f" | "fo" | "ci" | "co" | "sv" | "so" => kept.push(attr),
            _ => {}
        }
    }
    if !refused.is_empty() {
        with(|engine| {
            for each in refused {
                server::refused(engine, each);
            }
        });
    }
    let element = element_of(tag, &kept, owner, scope);
    let (said, href, here) = with(|engine| {
        if secret
            && tag.eq_ignore_ascii_case("input")
            && !named.is_empty()
            && let Some(render) = engine.server.as_deref_mut()
        {
            render.secrets.push(core::mem::take(&mut named));
        }
        let said: Vec<(String, String)> = if enhanced && tag.eq_ignore_ascii_case("img") {
            ["src", "width", "height", "sizes"]
                .iter()
                .filter_map(|name| {
                    engine
                        .dom
                        .attr(element, name)
                        .map(|value| (name.to_string(), value.to_string()))
                })
                .collect()
        } else {
            Vec::new()
        };
        let href = (tag == "a" && !authored)
            .then(|| engine.dom.attr(element, "href").map(str::to_string))
            .flatten();
        (said, href, engine.server.as_deref().map(|render| render.here.clone()).unwrap_or_default())
    });
    let mut extra = Vec::new();
    // A photo's copies, once made (D-125): asked of the server outside the engine's borrow (a static
    // build's page waits for them, pausing the render).
    if enhanced && tag.eq_ignore_ascii_case("img") && said.iter().any(|(name, _)| name == "src") {
        extra.extend(platform().enhanced(&said));
    }
    if let Some(current) = href.as_deref().and_then(|href| server::current(href, &here)) {
        extra.push(format!("aria-current=\"{current}\""));
    }
    if !extra.is_empty() {
        with(|engine| {
            if let Some(render) = engine.server.as_deref_mut() {
                render.extra.insert(element, extra);
            }
        });
    }
    let rcdata = matches!(tag, "title" | "textarea");
    let inner = if rcdata && !scope.rcdata {
        Scope { rcdata: true, ..scope.clone() }
    } else {
        scope.clone()
    };
    for child in children(node) {
        let built = build(child, owner, &inner);
        with(|engine| engine.dom.append(element, built));
    }
    element
}

/// An element, its attributes set and its holes and handlers bound (`element`, `bind`).
fn element(node: &Value, owner: Option<u64>, scope: &Scope) -> NodeId {
    let tag = node.get("tag").and_then(Value::as_str).unwrap_or("div");
    let mut attrs: Vec<&Vec<Value>> = node
        .get("a")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(Value::as_array)
        .collect();
    // What markup may not name (D-079) is never made, as the server never writes it: an element
    // (nothing in its place) or an attribute (a computed one's box let go of), each said once.
    if !names::written_element(tag, node) {
        return with(|engine| {
            engine.warn_once(&format!("d079 <{tag}>"), &names::refusal(&format!("<{tag}>")));
            for attr in &attrs {
                if names::named_kind(text_at(attr, 0)) && text_at(attr, 0).len() == 2 {
                    engine.release_kept(attr.get(2).and_then(Value::as_u64).unwrap_or(0));
                }
            }
            engine.dom.fragment()
        });
    }
    if attrs.iter().any(|attr| {
        names::named_kind(text_at(attr, 0)) && !names::plain_attribute(text_at(attr, 1))
    }) {
        with(|engine| {
            attrs.retain(|attr| {
                let (kind, name) = (text_at(attr, 0), text_at(attr, 1));
                if !names::named_kind(kind) || names::plain_attribute(name) {
                    return true;
                }
                let what = format!("{name} on <{tag}>");
                engine.warn_once(&format!("d079 {what}"), &names::refusal(&what));
                if kind.len() == 2 {
                    engine.release_kept(attr.get(2).and_then(Value::as_u64).unwrap_or(0));
                }
                false
            });
        });
    }
    let element = element_of(tag, &attrs, owner, scope);
    // RCDATA's text (a `<title>`'s, a `<textarea>`'s): the server writes no comments in it.
    let rcdata = matches!(tag, "title" | "textarea");
    let inner = if rcdata && !scope.rcdata {
        Scope { rcdata: true, ..scope.clone() }
    } else {
        scope.clone()
    };
    for child in children(node) {
        let built = build(child, owner, &inner);
        with(|engine| engine.dom.append(element, built));
    }
    element
}

/// An element of `tag` with `attrs` set, bound and computed: its children are its caller's.
fn element_of(tag: &str, attrs: &[&Vec<Value>], owner: Option<u64>, scope: &Scope) -> NodeId {
    let element = with(|engine| engine.dom.element(tag));
    fill(element, attrs, attrs, owner, scope);
    element
}

/// An element given its attributes `own` (`all` of them, in the markup's order; the others are on
/// it already, a template's written ones): set, bound and computed; for a
/// browser's DOM, its attributes then in the server's order (`Dom::reorder`).
fn fill(
    element: NodeId,
    all: &[&Vec<Value>],
    own: &[&Vec<Value>],
    owner: Option<u64>,
    scope: &Scope,
) {
    fill_unordered(element, all, own, owner, scope);
    with(|engine| engine.dom.reorder(element));
}

fn fill_unordered(
    element: NodeId,
    all: &[&Vec<Value>],
    own: &[&Vec<Value>],
    owner: Option<u64>,
    scope: &Scope,
) {
    with(|engine| {
        // The markup's order, kept beside the element where its storage's differs (computed
        // attributes come after written ones, a flag is stored as "", the class and style have
        // parts): what the server writes (`Dom::attributes`). The class is written from its parts.
        // Whether the element's attributes end up in the markup's order as they are set: all of them
        // set here, in that order; or, a template's copy (its written ones set already, before its
        // parts), no part that is an attribute written as it is before a written one.
        let in_order = all.len() == own.len() || {
            let mut part = false;
            all.iter().all(|attr| {
                let own = own.iter().any(|each| core::ptr::eq(*each, *attr));
                part |= own && matches!(text_at(attr, 0), "v" | "o");
                own || !part
            })
        };
        match markup_order(&mut engine.dom, all, in_order) {
            Some(order) => engine.dom.set_order(element, order),
            // A class the markup only writes: an attribute as its others are, set first, as the
            // server writes it first (a template's copy has it already).
            None => {
                if let Some(class) = written_class(all)
                    && engine.dom.attr(element, "class") != Some(class.as_str())
                {
                    engine.dom.set_attr(element, "class", &class);
                }
            }
        }
        for attr in own {
            let kind = text_at(attr, 0);
            let name = text_at(attr, 1);
            match kind {
                "v" if name != "class" => engine.dom.set_attr(element, name, text_at(attr, 2)),
                "o" if name != "class" && !text_at(attr, 2).is_empty() => {
                    engine.dom.set_attr(element, name, text_at(attr, 2))
                }
                "f" if attr.get(2).and_then(Value::as_bool) == Some(true) => {
                    engine.dom.set_attr(element, name, "")
                }
                "sv" if !text_at(attr, 2).is_empty() => {
                    engine.dom.set_style(element, name, text_at(attr, 2))
                }
                _ => {}
            }
        }
    });
    for attr in own {
        let kind = text_at(attr, 0);
        let name = text_at(attr, 1);
        let computed = match kind {
            "vo" => Some(CompKind::Attr),
            "fo" => Some(CompKind::Flag),
            "co" => Some(CompKind::Class),
            "oo" => Some(CompKind::Optional),
            "so" => Some(CompKind::Style),
            _ => None,
        };
        if let Some(computed) = computed {
            let runner = kept_box(attr.get(2).and_then(Value::as_u64));
            let comp = with(|engine| {
                engine.new_comp(computed, runner, owner, scope.clone(), Target::Node(element), name)
            });
            let outcome = run(comp);
            if is_static(comp, outcome) {
                forget(comp, owner);
            }
            continue;
        }
        match kind {
            "on" | "onp" | "onk" => {
                let runner = attr.get(2).and_then(Value::as_u64).unwrap_or(0);
                let wanted = attr.get(3).and_then(Value::as_str).map(str::to_string);
                let heard = Heard::of(kind);
                with(|engine| {
                    engine.note_event(name);
                    let listener = Listener {
                        event: engine.dom.name(name),
                        kind: heard,
                        runner,
                        wanted,
                        scope: scope.clone(),
                        owner,
                    };
                    engine.listen(element, listener)
                });
            }
            // `on:viewport` (D-048): its handler told the element's scroll and size once it is laid
            // out and each time they change; `on:inview` and `on:passing` (D-198), whether it is on
            // the screen and how far it has gone through it (native::render's `viewports`, `fire`).
            "view" => {
                let runner = attr.get(2).and_then(Value::as_u64).unwrap_or(0);
                // Html.roc writes only these three.
                let Some(watch) = Watch::named(name) else { continue };
                with(|engine| {
                    engine.new_views.push((element, watch));
                    engine.places_watched |= watch != Watch::Viewport;
                    let listener = Listener {
                        event: engine.dom.name(watch.event()),
                        kind: Heard::On,
                        runner,
                        wanted: None,
                        scope: scope.clone(),
                        owner,
                    };
                    engine.listen(element, listener)
                });
            }
            // `on:pointermove.point`: its handler given where the pointer is
            // over the element, `x,y` in thousandths; a browser measures it and fires `pt:<event>` on
            // the element alone (the batch's points). `on:wheel.turn` (D-227) is one of these, named
            // `turn`: the wheel's turn after the place. A phone says a finger's place (rocx-native's
            // pointer.rs) and no turn.
            "pt" if !POINT => {
                with(|engine| left_out(engine, "point", "pointer handlers (on:<event>.point)"))
            }
            "pt" => {
                let runner = attr.get(2).and_then(Value::as_u64).unwrap_or(0);
                with(|engine| {
                    engine.new_points.push((element, name.to_string()));
                    let listener = Listener {
                        event: engine.dom.name(&format!("pt:{name}")),
                        kind: Heard::On,
                        runner,
                        wanted: None,
                        scope: scope.clone(),
                        owner,
                    };
                    engine.listen(element, listener)
                });
            }
            // Roc's transition directives (D-142): kept by element, played as it comes, goes or moves.
            "tr" => set_transition(element, name, attr.get(2).unwrap_or(&Value::Null)),
            "k" => with(|engine| {
                engine.dom.name_node(element);
                engine.keys.insert(element, name.to_string());
            }),
            // An `<img enhanced:src>` (D-125): what the server may write beside its markup that the
            // markup doesn't.
            "e" => {
                let written = |added: &str| {
                    all.iter().any(|attr| {
                        matches!(text_at(attr, 0), "v" | "o" | "vo" | "oo" | "f" | "fo")
                            && text_at(attr, 1) == added
                    })
                };
                let mask = ENHANCED
                    .iter()
                    .enumerate()
                    .filter(|(_, added)| !written(added))
                    .fold(0u8, |mask, (bit, _)| mask | (1 << bit));
                with(|engine| {
                    engine.dom.name_node(element);
                    engine.enhanced.insert(element, mask);
                });
            }
            // What its drag carries or shows: a browser reads them at
            // dragstart (`Engine::drags`); a phone's drags carry nothing to other programs.
            "dd" => with(|engine| set_drag(engine, element, name, text_at(attr, 2))),
            "ddo" => {
                let runner = kept_box(attr.get(2).and_then(Value::as_u64));
                let comp = with(|engine| {
                    engine.new_comp(
                        CompKind::Drag,
                        runner,
                        owner,
                        scope.clone(),
                        Target::Node(element),
                        name,
                    )
                });
                let outcome = run(comp);
                if is_static(comp, outcome) {
                    forget(comp, owner);
                }
            }
            "tro" | "ko" => {
                let runner =
                    kept_box(attr.get(if kind == "ko" { 1 } else { 2 }).and_then(Value::as_u64));
                let computed = if kind == "ko" { CompKind::Key } else { CompKind::Motion };
                let comp = with(|engine| {
                    engine.new_comp(
                        computed,
                        runner,
                        owner,
                        scope.clone(),
                        Target::Node(element),
                        name,
                    )
                });
                let outcome = run(comp);
                if is_static(comp, outcome) {
                    forget(comp, owner);
                }
            }
            _ => {}
        }
    }
}

/// An element's attributes, class and style in the markup's order (`dom::Order`), when its storage's
/// order isn't the server's: none for one whose attributes are all written, none of them a flag or
/// a style, and whose class, if it has one, is only written (`written_class`: no part of it
/// computed, no `class:name`), while its attributes are set in the markup's order (`in_order`). So a
/// row's `<a class="…" on:click={…}>` keeps no order of its own (a box and a list each, in every
/// row of a table). One with a class keeps its order when an attribute of its markup is written
/// only when it isn't empty (`name=?{…}`: navigation reads which attributes its markup names,
/// `nav::mark_links`). A template's copy with a part written as it is before a written one
/// (`<text x={…} dy="…">` in a row: `dy` is set first, with the skeleton) keeps it whatever else it
/// has, and `reorder` puts the page's in the markup's order.
fn markup_order(dom: &mut Dom, all: &[&Vec<Value>], in_order: bool) -> Option<crate::dom::Order> {
    let kinds = || all.iter().map(|attr| (text_at(attr, 0), text_at(attr, 1)));
    let needed = kinds().any(|(kind, name)| {
        matches!(kind, "vo" | "oo" | "f" | "fo" | "ci" | "co" | "sv" | "so")
            || (matches!(kind, "v" | "o") && name == "style")
    }) || !in_order
        || (kinds().any(|(kind, name)| matches!(kind, "v" | "o") && name == "class")
            && kinds().any(|(kind, name)| kind == "o" && name != "class"));
    if !needed {
        return None;
    }
    use crate::dom::{ClassPart, Order, StylePart};
    let mut order = Order::default();
    for attr in all {
        let (kind, name) = (text_at(attr, 0), text_at(attr, 1));
        let written = text_at(attr, 2);
        match (kind, name) {
            ("v", "class") => order.classes.push(ClassPart {
                name: None,
                computed: false,
                text: written.to_string(),
                on: true,
                always: true,
            }),
            ("o", "class") => order.classes.push(ClassPart {
                name: None,
                computed: false,
                text: written.to_string(),
                on: !written.is_empty(),
                always: false,
            }),
            ("vo", "class") => order.classes.push(ClassPart {
                name: None,
                computed: true,
                text: String::new(),
                on: true,
                always: true,
            }),
            ("oo", "class") => order.classes.push(ClassPart {
                name: None,
                computed: true,
                text: String::new(),
                on: false,
                always: false,
            }),
            ("ci", _) => order.classes.push(ClassPart {
                name: Some(dom.name(name)),
                computed: false,
                text: name.to_string(),
                on: attr.get(2).and_then(Value::as_bool) == Some(true),
                always: false,
            }),
            ("co", _) => order.classes.push(ClassPart {
                name: Some(dom.name(name)),
                computed: true,
                text: name.to_string(),
                on: false,
                always: false,
            }),
            ("v" | "o", "style") => order.styles.push(StylePart::Whole {
                computed: false,
                text: written.to_string(),
                always: kind == "v",
            }),
            ("vo" | "oo", "style") => order.styles.push(StylePart::Whole {
                computed: true,
                text: String::new(),
                always: kind == "vo",
            }),
            ("sv" | "so", _) => order.styles.push(StylePart::Named(dom.name(name))),
            ("v" | "o" | "vo" | "oo", _) => order.attrs.push((dom.name(name), false)),
            ("f" | "fo", _) => order.attrs.push((dom.name(name), true)),
            _ => {}
        }
    }
    Some(order)
}

/// An attribute's field `at` as text ("" when it isn't).
/// The class of an element whose markup only writes it (`markup_order` keeps no order for it), as
/// `Dom::compose_class` would make it from its parts: each `class="…"` (even empty) and each
/// `class=?{…}` that isn't empty, a space between; none when the markup writes no class.
fn written_class(all: &[&Vec<Value>]) -> Option<String> {
    let mut parts = all
        .iter()
        .filter(|attr| text_at(attr, 1) == "class")
        .filter_map(|attr| match text_at(attr, 0) {
            "v" => Some(text_at(attr, 2)),
            "o" if !text_at(attr, 2).is_empty() => Some(text_at(attr, 2)),
            _ => None,
        })
        .peekable();
    parts.peek()?;
    Some(parts.collect::<Vec<_>>().join(" "))
}

fn text_at(attr: &[Value], at: usize) -> &str {
    attr.get(at).and_then(Value::as_str).unwrap_or("")
}

/// A component, run where it is rendered, once, its reads untracked (`component`).
fn component(
    reference: Option<u64>,
    owner: Option<u64>,
    scope: &Scope,
) -> (Option<u64>, Vec<Value>) {
    let runner = kept_box(reference);
    if with(|engine| engine.halted(scope)) {
        return (None, Vec::new());
    }
    let (comp, previous, place) = with(|engine| {
        let comp =
            engine.new_comp(CompKind::Component, runner, owner, scope.clone(), Target::None, "");
        if let Some(made) = engine.comp(comp) {
            made.making = Some(Box::default());
        }
        engine.counts.runs += 1;
        (comp, engine.current.replace(Current::Comp(comp)), core::mem::take(&mut engine.place))
    });
    let result = roc::run(runner);
    with(|engine| {
        engine.current = previous;
        engine.place = place;
        if let Some(made) = engine.comp(comp) {
            made.made = made.making.take().map(|making| *making).unwrap_or_default();
        }
    });
    match result {
        Ok(out) => (Some(comp), vec![json::parse(&out).unwrap_or(Value::Null)]),
        // A wait here is the app's mistake, and its frame stays (as the browser's throws).
        Err((Abort::Wait(_), _)) => {
            if !with(crate::nav::waited_outside_markup) {
                log(
                    Level::Error,
                    "rocx: a component read a value that isn't in yet outside its markup: read it in a hole ({…}), which waits",
                );
            }
            (Some(comp), Vec::new())
        }
        Err((Abort::Failed(why, memo), frame)) => {
            failed(comp, why, memo, Fault::Error);
            frame.reclaim();
            (Some(comp), Vec::new())
        }
        Err((Abort::Crash(why), _)) => {
            #[cfg(feature = "render")]
            if with(|engine| engine.serving()) {
                with(|engine| crate::server::stop_crashed(engine, why));
                return (Some(comp), Vec::new());
            }
            log(Level::Error, &format!("rocx native: Roc crashed in a component: {why}"));
            faulted(Fault::Crash, &why);
            failed(comp, format!("crashed: {why}"), None, Fault::Crash);
            (Some(comp), Vec::new())
        }
    }
}

/// Mounts the app's markup on the screen (`mount`).
pub fn mount() {
    let root = with(|engine| {
        let (range, fragment) = engine.dom.make_range("");
        let root = engine.dom.root;
        engine.dom.append(root, fragment);
        let id = engine.new_comp(
            CompKind::Root,
            core::ptr::null_mut(),
            None,
            Scope::default(),
            Target::Range(range),
            "",
        );
        engine.root = Some(id);
        id
    });
    run(root);
}

/// A server's render mounts its page (`server::render`): the page's box (one the host holds a
/// reference to) run as the root, its markup built on the document.
#[cfg(feature = "render")]
pub fn mount_page(page: Callable) {
    let root = with(|engine| {
        let (range, fragment) = engine.dom.make_range("");
        let root = engine.dom.root;
        engine.dom.append(root, fragment);
        let id =
            engine.new_comp(CompKind::Root, page, None, Scope::default(), Target::Range(range), "");
        engine.root = Some(id);
        id
    });
    run(root);
}

/// Lets go of every box a server's render's engine holds of Roc's, once each, without running
/// anything (its cleanups never ran, nothing was disposed): its kept boxes, signals, memos',
/// selectors' and effects' computations and values, rows' items, optimistic writes. What the
/// render's failed runs made is still allocated (the page's, freed with it), so nothing here was
/// freed before.
#[cfg(feature = "render")]
pub fn release_all(engine: &mut Engine) {
    for item in core::mem::take(&mut engine.garbage).items {
        roc::release(item);
    }
    for (_, callable) in engine.kept.drain() {
        roc::release(callable);
    }
    for (_, callable) in engine.signals.drain() {
        roc::release(callable);
    }
    for (_, comp) in engine.comps.drain() {
        if matches!(comp.kind, CompKind::Memo | CompKind::Selector | CompKind::Reaction) {
            roc::release(comp.runner);
        }
        roc::release(comp.value);
        roc::release(comp.next);
    }
    for (_, list) in engine.lists.drain() {
        for (_, item) in list.items {
            roc::release(item);
        }
    }
    for (_, held) in engine.held.drain() {
        roc::release(held.base);
        for (write, _) in held.writes {
            roc::release(write);
        }
    }
}

/// The running computation read (`read`) or made something that changes, from a hosted function
/// outside the engine (the server's `Router.location!`): a hole that did isn't static.
pub fn touch_now(read: bool) {
    if started() {
        with(|engine| engine.touch(read));
    }
}

/// The root made anew in its place (D-040's `remakeRoot`, phase 1's way): everything the app shows,
/// from the root layout down.
pub(crate) fn remake_root() {
    let Some((old, range)) = with(|engine| {
        let old = engine.root?;
        let Target::Range(range) = engine.comps.get(&old)?.target else { return None };
        Some((old, range))
    }) else {
        return mount();
    };
    dispose(old);
    let root = with(|engine| {
        let id = engine.new_comp(
            CompKind::Root,
            core::ptr::null_mut(),
            None,
            Scope::default(),
            Target::Range(range),
            "",
        );
        engine.root = Some(id);
        engine.pages.push(range);
        id
    });
    run(root);
}

// ---- What navigation asks of the engine (nav.rs, D-138) ----

/// What a `listen!` or a subscription keeps (D-140): its box, what it runs in, and the id its
/// owner's cleanup names.
#[cfg_attr(not(feature = "live"), allow(dead_code))]
pub(crate) struct LiveHeld {
    pub kept: u64,
    pub scope: Scope,
    pub owner: Option<u64>,
    pub id: u64,
}

/// A handler kept for live updates, with a cleanup on what runs now (its owner going stops it);
/// `required`: refused (the box given back) when nothing runs that it could go with.
#[cfg_attr(not(feature = "live"), allow(dead_code))]
pub(crate) fn live_keep(runner: Callable, required: bool) -> Result<LiveHeld, Callable> {
    with(|engine| {
        engine.touch(false);
        let id = engine.id();
        let kept = engine.keep(runner);
        if engine.push_cleanup(Cleanup::Live(id)).is_err() && required {
            engine.kept.remove(&kept);
            return Err(runner);
        }
        Ok(LiveHeld { kept, scope: engine.current_scope(), owner: engine.owner(), id })
    })
}

/// A kept box let go of after what runs now (which may be its own handler).
#[cfg_attr(not(feature = "live"), allow(dead_code))]
pub(crate) fn release_later(kept: u64) {
    with(|engine| engine.tasks.push_back(Task::ReleaseKept(kept)));
}

/// Commits where the app is (`commitLocation`): what read it runs again.
pub(crate) fn commit_location(to: &str) {
    with(|engine| {
        if engine.path == to {
            return;
        }
        engine.path = to.to_string();
        engine.schedule_observers(&Source::Location);
    });
}

/// What read the location runs again, the location the same (the same page navigated to again).
pub(crate) fn schedule_location() {
    with(|engine| engine.schedule_observers(&Source::Location));
}

pub(crate) fn schedule_routing() {
    with(|engine| engine.schedule_observers(&Source::Routing));
}

/// Whether a computation is still there.
pub(crate) fn alive(engine: &Engine, id: u64) -> bool {
    engine.comps.get(&id).is_some_and(|comp| !comp.disposed)
}

pub(crate) fn schedule_if_alive(id: u64) -> bool {
    with(|engine| {
        if !alive(engine, id) {
            return false;
        }
        engine.schedule(id);
        true
    })
}

impl Engine {
    /// What read a GET from the server now (`readers`).
    pub(crate) fn readers_now(&self) -> Vec<u64> {
        self.readers.iter().copied().collect()
    }
}

/// A computation's reads of a GET, each with its answer now (`{"status":…,"body":…}`, if in); none
/// for one that is gone or read nothing.
pub(crate) fn reads_of(id: u64) -> Option<Vec<(String, Option<String>)>> {
    with(|engine| {
        let comp = engine.comps.get(&id).filter(|comp| !comp.disposed)?;
        let reads: Vec<(String, Option<String>)> = comp
            .rare()
            .calls
            .iter()
            .filter(|(key, _)| key.starts_with("GET "))
            .map(|(key, request)| {
                let answer = match engine.requests.get(request) {
                    Some(Answer::Ok(json)) => Some(json.clone()),
                    _ => None,
                };
                (key.clone(), answer)
            })
            .collect();
        (!reads.is_empty()).then_some(reads)
    })
}

/// A computation runs again, reading `keys` afresh (from the document's answers, if it has them).
pub(crate) fn read_again(id: u64, keys: Vec<String>) {
    with(|engine| {
        let mut dropped = Vec::new();
        if let Some(rare) = engine.comp(id).and_then(|comp| comp.rare.as_mut()) {
            for key in &keys {
                dropped.extend(rare.calls.remove(key));
            }
        }
        engine.forget_requests(&dropped);
        engine.schedule(id);
    });
}

/// The `<Errored>` boundaries that show their fallback now.
pub(crate) fn failed_boundaries() -> Vec<u64> {
    with(|engine| {
        engine
            .boundaries
            .iter()
            .filter(|(_, boundary)| {
                boundary.failed.is_some()
                    && boundary.fallback.is_some()
                    && engine.dom.connected(boundary.range.start)
            })
            .map(|(&id, _)| id)
            .collect()
    })
}

/// A boundary that still shows its fallback, tried again.
pub(crate) fn retry_failed(boundary: u64) {
    let failed = with(|engine| {
        engine.boundaries.get(&boundary).is_some_and(|boundary| {
            boundary.failed.is_some() && engine.dom.connected(boundary.range.start)
        })
    });
    if failed {
        errored_retry(boundary);
    }
}

/// A level (a route's keyed part) made anew: run again, its part made as if its key had changed.
pub(crate) fn remake_level(level: u64) {
    with(|engine| {
        if !alive(engine, level) {
            return;
        }
        if let Some(comp) = engine.comp(level) {
            // Its key (the level's case: its route file, after a marker), said once it is made anew.
            let key = comp.rare_mut().holds.replace(REMADE.to_string());
            // The marker before the name dropped.
            let named = key
                .as_deref()
                .map(|key| {
                    json::parse(key)
                        .and_then(|value| value.as_str().map(str::to_string))
                        .unwrap_or_else(|| key.to_string())
                })
                .map(|key| key.chars().skip(1).collect::<String>());
            engine.remade.push(
                named.filter(|name| !name.is_empty()).unwrap_or_else(|| "a <Show>'s part".into()),
            );
        }
        engine.schedule(level);
    });
}

/// A level's case that no `<Show>` answers (D-040: it read the location once), so its part is made
/// anew.
const REMADE: &str = "\u{1}remade";

/// What a front end watches an element for, for its `view` handler (`on:viewport`, D-048;
/// `on:inview` and `on:passing`, D-198): the event fired on the element alone, and its value.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Watch {
    /// Its scroll and the size of what shows inside its borders: `top,left,width,height`.
    Viewport,
    /// Whether any of it is on the screen: `true` or `false`.
    InView,
    /// How far it has gone through the screen: `through,within`, in ten-thousandths.
    Passing,
}

impl Watch {
    /// The watch an attribute's name says (Html.roc writes `["view",<name>,<runner>]`).
    pub fn named(name: &str) -> Option<Watch> {
        match name {
            "viewport" => Some(Watch::Viewport),
            "inview" => Some(Watch::InView),
            "passing" => Some(Watch::Passing),
            _ => None,
        }
    }

    /// The event its handler listens for, and the name a front end is told.
    pub fn event(self) -> &'static str {
        match self {
            Watch::Viewport => "viewport",
            Watch::InView => "inview",
            Watch::Passing => "passing",
        }
    }
}

// ---- Events ----

/// An event on a native view (`id`, the node it shows), given its value (what a field holds now):
/// the handlers of the node and of each element above it, as the DOM bubbles it. A tap on a
/// button in a form (not `type="button"`) submits the form too.
/// An event for the element alone, which doesn't bubble (`on:viewport`'s, D-137): its own handlers
/// for it run, given `value`.
pub fn fire(node: NodeId, event: &str, value: &str) {
    let listeners: Vec<(u64, Scope, Option<u64>)> = with(|engine| {
        engine
            .listeners
            .get(&node)
            .map(|listeners| {
                listeners
                    .iter()
                    .filter(|listener| &*listener.event == event)
                    .map(|listener| (listener.runner, listener.scope.clone(), listener.owner))
                    .collect()
            })
            .unwrap_or_default()
    });
    for (runner, scope, owner) in listeners {
        if with(|engine| engine.kept.contains_key(&runner)) {
            handle(runner, value.to_string(), scope, owner, None, None);
        }
    }
}

local! {
    /// Whether a `<NoHydration>`'s children are built (`render_regions`).
    static REGIONS: core::cell::Cell<bool> = core::cell::Cell::new(false);
}

/// A `<NoHydration>`'s children built between its comments from now on: the browser's build
/// rendering a page as the server would, where no server is (its tests in Node).
pub fn render_regions(on: bool) {
    REGIONS.with(|regions| regions.set(on));
}

local! {
    /// What a `.files` or `.data` handler is given for the event being dispatched (`dispatch_given`):
    /// the browser's page reads them off the event, which exists only while it is heard.
    static GIVEN: RefCell<Vec<(String, String)>> = RefCell::new(Vec::new());
}

/// `dispatch`, with what the event carries for handlers that ask for it rather than its value
/// (`given`: `(".files", JSON)`, `(".data", JSON)`), read off the event by the front end: a
/// browser's drop, paste or file input.
pub fn dispatch_given(
    node: NodeId,
    event: &str,
    value: &str,
    given: Vec<(String, String)>,
) -> bool {
    GIVEN.with(|slot| *slot.borrow_mut() = given);
    let prevented = dispatch(node, event, value);
    GIVEN.with(|slot| slot.borrow_mut().clear());
    prevented
}

pub fn dispatch(node: NodeId, event: &str, value: &str) -> bool {
    // A part on its way out takes nothing (`leave` makes it inert).
    if MOTION && with(|engine| engine.animates && is_leaving(engine, node)) {
        return false;
    }
    if event == "input" {
        with(|engine| {
            engine.dom.name_node(node);
            engine.values.insert(node, value.to_string());
        });
        platform().set_invalid(node, None);
    }
    // A checkbox's or radio's tap (its view's `click`, with whether it is checked now): what it
    // holds, until the app sets its `checked` (a radio's group mates in its form unchecked).
    if event == "click" && matches!(value, "true" | "false") {
        with(|engine| {
            if engine.dom.tag(node) != Some("input") {
                return;
            }
            let kind = engine.dom.attr(node, "type").unwrap_or("").to_ascii_lowercase();
            if kind != "checkbox" && kind != "radio" {
                return;
            }
            engine.dom.name_node(node);
            engine.values.insert(node, value.to_string());
            if kind == "radio"
                && value == "true"
                && let Some(name) = engine.dom.attr(node, "name").map(str::to_string)
            {
                // Its group: the radios of its name in its form (`forms::owner`), or, with none, those
                // of its name in no form.
                let owner = forms::owner(&engine.dom, node);
                let among = match owner {
                    Some(form) => forms::elements(&engine.dom, form),
                    None => forms::descendants(&engine.dom, forms::root_of(&engine.dom, node)),
                };
                for at in among {
                    if at != node
                        && engine.dom.tag(at) == Some("input")
                        && engine.dom.attr(at, "name") == Some(name.as_str())
                        && engine
                            .dom
                            .attr(at, "type")
                            .is_some_and(|kind| kind.eq_ignore_ascii_case("radio"))
                        && forms::owner(&engine.dom, at) == owner
                    {
                        engine.dom.name_node(at);
                        engine.values.insert(at, "false".into());
                    }
                }
            }
        });
    }
    // The app's page halves (D-141) see it first, as a script's capturing listener on `window`
    // does, and may stop it or hold it (a question asked first).
    let submitter = with(|engine| if event == "submit" { engine.submitter } else { None });
    if !crate::BROWSER && platform().before(event, node, value, submitter) != Said::Go {
        return true;
    }
    let path = with(|engine| {
        let mut path = Vec::new();
        let mut at = Some(node);
        while let Some(node) = at {
            path.push(node);
            at = engine.dom.nodes.get(node).and_then(|node| node.parent());
        }
        path
    });
    // Whether a handler took what the browser would do (`.prevent`, a submit's, a key's): the
    // runtime's listener (a link's navigation, a form's sending) leaves it then.
    let mut prevented = false;
    // A key's event (D-142): its key, its code and the modifier keys held.
    let press = matches!(event, "keydown" | "keyup").then(|| KeyPress::of(value));
    let heard = |listeners: Vec<(u64, Scope, Option<u64>, Option<String>, Heard)>,
                 prevented: &mut bool| {
        for (runner, scope, owner, wanted, kind) in listeners {
            // A key's handler (`on:keydown.Enter`, `Mod+K`) runs for that key with exactly those
            // modifier keys; `.checked`, `.data`, `.files` say what a handler is given, not which
            // event it takes.
            let named = wanted.as_deref().filter(|wanted| !wanted.starts_with('.'));
            if kind != Heard::Keys
                && let Some(named) = named
            {
                let matches = match &press {
                    Some(press) => press.matches(named),
                    None => named == value,
                };
                if !matches {
                    continue;
                }
            }
            if kind == Heard::Prevented
                || event == "submit"
                || (kind != Heard::Keys && named.is_some())
            {
                *prevented = true;
            }
            // What it is given: a key handler (`.keys`, `Html.on_keys`) the key and the modifier
            // keys held, as `KeyPress::keys` writes them; another of a key's event the field's text,
            // as `target.value`.
            let given = match &press {
                Some(press) if kind == Heard::Keys => press.keys(),
                // A `.keys` handler of another event (`on:click.keys`): the modifier keys the front end
                // read off it (`.keys`, no key), none held where it gives none (a phone's tap).
                None if kind == Heard::Keys => GIVEN
                    .with(|given| {
                        given
                            .borrow()
                            .iter()
                            .find(|(name, _)| name == ".keys")
                            .map(|(_, flags)| flags.clone())
                    })
                    .unwrap_or_else(|| "00000".into()),
                Some(_) => with(|engine| {
                    engine
                        .values
                        .get(&node)
                        .cloned()
                        .or_else(|| engine.dom.attr(node, "value").map(str::to_string))
                        .unwrap_or_default()
                }),
                // `.files` and `.data`: what the event carries, where the front end gave it.
                None => wanted
                    .as_deref()
                    .filter(|wanted| wanted.starts_with('.'))
                    .and_then(|wanted| {
                        GIVEN.with(|given| {
                            given
                                .borrow()
                                .iter()
                                .find(|(name, _)| name == wanted)
                                .map(|(_, value)| value.clone())
                        })
                    })
                    .unwrap_or_else(|| value.to_string()),
            };
            if with(|engine| engine.kept.contains_key(&runner)) {
                handle(runner, given, scope, owner, None, None);
            }
        }
    };
    for at in &path {
        let listeners: Vec<(u64, Scope, Option<u64>, Option<String>, Heard)> = with(|engine| {
            engine
                .listeners
                .get(at)
                .map(|listeners| {
                    listeners
                        .iter()
                        .filter(|listener| &*listener.event == event)
                        .map(|listener| {
                            (
                                listener.runner,
                                listener.scope.clone(),
                                listener.owner,
                                listener.wanted.clone(),
                                listener.kind,
                            )
                        })
                        .collect()
                })
                .unwrap_or_default()
        });
        heard(listeners, &mut prevented);
        // A custom element's phone half (D-139): told of what happens on it and inside it, as its
        // script's listeners on it are in a browser.
        if !crate::BROWSER
            && let Some(tag) = with(|engine| {
                engine.dom.tag(*at).filter(|tag| tag.contains('-')).map(str::to_string)
            })
        {
            platform().element(*at, &tag, event, node, value);
        }
    }
    // The document's and the window's handlers (`<Document>`, `<Window>`, D-142), after the page's
    // elements', those whose box was let go of (their owner ran again or went) dropped.
    let documents: Vec<(u64, Scope, Option<u64>, Option<String>, Heard)> = with(|engine| {
        let kept = &engine.kept;
        engine.documents.retain(|listener| kept.contains_key(&listener.runner));
        engine
            .documents
            .iter()
            .filter(|listener| listener.event == event)
            .map(|listener| {
                (
                    listener.runner,
                    listener.scope.clone(),
                    listener.owner,
                    listener.wanted.clone(),
                    listener.kind,
                )
            })
            .collect()
    });
    heard(documents, &mut prevented);
    // Then a script's listener on `window` would have it (D-141), before what the browser does.
    if !crate::BROWSER {
        platform().after(event, node, value, submitter);
    }
    // A browser does what follows itself (`Platform::defaults`), asking the engine where the app has
    // a say (`submit_event`, `nav::link`).
    if !defaults() {
        return prevented;
    }
    if event == "click" && !prevented {
        let (form, link) = with(|engine| {
            let submits = engine.dom.tag(node) == Some("button")
                && !engine.dom.attr(node, "type").is_some_and(|kind| {
                    kind.eq_ignore_ascii_case("button") || kind.eq_ignore_ascii_case("reset")
                });
            // Its form: the one around it, or the one it names (`form="…"`).
            let form = if submits { forms::owner(&engine.dom, node) } else { None };
            // A link (D-138): the nearest `<a>` with an `href`, as the browser's `linkOf` finds it.
            let link = path.iter().copied().find(|&at| engine.dom.tag(at) == Some("a")).and_then(
                |anchor| {
                    let href = engine
                        .dom
                        .attr(anchor, "href")
                        .or_else(|| engine.dom.attr(anchor, "xlink:href"))?
                        .to_string();
                    Some((
                        href,
                        engine.dom.attr(anchor, "target").map(str::to_string),
                        engine.dom.attr(anchor, "download").is_some(),
                        engine.dom.attr(anchor, "replace").is_some(),
                        engine.dom.attr(anchor, "noscroll").is_some(),
                    ))
                },
            );
            (form, link)
        });
        if let Some(form) = form {
            submit_form(form, Some(node));
        } else if let Some((href, target, download, replace, noscroll)) = link {
            crate::nav::tapped_link(&href, target.as_deref(), download, replace, noscroll);
        } else if let Some(activation) =
            with(|engine| engine.platform.clone().activation(&engine.dom, &path))
        {
            // D-139: a summary's, a label's, a file input's default action.
            activate(activation);
        }
    }
    // The keyboard's Enter in a form's field submits it, as a browser's implicit submission does
    // (the form has a submit button, or this is its one field).
    if event == "keydown" && press.as_ref().is_some_and(|press| press.key == "Enter") && !prevented
    {
        let form = with(|engine| {
            if engine.dom.tag(node) != Some("input") {
                return None;
            }
            let form = forms::owner(&engine.dom, node)?;
            let (mut fields, mut button) = (0, false);
            for at in forms::elements(&engine.dom, form) {
                match engine.dom.tag(at) {
                    Some("input")
                        if !engine.dom.attr(at, "type").is_some_and(|kind| {
                            matches!(
                                kind.to_ascii_lowercase().as_str(),
                                "hidden" | "checkbox" | "radio" | "submit" | "button"
                            )
                        }) =>
                    {
                        fields += 1
                    }
                    Some("input")
                        if engine
                            .dom
                            .attr(at, "type")
                            .is_some_and(|kind| kind.eq_ignore_ascii_case("submit")) =>
                    {
                        button = true
                    }
                    Some("button")
                        if !engine.dom.attr(at, "type").is_some_and(|kind| {
                            kind.eq_ignore_ascii_case("button")
                                || kind.eq_ignore_ascii_case("reset")
                        }) =>
                    {
                        button = true
                    }
                    _ => {}
                }
            }
            (button || fields == 1).then_some(form)
        });
        if let Some(form) = form {
            submit_form(form, None);
        }
    }
    prevented
}

/// Whether the engine does what follows an event's handlers (`Platform::defaults`): never in a
/// browser's build (`crate::BROWSER`), which leaves that code out.
#[inline(always)]
fn defaults() -> bool {
    !crate::BROWSER && platform().defaults()
}

/// A form submitted by its button or the keyboard's Enter, as `requestSubmit` does (D-139): not
/// while a field keeps it back (`controls::invalid`: the field focused, its message beside it),
/// then its `submit` event, then, unless a handler took it, sent.
fn submit_form(form: NodeId, submitter: Option<NodeId>) {
    if let Some((field, said)) =
        with(|engine| engine.platform.clone().invalid(&engine.dom, &engine.values, form, submitter))
    {
        platform().set_invalid(field, Some(said));
        dispatch(field, "invalid", "");
        platform().focus(field);
        return;
    }
    if !with_submitter(submitter, || dispatch(form, "submit", "")) {
        submitted(form, submitter);
    }
}

/// A form's `submit` in a browser (`Platform::defaults` false: the browser's own submit, by its
/// button or Enter, after its checks): its handlers, then, unless one took it, sent as the engine
/// sends one (an endpoint's submission, a GET navigated to in place). Whether the browser's own
/// submission is to be stopped: false for one the browser sends itself (a document's post, a form
/// that reloads, D-124).
pub fn submit_event(form: NodeId, submitter: Option<NodeId>) -> bool {
    if with_submitter(submitter, || dispatch(form, "submit", "")) {
        return true;
    }
    FORMS && submitted(form, submitter)
}

/// A submit a page half held (D-141: a question asked first), sent on: its `submit` event (the
/// halves pass it, `pages::work`), then, unless a handler took it, sent. Its fields were checked
/// before it was held.
pub fn submit_held(form: NodeId, submitter: Option<NodeId>) {
    if !with_submitter(submitter, || dispatch(form, "submit", "")) {
        submitted(form, submitter);
    }
}

/// `f` (a form's `submit` dispatched) with the button that sent it known (`Platform::before`).
fn with_submitter<R>(submitter: Option<NodeId>, f: impl FnOnce() -> R) -> R {
    let before = with(|engine| core::mem::replace(&mut engine.submitter, submitter));
    let out = f();
    with(|engine| engine.submitter = before);
    out
}

/// A tap's default action (D-139, `controls::activation`): a `<details>` opened or closed (its
/// `toggle` fired), a label's control used (a checkbox or radio toggled as its own tap does, a file
/// input's picker opened, a field focused), a file input's picker opened.
fn activate(activation: Activation) {
    match activation {
        Activation::Toggle(details) => {
            with(|engine| {
                if engine.dom.attr(details, "open").is_some() {
                    engine.dom.remove_attr(details, "open");
                } else {
                    engine.dom.set_attr(details, "open", "");
                }
            });
            dispatch(details, "toggle", "");
        }
        Activation::Pick(input) => pick(input),
        Activation::Label(control) => {
            let (tag, kind, checked) = with(|engine| {
                let kind = engine.dom.attr(control, "type").unwrap_or("").to_ascii_lowercase();
                let checked = engine
                    .values
                    .get(&control)
                    .map(|now| now == "true")
                    .unwrap_or_else(|| engine.dom.attr(control, "checked").is_some());
                (engine.dom.tag(control).unwrap_or("").to_string(), kind, checked)
            });
            if with(|engine| engine.dom.attr(control, "disabled").is_some()) {
                return;
            }
            match (tag.as_str(), kind.as_str()) {
                ("input", "checkbox") => {
                    let now = (!checked).to_string();
                    dispatch(control, "click", &now);
                    dispatch(control, "input", &now);
                    dispatch(control, "change", &now);
                }
                ("input", "radio") if !checked => {
                    dispatch(control, "click", "true");
                    dispatch(control, "input", "true");
                    dispatch(control, "change", "true");
                }
                ("input", "radio") => {}
                ("input", "file") => pick(control),
                ("button", _) => {
                    dispatch(control, "click", "");
                }
                _ => {
                    platform().focus(control);
                }
            }
        }
    }
}

/// A file input's picker opened by the phone (its `accept` and `multiple`); what is picked comes
/// back as the input's `files` event (`crate::event`).
fn pick(input: NodeId) {
    let (accept, multiple, disabled) = with(|engine| {
        (
            engine.dom.attr(input, "accept").unwrap_or("").to_string(),
            engine.dom.attr(input, "multiple").is_some(),
            engine.dom.attr(input, "disabled").is_some(),
        )
    });
    if !disabled && !platform().pick(input, &accept, multiple) {
        log(Level::Warn, "rocx: this platform has no file picker");
    }
}

// ---- Requests ----

/// An HTTP request for the running computation or handler (`fetchFor`): its answer, as
/// `{"status":…,"body":…}`, from its calls if in, or asked for now (and it waits).
pub fn fetch_for(method: &str, url: &str, headers: &str, body: &str) -> Result<String, Abort> {
    with(|engine| {
        let tracked = !engine.making().is_some_and(|making| making.untracked > 0);
        if tracked {
            engine.touch(false);
        }
        let key = format!("{method} {url}\n{body}");
        let current = engine.current;
        let known = match current {
            Some(Current::Comp(id)) => {
                engine.comps.get(&id).and_then(|comp| comp.rare().calls.get(&key).copied())
            }
            Some(Current::Handler(id)) => {
                engine.handlers.get(&id).and_then(|handler| handler.calls.get(&key).copied())
            }
            Some(Current::Probe(id)) => {
                engine.probes.get(&id).and_then(|probe| probe.calls.get(&key).copied())
            }
            None => None,
        };
        let seeded = if known.is_none() { engine.nav.answers.get(&key).cloned() } else { None };
        let request = match known {
            Some(request) => request,
            // The server answered it as it made the page's document (D-138): read here, not asked.
            None if seeded.is_some() => {
                let request = engine.id();
                engine.requests.insert(request, Answer::Ok(seeded.unwrap_or_default()));
                match current {
                    Some(Current::Comp(id)) => {
                        if let Some(comp) = engine.comp(id) {
                            comp.rare_mut().calls.insert(key.clone(), request);
                        }
                    }
                    Some(Current::Handler(id)) => {
                        if let Some(handler) = engine.handlers.get_mut(&id) {
                            handler.calls.insert(key.clone(), request);
                        }
                    }
                    Some(Current::Probe(id)) => {
                        if let Some(probe) = engine.probes.get_mut(&id) {
                            probe.calls.insert(key.clone(), request);
                        }
                    }
                    None => {}
                }
                request
            }
            None => {
                let request = engine.id();
                engine.requests.insert(request, Answer::Pending);
                engine.asked.insert(request, Asked::Read);
                let lines: Vec<(String, String)> = headers
                    .lines()
                    .filter_map(|line| line.split_once(": "))
                    .map(|(name, value)| (name.to_string(), value.to_string()))
                    .collect();
                let full = engine.under(url);
                engine.outbox.push((
                    request,
                    method.to_string(),
                    full,
                    lines,
                    if method == "GET" || method == "HEAD" {
                        String::new()
                    } else {
                        body.to_string()
                    },
                ));
                match current {
                    Some(Current::Comp(id)) => {
                        if let Some(comp) = engine.comp(id) {
                            comp.rare_mut().calls.insert(key.clone(), request);
                        }
                    }
                    Some(Current::Handler(id)) => {
                        if let Some(handler) = engine.handlers.get_mut(&id) {
                            handler.calls.insert(key.clone(), request);
                        }
                    }
                    Some(Current::Probe(id)) => {
                        if let Some(probe) = engine.probes.get_mut(&id) {
                            probe.calls.insert(key.clone(), request);
                        }
                    }
                    None => {}
                }
                request
            }
        };
        if let Some(Current::Comp(id)) = current
            && let Some(comp) = engine.comps.get_mut(&id)
        {
            comp.rare_mut().used.insert(key.clone());
            const READERS: [CompKind; 10] = [
                CompKind::Memo,
                CompKind::Text,
                CompKind::Attr,
                CompKind::Flag,
                CompKind::Class,
                CompKind::Optional,
                CompKind::Style,
                CompKind::Html,
                CompKind::Show,
                CompKind::For,
            ];
            if method == "GET"
                && tracked
                && (READERS.contains(&comp.kind) || comp.kind == CompKind::Reaction)
            {
                engine.readers.insert(id);
            }
        }
        match engine
            .requests
            .get(&request)
            .cloned()
            .unwrap_or(Answer::Failed(format!("{method} {url}: lost")))
        {
            Answer::Pending => Err(Abort::Wait(Wait::Request(request))),
            Answer::Failed(why) => Err(Abort::Failed(why, None)),
            Answer::Ok(json) => Ok(json),
        }
    })
}

/// A `<Lazy>` part's code (`Host.part!`, D-254), for the running computation: in, or asked of the
/// platform now, and the computation waits for it as for a read; or it couldn't be had, and the
/// computation fails. What was asked is kept by the computation, as a read is (`calls`), so its run
/// after the answer reads the answer, and an `<Errored>`'s retry, which makes it anew, asks again.
/// The server notes the part instead, for the document (`server::Render::parts`).
pub fn lazy_part(name: &str) -> Result<(), Abort> {
    let key = format!("part {name}");
    // Nothing that changes is read: a case that didn't wait is static (`is_static`).
    let asked = with(|engine| {
        #[cfg(feature = "render")]
        if let Some(render) = engine.server.as_deref_mut() {
            if !render.parts.iter().any(|noted| noted == name) {
                render.parts.push(name.to_string());
            }
            return None;
        }
        let known = match engine.current {
            Some(Current::Comp(id)) => {
                engine.comps.get(&id).and_then(|comp| comp.rare().calls.get(&key).copied())
            }
            Some(Current::Handler(id)) => {
                engine.handlers.get(&id).and_then(|handler| handler.calls.get(&key).copied())
            }
            Some(Current::Probe(id)) => {
                engine.probes.get(&id).and_then(|probe| probe.calls.get(&key).copied())
            }
            None => None,
        };
        Some(known.unwrap_or_else(|| engine.id()))
    });
    let Some(request) = asked else { return Ok(()) };
    let new = with(|engine| !engine.requests.contains_key(&request));
    // Asked of the platform outside the engine's borrow: in already, or on its way.
    if new && platform().part(request, name) {
        return Ok(());
    }
    with(|engine| {
        if new {
            engine.requests.insert(request, Answer::Pending);
            engine.asked.insert(request, Asked::Part);
            match engine.current {
                Some(Current::Comp(id)) => {
                    if let Some(comp) = engine.comp(id) {
                        comp.rare_mut().calls.insert(key, request);
                    }
                }
                Some(Current::Handler(id)) => {
                    if let Some(handler) = engine.handlers.get_mut(&id) {
                        handler.calls.insert(key, request);
                    }
                }
                Some(Current::Probe(id)) => {
                    if let Some(probe) = engine.probes.get_mut(&id) {
                        probe.calls.insert(key, request);
                    }
                }
                None => {}
            }
        }
        match engine.requests.get(&request) {
            Some(Answer::Pending) => Err(Abort::Wait(Wait::Request(request))),
            Some(Answer::Failed(why)) => Err(Abort::Failed(why.clone(), None)),
            Some(Answer::Ok(_)) | None => Ok(()),
        }
    })
}

/// Sends the requests made since the last time (`fetch_for` notes them while it holds the engine).
pub fn send_requests() {
    let (outbox, origin, page) = with(|engine| {
        let outbox = core::mem::take(&mut engine.outbox);
        let origin = crate::url::Url::parse(&engine.origin).map(|url| url.origin);
        // The page the app is on, once it is on one (D-141): a request's `referer`.
        let page = origin
            .as_ref()
            .filter(|_| engine.nav.started)
            .map(|origin| format!("{origin}{}", engine.path));
        (
            outbox
                .into_iter()
                .map(|request| {
                    (matches!(engine.asked.get(&request.0), Some(Asked::Sheet(_))), request)
                })
                .collect::<Vec<_>>(),
            origin,
            page,
        )
    });
    for (sheet, (id, method, url, mut headers, body)) in outbox {
        // As a browser's request says the page it was made on (`Referer`, by the default policy,
        // strict-origin-when-cross-origin: the whole address to the app's server, the origin alone
        // elsewhere): a plain form's answer goes back to the page it was posted from (D-118), `/`
        // without it (D-141).
        if let (Some(page), Some(origin)) = (&page, &origin)
            && !headers.iter().any(|(name, _)| name.eq_ignore_ascii_case("referer"))
        {
            let same = url
                .strip_prefix(origin.as_str())
                .is_some_and(|rest| rest.is_empty() || rest.starts_with(['/', '?', '#']));
            headers
                .push(("referer".into(), if same { page.clone() } else { format!("{origin}/") }));
        }
        // As a page's request carries its site (D-138): a form's post without it is a cross-site one
        // to a server that checks (SvelteKit's check, the app's own).
        if !matches!(method.as_str(), "GET" | "HEAD")
            && let Some(origin) = &origin
            && !headers.iter().any(|(name, _)| name.eq_ignore_ascii_case("origin"))
        {
            headers.push(("origin".into(), origin.clone()));
        }
        // A stylesheet holds the first frame (`native::render`): one its server refuses is given up
        // on at once, as a browser shows the page unstyled when a stylesheet's connection is
        // refused, not after the 3 s a read waits for a server being restarted.
        platform().request(Request { id, method, url, headers, body, retry: !sheet });
    }
}

/// A request's answer, in (on the main thread): what waited for it runs again.
pub fn answered(id: u64, result: Result<Answered, String>) {
    let asked = with(|engine| engine.asked.remove(&id));
    // A phone's read that middleware sent to one of the app's pages (D-160): the app goes there, and
    // the read, its page gone, is let go of below.
    if matches!(asked, Some(Asked::Read))
        && let Ok(answer) = &result
    {
        if answer.redirected {
            crate::nav::redirected_read(&answer.url.clone());
        } else if answer.status == 401 || answer.status == 403 {
            // Refused for who is asking: the page's guard has the say (D-160).
            crate::nav::refused_read();
        }
    }
    match asked {
        Some(Asked::Navigation(navigation)) => crate::nav::answered(navigation, result),
        Some(Asked::Document(to)) => crate::nav::backgrounded(&to, result),
        Some(Asked::LiveSend(items, stream)) => crate::live::sent(items, stream, result),
        Some(Asked::Platform) => platform().answered(id, result),
        // A phone's (`Engine::sheet`): a browser fetches its stylesheets itself.
        Some(Asked::Sheet(href)) if !crate::BROWSER => with(|engine| {
            let sheet = match result {
                // A browser takes a stylesheet only as CSS (a redirect to a sign-in page isn't one).
                Ok(answer)
                    if answer.status == 200
                        && answer.header("content-type").is_none_or(|kind| {
                            kind.to_ascii_lowercase().starts_with("text/css")
                        }) =>
                {
                    Sheet::Loaded(answer.body)
                }
                Ok(answer) if answer.status == 200 => {
                    log(
                        Level::Warn,
                        &format!(
                            "rocx native: the stylesheet {href} wasn't had: {} answered {}",
                            answer.url,
                            answer.header("content-type").unwrap_or("")
                        ),
                    );
                    Sheet::Failed
                }
                Ok(Answered { status, .. }) => {
                    log(
                        Level::Warn,
                        &format!("rocx native: the stylesheet {href} wasn't had: {status}"),
                    );
                    Sheet::Failed
                }
                Err(why) => {
                    log(
                        Level::Warn,
                        &format!("rocx native: the stylesheet {href} wasn't had: {why}"),
                    );
                    Sheet::Failed
                }
            };
            engine.sheets.insert(href, sheet);
        }),
        Some(Asked::Submission { key, id: entry }) => {
            match result {
                Ok(answer) => {
                    let to = answer.header("x-rocx-redirect").map(str::to_string);
                    let revalidating = answer
                        .header("x-rocx-revalidate")
                        .and_then(|value| json::parse(value).and_then(Value::into_strings));
                    let Answered { status, body, url, redirected, .. } = answer;
                    // A redirect of the endpoint's own (`x-rocx-redirect`), or one the client followed
                    // (a middleware's, a plain form's flash back): where the app goes (`sendSubmission`).
                    if to.is_some() || redirected {
                        submission_redirect(&key, entry, to.unwrap_or(url), revalidating);
                        return;
                    }
                    let plain = with(|engine| {
                        engine
                            .submissions
                            .get(&key)
                            .and_then(|source| source.list.iter().find(|each| each.id == entry))
                            .is_some_and(|each| each.plain)
                    });
                    if (200..300).contains(&status) {
                        // Taken (any 2xx: a 204 has no result): the reads the answer names
                        // (`x-rocx-revalidate`, `Router.revalidate!` in the endpoint, D-054), or
                        // every one.
                        revalidate(Finish::Result { key, entry, status, body }, revalidating, None);
                    } else if plain {
                        // A plain form's answer that isn't where to go (a crash, a middleware's
                        // refusal): shown where the form is, as the browser would show it (D-121).
                        let form = with(|engine| {
                            engine
                                .submissions
                                .get(&key)
                                .and_then(|source| source.list.iter().find(|each| each.id == entry))
                                .and_then(|each| each.form)
                        });
                        fail_around(form, &key, status, &body);
                        submission_done(&key, entry, status, body);
                    } else {
                        unread(&key, status, &body);
                        submission_done(&key, entry, status, body);
                    }
                }
                Err(why) => {
                    unread(&key, 0, &why);
                    submission_done(&key, entry, 0, why)
                }
            }
        }
        _ => {
            let waiters = with(|engine| {
                let answer = match result {
                    Ok(Answered { status, body, .. }) => {
                        let mut answer = format!("{{\"status\":{status},\"body\":");
                        json::quote(&body, &mut answer);
                        answer.push('}');
                        Answer::Ok(answer)
                    }
                    Err(why) => Answer::Failed(why),
                };
                // What asked for it went meanwhile (a page left, a run that asks no more): let go of.
                if !engine.requests.contains_key(&id) {
                    return engine
                        .waiters
                        .remove(&Wait::Request(id))
                        .map(|_| Vec::new())
                        .unwrap_or_default();
                }
                engine.requests.insert(id, answer);
                engine.waiters.remove(&Wait::Request(id)).unwrap_or_default()
            });
            wake(waiters);
        }
    }
}

// ---- Timers ----

fn stop_timer(engine: &mut Engine, id: u64) {
    if engine.timers.remove(&id).is_some() {
        engine.platform.clear_timer(id);
    }
}

/// A component's timer (`startTimer`): its handler runs after `ms`, or every `ms`, until it is
/// cleared or what started it is cleaned up.
pub fn start_timer(ms: u64, repeat: bool, callable: Callable) -> u64 {
    with(|engine| {
        engine.touch(false);
        let id = engine.keep(callable);
        if engine.push_cleanup(Cleanup::Timer(id)).is_err() {
            let owner = engine.owner();
            if let Some(owner) = owner.and_then(|owner| engine.comp(owner)) {
                owner.made.kept.push(id);
            }
        }
        let (scope, owner) = (engine.current_scope(), engine.owner());
        engine.timers.insert(id, Timer { repeat, scope, owner });
        engine.platform.timer(id, ms, repeat);
        id
    })
}

/// A timer's time came (on the engine's thread): a component's, or the engine's own (the wait after
/// the channels' stream dropped).
pub fn fired(id: u64) {
    if with(|engine| engine.garbage_call == Some(id)) {
        return sweep_garbage();
    }
    if crate::live::fired(id) {
        return;
    }
    let found = with(|engine| {
        if !engine.kept.contains_key(&id) {
            return None;
        }
        let timer = engine.timers.get(&id)?;
        let found = (timer.repeat, timer.scope.clone(), timer.owner);
        if !timer.repeat {
            engine.timers.remove(&id);
        }
        Some(found)
    });
    let Some((repeat, scope, owner)) = found else { return };
    handle(id, String::new(), scope, owner, None, if repeat { None } else { Some(id) });
}

pub fn clear_timer(id: u64) {
    with(|engine| {
        stop_timer(engine, id);
        if engine.handler().is_some() {
            engine.tasks.push_back(Task::ReleaseKept(id));
        } else {
            engine.release_kept(id);
        }
    });
}

// ---- Titles ----

/// A `<Title>`'s hole says the title (`js_title`): the last one rendered that is still there is
/// the screen's.
pub fn title(text: String) -> Result<(), String> {
    with(|engine| {
        engine.touch(false);
        let Some(Current::Comp(owner)) = engine.current else {
            return Err(
                "a <Title> says the title in its own hole: Html.document_title is rocx's to write"
                    .into(),
            );
        };
        if engine.push_cleanup(Cleanup::Title(owner)).is_err() {
            return Err(
                "a <Title> says the title in its own hole: Html.document_title is rocx's to write"
                    .into(),
            );
        }
        let seq = match engine.comps.get_mut(&owner) {
            Some(comp) => {
                let comp = comp.rare_mut();
                if comp.title_seq == 0 {
                    engine.title_seqs += 1;
                    comp.title_seq = engine.title_seqs;
                }
                comp.title_seq
            }
            None => 0,
        };
        engine.titles.insert(owner, (seq, text));
        show_title(engine);
        Ok(())
    })
}

/// A `<Meta>`, `<Link>` or `<Style>`'s hole says its element (`js_head`, D-054): kept for its
/// computation, until it runs again or goes, for a front end with a `<head>` to show (`head_tags`).
pub fn head(key: String, markup: String) -> Result<(), String> {
    with(|engine| {
        engine.touch(false);
        let Some(Current::Comp(owner)) = engine.current else {
            return Err("a <Meta>, <Link> or <Style> says its element in its own hole: Html.document_head is rocx's to write".into());
        };
        if engine.push_cleanup(Cleanup::Head(owner)).is_err() {
            return Err("a <Meta>, <Link> or <Style> says its element in its own hole: Html.document_head is rocx's to write".into());
        }
        // Its place is the first run's, so running again doesn't move it.
        let seq = match engine.heads.get(&owner) {
            Some((seq, _, _)) => *seq,
            None => {
                engine.head_seqs += 1;
                engine.head_seqs
            }
        };
        engine.heads.insert(owner, (seq, key, markup));
        engine.head_changed = true;
        Ok(())
    })
}

/// The head's elements the page's holes say, in their order (`showHead`): each one's key and
/// markup, the last with a key winning; once they changed (`head_changed`), cleared.
pub fn head_tags(engine: &mut Engine) -> Option<Vec<(String, String)>> {
    if !core::mem::take(&mut engine.head_changed) {
        return None;
    }
    let all =
        sorted_by(engine.heads.values().collect::<Vec<&(u64, String, String)>>(), |(seq, _, _)| {
            *seq
        });
    let mut out: Vec<(String, String)> = Vec::new();
    for (_, key, markup) in all {
        if !key.is_empty()
            && let Some(at) = out.iter().position(|(each, _)| each == key)
        {
            out.remove(at);
        }
        out.push((key.clone(), markup.clone()));
    }
    Some(out)
}

fn show_title(engine: &mut Engine) {
    engine.title =
        engine.titles.values().max_by_key(|(seq, _)| *seq).map(|(_, title)| title.clone());
}

// ---- What the hosted functions do ----

pub fn keep(callable: Callable) -> u64 {
    with(|engine| {
        let id = engine.keep(callable);
        if let Some(making) = engine.making() {
            making.kept.push(id);
        }
        id
    })
}

pub fn signal_new(value: Callable) -> u64 {
    with(|engine| {
        engine.touch(false);
        let id = engine.id();
        engine.signals.insert(id, value);
        if let Some(making) = engine.making() {
            making.signals.push(id);
        }
        id
    })
}

pub fn signal_get(id: u64) -> Result<Callable, String> {
    with(|engine| {
        let mut value = engine.signals.get(&id).copied().ok_or_else(|| {
            "rocx: a signal was read after the part that made it went away".to_string()
        })?;
        engine.track(Source::Signal(id));
        // Inside `update!` (D-094): the handler's own write, not yet applied, if it made one.
        if let Some(handler) = engine.handler()
            && handler.own > 0
            && let Some(written) = own_write(handler, id)
        {
            value = written;
        }
        Ok(roc::retain(value))
    })
}

/// The value a handler's latest write to a signal gave it, not yet applied (an optimistic write's
/// too); none if it wrote none.
fn own_write(handler: &Handler, id: u64) -> Option<Callable> {
    handler.writes.iter().rev().find_map(|write| match write {
        Write::Signal(signal, written) | Write::Optimistic(signal, written) if *signal == id => {
            Some(*written)
        }
        _ => None,
    })
}

/// `Solid.update!` (D-094): the running handler's reads of signals give its own writes from on to
/// off. Only a handler writes, so anywhere else there is nothing to give.
pub fn own_writes(on: bool) {
    with(|engine| {
        if let Some(handler) = engine.handler() {
            handler.own = if on { handler.own + 1 } else { handler.own.saturating_sub(1) };
        }
    });
}

pub fn signal_set(id: u64, value: Callable) -> Result<(), Callable> {
    with(|engine| match engine.handler() {
        Some(handler) => {
            handler.writes.push(Write::Signal(id, value));
            Ok(())
        }
        None => Err(value),
    })
}

pub fn memo_new(runner: Callable) -> u64 {
    let id = with(|engine| {
        engine.touch(false);
        let owner = match engine.current {
            Some(Current::Comp(id)) => Some(id),
            _ => None,
        };
        let scope = engine.current_scope();
        engine.new_comp(CompKind::Memo, runner, owner, scope, Target::None, "")
    });
    run(id);
    id
}

/// A selector (`create_selector!`): its computation, run now and again when what it reads changes.
pub fn selector_new(runner: Callable) -> u64 {
    let id = with(|engine| {
        engine.touch(false);
        let owner = match engine.current {
            Some(Current::Comp(id)) => Some(id),
            _ => None,
        };
        let scope = engine.current_scope();
        engine.new_comp(CompKind::Selector, runner, owner, scope, Target::None, "")
    });
    run(id);
    id
}

/// Whether `key` is the selector's key, tracked by that key alone; waits while the selector does.
pub fn selector_is(id: u64, key: String) -> Result<bool, Abort> {
    with(|engine| {
        engine.touch(true);
        let Some(selector) = engine.comps.get(&id) else {
            return Err(Abort::Failed(
                "rocx: a selector was read after the part that made it went away".into(),
                None,
            ));
        };
        let answer = selector.rare().holds.as_ref().map(|held| *held == key);
        engine.track(Source::Selector(id, key));
        answer.ok_or(Abort::Wait(Wait::Memo(id)))
    })
}

/// The running memo's new value; `same`: a store's selection whose part is what it was (D-053), so
/// its readers aren't told.
pub fn memo_done(value: Callable, same: bool) {
    with(|engine| {
        if let Some(Current::Comp(id)) = engine.current
            && let Some(comp) = engine.comps.get_mut(&id)
        {
            let old = core::mem::replace(&mut comp.next, value);
            roc::release(old);
            comp.same = same;
            return;
        }
        roc::release(value);
    });
}

/// The running memo's value, for `create_memo!` to compare its new one with (D-109), or `fallback`
/// when it has none yet (or failed) (`memo_last!`).
pub fn memo_last(fallback: Callable) -> Callable {
    with(|engine| {
        engine.counts.selections += 1;
        let last = match engine.current {
            Some(Current::Comp(id)) => engine
                .comps
                .get(&id)
                .filter(|comp| {
                    comp.kind == CompKind::Memo
                        && comp.state == MemoState::Ok
                        && !comp.value.is_null()
                })
                .map(|comp| comp.value),
            _ => None,
        };
        match last {
            Some(value) => {
                roc::release(fallback);
                roc::retain(value)
            }
            None => fallback,
        }
    })
}

/// A signal's value with the running handler's own write, not yet applied, if it made one: a
/// store's setter starts from it, so two in one handler compose (`signal_latest!`, D-053).
/// Untracked.
pub fn signal_latest(id: u64) -> Result<Callable, String> {
    with(|engine| {
        let mut value = engine.signals.get(&id).copied().ok_or_else(|| {
            "rocx: a signal was read after the part that made it went away".to_string()
        })?;
        if let Some(written) = engine.handler().and_then(|handler| own_write(handler, id)) {
            value = written;
        }
        Ok(roc::retain(value))
    })
}

/// `create_optimistic!`'s write (D-054): applied with the handler's writes, held by their
/// transition.
pub fn optimistic_set(id: u64, value: Callable) -> Result<(), Callable> {
    with(|engine| match engine.handler() {
        Some(handler) => {
            handler.writes.push(Write::Optimistic(id, value));
            Ok(())
        }
        None => Err(value),
    })
}

/// `create_optimistic_store!`'s write (D-181): a guess, applied with the handler's writes, held by
/// their transition.
pub fn guess(id: u64, value: Callable) -> Result<(), Callable> {
    with(|engine| match engine.handler() {
        Some(handler) => {
            handler.writes.push(Write::Guess(id, value));
            Ok(())
        }
        None => Err(value),
    })
}

/// An optimistic store's guess held now, by its place in the order written (0 the first), tracked
/// as a read of the store's signal; `fallback` past the last (`guess_at!`, D-181).
pub fn guess_at(id: u64, index: u64, fallback: Callable) -> Callable {
    with(|engine| {
        engine.touch(true);
        engine.track(Source::Signal(id));
        match engine.guesses.get(&id).and_then(|writes| writes.get(index as usize)) {
            Some((write, _)) => {
                roc::release(fallback);
                roc::retain(*write)
            }
            None => fallback,
        }
    })
}

/// `Router.revalidate!` in a handler (D-054): the reads of those URLs read again once it is done.
pub fn revalidate_keys(keys: String) -> Result<(), String> {
    let keys = json::parse(&keys)
        .and_then(Value::into_strings)
        .ok_or_else(|| format!("Router.revalidate!: not a list of strings: {keys}"))?;
    with(|engine| {
        match engine.handler() {
        Some(handler) => {
            handler.writes.push(Write::Revalidate(keys));
            Ok(())
        }
        None => Err("Router.revalidate! reads again from a handler (an event, a timer, an effect's apply), not while computing".into()),
    }
    })
}

/// `Router.navigate!` (D-040), from a handler: once it is done, as its writes are (`js_navigate`).
pub fn navigate(to: String, replace: bool, scroll: bool) -> Result<(), String> {
    with(|engine| match engine.handler() {
        Some(handler) => {
            handler.writes.push(Write::Navigate { to, replace, scroll });
            Ok(())
        }
        None => Err(format!(
            "Router.navigate!(\"{to}\") is a handler's: call it from an event, a timer or an effect's apply, not while computing (render <Navigate> to send the visitor elsewhere as a page renders)"
        )),
    })
}

/// `Router.is_routing!`: tracked.
pub fn is_routing() -> bool {
    with(|engine| {
        engine.touch(true);
        engine.track(Source::Routing);
        engine.nav.routing
    })
}

/// `Router.use_before_leave!` (D-040): a listener owned by what is running (it goes when that goes),
/// asked before each navigation and back (`nav::may_leave`).
pub fn before_leave(runner: Callable) -> Result<(), Callable> {
    with(|engine| {
        engine.touch(false);
        let Some(Current::Comp(owner)) = engine.current else { return Err(runner) };
        if engine.comps.get(&owner).is_none_or(|comp| comp.making.is_none()) {
            return Err(runner);
        }
        let kept = engine.keep(runner);
        let id = engine.id();
        let scope = engine.current_scope();
        engine.nav.listeners.push(crate::nav::Listener {
            id,
            runner: kept,
            scope,
            owner: Some(owner),
        });
        let _ = engine.push_cleanup(Cleanup::Leave(id));
        Ok(())
    })
}

/// `Leave.retry!`: once the handler is done, as `navigate!` is.
pub fn leave_retry(id: u64, force: bool) -> Result<(), String> {
    with(|engine| {
        match engine.handler() {
        Some(handler) => {
            handler.writes.push(Write::LeaveRetry(id, force));
            Ok(())
        }
        None => Err("Leave.retry! is a handler's: call it from an event, a timer or an effect's apply, not while computing".into()),
    }
    })
}

/// The flash the page came with (`js_flash`): what reads it runs again when a navigation brings
/// another (D-119).
pub fn flash() -> String {
    with(|engine| {
        if let Some(Current::Comp(id)) = engine.current
            && !engine.nav.flash_readers.contains(&id)
        {
            engine.nav.flash_readers.push(id);
        }
        engine.nav.flash.clone()
    })
}

/// `retry!` (D-054): a submission sent again, once the handler is done.
pub fn submission_retry(key: String, id: u64) {
    later(Write::Retried(key, id));
}

pub fn memo_get(id: u64) -> Result<Callable, Abort> {
    with(|engine| {
        if let Some(Current::Probe(probe)) = engine.current
            && let Some(probe) = engine.probes.get_mut(&probe)
            && !probe.memos.contains(&id)
        {
            probe.memos.push(id);
        }
        engine.track(Source::Memo(id));
        let Some(memo) = engine.comps.get(&id) else {
            return Err(Abort::Failed(
                "rocx: a memo was read after the part that made it went away".into(),
                None,
            ));
        };
        if memo.state == MemoState::Failed {
            return Err(Abort::Failed(memo.error.clone(), Some(id)));
        }
        if !memo.value.is_null() {
            return Ok(roc::retain(memo.value));
        }
        Err(Abort::Wait(Wait::Memo(id)))
    })
}

pub fn refresh_probe(callable: Callable) {
    let memos = probe(callable);
    roc::release(callable);
    for memo in memos {
        later(Write::Refresh(memo));
    }
}

pub fn is_pending(callable: Callable) -> bool {
    with(|engine| engine.touch(true));
    let memos = probe(callable);
    let answer = pending(&memos);
    with(|engine| {
        let tracked = engine.making().is_some_and(|making| making.untracked == 0);
        if !tracked {
            roc::release(callable);
            return answer;
        }
        let id = engine.keep(callable);
        if let Some(making) = engine.making() {
            making.kept.push(id);
            making.queries.push(Query { probe: id, memos: memos.clone(), answer });
        }
        for memo in memos {
            engine.track(Source::Pending(memo));
        }
        answer
    })
}

pub fn event_value() -> String {
    with(|engine| engine.handler().map(|handler| handler.event.clone()).unwrap_or_default())
}

/// The integers an event's value is written as (`x,y,…`, D-233): the first `count`, each that
/// isn't one (or isn't there) 0, as `U64.from_str(part) ?? 0` read them in Roc.
pub fn event_numbers<T: core::str::FromStr + Default>(value: &str, count: usize) -> Vec<T> {
    let mut parts = value.split(',');
    (0..count)
        .map(|_| parts.next().and_then(|part| part.parse().ok()).unwrap_or_default())
        .collect()
}

/// A share of a whole the runtime writes in `whole`ths (a thousand, ten thousand), as a `Dec`'s
/// 10^18ths: past the whole is the whole.
pub fn event_share(parts: u64, whole: u64) -> i128 {
    i128::from(parts.min(whole)) * (1_000_000_000_000_000_000 / i128::from(whole))
}

/// What a drag carries or the files given (`.data`, `.files`, D-233): the runtime's JSON, an
/// array of objects, each with these string fields (and `size`, a whole number, for a file).
/// Empty when it isn't that, as Roc's `Json.parse` into the list was.
pub fn event_records(
    value: &str,
    fields: &[&str],
    numbers: &[&str],
) -> Vec<(Vec<String>, Vec<u64>)> {
    let Some(json::Value::Array(items)) = json::parse(value) else { return Vec::new() };
    let mut out = Vec::with_capacity(items.len());
    for item in &items {
        let texts: Option<Vec<String>> =
            fields.iter().map(|field| item.get(field)?.as_str().map(str::to_string)).collect();
        let whole: Option<Vec<u64>> =
            numbers.iter().map(|field| item.get(field)?.as_u64()).collect();
        match (texts, whole) {
            (Some(texts), Some(whole)) => out.push((texts, whole)),
            _ => return Vec::new(),
        }
    }
    out
}

pub fn boundary() -> u64 {
    with(|engine| match engine.current {
        Some(Current::Comp(id)) => {
            engine.comps.get(&id).and_then(|comp| comp.rare().boundary).unwrap_or(0)
        }
        _ => 0,
    })
}

pub fn problem() -> String {
    with(|engine| {
        let boundary = match engine.current {
            Some(Current::Comp(id)) => engine.comps.get(&id).and_then(|comp| comp.rare().boundary),
            _ => None,
        };
        boundary
            .and_then(|boundary| engine.boundaries.get(&boundary))
            .and_then(|errored| errored.failed.clone())
            .unwrap_or_default()
    })
}

pub fn retry(id: u64) {
    later(Write::Retry(id));
}

pub fn for_new() -> u64 {
    with(|engine| {
        let id = engine.id();
        engine.lists.insert(id, List::default());
        id
    })
}

pub fn row_index(list: u64, key: String) -> u64 {
    with(|engine| {
        let index =
            engine.lists.get(&list).and_then(|list| list.indexes.get(&key).copied()).unwrap_or(0);
        engine.track(Source::Index(list, key));
        index
    })
}

/// A row's item; `same`: it is `==` the one the row had (`<For compared>`, D-053), so the row isn't
/// told (it keeps the newest). Answers whether the list has a row of that key already.
pub fn row_set(list: u64, key: &str, value: Callable, same: bool) -> bool {
    with(|engine| {
        let Some(list_now) = engine.lists.get_mut(&list) else {
            roc::release(value);
            return false;
        };
        // Whether the page shows a row of that key already (it has its row, not only an item a
        // run that stopped early left): the list's run then makes no box to make it again, and
        // `settle_for` has none to let go of.
        let known = list_now.rows.contains_key(key);
        // A row there already keeps its key: the key is copied for a new row, and to tell the
        // readers of one whose item changed, not each time the list is read again.
        match list_now.items.get_mut(key) {
            None => {
                list_now.items.insert(key.to_string(), value);
            }
            Some(item) => {
                roc::release(core::mem::replace(item, value));
                if !same {
                    engine.schedule_observers(&Source::Item(list, key.to_string()));
                }
            }
        }
        known
    })
}

/// A row's item, untracked, for a `<For compared>` to compare its new one with, or `fallback` for a
/// new row (`row_last!`, D-053).
pub fn row_last(list: u64, key: &str, fallback: Callable) -> Callable {
    with(|engine| match engine.lists.get(&list).and_then(|list| list.items.get(key).copied()) {
        Some(value) => {
            roc::release(fallback);
            roc::retain(value)
        }
        None => fallback,
    })
}

pub fn row_get(list: u64, key: String) -> Result<Callable, String> {
    with(|engine| {
        let item = engine
            .lists
            .get(&list)
            .and_then(|list| list.items.get(&key).copied())
            .ok_or_else(|| format!("rocx: no row {key} in its <For>"))?;
        engine.track(Source::Item(list, key));
        Ok(roc::retain(item))
    })
}

/// A `.map`'s keys as its rows take them (`row_keys!`, D-232): each once, the second of two equal
/// keys `<key>#1`, the third `<key>#2`, and so on, so that equal keys are rows of their own. `None`
/// when no two are equal, as they mostly aren't: the list Roc gave is then the answer, untouched.
pub fn row_keys(keys: &[&str]) -> Option<Vec<String>> {
    let mut seen: HashMap<&str, u64> = HashMap::default();
    seen.reserve(keys.len());
    let mut repeated = false;
    for key in keys {
        let count = seen.entry(key).or_insert(0);
        repeated |= *count > 0;
        *count += 1;
    }
    if !repeated {
        return None;
    }
    seen.clear();
    let made = keys.iter().map(|key| {
        let count = seen.entry(key).or_insert(0);
        let made = if *count == 0 { (*key).to_string() } else { format!("{key}#{count}") };
        *count += 1;
        made
    });
    Some(made.collect())
}

pub fn context_value(value: Callable) -> u64 {
    keep(value)
}

pub fn context_find(name: &str) -> u64 {
    with(|engine| engine.current_scope().contexts.get(name).copied().unwrap_or(0))
}

pub fn context_get(id: u64) -> Result<Callable, String> {
    with(|engine| {
        engine.kept.get(&id).copied().map(roc::retain).ok_or_else(|| {
            "rocx: a context's value was read after what provided it went".to_string()
        })
    })
}

/// Whether a computation is an `if`'s or `match`'s part picking its branch (D-070), or made by one
/// as it does: up to the first component, which reads for itself (`choosing`).
fn choosing(engine: &Engine, id: u64) -> bool {
    let mut at = Some(id);
    while let Some(id) = at {
        let Some(comp) = engine.comps.get(&id) else { return false };
        if comp.choosing {
            return true;
        }
        if comp.kind == CompKind::Component {
            return false;
        }
        at = comp.owner;
    }
    false
}

/// `Router.location!` (`js_location`): a source the computation reading it tracks, so a navigation
/// runs it again (D-040, D-138). A component's body, or a read inside `untrack!`, reads it once: the
/// level it is in is made anew when it changes (`nav::read_once`).
pub fn location() -> String {
    with(|engine| {
        read_location(engine);
        engine.path.clone()
    })
}

/// `Router.page!` (D-226): which of the app's pages the document on screen is, by its number, or
/// one no list is as long as where the document named none. Read as where the app is is read
/// (`location`): what reads it runs again after a navigation.
pub fn page() -> u64 {
    with(|engine| {
        read_location(engine);
        engine.nav.page.map_or(NO_PAGE, u64::from)
    })
}

/// The number that is no page's (`Router.no_page`): what `Router.page!` answers where the document
/// names none, and what a root says where no page is.
pub const NO_PAGE: u64 = u32::MAX as u64;

/// The page a number names (`Router.set_page!`): none for `NO_PAGE`, or a number no document writes.
pub fn page_named(number: u64) -> Option<u32> {
    u32::try_from(number).ok().filter(|&page| u64::from(page) != NO_PAGE)
}

/// Where the app is, read by the current computation: tracked, or read once (`location`).
fn read_location(engine: &mut Engine) {
    engine.touch(true);
    engine.track(Source::Location);
    if let Some(Current::Comp(id)) = engine.current
        && let Some(comp) = engine.comps.get(&id)
        && !choosing(engine, id)
        && (comp.kind == CompKind::Component
            || comp.untracked
            || comp.making.as_ref().is_some_and(|making| making.untracked > 0))
    {
        let level = comp.scope.level;
        crate::nav::read_once(engine, level);
    }
}

/// `Browser.call!(name, arg)`, once the handler is done: the platform's (a plugin's native half, a
/// page function apps register). Any other is logged, as the browser logs an effect no script
/// registered.
fn call(name: &str, arg: &str) {
    if platform().call(name, arg) {
        return;
    }
    let plugin = name.split_once('.').map(|(plugin, _)| plugin);
    let said = match plugin {
        Some(plugin) => format!("the {plugin} plugin has no native half on this platform"),
        None => "this platform has no native handler by that name".to_string(),
    };
    log(Level::Error, &format!("rocx native: no native handler is called {name}: {said}"));
}

pub fn browser_call(name: String, arg: String) -> Result<(), String> {
    with(|engine| match engine.handler() {
        Some(handler) => {
            handler.writes.push(Write::Effect(name, arg));
            Ok(())
        }
        None => Err(format!(
            "Browser.call!(\"{name}\") is a handler's: call it from an event, a frame or a timer, not while computing"
        )),
    })
}

pub fn effect_new(runner: Callable) -> Result<(), String> {
    let id = with(|engine| {
        engine.touch(false);
        let owner = match engine.current {
            Some(Current::Comp(id)) if engine.comps.get(&id).is_some_and(|comp| comp.making.is_some()) => id,
            _ => return Err("create_effect! is made in a component or a computation, not in a handler or an effect's apply: nothing would own it".to_string()),
        };
        let scope = engine.current_scope();
        Ok(engine.new_comp(CompKind::Reaction, runner, Some(owner), scope, Target::None, ""))
    });
    match id {
        Ok(id) => {
            run(id);
            Ok(())
        }
        Err(why) => {
            roc::release(runner);
            Err(why)
        }
    }
}

pub fn effect_options(render: bool, error_box: u64) {
    with(|engine| {
        if let Some(Current::Comp(id)) = engine.current
            && let Some(comp) = engine.comps.get_mut(&id)
            && comp.kind == CompKind::Reaction
        {
            let rare = comp.rare_mut();
            rare.render = render;
            rare.on_error = error_box;
        }
    });
}

pub fn cleanup(runner: Callable) -> Result<(), String> {
    let refused = with(|engine| {
        engine.touch(false);
        let id = engine.keep(runner);
        match engine.push_cleanup(Cleanup::Kept(id)) {
            Ok(()) => false,
            Err(_) => {
                engine.kept.remove(&id);
                true
            }
        }
    });
    if refused {
        roc::release(runner);
        return Err("on_cleanup! is called in a component, a computation or an effect: in a handler, nothing would ever run it".into());
    }
    Ok(())
}

pub fn untrack(on: bool) {
    with(|engine| {
        if let Some(making) = engine.making() {
            making.untracked =
                if on { making.untracked + 1 } else { making.untracked.saturating_sub(1) };
        }
    });
}

pub fn read_at(place: String) -> String {
    with(|engine| core::mem::replace(&mut engine.place, place))
}

pub fn warn(key: &str, message: &str) {
    with(|engine| engine.warn_once(key, message));
}

#[cfg(test)]
mod tests {
    #[test]
    fn an_events_value_is_read_as_the_runtime_writes_it() {
        assert_eq!(event_numbers::<u64>("120,0,800,600", 4), vec![120, 0, 800, 600]);
        assert_eq!(
            event_numbers::<u64>("120,x", 4),
            vec![120, 0, 0, 0],
            "what isn't a number, or isn't there, is 0"
        );
        assert_eq!(event_numbers::<u64>("", 2), vec![0, 0]);
        assert_eq!(event_numbers::<i64>("250,1000,-3,120", 4), vec![250, 1000, -3, 120]);
        assert_eq!(
            event_share(250, 1000),
            250_000_000_000_000_000,
            "a quarter, in a Dec's 10^18ths"
        );
        assert_eq!(
            event_share(1500, 1000),
            1_000_000_000_000_000_000,
            "past the whole is the whole"
        );
        assert_eq!(event_share(5000, 10000), 500_000_000_000_000_000);
        assert_eq!(
            event_records(
                r#"[{"type":"text/uri-list","value":"https://example.com/"}]"#,
                &["type", "value"],
                &[]
            ),
            vec![(vec!["text/uri-list".to_string(), "https://example.com/".to_string()], vec![])]
        );
        assert_eq!(
            event_records(
                r#"[{"name":"a.png","type":"image/png","size":3,"url":"blob:x"}]"#,
                &["name", "type", "url"],
                &["size"]
            ),
            vec![(
                vec!["a.png".to_string(), "image/png".to_string(), "blob:x".to_string()],
                vec![3]
            )]
        );
        assert_eq!(event_records("", &["type"], &[]), vec![], "not JSON");
        assert_eq!(event_records(r#"[{"type":1}]"#, &["type"], &[]), vec![], "not the shape");
    }

    #[test]
    fn a_maps_keys_are_each_once_equal_ones_numbered_after_the_first() {
        assert_eq!(row_keys(&["a", "b", "c"]), None, "none equal: the list as it was");
        assert_eq!(row_keys(&[]), None);
        assert_eq!(
            row_keys(&["a", "b", "a", "a"]),
            Some(vec!["a".to_string(), "b".to_string(), "a#1".to_string(), "a#2".to_string()])
        );
        assert_eq!(
            row_keys(&["7", "7", "8", "8"]),
            Some(vec!["7".to_string(), "7#1".to_string(), "8".to_string(), "8#1".to_string()])
        );
    }

    use super::*;

    #[test]
    fn keys_match_as_runtime_js_matches_them() {
        // Ctrl held, Mod with it (a phone's Keys.kt, a browser off macOS).
        let k = KeyPress::of("01001k\tKeyK");
        assert!(
            k.matches("Mod+K") && k.matches("Ctrl+k") && !k.matches("K") && !k.matches("Meta+K")
        );
        assert_eq!(k.keys(), "01001k");
        let meta = KeyPress::of("00010k\tKeyK");
        assert!(meta.matches("Meta+K") && !meta.matches("Mod+K"));
        // A browser on macOS: Mod is Meta.
        let mac = KeyPress::of("00011k\tKeyK");
        assert!(mac.matches("Mod+K") && mac.matches("Meta+K") && !mac.matches("Ctrl+K"));
        assert_eq!(mac.keys(), "00011k");
        // Ctrl alone on a Mac (Mod not held): not Mod+K.
        let ctrl_on_mac = KeyPress::of("01000k\tKeyK");
        assert!(!ctrl_on_mac.matches("Mod+K") && ctrl_on_mac.matches("Ctrl+K"));
        let enter = KeyPress::of("Enter");
        assert!(enter.matches("Enter") && !enter.matches("Shift+Enter"));
        assert!(KeyPress::of("10000Enter\tEnter").matches("Shift+Enter"));
        // A layout that types something else there: the key in its place.
        assert!(KeyPress::of("01001л\tKeyK").matches("Mod+K"));
        assert!(KeyPress::of("00000/\tSlash").matches("/"));
        assert!(KeyPress::of("10000Shift\tShiftLeft").matches("Shift"), "a modifier's own key");
        assert!(KeyPress::of("00000ArrowDown\tArrowDown").matches("ArrowDown"));
    }

    /// An element's attributes as its markup's JSON has them (`[kind, name, value]` each).
    fn attrs(json: &str) -> Vec<Vec<Value>> {
        let parsed = json::parse(json).unwrap_or(Value::Null);
        parsed.as_array().into_iter().flatten().filter_map(Value::as_array).cloned().collect()
    }

    #[test]
    fn a_class_the_markup_only_writes_keeps_no_order() {
        let mut dom = Dom::new(false);
        let order = |dom: &mut Dom, json: &str| {
            let attrs = attrs(json);
            let all: Vec<&Vec<Value>> = attrs.iter().collect();
            (markup_order(dom, &all, true).is_some(), written_class(&all))
        };
        // A row's `<a class="lbl" on:click={…}>`: its class is an attribute like any other.
        assert_eq!(
            order(&mut dom, r#"[["v","class","lbl big"],["on","click",7],["v","href","/a"]]"#),
            (false, Some("lbl big".to_string()))
        );
        // Written twice, and one written only when it isn't empty: joined as its parts would be.
        assert_eq!(
            order(&mut dom, r#"[["v","class","a"],["o","class",""],["o","class","b"]]"#),
            (false, Some("a b".to_string()))
        );
        // `class=""` is written, empty; `class=?{""}` alone isn't.
        assert_eq!(order(&mut dom, r#"[["v","class",""]]"#), (false, Some(String::new())));
        assert_eq!(order(&mut dom, r#"[["o","class",""]]"#), (false, None));
        assert_eq!(order(&mut dom, r#"[["v","id","x"]]"#), (false, None));
        // A part of the class computed, a `class:name`, a flag, a style, a computed attribute: the
        // markup's order is kept, and the class is made from its parts.
        for needs in [
            r#"[["v","class","a"],["co","on",3]]"#,
            r#"[["v","class","a"],["ci","on",true]]"#,
            r#"[["vo","class",3]]"#,
            r#"[["v","class","a"],["f","hidden",true]]"#,
            r#"[["v","class","a"],["v","style","color: red"]]"#,
            r#"[["v","id","x"],["vo","title",3]]"#,
            // What navigation reads: the attributes the markup names beside a class.
            r#"[["v","class","a"],["o","aria-current",""]]"#,
        ] {
            assert!(order(&mut dom, needs).0, "{needs}");
        }
        // A template's copy whose part, written as it is, comes before a written attribute: set
        // after it, so the order is kept for `Dom::reorder` to put them as the markup has them.
        let row = attrs(r#"[["v","class","row"],["v","x","40"],["v","dy","0.32em"]]"#);
        let all: Vec<&Vec<Value>> = row.iter().collect();
        assert!(markup_order(&mut dom, &all, false).is_some());
        assert!(markup_order(&mut dom, &all, true).is_none());
        // With no class too.
        let bare = attrs(r#"[["v","x","40"],["v","dy","0.32em"]]"#);
        let all: Vec<&Vec<Value>> = bare.iter().collect();
        assert!(markup_order(&mut dom, &all, false).is_some());
        assert!(markup_order(&mut dom, &all, true).is_none());
    }

    #[test]
    fn a_computation_fits_its_slot() {
        // What a browser's allocator gives is a slot of one of its sizes (256 and 64 bytes among
        // them): the sizes its build checks (`Comp`, `dom::Node`), said here for the machine the
        // tests run on, where a pointer is twice the size.
        assert!(size_of::<Comp>() <= 512, "{}", size_of::<Comp>());
        assert!(size_of::<crate::dom::Node>() <= 128, "{}", size_of::<crate::dom::Node>());
        // One with nothing rare reads a blank one, and has none made by reading.
        let comp = Comp::new(
            CompKind::Text,
            core::ptr::null_mut(),
            Scope::default(),
            Target::None,
            Rc::from(""),
        );
        assert!(comp.rare().calls.is_empty() && comp.rare().part.is_none());
        assert!(comp.rare.is_none());
    }

    #[test]
    fn a_templates_text_slot_is_filled_where_it_stands() {
        init(Rc::new(crate::platform::Quiet), String::new(), "/".into());
        let id = template("test:0".into()) / 2;
        // A slot alone in its cell, one after a text, one that takes markup.
        let skeleton = concat!(
            r#"{"t":"e","tag":"tr","a":[["v","class","row"]],"c":["#,
            r#"{"t":"e","tag":"td","a":[],"c":[{"t":"?"}]},{"t":"s","v":" "},"#,
            r#"{"t":"e","tag":"td","a":[],"c":[{"t":"s","v":"Hello "},{"t":"?"}]},"#,
            r#"{"t":"e","tag":"td","a":[],"c":[{"t":"?"}]}]}"#
        );
        let parsed = json::parse(skeleton).unwrap_or(Value::Null);
        let mut html = String::new();
        template_html(&parsed, &mut html);
        assert_eq!(
            html, r#"<tr class="row"><td> </td> <td>Hello <!----></td><td> </td></tr>"#,
            "a slot between elements or alone is a text of one space; beside a text, a comment"
        );
        let copy = format!(
            r#"{{"t":"tpl","s":{id},"k":{skeleton},"p":[{{"t":"s","v":"one"}},{{"t":"s","v":"two"}},{{"t":"e","tag":"b","a":[],"c":[]}}]}}"#
        );
        let before = with(|engine| engine.dom.nodes.len());
        let row = build(&json::parse(&copy).unwrap_or(Value::Null), None, &Scope::default());
        with(|engine| {
            let dom = &engine.dom;
            let cells: Vec<NodeId> =
                dom.children(row).filter(|&child| dom.tag(child) == Some("td")).collect();
            let inside = |cell: NodeId| dom.children(cell).collect::<Vec<_>>();
            // Its text put in the slot's own node: the cell's one child, made with the skeleton.
            let [first] = inside(cells[0])[..] else { panic!("one child") };
            assert_eq!(dom.text_of(first), "one");
            // A comment's slot: the text made, and put in the comment's place.
            let [hello, second] = inside(cells[1])[..] else { panic!("two children") };
            assert_eq!((dom.text_of(hello), dom.text_of(second)), ("Hello ", "two"));
            // Markup in a text slot takes the slot's place, as it takes a comment's.
            let [third] = inside(cells[2])[..] else { panic!("one child") };
            assert_eq!(dom.tag(third), Some("b"));
            // The row, three cells, two texts and three slots; then one text and one element made:
            // the first part made nothing.
            assert_eq!(dom.nodes.len() - before, 9 + 2);
        });
        let _ = take();
    }

    #[test]
    fn a_templates_copy_has_its_attributes_in_the_markups_order() {
        init(Rc::new(crate::platform::Quiet), String::new(), "/".into());
        let names = |skeleton: &str, site: &str| {
            let id = template(site.into()) / 2;
            let copy = format!(r#"{{"t":"tpl","s":{id},"k":{skeleton},"p":[["v","x","40"]]}}"#);
            let made = build(&json::parse(&copy).unwrap_or(Value::Null), None, &Scope::default());
            with(|engine| {
                let names: Vec<String> =
                    engine.dom.attributes(made).iter().map(|(name, _)| name.to_string()).collect();
                (names.join(" "), engine.dom.order(made).is_some())
            })
        };
        // A part written as it is before a written attribute, which the skeleton set first: the
        // markup's order is kept, with no class too.
        let before = r#"{"t":"e","tag":"text","a":[["?"],["v","dy","0.3em"]],"c":[]}"#;
        assert_eq!(names(before, "order:0"), ("x dy".to_string(), true));
        // After it: set in the markup's order, so none is kept.
        let after = r#"{"t":"e","tag":"text","a":[["v","dy","0.3em"],["?"]],"c":[]}"#;
        assert_eq!(names(after, "order:1"), ("dy x".to_string(), false));
        let _ = take();
    }

    #[test]
    fn a_computed_class_keeps_the_class_names_on_beside_it() {
        // First run: the static `class:name`s fill wrote stay.
        assert_eq!(whole_class("dashed", "", "tile big"), "tile big dashed");
        // A new value: the old one's names go, a `class:name` that is on stays.
        assert_eq!(whole_class("dot waiting on", "dot waiting", "dot out"), "dot out on");
        assert_eq!(whole_class("dot waiting", "dot waiting", "dot waiting"), "dot waiting");
        assert_eq!(whole_class("a on", "a", ""), "on");
    }

    /// A platform that counts what it was asked, for the tests below.
    struct Counting(core::cell::Cell<u32>);

    impl Platform for Counting {
        fn epoch_ms(&self) -> u64 {
            0
        }
        fn now(&self) -> f64 {
            0.0
        }
        fn random(&self) -> u64 {
            1
        }
        fn log(&self, _level: Level, _text: &str) {
            self.0.set(self.0.get() + 1);
        }
        fn request(&self, _request: Request) {}
        fn stream(&self, _id: u64, _url: &str, _headers: &[(String, String)]) {}
        fn stop_stream(&self, _id: u64) {}
        fn timer(&self, _id: u64, _ms: u64, _repeat: bool) {}
        fn clear_timer(&self, _id: u64) {}
    }

    #[test]
    fn an_engine_is_taken_out_and_put_back() {
        let first = Rc::new(Counting(core::cell::Cell::new(0)));
        let second = Rc::new(Counting(core::cell::Cell::new(0)));
        init(first.clone(), "http://a.example".into(), "/".into());
        let one = with(|engine| engine.instance);
        with(|engine| engine.path = "/one".into());
        // A render paused: its engine taken out, another made and run meanwhile.
        let paused = take().expect("the engine just made");
        assert!(!started(), "none while it is out");
        assert!(platform_now().is_none());
        init(second.clone(), "http://b.example".into(), "/two".into());
        let two = with(|engine| engine.instance);
        assert_ne!(one, two);
        // Saying something reaches the current engine's platform, even inside its borrow.
        with(|_| log(Level::Info, "said"));
        assert_eq!((first.0.get(), second.0.get()), (0, 1));
        // The first put back: the second is answered, to be put back later.
        let other = put(paused).expect("the second was current");
        assert!(is(one) && !is(two));
        assert_eq!(with(|engine| engine.path.clone()), "/one");
        log(Level::Info, "said again");
        assert_eq!((first.0.get(), second.0.get()), (1, 1));
        assert_eq!(other.instance, two);
        let _ = take();
    }

    #[test]
    fn a_table_left_mostly_empty_gives_its_room_back() {
        // One that held many: the room for twice what is left, kept.
        let mut many: HashMap<u64, u64> = HashMap::default();
        many.extend((0..40_000).map(|id| (id, id)));
        many.retain(|id, _| *id < 100);
        let was = many.capacity();
        slim(&mut many);
        assert!(many.capacity() < was / 8 && many.capacity() >= 200, "{}", many.capacity());
        assert_eq!(many.get(&99), Some(&99));
        // One still an eighth full or more, and one that was never big: as they were.
        let mut used: HashMap<u64, u64> = HashMap::default();
        used.extend((0..40_000).map(|id| (id, id)));
        used.retain(|id, _| *id < 10_000);
        let mut small: HashMap<u64, u64> = HashMap::default();
        small.extend((0..5_000).map(|id| (id, id)));
        small.clear();
        let (used_was, small_was) = (used.capacity(), small.capacity());
        slim(&mut used);
        slim(&mut small);
        assert_eq!((used.capacity(), small.capacity()), (used_was, small_was));
    }
}
