#!/usr/bin/env bash
# Runs three programs with a mistake in a field with a default (`??`). Each mistake is reported; an
# unfixed compiler crashes instead (SIGSEGV in boxy_lowering). ROC picks the compiler.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
[ -x "$roc" ] || { echo "set ROC to a roc binary"; exit 2; }
cd "$here"
for file in Default.roc Undeclared.roc Sibling.roc; do
	echo "== roc --no-cache $file"
	"$roc" --no-cache "$file" 2>&1 | grep -aE '✗|errors? and|Segmentation'
	echo "exit ${PIPESTATUS[0]}"
done
