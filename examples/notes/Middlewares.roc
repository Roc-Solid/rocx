import pf.Env
import pf.Log
import pf.Middleware
import pf.Server
import auth.Auth
import guard.RateLimit
import guard.Security
import mcp.Bearer
import Account
import Address
import guard.Guard
import Store

## What requests go through, named by directory (D-103): `default` runs around every one
## (routes/+middleware.roc); a directory's `+middleware.roc` names the one for the routes in it,
## which runs inside it. There are three ways in, each handing on who is asking (`Me`):
##
## - `signed_in`, for pages and their endpoints (the `(signed-in)` group: under /api at the page's
##   path, as `/api/new` for `/new`): a session (packages/auth's), or a browser is sent to sign in;
## - `api`, for the JSON API (the `(api)` group: `/api/notes`, `/api/search`, `/api/me`): a personal
##   access token, or the session;
## - `agent`, for MCP (routes/mcp/): a personal access token, nothing else.
##
## A group, a directory in brackets, adds nothing to the path.
##
## packages/mcp's `Bearer` reads a bearer token; packages/auth's `Auth` is sign-in.
Middlewares := [].{

	## Who is asking, as a signed-in route is handed it: the person, and how they came. `token` is
	## the id of the personal access token the request carried (`""` for the session cookie: the
	## person in their browser), and `read_only` whether it may only read. Every write checks that
	## (`Notebook.writer`), whichever way it came.
	Me : { person : Store.Person, token : Str, read_only : Bool }

	## Around every request (a change sent by another site's page the platform refuses first): every
	## answer has packages/guard's security headers (a Content-Security-Policy that lets the page run its
	## own scripts and WebAssembly, and nothing else), but the OpenAPI page, which loads Scalar from
	## jsDelivr.
	default : Middleware({}, {})
	default = Middlewares.security

	## guard's headers, but on `/openapi.html`.
	security : Middleware({}, {})
	security = Middleware.when(|request, _| request.path != "/openapi.html", Guard.security_headers(Security.defaults))

	## Pages: someone signed in (packages/auth's `Auth.required_with`, which keeps a session in use
	## going). A browser asking for a page is sent to sign in, and back here after; anything else is
	## refused (401). Then the session's person (`person!`), which a session whose person isn't there
	## ends.
	signed_in : Middleware({}, Middlewares.Me)
	signed_in = Auth.required_with(Middlewares.person!)

	## The person a session signs in, handed on as `Me`: a session whose person isn't there is ended,
	## and the request answered as a signed-out one (`Auth.required_with`); one whose person can't be
	## read just now is a 500, the session kept.
	person! : {}, Auth.Session => Try(Middlewares.Me, [SignedOut, Answer(Server.Response)])
	person! = |{}, session|
		match Store.person!(session.user) {
			Ok(found) => Ok({ person: found, token: "", read_only: Bool.False })
			Err(NotFound) => Err(SignedOut)
			Err(DbErr(why)) | Err(BadRow(why)) => {
				Log.error!("notes: a person couldn't be read", { error: why })
				Err(Answer(Server.refused(500, "Your notes couldn't be read just now; try again.")))
			}
		}

	## The JSON API: a personal access token (`Authorization: Bearer acme_pat_…`), or the session
	## (the API is the app's own too: a note's page reads it). Neither: 401, saying how to send one. A
	## token that isn't good is refused, rather than passed over for the session. A session is read
	## as `signed_in` reads it (`person!`), and kept going while in use as `signed_in` keeps it
	## (`Auth.renew!`), so a session used only through the API doesn't run out; one whose person
	## isn't there is ended.
	api : Middleware({}, Middlewares.Me)
	api = Middleware.make(
		|request, {}, next!|
			match Bearer.token(request.headers) {
				Ok(token) =>
					match Account.bearer!(token) {
						Ok(found) => next!(request, found)
						Err(Refused) => unauthorized
					}
				Err(NoToken) =>
					match Auth.session!(request) {
						Ok(session) =>
							match Middlewares.person!({}, session) {
								Ok(me) => Auth.renew!(request, session, next!(request, me))
								Err(SignedOut) => Auth.sign_out!(request, unauthorized)
								Err(Answer(answer)) => answer
							}
						Err(SignedOut) => unauthorized
					}
			},
	)

	## MCP: a personal access token alone. A browser's cookie isn't enough: an AI client acts for
	## you only with a token you made for it, and can revoke.
	agent : Middleware({}, Middlewares.Me)
	agent = Middleware.make(
		|request, {}, next!|
			match Bearer.token(request.headers) {
				Ok(token) =>
					match Account.bearer!(token) {
						Ok(found) => next!(request, found)
						Err(Refused) => unauthorized
					}
				Err(NoToken) => unauthorized
			},
	)

	## MCP calls: 120 a minute for each token, and then one each half second (packages/guard's token
	## bucket), so an agent stuck in a loop can't flood the database. `NOTES_MCP_PER_MINUTE` says
	## otherwise (the tests make it small).
	agent_limit : Middleware(Middlewares.Me, Middlewares.Me)
	agent_limit = Middleware.make(
		|request, me, next!| {
			limit = U64.from_str(Env.var!("NOTES_MCP_PER_MINUTE") ?? "") ?? 120
			Middleware.run!(Guard.rate_limit({ name: "mcp", policy: RateLimit.per_minute(limit), key: |_, asking| Limit(asking.token) }), request, me, next!)
		},
	)

	## Sign-in links: 5 an hour to each address, and then one each 12 minutes, so nobody can fill
	## someone's inbox with links. Counted by the address the link is for, not the client's: the
	## inbox is what needs keeping.
	mail_limit : Middleware({}, {})
	mail_limit = Middleware.when(|request, _| Server.changes(request), Guard.rate_limit({ name: "sign-in mail", policy: RateLimit.per_hour(5), key: by_address }))

	## The address a sign-in form (or JSON) was sent for, as `Address.of` reads it; `NoAddress` when
	## there is none.
	address_in : Server.Request -> Try(Str, [NoAddress])
	address_in = |request| {
		body = Server.text_of(request)
		given =
			if body.starts_with("{") {
				parsed : Try({ email : Str }, [InvalidJson(Str)])
				parsed = Json.parse(body)
				parsed.map_ok(|sent| sent.email) ?? ""
			} else {
				Server.form_fields(body).find_first(|field| field.name == "email").map_ok(|field| field.value) ?? ""
			}
		Address.of(given).map_err(|_| NoAddress)
	}
}

## The sign-in mail limit's key: the address the mail is for. A post with none isn't counted
## (`Unlimited`): there is nothing to count it by, and the endpoint refuses it anyway.
by_address : Server.Request, c -> [Limit(Str), Unlimited]
by_address = |request, _context|
	match Middlewares.address_in(request) {
		Ok(address) => Limit(address)
		Err(NoAddress) => Unlimited
	}

## Not signed in, or a token that isn't good: 401, and how to send one.
unauthorized : Server.Response
unauthorized =
	Server.response({
		status: 401,
		type: "text/plain; charset=utf-8",
		headers: [{ name: "www-authenticate", value: "Bearer realm=\"Notes\"" }],
		body: Text("Unauthorized: send a personal access token (Authorization: Bearer acme_pat_…). Make one in Settings."),
	})
