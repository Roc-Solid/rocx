//! A page: the stand-in app (`app.rs`) mounted on an engine of its own, with a platform that
//! records what the engine asks of it (`Recorder`), driven as a front end drives it: events, a
//! request's answer, a timer, each followed by what a front end does after (`Page::pump`).
//!
//! Two front ends: a phone's (`Page::phone`), which reads the engine's document itself, as
//! rocx-native does; and a browser's (`Page::browser`), whose changes the engine records as ops for
//! the page's JavaScript (`Dom::ops`), read back here batch by batch (`Batch`): what was made, what
//! was moved. A browser's page can also be started claiming a server's render (`Page::hydrating`).

use super::app::{self, Html};
use crate::dom::{Kind, NodeId};
use crate::engine;
use crate::forms::Picked;
use crate::platform::{Answered, Fault, Level, Platform, Request};
use crate::prelude::*;
use core::cell::{Cell, RefCell};
use std::sync::{Mutex, MutexGuard, PoisonError};

/// Roc's memory (rocx-memory: its frames, its notes of what a run allocates) is the process's, and
/// calls into Roc are one at a time: so is a page, whichever test thread it is on.
static ONE: Mutex<()> = Mutex::new(());

std::thread_local! {
    /// Whether this thread has a page up: a second would wait for the first's turn forever.
    static UP: Cell<bool> = const { Cell::new(false) };
}

/// A page's turn with Roc's memory: `ONE` held, and this thread's page up, until it is dropped.
struct Turn {
    _one: MutexGuard<'static, ()>,
}

impl Turn {
    /// The turn, once every other thread's page is down. A test whose page panicked has its lock
    /// poisoned as it unwinds: the next page takes it all the same, as nothing it guards is left
    /// half done (each page starts its own engine and app).
    fn take() -> Turn {
        if UP.with(|up| up.replace(true)) {
            panic!("rocx engine's tests: a page is up on this thread already; drop it first");
        }
        Turn { _one: ONE.lock().unwrap_or_else(PoisonError::into_inner) }
    }
}

impl Drop for Turn {
    fn drop(&mut self) {
        UP.with(|up| up.set(false));
    }
}

/// What the engine asked of its platform, for the tests to read and answer.
#[derive(Default)]
pub struct Recorder {
    browser: bool,
    clock: Cell<u64>,
    requests: RefCell<Vec<Request>>,
    timers: RefCell<Vec<(u64, u64, bool)>>,
    idle: RefCell<Vec<u64>>,
    logs: RefCell<Vec<(Level, String)>>,
    faults: RefCell<Vec<Fault>>,
    calls: RefCell<Vec<(String, String)>>,
    /// The files a file input, a drop or a paste gave the page (`Platform::file`), by URL.
    files: RefCell<Vec<(String, Picked)>>,
    /// What a server's render reads (`Platform::read`): each URL's status and body.
    reads: Vec<(String, u16, String)>,
    /// Whether the app's wasm is split (D-254): a `<Lazy>` part's code is in once the test says so
    /// (`Page::part_in`), else at once.
    split: bool,
    /// The parts whose code is in.
    parts_in: RefCell<Vec<String>>,
    /// The parts whose code was asked for and isn't in: each its request and name.
    parts_asked: RefCell<Vec<(u64, String)>>,
}

impl Platform for Recorder {
    fn ops(&self) -> bool {
        self.browser
    }
    fn defaults(&self) -> bool {
        !self.browser
    }
    fn epoch_ms(&self) -> u64 {
        self.clock.get()
    }
    fn now(&self) -> f64 {
        self.clock.get() as f64
    }
    fn random(&self) -> u64 {
        0x5eed
    }
    fn log(&self, level: Level, text: &str) {
        self.logs.borrow_mut().push((level, text.to_string()));
    }
    fn fault(&self, fault: Fault, _why: &str) {
        self.faults.borrow_mut().push(fault);
    }
    fn request(&self, request: Request) {
        self.requests.borrow_mut().push(request);
    }
    fn timer(&self, id: u64, ms: u64, repeat: bool) {
        self.timers.borrow_mut().push((id, ms, repeat));
    }
    fn clear_timer(&self, id: u64) {
        self.timers.borrow_mut().retain(|(timer, _, _)| *timer != id);
    }
    fn idle(&self, id: u64) {
        self.idle.borrow_mut().push(id);
    }
    fn call(&self, name: &str, arg: &str) -> bool {
        self.calls.borrow_mut().push((name.to_string(), arg.to_string()));
        true
    }
    fn file(&self, url: &str) -> Option<Picked> {
        let files = self.files.borrow();
        files.iter().find(|(each, _)| each == url).map(|(_, picked)| picked.clone())
    }
    fn part(&self, request: u64, name: &str) -> bool {
        if !self.split || self.parts_in.borrow().iter().any(|part| part == name) {
            return true;
        }
        self.parts_asked.borrow_mut().push((request, name.to_string()));
        false
    }
    fn read(&self, url: &str) -> Result<crate::platform::Read, String> {
        let found = self.reads.iter().find(|(each, _, _)| each == url);
        let Some((_, status, body)) = found else { return Err(format!("no route for {url}")) };
        Ok(crate::platform::Read { status: *status, text: body.clone(), redirect: None })
    }
}

/// A batch of a browser's ops (`Dom::ops`), read back: each op, as web/engine.js's `apply` reads it.
#[derive(Debug, Clone, PartialEq)]
pub enum Op {
    Element(NodeId, String),
    Text(NodeId, String),
    Comment(NodeId, String),
    Fragment(NodeId),
    Insert { parent: NodeId, node: NodeId, before: Option<NodeId> },
    Detach(NodeId),
    SetText(NodeId, String),
    Attr(NodeId, String, String),
    RemoveAttr(NodeId, String),
    Style(NodeId, String, String),
    Free(Vec<(u32, u32)>),
    Template(usize, String),
    Clone(usize, Vec<NodeId>),
    Replace(NodeId, NodeId),
    Clear(NodeId, NodeId),
    Remade(NodeId),
    Range(NodeId, NodeId, NodeId),
}

/// What a browser's page was told in one pump.
#[derive(Debug, Default, Clone)]
pub struct Batch(pub Vec<Op>);

impl Batch {
    /// The nodes it made (an element, a text, a comment, a fragment, a template's copy's).
    pub fn made(&self) -> Vec<NodeId> {
        let mut made = Vec::new();
        for op in &self.0 {
            match op {
                Op::Element(id, _) | Op::Text(id, _) | Op::Comment(id, _) | Op::Fragment(id) => {
                    made.push(*id)
                }
                Op::Range(fragment, start, end) => made.extend([*fragment, *start, *end]),
                Op::Clone(_, ids) => made.extend(ids),
                _ => {}
            }
        }
        made
    }

    /// The nodes it moved: put somewhere, made before it.
    pub fn moved(&self) -> Vec<NodeId> {
        let made = self.made();
        self.0
            .iter()
            .filter_map(|op| match op {
                Op::Insert { node, .. } if !made.contains(node) => Some(*node),
                _ => None,
            })
            .collect()
    }

    /// The nodes whose text it set.
    pub fn texts_set(&self) -> Vec<NodeId> {
        self.0
            .iter()
            .filter_map(|op| match op {
                Op::SetText(node, _) => Some(*node),
                _ => None,
            })
            .collect()
    }
}

/// The ops a browser's page is sent (`Dom::ops`, their strings in `texts`), read as engine.js reads
/// them.
fn decode(ops: &[u8], texts: &[u8]) -> Vec<Op> {
    let mut reader = Reader { ops, at: 0, texts: core::str::from_utf8(texts).unwrap_or_default() };
    let mut decoded = Vec::new();
    while reader.at < ops.len() {
        let code = ops[reader.at];
        reader.at += 1;
        let op = match code {
            1 => Op::Element(reader.id(), reader.string()),
            2 => Op::Text(reader.id(), reader.string()),
            3 => Op::Comment(reader.id(), reader.string()),
            4 => Op::Fragment(reader.id()),
            5 => {
                let (parent, node, before) = (reader.id(), reader.id(), reader.word());
                Op::Insert {
                    parent,
                    node,
                    before: (before != u32::MAX).then_some(before as NodeId),
                }
            }
            6 => Op::Detach(reader.id()),
            7 => Op::SetText(reader.id(), reader.string()),
            8 => Op::Attr(reader.id(), reader.string(), reader.string()),
            9 => Op::RemoveAttr(reader.id(), reader.string()),
            10 => Op::Style(reader.id(), reader.string(), reader.string()),
            11 => {
                let runs = reader.word();
                Op::Free((0..runs).map(|_| (reader.word(), reader.word())).collect())
            }
            12 => Op::Template(reader.id(), reader.string()),
            13 => {
                let (template, count) = (reader.id(), reader.word());
                Op::Clone(template, (0..count).map(|_| reader.id()).collect())
            }
            14 => Op::Replace(reader.id(), reader.id()),
            15 => Op::Clear(reader.id(), reader.id()),
            16 => Op::Remade(reader.id()),
            17 => {
                let range = Op::Range(reader.id(), reader.id(), reader.id());
                let _labels = (reader.string(), reader.string());
                range
            }
            _ => panic!("an op the tests can't read: {code}"),
        };
        decoded.push(op);
    }
    decoded
}

/// Where `decode` is in a batch's ops and its strings.
struct Reader<'a> {
    ops: &'a [u8],
    at: usize,
    texts: &'a str,
}

impl Reader<'_> {
    fn word(&mut self) -> u32 {
        let bytes = [
            self.ops[self.at],
            self.ops[self.at + 1],
            self.ops[self.at + 2],
            self.ops[self.at + 3],
        ];
        self.at += 4;
        u32::from_le_bytes(bytes)
    }

    fn id(&mut self) -> NodeId {
        self.word() as NodeId
    }

    /// A string: its length in UTF-16 units here, its UTF-8 next in the texts.
    fn string(&mut self) -> String {
        let units = self.word() as usize;
        let (mut taken, mut bytes) = (0, 0);
        for character in self.texts.chars() {
            if taken == units {
                break;
            }
            taken += character.len_utf16();
            bytes += character.len_utf8();
        }
        let (string, rest) = self.texts.split_at(bytes);
        self.texts = rest;
        string.to_string()
    }
}

/// The stand-in app on an engine of its own, this thread's current one while the page is up.
pub struct Page {
    platform: Rc<Recorder>,
    batches: RefCell<Vec<Batch>>,
    _turn: Turn,
}

impl Page {
    /// `app` mounted as a phone mounts it: the engine's document is the page.
    pub fn phone(app: impl Fn() -> Html + 'static) -> Page {
        Page::start(Rc::new(app), false)
    }

    /// `app` mounted as a browser's wasm mounts it: what changes is recorded as ops.
    pub fn browser(app: impl Fn() -> Html + 'static) -> Page {
        Page::start(Rc::new(app), true)
    }

    /// `Page::browser`, its wasm split (D-226, D-254): a `<Lazy>` part's code is asked for when the
    /// part first renders, and in once the test says so (`part_in`).
    pub fn split(app: impl Fn() -> Html + 'static) -> Page {
        let platform = Recorder { browser: true, split: true, ..Recorder::default() };
        Page::begin(Rc::new(app), platform, false, Vec::new(), Turn::take())
    }

    /// The server's render of `app` (its reads answered by `reads`: each URL's status and body), and
    /// the page a browser makes of it (web/host's `rocx_start` with `claim`): its first render's
    /// nodes the server's, with the answers its document carries, its effects held until
    /// `Page::hydrated`.
    #[cfg(feature = "render")]
    pub fn hydrating(
        app: impl Fn() -> Html + 'static,
        reads: &[(&str, u16, &str)],
    ) -> (Page, String) {
        let turn = Turn::take();
        let app: Rc<dyn Fn() -> Html> = Rc::new(app);
        app::start(app.clone());
        let reads =
            reads.iter().map(|(url, status, body)| (url.to_string(), *status, body.to_string()));
        let server = Rc::new(Recorder { reads: reads.collect(), ..Recorder::default() });
        let page_box = app::page_box(app.clone());
        let rendered = crate::server::render_markup(server, "/".into(), page_box, None);
        crate::roc::release(page_box);
        let made = match rendered {
            Ok(Ok(made)) => made,
            Ok(Err(_)) => panic!("the server's render redirected"),
            Err(why) => panic!("the server's render stopped: {why}"),
        };
        // The answers script's: each read's `GET <url>`, its input, its answer.
        let answers = made
            .notes
            .recorded
            .iter()
            .map(|[name, input, answer]| (format!("{name}\n{input}"), answer.clone()));
        let platform = Recorder { browser: true, ..Recorder::default() };
        let page = Page::begin(app, platform, true, answers.collect(), turn);
        (page, made.markup)
    }

    /// The server's render of `app` alone: its markup and what it noted (`server::Made`).
    #[cfg(feature = "render")]
    pub fn served(app: impl Fn() -> Html + 'static) -> crate::server::Made {
        let _turn = Turn::take();
        let app: Rc<dyn Fn() -> Html> = Rc::new(app);
        app::start(app.clone());
        let page_box = app::page_box(app);
        let rendered =
            crate::server::render_markup(Rc::new(Recorder::default()), "/".into(), page_box, None);
        crate::roc::release(page_box);
        match rendered {
            Ok(Ok(made)) => made,
            Ok(Err(_)) => panic!("the server's render redirected"),
            Err(why) => panic!("the server's render stopped: {why}"),
        }
    }

    /// The document as the server writes it, by the server's own writer (`server::write`): escaped,
    /// void elements without an end.
    #[cfg(feature = "render")]
    pub fn server_html(&self) -> String {
        engine::with(|engine| {
            let render = crate::server::Render::default();
            let mut out = String::new();
            for child in engine.dom.children(engine.dom.root) {
                crate::server::write(&engine.dom, &render, child, &mut out);
            }
            out
        })
    }

    /// `Page::phone`, its app's `main!` answering its markup and what the test drives it by (its
    /// signals), which the test is given.
    pub fn phone_with<T: Copy + 'static>(app: impl Fn() -> (Html, T) + 'static) -> (Page, T) {
        Page::with(app, false)
    }

    /// `Page::browser`, as `phone_with`.
    pub fn browser_with<T: Copy + 'static>(app: impl Fn() -> (Html, T) + 'static) -> (Page, T) {
        Page::with(app, true)
    }

    /// `Page::split`, as `phone_with`.
    pub fn split_with<T: Copy + 'static>(app: impl Fn() -> (Html, T) + 'static) -> (Page, T) {
        let platform = Recorder { browser: true, split: true, ..Recorder::default() };
        Page::with_on(app, platform)
    }

    fn with<T: Copy + 'static>(app: impl Fn() -> (Html, T) + 'static, browser: bool) -> (Page, T) {
        Page::with_on(app, Recorder { browser, ..Recorder::default() })
    }

    fn with_on<T: Copy + 'static>(
        app: impl Fn() -> (Html, T) + 'static,
        platform: Recorder,
    ) -> (Page, T) {
        let given = Rc::new(Cell::new(None));
        let app = {
            let given = given.clone();
            move || {
                let (markup, handles) = app();
                given.set(Some(handles));
                markup
            }
        };
        let page = Page::begin(Rc::new(app), platform, false, Vec::new(), Turn::take());
        let Some(handles) = given.get() else {
            panic!("the app wasn't mounted: {:?}", page.logs(Level::Debug))
        };
        (page, handles)
    }

    fn start(app: Rc<dyn Fn() -> Html>, browser: bool) -> Page {
        let platform = Recorder { browser, ..Recorder::default() };
        Page::begin(app, platform, false, Vec::new(), Turn::take())
    }

    /// The page made on `platform`, its engine started at `/` (web/host's `rocx_start`,
    /// rocx-native's `start`): `answers`, a document's answers to the reads the server made for it.
    fn begin(
        app: Rc<dyn Fn() -> Html>,
        platform: Recorder,
        claim: bool,
        answers: Vec<(String, String)>,
        turn: Turn,
    ) -> Page {
        app::start(app);
        let platform = Rc::new(platform);
        engine::init(platform.clone(), String::new(), "/".into());
        engine::with(|engine| {
            engine.holding_effects = claim;
            engine.claiming = claim;
        });
        let page = Page { platform, batches: RefCell::new(Vec::new()), _turn: turn };
        crate::nav::start_here("/", answers, None);
        page.pump();
        engine::with(|engine| engine.claiming = false);
        page
    }

    /// What a front end does after it handed the engine something, as web/host's `pump` does: the
    /// flush, the requests sent, the channels told (`live::reconcile`), and the flush and requests
    /// that made; a browser's ops taken, and the ids of the nodes they let go of used again. Two
    /// differences: web/host sends a batch before the channels are told and another after (when
    /// there are ops), where a page takes one `Batch` for both; and what the engine leaves for the
    /// front end's next idle moment (`Platform::idle`: the garbage swept) runs here at once, not
    /// after the browser's next paint.
    pub fn pump(&self) {
        engine::flush();
        engine::with(crate::nav::mark_links);
        engine::send_requests();
        crate::live::reconcile();
        engine::flush();
        engine::send_requests();
        let idle = core::mem::take(&mut *self.platform.idle.borrow_mut());
        for id in idle {
            engine::fired(id);
        }
        engine::with(|engine| {
            let dom = &mut engine.dom;
            dom.flush_frees();
            if self.platform.browser {
                let batch = Batch(decode(&dom.ops, &dom.texts));
                dom.ops.clear();
                dom.texts.clear();
                self.batches.borrow_mut().push(batch);
            }
            dom.recycle();
        });
    }

    /// The effects held while the page claimed the server's render run (web/host's `rocx_hydrated`).
    #[cfg(feature = "render")]
    pub fn hydrated(&self) {
        engine::hydrated();
        self.pump();
    }

    // ---- What a visitor does ----

    /// An event on `node`, with its value (what a field holds), as a front end dispatches it.
    pub fn fire(&self, node: NodeId, event: &str, value: &str) {
        engine::dispatch(node, event, value);
        self.pump();
    }

    /// A click on the first element `selector` finds.
    pub fn click(&self, selector: &str) {
        self.fire(self.find(selector), "click", "");
    }

    /// What is typed in the first field `selector` finds: its `input`.
    pub fn input(&self, selector: &str, value: &str) {
        self.fire(self.find(selector), "input", value);
    }

    /// `handler` run as a handler with nothing above it (a timer's): its writes applied when it is
    /// done, then the flush.
    pub fn act(&self, handler: impl Fn() + 'static) {
        let id = app::kept_handler(handler);
        engine::handle(id, String::new(), engine::Scope::default(), None, None, Some(id));
        self.pump();
    }

    // ---- What the platform was asked, answered ----

    /// The URLs of the requests sent and not yet answered.
    pub fn requests(&self) -> Vec<String> {
        self.platform.requests.borrow().iter().map(|request| request.url.clone()).collect()
    }

    /// The request for `url` sent and not yet answered: its method, headers and body.
    pub fn sent(&self, url: &str) -> Request {
        let requests = self.platform.requests.borrow();
        let found = requests.iter().find(|request| request.url == url).cloned();
        found.unwrap_or_else(|| panic!("no request for {url}: {:?}", self.requests()))
    }

    /// A file given to the page (a file input's, a drop's), as `url`: a handler may name it in
    /// what it sends.
    pub fn give_file(&self, url: &str, picked: Picked) {
        self.platform.files.borrow_mut().push((url.to_string(), picked));
    }

    /// The request for `url` answered (`engine::answered`), with `status` and `body`.
    pub fn answer(&self, url: &str, status: u16, body: &str) {
        let request = {
            let mut requests = self.platform.requests.borrow_mut();
            let at = requests.iter().position(|request| request.url == url);
            let Some(at) = at else { panic!("no request for {url}: {:?}", self.requests()) };
            requests.remove(at)
        };
        let answer = Answered {
            status,
            headers: vec![("content-type".into(), "application/json".into())],
            body: body.into(),
            url: request.url,
            redirected: false,
        };
        engine::answered(request.id, Ok(answer));
        self.pump();
    }

    /// The `<Lazy>` parts whose code was asked for and isn't in yet (D-254), in the order asked.
    pub fn parts(&self) -> Vec<String> {
        self.platform.parts_asked.borrow().iter().map(|(_, name)| name.clone()).collect()
    }

    /// Part `name`'s code in, as a browser's page says once its chunks are (`rocx_answered`).
    pub fn part_in(&self, name: &str) {
        self.platform.parts_in.borrow_mut().push(name.to_string());
        for request in self.part_asked(name) {
            let answer = Answered {
                status: 200,
                headers: Vec::new(),
                body: String::new(),
                url: String::new(),
                redirected: false,
            };
            engine::answered(request, Ok(answer));
        }
        self.pump();
    }

    /// Part `name`'s code couldn't be had, with `why` (`rocx_failed`).
    pub fn part_failed(&self, name: &str, why: &str) {
        for request in self.part_asked(name) {
            engine::answered(request, Err(why.to_string()));
        }
        self.pump();
    }

    /// The requests for part `name`'s code, no longer waiting.
    fn part_asked(&self, name: &str) -> Vec<u64> {
        let mut asked = self.platform.parts_asked.borrow_mut();
        let requests = asked.iter().filter(|(_, part)| part == name).map(|(id, _)| *id).collect();
        asked.retain(|(_, part)| part != name);
        requests
    }

    /// The timers running: each one's id, time and whether it repeats.
    pub fn timers(&self) -> Vec<(u64, u64, bool)> {
        self.platform.timers.borrow().clone()
    }

    /// Timer `id`'s time came (`engine::fired`).
    pub fn fire_timer(&self, id: u64) {
        self.platform.timers.borrow_mut().retain(|(timer, _, repeat)| *timer != id || *repeat);
        engine::fired(id);
        self.pump();
    }

    /// What the app logged at `level` or above, in order.
    pub fn logs(&self, level: Level) -> Vec<String> {
        let rank = |level: Level| level as u8;
        let logs = self.platform.logs.borrow();
        logs.iter()
            .filter(|(at, _)| rank(*at) >= rank(level))
            .map(|(_, line)| line.clone())
            .collect()
    }

    /// What went wrong in the app that it didn't take itself (`Platform::fault`).
    pub fn faults(&self) -> Vec<Fault> {
        self.platform.faults.borrow().clone()
    }

    /// `Browser.call!`s, each its name and its argument's JSON.
    pub fn calls(&self) -> Vec<(String, String)> {
        self.platform.calls.borrow().clone()
    }

    // ---- What the page shows ----

    /// The document, for a test to read (`Dom::written`): its elements with their attributes in the
    /// markup's order, texts and the comments a server writes, as the server writes them but with
    /// nothing escaped (`server_html` is the server's own writing).
    pub fn html(&self) -> String {
        engine::with(|engine| {
            let mut out = String::new();
            for child in engine.dom.children(engine.dom.root) {
                engine.dom.written(child, &mut out);
            }
            out
        })
    }

    /// The elements `selector` finds, in the document's order: a tag (`li`), classes (`.done`), or
    /// both (`li.done`).
    pub fn all(&self, selector: &str) -> Vec<NodeId> {
        let mut parts = selector.split('.');
        let tag = parts.next().unwrap_or("");
        let classes: Vec<&str> = parts.collect();
        engine::with(|engine| {
            let dom = &engine.dom;
            let mut found = Vec::new();
            let mut stack = vec![dom.root];
            while let Some(node) = stack.pop() {
                if let Some(name) = dom.tag(node) {
                    let class = dom.attr(node, "class").unwrap_or("");
                    let has = |wanted: &&str| class.split(' ').any(|each| each == *wanted);
                    if (tag.is_empty() || tag == name) && classes.iter().all(has) {
                        found.push(node);
                    }
                }
                let children: Vec<NodeId> = dom.children(node).collect();
                stack.extend(children.into_iter().rev());
            }
            found
        })
    }

    /// The first element `selector` finds.
    pub fn find(&self, selector: &str) -> NodeId {
        let found = self.all(selector);
        let Some(&first) = found.first() else { panic!("nothing is {selector}: {}", self.html()) };
        first
    }

    /// The text inside each element `selector` finds.
    pub fn texts(&self, selector: &str) -> Vec<String> {
        let nodes = self.all(selector);
        engine::with(|engine| nodes.iter().map(|&node| text_inside(&engine.dom, node)).collect())
    }

    /// The text inside the first element `selector` finds.
    pub fn text(&self, selector: &str) -> String {
        let node = self.find(selector);
        engine::with(|engine| text_inside(&engine.dom, node))
    }

    /// The attribute `name` of the first element `selector` finds.
    pub fn attr(&self, selector: &str, name: &str) -> Option<String> {
        let node = self.find(selector);
        engine::with(|engine| engine.dom.attr(node, name).map(str::to_string))
    }

    /// How many allocations Roc holds now, the garbage a front end sweeps when idle swept first: a
    /// step that makes and lets go of the same leaves it as it was.
    pub fn live(&self) -> i64 {
        engine::sweep_garbage();
        crate::roc::live_allocations()
    }

    /// How many computations ran since the page started (`Counts::runs`).
    pub fn runs(&self) -> u64 {
        engine::with(|engine| engine.counts.runs)
    }

    /// What a browser's page was told in the last pump.
    pub fn last_batch(&self) -> Batch {
        self.batches.borrow().last().cloned().unwrap_or_default()
    }
}

impl Drop for Page {
    fn drop(&mut self) {
        let _ = engine::take();
        app::stop();
    }
}

/// The text of the texts inside `node`, in order.
fn text_inside(dom: &crate::dom::Dom, node: NodeId) -> String {
    match &dom.nodes[node].kind {
        Kind::Text(text) => text.clone(),
        Kind::Comment(_) => String::new(),
        _ => dom.children(node).map(|child| text_inside(dom, child)).collect(),
    }
}
