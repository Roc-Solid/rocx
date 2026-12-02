## `from` is a U64, so `5.I64 + from` is a type error, which checking reports. `bad`, the sum
## that has no type, is captured by a closure inside the closure `go` hands to `run`. With a
## cache, lowering that inner closure crashes the compiler (boxy_lowering) instead of leaving
## the reported error alone: `roc test Clock.roc`, or `roc check app.roc` (which calls into
## another module).
Clock := [].{
	run : (U64 -> U64) -> U64
	run = |apply| apply(3)

	go : {} -> U64
	go = |{}| Clock.run(|from| {
		bad = 5.I64 + from
		tick = || bad
		tick()
	})
}

expect 1 == 1
