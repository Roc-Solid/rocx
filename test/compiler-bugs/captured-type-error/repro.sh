#!/usr/bin/env bash
# A value whose type is an error (`bad = 5.I64 + from`, from : U64), captured
# by a closure inside a closure handed to another function. Checking reports
# the type error. With a cache, an unfixed compiler then crashes in
# boxy_lowering (SIGSEGV, fault address 0x101010101010101) instead of
# stopping at the report:
#
#   roc test Clock.roc     test units lower every function a module defines
#   roc check app.roc      the app calls into Other.roc, and Clock.roc is
#                          lowered with it, though nothing calls it
#
# With --no-cache both report the error. Reported.roc (the same error, not
# captured) is reported with a cache too. The platform (platform/main.roc)
# builds an archive, so no host is needed.
#
# ROC picks the compiler. Each cached run gets a fresh cache of its own.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
[ -x "$roc" ] || { echo "set ROC to a roc binary"; exit 2; }
cd "$here"
run() {
	cache=$(mktemp -d "${TMPDIR:-/tmp}/roc-cache.XXXXXX")
	out=$(ROC_CACHE_DIR=$cache "$roc" "$@" 2>&1)
	code=$?
	rm -rf "$cache"
	said=$(printf '%s\n' "$out" | grep -aoE 'Segmentation fault \(SIGSEGV\)|invariant violated: .*|panic: .*|[0-9]+ errors? and [0-9]+ warnings?|[0-9]+ passed|Compilation failed with [0-9]+ errors?' | paste -sd " " -)
	stage=$(printf '%s\n' "$out" | grep -aoE '^ +post-check +[a-z_]+' | sed -E 's/ +/ /g' | paste -sd " " -)
	printf '%-34s exit %-3s %s%s\n' "$*" "$code" "$said" "${stage:+ (in$stage)}"
}
run check --no-cache app.roc
run check app.roc
run test --no-cache Clock.roc
run test Clock.roc
run test Reported.roc
