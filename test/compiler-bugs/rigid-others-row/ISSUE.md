Title: `?` on an error row ending in `..others` is refused in a function whose result ends in the same `..others`

The callback's error is `[DbErr(Str), ..others]` and the function's is `[NotFound, DbErr(Str), ..others]`, with the same `others`. Every error the callback can return is in the result, but the `?` is refused.

## Repro

`Callback.roc`:

```roc
Callback := [].{
	save : (I64 -> Try({}, [DbErr(Str), ..others])) -> Try({}, [NotFound, DbErr(Str), ..others])
	save = |step| {
		step(1)?
		Err(NotFound)
	}
}
```

```
$ roc check Callback.roc
── ✗ type mismatch ──────────────────────────────────────────── Callback.roc:4:3

This ? may return early with a type that doesn't match the function body.

step(1)?
^^^^^^^^

If this Try is an Err, then the ? after it immediately returns an Err whose
payload has this type:

    [DbErr(Str), ..others]

Returning an Err with that type only works if the function itself returns a Try
with a compatible error type, but this function's return type is:
…
```

Expected: no errors.

It checks when both rows are closed, and when the callback's row is the bare variable (`Try({}, e)` with a result of `[NotFound, ..e]`).

Compiler version:
Roc compiler version nightly-2026-11-20-3b29392

Still the same on nightly-2026-12-04-d94aa74.
