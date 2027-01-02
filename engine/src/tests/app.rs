//! A stand-in for an app's Roc, in Rust: markup (`Html`) written as web/platform's `Html.serialize!`
//! writes it, and Solid's primitives (`Signal`, `memo`, `effect`, `rows_of`…) calling the hosted
//! functions as `Solid.roc` and `Html.roc` call them, with the same boxes and references. Each
//! function here says which Roc one it stands for: a change there is a change here.
//!
//! A box is a real Roc box (`roc_erased_callable_allocate`, in Roc's memory), whose capture holds
//! what the stand-in put in it (`Held`): a computation the engine runs (`roc_run`, `run` below) or a
//! value only the stand-in reads (a signal's, a memo's, a row's item). Its references are Roc's: the
//! engine retains and releases them as it does an app's, and the capture goes when the last does.
//!
//! The app's two entry points (`mount`, `run`) are given to the engine at run time
//! (`roc::set_entries`).

use crate::abi::{self, RocErasedCallable as Callable, RocHost, RocList, RocStr, RocStrRelease};
use crate::hosted;
use crate::json;
use crate::prelude::*;
use crate::roc;
use core::any::Any;
use core::cell::RefCell;
use core::ffi::c_void;
use core::marker::PhantomData;

// ---- Boxes ----

/// What a box the stand-in made holds.
enum Held {
    /// A computation, a handler or a fallback: what the engine runs (`run_for_host!`'s box).
    Run(Box<dyn Fn() -> String>),
    /// A value (`Box.box(|| value)`).
    Value(Box<dyn Any>),
}

/// A box holding `held`, its one reference the caller's.
fn boxed(held: Held) -> Callable {
    let host = roc::host();
    // SAFETY: Roc's ABI for an erased callable: a capture of one pointer, written before the box
    // is given to anyone; `never_called` and `let_go` have the glue's signatures, and `let_go`
    // takes back the `Rc` written here, once, as the last reference goes.
    unsafe {
        let callable = abi::roc_erased_callable_allocate(
            &host,
            never_called,
            Some(let_go),
            size_of::<*const Held>(),
        );
        abi::roc_erased_callable_capture_ptr(callable)
            .cast::<*const Held>()
            .write(Rc::into_raw(Rc::new(held)));
        callable
    }
}

/// What a box the stand-in made holds, while the box is alive.
fn held_by(callable: Callable) -> *const Held {
    // SAFETY: every box the engine hands the stand-in is one `boxed` made (the engine makes none of
    // its own), alive while it is handed: its capture is the pointer `boxed` wrote.
    unsafe { *abi::roc_erased_callable_capture_ptr(callable).cast::<*const Held>() }
}

// The function Roc's code would call: the stand-in reads its boxes' captures instead.
unsafe extern "C" fn never_called(
    _: *mut RocHost,
    _: *mut u8,
    _: *const u8,
    _: *mut u8,
    _: *mut u8,
    _: *mut *const c_void,
) {
    crate::die("rocx engine's tests: a stand-in's box is called by the stand-in alone")
}

/// A box's last reference gone: what it held goes too.
unsafe extern "C" fn let_go(capture: *mut u8, _: *mut RocHost) {
    // SAFETY: Roc's ABI calls this once, as the box's last reference goes, with its capture: the
    // pointer `boxed` made of an `Rc`, given back once here.
    drop(unsafe { Rc::from_raw(*capture.cast::<*const Held>()) });
}

/// `Box.box(|| value)`.
fn value_box<T: 'static>(value: T) -> Callable {
    boxed(Held::Value(Box::new(value)))
}

/// `Box.box(run)`, for the engine to run.
fn run_box(run: impl Fn() -> String + 'static) -> Callable {
    boxed(Held::Run(Box::new(run)))
}

/// `Box.unbox(value)()`: a value box's value, the box's reference let go of.
fn unboxed<T: Clone + 'static>(callable: Callable) -> T {
    // SAFETY: the box is alive (the caller holds a reference, let go of below).
    let value = match unsafe { &*held_by(callable) } {
        Held::Value(value) => value.downcast_ref::<T>().cloned(),
        Held::Run(_) => None,
    };
    roc::release(callable);
    value.unwrap_or_else(|| crate::die("rocx engine's tests: a value box read as another type"))
}

/// One more reference to a box (Roc's, where a value is used twice).
fn shared(callable: Callable) -> Callable {
    roc::retain(callable)
}

/// `keep!` (Html.roc): a box the engine keeps, by its id, as JSON.
fn keep(run: impl Fn() -> String + 'static) -> String {
    hosted::roc_keep(run_box(run)).to_string()
}

/// A handler the engine keeps (`Host.keep!` of `handled!`'s box), by its id: for a test to run as
/// a timer's handler is run (`Page::act`).
pub(super) fn kept_handler(handler: impl Fn() + 'static) -> u64 {
    hosted::roc_keep(run_box(move || handled(&handler)))
}

// ---- The app's entry points ----

std::thread_local! {
    /// The app's `main!`, while a page shows it (`page::Page`).
    static APP: RefCell<Option<Rc<dyn Fn() -> Html>>> = const { RefCell::new(None) };
    /// What the runs going on hold, as Roc's frames hold what they unboxed (`run`): the innermost
    /// last.
    static RUNNING: RefCell<Vec<Rc<Held>>> = const { RefCell::new(Vec::new()) };
    /// How many rows a list sent with a box to make them (a row the page didn't show yet).
    static ROWS_SENT: core::cell::Cell<u64> = const { core::cell::Cell::new(0) };
}

/// How many rows the page's lists sent with a box to make them: a row the page shows already is
/// its key alone (`Host.row_set!`'s answer, D-197).
pub fn rows_sent() -> u64 {
    ROWS_SENT.with(|sent| sent.get())
}

/// The app the page shows, and its entry points given to the engine.
pub(super) fn start(app: Rc<dyn Fn() -> Html>) {
    APP.with(|slot| *slot.borrow_mut() = Some(app));
    ROWS_SENT.with(|sent| sent.set(0));
    roc::set_entries(mount as *const () as usize, run as *const () as usize);
}

/// A page's box, as a server renders it (`server::render`'s `page`: run as the root).
#[cfg(feature = "render")]
pub(super) fn page_box(app: Rc<dyn Fn() -> Html>) -> Callable {
    run_box(move || serialize(&app()))
}

/// The page is done with: nothing more runs.
pub(super) fn stop() {
    APP.with(|slot| slot.borrow_mut().take());
    RUNNING.with(|running| running.borrow_mut().clear());
}

/// `roc_mount` (`mount_for_host!`): the app's markup.
extern "C" fn mount() -> RocStr {
    let app = APP.with(|slot| slot.borrow().as_ref().map(Rc::as_ptr));
    let Some(app) = app else { crate::die("rocx engine's tests: no app to mount") };
    // SAFETY: `APP` holds the app while the page is up (`stop` lets go of it), so it is alive for
    // the call, which holds nothing of `APP`'s borrow.
    let markup = unsafe { (*app)() };
    roc::given(&serialize(&markup))
}

/// `roc_run` (`run_for_host!`): what a box the engine keeps answers. Roc unboxes it and lets go of
/// the box's reference before it runs what it held, which its frame holds meanwhile: here,
/// `RUNNING` holds it, so a run that ends early (a jump back to its guard) leaves nothing of this
/// frame's to drop.
extern "C" fn run(callable: Callable) -> RocStr {
    let held = held_by(callable);
    // SAFETY: the box is alive (the engine retained it for this call), and with it the `Rc` it
    // holds: one more strong count, for `RUNNING`.
    let kept = unsafe {
        Rc::increment_strong_count(held);
        Rc::from_raw(held)
    };
    let depth = RUNNING.with(|running| {
        let mut running = running.borrow_mut();
        running.push(kept);
        running.len() - 1
    });
    roc::release(callable);
    // SAFETY: `RUNNING` holds the `Rc` until this run is over (below), or until a run around it is.
    let answer = match unsafe { &*held } {
        Held::Run(run) => run(),
        Held::Value(_) => crate::die("rocx engine's tests: a value box run"),
    };
    RUNNING.with(|running| running.borrow_mut().truncate(depth));
    roc::given(&answer)
}

// ---- Markup ----

/// web/platform's `Html`, as far as the tests write it.
#[derive(Clone)]
pub enum Html {
    Element(&'static str, Vec<Attr>, Vec<Html>),
    Text(String),
    /// `Html.text_of`: a text hole.
    TextOf(Rc<dyn Fn() -> String>),
    /// `Html.hole_of`: a hole showing text or markup.
    HoleOf(Rc<dyn Fn() -> Html>),
    /// `Html.branched`: a hole's `if` or `match` (D-070), its case's name or none, and its part.
    Branched(Rc<dyn Fn() -> Option<String>>, Rc<dyn Fn() -> Html>),
    /// `Html.switched`: a level of the page (D-040), its route's name, and the page it makes.
    Switched(Rc<dyn Fn() -> String>, Rc<dyn Fn() -> Html>),
    /// `Html.each`: a `.map`'s rows (D-071), given the list's id, and the fallback.
    Each(Rc<dyn Fn(u64) -> Vec<Row>>, Box<Html>),
    /// `Html.component`.
    Component(Rc<dyn Fn() -> Html>),
    Fragment(Vec<Html>),
    /// `<Loading fallback>`.
    Loading(Box<Html>, Vec<Html>),
    /// `<Errored fallback>`: the fallback given why, and how to try again.
    Errored(Rc<dyn Fn(String, Retry) -> Html>, Vec<Html>),
    /// `Html.template`: a row's markup copied from a skeleton the engine keeps by its site (D-084).
    Template(&'static str, Box<Html>),
    /// `Html.story`: a dev build's story, its part marked.
    Story(Vec<Html>),
}

/// An element's attribute (`Html.Attr`).
#[derive(Clone)]
pub enum Attr {
    /// Written in the file (`Literal`): a template's skeleton has it.
    Literal(&'static str, String),
    Value(&'static str, String),
    ValueOf(&'static str, Rc<dyn Fn() -> String>),
    ClassOf(&'static str, Rc<dyn Fn() -> bool>),
    On(&'static str, Rc<dyn Fn()>),
    OnValue(&'static str, Rc<dyn Fn(String)>),
    Key(String),
    /// `transition:move={…}` (D-031), `transition:out={…}` (D-142): which, its pace 250 ms.
    Transition(&'static str),
}

/// A row of a `.map` (`Html.row!`'s record): its key, how to make it, and whether the page shows it
/// already.
pub struct Row {
    key: String,
    row: Rc<dyn Fn() -> Html>,
    known: bool,
}

pub fn el(tag: &'static str, attrs: Vec<Attr>, children: Vec<Html>) -> Html {
    Html::Element(tag, attrs, children)
}

pub fn text(content: impl Into<String>) -> Html {
    Html::Text(content.into())
}

pub fn text_of(compute: impl Fn() -> String + 'static) -> Html {
    Html::TextOf(Rc::new(compute))
}

pub fn hole_of(compute: impl Fn() -> Html + 'static) -> Html {
    Html::HoleOf(Rc::new(compute))
}

/// What rocx writes for a hole's `if` or `match` that reads what changes (D-070): `case` names the
/// branch (none: nothing shows), `made` makes its part.
pub fn branched(
    case: impl Fn() -> Option<String> + 'static,
    made: impl Fn() -> Html + 'static,
) -> Html {
    Html::Branched(Rc::new(case), Rc::new(made))
}

/// What rocx writes for a route's level (D-040): `route` names the page where the app is, `made`
/// makes it.
pub fn level(route: impl Fn() -> String + 'static, made: impl Fn() -> Html + 'static) -> Html {
    Html::Switched(Rc::new(route), Rc::new(made))
}

pub fn component(run: impl Fn() -> Html + 'static) -> Html {
    Html::Component(Rc::new(run))
}

/// `Html.lazy` (D-254): a `<Lazy>` part, an `if`'s part whose case is its code (`Host.part!`):
/// made once that is in, and until then waiting as a read does.
pub fn lazy(name: &'static str, children: impl Fn() -> Vec<Html> + 'static) -> Html {
    branched(
        move || {
            hosted::roc_part(roc::given(name));
            Some(name.to_string())
        },
        move || fragment(children()),
    )
}

pub fn fragment(parts: Vec<Html>) -> Html {
    Html::Fragment(parts)
}

pub fn loading(fallback: Html, children: Vec<Html>) -> Html {
    Html::Loading(Box::new(fallback), children)
}

pub fn errored(fallback: impl Fn(String, Retry) -> Html + 'static, children: Vec<Html>) -> Html {
    Html::Errored(Rc::new(fallback), children)
}

/// What rocx writes around a story a dev build shows (`Html.story`).
pub fn story(children: Vec<Html>) -> Html {
    Html::Story(children)
}

/// An attribute written in the file (`name="value"`).
pub fn literal(name: &'static str, value: impl Into<String>) -> Attr {
    Attr::Literal(name, value.into())
}

/// What rocx writes for a row's root that is markup (`Html.template`, D-084).
pub fn template(site: &'static str, markup: Html) -> Html {
    Html::Template(site, Box::new(markup))
}

pub fn attr(name: &'static str, value: impl Into<String>) -> Attr {
    Attr::Value(name, value.into())
}

pub fn attr_of(name: &'static str, compute: impl Fn() -> String + 'static) -> Attr {
    Attr::ValueOf(name, Rc::new(compute))
}

pub fn class_of(name: &'static str, compute: impl Fn() -> bool + 'static) -> Attr {
    Attr::ClassOf(name, Rc::new(compute))
}

pub fn on(event: &'static str, handler: impl Fn() + 'static) -> Attr {
    Attr::On(event, Rc::new(handler))
}

pub fn on_value(event: &'static str, handler: impl Fn(String) + 'static) -> Attr {
    Attr::OnValue(event, Rc::new(handler))
}

pub fn key(id: impl Into<String>) -> Attr {
    Attr::Key(id.into())
}

pub fn transition(way: &'static str) -> Attr {
    Attr::Transition(way)
}

/// `Html.serialize!`: the markup as the engine reads it, each computation, handler and fallback
/// kept by it (its id in the JSON).
pub fn serialize(node: &Html) -> String {
    match node {
        Html::Element(tag, attrs, children) => format!(
            r#"{{"t":"e","tag":{},"a":[{}],"c":[{}]}}"#,
            json::quoted(tag),
            attrs.iter().map(attribute).collect::<Vec<_>>().join(","),
            nodes(children)
        ),
        Html::Text(content) => format!(r#"{{"t":"s","v":{}}}"#, json::quoted(content)),
        Html::TextOf(compute) => {
            let compute = compute.clone();
            format!(r#"{{"t":"x","r":{}}}"#, keep(move || json::quoted(&compute())))
        }
        Html::HoleOf(compute) => {
            let compute = compute.clone();
            let shown = keep(move || match compute() {
                Html::Text(content) => json::quoted(&content),
                markup => serialize(&markup),
            });
            format!(r#"{{"t":"hx","r":{shown}}}"#)
        }
        Html::Branched(case, made) => {
            let (case, made) = (case.clone(), made.clone());
            format!(
                r#"{{"t":"show","b":1,"r":{},"with":{},"fallback":{{"t":"f","c":[]}}}}"#,
                keep(move || case_json(&*case)),
                keep(move || serialize(&made()))
            )
        }
        Html::Switched(route, made) => {
            let (route, made) = (route.clone(), made.clone());
            format!(
                r#"{{"t":"show","r":{},"with":{},"fallback":{{"t":"f","c":[]}}}}"#,
                keep(move || case_json(&|| Some(route()))),
                keep(move || serialize(&made()))
            )
        }
        Html::Each(made_rows, fallback) => {
            let id = hosted::roc_for_new();
            let made_rows = made_rows.clone();
            let listed = keep(move || {
                let rows: Vec<String> = made_rows(id)
                    .into_iter()
                    .map(|entry| {
                        if entry.known {
                            return json::quoted(&entry.key);
                        }
                        ROWS_SENT.with(|sent| sent.set(sent.get() + 1));
                        let row = entry.row;
                        format!(
                            r#"{{"k":{},"r":{}}}"#,
                            json::quoted(&entry.key),
                            keep(move || serialize(&row()))
                        )
                    })
                    .collect();
                format!("[{}]", rows.join(","))
            });
            format!(r#"{{"t":"for","id":{id},"r":{listed},"fallback":{}}}"#, made(fallback))
        }
        Html::Component(run) => {
            let run = run.clone();
            format!(r#"{{"t":"c","r":{}}}"#, keep(move || serialize(&run())))
        }
        Html::Fragment(parts) => format!(r#"{{"t":"f","c":[{}]}}"#, nodes(parts)),
        Html::Loading(fallback, children) => {
            format!(r#"{{"t":"loading","fallback":{},"c":[{}]}}"#, made(fallback), nodes(children))
        }
        Html::Errored(fallback, children) => {
            let fallback = fallback.clone();
            let shown = keep(move || {
                let boundary = hosted::roc_boundary();
                let why = roc::taken(hosted::roc_problem());
                serialize(&fallback(why, Retry(boundary)))
            });
            format!(r#"{{"t":"errored","r":{shown},"c":[{}]}}"#, nodes(children))
        }
        Html::Template(site, markup) => templated(site, markup),
        Html::Story(children) => format!(r#"{{"t":"story","c":[{}]}}"#, nodes(children)),
    }
}

/// `template!`: a row's markup as a template's copy, its parts in its skeleton's slots' order, the
/// skeleton with them the first time (an even answer); as it is where the engine makes no templates
/// (0) or a skeleton can't hold it.
fn templated(site: &str, markup: &Html) -> String {
    let rooted = matches!(markup, Html::Element(..));
    let answer = if rooted { hosted::roc_template(roc::given(site)) } else { 0 };
    let parts = || {
        let mut parts = Vec::new();
        template_parts(markup, &mut parts);
        parts.join(",")
    };
    if !answer.is_multiple_of(2) {
        format!(r#"{{"t":"tpl","s":{},"p":[{}]}}"#, answer / 2, parts())
    } else if answer != 0 && templatable(markup) {
        format!(r#"{{"t":"tpl","s":{},"k":{},"p":[{}]}}"#, answer / 2, skeleton(markup), parts())
    } else {
        serialize(markup)
    }
}

/// `templatable`: an element at its root, none whose content isn't read as markup.
fn templatable(node: &Html) -> bool {
    match node {
        Html::Element(tag, _, children) => {
            !["script", "style", "title", "textarea"].contains(tag)
                && children
                    .iter()
                    .all(|child| !matches!(child, Html::Element(..)) || templatable(child))
        }
        _ => false,
    }
}

/// `skeleton`: the elements, the attributes written in the file and a slot (`["?"]`) for each other,
/// the text written in the file, and a slot (`{"t":"?"}`) for any other child.
fn skeleton(node: &Html) -> String {
    let Html::Element(tag, attrs, children) = node else { return r#"{"t":"?"}"#.to_string() };
    let attrs: Vec<String> = attrs
        .iter()
        .map(|attribute| match attribute {
            Attr::Literal(name, value) => {
                format!(r#"["v",{},{}]"#, json::quoted(name), json::quoted(value))
            }
            _ => r#"["?"]"#.to_string(),
        })
        .collect();
    let children: Vec<String> = children
        .iter()
        .map(|child| match child {
            Html::Element(..) => skeleton(child),
            Html::Text(content) => format!(r#"{{"t":"s","v":{}}}"#, json::quoted(content)),
            _ => r#"{"t":"?"}"#.to_string(),
        })
        .collect();
    format!(
        r#"{{"t":"e","tag":{},"a":[{}],"c":[{}]}}"#,
        json::quoted(tag),
        attrs.join(","),
        children.join(",")
    )
}

/// `parts!`: a template's parts in its skeleton's slots' order: an element's attributes not written
/// in the file, then its children's (an element's own, in turn).
fn template_parts(node: &Html, out: &mut Vec<String>) {
    let Html::Element(_, attrs, children) = node else { return out.push(serialize(node)) };
    for each in attrs {
        if !matches!(each, Attr::Literal(..)) {
            out.push(attribute(each));
        }
    }
    for child in children {
        match child {
            Html::Element(..) => template_parts(child, out),
            Html::Text(_) => {}
            _ => out.push(serialize(child)),
        }
    }
}

fn nodes(parts: &[Html]) -> String {
    parts.iter().map(serialize).collect::<Vec<_>>().join(",")
}

/// `made!` (Html.roc): a part made later, as a component is; an empty fragment as it is.
fn made(part: &Html) -> String {
    match part {
        Html::Fragment(parts) if parts.is_empty() => r#"{"t":"f","c":[]}"#.to_string(),
        _ => {
            let part = part.clone();
            format!(r#"{{"t":"c","r":{}}}"#, keep(move || serialize(&part)))
        }
    }
}

/// `case_json!`: a case's name as the engine compares it (`"#name"`), or `false` for none.
fn case_json(case: &dyn Fn() -> Option<String>) -> String {
    match case() {
        Some(name) => json::quoted(&format!("#{name}")),
        None => "false".to_string(),
    }
}

/// `attribute!`: one attribute, as the engine reads it (`[kind, name, value]`).
fn attribute(attribute: &Attr) -> String {
    let name = |name: &str| json::quoted(name);
    match attribute {
        Attr::Literal(attr, value) | Attr::Value(attr, value) => {
            format!(r#"["v",{},{}]"#, name(attr), json::quoted(value))
        }
        Attr::ValueOf(attr, compute) => {
            let compute = compute.clone();
            format!(r#"["vo",{},{}]"#, name(attr), keep(move || json::quoted(&compute())))
        }
        Attr::ClassOf(class, compute) => {
            let compute = compute.clone();
            format!(r#"["co",{},{}]"#, name(class), keep(move || compute().to_string()))
        }
        Attr::On(event, handler) => {
            let handler = handler.clone();
            format!(r#"["on",{},{}]"#, name(event), keep(move || handled(|| handler())))
        }
        Attr::OnValue(event, handler) => {
            let handler = handler.clone();
            let run = move || handled(|| handler(roc::taken(hosted::roc_event_value())));
            format!(r#"["on",{},{}]"#, name(event), keep(run))
        }
        Attr::Key(id) => format!(r#"["k",{}]"#, json::quoted(id)),
        Attr::Transition(way) => {
            format!(r#"["tr",{},{{"h":[["opacity","0"]],"ms":250}}]"#, name(way))
        }
    }
}

/// `handled!`: a handler, which answers nothing.
fn handled(handler: impl FnOnce()) -> String {
    handler();
    String::new()
}

// ---- Solid ----

/// `create_signal!`'s signal: its getter and setter, by its id.
pub struct Signal<T> {
    id: u64,
    value: PhantomData<fn() -> T>,
}

impl<T> Clone for Signal<T> {
    fn clone(&self) -> Self {
        *self
    }
}

impl<T> Copy for Signal<T> {}

impl<T: Clone + PartialEq + 'static> Signal<T> {
    /// `create_signal!(value)`, its writes compared with `==`.
    pub fn new(value: T) -> Signal<T> {
        Signal { id: hosted::roc_signal_new(value_box(value)), value: PhantomData }
    }

    /// `read!`.
    pub fn get(self) -> T {
        unboxed(hosted::roc_signal_get(self.id))
    }

    /// `write!`: nothing, if it is the value the handler's writes so far leave.
    pub fn set(self, next: T) {
        let latest: T = unboxed(hosted::roc_signal_latest(self.id));
        if latest != next {
            hosted::roc_signal_set(self.id, value_box(next));
        }
    }

    /// `update!`: what `change` makes of the value the handler's writes so far leave.
    pub fn update(self, change: impl FnOnce(T) -> T) {
        hosted::roc_own_writes(true);
        let latest = self.get();
        hosted::roc_own_writes(false);
        self.set(change(latest));
    }
}

/// `create_optimistic!`'s value over `source`: a signal of what a handler wrote, `None` while
/// nothing is held.
#[derive(Clone, Copy)]
pub struct Optimistic {
    id: u64,
    source: Signal<u64>,
}

impl Optimistic {
    pub fn new(source: Signal<u64>) -> Optimistic {
        Optimistic { id: hosted::roc_signal_new(value_box(None::<u64>)), source }
    }

    pub fn get(self) -> u64 {
        let held: Option<u64> = unboxed(hosted::roc_signal_get(self.id));
        held.unwrap_or_else(|| self.source.get())
    }

    pub fn set(self, next: u64) {
        hosted::roc_optimistic_set(self.id, value_box(Some(next)));
    }
}

/// `create_memo!`'s accessor, by the memo's id.
pub struct Memo<T> {
    id: u64,
    value: PhantomData<fn() -> T>,
}

impl<T> Clone for Memo<T> {
    fn clone(&self) -> Self {
        *self
    }
}

impl<T> Copy for Memo<T> {}

impl<T: Clone + PartialEq + 'static> Memo<T> {
    pub fn get(self) -> T {
        unboxed(hosted::roc_memo_get(self.id))
    }
}

/// `create_memo!`: computed now, and again when what it reads changes; its readers told only when
/// its value isn't `==` the last.
pub fn memo<T: Clone + PartialEq + 'static>(compute: impl Fn() -> T + 'static) -> Memo<T> {
    let run = move || {
        let value = compute();
        let boxed = value_box(value.clone());
        let last: T = unboxed(hosted::roc_memo_last(shared(boxed)));
        hosted::roc_memo_done(boxed, last == value);
        String::new()
    };
    Memo { id: hosted::roc_memo_new(run_box(run)), value: PhantomData }
}

/// `create_effect!`: `compute` now, its reads tracked; `apply` given what it answered once the
/// markup is on the page.
pub fn effect<T: Clone + 'static>(compute: impl Fn() -> T + 'static, apply: impl Fn(T) + 'static) {
    let apply = Rc::new(apply);
    let run = move || {
        let value = compute();
        let apply = apply.clone();
        keep(move || handled(|| apply(value.clone())))
    };
    hosted::roc_effect_new(run_box(run));
}

/// `create_render_effect!` (`effect_with!` with `render`): `apply` at once, as soon as `compute`.
pub fn render_effect<T: Clone + 'static>(
    compute: impl Fn() -> T + 'static,
    apply: impl Fn(T) + 'static,
) {
    let apply = Rc::new(apply);
    let run = move || {
        hosted::roc_effect_options(true, 0);
        let value = compute();
        let apply = apply.clone();
        keep(move || handled(|| apply(value.clone())))
    };
    hosted::roc_effect_new(run_box(run));
}

/// `on_cleanup!`.
pub fn on_cleanup(cleanup: impl Fn() + 'static) {
    hosted::roc_cleanup(run_box(move || handled(&cleanup)));
}

/// `create_selector!`: whether a key is the source's value now, each reader told only when its own
/// key's answer changes. Keys compare as `Str.inspect` writes them: here, as given.
pub fn selector(source: impl Fn() -> String + 'static) -> Selector {
    Selector(hosted::roc_selector_new(run_box(source)))
}

#[derive(Clone, Copy)]
pub struct Selector(u64);

impl Selector {
    pub fn is(self, key: &str) -> bool {
        hosted::roc_selector_is(self.0, roc::given(key))
    }
}

/// `set_interval!`: `tick` every `ms`, as a handler runs (`Host.interval!`), until the `clear` it
/// answers, or the cleanups of what started it.
pub fn interval(ms: u64, tick: impl Fn() + 'static) -> impl Fn() {
    let id = hosted::roc_interval(ms, run_box(move || handled(&tick)));
    move || hosted::roc_clear_timer(id)
}

/// `set_timeout!`: `done` once, `ms` from now, as a handler runs (`Host.timeout!`), unless the
/// `clear` it answers calls it off first.
pub fn timeout(ms: u64, done: impl Fn() + 'static) -> impl Fn() {
    let id = hosted::roc_timeout(ms, run_box(move || handled(&done)));
    move || hosted::roc_clear_timer(id)
}

/// `Browser.call!`: the page's function `name` called with `arg` (JSON), a handler's.
pub fn call(name: &str, arg: &str) {
    hosted::roc_browser_call(roc::given(name), roc::given(arg));
}

/// `Host.fail!`: the running computation or handler fails, with why (it never returns).
pub fn fail(why: &str) -> ! {
    hosted::roc_fail(roc::given(why));
    crate::die("rocx engine's tests: a failure returned")
}

/// A GET of one of the app's endpoints, as `Endpoint`'s read asks it (`Host.fetch!`): its answer's
/// body; a read whose answer isn't in yet waits (the run ends, and runs again once it is).
pub fn read(url: &str) -> String {
    let answer = roc::taken(hosted::roc_fetch(
        roc::given("GET"),
        roc::given(url),
        roc::given(""),
        roc::given(""),
    ));
    let parsed = json::parse(&answer);
    let body = parsed.as_ref().and_then(|answer| answer.get("body")).and_then(json::Value::as_str);
    body.unwrap_or_default().to_string()
}

/// How an `<Errored>`'s fallback tries again (`Host.retry!`, a handler's).
#[derive(Clone, Copy)]
pub struct Retry(u64);

impl Retry {
    pub fn retry(self) {
        hosted::roc_retry(self.0)
    }
}

// ---- Router actions ----

/// `Router.use_action!` called in a component (`Host.action!`): `url`'s forms bound to it.
pub fn action(url: &str) {
    hosted::roc_action(roc::given(url));
}

/// `Action.on_submit!` (`Host.on_submit!`): `hook` given the input each submission to `url` sends.
pub fn on_submit(url: &str, hook: impl Fn(String) + 'static) {
    let run = move || {
        let sent = json::parse(&roc::taken(hosted::roc_event_value()));
        let input = sent.as_ref().and_then(|sent| sent.get("input")).and_then(json::Value::as_str);
        handled(|| hook(input.unwrap_or_default().to_string()))
    };
    hosted::roc_on_submit(roc::given(url), run_box(run));
}

/// `Action.retry!`, a handler's (`Host.submission_retry!`, the latest).
pub fn submission_retry(url: &str) {
    hosted::roc_submission_retry(roc::given(url), 0);
}

/// An action's `send!`, a handler's (`Host.submit!`): a POST of `body` to `url`, sent
/// as `content_type` says, the arg's JSON `input`.
pub fn submit(url: &str, content_type: &str, body: &str, input: &str) {
    hosted::roc_submit(
        roc::given("POST"),
        roc::given(url),
        roc::given(content_type),
        roc::given(body),
        roc::given(input),
    );
}

/// `Action.forget!`, a handler's (`Host.submission_drop!`): the endpoint's submission `id`.
pub fn submission_drop(url: &str, id: u64) {
    hosted::roc_submission_drop(roc::given(url), id);
}

/// The ids of an action's submissions, as `all!` lists them.
pub fn submission_ids(url: &str) -> Vec<u64> {
    let listed = json::parse(&roc::taken(hosted::roc_submissions(roc::given(url))));
    let list =
        listed.as_ref().and_then(|listed| listed.get("list")).and_then(json::Value::as_array);
    list.into_iter()
        .flatten()
        .filter_map(|entry| entry.get("id").and_then(json::Value::as_u64))
        .collect()
}

/// `Action.clear!`, a handler's (`Host.submission_clear!`).
pub fn submission_clear(url: &str) {
    hosted::roc_submission_clear(roc::given(url));
}

/// An action's list, `all!`'s (`Host.submissions!`), read where it is tracked: each submission as
/// its input and state (`{"n":1}:Done`), space-separated.
pub fn submissions(url: &str) -> String {
    let listed = json::parse(&roc::taken(hosted::roc_submissions(roc::given(url))));
    let list =
        listed.as_ref().and_then(|listed| listed.get("list")).and_then(json::Value::as_array);
    let field = |entry: &json::Value, name| {
        entry.get(name).and_then(json::Value::as_str).unwrap_or_default().to_string()
    };
    let each = list
        .into_iter()
        .flatten()
        .map(|entry| format!("{}:{}", field(entry, "input"), field(entry, "state")));
    each.collect::<Vec<_>>().join(" ")
}

// ---- Rows ----

/// A row's item, read where the row is now (`item!` in `Html.row!`: `Host.row_get!`).
pub struct Item<T> {
    list: u64,
    key: Rc<str>,
    value: PhantomData<fn() -> T>,
}

impl<T> Clone for Item<T> {
    fn clone(&self) -> Self {
        Item { list: self.list, key: self.key.clone(), value: PhantomData }
    }
}

impl<T: Clone + 'static> Item<T> {
    pub fn get(&self) -> T {
        unboxed(hosted::roc_row_get(self.list, roc::given(&self.key)))
    }

    /// The row's place in its list now (`Host.row_index!`).
    pub fn index(&self) -> u64 {
        hosted::roc_row_index(self.list, roc::given(&self.key))
    }
}

/// `rows!` (Html.roc): what rocx writes for a hole's `.map` whose list reads what changes (D-071): a
/// row per key, made once, moved as the list changes, told its item changed only when it isn't `==`
/// the one it had.
pub fn rows_of<T: Clone + PartialEq + 'static>(
    items: impl Fn() -> Vec<T> + 'static,
    keyed: impl Fn(&T) -> String + 'static,
    make: impl Fn(Item<T>) -> Html + 'static,
) -> Html {
    let make = Rc::new(make);
    let rows_now = move |id: u64| {
        let items = items();
        let inspected: Vec<String> = items.iter().map(&keyed).collect();
        let keys = row_keys(&inspected);
        items
            .into_iter()
            .enumerate()
            .map(|(index, item)| {
                let row_key = keys.get(index).cloned().unwrap_or_else(|| index.to_string());
                let make = make.clone();
                row(id, row_key, item, move |item| make(item))
            })
            .collect()
    };
    Html::Each(Rc::new(rows_now), Box::new(fragment(Vec::new())))
}

/// `Host.row_keys!`: the keys, each once (equal ones numbered).
fn row_keys(keys: &[String]) -> Vec<String> {
    let host = roc::host();
    let strings: Vec<RocStr> = keys.iter().map(|key| roc::given(key)).collect();
    // SAFETY: each Str `given` made has one reference, which the list takes over (`from_slice`
    // copies the Strs). The answer is the stand-in's to let go of, with its Strs, once read.
    unsafe {
        let answer = hosted::roc_row_keys(RocList::from_slice(&strings, &host));
        let keys = answer.as_slice().iter().map(|key| key.as_str().to_string()).collect();
        answer.release_with::<RocStrRelease>(&host);
        keys
    }
}

/// `Html.row!`: the row's item kept by the engine under its key, and whether the page shows the row
/// already (its item `==` the last).
fn row<T: Clone + PartialEq + 'static>(
    list: u64,
    row_key: String,
    item: T,
    make: impl Fn(Item<T>) -> Html + 'static,
) -> Row {
    let boxed = value_box(item.clone());
    let last: T = unboxed(hosted::roc_row_last(list, roc::given(&row_key), shared(boxed)));
    let known = hosted::roc_row_set(list, roc::given(&row_key), boxed, last == item);
    let getter = Item { list, key: Rc::from(row_key.as_str()), value: PhantomData };
    Row { key: row_key, row: Rc::new(move || make(getter.clone())), known }
}
