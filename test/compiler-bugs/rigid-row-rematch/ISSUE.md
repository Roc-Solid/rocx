Title: Handing on an error whose row ends in `..others` by hand (`Err(e) => Err(e)`) is refused

`save` hands on its callback's error by hand, with a `match`. `e` is `[DbErr(Str), ..others]`, and the result's error is `[NotFound, DbErr(Str), ..others]` with the same `others`, so `e` can only be something the result lists.

## Repro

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
$ roc check Rematch.roc
── ✗ type mismatch ──────────────────────────────────────────── Rematch.roc:6:14

The second branch of this match does not match the previous branch.

Err(e) => Err(e)
          ^^^^^^

The second branch is:

    [Err([DbErr(Str), ..others])]

But the previous branch results in:

    Try({}, [DbErr(Str), NotFound, ..others])
…
```

Expected: no errors. Or is this intended, and the branch has to name each tag?

Compiler version:
Roc compiler version nightly-2026-11-20-3b29392

Still the same on nightly-2026-12-04-d94aa74.
