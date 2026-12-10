//! A `.map`'s rows (D-071), keyed: each row made once, moved as the list changes, told its item
//! changed only when it isn't `==` the last, and gone with its key. The cases are
//! js-framework-benchmark's: create, append, update every tenth, swap two, remove one, select one,
//! replace all, clear; and an insert, a reverse and a key twice.

use super::app::*;
use super::page::Page;
use crate::dom::NodeId;

#[derive(Clone, PartialEq)]
struct Item {
    id: u64,
    label: String,
}

fn items(ids: impl IntoIterator<Item = u64>) -> Vec<Item> {
    ids.into_iter().map(|id| Item { id, label: format!("Row {id}") }).collect()
}

/// The list's markup: `<ul>{...rows!().map(|row| <li key={row.id} class:picked={…}>{row.label}</li>)}</ul>`.
fn list(rows: Signal<Vec<Item>>, picked: Signal<u64>) -> Html {
    let is_picked = selector(move || picked.get().to_string());
    el(
        "ul",
        vec![],
        vec![rows_of(
            move || rows.get(),
            |item| item.id.to_string(),
            move |item| {
                let id = item.get().id;
                el(
                    "li",
                    vec![
                        key(id.to_string()),
                        class_of("picked", move || is_picked.is(&id.to_string())),
                    ],
                    vec![text_of(move || item.get().label)],
                )
            },
        )],
    )
}

/// A page of `count` rows, on a phone or in a browser, with its list's signal and the picked row's.
fn bench(browser: bool, count: u64) -> (Page, Signal<Vec<Item>>, Signal<u64>) {
    let app = move || {
        let rows = Signal::new(items(1..=count));
        let picked = Signal::new(0);
        (list(rows, picked), (rows, picked))
    };
    let (page, (rows, picked)) =
        if browser { Page::browser_with(app) } else { Page::phone_with(app) };
    (page, rows, picked)
}

fn labels(page: &Page) -> Vec<String> {
    page.texts("li")
}

fn numbered(ids: impl IntoIterator<Item = u64>) -> Vec<String> {
    ids.into_iter().map(|id| format!("Row {id}")).collect()
}

/// The rows' elements a browser's page was told to move in the last step, in the document's order.
fn moved_rows(page: &Page) -> Vec<NodeId> {
    let moved = page.last_batch().moved();
    page.all("li").into_iter().filter(|row| moved.contains(row)).collect()
}

/// What the page shows of each row: its element, by its label.
fn elements(page: &Page) -> Vec<(String, NodeId)> {
    labels(page).into_iter().zip(page.all("li")).collect()
}

#[test]
fn rows_are_made_once_each_between_the_lists_comments() {
    for browser in [false, true] {
        let (page, _, _) = bench(browser, 3);
        assert_eq!(
            page.html(),
            "<ul><!--for--><!--row--><li>Row 1</li><!--/row--><!--row--><li>Row 2</li><!--/row--><!--row--><li>Row 3</li><!--/row--><!--/for--></ul>"
        );
    }
}

#[test]
fn one_item_changed_runs_that_rows_holes_alone() {
    for browser in [false, true] {
        let (page, rows, _) = bench(browser, 10);
        let before = elements(&page);
        let runs = page.runs();
        page.act(move || {
            rows.update(|mut all| {
                all[4].label = "Five".into();
                all
            })
        });
        assert_eq!(page.runs() - runs, 2, "the list read again, and the changed row's text");
        let after = elements(&page);
        assert_eq!(after[4].0, "Five");
        let kept: Vec<NodeId> = after.iter().map(|(_, node)| *node).collect();
        let was: Vec<NodeId> = before.iter().map(|(_, node)| *node).collect();
        assert_eq!(kept, was, "every row kept");
        if browser {
            let batch = page.last_batch();
            assert_eq!(batch.texts_set().len(), 1, "one text patched: {batch:?}");
            assert!(batch.moved().is_empty() && batch.made().is_empty(), "{batch:?}");
        }
    }
}

#[test]
fn every_tenth_updated_patches_those_rows_alone() {
    let (page, rows, _) = bench(true, 30);
    page.act(move || {
        rows.update(|all| {
            all.into_iter()
                .enumerate()
                .map(|(at, item)| {
                    if at % 10 == 0 {
                        Item { label: format!("{} !!!", item.label), ..item }
                    } else {
                        item
                    }
                })
                .collect()
        })
    });
    let shown = labels(&page);
    assert_eq!(
        (shown[0].as_str(), shown[10].as_str(), shown[20].as_str()),
        ("Row 1 !!!", "Row 11 !!!", "Row 21 !!!")
    );
    assert_eq!(shown[1], "Row 2");
    let batch = page.last_batch();
    assert_eq!(batch.texts_set().len(), 3, "{batch:?}");
    assert!(batch.moved().is_empty() && batch.made().is_empty());
}

#[test]
fn two_rows_swapped_move_those_two_alone() {
    for browser in [false, true] {
        let (page, rows, _) = bench(browser, 20);
        let before = elements(&page);
        let runs = page.runs();
        let swap = move || {
            rows.update(|mut all| {
                all.swap(1, 18);
                all
            })
        };
        page.act(swap);
        assert_eq!(
            page.runs() - runs,
            1,
            "the list alone: the items are the same, only their places changed"
        );
        let after = elements(&page);
        assert_eq!(
            (&after[1], &after[18]),
            (&before[18], &before[1]),
            "the rows themselves, swapped"
        );
        for at in (0..20).filter(|at| *at != 1 && *at != 18) {
            assert_eq!(after[at], before[at]);
        }
        if browser {
            assert_eq!(moved_rows(&page), [before[18].1, before[1].1], "those two moved, no other");
        }
        page.act(swap);
        assert_eq!(elements(&page), before, "swapped back");
    }
}

#[test]
fn rows_appended_inserted_and_removed_leave_the_others_where_they_are() {
    for browser in [false, true] {
        let (page, rows, _) = bench(browser, 5);
        let before = elements(&page);
        page.act(move || rows.update(|all| all.into_iter().chain(items(6..=7)).collect()));
        assert_eq!(labels(&page), numbered(1..=7));
        assert_eq!(elements(&page)[..5], before[..], "the first five kept");
        // One in front, and one between.
        page.act(move || {
            rows.update(|all| {
                let mut all: Vec<Item> = items([0]).into_iter().chain(all).collect();
                all.insert(3, Item { id: 100, label: "Between".into() });
                all
            })
        });
        assert_eq!(
            labels(&page),
            ["Row 0", "Row 1", "Row 2", "Between", "Row 3", "Row 4", "Row 5", "Row 6", "Row 7"]
        );
        if browser {
            assert_eq!(moved_rows(&page), [], "no row moved");
        }
        // The second taken out.
        let kept = elements(&page);
        page.act(move || {
            rows.update(|mut all| {
                all.remove(1);
                all
            })
        });
        let after = elements(&page);
        assert_eq!(
            labels(&page),
            ["Row 0", "Row 2", "Between", "Row 3", "Row 4", "Row 5", "Row 6", "Row 7"]
        );
        assert_eq!(after[0], kept[0]);
        assert_eq!(after[1..], kept[2..], "the rest kept, in their places");
    }
}

#[test]
fn a_list_reversed_keeps_its_rows() {
    let (page, rows, _) = bench(true, 6);
    let before = elements(&page);
    page.act(move || rows.update(|all| all.into_iter().rev().collect()));
    let after = elements(&page);
    let reversed: Vec<(String, NodeId)> = before.into_iter().rev().collect();
    assert_eq!(after, reversed);
    assert_eq!(page.last_batch().made(), vec![], "nothing made");
    assert_eq!(moved_rows(&page).len(), 5, "all but one moved");
}

#[test]
fn every_row_replaced_makes_them_anew_and_clears_the_old_at_once() {
    let (page, rows, _) = bench(true, 10);
    let before: Vec<NodeId> = page.all("li");
    page.act(move || rows.set(items(11..=20)));
    assert_eq!(labels(&page), numbered(11..=20));
    let after = page.all("li");
    assert!(after.iter().all(|node| !before.contains(node)), "every row made anew");
    let batch = page.last_batch();
    assert!(
        batch.0.iter().any(|op| matches!(op, super::page::Op::Clear(..))),
        "the old rows taken off with one CLEAR: {batch:?}"
    );
}

#[test]
fn a_list_cleared_shows_nothing_and_its_rows_run_no_more() {
    for browser in [false, true] {
        let (page, rows, picked) = bench(browser, 10);
        page.act(move || rows.set(Vec::new()));
        assert_eq!(page.html(), "<ul><!--for--><!--fallback--><!--/fallback--><!--/for--></ul>");
        let runs = page.runs();
        page.act(move || picked.set(3));
        assert_eq!(page.runs() - runs, 1, "the selector alone: no row is left to tell");
        page.act(move || rows.set(items(1..=2)));
        assert_eq!(labels(&page), numbered(1..=2));
    }
}

#[test]
fn a_pick_runs_the_selector_and_the_two_rows_it_leaves_and_comes_to() {
    let (page, _, picked) = bench(true, 20);
    let runs = page.runs();
    page.act(move || picked.set(1));
    assert_eq!(page.runs() - runs, 2, "the selector, and row 1's class");
    assert_eq!(page.texts("li.picked"), ["Row 1"]);
    let runs = page.runs();
    page.act(move || picked.set(7));
    assert_eq!(page.runs() - runs, 3, "the selector, the row it leaves and the row it comes to");
    assert_eq!(page.texts("li.picked"), ["Row 7"]);
}

#[test]
fn a_key_twice_is_two_rows() {
    let (page, rows, _) = bench(false, 0);
    let twice = vec![
        Item { id: 1, label: "First".into() },
        Item { id: 1, label: "Again".into() },
        Item { id: 2, label: "Other".into() },
    ];
    page.act(move || rows.set(twice.clone()));
    assert_eq!(labels(&page), ["First", "Again", "Other"]);
    let before = elements(&page);
    page.act(move || {
        rows.update(|mut all| {
            all.remove(0);
            all
        })
    });
    assert_eq!(labels(&page), ["Again", "Other"], "the second of the two is the first now");
    assert_eq!(elements(&page)[1], before[2], "the other kept");
}

#[test]
fn a_list_read_again_sends_a_box_for_its_new_rows_alone() {
    let (page, rows, _) = bench(true, 10);
    assert_eq!(rows_sent(), 10);
    page.act(move || {
        rows.update(|mut all| {
            all[2].label = "Three".into();
            all
        })
    });
    assert_eq!(
        rows_sent(),
        10,
        "a row the page shows is its key alone, its item changed or not (D-197)"
    );
    page.act(move || rows.update(|all| all.into_iter().chain(items(11..=12)).collect()));
    assert_eq!(rows_sent(), 12, "and a new one its key and its box");
}

#[test]
fn rows_made_and_cleared_leave_nothing_allocated() {
    for browser in [false, true] {
        let (page, rows, picked) = bench(browser, 0);
        let start = page.live();
        for round in 0..3 {
            // More rows than the engine sweeps at once: the rest at the next idle moment.
            page.act(move || rows.set(items(1..=100)));
            page.act(move || picked.set(round + 1));
            page.act(move || rows.update(|all| all.into_iter().skip(50).collect()));
            page.act(move || rows.set(Vec::new()));
        }
        page.act(move || picked.set(0));
        assert_eq!(page.live(), start, "made and cleared three times, nothing left");
    }
}

/// A row whose root is markup, as rocx writes it: a template's copy (D-084).
fn templated(rows: Signal<Vec<Item>>, refused: bool) -> Html {
    if refused {
        crate::engine::refuse_templates();
    }
    el(
        "ul",
        vec![],
        vec![rows_of(
            move || rows.get(),
            |item| item.id.to_string(),
            move |item| {
                let id = item.get().id;
                let label = item.clone();
                template(
                    "row",
                    el(
                        "li",
                        vec![
                            literal("class", "row"),
                            attr("data-id", id.to_string()),
                            key(id.to_string()),
                        ],
                        vec![
                            el(
                                "span",
                                vec![],
                                vec![text("#"), text_of(move || item.index().to_string())],
                            ),
                            text(" "),
                            el(
                                "a",
                                vec![literal("href", "#")],
                                vec![text_of(move || label.get().label)],
                            ),
                        ],
                    ),
                )
            },
        )],
    )
}

#[test]
fn rows_copied_from_a_template_are_what_elements_make() {
    let shown = |refused: bool| {
        let (page, rows) = Page::browser_with(move || {
            let rows = Signal::new(items(1..=3));
            (templated(rows, refused), rows)
        });
        let first = page.last_batch();
        page.act(move || rows.update(|all| all.into_iter().chain(items(4..=5)).collect()));
        page.act(move || {
            rows.update(|mut all| {
                all.swap(0, 4);
                all[2].label = "Third".into();
                all
            })
        });
        (page.html(), first, page)
    };
    let (copied, first, page) = shown(false);
    let ops = |op: fn(&super::page::Op) -> bool| first.0.iter().filter(|each| op(each)).count();
    assert_eq!(ops(|op| matches!(op, super::page::Op::Template(..))), 1, "one skeleton, the row's");
    assert_eq!(ops(|op| matches!(op, super::page::Op::Clone(..))), 3, "each row a copy of it");
    drop(page);
    let (built, _, _) = shown(true);
    assert_eq!(copied, built);
    assert!(copied.starts_with(r##"<ul><!--for--><!--row--><li class="row" data-id="5"><span>#0</span> <a href="#">Row 5</a></li><!--/row-->"##), "{copied}");
    assert!(copied.contains(r##"<a href="#">Third</a>"##), "{copied}");
}
