#!/usr/bin/env bash
# Chosen.roc's `chosen` is an `if` the compile-time evaluator has to run, and its value is a
# function. A native compiler (ROC) checks it without a word. The compiler built as wasm (ROC_WASM:
# the fork's `zig build build-wasm-compiler`), whose compile-time evaluation is interpreted, must
# too; without the fix it traps at "a function value reached a program that stores none".
#
#     ROC=…/roc ROC_WASM=…/roc_build_wasm.wasm ./repro.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$here/../../../.tools/roc-active}
cd "$here"
echo "== native: $("$roc" version 2>/dev/null)"
"$roc" check --no-cache Chosen.roc 2>&1 | grep -aE "No errors|^── |crash" | head -2
echo "exit ${PIPESTATUS[0]}"
if [ -z "${ROC_WASM:-}" ]; then
	echo "== the compiler built as wasm: skipped (set ROC_WASM to a roc_build_wasm.wasm)"
	exit 0
fi
echo "== the compiler built as wasm: $ROC_WASM"
node "$here/../wasm-roc.mjs" "$ROC_WASM" check Chosen.roc 2>&1 | grep -aE "^── |No errors|panic:|trap:" | head -3
echo "exit ${PIPESTATUS[0]}"
