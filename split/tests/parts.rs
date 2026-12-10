//! The splitter on `<Lazy>` parts (D-254), in small modules made for each case (tests/common), a
//! part written as rocx writes one: a function that names the part's marker, opened through the
//! slot in its static callable. A part is a unit of loading as a page is: its code is in chunks it
//! loads when it first shows, and the manifest names them on the line of each page that may show
//! it.

mod common;

use common::{ADD, Fixture, NO_ARGS, Op, invariants, node, open, run};
use rocx_split::graph::Graph;
use rocx_split::pages;
use rocx_split::plan::{Rules, plan};
use rocx_split::proof::{Flaw, prove};
use rocx_split::wasm::{Module, defined_functions};
use rocx_split::{Options, Split, split};

/// Every piece a chunk of its own: nothing is small, and a unit may load any number.
fn exact() -> Options {
    Options { rules: Rules { smallest: 0, most: 99 }, names: true }
}

fn cut(fixture: &Fixture) -> Split {
    let (module, host) = fixture.build();
    let options = exact();
    let split = split(&module, &host, pages::listed, &options).expect("the module splits");
    invariants(&module, &split);
    let again = rocx_split::split(&module, &host, pages::listed, &options).expect("again");
    assert!(split.files() == again.files(), "the same input gives the same bytes");
    split
}

/// The chunks a line of the manifest names: the page's own, and each part's by its name.
fn line(split: &Split, page: usize) -> (Vec<String>, Vec<(String, Vec<String>)>) {
    let manifest = split.manifest();
    let line = manifest.lines().nth(page).expect("a line for the page");
    let (own, parts) = line
        .split_once(" | ")
        .or(line.strip_prefix("| ").map(|parts| ("", parts)))
        .unwrap_or((line, ""));
    let own = own.split(' ').filter(|name| !name.is_empty()).map(String::from).collect();
    let parts = parts
        .split(' ')
        .filter(|part| !part.is_empty())
        .map(|part| {
            let (name, chunks) = part.split_once(':').expect("a part's name and chunks");
            let chunks = chunks.split(',').filter(|chunk| !chunk.is_empty());
            (name.to_string(), chunks.map(String::from).collect())
        })
        .collect();
    (own, parts)
}

/// The chunks that `part` loads, and no page.
fn of_part(split: &Split, part: usize) -> Vec<String> {
    let chunks = split.chunks.iter().filter(|chunk| chunk.parts.contains(&part));
    chunks.map(|chunk| chunk.name.clone()).collect()
}

/// Code that adds `value` to what `callable`'s part answers.
fn showing(callable: usize, value: i32) -> Vec<Op> {
    let mut ops = vec![Op::Const(value)];
    ops.extend(open(callable));
    ops.push(Op::Raw(vec![ADD]));
    ops
}

#[test]
fn a_parts_code_is_a_chunk_it_loads_when_it_shows() {
    let mut fixture = Fixture::lazy();
    let heavy = fixture.constant("heavy", 40);
    let part = fixture.part("0a1b2c3d", vec![Op::Call(heavy)]);
    let page0 = fixture.function("page0", NO_ARGS, showing(part, 2));
    let page1 = fixture.constant("page1", 7);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture);
    assert_eq!(split.parts.iter().map(|part| part.name.as_str()).collect::<Vec<_>>(), ["0a1b2c3d"]);
    assert_eq!(split.shows, [vec![0], vec![]]);
    assert_eq!(split.report.parts_left, 0);
    // Page 0's chunk, page 1's, and the part's, which no page loads.
    assert_eq!(split.chunks.len(), 3);
    let own = of_part(&split, 0);
    assert_eq!(own.len(), 1);
    assert!(split.chunks.iter().any(|chunk| chunk.name == own[0] && chunk.pages.is_empty()));
    let (page, parts) = line(&split, 0);
    assert_eq!(page.len(), 1);
    assert_eq!(parts, [("0a1b2c3d".to_string(), own.clone())]);
    assert_eq!(line(&split, 1).1, []);
    // The part's function and its callable are the part's: neither is in main or the page's chunk.
    let main = Module::read(&split.main).expect("main reads");
    assert!(!main.names.values().any(|name| *name == "part 0a1b2c3d" || *name == "heavy"));
    if node() {
        let said = run(
            &split,
            "part",
            r#"const a = main();
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(traps(() => a.exports.run(0)));
            parts[0]["0a1b2c3d"].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0));"#,
        );
        assert_eq!(said, "true\n42");
    }
}

#[test]
fn a_part_whose_host_cant_load_it_is_left_and_its_code_loads_with_the_page() {
    // No `env.js_part`: the host was built without `<Lazy>`'s feature, so nothing would load the
    // part's chunks. The part stays where it is, counted.
    let mut fixture = Fixture::new();
    let heavy = fixture.constant("heavy", 40);
    let part = fixture.part("0a1b2c3d", vec![Op::Call(heavy)]);
    let page0 = fixture.function("page0", NO_ARGS, showing(part, 2));
    let page1 = fixture.constant("page1", 7);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture);
    assert!(split.parts.is_empty());
    assert_eq!(split.report.parts_left, 1);
    assert!(split.chunks.iter().all(|chunk| chunk.parts.is_empty()));
    assert!(!split.manifest().contains('|'));
    if node() {
        let said = run(
            &split,
            "unloadable",
            r#"const a = main();
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0));"#,
        );
        assert_eq!(said, "42");
    }
}

#[test]
fn a_part_with_no_chunks_of_its_own_is_named_with_none() {
    // Small pieces, all merged into main by D-226's rules: the part's code is main's. The manifest
    // still names the part, with no chunks, so the browser knows it (and takes a part it isn't
    // told of for a mistake).
    let mut fixture = Fixture::lazy();
    let part = fixture.part("0a1b2c3d", vec![Op::Const(40)]);
    let page0 = fixture.function("page0", NO_ARGS, showing(part, 2));
    let page1 = fixture.constant("page1", 7);
    let page2 =
        fixture.function("page2", NO_ARGS, vec![Op::Const(1), Op::Const(2), Op::Raw(vec![ADD])]);
    fixture.pages(&[page0, page1, page2]);
    let (module, host) = fixture.build();
    let options = Options { names: true, ..Options::default() };
    let split = split(&module, &host, pages::listed, &options).expect("the module splits");
    assert_eq!(split.shows, [vec![0], vec![], vec![]]);
    assert!(of_part(&split, 0).is_empty(), "the part's code is in main");
    assert_eq!(line(&split, 0).1, [("0a1b2c3d".to_string(), Vec::new())]);
    assert!(split.manifest().lines().next().is_some_and(|line| line.ends_with("| 0a1b2c3d:")));
}

#[test]
fn code_a_part_shares_with_a_page_is_in_a_chunk_both_load() {
    let mut fixture = Fixture::lazy();
    let shared = fixture.constant("shared", 5);
    let part = fixture.part("0a1b2c3d", vec![Op::Call(shared)]);
    let page0 = fixture.function("page0", NO_ARGS, showing(part, 1));
    let page1 = fixture.function("page1", NO_ARGS, vec![Op::Call(shared)]);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture);
    let both = split.chunks.iter().find(|chunk| chunk.pages == [1] && chunk.parts == [0]);
    let both = both.expect("a chunk of page 1 and the part");
    let (_, parts) = line(&split, 0);
    assert!(parts[0].1.contains(&both.name), "the part names the chunk it shares");
    if node() {
        let said = run(
            &split,
            "shared",
            r#"const a = main();
            pages[0].forEach((chunk) => load(a, chunk));
            parts[0]["0a1b2c3d"].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0));
            pages[1].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(1));"#,
        );
        assert_eq!(said, "6\n5");
    }
}

#[test]
fn a_page_shows_the_parts_inside_its_parts_and_those_main_shows() {
    let mut fixture = Fixture::lazy();
    let inner = fixture.part("1111aaaa", vec![Op::Const(30)]);
    let outer = fixture.part("2222bbbb", showing(inner, 10));
    let everywhere = fixture.part("3333cccc", vec![Op::Const(100)]);
    // A root (an export) that shows a part: main's code, every page's.
    let layout = fixture.function("layout", NO_ARGS, showing(everywhere, 0));
    fixture.exports.push(("layout", layout));
    let page0 = fixture.function("page0", NO_ARGS, showing(outer, 2));
    let page1 = fixture.constant("page1", 7);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture);
    let names: Vec<&str> = split.parts.iter().map(|part| part.name.as_str()).collect();
    assert_eq!(names, ["1111aaaa", "2222bbbb", "3333cccc"]);
    assert_eq!(split.shows, [vec![0, 1, 2], vec![2]]);
    let named = |page| line(&split, page).1.into_iter().map(|(name, _)| name).collect::<Vec<_>>();
    assert_eq!(named(0), ["1111aaaa", "2222bbbb", "3333cccc"]);
    assert_eq!(named(1), ["3333cccc"]);
    if node() {
        let said = run(
            &split,
            "nested",
            r#"const a = main();
            pages[0].forEach((chunk) => load(a, chunk));
            parts[0]["2222bbbb"].forEach((chunk) => load(a, chunk));
            console.log(traps(() => a.exports.run(0)));
            parts[0]["1111aaaa"].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0), traps(() => a.exports.layout()));
            parts[1]["3333cccc"].forEach((chunk) => load(a, chunk));
            console.log(a.exports.layout());"#,
        );
        assert_eq!(said, "true\n42 true\n100");
    }
}

#[test]
fn a_marker_not_of_a_parts_shape_is_left_and_its_code_loads_with_the_page() {
    let mut fixture = Fixture::lazy();
    // Called directly, not through its slot: what calls it would call into a chunk not loaded.
    let marker = fixture.object(
        "marker",
        vec![common::Datum::Bytes(format!("{}0a1b2c3d", pages::PART_MARKER).into())],
    );
    let called = fixture.function(
        "called",
        NO_ARGS,
        vec![Op::Addr(marker, 0), Op::Raw(vec![common::DROP]), Op::Const(5)],
    );
    // Two markers in one object: which function names which can't be told.
    let twice = format!("{0}1111aaaa {0}2222bbbb", pages::PART_MARKER);
    let both = fixture.object("two markers", vec![common::Datum::Bytes(twice.into())]);
    let naming = fixture.function(
        "naming",
        NO_ARGS,
        vec![Op::Addr(both, 0), Op::Raw(vec![common::DROP]), Op::Const(1)],
    );
    // Two copies of one name.
    let one = fixture.part("3333cccc", vec![Op::Const(1)]);
    let other = fixture.part("3333cccc", vec![Op::Const(2)]);
    let mut ops = vec![Op::Call(called), Op::Call(naming), Op::Raw(vec![ADD])];
    ops.extend(open(one));
    ops.push(Op::Raw(vec![ADD]));
    ops.extend(open(other));
    ops.push(Op::Raw(vec![ADD]));
    let page0 = fixture.function("page0", NO_ARGS, ops);
    let page1 = fixture.constant("page1", 7);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture);
    assert!(split.parts.is_empty());
    assert_eq!(split.report.parts_left, 5);
    assert!(split.chunks.iter().all(|chunk| chunk.parts.is_empty()));
    assert!(!split.manifest().contains('|'));
    if node() {
        let said = run(
            &split,
            "left",
            r#"const a = main();
            pages[0].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0));"#,
        );
        assert_eq!(said, "9");
    }
}

#[test]
fn a_plan_whose_page_doesnt_show_a_part_it_opens_fails_its_proof() {
    let mut fixture = Fixture::lazy();
    let part = fixture.part("0a1b2c3d", vec![Op::Const(40)]);
    let page0 = fixture.function("page0", NO_ARGS, showing(part, 2));
    let page1 = fixture.constant("page1", 7);
    fixture.pages(&[page0, page1]);
    let (module, host) = fixture.build();
    let module = Module::read(&module).expect("the module reads");
    let host = defined_functions(&host).expect("the host reads").into_iter().collect();
    let graph = Graph::of(&module, &host).expect("the graph");
    // The graph's nodes are the module's own functions (then its data): `js_part` is imported.
    let page0 = page0 - module.imported_functions;
    let found = pages::listed(&module, &graph).expect("the pages");
    let parts = pages::parts(&module, &graph).found;
    let good = || plan(&module, &graph, &found, &parts, exact().rules);
    assert_eq!(prove(&graph, &found, &parts, &good()), Ok(()));
    // Page 0 doesn't name the part: its document wouldn't say the part's chunks.
    let mut bad = good();
    bad.shows[0].clear();
    let callable = parts[0].entries.iter().copied().find(|entry| !graph.is_function(*entry));
    let callable = callable.expect("the part's callable");
    assert_eq!(
        prove(&graph, &found, &parts, &bad),
        Err(Flaw::Reference { from: page0, to: callable })
    );
    // The part's code said to be page 0's: a part is among the units of its own entries.
    let mut bad = good();
    let function = parts[0].entries[0];
    bad.reach[function as usize] = bad.reach[page0 as usize];
    assert_eq!(prove(&graph, &found, &parts, &bad), Err(Flaw::Entry { page: 2, node: function }));
}

#[test]
fn code_every_page_that_shows_a_part_reaches_is_those_pages_not_the_parts() {
    let mut fixture = Fixture::lazy();
    let common = fixture.constant("common", 5);
    let part = fixture.part("0a1b2c3d", vec![Op::Call(common)]);
    let mut ops = vec![Op::Call(common)];
    ops.extend(showing(part, 0));
    ops.push(Op::Raw(vec![ADD]));
    let page0 = fixture.function("page0", NO_ARGS, ops);
    let page1 = fixture.constant("page1", 7);
    fixture.pages(&[page0, page1]);
    let split = cut(&fixture);
    // `common` is in page 0's chunk, which is in whenever the part shows: the part's chunk is its
    // own code alone.
    let names = |chunk: &rocx_split::Chunk| -> Vec<String> {
        let read = Module::read(&chunk.bytes).expect("a chunk reads");
        read.names.values().map(|name| name.to_string()).collect()
    };
    let page = split.chunks.iter().find(|chunk| chunk.pages == [0]).expect("page 0's chunk");
    assert!(names(page).contains(&"common".to_string()), "{:?}", names(page));
    assert!(page.parts.is_empty());
    let own: Vec<&rocx_split::Chunk> =
        split.chunks.iter().filter(|chunk| chunk.parts == [0]).collect();
    assert_eq!(own.len(), 1);
    assert_eq!(names(own[0]), ["part 0a1b2c3d"]);
    if node() {
        let said = run(
            &split,
            "theirs",
            r#"const a = main();
            pages[0].forEach((chunk) => load(a, chunk));
            parts[0]["0a1b2c3d"].forEach((chunk) => load(a, chunk));
            console.log(a.exports.run(0));"#,
        );
        assert_eq!(said, "10");
    }
}
