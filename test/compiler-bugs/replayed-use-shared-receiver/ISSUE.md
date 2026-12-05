Title: "never resolved to a concrete type" for a where clause chaining two methods, when two uses pass the same value

`show`'s where clause chains two methods: `value.encode(Fmt)` gives a value whose own `out` makes the result. `view` calls it four times, the last two with the same field `r.c`, and the last call is refused.

## Repro

`Show.roc`:

```roc
Show := [].{
	Shown := [Shown(Str)].{
		out : Show.Shown -> Str
		out = |Shown(s)| s
	}

	Fmt := [Fmt].{
		encode_str : Show.Fmt, Str -> Try(Show.Shown, [])
		encode_str = |_, s| Ok(Shown("<${s}>"))
	}

	show : a -> Str where [a.encode : a, Show.Fmt -> Try(given, []), given.out : given -> Str]
	show = |value|
		match value.encode(Fmt) {
			Ok(given) => given.out()
		}

	view : { r : { a : Str, b : Str, c : Str } } -> Str
	view = |{ r }| {
		a = Show.show(r.a)
		b = Show.show(r.b)
		c1 = Show.show(r.c)
		c2 = Show.show(r.c)
		"${a} ${b} ${c1} ${c2}"
	}
}

expect Show.view({ r: { a: "1", b: "2", c: "3" } }) == "<1> <2> <3> <3>"
```

```
$ roc check Show.roc
── ✗ missing method ────────────────────────────────────────────── Show.roc:23:8

This out call is on a value of type encoded, which never resolved to a concrete
type, so it has no out method.

c2 = Show.show(r.c)
     ^^^^^^^^^

Using the value somewhere that requires a specific type, or annotating it, will
give it one.

── 1 error and 0 warnings ───────────────────────────────────────────── Show.roc
```

Expected: no errors.

It checks when the record is the parameter itself (`view : { a : Str, b : Str, c : Str } -> Str`, reading `r.a`), not a field of the parameter.

Compiler version:
Roc compiler version nightly-2026-11-20-3b29392

Still the same on nightly-2026-12-04-d94aa74.
