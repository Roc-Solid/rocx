//! Components, rendered on the server with the one engine (D-158): a page of them
//! (`render_page`) as the document the browser hydrates, by rocx-engine in its server mode
//! (engine/src/server.rs). The engine runs the page's box as its
//! root, each hole once with nothing tracked or waiting, and writes the HTML; this hands it what is
//! the server's:
//!
//! - **Roc** (`HOOKS`, given once at the start): the server's allocator, its guarded call
//!   (`roc::run_kept`: what a computation makes, a failed one's too, joins the page's list, freed when
//!   the page is let go of), its failure and crash (back to the call's guard, told apart by the
//!   caller as before), and the preemption flag every function Roc calls sets (D-057).
//! - **A platform per render** (`Server`): a read of one of the app's endpoints answered at once, in
//!   the process (`in_process`: the app's `respond!`, as for the browser's request, its middleware's
//!   redirect handed back for the page), a photo's copies (D-125), log lines on the server's log.
//! - **The engine's state** while the request pauses (its coroutine waits): taken out with the rest
//!   of the call's thread-locals and put back when it resumes (`hosted::Stashed`).
//!
//! The server's own hosted functions that touch a render are here too: `fetch!` (a page's read, or
//! a handler's call of the app's own endpoint, D-103) and `<Navigate>`'s redirect.

use crate::abi::RocStr;
use crate::hosted::{self, Asked};
use crate::roc::{self, Crash};
use bytes::Bytes;
use rocx_engine::platform::Read;
use rocx_engine::roc::{Abort, Hooks};
use rocx_engine::server::{self as engine_server, Around, Chunks};
use rocx_engine::{Level, Platform, Request};
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};

pub use rocx_engine::server::Redirect;

/// What rendering a page comes to: the document, or the redirect a call it made was answered with.
pub enum Rendered {
    Page(String),
    Redirect(Redirect),
}

/// The server's Roc, for the engine (`rocx_engine::roc::set_hooks`, at the start).
pub static HOOKS: Hooks = Hooks {
    host: engine_host,
    run: engine_run,
    fail: engine_fail,
    crash: engine_crash,
    enter: crate::preempt::enter_host,
    leave: crate::preempt::restore,
};

/// The server's allocator, as the glue's helpers in the engine take it: the same struct, generated
/// from the same `Host` by the same glue (each crate has its own copy of the type).
fn engine_host() -> rocx_engine::abi::RocHost {
    // SAFETY: the two are one `#[repr(C)]` struct, generated twice from the same `Host`: the same
    // fields, of the same types, in the same places (checked as the server builds, below).
    unsafe { std::mem::transmute::<crate::abi::RocHost, rocx_engine::abi::RocHost>(roc::host()) }
}

// The transmute above holds only while the two copies have one layout: the same size, alignment
// and fields in the same places, or the server doesn't build (a glue that changed one copy alone).
const _: () = {
    use std::mem::{align_of, offset_of, size_of};
    type Server = crate::abi::RocHost;
    type Engine = rocx_engine::abi::RocHost;
    assert!(
        size_of::<Server>() == size_of::<Engine>(),
        "RocHost: the server's and the engine's sizes differ"
    );
    assert!(
        align_of::<Server>() == align_of::<Engine>(),
        "RocHost: the server's and the engine's alignments differ"
    );
    assert!(
        offset_of!(Server, env) == offset_of!(Engine, env)
            && offset_of!(Server, roc_alloc) == offset_of!(Engine, roc_alloc)
            && offset_of!(Server, roc_dealloc) == offset_of!(Engine, roc_dealloc)
            && offset_of!(Server, roc_realloc) == offset_of!(Engine, roc_realloc)
            && offset_of!(Server, roc_dbg) == offset_of!(Engine, roc_dbg)
            && offset_of!(Server, roc_expect_failed) == offset_of!(Engine, roc_expect_failed)
            && offset_of!(Server, roc_crashed) == offset_of!(Engine, roc_crashed),
        "RocHost: the server's and the engine's fields are in different places"
    );
};

/// A computation the engine runs: its answer, or why it ended (a failure a hosted function or a
/// read ended it with, `roc::fail`; else Roc crashed).
fn engine_run(callable: rocx_engine::abi::RocErasedCallable) -> Result<String, Abort> {
    let ran = roc::run_kept(callable);
    let failure = roc::take_failure();
    match ran {
        Ok(json) => Ok(json),
        Err(Crash(crashed)) => Err(match failure {
            Some(why) => Abort::Failed(why, None),
            None => Abort::Crash(crashed),
        }),
    }
}

fn engine_fail(why: String) -> ! {
    roc::fail(why)
}

fn engine_crash(why: String) -> ! {
    roc::crash_outward(why)
}

/// A page of components, rendered for the request the call answers (`hosted::asked`): the document,
/// `<!doctype html>` first (unless the page's markup begins with it), the answers its reads got and
/// the script that starts the browser's side just before `</body>`. The engine runs its box as the
/// root (inside `Page::rendering`, so what its computations make joins the page's list), writes the
/// document, and lets go of what it kept; then the page is let go of, everything it made freed. A
/// crash, or a failure no `<Errored>` catches, is the render's. A read that its middleware answered
/// with a redirect makes the page that redirect, as SolidStart answers a redirect thrown while it
/// renders.
pub fn render_page(page: roc::Page) -> Result<Rendered, Crash> {
    let here = hosted::asked().map(|asked| asked.target).unwrap_or_default();
    let scripts = crate::files::script_tags();
    let around = Around {
        scripts: &scripts,
        version: crate::http::version(),
        chunks: crate::http::chunks(),
    };
    let platform: Rc<dyn Platform> = Rc::new(Server);
    let done =
        page.rendering(|| engine_server::render(platform, here, roc::page_box(&page), &around));
    if let Ok(done) = &done
        && !done.refused.is_empty()
    {
        let path = hosted::asked().map(|asked| asked.target).unwrap_or_default();
        crate::logging::warn(
            "rocx server: markup named what a page can't have, which wasn't written",
            &[("path", path.into()), ("names", done.refused.join(", ").into())],
        );
    }
    if let Ok(done) = &done
        && let Some(number) = done.number
    {
        say_unlisted(number);
    }
    roc::drop_page(page);
    match done {
        Err(why) => Err(Crash(why)),
        Ok(done) => Ok(match done.page {
            Ok(document) => Rendered::Page(document),
            Err(redirect) => Rendered::Redirect(redirect),
        }),
    }
}

/// A page whose number the wasm's manifest has no line for (D-226, D-253), said once on the
/// server's log: its bootstrap names no chunks (`data-chunks=""`), so its browser has none of the
/// page's own code, and a call into it traps. Only a server and static files of different builds
/// come to it (a manifest of another app, or of the same app before pages were added).
fn say_unlisted(number: u32) {
    static SAID: AtomicBool = AtomicBool::new(false);
    let Chunks::Manifest(lines) = crate::http::chunks() else { return };
    if number as usize >= lines.len() && !SAID.swap(true, Ordering::Relaxed) {
        let path = hosted::asked().map(|asked| asked.target).unwrap_or_default();
        crate::logging::warn(
            "rocx server: the wasm's manifest (rocx/pages.txt) has no line for this page's number, so its document names none of its chunks: the server and its static files are from different builds",
            &[("path", path.into()), ("page", number.into()), ("lines", lines.len().into())],
        );
    }
}

/// The engine's platform for a server's render.
struct Server;

impl Platform for Server {
    fn epoch_ms(&self) -> u64 {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|since| since.as_millis() as u64)
            .unwrap_or(0)
    }
    fn now(&self) -> f64 {
        0.0
    }
    fn random(&self) -> u64 {
        0
    }
    fn log(&self, level: Level, text: &str) {
        match level {
            Level::Error => crate::logging::error(text, &[]),
            Level::Warn => crate::logging::warn(text, &[]),
            Level::Info => crate::logging::info(text, &[]),
            _ => crate::logging::debug(text, &[]),
        }
    }
    // Nothing is sent, streamed or timed while a page renders: reads are answered at once (`read`).
    fn request(&self, _request: Request) {}
    fn stream(&self, _id: u64, _url: &str, _headers: &[(String, String)]) {}
    fn stop_stream(&self, _id: u64) {}
    fn timer(&self, _id: u64, _ms: u64, _repeat: bool) {}
    fn clear_timer(&self, _id: u64) {}

    fn read(&self, url: &str) -> Result<Read, String> {
        let label = format!("GET {url}");
        let (answer, redirect) = in_process(&label, "GET", url, "application/json", None, &[])?;
        Ok(Read {
            status: answer.status,
            text: answer.text,
            redirect: redirect.map(|redirect| (redirect.status, redirect.headers)),
        })
    }

    fn enhanced(&self, said: &[(String, String)]) -> Vec<String> {
        enhanced_attributes(said)
    }
}

// ---- Requests answered in the process ----

/// What a request the server answered in-process came to: its status and its body, as text.
struct InProcess {
    status: u16,
    text: String,
}

/// The answer the app's `respond!` gives `method target` with `body`, as the browser's request: the
/// request the running call answers made into it (its headers, cookies among them, but not its
/// conditions or range; `origin` this host; `accept` as given, and `content_type` if it sends one).
/// A page's render is let go of meanwhile (`engine_server::fetch` takes the engine out): the request
/// is one of its own. A redirect (its middleware sending the visitor elsewhere) is answered beside
/// it, for the page to answer with (the first such). A crash is a 500 (why, under --dev), logged.
/// `label` names the request in what goes wrong: an answer that is a stream, a page or a body from
/// elsewhere isn't one to read.
fn in_process(
    label: &str,
    method: &str,
    target: &str,
    accept: &str,
    content_type: Option<&str>,
    body: &[u8],
) -> Result<(InProcess, Option<Redirect>), String> {
    let Some(page) = hosted::asked() else {
        return Err(format!("{label} is asked while the server answers no request"));
    };
    let mut headers: Vec<String> = page
        .headers
        .lines()
        .filter(|line| {
            let header = line
                .split_once(':')
                .map_or(*line, |(header, _)| header)
                .trim()
                .to_ascii_lowercase();
            // Its own: what it accepts and sends. The page's conditions and range are the page's,
            // not its data's (a 304 or a 206 isn't an answer to read), and so is the browser's
            // question whether the page's path is a page (`x-rocx-page`, D-226): a read of an
            // endpoint is no question, and would be answered as one (204, nothing).
            !matches!(
                header.as_str(),
                "accept"
                    | "x-rocx-page"
                    | "content-type"
                    | "content-length"
                    | "transfer-encoding"
                    | "origin"
                    | "range"
                    | "if-range"
                    | "if-none-match"
                    | "if-modified-since"
                    | "if-match"
                    | "if-unmodified-since"
            )
        })
        .map(str::to_string)
        .collect();
    let host = page.headers.lines().find_map(|line| {
        line.split_once(": ")
            .filter(|(header, _)| header.eq_ignore_ascii_case("host"))
            .map(|(_, value)| value.to_string())
    });
    if let Some(host) = host {
        headers.push(format!("origin: http://{host}"));
    }
    headers.push(format!("accept: {accept}"));
    if let Some(content_type) = content_type {
        headers.push(format!("content-type: {content_type}"));
    }
    let asked = Asked::new(
        method,
        target.to_string(),
        headers.join("\n"),
        Bytes::copy_from_slice(body),
        page.peer.clone(),
        page.dev,
    );
    let answered = hosted::call_asking(asked.clone(), || roc::respond(&asked));
    match answered {
        Ok(answer) => {
            // Its middleware sent the visitor elsewhere: the page goes there too.
            let mut redirect = None;
            if (300..400).contains(&answer.status) {
                let kept: Vec<&str> = answer
                    .headers
                    .lines()
                    .filter(|line| {
                        line.split_once(':').is_some_and(|(header, _)| {
                            matches!(
                                header.trim().to_ascii_lowercase().as_str(),
                                "location" | "set-cookie"
                            )
                        })
                    })
                    .collect();
                if kept.iter().any(|line| line.to_ascii_lowercase().starts_with("location")) {
                    redirect = Some(Redirect { status: answer.status, headers: kept.join("\n") });
                }
            }
            let (streams, page, forwards) =
                (answer.feed.is_some(), answer.page.is_some(), answer.forward.is_some());
            if let Some(feed) = answer.feed {
                roc::drop_feed(feed);
            }
            if let Some(page) = answer.page {
                roc::drop_page(page);
            }
            let text = match answer.bytes {
                Some(bytes) => String::from_utf8_lossy(&bytes).into_owned(),
                None => answer.body,
            };
            match answer.status {
                200 if streams => {
                    Err(format!("{label} answered with a stream of events, not an answer"))
                }
                200 if page => Err(format!("{label} answered with a page, not an answer")),
                200 if forwards => {
                    Err(format!("{label} answered with a body from elsewhere, not an answer"))
                }
                status => Ok((InProcess { status, text }, redirect)),
            }
        }
        Err(Crash(crashed)) => {
            crate::logging::error(
                "rocx server: Roc crashed",
                &[
                    ("method", method.into()),
                    ("target", target.into()),
                    ("in_process", true.into()),
                    ("error", crashed.as_str().into()),
                ],
            );
            Ok((
                InProcess {
                    status: 500,
                    text: if page.dev {
                        format!("Roc crashed: {crashed}")
                    } else {
                        "Something went wrong.".into()
                    },
                },
                None,
            ))
        }
    }
}

fn taken(text: RocStr) -> String {
    let copy = text.as_str().to_owned();
    // SAFETY: Roc's ABI (roc.rs): the hosted function owns this Str's reference, let go of once.
    unsafe { text.decref(&roc::host()) };
    copy
}

fn given(text: &str) -> RocStr {
    RocStr::from_str(text, &roc::host())
}

/// A component's request, or a handler's. While the server renders a page (the engine is current),
/// the engine answers it (`engine_server::fetch`: a GET of one of the app's own endpoints, in the
/// process, noted for the page; anything else fails). Outside a render, a request to one of the
/// app's own paths from the code answering a request (`Endpoint.send!` in a handler: an MCP tool's
/// call of an endpoint) is answered in-process too, by its route, behind its middleware, with the
/// method, body and `content-type` it was sent with (D-103); nothing is noted. Any other is a
/// handler's, sent from the browser.
#[unsafe(no_mangle)]
pub extern "C" fn roc_fetch(method: RocStr, url: RocStr, headers: RocStr, body: RocStr) -> RocStr {
    let _host = crate::preempt::host();
    let (method, url) = (taken(method), taken(url));
    let (headers, body) = (taken(headers), taken(body));
    if rocx_engine::engine::started() {
        drop((headers, body));
        let answered = engine_server::fetch(&method, &url);
        drop((method, url));
        return match answered {
            Ok(json) => given(&json),
            Err(message) => roc::fail(message),
        };
    }
    let own = url.starts_with('/') && !url.starts_with("//");
    if !own {
        drop((headers, body));
        let message = format!(
            "{method} {url} is sent from the browser (a handler's); the server renders without it"
        );
        drop((method, url));
        roc::fail(message)
    }
    let named = |wanted: &str| {
        headers.lines().find_map(|line| {
            line.split_once(':')
                .filter(|(name, _)| name.trim().eq_ignore_ascii_case(wanted))
                .map(|(_, value)| value.trim().to_string())
        })
    };
    let accept = named("accept").unwrap_or_else(|| "application/json".into());
    let content_type = named("content-type");
    let label = format!("{method} {url}");
    let answered =
        in_process(&label, &method, &url, &accept, content_type.as_deref(), body.as_bytes());
    drop((method, url, headers, body));
    match answered {
        Ok((InProcess { status, text }, _)) => given(&format!(
            "{{\"status\":{status},\"body\":{}}}",
            serde_json::to_string(&text).unwrap_or_else(|_| "\"\"".into())
        )),
        Err(message) => roc::fail(message),
    }
}

/// A `<Navigate href>` rendered (D-040): the page answers with a 303 to `href` instead, as a
/// redirect a read met while it rendered does (the first one the render met).
#[unsafe(no_mangle)]
pub extern "C" fn roc_redirect_page(href: RocStr) {
    let _host = crate::preempt::host();
    engine_server::redirect_page(taken(href));
}

// ---- Photos' copies (D-125) ----

/// What an `<img enhanced:src>` gets besides what is written, once its photo's copies are made
/// (else nothing: the page shows its `src`, and the copies are being made): their `srcset`; `sizes`,
/// unless written (the window's width, at most the written `width` in pixels); and the photo's
/// `width` and `height`, or the one not written, in its shape, so the page keeps its room.
fn enhanced_attributes(said: &[(String, String)]) -> Vec<String> {
    #[cfg(feature = "images")]
    {
        let written = |name: &str| said.iter().find(|(n, _)| n == name).map(|(_, v)| v.as_str());
        let Some(src) = written("src") else { return Vec::new() };
        // A static build's page waits for its photos, on a blocking thread, the render paused: a
        // route's photo is asked of the server, which needs a Roc thread to answer it.
        let found = if crate::images::waits() {
            let src = src.to_string();
            crate::hosted::wait(async move {
                tokio::task::spawn_blocking(move || Ok(crate::images::wait(&src)))
                    .await
                    .unwrap_or(Ok(None))
            })
            .ok()
            .flatten()
        } else {
            crate::images::lookup(src)
        };
        let Some(ready) = found else { return Vec::new() };
        let number = |name: &str| {
            written(name).and_then(|v| v.trim().parse::<u32>().ok()).filter(|n| *n > 0)
        };
        let mut out = vec![format!("srcset=\"{}\"", rocx_engine::html::escaped(&ready.srcset()))];
        if written("sizes").is_none() {
            out.push(match number("width") {
                Some(width) => format!("sizes=\"(max-width: {width}px) 100vw, {width}px\""),
                None => "sizes=\"100vw\"".to_string(),
            });
        }
        match (written("width"), written("height")) {
            (None, None) => {
                out.push(format!("width=\"{}\"", ready.width));
                out.push(format!("height=\"{}\"", ready.height));
            }
            (Some(_), None) => {
                if let Some(width) = number("width") {
                    out.push(format!(
                        "height=\"{}\"",
                        crate::images::height_at(ready.width, ready.height, width)
                    ));
                }
            }
            (None, Some(_)) => {
                if let Some(height) = number("height") {
                    out.push(format!(
                        "width=\"{}\"",
                        crate::images::height_at(ready.height, ready.width, height)
                    ));
                }
            }
            (Some(_), Some(_)) => {}
        }
        out
    }
    #[cfg(not(feature = "images"))]
    {
        let _ = said;
        Vec::new()
    }
}
