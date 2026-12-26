//! Navigation (D-040), in the browser and on a phone since D-158: written for the phone (D-138) as
//! the browser did it, where a phone keeps a history of the app's own in place of the browser's.
//!
//! - **Where the app is** (`Router.location!`) is a source: what reads it in markup or a memo runs
//!   again when it changes (the generated `Root`'s route memo, a layout's header), and a level that
//!   read it once (a component's body) is made anew (`read_once`, `remake_root`).
//! - **A navigation in the browser fetches the page's document** (`accept: text/html`,
//!   `x-rocx-navigate: 1`), so the server runs the page's middleware (a phone draws one of the app's
//!   pages itself, with no document, D-160: below): a guard's redirect (to `/login`) or a
//!   sign-in's (home) is followed by the HTTP client, and where it ended is where the app goes. Only
//!   what the document seeds is read of it, not its HTML: the answers its reads got (`rocx-answers`)
//!   and its flash (`rocx-flash`), so the new page's first frame asks the server for nothing.
//! - **The query alone changing** is made in place (`in_place`): no document, the reads whose URL
//!   changed ask their endpoints.
//! - **History**: an entry a navigation (its target and the scroll it was left at); Android's back
//!   goes to the one before (`back`), restoring its scroll; at the first, the app closes.
//! - **Leaving** (`Router.use_before_leave!`): its listeners are asked before each navigation and
//!   back, and may stop it (`Leave.prevent!`), or let it go later (`Leave.retry!`).
//! - **Elsewhere**: a link or `navigate!` to another site, a `mailto:`/`tel:` link, one with a
//!   `target`, or a document that isn't one of the app's pages opens in the system's browser
//!   (`Platform::open`). One of the app's paths whose redirects leave the site (a provider's
//!   sign-in, an account connected at another site) is done in a browser tab that comes back to the
//!   app, signed in (`handoff.rs`, D-144).

use crate::engine::{self, Asked};
use crate::fx::HashMap;
use crate::json::{self, Value};
use crate::platform::{Answered, History};
use crate::prelude::*;
use crate::url::Url;
use crate::{Level, log};
use alloc::collections::VecDeque;

/// Whether the app's pages are rendered in place (the `nav` feature): always on a phone and the
/// server; in a browser's build, when rocx build found the app navigating (rocx-cli/Static.roc's
/// `features!`: more than one page, or `Router.navigate!`, `use_before_leave!`, `is_routing!`).
/// Without it a browser loads every page, as it does a site of documents: a link is followed by the
/// browser, `navigate!` and a submission's redirect load the page, and what renders in place is left
/// out of the build.
const IN_PLACE: bool = cfg!(feature = "nav");

/// One of the app's pages, as the route table has it: its path's segments, a `[param]` one `None`.
#[derive(Clone, Debug)]
pub struct Page {
    pub parts: Vec<Option<String>>,
}

/// An entry of the app's history: where it was (a target: path and query), and how far down the
/// screen was scrolled when it was left.
#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub target: String,
    pub hash: Option<String>,
    pub scroll: (f32, f32),
}

/// How a navigation goes: `navigate!`'s options.
#[derive(Clone, Debug, Default)]
pub struct Options {
    pub replace: bool,
    pub scroll: bool,
    /// Back: the history entry it goes to.
    pub pop: Option<usize>,
    /// A `Leave.retry!(Force)`'s: the leave listeners aren't asked.
    pub force: bool,
    /// Asked already (back, after its listeners let it go).
    pub asked: bool,
    /// A submission's answer bringing a page (D-119): kept where it is if it's the same.
    pub refresh: bool,
    /// Back from a browser tab (D-144): if it leaves the site again, it isn't handed to another tab
    /// (no tab opening after tab), but opened in the system's browser.
    pub returning: bool,
    /// The page's document asked for, on a phone too (D-160: a read refused for who is asking,
    /// `refused_read`): the server's say where its guard sends the app.
    pub document: bool,
}

/// A document asked for by a form the runtime doesn't send (the browser posts it itself and loads
/// what comes back): its method, body and content type.
#[derive(Clone, Debug)]
pub struct Form {
    pub method: String,
    pub body: String,
    pub content_type: String,
}

/// What follows a navigation a submission's redirect started, once its page is in
/// (`sendSubmission`'s `finish`): the submission done, the reads the navigation kept read again.
#[derive(Clone, Debug)]
pub struct After {
    pub key: String,
    pub entry: u64,
    pub plain: bool,
    pub keys: Option<Vec<String>>,
    pub before: Vec<u64>,
}

/// The navigation on its way: its id (one overtaken is let go of when its answer comes), where it
/// goes, how, and what follows it.
struct Navigation {
    id: u64,
    url: Url,
    options: Options,
    after: Option<After>,
    first: bool,
    /// A form's post (its answer, if not a page of the app's, isn't for the system's browser).
    posted: bool,
    /// When it started (`Platform::now`, ms).
    started: f64,
}

/// A leave its listeners were asked about (`mayLeave`), kept a while for `Leave.retry!`.
#[derive(Clone)]
struct Leave {
    id: u64,
    url: Url,
    replace: bool,
    scroll: bool,
    delta: i64,
    prevented: bool,
}

/// A `use_before_leave!` listener: its box, and what it runs in; gone with its owner.
pub struct Listener {
    pub id: u64,
    pub runner: u64,
    pub scope: engine::Scope,
    pub owner: Option<u64>,
}

#[derive(Default)]
pub struct Nav {
    /// Which of the app's pages the document on screen is (`Router.page!`, D-226), as the server
    /// that rendered it said on its bootstrap (`data-page`): at the load, and at each navigation
    /// its document commits. `None` where the document names none: no page is there, or the app's
    /// root has the route table and nothing asks.
    pub page: Option<u32>,
    /// The route table's pages (`Router.app!`), and whether it was given: a table that lists no
    /// pages (a paged root's, D-226: the document names the page) is none.
    pub pages: Vec<Page>,
    pub has_table: bool,
    /// The mounted trees' paths (D-167), in the order the root tries them, and which of them the
    /// root on screen is (`None`: the app's own), where the table lists no pages: a path in
    /// another tree is another root's, which the browser loads.
    pub trees: Vec<Vec<String>>,
    pub tree: Option<usize>,
    pub history: Vec<Entry>,
    pub index: usize,
    navigation: Option<Navigation>,
    /// How many navigations were committed (a submission's redirect is followed only if none was
    /// since it was sent).
    pub navigations: u64,
    pub routing: bool,
    /// The build's id (`Router.app!`, D-040 §10.3): a document of another build isn't rendered in
    /// place.
    pub build: String,
    /// The answers the document being committed carries, by `METHOD url\nbody`.
    pub answers: HashMap<String, String>,
    /// The flash the page came with (`Server.flash!`'s JSON), and what read it.
    pub flash: String,
    /// The stylesheets the last document's `<head>` links (D-156): what the server's render put
    /// there, which the phone's own document lacks when it is in a `<NoHydration>`.
    pub sheets: Vec<HeadSheet>,
    /// The page a read was refused on, whose document the phone asked for once (D-160:
    /// `refused_read`), until the app goes elsewhere.
    pub refused: Option<String>,
    /// A page being drawn without its document (D-160), and whether a component of it read a value
    /// that wasn't in yet outside its markup (its body), which only the document's answers would
    /// have had: then its document is asked for (`drawn`).
    pub drawing: bool,
    pub waited: bool,
    pub flash_readers: Vec<u64>,
    /// Levels that read the location once (`readOnce`), and whether the root did.
    pub once_levels: Vec<u64>,
    pub root_once: bool,
    left_from: Option<String>,
    refreshing: bool,
    /// What a submission's navigation read again from its document (`refreshKept`).
    refreshed: Option<Vec<u64>>,
    pub listeners: Vec<Listener>,
    leaves: VecDeque<Leave>,
    leave_asked: Option<u64>,
    /// Where the screen goes once this flush's views are applied (`Platform::scroll_to`).
    pub scroll_to: Option<(f32, f32)>,
    /// Navigations the app started on its own in a row, each soon after the page before arrived
    /// (`hop`), and when the last page arrived: a loop is stopped at `HOPS` (D-238).
    hops: u32,
    arrived_at: f64,
    /// The `aria-current` the host set on each link it marks (`mark_links`), and where the page was
    /// when it last marked them.
    pub marked: HashMap<usize, Option<String>>,
    pub marked_at: Option<String>,
    pub started: bool,
    /// The `<NoHydration>` ranges made (engine.rs's `nh`), each with the HTML it shows: a phone
    /// fills them from the page's document (`fill_regions`).
    pub regions: Vec<(crate::dom::Range, String)>,
}

impl Nav {
    /// Whether a navigation is on its way (for the tests).
    pub fn navigating(&self) -> bool {
        self.navigation.is_some()
    }
}

/// How many leaves are kept for a `Leave.retry!`.
const LEAVES: usize = 16;

/// The navigations the app may start on its own in a row, each within `HOP_MS` of the page before
/// arriving, before the next is taken for a loop and stopped (D-238): a browser follows 20
/// redirects.
const HOPS: u32 = 20;
const HOP_MS: f64 = 1000.0;

// ---- Where the app is ----

/// A path and query as `Router.location!` gives it: a trailing slash dropped, no hash
/// (`Runtime.target`).
pub fn target(of: &str) -> String {
    let of = of.split('#').next().unwrap_or("");
    let (path, query) = match of.split_once('?') {
        Some((path, query)) => (path, Some(query)),
        None => (of, None),
    };
    let trimmed = if path.len() > 1 { path.trim_end_matches('/') } else { path };
    let trimmed = if trimmed.is_empty() { "/" } else { trimmed };
    match query {
        Some(query) => format!("{trimmed}?{query}"),
        None => trimmed.to_string(),
    }
}

/// The segments of a path, decoded; none for one that can't be.
pub(crate) fn segments(path: &str) -> Option<Vec<String>> {
    path.split('/').filter(|part| !part.is_empty()).map(crate::url::decode_strict).collect()
}

/// The route table's pages (`Runtime.routeTable`).
pub fn pages_of(table: &Value) -> Vec<Page> {
    table
        .get("pages")
        .and_then(Value::as_array)
        .map(|pages| {
            pages
                .iter()
                .filter_map(|page| page.get("path").and_then(Value::as_str))
                .map(|path| Page {
                    parts: path
                        .split('/')
                        .filter(|part| !part.is_empty())
                        .map(|part| {
                            if part.starts_with('[') && part.ends_with(']') {
                                None
                            } else {
                                Some(part.to_string())
                            }
                        })
                        .collect(),
                })
                .collect()
        })
        .unwrap_or_default()
}

/// The mounted trees' paths in a route table (`"trees":[["admin","jobs"]]`), and which of them the
/// table's root is (`"tree":0`; none: the app's own).
pub fn trees_of(table: &Value) -> (Vec<Vec<String>>, Option<usize>) {
    let trees = table
        .get("trees")
        .and_then(Value::as_array)
        .map(|trees| trees.iter().filter_map(|tree| tree.clone().into_strings()).collect())
        .unwrap_or_default();
    let tree = match table.get("tree") {
        Some(Value::Number(json::Number::Whole(at))) => usize::try_from(*at).ok(),
        _ => None,
    };
    (trees, tree)
}

/// Which mounted tree a path's segments are in, as the root picks it: the first whose path they
/// begin with; `None` for the app's own pages.
fn tree_of(trees: &[Vec<String>], segments: &[String]) -> Option<usize> {
    trees.iter().position(|tree| segments.starts_with(tree))
}

/// Whether the app has a page at `path` (`routeOf`); with no route table, every path is one. A
/// table that lists no pages (D-226) is no table, but for its mounted trees: a path is the root's
/// when it is in the root's tree.
pub fn is_page(nav: &Nav, path: &str) -> bool {
    if !nav.has_table {
        if nav.trees.is_empty() {
            return true;
        }
        return segments(path).is_some_and(|segments| tree_of(&nav.trees, &segments) == nav.tree);
    }
    let Some(segments) = segments(path) else { return false };
    nav.pages.iter().any(|page| {
        page.parts.len() == segments.len()
            && page
                .parts
                .iter()
                .zip(&segments)
                .all(|(part, segment)| part.as_ref().is_none_or(|part| part == segment))
    })
}

/// Whether a link to `href` is where the app is (`"page"`), above it (`"true"`), or neither
/// (`linkMark`, D-086): its `aria-current`.
pub fn link_mark(href: &str, here: &str) -> Option<&'static str> {
    if !href.starts_with('/') || href.starts_with("//") {
        return None;
    }
    let wanted = target(href);
    let (path, query) = wanted
        .split_once('?')
        .map(|(path, query)| (path.to_string(), query.to_string()))
        .unwrap_or((wanted.clone(), String::new()));
    let (now, asked) = here
        .split_once('?')
        .map(|(path, query)| (path.to_string(), query.to_string()))
        .unwrap_or((here.to_string(), String::new()));
    if path == now {
        return (query.is_empty() || query == asked).then_some("page");
    }
    (query.is_empty() && path != "/" && now.starts_with(&format!("{path}/"))).then_some("true")
}

/// The app's URL now: its origin and the location.
fn here() -> Url {
    engine::with(|engine| {
        Url::parse(&format!("{}{}", engine.origin.trim_end_matches('/'), engine.path))
            .unwrap_or_else(|| Url {
                origin: engine.origin.clone(),
                path: "/".into(),
                query: None,
                hash: None,
            })
    })
}

fn origin() -> String {
    engine::with(|engine| {
        Url::parse(&engine.origin).map(|url| url.origin).unwrap_or_else(|| engine.origin.clone())
    })
}

/// The address a phone app built with no server is given (D-160: `rocx build --no-server`, the
/// shell's `none`): `.invalid` is no host anywhere, and rocx-native answers a request to it at once,
/// with no network.
pub const NO_SERVER: &str = "http://no-server.invalid";

/// Whether the app has a server to ask (D-160): a phone built with none has `NO_SERVER`.
pub fn has_server() -> bool {
    engine::with(|engine| engine.origin.trim_end_matches('/') != NO_SERVER)
}

/// Whether one of the app's pages is drawn from the app alone, with no document (D-160): a phone's,
/// a pure SPA. A browser's navigations fetch the page's document (D-040): `<NoHydration>` parts are
/// only in the server's render, and one request brings every read's answer.
fn spa() -> bool {
    !engine::platform().loads_documents()
}

// ---- What a document seeds ----

/// The answers a page's document carries (`<script class="rocx-answers">`: `[[name, input,
/// answer]]`, by `name\ninput`) and its flash (`<script class="rocx-flash">`, a JSON string), read
/// from its text without parsing the rest of it (`seed`).
pub fn seeds(html: &str) -> (Vec<(String, String)>, Option<String>) {
    let script = |class: &str| -> Option<String> {
        let at = html.find(&format!("class=\"{class}\">"))?;
        let start = at + class.len() + 9;
        let end = html[start..].find("</script>")? + start;
        Some(html[start..end].to_string())
    };
    let answers = script("rocx-answers")
        .and_then(|text| json::parse(&text))
        .and_then(Value::into_array)
        .map(|list| {
            list.into_iter()
                .filter_map(|each| {
                    let each = each.into_array()?;
                    let (name, input, answer) =
                        (each.first()?.as_str()?, each.get(1)?.as_str()?, each.get(2)?.as_str()?);
                    Some((format!("{name}\n{input}"), answer.to_string()))
                })
                .collect()
        })
        .unwrap_or_default();
    let flash = script("rocx-flash")
        .and_then(|text| json::parse(&text))
        .and_then(|value| value.as_str().map(str::to_string));
    (answers, flash)
}

/// The page's `<NoHydration>` ranges, in the document's order, given what the server's document
/// has in its regions, in order (`html::regions`): the browser keeps the server's DOM there, a
/// phone reads it in (`html::read`). A range already showing its region's HTML is left as it is; one
/// off the page is forgotten. Only a phone's engine has ranges to fill: the browser's applier keeps
/// the server's nodes (and a server's render writes the region itself).
pub fn fill_regions(document: &str) {
    if crate::BROWSER || engine::with(|engine| engine.nav.regions.is_empty()) {
        return;
    }
    let regions = crate::html::regions(document);
    engine::with(|engine| {
        let dom = &mut engine.dom;
        engine.nav.regions.retain(|(range, _)| dom.connected(range.start));
        if engine.nav.regions.is_empty() {
            return;
        }
        // The ranges in the document's order: the page's nodes walked from the root.
        let mut order: Vec<usize> = Vec::new();
        let mut stack = vec![dom.root];
        while let Some(node) = stack.pop() {
            if let Some(at) = engine.nav.regions.iter().position(|(range, _)| range.start == node) {
                order.push(at);
            }
            let at = stack.len();
            stack.extend(dom.children(node));
            stack[at..].reverse();
        }
        for (index, at) in order.into_iter().enumerate() {
            let Some(html) = regions.get(index) else { break };
            let (range, shown) = &mut engine.nav.regions[at];
            if shown != html {
                let content = crate::html::read(dom, html);
                dom.replace_range(*range, content);
                *shown = html.clone();
            }
        }
    });
}

/// The stylesheets a document's `<head>` links (`<link rel="stylesheet" href>`), in order, read
/// from its text as `seeds` reads its answers (D-156).
pub fn sheets(html: &str) -> Vec<HeadSheet> {
    let head = &html[..html.find("</head>").unwrap_or(html.len())];
    let mut out = Vec::new();
    let mut rest = head;
    while let Some(at) = rest.find("<link") {
        let end = rest[at..].find('>').map(|end| at + end).unwrap_or(rest.len());
        let tag = &rest[at..end];
        let attr = |name: &str| -> Option<String> {
            let mut from = 0;
            while let Some(found) = tag[from..].find(name) {
                let start = from + found;
                from = start + name.len();
                let before = tag[..start].chars().last();
                let after = tag[from..].trim_start();
                if !before.is_some_and(char::is_whitespace) || !after.starts_with('=') {
                    continue;
                }
                let value = after[1..].trim_start();
                let quote = value.chars().next()?;
                return if quote == '"' || quote == '\'' {
                    value[1..].find(quote).map(|close| value[1..1 + close].replace("&amp;", "&"))
                } else {
                    Some(
                        value
                            .split(|c: char| c.is_whitespace() || c == '/')
                            .next()
                            .unwrap_or("")
                            .to_string(),
                    )
                };
            }
            None
        };
        if attr("rel").is_some_and(|rel| {
            rel.split_whitespace().any(|word| word.eq_ignore_ascii_case("stylesheet"))
        }) && let Some(href) = attr("href").filter(|href| !href.is_empty())
        {
            out.push(HeadSheet { href, media: attr("media") });
        }
        rest = &rest[end..];
    }
    out
}

/// A stylesheet a document's `<head>` links (`sheets`): its `href`, and its `media` if it names
/// one (a phone reads only those for its screen, as a browser does: `media="print"` is not).
#[derive(Clone, Debug, PartialEq)]
pub struct HeadSheet {
    pub href: String,
    pub media: Option<String>,
}

/// A sheet for every medium, by its `href`.
impl From<&str> for HeadSheet {
    fn from(href: &str) -> Self {
        HeadSheet { href: href.to_string(), media: None }
    }
}

/// Whether an answer is one of the app's documents (`appDocument`): HTML, with rocx's start script.
/// Its build may be another than the app's (a server rebuilt since): the phone's code is what it
/// is, so that is only said.
fn app_document(answer: &Answered, build: &str) -> bool {
    let html = answer
        .header("content-type")
        .is_some_and(|kind| kind.to_ascii_lowercase().starts_with("text/html"))
        && starts_app(&answer.body);
    // A browser renders in place only a document of this build (its bootstrap's `data-build`, where
    // the app said its build), and loads another's, whose code may differ (D-040 §10.3).
    if !html || !engine::platform().loads_documents() {
        return html;
    }
    build.is_empty()
        || !answer.body.contains("data-build=\"")
        || answer.body.contains(&format!("data-build=\"{build}\""))
}

/// Whether a document has rocx's start script: the `<script type="module" data-rocx …>` every
/// document's bootstrap is (server.rs's `start`, engine.js's), known by its attribute, not by where
/// its file is, which a server that hands a path to another app's files may change (`/rocx/start.js`
/// is the usual one, under the app's base).
fn starts_app(body: &str) -> bool {
    body.contains(BOOTSTRAP)
}

/// How a document's bootstrap tag begins (server.rs's `start`).
const BOOTSTRAP: &str = r#"<script type="module" data-rocx"#;

/// The page a document's bootstrap names (`data-page="17"`, D-226), if it names one. A plugin's
/// script is a `data-rocx` module too, and names none.
pub fn page_of(body: &str) -> Option<u32> {
    body.match_indices(BOOTSTRAP).find_map(|(at, _)| {
        let tag = &body[at..];
        let tag = &tag[..tag.find('>')?];
        let number = &tag[tag.find(" data-page=\"")? + 12..];
        engine::page_named(number[..number.find('"')?].parse().ok()?)
    })
}

/// A time in ms with one decimal (`12.3`), written without core's float formatting, which would
/// put its float printing into a browser's wasm for a log line.
fn tenths(ms: f64) -> String {
    let tenths = (ms * 10.0 + 0.5) as u64;
    format!("{}.{}", tenths / 10, tenths % 10)
}

// ---- Starting ----

/// The app's first page (`start`). On a phone (D-160) it is drawn from the app at once, at `path`:
/// its reads ask their endpoints (a guard sends one to sign in, and the app goes there:
/// `redirected_read`), and its document is asked for in the background only for what the server's
/// render alone has (`background`). Elsewhere (a front end that loads documents) its document is
/// asked for, as a browser's first load asks for it, and the app mounted once it is in, at where it
/// ended (a guard's redirect followed), with what it seeds; one that can't be had mounts the app at
/// `path` all the same (its reads fail there, as they would offline).
pub fn start(path: &str) {
    let url = Url::parse(&format!("{}{}", origin(), target(path))).unwrap_or_else(here);
    if spa() {
        let started = engine::platform().now();
        drawing(true);
        mount_first(None, &url);
        if drawn(&target(&url.target())) {
            // The first page wants the stylesheets too when the build gave the phone none (the dev
            // client's, the Mac runner's): its document's `<head>` names them.
            background(&url, engine::with(|engine| engine.nav.sheets.is_empty()));
            log(
                Level::Info,
                &format!(
                    "rocx: the first page drawn from the app in {} ms",
                    tenths(engine::platform().now() - started)
                ),
            );
        }
        return;
    }
    let id = engine::with(|engine| engine.next_id());
    engine::with(|engine| {
        engine.nav.navigation = Some(Navigation {
            id,
            url: url.clone(),
            options: Options::default(),
            after: None,
            first: true,
            posted: false,
            started: engine.platform.now(),
        });
        let headers = document_headers(&engine.nav);
        engine.ask(Asked::Navigation(id), "GET", url.without_hash(), headers, String::new());
    });
}

/// The browser's first page (`hydrateDocument`): the document is the page already, so it isn't
/// asked for; the app mounts at `path` with what the document seeds (its answers and flash, read by
/// the page's JavaScript), as `mount_first` mounts a phone's.
pub fn start_here(path: &str, answers: Vec<(String, String)>, flash: Option<String>) {
    let target = target(path);
    engine::with(|engine| {
        engine.path = target.clone();
        engine.nav.history = vec![Entry { target: target.clone(), hash: None, scroll: (0.0, 0.0) }];
        engine.nav.index = 0;
        engine.nav.started = true;
        engine.nav.answers = answers.into_iter().collect();
        engine.nav.flash = flash.unwrap_or_default();
    });
    engine::mount();
    engine::flush();
    engine::with(|engine| engine.nav.answers.clear());
}

/// Whether `to` (a link's `href`, a form's GET) is one of the app's pages, at its own origin: a
/// browser navigates to it in place (`ours`); anything else it loads itself.
pub fn is_ours(to: &str) -> bool {
    let base = here();
    let Some(url) = base.join(to) else { return false };
    url.origin == base.origin
        && engine::with(|engine| engine.nav.started && is_page(&engine.nav, &url.path))
}

/// A click on a link in a browser (`clicked`): one of the app's pages navigated to in place
/// (`replace` and `noscroll` its attributes), and true: the browser's own navigation is stopped.
/// False for anything the browser loads itself (another site, a file, a path no page has).
pub fn link(href: &str, replace: bool, noscroll: bool) -> bool {
    if !IN_PLACE || !is_ours(href) {
        return false;
    }
    asked_by_visitor();
    navigate(href, Options { replace, scroll: !noscroll, ..Options::default() });
    true
}

/// The browser's back or forward (`popped`): the history entry at `index`, which the browser is on
/// now, navigated to in place, its leave listeners asked first. False when they stopped it (the
/// browser is to go back where it was) or there is no such entry.
pub fn popped(index: usize) -> bool {
    let (now, entry) =
        engine::with(|engine| (engine.nav.index, engine.nav.history.get(index).cloned()));
    let Some(entry) = entry else { return false };
    if index == now {
        return true;
    }
    if !IN_PLACE {
        return false;
    }
    // Another place on the page on screen (an entry for a hash, `hashed`): nothing to fetch and
    // nothing made anew; the screen where that entry was (at its hash's element, if it was never
    // scrolled), and this one's scroll kept for coming back.
    if engine::with(|engine| entry.target == engine.path) {
        keep_scroll();
        engine::with(|engine| {
            engine.nav.index = index;
            engine.nav.scroll_to = Some(entry.scroll);
        });
        return true;
    }
    let to = match &entry.hash {
        Some(hash) => format!("{}#{hash}", entry.target),
        None => entry.target.clone(),
    };
    let Some(url) = here().join(&to) else { return false };
    if !may_leave(&url, false, true, index as i64 - now as i64) {
        return false;
    }
    keep_scroll();
    go(
        &to,
        Options { pop: Some(index), asked: true, scroll: true, ..Options::default() },
        None,
        None,
    );
    true
}

/// The browser made an entry for a place on this page (a link to `#x`, `location.hash`): the
/// app's history gets it too, after the one it is on (those after it forgotten), so back and
/// forward through it know where they are. `from` is how far the page was scrolled as it left the
/// entry before. The new entry's index, for the browser's entry to carry.
pub fn hashed(hash: &str, from: (f32, f32)) -> usize {
    engine::with(|engine| {
        let target = engine.path.clone();
        let nav = &mut engine.nav;
        if let Some(entry) = nav.history.get_mut(nav.index) {
            entry.scroll = from;
        }
        nav.history.truncate(nav.index + 1);
        let hash = (!hash.is_empty()).then(|| hash.to_string());
        nav.history.push(Entry { target, hash, scroll: (0.0, 0.0) });
        nav.index = nav.history.len() - 1;
        nav.index
    })
}

/// Back or forward to a browser's entry the app has no index for (one made before `hashed` heard
/// of it): the page at its address, in this entry, unless it is the page on screen (a hash on it,
/// the browser's). Whether the engine took it.
pub fn unknown_entry(href: &str) -> bool {
    if !IN_PLACE {
        return false;
    }
    let Some(url) = here().join(href) else { return false };
    if target(&url.target()) == engine::with(|engine| engine.path.clone()) {
        return true;
    }
    asked_by_visitor();
    navigate(href, Options { replace: true, scroll: true, ..Options::default() });
    true
}

/// Prefetching a page (`prefetch`): its document's address and headers, as a navigation asks for it.
/// None for a link that changes the query alone: it is navigated in place (`in_place`), with no
/// document, so one fetched ahead would never be read (the pointer resting on a filter's link
/// fetched the whole page for nothing).
pub fn document_request(to: &str) -> Option<(String, Vec<(String, String)>)> {
    if !IN_PLACE {
        return None;
    }
    let url = here().join(to)?;
    if query_alone(&url) {
        return None;
    }
    Some((url.without_hash(), engine::with(|engine| document_headers(&engine.nav))))
}

/// Whether going to `url` changes the query alone, which is made in place (`in_place`): the same
/// path, another query, no level that read the location once and nothing on the page that failed
/// (those are made anew from the page's document).
fn query_alone(url: &Url) -> bool {
    let to = target(&url.target());
    let now = engine::with(|engine| engine.path.clone());
    to != now
        && to.split('?').next() == now.split('?').next()
        && !reads_once()
        && engine::failed_boundaries().is_empty()
}

/// What a request for a page's document says. With no table of the app's pages (a paged root's,
/// D-226) the engine can't tell a page's path from an endpoint's or a file's, so it asks
/// (`x-rocx-page: ask`): the server answers a path that is none without running what is there
/// (204, `x-rocx-page: none`), and the browser then loads it, once. With a table it never asks:
/// what isn't a page is never fetched as one.
fn document_headers(nav: &Nav) -> Vec<(String, String)> {
    let mut headers = vec![
        ("accept".into(), "text/html,application/xhtml+xml,*/*;q=0.8".into()),
        ("x-rocx-navigate".into(), "1".into()),
    ];
    if !nav.has_table {
        headers.push(("x-rocx-page".into(), "ask".into()));
    }
    headers
}

fn mount_first(answer: Option<Answered>, url: &Url) {
    let at = match &answer {
        Some(answer) if answer.redirected => Url::parse(&answer.url)
            .filter(|ended| ended.origin == url.origin)
            .unwrap_or_else(|| url.clone()),
        _ => url.clone(),
    };
    let target = target(&at.target());
    engine::with(|engine| {
        engine.path = target.clone();
        engine.nav.history =
            vec![Entry { target: target.clone(), hash: at.hash.clone(), scroll: (0.0, 0.0) }];
        engine.nav.index = 0;
        engine.nav.started = true;
        if let Some(answer) = &answer
            && app_document(answer, &engine.nav.build)
        {
            let (answers, flash) = seeds(&answer.body);
            engine.nav.answers = answers.into_iter().collect();
            engine.nav.flash = flash.unwrap_or_default();
            if !engine.dom.records() {
                engine.nav.sheets = sheets(&answer.body);
            }
        }
    });
    engine::mount();
    engine::flush();
    let build = engine::with(|engine| engine.nav.build.clone());
    if let Some(answer) = answer.as_ref().filter(|answer| app_document(answer, &build)) {
        fill_regions(&answer.body);
    }
    engine::with(|engine| engine.nav.answers.clear());
    // The app opened by a browser tab sending it back (D-144): its ticket traded now.
    engine::platform().started();
}

/// A page is about to be drawn without its document (D-160): what waits outside markup is noted, not
/// said (`waited_outside_markup`).
fn drawing(on: bool) {
    engine::with(|engine| {
        engine.nav.drawing = on;
        engine.nav.waited = false;
    });
}

/// A page drawn without its document (D-160): whether it could be. One whose component read a value
/// outside its markup that wasn't in yet (its body: `home = home!()`) needed the document's
/// answers, as a browser's navigation brings them, so its document is asked for and the page made
/// from it (the entry replaced, nothing scrolled). False then.
fn drawn(to: &str) -> bool {
    let waited = engine::with(|engine| {
        engine.nav.drawing = false;
        core::mem::take(&mut engine.nav.waited)
    });
    if !waited || !has_server() {
        return true;
    }
    log(
        Level::Info,
        &format!(
            "rocx: {to} reads its data outside its markup, so its document is asked for, as a browser asks for it"
        ),
    );
    navigate(to, Options { replace: true, scroll: false, document: true, ..Options::default() });
    false
}

/// A component read a value that wasn't in yet outside its markup (D-160): noted while a page is
/// drawn without its document (`drawn` asks for the document), and the app's mistake otherwise
/// (said, as the browser throws). Whether it was noted.
pub fn waited_outside_markup(engine: &mut crate::engine::Engine) -> bool {
    if engine.nav.drawing {
        engine.nav.waited = true;
        return true;
    }
    false
}

/// A page drawn without its document (D-160) asks for it in the background, from a server, when it
/// wants what only the server's render has: its `<NoHydration>` parts, or (`sheets`) the stylesheets
/// its `<head>` links. Nothing else of it is used (`backgrounded`): the reads asked their endpoints.
fn background(url: &Url, sheets: bool) {
    if !has_server() || !(sheets || engine::with(|engine| !engine.nav.regions.is_empty())) {
        return;
    }
    let to = target(&url.target());
    engine::with(|engine| {
        let headers = document_headers(&engine.nav);
        engine.ask(Asked::Document(to), "GET", url.without_hash(), headers, String::new());
    });
}

/// A page's document asked for in the background is in (D-160): if it is the app's and its page is
/// still the one shown, the stylesheets its `<head>` links (when the phone had none) and its
/// `<NoHydration>` parts. A guard's redirect is ignored here: the page's reads meet it.
pub fn backgrounded(to: &str, result: Result<Answered, String>) {
    let Ok(answer) = result else { return };
    let build = engine::with(|engine| engine.nav.build.clone());
    if answer.redirected
        || !app_document(&answer, &build)
        || engine::with(|engine| engine.path != to)
    {
        return;
    }
    engine::with(|engine| {
        if engine.nav.sheets.is_empty() {
            engine.nav.sheets = sheets(&answer.body);
        }
    });
    fill_regions(&answer.body);
}

/// A phone's read refused for who is asking (D-160: a 401, signed out or a session gone; a 403):
/// the page's document asked for once, as a browser's navigation asks for it, so the page's guard
/// says where the app goes (packages/auth's sends a signed-out visitor to sign in, where it answers
/// a read with a 401), and a page the server shows otherwise (its error page) is shown. Whether it
/// was asked for: not on a front end that loads documents, nor with no server, nor twice for one
/// page.
pub fn refused_read() -> bool {
    if !spa() || !has_server() {
        return false;
    }
    let path = engine::with(|engine| engine.path.clone());
    let again = engine::with(|engine| {
        let again = engine.nav.refused.as_deref() == Some(path.as_str());
        engine.nav.refused = Some(path.clone());
        again
    });
    if again {
        return false;
    }
    log(
        Level::Info,
        &format!(
            "rocx: a read on {path} was refused, so its document is asked for: the server says where the app goes"
        ),
    );
    navigate(&path, Options { replace: true, scroll: false, document: true, ..Options::default() });
    true
}

/// A phone's read that middleware sent to one of the app's pages (`ended`: a signed-out visitor
/// sent to sign in), D-160: the app goes there, the entry replaced, as the server's render makes
/// such a read the page's redirect. Whether it did: not on a front end that loads documents (the
/// document met the guard first), nor to the page already shown.
pub fn redirected_read(ended: &str) -> bool {
    if !spa() {
        return false;
    }
    let Some(url) = Url::parse(ended) else { return false };
    let base = here();
    if url.origin != base.origin
        || url.path == base.path
        || !engine::with(|engine| is_page(&engine.nav, &url.path))
    {
        return false;
    }
    log(Level::Info, &format!("rocx: a read was sent to {}, so the app goes there", url.target()));
    navigate(&url.target(), Options { replace: true, scroll: true, ..Options::default() });
    true
}

// ---- Navigating ----

/// `Router.navigate!` (once the handler is done), a link, a GET form, a redirect: one of the app's
/// pages rendered in place from its document, anything else opened elsewhere (`navigate`).
pub fn navigate(to: &str, options: Options) {
    go(to, options, None, None);
}

/// A form the runtime doesn't send (one posting to a path no endpoint of the app's has, as the
/// browser posts it itself): its answer, followed, is the page the app goes to.
pub fn post(to: &str, form: Form) {
    asked_by_visitor();
    go(to, Options { scroll: true, ..Options::default() }, Some(form), None);
}

/// Back from a browser tab (D-144): the ticket's form posted to the server's exchange, and its
/// answer, followed, the page the app goes to.
pub fn returned(to: &str, form: Form) {
    asked_by_visitor();
    go(to, Options { scroll: true, returning: true, ..Options::default() }, Some(form), None);
}

/// A submission's redirect (`sendSubmission`): the page it goes to, then `after`.
pub fn follow(to: &str, after: After) {
    asked_by_visitor();
    go(to, Options { scroll: true, refresh: true, ..Options::default() }, None, Some(after));
}

fn go(to: &str, options: Options, form: Option<Form>, after: Option<After>) {
    // Not in place (`IN_PLACE`): the page loaded.
    if !IN_PLACE {
        drop((options, form));
        open(to);
        finish_after(after);
        return;
    }
    let base = here();
    let Some(url) = base.join(to) else {
        // `mailto:`, `tel:`, an app's scheme: the system's.
        open(to);
        finish_after(after);
        return;
    };
    if url.origin != base.origin {
        open(&url.href());
        finish_after(after);
        return;
    }
    // A place on this page (the hash alone changed): nothing to fetch.
    if form.is_none()
        && options.pop.is_none()
        && url.hash.is_some()
        && url.path == base.path
        && url.query == base.query
    {
        finish_after(after);
        return;
    }
    // Where it is headed already (D-236, as Solid Router drops a write of the location it is headed
    // to): a link or `Router.navigate!` to the page on screen does nothing (no document, nothing
    // made anew, no scroll, no history entry), and one to the page a navigation on its way goes to
    // leaves that one going. The page on screen while another is on its way: that one is let go,
    // and the app stays. A form's post, a submission's redirect, back and a guard's document still go.
    if form.is_none()
        && after.is_none()
        && options.pop.is_none()
        && !options.refresh
        && !options.returning
        && !options.document
        && url.hash.is_none()
    {
        // Compared as `Router.location!` has them: `/a/` is `/a`.
        let to = target(&url.target());
        let (on_screen, on_its_way) = engine::with(|engine| {
            let on_its_way = engine.nav.navigation.as_ref().map(|navigation| {
                (target(&navigation.url.target()), navigation.url.hash.is_none())
            });
            (to == engine.path, on_its_way)
        });
        if on_its_way == Some((to.clone(), true)) {
            return;
        }
        if on_screen {
            if on_its_way.is_some() {
                let overtaken = engine::with(|engine| {
                    engine.nav.navigation.take().and_then(|navigation| navigation.after)
                });
                finish_after(overtaken);
                set_routing(false);
            }
            return;
        }
    }
    // A loop (D-238): the app going on its own, again and again, each time soon after the page
    // before arrived (`<Navigate>` or an effect's `navigate!` on two pages sending each to the
    // other, a read's redirect back): stopped, and said, where a browser stops a server's.
    if options.pop.is_none() && !hop() {
        log(
            Level::Error,
            &format!(
                "rocx: {HOPS} navigations in a row, each started by the app within a second of the page before arriving: {} not gone to. A redirect loop? (<Navigate>, navigate! in an effect, a read's redirect)",
                url.target()
            ),
        );
        finish_after(after);
        return;
    }
    let mut options = options;
    if !options.force && !options.asked && !may_leave(&url, options.replace, options.scroll, 0) {
        finish_after(after);
        return;
    }
    // The page it is on, again: its entry replaced (a form's post pushes one, as a browser's does).
    if options.pop.is_none()
        && form.is_none()
        && target(&url.target()) == engine::with(|engine| engine.path.clone())
    {
        options.replace = true;
    }
    if form.is_none() && in_place(&url, &options) {
        finish_after(after);
        return;
    }
    // Where it is scrolled to as it is left.
    if options.pop.is_none() {
        keep_scroll();
    }
    // A phone draws one of the app's pages itself, with no document (D-160): its reads ask their
    // endpoints. A form's post, a submission's redirect and the way back from a browser tab still
    // bring the page the server sends: where it decides to go, and the flash it says.
    if spa()
        && form.is_none()
        && after.is_none()
        && !options.returning
        && !options.document
        && engine::with(|engine| is_page(&engine.nav, &url.path))
    {
        let started = engine::platform().now();
        engine::with(|engine| engine.nav.refused = None);
        let overtaken = engine::with(|engine| {
            engine.nav.navigation.take().and_then(|navigation| navigation.after)
        });
        finish_after(overtaken);
        let to = target(&url.target());
        enter(&url, &options);
        engine::with(|engine| engine.nav.navigations += 1);
        engine::platform().page_transition();
        drawing(true);
        commit(None, &to, options.refresh);
        engine::platform().navigated();
        if drawn(&to) {
            scrolled(&options);
            background(&url, false);
            log(
                Level::Info,
                &format!(
                    "rocx: navigated to {to} in {} ms, drawn from the app",
                    tenths(engine::platform().now() - started)
                ),
            );
        }
        return;
    }
    let id = engine::with(|engine| engine.next_id());
    let overtaken = engine::with(|engine| {
        let overtaken = engine.nav.navigation.take().and_then(|navigation| navigation.after);
        engine.nav.navigation = Some(Navigation {
            id,
            url: url.clone(),
            options,
            after,
            first: false,
            posted: form.is_some(),
            started: engine.platform.now(),
        });
        let mut headers = document_headers(&engine.nav);
        let (method, body) = match form {
            Some(form) => {
                headers.push(("content-type".into(), form.content_type));
                (form.method, form.body)
            }
            None => ("GET".to_string(), String::new()),
        };
        engine.ask(Asked::Navigation(id), &method, url.without_hash(), headers, body);
        overtaken
    });
    finish_after(overtaken);
    set_routing(true);
}

/// The query alone changed (`inPlace`): no document; the location committed, what read it runs
/// again (a read whose URL changed asks its endpoint), in one flush. Not when a level read the
/// location once, or something on the page failed: those are made anew from the page's document.
fn in_place(url: &Url, options: &Options) -> bool {
    let to = target(&url.target());
    let now = engine::with(|engine| engine.path.clone());
    engine::with(|engine| engine.nav.left_from = Some(now.clone()));
    if !query_alone(url) {
        return false;
    }
    let overtaken =
        engine::with(|engine| engine.nav.navigation.take().and_then(|navigation| navigation.after));
    finish_after(overtaken);
    set_routing(false);
    let started = engine::platform().now();
    if options.pop.is_none() {
        keep_scroll();
    }
    enter(url, options);
    engine::commit_location(&to);
    engine::flush();
    engine::with(|engine| engine.nav.navigations += 1);
    scrolled(options);
    log(
        Level::Info,
        &format!(
            "rocx: navigated to {to} in place in {} ms",
            tenths(engine::platform().now() - started)
        ),
    );
    true
}

/// The history entry a navigation lands on: back's (its index), the one it is on (replaced), or a
/// new one after it (those after it forgotten).
fn enter(url: &Url, options: &Options) {
    let href = url.target_with_hash();
    let now = engine::platform().now();
    let change = engine::with(|engine| {
        let nav = &mut engine.nav;
        nav.arrived_at = now;
        let entry =
            Entry { target: target(&url.target()), hash: url.hash.clone(), scroll: (0.0, 0.0) };
        match options.pop {
            Some(at) if at < nav.history.len() => {
                nav.index = at;
                0
            }
            _ if options.replace && !nav.history.is_empty() => {
                let at = nav.index.min(nav.history.len() - 1);
                nav.history[at] = entry;
                1
            }
            _ => {
                nav.history.truncate(nav.index + 1);
                nav.history.push(entry);
                nav.index = nav.history.len() - 1;
                2
            }
        }
    });
    // A front end whose history is its own (the browser's) follows the engine's.
    engine::platform().history(match change {
        0 => History::Back,
        1 => History::Replace(&href),
        _ => History::Push(&href),
    });
}

/// A navigation's document is in, or couldn't be had (`navigate`, after `pageFor`).
pub fn answered(id: u64, result: Result<Answered, String>) {
    // None is asked for without (`IN_PLACE`): a browser loads its first page itself.
    if !IN_PLACE {
        return;
    }
    let navigation = engine::with(|engine| {
        if engine.nav.navigation.as_ref().is_some_and(|navigation| navigation.id == id) {
            engine.nav.navigation.take()
        } else {
            None
        }
    });
    // Overtaken by a newer one, which finished what this one would have.
    let Some(navigation) = navigation else { return };
    if navigation.first {
        let answer = match result {
            Ok(answer) => Some(answer),
            Err(why) => {
                log(Level::Error, &format!("rocx: the app's first page couldn't be had: {why}"));
                None
            }
        };
        mount_first(answer, &navigation.url);
        log(
            Level::Info,
            &format!(
                "rocx: the first page's document in and mounted in {} ms",
                tenths(engine::platform().now() - navigation.started)
            ),
        );
        return;
    }
    let Navigation { url, options, after, started, posted, .. } = navigation;
    let answer = match result {
        Ok(answer) => answer,
        Err(why) => {
            // Offline, or the server down: a browser loads the page, and shows what it gets.
            if engine::platform().loads_documents() && !posted {
                set_routing(false);
                open(&url.href());
                finish_after(after);
                return;
            }
            // A phone: the app goes there all the same, its reads failing where it shows them (its
            // <Errored>).
            log(Level::Error, &format!("rocx: navigating to {}: {why}", url.target()));
            set_routing(false);
            if engine::with(|engine| is_page(&engine.nav, &url.path)) {
                enter(&url, &options);
                engine::with(|engine| engine.nav.navigations += 1);
                commit(None, &target(&url.target()), options.refresh);
                scrolled(&options);
            }
            finish_after(after);
            return;
        }
    };
    // Where it ended: a redirect's address, but one that only adds the trailing slash is the link's.
    let mut at = url.clone();
    if answer.redirected
        && let Some(ended) = Url::parse(&answer.url)
        && !(ended.origin == url.origin
            && ended.path == format!("{}/", url.path)
            && ended.query == url.query)
    {
        at = Url { hash: url.hash.clone(), ..ended };
    }
    let ours = at.origin == url.origin && engine::with(|engine| is_page(&engine.nav, &at.path));
    let build = engine::with(|engine| engine.nav.build.clone());
    if !ours || !app_document(&answer, &build) {
        set_routing(false);
        // Not one of the app's pages (another site's, a file, a page of a plugin's): the system's
        // browser has it, as the browser would load it.
        // A browser loads one of the app's own that isn't its page too (a text 401, a crash, another
        // build's), so the visitor sees what the server said.
        let loads = engine::platform().loads_documents() && !posted;
        if at.origin != url.origin
            || (answer.status < 400 && !(posted && !answer.redirected))
            || loads
        {
            // One of the app's paths that left the site as a GET (a provider's sign-in, an account
            // connected at another site): done in a browser tab, which comes back (D-144).
            let handed = at.origin != url.origin
                && !posted
                && !options.returning
                && engine::platform().leave_site(&url, &at);
            if !handed {
                open(&at.href());
            }
        } else {
            log(
                Level::Warn,
                &format!(
                    "rocx: {} answered {} with what isn't one of the app's pages",
                    at.target(),
                    answer.status
                ),
            );
        }
        finish_after(after);
        return;
    }
    let to = target(&at.target());
    // A submission's answer bringing back the page it is on (D-119): kept where it is, its scroll too.
    let stays = options.refresh && to == engine::with(|engine| engine.path.clone());
    enter(&at, &options);
    engine::with(|engine| engine.nav.navigations += 1);
    // A view transition, where the app asked for one (D-040 §5.3, D-142): the next render pictures
    // the page left before it changes.
    if !stays {
        engine::platform().page_transition();
    }
    commit(Some(&answer.body), &to, options.refresh);
    if !stays {
        scrolled(&options);
    }
    engine::platform().navigated();
    log(
        Level::Info,
        &format!(
            "rocx: navigated to {to} in {} ms ({}{})",
            tenths(engine::platform().now() - started),
            answer.status,
            if answer.redirected { ", redirected" } else { "" }
        ),
    );
    finish_after(after);
}

/// A fetched document made the page (`commit`): its answers and flash seeded, the location
/// committed, the root kept or made anew (`remake_root`), one flush, then what the navigation kept
/// reads again what the document answered otherwise (`refresh_kept`). The answers are let go of
/// after.
fn commit(document: Option<&str>, to: &str, refresh: bool) {
    let (answers, flash) = document.map(seeds).unwrap_or_default();
    let (flash_before, before) = engine::with(|engine| {
        // Which page the document is (D-226), before what reads where the app is runs again.
        if let Some(document) = document {
            engine.nav.page = page_of(document);
        }
        let flash_before = core::mem::take(&mut engine.nav.flash);
        engine.nav.answers = answers.into_iter().collect();
        engine.nav.flash = flash.unwrap_or_default();
        // A phone's (a browser has the document's own `<head>`).
        if let Some(document) = document
            && !engine.dom.records()
        {
            engine.nav.sheets = sheets(document);
        }
        engine.nav.refreshing = refresh;
        (flash_before, engine.readers_now())
    });
    set_routing(false);
    let same = engine::with(|engine| engine.path == to);
    if same {
        engine::schedule_location();
    }
    engine::commit_location(to);
    if remake_root(to) {
        engine::remake_root();
    }
    engine::flush();
    if let Some(document) = document {
        fill_regions(document);
    }
    refresh_kept(&before, &flash_before);
    engine::with(|engine| {
        engine.nav.refreshing = false;
        engine.nav.answers.clear();
    });
}

/// Whether the root runs again, the whole app made anew (`remakeRoot`): when the root read the
/// location once, or the page on screen is navigated to again (a guard's document: a link to it does
/// nothing, D-236). Otherwise the levels that read it
/// once are made anew, and a boundary that showed its fallback is tried again once they are there.
fn remake_root(to: &str) -> bool {
    let (previous, root_once, refreshing) = engine::with(|engine| {
        (engine.nav.left_from.take(), engine.nav.root_once, engine.nav.refreshing)
    });
    let kept = !(root_once || (previous.as_deref() == Some(to) && !refreshing));
    if !kept {
        if root_once {
            made_anew("the root layout");
        }
        engine::with(|engine| {
            engine.nav.root_once = false;
            engine.nav.once_levels.clear();
        });
        return true;
    }
    let failed = engine::failed_boundaries();
    let levels = engine::with(|engine| core::mem::take(&mut engine.nav.once_levels));
    for level in levels {
        engine::remake_level(level);
    }
    if !failed.is_empty() {
        engine::flush();
        for boundary in failed {
            engine::retry_failed(boundary);
        }
    }
    false
}

fn made_anew(what: &str) {
    log(
        Level::Info,
        &format!(
            "rocx: {what} was made anew: it read Router.location! once, in its body, and the location changed. Read it where it is used (in markup, or a memo) for it to be kept across navigations (D-040)"
        ),
    );
}

/// After a navigation's flush, the computations it kept read again what its document answered
/// otherwise (`refreshKept`), and what reads the flash runs again if another came.
fn refresh_kept(before: &[u64], flash_before: &str) {
    let mut refreshed = Vec::new();
    let mut again = false;
    for &computation in before {
        let Some(reads) = engine::reads_of(computation) else { continue };
        let all = engine::with(|engine| {
            reads.iter().all(|(key, _)| engine.nav.answers.contains_key(key))
        });
        if reads.is_empty() || !all {
            continue;
        }
        refreshed.push(computation);
        let differ = engine::with(|engine| {
            reads.iter().any(|(key, value)| engine.nav.answers.get(key) != value.as_ref())
        });
        if differ {
            engine::read_again(computation, reads.iter().map(|(key, _)| key.clone()).collect());
            again = true;
        }
    }
    let readers = engine::with(|engine| {
        let changed = engine.nav.flash != flash_before;
        if changed { engine.nav.flash_readers.clone() } else { Vec::new() }
    });
    for reader in readers {
        if engine::schedule_if_alive(reader) {
            again = true;
        }
    }
    engine::with(|engine| {
        let readers = core::mem::take(&mut engine.nav.flash_readers);
        engine.nav.flash_readers =
            readers.into_iter().filter(|&reader| engine::alive(engine, reader)).collect();
        engine.nav.refreshed = Some(refreshed);
    });
    if again {
        engine::flush();
    }
}

/// Whether a level that read the location once is still there, or the root read it so.
fn reads_once() -> bool {
    engine::with(|engine| {
        engine.nav.root_once
            || engine.nav.once_levels.iter().any(|&level| engine::alive(engine, level))
    })
}

/// A read of the location that won't follow it (`readOnce`): noted on the level it is in, or on the
/// root.
pub fn read_once(engine: &mut engine::Engine, level: Option<u64>) {
    match level {
        Some(level) => {
            if !engine.nav.once_levels.contains(&level) {
                engine.nav.once_levels.push(level);
            }
        }
        None => engine.nav.root_once = true,
    }
}

/// A submission's redirect's continuation (`finish`), if the navigation it started has ended
/// (committed, failed, overtaken or opened elsewhere): the reads the page kept that its document
/// didn't answer read again from the server, then the submission is done.
fn finish_after(after: Option<After>) {
    let Some(after) = after else { return };
    let refreshed = engine::with(|engine| engine.nav.refreshed.take().unwrap_or_default());
    let rest: Vec<u64> =
        after.before.iter().copied().filter(|each| !refreshed.contains(each)).collect();
    engine::submission_redirected(&after.key, after.entry, after.plain, after.keys, rest);
}

// ---- Scrolling ----

/// Keeps where the screen is scrolled to, on the entry it is on (`keepScroll`).
fn keep_scroll() {
    let at = engine::platform().scroll();
    engine::with(|engine| {
        let index = engine.nav.index;
        if let Some(entry) = engine.nav.history.get_mut(index) {
            entry.scroll = at;
        }
    });
}

/// After a navigation (`scrolled`): back, to where the entry was; else, unless told not to, the top.
fn scrolled(options: &Options) {
    engine::with(|engine| {
        let nav = &mut engine.nav;
        if options.pop.is_some() {
            nav.scroll_to =
                Some(nav.history.get(nav.index).map(|entry| entry.scroll).unwrap_or((0.0, 0.0)));
        } else if options.scroll {
            nav.scroll_to = Some((0.0, 0.0));
        }
    });
}

/// One more navigation the app started on its own (D-238): the count goes on when it starts within
/// `HOP_MS` of the page before arriving, and starts again otherwise. False past `HOPS`: a loop.
fn hop() -> bool {
    let now = engine::platform().now();
    engine::with(|engine| {
        let nav = &mut engine.nav;
        nav.hops = if now - nav.arrived_at < HOP_MS { nav.hops + 1 } else { 1 };
        nav.hops <= HOPS
    })
}

/// A navigation the visitor asked for (a link, a form, back from a browser tab), the visitor pressing
/// a pointer or a key (a handler's `navigate!` after it is theirs), or a page's script navigating
/// (`runtime.navigate`, the script's own to bound): no loop, the count starts again (D-238).
pub fn asked_by_visitor() {
    engine::with(|engine| engine.nav.hops = 0);
}

// ---- Routing ----

fn set_routing(on: bool) {
    let changed = engine::with(|engine| {
        let changed = engine.nav.routing != on;
        engine.nav.routing = on;
        changed
    });
    if changed {
        engine::schedule_routing();
    }
}

// ---- Back ----

/// Android's back (the button, the gesture): the entry before, as the browser's back is, its leave
/// listeners asked first (`popped`). False at the first entry: the app closes.
pub fn back() -> bool {
    let (index, entry) = engine::with(|engine| {
        (
            engine.nav.index,
            engine.nav.index.checked_sub(1).and_then(|at| engine.nav.history.get(at).cloned()),
        )
    });
    let Some(entry) = entry else { return false };
    let to = match &entry.hash {
        Some(hash) => format!("{}#{hash}", entry.target),
        None => entry.target.clone(),
    };
    let Some(url) = here().join(&to) else { return false };
    if !may_leave(&url, false, true, -1) {
        return true;
    }
    keep_scroll();
    go(
        &to,
        Options { pop: Some(index - 1), asked: true, scroll: true, ..Options::default() },
        None,
        None,
    );
    true
}

// ---- Leaving (Router.use_before_leave!) ----

/// Whether the app may leave for `url` (`mayLeave`): each listener run as a handler, in the order
/// they came, given the leave; one may stop it. With none, it may.
fn may_leave(url: &Url, replace: bool, scroll: bool, delta: i64) -> bool {
    let listeners: Vec<(u64, engine::Scope, Option<u64>)> = engine::with(|engine| {
        engine
            .nav
            .listeners
            .iter()
            .map(|listener| (listener.runner, listener.scope.clone(), listener.owner))
            .collect()
    });
    if listeners.is_empty() {
        return true;
    }
    let id = engine::with(|engine| engine.next_id());
    let leave = Leave { id, url: url.clone(), replace, scroll, delta, prevented: false };
    let event = engine::with(|engine| {
        let (path, query) = engine
            .path
            .split_once('?')
            .map(|(path, query)| (path.to_string(), query.to_string()))
            .unwrap_or((engine.path.clone(), String::new()));
        engine.nav.leaves.push_back(leave.clone());
        while engine.nav.leaves.len() > LEAVES {
            engine.nav.leaves.pop_front();
        }
        (path, query)
    });
    let outer = engine::with(|engine| engine.nav.leave_asked.replace(id));
    for (runner, scope, owner) in listeners {
        let prevented = engine::with(|engine| {
            engine.nav.leaves.iter().find(|each| each.id == id).is_some_and(|each| each.prevented)
        });
        let text = [
            id.to_string(),
            target(&url.target()),
            event.0.clone(),
            event.1.clone(),
            (replace as u8).to_string(),
            (scroll as u8).to_string(),
            delta.to_string(),
            (prevented as u8).to_string(),
        ]
        .join("\n");
        if engine::with(|engine| engine.has_kept(runner)) {
            engine::handle(runner, text, scope, owner, None, None);
        }
    }
    engine::with(|engine| engine.nav.leave_asked = outer);
    !engine::with(|engine| {
        engine.nav.leaves.iter().find(|each| each.id == id).is_some_and(|each| each.prevented)
    })
}

/// Whether a load would be stopped now (the browser's `beforeunload`): each leave listener asked
/// about a leave to nowhere, as a handler whose writes are let go of. False with none.
pub fn would_stop() -> bool {
    // Its listeners (`use_before_leave!`) come with navigating in place (`IN_PLACE`).
    if !IN_PLACE {
        return false;
    }
    let listeners: Vec<(u64, engine::Scope, Option<u64>)> = engine::with(|engine| {
        engine
            .nav
            .listeners
            .iter()
            .map(|listener| (listener.runner, listener.scope.clone(), listener.owner))
            .collect()
    });
    if listeners.is_empty() {
        return false;
    }
    let id = engine::with(|engine| engine.next_id());
    let url = here();
    let (path, query) = engine::with(|engine| {
        engine.nav.leaves.push_back(Leave {
            id,
            url,
            replace: false,
            scroll: true,
            delta: 0,
            prevented: false,
        });
        engine
            .path
            .split_once('?')
            .map(|(path, query)| (path.to_string(), query.to_string()))
            .unwrap_or((engine.path.clone(), String::new()))
    });
    let outer = engine::with(|engine| engine.nav.leave_asked.replace(id));
    for (runner, scope, owner) in listeners {
        let text = [
            id.to_string(),
            String::new(),
            path.clone(),
            query.clone(),
            "0".into(),
            "1".into(),
            "0".into(),
            "0".into(),
        ]
        .join("\n");
        if engine::with(|engine| engine.has_kept(runner)) {
            engine::handle_quietly(runner, text, scope, owner);
        }
    }
    engine::with(|engine| {
        engine.nav.leave_asked = outer;
        let prevented =
            engine.nav.leaves.iter().find(|each| each.id == id).is_some_and(|each| each.prevented);
        engine.nav.leaves.retain(|each| each.id != id);
        prevented
    })
}

/// `Leave.prevent!(id)`: the leave being asked about, stopped.
pub fn prevent(id: u64) {
    engine::with(|engine| {
        if engine.nav.leave_asked == Some(id)
            && let Some(leave) = engine.nav.leaves.iter_mut().find(|each| each.id == id)
        {
            leave.prevented = true;
        }
    });
}

/// `Leave.retry!(id, force)`, once its handler is done (`retryLeave`): navigated to again, its
/// listeners asked again unless `force`; back goes back again.
pub fn retry(id: u64, force: bool) {
    let Some(leave) =
        engine::with(|engine| engine.nav.leaves.iter().find(|each| each.id == id).cloned())
    else {
        return;
    };
    if leave.delta < 0 {
        let index = engine::with(|engine| engine.nav.index);
        if index == 0 {
            return;
        }
        if force {
            keep_scroll();
            go(
                &leave.url.href(),
                Options { pop: Some(index - 1), asked: true, scroll: true, ..Options::default() },
                None,
                None,
            );
        } else {
            back();
        }
        return;
    }
    go(
        &leave.url.href(),
        Options { replace: leave.replace, scroll: leave.scroll, force, ..Options::default() },
        None,
        None,
    );
}

// ---- Links ----

/// A tap on a link (`clicked` and `linkOf`): its `href` navigated to, or, with a `target` (not
/// `_self`) or `download`, opened by the system; a link elsewhere opens elsewhere (`go`). Whether
/// it was a link.
pub fn tapped_link(
    href: &str,
    target_attr: Option<&str>,
    download: bool,
    replace: bool,
    noscroll: bool,
) {
    if download
        || target_attr
            .is_some_and(|wanted| !wanted.is_empty() && !wanted.eq_ignore_ascii_case("_self"))
    {
        match here().join(href) {
            Some(url) => open(&url.href()),
            None => open(href),
        }
        return;
    }
    asked_by_visitor();
    navigate(href, Options { replace, scroll: !noscroll, ..Options::default() });
}

/// Opens `url` in the system's browser (or the app for `mailto:`, `tel:`): `Platform::open`.
fn open(url: &str) {
    if !engine::platform().open(url) {
        log(
            Level::Warn,
            &format!("rocx: {url} is elsewhere, and this platform opens nothing: ignored"),
        );
    }
}

/// Marks the links the host made (`markLink`, D-086): `aria-current` as where the app is says it,
/// on each `<a href>` whose `aria-current` isn't its own.
pub fn mark_links(engine: &mut engine::Engine) {
    // Only when a link may be marked otherwise: the page moved, or a link was made or its href set
    // (a link is marked as it is made, and every link as the page moves). Each flush walking
    // the document for links cost a click in a table of a thousand rows half a millisecond.
    let links = core::mem::take(&mut engine.dom.links_changed);
    if !links && engine.nav.marked_at.as_deref() == Some(engine.path.as_str()) {
        return;
    }
    engine.nav.marked_at = Some(engine.path.clone());
    let here = engine.path.clone();
    let mut found = Vec::new();
    let mut stack = vec![engine.dom.root];
    while let Some(node) = stack.pop() {
        if engine.dom.tag(node) == Some("a")
            && let Some(href) = engine.dom.attr(node, "href")
        {
            found.push((node, href.to_string()));
        }
        stack.extend(engine.dom.children(node));
    }
    let mut marked = HashMap::default();
    for (node, href) in found {
        let now = engine.dom.attr(node, "aria-current").map(str::to_string);
        // One whose markup names `aria-current` (`aria-current??={…}` too, absent while empty: as
        // the server's writer has it), or one this host didn't mark:
        // its own.
        let owns = engine.dom.order(node).is_some_and(|order| {
            order.attrs.iter().any(|(name, _)| name.eq_ignore_ascii_case("aria-current"))
        });
        if owns || (now.is_some() && engine.nav.marked.get(&node) != Some(&now)) {
            continue;
        }
        let mark = link_mark(&href, &here).map(str::to_string);
        if mark != now {
            match &mark {
                Some(mark) => engine.dom.set_attr(node, "aria-current", mark),
                None => engine.dom.remove_attr(node, "aria-current"),
            }
        }
        marked.insert(node, mark);
    }
    engine.nav.marked = marked;
}

/// The view id of the first link (`<a href>`) whose text has `text` in it (`native/mac`'s `link:`).
pub fn link_with_text(text: &str) -> Option<u64> {
    engine::with(|engine| {
        let mut stack = vec![engine.dom.root];
        while let Some(node) = stack.pop() {
            if engine.dom.tag(node) == Some("a")
                && engine.dom.attr(node, "href").is_some()
                && engine.dom.connected(node)
            {
                let mut words = String::new();
                let mut inside = vec![node];
                while let Some(at) = inside.pop() {
                    if engine.dom.tag(at).is_none() {
                        words.push_str(engine.dom.text_of(at));
                    }
                    let end = inside.len();
                    inside.extend(engine.dom.children(at));
                    inside[end..].reverse();
                }
                if words.split_whitespace().collect::<Vec<_>>().join(" ").contains(text) {
                    return Some(node as u64 + 1);
                }
            }
            let end = stack.len();
            stack.extend(engine.dom.children(node));
            stack[end..].reverse();
        }
        None
    })
}

/// Where the app is and its history, as a line (`native/mac`'s `where`).
pub fn describe() -> String {
    engine::with(|engine| {
        let entries: Vec<String> = engine
            .nav
            .history
            .iter()
            .enumerate()
            .map(|(at, entry)| {
                if at == engine.nav.index {
                    format!("[{}]", entry.target)
                } else {
                    entry.target.clone()
                }
            })
            .collect();
        format!(
            "at {} (history: {}){}; {} answers kept",
            engine.path,
            entries.join(" "),
            if engine.nav.routing { ", routing" } else { "" },
            engine.answers_kept()
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_target_is_as_router_location_says() {
        assert_eq!(target("/posts/"), "/posts");
        assert_eq!(target("/"), "/");
        assert_eq!(target(""), "/");
        assert_eq!(target("/calendar/?from=2026-11-21#today"), "/calendar?from=2026-11-21");
        assert_eq!(target("/?from=x"), "/?from=x");
    }

    #[test]
    fn a_document_seeds_its_answers_and_flash() {
        let html = r#"<html><body><p>hi</p><script type="application/json" class="rocx-flash">"{\"status\":422}"</script><script type="application/json" class="rocx-answers">[["GET /api/viewer","","{\"status\":200,\"body\":\"{}\"}"],["GET /api/posts?from=x","","{\"status\":200,\"body\":\"[1]\"}"]]</script><script type="module" data-rocx src="/rocx/start.js"></script></body></html>"#;
        let (answers, flash) = seeds(html);
        assert_eq!(
            answers,
            vec![
                ("GET /api/viewer\n".to_string(), "{\"status\":200,\"body\":\"{}\"}".to_string()),
                (
                    "GET /api/posts?from=x\n".to_string(),
                    "{\"status\":200,\"body\":\"[1]\"}".to_string()
                )
            ]
        );
        assert_eq!(flash.as_deref(), Some("{\"status\":422}"));
        assert_eq!(seeds("<html></html>"), (Vec::new(), None));
        let html = r#"<html><head><meta charset="utf-8"><link rel="icon" href="/favicon.ico"><link rel="stylesheet" href="/rocx/styles-00ff.css"><link href='/a.css?x=1&amp;y=2' rel='preload stylesheet'></head><body><link rel="stylesheet" href="/late.css"></body></html>"#;
        let hrefs: Vec<String> = sheets(html).into_iter().map(|sheet| sheet.href).collect();
        assert_eq!(
            hrefs,
            vec!["/rocx/styles-00ff.css".to_string(), "/a.css?x=1&y=2".to_string()],
            "the head's, in order"
        );
        let html = r#"<html><head><link rel="stylesheet" href="/app.css"><link rel="stylesheet" href="/print.css" media="print"></head></html>"#;
        let media: Vec<Option<String>> =
            sheets(html).into_iter().map(|sheet| sheet.media).collect();
        assert_eq!(
            media,
            vec![None, Some("print".to_string())],
            "each with its medium, for the phone to judge"
        );
    }

    #[test]
    fn a_document_is_the_apps_by_its_start_script() {
        assert!(starts_app(
            r#"<html><body><script type="module" data-rocx data-build="ab12" src="/rocx/start.js?v=3"></script></body></html>"#
        ));
        assert!(
            starts_app(
                r#"<html><body><script type="module" data-rocx src="/docs/rocx/start.js"></script></body></html>"#
            ),
            "under a base"
        );
        assert!(
            starts_app(
                r#"<html><body><script type="module" data-rocx data-build="ab12" src="/elsewhere/start.js"></script></body></html>"#
            ),
            "its file served from another path"
        );
        assert!(
            !starts_app(
                r#"<html><head><title data-rocx>Hi</title></head><body><a data-rocx-preload="off" href="/rocx/start.js">a link</a></body></html>"#
            ),
            "a title or a link isn't the bootstrap"
        );
        assert!(
            !starts_app("<html><body><script src=\"/app.js\"></script></body></html>"),
            "another site's page"
        );
    }

    #[test]
    fn pages_are_matched_as_root_matches_them() {
        let table = json::parse(r#"{"pages":[{"path":"/"},{"path":"/posts/[id]"},{"path":"/posts/new"},{"path":"/login"}],"posts":["/logout"]}"#).unwrap();
        let nav = Nav { pages: pages_of(&table), has_table: true, ..Nav::default() };
        for (path, page) in [
            ("/", true),
            ("/posts/7", true),
            ("/posts/new", true),
            ("/posts", false),
            ("/login", true),
            ("/logout", false),
            ("/posts/a%20b", true),
            ("/posts/%zz", false),
            ("/posts/%+f", false),
        ] {
            assert_eq!(is_page(&nav, path), page, "{path}");
        }
        assert!(is_page(&Nav::default(), "/anything"), "no route table: every path");
    }

    #[test]
    fn a_table_without_pages_has_every_path_of_its_tree() {
        let table =
            json::parse(r#"{"posts":["/logout"],"trees":[["admin","jobs"],["admin"]]}"#).unwrap();
        let (trees, tree) = trees_of(&table);
        assert_eq!(tree, None);
        let own = Nav { trees: trees.clone(), tree, ..Nav::default() };
        for (path, page) in [
            ("/", true),
            ("/anything/at/all", true),
            ("/admin", false),
            ("/admin/jobs", false),
            ("/admin/jobs/7", false),
            ("/administrators", true),
            ("/posts/%zz", false),
        ] {
            assert_eq!(is_page(&own, path), page, "{path}");
        }
        let table =
            json::parse(r#"{"posts":[],"trees":[["admin","jobs"],["admin"]],"tree":1}"#).unwrap();
        let (trees, tree) = trees_of(&table);
        let second = Nav { trees, tree, ..Nav::default() };
        for (path, page) in [
            ("/", false),
            ("/admin", true),
            ("/admin/users", true),
            ("/admin/jobs", false),
            ("/admin/jobs/7", false),
        ] {
            assert_eq!(is_page(&second, path), page, "{path}");
        }
    }

    #[test]
    fn a_root_with_no_table_asks_whether_a_path_is_a_page() {
        let asks = |nav: &Nav| {
            document_headers(nav)
                .iter()
                .any(|(name, value)| name == "x-rocx-page" && value == "ask")
        };
        assert!(asks(&Nav::default()), "no table: the engine can't tell a page's path");
        assert!(
            !asks(&Nav { has_table: true, ..Nav::default() }),
            "a table: it never fetches another"
        );
        for nav in [Nav::default(), Nav { has_table: true, ..Nav::default() }] {
            assert!(
                document_headers(&nav)
                    .iter()
                    .any(|(name, value)| name == "x-rocx-navigate" && value == "1")
            );
        }
    }

    #[test]
    fn a_document_names_its_page_on_its_bootstrap() {
        let page =
            |tag: &str| page_of(&format!("<html><body><p>data-page=\"9\"</p>{tag}</body></html>"));
        assert_eq!(
            page(
                r#"<script type="module" data-rocx data-build="ab12" data-page="17" src="/rocx/start.js?v=3"></script>"#
            ),
            Some(17)
        );
        assert_eq!(
            page(r#"<script type="module" data-rocx data-page="0" src="/rocx/start.js"></script>"#),
            Some(0)
        );
        assert_eq!(
            page(
                r#"<script type="module" data-rocx src="/plugin.js"></script><script type="module" data-rocx data-build="ab12" data-page="3" src="/rocx/start.js"></script>"#
            ),
            Some(3),
            "after a plugin's script"
        );
        assert_eq!(
            page(
                r#"<script type="module" data-rocx data-build="ab12" src="/rocx/start.js"></script>"#
            ),
            None,
            "no page is there"
        );
        assert_eq!(
            page(r#"<script type="module" data-rocx data-page="x" src="/rocx/start.js"></script>"#),
            None
        );
        assert_eq!(
            page(
                r#"<script type="module" data-rocx data-page="4294967295" src="/rocx/start.js"></script>"#
            ),
            None,
            "the number that is no page's"
        );
        assert_eq!(engine::page_named(engine::NO_PAGE), None);
        assert_eq!(engine::page_named(7), Some(7));
        assert_eq!(engine::page_named(u64::MAX), None);
    }

    #[test]
    fn links_are_marked_as_the_browser_marks_them() {
        assert_eq!(link_mark("/posts/7", "/posts/7"), Some("page"));
        assert_eq!(link_mark("/calendar", "/calendar?from=2026-11-21"), Some("page"));
        assert_eq!(link_mark("/calendar?from=x", "/calendar?from=y"), None);
        assert_eq!(link_mark("/posts", "/posts/7"), Some("true"));
        assert_eq!(link_mark("/", "/posts/7"), None);
        assert_eq!(link_mark("https://acme.example/", "/"), None);
    }
}
