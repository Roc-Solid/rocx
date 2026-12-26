//! web/platform's hosted functions (all of `Host.roc`'s), as every front end does them: each is
//! the symbol the app's Roc calls (`roc_<name>`), with the glue's C signature
//! (`roc_platform_abi.rs`), and does its work through the engine. One that may end the
//! running computation (a read that waits, a failure) is a body given to `roc::hosted`, which
//! answers `Err` with why: the jump is `roc::hosted`'s, made once the body has let go of all it
//! held.
//!
//! `live_publish!` fails, as the browser's does (it is the server's). `Browser.call!` goes to the
//! platform (`Platform::call`), and so do the clock's reads (`Platform::epoch_ms`). `request!` and
//! `status!` answer what the browser's do: nothing. Navigation (`navigate!`, `is_routing!`,
//! leaving) is nav.rs's (D-138), live updates (`listen!`, channels) live.rs's (D-140).
//!
//! On the server (the `server` feature, D-158) these are the server's symbols too: each begins by
//! saying the host's code runs (`roc::entered`, the server's preemption flag, D-057). While a page
//! renders (an engine is current, in server mode: `server.rs`) nothing is tracked or waits, no
//! effect, timer, cleanup, listen or subscription is made (their boxes let go of, the hole that
//! made them not static), no template (0), and what only the browser does (a handler's writes,
//! navigation, `Browser.call!`, submissions) is nothing or a failure, as before. Called while no
//! page renders (a handler of the server's, a job), what needs a render fails (`OUTSIDE`). The
//! server's own (`request!`, `location!`, `status!`, `fetch!`, `revalidate!`, `publish!`, the
//! clock) are server/host's, and left out here.
//!
//! With the `render` feature alone (a browser's wasm built for the tests: web/host's `render`), the
//! same server semantics hold while a server render's engine is current (`serving`, run-time), and
//! the browser's elsewhere; `request!`, `status!` and `fetch!` then answer as the server's would
//! (`Platform::asked`, the render's notes, `server::fetch`).

use crate::abi::{RocDec, RocErasedCallable as Callable, RocList, RocStr, RocStrRelease};
// The records the typed event functions answer (D-233), by the glue's names for their shapes: a
// change of shape renames them, and this stops compiling until it is followed.
use crate::abi::{
    AnonStruct5ad982a8d886ce7 as DragItem, AnonStruct5f84d6d5d59cb0ba as Point,
    AnonStruct59a8ce93a5782942 as Passing, AnonStruct94df735d0bdcd4a4 as Turn,
    AnonStruct17773ecc5f130c92 as FileGiven, AnonStruct59543370d1cc3bb6 as Viewport,
};
use crate::engine;
use crate::prelude::*;
use crate::roc::{self, Abort, given, taken};

fn failed(why: String) -> Abort {
    Abort::Failed(why, None)
}

/// A box given to the engine to keep: noted in the running call's frame (rocx-memory's `hand`), so
/// a call that ends early frees nothing the engine still holds. On the server, what a run made is
/// the page's until it is written (`roc::Hooks::run`): nothing to note. In a machine the app's half
/// notes it in its own memory (native/bridge, which finds this name in a function's body).
fn handed(boxed: Callable) -> Callable {
    #[cfg(not(any(feature = "server", feature = "machine")))]
    rocx_memory::hand(boxed as usize);
    boxed
}

/// Why a hosted function that needs a page being rendered fails without one (a server's handler,
/// a job).
#[cfg(feature = "server")]
const OUTSIDE: &str = "a signals effect outside a server render: components render in a page";

/// On the server, whether no page is being rendered on this thread now (none at all elsewhere).
#[inline(always)]
fn outside() -> bool {
    #[cfg(feature = "server")]
    return !engine::started();
    #[cfg(not(feature = "server"))]
    false
}

/// Whether these answer as the server's: a page renders once, nothing is tracked. Always on the
/// server (the `server` feature); with the `render` feature alone (a browser's wasm that can also
/// render a page as the server does, for the tests in Node: `server::render`), while the current
/// engine is a server render's; never elsewhere.
#[inline(always)]
fn serving() -> bool {
    #[cfg(feature = "server")]
    return true;
    #[cfg(all(feature = "render", not(feature = "server")))]
    return crate::server::rendering();
    #[cfg(not(feature = "render"))]
    false
}

/// Lets go of a box, for a failure with `why` (a write or a registration while no page renders, on
/// the server).
fn released(boxed: Callable, why: &str) -> Abort {
    roc::release(boxed);
    failed(why.to_string())
}

/// On the server: the running computation made something that changes (or read it), and the box
/// that would do it is let go of. A hole that did isn't static, as in the browser, where it is made.
fn let_go(boxed: Callable, read: bool) {
    engine::touch_now(read);
    roc::release(boxed);
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_keep(callable: Callable) -> u64 {
    roc::hosted(|| {
        #[cfg(feature = "server")]
        if outside() {
            return Err(released(callable, OUTSIDE));
        }
        Ok(engine::keep(handed(callable)))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_signal_new(value: Callable) -> u64 {
    roc::hosted(|| {
        #[cfg(feature = "server")]
        if outside() {
            return Err(released(value, OUTSIDE));
        }
        Ok(engine::signal_new(handed(value)))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_signal_get(id: u64) -> Callable {
    roc::hosted(|| {
        if outside() {
            return Err(failed(
                "rocx: a signal was read after the part that made it went away".into(),
            ));
        }
        engine::signal_get(id).map_err(failed)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_signal_set(id: u64, value: Callable) {
    roc::hosted(|| {
        if outside() {
            return Err(released(value, "a signal is written in a handler, not while computing"));
        }
        if let Err(value) = engine::signal_set(id, handed(value)) {
            roc::release(value);
            return Err(failed("a signal is written in a handler, not while computing".into()));
        }
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_memo_new(runner: Callable) -> u64 {
    roc::hosted(|| {
        #[cfg(feature = "server")]
        if outside() {
            return Err(released(runner, OUTSIDE));
        }
        Ok(engine::memo_new(handed(runner)))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_memo_done(value: Callable, same: bool) {
    roc::hosted(|| {
        if outside() {
            return Err(released(value, "rocx: a memo's value outside its computation"));
        }
        engine::memo_done(handed(value), same);
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_memo_last(fallback: Callable) -> Callable {
    let _host = roc::entered();
    if serving() {
        return fallback;
    }
    engine::memo_last(fallback)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_signal_latest(id: u64) -> Callable {
    roc::hosted(|| {
        if outside() {
            return Err(failed(
                "rocx: a signal was read after the part that made it went away".into(),
            ));
        }
        engine::signal_latest(id).map_err(failed)
    })
}

/// `Solid.update!` (D-094): the running handler's reads of signals give its own writes, from on to off.
#[unsafe(no_mangle)]
pub extern "C" fn roc_own_writes(on: bool) {
    let _host = roc::entered();
    if serving() {
        return;
    }
    engine::own_writes(on)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_optimistic_set(id: u64, value: Callable) {
    roc::hosted(|| {
        if outside() {
            return Err(released(
                value,
                "an optimistic value is written in a handler, not while computing",
            ));
        }
        if let Err(value) = engine::optimistic_set(id, handed(value)) {
            roc::release(value);
            return Err(failed(
                "an optimistic value is written in a handler, not while computing".into(),
            ));
        }
        Ok(())
    })
}

/// `create_optimistic_store!`'s write (D-181): a guess, held as `optimistic_set!`'s write is.
#[unsafe(no_mangle)]
pub extern "C" fn roc_guess(id: u64, value: Callable) {
    roc::hosted(|| {
        if outside() {
            return Err(released(
                value,
                "an optimistic store is written in a handler, not while computing",
            ));
        }
        if let Err(value) = engine::guess(id, handed(value)) {
            roc::release(value);
            return Err(failed(
                "an optimistic store is written in a handler, not while computing".into(),
            ));
        }
        Ok(())
    })
}

/// A store's guess held now, by its place, or `fallback` past the last. While a page renders as
/// the server's, no handler has run, so there are none.
#[unsafe(no_mangle)]
pub extern "C" fn roc_guess_at(id: u64, index: u64, fallback: Callable) -> Callable {
    let _host = roc::entered();
    if serving() || outside() {
        return fallback;
    }
    engine::guess_at(id, index, fallback)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_memo_get(id: u64) -> Callable {
    roc::hosted(|| {
        if outside() {
            return Err(failed("rocx: a memo was read before its value was in".into()));
        }
        engine::memo_get(id)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_selector_new(runner: Callable) -> u64 {
    roc::hosted(|| {
        #[cfg(feature = "server")]
        if outside() {
            return Err(released(runner, OUTSIDE));
        }
        Ok(engine::selector_new(handed(runner)))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_selector_is(id: u64, key: RocStr) -> bool {
    roc::hosted(|| {
        if outside() {
            drop(taken(key));
            return Err(failed(
                "rocx: a selector was read after the part that made it went away".into(),
            ));
        }
        engine::selector_is(id, taken(key))
    })
}

/// A template (`Html.template`, D-084): its state, by its site (`engine::template`). None on the
/// server, which renders a page's HTML once: the markup itself (0).
#[unsafe(no_mangle)]
pub extern "C" fn roc_template(site: RocStr) -> u32 {
    let _host = roc::entered();
    if serving() {
        drop(taken(site));
        return 0;
    }
    engine::template(taken(site))
}

/// On the server nothing is computed again: a refresh is for the browser.
#[unsafe(no_mangle)]
pub extern "C" fn roc_refresh(probe: Callable) {
    let _host = roc::entered();
    if serving() {
        return roc::release(probe);
    }
    engine::refresh_probe(handed(probe))
}

/// On the server nothing is pending: it renders final values, so the browser, hydrating, sees false
/// too.
#[unsafe(no_mangle)]
pub extern "C" fn roc_is_pending(probe: Callable) -> bool {
    let _host = roc::entered();
    if serving() {
        let_go(probe, true);
        return false;
    }
    engine::is_pending(handed(probe))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_fail(why: RocStr) {
    roc::hosted(|| Err(failed(taken(why))))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_event_value() -> RocStr {
    let _host = roc::entered();
    if serving() {
        return given("");
    }
    given(&engine::event_value())
}

/// The value of the event a handler runs for, as the typed event functions read it (D-233): none
/// while a page renders for a server, as `roc_event_value`'s.
fn event_text() -> String {
    if serving() { String::new() } else { engine::event_value() }
}

/// A drag's items: each its type and its value.
pub fn drag_items() -> Vec<(Vec<String>, Vec<u64>)> {
    engine::event_records(&event_text(), &["type", "value"], &[])
}

/// The files given: each its name, its type and its URL, and its size.
pub fn files_given() -> Vec<(Vec<String>, Vec<u64>)> {
    engine::event_records(&event_text(), &["name", "type", "url"], &["size"])
}

/// The first `N` integers of the event's value (`engine::event_numbers`).
fn event_numbers<T: core::str::FromStr + Default + Copy, const N: usize>() -> [T; N] {
    let numbers = engine::event_numbers::<T>(&event_text(), N);
    core::array::from_fn(|at| numbers[at])
}

/// A Dec for a share the runtime writes in `whole`ths.
fn share(parts: u64, whole: u64) -> RocDec {
    RocDec { num: engine::event_share(parts, whole) }
}

/// A list of records for Roc: each Str in them made by `given`, its one reference the list's.
fn roc_list<T: Copy>(items: &[T]) -> RocList<T> {
    // SAFETY: a shallow copy of records whose Strs nothing else holds or lets go of (each made by
    // `given` for this list alone), so the list Roc is given owns each Str's one reference.
    unsafe { RocList::from_slice(items, &roc::host()) }
}

/// `event_viewport!` (`on:viewport`): `top,left,width,height`, whole pixels.
#[unsafe(no_mangle)]
pub extern "C" fn roc_event_viewport() -> Viewport {
    let _host = roc::entered();
    let [top, left, width, height] = event_numbers::<u64, 4>();
    Viewport { height, left, top, width }
}

/// `event_passing!` (`on:passing`): `through,within`, in ten-thousandths, none past 1.
#[unsafe(no_mangle)]
pub extern "C" fn roc_event_passing() -> Passing {
    let _host = roc::entered();
    let [through, within] = event_numbers::<u64, 2>();
    Passing { through: share(through, 10_000), within: share(within, 10_000) }
}

/// `event_point!` (`on:point`): `x,y`, thousandths of the element's width and height.
#[unsafe(no_mangle)]
pub extern "C" fn roc_event_point() -> Point {
    let _host = roc::entered();
    let [x, y] = event_numbers::<u64, 2>();
    Point { x: share(x, 1_000), y: share(y, 1_000) }
}

/// `event_turn!` (`on:wheel.turn`): `x,y,dx,dy`, the place in thousandths, the turn in whole
/// pixels either way.
#[unsafe(no_mangle)]
pub extern "C" fn roc_event_turn() -> Turn {
    let _host = roc::entered();
    let [x, y] = event_numbers::<u64, 2>();
    let [_, _, dx, dy] = event_numbers::<i64, 4>();
    let pixels = |n: i64| RocDec { num: i128::from(n) * 1_000_000_000_000_000_000 };
    Turn { dx: pixels(dx), dy: pixels(dy), x: share(x, 1_000), y: share(y, 1_000) }
}

/// `event_drag_items!` (`.data`): what a drag carries, from the runtime's JSON.
#[unsafe(no_mangle)]
pub extern "C" fn roc_event_drag_items() -> RocList<DragItem> {
    let _host = roc::entered();
    let items: Vec<DragItem> = drag_items()
        .iter()
        .map(|(texts, _)| DragItem { r#type: given(&texts[0]), value: given(&texts[1]) })
        .collect();
    roc_list(&items)
}

/// `event_files!` (`.files`): the files dropped, pasted or chosen, from the runtime's JSON.
#[unsafe(no_mangle)]
pub extern "C" fn roc_event_files() -> RocList<FileGiven> {
    let _host = roc::entered();
    let files: Vec<FileGiven> = files_given()
        .iter()
        .map(|(texts, whole)| FileGiven {
            size: whole[0],
            name: given(&texts[0]),
            r#type: given(&texts[1]),
            url: given(&texts[2]),
        })
        .collect();
    roc_list(&files)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_boundary() -> u64 {
    let _host = roc::entered();
    if serving() {
        return 0;
    }
    engine::boundary()
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_problem() -> RocStr {
    let _host = roc::entered();
    if outside() {
        return given("");
    }
    given(&engine::problem())
}

/// A retry is a handler's: never on the server.
#[unsafe(no_mangle)]
pub extern "C" fn roc_retry(id: u64) {
    let _host = roc::entered();
    if serving() {
        return;
    }
    engine::retry(id)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_for_new() -> u64 {
    roc::hosted(|| {
        #[cfg(feature = "server")]
        if outside() {
            return Err(failed(OUTSIDE.into()));
        }
        Ok(engine::for_new())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_row_index(list: u64, key: RocStr) -> u64 {
    roc::hosted(|| {
        let key = taken(key);
        if outside() {
            return Err(failed(format!("rocx: no row {key} in its list")));
        }
        Ok(engine::row_index(list, key))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_row_set(list: u64, key: RocStr, value: Callable, same: bool) -> bool {
    roc::hosted(|| {
        if outside() {
            drop(taken(key));
            return Err(released(value, "rocx: a row of a list that isn't there"));
        }
        // Whether the page shows that row already: Roc then makes no box to make it again (`Html.row!`).
        Ok(roc::lent(key, |key| engine::row_set(list, key, handed(value), same)))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_row_last(list: u64, key: RocStr, fallback: Callable) -> Callable {
    let _host = roc::entered();
    if outside() {
        drop(taken(key));
        return fallback;
    }
    roc::lent(key, |key| engine::row_last(list, key, fallback))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_row_get(list: u64, key: RocStr) -> Callable {
    roc::hosted(|| {
        let key = taken(key);
        if outside() {
            return Err(failed(format!("rocx: no item for row {key}")));
        }
        engine::row_get(list, key).map_err(failed)
    })
}

/// `row_keys!` (D-232): a `.map`'s keys, each once (`engine::row_keys`). When no two are equal the
/// list Roc gave is the answer, its reference handed back; else a new list of new Strs, and the one
/// given let go of.
#[unsafe(no_mangle)]
pub extern "C" fn roc_row_keys(keys: RocList<RocStr>) -> RocList<RocStr> {
    let _host = roc::entered();
    let made = {
        let texts: Vec<&str> = keys.as_slice().iter().map(RocStr::as_str).collect();
        engine::row_keys(&texts)
    };
    let Some(made) = made else { return keys };
    let host = roc::host();
    let strings: Vec<RocStr> = made.iter().map(|key| given(key)).collect();
    // SAFETY: each Str `given` made has one reference, which the new list takes over (`from_slice`
    // copies the Strs, and nothing else lets go of them). The list Roc gave holds this function's
    // own reference (Roc's ABI), let go of once, with its Strs (`RocStrRelease`), after its texts
    // were read and copied into `made`.
    unsafe {
        let answer = RocList::from_slice(&strings, &host);
        keys.release_with::<RocStrRelease>(&host);
        answer
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_context_value(value: Callable) -> u64 {
    roc::hosted(|| {
        #[cfg(feature = "server")]
        if outside() {
            return Err(released(value, OUTSIDE));
        }
        Ok(engine::context_value(handed(value)))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_context_find(name: RocStr) -> u64 {
    let _host = roc::entered();
    let name = taken(name);
    if outside() {
        return 0;
    }
    engine::context_find(&name)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_context_get(id: u64) -> Callable {
    roc::hosted(|| {
        if outside() {
            return Err(failed("rocx: a context's value that isn't kept".into()));
        }
        engine::context_get(id).map_err(failed)
    })
}

/// The browser's: there is no request being answered. Rendering as the server does (the `render`
/// feature), the request the page answers, as the server's `request!` gives it (`Platform::asked`).
#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_request() -> RocStr {
    let _host = roc::entered();
    #[cfg(feature = "render")]
    if serving() {
        return given(&engine::platform().asked());
    }
    given("")
}

#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_location() -> RocStr {
    let _host = roc::entered();
    given(&engine::location())
}

/// `Router.page!` (D-226): which of the app's pages the document on screen is, by its number, or
/// a number past any list where it names none. A server's render has none but the one it was given
/// (a browser's build rendering as the server does, the tests').
#[unsafe(no_mangle)]
pub extern "C" fn roc_page() -> u64 {
    let _host = roc::entered();
    engine::page()
}

/// `Host.part!` (D-254): a `<Lazy>` part's code, before the part runs (`engine::lazy_part`).
/// Returns once it is in: the caller waits while it is on its way, and fails if it can't be had. A
/// server's render notes the part, for the document's bootstrap.
#[unsafe(no_mangle)]
pub extern "C" fn roc_part(name: RocStr) {
    roc::hosted(|| {
        let name = taken(name);
        engine::lazy_part(&name)
    })
}

/// `Router.set_page!` (D-226): the number of the page being rendered, noted for the document's
/// bootstrap (`data-page`); the number that is no page's (`Router.no_page`, `engine::NO_PAGE`) notes
/// none. The server's; in a browser and on a phone, nothing.
#[unsafe(no_mangle)]
pub extern "C" fn roc_set_page(_number: u64) {
    let _host = roc::entered();
    #[cfg(feature = "render")]
    if serving() {
        crate::server::notes(|render| render.page = engine::page_named(_number));
    }
}

/// The browser's: nothing (a status is the server's answer to a page). Rendering as the server
/// does, the page's status is noted (the last one said).
#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_status(_code: u16) {
    let _host = roc::entered();
    #[cfg(feature = "render")]
    if serving() {
        crate::server::notes(|render| render.status = Some(_code));
    }
}

#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_fetch(method: RocStr, url: RocStr, headers: RocStr, body: RocStr) -> RocStr {
    roc::hosted(|| {
        let (method, url, headers, body) = (taken(method), taken(url), taken(headers), taken(body));
        // Rendering as the server does: a read answered at once (`server::fetch`), as the server's
        // `fetch!` answers it.
        #[cfg(feature = "render")]
        if serving() {
            return match crate::server::fetch(&method, &url) {
                Ok(json) => Ok(given(&json)),
                Err(why) => Err(failed(why)),
            };
        }
        engine::fetch_for(&method, &url, &headers, &body).map(|json| given(&json))
    })
}

/// `Endpoint.listen!` (D-140): the endpoint's events, read as they come (`live::listen`). On the
/// server, never while it renders.
#[unsafe(no_mangle)]
pub extern "C" fn roc_listen(url: RocStr, handler: Callable) {
    roc::hosted(|| {
        if serving() {
            drop(taken(url));
            let_go(handler, false);
            return Err(failed("events are listened to from the browser (a handler's); the server renders without them".into()));
        }
        crate::live::listen(taken(url), handed(handler));
        Ok(())
    })
}

/// `Endpoint.subscribe!` (D-140): a channel, on the app's one stream (`live::subscribe`). The
/// browser's (from an effect, which the server never runs): rendering, the server subscribes to
/// nothing, and lets its handler go.
#[unsafe(no_mangle)]
pub extern "C" fn roc_subscribe(url: RocStr, handler: Callable) {
    roc::hosted(|| {
        if serving() {
            drop(taken(url));
            let_go(handler, false);
            return Ok(());
        }
        crate::live::subscribe(taken(url), handed(handler)).map_err(failed)
    })
}

/// `Endpoint.say!` (D-140): what the app says on a channel, in the next post. The browser's.
#[unsafe(no_mangle)]
pub extern "C" fn roc_say(url: RocStr, said: RocStr) {
    let _host = roc::entered();
    if serving() {
        return drop((taken(url), taken(said)));
    }
    crate::live::say(taken(url), taken(said))
}

/// `Endpoint.resync!` (D-140): a resync of a channel the app subscribes to. The browser's.
#[unsafe(no_mangle)]
pub extern "C" fn roc_resync(url: RocStr) {
    let _host = roc::entered();
    if serving() {
        return drop(taken(url));
    }
    crate::live::resync(taken(url))
}

/// The server's, as in the browser.
#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_host_live_publish(topic: RocStr, message: RocStr) {
    roc::hosted(|| {
        drop((taken(topic), taken(message)));
        Err(failed(
            "Endpoint.publish! is the server's: a page says things on a channel with Endpoint.say!"
                .into(),
        ))
    })
}

/// A timer is the browser's: rendering, the server starts none. Its handler is let go of, its id is
/// 0, and clearing it does nothing.
#[unsafe(no_mangle)]
pub extern "C" fn roc_timeout(ms: u64, handler: Callable) -> u64 {
    let _host = roc::entered();
    if serving() {
        let_go(handler, false);
        return 0;
    }
    engine::start_timer(ms, false, handed(handler))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_interval(ms: u64, handler: Callable) -> u64 {
    let _host = roc::entered();
    if serving() {
        let_go(handler, false);
        return 0;
    }
    engine::start_timer(ms, true, handed(handler))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_clear_timer(id: u64) {
    let _host = roc::entered();
    if serving() {
        return;
    }
    engine::clear_timer(id)
}

/// `on_frame!` (D-183): a handler run each frame of the display while what made it lives. Frames
/// are the browser's and the phones': rendering, the server runs none, and its box is let go of.
#[unsafe(no_mangle)]
pub extern "C" fn roc_frames(handler: Callable) {
    roc::hosted(|| {
        if serving() {
            let_go(handler, false);
            return Ok(());
        }
        engine::frames_new(handed(handler)).map_err(failed)
    })
}

#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_now_millis() -> u64 {
    let _host = roc::entered();
    engine::platform().epoch_ms()
}

#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_now_nanos() -> u64 {
    let _host = roc::entered();
    engine::platform().epoch_nanos()
}

#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_random_u64() -> u64 {
    let _host = roc::entered();
    engine::platform().random()
}

/// `ErrorLog.unwritten!`, a mistake in the app's code that the platform works around: said once for
/// each key, at warn. The server says its own on its log, by its platform's Roc.
#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_warn(key: RocStr, message: RocStr) {
    let _host = roc::entered();
    engine::warn(&taken(key), &taken(message))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_browser_call(name: RocStr, arg: RocStr) {
    roc::hosted(|| {
        let (name, arg) = (taken(name), taken(arg));
        if serving() {
            let message = format!(
                "Browser.call!(\"{name}\") is a handler's, in the browser; the server renders without it"
            );
            return Err(failed(message));
        }
        engine::browser_call(name, arg).map_err(failed)
    })
}

/// `Browser.ask!` (D-159): the page's function by that name (a phone shell's answer) asked at once,
/// outside the engine's borrow, as `now_millis` asks the clock: what it answered, as JSON, or ""
/// when nothing did. The server's render has no page, so nothing answers there.
#[unsafe(no_mangle)]
pub extern "C" fn roc_browser_ask(name: RocStr, arg: RocStr) -> RocStr {
    let _host = roc::entered();
    let (name, arg) = (taken(name), taken(arg));
    if serving() {
        return given("");
    }
    given(&engine::platform().ask(&name, &arg).unwrap_or_default())
}

/// Effects and cleanups are the browser's: on the server none runs, as in Solid's, since nothing
/// they would undo started. Their boxes are let go of.
#[unsafe(no_mangle)]
pub extern "C" fn roc_effect_new(runner: Callable) {
    roc::hosted(|| {
        if serving() {
            let_go(runner, false);
            return Ok(());
        }
        engine::effect_new(handed(runner)).map_err(failed)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_effect_options(render: bool, error_box: u64) {
    let _host = roc::entered();
    if serving() {
        return;
    }
    engine::effect_options(render, error_box)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_cleanup(runner: Callable) {
    roc::hosted(|| {
        if serving() {
            let_go(runner, false);
            return Ok(());
        }
        engine::cleanup(handed(runner)).map_err(failed)
    })
}

/// The browser's: the flash the page came with (its document's, D-138). The server's: the flash
/// Roc took from the store (`Server.flash!`), noted for the page being rendered and given back;
/// given nothing, the flash this render noted already, if any (the store gives a flash once, and a
/// page may read it in several places).
#[unsafe(no_mangle)]
pub extern "C" fn roc_flash(found: RocStr) -> RocStr {
    let _host = roc::entered();
    #[cfg(feature = "render")]
    if serving() {
        let found = taken(found);
        if found.is_empty() {
            return given(
                &crate::server::notes(|render| render.flash.clone()).flatten().unwrap_or_default(),
            );
        }
        crate::server::notes(|render| render.flash = Some(found.clone()));
        return given(&found);
    }
    drop(taken(found));
    given(&engine::flash())
}

/// The runtime's form submissions are the browser's: none on the server.
#[unsafe(no_mangle)]
pub extern "C" fn roc_action(url: RocStr) {
    let _host = roc::entered();
    if serving() {
        drop(taken(url));
        return engine::touch_now(false);
    }
    engine::action(taken(url))
}

/// `Action.on_submit!` (D-266): on the server nothing is sent, so its box is let go of.
#[unsafe(no_mangle)]
pub extern "C" fn roc_on_submit(url: RocStr, hook: Callable) {
    roc::hosted(|| {
        let url = taken(url);
        if serving() {
            let_go(hook, false);
            return Ok(());
        }
        if let Err(hook) = engine::on_submit(url, handed(hook)) {
            roc::release(hook);
            return Err(failed("Action.on_submit! is called in a component or a computation, which its function goes with: in a handler or an effect's apply, nothing would own it".into()));
        }
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_submission(url: RocStr) -> RocStr {
    let _host = roc::entered();
    if serving() {
        drop(taken(url));
        engine::touch_now(true);
        return given("");
    }
    given(&engine::submission(taken(url), false))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_submissions(url: RocStr) -> RocStr {
    let _host = roc::entered();
    if serving() {
        drop(taken(url));
        engine::touch_now(true);
        return given("");
    }
    given(&engine::submission(taken(url), true))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_submission_clear(url: RocStr) {
    let _host = roc::entered();
    if serving() {
        return drop(taken(url));
    }
    engine::submission_clear(taken(url))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_submission_drop(url: RocStr, id: u64) {
    let _host = roc::entered();
    if serving() {
        return drop(taken(url));
    }
    engine::submission_drop(taken(url), id)
}

/// An action (`Action.send!`) is sent from a handler, and no handler runs on the server.
#[unsafe(no_mangle)]
pub extern "C" fn roc_submit(
    method: RocStr,
    url: RocStr,
    content_type: RocStr,
    body: RocStr,
    input: RocStr,
) {
    roc::hosted(|| {
        if serving() {
            drop((taken(method), taken(url), taken(content_type), taken(body), taken(input)));
            return Ok(());
        }
        engine::submit(taken(method), taken(url), taken(content_type), taken(body), taken(input))
            .map_err(failed)
    })
}

/// The document's title, as a `<Title>` says it: on the server, the last one rendered is the page's.
#[unsafe(no_mangle)]
pub extern "C" fn roc_title(text: RocStr) {
    roc::hosted(|| {
        #[cfg(feature = "render")]
        if serving() {
            let title = taken(text);
            engine::touch_now(false);
            crate::server::notes(|render| render.title = Some(title));
            return Ok(());
        }
        engine::title(taken(text)).map_err(failed)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_untrack(on: bool) {
    let _host = roc::entered();
    if outside() {
        return;
    }
    engine::untrack(on)
}

/// A dev build's `Html.read_at!`, for the browser's warning: the server warns of nothing.
#[unsafe(no_mangle)]
pub extern "C" fn roc_read_at(place: RocStr) -> RocStr {
    let _host = roc::entered();
    if serving() {
        drop(taken(place));
        return given("");
    }
    given(&engine::read_at(taken(place)))
}

// ---- D-054's router actions ----

#[cfg(not(feature = "server"))]
#[unsafe(no_mangle)]
pub extern "C" fn roc_revalidate(keys: RocStr) {
    roc::hosted(|| engine::revalidate_keys(taken(keys)).map_err(failed))
}

/// A submission sent again is the browser's: nothing on the server.
#[unsafe(no_mangle)]
pub extern "C" fn roc_submission_retry(key: RocStr, id: u64) {
    let _host = roc::entered();
    if serving() {
        return drop(taken(key));
    }
    engine::submission_retry(taken(key), id)
}

// ---- Navigation (D-040, D-138) and the page's <head> (D-054) ----
//
// As the browser's (nav.rs): the route table kept, `navigate!` once the handler is done, routing
// tracked, leave listeners asked before each navigation and back. A <Meta>, <Link> or <Style> is
// kept for a front end with a <head> (`engine::head_tags`). The server's: the build's id noted for
// the page's bootstrap, nothing navigates, and a <Meta>, <Link> or <Style> is noted for the page's
// <head>.

#[unsafe(no_mangle)]
pub extern "C" fn roc_app(build: RocStr, _dev: bool, routes: RocStr) {
    let _host = roc::entered();
    #[cfg(feature = "render")]
    if serving() {
        let build = taken(build);
        drop(taken(routes));
        crate::server::notes(|render| render.build = Some(build));
        return;
    }
    let build = taken(build);
    engine::app(&taken(routes));
    engine::with(|engine| engine.nav.build = build);
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_navigate(to: RocStr, replace: bool, scroll: bool) {
    roc::hosted(|| {
        let to = taken(to);
        if serving() {
            drop(to);
            return Ok(());
        }
        engine::navigate(to, replace, scroll).map_err(failed)
    })
}

/// `Router.is_routing!`: on the server no navigation is on its way. A source in the browser, so a
/// hole that reads it isn't static.
#[unsafe(no_mangle)]
pub extern "C" fn roc_is_routing() -> bool {
    let _host = roc::entered();
    if outside() {
        return false;
    }
    engine::is_routing()
}

/// `Router.use_before_leave!`: on the server no navigation happens, so the listener is let go of
/// (what made it isn't static, as the browser's made it live).
#[unsafe(no_mangle)]
pub extern "C" fn roc_before_leave(listener: Callable) {
    roc::hosted(|| {
        if serving() {
            let_go(listener, false);
            return Ok(());
        }
        if let Err(listener) = engine::before_leave(handed(listener)) {
            roc::release(listener);
            return Err(failed("Router.use_before_leave! is called in a component or a computation, which its listener goes with: in a handler or an effect's apply, nothing would own it".into()));
        }
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_leave_prevent(id: u64) {
    let _host = roc::entered();
    if serving() {
        return;
    }
    crate::nav::prevent(id)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_leave_retry(id: u64, force: bool) {
    roc::hosted(|| {
        if serving() {
            return Ok(());
        }
        engine::leave_retry(id, force).map_err(failed)
    })
}

/// Kept for a front end with a `<head>` to show (a browser, `engine::head_tags`); a phone has none.
#[unsafe(no_mangle)]
pub extern "C" fn roc_head(key: RocStr, markup: RocStr) {
    roc::hosted(|| {
        #[cfg(feature = "render")]
        if serving() {
            let head = (taken(key), taken(markup));
            engine::touch_now(false);
            crate::server::notes(|render| render.heads.push(head));
            return Ok(());
        }
        engine::head(taken(key), taken(markup)).map_err(failed)
    })
}
