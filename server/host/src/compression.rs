//! Compression (D-245): which coding a request takes (`chosen`, from its `Accept-Encoding`), what
//! is worth compressing, and brotli's and gzip's encoders, both pure Rust (`brotli`, the C
//! library's port; `flate2` on `miniz_oxide`).
//!
//! Three kinds of body are sent compressed, each in the coding the request takes best:
//! - a release's files, by the copies `rocx build` wrote beside them (`http::file`; D-225, D-229);
//! - a plugin's files, compressed once as the server starts, at the encoders' best (`files`);
//! - an answer Roc made (a page, JSON), as it is sent, fast (`answered`): text of 1 KiB or more,
//!   never a stream, a range, a body that is already in a coding, one the app said to leave as it
//!   is (`Cache-Control: no-transform`), nor one for a request another site sent (`Client`).
//!
//! An answer of Roc's sent compressed has a tag of its own: the app's with the coding's name after
//! it (`"v1"` as `"v1-br"`), which the app reads back as its own in the request's `If-None-Match`
//! and `If-Match` (`untagged`), so it compares tags as it made them.

use crate::logging;
use bytes::Bytes;
use hyper::header::{
    ACCEPT_ENCODING, ACCEPT_RANGES, CACHE_CONTROL, CONTENT_ENCODING, CONTENT_LENGTH, CONTENT_RANGE,
    CONTENT_TYPE, ETAG, HeaderMap, HeaderName, HeaderValue, IF_NONE_MATCH, VARY,
};
use hyper::{Response, StatusCode};
use std::io::Write;

/// A coding a body is sent in: brotli's (`br`), about a fifth smaller, and gzip's, which every
/// client takes.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum Coding {
    Brotli,
    Gzip,
}

impl Coding {
    /// The order a request that takes both equally is answered in: the smaller first.
    pub const BEST_FIRST: [Coding; 2] = [Coding::Brotli, Coding::Gzip];

    /// Its names in `Accept-Encoding`, the first its `Content-Encoding`.
    pub fn names(self) -> &'static [&'static str] {
        match self {
            Coding::Brotli => &["br"],
            Coding::Gzip => &["gzip", "x-gzip"],
        }
    }

    /// Its `Content-Encoding`.
    pub fn header(self) -> HeaderValue {
        HeaderValue::from_static(self.names()[0])
    }

    /// What a copy's name ends with after its file's (`app.wasm.br`), and its `ETag` begins with;
    /// and what an answer of Roc's tag ends with after a hyphen, sent in it (`tagged`).
    pub fn short(self) -> &'static str {
        match self {
            Coding::Brotli => "br",
            Coding::Gzip => "gz",
        }
    }
}

/// How hard an encoder works on a body: `Fast` for one made for a request, sent once; `Best` for
/// one compressed once and sent many times (a plugin's file), as `rocx build` compresses a
/// release's files (brotli at quality 11, `gzip -9`).
#[derive(Clone, Copy, Debug)]
pub enum Effort {
    Fast,
    Best,
}

/// `body` in `coding`, or why the encoder failed (the body is then sent as it is).
///
/// `Fast` is brotli at quality 5 and gzip at level 6: the docs site's front page (39.6 KB) to
/// 7.1 KB and 7.5 KB, each in about 0.2 ms (D-245). Brotli's window is the body's size rounded up
/// to a power of two, but at least 128 KiB: a larger one only costs memory to set up (a 30 KB
/// answer takes half as long again), and below 2^17 quality 5 takes another matcher, two to ten
/// times as slow for an answer of a page's size or less.
pub fn compress(coding: Coding, body: &[u8], effort: Effort) -> Result<Vec<u8>, std::io::Error> {
    let mut out = Vec::with_capacity(body.len() / 4 + 64);
    match coding {
        Coding::Brotli => {
            let params = match effort {
                Effort::Fast => {
                    let bits = (usize::BITS - body.len().leading_zeros()) as i32;
                    brotli::enc::BrotliEncoderParams {
                        quality: 5,
                        lgwin: bits.clamp(17, 22),
                        size_hint: body.len(),
                        ..Default::default()
                    }
                }
                Effort::Best => brotli::enc::BrotliEncoderParams {
                    quality: 11,
                    lgwin: 22,
                    ..Default::default()
                },
            };
            brotli::BrotliCompress(&mut &body[..], &mut out, &params)?;
        }
        Coding::Gzip => {
            let level = match effort {
                Effort::Fast => 6,
                Effort::Best => 9,
            };
            let mut encoder = flate2::write::GzEncoder::new(out, flate2::Compression::new(level));
            encoder.write_all(body)?;
            out = encoder.finish()?;
        }
    }
    Ok(out)
}

/// A request's `Accept-Encoding`, its lines as one (empty without any).
pub fn accepted(headers: &HeaderMap) -> String {
    let lines: Vec<&str> =
        headers.get_all(ACCEPT_ENCODING).iter().filter_map(|value| value.to_str().ok()).collect();
    lines.join(",")
}

/// The entries of an `Accept-Encoding`: each coding's name (or `*`) and its weight, 1 unless its
/// `q` says otherwise; a weight that can't be read, or isn't between 0 and 1, is 0, never taken.
fn entries(accepted: &str) -> impl Iterator<Item = (&str, f32)> {
    accepted.split(',').filter_map(|entry| {
        let mut parts = entry.split(';');
        let name = parts.next()?.trim();
        let weight = parts
            .find_map(|param| {
                let (key, value) = param.split_once('=')?;
                key.trim().eq_ignore_ascii_case("q").then(|| value.trim())
            })
            .map_or(1.0, |value| {
                value
                    .parse::<f32>()
                    .ok()
                    .filter(|weight| (0.0..=1.0).contains(weight))
                    .unwrap_or(0.0)
            });
        (!name.is_empty()).then_some((name, weight))
    })
}

/// The weight `accepted` gives a coding known by `names`: its own entry's, else `*`'s; `None` when
/// it says nothing of it.
fn weight(accepted: &str, names: &[&str]) -> Option<f32> {
    let mut any = None;
    for (name, weight) in entries(accepted) {
        if names.iter().any(|known| name.eq_ignore_ascii_case(known)) {
            return Some(weight);
        }
        if name == "*" && any.is_none() {
            any = Some(weight);
        }
    }
    any
}

/// The coding of `offered` (the server's, best first) to answer a request whose `Accept-Encoding`
/// is `accepted` in, or `None` for the body as it is (RFC 9110, 12.5.3): the one it weighs
/// highest above zero, the first offered between equals. The body as it is wins only where the
/// request names it (`identity`, or `*`) above that coding; else it is what a request that takes
/// none of them gets, whether or not it refused it (`identity;q=0`).
pub fn chosen(accepted: &str, offered: &[Coding]) -> Option<Coding> {
    let mut best: Option<(Coding, f32)> = None;
    for &coding in offered {
        let Some(weight) = weight(accepted, coding.names()).filter(|weight| *weight > 0.0) else {
            continue;
        };
        if best.is_none_or(|(_, highest)| weight > highest) {
            best = Some((coding, weight));
        }
    }
    let (coding, highest) = best?;
    match weight(accepted, &["identity"]) {
        Some(plain) if plain > highest => None,
        _ => Some(coding),
    }
}

/// Whether a body of this `Content-Type` compresses: text (but a stream of events), JSON,
/// JavaScript, XML (and each `+json` and `+xml` type), SVG, wasm, and the fonts not compressed
/// already: what `rocx build` writes copies of (`Release.compresses`), by its type.
pub fn compressible(content_type: &str) -> bool {
    let essence = content_type.split(';').next().unwrap_or("").trim().to_ascii_lowercase();
    let Some((kind, subtype)) = essence.split_once('/') else { return false };
    match kind {
        "text" => subtype != "event-stream",
        "application" => {
            matches!(subtype, "json" | "javascript" | "ecmascript" | "xml" | "wasm")
                || subtype.ends_with("+json")
                || subtype.ends_with("+xml")
        }
        "image" => subtype == "svg+xml",
        "font" => matches!(subtype, "ttf" | "otf"),
        _ => false,
    }
}

/// Says that an answer depends on the request's `Accept-Encoding` (`Vary`), beside what it says
/// already, unless it says so, or that it depends on everything (`*`).
pub fn vary(headers: &mut HeaderMap) {
    let said = headers.get_all(VARY).iter().any(|value| {
        value.to_str().is_ok_and(|value| {
            value
                .split(',')
                .map(str::trim)
                .any(|name| name == "*" || name.eq_ignore_ascii_case("accept-encoding"))
        })
    });
    if !said {
        headers.append(VARY, HeaderValue::from_static("accept-encoding"));
    }
}

/// The smallest body compressed as it is sent. Below it an answer, headers and all, fits in one
/// TCP segment (about 1,400 bytes) whether it is compressed or not, so compressing it saves no
/// wait, only bytes: a 622-byte JSON answer goes to 252 in 20 µs (D-245).
pub const SMALLEST: usize = 1024;

/// The largest body compressed on the thread that answers its request; a larger one is compressed
/// on the blocking pool. Handing a body to the pool and back costs 10 to 40 µs, a third or more of
/// compressing a small one (30 µs for 1 KiB, 55 for 4 KiB), and up to 16 KiB compressing takes
/// about 100 µs, as long as tokio's guide says a task should run between two awaits (D-245).
const INLINE: usize = 16 * 1024;

/// What a request says of how its answer from Roc may be sent (`of`, as it arrives).
pub struct Client {
    /// Its `Accept-Encoding`, its lines as one (`accepted`).
    accepted: String,
    /// Whether another site sent it (`Sec-Fetch-Site: cross-site`), so that its answer goes as it
    /// is: a page that has a secret and reflects what the request says (a search) would give the
    /// secret away by its compressed length, to someone who can send it such requests and see how
    /// long the answers are (BREACH). A site's own requests carry no one else's guesses.
    cross_site: bool,
    /// The copies in a coding it holds, by the tags of them it names in `If-None-Match` (`tagged`):
    /// each the quoted part of the app's tag (`v1` of `"v1-br"`), and the copy's coding.
    held: Vec<(String, Coding)>,
    /// Its path, for a warning.
    path: String,
}

impl Client {
    /// What the request at `path` with `headers` says.
    pub fn of(headers: &HeaderMap, path: &str) -> Client {
        let cross_site = headers
            .get("sec-fetch-site")
            .is_some_and(|site| site.as_bytes().eq_ignore_ascii_case(b"cross-site"));
        let held = headers
            .get_all(IF_NONE_MATCH)
            .iter()
            .filter_map(|value| value.to_str().ok())
            .flat_map(|value| quoted(value).map(|(_, opaque)| opaque))
            .filter_map(|opaque| coded(opaque).map(|(own, coding)| (own.to_string(), coding)))
            .collect();
        Client { accepted: accepted(headers), cross_site, held, path: path.to_string() }
    }

    /// The coding its answer is compressed in, if any (`chosen`); none for a request another site
    /// sent.
    fn coding(&self) -> Option<Coding> {
        if self.cross_site { None } else { chosen(&self.accepted, &Coding::BEST_FIRST) }
    }
}

/// The quoted parts of a list of tags (`If-None-Match`, `If-Match`: `"v1", W/"v2"`), each with
/// where it starts in it, its quotes aside.
fn quoted(value: &str) -> impl Iterator<Item = (usize, &str)> {
    let mut at = 0;
    std::iter::from_fn(move || {
        let open = at + value[at..].find('"')? + 1;
        let close = open + value[open..].find('"')?;
        at = close + 1;
        Some((open, &value[open..close]))
    })
}

/// A tag's quoted part (`v1` of `"v1"` and of `W/"v1"`); `None` for what is no tag.
fn opaque(tag: &str) -> Option<&str> {
    let quoted = tag.strip_prefix("W/").unwrap_or(tag);
    let inner = quoted.strip_prefix('"')?.strip_suffix('"')?;
    (!inner.contains('"')).then_some(inner)
}

/// A tag's quoted part as `tagged` makes it for a body in a coding (`v1-br`): the app's own (`v1`)
/// and the coding.
fn coded(opaque: &str) -> Option<(&str, Coding)> {
    Coding::BEST_FIRST.into_iter().find_map(|coding| {
        let own = opaque.strip_suffix(coding.short())?.strip_suffix('-')?;
        Some((own, coding))
    })
}

/// The app's `ETag` for its body sent in `coding`: a tag of its own, since the bytes are not the
/// ones the app tagged (RFC 9110, 8.8.3), the coding's name after a hyphen in its quotes (`"v1"` as
/// `"v1-br"`, `W/"v1"` as `W/"v1-br"`). A value that is no tag goes as it is.
fn tagged(tag: &HeaderValue, coding: Coding) -> HeaderValue {
    tag.to_str()
        .ok()
        .filter(|text| opaque(text).is_some())
        .and_then(|text| {
            let before_quote = &text[..text.len() - 1];
            HeaderValue::from_str(&format!("{before_quote}-{}\"", coding.short())).ok()
        })
        .unwrap_or_else(|| tag.clone())
}

/// A request's `If-None-Match` or `If-Match` as the app reads it: each tag the host made for an
/// answer sent compressed (`tagged`) the app's own again (`"v1-br"` as `"v1"`), so the app compares
/// the tags it made, by either comparison; the rest as it is.
pub fn untagged(name: &HeaderName, value: &str) -> String {
    if name != IF_NONE_MATCH && name != hyper::header::IF_MATCH {
        return value.to_string();
    }
    let mut untagged = String::with_capacity(value.len());
    let mut from = 0;
    for (at, opaque) in quoted(value) {
        if let Some((own, _)) = coded(opaque) {
            untagged.push_str(&value[from..at + own.len()]);
            from = at + opaque.len();
        }
    }
    untagged.push_str(&value[from..]);
    untagged
}

/// Whether an answer's `Cache-Control` says `no-transform`: the app's word that its body goes as
/// it is (RFC 9111, 5.2.2.6), compressed by no one.
fn no_transform(headers: &HeaderMap) -> bool {
    headers
        .get_all(CACHE_CONTROL)
        .iter()
        .filter_map(|value| value.to_str().ok())
        .flat_map(|value| value.split(','))
        .any(|directive| directive.trim().eq_ignore_ascii_case("no-transform"))
}

/// What of an answer of Roc's is sent.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Sending {
    /// Its head and its body.
    Whole,
    /// Its head alone (a HEAD), saying what the GET's would: of a body of this length, or of a page
    /// (`None`), which isn't rendered for a HEAD, as one of 1 KiB or more.
    Head(Option<usize>),
}

/// Whether an answer of Roc's, its body this long (`None`: a page, as 1 KiB or more), is worth
/// compressing as it is sent: a body of `SMALLEST` bytes or more of a type that compresses
/// (`compressible`), that isn't in a coding already (`Content-Encoding`), isn't one the app said
/// to leave as it is (`no_transform`), isn't a part (206, `Content-Range`), isn't one whose parts
/// may be asked for (`Accept-Ranges`: a part of the compressed body is no part of the app's), and
/// has a status that carries a body.
fn worth_compressing(answer: &Response<Bytes>, length: Option<usize>) -> bool {
    let headers = answer.headers();
    let status = answer.status();
    let takes_ranges = headers
        .get(ACCEPT_RANGES)
        .is_some_and(|value| !value.as_bytes().trim_ascii().eq_ignore_ascii_case(b"none"));
    !status.is_informational()
        && !matches!(
            status,
            StatusCode::NO_CONTENT | StatusCode::PARTIAL_CONTENT | StatusCode::NOT_MODIFIED
        )
        && length.is_none_or(|length| length >= SMALLEST)
        && !headers.contains_key(CONTENT_ENCODING)
        && !no_transform(headers)
        && !headers.contains_key(CONTENT_RANGE)
        && !takes_ranges
        && headers.get(CONTENT_TYPE).and_then(|value| value.to_str().ok()).is_some_and(compressible)
}

/// An answer Roc made (a page, JSON), its body whole, as it is sent (`sending`) to `client`.
///
/// One worth compressing (`worth_compressing`) says that it depends on the request's
/// `Accept-Encoding` (`Vary`), and goes in the coding the client takes (`Client::coding`),
/// compressed fast, when that is smaller: on this thread up to `INLINE` bytes, on the blocking pool
/// above (it is CPU work). It is sent with its `Content-Encoding`, without a `Content-Length` the
/// app gave (the body's own is sent), and with a tag of its own (`tagged`). The answer to a HEAD
/// has the headers the GET's would have, its body taken to compress smaller, unread.
///
/// A 304 to a request that holds copies in a coding (`Client::held`), when the app's tag is one of
/// theirs, has the tag of the copy the request takes best, which it says is still good, and says
/// that it depends on `Accept-Encoding`, as the 200 did (RFC 9110, 15.4.5). Any other answer is
/// sent as it is.
pub async fn answered(
    mut answer: Response<Bytes>,
    client: &Client,
    sending: Sending,
) -> Response<Bytes> {
    if answer.status() == StatusCode::NOT_MODIFIED {
        still_good(&mut answer, client);
        return answer;
    }
    let length = match sending {
        Sending::Whole => Some(answer.body().len()),
        Sending::Head(length) => length,
    };
    if !worth_compressing(&answer, length) {
        return answer;
    }
    vary(answer.headers_mut());
    let Some(coding) = client.coding() else { return answer };
    if sending == Sending::Whole {
        let body = answer.body().clone();
        let compressed = if body.len() <= INLINE {
            compress(coding, &body, Effort::Fast)
        } else {
            tokio::task::spawn_blocking(move || compress(coding, &body, Effort::Fast))
                .await
                .unwrap_or_else(|failed| Err(std::io::Error::other(failed)))
        };
        match compressed {
            Ok(compressed) if compressed.len() < answer.body().len() => {
                *answer.body_mut() = Bytes::from(compressed);
            }
            Ok(_) => return answer,
            Err(error) => {
                logging::warn(
                    "rocx server: an answer couldn't be compressed, and is sent as it is",
                    &[
                        ("path", client.path.as_str().into()),
                        ("coding", coding.names()[0].into()),
                        ("error", error.to_string().into()),
                    ],
                );
                return answer;
            }
        }
    }
    let headers = answer.headers_mut();
    headers.insert(CONTENT_ENCODING, coding.header());
    headers.remove(CONTENT_LENGTH);
    if let Some(tag) = headers.get(ETAG).map(|tag| tagged(tag, coding)) {
        headers.insert(ETAG, tag);
    }
    answer
}

/// A 304 of the app's (`answered`): when its tag is the app's own of copies the client holds in a
/// coding, that of the copy the request takes best (`chosen`, of those), and `Vary`.
fn still_good(answer: &mut Response<Bytes>, client: &Client) {
    let headers = answer.headers_mut();
    let Some(tag) = headers.get(ETAG) else { return };
    let Some(own) = tag.to_str().ok().and_then(opaque) else { return };
    let copies: Vec<Coding> = Coding::BEST_FIRST
        .into_iter()
        .filter(|coding| client.held.iter().any(|(held, its)| held == own && its == coding))
        .collect();
    let Some(coding) = chosen(&client.accepted, &copies) else { return };
    let retagged = tagged(tag, coding);
    headers.insert(ETAG, retagged);
    vary(headers);
}

#[cfg(test)]
mod tests {
    use super::{
        Client, Coding, Effort, INLINE, SMALLEST, Sending, answered, chosen, compress,
        compressible, tagged, untagged, vary,
    };
    use bytes::Bytes;
    use hyper::header::{HeaderMap, HeaderName, HeaderValue, IF_MATCH, IF_NONE_MATCH};
    use std::io::Read;

    #[test]
    fn accept_encoding_is_read_with_its_weights_identity_and_any() {
        let both = &Coding::BEST_FIRST;
        let best = |accepted| chosen(accepted, both);
        assert_eq!(best("gzip, deflate, br, zstd"), Some(Coding::Brotli), "a browser's over HTTPS");
        assert_eq!(
            best("gzip, deflate"),
            Some(Coding::Gzip),
            "Node's fetch over HTTP, an older client's"
        );
        assert_eq!(best("x-gzip"), Some(Coding::Gzip));
        assert_eq!(best("BR;Q=0.5, GZIP;q=0.8"), Some(Coding::Gzip), "the higher weight, any case");
        assert_eq!(best("br;q=0.5, gzip;q=0.5"), Some(Coding::Brotli), "equals: the smaller");
        assert_eq!(best(" gzip ; q = 0.001 "), Some(Coding::Gzip), "any weight above zero");
        assert_eq!(best("*"), Some(Coding::Brotli), "any coding");
        assert_eq!(best("gzip;q=0.4, *;q=0.6"), Some(Coding::Brotli), "brotli by `*`, above gzip");
        assert_eq!(
            best("br;q=0, *"),
            Some(Coding::Gzip),
            "brotli refused by name, whatever `*` says"
        );
        assert_eq!(best("br;q=0, gzip;q=0"), None, "both refused");
        assert_eq!(best("*;q=0"), None);
        assert_eq!(best(""), None, "none named");
        assert_eq!(best("deflate, zstd"), None, "none the server has");
        assert_eq!(best("gzip;q=abc"), None, "a weight that can't be read refuses");
        assert_eq!(best("gzip;q=2"), None, "nor one above 1");
        assert_eq!(best("x-br"), None, "a name of gzip's kind only");
        // The body as it is: wins only named above the best coding taken.
        assert_eq!(best("identity"), None);
        assert_eq!(best("identity;q=1, gzip;q=0.5"), None, "named above gzip");
        assert_eq!(best("identity;q=0.5, gzip"), Some(Coding::Gzip));
        assert_eq!(best("gzip;q=0.5"), Some(Coding::Gzip), "unnamed, it is below any coding taken");
        assert_eq!(
            best("gzip;q=0.5, *;q=0.8"),
            Some(Coding::Brotli),
            "`*` covers it, and brotli as much"
        );
        assert_eq!(
            best("identity;q=0, gzip;q=0"),
            None,
            "nothing taken: the body as it is all the same"
        );
        // Only what there is.
        assert_eq!(
            chosen("br, gzip;q=0.5", &[Coding::Gzip]),
            Some(Coding::Gzip),
            "a file with a gzip copy alone"
        );
        assert_eq!(chosen("br", &[Coding::Gzip]), None);
        assert_eq!(chosen("gzip, br", &[]), None, "nothing to choose from");
    }

    #[test]
    fn what_compresses_by_its_type() {
        for compresses in [
            "text/html; charset=utf-8", "TEXT/CSS", "text/plain", "text/csv", "text/javascript",
            "application/json", "application/problem+json", "application/manifest+json",
            "application/javascript", "application/xml", "application/rss+xml", "image/svg+xml",
            "application/wasm", "font/ttf",
        ] {
            assert!(compressible(compresses), "{compresses}");
        }
        for stays in [
            "text/event-stream", "image/png", "image/webp", "font/woff2",
            "application/octet-stream", "application/zip", "video/mp4", "", "json",
        ] {
            assert!(!compressible(stays), "{stays}");
        }
    }

    #[test]
    fn vary_says_accept_encoding_once_beside_what_it_said() {
        let varied = |given: &[&str]| {
            let mut headers = HeaderMap::new();
            for value in given {
                headers.append("vary", HeaderValue::from_str(value).unwrap());
            }
            vary(&mut headers);
            headers
                .get_all("vary")
                .iter()
                .map(|value| value.to_str().unwrap().to_string())
                .collect::<Vec<_>>()
        };
        assert_eq!(varied(&[]), ["accept-encoding"]);
        assert_eq!(varied(&["Accept"]), ["Accept", "accept-encoding"], "beside the app's");
        assert_eq!(
            varied(&["Cookie, Accept-Encoding"]),
            ["Cookie, Accept-Encoding"],
            "said already"
        );
        assert_eq!(varied(&["*"]), ["*"], "on everything already");
    }

    fn decompressed(coding: Coding, bytes: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        match coding {
            Coding::Brotli => brotli::Decompressor::new(bytes, 4096).read_to_end(&mut out),
            Coding::Gzip => flate2::read::GzDecoder::new(bytes).read_to_end(&mut out),
        }
        .unwrap();
        out
    }

    #[test]
    fn each_coding_at_each_effort_decompresses_to_the_body() {
        let page = "<li class=\"note\">A note about the quarterly report</li>\n".repeat(400);
        for coding in Coding::BEST_FIRST {
            for effort in [Effort::Fast, Effort::Best] {
                for body in [page.as_bytes(), b"", b"x"] {
                    let compressed = compress(coding, body, effort).unwrap();
                    assert_eq!(decompressed(coding, &compressed), body, "{coding:?} {effort:?}");
                }
                assert!(compress(coding, page.as_bytes(), effort).unwrap().len() < page.len() / 10);
            }
        }
    }

    fn answer(status: u16, headers: &[(&str, &str)], body: &str) -> hyper::Response<Bytes> {
        let mut answer = hyper::Response::builder().status(status);
        for (name, value) in headers {
            answer = answer.header(*name, *value);
        }
        answer.body(Bytes::from(body.to_string())).unwrap()
    }

    fn client(asked: &[(&str, &str)]) -> Client {
        let mut headers = HeaderMap::new();
        for (name, value) in asked {
            headers
                .append(HeaderName::from_bytes(name.as_bytes()).unwrap(), value.parse().unwrap());
        }
        Client::of(&headers, "/compress")
    }

    fn sent_as(
        answer: hyper::Response<Bytes>,
        asked: &[(&str, &str)],
        sending: Sending,
    ) -> hyper::Response<Bytes> {
        tokio::runtime::Builder::new_current_thread().build().unwrap().block_on(answered(
            answer,
            &client(asked),
            sending,
        ))
    }

    fn sent(answer: hyper::Response<Bytes>, accepted: &str) -> hyper::Response<Bytes> {
        sent_as(answer, &[("accept-encoding", accepted)], Sending::Whole)
    }

    #[test]
    fn an_answer_is_compressed_when_it_is_worth_it() {
        let page = "<p>Roc Solid</p>".repeat(100);
        let html = [
            ("content-type", "text/html; charset=utf-8"),
            ("etag", "\"v1\""),
            ("content-length", "1600"),
        ];
        let zipped = sent(answer(200, &html, &page), "gzip, deflate, br");
        assert_eq!(zipped.headers()["content-encoding"], "br");
        assert_eq!(zipped.headers()["vary"], "accept-encoding");
        assert_eq!(zipped.headers()["etag"], "\"v1-br\"", "a tag of its own, the app's beneath");
        assert!(
            !zipped.headers().contains_key("content-length"),
            "the app's length isn't the body's"
        );
        assert_eq!(decompressed(Coding::Brotli, zipped.body()), page.as_bytes());
        let gzipped = sent(answer(404, &html, &page), "gzip");
        assert_eq!(gzipped.headers()["content-encoding"], "gzip", "any status with a body");
        assert_eq!(gzipped.headers()["etag"], "\"v1-gz\"");
        assert_eq!(decompressed(Coding::Gzip, gzipped.body()), page.as_bytes());
        // Larger than is compressed where it is answered: on the blocking pool, the same.
        let large = "<p>Roc Solid</p>".repeat(INLINE / 16 * 4);
        let pooled = sent(answer(200, &html, &large), "br");
        assert_eq!(decompressed(Coding::Brotli, pooled.body()), large.as_bytes());
        // Taken by none, or asked by another site: as it is, saying it could have been otherwise.
        for (asked, why) in [
            (&[("accept-encoding", "identity")][..], "taken by none"),
            (
                &[("accept-encoding", "br, gzip"), ("sec-fetch-site", "cross-site")],
                "another site's",
            ),
        ] {
            let plain = sent_as(answer(200, &html, &page), asked, Sending::Whole);
            assert_eq!(
                [plain.headers().get("content-encoding"), plain.headers().get("vary")],
                [None, Some(&HeaderValue::from_static("accept-encoding"))],
                "{why}"
            );
            assert_eq!(
                [&plain.headers()["etag"], &plain.headers()["content-length"]],
                ["\"v1\"", "1600"]
            );
            assert_eq!(plain.body(), page.as_bytes());
        }
        for site in ["same-origin", "same-site", "none"] {
            let own = sent_as(
                answer(200, &html, &page),
                &[("accept-encoding", "br"), ("sec-fetch-site", site)],
                Sending::Whole,
            );
            assert_eq!(own.headers()["content-encoding"], "br", "{site}");
        }
        // Never compressed, and so saying nothing of Accept-Encoding.
        let small = "<p>Roc Solid</p>".repeat(SMALLEST / 16 - 1);
        let as_it_is: [(hyper::Response<Bytes>, &str); 10] = [
            (answer(200, &html, &small), "under 1 KiB"),
            (answer(200, &[("content-type", "image/png")], &page), "a type that doesn't compress"),
            (answer(200, &[], &page), "no type"),
            (
                answer(200, &[("content-type", "text/html"), ("content-encoding", "gzip")], &page),
                "in a coding already",
            ),
            (
                answer(
                    200,
                    &[("content-type", "text/html"), ("cache-control", "private, No-Transform")],
                    &page,
                ),
                "the app's word to leave it as it is",
            ),
            (
                answer(
                    200,
                    &[
                        ("content-type", "text/html"),
                        ("cache-control", "private"),
                        ("cache-control", "no-transform"),
                    ],
                    &page,
                ),
                "said on a line of its own",
            ),
            (
                answer(
                    206,
                    &[("content-type", "text/plain"), ("content-range", "bytes 0-1599/3200")],
                    &page,
                ),
                "a part",
            ),
            (
                answer(200, &[("content-type", "text/plain"), ("accept-ranges", "bytes")], &page),
                "one whose parts may be asked for",
            ),
            (answer(200, &[("content-type", "text/event-stream")], &page), "events"),
            (answer(204, &[("content-type", "text/plain")], &page), "a status without a body"),
        ];
        for (each, why) in as_it_is {
            let before = (each.headers().clone(), each.body().clone());
            let after = sent(each, "br, gzip");
            assert_eq!((after.headers().clone(), after.body().clone()), before, "{why}");
        }
        let weak = sent(
            answer(200, &[("content-type", "application/json"), ("etag", "W/\"v2\"")], &page),
            "br",
        );
        assert_eq!(weak.headers()["etag"], "W/\"v2-br\"", "weak, and its own");
    }

    #[test]
    fn a_head_says_what_its_get_would() {
        let html = [
            ("content-type", "text/html; charset=utf-8"),
            ("etag", "\"v1\""),
            ("content-length", "1600"),
        ];
        let br = [("accept-encoding", "br")];
        for length in [Some(1600), None] {
            let head = sent_as(answer(200, &html, ""), &br, Sending::Head(length));
            assert_eq!(
                [&head.headers()["content-encoding"], &head.headers()["vary"]],
                ["br", "accept-encoding"],
                "{length:?}"
            );
            assert_eq!(head.headers()["etag"], "\"v1-br\"");
            assert!(!head.headers().contains_key("content-length"));
            assert!(head.body().is_empty(), "nothing compressed: there is no body");
        }
        let small = sent_as(answer(200, &html, ""), &br, Sending::Head(Some(100)));
        assert_eq!(
            [small.headers().get("content-encoding"), small.headers().get("vary")],
            [None, None],
            "a small body's"
        );
        assert_eq!(small.headers()["etag"], "\"v1\"");
    }

    #[test]
    fn a_304_has_the_tag_of_the_copy_it_says_is_still_good() {
        let not_modified = || answer(304, &[("etag", "\"v1\"")], "");
        let tag_and_vary = |asked: &[(&str, &str)]| {
            let sent = sent_as(not_modified(), asked, Sending::Whole);
            (
                sent.headers()["etag"].to_str().unwrap().to_string(),
                sent.headers().get("vary").map(|vary| vary.to_str().unwrap().to_string()),
            )
        };
        let varies = Some("accept-encoding".to_string());
        assert_eq!(
            tag_and_vary(&[("accept-encoding", "br"), ("if-none-match", "\"v1-br\"")]),
            ("\"v1-br\"".into(), varies.clone()),
            "the brotli copy it holds"
        );
        assert_eq!(
            tag_and_vary(&[("accept-encoding", "gzip, br"), ("if-none-match", "W/\"v1-gz\"")]),
            ("\"v1-gz\"".into(), varies.clone()),
            "the gzip copy, weak or not"
        );
        assert_eq!(
            tag_and_vary(&[
                ("accept-encoding", "gzip, br;q=0.5"),
                ("if-none-match", "\"v1-br\", \"v1-gz\""),
            ]),
            ("\"v1-gz\"".into(), varies.clone()),
            "of both, the one it takes best"
        );
        assert_eq!(
            tag_and_vary(&[("accept-encoding", "br"), ("if-none-match", "\"v1\"")]),
            ("\"v1\"".into(), None),
            "a copy as it is: as the app said"
        );
        assert_eq!(
            tag_and_vary(&[("accept-encoding", "identity"), ("if-none-match", "\"v1-br\"")]),
            ("\"v1\"".into(), None),
            "a copy in a coding it no longer takes"
        );
        assert_eq!(
            tag_and_vary(&[("accept-encoding", "br"), ("if-none-match", "\"v0-br\"")]),
            ("\"v1\"".into(), None),
            "another tag's"
        );
    }

    #[test]
    fn the_hosts_tags_are_the_apps_again_in_a_request() {
        let read = |value: &str| untagged(&IF_NONE_MATCH, value);
        assert_eq!(read("\"v1-br\""), "\"v1\"");
        assert_eq!(read("W/\"v1-gz\", \"v2\", \"v3-br\""), "W/\"v1\", \"v2\", \"v3\"");
        assert_eq!(read("\"a,b-br\""), "\"a,b\"", "a comma in a tag");
        assert_eq!(read("\"-br\""), "\"\"");
        assert_eq!(read("*"), "*");
        assert_eq!(read("\"v1-brr\", \"v1br\", \"v1-zstd\""), "\"v1-brr\", \"v1br\", \"v1-zstd\"");
        assert_eq!(read("\"v1-br"), "\"v1-br", "unclosed: as it is");
        assert_eq!(untagged(&IF_MATCH, "\"v1-gz\""), "\"v1\"", "If-Match too");
        assert_eq!(
            untagged(&HeaderName::from_static("x-tag"), "\"v1-br\""),
            "\"v1-br\"",
            "only those"
        );
        let tag = |value: &'static str, coding| {
            tagged(&HeaderValue::from_static(value), coding).to_str().unwrap().to_string()
        };
        assert_eq!(tag("\"v1\"", Coding::Brotli), "\"v1-br\"");
        assert_eq!(tag("W/\"v1\"", Coding::Gzip), "W/\"v1-gz\"");
        assert_eq!(tag("\"\"", Coding::Brotli), "\"-br\"");
        for no_tag in ["v1", "\"v1", "W/v1", "\"a\"b\""] {
            assert_eq!(tag(no_tag, Coding::Brotli), no_tag, "no tag: as it is");
        }
        for (made, coding) in [("\"v1\"", Coding::Brotli), ("W/\"v2-br\"", Coding::Gzip)] {
            let sent = tag(made, coding);
            assert_eq!(read(&sent), made, "{made} goes back to what the app made");
        }
    }
}
