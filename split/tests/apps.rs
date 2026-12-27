//! The splitter on real apps' modules, when a directory of them is given: `ROCX_SPLIT_APPS` names
//! a directory under which each app has a folder with `linked.wasm` in it (its Roc, linked
//! alone with its relocations kept: rocx's `build/split`). Without it the test
//! says so and passes.

mod common;

use common::{invariants, node, run};
use rocx_split::{Options, pages, split};
use std::path::{Path, PathBuf};

/// The folders under `dir`, a few levels down, that hold an app's module.
fn apps(dir: &Path, depth: usize, found: &mut Vec<PathBuf>) {
    if dir.join("linked.wasm").is_file() {
        found.push(dir.to_path_buf());
    }
    let Ok(entries) = std::fs::read_dir(dir) else { return };
    for entry in entries.flatten().filter(|entry| depth > 0 && entry.path().is_dir()) {
        apps(&entry.path(), depth - 1, found);
    }
}

#[test]
fn real_apps_split() {
    let Some(dir) = std::env::var_os("ROCX_SPLIT_APPS") else {
        eprintln!("ROCX_SPLIT_APPS isn't set: no real app's module was split");
        return;
    };
    let mut found = Vec::new();
    apps(Path::new(&dir), 3, &mut found);
    found.sort();
    assert!(!found.is_empty(), "no app's linked.wasm under {}", Path::new(&dir).display());
    for app in found {
        let module = std::fs::read(app.join("linked.wasm")).expect("the module");
        // An app of one page has no list of them.
        let bytes = |text: &str| module.windows(text.len()).any(|each| each == text.as_bytes());
        let find: Option<pages::Finder> = bytes(pages::MARKER).then_some(pages::listed);
        let named = split(&module, find, &Options { names: true, ..Options::default() });
        let named = named.unwrap_or_else(|error| panic!("{}: {error}", app.display()));
        invariants(&module, &named);
        let bare = split(&module, find, &Options::default()).expect("it splits");
        let again = split(&module, find, &Options::default()).expect("it splits again");
        assert!(
            bare.files() == again.files(),
            "{}: the same input gives the same bytes",
            app.display()
        );
        assert_eq!(bare.chunks.len(), named.chunks.len());
        let most = (0..bare.pages.len())
            .map(|page| bare.chunks.iter().filter(|chunk| chunk.pages.contains(&page)).count());
        assert!(
            most.max().unwrap_or(0) <= 3,
            "{}: a page loads main and at most three chunks",
            app.display()
        );
        let most = (0..bare.parts.len())
            .map(|part| bare.chunks.iter().filter(|chunk| chunk.parts.contains(&part)).count());
        assert!(most.max().unwrap_or(0) <= 3, "{}: a part loads at most three", app.display());
        eprintln!(
            "{}: {} pages, {} parts ({} markers left), {} chunks, main {} bytes, {} fields",
            app.display(),
            bare.pages.len(),
            bare.parts.len(),
            bare.report.parts_left,
            bare.chunks.len(),
            bare.main.len(),
            bare.report.fields
        );
        if node() {
            // Every file compiles (the prelude), and each chunk links against main alone.
            let said = run(
                &bare,
                "app",
                r#"const fresh = WebAssembly.Module.exports(compiled("app.wasm"));
                const names = new Map(fresh.map((each) => [each.name, each.kind]));
                let count = 0;
                for (const chunk of new Set([...pages.flat(), ...parts.flatMap((each) => Object.values(each).flat())])) {
                    for (const each of WebAssembly.Module.imports(compiled(chunk + ".wasm"))) {
                        if (each.module !== "main" || names.get(each.name) !== each.kind) throw new Error(`${chunk} imports ${each.module}.${each.name}`);
                        count++;
                    }
                }
                console.log("ok");"#,
            );
            assert_eq!(said, "ok", "{}", app.display());
        }
    }
}
