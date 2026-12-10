## The server's platform: Roc compiled to native code, in a Rust host (`server/host`). The host
## answers HTTP with tokio and hyper and gives Roc a few general effects: a database (Postgres or
## SQLite, D-045), time, live
## topics and rooms, background loops, calls run in isolation, actors' mailboxes and timers, TCP and
## TLS. Migrations, plugins and actors' state are Roc, here, built on them; jobs and cron, and email,
## are packages' plugins (packages/jobs, packages/email: D-034, D-035), on the same effects. The browser's
## platform is `web/platform`, wasm; an app is two programs, one on each, talking over HTTP.
##
## - `init!(started)` makes the app's context once, when the server starts, after the migrations
##   (so it may read the database) and before the plugins' starts: `started` is what the server was
##   started with (`--context-file`). Its `Err` stops the server. The host keeps what it made
##   (`AppContext`, boxed) for as long as the server runs, and hands it to every call that runs the
##   app's code: a request (`respond!`), an actor's turn, and a plugin's calls (a job's run), loops,
##   starts and checks. It is never copied again, and never changed (Roc's values aren't), so every
##   call on every thread shares it, its reference counts atomic (D-065).
## - `respond!(request, context)` answers a request: a page or an endpoint. The host hands over one
##   record of what it knows of the request (`HostRequest`: its method, its target, its headers, its
##   body as it came, and the address of the connection it came on), which the platform makes a
##   `Server.Request` (`peer` is that address); `context` is what `init!` made. Its answer is a
##   `Server.Response`, whose body is text; bytes, sent as they are; a body the host fetches from
##   elsewhere and sends on as it comes, never through Roc (`Forward`); a page of components (`Page`), which the host renders for the request, every hole run
##   once, into a document for the browser to hydrate, with the answers its endpoint reads got
##   and `/rocx/start.js` before `</body>` (a HEAD isn't rendered; `Host.status!`,
##   `<HttpStatusCode>`, sets the status); or a stream of events
##   (server-sent events, `Events`): a loop the host runs as a call of its own, to its end, with
##   `{ send!, sleep! }`. `send!` writes to the response and says whether the client is still
##   there, `sleep!` waits that many milliseconds (and wakes early if the client goes).
## - `database`: the app's database (D-045). `Sqlite(path)`, a file in the server's process at `path` (from where the
##   server starts; made, with its directory, when missing), or at `--database-url`
##   (`sqlite:<path>`) when it is given: `Sqlite("data/app.db")` when the program names none (D-105);
##   or `Postgres`, at `--database-url` (`DATABASE_URL`), and
##   none without it (but a server whose app or plugins have tables doesn't start without it,
##   outside `--dev` and `--debug`: `no_database!`); or `Turso(path)`, the same with Turso's engine (D-046:
##   SQLite written again in Rust, its SQL SQLite's). The URL picks between SQLite and Turso
##   (`turso:<path>` runs a SQLite app on Turso); one of the other flavor stops the server at start.
##   The app's SQL is its database's: nothing is translated.
## - `migrations`: the app's schema, applied once each, in order, when the server starts (each a
##   name and its SQL, in its database's flavor: `import "migrations/0001_notes.sql" as notes : Str`
##   embeds a file).
## - `actors`: the methods of the kinds of actor the app defines (`Actor.handler(method)`), which
##   rocx lists (`Generated/App`): the host runs their turns (`actor_for_host!`), one at a time an
##   actor, and refuses a call to a kind that isn't here; two methods of one kind with one name stop
##   the server as it starts.
## - `plugins`: what packages add to the app (`Plugin`; no routes, D-116: a package's handlers are
##   called from the app's route files): early paths, files (which the host serves before the app,
##   and its middleware, ever sees the request), scripts (which every page loads), tables, calls,
##   loops, starts, checks and needs, checked when the server starts (`Plugins`); `routes`, the
##   app's own (`Routes.claims`), which no plugin's file at the root may meet.
## - A page's components are Solid-style: rocx-engine renders them here, and hydrates the document
##   in the browser (D-158). A GET endpoint a component reads while the host renders the page
##   (`Endpoint.read!`) is answered by its route, in-process (`Host.fetch!`). The modules
##   components are written with (`Html`, `Solid`, `Repeat`, `Loading`, `Errored`, `Context`,
##   `Router`, `Search`, `Leave`, `HttpStatusCode`, `Transition`, `Title`, `Browser`, `Submission`,
##   `Submissions`, and `Submitted`, which those two share), and HTTP's (`Server`, `Endpoint`,
##   `FormBody`, `Channel`, `Middleware`, `Events`), are the browser's platform's (web/platform),
##   copied here by the build, so the same code compiles on both.
##
## Each call is a coroutine on one of a few threads of Roc's own (D-027), which pauses while an
## effect (`Db.all!`, a stream's `sleep!`) waits, so it holds up no other request and holds no
## thread. A crash (`crash`, an integer
## overflowing) ends that call only: the host answers 500 (or ends the stream, or the job's call, or
## the actor's turn), frees what the call had allocated, rolls back its transaction, and goes on.
platform ""
	requires {
		[AppContext : app_context] for program : {
			init! : Str => Try(app_context, Str),
			respond! : Server.Request, app_context => Server.Response,
			database : [Postgres, Sqlite(Str), Turso(Str)],
			migrations : List({ name : Str, sql : Str }),
			actors : List({ kind : Str, method : Str, lane : [Normal, Urgent], run! : app_context, Str, Str, Str => Try({ state : Str, reply : Str }, Str) }),
			plugins : List(Plugin.Running(app_context)),
			routes : List({ path : Str, file : Str }),
		}
	}
	exposes [Actor, AesGcm, Blobs, Browser, Channel, Cmd, Context, Db, Endpoint, Env, Errored, Events, File, Html, Http, HttpStatusCode, Kv, Leave, Live, Loading, Log, Middleware, Navigate, P256, Password, Plugin, Process, Random, Repeat, Router, Search, Server, Solid, Submission, Submissions, Tcp, Test, Time, Title, Trace, Transition, Variants, Wasm]
	packages {}
	provides {
		"roc_actor": actor_for_host!,
		"roc_background": background_for_host!,
		"roc_background_count": background_count_for_host!,
		"roc_context": context_for_host!,
		"roc_drop_feed": drop_feed_for_host,
		"roc_init": init_for_host!,
		"roc_isolated": isolated_for_host!,
		"roc_platform_isolated": platform_isolated_for_host!,
		"roc_respond": respond_for_host!,
		"roc_run": run_for_host!,
		"roc_started": started_for_host!,
		"roc_stream": stream_for_host!,
	}
	hosted {
		"roc_action": Host.action!,
		"roc_app": Host.app!,
		"roc_before_leave": Host.before_leave!,
		"roc_boundary": Host.boundary!,
		"roc_browser_ask": Host.browser_ask!,
		"roc_browser_call": Host.browser_call!,
		"roc_cleanup": Host.cleanup!,
		"roc_clear_timer": Host.clear_timer!,
		"roc_context_find": Host.context_find!,
		"roc_context_get": Host.context_get!,
		"roc_context_value": Host.context_value!,
		"roc_effect_new": Host.effect_new!,
		"roc_effect_options": Host.effect_options!,
		"roc_event_drag_items": Host.event_drag_items!,
		"roc_event_files": Host.event_files!,
		"roc_event_passing": Host.event_passing!,
		"roc_event_point": Host.event_point!,
		"roc_event_turn": Host.event_turn!,
		"roc_event_value": Host.event_value!,
		"roc_event_viewport": Host.event_viewport!,
		"roc_fail": Host.fail!,
		"roc_fetch": Host.fetch!,
		"roc_flash": Host.flash!,
		"roc_for_new": Host.for_new!,
		"roc_frames": Host.frames!,
		"roc_guess": Host.guess!,
		"roc_guess_at": Host.guess_at!,
		"roc_head": Host.head!,
		"roc_host_actor_after": Host.actor_after!,
		"roc_host_actor_ask": Host.actor_ask!,
		"roc_host_actor_cancel": Host.actor_cancel!,
		"roc_host_actor_methods": Host.actor_methods!,
		"roc_host_actor_tell": Host.actor_tell!,
		"roc_host_aes_gcm_open": Host.aes_gcm_open!,
		"roc_host_aes_gcm_seal": Host.aes_gcm_seal!,
		"roc_host_aes_gcm_seal_with_nonce": Host.aes_gcm_seal_with_nonce!,
		"roc_host_blob_check": Host.blob_check!,
		"roc_host_blob_compose": Host.blob_compose!,
		"roc_host_blob_delete": Host.blob_delete!,
		"roc_host_blob_get": Host.blob_get!,
		"roc_host_blob_head": Host.blob_head!,
		"roc_host_blob_keys": Host.blob_keys!,
		"roc_host_blob_put": Host.blob_put!,
		"roc_host_blob_range": Host.blob_range!,
		"roc_host_blob_secret": Host.blob_secret!,
		"roc_host_clear_interval": Host.clear_interval!,
		"roc_host_cmd_run": Host.cmd_run!,
		"roc_host_db_begin": Host.db_begin!,
		"roc_host_db_commit": Host.db_commit!,
		"roc_host_db_conflicted": Host.db_conflicted!,
		"roc_host_db_execute": Host.db_execute!,
		"roc_host_db_flavor": Host.db_flavor!,
		"roc_host_db_listen": Host.db_listen!,
		"roc_host_db_notify": Host.db_notify!,
		"roc_host_db_open": Host.db_open!,
		"roc_host_db_query": Host.db_query!,
		"roc_host_db_rollback": Host.db_rollback!,
		"roc_host_db_script": Host.db_script!,
		"roc_host_dev_links": Host.dev_links!,
		"roc_host_env_var": Host.env_var!,
		"roc_host_expects_failed": Host.expects_failed!,
		"roc_host_file_copy": Host.file_copy!,
		"roc_host_file_create_new": Host.file_create_new!,
		"roc_host_file_delete": Host.file_delete!,
		"roc_host_file_exists": Host.file_exists!,
		"roc_host_file_is_dir": Host.file_is_dir!,
		"roc_host_file_list": Host.file_list!,
		"roc_host_file_make_dirs": Host.file_make_dirs!,
		"roc_host_file_modified": Host.file_modified!,
		"roc_host_file_read": Host.file_read!,
		"roc_host_file_read_bytes": Host.file_read_bytes!,
		"roc_host_file_real_path": Host.file_real_path!,
		"roc_host_file_rename": Host.file_rename!,
		"roc_host_file_symlink": Host.file_symlink!,
		"roc_host_file_write_bytes": Host.file_write_bytes!,
		"roc_host_file_write_file": Host.file_write_file!,
		"roc_host_http_close": Host.http_close!,
		"roc_host_http_open": Host.http_open!,
		"roc_host_http_read": Host.http_read!,
		"roc_host_http_send": Host.http_send!,
		"roc_host_isolated": Host.isolated!,
		"roc_host_kv_add": Host.kv_add!,
		"roc_host_kv_delete": Host.kv_delete!,
		"roc_host_kv_get": Host.kv_get!,
		"roc_host_kv_increment": Host.kv_increment!,
		"roc_host_kv_push": Host.kv_push!,
		"roc_host_kv_set": Host.kv_set!,
		"roc_host_kv_swap": Host.kv_swap!,
		"roc_host_kv_take": Host.kv_take!,
		"roc_host_live_count": Host.live_count!,
		"roc_host_live_join": Host.live_join!,
		"roc_host_live_listen": Host.live_listen!,
		"roc_host_live_next": Host.live_next!,
		"roc_host_live_publish": Host.live_publish!,
		"roc_host_log": Host.log!,
		"roc_host_now_millis": Host.now_millis!,
		"roc_host_now_nanos": Host.now_nanos!,
		"roc_host_on_stop": Host.on_stop!,
		"roc_host_p256_ecdh": Host.p256_ecdh!,
		"roc_host_p256_generate": Host.p256_generate!,
		"roc_host_p256_sign": Host.p256_sign!,
		"roc_host_page_scripts": Host.page_scripts!,
		"roc_host_password_check": Host.password_check!,
		"roc_host_password_hash": Host.password_hash!,
		"roc_host_plugin_file": Host.plugin_file!,
		"roc_host_random_bytes": Host.random_bytes!,
		"roc_host_random_u64": Host.random_u64!,
		"roc_host_send": Host.send!,
		"roc_host_set_interval": Host.set_interval!,
		"roc_host_setting": Host.setting!,
		"roc_host_sleep": Host.sleep!,
		"roc_host_stopping": Host.stopping!,
		"roc_host_store_get": Host.store_get!,
		"roc_host_store_set": Host.store_set!,
		"roc_host_tcp_close": Host.tcp_close!,
		"roc_host_tcp_connect": Host.tcp_connect!,
		"roc_host_tcp_read_exactly": Host.tcp_read_exactly!,
		"roc_host_tcp_read_until": Host.tcp_read_until!,
		"roc_host_tcp_read_up_to": Host.tcp_read_up_to!,
		"roc_host_tcp_read_within": Host.tcp_read_within!,
		"roc_host_tcp_start_tls": Host.tcp_start_tls!,
		"roc_host_tcp_write": Host.tcp_write!,
		"roc_host_trace_baggage": Host.trace_baggage!,
		"roc_host_trace_close": Host.trace_close!,
		"roc_host_trace_current": Host.trace_current!,
		"roc_host_trace_fail": Host.trace_fail!,
		"roc_host_trace_open": Host.trace_open!,
		"roc_host_trace_set": Host.trace_set!,
		"roc_host_trace_start": Host.trace_start!,
		"roc_host_trace_subscribe": Host.trace_subscribe!,
		"roc_host_trace_take": Host.trace_take!,
		"roc_host_wasm_migrate": Host.wasm_migrate!,
		"roc_host_wasm_respond": Host.wasm_respond!,
		"roc_host_zone_offset": Host.zone_offset!,
		"roc_interval": Host.interval!,
		"roc_is_pending": Host.is_pending!,
		"roc_is_routing": Host.is_routing!,
		"roc_keep": Host.keep!,
		"roc_leave_prevent": Host.leave_prevent!,
		"roc_leave_retry": Host.leave_retry!,
		"roc_listen": Host.listen!,
		"roc_location": Host.location!,
		"roc_memo_done": Host.memo_done!,
		"roc_memo_get": Host.memo_get!,
		"roc_memo_last": Host.memo_last!,
		"roc_memo_new": Host.memo_new!,
		"roc_navigate": Host.navigate!,
		"roc_optimistic_set": Host.optimistic_set!,
		"roc_own_writes": Host.own_writes!,
		"roc_page": Host.page!,
		"roc_part": Host.part!,
		"roc_problem": Host.problem!,
		"roc_read_at": Host.read_at!,
		"roc_redirect_page": Host.redirect_page!,
		"roc_refresh": Host.refresh!,
		"roc_request": Host.request!,
		"roc_resync": Host.resync!,
		"roc_retry": Host.retry!,
		"roc_revalidate": Host.revalidate!,
		"roc_row_get": Host.row_get!,
		"roc_row_index": Host.row_index!,
		"roc_row_keys": Host.row_keys!,
		"roc_row_last": Host.row_last!,
		"roc_row_set": Host.row_set!,
		"roc_say": Host.say!,
		"roc_selector_is": Host.selector_is!,
		"roc_selector_new": Host.selector_new!,
		"roc_set_page": Host.set_page!,
		"roc_signal_get": Host.signal_get!,
		"roc_signal_latest": Host.signal_latest!,
		"roc_signal_new": Host.signal_new!,
		"roc_signal_set": Host.signal_set!,
		"roc_status": Host.status!,
		"roc_submission": Host.submission!,
		"roc_submission_clear": Host.submission_clear!,
		"roc_submission_drop": Host.submission_drop!,
		"roc_submission_retry": Host.submission_retry!,
		"roc_submissions": Host.submissions!,
		"roc_submit": Host.submit!,
		"roc_subscribe": Host.subscribe!,
		"roc_template": Host.template!,
		"roc_timeout": Host.timeout!,
		"roc_title": Host.title!,
		"roc_untrack": Host.untrack!,
		"roc_warn": Host.warn!,
	}
	targets: {
		inputs_dir: "targets/",
		arm64mac: { inputs: ["libhost.a", app] },
		x64mac: { inputs: ["libhost.a", app] },
		arm64musl: { inputs: ["rcrt1.o", "libhost.a", app, "libunwind.a", "libc.a"] },
		x64musl: { inputs: ["rcrt1.o", "libhost.a", app, "libunwind.a", "libc.a"] },
	}

import Actor
import ActorTimers
import ActorTurn
import AesGcm
import Blobs
import Browser
import Channel
import Cmd
import Context
import Db
import Endpoint
import Env
import Errored
import Events
import File
import Repeat
import Host
import Html
import Http
import HttpStatusCode
import Kv
import Live
import Loading
import Log
import Middleware
import Migrations
import P256
import Password
import Plugin
import Plugins
import Process
import Random
import Router
import Server
import Solid
import Submission
import Submissions
import Tcp
import Test
import Time
import Title
import Trace
import Search
import Leave
import Navigate
import Transition
import Variants
import Wasm

## A request as the host hands it over, everything it knows of it in one record: its method, its
## target (the path, and a query after a `?`), its headers (a `name: value` a line), its body, the
## bytes as they came, and the address of the connection it came on (`peer`: `203.0.113.7`, `::1`;
## for a GET a page reads as the host renders it, the page's). What else the host comes to know of
## a request goes here too.
HostRequest : { method : Str, target : Str, headers : Str, body : List(U8), peer : Str }

## A stream an answer sends (`respond!`'s `feed`): a loop, run with the host's `send!` and
## `sleep!`. The host keeps it boxed in a record: a box it doesn't look into. (A boxed function
## would be one it calls, and the functions in its argument would have to be boxed too.)
Feed : { run! : { send! : Str => Bool, sleep! : U64 => {} } => {} }

## The answer, as the host takes it (`Server.for_host`): its `kind` says which it sends, its `text`
## (0), the page (1), the stream (2), its `bytes` (3), the `upstream` the host fetches its body
## from (4), or a file the host serves from storage (5: `Stored`, its root and key in `upstream`). The
## page is boxed for the host to run
## (`run_for_host!`): run, it renders the page's components, its holes kept by the host, as JSON
## (`Html.serialize!`). The boxes an answer doesn't send do nothing, and the host releases them.
## A plugin's early path (`Plugin.Early`) is answered before the app, under the flag it names.
##
## `boxed` is the app's context (`init_for_host!`'s): the host keeps one reference for as long as
## the server runs, and gives each call one more, which this call lets go of when it ends.
respond_for_host! : HostRequest, Box(AppContext) => { status : U16, headers : Str, kind : U8, text : Str, bytes : List(U8), upstream : { method : Str, url : Str, headers : Str }, page : Box(() => Str), feed : Box(Feed) }
respond_for_host! = |given, boxed| {
	context = Box.unbox(boxed)
	request = { ..Server.from_http(given.method, given.target, given.headers, given.body), peer: given.peer }
	answered =
		match early!(request.method, given.target) {
			Ok(early) => (early.answer!)({ ..request, route: early.path })
			Err(NotEarly) => (program.respond!)(request, context)
		}
	# A redirect answering the browser's runtime comes back as one it can read (D-118); every cookie
	# `Secure` when the app's public URL is HTTPS (D-123).
	runtime_read = Endpoint.for_runtime(request, answered)
	secured = if (Env.public_url!().starts_with("https://")) Server.secure_cookies(runtime_read) else runtime_read
	answer = Server.for_host(secured)
	view! = answer.page
	{
		status: answer.status,
		headers: answer.headers,
		kind: answer.kind,
		text: answer.text,
		bytes: answer.bytes,
		upstream: answer.upstream,
		page: Box.box(|| Html.serialize!(view!())),
		feed: Box.box({ run!: answer.feed }),
	}
}

## The stream, sent to its end on the thread the host gave it.
stream_for_host! : Box(Feed) => {}
stream_for_host! = |boxed| {
	{ run! } = Box.unbox(boxed)
	run!({ send!: Host.send!, sleep!: Host.sleep! })
}

## A stream the host won't send (the answer wasn't one, or was to a HEAD), handed back here to be
## released: Roc lets go of the box, the function in it and what that captured.
drop_feed_for_host : Box(Feed) -> {}
drop_feed_for_host = |_| {}

## The server is starting, in three calls the host makes one after another (`server/host`'s
## `run`: `roc::init`, `roc::make_context`, `roc::started`). First this one, the platform's: the
## app's database is opened, where its program and
## `--database-url` say; the plugins are checked (any problem stops it here, with every one); the
## host is told the kinds of actor, and handed the plugins' files and their scripts' URLs; then the
## platform's tables, the plugins' and the app's migrations are applied (the platform's and the
## plugins' for its database). Then the app's `init!` makes its context (`context_for_host!`), and
## last the actors' timers are set again and the plugins' starts run, given it
## (`started_for_host!`). A check of the app's SQL (`--describe-sql`) makes only this first call:
## it needs the tables, not the app's context.
init_for_host! : {} => Try({}, Str)
init_for_host! = |{}| {
	database_opened!(program.database)?
	# The plugins, checked all at once: any problem stops the server, with every one.
	problems = Plugins.problems(program.plugins, program.routes).concat(Plugins.unmet!(program.plugins)).concat(methods_twice(program.actors)).concat(no_database!())
	if !problems.is_empty() {
		return Err(Str.join_with(problems, "\n"))
	}
	plugins = plugins_in_order()
	Host.actor_methods!(Str.join_with(program.actors.map(method_line), "\n"))
	# The plugins' files, which the host serves before the app, and their scripts, which every page
	# loads.
	for plugin in plugins {
		for file in plugin.files {
			Host.plugin_file!(Plugin.url(plugin.name, file), file.content_type, file.body)
		}
	}
	Host.page_scripts!(Str.join_with(plugins.join_map(|plugin| plugin.scripts.join_map(|script| plugin.files.keep_if(|file| file.path == script).map(|file| Plugin.url(plugin.name, file)))), "\n"))
	if Db.connected!() {
		# The platform's tables, then each plugin's (recorded as `<plugin>/<name>`), then the app's.
		theirs = plugins.join_map(|plugin| plugin.migrations.map(|migration| { name: "${plugin.name}/${migration.name}", sql: migration.sql }))
		Migrations.apply!(Migrations.own(flavor_of(program.database)).concat(theirs).concat(program.migrations))
	} else {
		Ok({})
	}
}

## Whether the server has no database while something has tables (the app's migrations, a
## plugin's): `Postgres` with no `--database-url` (`DATABASE_URL`), a deploy that forgot
## it. Outside `--dev` and `--debug` that stops the server, saying what has tables (else it would
## start, its tables never made, and fail at each query: the jobs plugin's workers would quietly
## stop); under them, a line on the log says so and it starts, as a test or a page without the
## database may. Nothing with tables, or a check of the app's SQL (`--describe-sql`): nothing.
no_database! : () => List(Str)
no_database! = || {
	wanting = (if (program.migrations.is_empty()) [] else ["the app"]).concat(program.plugins.keep_if(|plugin| !plugin.migrations.is_empty()).map(|plugin| plugin.name))
	if Db.connected!() or wanting.is_empty() or !Host.setting!("describe_sql").is_empty() {
		[]
	} else if Env.dev!() or Env.debug!() {
		Log.warn!("rocx server: no database, so these tables aren't made, and what reads them fails", { tables: Str.join_with(wanting, ", ") })
		[]
	} else {
		["no database: ${Str.join_with(wanting, ", ")} ${if (wanting.len() == 1) "has" else "have"} tables (migrations), and the program's `database: Postgres` has no --database-url (DATABASE_URL): set it where the server runs, or say `database: Sqlite(path)` in the program"]
	}
}

## The app's context: its `init!`, given the text of `--context-file` (the host's `context`
## setting), after the migrations, so it may read the database. Boxed, for the host to keep for as
## long as the server runs and hand to every call that runs the app's code: a request
## (`respond_for_host!`), a plugin's call (a job: `isolated_for_host!`), a background loop and an
## actor's turn. Its `Err` stops the server.
context_for_host! : {} => Try(Box(AppContext), Str)
context_for_host! = |{}| {
	made = (program.init!)(Host.setting!("context"))?
	Ok(Box.box(made))
}

## The last of the start, given the app's context: the actors' timers a stop left waiting, set
## again (D-057: a timer may fire at once, and an actor's turn needs the context), then the plugins'
## starts, in their order (the first `Err` stops the server; a jobs plugin's queues again the jobs
## a stop cut short), one line on the log naming them (what each added too, under `--debug`), and
## under `--dev` the places to open, for the host to list (D-111).
started_for_host! : Box(AppContext) => Try({}, Str)
started_for_host! = |boxed| {
	context = Box.unbox(boxed)
	if Db.connected!() {
		ActorTimers.load!()?
	}
	plugins = plugins_in_order()
	for plugin in plugins {
		for start! in plugin.starts {
			match start!(context) {
				Ok({}) => {}
				Err(why) => return Err("${plugin.name}: ${why}")
			}
		}
	}
	Plugins.log!(plugins, Env.debug!())
	# Under --dev, the places to open (the plugins', the app's own among them), for the server to
	# list under its address (D-111).
	if Env.dev!() {
		Host.dev_links!(Plugins.links_text(plugins))
	}
	Ok({})
}

## The plugins in the order their needs put them, each with only its migrations for the app's
## database (for the log and the database).
plugins_in_order : () -> List(Plugin.Running(AppContext))
plugins_in_order = || {
	flavor = flavor_of(program.database)
	Plugins.ordered(program.plugins).map(|plugin| { ..plugin, migrations: plugin.migrations.keep_if(|migration| applies(migration.on, flavor)) })
}

## The app's flavor of SQL: Turso's is SQLite's.
flavor_of : [Postgres, Sqlite(Str), Turso(Str)] -> [Postgres, Sqlite]
flavor_of = |database|
	match database {
		Postgres => Postgres
		Sqlite(_) => Sqlite
		Turso(_) => Sqlite
	}

## Whether a plugin's migration for `on` (`Plugin.Migration`) is one for the app's database.
applies : [Any, Postgres, Sqlite], [Postgres, Sqlite] -> Bool
applies = |on, flavor|
	match (on, flavor) {
		(Any, _) => Bool.True
		(Postgres, Postgres) => Bool.True
		(Sqlite, Sqlite) => Bool.True
		_ => Bool.False
	}

## The app's database, opened where its program and `--database-url` say (D-045, D-046):
## `Postgres` at the URL, and none without one (see `no_database!`); `Sqlite(path)` or `Turso(path)` at the URL when it
## is a `sqlite:` or a `turso:` one (either engine: the SQL is SQLite's), or else at `path`. A URL
## of the other flavor stops the server, saying which the app wants; but a check of the app's SQL
## (`--describe-sql`, D-058), which opens a scratch database of the app's kind, leaves a Postgres
## URL alone for a SQLite or Turso app (DATABASE_URL may be set in a shell).
database_opened! : [Postgres, Sqlite(Str), Turso(Str)] => Try({}, Str)
database_opened! = |wanted| {
	url = Host.setting!("database_url")
	checking = !Host.setting!("describe_sql").is_empty()
	file_url = url.starts_with("sqlite:") or url.starts_with("turso:")
	given =
		match wanted {
			Sqlite(_) | Turso(_) if checking and !file_url => ""
			_ => url
		}
	match wanted {
		Postgres =>
			if given.is_empty() {
				Ok({})
			} else if file_url {
				Err("the app's database is Postgres (its program's `database`), and --database-url (or DATABASE_URL) is a sqlite: or turso: one: give it a postgres:// URL, or say `database: Sqlite(path)` in the program")
			} else {
				opened!(given)
			}
		Sqlite(path) => file_opened!(given, file_url, "sqlite:${path}", "SQLite", "Sqlite(\"${path}\")")
		Turso(path) => file_opened!(given, file_url, "turso:${path}", "Turso", "Turso(\"${path}\")")
	}
}

## A SQLite or Turso app's file: at `--database-url` when it is a `sqlite:` or a `turso:` one, or
## else at the program's (`url`).
file_opened! : Str, Bool, Str, Str, Str => Try({}, Str)
file_opened! = |given, file_url, url, name, said| {
	if given.is_empty() {
		opened!(url)
	} else if file_url {
		opened!(given)
	} else {
		Err("the app's database is ${name} (its program's `database: ${said}`), and --database-url (or DATABASE_URL) isn't a sqlite:<path> or turso:<path> one: leave it unset (DATABASE_URL too) for the program's file, or say `database: Postgres` in the program")
	}
}

opened! : Str => Try({}, Str)
opened! = |url|
	match Host.db_open!(url) {
		Ok(_) => Ok({})
		Err(why) => Err("the database: ${why}")
	}

## The early path `target` is (a path and its query) for `method`, when the server has a flag it
## is under: a `Get` answers HEAD too.
early! : Server.Method, Str => Try(Plugin.Early, [NotEarly])
early! = |method, target| {
	path =
		match target.split_first("?") {
			Ok({ before, .. }) => before
			Err(_) => target
		}
	if !path.starts_with("/__rocx/") {
		return Err(NotEarly)
	}
	dev = Env.dev!()
	debug = Env.debug!()
	test = Env.test!()
	flagged = |under| under.any(|flag| (flag == Dev and dev) or (flag == Debug and debug) or (flag == Test and test))
	wanted = |each| each.method == method or (each.method == Get and method == Head)
	match program.plugins.join_map(|plugin| plugin.early).find_first(|each| wanted(each) and Plugin.matches(each.path, path) and flagged(each.under)) {
		Ok(each) => Ok(each)
		Err(_) => Err(NotEarly)
	}
}

## What the server runs in the background, each loop a call of its own: each plugin's loops, and its
## checks (each run once), by where they are in the plugins' order.
Loop : [Plugged(U64, U64), Checked(U64, U64)]

loops! : () => List(Loop)
loops! = || {
	plugins = Plugins.ordered(program.plugins)
	plugins.map_with_index(|plugin, p| plugin.loops.map_with_index(|_, l| Plugged(p, l)).concat(plugin.checks.map_with_index(|_, c| Checked(p, c)))).join_map(|each| each)
}

background_count_for_host! : {} => U64
background_count_for_host! = |{}| loops!().len()

## Runs the background loop at `index` to its end, given the app's context: a plugin's loop (until
## it returns, or the server stops); a plugin's check, once.
background_for_host! : U64, Box(AppContext) => {}
background_for_host! = |index, boxed| {
	context = Box.unbox(boxed)
	match loops!().get(index) {
		Ok(Plugged(p, l)) =>
			match Plugins.ordered(program.plugins).get(p) {
				Ok(plugin) =>
					match plugin.loops.get(l) {
						Ok(each) => (each.run!)(context)
						Err(_) => {}
					}
				Err(_) => {}
			}
		Ok(Checked(p, c)) =>
			match Plugins.ordered(program.plugins).get(p) {
				Ok(plugin) =>
					match plugin.checks.get(c) {
						Ok(check) =>
							match (check.run!)(context) {
								Ok(said) => if (said.is_empty()) {} else Log.info!(said, { check: check.name })
								Err(why) => Log.warn!(why, { check: check.name })
							}
						Err(_) => {}
					}
				Err(_) => {}
			}
		Err(_) => {}
	}
}

## Runs a plugin's call in a call of its own (`Host.isolated!`, `Plugin.isolated!`: a job, for
## the jobs plugin), named `<plugin>.<name>`, given the app's context and its input. What it
## answers, or why it failed; a crash in it ends this call only.
isolated_for_host! : Str, Str, Box(AppContext) => Try(Str, Str)
isolated_for_host! = |what, input, boxed| {
	context = Box.unbox(boxed)
	match program.plugins.join_map(|plugin| plugin.calls).find_first(|call| call.name == what) {
		Ok(call) => (call.run!)(context, input)
		Err(_) => Err("nothing in the app is called ${what}")
	}
}

## Runs one of the platform's own calls (`rocx:…`, a name no plugin's call can have: its actors'
## timers' rows) in a call of its own. They need no app context: the host runs them before the
## app's `init!` has made it too (the timers set again at the start).
platform_isolated_for_host! : Str, Str => Try(Str, Str)
platform_isolated_for_host! = |what, input| ActorTimers.isolated!(what, input)

## An actor's turn, which its mailbox in the host runs (`actors.rs`): the actor of kind `kind`
## called `key`, its state as its last turn left it (`kept`, when `loaded`; else it is read), the
## call (`Actor.call_of`: the method's name, a newline, its input as JSON), and the app's context,
## which the method is given. Its next state and its reply, or why it has none: its kind or the
## method isn't the app's, or the method doesn't take the input. A crash in it ends the turn only.
actor_for_host! : Str, Str, Bool, Str, Str, Box(AppContext) => Try({ state : Str, reply : Str }, Str)
actor_for_host! = |kind, key, loaded, kept, call, boxed| {
	(name, input) =
		match call.split_first("\n") {
			Ok({ before, after }) => (before, after)
			Err(_) => (call, "")
		}
	match program.actors.find_first(|actor| actor.kind == kind and actor.method == name) {
		Ok(actor) => ActorTurn.run!(actor, Box.unbox(boxed), key, loaded, kept, input)
		Err(_) =>
			if program.actors.any(|actor| actor.kind == kind) {
				Err("${kind} has no method called ${name}")
			} else {
				Err("no kind of actor is called ${kind}: the app has none (a type with `name` and `initial`, and its methods: `Actor.method`)")
			}
	}
}

## A method of one of the app's kinds of actor, as the host reads it (`Host.actor_methods!`): its
## kind, its name and its lane, between tabs.
method_line : { kind : Str, method : Str, lane : [Normal, Urgent], run! : app_context, Str, Str, Str => Try({ state : Str, reply : Str }, Str) } -> Str
method_line = |actor| {
	lane =
		match actor.lane {
			Normal => "normal"
			Urgent => "urgent"
		}
	"${actor.kind}\t${actor.method}\t${lane}"
}

## Two methods of one kind with one name: the host would only ever run the first.
methods_twice : List({ kind : Str, method : Str, lane : [Normal, Urgent], run! : app_context, Str, Str, Str => Try({ state : Str, reply : Str }, Str) }) -> List(Str)
methods_twice = |actors|
	actors
		.map_with_index(|actor, index| { actor, index })
		.keep_if(|each| actors.take_first(each.index).any(|other| other.kind == each.actor.kind and other.method == each.actor.method))
		.map(|each| "the kind of actor ${each.actor.kind} has two methods called ${each.actor.method}: give each its own name")

## Runs a box the host keeps: a page's (its markup), a hole, a memo, a fallback; its answer as JSON.
run_for_host! : Box(() => Str) => Str
run_for_host! = |runner| {
	run = Box.unbox(runner)
	run()
}
