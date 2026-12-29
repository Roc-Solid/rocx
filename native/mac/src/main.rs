//! Runs an app on the native host, on the Mac, as a phone would (D-063's spike): the same engine,
//! the same ops, and a recording renderer in place of the phone's views. It prints the screen
//! after each step, so a test (or a person) can see what a phone would show.
//!
//! ```sh
//! rocx-native-mac --app app.wasm --origin http://127.0.0.1:8095 show wait:1500 show tap:Tap show type:hello tap:Send wait:1500 show
//! ```
//!
//! Steps: `show` (the screen, as an outline), `ops` (print each batch of ops as it is applied, from
//! here on), `wait:<ms>` (let answers and timers come), `tap:<text>` (a tap on the button that
//! says it), `type:<text>` (typing into the first field), `enter` (the keyboard's Enter in it),
//! `css` (the CSS the phone ignores); navigation's (D-138): `link:<text>` (a tap on the link that
//! says it), `nav:<to>` (`Router.navigate!`), `back` (Android's back), `where` (the location and
//! the history), `cookies` (the jar), `at:<id>` (a tap on the view with that id) and `at:<id>=<text>`
//! (typing into it), `textarea:<text>` (typing into the first text area), `check:<text>` (the checkbox
//! or radio beside that text, toggled); controls' (D-139): `choose:<id>=<value>` (a select's or a
//! date field's choice), `pick:<id>=<path>,…` (files from the system's picker); layout's (D-137):
//! `boxes` (each element's box on the page), `width:<dp>` (the screen's width, 412 at first: a
//! rotation), `scroll:<dp>` (the screen scrolled that far from its top, D-198), `time` (how long the last layout took), `bench:<n>` (n renders with nothing changed,
//! timed); motion's (D-142): `tick:<ms>` (that long of the display's frames, 16 ms each, on a clock of
//! the runner's: what moves sends its looks, `ops` prints them), `key:<combo>` (a hardware keyboard's
//! key down and up, `Mod+K`, `/`, `ArrowDown`, `Escape`, to the focused element or the body:
//! whether a handler took it), `focus:<id>` (a view focused, as Tab focuses it), `moving` (whether
//! anything still moves); signing in through a browser tab's (D-144): `tab-to:<file>` (the URL the
//! last tab was opened at, written to the file, for a script to play the tab), `return:<uri>` (the
//! app opened at its URI: the tab sent it back), `return-from:<file>` (the same, the URI read from
//! the file once a script wrote it, waiting up to a minute); Google's own account sheet's (D-150):
//! `google-to:<file>` (the client id and the nonce the last sheet was shown with, a line each, for a
//! script to make a token), `google:<token>` and `google-from:<file>` (the sheet gave that ID token;
//! the second waits up to a minute for a script to write it), `google-cancel` (the person closed
//! it), `google-fail:<why>` (it couldn't sign in).
//!
//! Options: `--app <app.wasm>` (the app, as `rocx build --android` leaves it in the app's `build/apk/`),
//! `--origin <url>`, `--path <start path>`, `--files <dir>` (where the cookie jar is kept,
//! as an app's files dir), `--handoff <path>` and `--back <uri>` (the server's handoff path and the
//! URI the tab sends the app back by: a phone's manifest's, D-144), `--google <path>` (the app's
//! sign-in with Google, which the phone signs in at with Google's own sheet, D-150: the shell's),
//! `--trust <ca.pem>` (certificate authorities trusted beside the Mac's, for an `https://` origin:
//! a phone's `rocx build --trust`, D-165).
//!
//! The conformance harness's (test/conformance, document.rs): `dom` (the engine's
//! document as one line of JSON, `<<dom …`), `fire:<kind>|<node>|<value>` (an event on a node of it),
//! and `--stdin`: after the steps given, more read from standard input, a line each, each answered
//! by `<<done>>` once it ran, so a script can look at the document before it picks the next.

mod document;

use rocx_native::{self as core, Level, Platform};
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::time::{Duration, Instant};

struct Mac {
    wake: Mutex<Sender<()>>,
}

static SHOW_OPS: AtomicBool = AtomicBool::new(false);
/// The display's clock, the runner's own (D-142: `tick:<ms>`), and whether frames were asked for.
static CLOCK: Mutex<f64> = Mutex::new(0.0);
static FRAMES: AtomicBool = AtomicBool::new(false);
static WARNINGS: Mutex<Vec<String>> = Mutex::new(Vec::new());
/// The URL the last browser tab was opened at (D-144).
static TAB: Mutex<String> = Mutex::new(String::new());
/// The client id and the nonce Google's sheet was last shown with (D-150).
static SHEET: Mutex<String> = Mutex::new(String::new());
/// What packages/device keeps (`Browser.ask!("storage.set", …)`, D-159), for the run.
static LOCAL: Mutex<std::collections::BTreeMap<String, String>> =
    Mutex::new(std::collections::BTreeMap::new());
/// Its lists (`storage.list.*`, D-271), for the run.
static ITEMS: Mutex<Option<core::items::Items>> = Mutex::new(None);
/// How far the screen is scrolled, in dp (`scroll:<dp>`, D-198; a navigation's `scroll_to`).
static SCREEN_SCROLL: Mutex<(f32, f32)> = Mutex::new((0.0, 0.0));

impl Platform for Mac {
    fn scroll(&self) -> (f32, f32) {
        *SCREEN_SCROLL.lock().unwrap()
    }
    fn scroll_to(&self, x: f32, y: f32) {
        *SCREEN_SCROLL.lock().unwrap() = (x, y);
    }
    fn wake(&self) {
        let _ = self.wake.lock().map(|wake| wake.send(()));
    }
    fn apply(&self, ops: &[u8]) {
        if SHOW_OPS.load(Ordering::Relaxed) {
            for line in core::native::describe(ops) {
                println!("  op {line}");
            }
        }
    }
    fn call(&self, name: &str, arg: &str, _origin: &str) -> bool {
        println!("  call {name} {arg}");
        // rocx's own (`rocx:focus`) are rocx-native's, as on Android, whose shell has no handler for
        // them: answered as taken here, they would never reach calls.rs.
        !name.starts_with("rocx:")
    }
    /// The system's languages (D-164): `ROCX_LANGUAGES` (`pl-PL,en`), none if it isn't set.
    fn languages(&self) -> Vec<String> {
        std::env::var("ROCX_LANGUAGES")
            .map(|tags| {
                tags.split(',')
                    .map(str::trim)
                    .filter(|tag| !tag.is_empty())
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default()
    }
    /// Browser.ask!'s native halves (D-159), as a phone's: packages/device's `storage.get`,
    /// `storage.set` and `storage.remove`, kept in memory for the run (`LOCAL`).
    fn ask(&self, name: &str, arg: &str, _origin: &str) -> Option<String> {
        println!("  ask {name} {arg}");
        let arg = core::json::parse(arg)?;
        let field = |name: &str| {
            arg.get(name).and_then(|value| value.as_str()).unwrap_or_default().to_string()
        };
        if name.starts_with("storage.list.") {
            let mut items = ITEMS.lock().unwrap();
            let items = items.get_or_insert_with(|| core::items::Items::in_memory().unwrap());
            return items.ask(name, &arg);
        }
        let mut local = LOCAL.lock().unwrap();
        match name {
            "storage.get" => {
                let mut answer = String::new();
                core::json::quote(
                    local.get(&field("key")).map(String::as_str).unwrap_or_default(),
                    &mut answer,
                );
                Some(answer)
            }
            "storage.set" => {
                local.insert(field("key"), field("value"));
                Some("true".into())
            }
            "storage.remove" => {
                local.remove(&field("key"));
                Some("true".into())
            }
            _ => None,
        }
    }
    fn pick(&self, view: u64, accept: &str, multiple: bool) -> bool {
        println!("  pick #{view} (accept {accept:?}{})", if multiple { ", several" } else { "" });
        true
    }
    fn focus(&self, views: &[u64]) -> bool {
        println!("  focus #{}", views.first().copied().unwrap_or(0));
        true
    }
    fn reveal(&self, views: &[u64]) -> bool {
        println!("  reveal #{}", views.first().copied().unwrap_or(0));
        true
    }
    fn frames(&self) {
        FRAMES.store(true, Ordering::Relaxed);
    }
    fn open(&self, url: &str) -> bool {
        println!("  open {url}");
        true
    }
    fn tab(&self, url: &str) -> bool {
        println!("  tab {url}");
        *TAB.lock().unwrap() = url.to_string();
        true
    }
    fn google(&self, client_id: &str, nonce: &str) -> bool {
        println!("  google sheet for {client_id}");
        *SHEET.lock().unwrap() = format!("{client_id}\n{nonce}");
        true
    }
    fn log(&self, level: Level, text: &str) {
        if level == Level::Warn {
            WARNINGS.lock().unwrap().push(text.to_string());
        }
        eprintln!("[{level:?}] {text}");
    }
}

fn settle(woken: &Receiver<()>, ms: u64) {
    let until = Instant::now() + Duration::from_millis(ms);
    loop {
        let left = until.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return;
        }
        if woken.recv_timeout(left).is_ok() {
            core::pump();
        }
    }
}

fn find(kind: &str, text: Option<&str>) -> Option<u64> {
    let mut views: Vec<(u64, std::rc::Rc<core::native::View>)> =
        core::native::shown_views().into_iter().collect();
    views.sort_by_key(|(id, _)| *id);
    views
        .into_iter()
        .find(|(_, view)| {
            view.kind == kind
                && text.is_none_or(|text| view.props.get("text").map(String::as_str) == Some(text))
        })
        .map(|(id, _)| id)
}

/// The text a view shows, its children's too.
fn said(
    views: &std::collections::HashMap<u64, std::rc::Rc<core::native::View>>,
    id: u64,
) -> String {
    let Some(view) = views.get(&id) else { return String::new() };
    let mut out = view.props.get("text").cloned().unwrap_or_default();
    for child in &view.children {
        let more = said(views, *child);
        if !more.is_empty() {
            if !out.is_empty() {
                out.push(' ');
            }
            out.push_str(&more);
        }
    }
    out
}

/// The tappable view (a button, a link, one with a click handler) that says `text`.
fn tappable(text: &str) -> Option<u64> {
    let views = core::native::shown_views();
    let mut ids: Vec<&u64> = views.keys().collect();
    ids.sort();
    ids.into_iter().copied().find(|id| {
        views[id].props.get("click").is_some_and(|click| click == "true")
            && said(&views, *id).trim() == text
    })
}

fn main() {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let mut origin = "http://127.0.0.1:8080".to_string();
    if let Some(at) = args.iter().position(|arg| arg == "--origin") {
        origin = args.get(at + 1).cloned().unwrap_or(origin);
        args.drain(at..(at + 2).min(args.len()));
    }
    let mut app = String::new();
    if let Some(at) = args.iter().position(|arg| arg == "--app") {
        app = args.get(at + 1).cloned().unwrap_or_default();
        args.drain(at..(at + 2).min(args.len()));
    }
    let mut path = "/".to_string();
    if let Some(at) = args.iter().position(|arg| arg == "--path") {
        path = args.get(at + 1).cloned().unwrap_or(path);
        args.drain(at..(at + 2).min(args.len()));
    }
    if let Some(at) = args.iter().position(|arg| arg == "--files") {
        if let Some(dir) = args.get(at + 1) {
            core::files(dir);
        }
        args.drain(at..(at + 2).min(args.len()));
    }
    if let Some(at) = args.iter().position(|arg| arg == "--trust") {
        let file = args.get(at + 1).cloned().unwrap_or_default();
        match std::fs::read(&file)
            .map_err(|why| why.to_string())
            .and_then(|pem| core::tls::trust(&pem))
        {
            Ok(count) => println!(
                "  trusting {count} certificate authorit{} of {file}",
                if count == 1 { "y" } else { "ies" }
            ),
            Err(why) => println!("  --trust {file}: {why}"),
        }
        args.drain(at..(at + 2).min(args.len()));
    }
    let mut handoff = String::new();
    if let Some(at) = args.iter().position(|arg| arg == "--handoff") {
        handoff = args.get(at + 1).cloned().unwrap_or_default();
        args.drain(at..(at + 2).min(args.len()));
    }
    let mut back = String::new();
    if let Some(at) = args.iter().position(|arg| arg == "--back") {
        back = args.get(at + 1).cloned().unwrap_or_default();
        args.drain(at..(at + 2).min(args.len()));
    }
    let interactive = match args.iter().position(|arg| arg == "--stdin") {
        Some(at) => {
            args.remove(at);
            true
        }
        None => false,
    };
    core::ask("handoff", &format!("{handoff}\n{back}"));
    if let Some(at) = args.iter().position(|arg| arg == "--google") {
        core::ask("google", args.get(at + 1).map(String::as_str).unwrap_or(""));
        args.drain(at..(at + 2).min(args.len()));
    }
    let (sender, woken) = channel();
    let started = Instant::now();
    let module = || std::fs::read(&app).map_err(|why| format!("--app {app}: {why}"));
    if let Err(why) =
        core::start(Box::new(Mac { wake: Mutex::new(sender) }), module, &origin, &path)
    {
        eprintln!("{why}");
        std::process::exit(1);
    }
    println!("mounted in {:.1} ms", started.elapsed().as_secs_f64() * 1000.0);
    let more =
        interactive.then(|| std::io::stdin().lines().map_while(Result::ok)).into_iter().flatten();
    for step in args.into_iter().chain(more) {
        let (name, value) = step.split_once(':').unwrap_or((step.as_str(), ""));
        match name {
            "show" => print!("{}", core::native::outline()),
            "dom" => println!("<<dom {}", document::json()),
            "fire" => document::fire(value),
            "quit" => break,
            "ops" => SHOW_OPS.store(true, Ordering::Relaxed),
            "wait" => settle(&woken, value.parse().unwrap_or(1000)),
            "tap" => match tappable(value) {
                Some(id) => {
                    println!("tap {value:?} (#{id})");
                    core::event(id, "click", "");
                }
                None => println!("no button says {value:?}"),
            },
            // A finger on the first view that hears a pointer (or the `n`th, from 0):
            // `touch:down,<x>,<y>[,<n>]`, dp from its corner (`move`, `up`, `cancel` too).
            "touch" => {
                let mut parts = value.split(',');
                let (what, x, y) = (
                    parts.next().unwrap_or(""),
                    parts.next().unwrap_or("0"),
                    parts.next().unwrap_or("0"),
                );
                let nth = parts.next().and_then(|n| n.parse().ok()).unwrap_or(0);
                let mut views: Vec<u64> = core::native::shown_views()
                    .into_iter()
                    .filter(|(_, view)| view.props.contains_key("pointer"))
                    .map(|(id, _)| id)
                    .collect();
                views.sort_unstable();
                match views.get(nth) {
                    Some(id) => {
                        println!("touch {value} (#{id}, {:?})", core::native::frame_of(*id));
                        core::event(*id, "touch", &format!("{what},{x},{y}"));
                    }
                    None => println!("no view hears a pointer"),
                }
            }
            "type" => match find("input", None) {
                Some(id) => {
                    println!("type {value:?} (#{id})");
                    core::event(id, "input", value);
                }
                None => println!("no field"),
            },
            "width" => {
                let width: f32 = value.parse().unwrap_or(412.0);
                core::viewport(width, 915.0);
            }
            "boxes" => print!("{}", core::native::boxes()),
            // The screen scrolled to `<dp>` from its top (D-198), as a phone's shell tells it.
            "scroll" => {
                let top: f32 = value.parse().unwrap_or(0.0);
                *SCREEN_SCROLL.lock().unwrap() = (0.0, top);
                println!("scroll {top}");
                core::event(0, "screen:scroll", "");
            }
            // The screen rendered again `n` times, nothing changed: what a flush's projection,
            // diff and layout cost.
            "bench" => {
                let n: u32 = value.parse().unwrap_or(50);
                let started = Instant::now();
                for _ in 0..n {
                    core::native::invalidate();
                    core::pump();
                }
                println!(
                    "{n} renders: {:.2} ms each",
                    started.elapsed().as_secs_f64() * 1000.0 / n as f64
                );
            }
            "time" => println!("laid out in {:.2} ms", core::native::last_layout_ms()),
            // D-142: frames of the display, 16 ms apart, on the runner's clock.
            "tick" => {
                let ms: f64 = value.parse().unwrap_or(1000.0);
                let mut clock = CLOCK.lock().unwrap();
                let until = *clock + ms;
                let mut frames = 0;
                while *clock < until {
                    *clock += 16.0;
                    frames += 1;
                    if !core::tick(*clock) {
                        break;
                    }
                }
                println!(
                    "{frames} frames ({:.0} ms on), {}",
                    *clock,
                    if core::native::moving() { "still moving" } else { "nothing moves" }
                );
            }
            // A view focused, as a keyboard's Tab focuses it (D-142).
            "focus" => {
                let id: u64 = value.parse().unwrap_or(0);
                println!("focus #{id}");
                core::event(id, "focus", "");
            }
            "moving" => println!(
                "{}",
                if core::native::moving()
                    || FRAMES.load(Ordering::Relaxed) && core::native::moving()
                {
                    "moving"
                } else {
                    "still"
                }
            ),
            "key" => {
                // `Mod+K`: the key last, the modifier keys before it (Mod is Ctrl on a phone).
                let mut parts: Vec<&str> = value.split('+').collect();
                let key = if value.ends_with('+') && value.len() > 1 {
                    "+"
                } else {
                    parts.pop().unwrap_or("")
                };
                let held = |name: &str| {
                    parts.iter().any(|part| *part == name || (name == "Ctrl" && *part == "Mod"))
                };
                let flags: String =
                    [held("Shift"), held("Ctrl"), held("Alt"), held("Meta"), held("Ctrl")]
                        .iter()
                        .map(|on| if *on { '1' } else { '0' })
                        .collect();
                let typed = if key.len() == 1 && !held("Shift") {
                    key.to_lowercase()
                } else {
                    key.to_string()
                };
                let code = match key {
                    single
                        if single.len() == 1 && single.chars().all(|c| c.is_ascii_alphabetic()) =>
                    {
                        format!("Key{}", single.to_uppercase())
                    }
                    single if single.len() == 1 && single.chars().all(|c| c.is_ascii_digit()) => {
                        format!("Digit{single}")
                    }
                    "/" => "Slash".into(),
                    other => other.to_string(),
                };
                let value = format!("{flags}{typed}\t{code}");
                let taken = core::key(0, "keydown", &value);
                core::key(0, "keyup", &value);
                println!("key {key:?}{}", if taken { ": taken" } else { "" });
            }
            // A view by its id (`show` prints them): `at:<id>` taps it, `at:<id>=<text>` types into it.
            "at" => {
                let (id, text) = value
                    .split_once('=')
                    .map(|(id, text)| (id, Some(text)))
                    .unwrap_or((value, None));
                let id: u64 = id.trim_start_matches('#').parse().unwrap_or(0);
                match text {
                    Some(text) => {
                        println!("type {text:?} (#{id})");
                        core::event(id, "input", text);
                    }
                    None => {
                        // A checkbox's view says whether it is checked now, as Android's does.
                        let checkbox = core::native::shown_views()
                            .get(&id)
                            .filter(|view| matches!(view.kind, "checkbox" | "radio"))
                            .map(|view| {
                                view.props.get("checked").map(String::as_str) != Some("true")
                            });
                        match checkbox {
                            Some(now) => {
                                println!("check #{id}: {now}");
                                core::event(id, "click", &now.to_string());
                                core::event(id, "change", &now.to_string());
                            }
                            None => {
                                println!("tap #{id}");
                                core::event(id, "click", "");
                            }
                        }
                    }
                }
            }
            // The first multi-line field: `textarea:<text>` types into it.
            "textarea" => match find("textarea", None) {
                Some(id) => {
                    println!("type {value:?} into the text area (#{id})");
                    core::event(id, "input", value);
                }
                None => println!("no text area"),
            },
            // `check:<text>`: the checkbox (or radio) beside the text that has it, toggled.
            "check" => {
                let views = core::native::shown_views();
                let mut found = None;
                let mut parents: Vec<&u64> = views.keys().collect();
                parents.sort();
                'look: for parent in parents {
                    let children = &views[parent].children;
                    for pair in children.windows(2) {
                        let (Some(first), Some(second)) =
                            (views.get(&pair[0]), views.get(&pair[1]))
                        else {
                            continue;
                        };
                        if matches!(first.kind, "checkbox" | "radio")
                            && second.props.get("text").is_some_and(|text| text.contains(value))
                        {
                            found = Some((
                                pair[0],
                                first.props.get("checked").map(String::as_str) != Some("true"),
                            ));
                            break 'look;
                        }
                    }
                }
                match found {
                    Some((id, now)) => {
                        println!("check {value:?} (#{id}): {now}");
                        core::event(id, "click", &now.to_string());
                        core::event(id, "change", &now.to_string());
                    }
                    None => println!("no checkbox beside {value:?}"),
                }
            }
            // D-139: what a phone's own controls send. `choose:<id>=<value>` (a select's choice, or a
            // date field's), `pick:<id>=<path>[,<path>…]` (files from the system's picker).
            "choose" => {
                let (id, chosen) = value.split_once('=').unwrap_or((value, ""));
                let id: u64 = id.trim_start_matches('#').parse().unwrap_or(0);
                println!("choose {chosen:?} (#{id})");
                core::event(id, "input", chosen);
                core::event(id, "change", chosen);
            }
            "pick" => {
                let (id, paths) = value.split_once('=').unwrap_or((value, ""));
                let id: u64 = id.trim_start_matches('#').parse().unwrap_or(0);
                let files: Vec<String> = paths
                    .split(',')
                    .filter(|path| !path.is_empty())
                    .map(|path| {
                        let name = path.rsplit('/').next().unwrap_or(path);
                        let size = std::fs::metadata(path).map(|meta| meta.len()).unwrap_or(0);
                        let kind = match name.rsplit('.').next().unwrap_or("").to_ascii_lowercase().as_str() {
                            "jpg" | "jpeg" => "image/jpeg",
                            "png" => "image/png",
                            "webp" => "image/webp",
                            "mp4" => "video/mp4",
                            "mov" => "video/quicktime",
                            _ => "application/octet-stream",
                        };
                        format!("{{\"name\":\"{name}\",\"type\":\"{kind}\",\"size\":{size},\"path\":\"{path}\"}}")
                    })
                    .collect();
                println!("pick {} file(s) (#{id})", files.len());
                core::event(id, "files", &format!("[{}]", files.join(",")));
            }
            "enter" => match find("input", None) {
                Some(id) => {
                    println!("enter (#{id})");
                    core::event(id, "keydown", "Enter");
                }
                None => println!("no field"),
            },
            "link" => match core::nav::link_with_text(value) {
                Some(id) => {
                    println!("link {value:?} (#{id})");
                    core::event(id, "click", "");
                }
                None => println!("no link says {value:?}"),
            },
            "nav" => {
                println!("navigate {value:?}");
                core::nav::navigate(
                    value,
                    core::nav::Options { scroll: true, ..Default::default() },
                );
                core::pump();
            }
            "back" => println!(
                "back: {}",
                if core::back() { "went back" } else { "at the first entry: the app closes" }
            ),
            // D-144: the tab's URL for a script to play it, and the app sent back by it.
            "tab-to" => {
                let _ = std::fs::write(value, TAB.lock().unwrap().as_str());
                println!("tab written to {value}");
            }
            "return" | "return-from" => {
                let uri = if name == "return" {
                    value.to_string()
                } else {
                    let until = Instant::now() + Duration::from_secs(60);
                    loop {
                        if let Ok(text) = std::fs::read_to_string(value)
                            && !text.trim().is_empty()
                        {
                            break text.trim().to_string();
                        }
                        if Instant::now() > until {
                            break String::new();
                        }
                        settle(&woken, 100);
                    }
                };
                let ours = core::ask("returned", &uri) == "1";
                println!(
                    "returned {}: {}",
                    uri.split('?').next().unwrap_or(""),
                    if ours { "the app's" } else { "not the app's" }
                );
            }
            // D-150: Google's sheet, played by the runner (or a script, by files).
            "google-to" => {
                let _ = std::fs::write(value, SHEET.lock().unwrap().as_str());
                println!("google sheet written to {value}");
            }
            "google" | "google-from" => {
                let token = if name == "google" {
                    value.to_string()
                } else {
                    let until = Instant::now() + Duration::from_secs(60);
                    loop {
                        if let Ok(text) = std::fs::read_to_string(value)
                            && !text.trim().is_empty()
                        {
                            break text.trim().to_string();
                        }
                        if Instant::now() > until {
                            break String::new();
                        }
                        settle(&woken, 100);
                    }
                };
                let waited = core::ask("google-signed", &format!("token\n{token}")) == "1";
                println!(
                    "google gave a token: {}",
                    if waited { "posted" } else { "no sign-in waited for it" }
                );
            }
            "google-cancel" => println!(
                "google sheet closed: {}",
                if core::ask("google-signed", "cancel\n") == "1" {
                    "the app stays"
                } else {
                    "no sign-in waited"
                }
            ),
            "google-fail" => println!(
                "google sheet failed: {}",
                if core::ask("google-signed", &format!("failed\n{value}")) == "1" {
                    "a tab instead"
                } else {
                    "no sign-in waited"
                }
            ),
            "where" => println!("{}", core::nav::describe()),
            "cookies" => {
                for cookie in core::cookies::JAR
                    .lock()
                    .unwrap()
                    .as_ref()
                    .map(|jar| jar.cookies().to_vec())
                    .unwrap_or_default()
                {
                    println!(
                        "cookie {}={} (domain {}, path {}, expires {:?})",
                        cookie.name,
                        cookie.value.chars().take(12).collect::<String>(),
                        cookie.domain,
                        cookie.path,
                        cookie.expires
                    );
                }
            }
            "css" => {
                for warning in
                    WARNINGS.lock().unwrap().iter().filter(|warning| warning.contains("CSS"))
                {
                    println!("{warning}");
                }
            }
            other => println!("unknown step {other}"),
        }
        settle(&woken, 0);
        if interactive {
            println!("<<done>>");
        }
    }
    println!("live allocations: {}", core::roc::live_allocations());
    let (kept, made) = core::roc::memory_notes();
    println!("notes kept: {kept} (of {made} allocations made)");
}
