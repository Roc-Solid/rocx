## Flat.roc with the record as the parameter itself (a control): each field's type is known where
## `show` is called, so each use's requirement is checked on its own and nothing is shared. Passes
## everywhere.
Flat := [].{
	Shown := [Shown(Str)].{
		out : Flat.Shown -> Str
		out = |Shown(s)| s
	}

	Fmt := [Fmt].{
		encode_str : Flat.Fmt, Str -> Try(Flat.Shown, [])
		encode_str = |_, s| Ok(Shown("<${s}>"))
	}

	show : a -> Str where [a.encode : a, Flat.Fmt -> Try(given, []), given.out : given -> Str]
	show = |value|
		match value.encode(Fmt) {
			Ok(given) => given.out()
		}

	view : { a : Str, b : Str, c : Str } -> Str
	view = |r| {
		a = Flat.show(r.a)
		b = Flat.show(r.b)
		c1 = Flat.show(r.c)
		c2 = Flat.show(r.c)
		"${a} ${b} ${c1} ${c2}"
	}
}

expect Flat.view({ a: "1", b: "2", c: "3" }) == "<1> <2> <3> <3>"
