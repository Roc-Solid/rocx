// The way across to the app's module (native/bridge), the host's half of an app, and the fingerprint of the platform the module
// must be built for (`FINGERPRINT`): web/platform's header and its hosted functions (main.roc,
// Host.roc) and the Roc compiler's version, as rocx dev computes it for each build
// (rocx-cli/Dev.roc, `android_fingerprint!`): FNV-1a, 64 bits, in hex, of the three joined by NULs. A dev client refuses a module built for another.
use std::path::PathBuf;

fn main() {
    let repo = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("../..");
    // The hosted functions as the app's module reaches them (machine.rs's `imports`).
    let hosted = repo.join("engine/src/hosted.rs");
    println!("cargo:rerun-if-changed={}", hosted.display());
    let written =
        rocx_bridge::host(&std::fs::read_to_string(&hosted).expect("the engine's hosted.rs"))
            .unwrap_or_else(|why| panic!("{why}"));
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap());
    std::fs::write(out.join("hosted.rs"), written).expect("hosted.rs written");
    // The host's half of an app (native/module), which rocx links before it builds a host; none where
    // cargo alone builds this crate, whose machine then runs no app.
    let half = repo.join("native/module/target/half.wasm");
    println!("cargo:rerun-if-changed={}", half.display());
    std::fs::write(out.join("half.wasm"), std::fs::read(&half).unwrap_or_default())
        .expect("half.wasm written");
    let platform = repo.join("web/platform");
    let read = |name: &str| {
        let path = platform.join(name);
        println!("cargo:rerun-if-changed={}", path.display());
        std::fs::read_to_string(path).unwrap_or_default()
    };
    let (main, host) = (read("main.roc"), read("Host.roc"));
    let active = repo.join(".tools/roc-active");
    println!("cargo:rerun-if-changed={}", active.display());
    println!("cargo:rerun-if-env-changed=ROC");
    let roc =
        if active.exists() { Some(active) } else { std::env::var("ROC").ok().map(PathBuf::from) };
    let version = roc
        .and_then(|roc| std::process::Command::new(roc).arg("version").output().ok())
        .map(|out| String::from_utf8_lossy(&out.stdout).trim().to_string())
        .unwrap_or_else(|| "unknown".into());
    let joined = [main.as_str(), host.as_str(), version.as_str()].join("\0");
    let mut hash: u64 = 0xcbf29ce484222325;
    for byte in joined.bytes() {
        hash ^= byte as u64;
        hash = hash.wrapping_mul(0x100000001b3);
    }
    println!("cargo:rustc-env=ROCX_FINGERPRINT={hash:x}");
    println!("cargo:rustc-env=ROCX_ROC_VERSION={version}");
}
