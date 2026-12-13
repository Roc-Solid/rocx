//! The engine's behaviour, tested without a browser or an app: a page of a stand-in app, in Rust,
//! on an engine of its own, its document read after each step. Start here for an engine bug: its
//! test first, here, failing; then the fix.
//!
//! - `app.rs` stands in for the app's Roc: `Html` written as `Html.serialize!` writes it (a row's
//!   `template` as `Html.template!` does), and Solid's primitives (`Signal`, `memo`, `effect`,
//!   `on_cleanup`, `rows_of`, `selector`, `read`) calling the hosted functions with real Roc boxes,
//!   as web/platform's Roc calls them.
//! - `page.rs` is a page of it (`Page`): mounted as a phone mounts an app (`Page::phone`), as a
//!   browser's wasm does (`Page::browser`, its ops read back batch by batch: what was made, what was
//!   moved), or claiming a server's render (`Page::hydrating`); then clicked, typed in, its requests
//!   answered and its timers fired, each step followed by the flush a front end does. What it shows
//!   is the document as the server writes it (`Page::html`), or the text of what a selector finds.
//!
//! ```ignore
//! let page = Page::phone(|| {
//!     let count = Signal::new(0);
//!     el("button", vec![on("click", move || count.set(count.get() + 1))], vec![
//!         text_of(move || count.get().to_string()),
//!     ])
//! });
//! page.click("button");
//! assert_eq!(page.text("button"), "1");
//! ```
//!
//! The rules a test keeps, as the app's Roc does:
//!
//! - **One page at a time.** Roc's memory (rocx-memory) is the process's: a page holds a lock while
//!   it is up, so the tests that make one wait for each other, and a test that makes a second
//!   while its first is up panics (drop the first).
//! - **No assert inside the app.** The app's functions run inside the engine's calls into Roc (an
//!   `extern "C"` function): a panic there ends the test binary. Note what the app saw in a signal or
//!   a `RefCell` of the test's, and assert on it after the step.
//! - **What ends a run.** A read that waits (a request's answer, a memo's first value) or fails ends
//!   the running computation with a jump back to its guard, as Roc's does: what the app's function
//!   holds then is never dropped (a leak, in a test). Read first, then build.
//!
//! The tests are of the phones' dev client's build (`dynamic`: the app's entry points given at run
//! time, `roc::set_entries`); those of a server's render too (`render`: `hydration.rs`).

mod app;
mod page;

mod actions;
mod asked;
mod basics;
mod boundaries;
mod effects;
mod forms;
mod holes;
#[cfg(feature = "render")]
mod hydration;
mod lazy;
mod root;
mod rows;
