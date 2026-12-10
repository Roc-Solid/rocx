//! The splitter on real apps' modules, when a directory of them is given: `ROCX_SPLIT_APPS` names
//! a directory under which each app has a folder with `relocs.wasm` (its browser wasm, linked
//! with its relocations kept) and `host.wasm` (the host's object it was linked with) in it.
//! Without it the test says so and passes: no build of rocx's writes such a module yet.

mod common;

use common::{invariants, node, run};
use rocx_split::{Options, pages, split};
use std::path::{Path, PathBuf};

/// The folders under `dir`, a few levels down, that hold an app's two files.
fn apps(dir: &Path, depth: usize, found: &mut Vec<PathBuf>) {
    if dir.join("relocs.wasm").is_file() && dir.join("host.wasm").is_file() {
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
    assert!(
        !found.is_empty(),
        "no app's relocs.wasm and host.wasm under {}",
        Path::new(&dir).display()
    );
    for app in found {
        let module = std::fs::read(app.join("relocs.wasm")).expect("the module");
        let host = std::fs::read(app.join("host.wasm")).expect("the host's object");
        let find: pages::Finder = pages::listed;
        let named = split(&module, &host, find, &Options { names: true, ..Options::default() });
        let named = named.unwrap_or_else(|error| panic!("{}: {error}", app.display()));
        invariants(&module, &named);
        let bare = split(&module, &host, find, &Options::default()).expect("it splits");
        let again = split(&module, &host, find, &Options::default()).expect("it splits again");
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
