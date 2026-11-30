#!/usr/bin/env bash
# Checks and tests each module. Show.roc and Imported.roc (with Lib.roc) should pass: a function
# whose where clause chains two methods (`value.encode(Fmt)`, then the result's `out`), used four
# times, the last two on the same record field. NoSource.roc and Flat.roc are controls that pass
# everywhere. On rocx-fixes-7 (a6628342f1, the pin before D-179), both nightlies and 4674b59,
# Show.roc and Imported.roc are refused: "This out call is on a value of type encoded, which never
# resolved to a concrete type". All four pass on the pin since rocx-fixes-8 (D-179).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
cd "$here"
for module in Show Imported NoSource Flat; do
	echo "== roc check $module.roc"
	"$roc" check --no-cache "$module.roc" 2>&1 | grep -E "^── |No errors|never resolved" | head -3
	echo "exit ${PIPESTATUS[0]}"
	echo "== roc test $module.roc"
	"$roc" test --no-cache "$module.roc" 2>&1 | grep -E "passed|failed|compiler errors" | head -3
	echo "exit ${PIPESTATUS[0]}"
done
