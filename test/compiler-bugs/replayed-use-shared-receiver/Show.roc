## `show`'s where clause chains two methods: `value.encode(Fmt)` gives a value whose own `out`
## method makes the result. `view` uses it four times: `r.a`'s use makes `show` replayable, `r.b`'s
## settles as the source of its shape, and the last two pass the same field, `r.c`, so both of their
## `encode` requirements wait on one type and are checked as one entry. On the pin this is refused at
## `c1`: "This out call is on a value of type encoded, which never resolved to a concrete type".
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
