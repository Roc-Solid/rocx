#!/usr/bin/env bash
# StoredRead.roc's `both = [greeting, greeting]` is written from its expression and reads
# `greeting`, a string too long for its descriptor, stored as an image; `checked`, evaluated from
# `both`, crashes if `both` was stored wrong. A native compiler (ROC) checks it without a word. The
# compiler built as wasm (ROC_WASM: the fork's `zig build build-wasm-compiler`, a 32-bit host) must
# too; without the fix a release build reports "both was stored wrong", and one with safety checks
# (`-Doptimize=ReleaseSafe`) traps at "index out of bounds".
#
#     ROC=…/roc ROC_WASM=…/roc_build_wasm.wasm ./repro.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$here/../../../.tools/roc-active}
cd "$here"
echo "== native: $("$roc" version 2>/dev/null)"
"$roc" check --no-cache StoredRead.roc 2>&1 | grep -aE "No errors|^── |crash" | head -2
echo "exit ${PIPESTATUS[0]}"
if [ -z "${ROC_WASM:-}" ]; then
	echo "== the compiler built as wasm: skipped (set ROC_WASM to a roc_build_wasm.wasm)"
	exit 0
fi
echo "== the compiler built as wasm: $ROC_WASM"
node "$here/../wasm-roc.mjs" "$ROC_WASM" check StoredRead.roc 2>&1 | grep -aE "^── |No errors|stored wrong|panic:|trap:" | head -3
echo "exit ${PIPESTATUS[0]}"
