#!/usr/bin/env bash
# Two functions of a type's block (`method`, `urgent`), each with the same
# where clause, call one top-level function with that where clause (`made`),
# which builds a closure calling another (`turn!`). Checking crashes the
# compiler (SIGSEGV) in the type-check of the module, with or without a cache.
# The same module with `urgent` calling `method` (Workaround) checks clean.
#
# ROC picks the compiler.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
roc=${ROC:-$(ls -d "$here"/../../../.tools/roc/roc_nightly-*/roc 2>/dev/null | head -1)}
cd "$here"
show() { grep -E 'Segmentation fault|invariant violated|errors? and|No errors found' | sed 's/^ *//'; }
echo "== roc check app.roc"
"$roc" check --no-cache app.roc 2>&1 | show
echo "exit ${PIPESTATUS[0]}"
work=$(mktemp -d)
cp -R platform ActorTimers.roc app.roc "$work"/
python3 -I - Actor.roc "$work/Actor.roc" <<'PY'
import sys
s = open(sys.argv[1]).read()
s = s.replace("urgent = |name, step!| made(name, Urgent, step!)", "urgent = |name, step!| {\n\t\tActor.Method.({ run!, .. }) = Actor.method(name, step!)\n\t\tActor.Method.({ name, lane: Urgent, run! })\n\t}")
open(sys.argv[2], "w").write(s)
PY
echo "== roc check app.roc, urgent calling method (the workaround)"
"$roc" check --no-cache "$work/app.roc" 2>&1 | show
echo "exit ${PIPESTATUS[0]}"
rm -rf "$work"
