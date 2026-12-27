//! The splitter on small modules made for each case (tests/common): what a page needs is in main
//! or its own chunks, slots and addresses stay, and each kind of reference between files works
//! when the files are run.

mod common;

use common::{ADD, Datum, Fixture, Global, LOAD, NO_ARGS, ONE_ARG, Op, invariants, node, run};
use rocx_split::app;
use rocx_split::graph::Graph;
use rocx_split::pages::{self, Missing};
use rocx_split::plan::{Home, Rules, plan};
use rocx_split::proof::{Flaw, prove};
use rocx_split::wasm::{Kind, Module, Unsupported, wanted};
use rocx_split::{Error, Options, Split, split};

/// The place in the table each app's entries get, `roc_mount` and `roc_run` (the fixture's are one
/// function, whose slot nothing else takes).
const ENTRY: usize = 1;

/// Every piece a chunk of its own: nothing is small, and a page may load any number.
fn exact() -> Options {
    Options { rules: Rules { smallest: 0, most: 99 }, names: true }
}

fn cut(fixture: &Fixture, options: Options) -> Split {
    let module = fixture.build();
    let split = split(&module, Some(pages::listed), &options).expect("the module splits");
    if options.names {
        invariants(&module, &split);
    }
    let again = rocx_split::split(&module, Some(pages::listed), &options).expect("it splits again");
    assert!(split.files() == again.files(), "the same input gives the same bytes");
    split
}

/// Two pages, each with a function of its own.
fn two_pages() -> Fixture {
    two_pages_marked(pages::MARKER)
}

fn two_pages_marked(marker: &str) -> Fixture {
    let mut fixture = Fixture::new();
    fixture.marker = marker.to_string();
    let own0 = fixture.constant("own0", 11);
    let own1 = fixture.constant("own1", 22);
    let page0 = fixture.function("page0", NO_ARGS, vec![Op::Call(own0)]);
    let page1 = fixture.function("page1", NO_ARGS, vec![Op::Call(own1)]);
    fixture.pages(&[page0, page1]);
    fixture
}

/// A body long enough that its piece isn't small under `SOME`.
fn long(value: i32) -> Vec<Op> {
    vec![Op::Raw(vec![0x01; 400]), Op::Const(value)]
}

/// Rules under which a function made with `long` is a chunk and a short one is small.
const SOME: Rules = Rules { smallest: 64, most: 3 };

#[test]
fn a_page_runs_from_main_and_its_own_chunk() {
    let split = cut(&two_pages(), exact());
    assert_eq!(split.chunks.len(), 2);
    assert_eq!(split.manifest().lines().count(), 2);
    assert!(split.chunks.iter().all(|chunk| chunk.pages.len() == 1));
    for chunk in &split.chunks {
        assert!(chunk.name.starts_with("chunk-") && chunk.name.len() == 22, "{}", chunk.name);
    }
    if node() {
        let said = run(
            &split,
            "runs",
            r#"const a = main(), b = main();
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0), traps(() => a.exports.run(1)), traps(() => b.exports.run(0)));
            pages[1].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(1));"#,
        );
        assert_eq!(said, "11 true true\n22");
    }
}

#[test]
fn a_call_into_another_chunk_goes_through_the_table() {
    let mut fixture = Fixture::new();
    let shared = fixture.constant("shared", 5);
    let own0 = fixture.constant("own0", 11);
    let page0 = fixture.function(
        "page0",
        NO_ARGS,
        vec![Op::Call(shared), Op::Call(own0), Op::Raw(vec![ADD])],
    );
    let page1 = fixture.function(
        "page1",
        NO_ARGS,
        vec![Op::Call(shared), Op::Const(1), Op::Raw(vec![ADD])],
    );
    let page2 = fixture.constant("page2", 3);
    fixture.pages(&[page0, page1, page2]);
    let split = cut(&fixture, exact());
    // Pages 0 and 1 each have a chunk, and share one; page 2 has its own.
    assert_eq!(split.chunks.len(), 4);
    assert_eq!(split.report.emit.calls_between_chunks, 2);
    assert_eq!(split.report.emit.slots_added, 1 + ENTRY);
    // No chunk imports anything but main's.
    for chunk in &split.chunks {
        let read = Module::read(&chunk.bytes).expect("a chunk reads");
        assert!(read.imports.iter().all(|import| import.module == "main"));
        assert!(read.exports.is_empty());
    }
    if node() {
        let said = run(
            &split,
            "between",
            r#"const a = main();
            // Page 0's own chunk alone links, though what it calls isn't there: the call traps.
            const [own, both] = pages[0].length && pages[0].filter((chunk) => !pages[1].includes(chunk)).concat(pages[0].filter((chunk) => pages[1].includes(chunk)));
            load(a, own);
            console.log(traps(() => a.exports.run(0)));
            load(a, both);
            console.log(a.exports.run(0), traps(() => a.exports.run(1)));
            pages[1].forEach((chunk) => chunk === both || load(a, chunk));
            console.log(a.exports.run(1));"#,
        );
        assert_eq!(said, "true\n16 true\n6");
    }
}

#[test]
fn a_call_from_main_into_a_chunk_goes_through_the_table() {
    // `wide` is small and half the pages reach it, so it joins main; what it calls is a chunk's.
    let mut fixture = Fixture::new();
    let big = fixture.function("big", NO_ARGS, long(5));
    let wide =
        fixture.function("wide", NO_ARGS, vec![Op::Call(big), Op::Const(1), Op::Raw(vec![ADD])]);
    let mut starters = Vec::new();
    for (page, callee) in [wide, wide, big].into_iter().enumerate() {
        let mut ops = long(0);
        ops.extend([Op::Call(callee), Op::Raw(vec![ADD])]);
        starters.push(fixture.function(&format!("page{page}"), NO_ARGS, ops));
    }
    starters.push(fixture.function("page3", NO_ARGS, long(9)));
    fixture.pages(&starters);
    let split = cut(&fixture, Options { rules: SOME, names: true });
    assert_eq!(split.report.plan.joined_main, 1);
    assert_eq!(split.report.emit.calls_from_main, 1);
    assert_eq!(split.report.emit.slots_added, 1 + ENTRY);
    let main = Module::read(&split.main).expect("main reads");
    assert!(main.names.values().any(|name| *name == "wide"));
    assert!(!main.names.values().any(|name| *name == "big"));
    if node() {
        let said = run(
            &split,
            "from-main",
            r#"const a = main();
            console.log(traps(() => a.exports.run(0)));
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0), traps(() => a.exports.run(3)));"#,
        );
        assert_eq!(said, "true\n6 true");
    }
}

#[test]
fn a_tail_call_into_another_chunk_goes_through_the_table_too() {
    let mut fixture = Fixture::new();
    let shared = fixture.constant("shared", 5);
    let page0 = fixture.function("page0", NO_ARGS, vec![Op::TailCall(shared)]);
    let page1 = fixture.function("page1", NO_ARGS, vec![Op::Call(shared)]);
    let page2 = fixture.constant("page2", 3);
    fixture.pages(&[page0, page1, page2]);
    let split = cut(&fixture, exact());
    assert_eq!(split.report.emit.calls_between_chunks, 2);
    // Page 0's function: no locals, the callee's slot, `return_call_indirect` of type 0 in table 0.
    let slot = Module::read(&split.main).expect("main reads").table.min - 1;
    let chunk = split.chunks.iter().find(|chunk| chunk.pages == [0]).expect("page 0's chunk");
    let body = [0, 0x41, slot as u8, 0x13, 0, 0, 0x0b];
    assert!(chunk.bytes.windows(body.len()).any(|window| window == body));
    if node() {
        let said = run(
            &split,
            "tail",
            r#"const a = main();
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0));"#,
        );
        assert_eq!(said, "5");
    }
}

#[test]
fn a_function_main_imports_is_called_through_main() {
    let mut fixture = Fixture::importing(vec![("twice", ONE_ARG)]);
    let page0 = fixture.function("page0", NO_ARGS, vec![Op::Const(21), Op::Call(0)]);
    let page1 = fixture.constant("page1", 2);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture, exact());
    // Main exports its import, under a name of its own making, and the chunk imports that.
    let main = Module::read(&split.main).expect("main reads");
    let export =
        main.exports.iter().find(|export| export.kind == Kind::Function && export.index == 0);
    let export = export.expect("the import is exported");
    let chunk = split.chunks.iter().find(|chunk| chunk.pages == [0]).expect("page 0's chunk");
    let chunk = Module::read(&chunk.bytes).expect("a chunk reads");
    assert!(
        chunk
            .imports
            .iter()
            .any(|import| import.kind == Kind::Function && import.field == export.name)
    );
    if node() {
        let said = run(
            &split,
            "imported",
            r#"const a = main({ twice: (number) => 2 * number });
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0));"#,
        );
        assert_eq!(said, "42");
    }
}

#[test]
fn data_reached_through_a_got_global_moves_and_the_global_is_copied() {
    let mut fixture = Fixture::new();
    let words = fixture.object("words", vec![Datum::Bytes(b"through the global".to_vec())]);
    let got = fixture.global(Global { mutable: false, value: 0, address_of: Some(words) });
    let page0 =
        fixture.function("page0", NO_ARGS, vec![Op::GotData(got, words), Op::Raw(LOAD.to_vec())]);
    let page1 = fixture.constant("page1", 2);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture, exact());
    let has = |bytes: &[u8]| bytes.windows(18).any(|window| window == b"through the global");
    let chunk = split.chunks.iter().find(|chunk| chunk.pages == [0]).expect("page 0's chunk");
    assert!(has(&chunk.bytes) && !has(&split.main));
    assert_eq!(split.report.emit.globals_dropped, 1);
    let chunk = Module::read(&chunk.bytes).expect("a chunk reads");
    assert_eq!((chunk.imported_globals, chunk.globals.len()), (0, 1));
    if node() {
        let said = run(
            &split,
            "got",
            r#"const a = main();
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0));"#,
        );
        assert_eq!(said, u32::from_le_bytes(*b"thro").to_string());
    }
}

#[test]
fn a_moved_function_keeps_the_slot_data_and_code_hold() {
    let mut fixture = Fixture::new();
    let in_data = fixture.constant("in_data", 33);
    let in_code = fixture.constant("in_code", 44);
    let holder = fixture.object("holder", vec![Datum::Slot(in_data)]);
    let page0 = fixture.function(
        "page0",
        NO_ARGS,
        vec![Op::Addr(holder, 0), Op::Raw(LOAD.to_vec()), Op::Indirect(NO_ARGS)],
    );
    let page1 = fixture.function("page1", NO_ARGS, vec![Op::Slot(in_code), Op::Indirect(NO_ARGS)]);
    fixture.pages(&[page0, page1]);
    let module = fixture.build();
    let whole = Module::read(&module).expect("the module reads");
    let split = cut(&fixture, exact());
    assert_eq!(split.report.emit.slots_added, ENTRY);
    // Each of the two is in a chunk, which writes it into the slot it had.
    for moved in ["in_data", "in_code"] {
        let slot_in = |file: &Module| {
            file.slots
                .iter()
                .find(|(_, function)| file.names.get(function) == Some(&moved))
                .map(|(slot, _)| *slot)
        };
        let before = slot_in(&whole).expect("it has a slot");
        let holders: Vec<u32> = split
            .chunks
            .iter()
            .filter_map(|chunk| slot_in(&Module::read(&chunk.bytes).expect("a chunk reads")))
            .collect();
        assert_eq!(holders, vec![before], "{moved}");
        assert_eq!(slot_in(&Module::read(&split.main).expect("main reads")), None);
    }
    if node() {
        let said = run(
            &split,
            "slots",
            r#"const a = main();
            pages.flat().forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0), a.exports.run(1));"#,
        );
        assert_eq!(said, "33 44");
    }
}

#[test]
fn an_exported_function_stays_in_main_with_what_it_reaches() {
    let mut fixture = Fixture::new();
    let deep = fixture.constant("deep", 3);
    let only0 =
        fixture.function("only0", NO_ARGS, vec![Op::Call(deep), Op::Const(1), Op::Raw(vec![ADD])]);
    fixture.exports.push(("only0", only0));
    let page0 = fixture.function("page0", NO_ARGS, vec![Op::Call(only0)]);
    let page1 = fixture.constant("page1", 2);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture, exact());
    let main = Module::read(&split.main).expect("main reads");
    for kept in ["only0", "deep"] {
        assert!(main.names.values().any(|name| *name == kept), "{kept} is main's");
    }
    // The page's chunk imports it by the name it was exported under: no second export.
    let chunk = split.chunks.iter().find(|chunk| chunk.pages == [0]).expect("page 0's chunk");
    let chunk = Module::read(&chunk.bytes).expect("a chunk reads");
    assert!(
        chunk.imports.iter().any(|import| import.kind == Kind::Function && import.field == "only0")
    );
    assert_eq!(main.exports.iter().filter(|export| export.kind == Kind::Function).count(), 4);
    if node() {
        let said = run(
            &split,
            "exported",
            r#"const a = main();
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(a.exports.only0(), a.exports.run(0));"#,
        );
        assert_eq!(said, "4 4");
    }
}

#[test]
fn globals_are_imported_when_they_can_change_and_copied_when_they_cannot() {
    let mut fixture = Fixture::new();
    // The stack pointer is main's import, and a chunk's from main.
    let stack = 0;
    let fixed = fixture.global(Global { mutable: false, value: 7, address_of: None });
    let changing = fixture.global(Global { mutable: true, value: 100, address_of: None });
    let peek = fixture.function("peek", NO_ARGS, vec![Op::Get(changing)]);
    fixture.exports.push(("peek", peek));
    let page0 = fixture.function(
        "page0",
        NO_ARGS,
        vec![
            Op::Const(42),
            Op::Set(changing),
            Op::Get(stack),
            Op::Const(1),
            Op::Raw(vec![ADD]),
            Op::Set(stack),
            Op::Get(fixed),
            Op::Get(stack),
            Op::Raw(vec![ADD]),
        ],
    );
    let page1 = fixture.constant("page1", 2);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture, exact());
    // Main loses the constant only the page used; its own global after it moves down one.
    assert_eq!(split.report.emit.globals_dropped, 1);
    let main = Module::read(&split.main).expect("main reads");
    assert_eq!((main.imported_globals, main.globals.len()), (1, 2));
    // The chunk imports the two that aren't constants, and has the constant again.
    let chunk = split.chunks.iter().find(|chunk| chunk.pages == [0]).expect("page 0's chunk");
    let chunk = Module::read(&chunk.bytes).expect("a chunk reads");
    assert_eq!((chunk.imported_globals, chunk.globals.len()), (2, 3));
    assert!(chunk.globals[2].constant());
    if node() {
        let said = run(
            &split,
            "globals",
            r#"const __stack_pointer = new WebAssembly.Global({ value: "i32", mutable: true }, 1000);
            const a = main({ __stack_pointer });
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(a.exports.peek(), a.exports.run(0), a.exports.peek(), __stack_pointer.value);"#,
        );
        assert_eq!(said, "100 1008 42 1001");
    }
}

#[test]
fn the_start_function_stays_in_main_under_its_new_number() {
    let mut fixture = Fixture::new();
    let state = fixture.global(Global { mutable: true, value: 1, address_of: None });
    let own0 = fixture.constant("own0", 11);
    let page0 = fixture.function("page0", NO_ARGS, vec![Op::Call(own0)]);
    let page1 = fixture.constant("page1", 2);
    // After the pages' functions, so that it is renumbered when they leave.
    let setup = fixture.constant("setup", 9);
    let init =
        fixture.function("init", NO_ARGS, vec![Op::Call(setup), Op::Set(state), Op::Const(0)]);
    let peek = fixture.function("peek", NO_ARGS, vec![Op::Get(state)]);
    fixture.exports.push(("peek", peek));
    fixture.pages(&[page0, page1]);
    // A start function takes and answers nothing: one that does is refused by the engine, so the
    // fixture's is checked through the files alone, and run as an export.
    fixture.exports.push(("init", init));
    fixture.start = Some(init);
    let module = fixture.build();
    let split = split(&module, Some(pages::listed), &exact()).expect("the module splits");
    invariants(&module, &split);
    let main = Module::read(&split.main).expect("main reads");
    let start = main.start.expect("main has the start function");
    assert_eq!(main.names.get(&start), Some(&"init"));
    assert!(start < init, "it moved down");
    assert!(main.names.values().any(|name| *name == "setup"), "what it calls is main's");
    for chunk in &split.chunks {
        assert_eq!(Module::read(&chunk.bytes).expect("a chunk reads").start, None);
    }
}

#[test]
fn custom_sections_are_left_behind_and_names_kept_when_asked() {
    let mut fixture = two_pages();
    fixture.customs =
        vec![("producers", vec![0]), ("target_features", vec![0]), ("made-up", vec![1, 2, 3])];
    let module = fixture.build();
    fn customs(bytes: &[u8]) -> Vec<&str> {
        rocx_split::wasm::custom_sections(bytes).expect("sections read")
    }
    assert_eq!(
        customs(&module),
        ["linking", "reloc.CODE", "reloc.DATA", "name", "producers", "target_features", "made-up"]
    );
    let bare =
        split(&module, Some(pages::listed), &Options { names: false, ..exact() }).expect("splits");
    let named = cut(&fixture, exact());
    for (bare, named) in
        bare.files().iter().zip(named.files()).filter(|(file, _)| file.0.ends_with(".wasm"))
    {
        let own = if bare.0 == "app.wasm" { vec![rocx_split::app::SECTION] } else { Vec::new() };
        assert_eq!(customs(&bare.1), own);
        assert_eq!(customs(&named.1), [own, vec!["name"]].concat());
        assert!(bare.1.len() < named.1.len());
    }
    // A chunk's names are its own functions' and those of what it imports.
    let chunk = named.chunks.iter().find(|chunk| chunk.pages == [1]).expect("page 1's chunk");
    let chunk = Module::read(&chunk.bytes).expect("a chunk reads");
    let names: Vec<&str> = chunk.names.values().copied().collect();
    assert_eq!(names, ["own1", "page1"]);
}

#[test]
fn a_module_with_nothing_to_move_comes_out_whole() {
    // One page; no page at all; two pages that reach the same things.
    let mut one = Fixture::new();
    let own0 = one.constant("own0", 11);
    let page0 = one.function("page0", NO_ARGS, vec![Op::Call(own0)]);
    one.pages(&[page0]);
    let mut none = Fixture::new();
    none.constant("unused", 1);
    none.pages(&[]);
    let mut same = Fixture::new();
    let shared = same.constant("shared", 5);
    let page0 = same.function("page0", NO_ARGS, vec![Op::Call(shared)]);
    let page1 = same.function("page1", NO_ARGS, vec![Op::Call(shared)]);
    same.pages(&[page0, page1]);
    for (title, fixture, pages) in [("one", one, 1), ("none", none, 0), ("same", same, 2)] {
        let module = fixture.build();
        let whole = Module::read(&module).expect("the module reads");
        // Under the rules a build uses, and with every piece a chunk.
        for options in [Options { names: true, ..Options::default() }, exact()] {
            let split = cut(&fixture, options);
            let expected = if title == "same" && options.rules.smallest == 0 { 2 } else { 0 };
            assert_eq!(split.chunks.len(), expected, "{title}");
            assert_eq!(split.manifest().lines().count(), pages, "{title}");
            if expected > 0 {
                continue;
            }
            assert!(split.manifest().lines().all(|line| line.is_empty()));
            let main = Module::read(&split.main).expect("main reads");
            assert_eq!(main.bodies.len(), whole.bodies.len());
            let mut slots = whole.slots.clone();
            slots.insert(whole.table.min, whole.imported_functions);
            assert_eq!(main.slots, slots, "and the entries' place");
            assert_eq!(main.table.min, whole.table.min + 1);
            assert_eq!(main.globals.len(), whole.globals.len());
            let names = |file: &Module| {
                file.exports.iter().map(|export| export.name.to_string()).collect::<Vec<_>>()
            };
            assert_eq!(names(&main), names(&whole));
            assert!(split.main.len() < module.len(), "smaller by the symbols and the padding");
            if node() && pages > 0 {
                assert_eq!(
                    run(&split, title, "console.log(main().exports.run(0))"),
                    if title == "one" { "11" } else { "5" }
                );
            }
        }
    }
}

#[test]
fn data_moves_with_its_page_and_keeps_its_address() {
    let mut fixture = Fixture::new();
    let words0 = fixture.object("words0", vec![Datum::Bytes(b"only page zero says this".to_vec())]);
    fixture.objects[words0].padding = 3;
    let more0 = fixture.object("more0", vec![Datum::Bytes(b"and this, next to it".to_vec())]);
    let kept = fixture.object("kept", vec![Datum::Bytes(b"every page says this".to_vec())]);
    let words1 = fixture.object("words1", vec![Datum::Bytes(b"page one's own words".to_vec())]);
    let read = |object: usize| vec![Op::Addr(object, 0), Op::Raw(LOAD.to_vec())];
    let mut ops = read(words0);
    ops.extend(read(more0));
    ops.extend(read(kept));
    ops.extend([Op::Raw(vec![ADD, ADD])]);
    let page0 = fixture.function("page0", NO_ARGS, ops);
    let mut ops = read(words1);
    ops.extend(read(kept));
    ops.extend([Op::Raw(vec![ADD])]);
    let page1 = fixture.function("page1", NO_ARGS, ops);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture, exact());
    let has = |bytes: &[u8], text: &[u8]| bytes.windows(text.len()).any(|window| window == text);
    assert!(has(&split.main, b"every page says this"));
    assert!(!has(&split.main, b"only page zero") && !has(&split.main, b"page one's own"));
    let chunk = split.chunks.iter().find(|chunk| chunk.pages == [0]).expect("page 0's chunk");
    assert!(
        has(&chunk.bytes, b"only page zero says this\0\0\0and this, next to it"),
        "neighbours, with their padding"
    );
    assert!(!has(&chunk.bytes, b"page one's own"));
    if node() {
        let word = |text: &[u8]| u32::from_le_bytes([text[0], text[1], text[2], text[3]]);
        let said = run(
            &split,
            "data",
            r#"const a = main(), b = main();
            pages[0].forEach((chunk) => load(a, chunk));
            pages[1].forEach((chunk) => load(b, chunk));
            console.log(a.exports.run(0) >>> 0, b.exports.run(1) >>> 0);"#,
        );
        let zero = word(b"only").wrapping_add(word(b"and ")).wrapping_add(word(b"ever"));
        let one = word(b"page").wrapping_add(word(b"ever"));
        assert_eq!(said, format!("{zero} {one}"));
    }
}

#[test]
fn the_pages_are_found_by_the_list_in_its_order() {
    let fixture = two_pages();
    let module = fixture.build();
    let read = Module::read(&module).expect("the module reads");
    let graph = Graph::of(&read).expect("the graph");
    let found = pages::listed(&read, &graph).expect("the pages");
    let function = |name: &str| {
        fixture.functions.iter().position(|function| function.name == name).expect(name) as u32
    };
    assert_eq!(found.len(), 2);
    for (number, page) in found.iter().enumerate() {
        // The starter, and the static callable that holds its slot.
        assert_eq!(page.entries.len(), 2);
        assert!(page.entries.contains(&function(&format!("page{number}"))));
        assert!(page.entries.iter().any(|entry| !graph.is_function(*entry)));
    }
    // The last item and its marker aren't a page: they stay in main.
    let split = cut(&fixture, exact());
    let main = Module::read(&split.main).expect("main reads");
    assert!(main.names.values().any(|name| *name == "last"));
    // A module that isn't a paged root's.
    let module = two_pages_marked("not the marker at all").build();
    let failed = split_error(&module);
    assert_eq!(failed, Error::Pages(Missing::Marker));
}

#[test]
fn a_mounted_trees_pages_come_after_the_apps_own_by_their_lists_number() {
    // The app's two pages, then a tree's two (from 2) and another's one (from 4), the lists made
    // in another order than their numbers'.
    let trees = |firsts: [usize; 2]| {
        let mut fixture = two_pages();
        let later = fixture.constant("tree page 4", 44);
        fixture.tree_pages(&[later], firsts[1]);
        let a = fixture.constant("tree page 2", 42);
        let b = fixture.constant("tree page 3", 43);
        fixture.tree_pages(&[a, b], firsts[0]);
        fixture
    };
    let fixture = trees([2, 4]);
    let module = fixture.build();
    let read = Module::read(&module).expect("the module reads");
    let graph = Graph::of(&read).expect("the graph");
    let found = pages::listed(&read, &graph).expect("the pages");
    let function = |name: &str| {
        fixture.functions.iter().position(|function| function.name == name).expect(name) as u32
    };
    assert_eq!(found.len(), 5);
    assert_eq!(
        found.iter().map(|page| page.name.as_str()).collect::<Vec<_>>(),
        ["0", "1", "2", "3", "4"]
    );
    for (number, name) in
        ["page0", "page1", "tree page 2", "tree page 3", "tree page 4"].iter().enumerate()
    {
        assert!(found[number].entries.contains(&function(name)), "page {number} is {name}");
    }
    // A list whose number isn't where the lists before it end.
    let module = trees([3, 5]).build();
    assert_eq!(split_error(&module), Error::Pages(Missing::Tree(3)));
}

fn split_error(module: &[u8]) -> Error {
    match split(module, Some(pages::listed), &exact()) {
        Ok(_) => panic!("it split"),
        Err(error) => error,
    }
}

#[test]
fn what_the_splitter_relies_on_is_checked() {
    let fixture = two_pages();
    let module = fixture.build();
    // `call own0` in page0: the instruction, then function 1 in five bytes.
    let call = [0x10, 0x81, 0x80, 0x80, 0x80, 0x00];
    let at =
        module.windows(call.len()).position(|window| window == call).expect("the call is there");
    let mut short = module.clone();
    short[at + 3] = 0x00;
    assert!(matches!(split_error(&short), Error::Field { .. }));
    let mut other = module.clone();
    other[at + 1] = 0x82;
    assert!(matches!(split_error(&other), Error::Disagrees { .. }));
    assert!(matches!(split_error(b"\0asm"), Error::Malformed { .. }));
    // A module without its relocations: main, as the splitter wrote it.
    let split = cut(&fixture, exact());
    assert_eq!(split_error(&split.main), Error::NoRelocations);
}

#[test]
fn a_plan_that_would_leave_a_page_short_fails_its_proof() {
    let fixture = two_pages();
    let module = fixture.build();
    let module = Module::read(&module).expect("the module reads");
    let graph = Graph::of(&module).expect("the graph");
    let pages = pages::listed(&module, &graph).expect("the pages");
    let function = |name: &str| {
        fixture.functions.iter().position(|function| function.name == name).expect(name)
    };
    let (run, own0, page0, page1) =
        (function("run"), function("own0"), function("page0"), function("page1"));
    let good = || plan(&module, &graph, &pages, &[], exact().rules);
    assert_eq!(prove(&graph, &pages, &[], &good()), Ok(()));
    let chunk_of = |node: usize| match good().home[node] {
        Home::Chunk(chunk) => chunk,
        Home::Main => panic!("in main"),
    };

    // A root moved out of main.
    let mut bad = good();
    bad.home[run] = Home::Chunk(0);
    assert_eq!(prove(&graph, &pages, &[], &bad), Err(Flaw::Root { node: run as u32 }));
    // A page's entry said to be another page's.
    let mut bad = good();
    bad.reach[page0] = bad.reach[page1];
    assert_eq!(prove(&graph, &pages, &[], &bad), Err(Flaw::Entry { page: 0, node: page0 as u32 }));
    // What page 0 calls, given to page 1 alone.
    let mut bad = good();
    bad.reach[own0] = bad.reach[page1];
    bad.home[own0] = bad.home[page1];
    assert_eq!(
        prove(&graph, &pages, &[], &bad),
        Err(Flaw::Reference { from: page0 as u32, to: own0 as u32 })
    );
    // The same, said honestly but put in the wrong file.
    let mut bad = good();
    bad.home[own0] = Home::Chunk(chunk_of(page1));
    assert_eq!(prove(&graph, &pages, &[], &bad), Err(Flaw::Home { node: own0 as u32 }));
    // A chunk that one of its pages no longer loads.
    let mut bad = good();
    bad.chunks.swap(0, 1);
    assert!(matches!(prove(&graph, &pages, &[], &bad), Err(Flaw::Home { .. })));
}

/// An app of `pages` pages and one function for each of `shared` (the pages that call it, and
/// whether its body is long).
fn sharing(pages: usize, shared: &[(&[usize], bool)]) -> Fixture {
    let mut fixture = Fixture::new();
    let mut callees = vec![Vec::new(); pages];
    for (number, (users, is_long)) in shared.iter().enumerate() {
        let ops = if *is_long { long(number as i32) } else { vec![Op::Const(number as i32)] };
        let function = fixture.function(&format!("shared{number}"), NO_ARGS, ops);
        users.iter().for_each(|page| callees[*page].push(function));
    }
    let mut starters = Vec::new();
    for (page, callees) in callees.into_iter().enumerate() {
        let mut ops = long(0);
        ops.extend(callees.into_iter().flat_map(|callee| [Op::Call(callee), Op::Raw(vec![ADD])]));
        starters.push(fixture.function(&format!("page{page}"), NO_ARGS, ops));
    }
    fixture.pages(&starters);
    fixture
}

fn loads(split: &Split) -> Vec<usize> {
    (0..split.pages.len())
        .map(|page| split.chunks.iter().filter(|chunk| chunk.pages.contains(&page)).count())
        .collect()
}

#[test]
fn small_chunks_are_merged_and_a_wide_one_joins_main() {
    // Six pages. A small piece two pages share is merged into a chunk; a small piece three share
    // (half the pages) joins main; a long piece two share stays a chunk.
    let fixture = sharing(6, &[(&[0, 1], false), (&[2, 3, 4], false), (&[4, 5], true)]);
    let exactly = cut(&fixture, exact());
    assert_eq!(exactly.chunks.len(), 9);
    let split = cut(&fixture, Options { rules: SOME, names: true });
    assert_eq!(split.report.plan.pieces, 9);
    assert_eq!(split.report.plan.joined_main, 1);
    assert_eq!(split.chunks.len(), 7);
    let main = Module::read(&split.main).expect("main reads");
    assert!(main.names.values().any(|name| *name == "shared1"));
    // The small piece went to one of its two pages' chunks, which the other then loads too.
    assert_eq!(loads(&split), [1, 2, 1, 1, 2, 2]);
}

#[test]
fn a_chunk_every_page_would_load_is_mains() {
    // Six pages, and three small pieces of two pages each: none is reached by half the pages, so
    // none joins main by itself, and merged they have every page between them. That chunk would
    // be a second file on every page's load: its pieces are main's, and each page loads its own
    // chunk alone.
    let fixture = sharing(6, &[(&[0, 1], false), (&[2, 3], false), (&[4, 5], false)]);
    assert_eq!(cut(&fixture, exact()).chunks.len(), 9);
    let split = cut(&fixture, Options { rules: SOME, names: true });
    assert_eq!(split.report.plan.joined_main, 0);
    assert_eq!(split.report.plan.everyones, 3);
    assert_eq!(loads(&split), [1; 6]);
    assert!(split.chunks.iter().all(|chunk| chunk.pages.len() < 6));
    let main = Module::read(&split.main).expect("main reads");
    for shared in ["shared0", "shared1", "shared2"] {
        assert!(main.names.values().any(|name| *name == shared), "{shared} is in main");
    }
    if node() {
        let said = run(
            &split,
            "everyones",
            r#"console.log(pages.map((chunks, page) => { const a = main(); chunks.forEach((chunk) => load(a, chunk)); return a.exports.run(page); }).join(" "));"#,
        );
        assert_eq!(said, "0 0 1 1 2 2");
    }
    // Whatever the rules, no chunk is every page's: here one page's chunks, limited to one, take
    // in what it shares with each of the others, until the chunk is everybody's.
    let pairs: Vec<Vec<usize>> = (1..4).map(|other| vec![0, other]).collect();
    let shared: Vec<(&[usize], bool)> = pairs.iter().map(|pair| (pair.as_slice(), true)).collect();
    let fixture = sharing(4, &shared);
    for most in [1, 2, 3] {
        let split = cut(&fixture, Options { rules: Rules { smallest: 64, most }, names: true });
        assert!(split.chunks.iter().all(|chunk| chunk.pages.len() < 4), "{most}");
        assert!(loads(&split).iter().all(|count| *count <= most), "{most}: {:?}", loads(&split));
    }
}

#[test]
fn a_page_loads_no_more_chunks_than_the_rule_says() {
    // Page 0 shares a long piece with each of five others: six chunks, until they are merged.
    let pairs: Vec<Vec<usize>> = (1..6).map(|other| vec![0, other]).collect();
    let shared: Vec<(&[usize], bool)> = pairs.iter().map(|pair| (pair.as_slice(), true)).collect();
    let fixture = sharing(6, &shared);
    assert_eq!(loads(&cut(&fixture, exact()))[0], 6);
    for most in [1, 2, 3] {
        let split = cut(&fixture, Options { rules: Rules { smallest: 64, most }, names: true });
        assert!(loads(&split).iter().all(|count| *count <= most), "{most}: {:?}", loads(&split));
        if node() {
            let said = run(
                &split,
                "most",
                r#"console.log(pages.map((chunks, page) => { const a = main(); chunks.forEach((chunk) => load(a, chunk)); return a.exports.run(page); }).join(" "));"#,
            );
            assert_eq!(said, "10 0 1 2 3 4");
        }
    }
}

#[test]
fn a_module_that_isnt_an_apps_is_refused() {
    let refused = |change: &dyn Fn(&mut Fixture)| {
        let mut fixture = two_pages();
        change(&mut fixture);
        assert_eq!(split_error(&fixture.build()), Error::Unsupported(Unsupported::App));
    };
    refused(&|fixture| fixture.exports.retain(|(name, _)| *name != "roc_mount"));
    refused(&|fixture| fixture.exports.retain(|(name, _)| *name != "roc_run"));
    refused(&|fixture| fixture.globals[0].mutable = false);
}

#[test]
fn an_app_is_one_file_when_no_pages_are_looked_for() {
    let module = two_pages().build();
    let whole = split(&module, None, &Options { names: true, ..exact() }).expect("it is written");
    invariants(&module, &whole);
    assert!(whole.chunks.is_empty() && whole.pages.is_empty());
    assert_eq!(whole.files().len(), 1, "app.wasm, and no manifest");
}

/// An object of Roc's: `env.roc_alloc` wanted weakly, a function of its own beside it.
fn object() -> Vec<u8> {
    let mut out = b"\0asm\x01\0\0\0".to_vec();
    let table = [2, 0, 0x11, 0, 0, 0x01, 1, 3, b'o', b'w', b'n'];
    let mut linking = vec![7];
    linking.extend(b"linking");
    linking.extend([2, 8, table.len() as u8]);
    linking.extend(table);
    out.extend([0, linking.len() as u8]);
    out.extend(linking);
    out
}

#[test]
fn an_objects_undefined_functions_become_imports_and_its_own_stay() {
    let object = object();
    let made = wanted(&object).expect("the object reads");
    let changed: Vec<usize> = (0..object.len()).filter(|at| object[*at] != made[*at]).collect();
    let [at] = changed[..] else { panic!("one byte changes: {changed:?}") };
    assert_eq!((object[at], made[at]), (0x11, 0x10), "undefined, and no longer weak");
}

#[test]
fn an_archives_object_is_found_whoever_wrote_it() {
    let member = |name: &str, contents: &[u8]| {
        let mut out =
            format!("{name:<16}{:<12}{:<6}{:<6}{:<8}{:<10}`\n", 0, 0, 0, 644, contents.len())
                .into_bytes();
        out.extend(contents);
        out.resize(out.len().next_multiple_of(2), b'\n');
        out
    };
    let object = object();
    // GNU's: a table of long names first. BSD's: the name before the contents, padded.
    let gnu = [b"!<arch>\n".to_vec(), member("//", b"a_long_name.o/\n"), member("/0", &object)];
    let bsd = [b"!<arch>\n".to_vec(), member("#1/8", &[b"app.o\0\0\0", &object[..]].concat())];
    for archive in [gnu.concat(), bsd.concat()] {
        assert_eq!(app::object(&archive), Ok(&object[..]));
    }
    assert!(app::object(b"!<arch>\n").is_err());
    assert!(app::object(b"no archive").is_err());
}

/// An engine's wasm of `pages` of memory and `places` in its table, exported or not.
fn engine(pages: u8, places: u8, exported: bool) -> Vec<u8> {
    let mut out = b"\0asm\x01\0\0\0".to_vec();
    out.extend([4, 4, 1, 0x70, 0, places, 5, 3, 1, 0, pages]);
    if exported {
        out.extend([7, 9, 2, 1, b'm', 2, 0, 1, b't', 1, 0]);
    }
    out
}

#[test]
fn what_an_app_runs_over_ends_below_the_app() {
    let highest = (app::DATA_AT / 65536) as u8;
    let fits = app::fits(&engine(highest, 100, true)).expect("it fits");
    assert!(fits.starts_with("engine-") && fits.len() == "engine-".len() + 16, "{fits}");
    assert_ne!(Ok(fits), app::fits(&engine(highest, 101, true)), "named by its bytes");
    assert_eq!(
        app::fits(&engine(highest + 1, 100, true)),
        Err(Error::Unsupported(Unsupported::Engine))
    );
    assert!(app::fits(&engine(1, 1, false)).is_err(), "its memory and table are given to the app");
}
