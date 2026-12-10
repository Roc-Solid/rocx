## Written by rocx build from the app's routes/: a page for each +page.rocx, in the +layout.rocx
## files above it; the endpoints and channels each +server.rocx has; and +error.rocx where nothing
## is. Edit those files, not this one.
import pf.Server
import pf.Endpoint
import pf.Middleware
import Handlers
import Root
import Route_ApiMeMiddleware
import Route_ApiSignInMailMiddleware
import Route_AuthCodeServer
import Route_AuthDevServer
import Route_AuthLinkServer
import Route_AuthProviderCallbackServer
import Route_AuthProviderServer
import Route_AuthSignOutServer
import Route_SignedInMiddleware

Routes := [].{
	## The answer to `request` (a `Server.Request`): a page, in its layouts, for a browser's GET; an
	## endpoint's answer for its method; a channel's, for the host's asks about its subscriptions
	## (`channel!`); the error page (404) where nothing is. Each runs behind the `+middleware.roc` of
	## each directory it is in, outermost first (D-103). `context` is what the app's middleware
	## (`routes/+middleware.roc`) handed on: each page, layout, endpoint and channel is given it,
	## or what its directories' middleware hands on.
	respond! = |request, context| {
		segments = request.path.split_on("/").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)
		method = if (request.method == Head) Get else request.method
		wants_html = (Server.header(request, "accept") ?? "").contains("text/html")
		if (Endpoint.channel_asked(request) != "") {
			Routes.text(404, "no channel at ${request.path}")
		} else if (Server.asks_page(request) and Routes.not_page(request.path)) {
			Server.not_a_page
		} else if (segments == ["api", "account", "two-factor", "confirm"]) {
			params = {}
			if (method == Post) {
				Middleware.run!(Route_SignedInMiddleware.middleware, request, context, |passed, handed| Endpoint.respond!(Handlers.post_account_two_factor_confirm(params), passed, handed))
			} else {
				Endpoint.not_allowed(request, [Post])
			}
		} else if (segments == ["api", "account", "two-factor", "off"]) {
			params = {}
			if (method == Post) {
				Middleware.run!(Route_SignedInMiddleware.middleware, request, context, |passed, handed| Endpoint.respond!(Handlers.post_account_two_factor_off(params), passed, handed))
			} else {
				Endpoint.not_allowed(request, [Post])
			}
		} else if (segments == ["api", "account", "two-factor"]) {
			params = {}
			if (method == Post) {
				Middleware.run!(Route_SignedInMiddleware.middleware, request, context, |passed, handed| Endpoint.respond!(Handlers.post_account_two_factor(params), passed, handed))
			} else {
				Endpoint.not_allowed(request, [Post])
			}
		} else if (segments == ["api", "sign-in", "code"]) {
			params = {}
			if (method == Get) {
				Endpoint.respond!(Handlers.get_sign_in_code(params), request, context)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["api", "sign-in", "link"]) {
			params = {}
			if (method == Get) {
				Endpoint.respond!(Handlers.get_sign_in_link(params), request, context)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["api", "sign-in", "mail"]) {
			params = {}
			if (method == Post) {
				Middleware.run!(Route_ApiSignInMailMiddleware.middleware, request, context, |passed, handed| Endpoint.respond!(Handlers.post_sign_in_mail(params), passed, handed))
			} else {
				Endpoint.not_allowed(request, [Post])
			}
		} else if (segments == ["api", "account"]) {
			params = {}
			if (method == Get) {
				Middleware.run!(Route_SignedInMiddleware.middleware, request, context, |passed, handed| Endpoint.respond!(Handlers.get_account(params), passed, handed))
			} else if (method == Post) {
				Middleware.run!(Route_SignedInMiddleware.middleware, request, context, |passed, handed| Endpoint.respond_as_is!(Handlers.post_account(params), passed, handed))
			} else {
				Endpoint.not_allowed(request, [Get, Post])
			}
		} else if (segments == ["api", "me"]) {
			params = {}
			if (method == Get) {
				Middleware.run!(Route_ApiMeMiddleware.middleware, request, context, |passed, handed| Endpoint.respond!(Handlers.get_me(params), passed, handed))
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["api", "sign-in"]) {
			params = {}
			if (method == Get) {
				Endpoint.respond!(Handlers.get_sign_in(params), request, context)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["auth", "code"]) {
			params = {}
			Route_AuthCodeServer.respond!({ request: request, params: params, context: context })
		} else if (segments == ["auth", "dev"]) {
			params = {}
			Route_AuthDevServer.respond!({ request: request, params: params, context: context })
		} else if (segments == ["auth", "link"]) {
			params = {}
			Route_AuthLinkServer.respond!({ request: request, params: params, context: context })
		} else if (segments == ["auth", "sign-out"]) {
			params = {}
			Route_AuthSignOutServer.respond!({ request: request, params: params, context: context })
		} else if (segments == ["sign-in", "code"]) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["sign-in", "link"]) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["account"]) {
			if (method == Get) {
				Middleware.run!(Route_SignedInMiddleware.middleware, request, context, |_passed, _handed| Routes.page(200))
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["sign-in"]) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == []) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments.len() == 3 and segments.get(0) == Ok("auth") and segments.get(2) == Ok("callback")) {
			params = { provider: segments.get(1) ?? "" }
			Route_AuthProviderCallbackServer.respond!({ request: request, params: params, context: context })
		} else if (segments.len() == 2 and segments.get(0) == Ok("auth")) {
			params = { provider: segments.get(1) ?? "" }
			Route_AuthProviderServer.respond!({ request: request, params: params, context: context })
		} else {
			if (wants_html) {
				Routes.by_accept(Routes.page(404))
			} else {
				Routes.by_accept(Routes.text(404, "nothing at ${request.path}"))
			}
		}
	}

	## The app's page (`Root`), which the host renders for the request, every hole run once, as a
	## document for the browser to hydrate: the page at the request's path, in its layouts, or the
	## error page.
	page : U16 -> Server.Response
	page = |status| { status: status, headers: [], body: Page(Root.view!) }

	## The route that answers `path`, as its route file's directory names it (`/blog/[slug]`): what
	## `Server.Request`'s `route` is; a dev build's stories, their path; `""` where nothing is.
	pattern : Str -> Str
	pattern = |path| {
		segments = path.split_on("/").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)
		if (segments == ["api", "account", "two-factor", "confirm"]) {
			"/api/account/two-factor/confirm"
		} else if (segments == ["api", "account", "two-factor", "off"]) {
			"/api/account/two-factor/off"
		} else if (segments == ["api", "account", "two-factor"]) {
			"/api/account/two-factor"
		} else if (segments == ["api", "sign-in", "code"]) {
			"/api/sign-in/code"
		} else if (segments == ["api", "sign-in", "link"]) {
			"/api/sign-in/link"
		} else if (segments == ["api", "sign-in", "mail"]) {
			"/api/sign-in/mail"
		} else if (segments == ["api", "account"]) {
			"/api/account"
		} else if (segments == ["api", "me"]) {
			"/api/me"
		} else if (segments == ["api", "sign-in"]) {
			"/api/sign-in"
		} else if (segments == ["auth", "code"]) {
			"/auth/code"
		} else if (segments == ["auth", "dev"]) {
			"/auth/dev"
		} else if (segments == ["auth", "link"]) {
			"/auth/link"
		} else if (segments == ["auth", "sign-out"]) {
			"/auth/sign-out"
		} else if (segments == ["sign-in", "code"]) {
			"/sign-in/code"
		} else if (segments == ["sign-in", "link"]) {
			"/sign-in/link"
		} else if (segments == ["account"]) {
			"/account"
		} else if (segments == ["sign-in"]) {
			"/sign-in"
		} else if (segments == []) {
			"/"
		} else if (segments.len() == 3 and segments.get(0) == Ok("auth") and segments.get(2) == Ok("callback")) {
			"/auth/[provider]/callback"
		} else if (segments.len() == 2 and segments.get(0) == Ok("auth")) {
			"/auth/[provider]"
		} else {
			""
		}
	}

	## Whether `path` is one of the app's routes and no page: an endpoint's. A browser whose root
	## has no table of the app's pages (D-226) asks before it navigates to a path, and is told
	## (`Server.not_a_page`) without the endpoint running: hovering a link must never run one.
	not_page : Str -> Bool
	not_page = |path| {
		route = Routes.pattern(path)
		route != "" and !Routes.page_routes.contains(route)
	}

	## The app's pages, by their routes.
	page_routes : List(Str)
	page_routes = ["/sign-in/code", "/sign-in/link", "/account", "/sign-in", "/"]

	## The app's routes, each a method and a path (`*`: any), and the file it is in: what the server
	## checks plugins' files at the root against when it starts (`program.routes`).
	claims : List({ method : Str, path : Str, file : Str })
	claims = [
		{ method: "GET", path: "/", file: "routes/+page.rocx" },
		{ method: "GET", path: "/account", file: "routes/(signed-in)/account/+page.rocx" },
		{ method: "GET", path: "/api/account", file: "routes/(signed-in)/api/account/+server.roc" },
		{ method: "POST", path: "/api/account", file: "routes/(signed-in)/api/account/+server.roc" },
		{ method: "POST", path: "/api/account/two-factor", file: "routes/(signed-in)/api/account/two-factor/+server.roc" },
		{ method: "POST", path: "/api/account/two-factor/confirm", file: "routes/(signed-in)/api/account/two-factor/confirm/+server.roc" },
		{ method: "POST", path: "/api/account/two-factor/off", file: "routes/(signed-in)/api/account/two-factor/off/+server.roc" },
		{ method: "GET", path: "/api/me", file: "routes/api/me/+server.roc" },
		{ method: "GET", path: "/api/sign-in", file: "routes/api/sign-in/+server.roc" },
		{ method: "GET", path: "/api/sign-in/code", file: "routes/api/sign-in/code/+server.roc" },
		{ method: "GET", path: "/api/sign-in/link", file: "routes/api/sign-in/link/+server.roc" },
		{ method: "POST", path: "/api/sign-in/mail", file: "routes/api/sign-in/mail/+server.roc" },
		{ method: "*", path: "/auth/[provider]", file: "routes/auth/[provider]/+server.roc" },
		{ method: "*", path: "/auth/[provider]/callback", file: "routes/auth/[provider]/callback/+server.roc" },
		{ method: "*", path: "/auth/code", file: "routes/auth/code/+server.roc" },
		{ method: "*", path: "/auth/dev", file: "routes/auth/dev/+server.roc" },
		{ method: "*", path: "/auth/link", file: "routes/auth/link/+server.roc" },
		{ method: "*", path: "/auth/sign-out", file: "routes/auth/sign-out/+server.roc" },
		{ method: "GET", path: "/sign-in", file: "routes/sign-in/+page.rocx" },
		{ method: "GET", path: "/sign-in/code", file: "routes/sign-in/code/+page.rocx" },
		{ method: "GET", path: "/sign-in/link", file: "routes/sign-in/link/+page.rocx" },
	]

	## A channel's subscription has ended, as the host tells it (`x-rocx-channel: close`): its route's
	## `on_close!`, outside the middleware (`App` answers it so). 204 where there is none.
	closed! = |_request| Server.response({ status: 204 })

	text : U16, Str -> Server.Response
	text = |status, body| Server.response({ status: status, type: "text/plain; charset=utf-8", body: Text(body) })

	## An answer chosen by the request's `Accept` (the error page, or text where nothing is):
	## `Vary: Accept`, so a cache keeps each kind apart.
	by_accept : Server.Response -> Server.Response
	by_accept = |answer| { ..answer, headers: answer.headers.append({ name: "vary", value: "Accept" }) }
}

# rocx: generated from the routes: rocx build writes it.
