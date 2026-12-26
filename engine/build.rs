// The crash guard is C (src/guard.c, the server's too): Rust can't call `_setjmp`, and a hosted function
// that ends the running computation (a read that waits, a failure) jumps back to its guard. _setjmp
// and _longjmp are no OS calls: the engine stays one thread with nothing asked of the system.
//
// The glue's helpers that need std (its default allocators and handlers) are left out, as web/host
// leaves them out: the engine has its own (`roc.rs`).
fn main() {
    println!("cargo:rerun-if-changed=src/guard.c");
    println!("cargo::rustc-check-cfg=cfg(no_roc_std_helpers)");
    println!("cargo::rustc-cfg=no_roc_std_helpers");
    // In a browser (wasm32) a call into Roc is guarded by the page's JavaScript (a try around it:
    // web/engine.js's `js_guarded`): wasm has no setjmp. With a machine (a phone's) nothing jumps.
    if std::env::var_os("CARGO_FEATURE_MACHINE").is_none()
        && std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() != Ok("wasm32")
    {
        cc::Build::new().file("src/guard.c").opt_level(2).compile("rocx_guard");
    }
}
