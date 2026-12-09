//! What `rocx dev` tells the pages a server under `--dev` serves (D-240): that a build failed, with
//! its reports, shown over every open page (an overlay, as Vite's), and that the files under the
//! app's `static/` changed, so they load again. Pages hear it on the stream they already hold for
//! reloading (`/__reload`), as server-sent events: `failed` (the reports, kept for a page that
//! connects later, until this server stops: the next good build starts another) and `reload`.
//!
//! rocx dev says it with a POST to `/__rocx/dev/failed` or `/__rocx/dev/reload`, which is taken
//! only from this machine (a loopback peer: `rocx dev --lan` listens on every interface) and only
//! without an `Origin` header, which a browser puts on every POST it makes. So a page (another
//! site's, or one that rebinds a name to 127.0.0.1) can't put words over the app's pages.

use crate::http::Body;
use bytes::Bytes;
use http_body_util::{BodyExt, Full, Limited, StreamBody};
use hyper::body::{Frame, Incoming};
use hyper::header::{CONTENT_TYPE, HeaderValue};
use hyper::{Method, Request, Response, StatusCode};
use std::convert::Infallible;
use std::sync::{Mutex, OnceLock};
use tokio::sync::broadcast;

/// The events on their way to each page's stream.
fn events() -> &'static broadcast::Sender<Bytes> {
    static EVENTS: OnceLock<broadcast::Sender<Bytes>> = OnceLock::new();
    EVENTS.get_or_init(|| broadcast::channel(16).0)
}

/// Whether the server is stopping: each page's stream ends then, so the stop waits for none of them
/// (a stream that never ends would hold it for the whole grace), and the page, its stream ended,
/// connects again to the server that comes next.
fn stopping_now() -> &'static tokio::sync::watch::Sender<bool> {
    static STOPPING: OnceLock<tokio::sync::watch::Sender<bool>> = OnceLock::new();
    STOPPING.get_or_init(|| tokio::sync::watch::channel(false).0)
}

/// The server stops: every page's stream ends.
pub fn stopping() {
    stopping_now().send_replace(true);
}

/// The reports of the build that failed last, for a page that connects after it.
static FAILED: Mutex<Option<String>> = Mutex::new(None);

/// One server-sent event: each line of `data` its own `data:` line.
fn event(name: &str, data: &str) -> Bytes {
    let mut text = format!("event: {name}\n");
    for line in data.split('\n') {
        text.push_str("data: ");
        text.push_str(line.trim_end_matches('\r'));
        text.push('\n');
    }
    text.push('\n');
    Bytes::from(text)
}

/// A page's stream (`/__reload`): the failed build's reports first, if a build has failed since
/// this server started, then each event as it comes. It never ends while the server runs; a page
/// notices the server went when it breaks.
pub fn stream() -> Response<Body> {
    // Subscribed before the failure is read, so one said meanwhile comes at least once.
    let receiver = events().subscribe();
    let first = FAILED
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .as_deref()
        .map(|reports| Ok::<_, Infallible>(Frame::data(event("failed", reports))));
    let stop = stopping_now().subscribe();
    let rest =
        futures_util::stream::unfold((receiver, stop), |(mut receiver, mut stop)| async move {
            loop {
                let got = tokio::select! {
                    got = receiver.recv() => got,
                    _ = stop.wait_for(|stopping| *stopping) => return None,
                };
                match got {
                    Ok(data) => return Some((Ok(Frame::data(data)), (receiver, stop))),
                    Err(broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(broadcast::error::RecvError::Closed) => return None,
                }
            }
        });
    let frames = futures_util::StreamExt::chain(futures_util::stream::iter(first), rest);
    let mut response = Response::new(StreamBody::new(frames).boxed());
    response.headers_mut().insert(CONTENT_TYPE, HeaderValue::from_static("text/event-stream"));
    response
}

/// Whether a request at `/__rocx/dev/<what>` is rocx dev's: a POST from this machine, with no
/// `Origin` (not a browser's).
fn from_rocx_dev(request: &Request<Incoming>, peer: &str) -> bool {
    request.method() == Method::POST
        && matches!(peer, "127.0.0.1" | "::1")
        && !request.headers().contains_key(hyper::header::ORIGIN)
}

/// rocx dev's word (`/__rocx/dev/failed`, its body the reports; `/__rocx/dev/reload`), passed to
/// every page's stream. Anyone else's: 403.
pub async fn told(request: Request<Incoming>, what: &str, peer: &str) -> Response<Body> {
    let answer = |status: StatusCode| {
        let mut response = Response::new(Full::new(Bytes::new()).boxed());
        *response.status_mut() = status;
        response
    };
    if !from_rocx_dev(&request, peer) {
        return answer(StatusCode::FORBIDDEN);
    }
    let said = match what {
        "failed" => {
            let Ok(body) = Limited::new(request.into_body(), 1 << 20).collect().await else {
                return answer(StatusCode::PAYLOAD_TOO_LARGE);
            };
            let reports = String::from_utf8_lossy(&body.to_bytes()).into_owned();
            let said = event("failed", &reports);
            *FAILED.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(reports);
            said
        }
        "reload" => event("reload", ""),
        _ => return answer(StatusCode::NOT_FOUND),
    };
    // No page listening is no failure.
    let _ = events().send(said);
    answer(StatusCode::NO_CONTENT)
}

/// What a page shows when Roc crashed answering it under --dev: the crash, and the reload script,
/// so the page loads again once the fix is built.
pub fn crash_page(crash: &str, reload: &str) -> String {
    let escaped = crash.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;");
    format!(
        "<!doctype html><html><head><meta charset=\"utf-8\"><title>Roc crashed</title></head><body><h1>Roc crashed</h1><pre>{escaped}</pre>{reload}</body></html>"
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_event_has_a_data_line_for_each_line() {
        assert_eq!(
            event("failed", "one\r\ntwo"),
            Bytes::from("event: failed\ndata: one\ndata: two\n\n")
        );
        assert_eq!(event("reload", ""), Bytes::from("event: reload\ndata: \n\n"));
    }

    #[test]
    fn a_crash_page_escapes_the_crash() {
        let page = crash_page("<b>&", "<script></script>");
        assert!(page.contains("<pre>&lt;b&gt;&amp;</pre><script></script></body>"), "{page}");
    }
}
