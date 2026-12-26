// The hosted functions' half here (src/lib.rs's `hosted`), from the engine's (native/bridge). And the
// glue's helpers that need std are left out, as the engine's build.rs does.
use std::path::Path;

fn main() {
    println!("cargo::rustc-check-cfg=cfg(no_roc_std_helpers)");
    println!("cargo::rustc-cfg=no_roc_std_helpers");
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../engine/src/hosted.rs");
    println!("cargo:rerun-if-changed={}", source.display());
    println!("cargo:rerun-if-changed=build.rs");
    let written =
        rocx_bridge::module(&std::fs::read_to_string(source).expect("the engine's hosted.rs"))
            .unwrap_or_else(|why| panic!("{why}"));
    let out = std::env::var("OUT_DIR").expect("cargo's OUT_DIR");
    std::fs::write(Path::new(&out).join("hosted.rs"), written).expect("hosted.rs written");
}
