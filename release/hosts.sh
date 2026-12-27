#!/usr/bin/env bash
# What a release carries that is built per target (`just release-hosts`), put in
# release/out/hosts/<target>/ for release/pack.sh:
#   arm64mac, arm64musl, x64musl: `rocx`, bin/rocx built for the target, and `server/`, the server
#     platform's host (libhost.a, and a musl target's rcrt1.o, libunwind.a, libc.a), debug info
#     stripped; a musl target's `server/engines/<sqlite|postgres>/libhost.a` too, the host with
#     SQLite alone or with Postgres (D-104), for a release of an app that names that engine (a Turso
#     app's links the full host, only a little bigger than Turso's alone); and `native/bin/`, the
#     phones' programs that run on it (D-277): rocx-css, rocx-update, and on the Mac rocx-native-mac;
#   wasm32: `host.wasm`, the browser's host, which an app's engine is linked from, and `engine.wasm`, that
#     engine with every feature, which `rocx dev` runs an app over (D-279);
#   android: `native/`, the phones' half every archive carries (D-277): `android/`, librocx.so, with
#     what an app's Roc runs over in it, and the Kotlin's parts.
# Each target's COMMIT names the commit that built it (with -dirty when tracked files had
# changes), so pack.sh doesn't mix builds of two commits.
#
# rocx builds them and itself (`rocx self-build`, rocx-cli/Hosts.roc), as `rocx build` and the tests
# build the hosts. A musl target needs rustup's target for it and Zig for its C. `android` needs the
# Android SDK and NDK, Java and kotlinc (native/README.md, Setting up): Google has no NDK for Linux on
# arm64. Its Kotlin is Android Studio's version, not a newer one: a kotlinc reads the classes of older
# ones, and an app's own Kotlin is compiled against these with whichever its developer has. Stripping needs
# llvm-strip: LLVM_STRIP, else rustup's (`rustup component add llvm-tools`), else one on PATH.
#
# Usage: ROCX=<this clone's bin/rocx> release/hosts.sh [arm64mac|arm64musl|x64musl|wasm32|android]...
#   With none, what this machine builds: a Mac all five, Linux all but arm64mac, and android on
#   x86_64 alone.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ROCX:?ROCX names the rocx of this clone (just release-hosts passes it)}"
if [ $# -eq 0 ]; then
	case "$(uname -sm)" in
		"Darwin arm64") set -- arm64mac arm64musl x64musl wasm32 android ;;
		"Linux x86_64") set -- arm64musl x64musl wasm32 android ;;
		*) set -- arm64musl x64musl wasm32 ;;
	esac
fi

commit=$(git rev-parse --short=10 HEAD)
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then commit="$commit-dirty"; fi
out=release/out/hosts

size() { du -h "$1" | cut -f1; }

# llvm-strip, for any target's objects, on any machine: rustup's first, as its LLVM is the one
# the hosts were compiled with.
llvm_strip() {
	if [ -n "${LLVM_STRIP:-}" ]; then echo "$LLVM_STRIP"; return; fi
	local found
	found=$(ls "$(rustc --print sysroot)"/lib/rustlib/*/bin/llvm-strip 2>/dev/null | head -1 || true)
	if [ -n "$found" ]; then echo "$found"; return; fi
	if command -v llvm-strip >/dev/null; then command -v llvm-strip; return; fi
	echo "No llvm-strip: run \`rustup component add llvm-tools\`, set LLVM_STRIP, or put one on PATH." >&2
	exit 1
}

# Copies `from` to `to` without its debug info, and says how much smaller it got. llvm-strip for
# every target: Apple's `strip -S` leaves a host Roc's linker refuses (duplicate symbols). A Mac's
# executable is copied as it is: its debug info stays in the objects it was linked from.
stripped() {
	local target=$1 from=$2 to=$3
	cp "$from" "$to"
	chmod u+w "$to"
	case "$target:$to" in
		arm64mac:*.a | *musl:*)
			local strip
			strip=$(llvm_strip) || exit 1
			"$strip" --strip-debug "$to"
			;;
	esac
	echo "  $(basename "$to"): $(size "$from") -> $(size "$to")"
}

for target in "$@"; do
	dir="$out/$target"
	rm -rf "$dir"
	mkdir -p "$dir"
	echo "== $target"
	case "$target" in
		wasm32)
			engine=$("$ROCX" self-build --host web)
			cp "$engine" "$dir/engine.wasm"
			cp "$(dirname "$engine")/host.wasm" "$dir/host.wasm"
			echo "  host.wasm: $(size "$dir/host.wasm"), engine.wasm: $(size "$dir/engine.wasm")"
			;;
		android)
			"$ROCX" self-build --host android --output "$dir/native" >/dev/null
			echo "  librocx.so: $(size "$dir/native/android/librocx.so"), the Kotlin's parts: $(size "$dir/native/android/parts")"
			;;
		arm64mac | arm64musl | x64musl)
			if [ "$target" = arm64mac ] && [ "$(uname -sm)" != "Darwin arm64" ]; then
				echo "arm64mac is built on a Mac with Apple silicon" >&2
				exit 1
			fi
			# The server's host, with a musl target's C runtime beside it; then rocx, on the CLI
			# platform's host for the target (built first, its C runtime beside it too), optimized.
			"$ROCX" self-build --host server --target "$target" >/dev/null
			"$ROCX" self-build --target "$target" --output "$dir/rocx.unstripped" >/dev/null
			mkdir -p "$dir/server"
			stripped "$target" "$dir/rocx.unstripped" "$dir/rocx"
			rm "$dir/rocx.unstripped"
			files=libhost.a
			if [ "$target" != arm64mac ]; then files="libhost.a rcrt1.o libunwind.a libc.a"; fi
			for file in $files; do
				stripped "$target" "server/platform/targets/$target/$file" "$dir/server/$file"
			done
			# The phones' programs that run on it (D-277).
			"$ROCX" self-build --host phone-tools --target "$target" --output "$dir/native" >/dev/null
			echo "  native/bin: $(ls "$dir/native/bin" | tr '\n' ' ')"
			# The host with each set of database engines (D-104): what an installed rocx links a
			# Linux release of an app that names one engine with (rocx-cli/Hosts.roc's
			# release_platform!), as a clone builds it.
			if [ "$target" != arm64mac ]; then
				for variant in sqlite postgres; do
					built=$("$ROCX" self-build --host server --target "$target" --engines "$variant")
					mkdir -p "$dir/server/engines/$variant"
					stripped "$target" "$built" "$dir/server/engines/$variant/libhost.a"
				done
			fi
			;;
		*)
			echo "No target $target: arm64mac, arm64musl, x64musl, wasm32 or android" >&2
			exit 2
			;;
	esac
	echo "$commit" > "$dir/COMMIT"
done
