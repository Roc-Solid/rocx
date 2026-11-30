## `show` chains two methods, as rocx's `Html.hole` does: `value.encode(Hole)` gives a value whose
## own `in_hole` makes the result. `Lib` imports `Dep`, which each program has its own copy of.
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
