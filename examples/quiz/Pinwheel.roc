import pf.Actor

## The app's own types, which its modules share: what its `init!` makes, and the type of its
## actors' methods with that filled in.
Pinwheel := [].{

	## What the app's `init!` makes (main.roc): nothing yet.
	Context : {}

	## A method of one of the app's kinds of actor (D-237): the kind, the method's input and its
	## reply (`Pinwheel.Method(Rooms, Str, Game.Seat)`).
	Method(kind, input, reply) : Actor.Method(kind, Pinwheel.Context, input, reply)
}
