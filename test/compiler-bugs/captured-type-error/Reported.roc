## Clock.roc without the inner closure: `bad` is returned, not captured. The same type error is
## reported, and `roc test Reported.roc` runs the expect beside it.
Reported := [].{
	run : (U64 -> U64) -> U64
	run = |apply| apply(3)

	go : {} -> U64
	go = |{}| Reported.run(|from| {
		bad = 5.I64 + from
		bad
	})
}

expect 1 == 1
