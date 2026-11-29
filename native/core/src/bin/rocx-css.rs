//! `rocx-css <stylesheet.css> <table.rcss>` (D-156): an app's stylesheet compiled for its phone at
//! build time (`native/android/build.sh`), the table the phone reads in place of parsing it, and
//! what a phone ignores of it, by the file each rule is in (the `/* routes/x.rocx, Component */`
//! that `rocx generate` puts before each file's `<style>`s).

use rocx_native_core::css;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let (Some(input), Some(output)) = (args.get(1), args.get(2)) else {
        eprintln!("usage: rocx-css <stylesheet.css> <table.rcss>");
        std::process::exit(2);
    };
    let text = match std::fs::read_to_string(input) {
        Ok(text) => text,
        Err(why) => {
            eprintln!("rocx-css: {input}: {why}");
            std::process::exit(1);
        }
    };
    let (table, _) = css::compile(&text);
    if let Err(why) = std::fs::write(output, &table) {
        eprintln!("rocx-css: {output}: {why}");
        std::process::exit(1);
    }
    for (from, block) in blocks(&text) {
        for warning in css::compile(block).1 {
            println!("{from}: {warning}");
        }
    }
}

/// The stylesheet's parts, each with the file (and component) its mark names, "the stylesheet"
/// before any mark.
fn blocks(text: &str) -> Vec<(String, &str)> {
    let mut out: Vec<(String, &str)> = Vec::new();
    let mut from = "the stylesheet".to_string();
    let mut start = 0;
    let mut at = 0;
    for line in text.split_inclusive('\n') {
        let trimmed = line.trim();
        if let Some(mark) = trimmed.strip_prefix("/* ").and_then(|rest| rest.strip_suffix(" */"))
            && (at == 0 || text[..at].ends_with("\n\n"))
        {
            if !text[start..at].trim().is_empty() {
                out.push((from.clone(), &text[start..at]));
            }
            from = mark.to_string();
            start = at + line.len();
        }
        at += line.len();
    }
    if !text[start..].trim().is_empty() {
        out.push((from, &text[start..]));
    }
    out
}
