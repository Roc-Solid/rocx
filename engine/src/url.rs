//! URLs as the phone needs them (D-138): a reference resolved against the URL it appears on (a
//! redirect's `location`, a link's `href`, `Router.navigate!`'s target), as a browser's `new
//! URL(reference, base)` does for HTTP URLs (RFC 3986 §5.2: dot segments removed), and an absolute
//! URL taken apart into its origin, path, query and hash. And `%XX` decoded (`decode`), for every
//! host: the server's paths, queries and forms, the phones'.

use crate::prelude::*;

/// An absolute HTTP(S) URL's parts: `origin` (`http://host:port`, its scheme and host lowercase),
/// `path` (from `/`), `query` (after `?`, without it), `hash` (after `#`, without it).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Url {
    pub origin: String,
    pub path: String,
    pub query: Option<String>,
    pub hash: Option<String>,
}

impl Url {
    pub fn parse(url: &str) -> Option<Url> {
        let (scheme, rest) = url.split_once("://")?;
        let scheme = scheme.to_ascii_lowercase();
        if scheme != "http" && scheme != "https" {
            return None;
        }
        let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
        let authority = rest[..end].to_ascii_lowercase();
        if authority.is_empty() {
            return None;
        }
        // The scheme's own port is no port (`http://host:80` is `http://host`).
        let authority = authority
            .strip_suffix(if scheme == "http" { ":80" } else { ":443" })
            .map(str::to_string)
            .unwrap_or(authority);
        let (before_hash, hash) = match rest[end..].split_once('#') {
            Some((before, hash)) => (before, Some(hash.to_string())),
            None => (&rest[end..], None),
        };
        let (path, query) = match before_hash.split_once('?') {
            Some((path, query)) => (path, Some(query.to_string())),
            None => (before_hash, None),
        };
        let path = if path.is_empty() { "/".to_string() } else { remove_dots(path) };
        Some(Url { origin: format!("{scheme}://{authority}"), path, query, hash })
    }

    /// `reference` resolved against this URL; none for one that isn't HTTP(S) (`mailto:`, `tel:`).
    pub fn join(&self, reference: &str) -> Option<Url> {
        let reference = reference.trim();
        if let Some((scheme, _)) = reference.split_once(':')
            && !scheme.is_empty()
            && scheme.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '-' | '.'))
            && scheme.chars().next().is_some_and(|c| c.is_ascii_alphabetic())
        {
            return Url::parse(reference);
        }
        if let Some(rest) = reference.strip_prefix("//") {
            let scheme = self.origin.split("://").next().unwrap_or("http");
            return Url::parse(&format!("{scheme}://{rest}"));
        }
        let (before_hash, hash) = match reference.split_once('#') {
            Some((before, hash)) => (before, Some(hash.to_string())),
            None => (reference, None),
        };
        let (path, query) = match before_hash.split_once('?') {
            Some((path, query)) => (path, Some(query.to_string())),
            None => (before_hash, None),
        };
        let (path, query) = if path.is_empty() {
            (self.path.clone(), if query.is_some() { query } else { self.query.clone() })
        } else if path.starts_with('/') {
            (remove_dots(path), query)
        } else {
            let directory = &self.path[..self.path.rfind('/').map(|at| at + 1).unwrap_or(0)];
            (remove_dots(&format!("{directory}{path}")), query)
        };
        Some(Url { origin: self.origin.clone(), path, query, hash })
    }

    /// The path and query (`/a?b`), as a request line and `Router.location!` have them.
    pub fn target(&self) -> String {
        match &self.query {
            Some(query) => format!("{}?{query}", self.path),
            None => self.path.clone(),
        }
    }

    /// The whole URL, without its hash (a document's key: the browser's `documentKey`).
    pub fn without_hash(&self) -> String {
        format!("{}{}", self.origin, self.target())
    }

    /// The path, query and hash (`/a?b#c`): where in the app it is, as a history entry has it.
    pub fn target_with_hash(&self) -> String {
        match &self.hash {
            Some(hash) => format!("{}#{hash}", self.target()),
            None => self.target(),
        }
    }

    pub fn href(&self) -> String {
        match &self.hash {
            Some(hash) => format!("{}#{hash}", self.without_hash()),
            None => self.without_hash(),
        }
    }
}

/// `text` with each `%XX` the byte it stands for, and with `+` a space when `plus_is_space` (a
/// query's or a form's fields, `application/x-www-form-urlencoded`), as a browser's URL parser and
/// `URLSearchParams` read them: a `%` without two hex digits after it stays as written (`%zz`,
/// `%+f`), and bytes that aren't UTF-8 are U+FFFD.
pub fn decode(text: &str, plus_is_space: bool) -> String {
    if !text.contains('%') && !(plus_is_space && text.contains('+')) {
        return text.to_string();
    }
    String::from_utf8_lossy(&bytes_of(text, plus_is_space, false).unwrap_or_default()).into_owned()
}

/// `decode` of a path's segment, strictly: none when a `%` isn't two hex digits' escape or the
/// bytes aren't UTF-8 (a path that can't be decoded is no page's).
pub fn decode_strict(text: &str) -> Option<String> {
    String::from_utf8(bytes_of(text, false, true)?).ok()
}

/// The bytes `text` stands for; none when `strict` and a `%` isn't an escape.
fn bytes_of(text: &str, plus_is_space: bool, strict: bool) -> Option<Vec<u8>> {
    let hex = |byte: Option<&u8>| match *byte? {
        byte @ b'0'..=b'9' => Some(byte - b'0'),
        byte @ b'a'..=b'f' => Some(byte - b'a' + 10),
        byte @ b'A'..=b'F' => Some(byte - b'A' + 10),
        _ => None,
    };
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut at = 0;
    while at < bytes.len() {
        match bytes[at] {
            b'%' => match (hex(bytes.get(at + 1)), hex(bytes.get(at + 2))) {
                (Some(high), Some(low)) => {
                    out.push(high << 4 | low);
                    at += 3;
                    continue;
                }
                _ if strict => return None,
                _ => out.push(b'%'),
            },
            b'+' if plus_is_space => out.push(b' '),
            byte => out.push(byte),
        }
        at += 1;
    }
    Some(out)
}

/// A path with its `.` and `..` segments taken out (RFC 3986 §5.2.4).
fn remove_dots(path: &str) -> String {
    let mut out: Vec<&str> = Vec::new();
    let segments: Vec<&str> = path.split('/').collect();
    let last = segments.len() - 1;
    for (at, segment) in segments.iter().enumerate() {
        match *segment {
            "." => {
                if at == last {
                    out.push("");
                }
            }
            ".." => {
                if out.len() > 1 {
                    out.pop();
                }
                if at == last {
                    out.push("");
                }
            }
            other => out.push(other),
        }
    }
    let joined = out.join("/");
    if joined.starts_with('/') { joined } else { format!("/{joined}") }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(url: &str) -> Url {
        Url::parse(url).unwrap()
    }

    #[test]
    fn a_url_is_taken_apart() {
        let url = at("HTTP://LocalHost:8098/posts/7?from=2026-11-21#top");
        assert_eq!(url.origin, "http://localhost:8098");
        assert_eq!(url.path, "/posts/7");
        assert_eq!(url.query.as_deref(), Some("from=2026-11-21"));
        assert_eq!(url.hash.as_deref(), Some("top"));
        assert_eq!(url.target(), "/posts/7?from=2026-11-21");
        assert_eq!(at("http://acme.example").path, "/");
        assert_eq!(at("http://acme.example:80/x").origin, "http://acme.example");
        assert_eq!(at("https://acme.example:443/x").origin, "https://acme.example");
        assert_eq!(Url::parse("mailto:a@acme.example"), None);
    }

    #[test]
    fn references_resolve_as_a_browser_has_them() {
        let base = at("http://localhost:8098/posts/7?from=x");
        assert_eq!(
            base.join("/login?then=%2F").unwrap().href(),
            "http://localhost:8098/login?then=%2F"
        );
        assert_eq!(base.join("8").unwrap().href(), "http://localhost:8098/posts/8");
        assert_eq!(base.join("../calendar").unwrap().href(), "http://localhost:8098/calendar");
        assert_eq!(base.join("?from=y").unwrap().href(), "http://localhost:8098/posts/7?from=y");
        assert_eq!(
            base.join("#comments").unwrap().href(),
            "http://localhost:8098/posts/7?from=x#comments"
        );
        assert_eq!(base.join("").unwrap().href(), "http://localhost:8098/posts/7?from=x");
        assert_eq!(
            base.join("//cdn.acme.example/a.png").unwrap().href(),
            "http://cdn.acme.example/a.png"
        );
        assert_eq!(
            base.join("https://accounts.acme.example/o?x=1").unwrap().origin,
            "https://accounts.acme.example"
        );
        assert_eq!(base.join("/a/./b/../c/").unwrap().path, "/a/c/");
        assert_eq!(base.join("/../..").unwrap().path, "/");
        assert!(base.join("mailto:someone@acme.example").is_none());
        assert!(base.join("tel:+15550100").is_none());
    }

    #[test]
    fn escapes_are_decoded_as_a_browser_reads_them() {
        assert_eq!(decode("caf%C3%A9%2Fa%20b+c", false), "café/a b+c");
        assert_eq!(decode("a+b%2Bc", true), "a b+c", "a form's: + is a space, %2B a plus");
        // What isn't an escape stays as written: `u8::from_str_radix` took `+f` for 15.
        assert_eq!(decode("%+f%zz%4%", false), "%+f%zz%4%");
        assert_eq!(decode("%-1", true), "%-1");
        assert_eq!(decode("%ff", false), "\u{fffd}", "not UTF-8");
        assert_eq!(decode_strict("caf%c3%a9"), Some("café".into()));
        assert_eq!(decode_strict("a+b"), Some("a+b".into()), "a path's + is a plus");
        for broken in ["%zz", "%+f", "%4", "%", "%ff"] {
            assert_eq!(decode_strict(broken), None, "{broken}");
        }
    }
}
