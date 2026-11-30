## NoSource.roc without `r.b`'s use (a control): when the two uses of `r.c` are checked there is no
## source to replay, so the first of them settles as one and both pass everywhere.
NoSource := [].{
	Shown := [Shown(Str)].{
		out : NoSource.Shown -> Str
		out = |Shown(s)| s
	}

	Fmt := [Fmt].{
		encode_str : NoSource.Fmt, Str -> Try(NoSource.Shown, [])
		encode_str = |_, s| Ok(Shown("<${s}>"))
	}

	show : a -> Str where [a.encode : a, NoSource.Fmt -> Try(given, []), given.out : given -> Str]
	show = |value|
		match value.encode(Fmt) {
			Ok(given) => given.out()
		}

	view : { r : { a : Str, c : Str } } -> Str
	view = |{ r }| {
		a = NoSource.show(r.a)
		c1 = NoSource.show(r.c)
		c2 = NoSource.show(r.c)
		"${a} ${c1} ${c2}"
	}
}

expect NoSource.view({ r: { a: "1", c: "3" } }) == "<1> <3> <3>"
