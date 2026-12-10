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
import Route_BrokenPage
import Route_LinksPage
import Route_LocalPage
import Route_MembersMembersPage
import Route_PostsSlugLayout
import Route_PostsSlugPage
import Route_RootError
import Route_RootLayout
import Route_RootPage
import Route_ThingsIdPage
import AdminJobs/Root as AdminJobsRoot

Root := [].{
	## The page at where it is (`Router.location!`: the request's path on the server; in the browser,
	## the page's, without the base), in its layouts: the root layout around the levels below it
	## (`level!`), the error page for a failure nothing else catches (a read its endpoint refused with
	## a 4xx, that status; else 500), and the error page (404) where no page is. The route is a memo
	## of the location, so what reads it follows a navigation, and the root layout is kept. The app first, for the runtime.
	view! : () => Html
	view! = || {
		tree! = Solid.create_memo!(|| Root.tree(Router.location!().path))
		if (tree!() == "AdminJobs") {
			AdminJobsRoot.view!()
		} else {
			Root.own!()
		}
	}

	## Which mounted tree (D-167) a path is in: its folder under Generated/, or "" for the app's own.
	tree : Str -> Str
	tree = |path| {
		segments = path.split_on("/").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)
		if (segments.take_first(2) == ["admin", "jobs"]) {
			"AdminJobs"
		} else {
			""
		}
	}

	## The app's own page, outside its mounted trees.
	own! : () => Html
	own! = || {
		Router.app!({ build: Root.build, dev: Bool.False, routes: Root.routes })
		route! = Solid.create_memo!(|| Root.route(Router.location!().path))
		meta! = Solid.create_memo!(|| Root.meta(route!()))
		Router.set_page!(Root.number(Solid.untrack!(route!)))
		Html.component(|| Route_RootLayout.view!({ params: || {}, meta: meta!, children: [Root.guarded!([Root.level!(route!, meta!, 1)])] }))
	}

	## Where a path is: a page, with its params; or no page (`Missing`).
	Route : [PageBroken, PageLinks, PageLocal, PageMembersMembers, PageRoot, PagePostsSlug({ slug : Str }), PageThingsId({ id : Str }), Missing(Str)]

	## The route a path is at, matched as `Routes` matches it, the fixed parts first.
	route : Str -> Route
	route = |path| {
		segments = path.split_on("/").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)
		if (segments == ["broken"]) {
			PageBroken
		} else if (segments == ["links"]) {
			PageLinks
		} else if (segments == ["local"]) {
			PageLocal
		} else if (segments == ["members"]) {
			PageMembersMembers
		} else if (segments == []) {
			PageRoot
		} else if (segments.len() == 2 and segments.get(0) == Ok("posts")) {
			PagePostsSlug({ slug: segments.get(1) ?? "" })
		} else if (segments.len() == 2 and segments.get(0) == Ok("things")) {
			PageThingsId({ id: segments.get(1) ?? "" })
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
			PageBroken => 0
			PageLinks => 1
			PageLocal => 2
			PageMembersMembers => 3
			PageRoot => 4
			PagePostsSlug(_) => 5
			PageThingsId(_) => 6
			Missing(_) => Router.no_page
		}

	## The page's `meta`, which each layout that takes it is given: one type for all of them.
	meta = |at|
		match at {
			PageBroken => Route_BrokenPage.meta
			PageLinks => Route_LinksPage.meta
			PageLocal => Route_LocalPage.meta
			PageMembersMembers => Route_MembersMembersPage.meta
			PageRoot => Route_RootPage.meta
			PagePostsSlug(_) => Route_PostsSlugPage.meta
			PageThingsId(_) => Route_ThingsIdPage.meta
			Missing(_) => Route_RootError.meta
		}

	## The key of the route's level at `depth` below the root layout (1: the one just below it):
	## the file of its layout or page, and its own params. The level is made anew when it changes.
	key : Route, U64 -> Str
	key = |at, depth|
		match at {
			PageBroken => "routes/broken/+page.rocx"
			PageLinks => "routes/links/+page.rocx"
			PageLocal => "routes/local/+page.rocx"
			PageMembersMembers => "routes/(members)/members/+page.rocx"
			PageRoot => "routes/+page.rocx"
			PagePostsSlug(params) => if (depth == 1) "routes/posts/[slug]/+layout.rocx slug=${Server.encode_segment(params.slug)}" else "routes/posts/[slug]/+page.rocx slug=${Server.encode_segment(params.slug)}"
			PageThingsId(params) => "routes/things/[id]/+page.rocx id=${Server.encode_segment(params.id)}"
			Missing(path) => "404 ${path}"
		}

	## The level at `depth` below the root layout: a keyed part, made anew when its key changes, kept while it doesn't.
	level! = |route!, meta!, depth| Html.switched(|| Ok(Root.key(route!(), depth)), || Root.made!(route!, meta!, depth), Html.empty())

	## What the level is, made: a layout, given its own params, the page's meta and the next level; or
	## the page, given its params.
	made! = |route!, meta!, depth|
		match route!() {
			PageBroken => Html.component(|| Route_BrokenPage.view!({ params: || {} }))
			PageLinks => Html.component(|| Route_LinksPage.view!({ params: || {} }))
			PageLocal => Html.component(|| Route_LocalPage.view!({ params: || {} }))
			PageMembersMembers => Html.component(|| Route_MembersMembersPage.view!({ params: || {} }))
			PageRoot => Html.component(|| Route_RootPage.view!({ params: || {} }))
			PagePostsSlug(params) => if (depth == 1) Html.component(|| Route_PostsSlugLayout.view!({ params: || { slug: params.slug }, meta: || {}, children: [Root.level!(route!, meta!, 2)] })) else Html.component(|| Route_PostsSlugPage.view!({ params: || params }))
			PageThingsId(params) => Html.component(|| Route_ThingsIdPage.view!({ params: || params }))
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
	routes = "{\"pages\":[{\"path\":\"/broken\",\"levels\":[{\"code\":\"Route_RootLayout\",\"path\":\"/\"},{\"code\":\"Route_BrokenPage\",\"path\":\"/broken\"}]},{\"path\":\"/links\",\"levels\":[{\"code\":\"Route_RootLayout\",\"path\":\"/\"},{\"code\":\"Route_LinksPage\",\"path\":\"/links\"}]},{\"path\":\"/local\",\"levels\":[{\"code\":\"Route_RootLayout\",\"path\":\"/\"},{\"code\":\"Route_LocalPage\",\"path\":\"/local\"}]},{\"path\":\"/members\",\"levels\":[{\"code\":\"Route_RootLayout\",\"path\":\"/\"},{\"code\":\"Route_MembersMembersPage\",\"path\":\"/members\"}]},{\"path\":\"/\",\"levels\":[{\"code\":\"Route_RootLayout\",\"path\":\"/\"},{\"code\":\"Route_RootPage\",\"path\":\"/\"}]},{\"path\":\"/posts/[slug]\",\"levels\":[{\"code\":\"Route_RootLayout\",\"path\":\"/\"},{\"code\":\"Route_PostsSlugLayout\",\"path\":\"/posts/[slug]\"},{\"code\":\"Route_PostsSlugPage\",\"path\":\"/posts/[slug]\"}]},{\"path\":\"/things/[id]\",\"levels\":[{\"code\":\"Route_RootLayout\",\"path\":\"/\"},{\"code\":\"Route_ThingsIdPage\",\"path\":\"/things/[id]\"}]}],\"error\":\"Route_RootError\",\"posts\":[]}"

	## The error page for `status` (404: no page is here, or its data isn't; 500: the page failed),
	## which the server answers with (`<HttpStatusCode>`), and why.
	failed : U16, Str -> Html
	failed = |status, problem| Html.join([Html.component(|| HttpStatusCode.view!({ code: status })), Html.component(|| Route_RootError.view!({ status: || status, problem: || problem }))])
}

# rocx: generated from the routes: rocx build writes it.
