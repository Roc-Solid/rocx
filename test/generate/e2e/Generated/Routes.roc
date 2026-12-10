## Written by rocx build from the app's routes/: a page for each +page.rocx, in the +layout.rocx
## files above it; the endpoints and channels each +server.rocx has; and +error.rocx where nothing
## is. Edit those files, not this one.
import pf.Server
import pf.Endpoint
import pf.Middleware
import Handlers
import Root
import Route_MembersMiddleware
import Route_StaffMiddleware
import AdminJobs/Routes as AdminJobsRoutes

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
		if (segments.take_first(2) == ["admin", "jobs"]) {
			Middleware.run!(Route_StaffMiddleware.middleware, request, context, |passed, handed| AdminJobsRoutes.respond!(passed, handed))
		} else if (Endpoint.channel_asked(request) != "") {
			Routes.text(404, "no channel at ${request.path}")
		} else if (Server.asks_page(request) and Routes.not_page(request.path)) {
			Server.not_a_page
		} else if (segments == ["api", "hit"]) {
			params = {}
			if (method == Get) {
				Endpoint.respond!(Handlers.get_hit(params), request, context)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["api", "members"]) {
			params = {}
			if (method == Get) {
				Middleware.run!(Route_MembersMiddleware.middleware, request, context, |passed, handed| Endpoint.respond!(Handlers.get_members(params), passed, handed))
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["away"]) {
			params = {}
			if (method == Get) {
				Endpoint.respond_as_is!(Handlers.get_away(params), request, context)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["broken"]) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["links"]) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["local"]) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == ["members"]) {
			if (method == Get) {
				Middleware.run!(Route_MembersMiddleware.middleware, request, context, |_passed, _handed| Routes.page(200))
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments == []) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments.len() == 3 and segments.get(0) == Ok("api") and segments.get(1) == Ok("things")) {
			params = { id: segments.get(2) ?? "" }
			if (method == Get) {
				Endpoint.respond!(Handlers.get_things_id(params), request, context)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments.len() == 2 and segments.get(0) == Ok("posts")) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments.len() == 2 and segments.get(0) == Ok("things")) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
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
		if (segments.take_first(2) == ["admin", "jobs"]) {
			AdminJobsRoutes.pattern(path)
		} else if (segments == ["api", "hit"]) {
			"/api/hit"
		} else if (segments == ["api", "members"]) {
			"/api/members"
		} else if (segments == ["away"]) {
			"/away"
		} else if (segments == ["broken"]) {
			"/broken"
		} else if (segments == ["links"]) {
			"/links"
		} else if (segments == ["local"]) {
			"/local"
		} else if (segments == ["members"]) {
			"/members"
		} else if (segments == []) {
			"/"
		} else if (segments.len() == 3 and segments.get(0) == Ok("api") and segments.get(1) == Ok("things")) {
			"/api/things/[id]"
		} else if (segments.len() == 2 and segments.get(0) == Ok("posts")) {
			"/posts/[slug]"
		} else if (segments.len() == 2 and segments.get(0) == Ok("things")) {
			"/things/[id]"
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
	page_routes = ["/broken", "/links", "/local", "/members", "/", "/posts/[slug]", "/things/[id]"]

	## The app's routes, each a method and a path (`*`: any), and the file it is in: what the server
	## checks plugins' files at the root against when it starts (`program.routes`).
	claims : List({ method : Str, path : Str, file : Str })
	claims = [
		{ method: "GET", path: "/", file: "routes/+page.rocx" },
		{ method: "GET", path: "/api/hit", file: "routes/api/hit/+server.roc" },
		{ method: "GET", path: "/api/members", file: "routes/(members)/api/members/+server.roc" },
		{ method: "GET", path: "/api/things/[id]", file: "routes/api/things/[id]/+server.roc" },
		{ method: "GET", path: "/away", file: "routes/away/+server.roc" },
		{ method: "GET", path: "/broken", file: "routes/broken/+page.rocx" },
		{ method: "GET", path: "/links", file: "routes/links/+page.rocx" },
		{ method: "GET", path: "/local", file: "routes/local/+page.rocx" },
		{ method: "GET", path: "/members", file: "routes/(members)/members/+page.rocx" },
		{ method: "GET", path: "/posts/[slug]", file: "routes/posts/[slug]/+page.rocx" },
		{ method: "GET", path: "/things/[id]", file: "routes/things/[id]/+page.rocx" },
	].concat(AdminJobsRoutes.claims)

	## A channel's subscription has ended, as the host tells it (`x-rocx-channel: close`): its route's
	## `on_close!`, outside the middleware (`App` answers it so). 204 where there is none.
	closed! = |request| {
		segments = request.path.split_on("/").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)
		if (segments.take_first(2) == ["admin", "jobs"]) {
			AdminJobsRoutes.closed!(request)
		} else {
			Server.response({ status: 204 })
		}
	}

	text : U16, Str -> Server.Response
	text = |status, body| Server.response({ status: status, type: "text/plain; charset=utf-8", body: Text(body) })

	## An answer chosen by the request's `Accept` (the error page, or text where nothing is):
	## `Vary: Accept`, so a cache keeps each kind apart.
	by_accept : Server.Response -> Server.Response
	by_accept = |answer| { ..answer, headers: answer.headers.append({ name: "vary", value: "Accept" }) }
}

# rocx: generated from the routes: rocx build writes it.
