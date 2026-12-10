## Written by rocx build from the app's routes/: the app's page, for the server, which renders it for
## a request, and for the browser, which hydrates it and navigates: the page at where it is, in the
## +layout.rocx files above it, or +error.rocx where no page is, or where a page failed. Edit those
## files, not this one.
import pf.Html
import pf.Router
import pf.Solid
import pf.Server
import pf.Errored
import pf.HttpStatusCode
import Route_RootError
import Route_RootLayout
import Route_RootPage

Root := [].{
	## The page at where it is (`Router.location!`: the request's path on the server; in the browser,
	## the page's, without the base), in its layouts: the root layout around the levels below it
	## (`level!`), the error page for a failure nothing else catches (a read its endpoint refused with
	## a 4xx, that status; else 500), and the error page (404) where no page is. The route is a memo
	## of the location, so what reads it follows a navigation, and the root layout is kept. The app first, for the runtime.
	view! : () => Html
	view! = || {
		Router.app!({ build: Root.build, dev: Bool.False, routes: Root.routes })
		route! = Solid.create_memo!(|| Root.route(Router.location!().path))
		Router.set_page!(Root.number(Solid.untrack!(route!)))
		Html.component(|| Route_RootLayout.view!({ params: || {}, meta: || {}, children: [Root.guarded!([Root.level!(route!)])] }))
	}

	## Where a path is: a page, with its params; or no page (`Missing`).
	Route : [PageRoot, Missing(Str)]

	## The route a path is at, matched as `Routes` matches it, the fixed parts first.
	route : Str -> Route
	route = |path| {
		segments = path.split_on("/").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)
		if (segments == ["admin", "jobs"]) {
			PageRoot
		} else {
			Missing(path)
		}
	}

	## The page's number among the app's pages (D-226), in the order the browser's paged root lists
	## them (`Generated/Paged.roc`): `view!` says it to the server (`Router.set_page!`), which writes
	## it on the page's bootstrap (`data-page`). `Router.no_page` where no page is.
	number : Route -> U64
	number = |at|
		match at {
			PageRoot => 7
			Missing(_) => Router.no_page
		}

	## The key of the route's level below the root layout:
	## the file of its layout or page, and its own params. The level is made anew when it changes.
	key : Route -> Str
	key = |at|
		match at {
			PageRoot => "routes/+page.rocx"
			Missing(path) => "404 ${path}"
		}

	## The level below the root layout: a keyed part, made anew when its key changes, kept while it doesn't.
	level! : (() => Route) => Html
	level! = |route!| Html.switched(|| Ok(Root.key(route!())), || Root.made!(route!), Html.empty())

	## What the level is, made: a layout, given its own params, the page's meta and the next level; or
	## the page, given its params.
	made! : (() => Route) => Html
	made! = |route!|
		match route!() {
			PageRoot => Html.component(|| Route_RootPage.view!({ params: || {} }))
			Missing(path) => Root.failed(404, "nothing at ${path}")
		}

	## What is inside the root layout: when it fails and nothing in it catches that, the error page,
	## its status the failure's (`status_of`), and why (`Errored.text`).
	guarded! : List(Html) => Html
	guarded! = |children| Errored.view!({ fallback: |failure, _retry| Root.failed(Root.status_of(failure), Errored.text(failure)), children: children })

	## The status a failure answers the error page with: a refused read's 4xx (404 for data that
	## isn't there, as for a path no page has), else 500.
	status_of : Errored.Failure -> U16
	status_of = |failure|
		match failure {
			Refused({ status, .. }) if status >= 400 and status <= 499 => status
			_ => 500
		}

	## The build's id: a hash of what the app is built from, on each page's bootstrap (`data-build`).
	build : Str
	build = "<build>"

	## The app's pages, as the browser navigates by them (`Router.app!`): each page's path and its
	## levels' code, from the root layout to the page.
	routes : Str
	routes = "{\"pages\":[{\"path\":\"/admin/jobs\",\"levels\":[{\"code\":\"Route_RootLayout\",\"path\":\"/admin/jobs\"},{\"code\":\"Route_RootPage\",\"path\":\"/admin/jobs\"}]}],\"error\":\"Route_RootError\",\"posts\":[\"/admin/jobs/api\"]}"

	## The error page for `status` (404: no page is here, or its data isn't; 500: the page failed),
	## which the server answers with (`<HttpStatusCode>`), and why.
	failed : U16, Str -> Html
	failed = |status, problem| Html.join([Html.component(|| HttpStatusCode.view!({ code: status })), Html.component(|| Route_RootError.view!({ status: || status, problem: || problem }))])
}

# rocx: generated from the routes: rocx build writes it.
