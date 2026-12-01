//! Live updates left out of this build (the engine without its `live` feature: a browser's wasm for
//! an app whose code rocx build found no `Endpoint.listen!`, `subscribe!`, `say!` or `resync!` in,
//! rocx-cli/Static.roc's `features!`). live.rs's calls, each doing nothing; one that an app makes
//! says on the console that rocx build left it out, so a feature it missed shows at once.

use crate::abi::RocErasedCallable;
use crate::platform::{Answered, Heard};
use crate::prelude::*;

#[derive(Default)]
pub struct Live {}

pub fn set_first_wait(_engine: &mut crate::engine::Engine, _ms: u64) {}

fn left_out(what: &str) -> String {
    format!(
        "rocx: {what} was left out of this app's build (rocx build didn't find it in the app's code)"
    )
}

pub fn listen(url: String, runner: RocErasedCallable) {
    crate::roc::release(runner);
    crate::log(crate::Level::Error, &left_out(&format!("Endpoint.listen!({url})")));
}

pub fn cleanup(_id: u64) {}

pub fn subscribe(url: String, runner: RocErasedCallable) -> Result<(), String> {
    crate::roc::release(runner);
    Err(left_out(&format!("Endpoint.subscribe!({url})")))
}

pub fn say(url: String, _said: String) {
    crate::log(crate::Level::Error, &left_out(&format!("Endpoint.say!({url})")));
}

pub fn resync(url: String) {
    crate::log(crate::Level::Error, &left_out(&format!("Endpoint.resync!({url})")));
}

pub fn reconcile() {}

pub fn fired(_id: u64) -> bool {
    false
}

pub fn sent(
    _items: Vec<(String, Option<u64>)>,
    _stream: Option<u64>,
    _result: Result<Answered, String>,
) {
}

pub fn heard(_id: u64, _heard: Heard) {}

pub fn stop_all(_live: &Live, _platform: &dyn crate::Platform) {}
