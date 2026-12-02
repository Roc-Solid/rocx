import pf.Middleware
import pf.Server
import flags.FeatureFlags
import Features

Middlewares := [].{

	## What every route is handed: who is signed in, `User(name)`, or `Nobody`.
	Context : { facts : Str, user : [Nobody, User(Str)] }

	## Every request (routes/+middleware.roc): who is signed in, then maintenance mode, which an
	## admin turns on and off at /admin.
	default : Middleware({ facts : Str }, Context)
	default =
		signed_in
			.then(FeatureFlags.maintenance({ flag: Features.maintenance, message: "Back soon.", retry_after_s: 600, except: ["/admin"] }))

	## Only for those with the new checkout on (routes/beta/+middleware.roc): 404 for anyone else.
	beta : Middleware(Context, Context)
	beta = FeatureFlags.required(Features.new_checkout, |context| { user: context.user, groups: [] })

	## Only for the app's admins (ada): anyone else is answered 403.
	admins : Middleware(Context, Context)
	admins = Middleware.make(|request, context, next!| if (context.user == User("ada")) next!(request, context) else Server.refused(403, "Admins only."))
}

## Who is signed in: the `user` cookie, handed on as `context.user`. A stand-in for the app's own
## sign-in: the cookie isn't signed, so anyone can claim any name. A real app reads its session.
signed_in : Middleware({ facts : Str }, Middlewares.Context)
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
