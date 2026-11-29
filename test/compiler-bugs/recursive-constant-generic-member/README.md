# A constant in a recursive group with an unannotated function fails at run time

**Status: fixed in the fork since `rocx-fixes-7`** (D-157). On `rocx-fixes-5` (2dd60e319d, the pin
from D-115) these compiled and then failed at run time. Two causes, one shape: one was upstream PR
#13549's (polymorphic constants), which the fork's earlier fixes had turned from a compiler crash
into a failure at run time; the other the fork's own `nested-lambda-literal-default` fix
(8fe4bc4425), which exposed a gap plain upstream already had.

## In one sentence

A top-level constant (`holder`) and an unannotated function (`again`) that read each other compiled
and then stopped at run time with "dispatch on a value that can never exist": in a boxy build
always, and in every build when the constant's closure passed a number literal to the function.

## Like you're five

A baker makes a cake for each party, with a card inside saying which party it's for. The baker left
the card blank, sure nobody would read it, and a friend who opened the cake to check found nothing
(Generic.roc). Two friends shared a box of crayons, and one used a crayon that was only on the other
friend's list, so nobody had told her its colour (Literal.roc). Now every card is filled in, and a
crayon that isn't on your own list is the plain grey one.

## What goes wrong

`Generic.roc`:

```roc
holder = { run: |input| again(input) }

again = |input| {
	_ = holder
	input
}

expect (holder.run)(5.U64) == 5
```

`Literal.roc` passes a literal through: `holder = { run: |input| again(input, 0) }`, with
`again = |input, extra| { _ = holder; _ = extra + extra; input }`. `SelfRec.roc` is a constant that
reads itself: `walker = { run: |input, more| if more (walker.run)(input, Bool.False) else input }`.

    ROC=…/roc ./repro.sh

| Compiler | Generic.roc | Literal.roc | SelfRec.roc |
|---|---|---|---|
| the nightlies 890d6c8 and a520eed, and the fork at 4674b5973d (`rocx-fixes-2`) | passes | passes | passes |
| the fork on that nightly (`rocx-fixes-4`) | passes | fails at run time, every way | (not run) |
| upstream's main bec95b9f4a | boxy runs crash the compiler | boxy runs crash the compiler | (not run) |
| `rocx-fixes-5` (2dd60e319d) | boxy runs fail at run time | fails at run time, every way | boxy runs segfault |
| `rocx-fixes-7` | passes every way | passes every way | passes every way |

On `rocx-fixes-5` a debug compiler also stopped the `--specialize=yes` runs ("a read of polymorphic
constant root 0 names no instance"); the release build skipped that check, so its passing runs there
were luck.

## Why it happened

- **Generic.roc** (fork branch `fix-recursive-constant-generic-member`, report in the fork's
  reports): the group generalizes `holder` and `again` together, `again` reads `holder` at its own
  variable, and that read is passed up into `holder`'s own entry wrapper, where it merged with the
  wrapper's own value. Boxy computed each instance handing the wrapper a crash for its own value,
  "which its body never reads" (`callConstantWrapper`); the closure kept it, and `again`'s read
  called it. Monotype couldn't find the instance either: the record's open tail stays unfixed in
  `again`'s specializations. A constant reading itself (SelfRec.roc) had no instance argument at
  all. The fix hands each instance its own thunk, uses a constant's own requirements where it reads
  itself, and has Monotype fill a row default when it looks the instance up.
- **Literal.roc** (fork branch `fix-literal-into-recursive-group`): a recursive group's boundary
  kept a literal generic whenever any member's type reached it, so `holder`'s `0` (which is
  `again`'s `extra`) became a variable of `holder`'s scheme nothing decides. The fork's
  nested-lambda-literal-default fix had moved the `0` from the closure (which used to default it to
  `Dec` by a stale rank) up to the group, where this gap was; the same program with the definitions
  swapped already failed on the nightly. The fix judges a group member's literals by that member's
  own type: one its type doesn't show defaults to `Dec`, so `again : a, Dec -> a`, as the nightly
  gave in this order. A caller passing a `U8` there now gets a type mismatch instead of a program
  that fails at run time; annotate `again` to choose the type.

## Checked

On the fork: each branch's failing tests, then the fix; the checker, eval and CLI suites, snapshots;
the sibling repros (`recursive-constant-*`, `constant-*`, `weak-value-*`,
nested-lambda-literal-default). In rocx: the gate D-157 lists.
