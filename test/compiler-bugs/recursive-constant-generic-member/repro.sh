#!/usr/bin/env bash
# Runs each file's expects four ways. Each should pass every way. Generic.roc and Literal.roc put a
# top-level constant (`holder`) and an unannotated function (`again`) in one recursive group;
# SelfRec.roc's constant reads itself in its own closure. All pass on the pin since rocx-fixes-7.
# - Generic.roc: on the pin (rocx-fixes-5) the boxy runs fail at run time, "dispatch on a value
#   that can never exist"; --specialize=yes passes. Upstream's main crashes the compiler (PR #13549's
#   polymorphic constants); the fork on the nightly (rocx-fixes-4) passes.
# - Literal.roc: `holder`'s closure passes the literal `0` to `again`. It fails every way on the pin,
#   and on the fork on the nightly too, since the fork's nested-lambda-literal-default fix.
# - SelfRec.roc: on rocx-fixes-5 the boxy runs segfault.
# Annotating `again` made the first two pass.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
cd "$here"
"$roc" version
for file in Generic Literal SelfRec; do
	for mode in "" "--specialize=no --opt=dev" "--specialize=no --opt=interpreter" "--specialize=yes"; do
		said=$("$roc" test --no-cache $mode "$file.roc" 2>&1)
		code=$?
		printf '%-12s %-36s exit %-3s %s\n' "$file.roc" "${mode:-(default)}" "$code" "$(grep -oE 'All \([0-9]+\) tests passed|dispatch on a value that can never exist|[0-9]+ failed|Segmentation fault' <<< "$said" | head -1)"
	done
done
