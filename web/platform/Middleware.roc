import Server

## Code that runs around an answer. A middleware gets the request, the context so far and what
## comes next: it answers itself (a guard: a redirect, a refusal), or calls `next!` with the
## context it hands on (who is signed in), or changes what comes back (a header).
##
##     signed_in = Middleware.make(|request, context, next!|
##         match Session.user!(request) {
##             Ok(user) => next!(request, { facts: context.facts, user })
##             Err(_) => Server.redirect("/sign-in")
##         })
##
## `a.then(b)` is `a`, then `b`; `Middleware.when(|request, _| Server.changes(request), guard)` is
## `guard` for some requests alone. Middleware is named by folder, as routes are (D-103): a `+middleware.roc` under
## `routes/` (`middleware = Middlewares.member`) runs around every page, endpoint and channel in its
## folder and the folders below it, outermost first; the one in `routes/` itself runs around every
## request the app answers: every URL is a route file (D-116), a package's handlers and the OpenAPI
## document included, so a folder's middleware is around them as around the app's own. A folder in
## brackets, `(members)`, adds nothing to the path: pages and their endpoints under `api/` share one
## that way. What a middleware hands on is typed: a handler that reads `context.user` compiles only
## behind one that adds it.
Middleware(given, handed) :: { run : Server.Request, given, (Server.Request, handed => Server.Response) => Server.Response }.{

	## A middleware, from what it does.
	make : (Server.Request, given, (Server.Request, handed => Server.Response) => Server.Response) -> Middleware(given, handed)
	make = |run| { run: run }

	## `first`, then `second`: `second` gets what `first` hands on.
	then : Middleware(a, b), Middleware(b, c) -> Middleware(a, c)
	then = |first, second| {
		run_first = first.run
		run_second = second.run
		{ run: |request, context, next!| run_first(request, context, |passed, handed| run_second(passed, handed, next!)) }
	}

	## Runs it around `last!`: what answers once every middleware has passed the request on.
	run! : Middleware(given, handed), Server.Request, given, (Server.Request, handed => Server.Response) => Server.Response
	run! = |middleware, request, context, last!| {
		go = middleware.run
		go(request, context, last!)
	}

	## `guard` for the requests `asked!` says, given each request and the context so far, and the
	## rest passed on as they are. It may look things up (a session, a flag):
	##
	##     # A limit on what changes something; reads let through.
	##     Middleware.when(|request, _| Server.changes(request), Guard.rate_limit(…))
	##     # Security headers on every answer but the OpenAPI page's.
	##     Middleware.when(|request, _| request.path != "/openapi.html", Guard.security_headers(Security.defaults))
	##     # Sign-in only while the diary has a password.
	##     Middleware.when(|_, _| !Session.open!({}), Auth.required(|context, _| context))
	when : (Server.Request, context => Bool), Middleware(context, context) -> Middleware(context, context)
	when = |asked!, guard| {
		run_guard = guard.run
		{ run: |request, context, next!| if (asked!(request, context)) run_guard(request, context, next!) else next!(request, context) }
	}

	## A request that would change something (POST, PUT, PATCH, DELETE: a form, an endpoint's send,
	## an action) sent by another site's page refused, with a 403. A page of another site
	## can make a browser send one, with this site's cookies; a browser says which site's page did
	## (`Origin`). A client that isn't a page (`curl`) sends none, and is let through.
	same_origin : {} -> Middleware(context, context)
	same_origin = |{}|
		Middleware.make(
			|request, context, next!|
				if Server.changes(request) and !Server.same_origin(request) {
					Server.refused(403, "${Server.method_name(request.method)} ${request.path} is sent from a page of this site")
				} else {
					next!(request, context)
				},
		)

	## Every answer with these headers too.
	headers : List({ name : Str, value : Str }) -> Middleware(context, context)
	headers = |added|
		Middleware.make(
			|request, context, next!| {
				answer = next!(request, context)
				{ ..answer, headers: answer.headers.concat(added) }
			},
		)
}
