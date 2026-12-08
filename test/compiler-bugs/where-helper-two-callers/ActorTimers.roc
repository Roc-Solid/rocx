## A stand-in for the platform's module: what Actor.roc calls of it.
ActorTimers := [].{
	set! : Str, Str, U64, Str => U64
	set! = |_, _, _, _| 0
}
