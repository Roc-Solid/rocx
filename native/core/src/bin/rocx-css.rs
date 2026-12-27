//! `rocx-css <stylesheet.css> <table.rcss>` (D-156): an app's stylesheet compiled for its phone at
//! build time (`rocx build --android`), the table the phone reads in place of parsing it, and
//! what a phone ignores of it, by the file each rule is in (the `/* routes/x.rocx, Component */`
//! that `rocx generate` puts before each file's `<style>`s).
//!
//! `rocx-css newer <css.txt> <stylesheet.css>…` (D-275), for an update over the air: what the
//! installed apps' phones ignore of it, that this one reads. `css.txt` is what the first of them read
//! (`css::known`), written here when it isn't there yet.

use rocx_native::css;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.get(1).is_some_and(|word| word == "newer") && args.len() > 2 {
        return newer(&args[2], &args[3..]);
    }
    let (Some(input), Some(output)) = (args.get(1), args.get(2)) else {
        eprintln!("usage: rocx-css <stylesheet.css> <table.rcss>");
        std::process::exit(2);
    };
    let text = read(input);
    let (table, _) = css::compile(&text);
    if let Err(why) = std::fs::write(output, &table) {
        eprintln!("rocx-css: {output}: {why}");
        std::process::exit(1);
    }
    for (from, block) in blocks(input, &text) {
        for warning in css::compile(block).1 {
            println!("{from}: {warning}");
        }
    }
}

fn read(path: &str) -> String {
    std::fs::read_to_string(path).unwrap_or_else(|why| {
        eprintln!("rocx-css: {path}: {why}");
        std::process::exit(1);
    })
}

fn newer(kept: &str, sheets: &[String]) {
    if !std::path::Path::new(kept).exists() {
        if let Err(why) = std::fs::write(kept, css::known()) {
            eprintln!("rocx-css: {kept}: {why}");
            std::process::exit(1);
        }
        return;
    }
    let had = read(kept);
    for path in sheets {
        let text = read(path);
        for (from, block) in blocks(path, &text) {
            for name in css::newer(block, &had) {
                println!(
                    "{from}: CSS `{name}` is newer than the first app this update is for: that one ignores it"
                );
            }
        }
    }
}

/// The parts of the stylesheet at `path`, each with the file (and component) its mark names, the
/// stylesheet's own name before any mark. A comment of the app's own (`static/theme.css`'s) is none.
fn blocks<'t>(path: &str, text: &'t str) -> Vec<(String, &'t str)> {
    let mut out: Vec<(String, &str)> = Vec::new();
    let mut from = path.rsplit('/').next().unwrap_or(path).to_string();
    let mut start = 0;
    let mut at = 0;
    for line in text.split_inclusive('\n') {
        let trimmed = line.trim();
        if let Some(mark) = trimmed.strip_prefix("/* ").and_then(|rest| rest.strip_suffix(" */"))
            && (at == 0 || text[..at].ends_with("\n\n"))
            && mark.split(", ").next().is_some_and(|file| file.ends_with(".rocx"))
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

#[cfg(test)]
mod tests {
    use super::blocks;

    #[test]
    fn a_stylesheet_is_cut_at_rocxs_marks_alone() {
        let text = "/* routes/+page.rocx, Card */\n.a { margin: 0; }\n\n/* Ui/Big.rocx */\n.b { margin: 0; }\n";
        let files: Vec<String> =
            blocks("rocx/styles-1.css", text).into_iter().map(|(from, _)| from).collect();
        assert_eq!(files, ["routes/+page.rocx, Card", "Ui/Big.rocx"]);
        // A comment of the app's own, inside a rule.
        let own = ":root {\n\t--a: 1px;\n\n\t/* The blades. */\n\t--b: 2px;\n}\n";
        assert_eq!(blocks("static/theme-1.css", own), [("theme-1.css".to_string(), own)]);
    }
}
