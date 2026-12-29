import pf.Middleware
import pf.Server
import pf.Log
import pf.Time
import auth.Auth
import guard.Guard
import guard.RateLimit
import Accounts
import Store

## What runs around the requests, named by directory (D-103): `default` around every one
## (routes/+middleware.roc), `gate` around the diary (routes/(diary)/, a group that adds nothing
## to the paths: everything but signing in, the phone app's page and the health check), and
## `photo_limit` around having a photo estimated (routes/(diary)/api/photo/), as
## `voice_limit` is around working out what was said (routes/(diary)/api/voice/).
Middlewares := [].{

	## Around every request (a change sent from another site's page the platform refuses first, 403):
	## each answer logged, and the browser tab the phone app signs in through sent back to it
	## (packages/auth's `back_to_app`).
	default : Middleware({}, {})
	default = Middlewares.logged.then(Auth.back_to_app())

	## The diary: whose it is, handed on to its endpoints. With no sign-in (`Accounts.open!`), everyone
	## is `me`. Otherwise a session of packages/auth's says who: a browser asking for a page without one
	## is sent to sign in (`/sign-in?then=…`), and back after; anything else is refused (401). A
	## session whose user is gone is ended. The sign-in page and its steps (routes/auth/) sit
	## outside its group, and the runtime's files are outside routes/: they are for anyone.
	gate : Middleware({}, Accounts.Person)
	gate = Middlewares.person.then(Middlewares.zoned)

	person : Middleware({}, Accounts.Person)
	person = Middleware.make(
		|request, {}, next!|
			if Accounts.open!() {
				next!(request, Accounts.me)
			} else {
				match Auth.session!(request) {
					Err(SignedOut) => Auth.signed_out!(request)
					Ok(session) =>
						match Auth.user!(session.user) {
							Ok(user) => Auth.renew!(request, session, next!(request, { id: user.id, email: user.email }))
							Err(NotFound) => Auth.sign_out!(request, Auth.signed_out!(request))
							Err(DbErr(why)) | Err(BadRow(why)) => {
								Log.error!("a user couldn't be read", { error: why })
								Server.refused(503, "Your diary couldn't be read just now. Try again in a minute.")
							}
						}
				}
			},
	)

	## The device's time zone for a diary that has none (`Store.settle_zone!`), before the page it asks
	## for is made: once, for the diary keeps it.
	zoned : Middleware(Accounts.Person, Accounts.Person)
	zoned = Middleware.make(
		|request, who, next!| {
			match Server.cookie(request, "zone") {
				Ok(zone) => {
					# The database's trouble is the page's to say, if it lasts.
					_ = Store.settle_zone!(who.id, zone)
					{}
				}
				Err(_) => {}
			}
			next!(request, who)
		},
	)

	## The photos estimated: twenty at once, then one every three minutes, for each person, since each
	## is paid for (packages/ai's `ai.turn` line says how much). One past it is a 429.
	photo_limit : Middleware(Accounts.Person, Accounts.Person)
	photo_limit = Guard.rate_limit({ name: "photo", policy: RateLimit.per_hour(20), key: |request, who| if (request.method == Post) Limit(who.id) else Unlimited })

	## What was said, worked out: forty at once, then forty an hour, for each person, paid for as photos are.
	voice_limit : Middleware(Accounts.Person, Accounts.Person)
	voice_limit = Guard.rate_limit({ name: "voice", policy: RateLimit.per_hour(40), key: |request, who| if (request.method == Post) Limit(who.id) else Unlimited })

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
