#!/usr/bin/env bash
# Two programs, a/ and b/, share Main.roc, Cell.roc and Lib.roc byte for byte (shared/); each has
# its own Dep.roc, which Lib imports. Each passes `roc check` alone. Checked one after the other
# with one cache, the second must pass too; on rocx-fixes-7 (a6628342f1), the nightly 890d6c8 and
# upstream's main it is refused at Cell.roc: "This in_hole call is on a value of type encoded, which
# never resolved to a concrete type". Loading Cell from its canonicalized cache entry leaves the
# module's constraint list without room to grow, and a loop that reads a slice of it while linking
# deferred requirement callables reads freed memory once it grows.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for program in a b; do
	mkdir -p "$work/$program"
	cp "$here"/shared/*.roc "$here/$program/Dep.roc" "$work/$program/"
done
cd "$work"
check() { # <label> <program> [cache dir]
	echo "== $1"
	if [ -n "${3:-}" ]; then
		ROC_CACHE_DIR="$work/$3" "$roc" check "$2/Main.roc" 2>&1 | grep -E "^── |No errors|never resolved" | head -3
	else
		"$roc" check --no-cache "$2/Main.roc" 2>&1 | grep -E "^── |No errors" | head -3
	fi
	echo "exit ${PIPESTATUS[0]}"
}
check "a alone, no cache" a
check "b alone, no cache" b
check "a, then b, one cache: a" a cache-ab
check "a, then b, one cache: b" b cache-ab
check "b, then a, one cache: b" b cache-ba
check "b, then a, one cache: a" a cache-ba
