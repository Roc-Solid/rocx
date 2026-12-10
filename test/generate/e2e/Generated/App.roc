## Written by rocx build: the app's `program`, for its main.roc, which says what only it can
## (`program = App.program({ init! })`, `database` if it isn't SQLite's data/app.db, `cross_site` if it takes changes
## from other sites' pages, and `plugins`). Every request is answered by the app's routes (`Routes.respond!`), behind the
## app's middleware (`routes/+middleware.roc`, D-103): every URL is a route file, a package's handlers and the OpenAPI
## document included (D-116); the actors' methods are the ones its modules
## define (`Actor.method`), and the kinds of job in `App.jobs` are theirs too (`Job.define`), for the jobs
## plugin; the migrations, migrations/*.sql, in the order of their names.
import pf.Server
import pf.Endpoint
import pf.Middleware
import pf.Plugin
import pf.Trace
import Route_RootMiddleware
import jobs.Job
import Routes
import ../Jobs as Jobs
import "../migrations/0001_e2e_notes.sql" as m0001_e2e_notes : Str
import "../migrations/0002_e2e_note_index.sql" as m0002_e2e_note_index : Str

App := [].{
	## The kinds of job the app's modules define (`Job.define`, which rocx build finds), for the jobs
	## plugin: `Job.plugin({ jobs: App.jobs, crons: [Cron.every(…)] })`.
	jobs : List(Job.Handler(_))
	jobs = [Job.handler(Jobs.welcome)]

	## What only the app can say: `init!`, which makes the app's context once, when the server starts
	## (after the migrations), from what it was started with (`--context-file`: `|started| Ok(…)`):
	## the host keeps it, and every request's middleware is given it (`routes/+middleware.roc`'s, which
	## runs around every request, D-103); `cross_site`, a change (POST, PUT, PATCH, DELETE) another
	## site's page sends: `Refused` (403, `Middleware.same_origin`) unless the app says `Allowed`, when
	## a directory's middleware may refuse it where it should; `database`, its database (D-045, D-105): `Sqlite(path)`, a
	## file in the server's process (`--database-url sqlite:<path>` puts it elsewhere), `Sqlite("data/app.db")` unless it
	## says; `Turso(path)`, the same SQL on Turso's engine (D-046; `turso:<path>` runs a SQLite app on it); or
	## `Postgres`, at `--database-url`;
	## `plugins`, what packages add to it (`Plugin`: tables, jobs, loops, files; no routes, D-116), which the
	## platform runs (the jobs plugin: `App.jobs`, and its schedules); and `links`,
	## places of the app's a person may want to open (`Plugin.Link`: `/mcp`, or a whole URL),
	## which the server lists under its address under `--dev` (D-111), after the stories and
	## the OpenAPI document's page, if the app has a route for it (`App.links`).
	Config(given) := {
		init! : Str => Try(given, Str),
		cross_site : [Refused, Allowed] ?? Refused,
		database : [Postgres, Sqlite(Str), Turso(Str)] ?? Sqlite("data/app.db"),
		plugins : List(Plugin.Value(given)) ?? [],
		links : List(Plugin.Link) ?? [],
	}

	## Under `--dev`, the app's places to open (D-111), its own plugin's: its endpoints' OpenAPI
	## document or its page, if a route of the app's serves it (D-116), then its own (`links`).
	links : List(Plugin.Link) -> List(Plugin.Link)
	links = |own| {
		stories = []
		served = []
		stories.concat(served).concat(own)
	}

	## The platform's program, from what the app says (`Config`).
	program : Config(_) -> _
	program = |config| {
		# The app's context, made once at the start and kept by the host.
		init!: config.init!,
		# The request as the host gives it (its address too: `peer`), and the app's context.
		respond!: |parsed, given| {
			# The route that answers it (`/blog/[slug]`), for the middleware: what a metric groups requests by.
			request = { ..parsed, route: Routes.pattern(parsed.path) }
			# The request's span is named by its route (`GET /blog/[slug]`), never its path (D-199).
			Trace.set!([{ name: "http.route", value: Text(request.route) }])
			# The end of a channel's subscription, as the host tells it: its route's `on_close!`, outside
			# the middleware (a subscriber refused at a beat ends too).
			if (Endpoint.channel_asked(request) == "close") {
				Routes.closed!(request)
			} else {
				# The app's routes, behind its middleware (routes/+middleware.roc, D-103): every URL is one (D-116).
				checked! = |asked, context| Middleware.run!(Route_RootMiddleware.middleware, asked, context, |answered, handed| Routes.respond!(answered, handed))
				# A change another site's page sends refused first, unless the app takes them (`cross_site`).
				answer = if (config.cross_site == Allowed) checked!(request, given) else Middleware.run!(Middleware.same_origin(), request, given, checked!)
				# A page a browser asks for lets a plain form's flash go (`Server.flash!`): it has read it, or never will.
				Server.clear_flash(request, answer)
			}
		},
		database: config.database,
		migrations: [{ name: "0001_e2e_notes.sql", sql: m0001_e2e_notes }, { name: "0002_e2e_note_index.sql", sql: m0002_e2e_note_index }],
		actors: [],
		# The app's own plugin first, adding nothing but its places to open (D-111), then the packages'.
		plugins: [Plugin.running({ name: "app", links: App.links(config.links) })].concat(config.plugins.map(Plugin.running)),
		routes: Routes.claims,
	}
}

# rocx: generated from the app: rocx build writes it.
