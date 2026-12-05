Title: A number literal that a local closure passes to a captured function is defaulted to Dec

`v` takes a function and calls it with `1` from inside a local closure. `v` should accept a function over any number type; it wants `Dec -> _`, so both callers are refused.

## Repro

`Shared.roc`:

```roc
Shared := [].{
	v = |f| {
		k = || f(1)
		k()
	}

	small : (U8 -> Str) -> Str
	small = |g| v(g)

	large : (U16 -> Str) -> Str
	large = |g| v(g)
}
```

```
$ roc check Shared.roc
── ✗ type mismatch ───────────────────────────────────────────── Shared.roc:8:16

The first argument being passed to this function has the wrong type.

small = |g| v(g)
              ^

This argument has the type:

    U8 -> Str

But Shared.v needs the first argument to be:

    Dec -> _ret
…
```

Expected: no errors.

It checks when the literal is passed directly (`v = |f| f(1)`), or when the local holds the call's result (`k = f(1)`) and not a closure.

Compiler version:
Roc compiler version nightly-2026-11-20-3b29392

Still the same on nightly-2026-12-04-d94aa74.
