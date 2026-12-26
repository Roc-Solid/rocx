// How the NDK's clang links librocx.so: pages of 16 KB, as Android 15's phones may have, and nothing
// left undefined (a function Android 10 doesn't have is the build's error, not the phone's).
fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("android") {
        for argument in ["-Wl,-z,max-page-size=16384", "-Wl,--no-undefined", "-Wl,--build-id=none"]
        {
            println!("cargo:rustc-cdylib-link-arg={argument}");
        }
    }
}
