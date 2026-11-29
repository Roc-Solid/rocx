#!/usr/bin/env bash
# Builds an app for the iOS simulator (D-158): native UIKit views, no JavaScript, no
# WebView, no Xcode project.
#
#   native/ios/build.sh examples/hello [--origin http://127.0.0.1:8730] [--label Hello] [--opt dev] [--stories] [--release] [--trust ca.pem]
#   native/ios/build.sh <app dir> --host-only        (the shell again, the app's last Roc kept)
#
# 1. The app's browser copy (rocx generate --client), whose main.roc is the app on web/platform.
# 2. Its Roc: web/platform's arm64mac target, the app alone as an archive. Roc has no iOS target;
#    the Mac's arm64 objects are the simulator's code (Apple's arm64 calling convention is one), and
#    native/ios/build.rs re-tags their platform for the simulator as it links them.
# 3. The shell (native/ios: Rust with objc2, over native/core and engine/), linked with the app's
#    objects into one executable, by cargo for aarch64-apple-ios-sim (Apple's clang links it).
# 4. The bundle, build/<name>/<Name>.app: the executable and its Info.plist, signed ad hoc
#    (`codesign -s -`, which the simulator takes).
#
# The server (`--origin`, or the launch's `--origin`) is http:// or https:// (D-165): a release
# points at its deployment (`--origin https://app.acme.example`), whose certificate Apple's own
# check verifies (the system's roots, and any the phone's owner installed; on a simulator,
# `xcrun simctl keychain <udid> add-root-cert ca.pem`). `--trust ca.pem` makes the app trust that
# file's certificate authorities beside the phone's (a test server's, a company's own: the bundle's
# rocx/trust.pem).
#
# Run it on a simulator (`xcrun simctl`: boot, install, launch with the server's origin, screenshot):
#   xcrun simctl install <udid> native/ios/build/hello/Hello.app
#   xcrun simctl launch --stderr=/tmp/hello.log <udid> dev.rocx.example.hello --origin http://127.0.0.1:8730
#   xcrun simctl io <udid> screenshot hello.png
# The simulator shares the Mac's network: 127.0.0.1 is the Mac.
#
# Tools: Xcode (its iOS simulator SDK, clang, codesign), Rust with the aarch64-apple-ios-sim std (the
# repo's rustup toolchain in .tools/rust: `rustup target add aarch64-apple-ios-sim`), Roc
# (.tools/roc-active, or ROC).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
app=""
origin="http://127.0.0.1:8730"
label=""
opt="speed"
generate_dev=""
host_only=""
profile="debug"
target="aarch64-apple-ios-sim"
trust=""
while [ $# -gt 0 ]; do
    case "$1" in
        --origin) origin="$2"; shift 2 ;;
        # D-160: an app that asks no server for anything (its pages drawn from the app, its data on
        # the device): no address, and a request it makes fails at once, with no network.
        --no-server) origin="none"; shift ;;
        --label) label="$2"; shift 2 ;;
        --opt) opt="$2"; shift 2 ;;
        --stories) generate_dev="--dev"; shift ;;
        --host-only) host_only=1; shift ;;
        --release) profile="release"; shift ;;
        --trust) trust="$2"; shift 2 ;;
        -*) echo "build.sh: unknown option $1" >&2; exit 2 ;;
        *) app="$1"; shift ;;
    esac
done
[ -n "$app" ] || { echo "usage: native/ios/build.sh <app dir> [--origin http://127.0.0.1:8730 | --no-server] [--label name] [--opt dev] [--stories] [--release] [--trust ca.pem]" >&2; exit 2; }
if [ -n "$trust" ]; then
    grep -q -- '-----BEGIN CERTIFICATE-----' "$trust" 2>/dev/null || { echo "build.sh: --trust $trust: not a PEM file of certificates (-----BEGIN CERTIFICATE-----)" >&2; exit 2; }
fi
app="$(cd "$app" && pwd)"
name="$(basename "$app")"
[ -n "$label" ] || label="$(echo "${name:0:1}" | tr 'a-z' 'A-Z')${name:1}"
bundle_id="dev.rocx.example.$(echo "$name" | tr -cd 'a-zA-Z0-9' | tr 'A-Z' 'a-z')"
executable="$(echo "$label" | tr -cd 'a-zA-Z0-9')"
out="$here/build/$name"
started=$(date +%s)
step() { echo "build.sh: $*" >&2; }

roc="${ROC:-$(readlink -f "$repo/.tools/roc-active" 2>/dev/null || true)}"
[ -x "$roc" ] || { echo "build.sh: no Roc compiler: run \`just setup\` (or set ROC)" >&2; exit 1; }
# Rust with the simulator's std: the system's if it has it, else the repo's rustup toolchain.
rust_env=()
if ! [ -d "$(rustc --print sysroot 2>/dev/null)/lib/rustlib/$target" ]; then
    rust_env=(RUSTUP_HOME="$repo/.tools/rust/rustup" CARGO_HOME="$repo/.tools/rust/cargo" PATH="$repo/.tools/rust/cargo/bin:$PATH")
fi
mkdir -p "$out"

if [ -n "$host_only" ] && [ -f "$out/libapp-roc.a" ]; then
    step "the app's Roc as last built (--host-only)"
else
    # ---- 1. The app's browser copy ----
    step "rocx generate --client ($name)"
    "$repo/bin/rocx" generate --client "$out/client" $generate_dev "$app" >&2

    # ---- 2. Its Roc, as the Mac's objects ----
    step "roc build --target=arm64mac --opt=$opt (an archive: the app alone)"
    "$roc" build --target=arm64mac --opt="$opt" --output="$out/libapp-roc.a" "$out/client/main.roc" >&2 || [ $? -eq 2 ]
fi

# ---- 3. The shell, linked with the app ----
step "cargo build (rocx-ios, $target, $profile)"
release=()
[ "$profile" = "release" ] && release=(--release)
(
    cd "$repo/native"
    env ${rust_env[@]+"${rust_env[@]}"} \
        ROCX_APP_ARCHIVE="$out/libapp-roc.a" \
        IPHONEOS_DEPLOYMENT_TARGET=17.0 \
        SDKROOT="$(xcrun --sdk iphonesimulator --show-sdk-path)" \
        cargo build ${release[@]+"${release[@]}"} --target "$target" -p rocx-ios >&2
)

# ---- 4. The bundle ----
bundle="$out/$executable.app"
step "the bundle: $bundle"
rm -rf "$bundle"
mkdir -p "$bundle"
cp "$repo/native/target/$target/$profile/rocx-ios" "$bundle/$executable"
sed -e "s|@EXECUTABLE@|$executable|" -e "s|@BUNDLE_ID@|$bundle_id|" -e "s|@LABEL@|$label|" -e "s|@ORIGIN@|$origin|" -e "s|@PLATFORM@|iPhoneSimulator|" "$here/Info.plist" > "$bundle/Info.plist"
plutil -lint "$bundle/Info.plist" >/dev/null

# ---- 5. The app's stylesheet, compiled (D-156, as Android's) ----
# The browser's stylesheet file (`static/rocx/styles-<hash>.css`) compiled into the table the phone
# reads in place of fetching and parsing it (the bundle's rocx/<file>.rcss, which the shell hands the
# host at start): a phone that draws its pages without their documents (D-160) styles them by it.
sheets=()
for sheet in "$out"/client/static/rocx/styles-*.css; do [ -f "$sheet" ] && sheets+=("$sheet"); done
if [ ${#sheets[@]} -gt 0 ]; then
    step "the stylesheet compiled for the phone ($(basename "${sheets[0]}"))"
    (cd "$repo/native" && cargo build -q --release -p rocx-native --features dynamic --bin rocx-css >&2)
    mkdir -p "$bundle/rocx"
    for sheet in "${sheets[@]}"; do
        "$repo/native/target/release/rocx-css" "$sheet" "$bundle/rocx/$(basename "$sheet").rcss" | sed 's/^/build.sh: phone: /' >&2
    done
fi
# The certificate authorities the app trusts beside the phone's (--trust, D-165), read by the shell
# at start (the bundle's rocx/trust.pem).
if [ -n "$trust" ]; then
    step "--trust: $(basename "$trust")'s certificates ($(grep -c -- '-----BEGIN CERTIFICATE-----' "$trust")) as rocx/trust.pem"
    mkdir -p "$bundle/rocx"
    cp "$trust" "$bundle/rocx/trust.pem"
fi
codesign --force --sign - --timestamp=none "$bundle" >&2
size=$(stat -f %z "$bundle/$executable")
echo "build.sh: $bundle ($((size / 1024)) KB executable, $bundle_id) in $(( $(date +%s) - started )) s" >&2
echo "$bundle"
