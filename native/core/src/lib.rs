//! rocx-native (D-063's spike, split from rocx-engine by spike/one-engine/PLAN.md's phase 1): the
//! phones' half under the engine. The engine (`rocx_engine`, engine/) runs the app: web/platform's
//! hosted functions, signals, memos, effects, the document, navigation, actions and channels. This
//! crate is what a phone has beside it:
//!
//! - **The native renderer**: the app's screen as native views (`native.rs`: the CSS cascade,
//!   Taffy's layout, motion, SVG), sent to the phone as one batch of ops a flush.
//! - **The phone's services**, the engine's `Platform` on a phone (`Phone`): requests and streams
//!   over HTTP and HTTPS with cookies (`http.rs`, `tls.rs`, `cookies.rs`), timers, the clock, what a
//!   browser does by itself on a page (`controls.rs`: a label's tap, constraint validation, picked
//!   files), the app's page and element halves (`pages.rs`), `Browser.call!`'s page functions
//!   (`calls.rs`), images (`media.rs`), signing in through a browser tab (`handoff.rs`).
//!
//! The phone's shell (native/android, the Mac runner, iOS) gives it a `Platform` of its own (this
//! crate's, below): how to wake the main thread, how to apply a batch, where logs go, its text's
//! measures.
//!
//! Everything runs on one thread, the phone's main (UI) thread, as the browser runs the wasm and
//! engine.js on its main thread: `start`, `event` and `pump` are called there. Requests and timers
//! wait on threads of their own (the engine has none) and post what happened (`post`), then wake the
//! main thread, which calls `pump`, which gives it to the engine.

mod calls;
pub mod controls;
pub mod cookies;
pub mod css;
pub mod handoff;
pub mod http;
#[cfg(not(target_os = "android"))]
pub mod items;
pub mod layout;
mod machine;
pub mod media;
pub mod motion;
pub mod native;
mod pages;
mod pointer;
pub mod svg;
pub mod tls;
pub mod updates;
pub mod values;

// The engine's modules, by the names this crate has always used for them.
pub use rocx_engine::Level;
pub use rocx_engine::{abi, dom, engine, forms, fx, json, live, nav, roc, url};

use std::rc::Rc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

/// The phone's shell (Android's, iOS's, the Mac runner's): what only it can do. rocx-native turns it
/// and its own services into the engine's platform (`Phone`).
pub trait Platform: Send + Sync {
    /// From any thread: call `pump` on the main thread soon.
    fn wake(&self);
    /// On the main thread: one batch of ops (`native.rs`), applied to the native views.
    fn apply(&self, ops: &[u8]);
    fn log(&self, level: Level, text: &str);
    /// On the main thread, once a handler is done: `Browser.call!(name, arg)`'s native half (a
    /// plugin's: `audio.play`, `vibrate.pattern`), `arg` its JSON, `origin` the app's server (a
    /// path in `arg` is the server's). Whether the phone has a handler by that name.
    fn call(&self, _name: &str, _arg: &str, _origin: &str) -> bool {
        false
    }
    /// The system's languages, most wanted first, as BCP 47 tags (`Browser.languages!`, D-164).
    fn languages(&self) -> Vec<String> {
        Vec::new()
    }
    /// On the main thread, where Roc asks: `Browser.ask!(name, arg)`'s native half (D-159:
    /// packages/device's `local.get` and `local.set`), `arg` its JSON. The answer, as JSON; none when
    /// the phone has no answer by that name. Roc waits for it: it must be quick, and must not call
    /// back into Roc (`Rocx.send`), though it may read the page (`Rocx.ask`).
    fn ask(&self, _name: &str, _arg: &str, _origin: &str) -> Option<String> {
        None
    }
    /// On the main thread: how far the screen is scrolled now (x, y, in the views' units), kept on
    /// the history entry a navigation leaves (D-138).
    fn scroll(&self) -> (f32, f32) {
        (0.0, 0.0)
    }
    /// On the main thread, after a batch is applied: the screen scrolled there (a navigation's top,
    /// back's kept place).
    fn scroll_to(&self, _x: f32, _y: f32) {}
    /// On the main thread: `url` opened by the system (another site's page in its browser, a
    /// `mailto:` or `tel:` link in its app). Whether it could be.
    fn open(&self, _url: &str) -> bool {
        false
    }
    /// On the main thread (D-144): `url` (the app's server's handoff start) opened in a browser tab
    /// over the app (Android's Custom Tab), whose flow sends the app back by its URI. Whether it
    /// could be. Without tabs, the system's browser.
    fn tab(&self, url: &str) -> bool {
        self.open(url)
    }
    /// On the main thread (D-150): Google's own account sheet shown (Android's Credential Manager),
    /// asking for an ID token for the app's client id (`client_id`, the server's web client) that
    /// carries `nonce`; its outcome comes back by `ask("google-signed", …)`. Whether it could be
    /// shown (false: the caller signs in through a tab).
    fn google(&self, _client_id: &str, _nonce: &str) -> bool {
        false
    }
    /// On the main thread: the first of these views there is takes the focus (`Browser.call!`'s
    /// `focus`, `calls.rs`): an element's view, then those above it.
    fn focus(&self, _views: &[u64]) -> bool {
        false
    }
    /// On the main thread: the first of these views there is scrolled into view (`reveal`).
    fn reveal(&self, _views: &[u64]) -> bool {
        false
    }
    /// On the main thread (D-139): the system's file picker opened for file input `view` (its
    /// `accept`, and whether it takes several); what is picked comes back as the view's `files`
    /// event (`[{"name","type","size","path"}]`, each copied into the app's cache), nothing picked
    /// as `cancel`. Whether there is a picker.
    fn pick(&self, _view: u64, _accept: &str, _multiple: bool) -> bool {
        false
    }
    /// On the main thread (D-139): an event on custom element `view` (its `tag`), or on `target`
    /// inside it, for the app's phone half of the element, if it has one (Android's: Kotlin
    /// `ElementHalf`s, `Elements.kt`). `value` is the event's (a file input's files, a field's text).
    fn element(&self, _view: u64, _tag: &str, _event: &str, _target: u64, _value: &str) {}
    /// On the main thread: the answer to the shell's request `token` (`fetch`), or why there is
    /// none (status 0, the reason as the body).
    fn fetched(&self, _token: u64, _status: u16, _headers: &str, _body: &[u8]) {}
    /// On the main thread (D-141): the app's page halves (`pages.rs`; Android's: Kotlin
    /// `PageHalf`s, `Pages.kt`), at `hook`: `before` (`event` on its way to `target`, before the
    /// page's handlers: 0 lets it go on, 1 stops it, 2 holds it until `token` is sent on), `after`
    /// (once the page's handlers had it), `navigated` (`value` the path the app is at now).
    /// `submitter` is the button a `submit` was sent by (0: none). Asked only about the events the
    /// halves named (`ask("page-events")`).
    fn page(
        &self,
        _hook: &str,
        _event: &str,
        _target: u64,
        _value: &str,
        _submitter: u64,
        _token: u64,
    ) -> u8 {
        0
    }
    /// On the main thread, while a flush is laid out (D-137): the size of text view `id` (whose
    /// text and look the batch just applied set) at a width, in dp. The Mac's is rough
    /// (`layout::rough_measure`); a phone's is its text engine's.
    fn measure(&self, _id: u64, content: &layout::Content, width: layout::Width) -> (f32, f32) {
        layout::rough_measure(content, width)
    }
    /// The screen's density: its pixels a CSS px (Android's `displayMetrics.density`), which an
    /// `<img>`'s `srcset` is picked by (D-139).
    fn density(&self) -> f32 {
        1.0
    }
    /// Where the app keeps files it can lose (Android's cache dir): images' files (D-139), files
    /// picked for a form. None: the system's temporary directory.
    fn cache_dir(&self) -> Option<String> {
        None
    }
    /// On the main thread (D-268): the app ended and started again, as if closed and opened
    /// (`Updates.restart!`). Whether the phone can.
    fn restart(&self) -> bool {
        false
    }
    /// On the main thread (D-142): something moves (an animation, `on_frame!`), so the display's
    /// frames are wanted: `tick` each one until it answers false. Called again while they are.
    fn frames(&self) {}
}

/// A batch of ops applied now, in the middle of a render (its views' changes, before their layout
/// measures them).
pub(crate) fn apply_now(ops: &[u8]) {
    if let Some(platform) = PLATFORM.get() {
        platform.apply(ops);
    }
    #[cfg(test)]
    APPLIED.with(|applied| applied.borrow_mut().push(ops.to_vec()));
}

#[cfg(test)]
thread_local! {
    /// The batches applied on this thread (the tests' screen: no platform takes them).
    pub(crate) static APPLIED: std::cell::RefCell<Vec<Vec<u8>>> = const { std::cell::RefCell::new(Vec::new()) };
}

/// Text measured by the platform (rough without one: the tests').
pub(crate) struct PlatformMeasurer;

impl layout::Measurer for PlatformMeasurer {
    fn measure(&mut self, id: u64, content: &layout::Content, width: layout::Width) -> (f32, f32) {
        match PLATFORM.get() {
            Some(platform) => platform.measure(id, content, width),
            None => layout::rough_measure(content, width),
        }
    }
}

/// The screen's size in dp (the phone's, less its system bars), at start and whenever it changes
/// (a rotation): media queries and viewport units follow, and the screen is laid out again.
pub fn viewport(width: f32, height: f32) {
    if native::set_viewport(width, height) && engine::started() {
        pump();
    }
}

static PLATFORM: OnceLock<Box<dyn Platform>> = OnceLock::new();

/// What happened on another thread, for the main thread, with the generation of the app it is
/// for (`generation`): one for a build a dev client replaced is dropped.
pub enum Message {
    Answer(u64, u64, Result<http::Answered, String>),
    /// A timer's time came: a component's, or the engine's own (the wait after the channels' stream
    /// dropped, D-140).
    Fired(u64, u64),
    /// What a stream heard (`http::stream`, D-140).
    Heard(u64, u64, http::Heard),
    /// An image's file is in, or not (D-139).
    Media(u64, media::Loaded),
    /// The answer to a request of the shell's (D-139, `fetch`).
    Fetched(u64, u64, Result<http::Bytes, String>),
    /// What a page half asked to be done next (D-141): a held event sent on, a `toggle`.
    Page(u64, pages::Work),
    /// The app ran long enough for the update it started with to be held good (updates.rs).
    Settled,
}

/// The platform an app's module must be built for (core/build.rs): a dev client refuses another.
pub const FINGERPRINT: &str = env!("ROCX_FINGERPRINT");
/// The Roc compiler the fingerprint names (`roc version`).
pub const ROC_VERSION: &str = env!("ROCX_ROC_VERSION");

/// Which run of the app this is: one more each time a dev client loads a new build (`restart`).
static GENERATION: AtomicU64 = AtomicU64::new(0);

pub fn generation() -> u64 {
    GENERATION.load(Ordering::Relaxed)
}

static INBOX: Mutex<Vec<Message>> = Mutex::new(Vec::new());

pub fn log(level: Level, text: &str) {
    match PLATFORM.get() {
        Some(platform) => platform.log(level, text),
        None => eprintln!("{level:?}: {text}"),
    }
}

/// From any thread: the main thread woken, to `pump` (a page half changed the document, D-141).
pub(crate) fn wake() {
    if let Some(platform) = PLATFORM.get() {
        platform.wake();
    }
}

/// The app's page halves asked (`Platform::page`, D-141).
pub(crate) fn page_hook(
    hook: &str,
    event: &str,
    target: u64,
    value: &str,
    submitter: u64,
    token: u64,
) -> u8 {
    PLATFORM
        .get()
        .map(|platform| platform.page(hook, event, target, value, submitter, token))
        .unwrap_or(0)
}

/// From any thread: something for the main thread, which is woken.
pub fn post(message: Message) {
    INBOX.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).push(message);
    if let Some(platform) = PLATFORM.get() {
        platform.wake();
    }
}

/// Starts the app: the engine, pointed at the server (`origin`, `http://10.0.2.2:8080`; empty or
/// `none` for an app built with no server, D-160, which then asks for nothing), the app at `path`
/// (`/`), drawn from the app at once (D-160: its reads ask their endpoints), styled by the
/// stylesheets compiled for it (D-156), its screen sent. `module` gives the app's Roc, its wasm
/// (D-267), read when it is needed; why it can't run, when it can't.
pub fn start(
    platform: Box<dyn Platform>,
    module: impl FnOnce() -> Result<Vec<u8>, String>,
    origin: &str,
    path: &str,
) -> Result<(), String> {
    let _ = PLATFORM.set(platform);
    if engine::started() {
        // The activity was made again (a rotation): the screen is sent again, whole.
        native::forget_shown();
        pump();
        return Ok(());
    }
    machine::load(&module()?)?;
    let origin = if origin.is_empty() || origin == "none" { nav::NO_SERVER } else { origin };
    engine::init(Rc::new(Phone), origin.to_string(), path.to_string());
    let sheets = native::first_sheets();
    native::own_sheets(sheets.clone());
    engine::with(|engine| engine.nav.sheets = sheets);
    nav::start(path);
    pump();
    Ok(())
}

/// The shell, given before `start` by one that asks for something first: what the host logs until
/// then goes to its log.
pub fn shell(platform: Box<dyn Platform>) {
    let _ = PLATFORM.set(platform);
}

/// `files`'s, for the app's updates (D-268), set up after it.
static FILES: OnceLock<String> = OnceLock::new();

/// Where the app keeps what outlives its process (the app's files dir: the cookie jar, D-138).
/// Called before `start`.
pub fn files(dir: &str) {
    cookies::keep_in(dir, now_millis());
    handoff::keep_in(dir);
    let _ = FILES.set(dir.to_string());
}

fn now_millis() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|since| since.as_millis() as u64)
        .unwrap_or(0)
}

/// The phone as the engine's platform (`rocx_engine::Platform`): its shell (`PLATFORM`) for what only
/// it can do, threads for requests, streams and timers, and this crate's services for what a browser
/// does by itself.
pub struct Phone;

/// `bytes` from the system's random source, `/dev/urandom` (Android's, iOS's, the Mac's): what
/// `Random` gives an app for keys and tokens (`Platform::random`), and a sign-in's verifier
/// (`handoff`). A phone always has one; without it, an error said once (the first time it fails)
/// and std's hasher of the clock, which nothing should keep.
pub(crate) fn system_random(bytes: &mut [u8]) {
    use std::hash::{BuildHasher, Hasher};
    use std::io::Read;
    static SAID: AtomicBool = AtomicBool::new(false);
    let read = std::fs::File::open("/dev/urandom").and_then(|mut file| file.read_exact(bytes));
    if let Err(why) = read {
        if !SAID.swap(true, Ordering::Relaxed) {
            log(
                Level::Error,
                &format!(
                    "rocx native: the system's random source (/dev/urandom) wasn't read: {why}"
                ),
            );
        }
        for chunk in bytes.chunks_mut(8) {
            let mut hasher = std::collections::hash_map::RandomState::new().build_hasher();
            hasher.write_u64(rocx_engine::Platform::epoch_nanos(&Phone));
            chunk.copy_from_slice(&hasher.finish().to_le_bytes()[..chunk.len()]);
        }
    }
}

/// When the process started, for the engine's clock that only goes forward (`Platform::now`).
fn process_start() -> std::time::Instant {
    static START: OnceLock<std::time::Instant> = OnceLock::new();
    *START.get_or_init(std::time::Instant::now)
}

/// The timers on their threads (`Platform::timer`), and the streams (`Platform::stream`), by id: how
/// to stop each.
static TIMERS: Mutex<Vec<(u64, Arc<AtomicBool>)>> = Mutex::new(Vec::new());
static STREAMS: Mutex<Vec<(u64, http::Stopper)>> = Mutex::new(Vec::new());

impl rocx_engine::Platform for Phone {
    fn epoch_ms(&self) -> u64 {
        now_millis()
    }
    fn epoch_nanos(&self) -> u64 {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|since| since.as_nanos() as u64)
            .unwrap_or(0)
    }
    fn now(&self) -> f64 {
        process_start().elapsed().as_secs_f64() * 1000.0
    }
    fn random(&self) -> u64 {
        let mut bytes = [0u8; 8];
        system_random(&mut bytes);
        u64::from_le_bytes(bytes)
    }
    fn log(&self, level: Level, text: &str) {
        log(level, text);
    }
    fn request(&self, request: rocx_engine::Request) {
        http::send(
            request.id, request.method, request.url, request.headers, request.body, request.retry,
        );
    }
    fn stream(&self, id: u64, url: &str, headers: &[(String, String)]) {
        let stopper = http::Stopper::default();
        STREAMS.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).push((id, stopper.clone()));
        http::stream(id, url.to_string(), headers.to_vec(), stopper);
    }
    fn stop_stream(&self, id: u64) {
        let mut streams = STREAMS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        streams.retain(|(each, stopper)| {
            if *each == id {
                stopper.stop();
            }
            *each != id
        });
    }
    fn timer(&self, id: u64, ms: u64, repeat: bool) {
        let stop = Arc::new(AtomicBool::new(false));
        TIMERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).push((id, stop.clone()));
        timer(id, ms, repeat, stop);
    }
    fn clear_timer(&self, id: u64) {
        let mut timers = TIMERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        timers.retain(|(each, stop)| {
            if *each == id {
                stop.store(true, Ordering::Relaxed);
            }
            *each != id
        });
    }
    fn call(&self, name: &str, arg: &str) -> bool {
        call_native(name, arg)
    }
    fn ask(&self, name: &str, arg: &str) -> Option<String> {
        // rocx's own questions (D-164): the system's languages, from the shell.
        if name == "rocx:languages" {
            let languages = PLATFORM.get().map(|platform| platform.languages()).unwrap_or_default();
            let mut answer = String::from("[");
            for (at, tag) in languages.iter().enumerate() {
                if at > 0 {
                    answer.push(',');
                }
                json::quote(tag, &mut answer);
            }
            answer.push(']');
            return Some(answer);
        }
        // packages/device's `Updates` (D-268).
        if name == "updates.state" {
            return Some(updates::state().into());
        }
        if name == "updates.version" {
            return Some(updates::version());
        }
        let origin = engine::with(|engine| engine.origin.clone());
        let answer = PLATFORM.get().and_then(|platform| platform.ask(name, arg, &origin));
        if answer.is_none() {
            // Told once a name, as the browser tells it: an app asks again and again.
            static UNASKED: std::sync::Mutex<Vec<String>> = std::sync::Mutex::new(Vec::new());
            if let Ok(mut told) = UNASKED.lock()
                && !told.iter().any(|each| each == name)
            {
                told.push(name.to_string());
                log(
                    Level::Warn,
                    &format!(
                        "rocx native: the phone has no answer called {name} (Browser.ask!): it is unanswered"
                    ),
                );
            }
        }
        answer
    }
    fn open(&self, url: &str) -> bool {
        open(url)
    }
    fn leave_site(&self, from: &url::Url, to: &url::Url) -> bool {
        handoff::begin(from, to)
    }
    fn started(&self) {
        handoff::after_start();
    }
    fn page_transition(&self) {
        native::page_transition();
    }
    fn scroll(&self) -> (f32, f32) {
        scrolled()
    }
    fn focus(&self, node: dom::NodeId) -> bool {
        focus(&views_up(node))
    }
    fn reveal(&self, node: dom::NodeId) -> bool {
        reveal(&views_up(node))
    }
    fn before(
        &self,
        event: &str,
        target: dom::NodeId,
        value: &str,
        submitter: Option<dom::NodeId>,
    ) -> rocx_engine::Said {
        pages::before(event, target, value, submitter)
    }
    fn after(&self, event: &str, target: dom::NodeId, value: &str, submitter: Option<dom::NodeId>) {
        pages::after(event, target, value, submitter);
    }
    fn element(
        &self,
        element: dom::NodeId,
        tag: &str,
        event: &str,
        target: dom::NodeId,
        value: &str,
    ) {
        element_event(element as u64 + 1, tag, event, target as u64 + 1, value);
    }
    fn activation(&self, dom: &dom::Dom, path: &[dom::NodeId]) -> Option<forms::Activation> {
        controls::activation(dom, path)
    }
    fn invalid(
        &self,
        dom: &dom::Dom,
        values: &fx::HashMap<dom::NodeId, String>,
        form: dom::NodeId,
        submitter: Option<dom::NodeId>,
    ) -> Option<(dom::NodeId, String)> {
        controls::invalid(dom, values, form, submitter)
    }
    fn set_invalid(&self, node: dom::NodeId, said: Option<String>) {
        controls::set_invalid(node, said);
    }
    fn files(&self, node: dom::NodeId) -> Vec<forms::Picked> {
        controls::files_of(node)
    }
    fn file(&self, url: &str) -> Option<forms::Picked> {
        controls::file_of(url)
    }
    fn pick(&self, node: dom::NodeId, accept: &str, multiple: bool) -> bool {
        pick(node as u64 + 1, accept, multiple)
    }
    fn answered(&self, id: u64, result: Result<http::Answered, String>) {
        handoff::answered(id, result);
    }
}

/// A node's view, then those of the elements above it (the first that has one is the one shown).
fn views_up(node: dom::NodeId) -> Vec<u64> {
    engine::with(|engine| {
        let mut chain = Vec::new();
        let mut at = Some(node);
        while let Some(each) = at {
            chain.push(each as u64 + 1);
            at = engine.dom.nodes.get(each).and_then(|each| each.parent());
        }
        chain
    })
}

/// Android's back (the button, the gesture), on the main thread: the history's entry before
/// (D-138), and the screen's changes sent. False at the first entry: the app closes.
pub fn back() -> bool {
    if !engine::started() {
        return false;
    }
    let went = nav::back();
    pump();
    went
}

/// The screen's density (`Platform::density`), asked once.
pub(crate) fn density() -> f32 {
    static DENSITY: OnceLock<f32> = OnceLock::new();
    match PLATFORM.get() {
        Some(platform) => *DENSITY.get_or_init(|| platform.density()),
        None => 1.0,
    }
}

/// Where files that may be lost are kept (`Platform::cache_dir`), asked once.
pub(crate) fn cache_dir() -> Option<String> {
    static CACHE: OnceLock<Option<String>> = OnceLock::new();
    CACHE.get_or_init(|| PLATFORM.get().and_then(|platform| platform.cache_dir())).clone()
}

/// How far the screen is scrolled (`Platform::scroll`).
pub(crate) fn scrolled() -> (f32, f32) {
    PLATFORM.get().map(|platform| platform.scroll()).unwrap_or((0.0, 0.0))
}

/// A view focused (`Platform::focus`).
pub(crate) fn focus(views: &[u64]) -> bool {
    // Once what the flush changed is on the screen (D-142): a field the same handler showed (a
    // palette's) has no view before the render, as a browser's `focus()` comes after the DOM change.
    LATER.with(|later| later.borrow_mut().push((true, views.to_vec())));
    PLATFORM.get().is_some()
}

thread_local! {
    /// `focus` and `reveal` asked during a flush, done once its render is applied.
    static LATER: std::cell::RefCell<Vec<(bool, Vec<u64>)>> = const { std::cell::RefCell::new(Vec::new()) };
}

/// What `focus` and `reveal` asked, done now that the render is applied.
fn focus_later() {
    let asked = LATER.with(|later| std::mem::take(&mut *later.borrow_mut()));
    let Some(platform) = PLATFORM.get() else { return };
    for (focus, views) in asked {
        if focus {
            platform.focus(&views);
        } else {
            platform.reveal(&views);
        }
    }
}

/// An element's phone half told of an event (`Platform::element`).
pub(crate) fn element_event(view: u64, tag: &str, event: &str, target: u64, value: &str) {
    if let Some(platform) = PLATFORM.get() {
        platform.element(view, tag, event, target, value);
    }
}

/// A request of the shell's (D-139: an element's phone half uploading a file), on a thread of its
/// own, as the page's are: its path the app's server's, the app's cookies, `origin` on what isn't
/// a GET. Its answer comes back on the main thread (`Platform::fetched`).
pub fn fetch(token: u64, method: &str, url: &str, headers: &str, body: Vec<u8>) {
    let (full, origin) = engine::with(|engine| {
        (engine.full_url(url), url::Url::parse(&engine.origin).map(|url| url.origin))
    });
    let mut lines: Vec<(String, String)> = headers
        .lines()
        .filter_map(|line| line.split_once(':'))
        .map(|(name, value)| (name.trim().to_string(), value.trim().to_string()))
        .collect();
    if !matches!(method, "GET" | "HEAD")
        && let Some(origin) = origin
        && !lines.iter().any(|(name, _)| name.eq_ignore_ascii_case("origin"))
    {
        lines.push(("origin".into(), origin));
    }
    let made = generation();
    let method = method.to_string();
    std::thread::spawn(move || {
        let answer = http::fetch_bytes(&method, &full, &lines, &body, false);
        post(Message::Fetched(made, token, answer));
    });
}

/// A file input's picker opened (`Platform::pick`).
pub(crate) fn pick(view: u64, accept: &str, multiple: bool) -> bool {
    PLATFORM.get().is_some_and(|platform| platform.pick(view, accept, multiple))
}

/// A view scrolled into view (`Platform::reveal`).
pub(crate) fn reveal(views: &[u64]) -> bool {
    LATER.with(|later| later.borrow_mut().push((false, views.to_vec())));
    PLATFORM.get().is_some()
}

/// `url` opened in a browser tab (`Platform::tab`, D-144).
pub(crate) fn tab(url: &str) -> bool {
    let shown = url.split(['?', '#']).next().unwrap_or(url);
    log(Level::Info, &format!("rocx: opening {shown} in a browser tab"));
    PLATFORM.get().is_some_and(|platform| platform.tab(url))
}

/// Google's own account sheet (`Platform::google`, D-150).
pub(crate) fn google(client_id: &str, nonce: &str) -> bool {
    log(Level::Info, "rocx: showing Google's account sheet");
    PLATFORM.get().is_some_and(|platform| platform.google(client_id, nonce))
}

/// `url` opened by the system (`Platform::open`).
pub(crate) fn open(url: &str) -> bool {
    let shown = url.split(['?', '#']).next().unwrap_or(url);
    log(Level::Info, &format!("rocx: opening {shown} elsewhere"));
    PLATFORM.get().is_some_and(|platform| platform.open(url))
}

/// A new build of the app (`module`, the dev client's), started afresh as a browser's reload starts
/// a page: the last build's engine let go of, and its module whole, memory and all (nothing in it is
/// released first); nothing of its state kept; the new one started at `path`, mounted, and the whole
/// screen sent. One that can't run says why, and what was there is gone.
pub fn restart(
    platform: Box<dyn Platform>,
    module: &[u8],
    origin: &str,
    path: &str,
) -> Result<(), String> {
    let _ = PLATFORM.set(platform);
    engine::reset();
    native::forget_shown();
    media::forget();
    pages::reset();
    GENERATION.fetch_add(1, Ordering::Relaxed);
    INBOX.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clear();
    machine::load(module)?;
    engine::init(Rc::new(Phone), origin.to_string(), path.to_string());
    nav::start(path);
    pump();
    Ok(())
}

/// What the phone's shell asks the host (D-139), on the main thread: `cookie` (the jar's `cookie`
/// header for a URL: a video's player sends it), `attr` (`<view id>\n<name>`: an element's attribute
/// as `=<value>`, "" when it has none, for an element's phone half), `tag` (`<view id>`: its tag),
/// `reload` (the page asked for again where it is, a half's `location.reload()`), `handoff`
/// (`<path>\n<the app's URI>`, before the start: signing in through a browser tab, D-144),
/// `returned` (the app opened at its URI: the tab sent it back; "1" when it was the app's), `google`
/// (the path of the app's sign-in with Google, before the start, when the phone has Google's own
/// account sheet, D-150) and `google-signed` (`<token|cancel|failed>\n<the ID token, or why>`: what
/// the sheet came to; "1" when a sign-in waited for it); a page half's
/// (D-141, `pages::ask`): `page-events`, `path`, `cookie.read`, `cookie.write`, `query`, `closest`,
/// `matches`, `contains`, `set`, `resume`, `drop`. "" for nothing.
pub fn ask(what: &str, arg: &str) -> String {
    // A page half's (D-141): where the page is, its cookies, its elements.
    if let Some(answer) = pages::ask(what, arg) {
        return answer;
    }
    match what {
        // The phone's "remove animations" (D-142): `prefers-reduced-motion: reduce`.
        "reduced-motion" => {
            native::set_reduced_motion(arg == "1");
            if engine::started() {
                pump();
            }
            String::new()
        }
        // The app's updates over the air (D-268), before the start: where they are (`updates::
        // configure`; answered with the folder of the one to start, "" for the app as installed),
        // and one that didn't start (why; answered with what to start instead). Then the app up,
        // shown again and left, and whether one waits ("1").
        "updates" => {
            if let Some(dir) = FILES.get() {
                updates::configure(std::path::Path::new(dir), arg);
            }
            updates::choose()
        }
        // The installed app's version (D-272), before the start.
        "version" => {
            updates::installed_as(arg);
            String::new()
        }
        // The app's stylesheets' order (D-281), beside their tables, before the start.
        "sheets" => {
            native::set_order(arg);
            String::new()
        }
        "updates-failed" => {
            native::forget_tables();
            updates::failed(arg)
        }
        "updates-started" => {
            updates::started();
            String::new()
        }
        "updates-shown" => {
            updates::came_back();
            String::new()
        }
        "updates-left" => {
            updates::left();
            String::new()
        }
        "updates-ready" => {
            if updates::ready() {
                "1".into()
            } else {
                String::new()
            }
        }
        "cookie" => cookies::for_request(arg, now_millis()).unwrap_or_default(),
        "attr" => {
            let Some((id, name)) = arg.split_once('\n') else { return String::new() };
            let Some(node) = id.parse::<u64>().ok().and_then(native::node_of) else {
                return String::new();
            };
            // `=` and its value; "" when it has none (an empty one is `=`).
            engine::with(|engine| engine.dom.attr(node, name).map(|value| format!("={value}")))
                .unwrap_or_default()
        }
        // An element's tag (`<view id>`).
        "tag" => {
            let Some(node) = arg.parse::<u64>().ok().and_then(native::node_of) else {
                return String::new();
            };
            engine::with(|engine| engine.dom.tag(node).map(str::to_string)).unwrap_or_default()
        }
        // Signing in through a browser tab (D-144): its settings, and the tab sending the app back.
        "handoff" => {
            handoff::configure(arg);
            String::new()
        }
        // Google's own account sheet (D-150): the path of the app's sign-in with Google, before the
        // start, when the phone has the sheet; and what the sheet came to (`<outcome>\n<value>`:
        // `token`, `cancel`, `failed`). "1" when a sign-in was waiting for it.
        "google" => {
            handoff::configure_google(arg);
            String::new()
        }
        "google-signed" => {
            let (outcome, value) = arg.split_once('\n').unwrap_or((arg, ""));
            let waited = handoff::signed(outcome, value);
            if engine::started() {
                pump();
            }
            if waited { "1".into() } else { String::new() }
        }
        "returned" => {
            let ours = handoff::returned(arg);
            if engine::started() {
                pump();
            }
            if ours { "1".into() } else { String::new() }
        }
        // A half's `location.reload()`: the page asked for again where it is.
        "reload" => {
            let path = engine::with(|engine| engine.path.clone());
            nav::navigate(&path, nav::Options { replace: true, ..Default::default() });
            pump();
            String::new()
        }
        _ => String::new(),
    }
}

/// A key of the phone's keyboard (D-142), on the main thread: `keydown` or `keyup` on view `id`'s
/// element (0: the focused one, else the body, as a browser's `document.activeElement`), its value
/// `<shift><ctrl><alt><meta><mod><key>\t<code>` (engine.rs's `KeyPress`). Whether a handler took it
/// (`preventDefault`: a field doesn't type it then).
pub fn key(id: u64, name: &str, value: &str) -> bool {
    if !engine::started() {
        return false;
    }
    let node = native::node_of(id).or_else(native::focused).or_else(engine::body);
    let Some(node) = node else { return false };
    let prevented = engine::dispatch(node, name, value);
    pump();
    prevented
}

/// A frame of the phone's display (D-142: Android's Choreographer), at `now` ms on its clock:
/// `on_frame!`'s handlers run (and what they changed is sent), then every moving view's look is.
/// Whether more frames are wanted.
pub fn tick(now: f64) -> bool {
    if !engine::started() {
        return false;
    }
    let (ran, _) = engine::frame(now);
    if ran {
        pump();
    }
    let (ops, events) = native::tick(now);
    if !ops.is_empty()
        && let Some(platform) = PLATFORM.get()
    {
        platform.apply(&ops);
    }
    let mut changed = false;
    for (node, name, value) in events {
        if engine::with(|engine| engine.listens(node, name)) {
            engine::fire(node, name, &value);
            changed = true;
        }
    }
    let done = native::take_done();
    for token in &done {
        engine::left(*token);
    }
    if changed || !done.is_empty() {
        pump();
    }
    native::moving() || engine::wants_frames()
}

/// An event on a native view (its id, the event's name, its value), as the DOM's.
pub fn event(id: u64, name: &str, value: &str) {
    // The screen scrolled (D-198): what watches where it is on the screen is told (`pump`'s end,
    // `native::places`).
    if name == "screen:scroll" {
        pump();
        return;
    }
    // A view pressed (`active` 1) or let go (0), D-142: `:active` follows, when the page's CSS has it.
    if name == "active" {
        if let Some(node) = native::node_of(id)
            && engine::started()
            && native::styles_active()
        {
            native::note(node, if value == "1" { "active:1" } else { "active:0" });
            pump();
        }
        return;
    }
    // A finger on a view that hears a pointer (`pointer`), not a tap: pointer.rs.
    if name == "touch" {
        if engine::started() && pointer::touch(id, value) {
            pump();
        }
        return;
    }
    // A video's player knows its size (D-139): the element's natural size from now on.
    if name == "loadedmetadata"
        && let Some(src) =
            native::shown_views().get(&id).and_then(|view| view.props.get("src").cloned())
    {
        media::video_said(&src, value);
        if let Some(node) = native::node_of(id) {
            engine::with(|engine| engine.dom.touch(node));
        }
    }
    if let Some(node) = native::node_of(id) {
        // What the system's picker gave a file input (D-139): what it holds, then its `input` and
        // `change`, given the files as a browser gives them (`Html.File`s).
        if name == "files" {
            let files = controls::picked(node, value);
            engine::dispatch(node, "input", &files);
            engine::dispatch(node, "change", &files);
            pump();
            return;
        }
        native::note(node, name);
        if name == "scroll" {
            native::scrolled(node, value);
        }
        engine::dispatch(node, name, value);
    }
    pump();
}

/// On the main thread: what other threads posted (answers, timers), then a flush, then the
/// screen's changes, sent as one batch.
pub fn pump() {
    let messages =
        std::mem::take(&mut *INBOX.lock().unwrap_or_else(|poisoned| poisoned.into_inner()));
    let now = generation();
    for message in messages {
        match message {
            Message::Answer(made, id, result) if made == now => engine::answered(id, result),
            Message::Fired(made, id) if made == now => engine::fired(id),
            Message::Heard(made, id, heard) if made == now => live::heard(id, heard),
            Message::Media(made, loaded) if made == now => media::loaded(loaded),
            Message::Page(made, work) if made == now => pages::work(work),
            Message::Settled => updates::left(),
            Message::Fetched(made, token, answer) if made == now => {
                if let Some(platform) = PLATFORM.get() {
                    match answer {
                        Ok(answer) => {
                            let headers: Vec<String> = answer
                                .headers
                                .iter()
                                .map(|(name, value)| format!("{name}: {value}"))
                                .collect();
                            platform.fetched(
                                token,
                                answer.status,
                                &headers.join("\n"),
                                &answer.body,
                            );
                        }
                        Err(why) => platform.fetched(token, 0, "", why.as_bytes()),
                    }
                }
            }
            _ => {}
        }
    }
    engine::flush();
    engine::with(nav::mark_links);
    engine::send_requests();
    // A phone's views are the engine's document's projection.
    let ops = native::render();
    // Nodes let go of in this flush are in no render from now on: their ids may be used again.
    engine::with(|engine| engine.dom.recycle());
    // A stylesheet the render found named (`Engine::sheet`).
    engine::send_requests();
    if !ops.is_empty()
        && let Some(platform) = PLATFORM.get()
    {
        platform.apply(&ops);
    }
    focus_later();
    // A navigation's scroll, once its views are there (D-138).
    if let Some((x, y)) = engine::with(|engine| engine.nav.scroll_to.take())
        && let Some(platform) = PLATFORM.get()
    {
        platform.scroll_to(x, y);
    }
    // Parts whose transitions out are over (or had none to play) are taken away (D-142).
    let done = native::take_done();
    if !done.is_empty() {
        for token in done {
            engine::left(token);
        }
        let depth = VIEWPORT_ROUNDS.fetch_add(1, Ordering::Relaxed);
        if depth < 4 {
            pump();
        }
        VIEWPORT_ROUNDS.fetch_sub(1, Ordering::Relaxed);
    }
    // Something moves: the display's frames.
    if (native::moving() || engine::wants_frames())
        && let Some(platform) = PLATFORM.get()
    {
        platform.frames();
    }
    live::reconcile();
    // The page halves told of a navigation (D-141).
    if engine::started() {
        pages::after_flush();
    }
    // `on:viewport` (D-137): what the layout found changed, told, and the screen made again (a
    // few rounds at most, as a browser's ResizeObserver loop stops).
    let told = native::viewports();
    // A size container's width changed: its `@container` queries asked again (D-137).
    if told.is_empty() && native::take_rerender() {
        let depth = VIEWPORT_ROUNDS.fetch_add(1, Ordering::Relaxed);
        if depth < 4 {
            // The same style resolution as the render before, as a browser's container queries are:
            // what they change starts no transition (D-142).
            let was = native::settling(true);
            pump();
            native::settling(was);
        }
        VIEWPORT_ROUNDS.fetch_sub(1, Ordering::Relaxed);
    }
    if !told.is_empty() {
        let depth = VIEWPORT_ROUNDS.fetch_add(1, Ordering::Relaxed);
        if depth < 4 {
            for (node, value) in told {
                engine::fire(node, "viewport", &value);
            }
            pump();
        }
        VIEWPORT_ROUNDS.fetch_sub(1, Ordering::Relaxed);
    }
    // `on:inview` and `on:passing` (D-198): where what watches its place is on the screen now,
    // told when it changed (after a render, a scroll view's scroll or the screen's).
    let places = native::places(scrolled().1);
    if !places.is_empty() {
        let depth = VIEWPORT_ROUNDS.fetch_add(1, Ordering::Relaxed);
        if depth < 4 {
            for (node, event, value) in places {
                engine::fire(node, event, &value);
            }
            pump();
        }
        VIEWPORT_ROUNDS.fetch_sub(1, Ordering::Relaxed);
    }
}

/// How deep `on:viewport`'s rounds of pumps are.
static VIEWPORT_ROUNDS: AtomicU64 = AtomicU64::new(0);

/// A timer's thread: posts `Fired(id)` after `ms`, or every `ms`, until `stop`.
fn timer(id: u64, ms: u64, repeat: bool, stop: Arc<AtomicBool>) {
    let made = generation();
    std::thread::spawn(move || {
        loop {
            std::thread::sleep(std::time::Duration::from_millis(ms.max(1)));
            if stop.load(Ordering::Relaxed) {
                return;
            }
            post(Message::Fired(made, id));
            if !repeat {
                // Done: nothing will clear it (the engine forgets a timeout once it fired).
                TIMERS
                    .lock()
                    .unwrap_or_else(|poisoned| poisoned.into_inner())
                    .retain(|(each, _)| *each != id);
                return;
            }
        }
    });
}

/// `Browser.call!(name, arg)`, once the handler is done: the platform's native handler by that
/// name (Android's: `audio.play`, `vibrate.pattern`; native/android/app's `Calls`), else one of the
/// page functions apps commonly register (`calls.rs`: focus, click, reveal, go, replace_query).
/// Whether one did: the engine logs any other, as the browser logs an effect no script registered.
fn call_native(name: &str, arg: &str) -> bool {
    // packages/device's `Updates` (D-268).
    match name {
        "updates.check" => {
            updates::check(true);
            return true;
        }
        "updates.restart" => {
            // The start this makes is a new one: this one ran, and was left.
            updates::left();
            return PLATFORM.get().is_some_and(|platform| platform.restart());
        }
        _ => {}
    }
    let origin = engine::with(|engine| engine.origin.clone());
    if PLATFORM.get().is_some_and(|platform| platform.call(name, arg, &origin)) {
        return true;
    }
    // The page functions apps commonly register, done on the engine's document (D-138).
    calls::call(name, arg)
}
