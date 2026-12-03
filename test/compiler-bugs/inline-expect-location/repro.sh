#!/usr/bin/env bash
# A failed inline expect (one inside a function body) reaches the platform's
# roc_expect_failed as the bare text "expect failed" on an unfixed compiler, so
# a platform can't say which one failed. Fixed, it is
# "expect failed at Notes.roc:5:2: count == 3". The program runs on, either
# way ("after"). Notes.roc has no header: Roc's built-in Echo platform prints
# what the host is given.
#
# ROC picks the compiler.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
[ -x "$roc" ] || { echo "set ROC to a roc binary"; exit 2; }
cd "$here"
cache=$(mktemp -d "${TMPDIR:-/tmp}/roc-cache.XXXXXX")
trap 'rm -rf "$cache"' EXIT
said=$(ROC_CACHE_DIR=$cache "$roc" Notes.roc 2>&1)
printf '%s\n' "$said" | grep -aoE 'expect failed.*' | head -1
case "$said" in
*"expect failed at Notes.roc:5:2: count == 3"*) echo "fixed: the platform is told where and what" ;;
*"expect failed"*) echo "not fixed: the platform is told only that it failed" ;;
*) echo "unexpected:"; printf '%s\n' "$said" ;;
esac
