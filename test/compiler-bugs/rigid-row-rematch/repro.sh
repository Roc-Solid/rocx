#!/usr/bin/env bash
# Type-checks both modules. Each should pass: a function whose result ends in the annotation's rigid
# `..others` passes on a callback's error, whose row ends in the same `..others`. Question.roc does
# it with `?`, which the fork accepts since `rigid-others-row`; Rematch.roc does it by hand, a
# `match` whose `Err(e) => Err(e)` hands the error on, which every compiler refuses ("type
# mismatch": the branch's `[DbErr(Str), ..others]` isn't widened to the result's row).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
cd "$here"
for file in Question Rematch; do
	echo "== roc check $file.roc"
	"$roc" check --no-cache "$file.roc" 2>&1 | grep -E "^── |No errors" | head -3
	echo "exit ${PIPESTATUS[0]}"
done
