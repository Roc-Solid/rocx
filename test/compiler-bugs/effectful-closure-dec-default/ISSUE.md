Title: A closure checked against an effectful function type keeps its enclosing function from generalizing

`show` should be generic in `f` and `n`. Its closure `|| f(n)` is checked against `keep`'s item type, `() => Str`, and after that `show` is no longer generic: the first caller fixes its type and the second is refused.

## Repro

`Shared.roc`:

```roc
Shared := [].{
	keep : List(() => Str) -> Str
	keep = |_| "kept"

	show = |f, n| keep([|| f(n)])

	small : (U8 -> Str), U8 -> Str
	small = |g, x| show(g, x)

	large : (U16 -> Str), U16 -> Str
	large = |g, x| show(g, x)
}
```

```
$ roc check Shared.roc
── ✗ type mismatch ──────────────────────────────────────────── Shared.roc:11:22

The first argument being passed to this function has the wrong type.

large = |g, x| show(g, x)
                    ^

This argument has the type:

    U16 -> Str

But Shared.show needs the first argument to be:

    U8 -> Str
…
```

Expected: no errors.

With a pure item type (`keep : List(() -> Str) -> Str`) it checks. When the variable held back is a number literal's, it is defaulted to `Dec`, and a caller with any other number type is refused.

Compiler version:
Roc compiler version nightly-2026-11-20-3b29392

Still the same on nightly-2026-12-04-d94aa74.
