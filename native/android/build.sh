#!/usr/bin/env bash
# Builds an app's Android APK (D-063's spike): native views, no JavaScript, no WebView.
#
#   native/android/build.sh spike/native-apps/phone-hello [--origin http://10.0.2.2:8095 | --no-server] [--label "Phone hello"] [--opt dev] [--stories] [--handoff /auth/app]
#                           [--id dev.acme.app] [--google /auth/google] [--shrink] [--trust ca.pem]
#
# The server (`--origin`) is http:// or https:// (D-165): a release points at its deployment
# (`--origin https://app.acme.example`), whose certificate Android's own check verifies, as its
# browser does. `--trust ca.pem` makes the app trust that file's certificate authorities beside the
# phone's (a test server's, a company's own: the APK's assets/rocx/trust.pem).
#   native/android/build.sh --dev-client
#   native/android/build.sh <app dir> --host-only   (the host and shell again, the app's last Roc kept)
#   native/android/build.sh <app dir> --halves <out.dex>   (the app's phone halves for the dev client)
#
# The dev client (`--dev-client`, for `rocx dev --android`): no app in it, but the host as
# libhost.so (native/android-dev), which loads each build of an app rocx dev serves; steps 3, 5 and
# 6 alone, into native/android/build/dev-client/rocx-dev.apk (dev.rocx.devclient, "rocx dev"). It
# keeps Kotlin's library whole, for the app's halves it loads.
#
# An app's phone halves for the dev client (`--halves <out.dex>`, D-141; rocx dev runs it when the
# app's android/ folder changed): its Kotlin and their list (`dev.rocx.devhalves.DevHalves`) compiled
# against the dev client's shell (built first), into one dex, which the client loads with each build.
#
# 1. The app's browser copy (rocx generate --client), whose main.roc is the app on web/platform.
# 2. Its Roc for the phone: web/platform's arm64musl target, the app alone as an archive (Roc has no
#    Android target; its static Linux objects for arm64 are Android's ELF too).
# 3. The native host for Android (native/android with native/core), a Rust static library.
# 4. One library, lib/arm64-v8a/libapp.so: the two linked by the NDK's clang, exporting only JNI.
# 5. The Kotlin, as dex parts (D-150): the shell (native/android/app), Kotlin's library, the
#    certificate check's Kotlin half (rustls-platform-verifier's, D-165), Google's
#    account sheet (native/android/google, for an app that asks for it) and the app's phone halves
#    of its custom elements and page scripts (the Kotlin in its android/ folder, D-139, D-141). The
#    first three are made once (kotlinc, d8) and kept in native/android/build/parts/ by a hash of
#    what they are made of; an app's build compiles its own halves alone, against the shell's
#    classes, and only when they changed. Each part is a dex of the APK's (classes.dex,
#    classes2.dex, …: Android 5 and later load them all). `--shrink` makes one dex of them instead
#    (R8: Kotlin's library and the rest cut to what is used), for an APK to ship.
# 6. The app's stylesheet compiled (D-156): native/core's rocx-css makes the browser's stylesheet file
#    into the table the phone reads instead of fetching and parsing it (assets/rocx/), and prints what
#    a phone ignores of it, by the .rocx file each rule is in.
# 7. The APK: aapt2 (the manifest, the assets), the dex and the library, zipalign, apksigner with Android's debug
#    key (~/.android/debug.keystore, as Android Studio signs a debug build: made as it makes it if
#    there is none), so the APK's signing certificate is the same on every build and in every
#    checkout (what a Google Android OAuth client names, with the package).
#
# The app's own Android settings are android/app.properties in its folder (D-150), `name=value`
# lines (`#` comments): `id` (the application id, its package: what Google's Android OAuth client
# and a store know it by; without one, dev.rocx.example.<the folder's name>), `label` (its name on
# the launcher) and `google` (the path of its sign-in with Google, packages/auth's `/auth/google`,
# which the phone does with Google's own account sheet: Credential Manager, Android 14 and later;
# without it, none, and the sheet's part isn't in the APK). `--id`, `--label` and `--google` (""
# turns it off) say otherwise for a build.
# 8. The app mounted once on the Mac (native/mac), which says what a phone ignores (tags, the CSS of its <style>s).
#
# Tools: the Android SDK ($ANDROID_HOME, else ~/Library/Android/sdk: build-tools, platforms/android-36),
# the NDK ($ANDROID_NDK, else the repo's .tools/android-ndk from Nix, else the SDK's ndk/), Rust with
# the aarch64-linux-android std (the system's if it has it, else the repo's .tools/rust), Java
# ($JAVA_HOME, else Android Studio's) and kotlinc ($KOTLINC, else Android Studio's).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
app=""
origin="http://10.0.2.2:8080"
label=""
opt="speed"
dev_client=""
host_only=""
halves_out=""
# --stories: the browser copy as `rocx generate --dev` writes it (the components' stories in it), so
# the phone asks for the stylesheet a server built that way (`rocx generate --dev`, an app's own dev
# build) has: the stylesheet's name is a hash of what it holds, and the stories' styles are in it.
generate_dev=""
# --handoff: the app's server's path for signing in through a browser tab (D-144: packages/auth's
# `/auth/app`, under its `at`); "" turns it off (a provider's sign-in opens in the system's browser).
handoff="/auth/app"
# --id, --google: the app's application id and its sign-in with Google (D-150), over its
# android/app.properties'. --shrink: one dex, R8's (Kotlin's library cut to what is used).
id=""
google="-"
shrink=""
# --trust: a PEM file of certificate authorities the app trusts beside the phone's (D-165).
trust=""
while [ $# -gt 0 ]; do
    case "$1" in
        --origin) origin="$2"; shift 2 ;;
        # D-160: an app that asks no server for anything (its pages drawn from the app, its data on
        # the device): no address, and a request it makes fails at once, with no network.
        --no-server) origin="none"; shift ;;
        --id) id="$2"; shift 2 ;;
        --google) google="$2"; shift 2 ;;
        --shrink) shrink=1; shift ;;
        --trust) trust="$2"; shift 2 ;;
        --label) label="$2"; shift 2 ;;
        --opt) opt="$2"; shift 2 ;;
        --dev-client) dev_client=1; shift ;;
        --host-only) host_only=1; shift ;;
        --stories) generate_dev="--dev"; shift ;;
        --halves) halves_out="$2"; shift 2 ;;
        --handoff) handoff="$2"; shift 2 ;;
        -*) echo "build.sh: unknown option $1" >&2; exit 2 ;;
        *) app="$1"; shift ;;
    esac
done
if [ -n "$dev_client" ]; then
    name="dev-client"
    label="rocx dev"
    package="dev.rocx.devclient"
    origin=""
else
    [ -n "$app" ] || { echo "usage: native/android/build.sh <app dir> [--origin http://10.0.2.2:8080 | --no-server] [--label name] [--opt dev], or --dev-client" >&2; exit 2; }
    app="$(cd "$app" && pwd)"
    name="$(basename "$app")"
    # The app's own settings (D-150): android/app.properties, `name=value` lines.
    setting() { [ -f "$app/android/app.properties" ] && sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\(.*[^[:space:]]\)[[:space:]]*\$/\1/p" "$app/android/app.properties" | tail -1 || true; }
    [ -n "$id" ] || id="$(setting id)"
    [ -n "$label" ] || label="$(setting label)"
    [ "$google" != "-" ] || google="$(setting google)"
    [ -n "$label" ] || label="$name"
    package="${id:-dev.rocx.example.$(echo "$name" | tr -cd 'a-zA-Z0-9' | tr 'A-Z' 'a-z')}"
    echo "$package" | grep -Eq '^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$' || { echo "build.sh: \"$package\" isn't an application id (two or more names, dots between: dev.acme.app)" >&2; exit 2; }
fi
[ "$google" != "-" ] || google=
if [ -n "$trust" ]; then
    [ -z "$dev_client" ] || { echo "build.sh: --trust is an app's, not the dev client's" >&2; exit 2; }
    grep -q -- '-----BEGIN CERTIFICATE-----' "$trust" 2>/dev/null || { echo "build.sh: --trust $trust: not a PEM file of certificates (-----BEGIN CERTIFICATE-----)" >&2; exit 2; }
    trust="$(cd "$(dirname "$trust")" && pwd)/$(basename "$trust")"
fi
out="$here/build/$name"
started=$(date +%s)
step() { echo "build.sh: $*" >&2; }

# ---- Tools ----
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
build_tools="$sdk/build-tools/$(ls "$sdk/build-tools" | sort -V | tail -1)"
android_jar="$sdk/platforms/android-36/android.jar"
ndk="${ANDROID_NDK:-}"
if [ -z "$ndk" ]; then
    for candidate in "$repo"/.tools/android-ndk/libexec/android-sdk/ndk/* "$sdk"/ndk/*; do
        [ -d "$candidate/toolchains" ] && ndk="$candidate"
    done
fi
[ -n "$ndk" ] || { echo "build.sh: no NDK: see spike/native-apps/README.md (Setting up)" >&2; exit 1; }
llvm="$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin"
[ -d "$llvm" ] || llvm="$(echo "$ndk"/toolchains/llvm/prebuilt/*/bin)"
clang="$llvm/aarch64-linux-android29-clang"
java_home="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
kotlinc="${KOTLINC:-/Applications/Android Studio.app/Contents/plugins/Kotlin/kotlinc/bin/kotlinc}"
kotlin_lib="$(cd "$(dirname "$kotlinc")/../lib" && pwd)"
roc="${ROC:-$(readlink -f "$repo/.tools/roc-active" 2>/dev/null || true)}"
[ -x "$roc" ] || { echo "build.sh: no Roc compiler: run \`just setup\` (or set ROC)" >&2; exit 1; }
# Rust with the Android std: the system's if it has it, else the repo's rustup toolchain.
rust_env=()
if ! [ -d "$(rustc --print sysroot 2>/dev/null)/lib/rustlib/aarch64-linux-android" ]; then
    rust_env=(RUSTUP_HOME="$repo/.tools/rust/rustup" CARGO_HOME="$repo/.tools/rust/cargo" PATH="$repo/.tools/rust/cargo/bin:$PATH")
fi
mkdir -p "$out"

# ---- The Kotlin's dex parts (D-150) ----
# The shell, Kotlin's library and Google's account sheet are each compiled once (kotlinc, then d8,
# which shrinks nothing) and kept in native/android/build/parts/<part>-<hash>/, named by a hash of
# their sources (paths and contents) and of the tools; an app's halves are compiled alone against the
# shell's classes, into the app's build folder, again only when they changed.
parts="$here/build/parts"
kotlin_stdlib="$kotlin_lib/kotlin-stdlib.jar"
# A part's name: a hash of its files (each path, from the repo or the app, and its bytes) and of the
# tools that compile it.
digest() {
    {
        for file in "$@"; do printf '%s\n' "${file#"$repo"/}"; cat "$file"; done
        printf '%s\n' "$(basename "$build_tools")" "$(basename "$(dirname "$android_jar")")"
        cat "$kotlin_stdlib"
    } | shasum -a 256 | cut -c1-16
}
# d8: classes to dex (min API 29, nothing shrunk), into a folder. d8 can't read the Kotlin metadata
# of a kotlinc newer than itself and says so for every class, with a stack: one line for them all
# (the metadata is for Kotlin's reflection, which nothing here uses).
dex() {
    local into="$1"; shift
    mkdir -p "$into"
    "$java_home/bin/java" -cp "$build_tools/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 29 --lib "$android_jar" --output "$into" "$@" 2>&1 \
        | awk '/^Warning: .*[Kk]otlin metadata/ { skipping = 1; count++; next }
               /^Info: Class .* malformed kotlin\.Metadata/ { next }
               skipping && (/^[ \t]/ || /^$/ || /^(com\.android|java\.|kotlin\.|Caused by)/) { next }
               { skipping = 0; print }
               END { if (count) print "build.sh: d8 couldn'"'"'t read Kotlin'"'"'s metadata of " count " classes (a kotlinc newer than d8; only Kotlin'"'"'s reflection reads it)" }' >&2
    [ -f "$into/classes.dex" ]
}
# A part's older builds (its folder's name but another hash) gone, as a new one takes their place.
superseded() {
    local each
    for each in "${1%-*}"-*; do
        case "$each" in *.tmp) ;; *) rm -rf "$each" ;; esac
    done
}
# kotlinc: Kotlin sources to a jar, against the given classpath.
kotlin_jar() {
    local jar="$1" classpath="$2"; shift 2
    JAVA_HOME="$java_home" "$kotlinc" -nowarn -no-reflect -jvm-target 1.8 -classpath "$classpath" -d "$jar" "$@" 2>&1 | grep -v "^warning: unable to find kotlin-stdlib" >&2 || true
    [ -f "$jar" ]
}
# Each part's folder, made if missing: the shell's (shell.jar, classes.dex).
shell_part() {
    local sources=() file dir
    while IFS= read -r file; do sources+=("$file"); done < <(find "$here/app/src" -name '*.kt' | sort)
    dir="$parts/shell-$(digest "${sources[@]}")"
    if [ ! -f "$dir/classes.dex" ]; then
        step "kotlinc + d8: the shell's dex (native/android/app), once for its sources"
        rm -rf "$dir.tmp" && mkdir -p "$dir.tmp"
        kotlin_jar "$dir.tmp/shell.jar" "$android_jar" "${sources[@]}" || { echo "build.sh: kotlinc failed on the shell" >&2; exit 1; }
        dex "$dir.tmp" "$dir.tmp/shell.jar" --classpath "$kotlin_stdlib"
        superseded "$dir" && mv "$dir.tmp" "$dir"
    fi
    echo "$dir"
}
# Kotlin's library, whole (classes.dex): what the shell, the sheet and any app's halves call.
kotlin_part() {
    local dir
    dir="$parts/kotlin-$(digest)"
    if [ ! -f "$dir/classes.dex" ]; then
        step "d8: Kotlin's library's dex, once"
        rm -rf "$dir.tmp"
        dex "$dir.tmp" "$kotlin_stdlib"
        superseded "$dir" && mv "$dir.tmp" "$dir"
    fi
    echo "$dir"
}
# Google's account sheet (native/android/google: google.jar, classes.dex), against the shell's classes.
google_part() {
    local shell="$1" sources=() file dir
    while IFS= read -r file; do sources+=("$file"); done < <(find "$here/google/src" -name '*.kt' | sort)
    dir="$parts/google-$(digest "${sources[@]}" "$shell/shell.jar")"
    if [ ! -f "$dir/classes.dex" ]; then
        step "kotlinc + d8: Google's account sheet's dex (native/android/google), once for its sources"
        rm -rf "$dir.tmp" && mkdir -p "$dir.tmp"
        kotlin_jar "$dir.tmp/google.jar" "$android_jar:$shell/shell.jar" "${sources[@]}" || { echo "build.sh: kotlinc failed on Google's sheet" >&2; exit 1; }
        dex "$dir.tmp" "$dir.tmp/google.jar" --classpath "$shell/shell.jar" --classpath "$kotlin_stdlib"
        superseded "$dir" && mv "$dir.tmp" "$dir"
    fi
    echo "$dir"
}
# The certificate check's Kotlin half (D-165: verifier.jar, classes.dex): rustls-platform-verifier's
# classes, which Android's check of an https:// server's certificate calls through JNI, from the AAR
# its crate (rustls-platform-verifier-android, in cargo's registry) carries; once for its version.
verifier_part() {
    local manifest aar dir
    manifest="$(cd "$repo/native" && env "${rust_env[@]}" cargo metadata --format-version 1 --filter-platform aarch64-linux-android 2>/dev/null \
        | grep -o '"manifest_path":"[^"]*/rustls-platform-verifier-android-[^"]*/Cargo.toml"' | head -1 | sed -e 's/^"manifest_path":"//' -e 's/"$//')"
    aar="$(ls "$(dirname "${manifest:-.}")"/maven/rustls/rustls-platform-verifier/*/rustls-platform-verifier-*.aar 2>/dev/null | head -1)"
    [ -f "$aar" ] || { echo "build.sh: no rustls-platform-verifier-android AAR in cargo's registry (cargo metadata in native/)" >&2; exit 1; }
    dir="$parts/verifier-$(digest "$aar")"
    if [ ! -f "$dir/classes.dex" ]; then
        step "d8: the certificate check's Kotlin half ($(basename "$aar" .aar)), once"
        rm -rf "$dir.tmp" && mkdir -p "$dir.tmp"
        unzip -q -p "$aar" classes.jar > "$dir.tmp/verifier.jar"
        dex "$dir.tmp" "$dir.tmp/verifier.jar" --classpath "$kotlin_stdlib"
        superseded "$dir" && mv "$dir.tmp" "$dir"
    fi
    echo "$dir"
}
# The app's phone halves (D-139, D-141): the Kotlin in its android/ folder and their list, class
# `$2` (`object <name> { elements, pages }`, from each `object <Name> : ElementHalf("<tag>")` and
# `object <Name> : PageHalf()`), against the shell's classes, in the app's build folder (halves.jar,
# classes.dex); none for an app without any.
halves_part() {
    local shell="$1" listed="$2" kt=() file pkg half elements="" pages="" dir work
    if [ -d "$app/android" ]; then
        while IFS= read -r file; do kt+=("$file"); done < <(find "$app/android" -name '*.kt' | sort)
    fi
    [ ${#kt[@]} -gt 0 ] || return 0
    for file in "${kt[@]}"; do
        pkg="$(sed -n 's/^package[[:space:]]\{1,\}\([A-Za-z0-9_.]*\).*/\1/p' "$file" | head -1)"
        for half in $(sed -n 's/^[[:space:]]*object[[:space:]]\{1,\}\([A-Za-z0-9_]*\)[[:space:]]*:[[:space:]]*ElementHalf(.*/\1/p' "$file"); do elements="$elements${elements:+, }${pkg:+$pkg.}$half"; done
        for half in $(sed -n 's/^[[:space:]]*object[[:space:]]\{1,\}\([A-Za-z0-9_]*\)[[:space:]]*:[[:space:]]*PageHalf(.*/\1/p' "$file"); do pages="$pages${pages:+, }${pkg:+$pkg.}$half"; done
    done
    work="$out/halves-gen"
    mkdir -p "$work"
    printf 'package %s\n\nimport dev.rocx.phone.ElementHalf\nimport dev.rocx.phone.PageHalf\n\n// Written by native/android/build.sh: the app'"'"'s phone halves (D-139, D-141), from its android/ folder.\nobject %s {\n    @JvmField val elements: List<ElementHalf> = listOf(%s)\n    @JvmField val pages: List<PageHalf> = listOf(%s)\n}\n' "${listed%.*}" "${listed##*.}" "$elements" "$pages" > "$work/${listed##*.}.kt"
    # The APK's and the dev client's (their lists' names differ) kept side by side, each its last.
    local kind
    kind="$(echo "${listed##*.}" | tr 'A-Z' 'a-z')"
    dir="$out/$kind-$(digest "${kt[@]}" "$work/${listed##*.}.kt" "$shell/shell.jar")"
    if [ ! -f "$dir/classes.dex" ]; then
        step "kotlinc + d8: the app's phone halves (${elements}${elements:+${pages:+, }}${pages})"
        rm -rf "$dir.tmp" && mkdir -p "$dir.tmp"
        kotlin_jar "$dir.tmp/halves.jar" "$android_jar:$shell/shell.jar" "${kt[@]}" "$work/${listed##*.}.kt" || { echo "build.sh: kotlinc failed on the app's halves" >&2; exit 1; }
        dex "$dir.tmp" "$dir.tmp/halves.jar" --classpath "$shell/shell.jar" --classpath "$kotlin_stdlib"
        superseded "$dir" && mv "$dir.tmp" "$dir"
    fi
    echo "$dir"
}

# ---- The app's phone halves for the dev client (--halves) ----
if [ -n "$halves_out" ]; then
    # Against the shell's classes, which the dev client's dex is made of (the same sources).
    shell="$(shell_part)"
    halves="$(halves_part "$shell" dev.rocx.devhalves.DevHalves)"
    [ -n "$halves" ] || { echo "build.sh: $app/android has no Kotlin" >&2; exit 1; }
    cp "$halves/classes.dex" "$halves_out.part" && mv "$halves_out.part" "$halves_out"
    echo "$halves_out"
    exit 0
fi

if [ -n "$host_only" ] && [ -f "$out/libapp-roc.a" ]; then
    step "the app's Roc as last built (--host-only)"
elif [ -z "$dev_client" ]; then
    # ---- 1. The app's browser copy ----
    step "rocx generate --client ($name)"
    "$repo/bin/rocx" generate --client "$out/client" $generate_dev "$app" >&2

    # ---- 2. Its Roc, for the phone ----
    step "roc build --target=arm64musl --opt=$opt (an archive: the app alone)"
    "$roc" build --target=arm64musl --opt="$opt" --output="$out/libapp-roc.a" "$out/client/main.roc" >&2 || [ $? -eq 2 ]
fi

# ---- 3. The native host for Android ----
crate="rocx-android"
[ -z "$dev_client" ] || crate="rocx-android-dev"
step "cargo build ($crate, aarch64-linux-android)"
(
    cd "$repo/native"
    env "${rust_env[@]}" \
        CC_aarch64_linux_android="$clang" \
        AR_aarch64_linux_android="$llvm/llvm-ar" \
        CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$clang" \
        cargo build --release --target aarch64-linux-android -p "$crate" >&2
)
host="$repo/native/target/aarch64-linux-android/release/librocx_android.a"

# ---- 4. libapp.so ----
stage="$out/apk"
rm -rf "$stage"
mkdir -p "$stage/lib/arm64-v8a"
if [ -n "$dev_client" ]; then
    step "lib/arm64-v8a/libhost.so (native/android-dev)"
    cp "$repo/native/target/aarch64-linux-android/release/libhost.so" "$stage/lib/arm64-v8a/libhost.so"
    cp "$stage/lib/arm64-v8a/libhost.so" "$out/libhost.so"
else
step "link lib/arm64-v8a/libapp.so (the NDK's clang)"
cat > "$out/exports.map" <<'EOF'
{ global: JNI_OnLoad; Java_dev_rocx_phone_*; local: *; };
EOF
"$clang" -shared -o "$stage/lib/arm64-v8a/libapp.so" \
    -Wl,--undefined=JNI_OnLoad -Wl,--undefined=Java_dev_rocx_phone_Rocx_start -Wl,--undefined=Java_dev_rocx_phone_Rocx_send -Wl,--undefined=Java_dev_rocx_phone_Rocx_viewport \
    -Wl,--undefined=Java_dev_rocx_phone_Rocx_back -Wl,--undefined=Java_dev_rocx_phone_Rocx_files -Wl,--undefined=Java_dev_rocx_phone_Rocx_ask -Wl,--undefined=Java_dev_rocx_phone_Rocx_fetch \
    -Wl,--undefined=Java_dev_rocx_phone_Rocx_tick -Wl,--undefined=Java_dev_rocx_phone_Rocx_key \
    "$host" "$out/libapp-roc.a" \
    -llog -landroid -ldl -lm \
    -Wl,--gc-sections -Wl,--version-script="$out/exports.map" -Wl,-z,max-page-size=16384 -Wl,--no-undefined -Wl,--build-id=none -s
fi

# ---- 5. The Kotlin, as dex parts (D-150) ----
shell="$(shell_part)"
kotlin="$(kotlin_part)"
verifier="$(verifier_part)"
jars=("$shell/shell.jar" "$verifier/verifier.jar")
dexes=("$shell/classes.dex" "$verifier/classes.dex")
google_dir=""
if [ -z "$dev_client" ] && [ -n "$google" ]; then
    google_dir="$(google_part "$shell")"
    jars+=("$google_dir/google.jar")
    dexes+=("$google_dir/classes.dex")
    step "Google's account sheet for $google (D-150)"
fi
halves=""
[ -n "$dev_client" ] || halves="$(halves_part "$shell" dev.rocx.apphalves.AppHalves)"
if [ -n "$halves" ]; then
    jars+=("$halves/halves.jar")
    dexes+=("$halves/classes.dex")
fi
# Kotlin's library last (whole: the dev client loads app halves that use what the shell doesn't).
for each in "$kotlin"/classes*.dex; do dexes+=("$each"); done
if [ -n "$shrink" ]; then
    # One dex (R8: Kotlin's library and the rest cut to what is used), for an APK to ship; again only
    # when a part changed.
    printf -- '-keep class dev.rocx.google.Google { *; }\n-keep class dev.rocx.apphalves.** { *; }\n' > "$out/shrink.pro"
    shrunk="$out/shrunk-$(digest "${jars[@]}" "$here/app/rules.pro" "$out/shrink.pro")"
    if [ ! -f "$shrunk/classes.dex" ]; then
        step "R8: one dex of the parts (--shrink)"
        rm -rf "$out"/shrunk-* && mkdir -p "$shrunk"
        "$java_home/bin/java" -cp "$build_tools/lib/d8.jar" com.android.tools.r8.R8 --release --min-api 29 \
            --lib "$android_jar" --pg-conf "$here/app/rules.pro" --pg-conf "$out/shrink.pro" --output "$shrunk" \
            "${jars[@]}" "$kotlin_stdlib" >&2
    fi
    dexes=("$shrunk"/classes*.dex)
fi
rm -f "$stage"/classes*.dex
number=1
for each in "${dexes[@]}"; do
    if [ $number -eq 1 ]; then cp "$each" "$stage/classes.dex"; else cp "$each" "$stage/classes$number.dex"; fi
    number=$((number + 1))
done

# ---- 6. The app's stylesheet, compiled (D-156) ----
# The browser's stylesheet file `rocx generate` wrote (`static/rocx/styles-<hash>.css`), compiled into
# the table the phone reads in place of fetching and parsing it (assets/rocx/<file>.rcss, which the
# shell hands the host at start), and what a phone ignores of it, by the .rocx file each rule is in.
assets=""
sheets=()
[ -n "$dev_client" ] || for sheet in "$out"/client/static/rocx/styles-*.css; do [ -f "$sheet" ] && sheets+=("$sheet"); done
if [ ${#sheets[@]} -gt 0 ]; then
    step "the stylesheet compiled for the phone ($(basename "${sheets[0]}"))"
    (cd "$repo/native" && env "${rust_env[@]}" cargo build -q --release -p rocx-native --features dynamic --bin rocx-css >&2)
    assets="$out/assets"
    rm -rf "$assets"
    mkdir -p "$assets/rocx"
    for sheet in "${sheets[@]}"; do
        "$repo/native/target/release/rocx-css" "$sheet" "$assets/rocx/$(basename "$sheet").rcss" | sed 's/^/build.sh: phone: /' >&2
    done
fi

# The certificate authorities the app trusts beside the phone's (--trust, D-165), read by the shell
# at start (assets/rocx/trust.pem).
if [ -n "$trust" ]; then
    if [ -z "$assets" ]; then
        assets="$out/assets"
        rm -rf "$assets"
        mkdir -p "$assets/rocx"
    fi
    step "--trust: $(basename "$trust")'s certificates ($(grep -c -- '-----BEGIN CERTIFICATE-----' "$trust")) as assets/rocx/trust.pem"
    cp "$trust" "$assets/rocx/trust.pem"
fi

# ---- 7. The APK ----
step "aapt2 + zipalign + apksigner"
# The dev client opens from rocx dev's page (`rocx-dev://connect?origin=…`, `rocx dev --android --lan`).
dev_link=""
if [ -n "$dev_client" ]; then
    dev_link='<intent-filter><action android:name="android.intent.action.VIEW" /><category android:name="android.intent.category.DEFAULT" /><category android:name="android.intent.category.BROWSABLE" /><data android:scheme="rocx-dev" android:host="connect" /></intent-filter>'
fi
sed -e "s|@PACKAGE@|$package|g" -e "s|@LABEL@|$label|" -e "s|@ORIGIN@|$origin|" -e "s|@HANDOFF@|$handoff|" -e "s|@GOOGLE@|$google|" -e "s|@DEV_LINK@|$dev_link|" "$here/app/AndroidManifest.xml" > "$out/AndroidManifest.xml"
if [ -n "$assets" ]; then
    "$build_tools/aapt2" link -o "$out/base.apk" -I "$android_jar" --manifest "$out/AndroidManifest.xml" -A "$assets" >&2
else
    "$build_tools/aapt2" link -o "$out/base.apk" -I "$android_jar" --manifest "$out/AndroidManifest.xml" >&2
fi
(cd "$stage" && zip -q -D "$out/base.apk" classes*.dex && zip -q -D -0 "$out/base.apk" lib/arm64-v8a/*.so)
"$build_tools/zipalign" -f -P 16 4 "$out/base.apk" "$out/aligned.apk"
# Android's debug key, as Android Studio signs a debug build (D-150): the same certificate on every
# build, so a Google Android OAuth client (its package and this SHA-1) keeps working.
key="$HOME/.android/debug.keystore"
if [ ! -f "$key" ]; then
    step "making Android's debug key, $key (as Android Studio makes it)"
    mkdir -p "$(dirname "$key")"
    "$java_home/bin/keytool" -genkeypair -keystore "$key" -storetype PKCS12 -storepass android -keypass android -alias androiddebugkey \
        -keyalg RSA -keysize 2048 -validity 10950 -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1
fi
"$java_home/bin/java" --enable-native-access=ALL-UNNAMED -jar "$build_tools/lib/apksigner.jar" sign --ks "$key" --ks-pass pass:android --key-pass pass:android --ks-key-alias androiddebugkey \
    --out "$out/$name.apk" "$out/aligned.apk"
sha1="$("$java_home/bin/keytool" -list -v -keystore "$key" -storepass android -alias androiddebugkey 2>/dev/null | sed -n 's/^[[:space:]]*SHA1:[[:space:]]*//p' | head -1)"
rm -f "$out/base.apk" "$out/aligned.apk" "$out/$name.apk.idsig"

if [ -n "$dev_client" ]; then
    mv "$out/$name.apk" "$out/rocx-dev.apk"
    size=$(stat -f %z "$out/rocx-dev.apk" 2>/dev/null || stat -c %s "$out/rocx-dev.apk")
    echo "build.sh: $out/rocx-dev.apk ($((size / 1024)) KB, the dev client $package) in $(( $(date +%s) - started )) s" >&2
    echo "$out/rocx-dev.apk"
    exit 0
fi

# ---- 8. What a phone ignores ----
step "the app on the native host, on the Mac (what a phone ignores)"
# Built as the APK's is (`--opt`, speed by default). The dev backend's arm64mac code once put a long
# string literal at an address that isn't a multiple of 8, where Roc's refcounting looked for its
# count in the wrong word (a bug in Roc's Mach-O writer, test/compiler-bugs/
# literal-misaligned-arm64mac-dev), which the pin fixes since D-157.
[ -n "$host_only" ] && [ -f "$out/libapp-mac.a" ] || "$roc" build --target=arm64mac --opt="$opt" --output="$out/libapp-mac.a" "$out/client/main.roc" >/dev/null 2>&1 || [ $? -eq 2 ]
(cd "$repo/native" && ROCX_APP_ARCHIVE="$out/libapp-mac.a" cargo build -q -p rocx-native-mac 2>/dev/null)
"$repo/native/target/debug/rocx-native-mac" --origin http://127.0.0.1:9 2>&1 | grep '\[Warn\]' | sed 's/^\[Warn\] /build.sh: phone: /' >&2 || true

size=$(stat -f %z "$out/$name.apk" 2>/dev/null || stat -c %s "$out/$name.apk")
echo "build.sh: $out/$name.apk ($((size / 1024)) KB, ${#dexes[@]} dex, $package, server $origin) in $(( $(date +%s) - started )) s" >&2
echo "build.sh: application id $package, signed by $key (SHA-1 $sha1): what a Google Android OAuth client names" >&2
[ -z "$handoff" ] || echo "build.sh: signing in through a browser tab (D-144): the server lists $package:${handoff%/}/back in packages/auth's \`apps\` (AUTH_APPS)" >&2
[ -z "$google" ] || echo "build.sh: $google signs in with Google's own account sheet (D-150) on Android 14 and later: the server's provider has a keys_url and its client id (packages/auth)" >&2
echo "$out/$name.apk"
