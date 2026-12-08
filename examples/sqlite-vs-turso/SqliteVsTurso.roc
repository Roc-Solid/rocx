import pf.Actor

## The app's own types, which its modules share: what its `init!` makes, and the type of its
## actors' methods with that filled in.
SqliteVsTurso := [].{

	## What the app's `init!` makes (main.roc): nothing.
	Context : {}

	## A method of one of the app's kinds of actor (D-237): the kind, the method's input and its
	## reply (`SqliteVsTurso.Method(Workers, Workers.Task, {})`).
	Method(kind, input, reply) : Actor.Method(kind, SqliteVsTurso.Context, input, reply)
}
