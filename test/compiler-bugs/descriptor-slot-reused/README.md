# An optimized server crashes when it lets go of a value it has just searched with

Status: **fixed upstream** (its issue roc-lang/roc#14071, by PR #15055, 2026-12-26), and so in the pin
(43b7454e91, D-274). The pin before (a37fb3d879, D-262) had the fork's own fix;
nightly-2026-12-24-34a1cb1 has the bug.

## In one sentence

A program built with `--specialize=no` and `--opt=speed` or `--opt=size` (every release build of a
server) reads the wrong bytes as a type's description after a call, and crashes (SIGSEGV).

## Like you're five

You put your shopping list on a shelf and write on the box "the list is on shelf 3". While you are
out, somebody sees nobody holding the list and uses shelf 3 for their shoes. You come back, the box
says shelf 3, and you try to read a shoe. Now the shelf is yours until you leave the house.

## What goes wrong

```roc
value_of = |column| values.find_first(|each| each.name == column.name) ?? { name: column.name, value: "", null: Bool.True }
```

`./repro.sh` on the nightly:

```
== roc --no-cache --specialize=no --opt=dev Shown.roc
a name long enough for the heap 0: the first value, on the heap 0
another name long enough 0: 
exit 0
== roc --no-cache --specialize=no --opt=size Shown.roc
── ✗ process killed by signal ──────────────────────────────────────────────────
The program was killed by signal 11: SIGSEGV (Segmentation fault).
exit 139
```

and `--opt=speed` like `--opt=size`. On the pin all three print the two lines.

## Why it happens

Without specializing, one compiled function works on values of any type, and is given a description
of each type (its size, what in it is counted). `value_of`'s callback holds `column`, so the
function builds a record of `column` and lets go of it after the search, which takes the record's
description. LLVM is told when each variable on the stack is last used, so that others can have its
place. The compiler worked that out from what each statement names, and letting go of a value
doesn't name its description. So the description's place went to the search's answer, and letting go
of the record read that answer as a description.

## The fix

What describes such a value keeps its place on the stack until the function returns, as it does in
the compiler's two other backends (`accessedOutsideLir` in `src/backend/llvm/ValuePlan.zig`).

## In rocx

Found by `just examples-release` in the move to this pin: `packages/admin`'s page of a table's row
(`TablesView.row`) ended examples/uptime's server. `just dev` and the tests without
`ROCX_TEST_OPT=speed` build with `--opt=dev`, which has no such bug: only a release crashed.

Run it with `ROC=…/roc ./repro.sh` (`just compiler-bugs` runs it on a nightly and the fork).
