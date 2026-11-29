# A constant in a recursive group with an unannotated function fails at run time

**Status: open, on the pin** (rocx-fixes-5, 2dd60e319d), as of 2026-11-29. Two causes, one shape:
one is upstream PR #13549's (polymorphic constants), which the fork's fixes turned from a compiler
crash into a failure at run time; the other is the fork's own `nested-lambda-literal-default` fix
(8fe4bc4425).

## In one sentence

A top-level constant (`holder`) and an unannotated function (`again`) that read each other compile,
and then the program stops at run time with "dispatch on a value that can never exist": in a boxy
build always, and in every build when the constant's closure passes a number literal to the
function.

## Like you're five

Two friends each hold one end of a skipping rope. Neither wrote their name on their end, because each
thought the other would. When the game starts, someone grabs an end to see whose it is, finds no name
and no one holding it, and the game stops. Writing a name on one end (an annotation on `again`) is
enough for the game to work.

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

`Literal.roc` is the same with a literal passed through: `holder = { run: |input| again(input, 0) }`
and `again = |input, extra| { _ = holder; _ = extra + extra; input }`.

    ROC=…/roc ./repro.sh

| Compiler | Generic.roc | Literal.roc |
|---|---|---|
| nightly-2026-11-26-890d6c8 (and a520eed, the old pin) | passes | passes |
| the fork on that nightly (`rocx-fixes-4`, 3943c21646) | passes | fails at run time, every way |
| upstream's main bec95b9f4a | boxy runs crash the compiler; `--specialize=yes` passes | the same |
| the pin (`rocx-fixes-5`, 2dd60e319d) | boxy runs fail at run time; `--specialize=yes` passes | fails at run time, every way |

On the pin the boxy runs print `dispatch on a value that can never exist` and `1 failed`. Without
the expect's `==` (`_ = (holder.run)(5.U64)`, then `Bool.True`) it fails the same, so the failing
dispatch is none the program wrote.

How `Literal.roc` was traced: the fork's base before this round (c69cdc3fdf) passes it, and so does
that base with the nested-lambda-literal-default fix's tests alone (6de3ddf5ec, a debug build); with
the fix (8fe4bc4425) it fails. Typing the literal (`0.U64`) doesn't help.

## Why (as far as known)

- `Generic.roc`: since PR #13549 a top-level constant generalizes and each instance is computed at
  compile time; a constant in a recursive group is generalized by the group. The fork's fixes for
  that family (`recursive-constant-codec`, `recursive-constant-field-kind`,
  `recursive-constant-literal`) cover an annotated function member; with `again` unannotated, the
  boxy program goes wrong at run time. Not traced to the line.
- `Literal.roc`: nested-lambda-literal-default stopped a local closure's boundary from defaulting a
  literal whose type an enclosing scope owns; something this program relied on went with it. Not
  traced to the line.

## Meanwhile

Annotate the function in the group (`again : U64 -> U64`, or `again : U64, U64 -> U64` for
`Literal.roc`): both pass then, every way.
