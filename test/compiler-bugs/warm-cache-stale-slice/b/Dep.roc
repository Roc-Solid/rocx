## b's Dep has one function more than a's, so Lib's interface differs and b's Cell is checked again.
Dep := [].{
	wrap : Str -> Str
	wrap = |s| s

	twice : Str -> Str
	twice = |s| Str.concat(s, s)
}
