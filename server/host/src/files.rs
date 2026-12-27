//! Plugins' files (`Plugin.File`, D-050): handed to the host once, as the platform starts
//! (`roc_host_plugin_file`), and served before anything else answers the request, the app's
//! middleware among it, never through Roc. `GET` and `HEAD`, with the file's content type and an
//! ETag of its bytes (304 when the request's `If-None-Match` has it); any other method, 405. One
//! that compresses is compressed as it is handed over, in brotli and gzip at their best, as
//! `rocx build` compresses a release's files, and the copy the request takes best is sent, with a
//! tag of its own (D-245). And their scripts (`roc_host_page_scripts`), which every page the host
//! renders loads (rocx-engine's `server::render`).

use crate::compression::{self, Coding, Effort};
use crate::http::Body;
use crate::logging;
use bytes::Bytes;
use http_body_util::{BodyExt, Full};
use hyper::header::{
    ALLOW, CACHE_CONTROL, CONTENT_ENCODING, CONTENT_LENGTH, CONTENT_TYPE, ETAG, HeaderValue,
    IF_NONE_MATCH,
};
use hyper::{Method, Request, Response, StatusCode};
use std::sync::{LazyLock, RwLock};

/// A file, as the host keeps it.
struct File {
    /// Where it is served: `/rocx/plugins/push/push.js`, `/push-sw.js`.
    url: String,
    content_type: String,
    body: Bytes,
    /// Its bytes' SHA-256, quoted, as `ETag` has it (`tag_of`).
    etag: String,
    /// It compressed, in each coding where that is smaller, best first.
    copies: Vec<Copy>,
}

/// A file compressed in a coding: its bytes, and their tag (`tag_of`, after the coding's name, as
/// a release file's copy has: `"br-…"`).
struct Copy {
    coding: Coding,
    body: Bytes,
    etag: String,
}

/// An ETag of `bytes`: their SHA-256's first 16 bytes in hex, quoted, after `prefix`.
pub fn tag_of(prefix: &str, bytes: &[u8]) -> String {
    tag(prefix, ring::digest::digest(&ring::digest::SHA256, bytes))
}

/// The ETag (`tag_of`) of all that `from` reads, a chunk at a time: a file of any size takes little
/// memory.
pub fn tag_read(prefix: &str, mut from: impl std::io::Read) -> std::io::Result<String> {
    let mut digest = ring::digest::Context::new(&ring::digest::SHA256);
    let mut chunk = vec![0; 64 * 1024];
    loop {
        match from.read(&mut chunk) {
            Ok(0) => return Ok(tag(prefix, digest.finish())),
            Ok(read) => digest.update(&chunk[..read]),
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => {}
            Err(error) => return Err(error),
        }
    }
}

fn tag(prefix: &str, digest: ring::digest::Digest) -> String {
    let hex: String = digest.as_ref().iter().take(16).map(|byte| format!("{byte:02x}")).collect();
    format!("\"{prefix}{hex}\"")
}

/// `body`'s copies in each coding, where it compresses and the copy is smaller (as `rocx build`
/// keeps a release file's), at the encoders' best: they are made once and sent many times. One the
/// encoder fails to make is warned of (the file at `url` goes without it).
fn copies(url: &str, content_type: &str, body: &[u8]) -> Vec<Copy> {
    if !compression::compressible(content_type) {
        return Vec::new();
    }
    Coding::BEST_FIRST
        .into_iter()
        .filter_map(|coding| {
            let compressed = compression::compress(coding, body, Effort::Best)
                .inspect_err(|error| {
                    logging::warn(
                        "rocx server: a plugin's file couldn't be compressed, and is sent as it is",
                        &[
                            ("path", url.into()),
                            ("coding", coding.names()[0].into()),
                            ("error", error.to_string().into()),
                        ],
                    )
                })
                .ok()?;
            (compressed.len() < body.len()).then(|| Copy {
                coding,
                etag: tag_of(&format!("{}-", coding.short()), &compressed),
                body: Bytes::from(compressed),
            })
        })
        .collect()
}

static FILES: LazyLock<RwLock<Vec<File>>> = LazyLock::new(|| RwLock::new(Vec::new()));
static SCRIPTS: LazyLock<RwLock<Vec<String>>> = LazyLock::new(|| RwLock::new(Vec::new()));

/// Keeps a file to serve at `url` (one there already is replaced: the platform hands each once),
/// with its copies (`copies`), made now.
pub fn add(url: String, content_type: String, body: Vec<u8>) {
    let etag = tag_of("", &body);
    let copies = copies(&url, &content_type, &body);
    let mut files = FILES.write().unwrap_or_else(|poisoned| poisoned.into_inner());
    files.retain(|file| file.url != url);
    files.push(File { url, content_type, body: Bytes::from(body), etag, copies });
}

/// The scripts every page loads, by URL, in the plugins' order.
pub fn set_scripts(urls: Vec<String>) {
    *SCRIPTS.write().unwrap_or_else(|poisoned| poisoned.into_inner()) = urls;
}

/// The tags that load the scripts, as a page has them before start.js (the engine's server mode
/// writes them where it writes the document's end, `engine/src/server.rs`).
pub fn script_tags() -> String {
    let scripts = SCRIPTS.read().unwrap_or_else(|poisoned| poisoned.into_inner());
    scripts
        .iter()
        .map(|url| {
            format!(
                r#"<script type="module" data-rocx src="{}"></script>"#,
                rocx_engine::html::escaped(url)
            )
        })
        .collect()
}

/// Whether a plugin has a file at `path`.
pub fn has(path: &str) -> bool {
    FILES
        .read()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .iter()
        .any(|file| file.url == path)
}

/// The answer for a request at `path`, if a plugin has a file there: the file, or the copy the
/// request takes best (`compression::chosen`), saying that the answer depends on that (`Vary`)
/// when the file has copies. A HEAD is answered the GET's headers, its length and coding.
pub fn answer<B>(request: &Request<B>, path: &str, dev: bool) -> Option<Response<Body>> {
    let files = FILES.read().unwrap_or_else(|poisoned| poisoned.into_inner());
    let file = files.iter().find(|file| file.url == path)?;
    let method = request.method();
    if method != Method::GET && method != Method::HEAD {
        let mut refused =
            Response::new(Full::new(Bytes::from_static(b"Method Not Allowed")).boxed());
        *refused.status_mut() = StatusCode::METHOD_NOT_ALLOWED;
        refused.headers_mut().insert(ALLOW, HeaderValue::from_static("GET, HEAD"));
        refused
            .headers_mut()
            .insert(CONTENT_TYPE, HeaderValue::from_static("text/plain; charset=utf-8"));
        return Some(refused);
    }
    let offered: Vec<Coding> = file.copies.iter().map(|copy| copy.coding).collect();
    let copy = compression::chosen(&compression::accepted(request.headers()), &offered)
        .and_then(|chosen| file.copies.iter().find(|copy| copy.coding == chosen));
    let (sent, tag) = match copy {
        Some(copy) => (&copy.body, &copy.etag),
        None => (&file.body, &file.etag),
    };
    let etag = HeaderValue::from_str(tag).ok()?;
    let cache = HeaderValue::from_static(if dev { "no-store" } else { "no-cache" });
    let met = request
        .headers()
        .get_all(IF_NONE_MATCH)
        .iter()
        .filter_map(|value| value.to_str().ok())
        .any(|given| crate::http::names_tag(given, tag));
    let (status, body) = if met {
        (StatusCode::NOT_MODIFIED, Bytes::new())
    } else if method == Method::HEAD {
        (StatusCode::OK, Bytes::new())
    } else {
        (StatusCode::OK, sent.clone())
    };
    let mut response = Response::new(Full::new(body).boxed());
    *response.status_mut() = status;
    let headers = response.headers_mut();
    headers.insert(ETAG, etag);
    headers.insert(CACHE_CONTROL, cache);
    if !offered.is_empty() {
        compression::vary(headers);
    }
    if !met {
        headers.insert(
            CONTENT_TYPE,
            HeaderValue::from_str(&file.content_type)
                .unwrap_or(HeaderValue::from_static("application/octet-stream")),
        );
        headers.insert(CONTENT_LENGTH, HeaderValue::from(sent.len()));
        if let Some(copy) = copy {
            headers.insert(CONTENT_ENCODING, copy.coding.header());
        }
    }
    Some(response)
}

/// The files, as JSON (`GET /__rocx/plugin-files`, under `--debug`): each one's URL and type, and
/// whether pages load it as a script. What a static copy of the site copies (site/build.mjs).
pub fn listed() -> String {
    let files = FILES.read().unwrap_or_else(|poisoned| poisoned.into_inner());
    let scripts = SCRIPTS.read().unwrap_or_else(|poisoned| poisoned.into_inner());
    let each: Vec<serde_json::Value> = files
        .iter()
        .map(|file| serde_json::json!({ "url": file.url, "content_type": file.content_type, "script": scripts.contains(&file.url) }))
        .collect();
    serde_json::Value::Array(each).to_string()
}
