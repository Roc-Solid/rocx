// Links the app's Roc into the iOS shell. ROCX_APP_ARCHIVE names the app built for web/platform's
// `arm64mac` target (an archive: the app's code and its static data, Mach-O objects for arm64).
//
// Roc has no iOS target, and it needs none for the simulator: Apple's arm64 calling convention is
// the same on macOS and iOS, and the app's objects call nothing but the host (`roc_alloc`, the
// hosted functions), so the Mac's objects are the simulator's code as they are. Only their platform
// tag differs: the static data's object says macOS (LC_BUILD_VERSION, platform 1), which Apple's
// linker refuses in an iOS link, and the code's object says nothing (the linker assumes the target's
// platform, with a warning). So each object is taken out of the archive and the platform in its
// LC_BUILD_VERSION rewritten in place, to the iOS simulator's (7) or, for a device, iOS's (2), with
// iOS's minimum version: the same bytes otherwise, the command's size unchanged.
use std::path::{Path, PathBuf};

const LC_BUILD_VERSION: u32 = 0x32;
const PLATFORM_IOS: u32 = 2;
const PLATFORM_IOSSIMULATOR: u32 = 7;
/// iOS 17.0 and the iOS 27 SDK, as LC_BUILD_VERSION writes versions (xxxx.yy.zz in nibbles).
const MIN_OS: u32 = 17 << 16;
const SDK: u32 = 27 << 16;

fn main() {
    println!("cargo:rerun-if-env-changed=ROCX_APP_ARCHIVE");
    println!("cargo:rerun-if-changed=build.rs");
    let ios = std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("ios");
    let Ok(archive) = std::env::var("ROCX_APP_ARCHIVE") else { return };
    if !ios {
        return;
    }
    println!("cargo:rerun-if-changed={archive}");
    let target = std::env::var("TARGET").unwrap_or_default();
    let simulator =
        target.ends_with("-sim") || std::env::var("CARGO_CFG_TARGET_ABI").as_deref() == Ok("sim");
    let platform = if simulator { PLATFORM_IOSSIMULATOR } else { PLATFORM_IOS };
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap()).join("roc-objects");
    let _ = std::fs::remove_dir_all(&out);
    std::fs::create_dir_all(&out).expect("the objects' directory");
    let archive = std::fs::canonicalize(&archive).unwrap_or_else(|_| PathBuf::from(&archive));
    let status = std::process::Command::new("ar")
        .arg("x")
        .arg(&archive)
        .current_dir(&out)
        .status()
        .expect("ar runs");
    assert!(status.success(), "ar x {} failed", archive.display());
    let mut objects: Vec<PathBuf> = std::fs::read_dir(&out)
        .expect("the objects")
        .filter_map(|entry| entry.ok().map(|entry| entry.path()))
        .filter(|path| path.extension().is_some_and(|ext| ext == "o"))
        .collect();
    objects.sort();
    assert!(!objects.is_empty(), "{} has no objects", archive.display());
    for object in &objects {
        retag(object, platform);
        println!("cargo:rustc-link-arg={}", object.display());
    }
}

/// The object's LC_BUILD_VERSION, if it has one, says `platform` and iOS's versions.
fn retag(path: &Path, platform: u32) {
    let mut bytes = std::fs::read(path).expect("an object");
    let u32_at =
        |bytes: &[u8], at: usize| u32::from_le_bytes(bytes[at..at + 4].try_into().unwrap());
    // A 64-bit Mach-O object: its header, then `ncmds` load commands.
    assert_eq!(u32_at(&bytes, 0), 0xfeed_facf, "{} isn't a 64-bit Mach-O object", path.display());
    let commands = u32_at(&bytes, 16) as usize;
    let mut at = 32;
    for _ in 0..commands {
        let (cmd, size) = (u32_at(&bytes, at), u32_at(&bytes, at + 4) as usize);
        if cmd == LC_BUILD_VERSION {
            bytes[at + 8..at + 12].copy_from_slice(&platform.to_le_bytes());
            bytes[at + 12..at + 16].copy_from_slice(&MIN_OS.to_le_bytes());
            bytes[at + 16..at + 20].copy_from_slice(&SDK.to_le_bytes());
        }
        at += size;
    }
    std::fs::write(path, bytes).expect("the object written");
}
