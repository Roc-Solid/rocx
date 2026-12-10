## Written by rocx build from the app's routes/, for the browser alone (D-226): the app's page as
## Generated/Root.roc renders it, level by level, without the table of the app's pages. The server,
## which matched the request's path, says which page its document is (`Router.page!`), and the page
## is started from a list (`pages`): a boxed function for each page, which answers its levels from
## the path. What a page reaches is reached through its item alone, so a build can be cut by page.
## Edit the files in routes/, not this one.
import pf.Html
import pf.Router
import pf.Solid
import pf.Errored
import pf.HttpStatusCode
import Route_RootError
import Route_RootLayout
import Route_RootPage
import Route_SignInCodePage
import Route_SignInLinkPage
import Route_SignInPage
import Route_SignedInAccountPage

Paged := [].{
	## The page at where it is, in its layouts: the root layout around the levels below it (`level!`),
	## the error page for a failure nothing else catches, and the error page (404) where no page is,
	## as Generated/Root.roc's. Where the app is (`at!`) is a memo of the page's number and the path,
	## so what reads it follows a navigation, and the root layout is kept. The app first, for the runtime.
	view! : () => Html
	view! = || {
		Router.app!({ build: Paged.build, dev: Bool.False, routes: Paged.routes })
		at! = Solid.create_memo!(|| { number: Router.page!(), path: Router.location!().path })
		meta! = Solid.create_memo!(|| Paged.page(at!()).meta)
		Html.component(|| Route_RootLayout.view!({ params: || {}, meta: meta!, children: [Paged.guarded!([Paged.level!(at!, 0)])] }))
	}

	## Where the app is: the number of the page its document names (`Router.page!`), and its path.
	At : { number : U64, path : Str }

	## A level below the root layout: its key (its file, and its own params), and what makes it,
	## given the level below it (a layout's children).
	Level : { key : Str, make : Box(List(Html) -> Html) }

	## The app's pages, in the order of their numbers (`Root.number`): for each a boxed function, which
	## answers the page from its path (its levels, each with its key and what makes it; its `meta`,
	## where a layout takes one), reading the page's own params from it. Then `last`.
	pages : List(Box(Str -> { meta : _, levels : List(Level) }))
	pages = [
		# /sign-in/code (routes/sign-in/code/+page.rocx)
		Box.box(
			|_| {
				{
					meta: Route_SignInCodePage.meta,
					levels: [
						{ key: "routes/sign-in/code/+page.rocx", make: Box.box(|_| Html.component(|| Route_SignInCodePage.view!({ params: || {} }))) },
					],
				}
			},
		),
		# /sign-in/link (routes/sign-in/link/+page.rocx)
		Box.box(
			|_| {
				{
					meta: Route_SignInLinkPage.meta,
					levels: [
						{ key: "routes/sign-in/link/+page.rocx", make: Box.box(|_| Html.component(|| Route_SignInLinkPage.view!({ params: || {} }))) },
					],
				}
			},
		),
		# /account (routes/(signed-in)/account/+page.rocx)
		Box.box(
			|_| {
				{
					meta: Route_SignedInAccountPage.meta,
					levels: [
						{ key: "routes/(signed-in)/account/+page.rocx", make: Box.box(|_| Html.component(|| Route_SignedInAccountPage.view!({ params: || {} }))) },
					],
				}
			},
		),
		# /sign-in (routes/sign-in/+page.rocx)
		Box.box(
			|_| {
				{
					meta: Route_SignInPage.meta,
					levels: [
						{ key: "routes/sign-in/+page.rocx", make: Box.box(|_| Html.component(|| Route_SignInPage.view!({ params: || {} }))) },
					],
				}
			},
		),
		# / (routes/+page.rocx)
		Box.box(
			|_| {
				{
					meta: Route_RootPage.meta,
					levels: [
						{ key: "routes/+page.rocx", make: Box.box(|_| Html.component(|| Route_RootPage.view!({ params: || {} }))) },
					],
				}
			},
		),
		Paged.last,
	]

	## The page where the app is: the one its document names, or the error page (404) where it names
	## none.
	page : At -> { meta : _, levels : List(Level) }
	page = |at|
		match List.get(Paged.pages, at.number) {
			Ok(found) => Box.unbox(found)(at.path)
			Err(_) => Paged.missing(at.path)
		}

	## No page: the error page (404), as a page of one level.
	missing : Str -> { meta : _, levels : List(Level) }
	missing = |path| {
		{
			meta: Route_RootError.meta,
			levels: [
				{ key: "404 ${path}", make: Box.box(|_| Paged.failed(404, "nothing at ${path}")) },
			],
		}
	}

	## The list's last item, which nothing calls. It names one text: what cuts the build by page
	## finds the list by it, and the items before it are the pages, from 0.
	last : Box(Str -> { meta : _, levels : List(Level) })
	last = Box.box(
		|_| {
			{
				meta: Route_RootError.meta,
				levels: [
					{ key: "rocx:pages, and nothing after them", make: Box.box(|_| Html.empty()) },
				],
			}
		},
	)

	## The key of the page's level at `depth` below the root layout (0: the one just below it): the
	## file of its layout or page, and its own params; past the page's levels, the page's own. The
	## level is made anew when it changes.
	key : At, U64 -> Str
	key = |at, depth| {
		levels = Paged.page(at).levels
		match List.get(levels, depth) {
			Ok(level) => level.key
			Err(_) =>
				match List.last(levels) {
					Ok(level) => level.key
					Err(_) => ""
				}
		}
	}

	## The level at `depth` below the root layout: a keyed part, made anew when its key changes, kept while it doesn't.
	level! : (() => At), U64 => Html
	level! = |at!, depth| Html.switched(|| Ok(Paged.key(at!(), depth)), || Paged.made!(at!, depth), Html.empty())

	## What the level is, made: a layout, given its own params, the page's meta and the next level; or
	## the page, given its params.
	made! : (() => At), U64 => Html
	made! = |at!, depth|
		match List.get(Paged.page(at!()).levels, depth) {
			Ok(level) => Box.unbox(level.make)([Paged.level!(at!, depth + 1)])
			Err(_) => Html.empty()
		}

	## What is inside the root layout: when it fails and nothing in it catches that, the error page,
	## its status the failure's (`status_of`), and why (`Errored.text`).
	guarded! : List(Html) => Html
	guarded! = |children| Errored.view!({ fallback: |failure, _retry| Paged.failed(Paged.status_of(failure), Errored.text(failure)), children: children })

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

	## What the browser's runtime is told of the app (`Router.app!`): no table of its pages (the
	## document names the page), the paths of its endpoints that take a POST (D-095), and its mounted
	## trees' paths, where it has any (D-167).
	routes : Str
	routes = "{\"posts\":[\"/api/account/two-factor/confirm\",\"/api/account/two-factor/off\",\"/api/account/two-factor\",\"/api/sign-in/mail\",\"/api/account\"]}"

	## The error page for `status` (404: no page is here, or its data isn't; 500: the page failed),
	## which the server answers with (`<HttpStatusCode>`), and why.
	failed : U16, Str -> Html
	failed = |status, problem| Html.join([Html.component(|| HttpStatusCode.view!({ code: status })), Html.component(|| Route_RootError.view!({ status: || status, problem: || problem }))])
}

# rocx: generated from the routes: rocx build writes it.
