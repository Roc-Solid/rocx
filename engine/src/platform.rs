//! What the engine asks of the front end it runs under (spike/one-engine/PLAN.md, "The Platform
//! trait"): everything that isn't the engine's own. The engine is one thread and makes no OS calls:
//! a request, a stream, a timer, the clock, a log line, the screen's focus and scroll, `Browser.call!`
//! and what a browser does by itself when a page is used (a label's tap, a form's checks, a file
//! picker) are asked of its platform here.
//!
//! Each front end has one: a phone's is rocx-native's (`native/core`: threads for requests and
//! timers, the controls and page halves done on the engine's document), the browser's is its
//! JavaScript (fetch, setTimeout, the DOM doing what it does), the server's answers reads at once and
//! has no timers. Most methods have a default that does nothing, so a front end implements what it
//! has.
//!
//! The rules:
//!
//! - **Nothing comes back from a call.** What happened arrives later through the engine's entry
//!   points, on the engine's thread: a request's answer by `engine::answered(id, …)`, a stream's
//!   events by `live::heard(id, …)`, a timer by `engine::fired(id)`. A phone posts them from its
//!   threads to its main thread, which calls them in its pump.
//!   What the front end knows at once is the exception: the clock, the screen's scroll and focus,
//!   a kept value, `ask` (`Browser.ask!`, D-159), which a page's function or a phone's shell
//!   answers where Roc asks, and whether a `<Lazy>` part's code is in (`part`, D-254).
//! - **Borrows.** A method marked "under the borrow" may be called while the engine is borrowed
//!   (`engine::with`): it must not call into the engine. One marked "outside" is called with the
//!   engine free, and may read the document (`engine::with`), as a page half reads the page.
//! - **Ids.** Nodes are the document's (`dom::NodeId`); a phone's view for a node is `node + 1`.

use crate::dom::{Dom, NodeId};
use crate::forms::{Activation, Picked};
use crate::fx::HashMap;
use crate::prelude::*;
use crate::url::Url;

/// What went wrong in an app on the client (`Platform::fault`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Fault {
    /// Roc crashed (a `crash`, an integer overflow, a list read past its end): what was running
    /// ended, and the nearest <Errored> shows it.
    Crash,
    /// A computation or a handler failed with an error the app didn't take itself (an effect's
    /// error handler takes one): the nearest <Errored> shows it, or nothing does.
    Error,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Level {
    Debug,
    Info,
    Warn,
    Error,
}

/// A request the engine makes (a read's, a submission's, a navigation's document, a stylesheet's):
/// its answer goes to `engine::answered(id, …)`. `retry`: a refused connection is tried again for a
/// while (a server being restarted); a stylesheet's isn't (the first frame waits for it). A browser,
/// which can't tell a refused connection from one lost after the body went out, tries only a GET
/// again (web/engine.js's `request`).
#[derive(Clone, Debug)]
pub struct Request {
    pub id: u64,
    pub method: String,
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: String,
    pub retry: bool,
}

/// An answer: its status, headers (names lowercase), body, where it ended, and whether a redirect
/// took it there (`Response.url`, `redirected`).
#[derive(Clone, Debug, Default)]
pub struct Answered {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: String,
    pub url: String,
    pub redirected: bool,
}

impl Answered {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(each, _)| each.eq_ignore_ascii_case(name))
            .map(|(_, value)| value.as_str())
    }
}

/// What a stream of events heard (`Platform::stream`, server-sent events), for `live::heard`.
#[derive(Clone, Debug, PartialEq)]
pub enum Heard {
    /// Its answer began: the status, and whether it is a stream of events (`text/event-stream`);
    /// an answer that isn't comes whole, with its body.
    Opened { status: u16, events: bool, body: String },
    /// An event: its name (`message` if it has none) and its data lines, joined by newlines.
    Event { name: String, data: String },
    /// It ended: the server closed it (none), or it failed (why).
    Closed(Option<String>),
}

/// What a front end's own handlers of an event did with it before the page's (a phone's page
/// halves, D-141; a browser's capturing listeners on `window`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Said {
    Go,
    Stopped,
    /// Stopped until the front end sends it on (`engine::dispatch` again) or lets it go.
    Held,
}

/// A change of the app's history, for a front end whose history is its own (the browser's
/// `history.pushState`). A phone's history is the engine's (`nav::Nav::history`).
#[derive(Clone, Copy, Debug)]
pub enum History<'a> {
    Push(&'a str),
    Replace(&'a str),
    /// Back by one (Android's back, the browser's popstate already happened).
    Back,
}

pub trait Platform {
    /// Whether this front end applies the document's changes as ops (`Dom::ops`: the browser's DOM
    /// backend); a phone and the server read the document itself. Asked once, as the engine is made.
    fn ops(&self) -> bool {
        false
    }

    // ---- The clock, and chance ----

    /// Milliseconds since the Unix epoch (`Utc.now!`). Under the borrow.
    fn epoch_ms(&self) -> u64;
    /// Nanoseconds since the Unix epoch (`Utc.now_nanos!`, a multipart boundary). Under the borrow.
    fn epoch_nanos(&self) -> u64 {
        self.epoch_ms().saturating_mul(1_000_000)
    }
    /// A clock that only goes forward, in ms (`performance.now()`): how long something took, a
    /// stream's time up. Under the borrow.
    fn now(&self) -> f64;
    /// 64 bits of chance (a tab's id, the browser's `Random`): a browser's from its cryptographic
    /// source. Under the borrow.
    fn random(&self) -> u64;

    // ---- What is said ----

    /// A log line (the browser's console, Android's logcat, the server's log). Under the borrow.
    fn log(&self, level: Level, text: &str);
    /// Something went wrong in the app that the app didn't handle (`Fault`), said once it is on
    /// the log: a browser tells the page (a `rocx:error` event), so an app's error reporting sees
    /// it. Nothing by default: the log line is all. Never on a server's render (its 500 says it).
    /// Under the borrow.
    fn fault(&self, _fault: Fault, _why: &str) {}

    // ---- Requests, streams and timers ----

    /// Sends a request; its answer, or why there is none, comes back as `engine::answered(id, …)`.
    /// Under the borrow.
    fn request(&self, request: Request);
    /// A `<Lazy>` part's code, by the part's name (D-254): whether it is in, as it is wherever the
    /// app's wasm is one file (a phone's, the default). If it isn't, it is asked for now, and
    /// whether it came comes back as request `request`'s answer (`engine::answered(request, …)`:
    /// any answer for in, why for a part that can't be had). Outside the borrow.
    fn part(&self, _request: u64, _name: &str) -> bool {
        true
    }
    /// Opens a stream of events (a GET, `accept: text/event-stream`, its redirects followed): what it
    /// hears comes back as `live::heard(id, …)` until it ends (`Heard::Closed`) or is stopped. Under
    /// the borrow. Only live updates open one (a browser's build without them has none: web/host).
    fn stream(&self, _id: u64, _url: &str, _headers: &[(String, String)]) {}
    /// Stops stream `id`: nothing more of it comes back. Under the borrow.
    fn stop_stream(&self, _id: u64) {}
    /// Starts timer `id`: `engine::fired(id)` after `ms`, or every `ms` (`repeat`), until cleared.
    /// Under the borrow.
    fn timer(&self, id: u64, ms: u64, repeat: bool);
    /// Stops timer `id`. Under the borrow.
    fn clear_timer(&self, id: u64);
    /// `engine::fired(id)` once the front end is next idle (a browser: after its next paint): what
    /// the engine leaves for later (a list of many rows cleared, `engine::sweep_garbage`). A timer
    /// of no time by default. Under the borrow.
    fn idle(&self, id: u64) {
        self.timer(id, 0, false);
    }

    // ---- The page's own JavaScript, and the system ----

    /// `Browser.call!(name, arg)`'s other half (a plugin's `audio.play`, `vibrate.pattern`, a page
    /// function: focus, click, reveal, go, replace_query), `arg` its JSON. Whether there was one by
    /// that name: the engine logs one there isn't. Outside the borrow.
    fn call(&self, _name: &str, _arg: &str) -> bool {
        false
    }
    /// `Browser.ask!(name, arg)`'s other half (D-159): the page's function by that name (a phone
    /// shell's answer: packages/device's `local.get`), given `arg` as JSON, asked at once. What it
    /// answered, as JSON; none when nothing answers that name. The one method that answers at once
    /// (the rule above): Roc waits for it, as for the clock. Outside the borrow.
    fn ask(&self, _name: &str, _arg: &str) -> Option<String> {
        None
    }
    /// `url` opened by the system (another site's page in its browser, a `mailto:` link). Whether it
    /// could be. Outside the borrow.
    fn open(&self, _url: &str) -> bool {
        false
    }
    /// One of the app's paths that left the site as a GET (a provider's sign-in, `from` where the
    /// app asked, `to` where it ended): done in a browser tab that comes back to the app (a phone's,
    /// D-144). Whether it was; if not, `open`. Outside the borrow.
    fn leave_site(&self, _from: &Url, _to: &Url) -> bool {
        false
    }
    /// The app's first page is mounted (a phone trades a ticket a browser tab sent it back with,
    /// D-144). Outside the borrow.
    fn started(&self) {}
    /// A navigation is about to change the page: a front end that plays page transitions pictures it
    /// now (a View Transition, D-142's snapshot). Outside the borrow.
    fn page_transition(&self) {}
    /// A navigation is over, its page shown, whether or not its document changed anything a batch
    /// would carry (a submission's answer bringing back the page it is on, D-119): a front end that
    /// tells the page so (`rocx:navigated`) does, once. Outside the borrow.
    fn navigated(&self) {}
    /// The app's history changed, for a front end whose history is its own (the browser's). Outside
    /// the borrow.
    fn history(&self, _change: History<'_>) {}
    /// A value the front end keeps across runs (`localStorage`), by its key. Under the borrow.
    fn stored(&self, _key: &str) -> Option<String> {
        None
    }
    /// Keeps a value across runs (none: forgotten). Under the borrow.
    fn store(&self, _key: &str, _value: Option<&str>) {}

    // ---- The screen ----

    /// How far the screen is scrolled now (x, y), kept on the history entry a navigation leaves.
    /// Under the borrow.
    fn scroll(&self) -> (f32, f32) {
        (0.0, 0.0)
    }
    /// Node `node` focused (or the nearest element above it that can be), once what this flush
    /// changed is on the screen. Whether the front end can focus. Outside the borrow.
    fn focus(&self, _node: NodeId) -> bool {
        false
    }
    /// Node `node` scrolled into view (or the nearest above it shown), once this flush is on the
    /// screen. Outside the borrow.
    fn reveal(&self, _node: NodeId) -> bool {
        false
    }
    /// Node `node`'s box on the screen (x, y, width, height), if it is shown: a glide's measure.
    /// Outside the borrow.
    fn measure(&self, _node: NodeId) -> Option<[f32; 4]> {
        None
    }

    // ---- What a browser does by itself with an event ----

    /// Whether the engine does, after an event's handlers, what a browser does by itself (a link's
    /// navigation, a form's sending on its button's tap or Enter, a label's or summary's activation):
    /// a phone's engine does. A browser does them itself, and asks the engine where the app has a
    /// say (`engine::submit_event`, `nav::link`): its page's own platform answers false.
    fn defaults(&self) -> bool {
        true
    }

    /// Whether what a navigation can't render in place is loaded as the browser loads a page: an
    /// answer that isn't one of this build's app documents (a text 401, a crash's 500, another
    /// build's page) or none at all (offline, refused). A browser does (its page answers true: the
    /// visitor sees what the server said); a phone keeps the app where it is and logs it.
    fn loads_documents(&self) -> bool {
        false
    }

    /// A form the engine sent, emptied once it succeeded (D-122): what its fields hold reset to what
    /// they say (`form.reset()`), on a front end whose fields keep what was typed (a browser's).
    /// Outside the engine's borrow.
    fn reset_form(&self, _form: NodeId) {}

    /// An event on its way to `target`, before the page's handlers: a front end's own listeners see
    /// it first (a phone's page halves, D-141), and may stop or hold it. `submitter`: the button a
    /// `submit` was sent by. Outside the borrow.
    fn before(
        &self,
        _event: &str,
        _target: NodeId,
        _value: &str,
        _submitter: Option<NodeId>,
    ) -> Said {
        Said::Go
    }
    /// An event after the page's handlers had it, before its default action. Outside the borrow.
    fn after(&self, _event: &str, _target: NodeId, _value: &str, _submitter: Option<NodeId>) {}
    /// An event on custom element `element` (its `tag`), or on `target` inside it, for the element's
    /// own script (a phone's element half, D-139). Outside the borrow.
    fn element(&self, _element: NodeId, _tag: &str, _event: &str, _target: NodeId, _value: &str) {}
    /// A tap's default action, if it is one a front end does on the engine's document (a label's
    /// control used, a summary's details toggled, a file input's picker: D-139). `path` is the node
    /// tapped and those above it. None where the browser does it itself. Under the borrow.
    fn activation(&self, _dom: &Dom, _path: &[NodeId]) -> Option<Activation> {
        None
    }
    /// The first field of `form` that keeps it from being sent, and why (constraint validation).
    /// `values` is what fields hold now (`Engine::values`). Under the borrow.
    fn invalid(
        &self,
        _dom: &Dom,
        _values: &HashMap<NodeId, String>,
        _form: NodeId,
        _submitter: Option<NodeId>,
    ) -> Option<(NodeId, String)> {
        None
    }
    /// A field's message beside it (none: it changed, the message goes). Outside the borrow.
    fn set_invalid(&self, _node: NodeId, _said: Option<String>) {}
    /// What a file input holds (what its picker gave it). Under the borrow.
    fn files(&self, _node: NodeId) -> Vec<Picked> {
        Vec::new()
    }
    /// A picked file by the URL a handler was given (`fileOf`). Under the borrow.
    fn file(&self, _url: &str) -> Option<Picked> {
        None
    }
    /// The system's file picker opened for file input `node`; what is picked comes back as its
    /// `input` and `change`. Whether there is a picker. Outside the borrow.
    fn pick(&self, _node: NodeId, _accept: &str, _multiple: bool) -> bool {
        false
    }

    // ---- The platform's own requests ----

    /// The answer to a request the platform made through the engine (`Engine::ask` with
    /// `Asked::Platform`: a phone's handoff ticket, D-144), so it carries the page's headers.
    /// Outside the borrow.
    fn answered(&self, _id: u64, _result: Result<Answered, String>) {}

    // ---- A server's render (the engine's server mode, `server.rs`) ----

    /// A read of one of the app's endpoints (`GET <path>`), answered at once, in the process (the
    /// server calls its route as it would answer the browser's request): its status and its body,
    /// the redirect its middleware answered with (a status and `location`/`set-cookie` lines), or
    /// why it isn't an answer to read. Asked only in server mode, outside the borrow and with the
    /// engine taken out (`engine::take`): the call re-enters Roc, and may pause the render.
    fn read(&self, _url: &str) -> Result<Read, String> {
        Err("rocx engine: this platform answers no read at once".into())
    }

    /// The request the page being rendered answers, as the server's `request!` gives it (`GET
    /// /path`, each header's `name: value` line, an empty line, the body): asked of a browser's wasm
    /// rendering as the server does (the `render` feature; the server answers its own `request!`).
    /// Server mode, outside the borrow.
    fn asked(&self) -> String {
        String::new()
    }

    /// What an `<img enhanced:src>` gets besides what is written (D-125): its copies' `srcset` and
    /// the size the markup didn't say, each written already (`name="value"`), given the `src`,
    /// `width`, `height` and `sizes` it was written with. Server mode, outside the borrow (a static
    /// build's page waits for its photos: the render pauses).
    fn enhanced(&self, _said: &[(String, String)]) -> Vec<String> {
        Vec::new()
    }
}

/// A read answered in the process (`Platform::read`).
pub struct Read {
    pub status: u16,
    pub text: String,
    /// The redirect its middleware answered with, if it did: its status, and its `location` and
    /// `set-cookie` lines.
    pub redirect: Option<(u16, String)>,
}

/// A platform with nothing: no requests answered, no timers fired, the clock at 0. For a document
/// rendered once with nothing waiting, and for tests.
pub struct Quiet;

impl Platform for Quiet {
    fn epoch_ms(&self) -> u64 {
        0
    }
    fn now(&self) -> f64 {
        0.0
    }
    fn random(&self) -> u64 {
        0x5eed
    }
    fn log(&self, level: Level, text: &str) {
        crate::fallback_log(level, text);
    }
    fn request(&self, _request: Request) {}
    fn stream(&self, _id: u64, _url: &str, _headers: &[(String, String)]) {}
    fn stop_stream(&self, _id: u64) {}
    fn timer(&self, _id: u64, _ms: u64, _repeat: bool) {}
    fn clear_timer(&self, _id: u64) {}
}
