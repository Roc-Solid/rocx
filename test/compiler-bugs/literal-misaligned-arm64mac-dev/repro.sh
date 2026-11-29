#!/usr/bin/env bash
# Builds App.roc and Shorter.roc for arm64mac with --opt=dev and --opt=speed, as archives (the
# platform's one target), links each with host.c by the system's cc (Apple's linker), and runs it.
# Each should print its answer: App 66, Shorter 65. See README.md for what the pinned compiler does.
#
# For a dev build it also prints, from the archive's object for the app, the size of its code
# (__text) and the address it gives its read-only data (__const), and where the linked program has
# the two literals. A literal at an address that isn't a multiple of 8 is the bug.
#
# Needs macOS on Apple silicon, with Xcode's command line tools (cc, ar, nm, otool).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
if [ "$(uname -sm)" != "Darwin arm64" ]; then
	echo "skipped: the bug is in Roc's Mach-O objects for arm64mac, which need macOS on Apple silicon"
	exit 0
fi
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
cd "$here"

for app in App Shorter; do
	for opt in dev speed; do
		dir="$out/$app-$opt"
		mkdir -p "$dir/objects"
		# 2: warnings alone.
		"$roc" build --no-cache --target=arm64mac --opt="$opt" --output="$dir/libapp.a" "$app.roc" > "$dir/build.log" 2>&1
		code=$?
		if [ "$code" -ne 0 ] && [ "$code" -ne 2 ]; then
			printf '%-7s --opt=%-5s -> build failed\n' "$app" "$opt"
			tail -20 "$dir/build.log"
			continue
		fi
		if ! cc -o "$dir/program" host.c "$dir/libapp.a" 2> "$dir/link.log"; then
			printf '%-7s --opt=%-5s -> link failed\n' "$app" "$opt"
			tail -20 "$dir/link.log"
			continue
		fi
		said=$("$dir/program" 2>&1)
		code=$?
		if [ "$code" -gt 128 ]; then said="crashed: SIG$(kill -l $((code - 128))) (exit $code)"; fi
		printf '%-7s --opt=%-5s -> %s\n' "$app" "$opt" "$said"
		[ "$opt" = dev ] || continue
		(cd "$dir/objects" && ar x ../libapp.a)
		object=$(for o in "$dir"/objects/*.o; do nm -g "$o" | grep -q ' T _roc_main$' && echo "$o"; done | head -1)
		text=$(otool -l "$object" | awk '/sectname __text/ { found = 1 } found && $1 == "size" { print $2; exit }')
		const=$(otool -l "$object" | awk '/sectname __const/ { found = 1 } found && $1 == "addr" { print $2; exit }')
		addresses=()
		past=0
		for name in $(nm -m "$object" | awk '/\(__DATA,__const\)/ { print $NF }'); do
			address=$(nm "$dir/program" | awk -v name="$name" '$3 == name { print $1 }')
			addresses+=("$(printf '0x%x' $((0x$address)))")
			[ $((0x$address % 8)) -eq 0 ] || past=$((0x$address % 8))
		done
		printf '%25s the object: __text 0x%x bytes, __const at 0x%x\n' "" "$text" "$const"
		printf '%25s the program: the literals at %s%s\n' "" "$(IFS=,; echo "${addresses[*]}" | sed 's/,/, /g')" "$([ "$past" -eq 0 ] || echo ", $past past a multiple of 8")"
	done
done
