import pf.Middleware
import pf.Server
import guard.RateLimit
import guard.Security
import guard.Guard

Middlewares := [].{

	Context : { facts : Str, user : Guard.Who }

	## Every request (routes/+middleware.roc): who is signed in, then the guards.
	default : Middleware({ facts : Str }, Context)
	default =
		signed_in
			.then(Guard.security_headers(Security.defaults))
			.then(Guard.body_limit(1_000_000))

	## 5 a minute from each client, behind one proxy.
	login_limit : Middleware(Context, Context)
	login_limit = Guard.rate_limit({ name: "login", policy: RateLimit.per_minute(5), key: Guard.ip(Hops(1)) })

	## 100 a minute for each user, or each address when signed out (routes/api/+middleware.roc).
	api_limit : Middleware(Context, Context)
	api_limit = Guard.rate_limit({ name: "api", policy: RateLimit.per_minute(100), key: Guard.user(|context| context.user, Hops(1)) })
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
