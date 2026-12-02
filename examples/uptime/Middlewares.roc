import pf.Middleware
import auth.Auth
import guard.Guard
import guard.RateLimit
import otel.Otel

## What runs around the app's answers, named by directory (D-103): `default` runs around every
## request (routes/+middleware.roc); `admin` around the admin's routes (routes/(admin)/, a group
## that adds nothing to their paths), inside it, and around the jobs console (its mount, in that
## group); `sign_in_limit` around signing in (routes/api/admin/sign-in/), inside `default` too.
Middlewares := [].{

	## Around every request (a change sent by another site's page the platform refuses first): timed
	## for the metrics (first, so it times the rest too), and headers that keep the pages out of
	## frames and the browser from guessing types.
	default : Middleware({}, {})
	default =
		Otel.middleware({})
			.then(
				Middleware.headers([
					{ name: "x-content-type-options", value: "nosniff" },
					{ name: "x-frame-options", value: "DENY" },
					{ name: "referrer-policy", value: "same-origin" },
				]),
			)

	## The admin's pages and actions, and the jobs console: only with the admin's session
	## (packages/auth's `Auth.required`; Session.roc starts it). A browser without one is sent to sign
	## in (`/admin/sign-in?then=…`), and back here after; anything else is refused (401).
	admin : Middleware({}, {})
	admin = Auth.required(|context, _session| context)

	## The tries at the admin password: ten at once, then one every six seconds, for all clients
	## together (packages/guard's `Guard.rate_limit`, counted in the server's memory). Counted
	## together, not by each client's address (`Guard.ip`), since there is one password to guess:
	## guesses from many addresses are limited as guesses from one are. One past the limit is answered
	## 429, with when to try again, before the password is looked at; the sign-in page shows it as it
	## shows a wrong password, and a plain form goes back to the page with it.
	sign_in_limit : Middleware({}, {})
	sign_in_limit = Guard.rate_limit({ name: "admin-sign-in", policy: RateLimit.per_minute(10), key: |_request, _context| Limit("everyone") })
}
