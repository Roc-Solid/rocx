## Show.roc's `show` in a module of its own, as a platform's `Html.hole` is to an app's page.
Lib := [].{
	Shown := [Shown(Str)].{
		out : Lib.Shown -> Str
		out = |Shown(s)| s
	}

	Fmt := [Fmt].{
		encode_str : Lib.Fmt, Str -> Try(Lib.Shown, [])
		encode_str = |_, s| Ok(Shown("<${s}>"))
	}

	show : a -> Str where [a.encode : a, Lib.Fmt -> Try(given, []), given.out : given -> Str]
	show = |value|
		match value.encode(Fmt) {
			Ok(given) => given.out()
		}
}
