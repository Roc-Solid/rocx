import pf.Middleware
import pf.Server
import pf.Log
import pf.Time
import auth.Auth
import guard.Guard
import guard.RateLimit
import Session
import Store

## What runs around the requests, named by directory (D-103): `default` around every one
## (routes/+middleware.roc), `gate` around the diary (routes/(diary)/, a group that adds nothing
## to the paths: everything but the sign-in page and its endpoint), `sign_in_limit` around
## signing in (routes/api/sign-in/), and `photo_limit` around having a photo estimated
## (routes/(diary)/api/photo/).
Middlewares := [].{

	## Around every request (a change sent from another site's page the platform refuses first, 403):
	## each answer logged.
	default : Middleware({}, {})
	default = Middlewares.logged

	## The diary, when `PLATE_PASSWORD` is set: packages/auth's `Auth.required` (`signed_in`): a
	## browser asking for a page without a session is sent to sign in (`/sign-in?then=…`), and back
	## after; anything else is refused (401). Without a password, everyone. The sign-in page and its
	## endpoint sit outside its group, and so does the route that signs out (routes/auth/sign-out/), and
	## the runtime's files are outside routes/: they are for anyone.
	gate : Middleware({}, {})
	gate = Middleware.when(|_, _| !Session.open!(), Middlewares.signed_in).then(Middlewares.zoned)

	## The device's time zone for a diary that has none (`Store.settle_zone!`), before the page it asks
	## for is made: once, for the diary keeps it.
	zoned : Middleware({}, {})
	zoned = Middleware.make(
		|request, context, next!| {
			match Server.cookie(request, "zone") {
				Ok(zone) => {
					# The database's trouble is the page's to say, if it lasts.
					_ = Store.settle_zone!(zone)
					{}
				}
				Err(_) => {}
			}
			next!(request, context)
		},
	)

	## The tries at the password: ten at once, then one every six seconds, for all clients together
	## (packages/guard's `Guard.rate_limit`, counted in the server's memory). Counted together, not by
	## each client's address, since there is one password to guess: guesses from many addresses are
	## limited as guesses from one are. One past the limit is answered 429, with when to try again,
	## which the sign-in page shows under its field; a plain form goes back to the page with it.
	sign_in_limit : Middleware({}, {})
	sign_in_limit = Guard.rate_limit({ name: "sign-in", policy: RateLimit.per_minute(10), key: |_request, _context| Limit("everyone") })

	## The photos estimated: twenty at once, then one every three minutes, for all clients together,
	## since each is paid for (packages/ai's `ai.turn` line says how much). One past it is a 429.
	photo_limit : Middleware({}, {})
	photo_limit = Guard.rate_limit({ name: "photo", policy: RateLimit.per_hour(20), key: |request, _context| if (request.method == Post) Limit("everyone") else Unlimited })

	## Someone signed in (a session of packages/auth's), or the way to sign in.
	signed_in : Middleware({}, {})
	signed_in = Auth.required(|context, _session| context)

	## Logs each answer: its method, path, status and time (`Log.info!`), and what it said when it
	## failed (`Log.error!`): the plain message the client got; why the database failed is the
	## platform's line, logged as the handler `?`ed the store's `DbErr` (D-208).
	logged : Middleware({}, {})
	logged = Middleware.make(
		|request, context, next!| {
			started = Time.now_millis!()
			answer = next!(request, context)
			ms = Time.now_millis!() - started
			if answer.status >= 500 {
				Log.error!("failed", { method: Server.method_name(request.method), path: request.path, status: answer.status, ms, error: Server.body_text(answer) })
			} else {
				Log.info!("answered", { method: Server.method_name(request.method), path: request.path, status: answer.status, ms })
			}
			answer
		},
	)
}
