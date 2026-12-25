#!/usr/bin/env bash
# Builds and runs Jobs.roc ten times on eight workers, and says how many of the ten printed its 24
# lines. An unfixed compiler crashes in most (SIGSEGV in post-check monotype), and in none on one
# worker. ROC picks the compiler.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
[ -x "$roc" ] || { echo "set ROC to a roc binary"; exit 2; }
cd "$here"
failed=0
for jobs in 1 8; do
	right=0
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		lines=$("$roc" --no-cache --specialize=yes "--jobs=$jobs" Jobs.roc 2>/dev/null | grep -cE '^[a-z_]+ 1$')
		[ "$lines" -eq 24 ] && right=$((right + 1))
	done
	echo "--jobs=$jobs: $right of 10 right"
	[ "$right" -eq 10 ] || failed=1
done
exit "$failed"
