//! The native host's iOS half (D-158, spike/one-engine/PLAN.md's phase 2): an app's pages as UIKit views,
//! with no JavaScript and no WebView, on rocx-native (the CSS cascade, Taffy's layout, motion, the
//! views' ops) over rocx-engine (signals, memos, effects, the document, navigation, actions,
//! channels). The same ops Android's Kotlin applier walks are walked here, in Rust, through objc2.
//!
//! - `shell.rs`: the process (UIApplicationMain, the scene, the window, the controller), the
//!   shell's `rocx_native::Platform` (waking the main queue, logs, the screen's density, scrolling,
//!   focus, opening URLs, frames), touches and keys as the page's events, and scripted steps for
//!   tests (`--steps`).
//! - `applier.rs`: a batch of ops (native/core/src/native.rs) into views: boxes, text, fields,
//!   checkboxes, selects, images, SVG, scroll views, the fixed layer, a page's picture (SNAPSHOT).
//! - `text.rs`: a block's inline content as CoreText lines, measured for the host's layout
//!   (`Platform::measure`) and drawn as measured.
//! - `paint.rs`: a view's CSS paint on its CALayer (background, gradient, borders, corners, shadow).
//! - `svg.rs`: an `<svg>`'s shapes (native/core/src/svg.rs's) drawn by Core Graphics.
//! - `classes.rs`: the Objective-C classes the shell defines (its delegates, its views, the target
//!   its controls and its display link call).
//!
//! Everything runs on the main thread, as on Android and in the browser: requests, streams and
//! timers wait on threads of rocx-native's and wake the main queue, which pumps.

#[cfg(target_os = "ios")]
mod applier;
#[cfg(target_os = "ios")]
mod classes;
#[cfg(target_os = "ios")]
mod paint;
#[cfg(target_os = "ios")]
mod shell;
#[cfg(target_os = "ios")]
mod svg;
#[cfg(target_os = "ios")]
mod text;

#[cfg(target_os = "ios")]
fn main() {
    shell::main();
}

#[cfg(not(target_os = "ios"))]
fn main() {
    // Built for the Mac with the rest of native/'s workspace: nothing to run here.
    let _ = rocx_native::FINGERPRINT;
    eprintln!("rocx-ios runs on iOS: build it with native/ios/build.sh (aarch64-apple-ios-sim)");
    std::process::exit(2);
}
