## File-based routing, as SvelteKit has it: under an app's `routes/`, a
## `+page.rocx` is a page at the path its directory names (`routes/blog/[slug]/+page.rocx` is
## `/blog/:slug`), each `+layout.rocx` above it wraps it, `+server.rocx` answers HTTP methods there
## (`get!`, `post!`, `put!`, `patch!`, `delete!`: endpoints; `events!`: a stream of events;
## `respond!`: every method the others don't, with a `Server.Response` of its own; `channel!`: a
## channel, which pages subscribe to over the tab's one stream, `/rocx/live`, with its hooks
## `receive!`, `on_open!` and `on_close!`), and `+error.rocx` is what a path nothing has shows. A
## `+middleware.roc` names the middleware that runs around every page, endpoint and channel in its
## directory and the directories below it, outermost first; the one in `routes/` itself runs around
## every request the app answers (D-103): every URL is a route file, a package's handlers and the
## OpenAPI document too (D-116). A directory in brackets, `(members)`, is a group: it adds
## nothing to the path, so files at different paths can share a directory's middleware or layout
## (`routes/(members)/api/members/+server.roc` answers `/api/members`). A `+server.roc` may name the rules a method's body
## is read and checked with (`post_body = Signup.form`, D-093), and its handlers' annotations may
## give its path's params types (`params : { id : I64 }`, D-092). A directory may have dots after its
## first character, for a file's name (`routes/sitemap.xml/+server.roc` answers `/sitemap.xml`; its
## names are `Route_SitemapXmlServer` and `sitemap_xml`). One may start with an underscore, for a
## path another service names (`routes/_verify/+server.roc` answers `/_verify`); its names drop it
## (`Route_VerifyServer`, `verify`), as a Roc name starting with one is a name left unused.
## Directories that start with a dot are skipped, but for `.well-known`
## (`routes/.well-known/openid-configuration/+server.roc`).
##
## A route file is bare: imports, then its definitions (`meta`, `view`). Roc names a module after
## its file, and `+page` isn't a name, so rocx writes each as a module of its own under `Generated/`
## (`Route_ShowcasePage.roc`), putting the module's line on the blank line between them (or at the
## start of the first definition's line), so line N there is still line N of the route file. Its
## name starts with `Route_`, which no other module may (D-246), so it never takes the name of a
## module the route file imports. Then `Generated/Routes.roc` matches a request's path to its
## page, `Generated/Paths.roc` has a path for every page, `Generated/Api.roc` is the app's contract
## (each endpoint and channel, a function of its params, its method, URL and types copied from its
## handler's annotation, and their OpenAPI document, `Api.openapi`, when the app's code names it),
## and `Generated/Handlers.roc`
## binds each to its handler, for the router (D-037). (A record field can't be
## called `module` in Roc: these records call a route's module `mod`.)
import Value
import Text
import Fs
import Transpile
import Header
import Problem

Routes := [].{

	## A route's param: its name, and which of the path's parts it is.
	Param : { name : Str, at : U64 }

	## An import Api makes for a route's type (`contract_imports`).
	ContractImport : { target : Str, alias : Str, renamed : Bool, exposed : List(Str), file : Str, method : Handled, at : U64, type : Str }

	## A route file, from its path under `routes/`: its kind (`Kind`), its path's parts (`parts`: its directories but the groups, `(members)`), its
	## directories (`dirs`: the groups too), its module (`Route_BlogSlugPage`, from its directories,
	## D-246) and its name (`blog_slug`, from its path's parts, for Paths).
	Layout : { file : Str, kind : Kind, parts : List(Str), dirs : List(Str), module_name : Str, name : Str }

	## A page's, an endpoint's or the error page's route file, with its path (`/blog/[slug]`), its
	## params and the layouts above it, outermost first. (The error page has no path or params.)
	Entry : { file : Str, kind : Kind, parts : List(Str), dirs : List(Str), module_name : Str, name : Str, path : Str, params : List(Param), layouts : List(Layout) }

	## A path something answers: its page or its endpoints, never both (D-172).
	At : { path : Str, parts : List(Str), params : List(Param), name : Str, page : [Some(Entry), None], server : [Some(Entry), None] }

	## The routes: the pages and endpoints in the order they are tried, the layouts, the
	## directories' middleware (`+middleware.roc`, D-103), the error page, every path something
	## answers, the mounts (`+mount.roc`: a package's route tree at its folder's path, D-167), and the
	## route files' paths they were made from.
	Table : { pages : List(Entry), servers : List(Entry), layouts : List(Layout), middlewares : List(Layout), error : [Some(Entry), None], paths : List(At), mounts : List(Layout), files : List(Str) }

	## What a route file defines (`definitions`). `channel`: its channel's hooks, if it defines
	## `channel!`; `hooks`: the hooks it defines when it defines no channel (for rocx build to refuse);
	## `handlers`: the types of each method and of its channel, from their annotations (for Api, the
	## contract); `imported`: its import lines, for the modules those types name. `meta_fields`: the
	## fields of the record its `meta` is written as, sorted (none when it is something else: a call, a
	## spread); `takes_meta`: whether its view takes `meta` (a layout's: D-040 gives it one type).
	## `bodies`: the rules a method's body is read with, as its `<method>_body` names them
	## (`post_body = TaskForm.adding`, D-093), each with the line it is on. `docs`: what each
	## method's comment says (its OpenAPI description, and its first sentence its summary).
	Defs : { view : [Some(Str), None], meta : Bool, methods : List(Handled), middleware : [Some(Str), None], docs : List({ key : Handled, value : Str }), respond : Bool, channel : [Some(List(Str)), None], hooks : List(Str), handlers : List(Handler), imported : List(Str), meta_fields : [Some(List(Str)), None], takes_meta : Bool, bodies : List(Body), params : [Some(ParamsAlias), None] }

	## A page's own `Params : { id : I64 }` (D-101): the types of its path's params, as written, and its
	## line (from 1). A page whose endpoints are elsewhere (under `api/`, D-100) says them so.
	ParamsAlias : { text : Str, line : U64 }

	## A method's body's rules (D-093): the method (`post!`), what its route file's `post_body`
	## says, as written (`TaskForm.adding`), and its line (from 1).
	Body : { method : Handled, rules : Str, line : U64 }

	## A method's or a channel's types, from its annotation (`get! : { request : Server.Request,
	## params : {}, context : c } => Try(Str, Endpoint.Refusal)`): what it is sent (`body`'s type; `""`
	## when its record has none), what it answers (its `Try`'s first) and its path's params (`params`'s
	## type, `{ id : I64 }`; `""` when its record has none). `line`: its definition's (from 1). Without
	## an annotation, or one rocx can't read (`Unreadable`, why), it has none; one that names a type
	## the route file defines (`Defined`, those types) has none Api can name.
	Handler : { method : Handled, line : U64, types : [Typed({ body : Str, answer : Str, params : Str }), Unreadable(Str), Unannotated, Defined(List(Str))] }

	## A path's param with its type (D-092): its name, which of the path's parts it is, and its type
	## as Roc writes it (`Str`, `I64`, `[Low, High]`).
	TypedParam : { name : Str, at : U64, type : Str }

	## Each route file's definitions, by its path under `routes/`.
	Source : { file : Str, defs : Defs }

	## A story with its id, as Stories makes them.
	Placed : { file : Str, module_path : Str, component : Str, name : Str, def : Str, line : U64, tested : Bool, id : Str, alias : Str }

	## A job or a kind of actor an app's module defines (`jobs_in!`, `actors_in!`).
	Found : { define : Str, name : Str, module_path : Str, file : Str, line : U64, route : [Some(Str), None], thunk : Bool }

	## A line of `rocx routes`: `method`, what it answers (a page's is `Method(Get)`; `Any`, a
	## `respond!`'s or the error page's, whatever else comes); `middleware`, what runs around it,
	## outermost first (`routes/` + `(members)`'s), as each `+middleware.roc` says it, or `None`;
	## `side`, a page's (`Client`: the error page too) or an endpoint's (`Server`).
	Row : { method : [Method(Handled), Any], path : [Path(Str), Else(List(Str))], file : Str, middleware : [Some(Str), None], side : [Server, Client] }

	## A row's path as `rocx routes` writes it: the path, or what answers anything else (`Else`: the
	## error page, a mounted tree's under its folders).
	row_path : [Path(Str), Else(List(Str))] -> Str
	row_path = |path|
		match path {
			Path(text) => text
			Else(parts) => if (parts.is_empty()) "(anything else)" else "(anything else under /${Str.join_with(parts, "/")})"
		}

	## A row's path, when it is one (not what answers anything else).
	row_path_of : [Path(Str), Else(List(Str))] -> [Some(Str), None]
	row_path_of = |path|
		match path {
			Path(text) => Some(text)
			Else(_) => None
		}

	## The last lines of every generated file start with this.
	marker : Str
	marker = "# rocx: generated from"

	## Where a dev build's catalog of stories is.
	stories_path : Str
	stories_path = "/__rocx/stories"

	## A route file's kind, from its name (`route_kind`): `+page.rocx`, `+layout.rocx`, `+error.rocx`,
	## `+server.roc`, a directory's `+middleware.roc` (D-103) or a `+mount.roc` (D-167).
	Kind : [Page, Layout, Error, Server, Middleware, Mount]

	## What a `+server.roc` defines to answer: a method's handler (`get!`, `post!`, `put!`, `patch!`,
	## `delete!`; `events!`, a GET answered with a stream of events), or its channel (`channel!`,
	## D-020), which it defines beside them.
	Handled : [Get, Post, Put, Patch, Delete, Events, Channel]

	## The methods a `+server.roc` may answer, its channel aside.
	answerable : List(Handled)
	answerable = [Get, Post, Put, Patch, Delete, Events]

	## A route file's kind as its name has it (`page`): in a message, a module's name
	## (`Route_BlogSlugPage`) and `rocx internal`'s JSON.
	kind_name : Kind -> Str
	kind_name = |kind|
		match kind {
			Page => "page"
			Layout => "layout"
			Error => "error"
			Server => "server"
			Middleware => "middleware"
			Mount => "mount"
		}

	## A method's or a channel's definition in a route file, by name (`get!`): what the code rocx
	## writes calls, and what a message names.
	handled_name : Handled -> Str
	handled_name = |handled|
		match handled {
			Get => "get!"
			Post => "post!"
			Put => "put!"
			Patch => "patch!"
			Delete => "delete!"
			Events => "events!"
			Channel => "channel!"
		}

	## A method or a channel by its name (`get!`), from `rocx internal`'s JSON; `Unknown` for a name
	## that is neither.
	handled_of : Str -> Try(Handled, [Unknown])
	handled_of = |name|
		match Routes.answerable.append(Channel).find_first(|handled| Routes.handled_name(handled) == name) {
			Ok(handled) => Ok(handled)
			Err(_) => Err(Unknown)
		}

	## A channel's hooks, each optional.
	channel_hooks : List(Str)
	channel_hooks = ["receive!", "on_open!", "on_close!"]

	## The one directory starting with a dot that is routed (RFC 8615).
	well_known : Str
	well_known = ".well-known"

	## Where rocx writes the modules for an app's routes.
	generated_dir : Str
	generated_dir = "Generated"

	## What the name of each module rocx writes from a route file starts with (`Route_BlogSlugPage`,
	## D-246). No module of the app's or of a package's may start with it, so a route's module never
	## takes the name of one its route file imports (`consent.ConsentServer`, in
	## `routes/consent/+server.roc`).
	route_prefix : Str
	route_prefix = "Route_"

	## The module rocx writes the app's component pages in.
	root_name : Str
	root_name = "Root"

	## The module rocx writes the app's component pages in for a browser, where the app has two or
	## more (D-226): the browser's copy alone has it.
	paged_name : Str
	paged_name = "Paged"

	## What the last item of the app's own list of pages names (D-226): how what cuts a build by
	## page finds the list (split/'s `pages::MARKER`, the same text; the items before it are the
	## pages, from 0). Longer than the eleven bytes Roc keeps inside a string's own words, so it is
	## data the linker places.
	pages_mark : Str
	pages_mark = "rocx:pages, and nothing after them"

	## What the last item of a mounted tree's list names (D-167, D-226), with the number of the
	## list's first page after it (`… from 7`). Another text than `pages_mark`, and no part of it:
	## the splitter looks for exactly one list, the app's own, and until it knows a tree's, the
	## tree's pages stay in main.
	tree_pages_mark : Str
	tree_pages_mark = "rocx:pages of a mounted tree, from"

	## The module rocx writes the app's program in.
	app_name : Str
	app_name = "App"

	## Names a route's definitions can't have: Roc's keywords, and `all`.
	keywords : List(Str)
	keywords = ["all", "and", "app", "as", "break", "crash", "dbg", "else", "expect", "exposes", "exposing", "for", "hosted", "if", "import", "in", "is", "match", "module", "not", "or", "package", "packages", "platform", "provides", "requires", "return", "targets", "then", "var", "when", "where", "while"]

	# ---- small things ----

	## A route file's kind, from its name (`+page.rocx`: `page`). A directory's middleware and a
	## mount (`+mount.roc`, D-167) are plain Roc; a `+middleware.rocx` or `+mount.rocx` is found too,
	## for `route_table` to refuse.
	route_kind : Str -> Try(Kind, [NotRoute])
	route_kind = |entry_name| {
		found = [Page, Layout, Error, Server, Middleware, Mount].find_first(|kind| entry_name == "+${Routes.kind_name(kind)}.rocx" or entry_name == "+${Routes.kind_name(kind)}.roc")
		match found {
			Ok(kind) => Ok(kind)
			Err(_) => Err(NotRoute)
		}
	}

	## Whether a file's name is a route file's (`+page.rocx`, `+server.roc`, …).
	is_route_file : Str -> Bool
	is_route_file = |entry_name|
		match Routes.route_kind(entry_name) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}

	## The HTTP method a handler answers, as a request names it (`events!` answers a `GET`), or a
	## channel's `CHANNEL`: what a message says, and OpenAPI's operation (in lower case).
	verb_of : Handled -> Str
	verb_of = |handled|
		match handled {
			Get | Events => "GET"
			Post => "POST"
			Put => "PUT"
			Patch => "PATCH"
			Delete => "DELETE"
			Channel => "CHANNEL"
		}

	## Its method as the code rocx writes names it: `Server.Method`'s tag (`Delete`; `events!`'s is
	## `Get`), and `Endpoint.Method`'s (a channel's `Channel` too).
	method_tag : Handled -> Str
	method_tag = |handled|
		match handled {
			Get | Events => "Get"
			Post => "Post"
			Put => "Put"
			Patch => "Patch"
			Delete => "Delete"
			Channel => "Channel"
		}

	## Whether it answers a GET (`get!`, `events!`).
	answers_get : Handled -> Bool
	answers_get = |handled|
		match handled {
			Get | Events => Bool.True
			Post | Put | Patch | Delete | Channel => Bool.False
		}

	## Whether its requests have a body (the handler's `body`): `post!`'s, `put!`'s and `patch!`'s.
	takes_body : Handled -> Bool
	takes_body = |handled|
		match handled {
			Post | Put | Patch => Bool.True
			Get | Events | Delete | Channel => Bool.False
		}

	## A row's method as `rocx routes` prints it: `GET`, … `DELETE`, `EVENTS`, `CHANNEL`, or `*`.
	row_method : [Method(Handled), Any] -> Str
	row_method = |method|
		match method {
			Method(Events) => "EVENTS"
			Method(handled) => Routes.verb_of(handled)
			Any => "*"
		}

	## Whether some text is there and not empty (JavaScript's truthiness of a string or null).
	filled : [Some(Str), None] -> Bool
	filled = |maybe|
		match maybe {
			Some(text) => !text.is_empty()
			None => Bool.False
		}

	## The text, or `""`.
	or_empty : [Some(Str), None] -> Str
	or_empty = |maybe|
		match maybe {
			Some(text) => text
			None => ""
		}

	## A file's definitions, from the sources.
	defs_of : List(Source), Str -> Defs
	defs_of = |sources, file|
		match sources.find_first(|source| source.file == file) {
			Ok(source) => source.defs
			Err(_) => { view: None, meta: Bool.False, methods: [], middleware: None, docs: [], respond: Bool.False, channel: None, hooks: [], handlers: [], imported: [], meta_fields: None, takes_meta: Bool.False, bodies: [], params: None }
		}

	## Whether the file names a middleware (`middleware = …`).
	guards : List(Source), Str -> Bool
	guards = |sources, file| Routes.filled(Routes.defs_of(sources, file).middleware)

	## Whether `outer` is `dirs` or a directory above it (both as directories under `routes/`).
	within : List(Str), List(Str) -> Bool
	within = |outer, dirs| outer.len() <= dirs.len() and dirs.take_first(outer.len()) == outer

	## The directories' middleware a route file in `dirs` runs behind (D-103), below the app's: each
	## `+middleware.roc` in a directory above it or in its own, but `routes/`'s (which `App` runs
	## around every request), outermost first.
	chain_of : Table, List(Str) -> List(Layout)
	chain_of = |table, dirs|
		table.middlewares
			.keep_if(|each| !each.dirs.is_empty() and Routes.within(each.dirs, dirs))
			.sort_with(|a, b| if (a.dirs.len() < b.dirs.len()) Before else if (a.dirs.len() > b.dirs.len()) After else Same)

	## The app's middleware: the module of `routes/+middleware.roc`, which runs around every request
	## for the app's routes and a path nothing answers (not its plugins', D-114), if it has one.
	root_middleware : Table -> [Some(Str), None]
	root_middleware = |table|
		match table.middlewares.find_first(|each| each.dirs.is_empty()) {
			Ok(found) => Some(found.module_name)
			Err(_) => None
		}

	## Whether a page runs behind a directory's middleware (`chain_of`): `rocx build --static` leaves
	## it out, as the static copy would answer anyone.
	page_guarded : Table, Entry -> Bool
	page_guarded = |table, page| !Routes.chain_of(table, page.dirs).is_empty()

	## What runs around a route file in `dirs`, as `rocx routes` says it: what each `+middleware.roc`
	## above it says (`Middlewares.member`, or its file when it says more than a line), the app's
	## (`routes/`'s) first, joined by ` → `; `None` when nothing does.
	chain_said : Table, List(Source), List(Str) -> [Some(Str), None]
	chain_said = |table, sources, dirs| {
		root = table.middlewares.keep_if(|each| each.dirs.is_empty())
		said = root.concat(Routes.chain_of(table, dirs)).map(
			|each|
				match Routes.defs_of(sources, each.file).middleware {
					Some(text) if !text.is_empty() and !text.ends_with("(") and !text.ends_with("{") => text
					_ => "routes/${each.file}"
				},
		)
		if (said.is_empty()) None else Some(Str.join_with(said, " → "))
	}

	## A directory's `+middleware.roc` with no page, endpoint or channel in its directory or below it
	## (a group emptied by a move): written as a module nothing runs, a warning each (`rocx build`
	## says it). `routes/+middleware.roc` runs around every request, the ones no route answers too.
	idle_middlewares : Table -> List(Problem)
	idle_middlewares = |table| {
		routed = table.pages.map(|entry| entry.file).concat(table.servers.map(|entry| entry.file)).concat(table.mounts.map(|mount| mount.file))
		table.middlewares
			.keep_if(
				|each| {
					under = each.file.drop_suffix("+middleware.roc")
					!under.is_empty() and !routed.any(|file| file.starts_with(under))
				},
			)
			.map(|each| Problem.warning(InApp("routes/${each.file}"), Whole, "guards nothing: no page, endpoint or channel is in its directory or below it, so nothing runs it (a group emptied by a move?). Delete it, or put the route files it is for under it"))
	}

	## What is wrong with where the app names middleware (D-103), a problem each: a `+middleware.roc`
	## that names none, and a page, an endpoint, a layout or the error page that names its own
	## (`middleware = …`): a directory's middleware is its `+middleware.roc`, which runs around every
	## route file in it and below it.
	middleware_problems : Table, List(Source) -> List(Problem)
	middleware_problems = |table, sources| {
		errors =
			match table.error {
				Some(error) => [error.file]
				None => []
			}
		unnamed =
			table.middlewares
				.keep_if(|each| !Routes.guards(sources, each.file))
				.map(|each| Problem.error(InApp("routes/${each.file}"), Whole, "defines no middleware: a directory's +middleware.roc says what runs around the pages, endpoints and channels in it and below it (`middleware = Middlewares.signed_in`)"))
		named =
			table.pages
				.map(|entry| entry.file)
				.concat(table.servers.map(|entry| entry.file))
				.concat(table.layouts.map(|layout| layout.file))
				.concat(errors)
				.keep_if(|file| Routes.guards(sources, file))
				.map(
					|file| {
						dir = file.split_on("/").drop_last(1)
						at = if (dir.is_empty()) "routes/+middleware.roc" else "routes/${Str.join_with(dir, "/")}/+middleware.roc"
						Problem.error(InApp("routes/${file}"), Whole, "names its own middleware, which a directory's +middleware.roc names now (D-103): move the line to ${at}, which runs around every route file in that directory and below it. A group, a directory in brackets (`(members)`), adds nothing to the path")
					},
				)
		unnamed.concat(named)
	}

	## Whether the file defines a channel.
	has_channel : List(Source), Str -> Bool
	has_channel = |sources, file|
		match Routes.defs_of(sources, file).channel {
			Some(_) => Bool.True
			None => Bool.False
		}

	## The hooks of the file's channel (none without one).
	hooks_of : List(Source), Str -> List(Str)
	hooks_of = |sources, file|
		match Routes.defs_of(sources, file).channel {
			Some(hooks) => hooks
			None => []
		}

	## The last line of a file's text, its trailing whitespace gone.
	last_line : Str -> Str
	last_line = |text| {
		trimmed = Text.trim_end(text)
		match trimmed.split_last("\n") {
			Ok(halves) => halves.after
			Err(_) => trimmed
		}
	}

	## Whether a route's `.roc` is one rocx wrote (beside its `.rocx`, or ending with the marker).
	written! : Str => Bool
	written! = |path|
		path.ends_with(".roc") and (Fs.exists!("${path}x") or Routes.last_line(Fs.read_or_empty!(path)).starts_with(Routes.marker))

	lower_or_digit : U8 -> Bool
	lower_or_digit = |b| Text.is_lower(b) or Text.is_digit(b)

	up : U8 -> U8
	up = |b| if (Text.is_lower(b)) b - 32 else b

	## `blog-post` → `BlogPost`, `getting_started` → `GettingStarted`, `feed.xml` → `FeedXml`.
	pascal : Str -> Str
	pascal = |word| {
		bytes = word.to_utf8()
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if $i == 0 and Routes.lower_or_digit(c) {
				$out = $out.append(Routes.up(c))
				$i = $i + 1
			} else if (c == '_' or c == '-' or c == '.') and $i + 1 < bytes.len() and Routes.lower_or_digit(Text.at(bytes, $i + 1)) {
				$out = $out.append(Routes.up(Text.at(bytes, $i + 1)))
				$i = $i + 2
			} else {
				$out = $out.append(c)
				$i = $i + 1
			}
		}
		Str.from_utf8_lossy($out)
	}

	## Whether a directory is a path's part: lower case (`blog`, `getting-started`, `feed.xml`: a dot
	## after the first character, for a file's name; `_verify`: an underscore before the first, for
	## a path another service names) or a param (`[slug]`).
	is_path_part : Str -> Bool
	is_path_part = |part| {
		bytes = part.to_utf8()
		n = bytes.len()
		if n >= 2 and Text.at(bytes, 0) == '_' and Routes.lower_or_digit(Text.at(bytes, 1)) {
			# The rest as any other part; the names made from it drop the underscore (`word_of`).
			Routes.is_path_part(part.drop_prefix("_"))
		} else if n >= 3 and Text.at(bytes, 0) == '[' and Text.at(bytes, n - 1) == ']' {
			inner = Text.slice(bytes, 1, n - 1)
			Text.is_lower(Text.at(inner, 0)) and inner.all(|b| Text.is_lower(b) or Text.is_digit(b) or b == '_')
		} else {
			# A dot only between two letters or digits (`feed.xml`), so the names made from it are Roc's.
			dotted = bytes.map_with_index(|b, i| { b, i }).keep_if(|each| each.b == '.').all(|each| each.i > 0 and each.i + 1 < n and Routes.lower_or_digit(Text.at(bytes, each.i - 1)) and Routes.lower_or_digit(Text.at(bytes, each.i + 1)))
			n > 0 and Routes.lower_or_digit(Text.at(bytes, 0)) and dotted and bytes.all(|b| Text.is_lower(b) or Text.is_digit(b) or b == '_' or b == '-' or b == '.')
		}
	}

	## Whether a directory is a group (D-103): a name in brackets (`(members)`, `(signed-in)`), lower
	## case, which adds nothing to the path; its `+middleware.roc` and `+layout.rocx` are for the
	## route files in it alone.
	is_group : Str -> Bool
	is_group = |part| {
		bytes = part.to_utf8()
		n = bytes.len()
		if n >= 3 and Text.at(bytes, 0) == '(' and Text.at(bytes, n - 1) == ')' {
			inner = Text.slice(bytes, 1, n - 1)
			Text.is_lower(Text.at(inner, 0)) and inner.all(|b| Text.is_lower(b) or Text.is_digit(b) or b == '-' or b == '_')
		} else {
			Bool.False
		}
	}

	## The parts of a route's path its names are made of: an endpoint's without a leading `api/`,
	## when more follows it (D-215), so routes/api/tasks/[id]/+server.roc is Api.get_tasks_id;
	## routes/api/+server.roc, and routes/x/api/y/, keep theirs.
	named_parts : Kind, List(Str) -> List(Str)
	named_parts = |kind, parts|
		if kind == Server and parts.len() > 1 and (parts.first() ?? "") == "api" {
			parts.drop_first(1)
		} else {
			parts
		}

	## A directory as a word of a route's names: a param's or a group's brackets, and a leading dot
	## or underscore, gone.
	word_of : Str -> Str
	word_of = |part| {
		grouped = if (Routes.is_group(part)) part.drop_prefix("(").drop_suffix(")") else part
		opened = if (grouped.starts_with("[")) grouped.drop_prefix("[") else grouped
		closed = if (opened.ends_with("]")) opened.drop_suffix("]") else opened
		if (closed.starts_with(".")) closed.drop_prefix(".") else if (closed.starts_with("_")) closed.drop_prefix("_") else closed
	}

	## A `.roc` route file's path as its `.rocx`.
	as_rocx : Str -> Str
	as_rocx = |path| if (path.ends_with(".roc")) path.drop_suffix(".roc").concat(".rocx") else path

	## The order routes are tried in: fewer params first, then more fixed parts, then by path.
	route_order : U64, U64, Str, U64, U64, Str -> [Before, Same, After]
	route_order = |a_params, a_parts, a_path, b_params, b_parts, b_path| {
		a_fixed = a_parts - a_params
		b_fixed = b_parts - b_params
		if a_params < b_params {
			Before
		} else if a_params > b_params {
			After
		} else if b_fixed < a_fixed {
			Before
		} else if b_fixed > a_fixed {
			After
		} else {
			Text.locale_order(a_path, b_path)
		}
	}

	## The layouts above some directories: those in one of them, or above them.
	above : List(Layout), List(Str) -> List(Layout)
	above = |layouts, dirs| layouts.keep_if(|layout| Routes.within(layout.dirs, dirs))

	## Every route file a table has, as JavaScript's `routedEntries` lists them: the pages, the
	## endpoints, the layouts, the error page and the directories' middleware.
	entries : Table -> List(Layout)
	entries = |table| {
		plain = |entry| { file: entry.file, kind: entry.kind, parts: entry.parts, dirs: entry.dirs, module_name: entry.module_name, name: entry.name }
		errors =
			match table.error {
				Some(error) => [plain(error)]
				None => []
			}
		table.pages.map(plain).concat(table.servers.map(plain)).concat(table.layouts).concat(errors).concat(table.middlewares).concat(table.mounts)
	}

	## Every route file a table has.
	routed_files : Table -> List(Str)
	routed_files = |table| {
		errors =
			match table.error {
				Some(error) => [error.file]
				None => []
			}
		table.pages.map(|entry| entry.file).concat(table.servers.map(|entry| entry.file)).concat(table.layouts.map(|layout| layout.file)).concat(errors).concat(table.middlewares.map(|each| each.file)).concat(table.mounts.map(|each| each.file))
	}

	## Every route file a table has, with its module.
	routed_modules : Table -> List({ file : Str, module_name : Str })
	routed_modules = |table| {
		pick = |entry| { file: entry.file, module_name: entry.module_name }
		errors =
			match table.error {
				Some(error) => [pick(error)]
				None => []
			}
		table.pages.map(pick).concat(table.servers.map(pick)).concat(table.layouts.map(|layout| { file: layout.file, module_name: layout.module_name })).concat(errors).concat(table.middlewares.map(|each| { file: each.file, module_name: each.module_name })).concat(table.mounts.map(|each| { file: each.file, module_name: each.module_name }))
	}

	# ---- finding the routes ----

	## The route files under `routes` (`+page.rocx`; `+server.roc`, plain Roc), their paths
	## relative to it, each directory's entries in order; none if it isn't a directory.
	find_route_files! : Str => List(Str)
	find_route_files! = |dir| if (Fs.is_dir!(dir)) Routes.walk_routes!(dir, "", []) else []

	walk_routes! : Str, Str, List(Str) => List(Str)
	walk_routes! = |dir, prefix, found| {
		var $found = found
		for entry in Fs.entries!(dir) {
			if !(entry.starts_with(".") and entry != Routes.well_known) {
				path = Fs.join([dir, entry])
				relative = if (prefix.is_empty()) entry else "${prefix}/${entry}"
				if Fs.is_dir!(path) {
					$found = Routes.walk_routes!(path, relative, $found)
				} else if Routes.is_route_file(entry) and !Routes.written!(path) {
					$found = $found.append(relative)
				}
			}
		}
		$found
	}

	## The routes, from their files' paths under `routes/`. `Problem` says what is wrong, at a file
	## under `routes/`.
	route_table : List(Str) -> Try(Table, [Problem(Problem)])
	route_table = |paths| {
		var $made = []
		for path in paths {
			pieces = path.split_on("/")
			dirs = pieces.drop_last(1)
			# A group (`(members)`) adds nothing to the path (D-103).
			parts = dirs.drop_if(Routes.is_group)
			kind =
				match Routes.route_kind(pieces.last() ?? "") {
					Ok(found) => found
					Err(NotRoute) => return Err(Problem(Problem.error(InApp("routes/${path}"), Whole, "not a route file: a route file is +page.rocx, +layout.rocx, +error.rocx, +server.roc, +middleware.roc or +mount.roc")))
				}
			if kind == Middleware and path.ends_with(".rocx") {
				return Err(Problem(Problem.error(InApp("routes/${path}"), Whole, "a directory's middleware is plain Roc: call it +middleware.roc")))
			}
			if kind == Mount and path.ends_with(".rocx") {
				return Err(Problem(Problem.error(InApp("routes/${path}"), Whole, "a mount is plain Roc: call it +mount.roc")))
			}
			match paths.find_first(|other| other != path and Routes.as_rocx(other) == path) {
				Ok(other) => return Err(Problem(Problem.error(InApp("routes/${path}"), Whole, "routes/${other} is the same route: keep one")))
				Err(_) => {}
			}
			match dirs.find_first(|part| !(Routes.is_path_part(part) or part == Routes.well_known or Routes.is_group(part))) {
				Ok(part) => return Err(Problem(Problem.error(InApp("routes/${path}"), Whole, "a directory is a path's part in lower case (`blog`, `getting-started`, `feed.xml`), a param (`[slug]`) or a group, which adds nothing to the path (`(members)`): not `${part}`")))
				Err(_) => {}
			}
			# A module is named after its file's directories, groups too, after `Route_` (D-246); Paths'
			# name, after its path.
			words = dirs.map(Routes.word_of)
			stem = if (words.is_empty()) "Root" else Str.join_with(words.map(Routes.pascal), "")
			# An endpoint's name in Api leaves out a leading api/ (D-215): routes/api/tasks/[id] is
			# Api.get_tasks_id. Only the first part, and only with more after it.
			path_words = Routes.named_parts(kind, parts).map(Routes.word_of)
			named = if (path_words.is_empty()) "root" else Str.join_with(path_words, "_").replace_each("-", "_").replace_each(".", "_")
			$made = $made.append({ file: path, kind, parts, dirs, module_name: "${Routes.route_prefix}${stem}${Routes.pascal(Routes.kind_name(kind))}", name: if (Routes.keywords.contains(named)) "${named}_" else named })
		}
		made = $made
		var $seen = []
		for entry in made {
			match $seen.find_first(|other| other.module_name == entry.module_name) {
				Ok(other) => return Err(Problem(Problem.error(InApp("routes/${entry.file}"), Whole, "it and routes/${other.file} would both be ${entry.module_name}: rename one of their directories")))
				Err(_) => {
					$seen = $seen.append(entry)
				}
			}
		}
		errors = made.keep_if(|entry| entry.kind == Error)
		match errors.find_first(|entry| !entry.dirs.is_empty()) {
			Ok(misplaced) => return Err(Problem(Problem.error(InApp("routes/${misplaced.file}"), Whole, "an error page is the app's, in routes/ itself, for now")))
			Err(_) => {}
		}
		layouts = made.keep_if(|entry| entry.kind == Layout)
		middlewares = made.keep_if(|entry| entry.kind == Middleware)
		mounts = made.keep_if(|entry| entry.kind == Mount)
		# A mount's folder is the tree's (D-167): nothing else of the app's is in it or below it, its
		# path has no params, and it isn't the app's own root.
		for mount in mounts {
			if mount.parts.is_empty() {
				return Err(Problem(Problem.error(InApp("routes/${mount.file}"), Whole, "a tree is mounted at a path of its own (`routes/admin/jobs/+mount.roc`), not at the app's root")))
			}
			match mount.parts.find_first(|part| part.starts_with("[")) {
				Ok(param) => return Err(Problem(Problem.error(InApp("routes/${mount.file}"), Whole, "a tree is mounted at a fixed path, for now: not under a param (`${param}`)")))
				Err(_) => {}
			}
			under = mount.file.drop_suffix("+mount.roc")
			match made.find_first(|other| other.file != mount.file and other.file.starts_with(under) and other.file != "${under}+middleware.roc") {
				Ok(other) => return Err(Problem(Problem.error(InApp("routes/${other.file}"), Whole, "routes/${mount.file} mounts a tree here, which answers every path under ${"/${Str.join_with(mount.parts, "/")}"}: move it out of the tree's folder")))
				Err(_) => {}
			}
			match mounts.find_first(|other| other.file != mount.file and Routes.within(other.parts, mount.parts)) {
				Ok(other) => return Err(Problem(Problem.error(InApp("routes/${mount.file}"), Whole, "routes/${other.file} mounts a tree above it, which answers every path under it: keep one")))
				Err(_) => {}
			}
		}
		routed = |entry| {
			params = entry.parts.map_with_index(|part, i| { part, i }).keep_if(|each| each.part.starts_with("[")).map(|each| { name: each.part.drop_prefix("[").drop_suffix("]"), at: each.i })
			{ file: entry.file, kind: entry.kind, parts: entry.parts, dirs: entry.dirs, module_name: entry.module_name, name: entry.name, path: "/${Str.join_with(entry.parts, "/")}", params, layouts: Routes.above(layouts, entry.dirs) }
		}
		unsorted_pages = made.keep_if(|entry| entry.kind == Page).map(routed)
		unsorted_servers = made.keep_if(|entry| entry.kind == Server).map(routed)
		# Two pages, or two +server files, at one path (in two groups): one answers it.
		for kind_of in [unsorted_pages, unsorted_servers] {
			var $at = []
			for entry in kind_of {
				match $at.find_first(|other| other.path == entry.path) {
					Ok(other) => return Err(Problem(Problem.error(InApp("routes/${entry.file}"), Whole, "it and routes/${other.file} both answer ${entry.path}: a group, a directory in brackets, adds nothing to the path, so keep one")))
					Err(_) => {
						$at = $at.append(entry)
					}
				}
			}
		}
		var $names = []
		for page in unsorted_pages {
			match $names.find_first(|other| other.name == page.name) {
				Ok(other) => return Err(Problem(Problem.error(InApp("routes/${page.file}"), Whole, "it and routes/${other.file} would both be Paths.${page.name}: rename one of their directories")))
				Err(_) => {
					$names = $names.append(page)
				}
			}
		}
		by_route = |a, b| Routes.route_order(a.params.len(), a.parts.len(), a.path, b.params.len(), b.parts.len(), b.path)
		pages = unsorted_pages.sort_with(by_route)
		servers = unsorted_servers.sort_with(by_route)
		# A path is a page or an endpoint, not both (D-172): a page's endpoints go under api/, at the
		# page's folders (groups left out).
		for page in pages {
			match servers.find_first(|server| server.path == page.path) {
				Ok(server) => {
					moved = Str.join_with(["api"].concat(server.dirs.drop_if(Routes.is_group)).map(|each| "${each}/"), "")
					return Err(Problem(Problem.error(InApp("routes/${server.file}"), Whole, "it and routes/${page.file} are an endpoint and a page at one path (${page.path}): a path is one or the other, and a page's endpoints go under api/: move the endpoint to routes/${moved}+server.roc")))
				}
				Err(_) => {}
			}
		}
		answered = pages.concat(servers).map(|entry| { path: entry.path, parts: entry.parts, params: entry.params, name: entry.name, page: if (entry.kind == Page) Some(entry) else None, server: if (entry.kind == Page) None else Some(entry) })
		error =
			match errors.first() {
				Ok(entry) => Some({ file: entry.file, kind: entry.kind, parts: entry.parts, dirs: entry.dirs, module_name: entry.module_name, name: entry.name, path: "", params: [], layouts: Routes.above(layouts, []) })
				Err(_) => None
			}
		Ok({ pages, servers, layouts, middlewares, error, paths: answered.sort_with(by_route), mounts, files: paths })
	}

	# ---- what a route file defines ----

	## Where the line after the one `pos` is on starts (after a `\n` or `\r`).
	next_line_start : List(U8), U64 -> Try(U64, [NoMore])
	next_line_start = |bytes, pos| {
		var $i = pos
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '\n' or c == '\r' {
				return Ok($i + 1)
			}
			$i = $i + 1
		}
		Err(NoMore)
	}

	## Whether some line starts with `name`, then whitespace (any, newlines too), then `=`:
	## JavaScript's `new RegExp(`^${name}\\s*=`, "m")`.
	defines : List(U8), Str -> Bool
	defines = |bytes, name| {
		want = name.to_utf8()
		var $start = 0
		var $more = Bool.True
		while $more {
			if Text.starts_with_at(bytes, want, $start) {
				after = Text.skip_space(bytes, $start + want.len())
				if after < bytes.len() and Text.at(bytes, after) == '=' {
					return Bool.True
				}
			}
			match Routes.next_line_start(bytes, $start) {
				Ok(next) => {
					$start = next
				}
				Err(_) => {
					$more = Bool.False
				}
			}
		}
		Bool.False
	}

	## What `middleware = …` says, as `/^middleware\s*=\s*(.+)$/m` finds it, trimmed.
	middleware_of : List(U8) -> [Some(Str), None]
	middleware_of = |bytes| {
		word = "middleware".to_utf8()
		ends_line = |c| c == '\n' or c == '\r'
		var $start = 0
		var $more = Bool.True
		while $more {
			if Text.starts_with_at(bytes, word, $start) {
				equals = Text.skip_space(bytes, $start + word.len())
				if equals < bytes.len() and Text.at(bytes, equals) == '=' {
					from = equals + 1
					spaced = Text.skip_space(bytes, from)
					# The value starts at the last place in the whitespace (or after it) that isn't a line's end.
					var $k = spaced
					var $found = spaced < bytes.len()
					while !$found and $k > from {
						$k = $k - 1
						if !ends_line(Text.at(bytes, $k)) {
							$found = Bool.True
						}
					}
					if $found {
						var $end = $k
						while $end < bytes.len() and !ends_line(Text.at(bytes, $end)) {
							$end = $end + 1
						}
						return Some(Text.trim(Text.cut(bytes, $k, $end)))
					}
				}
			}
			match Routes.next_line_start(bytes, $start) {
				Ok(next) => {
					$start = next
				}
				Err(_) => {
					$more = Bool.False
				}
			}
		}
		None
	}

	## A doc comment's line without its `##` (and one space after it).
	undoc : Str -> Str
	undoc = |line| {
		bytes = line.to_utf8()
		if (line.starts_with("##")) Text.rest(bytes, 2 + Text.space_at(bytes, 2)) else line
	}

	## The `##` lines right above line `end`, as one text, trimmed.
	comment_above : List(Str), U64 -> Str
	comment_above = |lines, end| {
		var $start = end
		while $start > 0 and (lines.get($start - 1) ?? "").starts_with("##") {
			$start = $start - 1
		}
		Text.trim(Str.join_with(lines.sublist({ start: $start, len: end - $start }).map(Routes.undoc), "\n"))
	}

	## Whether a line starts with `name`, then whitespace, then `:` or `=`.
	line_defines : Str, Str -> Bool
	line_defines = |line, name| {
		bytes = line.to_utf8()
		if line.starts_with(name) {
			after = Text.skip_space(bytes, name.to_utf8().len())
			c = Text.at(bytes, after)
			after < bytes.len() and (c == ':' or c == '=')
		} else {
			Bool.False
		}
	}

	## The definitions a route file has, among `view`, `view!`, `meta`, `middleware`, the methods and
	## a channel's, at the top of the file; what its middleware is, as written; and what each
	## method's comment says.
	definitions : Str -> Defs
	definitions = |source| {
		bytes = source.to_utf8()
		defined = |name| Routes.defines(bytes, name)
		methods = Routes.answerable.keep_if(|method| defined(Routes.handled_name(method)))
		lines = source.split_on("\n")
		# The file's first comment: a lone method's, when it has none of its own.
		first_comment =
			match lines.find_first_index(|line| line.starts_with("##")) {
				Ok(top) => {
					var $end = top
					while (lines.get($end) ?? "").starts_with("##") {
						$end = $end + 1
					}
					Routes.comment_above(lines, $end)
				}
				Err(_) => ""
			}
		docs = methods.fold(
			[],
			|so_far, method| {
				above_it =
					match lines.find_first_index(|line| Routes.line_defines(line, Routes.handled_name(method))) {
						Ok(at) => Routes.comment_above(lines, at)
						Err(_) => ""
					}
				doc = if (!above_it.is_empty()) above_it else if (methods.len() == 1) first_comment else ""
				if (doc.is_empty()) so_far else so_far.append({ key: method, value: doc })
			},
		)
		hooks = Routes.channel_hooks.keep_if(defined)
		channel = defined(Routes.handled_name(Channel))
		typed = methods.concat(if (channel) [Channel] else [])
		{
			view: if (defined("view!")) Some("view!") else if (defined("view")) Some("view") else None,
			meta: defined("meta"),
			methods,
			middleware: Routes.middleware_of(bytes),
			docs,
			respond: defined("respond!"),
			channel: if (channel) Some(hooks) else None,
			hooks: if (channel) [] else hooks,
			handlers: typed.map(|method| Routes.handler_of(lines, method)),
			imported: lines.map(Text.trim).keep_if(|line| line.starts_with("import ")),
			meta_fields: Routes.meta_fields(bytes),
			takes_meta: Routes.takes_meta(lines),
			bodies: Routes.answerable.keep_oks(|method| Routes.body_of(lines, method)),
			params: Routes.params_alias(lines),
		}
	}

	## A route file's `Params : { … }` at the start of a line (D-101), and the lines after it while a
	## brace is open: the record as written, and its line.
	params_alias : List(Str) -> [Some(ParamsAlias), None]
	params_alias = |lines|
		match lines.find_first_index(|line| line.starts_with("Params :") or line.starts_with("Params:")) {
			Err(_) => None
			Ok(at) => {
				first = Text.trim((lines.get(at) ?? "").drop_prefix("Params")).drop_prefix(":")
				var $taken = [first]
				var $depth = Routes.depth_of(first)
				var $next = at + 1
				while $depth > 0 and $next < lines.len() {
					line = lines.get($next) ?? ""
					$taken = $taken.append(Text.trim(line))
					$depth = $depth + Routes.depth_of(line)
					$next = $next + 1
				}
				Some({ text: Text.trim(Str.join_with($taken.keep_if(|part| !part.is_empty()), " ")), line: at + 1 })
			}
		}

	## What a route file's `<method>_body` says (`post_body = TaskForm.adding`, D-093): the rules
	## its method's body is read with, as written (what follows `=`, on its line or the indented
	## lines after it), and its line.
	body_of : List(Str), Handled -> Try(Body, [NoBody])
	body_of = |lines, method| {
		name = "${Routes.handled_name(method).drop_suffix("!")}_body"
		match lines.find_first_index(|line| Routes.line_defines(line, name) and !Routes.annotates(line, name)) {
			Ok(at) => {
				first = Text.trim(Text.trim((lines.get(at) ?? "").drop_prefix(name)).drop_prefix("="))
				var $taken = [first]
				var $next = at + 1
				while first.is_empty() and $next < lines.len() and ((lines.get($next) ?? "").starts_with("\t") or (lines.get($next) ?? "").starts_with(" ")) {
					$taken = $taken.append(Text.trim(lines.get($next) ?? ""))
					$next = $next + 1
				}
				Ok({ method, rules: Text.trim(Str.join_with($taken.keep_if(|part| !part.is_empty()), " ")), line: at + 1 })
			}
			Err(_) => Err(NoBody)
		}
	}

	## The rules a route file names for a method's body (D-093), as written, if it names any.
	rules_of : List(Source), Str, Handled -> [Some(Str), None]
	rules_of = |sources, file, method|
		match Routes.defs_of(sources, file).bodies.find_first(|body| body.method == method) {
			Ok(found) => Some(found.rules)
			Err(_) => None
		}

	## Whether rules are written as a value of another module's (`TaskForm.adding`): what Api,
	## which imports no route file, can name.
	qualified : Str -> Bool
	qualified = |rules| {
		parts = rules.split_on(".")
		first = parts.first() ?? ""
		parts.len() >= 2 and Text.is_upper(Text.at(first.to_utf8(), 0)) and parts.all(|part| Text.all_of(part, Text.is_word))
	}

	## The fields of the record a route file's `meta` is written as (`meta = { title: "…", toc: [] }`),
	## sorted; none when it is written otherwise (a call, `AppNotes.meta("tasks")`; a spread, `{ ..base }`).
	## Strings and comments are passed over, so a `,` or a `}` in one is no field's end.
	meta_fields : List(U8) -> [Some(List(Str)), None]
	meta_fields = |bytes| {
		var $start = 0
		var $more = Bool.True
		while $more {
			if Text.starts_with_at(bytes, "meta".to_utf8(), $start) {
				after = Text.skip_space(bytes, $start + 4)
				if Text.at(bytes, after) == '=' and Text.at(bytes, after + 1) != '=' and after < bytes.len() {
					opened = Text.skip_space(bytes, after + 1)
					return if (Text.at(bytes, opened) == '{' and opened < bytes.len()) Routes.record_fields(bytes, opened + 1) else None
				}
			}
			match Routes.next_line_start(bytes, $start) {
				Ok(next) => {
					$start = next
				}
				Err(_) => {
					$more = Bool.False
				}
			}
		}
		None
	}

	## The top-level fields of a record whose `{` is just before `from`, sorted, to its `}`; none for a
	## spread (`..`), or one never closed.
	record_fields : List(U8), U64 -> [Some(List(Str)), None]
	record_fields = |bytes, from| {
		var $fields = []
		var $depth = 0
		# Whether the next word at the top is a field's name: after the `{`, or a `,`.
		var $expecting = Bool.True
		var $i = from
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '"' {
				# A string, to its closing quote (an escaped one passed over).
				$i = $i + 1
				while $i < bytes.len() and Text.at(bytes, $i) != '"' {
					$i = if (Text.at(bytes, $i) == '\\') $i + 2 else $i + 1
				}
				$i = $i + 1
				$expecting = Bool.False
			} else if c == '#' {
				while $i < bytes.len() and Text.at(bytes, $i) != '\n' {
					$i = $i + 1
				}
			} else if c == '{' or c == '(' or c == '[' {
				$depth = $depth + 1
				$i = $i + 1
				$expecting = Bool.False
			} else if c == '}' or c == ')' or c == ']' {
				if $depth == 0 {
					return Some(Text.sorted($fields))
				}
				$depth = $depth - 1
				$i = $i + 1
			} else if c == ',' and $depth == 0 {
				$expecting = Bool.True
				$i = $i + 1
			} else if $expecting and $depth == 0 and c == '.' {
				return None
			} else if $expecting and $depth == 0 and (Text.is_lower(c) or c == '_') {
				end = Text.run_end(bytes, $i, Text.is_word)
				$fields = $fields.append(Text.cut(bytes, $i, end))
				$i = end
				$expecting = Bool.False
			} else {
				$i = $i + 1
			}
		}
		None
	}

	## Whether a route file's view takes `meta`: its pattern names it (`|{ meta, children, .. }|`), or
	## names the whole record (`|props|`).
	takes_meta : List(Str) -> Bool
	takes_meta = |lines|
		match lines.find_first(|line| Routes.line_defines(line, "view!") or Routes.line_defines(line, "view")) {
			Ok(line) =>
				match line.split_first("|") {
					Ok({ after, .. }) => {
						args = Text.trim(
							match after.split_first("|") {
								Ok(halves) => halves.before
								Err(_) => after
							},
						)
						if args.starts_with("{") {
							Routes.has_word(args, "meta")
						} else {
							!(args.starts_with("_") or args.is_empty())
						}
					}
					Err(_) => Bool.False
				}
			Err(_) => Bool.False
		}

	## A method's types, from its annotation in a route file's `lines`: `method : …`, at the start of
	## a line, and the lines after it that are indented.
	handler_of : List(Str), Handled -> Handler
	handler_of = |lines, method| {
		handler_name = Routes.handled_name(method)
		defined_at = lines.find_first_index(|line| Routes.line_defines(line, handler_name) and !Routes.annotates(line, handler_name)) ?? 0
		match lines.find_first_index(|line| Routes.annotates(line, handler_name)) {
			Err(_) => { method, line: defined_at + 1, types: Unannotated }
			Ok(at) => {
				first = Text.trim((lines.get(at) ?? "").drop_prefix(handler_name)).drop_prefix(":")
				# The lines after it while a bracket is open (`} => Try(…)` closes a record at the start
				# of its line), or while they are indented.
				var $taken = [first]
				var $depth = Routes.depth_of(first)
				var $next = at + 1
				var $going = Bool.True
				while $going and $next < lines.len() {
					line = lines.get($next) ?? ""
					if $depth > 0 or line.starts_with("\t") or line.starts_with(" ") {
						$taken = $taken.append(Text.trim(line))
						$depth = $depth + Routes.depth_of(line)
						$next = $next + 1
					} else {
						$going = Bool.False
					}
				}
				annotation = Text.trim(Str.join_with($taken.keep_if(|part| !part.is_empty()), " "))
				types =
					match Routes.signature(annotation) {
						Ok(found) => {
							own = Routes.types_defined(lines)
							named = Routes.type_names("${found.body} ${found.answer}").keep_if(|name| own.contains(name))
							if (named.is_empty()) Typed(found) else Defined(named)
						}
						Err(Unreadable(why)) => Unreadable(why)
					}
				{ method, line: defined_at + 1, types }
			}
		}
	}

	## The types a route file defines at its top level (`Thing : { name : Str }`, `Pair(a) : (a, a)`).
	types_defined : List(Str) -> List(Str)
	types_defined = |lines|
		lines.keep_oks(
			|line| {
				bytes = line.to_utf8()
				if bytes.is_empty() or !Text.is_upper(Text.at(bytes, 0)) {
					return Err(NotAType)
				}
				end = Text.run_end(bytes, 0, Text.is_word)
				after_args =
					if Text.at(bytes, end) == '(' {
						match Routes.closing_at(bytes, end) {
							Ok(close) => close + 1
							Err(Unclosed) => return Err(NotAType)
						}
					} else {
						end
					}
				if (Text.at(bytes, Text.skip_space(bytes, after_args)) == ':') Ok(Text.cut(bytes, 0, end)) else Err(NotAType)
			},
		)

	## How many more brackets a line opens than it closes (negative: closes more).
	depth_of : Str -> I64
	depth_of = |line|
		line.to_utf8().fold(
			0,
			|depth, c|
				if c == '{' or c == '(' or c == '[' {
					depth + 1
				} else if c == '}' or c == ')' or c == ']' {
					depth - 1
				} else {
					depth
				},
		)

	## Whether a line annotates `name`: `name`, then whitespace, then `:` (and not `:=`).
	annotates : Str, Str -> Bool
	annotates = |line, name| {
		bytes = line.to_utf8()
		if line.starts_with(name) {
			after = Text.skip_space(bytes, name.to_utf8().len())
			after < bytes.len() and Text.at(bytes, after) == ':' and Text.at(bytes, after + 1) != '='
		} else {
			Bool.False
		}
	}

	## Where the bracket that opens at `open` (`{`, `(` or `[`) closes, past the ones inside it.
	closing_at : List(U8), U64 -> Try(U64, [Unclosed])
	closing_at = |bytes, open| {
		var $depth = 0
		var $i = open
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '{' or c == '(' or c == '[' {
				$depth = $depth + 1
			} else if c == '}' or c == ')' or c == ']' {
				$depth = $depth - 1
				if $depth == 0 {
					return Ok($i)
				}
			}
			$i = $i + 1
		}
		Err(Unclosed)
	}

	## Text split at its commas outside brackets, each part trimmed; empty ones (a trailing comma's) gone.
	top_level_parts : Str -> List(Str)
	top_level_parts = |text| {
		bytes = text.to_utf8()
		var $parts = []
		var $depth = 0
		var $start = 0
		var $i = 0
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '{' or c == '(' or c == '[' {
				$depth = $depth + 1
			} else if (c == '}' or c == ')' or c == ']') and $depth > 0 {
				$depth = $depth - 1
			} else if c == ',' and $depth == 0 {
				$parts = $parts.append(Text.cut(bytes, $start, $i))
				$start = $i + 1
			}
			$i = $i + 1
		}
		$parts.append(Text.rest(bytes, $start)).map(Text.trim).keep_if(|part| !part.is_empty())
	}

	## A handler's types, from its annotation (what follows its `:`): `{ request : …, params : P,
	## context : …, body : B } => Try(A, …)` is `{ body: "B", answer: "A", params: "P" }` (`body` and
	## `params` are `""` when the record has none).
	signature : Str -> Try({ body : Str, answer : Str, params : Str }, [Unreadable(Str)])
	signature = |annotation| {
		shape = "its annotation should be a record of what it is given, then => and a Try of its answer: { request : Server.Request, params : …, context : …, body : … } => Try(…, Endpoint.Refusal)"
		bytes = annotation.to_utf8()
		if Text.at(bytes, 0) != '{' {
			return Err(Unreadable(shape))
		}
		close =
			match Routes.closing_at(bytes, 0) {
				Ok(at) => at
				Err(Unclosed) => return Err(Unreadable(shape))
			}
		fields = Routes.top_level_parts(Text.cut(bytes, 1, close))
		field_type = |name|
			match fields.find_first(|field| field.starts_with(name) and Text.trim(field.drop_prefix(name)).starts_with(":")) {
				Ok(field) => Text.trim(Text.trim(field.drop_prefix(name)).drop_prefix(":"))
				Err(_) => ""
			}
		body = field_type("body")
		params = field_type("params")
		arrow = Text.trim(Text.rest(bytes, close + 1))
		if !(arrow.starts_with("=>") or arrow.starts_with("->")) {
			return Err(Unreadable(shape))
		}
		answered = Text.trim(arrow.drop_prefix("=>").drop_prefix("->"))
		if !answered.starts_with("Try(") {
			return Err(Unreadable(shape))
		}
		answer_bytes = answered.to_utf8()
		ends =
			match Routes.closing_at(answer_bytes, 3) {
				Ok(at) => at
				Err(Unclosed) => return Err(Unreadable(shape))
			}
		if !Text.trim(Text.rest(answer_bytes, ends + 1)).is_empty() {
			return Err(Unreadable("its annotation has more after its Try(…) than rocx reads (a where clause?): ${shape}"))
		}
		parts = Routes.top_level_parts(Text.cut(answer_bytes, 4, ends))
		if parts.len() == 2 {
			Ok({ body, answer: parts.first() ?? "", params })
		} else {
			Err(Unreadable(shape))
		}
	}

	# ---- the names that could be tags ----

	## Every name in Roc code that could be a tag (`Red`, `BadRequest`): a capitalized word outside
	## comments and strings, but not a module's or a type's before a `.`; sorted.
	tag_names : List(Str) -> List(Str)
	tag_names = |codes| {
		var $names = []
		for code in codes {
			for line in code.split_on("\n") {
				trimmed = Text.trim_start(line)
				if !(trimmed.starts_with("\\\\") or trimmed.starts_with("import ")) {
					bytes = line.to_utf8()
					var $bare = []
					var $quoted = Bool.False
					var $i = 0
					var $going = Bool.True
					while $going and $i < bytes.len() {
						c = Text.at(bytes, $i)
						if $quoted {
							if c == '\\' {
								$i = $i + 1
							} else if c == '"' {
								$quoted = Bool.False
							}
						} else if c == '"' {
							$quoted = Bool.True
							$bare = $bare.append(' ')
						} else if c == '#' {
							$going = Bool.False
						} else {
							$bare = $bare.append(c)
						}
						$i = $i + 1
					}
					bare = $bare
					var $j = 0
					while $j < bare.len() {
						c = Text.at(bare, $j)
						if Text.is_upper(c) and ($j == 0 or !Text.is_word(Text.at(bare, $j - 1))) {
							end = Text.run_end(bare, $j + 1, Text.is_word)
							if Text.at(bare, end) != '.' or end >= bare.len() {
								found = Text.cut(bare, $j, end)
								if !$names.contains(found) {
									$names = $names.append(found)
								}
							}
							$j = end
						} else {
							$j = $j + 1
						}
					}
				}
			}
		}
		Text.sorted($names)
	}

	# ---- a route file's module ----

	## What `import …` names, if it names a module by path (`../Ui/Card`): `^import\s+((?:\.{1,2}\/)*
	## (?:[A-Za-z0-9_]+\/)*[A-Z][A-Za-z0-9]*)(.*)$`, with its backtracking.
	import_target : Str -> Try({ target : Str, rest : Str }, [NoMatch])
	import_target = |line| {
		bytes = line.to_utf8()
		if !line.starts_with("import") {
			return Err(NoMatch)
		}
		start = Text.skip_space(bytes, 6)
		if start == 6 {
			return Err(NoMatch)
		}
		# Where each repetition of `(\.{1,2}\/)` ends, then each of `([A-Za-z0-9_]+\/)`.
		var $dots = [start]
		var $p = start
		var $going = Bool.True
		while $going {
			if Text.starts_with_at(bytes, "../".to_utf8(), $p) {
				$p = $p + 3
				$dots = $dots.prepend($p)
			} else if Text.starts_with_at(bytes, "./".to_utf8(), $p) {
				$p = $p + 2
				$dots = $dots.prepend($p)
			} else {
				$going = Bool.False
			}
		}
		for dot_end in $dots {
			var $dirs = [dot_end]
			var $q = dot_end
			var $more = Bool.True
			while $more {
				word_end = Text.run_end(bytes, $q, Text.is_word)
				if word_end > $q and Text.at(bytes, word_end) == '/' {
					$q = word_end + 1
					$dirs = $dirs.prepend($q)
				} else {
					$more = Bool.False
				}
			}
			for dir_end in $dirs {
				if Text.is_upper(Text.at(bytes, dir_end)) {
					name_end = Text.run_end(bytes, dir_end + 1, Text.is_alnum)
					return Ok({ target: Text.cut(bytes, start, name_end), rest: Text.rest(bytes, name_end) })
				}
			}
		}
		Err(NoMatch)
	}

	## `code` with its last line, the marker's (and the blank lines before it), gone:
	## `.replace(/\n*# rocx: generated from[^\n]*\n?$/, "")`.
	without_marker : Str -> Str
	without_marker = |code| {
		bytes = code.to_utf8()
		body_end = if (code.ends_with("\n")) bytes.len() - 1 else bytes.len()
		last_start = Text.line_start(bytes, body_end)
		last = Text.slice(bytes, last_start, body_end)
		match Text.index_of(last, Routes.marker.to_utf8(), 0) {
			Ok(k) => {
				var $start = last_start + k
				if k == 0 {
					while $start > 0 and Text.at(bytes, $start - 1) == '\n' {
						$start = $start - 1
					}
				}
				Text.cut(bytes, 0, $start)
			}
			Err(_) => code
		}
	}

	## Text without the newlines at its end.
	without_trailing_newlines : Str -> Str
	without_trailing_newlines = |text| {
		bytes = text.to_utf8()
		var $end = bytes.len()
		while $end > 0 and Text.at(bytes, $end - 1) == '\n' {
			$end = $end - 1
		}
		Text.cut(bytes, 0, $end)
	}

	## A route file's Roc (what rocx wrote for it), as the module `name` at `generated`: its
	## relative imports made relative to there, the module's line on the blank line after them (at
	## the start of the first definition's line, when there is none), and a `}` after the rest. Its
	## paths are absolute (else taken from `/`).
	route_module : Str, { name : Str, source : Str, generated : Str } -> Try(Str, [Problem(Problem)])
	route_module = |code, place| Routes.route_module_in("/", code, place)

	## `route_module`, with relative paths taken from `cwd`.
	route_module_in : Str, Str, { name : Str, source : Str, generated : Str } -> Try(Str, [Problem(Problem)])
	route_module_in = |cwd, code, place| Routes.route_module_with(cwd, code, place, Bool.True)

	## `route_module` for a mounted tree's file (D-167), whose imports are written already as the
	## generated module has them (`tree_imports`), so none is moved from its source's folder.
	tree_route_module : Str, { name : Str, source : Str, generated : Str } -> Try(Str, [Problem(Problem)])
	tree_route_module = |code, place| Routes.route_module_with("/", code, place, Bool.False)

	## `route_module_in`, its relative imports made relative to the module's place (`moving`) or kept.
	route_module_with : Str, Str, { name : Str, source : Str, generated : Str }, Bool -> Try(Str, [Problem(Problem)])
	route_module_with = |cwd, code, place, moving| {
		source = place.source
		generated = Fs.resolve(cwd, [place.generated])
		var $lines = Routes.without_marker(code).split_on("\n")
		var $blank = 0
		var $has_blank = Bool.False
		var $i = 0
		var $scanning = Bool.True
		while $scanning and $i < $lines.len() {
			line = Text.trim($lines.get($i) ?? "")
			if line.starts_with("import ") {
				match Routes.import_target(line) {
					Ok(imported) =>
						if moving and !Routes.package_name(imported.target) {
							moved = Fs.relative(Fs.dirname(generated), Fs.resolve(cwd, [Fs.dirname(source), imported.target]))
							$lines = $lines.set($i, "import ${moved}${imported.rest}") ?? $lines
						}
					Err(_) => {}
				}
				$has_blank = Bool.False
			} else if line.is_empty() {
				if !$has_blank {
					$blank = $i
					$has_blank = Bool.True
				}
			} else if !line.starts_with("#") {
				$scanning = Bool.False
			}
			if $scanning {
				$i = $i + 1
			}
		}
		# No blank line after the imports (or none at all): the module's line goes at the start of the
		# first definition's, so line N is still line N. A file of imports alone has nothing to open.
		if !$has_blank and $i >= $lines.len() {
			return Err(Problem(Problem.error(Path(source), Whole, "a route file defines its view, meta or methods after its imports")))
		}
		inline = !$has_blank
		blank = if (inline) $i else $blank
		# Where the definitions start: the line after the blank one, or the first definition's.
		body_from = if (inline) blank else blank + 1
		lines = $lines
		line_at = |i| lines.get(i) ?? ""
		own = |i| Routes.is_component_line(line_at(i))
		top_level = |i| {
			bytes = line_at(i).to_utf8()
			c = Text.at(bytes, 0)
			!bytes.is_empty() and Text.space_at(bytes, 0) == 0 and c != '#' and c != '}' and c != ')' and c != ']'
		}
		var $first = 0
		var $has_first = Bool.False
		var $last = 0
		var $owned = []
		var $k = body_from
		while $k < lines.len() {
			if own($k) {
				$owned = $owned.append($k)
			} else if top_level($k) {
				if !$has_first {
					$first = $k
					$has_first = Bool.True
				} else {
					first_now = $first
					k_now = $k
					match $owned.find_first(|at| at > first_now and at < k_now) {
						Ok(between) => {
							named = Routes.first_word(line_at(between))
							return Err(Problem(Problem.error(Path(source), Line(k_now + 1), "put the file's own components (${named}) before its definitions or after them, not between: the page's module is the lines between them")))
						}
						Err(_) => {}
					}
				}
				$last = $k
			}
			$k = $k + 1
		}
		owned0 = $owned
		first = $first
		last = $last
		# The file's own definitions (the page module's), which its components see: each component's
		# line names those it uses as its own (`Asked := [].{ answered = HostCodePage.answered`), so
		# line N here is still line N there.
		var $page_names = []
		var $p = first
		while $has_first and $p <= last {
			if top_level($p) and !own($p) {
				match Routes.defined_name(line_at($p)) {
					Some(name) => {
						if !$page_names.contains(name) {
							$page_names = $page_names.append(name)
						}
					}
					None => {}
				}
			}
			$p = $p + 1
		}
		page_names = $page_names
		var $aliased = lines
		if !page_names.is_empty() {
			for at in owned0 {
				# The component's lines: to its closing `}`, or to what comes next at the top level.
				var $end = at + 1
				var $closed = Bool.False
				while !$closed and $end < lines.len() and !own($end) and !top_level($end) {
					if line_at($end).starts_with("}") {
						$closed = Bool.True
					}
					$end = $end + 1
				}
				body = Str.join_with(lines.sublist({ start: at, len: $end - at }), "\n")
				$aliased = $aliased.set(at, Routes.with_aliases(line_at(at), body, page_names, place.name)) ?? $aliased
			}
		}
		aliased = $aliased
		owned = owned0
		from = Fs.relative(Fs.dirname(generated), Fs.resolve(cwd, [source]))
		ending = "${Routes.marker} ${from}: edit that file, not this one. Line N here is line N there.\n"
		opening_line = "${place.name} := [].{"
		# The module's line on the line `at`: alone on a blank one, or before a definition on its own.
		open_at = |at, before|
			if before {
				aliased.set(at, "${opening_line} ${line_at(at)}") ?? aliased
			} else {
				aliased.set(at, opening_line) ?? aliased
			}
		if owned.is_empty() {
			done = open_at(blank, inline)
			return Ok("${Routes.without_trailing_newlines(Str.join_with(done, "\n"))}\n}\n\n${ending}")
		}
		if !$has_first {
			return Err(Problem(Problem.error(Path(source), Whole, "a route file defines its view, meta or methods, beside its own components")))
		}
		comment_start = |at| {
			var $at = at
			while $at > 0 and line_at($at - 1).starts_with("#") {
				$at = $at - 1
			}
			$at
		}
		var $opening = blank
		var $opening_inline = inline
		if owned.any(|at| at < first) {
			# On the blank line after the components, or else at the start of the first definition's.
			var $found = Bool.False
			var $j = comment_start(first)
			while !$found and $j > body_from {
				$j = $j - 1
				if Text.trim(line_at($j)).is_empty() {
					$opening = $j
					$found = Bool.True
				}
			}
			opening_now = $opening
			if !$found or owned.any(|at| at > opening_now and at < first) {
				$opening = first
				$opening_inline = Bool.True
			} else {
				$opening_inline = Bool.False
			}
		}
		opened = open_at($opening, $opening_inline)
		after = owned.keep_if(|at| at > last).sort_with(|a, b| if (a < b) Before else if (a > b) After else Same)
		match after.first() {
			Err(_) => Ok("${Routes.without_trailing_newlines(Str.join_with(opened, "\n"))}\n}\n\n${ending}")
			Ok(next) => {
				start = comment_start(next)
				var $closing = 0
				var $closes = Bool.False
				var $j = start
				while !$closes and $j > last + 1 {
					$j = $j - 1
					if Text.trim(opened.get($j) ?? "").is_empty() {
						$closing = $j
						$closes = Bool.True
					}
				}
				closed =
					if $closes {
						opened.set($closing, "}") ?? opened
					} else {
						opened.set(start, "} ${opened.get(start) ?? ""}") ?? opened
					}
				Ok("${Routes.without_trailing_newlines(Str.join_with(closed, "\n"))}\n\n${ending}")
			}
		}
	}

	## Whether an import's target names a package's module (`pf.`): `^[a-z_][a-z0-9_]*\.`.
	package_name : Str -> Bool
	package_name = |target| {
		bytes = target.to_utf8()
		c = Text.at(bytes, 0)
		if Text.is_lower(c) or c == '_' {
			end = Text.run_end(bytes, 1, |b| Text.is_lower(b) or Text.is_digit(b) or b == '_')
			Text.at(bytes, end) == '.' and end < bytes.len()
		} else {
			Bool.False
		}
	}

	## Whether a line defines a type of the file's own (`Board := [].{`, `Pair(a) :=`).
	is_component_line : Str -> Bool
	is_component_line = |line| {
		bytes = line.to_utf8()
		if !Text.is_upper(Text.at(bytes, 0)) {
			return Bool.False
		}
		name_end = Text.run_end(bytes, 1, Text.is_word)
		after_args =
			if Text.at(bytes, name_end) == '(' {
				match Text.index_of_byte(bytes, ')', name_end) {
					Ok(close) =>
						if (Text.slice(bytes, name_end, close).contains('\n')) name_end else close + 1
					Err(_) => name_end
				}
			} else {
				name_end
			}
		at = Text.run_end(bytes, after_args, |b| b == ' ' or b == '\t')
		Text.starts_with_at(bytes, ":=".to_utf8(), at)
	}

	## The name a line defines or annotates, from its start (`helper = …`, `beat! : …`):
	## `^[a-z_][A-Za-z0-9_]*!?\s*(=|:)`, not `==` or `=>`.
	defined_name : Str -> [Some(Str), None]
	defined_name = |line| {
		bytes = line.to_utf8()
		c = Text.at(bytes, 0)
		if !(Text.is_lower(c) or c == '_') {
			return None
		}
		word_end = Text.run_end(bytes, 1, Text.is_word)
		end = if (Text.at(bytes, word_end) == '!') word_end + 1 else word_end
		after = Text.run_end(bytes, end, |b| b == ' ' or b == '\t')
		d = Text.at(bytes, after)
		next = Text.at(bytes, after + 1)
		if d == ':' or (d == '=' and next != '=' and next != '>') {
			Some(Text.cut(bytes, 0, end))
		} else {
			None
		}
	}

	## A component's line (`Asked := [].{`) with the file's definitions its lines use (`body`, the
	## line first) named as its own, after its `.{`: ` answered = HostCodePage.answered`. Not those it
	## binds itself, as a definition, a lambda's parameter, a `for`'s or a match arm's pattern: the
	## file's name would be one Roc says is defined twice.
	with_aliases : Str, Str, List(Str), Str -> Str
	with_aliases = |line, body, page_names, module_name| {
		bytes = line.to_utf8()
		code = Transpile.code_only(bytes)
		match Text.index_of(code, ":=".to_utf8(), 0) {
			Err(_) => line
			Ok(declared) =>
				match Text.index_of(code, ".{".to_utf8(), declared) {
					Err(_) => line
					Ok(opens) => {
						names = Routes.names_in(Transpile.code_only(body.to_utf8()))
						wanted = page_names.keep_if(|name| names.used.contains(name) and !names.bound.contains(name))
						if wanted.is_empty() {
							line
						} else {
							aliases = Str.join_with(wanted.map(|name| " ${name} = ${module_name}.${name}"), "")
							"${Text.cut(bytes, 0, opens + 2)}${aliases}${Text.rest(bytes, opens + 2)}"
						}
					}
				}
		}
	}

	## The lower-case names in some code (Transpile.code_only's), a line at a time: those it binds
	## (before a definition's `=`, a lambda's parameters between its bars, after `for`, before a match
	## arm's `=>`) and those it uses (any other, but a field's or a module's member after a `.`, and a
	## record's field or an annotation's name before a `:`).
	names_in : List(U8) -> { used : List(Str), bound : List(Str) }
	names_in = |code| {
		var $used = []
		var $bound = []
		for text in Str.from_utf8_lossy(code).split_on("\n") {
			line = text.to_utf8()
			# Where the line's definition's `=` is (not `==`, `!=`, `<=`, `>=`, `:=` or `=>`), and its
			# arm's `=>`: 0 when it has none.
			var $eq = 0
			var $arrow = 0
			var $k = 0
			while $k < line.len() {
				if Text.at(line, $k) == '=' {
					before = if ($k == 0) ' ' else Text.at(line, $k - 1)
					after = Text.at(line, $k + 1)
					if after == '>' {
						if $arrow == 0 {
							$arrow = $k
						}
					} else if $eq == 0 and after != '=' and before != '=' and before != '!' and before != '<' and before != '>' and before != ':' {
						$eq = $k
					}
				}
				$k = $k + 1
			}
			eq = $eq
			arrow = $arrow
			var $bars = 0
			var $i = 0
			while $i < line.len() {
				c = Text.at(line, $i)
				previous = if ($i == 0) ' ' else Text.at(line, $i - 1)
				if c == '|' {
					$bars = $bars + 1
					$i = $i + 1
				} else if (Text.is_lower(c) or c == '_') and !Text.is_word(previous) and previous != '.' and previous != '$' {
					word_end = Text.run_end(line, $i + 1, Text.is_word)
					end = if (Text.at(line, word_end) == '!') word_end + 1 else word_end
					name = Text.cut(line, $i, end)
					var $back = $i
					while $back > 0 and Text.at(line, $back - 1) == ' ' {
						$back = $back - 1
					}
					after_for = $back >= 3 and Text.cut(line, $back - 3, $back) == "for" and ($back == 3 or !Text.is_word(Text.at(line, $back - 4)))
					binds = $i < eq or $i < arrow or $bars % 2 == 1 or after_for
					next = Text.at(line, Text.run_end(line, end, |b| b == ' ' or b == '\t'))
					if binds {
						if !$bound.contains(name) {
							$bound = $bound.append(name)
						}
					} else if next != ':' and !$used.contains(name) {
						$used = $used.append(name)
					}
					$i = end
				} else if Text.is_word(c) {
					$i = Text.run_end(line, $i + 1, Text.is_word)
				} else {
					$i = $i + 1
				}
			}
		}
		{ used: $used, bound: $bound }
	}

	## A line's first word: up to a space, a tab, `(` or `:`.
	first_word : Str -> Str
	first_word = |line| {
		bytes = line.to_utf8()
		Text.cut(bytes, 0, Text.run_end(bytes, 0, |b| b != ' ' and b != '\t' and b != '(' and b != ':'))
	}

	# ---- what the routes are written as ----

	## An endpoint's name in Api: its method and its path's, a leading api/ left out (`post_blog`,
	## `get_blog_slug` for routes/api/blog/[slug]/, D-215).
	api_name : Handled, Str -> Str
	api_name = |method, name| "${Routes.handled_name(method).drop_suffix("!")}_${name}"

	## The Api names an app's endpoints had before D-215, which kept a leading api/ in them
	## (`get_api_tasks_id`), each with its name now (`get_tasks_id`): for `rocx check`'s message
	## and `rocx check --fix` (`Retired`). An old name that is an endpoint's now isn't one.
	renamed_api : Table, List(Source) -> List({ old : Str, new : Str })
	renamed_api = |table, sources| {
		now = table.servers.join_map(|server| Routes.contracted(sources, server).map(|method| Routes.api_name(method, server.name)))
		table.servers
			.keep_if(|server| Routes.named_parts(Server, server.parts) != server.parts)
			.join_map(
				|server| {
					# A keyword's name has an underscore after it (`if_`); `api_if` needs none.
					bare = if (Routes.keywords.contains(server.name.drop_suffix("_"))) server.name.drop_suffix("_") else server.name
					Routes.contracted(sources, server).map(|method| { old: Routes.api_name(method, "api_${bare}"), new: Routes.api_name(method, server.name) })
				},
			)
			.keep_if(|each| !now.contains(each.old))
	}

	## The URL of a path, its params put in, as a Roc string literal.
	url_of : List(Str) -> Str
	url_of = |parts| Text.json_string("/${Str.join_with(parts.map(|part| if (part.starts_with("[")) "\${Server.encode_segment(params.${part.drop_prefix("[").drop_suffix("]")})}" else part), "/")}")

	## A path as OpenAPI writes it, its params in braces (`/blog/{slug}`).
	open_api_path : List(Str) -> Str
	open_api_path = |parts| "/${Str.join_with(parts.map(|part| if (part.starts_with("[")) "{${part.drop_prefix("[").drop_suffix("]")}}" else part), "/")}"

	## What a path's segments are checked against, as Roc.
	matched_by : List(Str), List(Param) -> Str
	matched_by = |parts, params|
		if params.is_empty() {
			"segments == [${Str.join_with(parts.map(Text.json_string), ", ")}]"
		} else {
			fixed = parts.map_with_index(|part, i| { part, i }).keep_if(|each| !each.part.starts_with("[")).map(|each| "segments.get(${each.i.to_str()}) == Ok(${Text.json_string(each.part)})")
			Str.join_with(["segments.len() == ${parts.len().to_str()}"].concat(fixed), " and ")
		}

	## A path's params, read from its segments, as Roc.
	params_of : List(Param) -> Str
	params_of = |params| if (params.is_empty()) "{}" else "{ ${Str.join_with(params.map(|param| "${param.name}: segments.get(${param.at.to_str()}) ?? \"\""), ", ")} }"

	# ---- typed path params (D-092) ----

	## The types a path param may have besides a union of tags (D-092): what `FormBody` reads from a
	## part's text, and what every module rocx writes (Api, Paths, Root, Routes) can name.
	param_type_names : List(Str)
	param_type_names = ["Str", "Bool", "U8", "U16", "U32", "U64", "U128", "I8", "I16", "I32", "I64", "I128", "Dec", "F32", "F64"]

	## A type as written, without its spaces, to compare two.
	squeezed : Str -> Str
	squeezed = |type| Str.join_with(Str.join_with(type.split_on(" "), "").split_on("\t"), "")

	## Whether a param's type is one a path's part reads as: a name of `param_type_names`, or a union
	## of tags with no payload, written out (`[Low, High]`).
	param_type_ok : Str -> Bool
	param_type_ok = |type| {
		bare = Routes.squeezed(type)
		if Routes.param_type_names.contains(bare) {
			Bool.True
		} else if bare.starts_with("[") and bare.ends_with("]") {
			tags = bare.drop_prefix("[").drop_suffix("]").split_on(",")
			tags.all(|tag| Text.is_upper(Text.at(tag.to_utf8(), 0)) and Text.all_of(tag, Text.is_word))
		} else {
			Bool.False
		}
	}

	## The fields of a record's type as written (`{ id : I64, slug : Str }`): each one's name and
	## type.
	record_types : Str -> List({ name : Str, type : Str })
	record_types = |text|
		Routes.top_level_parts(Text.trim(text).drop_prefix("{").drop_suffix("}")).keep_oks(
			|part|
				match part.split_first(":") {
					Ok({ before, after }) => Ok({ name: Text.trim(before), type: Text.trim(after) })
					Err(_) => Err(NoType)
				},
		)

	## Where each handler's annotation gives a path param a type (`params : { id : I64 }`): the
	## directory the param is its part of (`monitors/[id]`), its name, its type, and the route file,
	## method (`get!`, or a page's `Params`) and line that say so.
	param_uses : Table, List(Source) -> List({ dir : Str, name : Str, type : Str, file : Str, method : Str, line : U64 })
	param_uses = |table, sources| {
		# A page's own `Params : { … }` (D-101), for a page whose endpoints are elsewhere.
		pages = table.pages.join_map(
			|page|
				match Routes.defs_of(sources, page.file).params {
					Some(alias) => {
						given = Routes.record_types(alias.text)
						page.params.keep_oks(
							|param|
								match given.find_first(|field| field.name == param.name) {
									Ok(field) => Ok({ dir: Str.join_with(page.parts.take_first(param.at + 1), "/"), name: param.name, type: field.type, file: page.file, method: "Params", line: alias.line })
									Err(_) => Err(NotGiven)
								},
						)
					}
					None => []
				},
		)
		handlers = table.servers.join_map(
			|server|
				Routes.contracted(sources, server).join_map(
					|method|
						match Routes.handler_in(sources, server.file, method) {
							Some(handler) =>
								match handler.types {
									Typed(types) if !types.params.is_empty() => {
										given = Routes.record_types(types.params)
										server.params.keep_oks(
											|param|
												match given.find_first(|field| field.name == param.name) {
													Ok(field) => Ok({ dir: Str.join_with(server.parts.take_first(param.at + 1), "/"), name: param.name, type: field.type, file: server.file, method: Routes.handled_name(method), line: handler.line })
													Err(_) => Err(NotGiven)
												},
										)
									}
									_ => []
								}
							None => []
						},
				),
		)
		handlers.concat(pages)
	}

	## Each path param that has a type other than `Str` (D-092), by its directory: the first type a
	## handler's annotation gives it, or a page's `Params` (D-101). (`param_problems` says when they don't agree.)
	param_types : Table, List(Source) -> List({ dir : Str, name : Str, type : Str })
	param_types = |table, sources|
		Routes.param_uses(table, sources).fold(
			[],
			|found, each|
				if Routes.squeezed(each.type) == "Str" or found.any(|before| before.dir == each.dir and before.name == each.name) {
					found
				} else {
					found.append({ dir: each.dir, name: each.name, type: each.type })
				},
		)

	## What is wrong with the types handlers give path params, a problem each: a param given two types
	## (a path's param has one wherever it is read: its directory's pages, layouts and endpoints), or
	## a type a path's part isn't read as.
	param_problems : Table, List(Source) -> List(Problem)
	param_problems = |table, sources| {
		uses = Routes.param_uses(table, sources)
		unread = uses.keep_if(|each| !Routes.param_type_ok(each.type)).map(
			|each| Problem.error(InApp("routes/${each.file}"), Line(each.line), "${each.method} gives the param ${each.name} the type ${each.type}: a path's param is Str, a number (U64, I64, Dec…), Bool, or a union of tags written out ([Low, High]), which every module rocx writes can name (D-092)"),
		)
		var $problems = unread
		var $seen = []
		for each in uses {
			match $seen.find_first(|before| before.dir == each.dir and before.name == each.name and Routes.squeezed(before.type) != Routes.squeezed(each.type)) {
				Ok(before) => {
					problem = Problem.error(InApp("routes/${each.file}"), Line(each.line), "${each.method} gives the param ${each.name} the type ${each.type}, and routes/${before.file}'s ${before.method} gives it ${before.type}: a path's param has one type wherever it is read (D-092)")
					if !$problems.contains(problem) {
						$problems = $problems.append(problem)
					}
				}
				Err(_) => {
					$seen = $seen.append(each)
				}
			}
		}
		$problems
	}

	## A route's params with their types (D-092): each one's type is what `param_types` has for its
	## directory, or `Str`.
	typed_params : List({ dir : Str, name : Str, type : Str }), List(Str), List(Param) -> List(TypedParam)
	typed_params = |types, parts, params|
		params.map(
			|param| {
				dir = Str.join_with(parts.take_first(param.at + 1), "/")
				type =
					match types.find_first(|each| each.dir == dir and each.name == param.name) {
						Ok(found) => found.type
						Err(_) => "Str"
					}
				{ name: param.name, at: param.at, type }
			},
		)

	## Whether any of a route's params has a type other than `Str`: one read from its part.
	is_typed : List(TypedParam) -> Bool
	is_typed = |params| params.any(|param| Routes.squeezed(param.type) != "Str")

	## The record of a route's params, as a type: `{ board : Str, card : I64 }`, or `{}`.
	typed_params_type : List(TypedParam) -> Str
	typed_params_type = |params| if (params.is_empty()) "{}" else "{ ${Str.join_with(params.map(|param| "${param.name} : ${param.type}"), ", ")} }"

	## Lines that read a route's typed params from its segments (`Endpoint.read_params`: as a form's
	## fields are read, by their types), then
	## `ok`, given them as `params` (`_params`, when it doesn't use them), or `missing` when a part
	## doesn't read as its type: then the route doesn't match. `indent`: the lines' tabs.
	params_read : List(TypedParam), Str, Bool, Str, Str -> Str
	params_read = |params, indent, uses, ok, missing| {
		fields = Str.join_with(params.map(|param| "{ name: ${Text.json_string(param.name)}, value: segments.get(${param.at.to_str()}) ?? \"\" }"), ", ")
		Str.join_with(
			[
				"read : Try(${Routes.typed_params_type(params)}, Str)",
				"${indent}read = Endpoint.read_params([${fields}])",
				"${indent}match read {",
				"${indent}\tOk(${if (uses) "params" else "_params"}) => {",
				"${indent}\t\t${ok}",
				"${indent}\t}",
				"${indent}\tErr(_) => ${missing}",
				"${indent}}",
			],
			"\n",
		)
	}

	## The URL of a path with typed params, its params put in, as a Roc string literal: a `Str` param
	## encoded (`Server.encode_segment`), any other written as its part reads (`Server.encode_param`).
	typed_url_of : List(Str), List(TypedParam) -> Str
	typed_url_of = |parts, params| {
		put = |part| {
			name = part.drop_prefix("[").drop_suffix("]")
			typed = params.any(|param| param.name == name and Routes.squeezed(param.type) != "Str")
			"\${Server.${if (typed) "encode_param" else "encode_segment"}(params.${name})}"
		}
		Text.json_string("/${Str.join_with(parts.map(|part| if (part.starts_with("[")) put(part) else part), "/")}")
	}

	## A value of a param's type, which nothing reads: what Api's OpenAPI document names an endpoint
	## with (its params are only its URL's).
	param_sample : Str -> Str
	param_sample = |type| {
		bare = Routes.squeezed(type)
		if bare == "Str" {
			"\"\""
		} else if bare == "Bool" {
			"Bool.False"
		} else if bare.starts_with("[") {
			bare.drop_prefix("[").drop_suffix("]").split_on(",").first() ?? "\"\""
		} else {
			"0"
		}
	}

	## Whether the app has pages (a page, or its error page).
	has_pages : Table -> Bool
	has_pages = |table|
		!table.pages.is_empty()
			or (
				match table.error {
					Some(_) => Bool.True
					None => Bool.False
				}
			)

	## What is wrong with an app's route files' views, a problem each.
	view_problems : Table, List(Source) -> List(Problem)
	view_problems = |table, sources| {
		errors =
			match table.error {
				Some(error) => [{ file: error.file, kind: error.kind }]
				None => []
			}
		checked = table.pages.map(|entry| { file: entry.file, kind: entry.kind }).concat(table.layouts.map(|layout| { file: layout.file, kind: layout.kind })).concat(errors)
		checked
			.keep_if(|entry| Routes.defs_of(sources, entry.file).view != Some("view!"))
			.map(
				|entry| {
					takes = if (entry.kind == Page) "view! = |{ params }| …" else if (entry.kind == Layout) "view! = |{ meta, children, params }| …" else "view! = |{ status, problem }| …"
					what = if (entry.kind == Error) "an error page" else "a ${Routes.kind_name(entry.kind)}"
					Problem.error(InApp("routes/${entry.file}"), Whole, "${what} is a component, which defines view!: `${takes}`")
				},
			)
	}

	## Whether `word` is in `text` as a word of its own (`\bword\b`).
	has_word : Str, Str -> Bool
	has_word = |text, word| {
		bytes = text.to_utf8()
		want = word.to_utf8()
		var $from = 0
		var $more = Bool.True
		while $more {
			match Text.index_of(bytes, want, $from) {
				Ok(at) => {
					before = at == 0 or !Text.is_word(Text.at(bytes, at - 1))
					end = at + want.len()
					after = end >= bytes.len() or !Text.is_word(Text.at(bytes, end))
					if before and after {
						return Bool.True
					}
					$from = at + 1
				}
				Err(_) => {
					$more = Bool.False
				}
			}
		}
		Bool.False
	}

	## `Routes.pattern`'s lines.
	pattern_body : Table, Bool -> List(Str)
	pattern_body = |table, storied| {
		mounted = table.mounts.map(|mount| { condition: Routes.mounted_by(mount), route: "${Routes.tree_dir(mount)}Routes.pattern(path)" })
		arms = mounted.concat(table.paths.map(|at| { condition: Routes.matched_by(at.parts, at.params), route: Text.json_string(at.path) })).concat(if (storied) [{ condition: "path == ${Text.json_string(Routes.stories_path)} or path.starts_with(${Text.json_string("${Routes.stories_path}/")})", route: Text.json_string(Routes.stories_path) }] else [])
		if arms.is_empty() {
			["\tpattern = |_path| \"\""]
		} else {
			chain = Str.join_with(arms.map_with_index(|arm, i| "${if (i > 0) " else " else ""}if (${arm.condition}) {\n\t\t\t${arm.route}\n\t\t}"), "")
			["\tpattern = |path| {"]
				.concat(if (table.paths.is_empty() and table.mounts.is_empty()) [] else ["\t\tsegments = path.split_on(\"/\").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)"])
				.concat(["\t\t${chain} else {\n\t\t\t\"\"\n\t\t}", "\t}"])
		}
	}

	## The routes a path answers with, around `answer`: behind its directories' middleware
	## (`chain_of`, D-103), each run around the next, outermost first; `answer` is given the request
	## and the context the innermost passed on.
	guarded : Table, Entry, (Str, Str -> Str) -> Str
	guarded = |table, entry, answer| {
		chain = Routes.chain_of(table, entry.dirs)
		n = chain.len()
		if n == 0 {
			answer("request", "context")
		} else {
			inner = answer("passed", "handed")
			# The innermost's names, as the answer uses them (a page's uses neither).
			last_passed = if (Routes.has_word(inner, "passed")) "passed" else "_passed"
			last_handed = if (Routes.has_word(inner, "handed")) "handed" else "_handed"
			opening = chain.map_with_index(
				|each, i| {
					request = if (i == 0) "request" else "passed_${i.to_str()}"
					context = if (i == 0) "context" else "handed_${i.to_str()}"
					names = if (i + 1 == n) "${last_passed}, ${last_handed}" else "passed_${(i + 1).to_str()}, handed_${(i + 1).to_str()}"
					"Middleware.run!(${each.module_name}.middleware, ${request}, ${context}, |${names}| "
				},
			)
			"${Str.join_with(opening, "")}${inner}${Str.repeat(")", n)}"
		}
	}

	## The server entry of a path (one is there when this is called).
	server_of : At -> Entry
	server_of = |at|
		match at.server {
			Some(entry) => entry
			None => { file: "", kind: Server, parts: [], dirs: [], module_name: "", name: "", path: "", params: [], layouts: [] }
		}

	## `Generated/Routes.roc`: the answer to a request. `asked`: whether a browser of the app's may
	## ask if a path is a page (D-226): it does where the app has two or more pages, whose browser's
	## root has no table of them. Then an endpoint's path answers the question before it runs.
	routes_module : Table, List(Source), [Some(List(Placed)), None], Bool -> Str
	routes_module = |table, sources, stories, asked_pages| {
		pages = Routes.has_pages(table)
		types = Routes.param_types(table, sources)
		missing = if (pages) "if (wants_html) {\n\t\t\tRoutes.by_accept(Routes.page(404))\n\t\t} else {\n\t\t\tRoutes.by_accept(Routes.text(404, \"nothing at \${request.path}\"))\n\t\t}" else "Routes.text(404, \"nothing at \${request.path}\")"
		page_answer = |entry| Routes.guarded(table, entry, |_request, _context| "Routes.page(200)")
		endpoint = |at, method| {
			server = Routes.server_of(at)
			# Events are streamed; an answer of the handler's own is sent as it is (D-106); the rest is JSON.
			answering = if (method == Events) "stream!" else if (Routes.answers_as_is(sources, server, method)) "respond_as_is!" else "respond!"
			Routes.guarded(table, server, |request, context| "Endpoint.${answering}(Handlers.${Routes.api_name(method, at.name)}(params), ${request}, ${context})")
		}
		branch = |at| {
			condition = Routes.matched_by(at.parts, at.params)
			params = Routes.params_of(at.params)
			server_defs =
				match at.server {
					Some(server) => Some(Routes.defs_of(sources, server.file))
					None => None
				}
			methods =
				match server_defs {
					Some(defs) => defs.methods
					None => []
				}
			respond =
				match server_defs {
					Some(defs) => defs.respond
					None => Bool.False
				}
			# A page answers a GET; an endpoint each of its methods, a GET that asks for events its
			# events! when it has a get! too (or a respond!), and anything else its respond!.
			gets =
				match at.page {
					Some(page) => [{ accepts: "", then: page_answer(page) }]
					None =>
						(if (methods.contains(Events)) [{ accepts: "wants_events", then: endpoint(at, Events) }] else [])
							.concat(if (methods.contains(Get)) [{ accepts: "", then: endpoint(at, Get) }] else [])
				}
			allowed = if (at.page == None) Text.unique(methods.map(Routes.method_tag)) else ["Get"]
			get_arms = gets.map_with_index(|get, i| { test: if (!get.accepts.is_empty() and (i + 1 < gets.len() or respond)) "method == Get and ${get.accepts}" else "method == Get", then: get.then })
			other_arms = methods.drop_if(Routes.answers_get).map(|method| { test: "method == ${Routes.method_tag(method)}", then: endpoint(at, method) })
			server = Routes.server_of(at)
			last_arm =
				if respond {
					Routes.guarded(table, server, |request, context| "${server.module_name}.respond!({ request: ${request}, params: params, context: ${context} })")
				} else {
					"Endpoint.not_allowed(request, [${Str.join_with(allowed, ", ")}])"
				}
			arms = get_arms.concat(other_arms).append({ test: "", then: last_arm })
			dispatch = Str.join_with(
				arms.map_with_index(
					|arm, i|
						if !arm.test.is_empty() {
							"${if (i > 0) " else " else ""}if (${arm.test}) {\n\t\t\t\t${arm.then}\n\t\t\t}"
						} else if i > 0 {
							" else {\n\t\t\t\t${arm.then}\n\t\t\t}"
						} else {
							arm.then
						},
				),
				"",
			)
			reads = !methods.is_empty() or respond
			typed = Routes.typed_params(types, at.parts, at.params)
			if Routes.is_typed(typed) {
				# A part that isn't its param's type: the route doesn't match (D-092).
				Str.join_with(["if (${condition}) {", "\t\t\t${Routes.params_read(typed, "\t\t\t", reads, dispatch.replace_each("\n", "\n\t\t"), missing.replace_each("\n", "\n\t\t"))}", "\t\t}"], "\n")
			} else {
				Str.join_with(["if (${condition}) {"].concat(if (reads) ["\t\t\tparams = ${params}"] else []).concat(["\t\t\t${dispatch}", "\t\t}"]), "\n")
			}
		}
		# The directories' middleware the routes run behind (`routes/`'s is App's).
		guarding = Text.unique(table.pages.concat(table.servers).join_map(|entry| Routes.chain_of(table, entry.dirs)).concat(table.mounts.join_map(|mount| Routes.chain_of(table, mount.dirs))).map(|each| each.module_name))
		modules = Text.sorted(
			table.servers
				.keep_if(|entry| Routes.defs_of(sources, entry.file).respond or !Routes.hooks_of(sources, entry.file).is_empty())
				.map(|entry| entry.module_name)
				.concat(guarding),
		)
		channels = table.paths.keep_if(
			|at|
				match at.server {
					Some(server) => Routes.has_channel(sources, server.file)
					None => Bool.False
				},
		)
		hooked = |at, hook| Routes.hooks_of(sources, Routes.server_of(at).file).contains(hook)
		no_channel = "Routes.text(404, \"no channel at \${request.path}\")"
		channel_arm = |at| {
			server = Routes.server_of(at)
			channel = "Api.${Routes.api_name(Channel, at.name)}(params)"
			opened = if (hooked(at, "on_open!")) "|who, tab| ${server.module_name}.on_open!({ params: params, who: who, tab: tab, channel: ${channel} })" else "|_who, _tab| []"
			received =
				if hooked(at, "receive!") {
					"Endpoint.receiving(${channel}, |who, tab, said| ${server.module_name}.receive!({ params: params, who: who, tab: tab, said: said, channel: ${channel} }))"
				} else {
					"|_who, _tab, _said| Err(Status(404, ${Text.roc_string("${at.path} takes nothing pages say: its route has no receive!")}))"
				}
			closes = if (hooked(at, "on_close!")) "Bool.True" else "Bool.False"
			answer = |request, context| "Endpoint.channel!(Handlers.${Routes.api_name(Channel, at.name)}(params), ${request}, ${context}, { opened!: ${opened}, received!: ${received}, closes: ${closes} })"
			typed = Routes.typed_params(types, at.parts, at.params)
			if Routes.is_typed(typed) {
				Str.join_with(["if (${Routes.matched_by(at.parts, at.params)}) {", "\t\t\t${Routes.params_read(typed, "\t\t\t", Bool.True, Routes.guarded(table, server, answer), no_channel)}", "\t\t}"], "\n")
			} else {
				Str.join_with(["if (${Routes.matched_by(at.parts, at.params)}) {", "\t\t\tparams = ${Routes.params_of(at.params)}", "\t\t\t${Routes.guarded(table, server, answer)}", "\t\t}"], "\n")
			}
		}
		channel_function =
			if channels.is_empty() {
				[]
			} else {
				[
					"\t## A channel's subscription, as the host asks about it (`/rocx/live`; `x-rocx-channel` says",
					"\t## what): its check, behind its directories' middleware, then its hooks. 404 where no channel is.",
					"\tchannel! = |segments, request, context| {",
					"\t\t${Str.join_with(channels.map(channel_arm), " else ")} else {\n\t\t\t${no_channel}\n\t\t}",
					"\t}",
					"",
				]
			}
		closing = channels.keep_if(|at| hooked(at, "on_close!"))
		closed_arm = |at| {
			server = Routes.server_of(at)
			channel = "Api.${Routes.api_name(Channel, at.name)}(params)"
			closes_with = "Endpoint.closed!(${channel}, request, |who, tab, why| ${server.module_name}.on_close!({ params: params, who: who, tab: tab, why: why, channel: ${channel} }))"
			typed = Routes.typed_params(types, at.parts, at.params)
			if Routes.is_typed(typed) {
				Str.join_with(["if (${Routes.matched_by(at.parts, at.params)}) {", "\t\t\t${Routes.params_read(typed, "\t\t\t", Bool.True, closes_with, "Server.response({ status: 204 })")}", "\t\t}"], "\n")
			} else {
				Str.join_with(["if (${Routes.matched_by(at.parts, at.params)}) {", "\t\t\tparams = ${Routes.params_of(at.params)}", "\t\t\t${closes_with}", "\t\t}"], "\n")
			}
		}
		closed_arms = table.mounts.map(|mount| Str.join_with(["if (${Routes.mounted_by(mount)}) {", "\t\t\t${Routes.tree_dir(mount)}Routes.closed!(request)", "\t\t}"], "\n")).concat(closing.map(closed_arm))
		closed_function =
			if closed_arms.is_empty() {
				["\tclosed! = |_request| Server.response({ status: 204 })"]
			} else {
				[
					"\tclosed! = |request| {",
					"\t\tsegments = request.path.split_on(\"/\").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)",
					"\t\t${Str.join_with(closed_arms, " else ")} else {\n\t\t\tServer.response({ status: 204 })\n\t\t}",
					"\t}",
				]
			}
		storied =
			match stories {
				Some(_) => Bool.True
				None => Bool.False
			}
		told =
			match stories {
				Some(list) => list
				None => []
			}
		story_branch = Str.join_with(
			[
				"if (request.path == ${Text.json_string(Routes.stories_path)} or request.path.starts_with(${Text.json_string("${Routes.stories_path}/")})) {",
				"\t\t\tRoutes.story(request.path.drop_prefix(${Text.json_string(Routes.stories_path)}).drop_prefix(\"/\"), request)",
				"\t\t}",
			],
			"\n",
		)
		story_function =
			if storied {
				[
					"\t## A dev build's stories (`<story>` in a component's block; rocx generate --dev): the catalog at",
					"\t## ${Routes.stories_path}, and each story at ${Routes.stories_path}/<id>, in the root layout (`Root`).",
					"\tstory = |id, request| {",
					"\t\tif (id == \"\") {",
					"\t\t\tServer.response({ type: \"text/html; charset=utf-8\", body: Text(Stories.catalog) })",
				]
					.concat(told.join_map(|story| ["\t\t} else if (id == ${Text.json_string(story.id)}) {", "\t\t\tRoutes.page(200)"]))
					.concat([
						"\t\t} else {",
						"\t\t\tRoutes.text(404, \"no story at \${request.path}\")",
						"\t\t}",
						"\t}",
						"",
					])
			} else {
				[]
			}
		asked = Str.join_with(["if (Endpoint.channel_asked(request) != None) {", "\t\t\t${if (channels.is_empty()) no_channel else "Routes.channel!(segments, request, context)"}", "\t\t}"], "\n")
		answers = |at|
			match at.page {
				Some(_) => Bool.True
				None =>
					match at.server {
						Some(server) => {
							defs = Routes.defs_of(sources, server.file)
							!defs.methods.is_empty() or defs.respond
						}
						None => Bool.False
					}
			}
		# A mounted tree answers every path under its mount (D-167), behind the app's folders' middleware
		# above it: its channels, pages and endpoints, and its own 404s.
		mount_branch = |mount| {
			entry = { file: mount.file, kind: mount.kind, parts: mount.parts, dirs: mount.dirs, module_name: mount.module_name, name: mount.name, path: "/${Str.join_with(mount.parts, "/")}", params: [], layouts: [] }
			Str.join_with(["if (${Routes.mounted_by(mount)}) {", "\t\t\t${Routes.guarded(table, entry, |request, context| "${Routes.tree_dir(mount)}Routes.respond!(${request}, ${context})")}", "\t\t}"], "\n")
		}
		# A browser whose root has no table of the app's pages (D-226) asks whether a path is one before
		# it navigates there (`Server.asks_page`): an endpoint's path is none, said before the endpoint
		# or its folders' middleware runs. After a mounted tree's paths, which its own router answers.
		answering = table.paths.keep_if(answers)
		has_others =
			asked_pages and answering.any(
				|at|
					match at.page {
						Some(_) => Bool.False
						None => Bool.True
					},
			)
		question = if (has_others) [Str.join_with(["if (Server.asks_page(request) and Routes.not_page(request.path)) {", "\t\t\tServer.not_a_page", "\t\t}"], "\n")] else []
		page_routes =
			answering.keep_oks(
				|at|
					match at.page {
						Some(_) => Ok(Text.json_string(at.path))
						None => Err(NoPage)
					},
			)
		not_page_function =
			if has_others {
				[
					"\t## Whether `path` is one of the app's routes and no page: an endpoint's. A browser whose root",
					"\t## has no table of the app's pages (D-226) asks before it navigates to a path, and is told",
					"\t## (`Server.not_a_page`) without the endpoint running: hovering a link must never run one.",
					"\tnot_page : Str -> Bool",
					"\tnot_page = |path| {",
					"\t\troute = Routes.pattern(path)",
					"\t\troute != \"\" and !Routes.page_routes.contains(route)${if (storied) " and !path.starts_with(${Text.json_string("${Routes.stories_path}/")})" else ""}",
					"\t}",
					"",
					"\t## The app's pages, by their routes.",
					"\tpage_routes : List(Str)",
					"\tpage_routes = [${Str.join_with(page_routes, ", ")}]",
					"",
				]
			} else {
				[]
			}
		branches = table.mounts.map(mount_branch).concat([asked]).concat(question).concat(answering.map(branch)).concat(if (storied) [story_branch] else [])
		uses_middleware = !guarding.is_empty()
		context_name = if (branches.any(|each| Routes.has_word(each, "context"))) "context" else "_context"
		# An app whose routes are all `respond!` never asks the method: no unused `method` (a warning).
		uses_method = branches.any(|each| Routes.has_word(each, "method")) or Routes.has_word(missing, "method")
		chained = if (branches.is_empty()) "\t\t${missing}" else "\t\t${Str.join_with(branches, " else ")} else {\n\t\t\t${missing.replace_each("\n", "\n\t")}\n\t\t}"
		wants_html = branches.any(|each| each.contains("wants_html")) or missing.contains("wants_html")
		wants_events = branches.any(|each| each.contains("wants_events"))
		# Api for the channels' hooks (each is given its channel), Handlers for what answers.
		named = |prefix| branches.concat(channel_function).concat(closed_function).any(|each| each.contains(prefix))
		lines =
			[
				"## Written by rocx build from the app's routes/: a page for each +page.rocx, in the +layout.rocx",
				"## files above it; the endpoints and channels each +server.rocx has; and +error.rocx where nothing",
				"## is. Edit those files, not this one.",
				"import pf.Server",
			]
				.concat(if (branches.any(|each| each.contains("Endpoint."))) ["import pf.Endpoint"] else [])
				.concat(if (uses_middleware) ["import pf.Middleware"] else [])
				.concat(if (named("Api.")) ["import Api"] else [])
				.concat(if (named("Handlers.")) ["import Handlers"] else [])
				.concat(if (pages) ["import ${Routes.root_name}"] else [])
				.concat(modules.map(|module_name| "import ${module_name}"))
				.concat(table.mounts.map(|mount| "import ${Routes.tree_dir(mount)}/Routes as ${Routes.tree_dir(mount)}Routes"))
				.concat(if (storied) ["import Stories"] else [])
				.concat([
					"",
					"Routes := [].{",
					"\t## The answer to `request` (a `Server.Request`): a page, in its layouts, for a browser's GET; an",
					"\t## endpoint's answer for its method; a channel's, for the host's asks about its subscriptions",
					"\t## (`channel!`); the error page (404) where nothing is. Each runs behind the `+middleware.roc` of",
					"\t## each directory it is in, outermost first (D-103). `context` is what the app's middleware",
					"\t## (`routes/+middleware.roc`) handed on: each page, layout, endpoint and channel is given it,",
					"\t## or what its directories' middleware hands on.",
					"\trespond! = |request, ${context_name}| {",
					"\t\tsegments = request.path.split_on(\"/\").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)",
				])
				.concat(if (uses_method) ["\t\tmethod = if (request.method == Head) Get else request.method"] else [])
				.concat(if (wants_html) ["\t\twants_html = (Server.header(request, \"accept\") ?? \"\").contains(\"text/html\")"] else [])
				.concat(if (wants_events) ["\t\twants_events = (Server.header(request, \"accept\") ?? \"\").contains(\"text/event-stream\")"] else [])
				.concat([chained, "\t}", ""])
				.concat(
					if pages {
						[
							"\t## The app's page (`Root`), which the host renders for the request, every hole run once, as a",
							"\t## document for the browser to hydrate: the page at the request's path, in its layouts, or the",
							"\t## error page.",
							"\tpage : U16 -> Server.Response",
							"\tpage = |status| { status: status, headers: [], body: Page(${Routes.root_name}.view!) }",
							"",
						]
					} else {
						[]
					},
				)
				.concat(story_function)
				.concat([
					"\t## The route that answers `path`, as its route file's directory names it (`/blog/[slug]`): what",
					"\t## `Server.Request`'s `route` is; a dev build's stories, their path; `\"\"` where nothing is.",
					"\tpattern : Str -> Str",
				])
				.concat(Routes.pattern_body(table, storied))
				.concat([""])
				.concat(not_page_function)
				.concat(Routes.claims_lines(table, sources))
				.concat([""])
				.concat(channel_function)
				.concat([
					"\t## A channel's subscription has ended, as the host tells it (`x-rocx-channel: close`): its route's",
					"\t## `on_close!`, outside the middleware (`App` answers it so). 204 where there is none.",
				])
				.concat(closed_function)
				.concat([
					"",
					"\ttext : U16, Str -> Server.Response",
					"\ttext = |status, body| Server.response({ status: status, type: \"text/plain; charset=utf-8\", body: Text(body) })",
					"",
					"\t## An answer chosen by the request's `Accept` (the error page, or text where nothing is):",
					"\t## `Vary: Accept`, so a cache keeps each kind apart.",
					"\tby_accept : Server.Response -> Server.Response",
					"\tby_accept = |answer| { ..answer, headers: answer.headers.append({ name: \"vary\", value: \"Accept\" }) }",
					"}",
					"",
					"${Routes.marker} the routes: rocx build writes it.",
					"",
				])
		Str.join_with(lines, "\n")
	}

	## The server's `Api.openapi`: the OpenAPI document of the endpoints.
	open_api_document : Table, List(Source), List(Str), Str -> List(Str)
	open_api_document = |table, sources, tags, title| {
		types = Routes.param_types(table, sources)
		# Each method's comment, its first sentence its summary (what Swagger UI and Scalar list it by).
		operation = |verb, doc, body, contents| "OpenApi.operation(${Text.roc_string(verb)}, ${Text.roc_string(Routes.summary(doc))}, ${Text.roc_string(doc)}, ${body}, [${Str.join_with(contents, ", ")}])"
		documented = table.paths.keep_if(
			|at|
				match at.server {
					Some(server) => !Routes.defs_of(sources, server.file).methods.is_empty()
					None => Bool.False
				},
		)
		paths = documented.map(
			|at| {
				server = Routes.server_of(at)
				defs = Routes.defs_of(sources, server.file)
				methods = defs.methods
				doc_of = |method|
					match defs.docs.find_first(|doc| doc.key == method) {
						Ok(doc) => doc.value
						Err(_) => ""
					}
				typed = Routes.typed_params(types, at.parts, at.params)
				params = if (at.params.is_empty()) "{}" else "{ ${Str.join_with(typed.map(|param| "${param.name}: ${Routes.param_sample(param.type)}"), ", ")} }"
				call = |method| "Api.${Routes.api_name(method, server.name)}(${params})"
				# How a method's answer is described: events, an answer of its own (D-106), or JSON.
				answer_of = |method| if (method == Events) "events" else if (Routes.answers_as_is(sources, server, method)) "as_is" else "answer"
				gets = methods.keep_if(Routes.answers_get)
				get_operation =
					if gets.is_empty() {
						[]
					} else {
						[operation("get", Str.join_with(gets.map(doc_of).keep_if(|doc| !doc.is_empty()), "\n\n"), "\"\"", gets.map(|method| "OpenApi.${answer_of(method)}(${call(method)}, tags)"))]
					}
				others = methods.drop_if(Routes.answers_get).map(
					|method| {
						operation(Text.lower(Routes.verb_of(method)), doc_of(method), if (Routes.takes_body(method)) "OpenApi.sent(${call(method)}, tags)" else "\"\"", ["OpenApi.${answer_of(method)}(${call(method)}, tags)"])
					},
				)
				opened =
					if Routes.is_typed(typed) {
						# Its params' schemas from their types: Api's function of them (D-092).
						"OpenApi.typed_path(${Text.roc_string(Routes.open_api_path(at.parts))}, Api.${Routes.api_name(methods.first() ?? Get, server.name)}, tags, ["
					} else {
						"OpenApi.path(${Text.roc_string(Routes.open_api_path(at.parts))}, [${Str.join_with(at.params.map(|param| Text.roc_string(param.name)), ", ")}], ["
					}
				["\t\t\t${opened}"]
					.concat(get_operation.concat(others).map(|each| "\t\t\t\t${each},"))
					.append("\t\t\t]),")
			},
		)
		tag_lines = tags.map(Text.roc_string).fold(
			[],
			|so_far, name|
				match so_far.last() {
					Ok(last) if Text.length(last) + Text.length(name) <= 100 => so_far.drop_last(1).append("${last}, ${name}")
					_ => so_far.append(name)
				},
		)
		[
			"\t## The OpenAPI document of these endpoints, which an app's route file answers `GET /openapi.json`",
			"\t## with (`OpenApi.document_route(request, Api.openapi)`, packages/openapi, D-116):",
			"\t## each path and its methods, with what their comments say, and the JSON Schemas of what each is",
			"\t## sent and answers, from their types (`OpenApi`). `tags` is every name in the app's code that",
			"\t## could be a tag: a tag union's schema has the ones that are its.",
			"\topenapi : Str",
			"\topenapi = {",
			if (tag_lines.is_empty()) "\t\ttags = []" else "\t\ttags = [\n${Str.join_with(tag_lines.map(|line| "\t\t\t${line},"), "\n")}\n\t\t]",
			"\t\tOpenApi.document(${Text.roc_string(title)}, [",
		]
			.concat(paths.join_map(|each| each))
			.concat(["\t\t])", "\t}"])
	}

	## The handler a route file's `method` has, if it has one (a source made by hand may not).
	handler_in : List(Source), Str, Handled -> [Some(Handler), None]
	handler_in = |sources, file, method|
		match Routes.defs_of(sources, file).handlers.find_first(|handler| handler.method == method) {
			Ok(handler) => Some(handler)
			Err(_) => None
		}

	## What an endpoint is sent and what it answers, as Api's types: its handler's `body` (`{}` for a
	## method without one) and its answer. None for a handler rocx can't read the types of.
	contract_types : List(Source), Entry, Handled -> [Some({ arg : Str, answer : Str }), None]
	contract_types = |sources, server, method|
		match Routes.handler_in(sources, server.file, method) {
			Some(handler) =>
				match handler.types {
					Typed(types) => Some({ arg: if (Routes.takes_body(method) and !types.body.is_empty()) types.body else "{}", answer: types.answer })
					_ => None
				}
			None => None
		}

	## Whether a method answers with a response of its own (D-106): its handler's answer is
	## `Server.Response` (`=> Try(Server.Response, Endpoint.Refusal)`), which is sent as it is
	## (`Endpoint.respond_as_is!`), not encoded as JSON.
	answers_as_is : List(Source), Entry, Handled -> Bool
	answers_as_is = |sources, server, method|
		match Routes.contract_types(sources, server, method) {
			Some(given) => given.answer == "Server.Response"
			None => Bool.False
		}

	## The record of a route's params, as a type: `{ board : Str, card : Str }`, or `{}`.
	params_type : List(Param) -> Str
	params_type = |params| if (params.is_empty()) "{}" else "{ ${Str.join_with(params.map(|param| "${param.name} : Str"), ", ")} }"

	## An endpoint's or a channel's lines in Api: its comment, its type (from its handler's: its
	## params to an endpoint of any context, the handler's body and its answer) and its contract,
	## its method and URL. The browser's copy is the same.
	contract_lines : List(Source), List({ dir : Str, name : Str, type : Str }), Entry, Handled -> List(Str)
	contract_lines = |sources, types, server, method| {
		verb = Routes.verb_of(method)
		name = Routes.api_name(method, server.name)
		comment =
			match method {
				Channel => "The channel at ${server.path}, from routes/${server.file} (`Endpoint.subscribe!`, `Endpoint.publish!`)"
				Events => "${verb} ${server.path}, its events (`Endpoint.listen!`), from routes/${server.file}"
				Get | Post | Put | Patch | Delete => "${verb} ${server.path}, from routes/${server.file}"
			}
		typed = Routes.typed_params(types, server.parts, server.params)
		annotation =
			match Routes.contract_types(sources, server, method) {
				Some(given) => ["\t${name} : ${Routes.typed_params_type(typed)} -> Endpoint(context, ${given.arg}, ${given.answer})"]
				None => []
			}
		takes_params = if (server.params.is_empty()) "_params" else "params"
		url = if (Routes.is_typed(typed)) Routes.typed_url_of(server.parts, typed) else Routes.url_of(server.parts)
		remote = "Endpoint.remote(${Routes.method_tag(method)}, ${url})"
		# A body its route file names rules for is checked by them (D-093), in both copies.
		made =
			match Routes.rules_of(sources, server.file, method) {
				Some(rules) if Routes.takes_body(method) and Routes.qualified(rules) => "Endpoint.checked(${remote}, ${rules})"
				_ => remote
			}
		["\t## ${comment}"].concat(annotation).concat(["\t${name} = |${takes_params}| ${made}", ""])
	}

	## A route file's methods with endpoints in Api, then its channel (`channel!`), if it has one.
	contracted : List(Source), Entry -> List(Handled)
	contracted = |sources, server| Routes.defs_of(sources, server.file).methods.concat(if (Routes.has_channel(sources, server.file)) [Channel] else [])

	## An import line's parts: what it names (`../../Board`, `pf.Channel`), the name the file calls it
	## by (its last part, or what follows `as`), and what it exposes (`exposing [Card, Column]`).
	import_parts : Str -> { target : Str, alias : Str, exposed : List(Str) }
	import_parts = |line| {
		bytes = line.to_utf8()
		start = Text.skip_space(bytes, 6)
		end = Text.run_end(bytes, start, |b| b != ' ' and b != '\t')
		target = Text.cut(bytes, start, end)
		rest = Text.rest(bytes, end)
		last = (target.split_on("/").last() ?? target).split_on(".").last() ?? target
		alias =
			match rest.split_first(" as ") {
				Ok({ after, .. }) => {
					named = Text.trim_start(after).to_utf8()
					Text.cut(named, 0, Text.run_end(named, 0, Text.is_word))
				}
				Err(_) => last
			}
		exposed =
			match rest.split_first("exposing") {
				Ok({ after, .. }) => {
					inside = Text.trim(after).drop_prefix("[").split_on("]").first() ?? ""
					inside.split_on(",").map(Text.trim).keep_if(|each| !each.is_empty())
				}
				Err(_) => []
			}
		{ target, alias, exposed }
	}

	## The capitalized names a type's text has, but after a `.`: a module's (`Board` in
	## `Board.Data`), a type's (`Channel`, `Str`); each once.
	type_names : Str -> List(Str)
	type_names = |text| {
		bytes = text.to_utf8()
		var $names = []
		var $i = 0
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if Text.is_word(c) {
				end = Text.run_end(bytes, $i, Text.is_word)
				if Text.is_upper(c) and ($i == 0 or Text.at(bytes, $i - 1) != '.') {
					$names = $names.append(Text.cut(bytes, $i, end))
				}
				$i = end
			} else {
				$i = $i + 1
			}
		}
		Text.unique($names)
	}

	## What a route file's import names, as a module under Generated/ names it: a module of the app's
	## by its path from there (`../../../Board` in `routes/b/[board]/+server.roc` is `../Board`), a
	## package's as it is (`pf.Channel`).
	target_from_generated : Str, Str -> Str
	target_from_generated = |file, target|
		if Routes.package_name(target) {
			target
		} else {
			Fs.relative("/app/${Routes.generated_dir}", Fs.resolve("/", [Fs.dirname("/app/routes/${file}"), target]))
		}

	## An import's line, from what it names, the name it gives it if it gives one, and what it
	## exposes.
	import_written : Str, [Some(Str), None], List(Str) -> Str
	import_written = |target, alias, exposed| {
		named =
			match alias {
				Some(name) => " as ${name}"
				None => ""
			}
		"import ${target}${named}${if (exposed.is_empty()) "" else " exposing [${Str.join_with(exposed, ", ")}]"}"
	}

	## What Api imports for its types: each route file's import of a module its contract's types
	## name (`import ../Board` for `Board.Data`): what it names as Generated/ names it (`target`),
	## the name it gives it (`alias`; `renamed` when `as` gives it) and what it exposes, with the
	## route file, its method, the method's line and the type that needs it; for each import that
	## many times.
	contract_imports : Table, List(Source) -> List(ContractImport)
	contract_imports = |table, sources|
		table.servers.join_map(
			|server| {
				defs = Routes.defs_of(sources, server.file)
				Routes.contracted(sources, server).join_map(
					|method|
						match Routes.contract_types(sources, server, method) {
							None => []
							Some(types) => {
								at =
									match Routes.handler_in(sources, server.file, method) {
										Some(handler) => handler.line
										None => 0
									}
								rules =
									match Routes.rules_of(sources, server.file, method) {
										Some(named) => [named]
										None => []
									}
								[types.arg, types.answer].concat(rules).join_map(
									|type| {
										names = Routes.type_names(type)
										defs.imported.keep_if(
											|line| {
												parts = Routes.import_parts(line)
												names.contains(parts.alias) or parts.exposed.any(|each| names.contains(each))
											},
										)
											.map(
												|line| {
													parts = Routes.import_parts(line)
													{ target: Routes.target_from_generated(server.file, parts.target), alias: parts.alias, renamed: line.contains(" as "), exposed: parts.exposed, file: server.file, method, at, type }
												},
											)
									},
								)
							}
						},
				)
			},
		)

	## Api's import lines, from `contract_imports`: each module once, by the name the first route
	## file gives it, with what any of them expose; a package's modules (`pf.Channel`) first.
	contract_import_lines : List(ContractImport) -> List(Str)
	contract_import_lines = |uses| {
		named_modules = Text.unique(uses.map(|each| each.target))
		lines = named_modules.map(
			|target| {
				all = uses.keep_if(|each| each.target == target)
				first = all.first() ?? { target, alias: "", renamed: Bool.False, exposed: [], file: "", method: Get, at: 0, type: "" }
				Routes.import_written(target, if (first.renamed) Some(first.alias) else None, Text.unique(all.join_map(|each| each.exposed)))
			},
		)
		sorted = Text.sorted(lines)
		sorted.keep_if(|line| Routes.package_name(line.drop_prefix("import "))).concat(sorted.keep_if(|line| !Routes.package_name(line.drop_prefix("import "))))
	}

	## Two route files whose types name different modules by one name (`import ../Store` and `import
	## shop.Store`), or one module by two: Api, which imports what both name, can't have both.
	contract_clashes : Table, List(Source) -> List(Problem)
	contract_clashes = |table, sources| {
		var $seen = []
		var $problems = []
		for each in Routes.contract_imports(table, sources) {
			match $seen.find_first(|before| (before.alias == each.alias) != (before.target == each.target)) {
				Ok(before) => {
					problem =
						if before.alias == each.alias {
							Problem.error(InApp("routes/${each.file}"), Line(each.at), "its ${Routes.handled_name(each.method)} names ${each.alias} (${each.target}, as Generated/ has it), and routes/${before.file}'s ${Routes.handled_name(before.method)} names another ${each.alias} (${before.target}): Generated/Api imports the modules both name, so give one of them another name (import … as …)")
						} else {
							Problem.error(InApp("routes/${each.file}"), Line(each.at), "its ${Routes.handled_name(each.method)} names ${each.target} as ${each.alias}, and routes/${before.file}'s ${Routes.handled_name(before.method)} names it as ${before.alias}: Generated/Api imports the module once, so give it one name in both")
						}
					if !$problems.contains(problem) {
						$problems = $problems.append(problem)
					}
				}
				Err(_) => {
					$seen = $seen.append(each)
				}
			}
		}
		$problems
	}

	## What keeps rocx build from writing the contract: a method or channel with no annotation, or
	## one it can't read; one sent a body whose record has none; two modules Api would import by one
	## name. Each at its file and line.
	contract_problems : Table, List(Source) -> List(Problem)
	contract_problems = |table, sources| {
		problems = table.servers.join_map(
			|server|
				Routes.contracted(sources, server).join_map(
					|method| {
						verb = Routes.verb_of(method)
						takes = Routes.takes_body(method)
						handler_name = Routes.handled_name(method)
						answer =
							match method {
								Channel => "Channel(who, message, said)"
								Events => "Events(…)"
								Get | Post | Put | Patch | Delete => "…"
							}
						wanted = "${handler_name} : { request : Server.Request, params : ${Routes.params_type(server.params)}, context : c${if (takes) ", body : …" else ""} } => Try(${answer}, Endpoint.Refusal)"
						match Routes.handler_in(sources, server.file, method) {
							None => []
							Some(handler) => {
								at = |reason| [Problem.error(InApp("routes/${server.file}"), Line(handler.line), reason)]
								match handler.types {
									Unannotated => at("${handler_name} has no type annotation, and rocx build copies its types into Generated/Api, the app's contract (D-037): annotate it, as ${wanted}")
									Unreadable(why) => at("rocx build can't read ${handler_name}'s types for Generated/Api: ${why}")
									Defined(named) => {
										these = Str.join_with(named, ", ")
										at("${handler_name}'s type names ${these}, which this route file defines, and Generated/Api, the app's contract (D-037), imports no route file: move ${these} into a module of its own (${named.first() ?? these}.roc beside routes/) and import it here")
									}
									Typed(types) => if (takes and types.body.is_empty()) at("${handler_name} is sent a body (${verb}): its annotation's record needs body : … ({} for none), as ${wanted}") else []
								}
							}
						}
					},
				),
		)
		problems.concat(Routes.name_clashes(table, sources)).concat(Routes.contract_clashes(table, sources)).concat(Routes.param_problems(table, sources)).concat(Routes.body_problems(table, sources))
	}

	## Two endpoints with one name in Api (`get!` in routes/x/ and in routes/api/x/, as Api leaves
	## out a leading api/, D-215): a problem each. Only what is in Api counts, a method or a channel;
	## a file that only answers by hand (`respond!`) has no name there.
	name_clashes : Table, List(Source) -> List(Problem)
	name_clashes = |table, sources| {
		var $seen = []
		var $problems = []
		for server in table.servers {
			for method in Routes.contracted(sources, server) {
				name = Routes.api_name(method, server.name)
				match $seen.find_first(|before| before.name == name) {
					Ok(before) => {
						why = if ((before.parts.first() ?? "") == "api" or (server.parts.first() ?? "") == "api") ", as an endpoint's name in Api leaves out a leading api/ (D-215)" else ""
						$problems = $problems.append(Problem.error(InApp("routes/${server.file}"), Whole, "it and routes/${before.file} would both be Api.${name}${why}: move one of them, or rename one of their directories"))
					}
					Err(_) => {
						$seen = $seen.append({ name, file: server.file, parts: server.parts })
					}
				}
			}
		}
		$problems
	}

	## What is wrong with the rules route files name for their bodies (D-093), a problem each: rules
	## for a method the file doesn't have, or one sent no body, or rules Api can't name.
	body_problems : Table, List(Source) -> List(Problem)
	body_problems = |table, sources|
		table.servers.join_map(
			|server| {
				defs = Routes.defs_of(sources, server.file)
				defs.bodies.join_map(
					|body| {
						at = |reason| [Problem.error(InApp("routes/${server.file}"), Line(body.line), reason)]
						method = Routes.handled_name(body.method)
						name = "${method.drop_suffix("!")}_body"
						if !Routes.takes_body(body.method) {
							at("${name} names rules for a body, and ${Routes.verb_of(body.method)} is sent none: only post!, put! and patch! are (D-093)")
						} else if !defs.methods.contains(body.method) {
							at("${name} names the rules ${method}'s body is read with, and the file has no ${method}")
						} else if !Routes.qualified(body.rules) {
							at("${name} names its rules as a value of another module's (`${name} = Signup.form`), which Generated/Api copies and imports (it imports no route file): move the rules into a module of the app's, and name them so (D-093)")
						} else {
							[]
						}
					},
				)
			},
		)

	## `Generated/Api.roc`: the app's contract. Each endpoint, a function of its params, with its
	## method, its URL and the types its handler's annotation gives (`Endpoint.remote`); each channel
	## too. It imports what those types name, and no route file, so any module of the app's may
	## import it (D-037); the browser's is the same contract. The server's has the OpenAPI document
	## too when the app serves it (`openapi`: the name the app's header gives packages/openapi, when
	## its code names `Api.openapi`; "" else, and always for the browser's). The handlers are
	## `Generated/Handlers.roc`'s.
	api_module : Table, List(Source), { client : Bool, tags : List(Str), title : Str, openapi : Str } -> Str
	api_module = |table, sources, options| {
		client = options.client
		documented = !client and !options.openapi.is_empty()
		types = Routes.param_types(table, sources)
		endpoints = table.servers.join_map(|server| Routes.defs_of(sources, server.file).methods.join_map(|method| Routes.contract_lines(sources, types, server, method)))
		channels = table.servers.keep_if(|server| Routes.has_channel(sources, server.file)).join_map(|server| Routes.contract_lines(sources, types, server, Channel))
		opened = if (documented) ["import ${options.openapi}.OpenApi"] else []
		known = ["import pf.Endpoint", "import pf.Server"].concat(opened)
		typed = Routes.contract_import_lines(Routes.contract_imports(table, sources)).keep_if(|line| !known.contains(line))
		lines =
			[
				"## Written by rocx build from the app's routes/: the app's contract. Each endpoint a +server.roc has,",
				"## as a function of its params: its method, its URL and the types its handler's annotation gives,",
				if (client) "## and nothing it does. This is the browser's copy (`Endpoint.send!`, `Endpoint.read!`)." else "## and nothing it does, so any module may import it (`Endpoint.publish!`, `Endpoint.read!`). The",
				if (client) "## Edit the routes." else "## handlers are Generated/Handlers'. Edit the routes.",
				"import pf.Endpoint",
				"import pf.Server",
			]
				.concat(opened)
				.concat(typed)
				.concat(["", "Api := [].{"])
				.concat(endpoints)
				.concat(channels)
				.concat(if (documented) Routes.open_api_document(table, sources, options.tags, options.title) else [])
				.concat(["}", "", "${Routes.marker} the routes: rocx build writes it.", ""])
		Str.join_with(lines, "\n")
	}

	## `Generated/Handlers.roc`, the server's alone: each endpoint and channel of Api with its
	## handler (`Endpoint.bind`), which the router answers with. It imports every route file with
	## one, so a module a route file imports can't import it. Code that calls an endpoint sends Api's
	## (`Endpoint.send!`: in-process on the server, behind the endpoint's middleware, D-103).
	handlers_module : Table, List(Source) -> Str
	handlers_module = |table, sources| {
		bound = |server, method| {
			verb = Routes.verb_of(method)
			takes = Routes.takes_body(method)
			name = Routes.api_name(method, server.name)
			handler = "|request, context, ${if (takes) "body" else "{}"}| ${server.module_name}.${Routes.handled_name(method)}({ request: request, params: params, context: context${if (takes) ", body: body" else ""} })"
			what =
				match method {
					Channel => "The channel at ${server.path}"
					Events => "${verb} ${server.path}, its events"
					Get | Post | Put | Patch | Delete => "${verb} ${server.path}"
				}
			["\t## ${what}, from routes/${server.file}", "\t${name} = |params| Endpoint.bind(Api.${name}(params), ${handler})", ""]
		}
		bound_endpoints = table.servers.join_map(|server| Routes.defs_of(sources, server.file).methods.join_map(|method| bound(server, method)))
		channels = table.servers.keep_if(|server| Routes.has_channel(sources, server.file)).join_map(|server| bound(server, Channel))
		modules = Text.sorted(Text.unique(table.servers.keep_if(|server| !Routes.contracted(sources, server).is_empty()).map(|server| server.module_name)))
		lines =
			[
				"## Written by rocx build from the app's routes/: each endpoint and channel of Api with its handler,",
				"## for the server's router alone. Code that calls an endpoint sends Api's (`Endpoint.send!`, which",
				"## the server answers in-process, behind the endpoint's middleware). Edit the routes.",
				"import pf.Endpoint",
				"import Api",
			]
				.concat(modules.map(|module_name| "import ${module_name}"))
				.concat(["", "Handlers := [].{"])
				.concat(bound_endpoints)
				.concat(channels)
				.concat(["}", "", "${Routes.marker} the routes: rocx build writes it.", ""])
		Str.join_with(lines, "\n")
	}

	## `Generated/Paths.roc`: a path for every page, a function of its params if it has any, typed as
	## the handlers' annotations give them (D-092).
	paths_module : Table, List(Source) -> Str
	paths_module = |table, sources| {
		types = Routes.param_types(table, sources)
		definition = |page|
			if page.params.is_empty() {
				["\t## ${page.path}, from routes/${page.file}", "\t${page.name} : Str", "\t${page.name} = ${Text.json_string(page.path)}"]
			} else {
				typed = Routes.typed_params(types, page.parts, page.params)
				url = if (Routes.is_typed(typed)) Routes.typed_url_of(page.parts, typed) else Routes.url_of(page.parts)
				["\t## ${page.path}, from routes/${page.file}", "\t${page.name} : ${Routes.typed_params_type(typed)} -> Str", "\t${page.name} = |params| ${url}"]
			}
		statics = table.pages.keep_if(|page| page.params.is_empty()).map(|page| Text.json_string(page.path))
		any_params = table.pages.any(|page| !page.params.is_empty())
		lines =
			[
				"## Written by rocx build from the app's routes/: a path for every page, so a link to a page that",
				"## isn't there doesn't compile. Edit the routes, not this file.",
			]
				.concat(if (any_params) ["import pf.Server", ""] else [])
				.concat(["Paths := [].{"])
				.concat(table.pages.sort_with(|a, b| Text.locale_order(a.path, b.path)).join_map(|page| definition(page).append("")))
				.concat([
					"\t## Every page with no params: what a static build writes.",
					"\tall : List(Str)",
					"\tall = [${Str.join_with(statics, ", ")}]",
					"}",
					"",
					"${Routes.marker} the routes: rocx build writes it.",
					"",
				])
		Str.join_with(lines, "\n")
	}

	## The route table the browser navigates by (`Router.app!`'s `routes`, D-040), as JSON: each page
	## in the order `Root` tries them, its path (`/lists/[id]`) and its levels, from the root layout to
	## the page, each its code (§18: the module that renders it, an id the build chose) and the path
	## its file covers (`/lists`: a layout's own params are its path's); a dev build's stories, each a
	## page in the root layout; the error page's code (`null` with none); and the paths of the
	## endpoints that take a POST (`/members/join`, `/lists/[id]`: each `+server.roc` with a `post!`),
	## where the browser sends a form with `fetch` (D-095).
	routes_json : Table, List(Source), List(Placed) -> Str
	routes_json = |table, sources, stories| {
		level = |code, path| "{\"code\":${Text.json_string(code)},\"path\":${Text.json_string(path)}}"
		layout_path = |layout| "/${Str.join_with(layout.parts, "/")}"
		root = table.layouts.keep_if(|layout| layout.dirs.is_empty()).map(|layout| level(layout.module_name, "/"))
		page_json = |path, levels| "{\"path\":${Text.json_string(path)},\"levels\":[${Str.join_with(levels, ",")}]}"
		pages = table.pages.map(|page| page_json(page.path, page.layouts.map(|layout| level(layout.module_name, layout_path(layout))).append(level(page.module_name, page.path))))
		storied = stories.map(|story| page_json("${Routes.stories_path}/${story.id}", root.append(level(story.alias, "${Routes.stories_path}/${story.id}"))))
		error =
			match table.error {
				Some(entry) => Text.json_string(entry.module_name)
				None => "null"
			}
		posts = table.servers.keep_if(|server| Routes.defs_of(sources, server.file).methods.contains(Post)).map(|server| Text.json_string(server.path))
		"{\"pages\":[${Str.join_with(storied.concat(pages), ",")}],\"error\":${error},\"posts\":[${Str.join_with(posts, ",")}]}"
	}

	## What a paged root tells the browser's runtime of the app (`Router.app!`, D-226): no table of its
	## pages, so any path may be one, which the server's document settles; the paths of its endpoints
	## that take a POST (D-095); and, where the app mounts trees (D-167), each tree's path in the
	## order the root tries them and which of them the root is of (none: the app's own), so a path in
	## another tree is the browser's to load, as it is by a table of pages.
	paged_json : Table, List(Source), Told -> Str
	paged_json = |table, sources, told| {
		posts = table.servers.keep_if(|server| Routes.defs_of(sources, server.file).methods.contains(Post)).map(|server| Text.json_string(server.path))
		own =
			match told.tree {
				Some(index) => ",\"tree\":${index.to_str()}"
				None => ""
			}
		trees = if (told.mounted.is_empty()) "" else ",\"trees\":[${Str.join_with(told.mounted.map(|parts| "[${Str.join_with(parts.map(Text.json_string), ",")}]"), ",")}]${own}"
		"{\"posts\":[${Str.join_with(posts, ",")}]${trees}}"
	}

	## What is wrong with the `meta`s an app's layouts are given (D-040): a layout is kept across
	## navigations, given the page's `meta` as it changes, so a layout that takes `meta` is given one
	## type for every page under it. Each of those pages (and, under the root layout, the error page,
	## for a path no page has) defines a `meta`, and those written as records have the same fields.
	meta_problems : Table, List(Source) -> List(Problem)
	meta_problems = |table, sources| {
		takers = table.layouts.keep_if(|layout| Routes.defs_of(sources, layout.file).takes_meta)
		takers.join_map(
			|layout| {
				rooted = layout.dirs.is_empty()
				error =
					match table.error {
						Some(entry) if rooted => [entry]
						_ => []
					}
				under = table.pages.keep_if(|page| page.layouts.any(|each| each.file == layout.file)).concat(error)
				one_type = "routes/${layout.file} takes its page's meta, and is given one type of it for every page under it (D-040)"
				missing =
					under
						.keep_if(|entry| !Routes.defs_of(sources, entry.file).meta)
						.map(|entry| Problem.error(InApp("routes/${entry.file}"), Whole, "defines no meta: ${one_type}, so define one as the others do"))
				no_error =
					match table.error {
						None if rooted => [Problem.error(InApp("routes/${layout.file}"), Whole, "a path no page has is given no meta: ${one_type}, so add routes/+error.rocx with a meta")]
						_ => []
					}
				shaped = under.join_map(
					|entry| {
						defs = Routes.defs_of(sources, entry.file)
						match defs.meta_fields {
							Some(fields) if defs.meta => [{ file: entry.file, fields }]
							_ => []
						}
					},
				)
				# The shape most of them have (the first such, on a tie) is the one the others are told of.
				count = |fields| shaped.keep_if(|each| each.fields == fields).len()
				common = shaped.fold(
					Err(NoShape),
					|best, each| match best {
						Ok(found) if count(found.fields) >= count(each.fields) => best
						_ => Ok(each)
					},
				)
				differing =
					match common {
						Ok(first) =>
							shaped
								.keep_if(|each| each.fields != first.fields)
								.map(|each| Problem.error(InApp("routes/${each.file}"), Whole, "its meta's fields ({ ${Str.join_with(each.fields, ", ")} }) aren't those of routes/${first.file}'s ({ ${Str.join_with(first.fields, ", ")} }): ${one_type}"))
						Err(_) => []
					}
				missing.concat(no_error).concat(differing)
			},
		)
	}

	## `Generated/Root.roc`, for both the server and the browser: the app's page, at the location, as
	## its route's levels (D-040). The root layout is the document; below it, each other layout above
	## the page, then the page, is a level: a keyed part (`Html.switched`, a part made anew when its key changes,
	## D-053), made anew when its key changes (its file, or its own params) and kept while it doesn't.
	## So a navigation keeps the layouts it can, and the query alone changing keeps the page. A layout
	## is given its own params (its directory's) and the page's `meta`, as a getter that follows it.
	## `told`: the build's id, and whether it is a dev build, for `Router.app!` (`Told`). In an app
	## with two or more pages (D-226) it says the page's number as it picks the page
	## (`Router.set_page!`), for the browser's paged root.
	root_module : Table, List(Source), List(Placed), Told -> Str
	root_module = |table, sources, stories, told| Routes.root_written(table, sources, stories, told, Bool.False)

	## `Generated/Paged.roc`, the browser's alone, for an app with two or more pages (D-226): the
	## app's page as `root_module`'s root renders it, level by level, without the table of the app's
	## pages. The server, which matched the request's path, says which page its document is
	## (`Router.page!`), and the page is started from a list (`pages`): a boxed function for each
	## page, in the order of the root's numbers, which answers the page's `meta` and its levels below
	## the root layout from the path, reading its own params from it. A box erases what it holds, so
	## a page's code is reached through its item alone, and what cuts the build by page cuts there.
	## The root layout, the error page and the mounted trees' roots are as the root's.
	paged_module : Table, List(Source), List(Placed), Told -> Str
	paged_module = |table, sources, stories, told| Routes.root_written(table, sources, stories, told, Bool.True)

	## What a root is told beside the app's table: the build's id, and whether it is a dev build,
	## for `Router.app!`; whether a dev build's variants bar is around it (D-209); the mounted trees
	## whose paths the app's own root hands to their roots (D-167: `trees`). And for an app with two
	## or more pages (D-226), the number of the root's first page among all the app's (`first`: the
	## app's own pages come first, then a dev build's stories as one, then each tree's), every
	## mounted tree's path in the order the root tries them, and which of them this root is of
	## (`mounted`, `tree`: the paged root's table has them, for the browser to load a page of
	## another tree).
	Told : { build : Str, dev : Bool, variants : Bool, trees : List({ dir : Str, parts : List(Str) }), first : [Some(U64), None], mounted : List(List(Str)), tree : [Some(U64), None] }

	## What a root is told, from the tests' options: `first` a number or nothing, `mounted` the
	## trees' paths, `tree` a number or nothing; no trees of its own to hand paths to.
	told_from : Value -> Told
	told_from = |options| {
		number = |key| {
			value = Value.field(options, key)
			if (Value.is_null(value)) None else Some(Value.int_or(value, 0).to_u64_wrap())
		}
		{
			build: Value.str_or(Value.field(options, "build"), "0badc0de"),
			dev: Value.bool_or(Value.field(options, "dev"), Bool.False),
			variants: Value.bool_or(Value.field(options, "variants"), Bool.False),
			trees: [],
			first: number("first"),
			mounted: Value.items(Value.field(options, "mounted")).map(|parts| Value.items(parts).map(Value.str)),
			tree: number("tree"),
		}
	}

	## A root as told: `Generated/Root.roc` (`root_module`), or `paged`, `Generated/Paged.roc`
	## (`paged_module`).
	root_written : Table, List(Source), List(Placed), Told, Bool -> Str
	root_written = |table, sources, stories, told, paged| {
		name = if (paged) Routes.paged_name else Routes.root_name
		numbered =
			match told.first {
				Some(_) => Bool.True
				None => Bool.False
			}
		first_number =
			match told.first {
				Some(number) => number
				None => 0
			}
		pages = table.pages
		# Each page's params with their types (D-092): a part that isn't its param's type is no page.
		types = Routes.param_types(table, sources)
		typed_of = |page| Routes.typed_params(types, page.parts, page.params)
		root = table.layouts.find_first(|layout| layout.dirs.is_empty())
		has_root =
			match root {
				Ok(_) => Bool.True
				Err(_) => Bool.False
			}
		root_file =
			match root {
				Ok(found) => found.file
				Err(_) => ""
			}
		# Below the root layout, a page's levels: the layouts above it but the root's, outermost first,
		# then the page itself.
		below = |page| page.layouts.keep_if(|each| each.file != root_file)
		deepest = pages.fold(1, |most, page| if (below(page).len() + 1 > most) below(page).len() + 1 else most)
		deep = deepest > 1
		depth_arg = |depth| if (deep) ", ${depth}" else ""
		depth_param = if (deep) ", depth" else ""
		tag_of = |page| "Page${page.module_name.drop_prefix(Routes.route_prefix).drop_suffix("Page")}"
		pattern_of = |page| if (page.params.is_empty()) tag_of(page) else "${tag_of(page)}(params)"
		metas = table.layouts.any(|layout| Routes.defs_of(sources, layout.file).takes_meta)
		# The page's meta, computed once a navigation, in a memo (`meta!`), which each layout that takes
		# it is given: one place calls `Root.meta`, so --opt=speed inlines every page's meta once.
		meta_of = |file| if (Routes.defs_of(sources, file).takes_meta) "meta!" else "|| {}"
		# Nested layouts that take meta are given the memo through the levels.
		threads = deep and metas
		meta_param = if (threads) ", meta!" else ""
		page_meta = |maybe|
			match maybe {
				Some(entry) => if (Routes.defs_of(sources, entry.file).meta) "${entry.module_name}.meta" else "{}"
				None => "{}"
			}
		# A layout's own params: those its directory names.
		own = |page, layout| typed_of(page).keep_if(|param| param.at < layout.parts.len())
		record_of = |owned| if (owned.is_empty()) "{}" else "{ ${Str.join_with(owned.map(|param| "${param.name}: params.${param.name}"), ", ")} }"
		# A level's key, as Roc: its file, and each of its params as a path's part.
		encoder = |param| if (Routes.squeezed(param.type) == "Str") "encode_segment" else "encode_param"
		key_of = |file, owned| "\"routes/${file}${Str.join_with(owned.map(|param| " ${param.name}=\${Server.${encoder(param)}(params.${param.name})}"), "")}\""
		front =
			match pages.find_first(|page| page.path == "/") {
				Ok(page) => Some(page)
				Err(_) => table.error
			}
		stories_prefix = Text.json_string("${Routes.stories_path}/")
		tags =
			pages
				.map(|page| if (page.params.is_empty()) tag_of(page) else "${tag_of(page)}(${Routes.typed_params_type(typed_of(page))})")
				.concat(if (stories.is_empty()) [] else ["Story(Str)"])
				.append("Missing(Str)")
		route_arms =
			(if (stories.is_empty()) [] else [{ condition: "path.starts_with(${stories_prefix})", made: "Story(path.drop_prefix(${stories_prefix}))" }])
				.concat(
					pages.map(
						|page| {
							typed = typed_of(page)
							made =
								if page.params.is_empty() {
									tag_of(page)
								} else if Routes.is_typed(typed) {
									Routes.params_read(typed, "\t\t\t", Bool.True, "${tag_of(page)}(params)", "Missing(path)")
								} else {
									"${tag_of(page)}(${Routes.params_of(page.params)})"
								}
							{ condition: Routes.matched_by(page.parts, page.params), made }
						},
					),
				)
		route_lines =
			if route_arms.is_empty() {
				["\troute = |path| Missing(path)"]
			} else {
				chain = Str.join_with(route_arms.map_with_index(|arm, i| "${if (i > 0) " else " else ""}if (${arm.condition}) {\n\t\t\t${arm.made}\n\t\t}"), "")
				["\troute = |path| {"]
					.concat(if (pages.is_empty()) [] else ["\t\tsegments = path.split_on(\"/\").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)"])
					.concat(["\t\t${chain} else {\n\t\t\tMissing(path)\n\t\t}", "\t}"])
			}
		# Each story between comments of its own (`Html.story`, D-258), so its test is given its part.
		story_made =
			Str.join_with(stories.map(|story| "if (id == ${Text.json_string(story.id)}) Html.story([Html.component(|| ${if (story.tested) "(${story.alias}.${story.def}.view!)()" else "${story.alias}.${story.def}()"})]) else "), "")
				.concat("${name}.failed(404, \"no story at ${Routes.stories_path}/\${id}\")")
		key_arms =
			pages
				.map(
					|page| {
						levels = below(page)
						chain = Str.join_with(levels.map_with_index(|layout, i| "if (depth == ${(i + 1).to_str()}) ${key_of(layout.file, own(page, layout))} else "), "")
						"${pattern_of(page)} => ${chain}${key_of(page.file, typed_of(page))}"
					},
				)
				.concat(if (stories.is_empty()) [] else ["Story(id) => \"story \${id}\""])
				.append("Missing(path) => \"404 \${path}\"")
		made_arms =
			pages
				.map(
					|page| {
						levels = below(page)
						made_page = "Html.component(|| ${page.module_name}.view!({ params: || ${if (page.params.is_empty()) "{}" else "params"} }))"
						made_layout = |layout, i| "Html.component(|| ${layout.module_name}.view!({ params: || ${record_of(own(page, layout))}, meta: ${meta_of(layout.file)}, children: [Root.level!(route!${meta_param}${depth_arg((i + 2).to_str())})] }))"
						chain = Str.join_with(levels.map_with_index(|layout, i| "if (depth == ${(i + 1).to_str()}) ${made_layout(layout, i)} else "), "")
						"${pattern_of(page)} => ${chain}${made_page}"
					},
				)
				.concat(if (stories.is_empty()) [] else ["Story(id) => ${story_made}"])
				.append("Missing(path) => Root.failed(404, \"nothing at \${path}\")")
		meta_arms =
			pages
				.map(|page| "${if (page.params.is_empty()) tag_of(page) else "${tag_of(page)}(_)"} => ${page_meta(Some(page))}")
				.concat(if (stories.is_empty()) [] else ["Story(_) => ${page_meta(front)}"])
				.append("Missing(_) => ${page_meta(table.error)}")
		# The paged root's levels are given where the app is (`at!`).
		inside = if (paged) "${name}.guarded!([${name}.level!(at!, 0)])" else "Root.guarded!([Root.level!(route!${meta_param}${depth_arg("1")})])"
		top =
			match root {
				Ok(found) => "Html.component(|| ${found.module_name}.view!({ params: || {}, meta: ${meta_of(found.file)}, children: [${inside}] }))"
				Err(_) => "${name}.document([${inside}])"
			}
		story_modules =
			stories
				.fold(
					[],
					|so_far, story|
						match so_far.find_first_index(|each| each.module_path == story.module_path) {
							Ok(i) => so_far.update(i, |each| { ..each, alias: story.alias }) ?? so_far
							Err(_) => so_far.append({ module_path: story.module_path, alias: story.alias })
						},
				)
				.sort_with(|a, b| Text.order("${a.module_path},${a.alias}", "${b.module_path},${b.alias}"))
		error =
			match table.error {
				Some(entry) => "Html.component(|| ${entry.module_name}.view!({ status: || status, problem: || problem }))"
				None => "Html.element(\"main\", [], [Html.element(\"h1\", [], [Html.text(status.to_str())]), Html.element(\"p\", [], [Html.text(problem)])])"
			}
		error_modules =
			match table.error {
				Some(entry) => [entry.module_name]
				None => []
			}
		root_modules =
			match root {
				Ok(found) => [found.module_name]
				Err(_) => []
			}
		modules = Text.sorted(Text.unique(pages.join_map(|page| page.layouts.map(|each| each.module_name).append(page.module_name)).concat(error_modules).concat(root_modules)))
		arms = |list| list.map(|arm| "\t\t\t${arm}")
		# What says the page's number (D-226), in an app with two or more: the server's root says it to
		# the host (`Router.set_page!`), which writes it on the document for the browser's paged root.
		# `view!` reads the route for it once (`untrack!`): the root is kept across navigations, and a
		# read of the memo in its body would have it run again at each (in a browser or on a phone,
		# where saying the number does nothing).
		number_arms =
			pages
				.map_with_index(|page, i| "${if (page.params.is_empty()) tag_of(page) else "${tag_of(page)}(_)"} => ${(first_number + i).to_str()}")
				.concat(if (stories.is_empty()) [] else ["Story(_) => ${(first_number + pages.len()).to_str()}"])
				.append("Missing(_) => Router.no_page")
		number_lines =
			if numbered and !paged {
				[
					"",
					"\t## The page's number among the app's pages (D-226), in the order the browser's paged root lists",
					"\t## them (`Generated/Paged.roc`): `view!` says it to the server (`Router.set_page!`), which writes",
					"\t## it on the page's bootstrap (`data-page`). `Router.no_page` where no page is.",
					"\tnumber : Route -> U64",
					"\tnumber = |at|",
					"\t\tmatch at {",
				]
					.concat(arms(number_arms))
					.concat(["\t\t}"])
			} else {
				[]
			}
		root_middle =
			[
				"\t## Where a path is: a page, with its params${if (stories.is_empty()) "" else "; a dev build's story"}; or no page (`Missing`).",
				"\tRoute : [${Str.join_with(tags, ", ")}]",
				"",
				"\t## The route a path is at, matched as `Routes` matches it, the fixed parts first.",
				"\troute : Str -> Route",
			]
				.concat(route_lines)
				.concat(number_lines)
				.concat(
					if metas {
						[
							"",
							"\t## The page's `meta`, which each layout that takes it is given: one type for all of them.",
							"\tmeta = |at|",
							"\t\tmatch at {",
						]
							.concat(arms(meta_arms))
							.concat(["\t\t}"])
					} else {
						[]
					},
				)
				.concat([
					"",
					"\t## The key of the route's level ${if (deep) "at `depth` below the root layout (1: the one just below it)" else "below the root layout"}:",
					"\t## the file of its layout or page, and its own params. The level is made anew when it changes.",
					"\tkey : Route${if (deep) ", U64" else ""} -> Str",
					"\tkey = |at${depth_param}|",
					"\t\tmatch at {",
				])
				.concat(arms(key_arms))
				.concat([
					"\t\t}",
					"",
					"\t## The level ${if (deep) "at `depth` below the root layout" else "below the root layout"}: a keyed part, made anew when its key changes, kept while it doesn't.",
				])
				.concat(if (threads) [] else ["\tlevel! : (() => Route)${if (deep) ", U64" else ""} => Html"])
				.concat([
					"\tlevel! = |route!${meta_param}${depth_param}| Html.switched(|| Ok(Root.key(route!()${depth_param})), || Root.made!(route!${meta_param}${depth_param}), Html.empty())",
					"",
					"\t## What the level is, made: a layout, given its own params, the page's meta and the next level; or",
					"\t## the page, given its params.",
				])
				.concat(if (threads) [] else ["\tmade! : (() => Route)${if (deep) ", U64" else ""} => Html"])
				.concat([
					"\tmade! = |route!${meta_param}${depth_param}|",
					"\t\tmatch route!() {",
				])
				.concat(arms(made_arms))
				.concat(["\t\t}", ""])
		# ---- The paged root's (D-226) ----
		# A layout below the root layout that takes the page's meta is given a memo of it, of its own
		# (`with_meta!`). The levels' type names no meta so: a list whose type had the meta getter's in it
		# is one the compiler makes twice, once for the keys and once for what makes the levels (each
		# use gives the getter's type as far as it knows it), and every page's function with it.
		layout_made = |page, layout| {
			view = |meta| "${layout.module_name}.view!({ params: || ${record_of(own(page, layout))}, meta: ${meta}, children: below })"
			if (Routes.defs_of(sources, layout.file).takes_meta) "|below| Html.component(|| ${name}.with_meta!(|meta!| ${view("meta!")}))" else "|below| Html.component(|| ${view("|| {}")})"
		}
		nested_meta = pages.any(|page| below(page).any(|layout| Routes.defs_of(sources, layout.file).takes_meta))
		# A page as its item of the list answers it, its lines at `tabs`: its meta, where a layout takes
		# one, and its levels below the root layout.
		page_record = |tabs, meta, levels|
			["${tabs}{"]
				.concat(if (metas) ["${tabs}\tmeta: ${page_meta(meta)},"] else [])
				.concat(["${tabs}\tlevels: ["])
				.concat(levels.map(|level| "${tabs}\t\t${level},"))
				.concat(["${tabs}\t],", "${tabs}}"])
		level_of = |key, make| "{ key: ${key}, make: Box.box(${make}) }"
		paged_levels = |page|
			below(page)
				.map(|layout| level_of(key_of(layout.file, own(page, layout)), layout_made(page, layout)))
				.append(level_of(key_of(page.file, typed_of(page)), "|_| Html.component(|| ${page.module_name}.view!({ params: || ${if (page.params.is_empty()) "{}" else "params"} }))"))
		segments_line = "segments = path.split_on(\"/\").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)"
		# A page's item: a boxed function of the path, which reads the page's params from it (a part
		# that isn't its param's type is no page, D-092: the server said none, so it never is).
		paged_entry = |page| {
			typed = typed_of(page)
			said = "\t\t# ${page.path} (routes/${page.file})"
			if page.params.is_empty() {
				[said, "\t\tBox.box(", "\t\t\t|_| {"]
					.concat(page_record("\t\t\t\t", Some(page), paged_levels(page)))
					.concat(["\t\t\t},", "\t\t),"])
			} else if Routes.is_typed(typed) {
				made = Str.join_with(page_record("\t\t\t\t\t\t", Some(page), paged_levels(page)), "\n").drop_prefix("\t\t\t\t\t\t")
				[said, "\t\tBox.box(", "\t\t\t|path| {", "\t\t\t\t${segments_line}", "\t\t\t\t${Routes.params_read(typed, "\t\t\t\t", Bool.True, made, "${name}.missing(path)")}", "\t\t\t},", "\t\t),"]
			} else {
				[said, "\t\tBox.box(", "\t\t\t|path| {", "\t\t\t\t${segments_line}", "\t\t\t\tparams = ${Routes.params_of(page.params)}"]
					.concat(page_record("\t\t\t\t", Some(page), paged_levels(page)))
					.concat(["\t\t\t},", "\t\t),"])
			}
		}
		story_entry =
			if stories.is_empty() {
				[]
			} else {
				["\t\t# A dev build's stories (${Routes.stories_path}/<id>)", "\t\tBox.box(", "\t\t\t|path| {", "\t\t\t\tid = path.drop_prefix(${stories_prefix})"]
					.concat(page_record("\t\t\t\t", front, [level_of("\"story \${id}\"", "|_| ${story_made}")]))
					.concat(["\t\t\t},", "\t\t),"])
			}
		page_got = if (first_number == 0) "List.get(${name}.pages, at.number)" else "(if (at.number < ${first_number.to_str()}) Err(OutOfBounds) else List.get(${name}.pages, at.number - ${first_number.to_str()}))"
		# The app's own list, or a mounted tree's (D-167), which is told which tree it is of.
		own_list =
			match told.tree {
				Some(_) => Bool.False
				None => Bool.True
			}
		# A page's type. With a meta, whose type is the app's own, that part is left to the compiler
		# (`_`); the list is annotated all the same: one that isn't is no data in the build but made
		# by code where it is used, and what cuts a build by page finds no list.
		page_type = if (metas) "{ meta : _, levels : List(Level) }" else "Page"
		paged_middle =
			[
				"\t## Where the app is: the number of the page its document names (`Router.page!`), and its path.",
				"\tAt : { number : U64, path : Str }",
				"",
			]
				.concat([
					"\t## A level below the root layout: its key (its file, and its own params), and what makes it,",
					"\t## given the level below it (a layout's children).",
					"\tLevel : { key : Str, make : Box(List(Html) -> Html) }",
					"",
				])
				.concat(
					if metas {
						[]
					} else {
						[
							"\t## A page: its levels below the root layout, the outermost first, the page itself last.",
							"\tPage : { levels : List(Level) }",
							"",
						]
					},
				)
				.concat([
					"\t## The app's pages, in the order of their numbers (`Root.number`): for each a boxed function, which",
					"\t## answers the page from its path (its levels, each with its key and what makes it; its `meta`,",
					"\t## where a layout takes one), reading the page's own params from it. Then `last`.",
				])
				.concat(["\tpages : List(Box(Str -> ${page_type}))"])
				.concat(["\tpages = ["])
				.concat(pages.join_map(paged_entry))
				.concat(story_entry)
				.concat([
					"\t\t${name}.last,",
					"\t]",
					"",
					"\t## The page where the app is: the one its document names, or the error page (404) where it names",
					"\t## none.",
				])
				.concat(["\tpage : At -> ${page_type}"])
				.concat([
					"\tpage = |at|",
					"\t\tmatch ${page_got} {",
					"\t\t\tOk(found) => Box.unbox(found)(at.path)",
					"\t\t\tErr(_) => ${name}.missing(at.path)",
					"\t\t}",
					"",
					"\t## No page: the error page (404), as a page of one level.",
				])
				.concat(["\tmissing : Str -> ${page_type}"])
				.concat(["\tmissing = |path| {"])
				.concat(page_record("\t\t", table.error, [level_of("\"404 \${path}\"", "|_| ${name}.failed(404, \"nothing at \${path}\")")]))
				.concat([
					"\t}",
					"",
				])
				.concat(
					if own_list {
						[
							"\t## The list's last item, which nothing calls. It names one text: what cuts the build by page",
							"\t## finds the list by it, and the items before it are the pages, from 0.",
						]
					} else {
						[
							"\t## The list's last item, which nothing calls. It names a text, and the number of the list's",
							"\t## first page: what cuts a build by page can find a mounted tree's list by it (D-167).",
						]
					},
				)
				.concat(["\tlast : Box(Str -> ${page_type})"])
				.concat(["\tlast = Box.box(", "\t\t|_| {"])
				.concat(page_record("\t\t\t", table.error, [level_of(Text.json_string(if (own_list) Routes.pages_mark else "${Routes.tree_pages_mark} ${first_number.to_str()}"), "|_| Html.empty()")]))
				.concat([
					"\t\t},",
					"\t)",
					"",
					"\t## The key of the page's level at `depth` below the root layout (0: the one just below it): the",
					"\t## file of its layout or page, and its own params; past the page's levels, the page's own. The",
					"\t## level is made anew when it changes.",
				])
				.concat(["\tkey : At, U64 -> Str"])
				.concat([
					"\tkey = |at, depth| {",
					"\t\tlevels = ${name}.page(at).levels",
					"\t\tmatch List.get(levels, depth) {",
					"\t\t\tOk(level) => level.key",
					"\t\t\tErr(_) =>",
					"\t\t\t\tmatch List.last(levels) {",
					"\t\t\t\t\tOk(level) => level.key",
					"\t\t\t\t\tErr(_) => \"\"",
					"\t\t\t\t}",
					"\t\t}",
					"\t}",
					"",
					"\t## The level at `depth` below the root layout: a keyed part, made anew when its key changes, kept while it doesn't.",
				])
				.concat([
					"\tlevel! : (() => At), U64 => Html",
					"\tlevel! = |at!, depth| Html.switched(|| Ok(${name}.key(at!(), depth)), || ${name}.made!(at!, depth), Html.empty())",
					"",
					"\t## What the level is, made: a layout, given its own params, the page's meta and the next level; or",
					"\t## the page, given its params.",
				])
				.concat([
					"\tmade! : (() => At), U64 => Html",
					"\tmade! = |at!, depth|",
					"\t\tmatch List.get(${name}.page(at!()).levels, depth) {",
					"\t\t\tOk(level) => Box.unbox(level.make)([${name}.level!(at!, depth + 1)])",
					"\t\t\tErr(_) => Html.empty()",
					"\t\t}",
					"",
				])
				.concat(
					if nested_meta {
						[
							"\t## A layout below the root layout that takes the page's meta, made with a memo of it, its own:",
							"\t## kept while its pages change, it is given the next page's.",
							"\twith_meta! = |layout!| {",
							"\t\tmeta! = Solid.create_memo!(|| ${name}.page({ number: Router.page!(), path: Router.location!().path }).meta)",
							"\t\tlayout!(meta!)",
							"\t}",
							"",
						]
					} else {
						[]
					},
				)
		# The paged root reads the path's parts for a page's params and for its mounted trees.
		needs_server = if (paged) pages.any(|page| !page.params.is_empty()) or !told.trees.is_empty() else !(pages.is_empty() and told.trees.is_empty())
		lines =
			(
				if paged {
					[
						"## Written by rocx build from the app's routes/, for the browser alone (D-226): the app's page as",
						"## Generated/Root.roc renders it, level by level, without the table of the app's pages. The server,",
						"## which matched the request's path, says which page its document is (`Router.page!`), and the page",
						"## is started from a list (`pages`): a boxed function for each page, which answers its levels from",
						"## the path. What a page reaches is reached through its item alone, so a build can be cut by page.",
						"## Edit the files in routes/, not this one.",
					]
				} else {
					[
						"## Written by rocx build from the app's routes/: the app's page, for the server, which renders it for",
						"## a request, and for the browser, which hydrates it and navigates: the page at where it is, in the",
						"## +layout.rocx files above it, or +error.rocx where no page is, or where a page failed. Edit those",
						"## files, not this one.",
					]
				}
			)
				.concat(["import pf.Html", "import pf.Router", "import pf.Solid"])
				.concat(if (needs_server) ["import pf.Server"] else [])
				.concat(if (pages.any(|page| Routes.is_typed(typed_of(page)))) ["import pf.Endpoint"] else [])
				.concat(["import pf.Errored", "import pf.HttpStatusCode"])
				.concat(if (told.variants) ["import pf.Variants"] else [])
				.concat(modules.map(|module_name| "import ${module_name}"))
				.concat(told.trees.map(|tree| "import ${tree.dir}/${name} as ${tree.dir}${name}"))
				.concat(story_modules.map(|each| "import ../${each.module_path} as ${each.alias}"))
				.concat(if (has_root) [] else ["import Styles"])
				.concat(["", "${name} := [].{"])
				.concat(
					if paged {
						[
							"\t## The page at where it is, in its layouts: the root layout around the levels below it (`level!`),",
							"\t## the error page for a failure nothing else catches, and the error page (404) where no page is,",
							"\t## as Generated/Root.roc's. Where the app is (`at!`) is a memo of the page's number and the path,",
							"\t## so what reads it follows a navigation, and the root layout is kept. The app first, for the runtime.",
						]
					} else {
						[
							"\t## The page at where it is (`Router.location!`: the request's path on the server; in the browser,",
							"\t## the page's, without the base), in its layouts: the root layout around the levels below it",
							"\t## (`level!`), the error page for a failure nothing else catches (a read its endpoint refused with",
							"\t## a 4xx, that status; else 500), and the error page (404) where no page is. The route is a memo",
							"\t## of the location, so what reads it follows a navigation, and the root layout is kept. The app first, for the runtime.",
						]
					},
				)
				.concat(
					if told.trees.is_empty() {
						[]
					} else {
						# A mounted tree's pages are in its own root layout, and the browser navigates by its own table
						# (D-167): which tree the page is in is a memo of the location, the same for every navigation the
						# page's table has (a link to another tree's page loads its document).
						chain = Str.join_with(told.trees.map(|tree| "if (tree!() == ${Text.json_string(tree.dir)}) {\n\t\t\t${tree.dir}${name}.view!()\n\t\t} else "), "")
						[
							"\tview! : () => Html",
							"\tview! = || {",
							"\t\ttree! = Solid.create_memo!(|| ${name}.tree(Router.location!().path))",
							"\t\t${chain}{\n\t\t\t${name}.own!()\n\t\t}",
							"\t}",
							"",
							"\t## Which mounted tree (D-167) a path is in: its folder under Generated/, or \"\" for the app's own.",
							"\ttree : Str -> Str",
							"\ttree = |path| {",
							"\t\tsegments = path.split_on(\"/\").keep_if(|segment| !segment.is_empty()).map(Server.decode_segment)",
							"\t\t${Str.join_with(told.trees.map(|tree| "if (segments.take_first(${tree.parts.len().to_str()}) == [${Str.join_with(tree.parts.map(Text.json_string), ", ")}]) {\n\t\t\t${Text.json_string(tree.dir)}\n\t\t} else "), "")}{\n\t\t\t\"\"\n\t\t}",
							"\t}",
							"",
							"\t## The app's own page, outside its mounted trees.",
						]
					},
				)
				.concat([
					"\t${if (told.trees.is_empty()) "view!" else "own!"} : () => Html",
					"\t${if (told.trees.is_empty()) "view!" else "own!"} = || {",
					"\t\tRouter.app!({ build: ${name}.build, dev: ${if (told.dev) "Bool.True" else "Bool.False"}, routes: ${name}.routes })",
				])
				.concat(if (paged) ["\t\tat! = Solid.create_memo!(|| { number: Router.page!(), path: Router.location!().path })"] else ["\t\troute! = Solid.create_memo!(|| Root.route(Router.location!().path))"])
				.concat(if (!metas) [] else if (paged) ["\t\tmeta! = Solid.create_memo!(|| ${name}.page(at!()).meta)"] else ["\t\tmeta! = Solid.create_memo!(|| Root.meta(route!()))"])
				.concat(if (numbered and !paged) ["\t\tRouter.set_page!(Root.number(Solid.untrack!(route!)))"] else [])
				.concat(["\t\t${top}", "\t}", ""])
				.concat(if (paged) paged_middle else root_middle)
				.concat([
					"\t## What is inside the root layout: when it fails and nothing in it catches that, the error page,",
					"\t## its status the failure's (`status_of`), and why (`Errored.text`).${if (told.variants) " In a" else ""}",
				])
				.concat(if (told.variants) ["\t## dev build of an app with variants, in Variants.root!, whose bar switches them in place (D-209)."] else [])
				.concat([
					"\tguarded! : List(Html) => Html",
					if !told.variants {
						"\tguarded! = |children| Errored.view!({ fallback: |failure, _retry| ${name}.failed(${name}.status_of(failure), Errored.text(failure)), children: children })"
					} else {
						"\tguarded! = |children| Variants.root!([Errored.view!({ fallback: |failure, _retry| ${name}.failed(${name}.status_of(failure), Errored.text(failure)), children: children })])"
					},
					"",
					"\t## The status a failure answers the error page with: a refused read's 4xx (404 for data that",
					"\t## isn't there, as for a path no page has), else 500.",
					"\tstatus_of : Errored.Failure -> U16",
					"\tstatus_of = |failure|",
					"\t\tmatch failure {",
					"\t\t\tRefused({ status, .. }) if status >= 400 and status <= 499 => status",
					"\t\t\t_ => 500",
					"\t\t}",
					"",
					"\t## The build's id: a hash of what the app is built from, on each page's bootstrap (`data-build`).",
					"\tbuild : Str",
					"\tbuild = ${Text.json_string(told.build)}",
					"",
				])
				.concat(
					if paged {
						[
							"\t## What the browser's runtime is told of the app (`Router.app!`): no table of its pages (the",
							"\t## document names the page), the paths of its endpoints that take a POST (D-095), and its mounted",
							"\t## trees' paths, where it has any (D-167).",
							"\troutes : Str",
							"\troutes = ${Text.roc_string(Routes.paged_json(table, sources, told))}",
						]
					} else {
						[
							"\t## The app's pages, as the browser navigates by them (`Router.app!`): each page's path and its",
							"\t## levels' code, from the root layout to the page.",
							"\troutes : Str",
							"\troutes = ${Text.roc_string(Routes.routes_json(table, sources, stories))}",
						]
					},
				)
				.concat([
					"",
					"\t## The error page for `status` (404: no page is here, or its data isn't; 500: the page failed),",
					"\t## which the server answers with (`<HttpStatusCode>`), and why.",
					"\tfailed : U16, Str -> Html",
					"\tfailed = |status, problem| Html.join([Html.component(|| HttpStatusCode.view!({ code: status })), ${error}])",
				])
				.concat(
					if has_root {
						[]
					} else {
						[
							"",
							"\t## The document, for an app with no root layout (routes/+layout.rocx).",
							"\tdocument : List(Html) -> Html",
							"\tdocument = |children|",
							"\t\tHtml.join(",
							"\t\t\t[",
							"\t\t\t\tHtml.doctype(),",
							"\t\t\t\tHtml.element(\"html\", [Html.attr(\"lang\", \"en\")], [",
							"\t\t\t\t\tHtml.element(\"head\", [], [Html.void(\"meta\", [Html.attr(\"charset\", \"utf-8\")]), Html.void(\"meta\", [Html.attr(\"name\", \"viewport\"), Html.attr(\"content\", \"width=device-width, initial-scale=1\")]), Styles.style]),",
							"\t\t\t\t\tHtml.element(\"body\", [], children),",
							"\t\t\t\t]),",
							"\t\t\t],",
							"\t\t)",
						]
					},
				)
				.concat(["}", "", "${Routes.marker} the routes: rocx build writes it.", ""])
		Str.join_with(lines, "\n")
	}

	# ---- mounted trees (D-167) ----

	## A package's route tree an app mounts (`+mount.roc`, D-167): the mount; the folder under
	## Generated/ its modules are written in (`AdminJobs`, from the mount's path: `tree_dir`); its
	## route files' folder (the package's `Jobs/routes/`, for `mount = Jobs.mount(…)` with
	## `import admin.Jobs`); its package, as the app's header names it (`named`) and as the tree's
	## files import it (`own`, its folder's name); its table, its paths under the mount's
	## (`shifted`); and what its route files define.
	Tree : { mount : Layout, dir : Str, routes : Str, named : Str, own : Str, table : Table, sources : List(Source) }

	## The folder under Generated/ a mount's tree is written in: its path's words (`/admin/jobs`:
	## `AdminJobs`).
	tree_dir : Layout -> Str
	tree_dir = |mount| Routes.pascal(mount.name)

	## Whether a request's `segments` are at the mount's path or under it, as Roc.
	mounted_by : Layout -> Str
	mounted_by = |mount| "segments.take_first(${mount.parts.len().to_str()}) == [${Str.join_with(mount.parts.map(Text.json_string), ", ")}]"

	## The module a mount's `mount` calls (`Jobs`, for `mount = Jobs.mount({ … })`), and the package
	## its import names it from (`admin`, for `import admin.Jobs`). `Unmounted` says what is missing.
	mounted_module : Str -> Try({ from : Str, name : Str }, [Unmounted(Str)])
	mounted_module = |source| {
		lines = Text.lines(source)
		said = "a mount says which package's tree it mounts: `mount = Jobs.mount({ … })`, with `import admin.Jobs`"
		value =
			match lines.find_first(|line| line.starts_with("mount =")) {
				Ok(line) => Text.trim(line.drop_prefix("mount ="))
				Err(_) => return Err(Unmounted("defines no mount: ${said}"))
			}
		bytes = value.to_utf8()
		module_end = Text.run_end(bytes, 0, Text.is_alnum)
		if module_end == 0 or !Text.is_upper(Text.at(bytes, 0)) or Text.at(bytes, module_end) != '.' {
			return Err(Unmounted("mount = ${value}: ${said}"))
		}
		name = Text.cut(bytes, 0, module_end)
		imported =
			lines.keep_oks(
				|line|
					if line.starts_with("import ") {
						word = Routes.first_word(Text.trim(line.drop_prefix("import ")))
						if (word.ends_with(".${name}") and Routes.package_name(word)) Ok(word.drop_suffix(".${name}")) else Err(Other)
					} else {
						Err(NotImport)
					},
			)
		match imported.first() {
			Ok(from) => Ok({ from, name })
			Err(_) => Err(Unmounted("mounts ${name}, which it doesn't import from a package: `import admin.${name}`"))
		}
	}

	## The main.roc of the package an app's header names `name` (`admin`), from the app's
	## directory: main.roc's header, or another app header's; "" when none names it by a path.
	package_path! : Str, Str => Str
	package_path! = |dir, name| {
		for entry in Fs.entries!(dir) {
			if entry.ends_with(".roc") and !Fs.is_dir!(Fs.join([dir, entry])) {
				match Header.app_header(Fs.read_or_empty!(Fs.join([dir, entry])), Bool.False) {
					Ok(header) =>
						match Header.named_paths(header, Bool.False).find_first(|each| each.name == name) {
							Ok(each) if each.path.starts_with("./") or each.path.starts_with("../") => return Fs.resolve(dir, [each.path])
							_ => {}
						}
					Err(_) => {}
				}
			}
		}
		""
	}

	## The trees an app's mounts mount (D-167), from its directory and its table: each mount's
	## package as the app's header names it, its tree's route files (the package's
	## `<Module>/routes/`), their table under the mount's path, and what each defines. A tree has
	## its own root layout when it has pages (the whole document: the app's layouts don't reach into
	## it), no middleware in its own folder (the app's folders guard the mount) and no mounts of its
	## own. `Problem` says what is wrong, at the mount's file or the tree's.
	trees! : Str, Table => Try(List(Tree), [Problem(Problem)])
	trees! = |dir, table| {
		var $trees = []
		for mount in table.mounts {
			file = "routes/${mount.file}"
			named =
				match Routes.mounted_module(Fs.read_or_empty!(Fs.join([dir, "routes"].concat(mount.file.split_on("/"))))) {
					Ok(found) => found
					Err(Unmounted(why)) => return Err(Problem(Problem.error(InApp(file), Whole, why)))
				}
			package_main = Routes.package_path!(dir, named.from)
			if package_main.is_empty() {
				return Err(Problem(Problem.error(InApp(file), Whole, "mounts ${named.from}.${named.name}, and the app's header names no package ${named.from} by its path")))
			}
			routes = Fs.join([Fs.dirname(package_main), named.name, "routes"])
			shown = Fs.relative(dir, routes)
			if !Fs.is_dir!(routes) {
				return Err(Problem(Problem.error(InApp(file), Whole, "mounts ${named.from}.${named.name}, whose tree (${shown}/) isn't there")))
			}
			# A problem in the tree is at its file there, and says which mount it is the tree of. The
			# tree's table names its files as `routes/…`: those are named from the app instead.
			mounted = " (the tree ${file} mounts)"
			in_tree = |name| Path(Fs.join([routes].concat(name.split_on("/"))))
			own =
				match Routes.route_table(Routes.find_route_files!(routes)) {
					Ok(made) => made
					Err(Problem(why)) => return Err(Problem(Problem.under(why, Fs.dirname(routes)).reworded(|reason| "${reason.replace_each("routes/", "${shown}/")}${mounted}")))
				}
			match own.mounts.first() {
				Ok(inner) => return Err(Problem(Problem.error(in_tree(inner.file), Whole, "a tree mounts no tree of its own, for now${mounted}")))
				Err(_) => {}
			}
			match own.middlewares.find_first(|each| each.dirs.is_empty()) {
				Ok(_) => return Err(Problem(Problem.error(in_tree("+middleware.roc"), Whole, "a tree's own folder has no middleware: the app's folders guard the mount (a +middleware.roc beside ${file}), and a folder inside the tree may have its own${mounted}")))
				Err(_) => {}
			}
			# Said at the mount: the tree's folder is no file to show it at.
			if !own.pages.is_empty() and !own.layouts.any(|layout| layout.dirs.is_empty()) {
				return Err(Problem(Problem.error(InApp(file), Whole, "mounts ${named.from}.${named.name}, whose tree (${shown}/) has pages and no root layout: a tree with pages has its own, +layout.rocx, the whole document (the app's layouts don't reach into it)")))
			}
			var $sources = []
			for each in Routes.routed_files(own) {
				$sources = $sources.append({ file: each, defs: Routes.definitions(Fs.read_or_empty!(Fs.join([routes].concat(each.split_on("/"))))) })
			}
			$trees = $trees.append({ mount, dir: Routes.tree_dir(mount), routes, named: named.from, own: Fs.basename(Fs.dirname(package_main)), table: Routes.shifted(own, mount.parts), sources: $sources })
		}
		Ok($trees)
	}

	## A tree's table with its paths under the mount's `under` (`/` is `/admin/jobs`): its pages',
	## endpoints', layouts' and paths' parts start with the mount's, and their params' places move
	## along. Their names (Api's and Paths') and modules stay the tree's own.
	shifted : Table, List(Str) -> Table
	shifted = |table, under| {
		n = under.len()
		path_of = |parts| "/${Str.join_with(parts, "/")}"
		moved_param = |param| { name: param.name, at: param.at + n }
		moved_layout = |layout| { ..layout, parts: under.concat(layout.parts) }
		moved_entry = |entry| { ..entry, parts: under.concat(entry.parts), path: path_of(under.concat(entry.parts)), params: entry.params.map(moved_param), layouts: entry.layouts.map(moved_layout) }
		moved_maybe = |maybe|
			match maybe {
				Some(entry) => Some(moved_entry(entry))
				None => None
			}
		error =
			match table.error {
				Some(entry) => Some({ ..entry, layouts: entry.layouts.map(moved_layout) })
				None => None
			}
		paths = table.paths.map(|at| { ..at, parts: under.concat(at.parts), path: path_of(under.concat(at.parts)), params: at.params.map(moved_param), page: moved_maybe(at.page), server: moved_maybe(at.server) })
		{ ..table, pages: table.pages.map(moved_entry), servers: table.servers.map(moved_entry), layouts: table.layouts.map(moved_layout), middlewares: table.middlewares.map(moved_layout), error, paths }
	}

	## A tree's `Generated/<Tree>/Routes.roc`: `routes_module`'s for its table, its pages rendered by the
	## app's `Root` (which renders the tree's, by the path), so the server's render and the browser's
	## hydration go one way.
	tree_routes_module : Tree, Bool -> Str
	tree_routes_module = |tree, asked_pages|
		Routes.routes_module(tree.table, tree.sources, None, asked_pages)
			.replace_first("\nimport ${Routes.root_name}\n", "\nimport ../${Routes.root_name}\n")
			.replace_first("## Written by rocx build from the app's routes/", "## Written by rocx build from the tree routes/${tree.mount.file} mounts")

	## A tree's `Generated/<Tree>/Mount.roc` (D-167): where the app mounts it, and what its
	## `+mount.roc` gives it (its `mount`), for the tree's server code. The server's alone.
	mount_module : Tree -> Str
	mount_module = |tree|
		Str.join_with(
			[
				"## Written by rocx build from routes/${tree.mount.file}: where the app mounts this tree, and what",
				"## it gives it (its `mount`), for the tree's endpoints. The server's alone. Edit that file, not this one.",
				"import ../${tree.mount.module_name}",
				"",
				"Mount := [].{",
				"\t## Where the app mounts the tree.",
				"\tpath : Str",
				"\tpath = ${Text.json_string("/${Str.join_with(tree.mount.parts, "/")}")}",
				"",
				"\t## What routes/${tree.mount.file} gives the tree (its `mount`).",
				"\tconfig = ${tree.mount.module_name}.mount",
				"}",
				"",
				"${Routes.marker} the routes: rocx build writes it.",
				"",
			],
			"\n",
		)

	## A tree's route file's relative imports (D-167), written as the module rocx makes of it at `out`
	## has them (`tree_route_module` moves none again): one of its generated modules (`import
	## ../Generated/Api`, a path to the tree's own `Generated/`, beside its `routes/`) as the app's,
	## `Generated/<Tree>/` for those rocx writes for each tree (Api, Paths, Mount, and Styles, its own
	## stylesheet) and `Generated/` for the rest; any other, from `out`. `source`, its file at `path`
	## (absolute), the tree's `routes` folder, the app's directory (`home`) and the tree's folder under
	## Generated/. (Never a path from the tree's file to the app's: it would go through the app's
	## folders, whose names an import can't always say.)
	tree_imports : Str, { path : Str, out : Str, routes : Str, home : Str, dir : Str } -> Str
	tree_imports = |source, at| {
		own = Fs.join([Fs.dirname(at.routes), Routes.generated_dir])
		Str.join_with(
			Text.lines(source).map(
				|line|
					match Routes.import_target(line) {
						Ok(imported) if !Routes.package_name(imported.target) => {
							target = Fs.resolve(Fs.dirname(at.path), [imported.target])
							name = Fs.basename(target)
							place =
								if Fs.dirname(target) != own {
									target
								} else if ["Api", "Paths", "Mount", "Styles"].contains(name) {
									Fs.join([at.home, Routes.generated_dir, at.dir, name])
								} else {
									Fs.join([at.home, Routes.generated_dir, name])
								}
							"import ${Fs.relative(Fs.dirname(at.out), place)}${imported.rest}"
						}
						_ => line
					},
			),
			"\n",
		)
	}

	# ---- jobs, actors, migrations ----

	## Where each line starts that a match may begin at, from `from` on (after `\n` or `\r`).
	line_starts_from : List(U8), U64 -> List(U64)
	line_starts_from = |bytes, from| {
		var $starts = if (from == 0) [0] else []
		var $i = if (from == 0) 0 else from - 1
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if (c == '\n' or c == '\r') and $i + 1 >= from {
				$starts = $starts.append($i + 1)
			}
			$i = $i + 1
		}
		$starts
	}

	## A definition's head at `start`: its indentation, its name, and where `=` and the spaces after it end.
	definition_head : List(U8), U64 -> Try({ indent : Str, define : Str, after : U64 }, [NoMatch])
	definition_head = |bytes, start| {
		indent_end = Text.run_end(bytes, start, |b| b == ' ' or b == '\t')
		c = Text.at(bytes, indent_end)
		if !(Text.is_lower(c) or c == '_') or indent_end >= bytes.len() {
			return Err(NoMatch)
		}
		name_end = Text.run_end(bytes, indent_end + 1, Text.is_word)
		equals = Text.run_end(bytes, name_end, |b| b == ' ' or b == '\t')
		if Text.at(bytes, equals) != '=' or equals >= bytes.len() {
			return Err(NoMatch)
		}
		Ok({ indent: Text.cut(bytes, start, indent_end), define: Text.cut(bytes, indent_end, name_end), after: Text.run_end(bytes, equals + 1, |b| b == ' ' or b == '\t') })
	}

	## A quoted name at `at` (`"…"`, at least a character, to the next quote): it, and where it ends.
	quoted_at : List(U8), U64 -> Try({ text : Str, end : U64 }, [NoMatch])
	quoted_at = |bytes, at| {
		if Text.at(bytes, at) != '"' or at >= bytes.len() {
			return Err(NoMatch)
		}
		match Text.index_of_byte(bytes, '"', at + 1) {
			Ok(close) if close > at + 1 => Ok({ text: Text.cut(bytes, at + 1, close), end: close + 1 })
			_ => Err(NoMatch)
		}
	}

	## A job's definition at `start`, its name the `name` of the record it starts with:
	## `^([ \t]*)([a-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*Job\.define\(\s*\{[^}]*?\bname\s*:\s*"([^"]+)"`.
	job_at : List(U8), U64 -> Try({ indent : Str, define : Str, name : [Some(Str), None], thunk : Bool, end : U64 }, [NoMatch])
	job_at = |bytes, start| {
		head = Routes.definition_head(bytes, start)?
		call = "Job.define(".to_utf8()
		if !Text.starts_with_at(bytes, call, head.after) {
			return Err(NoMatch)
		}
		opened = Text.skip_space(bytes, head.after + call.len())
		if Text.at(bytes, opened) != '{' or opened >= bytes.len() {
			return Err(NoMatch)
		}
		# The record's `name:` field, wherever it is in the record (before its first `}`).
		close = Text.index_of_byte(bytes, '}', opened) ?? bytes.len()
		var $at = opened + 1
		var $found = Err(NoMatch)
		while $at < close and $found == Err(NoMatch) {
			if Text.starts_with_at(bytes, "name".to_utf8(), $at) and !Text.is_word(Text.at(bytes, $at - 1)) {
				colon = Text.skip_space(bytes, $at + 4)
				if Text.at(bytes, colon) == ':' {
					$found = Routes.quoted_at(bytes, Text.skip_space(bytes, colon + 1))
				}
			}
			$at = $at + 1
		}
		quoted = $found?
		Ok({ indent: head.indent, define: head.define, name: Some(quoted.text), thunk: Bool.False, end: quoted.end })
	}

	## A test at `start` (D-218): `^([ \t]*)([a-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*Test\.define\(\s*"([^"]+)"`.
	test_at : List(U8), U64 -> Try({ indent : Str, define : Str, name : [Some(Str), None], thunk : Bool, end : U64 }, [NoMatch])
	test_at = |bytes, start| {
		head = Routes.definition_head(bytes, start)?
		call = "Test.define(".to_utf8()
		if !Text.starts_with_at(bytes, call, head.after) {
			return Err(NoMatch)
		}
		quoted = Routes.quoted_at(bytes, Text.skip_space(bytes, head.after + call.len()))?
		Ok({ indent: head.indent, define: head.define, name: Some(quoted.text), thunk: Bool.False, end: quoted.end })
	}

	## A kind of actor's name at `start` (D-068: a kind is a type, with `name` and `initial`):
	## `^([ \t]*)name[ \t]*=[ \t]*\|\{\}\|\s*"([^"]+)"`.
	actor_at : List(U8), U64 -> Try({ indent : Str, define : Str, name : [Some(Str), None], thunk : Bool, end : U64 }, [NoMatch])
	actor_at = |bytes, start| {
		head = Routes.definition_head(bytes, start)?
		if head.define != "name" or !Text.starts_with_at(bytes, "||".to_utf8(), head.after) {
			return Err(NoMatch)
		}
		quoted = Routes.quoted_at(bytes, Text.skip_space(bytes, head.after + 2))?
		Ok({ indent: head.indent, define: head.define, name: Some(quoted.text), thunk: Bool.False, end: quoted.end })
	}

	## A method of a kind of actor at `start`: `^([ \t]*)([a-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*(\|\{\}\|\s*)?
	## Actor\.(method|urgent)\(` (its name, the kind's own, is checked by the server as it starts).
	method_at : List(U8), U64 -> Try({ indent : Str, define : Str, name : [Some(Str), None], thunk : Bool, end : U64 }, [NoMatch])
	method_at = |bytes, start| {
		head = Routes.definition_head(bytes, start)?
		thunked = Text.starts_with_at(bytes, "||".to_utf8(), head.after)
		at = if (thunked) Text.skip_space(bytes, head.after + 2) else head.after
		match ["Actor.method(".to_utf8(), "Actor.urgent(".to_utf8()].find_first(|call| Text.starts_with_at(bytes, call, at)) {
			Ok(call) => Ok({ indent: head.indent, define: head.define, name: None, thunk: thunked, end: at + call.len() })
			Err(_) => Err(NoMatch)
		}
	}

	## What an app's modules define that rocx lists in Generated/App: its jobs (`Job.define`), its
	## kinds of actor and their methods (`Actor.method`, `Actor.urgent`), its tests (`Test.define`, D-218).
	Listed : [Jobs, Actors, Tests]

	## Every definition `at` finds in `source`, as JavaScript's `matchAll` finds them: each at a
	## line's start, the next after the last one's end; with its line. For `Actors`, a kind's name
	## (`name = || "…"`) or a method (`Actor.method`, `Actor.urgent`, `method`); for `Jobs`, a job; for `Tests`, a
	## test.
	matches_in : Str, Listed -> List({ indent : Str, define : Str, name : [Some(Str), None], thunk : Bool, line : U64, method : Bool })
	matches_in = |source, kind| {
		bytes = source.to_utf8()
		var $found = []
		var $from = 0
		var $more = Bool.True
		while $more {
			from_now = $from
			candidates = Routes.line_starts_from(bytes, from_now)
			hit = candidates.fold_until(
				Err(NoMatch),
				|_, start| {
					tried =
						match kind {
							Actors =>
								match Routes.actor_at(bytes, start) {
									Ok(found) => Ok({ found, method: Bool.False })
									Err(_) => Routes.method_at(bytes, start).map_ok(|found| { found, method: Bool.True })
								}
							Jobs => Routes.job_at(bytes, start).map_ok(|found| { found, method: Bool.False })
							Tests => Routes.test_at(bytes, start).map_ok(|found| { found, method: Bool.False })
						}
					match tried {
						Ok(found) => Break(Ok({ found: found.found, method: found.method, start }))
						Err(_) => Continue(Err(NoMatch))
					}
				},
			)
			match hit {
				Ok(each) => {
					$found = $found.append({ indent: each.found.indent, define: each.found.define, name: each.found.name, thunk: each.found.thunk, line: Text.newlines(bytes, 0, each.start) + 1, method: each.method })
					$from = each.found.end
				}
				Err(_) => {
					$more = Bool.False
				}
			}
		}
		$found
	}

	## The jobs the app under `dir` defines (`Job.define`), and what is wrong.
	jobs_in! : Str, Table => { jobs : List(Found), problems : List(Problem) }
	jobs_in! = |dir, table| {
		found = Routes.defined_in!(dir, table, Jobs)
		{ jobs: found.found, problems: found.problems }
	}

	## The tests the app under `dir` defines (`Test.define`, D-218), and what is wrong.
	tests_in! : Str, Table => { tests : List(Found), problems : List(Problem) }
	tests_in! = |dir, table| {
		found = Routes.defined_in!(dir, table, Tests)
		{ tests: found.found, problems: found.problems }
	}

	## The methods of the kinds of actor the app under `dir` defines (`Actor.method`, `Actor.urgent`: what
	## `program.actors` lists), and what is wrong with them and with its kinds' names (two kinds
	## with one name).
	actors_in! : Str, Table => { actors : List(Found), problems : List(Problem) }
	actors_in! = |dir, table| {
		found = Routes.defined_in!(dir, table, Actors)
		{ actors: found.found, problems: found.problems }
	}

	## What `jobs_in!`, `actors_in!` and `tests_in!` share.
	defined_in! : Str, Table, Listed => { found : List(Found), problems : List(Problem) }
	defined_in! = |dir, table, kind| {
		actors = kind == Actors
		routes = Routes.routed_modules(table).map(|each| { key: "routes/${each.file}", module_name: each.module_name })
		walked = if (Fs.exists!(dir)) Routes.walk_definitions!(dir, "", routes, kind, { found: [], kinds: [], problems: [] }) else { found: [], kinds: [], problems: [] }
		twice = |each|
			match kind {
				Actors => "there is a kind of actor called \"${each.name}\" already"
				Jobs => "there is a job called \"${each.name}\" already"
				Tests => "there is a test called \"${each.name}\" already"
			}
		why =
			match kind {
				Actors => "the host finds an actor's kind by its name, and keeps its state under it, so give each its own"
				Jobs => "the workers find a job by its name, so give each its own"
				Tests => "rocx test reports a test by its name, so give each its own"
			}
		# Jobs by their names; kinds of actor by theirs (a method's, its kind's own, the server checks).
		named = (if (actors) walked.kinds else walked.found).fold(
			{ seen: [], problems: [] },
			|so_far, each|
				match so_far.seen.find_first(|other| other.name == each.name) {
					Ok(other) => { ..so_far, problems: so_far.problems.append(Problem.error(InApp(each.file), Line(each.line), "${twice(each)} (${other.file}:${other.line.to_str()}): ${why}")) }
					Err(_) => { ..so_far, seen: so_far.seen.append(each) }
				},
		)
		{ found: walked.found, problems: walked.problems.concat(named.problems) }
	}

	walk_definitions! : Str, Str, List({ key : Str, module_name : Str }), Listed, { found : List(Found), kinds : List(Found), problems : List(Problem) } => { found : List(Found), kinds : List(Found), problems : List(Problem) }
	walk_definitions! = |at, prefix, routes, kind, so_far| {
		actors = kind == Actors
		var $state = so_far
		for entry in Fs.entries!(at) {
			skipped = (entry.starts_with(".") and entry != Routes.well_known) or entry == "build" or entry == "dist" or entry == "Generated" or entry == "node_modules"
			if !skipped {
				path = Fs.join([at, entry])
				file = if (prefix.is_empty()) entry else "${prefix}/${entry}"
				if Fs.is_dir!(path) {
					$state = Routes.walk_definitions!(path, file, routes, kind, $state)
				} else if entry.ends_with(".roc") or entry.ends_with(".rocx") {
					source = Fs.read_or_empty!(path)
					rocx_written = entry.ends_with(".roc") and (Fs.exists!("${path}x") or Routes.last_line(source).starts_with(Routes.marker))
					if !rocx_written {
						route = routes.find_first(|each| each.key == file)
						for each in Routes.matches_in(source, kind) {
							mod_path =
								match route {
									Ok(found) => "${Routes.generated_dir}/${found.module_name}"
									Err(_) => if (file.ends_with(".rocx")) file.drop_suffix(".rocx") else file.drop_suffix(".roc")
								}
							type_name = mod_path.split_on("/").last() ?? mod_path
							is_route =
								match route {
									Ok(_) => Bool.True
									Err(_) => Bool.False
								}
							wanted = if (is_route) "" else "\t"
							# A kind is a type (D-068), which may be anywhere: only its name is checked, for two of one.
							is_kind = actors and !each.method
							if !is_kind and each.indent != wanted {
								where_it_is = if (each.indent.is_empty()) "outside its module's block" else "inside a definition"
								tab = if (is_route) "" else "\t"
								name = Routes.or_empty(each.name)
								said =
									if actors and each.method {
										"the method \"${each.define}\" is defined ${where_it_is}: define it at the top of `${type_name} := [].{ … }`, as `${tab}${each.define} = Actor.method(\"…\", |{ me, context, state, input }| …)`, so Generated/App can name it (`${type_name}.${each.define}`)"
									} else if kind == Tests {
										"the test \"${name}\" is defined ${where_it_is}: define it at the top of `${type_name} := [].{ … }`, as `${tab}${each.define} = Test.define(\"…\", || …)`, so Generated/App can name it (`${type_name}.${each.define}`)"
									} else {
										"the job \"${name}\" is defined ${where_it_is}: define it at the top of `${type_name} := [].{ … }`, as `${tab}${each.define} = Job.define(…)`, so Generated/App can name it (`${type_name}.${each.define}`)"
									}
								$state = { ..$state, problems: $state.problems.append(Problem.error(InApp(file), Line(each.line), said)) }
							} else {
								route_mod =
									match route {
										Ok(found) => Some(found.module_name)
										Err(_) => None
									}
								defined = { define: each.define, name: Routes.or_empty(each.name), module_path: mod_path, file, line: each.line, route: route_mod, thunk: each.thunk }
								$state = if (is_kind) { ..$state, kinds: $state.kinds.append(defined) } else { ..$state, found: $state.found.append(defined) }
							}
						}
					}
				}
			}
		}
		$state
	}

	## The app's migrations, `migrations/*.sql` under `dir`, in the order of their names.
	migrations_in! : Str => List(Str)
	migrations_in! = |dir| {
		at = Fs.join([dir, "migrations"])
		if Fs.is_dir!(at) {
			var $names = []
			for name in Fs.entries!(at) {
				if name.ends_with(".sql") and Fs.is_file!(Fs.join([at, name])) {
					$names = $names.append(name)
				}
			}
			$names
		} else {
			[]
		}
	}

	## A migration's name as a Roc name: `m`, then its name in lower case, each run of what isn't
	## `[a-z0-9_]` one `_`.
	migration_name : Str -> Str
	migration_name = |name| {
		bytes = Text.lower(if (name.ends_with(".sql")) name.drop_suffix(".sql") else name).to_utf8()
		var $out = ['m']
		var $i = 0
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if Text.is_lower(c) or Text.is_digit(c) or c == '_' {
				$out = $out.append(c)
				$i = $i + 1
			} else {
				$out = $out.append('_')
				$i = Text.run_end(bytes, $i, |b| !(Text.is_lower(b) or Text.is_digit(b) or b == '_'))
			}
		}
		Str.from_utf8_lossy($out)
	}

	## `Routes.claims`'s lines: each of the app's paths and the file that answers it, which the server
	## compares plugins' files at the root with when it starts.
	claims_lines : Table, List(Source) -> List(Str)
	claims_lines = |table, sources| {
		listed = Text.unique(
			Routes.route_list(table, sources).join_map(
				|row|
					match Routes.row_path_of(row.path) {
						Some(path) => ["\t\t{ path: ${Text.roc_string(path)}, file: ${Text.roc_string(row.file)} },"]
						None => []
					},
			),
		)
		trees = Str.join_with(table.mounts.map(|mount| ".concat(${Routes.tree_dir(mount)}Routes.claims)"), "")
		[
			"\t## The app's paths, each with the file that answers it: what the server checks plugins' files",
			"\t## at the root against when it starts (`program.routes`).",
			"\tclaims : List({ path : Str, file : Str })",
		]
			# A mounted tree's routes are its Routes' (D-167).
			.concat(if (listed.is_empty()) ["\tclaims = []${trees}"] else ["\tclaims = ["].concat(listed).append("\t]${trees}"))
	}

	## `Generated/App.roc`, the server's program.
	## The name Generated/App imports a module of the app's as: its path's folders and name run
	## together, each capitalized, as an import's alias must be (`test/Notes`: `TestNotes`).
	module_alias : Str -> Str
	module_alias = |module_path|
		Str.join_with(
			module_path.split_on("/").map(
				|segment| {
					bytes = segment.to_utf8()
					first = bytes.first() ?? 0
					if (first >= 'a' and first <= 'z') Str.from_utf8_lossy(bytes.drop_first(1).prepend(first - 32)) else segment
				},
			),
			"",
		)

	app_module : { jobs : List(Found), actors : List(Found), tests : List(Found), migrations : List(Str), openapi : Str, jobs_package : Str, middleware : [Some(Str), None], stories : Bool, story_tests : List(Placed) } -> Str
	app_module = |input| {
		# A dev build's stories, each a test too (D-224): its module, by the name Root imports it as.
		story_imports =
			input.story_tests
				.fold([], |so_far, story| if (so_far.any(|each| each.alias == story.alias)) so_far else so_far.append({ module_path: story.module_path, alias: story.alias }))
				.sort_with(|a, b| Text.order(a.alias, b.alias))
				.map(|each| "import ../${each.module_path} as ${each.alias}")
		story_tests = input.story_tests.map(
			|story| {
				check = if (story.tested) "${story.alias}.${story.def}.test" else "|_| {}"
				"Test.story(${Text.roc_string("${story.component}'s story ${story.name} (${story.file}:${story.line.to_str()})")}, ${Text.roc_string("${Routes.stories_path}/${story.id}")}, ${check})"
			},
		)
		tested = !input.tests.is_empty() or !story_tests.is_empty()
		# The jobs package, as the app's header names it (packages/jobs): `App.jobs` is for its plugin.
		jobs_package = input.jobs_package
		alias = |found|
			match found.route {
				Some(route) => route
				None => Routes.module_alias(found.module_path)
			}
		import_line = |found|
			match found.route {
				Some(route) => "import ${route}"
				None => "import ../${found.module_path} as ${alias(found)}"
			}
		import_lines =
			input.jobs
				.concat(input.actors)
				.concat(input.tests)
				.fold(
					[],
					|so_far, found|
						match so_far.find_first_index(|each| each.key == alias(found)) {
							Ok(i) => so_far.update(i, |each| { ..each, value: import_line(found) }) ?? so_far
							Err(_) => so_far.append({ key: alias(found), value: import_line(found) })
						},
				)
				.sort_with(|a, b| if (Text.order(a.key, b.key) == Before) Before else After)
				.map(|each| each.value)
		embedded =
			input.migrations
				.fold(
					[],
					|so_far, name| {
						base = Routes.migration_name(name)
						second : U64
						second = 2
						var $as = base
						var $i = second
						while so_far.any(|each| each.as_name == $as) {
							$as = "${base}_${$i.to_str()}"
							$i = $i + 1
						}
						so_far.append({ name, as_name: $as })
					},
				)
		lines =
			[
				"## Written by rocx build: the app's `program`, for its main.roc, which says what only it can",
				"## (`program = App.program({ init! })`, `database` if it isn't SQLite's data/app.db, `cross_site` if it takes changes",
				"## from other sites' pages, and `plugins`). Every request is answered by the app's routes (`Routes.respond!`), behind the",
				"## app's middleware (`routes/+middleware.roc`, D-103): every URL is a route file, a package's handlers and the OpenAPI",
				"## document included (D-116); the actors' methods are the ones its modules",
				"## define (`Actor.method`), and the kinds of job in `App.jobs` are theirs too (`Job.define`), for the jobs",
				"## plugin; the migrations, migrations/*.sql, in the order of their names.",
				"import pf.Server",
				"import pf.Endpoint",
				"import pf.Middleware",
				"import pf.Plugin",
				"import pf.Trace",
			]
				.concat(
					match input.middleware {
						Some(module_name) => ["import ${module_name}"]
						None => []
					},
				)
				.concat(if (jobs_package.is_empty()) [] else ["import ${jobs_package}.Job"])
				.concat(if (input.actors.is_empty()) [] else ["import pf.Actor"])
				.concat(if (tested) ["import pf.Test"] else [])
				.concat(["import Routes"])
				.concat(import_lines)
				.concat(story_imports)
				.concat(embedded.map(|each| "import ${Text.roc_string("../migrations/${each.name}")} as ${each.as_name} : Str"))
				.concat([
					"",
					"${Routes.app_name} := [].{",
				])
				.concat(
					if jobs_package.is_empty() {
						[]
					} else {
						[
							"\t## The kinds of job the app's modules define (`Job.define`, which rocx build finds), for the jobs",
							"\t## plugin: `Job.plugin({ jobs: App.jobs, crons: [Cron.every(…)] })`.",
							"\tjobs : List(Job.Handler(_))",
							"\tjobs = [${Str.join_with(input.jobs.map(|job| "Job.handler(${alias(job)}.${job.define})"), ", ")}]",
							"",
						]
					},
				)
				.concat(
					if tested {
						[
							"\t## The tests the app's modules define (`Test.define`, which rocx build finds, D-218), in the",
							"\t## order it found them, then a dev build's stories, each asked for as a page and checked by",
							"\t## its `test` when it has one (`Test.story`, D-224): `rocx test` runs them, under `--test`",
							"\t## (`Test.plugin`).",
							"\ttests : List(Test.Defined)",
							"\ttests = [${Str.join_with(input.tests.map(|test| "${alias(test)}.${test.define}").concat(story_tests), ", ")}]",
							"",
						]
					} else {
						[]
					},
				)
				.concat([
					"\t## What only the app can say: `init!`, which makes the app's context once, when the server starts",
					"\t## (after the migrations), from what it was started with (`--context-file`: `|started| Ok(…)`):",
					"\t## the host keeps it, and every request's middleware is given it (`routes/+middleware.roc`'s, which",
					"\t## runs around every request, D-103); `cross_site`, a change (POST, PUT, PATCH, DELETE) another",
					"\t## site's page sends: `Refused` (403, `Middleware.same_origin`) unless the app says `Allowed`, when",
					"\t## a directory's middleware may refuse it where it should; `database`, its database (D-045, D-105): `Sqlite(path)`, a",
					"\t## file in the server's process (`--database-url sqlite:<path>` puts it elsewhere), `Sqlite(\"data/app.db\")` unless it",
					"\t## says; `Turso(path)`, the same SQL on Turso's engine (D-046; `turso:<path>` runs a SQLite app on it); or",
					"\t## `Postgres`, at `--database-url`;",
					"\t## `plugins`, what packages add to it (`Plugin`: tables, jobs, loops, files; no routes, D-116), which the",
					"\t## platform runs (the jobs plugin: `App.jobs`, and its schedules); and `links`,",
					"\t## places of the app's a person may want to open (`Plugin.Link`: `/mcp`, or a whole URL),",
					"\t## which the server lists under its address under `--dev` (D-111), after the stories and",
					"\t## the OpenAPI document's page, if the app has a route for it (`App.links`).",
					"\tConfig(given) := {",
					"\t\tinit! : Str => Try(given, Str),",
					"\t\tcross_site : [Refused, Allowed] ?? Refused,",
					"\t\tdatabase : [Postgres, Sqlite(Str), Turso(Str)] ?? Sqlite(\"data/app.db\"),",
					"\t\tplugins : List(Plugin.Value(given)) ?? [],",
					"\t\tlinks : List(Plugin.Link) ?? [],",
					"\t}",
					"",
					"\t## Under `--dev`, the app's places to open (D-111), its own plugin's: ${if (input.stories) "its stories, " else ""}its endpoints' OpenAPI",
					"\t## document or its page, if a route of the app's serves it (D-116), then its own (`links`).",
					"\tlinks : List(Plugin.Link) -> List(Plugin.Link)",
					"\tlinks = |own| {",
					"\t\tstories = ${if (input.stories) "[{ label: \"Stories\", path: \"/__rocx/stories\" }]" else "[]"}",
					"\t\tserved = ${if (input.openapi.is_empty()) "[]" else "[{ label: \"OpenAPI\", path: ${Text.roc_string(input.openapi)} }]"}",
					"\t\tstories.concat(served).concat(own)",
					"\t}",
					"",
					"\t## The platform's program, from what the app says (`Config`).",
					"\tprogram : Config(_) -> _",
					"\tprogram = |config| {",
					"\t\t# The app's context, made once at the start and kept by the host.",
					"\t\tinit!: config.init!,",
					"\t\t# The request as the host gives it (its address too: `peer`), and the app's context.",
					"\t\trespond!: |parsed, given| {",
					"\t\t\t# The route that answers it (`/blog/[slug]`), for the middleware: what a metric groups requests by.",
					"\t\t\trequest = { ..parsed, route: Routes.pattern(parsed.path) }",
					"\t\t\t# The request's span is named by its route (`GET /blog/[slug]`), never its path (D-199).",
					"\t\t\tTrace.set!([{ name: \"http.route\", value: Text(request.route) }])",
					"\t\t\t# The end of a channel's subscription, as the host tells it: its route's `on_close!`, outside",
					"\t\t\t# the middleware (a subscriber refused at a beat ends too).",
					"\t\t\tif (Endpoint.channel_asked(request) == Close) {",
					"\t\t\t\tRoutes.closed!(request)",
					"\t\t\t} else {",
				])
				.concat(
					match input.middleware {
						Some(module_name) =>
							[
								"\t\t\t\t# The app's routes, behind its middleware (routes/+middleware.roc, D-103): every URL is one (D-116).",
								"\t\t\t\tchecked! = |asked, context| Middleware.run!(${module_name}.middleware, asked, context, |answered, handed| Routes.respond!(answered, handed))",
							]
						None => ["\t\t\t\tchecked! = |asked, context| Routes.respond!(asked, context)"]
					},
				)
				.concat([
					"\t\t\t\t# A change another site's page sends refused first, unless the app takes them (`cross_site`).",
					"\t\t\t\tanswer = if (config.cross_site == Allowed) checked!(request, given) else Middleware.run!(Middleware.same_origin(), request, given, checked!)",
					"\t\t\t\t# A page a browser asks for lets a plain form's flash go (`Server.flash!`): it has read it, or never will.",
					"\t\t\t\tServer.clear_flash(request, answer)",
					"\t\t\t}",
					"\t\t},",
					"\t\tdatabase: config.database,",
					"\t\tmigrations: [${Str.join_with(embedded.map(|each| "{ name: ${Text.roc_string(each.name)}, sql: ${each.as_name} }"), ", ")}],",
					"\t\tactors: [${Str.join_with(input.actors.map(|actor| "Actor.handler(${alias(actor)}.${actor.define}${if (actor.thunk) "()" else ""})"), ", ")}],",
					"\t\t# The app's own plugin first, adding nothing but its places to open (D-111), then the packages'.",
					"\t\tplugins: [Plugin.running({ name: \"app\", links: App.links(config.links) })].concat(config.plugins.map(Plugin.running))${if (tested) ".append(Plugin.running(Test.plugin(App.tests)))" else ""},",
					"\t\troutes: Routes.claims,",
					"\t}",
					"}",
					"",
					"${Routes.marker} the app: rocx build writes it.",
					"",
				])
		Str.join_with(lines, "\n")
	}

	## The browser's app (`rocx generate --client <out>`, `<out>/main.roc`).
	client_main_module : { web : Str, package_lines : List(Str), dir : Str } -> Str
	client_main_module = |input|
		Str.join_with(
			[
				"## The browser's app, written by rocx generate --client from ${input.dir}: the app's page (`Generated/Root`),",
				"## which the browser hydrates (web/start.js), on the web platform. Don't edit it.",
				"app [main!] { ${Str.join_with(input.package_lines.append("pf: platform ${Text.json_string(input.web)}"), ", ")} }",
				"",
				"import pf.Html",
				"import ${Routes.generated_dir}/${Routes.root_name}",
				"",
				"main! : () => Html",
				"main! = || ${Routes.root_name}.view!()",
				"",
				"${Routes.marker} the routes: rocx generate --client writes it.",
				"",
			],
			"\n",
		)

	## The browser's program for an app with two or more pages (D-226), `paged.roc` beside
	## `main.roc` in the browser's copy: the app's page from its paged root (`Generated/Paged`), which
	## the browser's wasm is built from. `main.roc`, the same app from `Generated/Root`, stays what a
	## phone builds.
	paged_main_module : { web : Str, package_lines : List(Str), dir : Str } -> Str
	paged_main_module = |input|
		Str.join_with(
			[
				"## The browser's app, written by rocx generate --client from ${input.dir}: the app's page from its paged",
				"## root (`Generated/Paged`, D-226), which the browser hydrates (web/start.js), on the web platform:",
				"## what the browser's wasm is built from. Don't edit it.",
				"app [main!] { ${Str.join_with(input.package_lines.append("pf: platform ${Text.json_string(input.web)}"), ", ")} }",
				"",
				"import pf.Html",
				"import ${Routes.generated_dir}/${Routes.paged_name}",
				"",
				"main! : () => Html",
				"main! = || ${Routes.paged_name}.view!()",
				"",
				"${Routes.marker} the routes: rocx generate --client writes it.",
				"",
			],
			"\n",
		)

	## Every route, as `rocx routes` prints it, by path.
	route_list : Table, List(Source) -> List(Row)
	route_list = |table, sources| {
		rows = table.paths.sort_with(|a, b| Text.order(a.path, b.path)).join_map(
			|at| {
				page_rows =
					match at.page {
						Some(page) => [{ method: Method(Get), path: Path(at.path), file: "routes/${page.file}", middleware: Routes.chain_said(table, sources, page.dirs), side: Client }]
						None => []
					}
				server_rows =
					match at.server {
						Some(server) => {
							defs = Routes.defs_of(sources, server.file)
							file = "routes/${server.file}"
							middleware = Routes.chain_said(table, sources, server.dirs)
							row = |method| { method, path: Path(at.path), file, middleware, side: Server }
							methods = defs.methods.map(|method| row(Method(method)))
							responds = if (defs.respond) [row(Any)] else []
							channels =
								match defs.channel {
									Some(_) => [row(Method(Channel))]
									None => []
								}
							methods.concat(responds).concat(channels)
						}
						None => []
					}
				page_rows.concat(server_rows)
			},
		)
		match table.error {
			Some(error) => rows.append({ method: Any, path: Else([]), file: "routes/${error.file}", middleware: Routes.chain_said(table, sources, []), side: Client })
			None => rows
		}
	}

	## A mounted tree's routes, as `rocx routes` lists them (D-167): `route_list`'s for its table, each
	## behind the app's folders' middleware above the mount, then the tree's own; its files at the
	## tree's folder in its package.
	tree_rows : Table, List(Source), Tree, Str -> List(Row)
	tree_rows = |table, sources, tree, shown|
		Routes.route_list(tree.table, tree.sources).map(
			|row| {
				middleware =
					match (Routes.chain_said(table, sources, tree.mount.dirs), row.middleware) {
						(Some(outer), Some(inner)) => Some("${outer} → ${inner}")
						(Some(outer), None) => Some(outer)
						(None, inner) => inner
					}
				path =
					match row.path {
						Path(_) => row.path
						Else(_) => Else(tree.mount.parts)
					}
				{ ..row, path, file: row.file.replace_first("routes/", "${shown}/"), middleware }
			},
		)

	## A comment's first sentence, as an endpoint's OpenAPI `summary` has it: on one line; without
	## the method and path it starts with, which the document shows beside it
	## (`GET /hello: a greeting, as JSON.` is `A greeting, as JSON.`); a capital first.
	summary : Str -> Str
	summary = |doc| {
		paragraph = Str.join_with(Text.lines(doc.split_on("\n\n").first() ?? "").map(Text.trim).keep_if(|line| !line.is_empty()), " ")
		bytes = paragraph.to_utf8()
		sentence = Text.cut(bytes, 0, Routes.sentence_end(bytes))
		said = Routes.unrouted(sentence).to_utf8()
		first = Text.at(said, 0)
		if (Text.is_lower(first)) Str.from_utf8_lossy([first - 32].concat(said.drop_first(1))) else Str.from_utf8_lossy(said)
	}

	## Where the first sentence of `bytes` ends: after the first `.` before a space (or the end) that
	## isn't in code (`` ` ``) or brackets; else at the end.
	sentence_end : List(U8) -> U64
	sentence_end = |bytes| {
		var $code = Bool.False
		var $depth = 0
		var $i = 0
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '`' {
				$code = !$code
			} else if $code {
				{}
			} else if c == '(' or c == '[' {
				$depth = $depth + 1
			} else if (c == ')' or c == ']') and $depth > 0 {
				$depth = $depth - 1
			} else if c == '.' and $depth == 0 and ($i + 1 == bytes.len() or Text.at(bytes, $i + 1) == ' ') {
				return $i + 1
			}
			$i = $i + 1
		}
		bytes.len()
	}

	## A sentence without the method and path it starts with (`GET /hello: a greeting` is `a
	## greeting`; `POST /cards (`title`): a new card` is `a new card`): what follows the first `: `
	## outside code and brackets. One that starts otherwise, or has no `: `, as it is.
	unrouted : Str -> Str
	unrouted = |sentence| {
		bytes = sentence.to_utf8()
		verbs = Routes.answerable.append(Channel).map(|handled| Routes.row_method(Method(handled)))
		routed = verbs.any(|verb| sentence.starts_with("${verb} /"))
		if !routed {
			return sentence
		}
		var $code = Bool.False
		var $depth = 0
		var $i = 0
		while $i < bytes.len() {
			c = Text.at(bytes, $i)
			if c == '`' {
				$code = !$code
			} else if $code {
				{}
			} else if c == '(' or c == '[' or c == '{' {
				$depth = $depth + 1
			} else if (c == ')' or c == ']' or c == '}') and $depth > 0 {
				$depth = $depth - 1
			} else if c == ':' and $depth == 0 and Text.at(bytes, $i + 1) == ' ' {
				return Text.trim(Text.rest(bytes, $i + 2))
			}
			$i = $i + 1
		}
		sentence
	}

	## `rocx routes`: the routes of the app in `dir`, a line each, in columns (a route's middleware:
	## what runs around it, outermost first); `shown`: all of them, or only the endpoints' (`Server`)
	## or the pages' (`Client`: the error page too).
	routes_table! : Str, [All, Server, Client] => Try(Str, [Problem(Problem)])
	routes_table! = |dir, shown| {
		routes = Fs.join([dir, "routes"])
		table = Routes.route_table(Routes.find_route_files!(routes))?
		var $sources = []
		for file in Routes.routed_files(table) {
			$sources = $sources.append({ file, defs: Routes.definitions(Fs.read_or_empty!(Fs.join([routes, file]))) })
		}
		trees = Routes.trees!(dir, table)?
		sources = $sources
		every = Routes.route_list(table, sources).concat(trees.join_map(|tree| Routes.tree_rows(table, sources, tree, Fs.relative(dir, tree.routes))))
		# The paths in order, then what answers anything else (the app's error page, and each tree's).
		pathed = |row| Routes.row_path_of(row.path) != None
		listed = every.keep_if(pathed).sort_with(|a, b| Text.order(Routes.row_path(a.path), Routes.row_path(b.path))).concat(every.drop_if(pathed))
		kept = listed.keep_if(
			|row|
				match (shown, row.side) {
					(All, _) => Bool.True
					(Server, Server) | (Client, Client) => Bool.True
					_ => Bool.False
				},
		)
		# No file: a route's path says it (a group's middleware is in its chain).
		rows = kept.map(|row| [Routes.row_method(row.method), Routes.row_path(row.path), if (row.middleware == None) "-" else Routes.or_empty(row.middleware)])
		header = ["METHOD", "PATH", "MIDDLEWARE (outermost first)"]
		widths = header.map_with_index(|title, i| rows.fold(Text.length(title), |widest, row| if (Text.length(row.get(i) ?? "") > widest) Text.length(row.get(i) ?? "") else widest))
		lines = [header].concat(rows).map(|row| Text.trim_end(Str.join_with(row.map_with_index(|cell, i| if (i + 1 == row.len()) cell else Text.pad_end(cell, widths.get(i) ?? 0)), "  ")))
		Ok(Str.join_with(lines, "\n"))
	}

	## Whether `path` (`/blog/rocx`) is the path of a page whose route is `route` (`/blog/[slug]`).
	matches : Str, Str -> Bool
	matches = |route, path| {
		want = route.split_on("/").keep_if(|part| !part.is_empty())
		have = path.split_on("/").keep_if(|part| !part.is_empty())
		want.len() == have.len() and want.map_with_index(|part, i| part.starts_with("[") or Ok(part) == have.get(i)).all(|ok| ok)
	}

	# ---- rocx internal ----

	## A problem as `rocx internal`'s caller is told it: as rocx says it (`Problem.text`), its file
	## as the problem names it (`routes/…`, or an absolute path).
	failed : Problem -> [Failed(Value), Unknown(Str)]
	failed = |problem| Failed(Value.problem(Routes.problem_text(problem)))

	problem_text : Problem -> Str
	problem_text = |problem| Problem.text(problem, "")

	## A table, from the JSON `route_table` answered (rebuilt from its route files' paths).
	table_from : Value -> Try(Table, [Failed(Value), Unknown(Str)])
	table_from = |value|
		match Routes.route_table(Value.items(Value.field(value, "files")).map(Value.str)) {
			Ok(table) => Ok(table)
			Err(Problem(problem)) => Err(Routes.failed(problem))
		}

	maybe_text : Value -> [Some(Str), None]
	maybe_text = |value|
		match value {
			Text(text) => Some(text)
			_ => None
		}

	## JavaScript's truthiness, for a definitions object's flags.
	truthy : Value -> Bool
	truthy = |value|
		match value {
			Null => Bool.False
			Boolean(yes) => yes
			Number(n) => n != 0
			Text(text) => !text.is_empty()
			_ => Bool.True
		}

	## A method's or a channel's name in `rocx internal`'s JSON (`get!`), refused when rocx doesn't
	## know it.
	handled_from : Str -> Try(Handled, [Failed(Value), Unknown(Str)])
	handled_from = |name|
		match Routes.handled_of(name) {
			Ok(handled) => Ok(handled)
			Err(Unknown) => Err(Failed(Value.problem("rocx internal: a method rocx doesn't know: ${name}")))
		}

	## A route file's definitions, from the JSON `defs_value` wrote: refused when it names a method
	## rocx doesn't know, or a channel among its methods (a channel is `channel`).
	defs_from : Value -> Try(Defs, [Failed(Value), Unknown(Str)])
	defs_from = |value| {
		channel = Value.field(value, "channel")
		var $methods = []
		for each in Value.items(Value.field(value, "methods")) {
			method = Routes.handled_from(Value.str(each))?
			if method == Channel {
				return Err(Failed(Value.problem("rocx internal: a route's methods don't hold channel!: its channel is `channel`")))
			}
			$methods = $methods.append(method)
		}
		var $docs = []
		for each in Value.fields(Value.field(value, "docs")) {
			$docs = $docs.append({ key: Routes.handled_from(each.key)?, value: Value.str(each.value) })
		}
		var $handlers = []
		for each in Value.fields(Value.field(value, "handlers")) {
			given = each.value
			types =
				if Routes.truthy(Value.field(given, "unannotated")) {
					Unannotated
				} else if Routes.truthy(Value.field(given, "defined")) {
					Defined(Value.items(Value.field(given, "defined")).map(Value.str))
				} else if Routes.truthy(Value.field(given, "unreadable")) {
					Unreadable(Value.str(Value.field(given, "unreadable")))
				} else {
					Typed({ body: Value.str_or(Value.field(given, "body"), ""), answer: Value.str_or(Value.field(given, "answer"), "{}"), params: Value.str_or(Value.field(given, "params"), "") })
				}
			$handlers = $handlers.append({ method: Routes.handled_from(each.key)?, line: Routes.count_of(Value.field(given, "line")), types })
		}
		var $bodies = []
		for each in Value.fields(Value.field(value, "bodies")) {
			$bodies = $bodies.append({ method: Routes.handled_from(each.key)?, rules: Value.str(Value.field(each.value, "rules")), line: Routes.count_of(Value.field(each.value, "line")) })
		}
		Ok({
			view: Routes.maybe_text(Value.field(value, "view")),
			meta: Routes.truthy(Value.field(value, "meta")),
			methods: $methods,
			middleware: Routes.maybe_text(Value.field(value, "middleware")),
			docs: $docs,
			respond: Routes.truthy(Value.field(value, "respond")),
			channel: if (Routes.truthy(channel)) Some(Value.items(Value.field(channel, "hooks")).map(Value.str)) else None,
			hooks: Value.items(Value.field(value, "hooks")).map(Value.str),
			handlers: $handlers,
			imported: Value.items(Value.field(value, "imports")).map(Value.str),
			meta_fields: if (Routes.truthy(Value.field(value, "metaFields"))) Some(Value.items(Value.field(value, "metaFields")).map(Value.str)) else None,
			takes_meta: Routes.truthy(Value.field(value, "takesMeta")),
			bodies: $bodies,
			params: match Value.field(value, "params") {
				Object(_) as given => Some({ text: Value.str(Value.field(given, "text")), line: Routes.count_of(Value.field(given, "line")) })
				_ => None
			},
		})
	}

	## The route files' definitions, by file, from the JSON (`defs_from`'s each).
	sources_from : Value -> Try(List(Source), [Failed(Value), Unknown(Str)])
	sources_from = |value| {
		var $sources = []
		for each in Value.fields(value) {
			$sources = $sources.append({ file: each.key, defs: Routes.defs_from(each.value)? })
		}
		Ok($sources)
	}

	count_of : Value -> U64
	count_of = |value| Value.int_or(value, 0).to_u64_wrap()

	placed_from : Value -> Placed
	placed_from = |value| {
		text = |key| Value.str(Value.field(value, key))
		{ file: text("file"), module_path: text("module"), component: text("component"), name: text("name"), def: text("def"), line: Routes.count_of(Value.field(value, "line")), tested: Routes.truthy(Value.field(value, "tested")), id: text("id"), alias: text("alias") }
	}

	found_from : Value -> Found
	found_from = |value| {
		text = |key| Value.str(Value.field(value, key))
		{ define: text("define"), name: text("name"), module_path: text("module"), file: text("file"), line: Routes.count_of(Value.field(value, "line")), route: Routes.maybe_text(Value.field(value, "route")), thunk: Routes.truthy(Value.field(value, "thunk")) }
	}

	param_value : Param -> Value
	param_value = |param| Object([{ key: "name", value: Text(param.name) }, { key: "at", value: Value.count(param.at) }])

	layout_value : Layout -> Value
	layout_value = |layout|
		Object([{ key: "file", value: Text(layout.file) }, { key: "kind", value: Text(Routes.kind_name(layout.kind)) }, { key: "parts", value: Value.strs(layout.parts) }, { key: "dirs", value: Value.strs(layout.dirs) }, { key: "module", value: Text(layout.module_name) }, { key: "name", value: Text(layout.name) }])

	entry_value : Entry -> Value
	entry_value = |entry|
		Object([
			{ key: "file", value: Text(entry.file) },
			{ key: "kind", value: Text(Routes.kind_name(entry.kind)) },
			{ key: "parts", value: Value.strs(entry.parts) },
			{ key: "dirs", value: Value.strs(entry.dirs) },
			{ key: "module", value: Text(entry.module_name) },
			{ key: "name", value: Text(entry.name) },
			{ key: "path", value: Text(entry.path) },
			{ key: "params", value: Array(entry.params.map(Routes.param_value)) },
			{ key: "layouts", value: Array(entry.layouts.map(Routes.layout_value)) },
		])

	error_value : Entry -> Value
	error_value = |entry|
		Object([
			{ key: "file", value: Text(entry.file) },
			{ key: "kind", value: Text(Routes.kind_name(entry.kind)) },
			{ key: "parts", value: Value.strs(entry.parts) },
			{ key: "dirs", value: Value.strs(entry.dirs) },
			{ key: "module", value: Text(entry.module_name) },
			{ key: "name", value: Text(entry.name) },
			{ key: "layouts", value: Array(entry.layouts.map(Routes.layout_value)) },
		])

	at_value : At -> Value
	at_value = |at| {
		page =
			match at.page {
				Some(entry) => [{ key: "page", value: Routes.entry_value(entry) }]
				None => []
			}
		server =
			match at.server {
				Some(entry) => [{ key: "server", value: Routes.entry_value(entry) }]
				None => []
			}
		Object([{ key: "path", value: Text(at.path) }, { key: "parts", value: Value.strs(at.parts) }, { key: "params", value: Array(at.params.map(Routes.param_value)) }, { key: "name", value: Text(at.name) }].concat(page).concat(server))
	}

	table_value : Table -> Value
	table_value = |table|
		Object([
			{ key: "pages", value: Array(table.pages.map(Routes.entry_value)) },
			{ key: "servers", value: Array(table.servers.map(Routes.entry_value)) },
			{ key: "layouts", value: Array(table.layouts.map(Routes.layout_value)) },
			{ key: "middlewares", value: Array(table.middlewares.map(Routes.layout_value)) },
			{
				key: "error",
				value: match table.error {
					Some(entry) => Routes.error_value(entry)
					None => Null
				},
			},
			{ key: "paths", value: Array(table.paths.map(Routes.at_value)) },
			{ key: "mounts", value: Array(table.mounts.map(Routes.layout_value)) },
			{ key: "files", value: Value.strs(table.files) },
		])

	defs_value : Defs -> Value
	defs_value = |defs| {
		respond = if (defs.respond) [{ key: "respond", value: Boolean(Bool.True) }] else []
		channel =
			match defs.channel {
				Some(hooks) => [{ key: "channel", value: Object([{ key: "hooks", value: Value.strs(hooks) }]) }]
				None => if (defs.hooks.is_empty()) [] else [{ key: "hooks", value: Value.strs(defs.hooks) }]
			}
		handler_value = |handler| {
			types =
				match handler.types {
					Typed(found) => [{ key: "body", value: Text(found.body) }, { key: "answer", value: Text(found.answer) }].concat(if (found.params.is_empty()) [] else [{ key: "params", value: Text(found.params) }])
					Unreadable(why) => [{ key: "unreadable", value: Text(why) }]
					Unannotated => [{ key: "unannotated", value: Boolean(Bool.True) }]
					Defined(named) => [{ key: "defined", value: Value.strs(named) }]
				}
			{ key: Routes.handled_name(handler.method), value: Object([{ key: "line", value: Value.count(handler.line) }].concat(types)) }
		}
		Object(
			[
				{ key: "view", value: Value.text_or_null(defs.view) },
				{ key: "meta", value: Boolean(defs.meta) },
				{ key: "methods", value: Value.strs(defs.methods.map(Routes.handled_name)) },
				{ key: "middleware", value: Value.text_or_null(defs.middleware) },
				{ key: "docs", value: Object(defs.docs.map(|doc| { key: Routes.handled_name(doc.key), value: Text(doc.value) })) },
			]
				.concat(respond)
				.concat(channel)
				.concat(if (defs.handlers.is_empty()) [] else [{ key: "handlers", value: Object(defs.handlers.map(handler_value)) }])
				.concat(if (defs.handlers.is_empty()) [] else [{ key: "imports", value: Value.strs(defs.imported) }])
				.concat(
					match defs.meta_fields {
						Some(fields) if !fields.is_empty() => [{ key: "metaFields", value: Value.strs(fields) }]
						_ => []
					},
				)
				.concat(if (defs.takes_meta) [{ key: "takesMeta", value: Boolean(Bool.True) }] else [])
				.concat(if (defs.bodies.is_empty()) [] else [{ key: "bodies", value: Object(defs.bodies.map(|body| { key: Routes.handled_name(body.method), value: Object([{ key: "rules", value: Text(body.rules) }, { key: "line", value: Value.count(body.line) }]) })) }])
				.concat(
					match defs.params {
						Some(alias) => [{ key: "params", value: Object([{ key: "text", value: Text(alias.text) }, { key: "line", value: Value.count(alias.line) }]) }]
						None => []
					},
				),
		)
	}

	found_value : Found, Bool -> Value
	found_value = |found, actors| {
		thunk = if (actors) [{ key: "thunk", value: Boolean(found.thunk) }] else []
		Object(
			[{ key: "define", value: Text(found.define) }]
				.concat(thunk)
				.concat([
					{ key: "name", value: Text(found.name) },
					{ key: "module", value: Text(found.module_path) },
					{ key: "file", value: Text(found.file) },
					{ key: "line", value: Value.count(found.line) },
					{ key: "route", value: Value.text_or_null(found.route) },
				]),
		)
	}

	row_value : Row -> Value
	row_value = |row| {
		side = match row.side {
			Server => "server"
			Client => "client"
		}
		Object([{ key: "method", value: Text(Routes.row_method(row.method)) }, { key: "path", value: Text(Routes.row_path(row.path)) }, { key: "file", value: Text(row.file) }, { key: "middleware", value: Value.text_or_null(row.middleware) }, { key: "side", value: Text(side) }])
	}

	## `rocx internal`'s calls of this module's functions (rocx-cli/rocx.mjs names them), by name.
	rpc! : Str, List(Value) => Try(Value, [Failed(Value), Unknown(Str)])
	rpc! = |name, args| {
		arg = |i| args.get(i) ?? Null
		option = |key| Value.field(arg(1), key)
		match name {
			"findRouteFiles" => Ok(Value.strs(Routes.find_route_files!(Value.str(arg(0)))))
			"routeTable" =>
				match Routes.route_table(Value.items(arg(0)).map(Value.str)) {
					Ok(table) => Ok(Routes.table_value(table))
					Err(Problem(problem)) => Err(Routes.failed(problem))
				}
			"definitions" => Ok(Routes.defs_value(Routes.definitions(Value.str(arg(0)))))
			"tagNames" => Ok(Value.strs(Routes.tag_names(Value.items(arg(0)).map(Value.str))))
			"routeModule" => {
				place = { name: Value.str(option("name")), source: Value.str(option("source")), generated: Value.str(option("generated")) }
				match Routes.route_module_in(Fs.cwd!(), Value.str(arg(0)), place) {
					Ok(code) => Ok(Text(code))
					Err(Problem(problem)) => Err(Routes.failed(problem))
				}
			}
			"viewProblems" => {
				table = Routes.table_from(arg(0))?
				Ok(Value.strs(Routes.view_problems(table, Routes.sources_from(arg(1))?).map(Routes.problem_text)))
			}
			"metaProblems" => {
				table = Routes.table_from(arg(0))?
				Ok(Value.strs(Routes.meta_problems(table, Routes.sources_from(arg(1))?).map(Routes.problem_text)))
			}
			"middlewareProblems" => {
				table = Routes.table_from(arg(0))?
				Ok(Value.strs(Routes.middleware_problems(table, Routes.sources_from(arg(1))?).map(Routes.problem_text)))
			}
			"idleMiddlewares" => {
				table = Routes.table_from(arg(0))?
				Ok(Value.strs(Routes.idle_middlewares(table).map(Routes.problem_text)))
			}
			"routesModule" => {
				table = Routes.table_from(arg(0))?
				stories =
					match option("stories") {
						Array(list) => Some(list.map(Routes.placed_from))
						_ => None
					}
				Ok(Text(Routes.routes_module(table, Routes.sources_from(option("sources"))?, stories, Value.bool_or(option("asked"), Bool.False))))
			}
			"apiModule" => {
				table = Routes.table_from(arg(0))?
				Ok(Text(Routes.api_module(table, Routes.sources_from(option("sources"))?, { client: Value.bool_or(option("client"), Bool.False), tags: Value.items(option("tags")).map(Value.str), title: Value.str_or(option("title"), "app"), openapi: Value.str_or(option("openapi"), "") })))
			}
			"handlersModule" => {
				table = Routes.table_from(arg(0))?
				Ok(Text(Routes.handlers_module(table, Routes.sources_from(option("sources"))?)))
			}
			"contractProblems" => {
				table = Routes.table_from(arg(0))?
				Ok(Value.strs(Routes.contract_problems(table, Routes.sources_from(arg(1))?).map(Routes.problem_text)))
			}
			"pathsModule" => {
				table = Routes.table_from(arg(0))?
				Ok(Text(Routes.paths_module(table, Routes.sources_from(option("sources"))?)))
			}
			"rootModule" => {
				table = Routes.table_from(arg(0))?
				Ok(Text(Routes.root_module(table, Routes.sources_from(option("sources"))?, Value.items(option("stories")).map(Routes.placed_from), Routes.told_from(arg(1)))))
			}
			"pagedModule" => {
				table = Routes.table_from(arg(0))?
				Ok(Text(Routes.paged_module(table, Routes.sources_from(option("sources"))?, Value.items(option("stories")).map(Routes.placed_from), Routes.told_from(arg(1)))))
			}
			"pagedMainModule" => {
				input = arg(0)
				Ok(Text(Routes.paged_main_module({ web: Value.str(Value.field(input, "web")), package_lines: Value.items(Value.field(input, "packages")).map(Value.str), dir: Value.str_or(Value.field(input, "dir"), ".") })))
			}
			"jobsIn" => {
				table = Routes.table_from(arg(1))?
				found = Routes.jobs_in!(Value.str(arg(0)), table)
				Ok(Object([{ key: "jobs", value: Array(found.jobs.map(|job| Routes.found_value(job, Bool.False))) }, { key: "problems", value: Value.strs(found.problems.map(Routes.problem_text)) }]))
			}
			"actorsIn" => {
				table = Routes.table_from(arg(1))?
				found = Routes.actors_in!(Value.str(arg(0)), table)
				Ok(Object([{ key: "actors", value: Array(found.actors.map(|actor| Routes.found_value(actor, Bool.True))) }, { key: "problems", value: Value.strs(found.problems.map(Routes.problem_text)) }]))
			}
			"migrationsIn" => Ok(Value.strs(Routes.migrations_in!(Value.str(arg(0)))))
			"appModule" => {
				input = arg(0)
				Ok(Text(Routes.app_module({ jobs: Value.items(Value.field(input, "jobs")).map(Routes.found_from), actors: Value.items(Value.field(input, "actors")).map(Routes.found_from), tests: Value.items(Value.field(input, "tests")).map(Routes.found_from), migrations: Value.items(Value.field(input, "migrations")).map(Value.str), openapi: Value.str_or(Value.field(input, "openapi"), ""), jobs_package: Value.str_or(Value.field(input, "jobsPackage"), ""), middleware: Routes.maybe_text(Value.field(input, "middleware")), stories: Routes.truthy(Value.field(input, "stories")), story_tests: Value.items(Value.field(input, "storyTests")).map(Routes.placed_from) })))
			}
			"clientMainModule" => {
				input = arg(0)
				Ok(Text(Routes.client_main_module({ web: Value.str(Value.field(input, "web")), package_lines: Value.items(Value.field(input, "packages")).map(Value.str), dir: Value.str_or(Value.field(input, "dir"), ".") })))
			}
			"routeList" => {
				table = Routes.table_from(arg(0))?
				Ok(Array(Routes.route_list(table, Routes.sources_from(arg(1))?).map(Routes.row_value)))
			}
			"routesTable" => {
				shown =
					match Value.str(arg(1)) {
						"server" => Server
						"client" => Client
						_ => All
					}
				match Routes.routes_table!(Value.str(arg(0)), shown) {
					Ok(text) => Ok(Text(text))
					Err(Problem(problem)) => Err(Routes.failed(problem))
				}
			}
			"matches" => Ok(Boolean(Routes.matches(Value.str(arg(0)), Value.str(arg(1)))))
			_ => Err(Unknown(name))
		}
	}
}

expect Routes.params_alias(["import pf.Html", "", "Params : { id : I64 }", "", "view! = |_| x"]) == Some({ text: "{ id : I64 }", line: 3 })
expect Routes.params_alias(["Params : {", "\tid : I64,", "}"]) == Some({ text: "{ id : I64, }", line: 1 })
expect Routes.params_alias(["view! = |_| x"]) == None
expect Routes.method_tag(Delete) == "Delete" and Routes.method_tag(Events) == "Get" and Routes.method_tag(Channel) == "Channel"
expect Routes.verb_of(Events) == "GET" and Routes.row_method(Method(Events)) == "EVENTS" and Routes.row_method(Any) == "*"
expect Routes.answerable.append(Channel).all(|handled| Routes.handled_of(Routes.handled_name(handled)) == Ok(handled))
expect Routes.handled_of("view!") == Err(Unknown)
# `rocx internal`'s definitions: a method's name it doesn't know, or a channel among the methods, is
# refused, not dropped.
expect
	match Routes.defs_from(Object([{ key: "methods", value: Value.strs(["get!", "post!"]) }, { key: "docs", value: Object([{ key: "get!", value: Text("Lists them.") }]) }])) {
		Ok(defs) => defs.methods == [Get, Post] and defs.docs == [{ key: Get, value: "Lists them." }]
		Err(_) => Bool.False
	}
expect
	match Routes.defs_from(Object([{ key: "methods", value: Value.strs(["get!", "gett!"]) }])) {
		Err(Failed(problem)) => Value.encode(problem).contains("a method rocx doesn't know: gett!")
		_ => Bool.False
	}
expect
	match Routes.defs_from(Object([{ key: "methods", value: Value.strs(["channel!"]) }])) {
		Err(Failed(problem)) => Value.encode(problem).contains("don't hold channel!")
		_ => Bool.False
	}
expect
	match Routes.sources_from(Object([{ key: "x/+server.roc", value: Object([{ key: "bodies", value: Object([{ key: "head!", value: Object([]) }]) }]) }])) {
		Err(Failed(problem)) => Value.encode(problem).contains("head!")
		_ => Bool.False
	}
expect [Page, Layout, Error, Server, Middleware, Mount].all(|kind| Routes.route_kind("+${Routes.kind_name(kind)}.roc") == Ok(kind))
expect Routes.definitions("import pf.Html\n\nParams : { id : I64 }\n\nview! = |_| x\n").params == Some({ text: "{ id : I64 }", line: 3 })
expect Routes.summary("GET /hello: a greeting, as JSON.") == "A greeting, as JSON."
expect Routes.summary("POST /b/<board>/cards (`column`: a key): a new card.\nIt goes last.") == "A new card."
expect Routes.summary("GET /tasks/:id, for JSON: the task (see `Task.full`). And more.") == "The task (see `Task.full`)."
expect Routes.summary("GET /members returns who you are.") == "GET /members returns who you are."
expect Routes.summary("The page at /: rendered by the server.\n\n- A list") == "The page at /: rendered by the server."
expect Routes.summary("A list,\nand a form.") == "A list, and a form."
expect Routes.summary("") == ""
expect Routes.summary("POST /notes: a new note, its title (1 to 200 characters), its body in Markdown, and its tags.") == "A new note, its title (1 to 200 characters), its body in Markdown, and its tags."

expect Routes.module_alias("test/Notes") == "TestNotes"
expect Routes.module_alias("Ui/Brand") == "UiBrand"
expect Routes.module_alias("Jobs") == "Jobs"
expect Routes.matches_in("Notes := [].{\n\tadds = Test.define(\n\t\t\"a note is added\",\n\t\t|| Ok({}),\n\t)\n}\n", Tests).map(|each| { define: each.define, name: each.name, line: each.line, indent: each.indent }) == [{ define: "adds", name: Some("a note is added"), line: 2, indent: "\t" }]
expect Routes.matches_in("Notes := [].{\n\tadds = Test.define(\"one line\", || Ok({}))\n\tjob = Job.define({ name: \"j\" })\n}\n", Tests).map(|each| each.define) == ["adds"]
expect Routes.matches_in("helper = |x| Test.define\n", Tests) == []

# `rocx internal`'s problems name a file as the problem does: an absolute one keeps its `/`.
expect Routes.problem_text(Problem.error(Path("/app/routes/+page.rocx"), Whole, "x")) == "✗ /app/routes/+page.rocx: x"
expect Routes.problem_text(Problem.error(InApp("routes/+page.rocx"), Line(2), "x")) == "✗ routes/+page.rocx:2: x"
