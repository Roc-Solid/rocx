# rocx: the transpiler (rocx-cli/, bin/), the web platform (web/, wasm, in the browser), the server
# platform (server/, native, in a Rust host), and the docs site (site/), which is written in rocx
# and runs on them.

# The toolchain is pinned: Roc's new compiler changes fast, and the glue the hosts are built
# with (engine/src/roc_platform_abi.rs, among them) must match the compiler that links against it.
# roc_commit is upstream's main the fork is on, where `just setup` takes the glue spec from;
# roc_nightly is the nearest nightly, which a release's notices read Roc's license from (and `just
# compiler-bugs` can compare the fork with).
# Where `just deploy-pages` and `just deploy-rack` publish; a local bare repository, to try them.
site_remote := env("ROCX_SITE_REMOTE", "https://github.com/Roc-Solid/roc-solid.github.io.git")
roc_nightly := "nightly-2026-12-26-fe36e5c"
roc_commit := "03ee713d0604e5074340c26878daa103b29cd4cb"
zig_version := "0.17.1"
# Zig's archives for zig_version, by their SHA-256 (ziglang.org's index.json): `just setup` checks
# its download against its own, and `just release-linkers` the three a release carries, each
# archive its target's (D-226: Zig's binary is the linker rocx cuts an app's browser wasm with).
zig_sha256_aarch64_macos := "75f1bc7a1e9852f17ec9a0c1895f767c4ec56d46bc8a834920eece1d0359dd8d"
zig_sha256_x86_64_macos := "9af07b20319fbd0c92ee46ad23e81d6a782b1aaea2cfb8dcbff35f1d2c7ddbb7"
zig_sha256_aarch64_linux := "a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795"
zig_sha256_x86_64_linux := "3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a"
# Rust: any 1.97 or newer builds the hosts (edition 2024; the server's wasmtime needs 1.97). The
# system's, on PATH (e.g. from Nix), when it is; else rustup installs rust_version into .tools/rust,
# with clippy and rustfmt (`just lint-rust`, `just fmt-rust`).
rust_minimum := "1.97"
rust_version := "1.100.0"

# Until the compiler fixes rocx needs are upstream, rocx builds with a fork of upstream's main
# (roc_commit) that has them: roc_fork_commit, in the fork in ~/roc-fork (ROC_FORK names another),
# local only until they are upstream. `just setup` builds its commit into .tools/roc-fork/<commit>/
# and links it as .tools/roc-active: the compiler every script uses (`roc` here; site/build.mjs,
# test/repo.mjs and the tests), or, without it, the one ROC names; never the `roc` on PATH,
# which may lack the fixes. test/compiler-bugs/ has each bug it fixes, and `just compiler-bugs`
# shows which a nightly still has. The nightly stays in .tools/roc/.
roc_fork := env_var_or_default("ROC_FORK", env_var("HOME") + "/roc-fork")
roc_fork_commit := "43b7454e9191766191e9771288084af2001a49bb"
# Where there is no fork to build it from (CI's machine, a newcomer's), `just setup` downloads the
# fork's compiler prebuilt instead: a release of this repository, roc-fork-<the commit's first 10>,
# the binary alone (not the fork's source), for macOS on Apple silicon and for Linux on arm64 (CI's
# runners) and x86_64, each checked against its SHA-256 here (empty: not published yet). `just
# roc-fork-linux [arm64|x86_64]` cross-builds Linux's on the machine with the fork; `just
# publish-roc-fork` uploads what is built and prints the SHA-256s. A release of rocx (`just
# release-compilers`) carries the same three.
roc_fork_sha256_macos_apple_silicon := "9d51717cba186917371fc5a6721153d28a527911441a7b7a9b33ba889ec30877"
roc_fork_sha256_linux_arm64 := "81ba9bb7a11794391cd032b93a2ea3f05d751e6252469244090924be792abaac"
roc_fork_sha256_linux_x86_64 := "a6a954008dc08cb8b2dae6f0c8e92ed95a1553dacd573e363641e1a940cb977c"
# The fork's compiler built as wasm (`zig build build-wasm-compiler`, the docs' playground's: one
# file for every machine), in the same release: `just setup` puts it beside `roc`.
roc_fork_sha256_wasm := "2999992077c5484bd028f61f8b8664e6908d54bb71af31c99c13b1310c178d59"

# Variables are worked out when a recipe uses them: `just setup` needs no compiler yet.
set lazy

# How the recipes download: into a file (never piped into tar or python), each try again on any
# error, an HTTP one too (GitHub's downloads have answered with a 618), waiting 1, 2, 4, 8 and 16 s.
# What comes is checked (a SHA-256, or the archive read whole) before it is unpacked, so a broken
# download fails saying so.
curl := "curl --retry 5 --retry-all-errors --connect-timeout 30 --fail --location --silent --show-error"

roc := if path_exists(".tools/roc-active") == "true" { ".tools/roc-active" } else if env("ROC", "") != "" { env("ROC") } else { error("no Roc compiler: run `just setup` (or set ROC)") }
# Zig: the system's, on PATH (e.g. from Nix), when it is zig_version; else the one in .tools.
zig := if `zig version 2>/dev/null || true` == zig_version { "zig" } else { justfile_directory() / ".tools/zig/zig" }
# rocx itself: bin/rocx, built from its Roc (rocx-cli/*.roc, on the CLI platform in cli/) when that
# changed, by rocx (`rocx self-build`, which also brings server/platform's copies of web/platform's
# modules up to date; test/repo.mjs's rocxBinary runs it for the JavaScript); by the shell when
# there is none yet, or it is one from before `self-build` (`just rocx-bootstrap`). What it says
# (building, a minute or so; waiting for another process's build) reaches the terminal.
rocx := `{ test -x bin/rocx && bin/rocx self-build; } || { just rocx-bootstrap >&2 && bin/rocx self-build; }`

default:
    @just --list

# The toolchain, into .tools/: Zig and Rust, unless the system's (on PATH, e.g. from Nix) will do;
# the pinned Roc nightly and the glue spec for `just glue`; then the Roc fork rocx builds with
# (`roc_fork_commit`), built (or, without the fork, downloaded prebuilt) and linked as
# .tools/roc-active; then bin/rocx. What is in .tools/ from an earlier pin is replaced: each step
# asks for the version pinned here, not whether there is one.
setup: && prune
    #!/usr/bin/env bash
    set -euo pipefail
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64) roc_os=macos_apple_silicon; zig_os=aarch64-macos; zig_sha={{ zig_sha256_aarch64_macos }}; rust_os=aarch64-apple-darwin ;;
        Darwin-x86_64) roc_os=macos_x86_64; zig_os=x86_64-macos; zig_sha={{ zig_sha256_x86_64_macos }}; rust_os=x86_64-apple-darwin ;;
        Linux-x86_64) roc_os=linux_x86_64; zig_os=x86_64-linux; zig_sha={{ zig_sha256_x86_64_linux }}; rust_os=x86_64-unknown-linux-gnu ;;
        Linux-aarch64) roc_os=linux_arm64; zig_os=aarch64-linux; zig_sha={{ zig_sha256_aarch64_linux }}; rust_os=aarch64-unknown-linux-gnu ;;
        *) echo "No pinned toolchain for $(uname -s) $(uname -m)" >&2; exit 1 ;;
    esac
    if [ "{{ zig }}" = zig ]; then
        echo "Zig {{ zig_version }}: the system's, $(command -v zig)"
    elif [ "$(.tools/zig/zig version 2>/dev/null)" != "{{ zig_version }}" ]; then
        mkdir -p .tools/download
        {{ curl }} -o .tools/download/zig.tar.xz "https://ziglang.org/download/{{ zig_version }}/zig-$zig_os-{{ zig_version }}.tar.xz"
        echo "$zig_sha  .tools/download/zig.tar.xz" | shasum -a 256 -c -
        rm -rf .tools/zig
        mkdir .tools/zig
        tar -xJf .tools/download/zig.tar.xz -C .tools/zig --strip-components 1
    fi
    nightly={{ roc_nightly }}
    nightly_dir=".tools/roc/roc_nightly-$roc_os-${nightly#nightly-}"
    if [ ! -x "$nightly_dir/roc" ]; then
        rm -rf .tools/download/roc
        mkdir -p .tools/download/roc .tools/roc
        {{ curl }} -o .tools/download/roc.tar.gz "https://github.com/roc-lang/nightlies/releases/download/$nightly/roc_nightly-$roc_os-${nightly#nightly-}.tar.gz"
        # No SHA-256 is pinned for the nightly: read the archive whole first, so a broken one fails here.
        gzip -t .tools/download/roc.tar.gz
        tar -xzf .tools/download/roc.tar.gz -C .tools/download/roc
        # The pin's alone is kept: an earlier one goes once this one is here whole.
        rm -rf .tools/roc/roc_nightly-*
        mv .tools/download/roc/* "$nightly_dir"
    fi
    # .tools/glue/commit says whose glue spec it is, written once all of it is there.
    if [ "$(cat .tools/glue/commit 2>/dev/null)" != "{{ roc_commit }}" ]; then
        # The glue spec, from upstream's commit: git's clone and fetch don't retry, so the whole
        # step is tried again (three times, after 5 and 10 s).
        glue_spec() {
            rm -rf .tools/roc-src
            git clone -q --depth 1 --filter=blob:none --sparse https://github.com/roc-lang/roc.git .tools/roc-src &&
                git -C .tools/roc-src sparse-checkout set src/glue &&
                git -C .tools/roc-src fetch -q --depth 1 origin {{ roc_commit }} &&
                git -C .tools/roc-src checkout -q {{ roc_commit }}
        }
        for attempt in 1 2 3; do
            if glue_spec; then break; fi
            if [ "$attempt" = 3 ]; then echo "The glue spec (roc-lang/roc at {{ roc_commit }}) couldn't be fetched" >&2; exit 1; fi
            sleep $((attempt * 5))
        done
        rm -rf .tools/glue
        mkdir -p .tools/glue
        cp -R .tools/roc-src/src/glue/src .tools/roc-src/src/glue/platform .tools/glue/
        echo "{{ roc_commit }}" > .tools/glue/commit
        rm -rf .tools/roc-src
    fi
    # The hosts (server/host, cli/host, and web/host for wasm32) are Rust: the system's cargo and
    # rustc when both are rust_minimum or newer, else rustup's rust_version, kept in .tools, not on
    # PATH, with its wasm32 target.
    system_rust() {
        IFS=. read -r least_major least_minor <<< "{{ rust_minimum }}"
        for tool in cargo rustc; do
            version=$("$tool" --version 2>/dev/null | awk '{ print $2 }')
            IFS=. read -r major minor _ <<< "${version:-0.0}"
            [ "$major" -gt "$least_major" ] || { [ "$major" -eq "$least_major" ] && [ "$minor" -ge "$least_minor" ]; } || return 1
        done
    }
    if system_rust; then
        echo "Rust $(rustc --version | awk '{ print $2 }'): the system's, $(command -v cargo)"
        if [ ! -d "$(rustc --print sysroot)/lib/rustlib/wasm32-unknown-unknown" ]; then
            if command -v rustup >/dev/null; then
                rustup target add wasm32-unknown-unknown
            else
                echo "warning: the system's Rust has no wasm32-unknown-unknown target, which the browser's host (web/host) is built for" >&2
            fi
        fi
    elif [ "$(RUSTUP_HOME="$PWD/.tools/rust/rustup" CARGO_HOME="$PWD/.tools/rust/cargo" .tools/rust/cargo/bin/cargo --version 2>/dev/null | awk '{ print $2 }')" != "{{ rust_version }}" ]; then
        mkdir -p .tools/download
        {{ curl }} -o .tools/download/rustup-init "https://static.rust-lang.org/rustup/dist/$rust_os/rustup-init"
        {{ curl }} -o .tools/download/rustup-init.sha256 "https://static.rust-lang.org/rustup/dist/$rust_os/rustup-init.sha256"
        echo "$(cut -d' ' -f1 .tools/download/rustup-init.sha256)  .tools/download/rustup-init" | shasum -a 256 -c -
        chmod +x .tools/download/rustup-init
        RUSTUP_HOME="$PWD/.tools/rust/rustup" CARGO_HOME="$PWD/.tools/rust/cargo" .tools/download/rustup-init -y --no-modify-path --profile minimal --component clippy --component rustfmt --default-toolchain {{ rust_version }} --target wasm32-unknown-unknown
    fi
    rm -rf .tools/download
    commit={{ roc_fork_commit }}
    if [ ! -x ".tools/roc-fork/$commit/bin/roc" ] && ! git -C "{{ roc_fork }}" cat-file -e "$commit^{commit}" 2>/dev/null; then
        # No fork here: its compiler prebuilt, from this repository's release of it.
        case "$roc_os" in
            macos_apple_silicon) sha={{ roc_fork_sha256_macos_apple_silicon }} ;;
            linux_arm64) sha={{ roc_fork_sha256_linux_arm64 }} ;;
            linux_x86_64) sha={{ roc_fork_sha256_linux_x86_64 }} ;;
            *) sha="" ;;
        esac
        if [ -z "$sha" ]; then
            echo "rocx builds with a fork of Roc: no commit $commit in {{ roc_fork }} (ROC_FORK), and no prebuilt one for $roc_os is pinned (roc_fork_sha256_$roc_os)" >&2
            exit 1
        fi
        mkdir -p .tools/download/roc-fork
        release="roc-fork-${commit:0:10}"
        if ! {{ curl }} -o .tools/download/roc-fork.tar.xz "https://github.com/Roc-Solid/rocx/releases/download/$release/$release-$roc_os.tar.xz"; then
            echo "The fork's compiler couldn't be downloaded (release $release): if it has no release yet, \`just publish-roc-fork\` on a machine with the fork publishes it." >&2
            exit 1
        fi
        echo "$sha  .tools/download/roc-fork.tar.xz" | shasum -a 256 -c -
        tar -xJf .tools/download/roc-fork.tar.xz -C .tools/download/roc-fork
        rm -rf ".tools/roc-fork/$commit"
        mkdir -p .tools/roc-fork
        mv .tools/download/roc-fork ".tools/roc-fork/$commit"
        # The compiler built as wasm, for the docs' playground, when the release has it pinned.
        if [ -n "{{ roc_fork_sha256_wasm }}" ]; then
            mkdir -p .tools/download/roc-fork-wasm
            if {{ curl }} -o .tools/download/roc-fork-wasm.tar.xz "https://github.com/Roc-Solid/rocx/releases/download/$release/$release-wasm.tar.xz"; then
                echo "{{ roc_fork_sha256_wasm }}  .tools/download/roc-fork-wasm.tar.xz" | shasum -a 256 -c -
                tar -xJf .tools/download/roc-fork-wasm.tar.xz -C ".tools/roc-fork/$commit"
            fi
        fi
        rm -rf .tools/download
    fi
    wasm=".tools/roc-fork/$commit/bin/roc_build_wasm.wasm"
    if [ ! -x ".tools/roc-fork/$commit/bin/roc" ] || { [ ! -f "$wasm" ] && git -C "{{ roc_fork }}" cat-file -e "$commit^{commit}" 2>/dev/null && git -C "{{ roc_fork }}" cat-file -e "$commit:src/build_wasm/main.zig" 2>/dev/null; }; then
        # The fork's compiler, from a clone that shares the fork's objects (its checkouts are left
        # as they are), built as the nightlies are: 10 to 20 minutes, and the network once, for Zig
        # to fetch LLVM. Then the same compiler built as wasm, for the docs' playground (a fork
        # that has it, src/build_wasm): 4 minutes more, and 4 GB for its link.
        rm -rf .tools/roc-fork/src
        mkdir -p .tools/roc-fork
        git clone -q --shared --no-checkout "{{ roc_fork }}" .tools/roc-fork/src
        git -C .tools/roc-fork/src checkout -q "$commit"
        if [ ! -x ".tools/roc-fork/$commit/bin/roc" ]; then
            (cd .tools/roc-fork/src && "{{ zig }}" build build-release -Dcompiler-version="rocx-fork-${commit:0:10}" --prefix "$OLDPWD/.tools/roc-fork/$commit")
        fi
        if [ -f .tools/roc-fork/src/src/build_wasm/main.zig ]; then
            (cd .tools/roc-fork/src && "{{ zig }}" build build-wasm-compiler -Doptimize=ReleaseSmall -Dcompiler-version="rocx-fork-${commit:0:10}" --prefix "$OLDPWD/.tools/roc-fork/$commit")
        fi
        rm -rf .tools/roc-fork/src
    fi
    ln -sfn "roc-fork/$commit/bin/roc" .tools/roc-active
    .tools/roc-active version
    # rocx itself, bin/rocx, from its Roc (rocx-cli/) on the CLI platform (cli/): `rocx dev` for an
    # app, and every script here.
    { test -x bin/rocx && bin/rocx self-build; } || { just rocx-bootstrap && bin/rocx self-build; }

# The fork's compiler for Linux, on arm64 (CI's runners; the default) or x86_64, cross-compiled
# here by Zig from the fork's commit (`roc_fork_commit`) as `just setup` builds this machine's, a
# static musl binary, into .tools/roc-fork/<commit>-linux_<arch>/, for `just publish-roc-fork`: 10
# to 20 minutes.
roc-fork-linux arch="arm64":
    #!/usr/bin/env bash
    set -euo pipefail
    case "{{ arch }}" in
        arm64) zig_target=aarch64-linux-musl ;;
        x86_64) zig_target=x86_64-linux-musl ;;
        *) echo "No Linux compiler for {{ arch }}: arm64 or x86_64" >&2; exit 2 ;;
    esac
    commit={{ roc_fork_commit }}
    out=".tools/roc-fork/$commit-linux_{{ arch }}"
    if [ -x "$out/bin/roc" ]; then echo "$out/bin/roc: built already"; exit 0; fi
    if ! git -C "{{ roc_fork }}" cat-file -e "$commit^{commit}" 2>/dev/null; then
        echo "No commit $commit in {{ roc_fork }} (ROC_FORK) to build Linux's compiler from" >&2
        exit 1
    fi
    src=".tools/roc-fork/src-linux_{{ arch }}"
    rm -rf "$src"
    git clone -q --shared --no-checkout "{{ roc_fork }}" "$src"
    git -C "$src" checkout -q "$commit"
    (cd "$src" && "{{ zig }}" build build-release -Dtarget=$zig_target -Dcompiler-version="rocx-fork-${commit:0:10}" --prefix "$OLDPWD/$out")
    rm -rf "$src"
    echo "$out/bin/roc"

# Publishes the fork's compilers built here, this Mac's (`just setup`) and Linux's on arm64 and
# x86_64 (`just roc-fork-linux [arch]`), as a release of this repository, roc-fork-<the commit's first 10>, one asset
# each, for `just setup` where there is no fork (CI's machine, a newcomer's): the binaries alone,
# never the fork's source. Nothing is uploaded if a binary holds this machine's home directory. An
# asset the release has already is kept, not replaced (its SHA-256 is pinned); one it lacks is added.
# Prints each new one's SHA-256, for the Justfile's roc_fork_sha256_<platform>.
publish-roc-fork:
    #!/usr/bin/env bash
    set -euo pipefail
    commit={{ roc_fork_commit }}
    release="roc-fork-${commit:0:10}"
    built=()
    if [ "$(uname -sm)" = "Darwin arm64" ] && [ -x ".tools/roc-fork/$commit/bin/roc" ]; then built+=("macos_apple_silicon:.tools/roc-fork/$commit"); fi
    for arch in arm64 x86_64; do
        if [ -x ".tools/roc-fork/$commit-linux_$arch/bin/roc" ]; then built+=("linux_$arch:.tools/roc-fork/$commit-linux_$arch"); fi
    done
    if [ ${#built[@]} -eq 0 ]; then
        echo "Not published: no compiler built here (just setup builds this Mac's from the fork, just roc-fork-linux [arm64|x86_64] Linux's)." >&2
        exit 1
    fi
    # The compiler built as wasm (the docs' playground's), which `just setup` built beside this
    # machine's: one asset for every machine.
    if [ -f ".tools/roc-fork/$commit/bin/roc_build_wasm.wasm" ]; then built+=("wasm:.tools/roc-fork/$commit"); fi
    if have=$(gh release view "$release" --repo Roc-Solid/rocx --json assets --jq '.assets[].name' 2>/dev/null); then exists=1; else exists=0; have=""; fi
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    assets=()
    for each in "${built[@]}"; do
        platform=${each%%:*}
        dir=${each#*:}
        asset="$release-$platform.tar.xz"
        if grep -qxF "$asset" <<< "$have"; then
            echo "$asset: in the release already, kept"
            continue
        fi
        binary=bin/roc
        if [ "$platform" = wasm ]; then binary=bin/roc_build_wasm.wasm; fi
        LC_ALL=C strings -a "$dir/$binary" > "$tmp/strings"
        if LC_ALL=C grep -qF "${HOME:?}" "$tmp/strings"; then
            echo "Not published: $dir/$binary holds this machine's home directory." >&2
            exit 1
        fi
        tar -C "$dir" -cf - "$binary" | xz -T0 -6 > "$tmp/$asset"
        assets+=("$tmp/$asset")
        echo "roc_fork_sha256_$platform := \"$(shasum -a 256 "$tmp/$asset" | cut -d' ' -f1)\""
    done
    if [ ${#assets[@]} -eq 0 ]; then exit 0; fi
    roc_main={{ roc_commit }}
    title="Roc compiler: rocx's fork at ${commit:0:10}"
    notes="The Roc compiler rocx builds with, prebuilt for macOS on Apple silicon and Linux on arm64 and x86_64: Roc's main at ${roc_main:0:10} with the compiler fixes rocx needs until they are upstream, at the fork's commit $commit. \`just setup\` downloads the one for its machine where there is no fork to build it from (CI's machine, a newcomer's), and checks it against the Justfile's roc_fork_sha256_<platform>. The wasm asset is the same compiler built as wasm, which the docs' playground runs in a browser (roc_fork_sha256_wasm). The binaries alone: the fork's source isn't published."
    if [ "$exists" = 1 ]; then
        gh release upload "$release" "${assets[@]}" --repo Roc-Solid/rocx
        gh release edit "$release" --repo Roc-Solid/rocx --title "$title" --notes "$notes"
    else
        gh release create "$release" "${assets[@]}" --repo Roc-Solid/rocx --prerelease --title "$title" --notes "$notes"
    fi
    echo "Published to $release: put the SHA-256s above in the Justfile."

# Each Roc compiler bug rocx has met (test/compiler-bugs/*/repro.sh) with the fork rocx builds with
# (the pin) and with a nightly of upstream's: the newest, or the one `tag` names (e.g.
# nightly-2026-11-27-f79ae91; `roc_nightly`, the one `just setup` keeps, isn't downloaded again).
# Which ones the nightly treats as the fork does, so which of the fork's fixes upstream has, and the
# fork can drop at the next pin, and which it still needs (test/compiler-bugs/compare.mjs; a report,
# never a failure). A nightly is downloaded into .tools/roc-nightly/<tag>/. A scheduled CI workflow
# runs it weekly (.github/workflows/compiler-bugs.yml).
compiler-bugs tag="": server-host
    #!/usr/bin/env bash
    set -euo pipefail
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64) roc_os=macos_apple_silicon ;;
        Darwin-x86_64) roc_os=macos_x86_64 ;;
        Linux-x86_64) roc_os=linux_x86_64 ;;
        Linux-aarch64) roc_os=linux_arm64 ;;
        *) echo "No Roc nightly for $(uname -s) $(uname -m)" >&2; exit 1 ;;
    esac
    tag="{{ tag }}"
    if [ -z "$tag" ]; then
        auth=()
        if [ -n "${GH_TOKEN:-}" ]; then auth=(-H "Authorization: Bearer $GH_TOKEN"); fi
        mkdir -p .tools/roc-nightly
        {{ curl }} ${auth[@]+"${auth[@]}"} -o .tools/roc-nightly/latest.json https://api.github.com/repos/roc-lang/nightlies/releases/latest
        tag=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["tag_name"])' .tools/roc-nightly/latest.json)
    fi
    nightly="$PWD/.tools/roc/roc_nightly-$roc_os-${tag#nightly-}/roc"
    if [ ! -x "$nightly" ]; then
        dir=".tools/roc-nightly/$tag"
        if ! ls "$dir"/*/roc >/dev/null 2>&1; then
            mkdir -p "$dir"
            {{ curl }} -o "$dir/roc.tar.gz" "https://github.com/roc-lang/nightlies/releases/download/$tag/roc_nightly-$roc_os-${tag#nightly-}.tar.gz"
            gzip -t "$dir/roc.tar.gz"
            tar -xzf "$dir/roc.tar.gz" -C "$dir"
            rm "$dir/roc.tar.gz"
        fi
        nightly="$(ls -d "$PWD/$dir"/*/roc | head -1)"
    fi
    node test/compiler-bugs/compare.mjs --with "$nightly" --label "$tag"

# The docs site at http://localhost:8080: its server (site/main.roc, native, on the server
# platform) answering every page as it is asked for, rebuilt, restarted and reloaded on save. With
# DATABASE_URL set (`just db`), its Postgres.
dev port="8080":
    {{ rocx }} site dev --port {{ port }}

# bin/rocx from nothing, without Node: the CLI platform's host (cli/host, Rust) where Roc links it,
# then rocx (rocx-cli/main.roc) on it, optimized. Once there, rocx builds itself again when it
# changed, and builds the hosts (`rocx self-build`, rocx-cli/Hosts.roc; `just dev` does it as it
# starts, and runs the new one).
rocx-bootstrap:
    #!/usr/bin/env bash
    set -euo pipefail
    case "$(uname -sm)" in
        "Darwin arm64") target=arm64mac triple=aarch64-apple-darwin ;;
        "Darwin x86_64") target=x64mac triple=x86_64-apple-darwin ;;
        *aarch64) target=arm64musl triple=aarch64-unknown-linux-musl ;;
        *) target=x64musl triple=x86_64-unknown-linux-musl ;;
    esac
    # The Rust `just setup` keeps in .tools, where there is none on PATH.
    if ! command -v cargo >/dev/null; then export RUSTUP_HOME=$PWD/.tools/rust/rustup CARGO_HOME=$PWD/.tools/rust/cargo PATH=$PWD/.tools/rust/cargo/bin:$PATH; fi
    dir="cli/platform/targets/$target"
    mkdir -p "$dir" bin
    if [[ "$target" == *musl ]]; then
        rustup target add "$triple"
        crt="$(rustc --print sysroot)/lib/rustlib/$triple/lib/self-contained"
        cp "$crt/rcrt1.o" "$crt/libunwind.a" "$crt/libc.a" "$dir/"
    fi
    (cd cli/host && cargo build --release --target "$triple")
    cp "cli/host/target/$triple/release/librocx_cli_host.a" "$dir/libhost.a"
    # 2: warnings alone.
    {{ roc }} build --opt=speed --output=bin/rocx rocx-cli/main.roc || [ $? -eq 2 ]

# A Postgres for the server platform, in Docker; prints its URL (for DATABASE_URL).
db:
    #!/usr/bin/env bash
    set -euo pipefail
    if docker ps -a --format '{{{{.Names}}' | grep -qx rocx-postgres; then
        docker start rocx-postgres >/dev/null
    else
        docker run -d --name rocx-postgres -e POSTGRES_USER=rocx -e POSTGRES_PASSWORD=rocx -e POSTGRES_DB=rocx -p 127.0.0.1:55432:5432 postgres:18-alpine >/dev/null
    fi
    until docker exec rocx-postgres pg_isready -U rocx -q; do sleep 0.5; done
    echo "postgres://rocx:rocx@127.0.0.1:55432/rocx"

# The docs site as static files in site/dist, every page as its server answers it (and the
# comparison of build options it shows).
site:
    node site/build.mjs

# Publishes the site to https://roc-solid.github.io/, from this machine only: `just site`, then
# site/dist alone, no source and no history, as the one commit of the main branch of
# Roc-Solid/roc-solid.github.io, force-pushed. GitHub Pages serves that branch at the domain's root.
# Never a gh-pages branch of this repo: its Pages would take over /rocx/* of the site. Nothing is
# pushed if a file holds this machine's home directory. Nor is a dev build's site (`just dev`'s, Roc's
# dev backend): its wasm is four times the size, and its pages say what it is. What `just deploy-rack`
# published, /rack/, stays as it is there.
deploy-pages: site
    #!/usr/bin/env bash
    set -euo pipefail
    # What is published is checked, site/dist itself: its wasm, and its pages' footers.
    wasm=site/dist/rocx/app.wasm
    if [ ! -s site/dist/index.html ] || [ ! -s "$wasm" ]; then
        echo "Not published: site/dist has no site in it (no index.html, or no rocx/app.wasm). Run just site." >&2
        exit 1
    fi
    bytes=$(wc -c < "$wasm" | tr -d ' ')
    # just site's is main alone, cut by page: about 290 KB (2026-12-27). A dev build's is one file, some MB.
    if [ "$bytes" -gt 1500000 ]; then
        echo "Not published: site/dist/rocx/app.wasm is $((bytes / 1024)) KB, a dev build's (just site's is about 290 KB)." >&2
        echo "A dev build (just dev) wrote site/build while just site copied it: stop just dev, or restart it, then try again." >&2
        exit 1
    fi
    if dev=$(grep -rlE 'class="meta[^"]*">[[:space:]]*A development build' site/dist --include='*.html'); then
        echo "Not published: these pages are a dev build's (site/build/context.txt said dev=yes when they were rendered):" >&2
        echo "$dev" | head -5 >&2
        exit 1
    fi
    leaks=$(grep -rlF "${HOME:?}" site/dist || true)
    if [ -n "$leaks" ]; then
        echo "Not published: these files hold this machine's home directory:" >&2
        echo "$leaks" >&2
        exit 1
    fi
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    git clone -q --depth 1 --branch main "{{ site_remote }}" "$tmp/live"
    mkdir "$tmp/site"
    cp -R site/dist/. "$tmp/site"
    if [ -d "$tmp/live/rack" ]; then rm -rf "$tmp/site/rack"; cp -R "$tmp/live/rack" "$tmp/site/rack"; fi
    just _publish-site "$tmp/site" "$(git -C "$tmp/live" rev-parse HEAD)" "The site, built from $(git describe --always --dirty)"
    echo "Published: https://roc-solid.github.io/ (Pages takes a minute to update)"

# Publishes examples/rack to https://roc-solid.github.io/rack/, from this machine only: its web copy,
# its APK (rack.apk) and an update over the air for the apps installed (updates/, D-268), which is
# how an installed Rack gets a new version. The rest of the site stays as it is there. It needs Rack's
# keys (examples/rack/.env) and Android's tools (native/README.md, Setting up). Raise `version` in
# examples/rack/mobile.properties first.
deploy-rack:
    #!/usr/bin/env bash
    set -euo pipefail
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    git clone -q --depth 1 --branch main "{{ site_remote }}" "$tmp/site"
    was=$(git -C "$tmp/site" rev-parse HEAD)
    rm -rf "$tmp/site/.git"
    {{ rocx }} build examples/rack --static --base /rack/ --out "$tmp/rack"
    # The updates of earlier hosts stay, for the apps that have those.
    if [ -d "$tmp/site/rack/updates" ]; then cp -R "$tmp/site/rack/updates" "$tmp/rack/updates"; fi
    # The update first: the later of two builds is the newer, and a fresh APK has nothing to update.
    {{ rocx }} build examples/rack --android --update --out "$tmp/rack/updates"
    {{ rocx }} build examples/rack --android --out "$tmp/rack/rack.apk" 2>&1 | tee "$tmp/said"
    if ! grep -q "signed by the app's release key" "$tmp/said"; then
        echo "Not published: the APK isn't signed with Rack's own key (ROCX_ANDROID_KEYSTORE, in examples/rack/.env)." >&2
        exit 1
    fi
    # What is packed is looked into too.
    mkdir "$tmp/open"
    unzip -q "$tmp/rack/rack.apk" -d "$tmp/open/apk"
    for file in "$tmp/rack/updates/files/"*; do gunzip -c < "$file" > "$tmp/open/$(basename "$file")"; done
    leaks=$(grep -rlF "${HOME:?}" "$tmp/rack" "$tmp/open" || true)
    if [ -n "$leaks" ]; then
        echo "Not published: these files hold this machine's home directory:" >&2
        echo "$leaks" >&2
        exit 1
    fi
    rm -rf "$tmp/site/rack"
    mv "$tmp/rack" "$tmp/site/rack"
    just _publish-site "$tmp/site" "$was" "Rack, built from $(git describe --always --dirty)"
    echo "Published: https://roc-solid.github.io/rack/ (Pages takes a minute to update)"

# A folder as the site's one commit, if the site is still at the commit `was`: a publication made
# meanwhile isn't lost, this one is refused.
_publish-site folder was message:
    #!/usr/bin/env bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    touch "{{ folder }}/.nojekyll"
    git -C "{{ folder }}" init -q -b main
    git -C "{{ folder }}" add -A
    git -C "{{ folder }}" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" commit -q -m "{{ message }}"
    git fetch -q "{{ folder }}" main
    git push --force-with-lease="refs/heads/main:{{ was }}" "{{ site_remote }}" FETCH_HEAD:refs/heads/main

# Everything: the transpiler and the routes; every Roc module's expects (rocx's own, rocx-cli/; the
# platform's modules, the pages and their components, the highlighter: site/main.roc imports them
# all; and every package's, packages/*/main.roc); the web platform in Node and a browser; the site
# in a browser, served by the native server; the server platform; every package's own tests and its
# example's, against an app each builds (once the server's host is). The browser tests run in Chromium and in Gecko (see web/test/browser.mjs; ROCX_ENGINES runs
# one); the server platform's Postgres, jobs, cron and actors tests, and packages/testing's and
# packages/posthog's database tests, DATABASE_URL (`just db`). Last, the Rust crates' own tests: the engine's, the hosts' and the phones' (`test-engine`). In five parts,
# in this order, each a recipe of its own (CI runs each as a job of its own).
test: test-rocx test-web test-site test-server test-engine

# `just test`'s first part: the transpiler and the routes (test/), the transpiler's corpus and what
# `rocx generate` writes, as recorded (`just corpus --check`), and every Roc module's expects: rocx's
# own, the site's (which imports the platform's modules, the pages and their components, the
# highlighter) and every package's.
test-rocx: server-host
    ROC={{ roc }} node --test 'test/*.test.mjs'
    ROC={{ roc }} node test/corpus.mjs --check
    {{ roc }} test rocx-cli/main.roc
    {{ rocx }} site prepare
    {{ roc }} test site/main.roc
    for package in packages/*/main.roc; do echo "$package"; {{ roc }} test "$package" || exit 1; done

# `just test`'s second part: the hosts' shared memory (web/memory, D-091), on this machine; then the
# web platform in Node and in both browser engines, one file at a time.
test-web: server-host web-host
    if command -v cargo >/dev/null; then cargo test -q --manifest-path web/memory/Cargo.toml; else RUSTUP_HOME=$PWD/.tools/rust/rustup CARGO_HOME=$PWD/.tools/rust/cargo .tools/rust/cargo/bin/cargo test -q --manifest-path web/memory/Cargo.toml; fi
    ROC={{ roc }} node --test --test-concurrency=1 'web/test/*.test.mjs'

# `just test`'s third part: the docs site in both browser engines, served by the native server, and
# its stories, each a test (`rocx test site`, D-224), each page opened in Chromium too
# (`story_browser`, D-258). The web platform's host first, so that the test that times a dev rebuild
# doesn't time cargo.
test-site: server-host web-host
    ROC={{ roc }} node --test 'site/test/*.test.mjs'
    {{ rocx }} site prepare
    {{ rocx }} test site {{ story_browser }}

# `just test`'s fourth part: the server platform; every package's tests (`package_tests`: its own,
# as packages/testing's, posthog's and slack's are, and its example's, against an app each builds, as
# the flags, push, auth, stripe, ai, video, websocket, consent and oauth examples' are; packages/headless's
# drive Chromium from a Roc program); each package example's `rocx test`: its `expect`s, its tests in
# Roc (D-218: a test/*.roc) and its stories (D-224, each page opened in Chromium too:
# `story_browser`, D-258); and `rocx new`'s template's (an app made
# from templates/app/ for each database: DATABASE_URL for their Postgres), its browser's half too
# (the web platform's host first: this part may run alone, as CI runs it).
test-server: server-host web-host
    ROC={{ roc }} node --test 'server/test/*.test.mjs'
    ROC={{ roc }} node --test {{ package_tests }}
    for dir in {{ package_examples }}; do {{ rocx }} test "$dir" {{ story_browser }} || exit 1; done
    ROC={{ roc }} node --test 'templates/test/*.test.mjs'

# `just test`'s fifth part: rocx-engine's own tests (engine/, D-158) with a stand-in for the app's
# Roc (`std`), with the server's render beside it (`render`, which a run turns on: the hydration
# tests'), and as the server renders with it (`server`); the hosts' (server/host and cli/host: a test
# build leaves out the `main` each defines for Roc, and links with no app), the splitter's (split/,
# D-226: on modules made for its tests), and the phones' (native/core: the renderer, the
# services and what runs an app's wasm; native/bridge: the way across, D-267), on this machine. No app, no Roc: cargo alone. The engine's behaviour is tested on its
# own document with a stand-in for the app's Roc (engine/src/tests), which needs `std`.
test-engine:
    #!/usr/bin/env bash
    set -euo pipefail
    if ! command -v cargo >/dev/null; then export RUSTUP_HOME=$PWD/.tools/rust/rustup CARGO_HOME=$PWD/.tools/rust/cargo PATH=$PWD/.tools/rust/cargo/bin:$PATH; fi
    cargo test -q --manifest-path engine/Cargo.toml --features std
    cargo test -q --manifest-path engine/Cargo.toml --features std,render
    cargo test -q --manifest-path engine/Cargo.toml --features server
    cargo test -q --manifest-path server/host/Cargo.toml
    cargo test -q --manifest-path cli/host/Cargo.toml
    cargo test -q --manifest-path split/Cargo.toml
    cargo test -q --manifest-path native/Cargo.toml -p rocx-native -p rocx-bridge

# Formats the Rust (rustfmt, by the settings in rustfmt.toml) of every crate: each of the Cargo
# manifests below (the native workspace's every member, and native/module), the glue left as `just glue` writes it (its
# module is `#[rustfmt::skip]`). `just fmt-rust --check` only says what isn't formatted, which `just
# lint-rust` does first. rustfmt is the cargo on PATH's when it has it, else rustup's, given rustfmt.
fmt-rust *args:
    #!/usr/bin/env bash
    set -euo pipefail
    if ! cargo fmt --version >/dev/null 2>&1; then
        if ! command -v rustup >/dev/null && [ -x .tools/rust/cargo/bin/rustup ]; then
            export RUSTUP_HOME=$PWD/.tools/rust/rustup CARGO_HOME=$PWD/.tools/rust/cargo PATH=$PWD/.tools/rust/cargo/bin:$PATH
        fi
        command -v rustup >/dev/null || { echo "just fmt-rust: the cargo on PATH has no rustfmt, and there's no rustup to add it" >&2; exit 1; }
        cargo fmt --version >/dev/null 2>&1 || rustup component add rustfmt
    fi
    status=0
    for dir in engine native server/host server/host/patches/iana-time-zone cli/host split web/host web/memory native/module server/test/wasm/module; do
        cargo fmt --manifest-path "$dir/Cargo.toml" {{ args }} || status=1
    done
    [ "$status" = 0 ] || [ "{{ args }}" != --check ] || echo "just fmt-rust: the Rust above isn't formatted: run \`just fmt-rust\`" >&2
    exit "$status"

# Rust's lints: first that every crate is formatted (`just fmt-rust --check`), then clippy on every
# crate, as each is built, its tests too. rocx-engine with the features
# each host builds it with: the server's (`server`), the phones' (`machine`, D-267), its tests'
# (`std`) and its defaults, and a browser's on wasm32 (every feature, none, and the tests' `render`); the
# hosts: server/host with every database engine and with SQLite alone, cli/host, the splitter
# (split/), web/host on wasm32
# with each set of its features, web/memory here and on wasm32; the phones' crates (native/) here,
# and for Android (with its NDK) and the iOS simulator (on macOS) where rustup has their targets; and
# server/test's wasm module. Each one a machine can't lint is skipped, and the run says so. Clippy is
# the cargo on PATH's when it has it (CI's), else rustup's, given clippy. CI runs it in the engine's
# job. An unsafe block without a `// SAFETY:` comment saying why it is sound is an error
# (clippy::undocumented_unsafe_blocks), but in the glue.
lint-rust:
    #!/usr/bin/env bash
    set -euo pipefail
    # The policy, for every crate (here alone, not in each crate's Cargo.toml): rustc's
    # warnings and clippy's default lints are errors, and so is an unsafe block without a
    # `// SAFETY:` comment, except those allowed below, each with why. A lint allowed at one place in
    # the code says why there (`reason = "…"`). The glue (roc_platform_abi.rs) is allowed clippy's
    # lints where its module is declared.
    allowed=(
        # Types are written where they're used (a map of callbacks, a node's parts): an alias for
        # each would hide what it holds.
        clippy::type_complexity
    )
    levels=(-D warnings -W clippy::undocumented_unsafe_blocks)
    for lint in "${allowed[@]}"; do levels+=(-A "$lint"); done
    say() { echo "just lint-rust: $*" >&2; }
    failed=()
    say "formatting"
    just fmt-rust --check || failed+=("formatting: run \`just fmt-rust\`")
    if ! cargo clippy --version >/dev/null 2>&1; then
        if ! command -v rustup >/dev/null && [ -x .tools/rust/cargo/bin/rustup ]; then
            export RUSTUP_HOME=$PWD/.tools/rust/rustup CARGO_HOME=$PWD/.tools/rust/cargo PATH=$PWD/.tools/rust/cargo/bin:$PATH
        fi
        command -v rustup >/dev/null || { say "the cargo on PATH has no clippy, and there's no rustup to add it"; exit 1; }
        cargo clippy --version >/dev/null 2>&1 || rustup component add clippy
    fi
    has() { [ -d "$(rustc --print sysroot)/lib/rustlib/$1" ]; }
    has wasm32-unknown-unknown || rustup target add wasm32-unknown-unknown
    say "$(cargo clippy --version)"
    # Android's C (ring's) is compiled by the NDK's clang, as rocx finds it (rocx-cli/Android.roc's `ndk!`).
    ndk="${ANDROID_NDK:-}"
    if [ -z "$ndk" ]; then
        for candidate in "$PWD"/.tools/android-ndk/libexec/android-sdk/ndk/* "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/ndk/*; do
            [ -d "$candidate/toolchains" ] && ndk="$candidate"
        done
    fi
    clang=$(ls "$ndk"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android29-clang 2>/dev/null | head -1 || true)
    # Each run: a crate's folder, the target (- for this machine), cargo's flags.
    runs=(
        "engine|-|--all-targets --features server"
        "engine|-|--all-targets --features std"
        "engine|-|--all-targets --features std,render"
        "engine|-|--all-targets"
        "engine|-|--features machine"
        "engine|wasm32-unknown-unknown|--no-default-features --features browser,full"
        "engine|wasm32-unknown-unknown|--no-default-features --features browser"
        "engine|wasm32-unknown-unknown|--no-default-features --features browser,full,render"
        "server/host|-|--all-targets"
        "server/host|-|--no-default-features"
        "cli/host|-|--all-targets"
        "split|-|--all-targets"
        "web/memory|-|--all-targets"
        "web/memory|wasm32-unknown-unknown|"
        "web/host|wasm32-unknown-unknown|"
        "web/host|wasm32-unknown-unknown|--no-default-features"
        "web/host|wasm32-unknown-unknown|--features render"
        "server/test/wasm/module|wasm32-unknown-unknown|"
        "native|-|--workspace --all-targets"
        "native/module|wasm32-unknown-unknown|"
        "native|aarch64-linux-android|-p rocx-android"
        "native|aarch64-apple-ios-sim|-p rocx-ios"
    )
    skipped=()
    for run in "${runs[@]}"; do
        IFS='|' read -r dir target flags <<< "$run"
        named="$dir${flags:+ $flags}"
        [ "$target" = - ] || named="$named --target $target"
        args=(--manifest-path "$dir/Cargo.toml")
        read -r -a more <<< "$flags"
        args+=(${more[@]+"${more[@]}"})
        env=()
        case "$target" in
            *-ios-sim) if [ "$(uname -s)" != Darwin ]; then skipped+=("$named: iOS's SDK is macOS's"); continue; fi ;;
        esac
        if [ "$target" != - ]; then
            args+=(--target "$target")
            if ! has "$target"; then skipped+=("$named: no $target in this Rust (rustup target add $target)"); continue; fi
        fi
        case "$target" in
            *-android)
                if [ -z "$clang" ]; then skipped+=("$named: no Android NDK (native/README.md)"); continue; fi
                env=(CC_aarch64_linux_android="$clang" AR_aarch64_linux_android="$(dirname "$clang")/llvm-ar") ;;
        esac
        say "$named"
        env ${env[@]+"${env[@]}"} cargo clippy -q "${args[@]}" -- "${levels[@]}" || failed+=("$named")
    done
    for why in ${skipped[@]+"${skipped[@]}"}; do say "skipped $why"; done
    if [ ${#failed[@]} -gt 0 ]; then
        for run in "${failed[@]}"; do say "failed: $run"; done
        exit 1
    fi
    say "clean"

# Type-checks the site, both programs, with reports pointed into .rocx files: the server's, and the
# browser's, built from the copy of the site in which a route file has no middleware and a
# <NoHydration> no children (site/build/client, whose main.roc rocx build writes). Its prepare step
# builds it, refusing Html.source_text in its hand-written Roc as `rocx check` does an app's (D-172).
# Then the example apps and the packages' examples (`examples-check`; `just examples` builds and
# tests the example apps too, and `just test-server` runs the packages' examples' tests). First, that
# everything is formatted (`just fmt` formats it), and that no package is copied into an app by hand
# (test/no-copies.test.mjs: an app imports a package's module by the package's name).
check: (fmt "--check")
    node --test test/no-copies.test.mjs
    {{ rocx }} site prepare
    {{ rocx }} check -- {{ roc }} check site/main.roc
    {{ rocx }} check -- {{ roc }} check site/build/client/main.roc
    just examples-check

# How long checking takes (test/check-times.mjs): each example app's and the docs site's `rocx
# generate`, and `rocx check` of each of its programs with no cache (all of the work, every time), the
# median of three, as a table; `--baseline <file>` compares with an earlier run's `--out <file>`.
# CI runs it after `just check`, against the last green master run's, and warns when a check got
# slower by half (and by 250 ms or more), so checking that grows slow is seen.
check-times *args:
    ROC={{ roc }} node test/check-times.mjs {{ args }}

# Run it after adding a DECISIONS.md entry or changing a status: `just test-rocx` fails while the
# index is stale, and says which part of it (test/decisions.mjs's `parts`) a new entry needs.
# Writes ARCHITECTURE.md's "Which decisions hold" from DECISIONS.md's Status lines (D-178).
decisions-index:
    node test/decisions.mjs --write

# Frees the disk of build artifacts nothing has written to for `days` days (two by default; `just
# prune 0` takes every one). None of it is source, and each is made again by the build that needs
# it. `just setup` ends with it, so it happens without anyone thinking of it:
# - the Roc compiler's cache (~/Library/Caches/roc, or $XDG_CACHE_HOME/roc), which has no limit of
#   its own: a day of builds adds gigabytes;
# - Zig's cache and output in the fork's clone and each of its worktrees (ROC_FORK's): each wholly,
#   when idle, as Zig's cache can't lose a part; and one over 20 GB, when no zig is running;
# - the fork's compilers in .tools/roc-fork other than the pin's and the one in use, three times
#   `days` old (six days: `just setup` builds or downloads one again);
# - cargo's target directories in this repository's worktrees other than the main checkout.
# It says how much it freed, and how much is free.
prune days="2":
    #!/usr/bin/env bash
    set -uo pipefail
    main=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
    minutes=$(( {{ days }} * 1440 ))
    say() { echo "just prune: $*" >&2; }
    free() { df -Pk "$main" | awk 'NR==2 { print $4 }'; }
    # Whether a directory is there and no file in it was written within the time.
    idle() { [ -d "$1" ] && [ -z "$(find "$1" -type f -mmin "-$minutes" -print -quit 2>/dev/null)" ]; }
    before=$(free)
    for cache in "$HOME/Library/Caches/roc" "${XDG_CACHE_HOME:-$HOME/.cache}/roc"; do
        if [ -d "$cache/files-v2" ]; then
            # A file each, by its own age: one a compiler still reads is made again when it is gone.
            find "$cache/files-v2" -type f -mmin "+$minutes" -delete 2>/dev/null
            find "$cache/files-v2" -mindepth 1 -type d -empty -delete 2>/dev/null
        fi
        # What a build that ended left of its scratch.
        [ -d "$cache/tmp" ] && find "$cache/tmp" -mindepth 1 -maxdepth 1 -mmin +1440 -exec rm -rf {} + 2>/dev/null
    done
    fork="{{ roc_fork }}"
    if [ -d "$fork/.git" ]; then
        while read -r tree; do
            for built in "$tree/.zig-cache" "$tree/zig-out"; do
                [ -d "$built" ] || continue
                if idle "$built"; then
                    rm -rf "$built"
                elif [ "$(du -sk "$built" | cut -f1)" -gt $((20 * 1024 * 1024)) ] && ! pgrep -x zig >/dev/null; then
                    say "$built is over 20 GB: removed (the next build there starts from nothing)"
                    rm -rf "$built"
                fi
            done
        done < <(git -C "$fork" worktree list --porcelain | sed -n 's/^worktree //p')
    fi
    if [ -d "$main/.tools/roc-fork" ]; then
        using=$(readlink "$main/.tools/roc-active" 2>/dev/null | cut -d/ -f2)
        for compiler in "$main"/.tools/roc-fork/*; do
            case "$(basename "$compiler")" in
                *"{{ roc_fork_commit }}"*) continue ;;
            esac
            [ -n "$using" ] && case "$(basename "$compiler")" in *"$using"*) continue ;; esac
            [ -n "$(find "$compiler" -maxdepth 0 -mmin "+$(( minutes * 3 ))" 2>/dev/null)" ] && rm -rf "$compiler"
        done
    fi
    while read -r tree; do
        [ "$tree" = "$main" ] && continue
        for target in "$tree"/{server/host,cli/host,web/host,web/memory,engine,native,native/module}/target "$tree/web/host/target-render"; do
            idle "$target" && rm -rf "$target"
        done
    done < <(git worktree list --porcelain | sed -n 's/^worktree //p')
    after=$(free)
    freed=$(( (after - before) / 1048576 ))
    [ "$freed" -gt 0 ] && say "freed $freed GB"
    say "$(( after / 1048576 )) GB free"
    if [ "$after" -lt $((30 * 1048576)) ]; then
        say "under 30 GB: \`du -d1 -h ~ | sort -rh | head\` says where the rest is"
    fi

# The next free DECISIONS.md number: one above the highest taken anywhere here, in every branch's
# DECISIONS.md (local and remote, as committed) and every worktree's (as it is on disk, an entry not
# committed yet). The numbers taken above master's last are listed first, each with where. Several
# sessions write entries at once: run it right before committing an entry, and again before landing.
next-decision:
    #!/usr/bin/env bash
    set -euo pipefail
    numbers() { awk -v where="$1" '/^## D-[0-9]+/ { sub(/^## D-/, ""); print $1 + 0, where }'; }
    taken=$(
        git for-each-ref --format='%(refname:short)' refs/heads refs/remotes | while read -r ref; do
            git show "$ref:DECISIONS.md" 2>/dev/null | numbers "$ref" || true
        done
        git worktree list --porcelain | sed -n 's/^worktree //p' | while read -r tree; do
            [ ! -f "$tree/DECISIONS.md" ] || numbers "${tree/#$HOME/\~} (on disk)" < "$tree/DECISIONS.md"
        done
    )
    last=$(git show master:DECISIONS.md | numbers master | sort -n | tail -1 | cut -d' ' -f1)
    echo "$taken" | awk -v last="$last" '$1 > last { where[$1] = where[$1] (where[$1] ? ", " : "") substr($0, index($0, " ") + 1) }
        END { for (n in where) printf "D-%03d is taken: %s\n", n, where[n] }' | sort
    echo "$taken" | sort -n | tail -1 | awk '{ printf "D-%03d\n", $1 + 1 }'

# Formats the Roc of the site, the packages (packages/*), the platforms and the example apps
# (`examples`, below) with roc fmt: each .rocx file's (its markup kept as written) and each
# hand-written .roc file. `just fmt --check` only says which aren't formatted.
fmt *args:
    ROC={{ roc }} {{ rocx }} fmt {{ args }} rocx-cli cli/platform site packages templates web/platform server/platform {{ examples }}

# Checks the editor support (editors/): every .rocx file git tracks, tokenized by VS Code's
# TextMate engine with the grammar in editors/grammars, must end with its markup closed, or the
# grammar took a `<` for markup that wasn't; then the VS Code extension's tests (its reading of
# rocx's reports, its tasks against a stand-in for VS Code). The engine (vscode-textmate and
# vscode-oniguruma, from npm) is installed once into .tools/grammar. The transpiler's corpus
# (test/transpile/) is left out where the grammar can't follow it: the cases rocx refuses, which leave
# markup open on purpose, and two the grammar reads wrong (TODO.md).
grammar-check:
    test -d .tools/grammar/node_modules/vscode-textmate || npm install --silent --no-save --no-package-lock --prefix .tools/grammar vscode-textmate@9 vscode-oniguruma@2
    git ls-files -z '*.rocx' ':!:test/transpile/**/*-refused.rocx' ':!:test/transpile/code/markup-starts.rocx' ':!:test/transpile/text/raw.rocx' | xargs -0 node editors/check-grammar.cjs .tools/grammar/node_modules editors/grammars
    node --test 'editors/vscode/test/*.test.mjs'

# The VS Code extension (editors/vscode, with the rocx grammar from editors/grammars), packaged
# into editors/build/rocx.vsix by vsce (from npm) and installed into VS Code (`code` on
# the PATH), for every workspace. Again after a pull, to update it.
vscode-extension:
    rm -rf editors/build/vscode && mkdir -p editors/build/vscode/syntaxes
    cp editors/vscode/package.json editors/vscode/extension.js editors/vscode/reports.js editors/vscode/lsp.js editors/vscode/README.md editors/build/vscode/
    cp -R editors/vscode/icons editors/build/vscode/
    cp editors/grammars/rocx.tmLanguage.json editors/grammars/rocx.language-configuration.json editors/build/vscode/syntaxes/
    cd editors/build/vscode && npx --yes @vscode/vsce@3 package --no-dependencies --skip-license --out ../rocx.vsix
    code --install-extension editors/build/rocx.vsix --force

# The Orca plugin (editors/orca, with every grammar from editors/grammars: Orca colours only what a
# plugin ships), put together in editors/build/orca and installed into Orca. Again after a pull.
orca-plugin:
    rm -rf editors/build/orca && mkdir -p editors/build/orca/syntaxes
    cp editors/orca/orca-plugin.json editors/orca/README.md editors/build/orca/
    cp editors/grammars/* editors/build/orca/syntaxes/
    orca plugin validate editors/build/orca
    orca plugin install "$PWD/editors/build/orca"

# The example apps: each examples/<name>/main.roc that git tracks, by its directory. Only tracked
# ones: an untracked directory under examples/ (a private repo of one's own, say) is never built,
# formatted or tested.
examples := `git ls-files 'examples/*/main.roc' | xargs -n1 dirname | tr '\n' ' '`

# The packages' example apps: each packages/<name>/example/main.roc that git tracks, by its directory
# (`examples-check` and `examples-release` take them with the example apps).
package_examples := `git ls-files 'packages/*/example/main.roc' | xargs -n1 dirname | tr '\n' ' '`

# `rocx test`'s `--browser` (D-258: each story's page opened in Chromium too, hydrated strictly,
# with no error or warning on its console as it loads) wherever the repository's browser tests run
# in Chromium: its headless shell found and Chromium among `ROCX_ENGINES` (web/test/browser.mjs's
# `findChrome` and `engines`); else nothing, and the run says once that it skipped them. Where browsers are required (in CI, or
# with `ROCX_BROWSERS=required`), a missing Chromium fails the recipe instead, as it fails their tests.
story_browser := `node --input-type=module -e 'const driver = await import(process.cwd() + "/web/test/browser.mjs"); if (driver.engines().includes("chromium") && driver.findChrome()) console.log("--browser");'`

# The packages' JavaScript tests, which `test-server` runs: each packages/<name>/test/*.test.mjs and
# packages/<name>/example/test/*.test.mjs that git tracks, so a new package's run with no line here
# (helper modules there don't end in .test.mjs).
package_tests := `git ls-files ':(glob)packages/*/test/*.test.mjs' ':(glob)packages/*/example/test/*.test.mjs' | tr '\n' ' '`

# Builds, checks and tests every example app (or the ones named: `just examples tasks echo`), as
# each one's README says to: `rocx check` (rocx generate, and the browser's copy; its hand-written
# Roc refused where it calls Html.source_text; its server program type-checked, and its browser
# program when it has one: component pages, for which the build writes the copy's main.roc; an app
# of endpoints alone, as echo is, has none, and the build says so), each with reports at .rocx
# lines; its SQL, checked by its database engine (`rocx check --sql`, D-058); its expects, tests in
# Roc and stories (`rocx test`, each story's page in Chromium too: `story_browser`); and its node
# tests, examples/<name>/test/*.test.mjs, when
# it has them (a glob: `node --test <dir>` doesn't find them on Node 24; helper modules there
# don't end in .test.mjs). They need nothing for their database, all on SQLite (each test makes a
# file of its own), and the browsers (Chromium and Gecko) for their browser tests, which skip
# without them (fail, in CI or with ROCX_BROWSERS=required); the browser's host first (`web-host`;
# `rocx check --sql` builds the server's). Every example is run, and those that
# failed are named at the end.
#
# Not part of `just test`: each example's tests build its wasm and its server (some minutes for
# them all), and `just test` is already the long one. `just check` does
# the quick half (`examples-check`: `rocx check`), so a change to the
# platform that breaks an example's code fails `just check`; run `just examples` before landing a
# change to the platforms, the packages or an example, to see each app still work.
examples *names: server-host web-host
    #!/usr/bin/env bash
    set -uo pipefail
    failed=()
    for dir in {{ if names == "" { examples } else { names } }}; do
        dir="examples/${dir#examples/}"
        name=$(basename "$dir")
        echo "== $name"
        if just examples-check "$name" \
            && ROC={{ roc }} {{ rocx }} check --sql "$dir" \
            && {{ rocx }} test "$dir" {{ story_browser }} \
            && { ! compgen -G "$dir/test/*.test.mjs" >/dev/null || ROC={{ roc }} node --test "$dir/test/*.test.mjs"; }; then
            echo "== $name: ok"
        else
            echo "== $name: FAILED" >&2
            failed+=("$name")
        fi
    done
    if [ ${#failed[@]} -gt 0 ]; then
        echo "Examples that failed: ${failed[*]}" >&2
        exit 1
    fi

# Plate to deploy at a host of yours (`just plate-release https://plate.example.com`): its Android app
# and the app's update over the air, signed with Plate's keys (examples/plate/.env.deploy, whose
# .example says how they are made) and written into static/, then the image with both beside the server
# (examples/plate/build/), for arm64 or, with `x64musl` after the address, x64. It says what to do with
# it; it deploys nothing. The host's newest update is fetched first, so a phone half way through taking
# it still finds its files; `--first` says nothing is deployed there yet. Refused: a tree with changes (the release is named by its commit), an APK
# signed with the debug key, and anything that holds this machine's home directory.
[arg("first", long="first", value="yes")]
plate-release origin target="arm64musl" first="":
    #!/usr/bin/env bash
    set -euo pipefail
    origin="{{ trim_end_match(origin, "/") }}"
    case "$origin" in https://*) ;; *) echo "just plate-release: an https:// address, such as https://plate.example.com" >&2; exit 2 ;; esac
    if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
        echo "Commit first: the release is named by the commit it is built from." >&2
        exit 1
    fi
    tag=$(git rev-parse --short=12 HEAD)
    plate=examples/plate
    if [ -f "$plate/.env.deploy" ]; then set -a; source "$plate/.env.deploy"; set +a; fi
    for name in ROCX_ANDROID_KEYSTORE ROCX_ANDROID_KEYSTORE_PASSWORD ROCX_UPDATES_KEY; do
        if [ -z "${!name:-}" ]; then echo "$name must be set in $plate/.env.deploy (.env.deploy.example says how it is made)" >&2; exit 1; fi
    done
    rocx="{{ rocx }}"
    tmp=$(mktemp -d)
    built=""
    trap 'rm -rf "$tmp"; if [ -z "$built" ]; then rm -rf "$plate/static/android" "$plate/static/updates"; fi' EXIT
    rm -rf "$plate/static/android" "$plate/static/updates"
    mkdir -p "$plate/static/android" "$plate/static/updates" "$plate/build"
    if [ -z "{{ first }}" ] && ! node "$plate/deploy/fetch-updates.mjs" "$origin/updates" "$plate/static/updates"; then
        echo "The updates at $origin can't be read. Nothing deployed there yet? Then: just plate-release $origin --first" >&2
        exit 1
    fi
    "$rocx" build "$plate" --android --update
    "$rocx" build "$plate" --android --shrink --origin "$origin" --out "$plate/static/android/plate.apk" 2>&1 | tee "$tmp/said"
    if ! grep -q "signed by the app's release key" "$tmp/said"; then
        echo "Not kept: the APK isn't signed with Plate's own key." >&2
        exit 1
    fi
    # What is packed is looked into: nothing of this machine goes to anyone's phone.
    mkdir "$tmp/open"
    unzip -q "$plate/static/android/plate.apk" -d "$tmp/open/apk"
    for file in "$plate"/static/updates/files/*; do gunzip -c < "$file" > "$tmp/open/$(basename "$file")"; done
    leaks=$(grep -rlF "${HOME:?}" "$tmp/open" || true)
    if [ -n "$leaks" ]; then
        printf "Not kept: these hold this machine's home directory:\n%s\n" "$leaks" >&2
        exit 1
    fi
    "$rocx" build "$plate" --image --target "{{ target }}" --tag "plate:$tag" --out "$plate/build/plate-$tag.tar"
    built=yes
    echo
    echo "Plate $tag for $origin: $plate/build/plate-$tag.tar"
    echo "On the server, with $plate/deploy/compose.yml and its .env ($plate/.env.example):"
    echo "  docker load < plate-$tag.tar"
    echo "  PLATE_RELEASE=$tag docker compose -f compose.yml up -d"

# Every example app, and every package's example (or the ones named: `just examples-release journal
# packages/auth/example`), as it is deployed: `rocx build` (its server --opt=speed with the database
# engine its program names, its browser's wasm --opt=size), then its node tests against a server
# built --opt=speed (`ROCX_TEST_OPT=speed`, which buildForTests reads). The compiler's optimized
# build meets bugs a dev build doesn't (test/compiler-bugs/), and `rocx check` and `just examples`
# check the dev build. Slow (each server built for speed twice); run it before a compiler pin bump,
# and after a change to the platforms or the packages. Every one is run, and those that failed are
# named at the end.
examples-release *names: server-host web-host
    #!/usr/bin/env bash
    set -uo pipefail
    all="{{ examples }} {{ package_examples }}"
    failed=()
    for dir in {{ if names == "" { "$all" } else { names } }}; do
        case "$dir" in examples/*|packages/*) ;; *) dir="examples/$dir" ;; esac
        echo "== $dir"
        if ROC={{ roc }} {{ rocx }} build "$dir" --out "$dir/build/release" \
            && { ! compgen -G "$dir/test/*.test.mjs" >/dev/null || ROCX_TEST_OPT=speed ROC={{ roc }} node --test "$dir/test/*.test.mjs"; }; then
            echo "== $dir: ok"
        else
            echo "== $dir: FAILED" >&2
            failed+=("$dir")
        fi
    done
    if [ ${#failed[@]} -gt 0 ]; then
        echo "Examples that failed in release mode: ${failed[*]}" >&2
        exit 1
    fi

# The server platform's host (server/host, Rust) as server/platform/targets/<target>/libhost.a, as
# the tests and rocx build it (`rocx self-build --host server`: when its Rust or the engine's
# changed): before the tests, which run at once, so that in a fresh clone (CI's) they don't each
# build it from nothing, waiting on one another (rocx dev's test gave up after 10 minutes on Linux).
server-host:
    {{ rocx }} self-build --host server

# The browser's engine (web/host, Rust), which every app's wasm runs over (D-279), as `rocx dev` and
# site/build.mjs build it (`rocx self-build --host web`): web/platform/targets/wasm32/engine.wasm, and
# host.wasm beside it, the object it and a release's are linked from (cargo's library for wasm32, made
# one by `zig wasm-ld -r`), when they aren't there or its Rust is newer.
web-host:
    {{ rocx }} self-build --host web

# The quick half of `examples` (every example app and every package's example, `package_examples`,
# or those named: `just examples-check tasks packages/auth/example`): `rocx check` (rocx generate
# with the browser's copy in <dir>/build/client, the app's hand-written Roc refused where it calls
# Html.source_text, then both programs type-checked with reports at .rocx lines, the browser's when
# the build wrote one). No wasm, no server, no tests.
examples-check *names:
    #!/usr/bin/env bash
    set -euo pipefail
    for dir in {{ if names == "" { examples + " " + package_examples } else { names } }}; do
        case "$dir" in examples/*|packages/*) ;; *) dir="examples/$dir" ;; esac
        # rocx generate, then the compiler on the server's program and the browser's, from the sources.
        {{ rocx }} check "$dir"
    done

# What each app's browser downloads as a release ships it (test/sizes.mjs): each example's wasm and
# start.js as `just examples` built them, and the docs site's as `just site` did, raw, gzipped and
# brotli'd; `--baseline <file>` compares with an earlier run's `--out <file>`. CI prints it in the
# examples' and the site's jobs' summaries, against master's last run: information, never a failure.
sizes *args:
    node test/sizes.mjs {{ args }}

# Measures the example apps for the docs' examples page (/examples) into site/example-apps.json:
# each one's browser half (its wasm and the engine's, as rocx build ships them) raw, gzipped and brotli'd, and what it is made of.
# `just example-apps tasks plate` measures those alone; `just example-apps --bench` also runs echo's
# server under bombardier (a minute or so; best on a quiet machine). Run it after a change that
# moves the sizes, and commit the file: the site's build reads it, and doesn't measure.
example-apps *args:
    ROC={{ roc }} node site/example-apps.mjs {{ args }}

# Runs examples/sqlite-vs-turso's benchmark for its docs page (/examples/sqlite-vs-turso) into
# site/sqlite-vs-turso.json: the app built with --opt=speed, then on SQLite, on Turso (MVCC) and on
# Turso in WAL mode, each on files kept for the whole of it, POST /bench at size 100 ten times in a
# row (after a warm-up) and POST /bench/big at a million orders ten times in a row on another, every
# run's times kept, with the machine they ran on (eight minutes or so; best on a quiet machine,
# plugged in). `just db-bench --size 10 --orders 100000 --series 3` for a quick look. Commit the
# file: the site's build reads it, and doesn't measure.
db-bench *args:
    ROC={{ roc }} node site/sqlite-vs-turso.mjs {{ args }}

# Roc Solid in js-framework-benchmark (benchmarks/jsframework/README.md): `just js-bench entries`
# builds our two entries into the benchmark's clone (~/jsfb/js-framework-benchmark), `just js-bench
# bench` measures them beside vanillajs, Solid, Leptos, Joy and React (two rounds, about an hour and
# a half, headless, the benchmark's server on 8089) into site/js-framework-benchmark.json. Commit
# the file. Only on the user's go, on mains, with nothing else running (ROCX_GATE_EXCLUSIVE=1).
js-bench *args:
    ROC={{ roc }} node benchmarks/jsframework/run.mjs {{ args }}

# Takes the example apps' screenshots for their docs pages (/examples/<app>) into
# site/static/shots/<app>/, as site/AppNotes.roc names them: each app built and started as its tests
# start it (DATABASE_URL for those on Postgres), given something to show, and each scene taken in
# Chromium, dark, wide or on a phone, as WebP. `just example-shots tasks` takes one app's. Commit
# them: the site's test checks every one AppNotes names is there.
example-shots *names:
    ROC={{ roc }} node site/example-shots.mjs {{ names }}

# The transpiler's corpus and what `rocx generate` writes (test/corpus.mjs), checked against what
# this tree's rocx writes now: each case in test/transpile/ (a .rocx file, and beside it its .roc or
# its .error, the browser's copy where it differs, what else the transpiler and Retired.roc say of
# it), and Generated/ of test/e2e/app and of templates/app (test/generate/). `--check` (or nothing)
# lists the differences and fails on one; `--record` records what rocx writes now, for a change to
# it: review its diff. `just corpus --record holes/ e2e` records those cases and apps alone.
corpus *args:
    ROC={{ roc }} node test/corpus.mjs {{ args }}

# The conformance suite (test/conformance/run.mjs, D-158): web/test/app's pages and web/test/nav's,
# with scripted steps, in the browser on the engine (this tree's web/, in Chromium and in Gecko) and
# on rocx-engine through the phones' runner (native/mac, the phone's engine, on macOS or Linux),
# their documents compared after each step with the recorded reference (test/conformance/reference/:
# web/runtime.js's documents from before D-158, a page changed since the engine's), the differences
# listed in test/conformance/build/report.md. `just conformance --pages nav`, `--targets
# recorded,web-engine-gecko`, `--web-tree <ref or worktree>` (a ref is unpacked and built with its
# own rocx), `--check` (fails on a difference: CI), `--record --pages <page> --targets web-engine`
# (that page's reference recorded again, for a page that changed: review its diff). Ports 8740-8749.
conformance *args:
    ROC={{ roc }} node test/conformance/run.mjs {{ args }}

# Two trees measured side by side (benchmarks/measure/): `just measure download --base master
# --branch <tree>` (each app's browser download, wasm and JS, raw, gzip and brotli: hello, tasks,
# board, journal and the site), `just measure render --branch <tree>` (the server's render time per
# page, and whether both answer the same HTML), each against where the branch left master by default
# (or `--base <tree or ref>`); `just measure shots [--targets chromium,gecko,android,ios]` (the same
# pages of hello, tasks, board and journal on each front end); `just measure compare-shots <dir>
# <dir>` (two trees' shots, pixel by pixel); `just measure jsbench name=<dir> …` and `just measure
# rows name=<dir> …` (js-framework-benchmark's keyed entries built by each, side by side). A tree that
# is a git ref is unpacked under $TMPDIR/rocx-measure and built with its own rocx. Ports 8740-8749.
measure what *args:
    ROC={{ roc }} node benchmarks/measure/{{ what }}.mjs {{ args }}

# Regenerates the platforms' glue after a change to a header: server/host/src/roc_platform_abi.rs,
# cli/host/src/roc_platform_abi.rs (rocx's platform) and engine/src/roc_platform_abi.rs (rocx-engine:
# the web platform's hosted functions in Rust, for the browser's host and the phones', D-158). First
# the server platform's copies of web/platform's modules, which its header reaches (`rocx self-build`).
glue:
    {{ rocx }} self-build >/dev/null
    {{ roc }} glue .tools/glue/src/RustGlue.roc server/host/src/ server/platform/main.roc
    {{ roc }} glue .tools/glue/src/RustGlue.roc cli/host/src/ cli/platform/main.roc
    {{ roc }} glue .tools/glue/src/RustGlue.roc engine/src/ web/platform/main.roc

# Fails when the glue the repository holds isn't what the headers make now (a header changed without
# `just glue`, or the pin moved): `just glue`, then any difference in the three files, listed. CI
# runs it after `just check`. It writes the glue it compares, as `just glue` does; a file that comes
# out the same keeps the time it had, so the hosts and bin/rocx aren't built again after it.
glue-check:
    #!/usr/bin/env bash
    set -euo pipefail
    files="server/host/src/roc_platform_abi.rs cli/host/src/roc_platform_abi.rs engine/src/roc_platform_abi.rs"
    was="$(mktemp -d)"
    trap 'rm -rf "$was"' EXIT
    for f in $files; do mkdir -p "$was/$(dirname "$f")"; cp -p "$f" "$was/$f"; done
    just glue
    for f in $files; do if cmp -s "$f" "$was/$f"; then touch -r "$was/$f" "$f"; fi; done
    if [ -n "$(git status --porcelain -- '*roc_platform_abi.rs')" ]; then
        git status --short -- '*roc_platform_abi.rs' >&2
        git diff --stat -- '*roc_platform_abi.rs' >&2
        echo "The glue above isn't what the platforms' headers make: run \`just glue\` and commit what it writes." >&2
        exit 1
    fi
    echo "The glue is what the headers make."

# A release of rocx (spike/install/DESIGN.md §3; .github/workflows/release.yml runs these), all in
# release/out/ (gitignored): what is built per target (`release-hosts`), the fork's pinned
# compilers (`release-compilers`), the archives with SHA256SUMS, install.sh and a candidate
# nix/release.json (`release-pack`), and an install of them, tested (`release-test`). Publishing is
# the workflow's, on a tag the user pushes.

# What a release carries that is built per target (release/hosts.sh), into release/out/hosts/: the
# ones named, or what this machine builds (a Mac: arm64mac, arm64musl, x64musl, wasm32 and android, the
# phones' half; Linux: arm64musl, x64musl and wasm32, and android on x86_64). A musl target needs
# rustup's target and llvm-strip (`rustup component add llvm-tools`); android, Android's SDK and NDK,
# Java and kotlinc (native/README.md, "Setting up").
release-hosts *targets:
    ROC={{ roc }} ROCX={{ rocx }} release/hosts.sh {{ targets }}

# The linkers a release carries (D-226): Zig's binary for each archive's target, which rocx links
# an app's browser wasm with (`zig wasm-ld`, keeping the relocations its splitter reads). Each
# downloaded from ziglang.org at zig_version and checked against its pin, the binary alone taken
# out (it needs nothing of Zig's lib/ to link), into release/out/linkers/<archive>/zig: all three,
# or those named (macos_arm64, linux_arm64, linux_x86_64).
release-linkers *archives:
    #!/usr/bin/env bash
    set -euo pipefail
    for archive in {{ if archives == "" { "macos_arm64 linux_arm64 linux_x86_64" } else { archives } }}; do
        case "$archive" in
            macos_arm64) os=aarch64-macos; sha={{ zig_sha256_aarch64_macos }} ;;
            linux_arm64) os=aarch64-linux; sha={{ zig_sha256_aarch64_linux }} ;;
            linux_x86_64) os=x86_64-linux; sha={{ zig_sha256_x86_64_linux }} ;;
            *) echo "No linker for $archive: macos_arm64, linux_arm64 or linux_x86_64" >&2; exit 2 ;;
        esac
        dir="release/out/linkers/$archive"
        if [ "$(cat "$dir/.sha256" 2>/dev/null)" = "$sha" ] && [ -x "$dir/zig" ]; then echo "$dir: downloaded already"; continue; fi
        rm -rf "$dir" "$dir.tar.xz"
        mkdir -p "$dir"
        {{ curl }} -o "$dir.tar.xz" "https://ziglang.org/download/{{ zig_version }}/zig-$os-{{ zig_version }}.tar.xz"
        got=$({ sha256sum "$dir.tar.xz" 2>/dev/null || shasum -a 256 "$dir.tar.xz"; } | cut -c1-64)
        if [ "$got" != "$sha" ]; then echo "zig-$os-{{ zig_version }}.tar.xz: SHA-256 $got, not the pinned $sha" >&2; exit 1; fi
        tar -xJf "$dir.tar.xz" -C "$dir" --strip-components 1 "zig-$os-{{ zig_version }}/zig"
        rm "$dir.tar.xz"
        chmod 755 "$dir/zig"
        echo "$sha" > "$dir/.sha256"
        echo "$dir/zig"
    done

# The fork's compilers a release carries, each downloaded from this repository's release of it
# (roc-fork-<the commit's first 10>) and checked against its pin, into
# release/out/compilers/<os>/bin/roc: all three, or those named (macos_apple_silicon, linux_arm64,
# linux_x86_64). One with no pin yet fails: `just roc-fork-linux x86_64`, then `just
# publish-roc-fork`, on the machine with the fork.
release-compilers *oses:
    #!/usr/bin/env bash
    set -euo pipefail
    commit={{ roc_fork_commit }}
    release="roc-fork-${commit:0:10}"
    for os in {{ if oses == "" { "macos_apple_silicon linux_arm64 linux_x86_64" } else { oses } }}; do
        case "$os" in
            macos_apple_silicon) sha={{ roc_fork_sha256_macos_apple_silicon }} ;;
            linux_arm64) sha={{ roc_fork_sha256_linux_arm64 }} ;;
            linux_x86_64) sha={{ roc_fork_sha256_linux_x86_64 }} ;;
            *) echo "No compiler for $os: macos_apple_silicon, linux_arm64 or linux_x86_64" >&2; exit 2 ;;
        esac
        if [ -z "$sha" ]; then
            echo "No prebuilt compiler pinned for $os (roc_fork_sha256_$os is empty): just roc-fork-linux ${os#linux_}, then just publish-roc-fork, on the machine with the fork" >&2
            exit 1
        fi
        dir="release/out/compilers/$os"
        if [ "$(cat "$dir/.sha256" 2>/dev/null)" = "$sha" ] && [ -x "$dir/bin/roc" ]; then echo "$dir: downloaded already"; continue; fi
        rm -rf "$dir" "$dir.tar.xz"
        mkdir -p "$dir"
        {{ curl }} -o "$dir.tar.xz" "https://github.com/Roc-Solid/rocx/releases/download/$release/$release-$os.tar.xz"
        got=$({ sha256sum "$dir.tar.xz" 2>/dev/null || shasum -a 256 "$dir.tar.xz"; } | cut -c1-64)
        if [ "$got" != "$sha" ]; then echo "$release-$os.tar.xz: SHA-256 $got, not the pinned $sha" >&2; exit 1; fi
        tar -xJf "$dir.tar.xz" -C "$dir"
        rm "$dir.tar.xz"
        echo "$sha" > "$dir/.sha256"
        echo "$dir/bin/roc"
    done

# The archives, SHA256SUMS, install.sh and a candidate nix/release.json (release/pack.sh), from
# release/out/hosts and the compilers: `just release-pack 2026.11.25`, or `just release-pack
# 0.0.0-test --draft` to try it with changes in the tree. `--targets macos_arm64,linux_arm64,...`
# names the archives (by default, each whose rocx and compiler are here).
release-pack *args:
    ROC_FORK_COMMIT={{ roc_fork_commit }} release/pack.sh {{ args }}

# Installs what `release-pack` made into a temporary home, from a local server, and checks it
# (release/test-install.sh): the release workflow's smoke test.
release-test *args:
    release/test-install.sh {{ args }}
