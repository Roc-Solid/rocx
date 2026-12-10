//! HTML the server wrote, read into the engine's document: what a `<NoHydration>` region of the page
//! holds, which only the server renders (the browser's copy of the app has nothing inside one:
//! `Html.no_hydration([])`). The browser keeps the server's DOM there; a phone, which renders the
//! page itself, reads the region out of the page's document (nav.rs, `fill_regions`) with this.
//!
//! Not a general HTML parser: the markup is rocx's own (`Html.to_str`, well formed): elements with
//! quoted attributes, void elements, text and character references, comments (passed over), and the
//! raw text of `<script>`, `<style>`, `<textarea>` and `<title>`. Inside an `<svg>`, names keep
//! their case (`viewBox`, `linearGradient`), as an HTML parser keeps foreign content's; elsewhere
//! they are read lowercase. So an SVG file reads too (an `<img>` of one on a phone: native.rs's
//! `svg_image`), its `<?xml?>` and doctype passed over.

use crate::dom::{Dom, NodeId};
use crate::prelude::*;

const VOID: [&str; 13] = [
    "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track",
    "wbr",
];
const RAW: [&str; 4] = ["script", "style", "textarea", "title"];

/// The regions a document's HTML has (`<!--nohydration-->…<!--/nohydration-->`), each one's HTML,
/// in order.
pub fn regions(html: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut rest = html;
    while let Some(at) = rest.find("<!--nohydration-->") {
        let inside = &rest[at + "<!--nohydration-->".len()..];
        let end = inside.find("<!--/nohydration-->").unwrap_or(inside.len());
        out.push(String::from(&inside[..end]));
        rest = &inside[(end + "<!--/nohydration-->".len()).min(inside.len())..];
    }
    out
}

/// Text with its character references read (`&amp;`, `&lt;`, `&#39;`, `&#x2014;`, `&nbsp;`…).
pub fn decode(text: &str) -> String {
    if !text.contains('&') {
        return String::from(text);
    }
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find('&') {
        out.push_str(&rest[..at]);
        let tail = &rest[at..];
        // A reference is short: its `;` within 12 bytes (looked for in bytes: the 12th may be inside
        // a character).
        let Some(end) = tail.as_bytes()[..tail.len().min(12)].iter().position(|byte| *byte == b';')
        else {
            out.push('&');
            rest = &tail[1..];
            continue;
        };
        let name = &tail[1..end];
        let char = match name {
            "amp" => Some('&'),
            "lt" => Some('<'),
            "gt" => Some('>'),
            "quot" => Some('"'),
            "apos" => Some('\''),
            "nbsp" => Some('\u{a0}'),
            _ if name.starts_with("#x") || name.starts_with("#X") => {
                u32::from_str_radix(&name[2..], 16).ok().and_then(char::from_u32)
            }
            _ if name.starts_with('#') => name[1..].parse::<u32>().ok().and_then(char::from_u32),
            _ => None,
        };
        match char {
            Some(char) => {
                out.push(char);
                rest = &tail[end + 1..];
            }
            None => {
                out.push('&');
                rest = &tail[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

/// Text as markup has it, in an element or an attribute's value, onto `out`: `&`, `<`, `>`, `"` and
/// `'` written as references (`&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#39;`), as the server writes
/// every page (`decode` reads them back); and a carriage return as `&#13;`, which the parser keeps,
/// where it would read one written as it is as a line feed (`\r\n` as `\n`), and the text, a
/// textarea's value say, would no longer be the engine's.
pub fn escape(text: &str, out: &mut String) {
    let mut start = 0;
    for (at, byte) in text.bytes().enumerate() {
        let entity = match byte {
            b'&' => "&amp;",
            b'<' => "&lt;",
            b'>' => "&gt;",
            b'"' => "&quot;",
            b'\'' => "&#39;",
            b'\r' => "&#13;",
            _ => continue,
        };
        out.push_str(&text[start..at]);
        out.push_str(entity);
        start = at + 1;
    }
    out.push_str(&text[start..]);
}

/// Text as markup has it (`escape`).
pub fn escaped(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    escape(text, &mut out);
    out
}

/// `html` read into nodes of `dom`, in a fragment.
pub fn read(dom: &mut Dom, html: &str) -> NodeId {
    let fragment = dom.fragment();
    let mut open: Vec<(NodeId, String)> = Vec::new();
    let bytes = html.as_bytes();
    let mut at = 0;
    let parent =
        |open: &Vec<(NodeId, String)>| open.last().map(|(node, _)| *node).unwrap_or(fragment);
    while at < html.len() {
        if bytes[at] != b'<' {
            let end = html[at..].find('<').map(|end| at + end).unwrap_or(html.len());
            let text = dom.text(&decode(&html[at..end]));
            let into = parent(&open);
            dom.append(into, text);
            at = end;
            continue;
        }
        let tail = &html[at..];
        if tail.starts_with("<!--") {
            at += tail.find("-->").map(|end| end + 3).unwrap_or(tail.len());
            continue;
        }
        if tail.starts_with("<!") || tail.starts_with("<?") {
            at += tail.find('>').map(|end| end + 1).unwrap_or(tail.len());
            continue;
        }
        if let Some(closing) = tail.strip_prefix("</") {
            let end = closing.find('>').unwrap_or(closing.len());
            let tag = closing[..end].trim().to_ascii_lowercase();
            if let Some(found) = open.iter().rposition(|(_, name)| *name == tag) {
                open.truncate(found);
            }
            at += 2 + end + 1;
            continue;
        }
        // An element: its tag, its attributes, then `>` or `/>`.
        let mut cursor = at + 1;
        let name_end = html[cursor..]
            .find(|c: char| c.is_ascii_whitespace() || c == '>' || c == '/')
            .map(|end| cursor + end)
            .unwrap_or(html.len());
        let written = &html[cursor..name_end];
        let tag = written.to_ascii_lowercase();
        // Foreign content: an `<svg>` and everything in it keep their names as written.
        let svg = tag == "svg" || open.iter().any(|(_, name)| name == "svg");
        if tag.is_empty() {
            let text = dom.text("<");
            let into = parent(&open);
            dom.append(into, text);
            at += 1;
            continue;
        }
        let element = dom.element(if svg { written } else { &tag });
        cursor = name_end;
        let mut self_closing = false;
        loop {
            while cursor < html.len() && bytes[cursor].is_ascii_whitespace() {
                cursor += 1;
            }
            if cursor >= html.len() {
                break;
            }
            match bytes[cursor] {
                b'>' => {
                    cursor += 1;
                    break;
                }
                b'/' => {
                    self_closing = true;
                    cursor += 1;
                    continue;
                }
                _ => {}
            }
            let name_end = html[cursor..]
                .find(|c: char| c.is_ascii_whitespace() || c == '=' || c == '>' || c == '/')
                .map(|end| cursor + end)
                .unwrap_or(html.len());
            let name = if svg {
                String::from(&html[cursor..name_end])
            } else {
                html[cursor..name_end].to_ascii_lowercase()
            };
            cursor = name_end;
            let mut value = String::new();
            if cursor < html.len() && bytes[cursor] == b'=' {
                cursor += 1;
                match bytes.get(cursor) {
                    Some(&quote) if quote == b'"' || quote == b'\'' => {
                        let end = html[cursor + 1..]
                            .find(quote as char)
                            .map(|end| cursor + 1 + end)
                            .unwrap_or(html.len());
                        value = decode(&html[cursor + 1..end]);
                        cursor = (end + 1).min(html.len());
                    }
                    _ => {
                        let end = html[cursor..]
                            .find(|c: char| c.is_ascii_whitespace() || c == '>')
                            .map(|end| cursor + end)
                            .unwrap_or(html.len());
                        value = decode(&html[cursor..end]);
                        cursor = end;
                    }
                }
            }
            if !name.is_empty() {
                dom.set_attr(element, &name, &value);
            }
        }
        let into = parent(&open);
        dom.append(into, element);
        at = cursor;
        if self_closing || VOID.contains(&tag.as_str()) {
            continue;
        }
        if RAW.contains(&tag.as_str()) {
            // Its text, as it is up to its end tag (read for `<textarea>` and `<title>`).
            let close = alloc::format!("</{tag}");
            let end = html[at..]
                .to_ascii_lowercase()
                .find(&close)
                .map(|end| at + end)
                .unwrap_or(html.len());
            let raw = &html[at..end];
            if !raw.is_empty() {
                let text =
                    if tag == "script" || tag == "style" { String::from(raw) } else { decode(raw) };
                let text = dom.text(&text);
                dom.append(element, text);
            }
            at = html[end..].find('>').map(|close| end + close + 1).unwrap_or(html.len());
            continue;
        }
        open.push((element, tag));
    }
    fragment
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_documents_regions_are_found_in_order() {
        let html = "<head><!--nohydration--><link rel=\"stylesheet\" href=\"/s.css\"><!--/nohydration--></head><body><!--show--><!--nohydration--><p>a</p><!--/nohydration--></body>";
        assert_eq!(
            regions(html),
            vec![
                String::from("<link rel=\"stylesheet\" href=\"/s.css\">"),
                String::from("<p>a</p>")
            ]
        );
    }

    #[test]
    fn text_is_escaped_and_read_back() {
        let text = "Ada's <b>\"bold\"</b> & more é";
        assert_eq!(escaped(text), "Ada&#39;s &lt;b&gt;&quot;bold&quot;&lt;/b&gt; &amp; more é");
        assert_eq!(decode(&escaped(text)), text);
        assert_eq!(escaped("plain"), "plain");
        // A carriage return as a reference, which the parser keeps (`\r\n` written as it is reads as
        // `\n`).
        assert_eq!(escaped("one\r\ntwo\r"), "one&#13;\ntwo&#13;");
        assert_eq!(decode(&escaped("one\r\ntwo\r")), "one\r\ntwo\r");
        // A `&` with a character that isn't ASCII in reach of its `;`.
        assert_eq!(decode("&amp; more é"), "& more é");
        assert_eq!(decode("& ééééé;"), "& ééééé;");
    }

    #[test]
    fn inside_an_svg_names_keep_their_case_and_an_svg_file_reads() {
        let mut dom = Dom::new(false);
        let file = "<?xml version=\"1.0\"?>\n<!DOCTYPE svg>\n<!-- a mark -->\n<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 64 64\"><defs><linearGradient id=\"sky\" gradientUnits=\"userSpaceOnUse\"><stop offset=\"0\"/></linearGradient></defs><circle cx=\"32\" r=\"30\"/></svg>";
        let fragment = read(&mut dom, file);
        let svg = dom.children(fragment).find(|node| dom.tag(*node).is_some()).unwrap();
        assert_eq!(dom.tag(svg), Some("svg"));
        assert_eq!(dom.attr(svg, "viewBox"), Some("0 0 64 64"));
        let inside: Vec<NodeId> = dom.children(svg).collect();
        assert_eq!(
            inside.iter().map(|node| dom.tag(*node)).collect::<Vec<_>>(),
            vec![Some("defs"), Some("circle")],
            "</linearGradient> closed its element"
        );
        let gradient = dom.children(inside[0]).next().unwrap();
        assert_eq!(dom.tag(gradient), Some("linearGradient"));
        assert_eq!(dom.attr(gradient, "gradientUnits"), Some("userSpaceOnUse"));
        let mut html = Dom::new(false);
        let fragment = read(&mut html, "<DIV DATA-X=\"1\"></DIV>");
        let div = dom_first(&html, fragment);
        assert_eq!(
            (html.tag(div), html.attr(div, "data-x")),
            (Some("div"), Some("1")),
            "outside an svg, lowercase as before"
        );
    }

    fn dom_first(dom: &Dom, parent: NodeId) -> NodeId {
        dom.children(parent).next().unwrap()
    }

    #[test]
    fn markup_is_read_into_the_document() {
        let mut dom = Dom::new(false);
        let fragment = read(
            &mut dom,
            "<header class=\"bar x\"><a href=\"/en?a=1&amp;b=2\" aria-current=\"page\">Home &amp; away</a><img src=\"/m.svg\" alt=\"\"> <br/><p>it&#39;s <em>here</em></p><style>a > b { color: red }</style></header>tail",
        );
        let children: Vec<NodeId> = dom.children(fragment).collect();
        assert_eq!(children.len(), 2);
        let header = children[0];
        assert_eq!(dom.tag(header), Some("header"));
        assert_eq!(dom.attr(header, "class"), Some("bar x"));
        let inside: Vec<NodeId> = dom.children(header).collect();
        let tags: Vec<Option<&str>> = inside.iter().map(|node| dom.tag(*node)).collect();
        assert_eq!(tags, vec![Some("a"), Some("img"), None, Some("br"), Some("p"), Some("style")]);
        assert_eq!(dom.attr(inside[0], "href"), Some("/en?a=1&b=2"));
        let link_text = dom.children(inside[0]).next().unwrap();
        assert_eq!(dom.text_of(link_text), "Home & away");
        let style_text = dom.children(inside[5]).next().unwrap();
        assert_eq!(dom.text_of(style_text), "a > b { color: red }");
        let p: Vec<NodeId> = dom.children(inside[4]).collect();
        assert_eq!(dom.text_of(p[0]), "it's ");
        assert_eq!(dom.tag(p[1]), Some("em"));
        assert_eq!(dom.text_of(children[1]), "tail");
    }
}
