# Handing on a rigid row's error by hand is refused

**Status: open.** On upstream's nightly-2026-12-24-34a1cb1 and on the pin (a37fb3d879, D-262), as of
2026-12-25. The same with `?` works on the pin (`rigid-others-row`).

## In one sentence

A function whose result is `Try({}, [NotFound, DbErr(Str), ..others])` may pass on a callback's
error of type `[DbErr(Str), ..others]` (the same rigid `..others`) with `?`, but not by hand: a
`match` arm `Err(e) => Err(e)` is a type mismatch, because the checker doesn't widen the error's row
to the result's.

## Like you're five

Your toy box's label says "red blocks, a blue ball, and whatever toys my friend brings". Your helper
hands you a box labelled "red blocks, and whatever toys my friend brings". If you tip it in with the
"pour" button (`?`), the grown-up checks that every toy fits and says yes. If you carry the box over
yourself and put it down, the grown-up compares the two labels word for word, sees no blue ball on
the helper's, and says no, though the same toys are in it.

## What goes wrong

`Rematch.roc`:

```roc
Rematch := [].{
	save : (I64 -> Try({}, [DbErr(Str), ..others])) -> Try({}, [NotFound, DbErr(Str), ..others])
	save = |step|
		match step(1) {
			Ok({}) => Err(NotFound)
			Err(e) => Err(e)
		}
}
```

```
── ✗ type mismatch ──────────────────────────────────────────── Rematch.roc:6:14
The second branch of this match does not match the previous branch.
Err(e) => Err(e)
          ^^^^^^
The second branch is:
    [Err([DbErr(Str), ..others])]
But the previous branch results in:
    Try({}, [DbErr(Str), NotFound, ..others])
```

`Question.roc` is the same function with `step(1)?` then `Err(NotFound)`. It passes on the pin (and
fails on the nightly, which is `rigid-others-row`).

    ROC=…/roc ./repro.sh

    == roc check Question.roc
    No errors found
    exit 0
    == roc check Rematch.roc
    ── ✗ type mismatch ─────────────── Rematch.roc:6:14
    exit 1

## Why (as far as known)

Every error the callback can return is either `DbErr` (in the result) or a tag of `others` (the
result's own tail), so the program is sound. `?` relates its error row to the result's through the
checker's "Try return-row composition", which `rigid-others-row`'s fix taught to compose a row ending
in a rigid variable by its heads. A `match` arm's `Err(e)` goes through ordinary unification and the
checker's row subsumption (design.md, "Row Subsumption"), which only re-opens closed rows, so
`[DbErr(Str), ..others]` must equal `[NotFound, DbErr(Str), ..others]`: that needs
`others ~ [NotFound, ..others]`, which a rigid variable can't satisfy.

## Meanwhile

Write `step(1)?` instead of re-raising by hand (Question.roc).
