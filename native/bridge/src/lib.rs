//! The way across between an app's wasm and the phone's native engine (D-267), written from the
//! engine's hosted functions (`engine/src/hosted.rs`), so each is still written once:
//!
//! - `module`: the app's half (native/module). Each `roc_<name>` the app's Roc calls, passing its
//!   arguments on as numbers to the import `rocx.<name>`.
//! - `host`: the phone's half (native/core's `machine.rs`). Each import, calling the engine's
//!   `roc_<name>`.
//!
//! What crosses: a number is itself; a `bool` is 0 or 1; a Str is its bytes' address and length in the
//! app's memory; a box is its address there, which the engine keeps and never follows. A Str
//! answered is kept by the host, its length answered, and copied by the app into room it makes
//! (`rocx.take`); a record of numbers is written where the app says.
//!
//! A function whose types are none of these is written by hand in both (`BY_HAND`); one that is
//! neither stops the build, saying which.

use quote::ToTokens;
use std::fmt::Write;

/// Written by hand on both sides: lists cross as fields (native/module's and machine.rs's own).
pub const BY_HAND: [&str; 3] = ["roc_row_keys", "roc_event_drag_items", "roc_event_files"];

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Kind {
    Str,
    Boxed,
    Bool,
    U16,
    U32,
    U64,
}

enum Answer {
    Nothing,
    One(Kind),
    /// A record of numbers alone, by its name in the glue.
    Record(String),
}

struct Param {
    name: String,
    kind: Kind,
    /// A box the engine is given to keep (`handed(name)` in the function's body): noted in the
    /// app's memory as natively, so a call that ends early frees nothing the engine holds.
    handed: bool,
}

struct Hosted {
    /// `signal_get`, of `roc_signal_get`.
    name: String,
    params: Vec<Param>,
    answer: Answer,
}

/// The app's half: `roc_<name>` for each hosted function, over imports from `rocx`.
pub fn module(source: &str) -> Result<String, String> {
    let mut imports = String::new();
    let mut functions = String::new();
    for each in read(source)? {
        let (mut given, mut wire, mut passed, mut before, mut after) =
            (vec![], vec![], vec![], String::new(), String::new());
        for Param { name, kind, handed } in &each.params {
            given.push(format!("{name}: {}", kind.rust()));
            match kind {
                Kind::Str => {
                    wire.push(format!("{name}: *const u8, {name}_len: usize"));
                    passed.push(format!("{name}.as_slice().as_ptr(), {name}.as_slice().len()"));
                    write!(after, "drop_str({name}); ").unwrap();
                }
                Kind::Boxed | Kind::Bool | Kind::U16 => {
                    wire.push(format!("{name}: u32"));
                    passed.push(format!("{name} as u32"));
                }
                Kind::U32 | Kind::U64 => {
                    wire.push(format!("{name}: {}", kind.rust()));
                    passed.push(name.clone());
                }
            }
            if *handed {
                write!(before, "rocx_memory::hand({name} as usize); ").unwrap();
            }
        }
        let name = &each.name;
        let (rust, flat, body) = match &each.answer {
            Answer::Nothing => (
                String::new(),
                String::new(),
                format!("to::{name}({}); {after}", passed.join(", ")),
            ),
            Answer::One(kind) => {
                let (flat, back) = match kind {
                    Kind::Str => ("usize", "given(answer)".to_string()),
                    Kind::Boxed => ("u32", "answer as Callable".to_string()),
                    Kind::Bool => ("u32", "answer != 0".to_string()),
                    Kind::U16 => ("u32", "answer as u16".to_string()),
                    Kind::U32 | Kind::U64 => (kind.rust(), "answer".to_string()),
                };
                (
                    format!(" -> {}", kind.rust()),
                    format!(" -> {flat}"),
                    format!("let answer = to::{name}({}); {after}{back}", passed.join(", ")),
                )
            }
            Answer::Record(record) => {
                wire.push("into: *mut u8, size: usize".into());
                passed.push(format!("record.as_mut_ptr().cast(), size_of::<abi::{record}>()"));
                (
                    format!(" -> abi::{record}"),
                    String::new(),
                    format!(
                        "let mut record = core::mem::MaybeUninit::<abi::{record}>::uninit(); to::{name}({}); {after}record.assume_init()",
                        passed.join(", ")
                    ),
                )
            }
        };
        writeln!(imports, "        pub fn {name}({}){flat};", wire.join(", ")).unwrap();
        writeln!(
            functions,
            "#[unsafe(no_mangle)]\npub extern \"C\" fn roc_{name}({}){rust} {{\n    unsafe {{ {before}{body} }}\n}}",
            given.join(", ")
        )
        .unwrap();
    }
    Ok(format!(
        "// Written by native/bridge from engine/src/hosted.rs.\nmod to {{\n    #[link(wasm_import_module = \"rocx\")]\n    unsafe extern \"C\" {{\n{imports}    }}\n}}\n{functions}"
    ))
}

/// The phone's half: `link`, which gives a linker each import, calling the engine's function.
pub fn host(source: &str) -> Result<String, String> {
    let mut out = String::from(
        "// Written by native/bridge from engine/src/hosted.rs.\npub(super) fn link(linker: &mut Linker<Passed>) -> Result<(), wasmi::Error> {\n",
    );
    for each in read(source)? {
        let (mut wire, mut read, mut passed) = (vec![], String::new(), vec![]);
        for Param { name, kind, .. } in &each.params {
            match kind {
                Kind::Str => {
                    wire.push(format!("{name}: u32, {name}_len: u32"));
                    write!(read, "let {name} = str_in(&app, {name}, {name}_len)?; ").unwrap();
                    passed.push(name.clone());
                }
                Kind::Boxed => {
                    wire.push(format!("{name}: u32"));
                    passed.push(format!("box_in({name})"));
                }
                Kind::Bool => {
                    wire.push(format!("{name}: u32"));
                    passed.push(format!("{name} != 0"));
                }
                Kind::U16 => {
                    wire.push(format!("{name}: u32"));
                    passed.push(format!("{name} as u16"));
                }
                Kind::U32 | Kind::U64 => {
                    wire.push(format!("{name}: {}", kind.rust()));
                    passed.push(name.clone());
                }
            }
        }
        let name = &each.name;
        let call = format!("entered(&mut app, || engine::roc_{name}({}))?", passed.join(", "));
        let (flat, body) = match &each.answer {
            Answer::Nothing => ("()", format!("{call}; Ok(())")),
            Answer::One(Kind::Str) => (
                "u32",
                format!("let answer = {call}; Ok(stash(&mut app, taken(answer).into_bytes()))"),
            ),
            Answer::One(Kind::Boxed) => ("u32", format!("Ok(box_out({call}))")),
            Answer::One(Kind::Bool | Kind::U16) => ("u32", format!("Ok({call} as u32)")),
            Answer::One(kind) => (kind.rust(), format!("Ok({call})")),
            Answer::Record(record) => {
                wire.push("into: u32, size: u32".into());
                (
                    "()",
                    format!(
                        "let record: abi::{record} = {call}; record_out(&mut app, into, size, &record)"
                    ),
                )
            }
        };
        let comma = if wire.is_empty() { "" } else { ", " };
        writeln!(
            out,
            "    linker.func_wrap(\"rocx\", \"{name}\", |mut app: Caller<'_, Passed>{comma}{}| -> Result<{flat}, wasmi::Error> {{ {read}{body} }})?;",
            wire.join(", ")
        )
        .unwrap();
    }
    out.push_str("    Ok(())\n}\n");
    Ok(out)
}

impl Kind {
    fn of(name: &str) -> Option<Kind> {
        Some(match name {
            "RocStr" => Kind::Str,
            "Callable" => Kind::Boxed,
            "bool" => Kind::Bool,
            "u16" => Kind::U16,
            "u32" => Kind::U32,
            "u64" => Kind::U64,
            _ => return None,
        })
    }

    fn rust(self) -> &'static str {
        match self {
            Kind::Str => "RocStr",
            Kind::Boxed => "Callable",
            Kind::Bool => "bool",
            Kind::U16 => "u16",
            Kind::U32 => "u32",
            Kind::U64 => "u64",
        }
    }
}

/// The hosted functions of `engine/src/hosted.rs`, but those by hand.
fn read(source: &str) -> Result<Vec<Hosted>, String> {
    let file = syn::parse_file(source).map_err(|why| format!("engine/src/hosted.rs: {why}"))?;
    let mut records = Vec::new();
    for item in &file.items {
        if let syn::Item::Use(item) = item {
            renames(&item.tree, &mut records);
        }
    }
    let mut found = Vec::new();
    for item in &file.items {
        let syn::Item::Fn(function) = item else { continue };
        let full = function.sig.ident.to_string();
        let Some(name) = full.strip_prefix("roc_") else { continue };
        if function.sig.abi.is_none() || BY_HAND.contains(&full.as_str()) {
            continue;
        }
        let body = function.block.to_token_stream().to_string();
        let mut params = Vec::new();
        for input in &function.sig.inputs {
            let syn::FnArg::Typed(input) = input else {
                return Err(format!("{full}: takes self"));
            };
            let name = input.pat.to_token_stream().to_string();
            let written = input.ty.to_token_stream().to_string();
            let kind = Kind::of(&written).ok_or_else(|| {
                format!("{full}: `{name}: {written}` has no way across: teach native/bridge its type, or write it by hand (BY_HAND)")
            })?;
            let handed = kind == Kind::Boxed && body.contains(&format!("handed ({name})"));
            params.push(Param { name: name.trim_start_matches('_').to_string(), kind, handed });
        }
        let answer = match &function.sig.output {
            syn::ReturnType::Default => Answer::Nothing,
            syn::ReturnType::Type(_, written) => {
                let written = written.to_token_stream().to_string();
                if let Some(kind) = Kind::of(&written) {
                    Answer::One(kind)
                } else if let Some((_, glue)) = records.iter().find(|(name, _)| *name == written) {
                    Answer::Record(glue.clone())
                } else {
                    return Err(format!(
                        "{full}: its answer, `{written}`, has no way across: teach native/bridge its type, or write it by hand (BY_HAND)"
                    ));
                }
            }
        };
        found.push(Hosted { name: name.to_string(), params, answer });
    }
    if found.is_empty() {
        return Err("engine/src/hosted.rs: no hosted functions found".into());
    }
    Ok(found)
}

/// The glue's records by the names hosted.rs uses them by: `AnonStruct… as Viewport`.
fn renames(tree: &syn::UseTree, into: &mut Vec<(String, String)>) {
    match tree {
        syn::UseTree::Path(path) => renames(&path.tree, into),
        syn::UseTree::Group(group) => group.items.iter().for_each(|each| renames(each, into)),
        syn::UseTree::Rename(rename) if rename.ident.to_string().starts_with("AnonStruct") => {
            into.push((rename.rename.to_string(), rename.ident.to_string()));
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SOURCE: &str = r#"
        use crate::abi::{AnonStruct12 as Point, RocStr};
        #[unsafe(no_mangle)]
        pub extern "C" fn roc_row_set(list: u64, key: RocStr, value: Callable, same: bool) -> bool {
            roc::hosted(|| Ok(engine::row_set(list, key, handed(value), same)))
        }
        pub extern "C" fn roc_event_point() -> Point { point() }
        pub extern "C" fn roc_memo_last(fallback: Callable) -> Callable { fallback }
        fn helper(x: Vec<u8>) {}
    "#;

    #[test]
    fn a_function_is_written_on_both_sides() {
        let module = module(SOURCE).unwrap();
        assert!(module.contains("pub fn row_set(list: u64, key: *const u8, key_len: usize, value: u32, same: u32) -> u32;"), "{module}");
        assert!(module.contains("rocx_memory::hand(value as usize)"));
        assert!(!module.contains("hand(fallback"), "a box only passed through isn't handed over");
        let host = host(SOURCE).unwrap();
        assert!(host.contains("let key = str_in(&app, key, key_len)?; Ok(entered(&mut app, || engine::roc_row_set(list, key, box_in(value), same != 0))? as u32)"), "{host}");
        assert!(host.contains("record_out(&mut app, into, size, &record)"));
    }

    #[test]
    fn a_type_with_no_way_across_stops_the_build() {
        let why = module("pub extern \"C\" fn roc_new(all: RocList<u8>) {}").unwrap_err();
        assert!(why.contains("roc_new") && why.contains("RocList"), "{why}");
        assert!(module("fn none() {}").is_err());
    }

    /// Every function web/platform declares is hosted: written by the bridge or by hand.
    #[test]
    fn every_hosted_function_of_the_platform_crosses() {
        let repo = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");
        let header = std::fs::read_to_string(format!("{repo}/web/platform/main.roc")).unwrap();
        let source = std::fs::read_to_string(format!("{repo}/engine/src/hosted.rs")).unwrap();
        let mut declared: Vec<String> = header
            .lines()
            .filter(|line| line.contains(": Host."))
            .filter_map(|line| line.trim().strip_prefix('"')?.split('"').next().map(String::from))
            .collect();
        let mut crossed: Vec<String> =
            read(&source).unwrap().iter().map(|each| format!("roc_{}", each.name)).collect();
        crossed.extend(BY_HAND.map(String::from));
        declared.sort();
        crossed.sort();
        assert_eq!(declared, crossed);
    }
}
