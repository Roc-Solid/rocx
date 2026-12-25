#!/usr/bin/env bash
# Runs Group.roc, which prints 5. An unfixed compiler says it "crashed during compile-time
# evaluation": "dispatch on a value that can never exist". ROC picks the compiler.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
[ -x "$roc" ] || { echo "set ROC to a roc binary"; exit 2; }
cd "$here"
for how in "" --specialize=yes --opt=interpreter; do
	echo "== roc --no-cache${how:+ $how} Group.roc"
	# shellcheck disable=SC2086 # no option at all is no argument
	"$roc" --no-cache $how Group.roc 2>&1 | grep -aE '^5$|✗|never exist|Segmentation'
	echo "exit ${PIPESTATUS[0]}"
done
