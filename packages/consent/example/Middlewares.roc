import pf.Middleware
import pf.Server

Middlewares := [].{

	## What every route is handed: who is signed in, `User(name)`, or `Nobody`.
	Context : { facts : Str, user : [Nobody, User(Str)] }

	## Who is signed in: the `user` cookie, handed on as `context.user`. A stand-in for the app's
	## own sign-in: the cookie isn't signed, so anyone can claim any name. A real app reads its
	## session.
	signed_in : Middleware({ facts : Str }, Context)
	signed_in = Middleware.make(
		|request, context, next!| {
			user =
				match Server.cookie(request, "user") {
					Ok(name) if !name.is_empty() => User(name)
					_ => Nobody
				}
			next!(request, { facts: context.facts, user: user })
		},
	)
}
