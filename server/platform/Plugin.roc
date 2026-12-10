import Host
import Server

## What a package adds to an app, as one value the app lists (`App.program({ plugins: [...] })`):
## paths answered before the app, under `--dev` or `--debug` (`early`); files served as they are,
## before the app and its middleware (`files`), and those of them every page loads (`scripts`); its
## tables (`migrations`); named functions run in a call of their own (`calls`); background loops;
## work run once the server has started (`starts`) and checks run after (`checks`); what it needs
## that the compiler can't see (`needs`); and the places it adds that a person may want to open
## (`links`), which the server lists under its address under `--dev`. Every field but `name` has a
## default, so a plugin says only what it adds. A package makes one from options of its own, whose
## fields without a default are required.
##
## A plugin adds no routes (D-116): every URL an app answers is a file under its `routes/`. A
## package that answers requests offers handlers instead, which the app calls from a route file of
## its own, where it wants them and behind the middleware of the folder it puts them in; and a
## package with pages of its own offers a route tree, which a `+mount.roc` puts at its folder's path
## (D-167):
##
## ```roc
## # routes/push/subscribe/+server.roc
## respond! = |{ request, .. }| Push.subscribe_route!(request, Nobody)
## # routes/(admin)/admin/jobs/+mount.roc: packages/admin's jobs console at /admin/jobs
## mount = Jobs.mount({ back: { label: "Status", href: "/admin" } })
## ```
##
## ```roc
## plugin : Options -> Plugin.Value(context)
## plugin = |options| {
##     name: "acme",
##     migrations: [{ name: "0001_notes", sql: notes }],
##     loops: [{ name: "acme.sync", run!: |_context| sync!() }],
##     needs: [Database, Env("ACME_KEY")],
## }
## ```
##
## A plugin's calls, loops, starts and checks are given the app's context (what its `init!` made,
## `context`), as its jobs and actors are. A plugin doesn't know its type.
##
## When the server starts it checks every plugin at once, and any problem stops it, with the whole
## list: a name used twice; a call, loop or check not named `<plugin>.<name>`; an early path not
## under `/__rocx/`, or two at one method and path; a file's path that isn't one (`/sw.js`, `../x`),
## two files at one path, a file at the root where the app has a route, a script that is none of
## the plugin's files; a need not met (an environment variable unset, no database or one of the
## other flavor, a plugin not in the list); needs that go round in a circle. It orders the plugins
## by what they need (the list's order breaking ties), applies their migrations after the
## platform's and before the app's, each recorded as `<plugin>/<name>`, makes the app's context
## (its `init!`), runs their `starts` with it (an `Err` stops the server), and names them on one
## line of the log (what each added at debug, under `--debug`: D-111).
Plugin := [].{

	## A plugin. `context` is the app's context (its `init!`'s), which its calls, loops, starts and
	## checks are given. It doesn't know its type.
	Value(context) := {
		name : Str,
		early : List(Early) ?? [],
		files : List(File) ?? [],
		scripts : List(Str) ?? [],
		migrations : List(Migration) ?? [],
		calls : List(Call(context)) ?? [],
		loops : List(Loop(context)) ?? [],
		starts : List(Start(context)) ?? [],
		checks : List(Check(context)) ?? [],
		needs : List(Need) ?? [],
		links : List(Link) ?? [],
	}

	## A path the platform answers before the app, for one method (a `Get` answers HEAD too), only
	## when the server was started with one of the flags in `under` (`--dev`, `--debug`, `--test`):
	## under `/__rocx/`, so the app's paths and its middleware never meet it. Without the flag the
	## path is the app's, as any other.
	Early : { method : Server.Method, path : Str, under : List([Dev, Debug, Test]), answer! : Server.Request => Server.Response }

	## A file the plugin serves (a script, a service worker, an icon), its bytes embedded
	## when the app is built (`import "static/sw.js" as sw : List(U8)`): at
	## `/rocx/plugins/<plugin>/<path>`, or at `/<path>` when it is `at: Root`, for a file the web
	## fixes the place of (a service worker, whose scope is where it is; `.well-known/…`). The host
	## answers it before the app and its middleware, so an app's guard never blocks it: `GET` and
	## `HEAD`, with `content_type` and an ETag of its bytes (304 when the browser has them); any
	## other method, 405. One whose type compresses is compressed once, as the server starts, and
	## sent in brotli or gzip to a browser that takes it (D-245). `path` is relative (`push-sw.js`,
	## `icons/bell.svg`).
	File : { path : Str, at : [Plugin, Root], content_type : Str, body : List(U8) }

	## A table: its SQL, applied once, recorded as `<plugin>/<name>`. `on` says which database it is
	## for (D-045): `Any` (the default), `Postgres` or `Sqlite` (Turso's too: its SQL is SQLite's,
	## D-046); the server applies those of its own, so a plugin that works with both lists one of
	## each under one name.
	Migration := { name : Str, sql : Str, on : [Any, Postgres, Sqlite] ?? Any }

	## A function the plugin runs in a call of its own (`Plugin.isolated!`), named
	## `<plugin>.<name>`, given the app's context and its input: its answer, or why it failed. A
	## crash in it ends that call only.
	Call(context) : { name : Str, run! : context, Str => Try(Str, Str) }

	## A background loop, named `<plugin>.<name>`, run on a call of its own when the server has
	## started, until it returns or the server stops (`Plugin.stopping!`); one that crashes starts
	## again a second later. It is given the app's context. For work done every so often (a buffer
	## written every 10 seconds, and once more as the server stops), `Process.set_interval!` and
	## `Process.on_stop!` in one of the plugin's `starts` say it without a loop (D-151).
	Loop(context) : { name : Str, run! : context => {} }

	## Work done once the server has started, after every migration and the app's `init!`, in the
	## plugins' order, given the app's context: an `Err` stops the server, with why.
	Start(context) : context => Try({}, Str)

	## A look at something the plugin depends on (an SMTP server), named `<plugin>.<name>`, run once
	## in the background after the server has started: what it says is logged, an `Err` as a
	## warning. "" says nothing. A failing check doesn't stop the server. It is given the app's
	## context.
	Check(context) : { name : Str, run! : context => Try(Str, Str) }

	## What a plugin needs that the compiler can't see: an environment variable that is set; a
	## database, any (`Database`), or one flavor (`Postgres`, `Sqlite`: a package may work with one
	## alone, D-045; Turso meets `Sqlite`, D-046); another plugin in the app's list (which then comes
	## first).
	Need : [Env(Str), Database, Postgres, Sqlite, Plugin(Str)]

	## A place a person may want to open (D-111): its label and a path of the app's
	## (`/__rocx/mail`), or a whole URL. Under `--dev` the server lists them under its address, as
	## it starts: `➜ Mailbox  http://localhost:8080/__rocx/mail`.
	Link : { label : Str, path : Str }

	## What the platform keeps of a plugin (`program.plugins`).
	Running(context) : {
		name : Str,
		early : List(Early),
		files : List(File),
		scripts : List(Str),
		migrations : List(Migration),
		calls : List(Call(context)),
		loops : List(Loop(context)),
		starts : List(Start(context)),
		checks : List(Check(context)),
		needs : List(Need),
		links : List(Link),
	}

	## What the platform keeps of `plugin`.
	running : Value(context) -> Running(context)
	running = |plugin| {
		name: plugin.name,
		early: plugin.early,
		files: plugin.files,
		scripts: plugin.scripts,
		migrations: plugin.migrations,
		calls: plugin.calls,
		loops: plugin.loops,
		starts: plugin.starts,
		checks: plugin.checks,
		needs: plugin.needs,
		links: plugin.links,
	}

	## Where `file` of the plugin called `plugin` is served: `/rocx/plugins/<plugin>/<path>`, or
	## `/<path>` at the root.
	url : Str, File -> Str
	url = |plugin, file|
		match file.at {
			Plugin => "/rocx/plugins/${plugin}/${file.path}"
			Root => "/${file.path}"
		}

	## Whether `path` is one `route_path` stands for (an early path): segment by segment, a
	## `[param]` one standing for any one segment.
	matches : Str, Str -> Bool
	matches = |route_path, path| {
		wanted = route_path.split_on("/")
		given = path.split_on("/")
		if wanted.len() != given.len() {
			Bool.False
		} else {
			wanted.map_with_index(|segment, i| { segment, i }).all(|each| is_param(each.segment) or Ok(each.segment) == given.get(each.i))
		}
	}

	## Runs the call named `name` (`<plugin>.<name>`) with `input`, in a call of its own, within
	## `limit_ms` milliseconds (0: no limit): `Ok` with its answer, or why not: its `Err`, the crash
	## that ended it (`crashed: …`), or "timed out after …" (the first effect that waited past the
	## limit cut it off).
	isolated! : Str, Str, U64 => Try(Str, Str)
	isolated! = |name, input, limit_ms| {
		ran = Host.isolated!(name, input, limit_ms)
		match ran.status {
			0 => Ok(ran.out)
			1 => Err(ran.out)
			3 => Err(ran.out)
			_ => Err("crashed: ${ran.out}")
		}
	}

	## Whether the server is stopping: a loop's cue to end.
	stopping! : () => Bool
	stopping! = || Host.stopping!({})

	## Keeps `value` in the server's memory under `key` (the plugin's name first: `jobs:kinds`), for
	## its modules to read (`kept!`): what a plugin's `starts` keep of its options. Set a handful of
	## times, at start: each value set stays until the server stops.
	keep! : Str, Str => {}
	keep! = |key, value| Host.store_set!(key, value)

	## What `keep!` kept under `key`; `NotFound` if nothing was.
	kept! : Str => Try(Str, [NotFound])
	kept! = |key|
		match Host.store_get!(key) {
			Ok(value) => Ok(value)
			Err(_) => Err(NotFound)
		}
}

is_param : Str -> Bool
is_param = |segment| segment.starts_with("[") and segment.ends_with("]")

expect Plugin.matches("/admin/jobs", "/admin/jobs")
expect !Plugin.matches("/admin/jobs", "/admin/jobs/1")
expect Plugin.matches("/push/[id]", "/push/7")
expect !Plugin.matches("/push/[id]", "/push")
expect Plugin.url("push", { path: "push.js", at: Plugin, content_type: "text/javascript", body: [] }) == "/rocx/plugins/push/push.js"
expect Plugin.url("push", { path: "push-sw.js", at: Root, content_type: "text/javascript", body: [] }) == "/push-sw.js"
