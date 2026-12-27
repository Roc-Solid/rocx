//! The engine's server mode (spike/one-engine/REPORT.md, "The server"): a page rendered once, to
//! HTML, with the comments the browser hydrates by (byte for byte as the server wrote it before
//! the engine: the parity tests and the conformance references check it).
//!
//! A render is an engine of its own (`render`): made for the page, the thread's current one while it
//! runs, taken out and put back by the server whenever the request pauses (its coroutine waits for
//! the database or the network, `engine::take`/`engine::put`), and let go of when the document is
//! written. In server mode the engine runs each hole once and tracks nothing (no observers), runs no
//! effect, timer or cleanup (their boxes are let go of: `hosted.rs`), and makes no template (one
//! answers 0, so Roc gives the markup itself). Nothing waits: a memo is computed as it is made, and
//! a read of one of the app's endpoints is answered at once, in the process (`fetch`, through the
//! platform's `read`, which calls its route as the browser's request would, outside the engine's
//! borrow, with the engine taken out). An `<Errored>` whose inside failed shows its fallback where it
//! is, as the walk reaches its end (`errored_fallback` at once, not after the flush), and what is
//! after the failure inside it doesn't run; a failure no
//! `<Errored>` catches, or a crash, stops the render (`Stop`): the page is a 500.
//!
//! What only the server writes is noted here as the engine renders (`Render`): the reads' answers
//! for the page's script (not those inside a `<NoHydration>`, whose region is marked
//! `nohydration:read` instead, D-120), the flash a page read and the password fields its note leaves
//! out, the last `<Title>`, the `<Meta>`/`<Link>`/`<Style>`s, the build's id (`data-build`), the
//! first redirect (a `<Navigate>`, or a read its middleware redirected), the names markup may not
//! have (D-079: never written, logged once), raw text (a `<script>`'s or `<style>`'s, the doctype)
//! and each element's attributes after its style (D-125's `srcset`, D-086's `aria-current`). The
//! writer (`write`) walks the document from its root: the engine's own comments (`""`) left out,
//! attributes in the markup's order (`Dom::order`), text escaped, void elements without an end.

use crate::abi::RocErasedCallable as Callable;
use crate::dom::{ClassPart, Dom, Kind, NodeId, StylePart};
use crate::engine::{self, Engine};
use crate::fx::{HashMap, HashSet};
use crate::html;
use crate::json::{self, Value};
use crate::platform::Platform;
use crate::prelude::*;
use crate::url;
use alloc::borrow::Cow;

/// Why a render stopped: a failure no `<Errored>` caught, or a crash (Roc's, or markup that makes
/// no sense). The page is a 500 either way.
#[derive(Clone, Debug)]
pub enum Stop {
    Failed(String),
    Crashed(String),
}

/// A redirect the page answers with instead (a status from 300 to 399, its `location` and the cookies
/// it sets, `name: value` lines): a `<Navigate>` rendered, or a read its middleware redirected.
#[derive(Clone, Debug)]
pub struct Redirect {
    pub status: u16,
    pub headers: String,
}

/// What a render notes beside the document (the engine's `server` field).
#[derive(Default)]
pub struct Render {
    /// Where the page is (its path and query): a link there or above it is marked (D-086).
    pub here: String,
    /// The GETs of endpoints the page read (`GET <url>`, "", `{"status":…,"body":…}`), each once.
    pub recorded: Vec<[String; 3]>,
    /// How many GETs a `<NoHydration>` read so far (D-120).
    pub region_reads: u64,
    /// Each GET the page made, and its answer: asked again, answered from here.
    pub fetched: HashMap<String, String>,
    /// The flash a plain form's post came back with, if the page read it (`Server.flash!`).
    pub flash: Option<String>,
    /// The names of the page's `<input type="password">`s: fields the flash's note leaves out.
    pub secrets: Vec<String>,
    /// The title the last `<Title>` rendered said.
    pub title: Option<String>,
    /// The `<Meta>`s, `<Link>`s and `<Style>`s rendered (D-054), in order: each its key and markup.
    pub heads: Vec<(String, String)>,
    /// The first redirect the render met.
    pub redirect: Option<Redirect>,
    /// The build's id, if the page's root told it (`Router.app!`, D-040).
    pub build: Option<String>,
    /// The page's number among the app's pages, if the root said it (`Router.set_page!`, D-226), or
    /// the one the render was given (`render_markup`'s `named`).
    pub page: Option<u32>,
    /// The names markup had that it may not (D-079), each once: none of them was written.
    pub refused: Vec<String>,
    /// Text written as it is: a `<script>`'s or `<style>`'s, as the `.rocx` file had it; the doctype.
    pub raw: HashSet<NodeId>,
    /// What an element has after its style, each written already: D-125's, then D-086's.
    pub extra: HashMap<NodeId, Vec<String>>,
    /// Why the render stopped, if it did: nothing runs after.
    pub stopped: Option<Stop>,
    /// The status the page said (`<HttpStatusCode>`, the last one), where the render notes it (a
    /// browser's wasm rendering as the server does; the server notes it for its request).
    pub status: Option<u16>,
    /// The `<Lazy>` parts the page rendered (D-254), by name, each once: where the app's wasm is
    /// split, their chunks load with the page's (`loads`).
    pub parts: Vec<String>,
}

/// A page rendered: its document, or the redirect it answers with; the names it had that it may
/// not (D-079), for the server's log; and its number, where its root said one (D-226), which the
/// server looks for in the split's manifest.
pub struct Done {
    pub page: Result<String, Redirect>,
    pub refused: Vec<String>,
    pub number: Option<u32>,
}

/// What the document needs of its server: its plugins' scripts (`<script>` tags, written as they
/// are), this run's version of the page's own files (D-148), if it has one (not under --dev), and
/// the chunks of the app's wasm its pages load (D-226), if the wasm is split.
pub struct Around<'a> {
    pub scripts: &'a str,
    pub version: Option<&'a str>,
    /// The engine's wasm, as start.js asks for it (D-279): a build's, named by its bytes
    /// (`engine-<hash>.wasm`), or `rocx dev`'s `engine.wasm`, with this run's version. None: the
    /// server's files have none.
    pub engine: Option<&'a str>,
    pub chunks: Chunks<'a>,
}

/// The chunks of the app's wasm a page loads beside main (D-226), for its bootstrap: a page's line
/// of the split's manifest (`rocx/pages.txt`), the chunks' names with a space between
/// (`chunk-3f… chunk-9a…`), none of them for a page that loads main alone; then, where the page may
/// show `<Lazy>` parts (D-254), a `|` and each part's name and chunks, a space between (`loads`).
/// Where the wasm is split, every document says it (D-253), as `data-chunks` is how the page side
/// knows it has chunks to load as it navigates.
#[derive(Clone, Copy)]
pub enum Chunks<'a> {
    /// The wasm is one file: no page says any.
    Whole,
    /// The split's manifest (`rocx/pages.txt`): line N is page N's, by the number the root said
    /// (`Router.set_page!`). A document that names no page (a path no page has: the error page,
    /// which is main's) loads main alone, and names every part of the build (`pageless`).
    Manifest(&'a [String]),
    /// This page's line, given with the render (a browser's build rendering as the server does,
    /// the tests': what the server's document said).
    Given(&'a str),
}

impl<'a> Chunks<'a> {
    /// What the document of page `page` says, if anything.
    fn of(self, page: Option<u32>) -> Option<Cow<'a, str>> {
        match self {
            Chunks::Whole => None,
            Chunks::Manifest(lines) => Some(match page {
                Some(page) => Cow::Borrowed(lines.get(page as usize).map_or("", String::as_str)),
                None => Cow::Owned(pageless(lines)),
            }),
            Chunks::Given(chunks) => Some(Cow::Borrowed(chunks)),
        }
    }
}

/// The line of a document that names no page (D-254): no chunks of its own, as its code (the error
/// page's, and the root layout around it) is main's, then every `<Lazy>` part the manifest names,
/// each once. Main's code may show any part main shows, which every page's line names; a part's
/// chunks are the same on every line, so naming every part costs a few words, and leaves none out.
fn pageless(lines: &[String]) -> String {
    let mut parts: Vec<&str> = Vec::new();
    for line in lines {
        let Some((_, named)) = line.split_once('|') else { continue };
        for part in named.split_whitespace() {
            if !parts.contains(&part) {
                parts.push(part);
            }
        }
    }
    if parts.is_empty() { String::new() } else { format!("| {}", parts.join(" ")) }
}

// ---- A render ----

/// A page rendered for the request at `here` (its path and query), in an engine of its own: its
/// mount (`page`, a box the host holds a reference to) run as the root, its markup built, the
/// errored boundaries' fallbacks shown, and the document written around it. `Err`: the render
/// stopped (a crash, or a failure no `<Errored>` caught), why. What the engine kept of Roc's is let
/// go of before this returns (`release_all`); the page's own memory is the host's to free after.
///
/// The engine is the thread's current one while this runs: the server takes it out when the
/// request pauses and puts it back when it resumes. Whatever engine was current before is current
/// again after (none, on a server).
pub fn render(
    platform: Rc<dyn Platform>,
    here: String,
    page: Callable,
    around: &Around,
) -> Result<Done, String> {
    match render_markup(platform, here, page, None)? {
        Err((redirect, refused)) => Ok(Done { page: Err(redirect), refused, number: None }),
        Ok(made) => Ok(Done {
            page: Ok(document_of(&made, around)),
            number: made.notes.page,
            refused: made.refused,
        }),
    }
}

/// A page rendered, before the document is written around it (`document_of`): its markup and what
/// the render noted.
pub struct Made {
    pub markup: String,
    pub notes: Render,
    pub refused: Vec<String>,
}

/// `render`'s render without the document: the markup and the notes, or the redirect the page
/// answers with (and the names refused); `Err`, why it stopped. A page that isn't a document (a
/// browser's wasm rendering a component app, the tests' `renderToString`) is written as it is.
/// `named`: which of the app's pages the render is of, by its number, for a root that has no route
/// table and asks (`Router.page!`, D-226: a browser's build rendering as the server does, given the
/// number the server's document names). A server gives none: its root says the number.
pub fn render_markup(
    platform: Rc<dyn Platform>,
    here: String,
    page: Callable,
    named: Option<u32>,
) -> Result<Result<Made, (Redirect, Vec<String>)>, String> {
    let mut made = engine::new(platform, String::new(), here.clone());
    made.nav.page = named;
    made.server = Some(Box::new(Render { here, page: named, ..Render::default() }));
    let before = engine::put(made);
    engine::mount_page(page);
    // What waits for after the walk (nothing, on a server, but a box let go of).
    engine::flush();
    let mut done = engine::take().expect("the render's engine is current at its end");
    if let Some(before) = before {
        let _ = engine::put(before);
    }
    let mut render = *done.server.take().expect("a server render's notes");
    engine::release_all(&mut done);
    let refused = core::mem::take(&mut render.refused);
    match render.stopped.take() {
        Some(Stop::Crashed(why)) => return Err(why),
        _ if render.redirect.is_some() => {
            return Ok(Err((
                render.redirect.take().unwrap_or(Redirect { status: 303, headers: String::new() }),
                refused,
            )));
        }
        Some(Stop::Failed(why)) => return Err(format!("{why} (with no <Errored> around it)")),
        None => {}
    }
    let mut markup = String::with_capacity(16 * 1024);
    for child in done.dom.children(done.dom.root) {
        write(&done.dom, &render, child, &mut markup);
    }
    Ok(Ok(Made { markup, notes: render, refused }))
}

/// The document the browser gets for a page rendered (`render_markup`): its title, head tags, the
/// flash it read (without its secrets), its answers, the plugins' scripts and the bootstrap.
pub fn document_of(made: &Made, around: &Around) -> String {
    let render = &made.notes;
    let flash = render.flash.as_deref().map(|flash| without_secrets(flash, &render.secrets));
    document(
        &headed(&titled(&made.markup, render.title.as_deref()), &render.heads),
        &render.recorded,
        flash.as_deref(),
        render.build.as_deref(),
        render.page,
        &render.parts,
        around,
    )
}

/// The flash's JSON (`{"url":…,"input":…,…}`, its `input` a form's body) without the fields the
/// page has as `<input type="password">` (`secrets`): what was typed in one never reaches the page,
/// not even in its note for the browser. As it was when it has none of them; else written as
/// serde_json writes it (`json::write`: the flash's values are strings and a whole number).
pub fn without_secrets(flash: &str, secrets: &[String]) -> String {
    if secrets.is_empty() {
        return flash.to_string();
    }
    let Some(Value::Object(mut entries)) = json::parse(flash) else { return flash.to_string() };
    let Some(input) = entries.iter_mut().find(|(key, _)| key == "input").map(|(_, value)| value)
    else {
        return flash.to_string();
    };
    let Some(text) = input.as_str() else { return flash.to_string() };
    let fields: Vec<&str> = text.split('&').filter(|field| !field.is_empty()).collect();
    let left: Vec<&str> = fields
        .iter()
        .copied()
        .filter(|field| {
            !secrets.contains(&url::decode(field.split('=').next().unwrap_or(""), true))
        })
        .collect();
    if left.len() == fields.len() {
        return flash.to_string();
    }
    *input = Value::String(left.join("&").into());
    let mut out = String::new();
    json::write(&Value::Object(entries), &mut out);
    out
}

/// Whether the current engine renders for a server (an engine is current, in server mode).
pub fn rendering() -> bool {
    engine::started() && engine::with(|engine| engine.server.is_some())
}

/// The current render's notes, if the current engine is a server's.
pub(crate) fn notes<R>(f: impl FnOnce(&mut Render) -> R) -> Option<R> {
    if !engine::started() {
        return None;
    }
    engine::with(|engine| engine.server.as_deref_mut().map(f))
}

/// Stops the render (the first reason stands): nothing runs after.
pub(crate) fn stop(engine: &mut Engine, why: Stop) {
    if let Some(render) = engine.server.as_deref_mut()
        && render.stopped.is_none()
    {
        render.stopped = Some(why);
    }
}

pub(crate) fn stop_crashed(engine: &mut Engine, why: String) {
    stop(engine, Stop::Crashed(why))
}

pub(crate) fn stop_failed(engine: &mut Engine, why: String) {
    stop(engine, Stop::Failed(why))
}

/// Notes a name markup had that it may not (D-079), once.
pub(crate) fn refused(engine: &mut Engine, what: String) {
    if let Some(render) = engine.server.as_deref_mut()
        && !render.refused.contains(&what)
    {
        render.refused.push(what);
    }
}

// ---- What a render asks of the server ----

/// A request while the page renders (`Endpoint.read!`): a GET of one of the app's own endpoints (a
/// path, `/…`), answered at once by its route in the process (`Platform::read`), whatever its
/// status, as `{"status":…,"body":…}`, noted for the page under `GET <url>` (not inside a
/// `<NoHydration>`, whose region is marked instead), each URL asked once a render. Any other request
/// is a handler's, sent from the browser: the server renders without it (why, to fail with).
pub fn fetch(method: &str, url: &str) -> Result<String, String> {
    engine::with(|engine| engine.touch(true));
    let own = url.starts_with('/') && !url.starts_with("//");
    if !(method == "GET" && own) {
        return Err(if method == "GET" {
            format!(
                "GET {url}: while the server renders, a page reads only the app's own endpoints (a path, /…)"
            )
        } else {
            format!(
                "{method} {url} is sent from the browser (a handler's); the server renders without it"
            )
        });
    }
    let label = format!("GET {url}");
    let earlier = notes(|render| render.fetched.get(&label).cloned()).flatten();
    let json = match earlier {
        Some(json) => json,
        None => {
            // The in-process call re-enters Roc (the route, its middleware) and may pause: the
            // engine is let go of meanwhile, and nothing it runs is the page's.
            let platform = engine::platform();
            let taken = engine::take();
            let read = platform.read(url);
            if let Some(taken) = taken {
                let _ = engine::put(taken);
            }
            let read = read?;
            if let Some((status, headers)) = read.redirect {
                notes(|render| {
                    render.redirect.get_or_insert(Redirect { status, headers });
                });
            }
            format!("{{\"status\":{},\"body\":{}}}", read.status, json::quoted(&read.text))
        }
    };
    engine::with(|engine| {
        let region = engine.current_region();
        let Some(render) = engine.server.as_deref_mut() else { return };
        render.fetched.entry(label.clone()).or_insert_with(|| json.clone());
        if region {
            render.region_reads += 1;
        } else if !render.recorded.iter().any(|[name, input, _]| *name == label && input.is_empty())
        {
            render.recorded.push([label, String::new(), json.clone()]);
        }
    });
    Ok(json)
}

/// A `<Navigate href>` rendered (D-040): the page answers with a 303 to `href` instead (the first
/// redirect the render met).
pub fn redirect_page(href: String) {
    notes(|render| {
        render
            .redirect
            .get_or_insert(Redirect { status: 303, headers: format!("location: {href}") });
    });
}

// ---- What markup may have (D-079): `names.rs`, every front end's ----

pub(crate) use crate::names::{plain_attribute, written_element};

/// Why a handler inside a `<NoHydration>` is refused: the browser never hydrates what is there.
pub(crate) fn in_region(tag: &str, event: &str) -> String {
    format!(
        "rocx: <{tag} on:{event}> is inside <NoHydration>, which the browser never hydrates, so its handler would never run: render what has it outside <NoHydration>"
    )
}

/// A same-app link's `aria-current` (D-086): `page` where the page is (`href`'s path, and its query
/// if it has one, the page's), `true` above it (a path the page is under, never `/`), else none.
pub(crate) fn current(href: &str, here: &str) -> Option<&'static str> {
    if !href.starts_with('/') || href.starts_with("//") {
        return None;
    }
    let split = |url: &str| -> (String, String) {
        let url = url.split('#').next().unwrap_or("");
        let (path, query) = url.split_once('?').unwrap_or((url, ""));
        let trimmed = if path.len() > 1 { path.trim_end_matches('/') } else { path };
        ((if trimmed.is_empty() { "/" } else { trimmed }).to_string(), query.to_string())
    };
    let (path, query) = split(href);
    let (at, asked) = split(here);
    if path == at {
        return (query.is_empty() || query == asked).then_some("page");
    }
    (query.is_empty()
        && path != "/"
        && at.strip_prefix(path.as_str()).is_some_and(|rest| rest.starts_with('/')))
    .then_some("true")
}

// ---- Values as the server writes them ----

/// A hole's answer (`json`, read as `value`) as text: a string as it is, anything else as the JSON
/// Roc wrote (a number as JS's `String(value)` prints it). The same on the server and in the tests'
/// renderer.
pub(crate) fn shown(json: &str, value: &Value) -> String {
    match value {
        Value::String(text) => text.to_string(),
        _ => json.trim().to_string(),
    }
}

/// JS's truthiness, for what a condition or a flag answers.
pub(crate) fn truthy(value: &Value) -> bool {
    match value {
        Value::Bool(yes) => *yes,
        Value::Null => false,
        Value::Number(crate::json::Number::Whole(number)) => *number != 0,
        Value::Number(crate::json::Number::Negative(number)) => *number != 0,
        Value::Number(crate::json::Number::Fraction(number)) => *number != 0.0 && !number.is_nan(),
        Value::String(text) => !text.is_empty(),
        _ => true,
    }
}

// ---- The writer ----

const VOID: &[&str] = &[
    "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track",
    "wbr",
];

/// A node of the document as HTML, appended to `out`: an element with its attributes as the server
/// writes them (`attributes`), text escaped (raw text as it is), a comment with its label (the
/// engine's own, `""`, left out), a fragment's children. A `<textarea>`'s content is its text
/// (`textarea_text`).
pub fn write(dom: &Dom, render: &Render, node: NodeId, out: &mut String) {
    match &dom.nodes[node].kind {
        Kind::Element { tag, .. } => {
            out.push('<');
            out.push_str(tag);
            attributes(dom, render, node, out);
            out.push('>');
            if VOID.contains(&&**tag) {
                return;
            }
            if &**tag == "textarea" {
                out.push_str(&textarea_text(dom, render, node));
            } else {
                for child in dom.children(node) {
                    write(dom, render, child, out);
                }
            }
            out.push_str("</");
            out.push_str(tag);
            out.push('>');
        }
        Kind::Text(text) => {
            if render.raw.contains(&node) {
                out.push_str(text);
            } else {
                html::escape(text, out);
            }
        }
        Kind::Comment("") => {}
        Kind::Comment(label) => {
            out.push_str("<!--");
            out.push_str(label);
            out.push_str("-->");
        }
        Kind::Fragment => {
            for child in dom.children(node) {
                write(dom, render, child, out);
            }
        }
    }
}

/// A `<textarea>`'s content as markup: its `value` (`<textarea value={…}>`, Solid's property, which
/// the parser reads from its text alone: a `value` attribute on one says nothing), escaped (a
/// carriage return as `&#13;`: a form posts its lines with `\r\n`, which the parser would read as
/// `\n`), else its children; a newline first where it starts with one, as the parser drops the
/// newline just after `<textarea>`.
fn textarea_text(dom: &Dom, render: &Render, node: NodeId) -> String {
    let mut text = String::new();
    match dom.attr(node, "value") {
        Some(value) => html::escape(value, &mut text),
        None => {
            for child in dom.children(node) {
                write(dom, render, child, &mut text);
            }
        }
    }
    if text.starts_with('\n') {
        text.insert(0, '\n');
    }
    text
}

/// Whether an element's attribute is written in its start tag: all but a `<textarea>`'s `value`,
/// which is its content (`textarea_text`).
fn in_start_tag(dom: &Dom, node: NodeId, name: &str) -> bool {
    name != "value" || dom.tag(node) != Some("textarea")
}

/// An element's attributes, each ` name="value"` (a flag bare): its class
/// first (its parts in the markup's order, a space between), then the markup's attributes in its
/// order, then its style (its parts in the markup's order, `; ` between: a written or computed
/// `style` even when empty, as an own `style` that may be empty only when it isn't, a `style:name`
/// as `name: value` when it has one), then what only the server adds (`Render::extra`).
fn attributes(dom: &Dom, render: &Render, node: NodeId, out: &mut String) {
    let Kind::Element { attrs, .. } = &dom.nodes[node].kind else { return };
    let styles = dom.styles(node);
    match dom.order(node) {
        None => {
            for (name, value) in attrs.iter().filter(|(name, _)| in_start_tag(dom, node, name)) {
                attribute(name, Some(value), out);
            }
        }
        Some(order) => {
            if order.classes.iter().any(|part: &ClassPart| part.on) {
                out.push_str(" class=\"");
                let mut first = true;
                for part in order.classes.iter().filter(|part| part.on) {
                    if !first {
                        out.push(' ');
                    }
                    first = false;
                    html::escape(&part.text, out);
                }
                out.push('"');
            }
            for (name, flag) in &order.attrs {
                if &**name == "class" || &**name == "style" || !in_start_tag(dom, node, name) {
                    continue;
                }
                if let Some((_, value)) = attrs.iter().find(|(each, _)| each == name) {
                    attribute(name, if *flag { None } else { Some(value) }, out);
                }
            }
            let mut parts: Vec<String> = Vec::new();
            for part in &order.styles {
                match part {
                    StylePart::Whole { text, always, .. } => {
                        if *always || !text.is_empty() {
                            parts.push(text.clone());
                        }
                    }
                    StylePart::Named(name) => {
                        if let Some((_, value)) = styles.iter().find(|(each, _)| each == &**name)
                            && !value.is_empty()
                        {
                            parts.push(format!("{name}: {value}"));
                        }
                    }
                }
            }
            if !parts.is_empty() {
                out.push_str(" style=\"");
                html::escape(&parts.join("; "), out);
                out.push('"');
            }
        }
    }
    if let Some(extra) = render.extra.get(&node) {
        for each in extra {
            out.push(' ');
            out.push_str(each);
        }
    }
}

fn attribute(name: &str, value: Option<&str>, out: &mut String) {
    out.push(' ');
    out.push_str(name);
    if let Some(value) = value {
        out.push_str("=\"");
        html::escape(value, out);
        out.push('"');
    }
}

// ---- The document around the markup ----

/// What a page's bootstrap says of the split wasm, from its line of the manifest (`Chunks`): the
/// chunks it loads before any of it runs (`data-chunks`: its own, then each chunk of the `<Lazy>`
/// parts it rendered, once, D-254), and the parts it may show, each with its chunks
/// (`data-parts`), for those the browser renders later.
fn loads(line: &str, rendered: &[String]) -> (String, String) {
    let mut words = line.split_whitespace();
    let mut chunks: Vec<&str> = words.by_ref().take_while(|word| *word != "|").collect();
    let parts: Vec<&str> = words.collect();
    for part in &parts {
        let Some((name, of)) = part.split_once(':') else { continue };
        if rendered.iter().any(|shown| shown == name) {
            for chunk in of.split(',').filter(|chunk| !chunk.is_empty()) {
                if !chunks.contains(&chunk) {
                    chunks.push(chunk);
                }
            }
        }
    }
    (chunks.join(" "), parts.join(" "))
}

/// The script that starts the browser's side of a page: with the build's id (`data-build`, D-040),
/// the page's number where the root said one (`data-page`, D-226) and, where the app's wasm is
/// split, the chunks the page loads (`data-chunks`) and the `<Lazy>` parts it may show, if any
/// (`data-parts`, D-254), before its `src`, which names this run's version of the page's own files
/// (D-148), but under --dev.
fn start(
    build: Option<&str>,
    page: Option<u32>,
    chunks: Option<(&str, &str)>,
    version: Option<&str>,
) -> String {
    let src = match version {
        Some(version) => format!("/rocx/start.js?v={version}"),
        None => "/rocx/start.js".to_string(),
    };
    let build = match build {
        Some(build) => format!(r#" data-build="{}""#, html::escaped(build)),
        None => String::new(),
    };
    let page = match page {
        Some(page) => format!(r#" data-page="{page}""#),
        None => String::new(),
    };
    let chunks = match chunks {
        Some((chunks, "")) => format!(r#" data-chunks="{}""#, html::escaped(chunks)),
        Some((chunks, parts)) => format!(
            r#" data-chunks="{}" data-parts="{}""#,
            html::escaped(chunks),
            html::escaped(parts)
        ),
        None => String::new(),
    };
    format!(r#"<script type="module" data-rocx{build}{page}{chunks} src="{src}"></script>"#)
}

/// The page's wasm asked for as soon as the document arrives (D-228), instead of once start.js has
/// come and run: the engine's (`Around::engine`), main (`app.wasm`, with this run's version), as
/// start.js asks for them, and the chunks the page loads (D-226), each a `<link rel="preload">` at the end of `<head>`, after the page's
/// stylesheets. Low priority, so the browser asks for the stylesheets first and the first paint
/// doesn't wait behind the wasm. start.js's fetches are the same requests (`as="fetch"` and
/// `crossorigin`: a same-origin `fetch`), so the browser hands them what it fetched. Marked
/// `data-rocx="preload"`: the host's, so hydrating passes over them, and the head's own `<Link>`s
/// (the engine's `showHead`) leave them be.
fn preloads(chunks: Option<&str>, version: Option<&str>, engine: Option<&str>) -> String {
    let version = version.map(|version| format!("?v={version}")).unwrap_or_default();
    let mut files: Vec<String> = engine
        .map(|name| match name {
            "engine.wasm" => format!("{name}{version}"),
            named => named.to_string(),
        })
        .into_iter()
        .collect();
    files.push(format!("app.wasm{version}"));
    files.extend(
        chunks
            .unwrap_or_default()
            .split(' ')
            .filter(|name| !name.is_empty())
            .map(|name| format!("{name}.wasm")),
    );
    files
        .iter()
        .map(|file| {
            format!(
                r#"<link data-rocx="preload" rel="preload" href="/rocx/{}" as="fetch" crossorigin fetchpriority="low">"#,
                html::escaped(file)
            )
        })
        .collect()
}

/// The markup with a `<Title>`'s title first in its `<head>` (a `<title data-rocx>` before the
/// `<head>`'s first `<title>`, or before `</head>`); as it was with no title, or no `<head>`.
fn titled(markup: &str, title: Option<&str>) -> String {
    let (Some(title), Some(end)) = (title, markup.find("</head>")) else {
        return markup.to_string();
    };
    let own = markup[..end].match_indices("<title").find(|(at, _)| {
        matches!(markup.as_bytes().get(at + 6), Some(b'>' | b' ' | b'\t' | b'\n' | b'\r' | b'\x0c'))
    });
    let at = own.map(|(at, _)| at).unwrap_or(end);
    format!("{}<title data-rocx>{}</title>{}", &markup[..at], html::escaped(title), &markup[at..])
}

/// The markup with the `<Meta>`s, `<Link>`s and `<Style>`s the page rendered before its `</head>`,
/// in the order they ran, one with a key only where it is the last with it.
fn headed(markup: &str, heads: &[(String, String)]) -> String {
    let Some(end) = markup.find("</head>") else { return markup.to_string() };
    let shown: String = heads
        .iter()
        .enumerate()
        .filter(|(at, (key, _))| {
            key.is_empty() || !heads[at + 1..].iter().any(|(later, _)| later == key)
        })
        .map(|(_, (_, markup))| markup.as_str())
        .collect();
    if shown.is_empty() {
        return markup.to_string();
    }
    format!("{}{shown}{}", &markup[..end], &markup[end..])
}

/// The markup as the document the browser gets: `<!doctype html>` first (unless it begins with
/// one), and before `</body>` the flash the page read, the answers, the plugins' scripts and the
/// bootstrap.
fn document(
    markup: &str,
    answers: &[[String; 3]],
    flash: Option<&str>,
    build: Option<&str>,
    page: Option<u32>,
    parts: &[String],
    around: &Around,
) -> String {
    let begun =
        markup.trim_start().get(..9).is_some_and(|start| start.eq_ignore_ascii_case("<!doctype"));
    let doctype = if begun { "" } else { "<!doctype html>" };
    let loaded = around.chunks.of(page).map(|line| loads(&line, parts));
    let chunks = loaded.as_ref().map(|(chunks, parts)| (chunks.as_str(), parts.as_str()));
    let scripts = format!(
        "{}{}{}{}",
        flash.map(flash_script).unwrap_or_default(),
        answers_script(answers),
        around.scripts,
        start(build, page, chunks, around.version)
    );
    let preloaded = match markup.find("</head>") {
        Some(end) => format!(
            "{}{}{}",
            &markup[..end],
            preloads(chunks.map(|(chunks, _)| chunks), around.version, around.engine),
            &markup[end..]
        ),
        None => markup.to_string(),
    };
    let markup = preloaded.as_str();
    match markup.rfind("</body>") {
        Some(at) => format!("{doctype}{}{scripts}{}", &markup[..at], &markup[at..]),
        None => format!("{doctype}{markup}{scripts}"),
    }
}

/// The flash a page read, as a script: the cookie's JSON as a JSON string, nothing in it that could
/// end the script.
fn flash_script(flash: &str) -> String {
    format!(
        "<script type=\"application/json\" class=\"rocx-flash\">{}</script>",
        json::quoted(flash).replace('<', "\\u003c")
    )
}

/// The answers as a script for the page: JSON, nothing in it that could end the script.
fn answers_script(answers: &[[String; 3]]) -> String {
    let mut json = String::from("[");
    for (at, answer) in answers.iter().enumerate() {
        if at > 0 {
            json.push(',');
        }
        json.push('[');
        for (index, part) in answer.iter().enumerate() {
            if index > 0 {
                json.push(',');
            }
            json::quote(part, &mut json);
        }
        json.push(']');
    }
    json.push(']');
    format!(
        "<script type=\"application/json\" class=\"rocx-answers\">{}</script>",
        json.replace('<', "\\u003c")
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dom::Order;

    #[test]
    fn the_answers_script_is_written_as_serde_json_writes_it() {
        assert_eq!(
            answers_script(&[["GET /a".into(), String::new(), "{\"status\":200}".into()]]),
            "<script type=\"application/json\" class=\"rocx-answers\">[[\"GET /a\",\"\",\"{\\\"status\\\":200}\"]]</script>"
        );
    }

    #[test]
    fn the_bootstrap_says_the_build_the_page_and_its_chunks() {
        assert_eq!(
            start(None, None, None, None),
            r#"<script type="module" data-rocx src="/rocx/start.js"></script>"#
        );
        assert_eq!(
            start(Some("ab12"), Some(17), Some(("chunk-1 chunk-2", "")), Some("0f")),
            r#"<script type="module" data-rocx data-build="ab12" data-page="17" data-chunks="chunk-1 chunk-2" src="/rocx/start.js?v=0f"></script>"#
        );
        // A page that loads main alone says so: no chunks, which isn't nothing said.
        assert_eq!(
            start(None, Some(0), Some(("", "")), None),
            r#"<script type="module" data-rocx data-page="0" data-chunks="" src="/rocx/start.js"></script>"#
        );
        // A page that may show <Lazy> parts names them, each with its chunks (D-254).
        assert_eq!(
            start(None, Some(3), Some(("chunk-1", "0a1b2c3d:chunk-2,chunk-3")), None),
            r#"<script type="module" data-rocx data-page="3" data-chunks="chunk-1" data-parts="0a1b2c3d:chunk-2,chunk-3" src="/rocx/start.js"></script>"#
        );
        let manifest = ["chunk-a".to_string(), String::new(), "chunk-a chunk-b".to_string()];
        let split = Chunks::Manifest(&manifest);
        let of = |chunks: Chunks, page| chunks.of(page).map(Cow::into_owned);
        assert_eq!(of(split, Some(0)).as_deref(), Some("chunk-a"));
        assert_eq!(of(split, Some(1)).as_deref(), Some(""));
        assert_eq!(of(split, Some(2)).as_deref(), Some("chunk-a chunk-b"));
        assert_eq!(
            of(split, Some(3)).as_deref(),
            Some(""),
            "a number the manifest has no line for"
        );
        // A document that names no page (a path no page has: the error page, which is main's) still
        // says the wasm is split, so the page side loads the next page's chunks as it navigates.
        assert_eq!(
            of(split, None).as_deref(),
            Some(""),
            "a document that names no page loads main alone"
        );
        assert_eq!(of(Chunks::Whole, Some(0)), None, "one file");
        assert_eq!(of(Chunks::Whole, None), None, "one file");
        assert_eq!(of(Chunks::Given("chunk-a"), Some(4)).as_deref(), Some("chunk-a"));
        assert_eq!(
            of(Chunks::Given(""), None).as_deref(),
            Some(""),
            "as the server's document said"
        );
        // And the `<Lazy>` parts (D-254): a document that names no page names every part of the
        // build, each once, as main's code (the root layout, the error page) may show any of them.
        let manifest = [
            "chunk-a | 0a1b2c3d:chunk-c".to_string(),
            String::new(),
            "| 0a1b2c3d:chunk-c 5d0e7a21:".to_string(),
        ];
        let split = Chunks::Manifest(&manifest);
        assert_eq!(of(split, Some(1)).as_deref(), Some(""));
        assert_eq!(of(split, None).as_deref(), Some("| 0a1b2c3d:chunk-c 5d0e7a21:"));
    }

    #[test]
    fn a_page_loads_the_chunks_of_the_lazy_parts_it_rendered_with_its_own() {
        let line = "chunk-a | 0a1b2c3d:chunk-b,chunk-a 4e5f6071:chunk-c";
        assert_eq!(
            loads(line, &[]),
            ("chunk-a".into(), "0a1b2c3d:chunk-b,chunk-a 4e5f6071:chunk-c".into()),
            "none rendered: the page's own, and every part it may show for later"
        );
        assert_eq!(
            loads(line, &["0a1b2c3d".into()]),
            ("chunk-a chunk-b".into(), "0a1b2c3d:chunk-b,chunk-a 4e5f6071:chunk-c".into()),
            "a part rendered: its chunks with the page's, each once"
        );
        assert_eq!(
            loads("| 0a1b2c3d:chunk-b", &["0a1b2c3d".into(), "99999999".into()]),
            ("chunk-b".into(), "0a1b2c3d:chunk-b".into()),
            "a page of main alone; a part the line doesn't name has its code where the page's is"
        );
        assert_eq!(loads("chunk-a chunk-b", &[]), ("chunk-a chunk-b".into(), String::new()));
    }

    #[test]
    fn the_head_preloads_the_wasm_the_page_loads() {
        let link = |file: &str| {
            format!(
                r#"<link data-rocx="preload" rel="preload" href="/rocx/{file}" as="fetch" crossorigin fetchpriority="low">"#
            )
        };
        assert_eq!(
            preloads(None, None, Some("engine.wasm")),
            format!("{}{}", link("engine.wasm"), link("app.wasm")),
            "main, as start.js asks for it under --dev"
        );
        assert_eq!(
            preloads(Some(""), Some("0f"), Some("engine.wasm")),
            format!("{}{}", link("engine.wasm?v=0f"), link("app.wasm?v=0f")),
            "main alone, with the run's version"
        );
        assert_eq!(
            preloads(Some("chunk-a chunk-b"), Some("0f"), Some("engine-1a.wasm")),
            ["engine-1a.wasm", "app.wasm?v=0f", "chunk-a.wasm", "chunk-b.wasm"].map(link).concat(),
            "and each chunk the page loads, by its name alone, as the engine asks for it"
        );
        let around = Around {
            scripts: "",
            version: Some("0f"),
            engine: None,
            chunks: Chunks::Given("chunk-a"),
        };
        let written = document(
            r#"<html><head><link rel="stylesheet" href="/app.css"></head><body><p>hi</p></body></html>"#,
            &[],
            None,
            None,
            Some(2),
            &[],
            &around,
        );
        assert!(
            written.starts_with(&format!(
                r#"<!doctype html><html><head><link rel="stylesheet" href="/app.css">{}{}</head><body><p>hi</p>"#,
                link("app.wasm?v=0f"),
                link("chunk-a.wasm")
            )),
            "after the stylesheets, at the head's end: {written}"
        );
        let headless = document("<p>hi</p>", &[], None, None, None, &[], &around);
        assert!(!headless.contains("preload"), "a document with no <head> has none: {headless}");
    }

    #[test]
    fn an_element_is_written_as_the_server_writes_it() {
        let mut dom = Dom::new(false);
        let mut render = Render::default();
        // `<a class="link" class:on={…} href="/x" hidden style={""} style:color={…} title="t">`, its
        // computed class off, its style empty: the class's parts on, the attributes in order, the
        // flag bare, the style written even empty (`always`), then what only the server adds.
        let a = dom.element("a");
        let order = Order {
            attrs: vec![
                (dom.name("href"), false),
                (dom.name("hidden"), true),
                (dom.name("title"), false),
            ],
            classes: vec![
                ClassPart {
                    name: None,
                    computed: false,
                    text: "link".into(),
                    on: true,
                    always: true,
                },
                ClassPart {
                    name: Some(dom.name("on")),
                    computed: true,
                    text: "on".into(),
                    on: false,
                    always: false,
                },
            ],
            styles: vec![
                StylePart::Whole { computed: true, text: String::new(), always: true },
                StylePart::Named(dom.name("color")),
            ],
        };
        dom.set_order(a, order);
        dom.set_attr(a, "href", "/x?a&b");
        dom.set_attr(a, "hidden", "");
        dom.set_attr(a, "title", "\"t\"");
        let text = dom.text("<1>");
        dom.append(a, text);
        let own = dom.comment("");
        dom.append(a, own);
        render.extra.insert(a, vec!["aria-current=\"page\"".into()]);
        let mut out = String::new();
        write(&dom, &render, a, &mut out);
        assert_eq!(
            out,
            "<a class=\"link\" href=\"/x?a&amp;b\" hidden title=\"&quot;t&quot;\" style=\"\" aria-current=\"page\">&lt;1&gt;</a>"
        );
        // A style:name with a value joins the empty one: "; " between.
        dom.set_style(a, "color", "red");
        let mut out = String::new();
        write(&dom, &render, a, &mut out);
        assert!(out.contains(" style=\"; color: red\""), "{out}");
        // A void element has no end; raw text is written as it is; a labelled comment is.
        let input = dom.element("input");
        let raw = dom.text("a<b");
        render.raw.insert(raw);
        let (range, fragment) = dom.make_range("x");
        dom.insert_before(fragment, raw, Some(range.end));
        let mut out = String::new();
        write(&dom, &render, input, &mut out);
        write(&dom, &render, fragment, &mut out);
        assert_eq!(out, "<input><!--x-->a<b<!--/x-->");
    }

    #[test]
    fn a_link_is_current_as_the_server_says() {
        assert_eq!(current("/docs", "/docs"), Some("page"));
        assert_eq!(current("/docs/", "/docs?x=1"), Some("page"));
        assert_eq!(current("/docs?x=1", "/docs?x=2"), None);
        assert_eq!(current("/docs", "/docs/intro"), Some("true"));
        assert_eq!(current("/", "/docs"), None);
        assert_eq!(current("//elsewhere", "/"), None);
    }
}
