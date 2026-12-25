#!/usr/bin/env bash
# Runs Shown.roc, which prints two lines, on each backend without specializing. An unfixed compiler's
# program ends with SIGSEGV where LLVM optimized it. ROC picks the compiler.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
[ -x "$roc" ] || { echo "set ROC to a roc binary"; exit 2; }
cd "$here"
for opt in dev size speed; do
	echo "== roc --no-cache --specialize=no --opt=$opt Shown.roc"
	"$roc" --no-cache --specialize=no "--opt=$opt" Shown.roc 2>&1 | grep -aE 'name long enough|✗|SIGSEGV'
	echo "exit ${PIPESTATUS[0]}"
done
