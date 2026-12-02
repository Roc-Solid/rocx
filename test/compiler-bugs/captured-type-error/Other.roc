## Any other module the app calls into. With it, `roc check app.roc` lowers Clock.roc too.
Other := [].{
	twice : U64 -> U64
	twice = |n| n * 2
}
