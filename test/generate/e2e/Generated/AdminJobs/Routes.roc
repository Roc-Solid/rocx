## Written by rocx build from the tree routes/(staff)/admin/jobs/+mount.roc mounts: a page for each +page.rocx, in the +layout.rocx
## files above it; the endpoints and channels each +server.rocx has; and +error.rocx where nothing
## is. Edit those files, not this one.
import pf.Server
import pf.Endpoint
import Handlers
import ../Root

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
		wants_events = (Server.header(request, "accept") ?? "").contains("text/event-stream")
		if (Endpoint.channel_asked(request) != "") {
			Routes.text(404, "no channel at ${request.path}")
		} else if (Server.asks_page(request) and Routes.not_page(request.path)) {
			Server.not_a_page
		} else if (segments == ["admin", "jobs", "api"]) {
			params = {}
			if (method == Get and wants_events) {
				Endpoint.stream!(Handlers.events_api(params), request, context)
			} else if (method == Get) {
				Endpoint.respond!(Handlers.get_api(params), request, context)
			} else if (method == Post) {
				Endpoint.respond!(Handlers.post_api(params), request, context)
			} else {
				Endpoint.not_allowed(request, [Get, Post])
			}
		} else if (segments == ["admin", "jobs"]) {
			if (method == Get) {
				Routes.page(200)
			} else {
				Endpoint.not_allowed(request, [Get])
			}
		} else if (segments.len() == 5 and segments.get(0) == Ok("admin") and segments.get(1) == Ok("jobs") and segments.get(2) == Ok("api") and segments.get(3) == Ok("jobs")) {
			read : Try({ id : I64 }, Str)
			read = Endpoint.read_params([{ name: "id", value: segments.get(4) ?? "" }])
			match read {
				Ok(params) => {
					if (method == Get) {
						Endpoint.respond!(Handlers.get_jobs_id(params), request, context)
					} else {
						Endpoint.not_allowed(request, [Get])
					}
				}
				Err(_) => if (wants_html) {
					Routes.by_accept(Routes.page(404))
				} else {
					Routes.by_accept(Routes.text(404, "nothing at ${request.path}"))
				}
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
		if (segments == ["admin", "jobs", "api"]) {
			"/admin/jobs/api"
		} else if (segments == ["admin", "jobs"]) {
			"/admin/jobs"
		} else if (segments.len() == 5 and segments.get(0) == Ok("admin") and segments.get(1) == Ok("jobs") and segments.get(2) == Ok("api") and segments.get(3) == Ok("jobs")) {
			"/admin/jobs/api/jobs/[id]"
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
	page_routes = ["/admin/jobs"]

	## The app's routes, each a method and a path (`*`: any), and the file it is in: what the server
	## checks plugins' files at the root against when it starts (`program.routes`).
	claims : List({ method : Str, path : Str, file : Str })
	claims = [
		{ method: "GET", path: "/admin/jobs", file: "routes/+page.rocx" },
		{ method: "GET", path: "/admin/jobs/api", file: "routes/api/+server.roc" },
		{ method: "POST", path: "/admin/jobs/api", file: "routes/api/+server.roc" },
		{ method: "GET", path: "/admin/jobs/api", file: "routes/api/+server.roc" },
		{ method: "GET", path: "/admin/jobs/api/jobs/[id]", file: "routes/api/jobs/[id]/+server.roc" },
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
