// The crash guard is C (server/host/src/guard.c's): Rust can't call `setjmp`, and a hosted function
// that ends the running computation (a read that waits, a failure) jumps back to its guard. setjmp
// and longjmp are no OS calls: the engine stays one thread with nothing asked of the system.
//
// The glue's helpers that need std (its default allocators and handlers) are left out, as web/host
// leaves them out: the engine has its own (`roc.rs`).
fn main() {
    println!("cargo:rerun-if-changed=src/guard.c");
    println!("cargo::rustc-check-cfg=cfg(no_roc_std_helpers)");
    println!("cargo::rustc-cfg=no_roc_std_helpers");
    // In a browser (wasm32) a call into Roc is guarded by the page's JavaScript (a try around it),
    // as web/runtime.js guards one: wasm has no setjmp (`web.rs`, or the browser's host).
    if std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() != Ok("wasm32") {
        cc::Build::new().file("src/guard.c").opt_level(2).compile("rocx_guard");
    }
}
