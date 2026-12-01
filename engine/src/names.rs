//! What markup may name (D-079), for every front end and the server: an element's tag a plain
//! name, an attribute's a plain name that isn't an inline handler (`on…`), and a `<script>` only as
//! a `.rocx` file has it (its text as written, `raw`). Markup built by hand in Roc (`Html.element`,
//! `Html.attr`) can name anything; what may not be is never made, and said once (`plain_tag`,
//! `plain_attribute`, and `Html.to_str`'s rule).

use crate::json::Value;

/// Whether markup may name an element `tag`: an ASCII letter, then letters, digits and `-`.
pub(crate) fn plain_tag(tag: &str) -> bool {
    let bytes = tag.as_bytes();
    bytes.first().is_some_and(u8::is_ascii_alphabetic)
        && bytes.iter().all(|byte| byte.is_ascii_alphanumeric() || *byte == b'-')
}

/// Whether markup may name an attribute `name`: an ASCII letter, then letters, digits, `-`, `_`,
/// `.` and `:`; and not `on…`, an inline handler.
pub(crate) fn plain_attribute(name: &str) -> bool {
    let bytes = name.as_bytes();
    let plain = bytes.first().is_some_and(u8::is_ascii_alphabetic)
        && bytes
            .iter()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_' | b'.' | b':'));
    plain && !(bytes.len() >= 2 && bytes[..2].eq_ignore_ascii_case(b"on"))
}

/// Whether an element is written: its tag is a plain one, and a `<script>` is as a `.rocx` file has
/// it, its text as written (`raw`), which only rocx writes.
pub(crate) fn written_element(tag: &str, node: &Value) -> bool {
    if !plain_tag(tag) {
        return false;
    }
    if !tag.eq_ignore_ascii_case("script") {
        return true;
    }
    let parts = node.get("c").and_then(Value::as_array);
    parts.is_some_and(|parts| {
        !parts.is_empty()
            && parts.iter().all(|part| part.get("t").and_then(Value::as_str) == Some("raw"))
    })
}

/// The attribute kinds that name themselves (the others are handlers, keys, classes and styles); a
/// computed one's (`vo`, `oo`, `fo`) third field is its runner's box.
pub(crate) fn named_kind(kind: &str) -> bool {
    matches!(kind, "v" | "o" | "oo" | "vo" | "f" | "fo")
}

/// Why a name isn't written, as the console says it.
pub(crate) fn refusal(what: &str) -> alloc::string::String {
    alloc::format!(
        "rocx: {what} isn't written: a page can't have that name (D-079). Markup built by hand (Html.element, Html.attr) names only plain elements and attributes, never an inline handler (on…) or a <script> of data"
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plain_names_only() {
        for tag in ["p", "custom-el", "h1", "svg"] {
            assert!(plain_tag(tag), "{tag}");
        }
        for tag in ["", "1p", "img src=x onerror=alert(1)", "a\"b", "x:y"] {
            assert!(!plain_tag(tag), "{tag}");
        }
        for name in ["class", "data-ok", "xml:lang", "aria-current", "x_y", "a.b", "no"] {
            assert!(plain_attribute(name), "{name}");
        }
        // Any name that begins with `on` ("one" too).
        for name in [
            "onclick", "ONLOAD", "onfocus", "on", "one", "a\"b", "x onmouseover=alert(1)", "", "1a",
        ] {
            assert!(!plain_attribute(name), "{name}");
        }
    }

    #[test]
    fn a_script_only_as_written() {
        let raw = crate::json::parse(
            r#"{"t":"e","tag":"script","a":[],"c":[{"t":"raw","v":"window.ran = 1"}]}"#,
        )
        .unwrap();
        let built =
            crate::json::parse(r#"{"t":"e","tag":"SCRIPT","a":[],"c":[{"t":"s","v":"alert(1)"}]}"#)
                .unwrap();
        let empty = crate::json::parse(r#"{"t":"e","tag":"script","a":[],"c":[]}"#).unwrap();
        assert!(written_element("script", &raw));
        assert!(!written_element("SCRIPT", &built));
        assert!(!written_element("script", &empty));
        assert!(written_element("p", &empty));
    }
}
