//! rocx-engine: one engine for every front end (spike/one-engine/PLAN.md). Roc's hosted calls
//! (web/platform's `Host.roc`), the reactive engine (`engine.rs`: signals, memos, effects, owners,
//! `<Loading>` and `<Errored>`, rows; templates in `engine/templates.rs`), the markup's reader, the
//! document it builds (`dom.rs`, with the comments' labels the server writes), navigation and
//! channels (`nav.rs`, `live.rs`), actions and submissions (`engine/submissions.rs`), transitions'
//! (`engine/motion.rs`) and glides' decisions, events' dispatch and head tags.
//!
//! It is one thread and makes no OS calls: what isn't its own (a request, a stream, a timer, the
//! clock, a log line, focus and scroll, `Browser.call!`, what a browser does by itself) is asked of
//! a `Platform` (`platform.rs`), and what happened comes back through its entry points
//! (`engine::answered`, `engine::fired`, `live::heard`, `engine::dispatch`). Without the `std`
//! feature it is no_std + alloc and builds for wasm32-unknown-unknown.
//!
//! Its state is one `engine::Engine` per render: the thread's current one, taken out and put back
//! (`engine::take`, `engine::put`) as a server's interleaved renders need; a phone and a browser have
//! one. Under it, each front end applies the document's changes its own way: rocx-native (native/core)
//! makes a phone's views of it, the browser's JavaScript applies its ops (`Dom::ops`) to the DOM, the
//! server writes it as HTML (`server.rs`, the `server` feature: the engine's server mode).
//!
//! Its behaviour is tested without a browser (`tests/`, `just test-engine`): a page of a stand-in
//! for the app's Roc (`tests/app.rs`: the markup, signals, memos, effects and rows as Roc's
//! `Html.serialize!` and `Solid.roc` send them, in Roc's own boxes) runs on the engine's document,
//! and a test reads what it shows, the ops a browser is sent, and how many computations ran. A bug
//! fixed in the engine gets one of those first.

#![cfg_attr(not(feature = "std"), no_std)]

extern crate alloc;

// First: its `local!` is every module's.
#[macro_use]
mod slot;
#[allow(clippy::all, clippy::undocumented_unsafe_blocks, unsafe_op_in_unsafe_fn)]
// rustfmt leaves the glue as `just glue` writes it, which `just glue-check` compares.
#[rustfmt::skip]
#[path = "roc_platform_abi.rs"]
pub mod abi;
pub mod dom;
pub mod engine;
pub mod forms;
pub mod fx;
#[cfg(not(feature = "machine"))]
mod hosted;
#[cfg(feature = "machine")]
pub mod hosted;
pub mod html;
pub mod json;
#[cfg(feature = "live")]
pub mod live;
#[cfg(not(feature = "live"))]
#[path = "live_out.rs"]
pub mod live;
mod names;
pub mod nav;
pub mod platform;
pub mod roc;
#[cfg(feature = "render")]
pub mod server;
pub mod url;

// The engine's behaviour, tested on its own document with a stand-in for the app's Roc (`tests/`):
// a build with the engine's state in a thread_local (`std`) and Roc's calls the engine's own.
#[cfg(all(test, feature = "std", not(any(feature = "server", feature = "machine"))))]
mod tests;

/// Built for a browser alone (the `browser` feature, web/host's, without `render`): a run-time branch
/// only a phone or the server takes (`Platform::defaults`, a document that records no ops) is left
/// out at build time, so a browser's wasm doesn't carry it.
pub(crate) const BROWSER: bool = cfg!(all(feature = "browser", not(feature = "render")));

pub use platform::{Answered, Fault, Heard, History, Level, Platform, Quiet, Request, Said};

/// What every module uses that a no_std crate has no prelude for.
pub(crate) mod prelude {
    pub use alloc::borrow::ToOwned;
    pub use alloc::boxed::Box;
    pub use alloc::format;
    pub use alloc::rc::Rc;
    pub use alloc::string::{String, ToString};
    pub use alloc::vec;
    pub use alloc::vec::Vec;
}

/// A log line, said by the current engine's platform (`Platform::log`); before there is one (a
/// test), on stderr with std, nowhere without. Never borrows the engine: callable anywhere.
pub fn log(level: Level, text: &str) {
    match engine::platform_now() {
        Some(platform) => platform.log(level, text),
        None => fallback_log(level, text),
    }
}

/// Where a line goes with no platform to say it.
pub fn fallback_log(level: Level, text: &str) {
    #[cfg(feature = "std")]
    std::eprintln!("{level:?}: {text}");
    #[cfg(not(feature = "std"))]
    let _ = (level, text);
}

/// A crash the engine can't go on from (out of memory, Roc ending outside a guarded call): with std,
/// the process aborts; without, a panic, which a browser's panic handler turns into a trap.
pub fn die(why: &str) -> ! {
    log(Level::Error, why);
    #[cfg(feature = "std")]
    std::process::abort();
    #[cfg(not(feature = "std"))]
    panic!("{}", why)
}
