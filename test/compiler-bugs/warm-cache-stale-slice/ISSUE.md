Title: A module read from the check cache is refused ("never resolved to a concrete type") where a cold check passes

Two programs, `a/` and `b/`, share `Main.roc`, `Cell.roc` and `Lib.roc` byte for byte, and each has its own `Dep.roc`, which `Lib` imports. Each passes `roc check` alone. Checked one after the other with one cache, the second is refused.

## Repro

`a/Main.roc` and `b/Main.roc` (the same file):

```roc
import Cell
import Lib

Main := [].{
	main : Lib
	main = Cell.view({ cell: { text: "x", code: False, utc: False, href: "" } })
}
```

`a/Cell.roc` and `b/Cell.roc` (the same file):

```roc
import Lib

Cell := [].{
	view : { cell : { text : Str, code : Bool, utc : Bool, href : Str } } -> Lib
	view = |{ cell }| {
		shown =
			if cell.code {
				Lib.show(cell.text)
			} else if cell.utc {
				Lib.show(cell.text)
			} else {
				Lib.show(cell.text)
			}
		if cell.href.is_empty() shown else Lib.text("x")
	}
}
```

`a/Lib.roc` and `b/Lib.roc` (the same file):

```roc
import Dep

Lib := [Text(Str), Shown(Lib)].{
	show : a -> Lib where [a.encode : a, Lib.Hole -> Try(given, []), given.in_hole : given -> Lib]
	show = |value|
		match value.encode(Hole) {
			Ok(given) => Shown(given.in_hole())
		}

	Hole := [Hole].{
		encode_str : Lib.Hole, Str -> Try(Lib.Valued, [])
		encode_str = |_, s| Ok(Valued(Dep.wrap(s)))
	}

	Valued := [Valued(Str)].{
		in_hole : Lib.Valued -> Lib
		in_hole = |Valued(words)| Text(words)
	}

	text : Str -> Lib
	text = |s| Text(s)
}
```

`a/Dep.roc`:

```roc
Dep := [].{
	wrap : Str -> Str
	wrap = |s| s
}
```

`b/Dep.roc`:

```roc
Dep := [].{
	wrap : Str -> Str
	wrap = |s| s

	twice : Str -> Str
	twice = |s| Str.concat(s, s)
}
```

```
$ export ROC_CACHE_DIR=$(mktemp -d)
$ roc check a/Main.roc
No errors found in <time> for a/Main.roc
$ roc check b/Main.roc
── ✗ missing method ──────────────────────────────────────────── b/Cell.roc:12:5

This in_hole call is on a value of type encoded, which never resolved to a
concrete type, so it has no in_hole method.

Lib.show(cell.text)
^^^^^^^^

Using the value somewhere that requires a specific type, or annotating it, will
give it one.

── 1 error and 0 warnings ─────────────────────────────────────────── b/Main.roc
```

Expected: no errors for `b/Main.roc` either, as with `--no-cache`, or when it is checked first (then `a/Main.roc` is the one refused).

Compiler version:
Roc compiler version nightly-2026-11-20-3b29392

Still the same on nightly-2026-12-04-d94aa74.
