//! Compression (D-245): which coding a request takes (`chosen`, from its `Accept-Encoding`), what
//! is worth compressing, and brotli's and gzip's encoders, both pure Rust (`brotli`, the C
//! library's port; `flate2` on `miniz_oxide`).
//!
//! Three kinds of body are sent compressed, each in the coding the request takes best:
//! - a release's files, by the copies `rocx build` wrote beside them (`http::file`; D-225, D-229);
//! - a plugin's files, compressed once as the server starts, at the encoders' best (`files`);
//! - an answer Roc made (a page, JSON), as it is sent, fast (`answered`): text of 1 KiB or more,
//!   never a stream, a range or a body that is already in a coding.

use bytes::Bytes;
use hyper::header::{
    ACCEPT_ENCODING, ACCEPT_RANGES, CONTENT_ENCODING, CONTENT_LENGTH, CONTENT_RANGE, CONTENT_TYPE,
    ETAG, HeaderMap, HeaderValue, VARY,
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

    /// What a copy's name ends with after its file's (`app.wasm.br`), and its `ETag` begins with.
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

/// `body` in `coding`; `None` if the encoder failed (the body is then sent as it is).
///
/// `Fast` is brotli at quality 5 and gzip at level 6: the docs site's front page (39.6 KB) to
/// 7.1 KB and 7.5 KB, each in about 0.2 ms (D-245). Brotli's window is the body's size rounded up
/// to a power of two, but at least 128 KiB: a larger one only costs memory to set up (a 30 KB
/// answer takes half as long again), and below 2^17 quality 5 takes another matcher, two to ten
/// times as slow for an answer of a page's size or less.
pub fn compress(coding: Coding, body: &[u8], effort: Effort) -> Option<Vec<u8>> {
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
            brotli::BrotliCompress(&mut &body[..], &mut out, &params).ok()?;
        }
        Coding::Gzip => {
            let level = match effort {
                Effort::Fast => 6,
                Effort::Best => 9,
            };
            let mut encoder = flate2::write::GzEncoder::new(out, flate2::Compression::new(level));
            encoder.write_all(body).ok()?;
            out = encoder.finish().ok()?;
        }
    }
    Some(out)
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

/// Whether an answer of Roc's is worth compressing as it is sent: a body of `SMALLEST` bytes or
/// more of a type that compresses (`compressible`), that isn't in a coding already
/// (`Content-Encoding`), isn't a part (206, `Content-Range`), isn't one whose parts may be asked
/// for (`Accept-Ranges`: a part of the compressed body is no part of the app's), and has a status
/// that carries a body.
fn worth_compressing(answer: &Response<Bytes>) -> bool {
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
        && answer.body().len() >= SMALLEST
        && !headers.contains_key(CONTENT_ENCODING)
        && !headers.contains_key(CONTENT_RANGE)
        && !takes_ranges
        && headers.get(CONTENT_TYPE).and_then(|value| value.to_str().ok()).is_some_and(compressible)
}

/// An answer Roc made (a page, JSON), its body whole, as it is sent to a request whose
/// `Accept-Encoding` is `accepted`. One worth compressing (`worth_compressing`) says that it
/// depends on that (`Vary`), and goes in the coding the request takes best (`chosen`), compressed
/// fast on the blocking pool (it is CPU work), when that is smaller: with its `Content-Encoding`,
/// no `Content-Length` the app gave (the body's own is sent), and the app's `ETag` made weak
/// (`W/`), since the bytes are no longer the ones it tagged, though they mean the same. Any other
/// answer is sent as it is. A request for its head alone (HEAD) isn't asked about: it has no body.
pub async fn answered(mut answer: Response<Bytes>, accepted: &str) -> Response<Bytes> {
    if !worth_compressing(&answer) {
        return answer;
    }
    vary(answer.headers_mut());
    let Some(coding) = chosen(accepted, &Coding::BEST_FIRST) else { return answer };
    let body = answer.body().clone();
    let compressed =
        tokio::task::spawn_blocking(move || compress(coding, &body, Effort::Fast)).await;
    let Ok(Some(compressed)) = compressed else { return answer };
    if compressed.len() >= answer.body().len() {
        return answer;
    }
    let headers = answer.headers_mut();
    headers.insert(CONTENT_ENCODING, coding.header());
    headers.remove(CONTENT_LENGTH);
    let weakened = headers
        .get(ETAG)
        .filter(|tag| !tag.as_bytes().starts_with(b"W/"))
        .and_then(|tag| HeaderValue::from_bytes(&[b"W/", tag.as_bytes()].concat()).ok());
    if let Some(weak) = weakened {
        headers.insert(ETAG, weak);
    }
    *answer.body_mut() = Bytes::from(compressed);
    answer
}

#[cfg(test)]
mod tests {
    use super::{Coding, Effort, SMALLEST, answered, chosen, compress, compressible, vary};
    use bytes::Bytes;
    use hyper::header::{HeaderMap, HeaderValue};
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

    fn sent(answer: hyper::Response<Bytes>, accepted: &str) -> hyper::Response<Bytes> {
        tokio::runtime::Builder::new_current_thread()
            .build()
            .unwrap()
            .block_on(answered(answer, accepted))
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
        assert_eq!(zipped.headers()["etag"], "W/\"v1\"", "the app's tag, weak");
        assert!(
            !zipped.headers().contains_key("content-length"),
            "the app's length isn't the body's"
        );
        assert_eq!(decompressed(Coding::Brotli, zipped.body()), page.as_bytes());
        let gzipped = sent(answer(404, &html, &page), "gzip");
        assert_eq!(gzipped.headers()["content-encoding"], "gzip", "any status with a body");
        assert_eq!(decompressed(Coding::Gzip, gzipped.body()), page.as_bytes());
        // Taken by none: as it is, saying it could have been otherwise.
        let plain = sent(answer(200, &html, &page), "identity");
        assert_eq!(
            [plain.headers().get("content-encoding"), plain.headers().get("vary")],
            [None, Some(&HeaderValue::from_static("accept-encoding"))]
        );
        assert_eq!(
            [&plain.headers()["etag"], &plain.headers()["content-length"]],
            ["\"v1\"", "1600"]
        );
        assert_eq!(plain.body(), page.as_bytes());
        // Never compressed, and so saying nothing of Accept-Encoding.
        let small = "<p>Roc Solid</p>".repeat(SMALLEST / 16 - 1);
        let as_it_is: [(hyper::Response<Bytes>, &str); 8] = [
            (answer(200, &html, &small), "under 1 KiB"),
            (answer(200, &[("content-type", "image/png")], &page), "a type that doesn't compress"),
            (answer(200, &[], &page), "no type"),
            (
                answer(200, &[("content-type", "text/html"), ("content-encoding", "gzip")], &page),
                "in a coding already",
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
        assert_eq!(weak.headers()["etag"], "W/\"v2\"", "weak already");
    }
}
