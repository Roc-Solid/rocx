# Roc Solid's server platform

The server platform runs a Roc Solid app as one native executable. Roc compiles the app and the
platform's Roc modules (`platform/*.roc`) to native code, and links them with a Rust host
(`host/`), which answers HTTP with tokio and hyper. The one process answers pages and endpoints,
renders components, streams events, keeps live channels, actors and in-memory values, runs what
plugins add (jobs and cron, email), and talks to the app's database: Postgres, or SQLite in the
server's own process (D-045), optionally on Turso's engine (D-046). Pages are rendered with
rocx-engine (`engine/`), the engine the browser and the phones run too (D-158).

An app is two programs that talk over HTTP: this one, and the browser's (`web/`, Roc compiled to
wasm). Both compile the same components. The modules components and endpoints are written with
(`Html`, `Solid`, `Server`, `Endpoint`…) live in `web/platform`, and rocx copies them into
`server/platform` before each build (`rocx-cli/Hosts.roc`'s `shared_modules` and `sync_shared!`).
Git ignores the copies (`server/platform/.gitignore`, which the same step writes). Edit them in
`web/platform`, never here.

Read this when you are about to change the server platform: its host, its Roc modules, or how it
builds and runs. For how to use the platform in an app, the docs site's platform pages
(`/platform`) are the place to start; the generated reference (`/platform/reference`) lists every
exposed function.

## Quick start

```sh
just setup                  # the toolchain, once: Zig and Rust (unless PATH's will do), the Roc fork, bin/rocx
just dev                    # the docs site on this platform: http://localhost:8080, rebuilt on save
just db                     # a Postgres in Docker; prints its DATABASE_URL (a SQLite app needs none)
bin/rocx build app --out out    # an app with routes/, as deployed: out/server (Building, below)
out/server --port 8080      # --help lists every flag (Running, below)
just test-server            # this platform's tests (DATABASE_URL for the Postgres ones)
```

While working on an app, `rocx dev <dir>` builds and runs it, rebuilt as you save.

## The big picture

### The pieces

The Rust host (`host/src/`):

| File | What it does |
| --- | --- |
| `lib.rs` | The executable's `main`: reads the flags, starts tokio and Roc's threads, runs the start, serves, stops. Also `--describe-sql`. |
| `http.rs` | The HTTP server: the flags (`Config`, `USAGE`), the paths the host answers itself, `--static` and `--file` files, the call into Roc, and sending each kind of answer (text, bytes, a stream, a forward, a stored object). |
| `coroutine.rs` | Roc's threads. Every call into Roc is a stackful coroutine that pauses while an effect waits (D-027). |
| `roc.rs` | Roc's memory (each call's list of allocations), crashes, and the calls into the app (`respond`, `stream`, `init`, `background`, `isolated`, `actor`, `run_kept`). The jump target around every call into Roc, which `roc_crashed` jumps back to, is `engine/src/guard.c` (one copy, compiled by the engine's build). |
| `preempt.rs` | The watchdog that cuts off Roc that runs past its deadline without ever waiting (D-057). |
| `hosted.rs` | Every hosted function `platform/Host.roc` declares, and how a call waits on a future (`wait`). |
| `render.rs` | Renders a page of components with the one engine (`engine/`, rocx-engine's server mode, `engine/src/server.rs`, which writes the HTML and the document): hands it the server's Roc (`HOOKS`) and a platform per render that answers a page's endpoint reads in-process; `Host.fetch!` and `<Navigate>`'s redirect. The engine's `hosted.rs` is the server's symbols for web/platform's part of `Host.roc` (signals, memos, rows, contexts…). |
| `disk.rs` | `File`: files read and written, as the command-line platform's (cli/host), on a blocking thread (D-185). |
| `db/` | The database: `mod.rs` (the shared interface), `postgres.rs`, `sqlite.rs`, `turso.rs`, and `check.rs` (`--describe-sql`, D-058). |
| `commands.rs` | `Cmd`: a program run to its end on a blocking thread, in a process group of its own, killed with what it started when its time is up, its output kept to a cap (D-185). |
| `client.rs` | `Http`: requests to other servers, kept-alive connections, redirects, and the body of a `Forward`. |
| `proxy.rs` | Which proxy an outgoing request takes. |
| `tls.rs` | The rustls configuration every outgoing TLS connection uses. |
| `tcp.rs` | `Tcp`: sockets that belong to one call. |
| `live.rs` | `Live`: topics and rooms in memory. |
| `channels.rs` | Channels: the tab's stream `GET /rocx/live` and `POST /rocx/live/send` (D-020, D-057). |
| `actors.rs` | Actors: the router task, two bounded mailboxes per awake actor (urgent and the rest), timers. |
| `timers.rs` | `Process`: intervals and stop hooks set at the start, run as calls of their own (D-151). |
| `wasm.rs` | `Wasm`: other apps' server halves, wasm modules run by wasmtime (the `wasm` feature), each on a data directory of its own (below). |
| `kv.rs` | `Kv`: values by key in memory. |
| `blobs.rs` | Objects for packages/file-storage's `file:` and `memory:` buckets (D-047). |
| `files.rs` | Plugins' files and the scripts every page loads (D-050). |
| `images.rs` | `enhanced:src`'s smaller copies of photos: the queue, its two workers, the directory (D-125). |
| `memory.rs` | Named values the platform's start sets for its own modules (`Host.store_get!`, `store_set!`). |
| `settings.rs` | What the server was started with, for Roc (`Host.setting!`). |
| `dotenv.rs` | The file `--env-file` names, read into the environment as the server starts (D-088, D-098). |
| `logging.rs` | The log: one queue, one writer thread, pretty or JSON lines. |
| `trace.rs` | Traces (D-199): each call's spans (kept in its context, so they pause and resume with it), W3C `traceparent`, and the finished spans each exporter takes. |
| `roc_platform_abi.rs` | Glue generated from `platform/main.roc` (`just glue`). Don't edit it. |

The platform's Roc (`platform/`):

- `main.roc` is the header: what an app must provide (`program`), the entry points the host calls
  (`roc_respond`, `roc_init`, `roc_stream`…: `respond_for_host!`, `init_for_host!` and so on, all
  defined in this file), and the hosted functions. Its `##` comment is the platform's own summary.
- `Host.roc` declares the hosted functions. Apps never import it.
- The server's own exposed modules: `Db`, `Kv`, `Live`, `Actor`, `Log`, `Time`, `Tcp`, `Http`,
  `Env`, `Random`, `AesGcm`, `P256`, `Password`, `Blobs`, `Plugin`, `Process`, `Trace`, `Cmd`, `File`,
  `Wasm`, `Test`, and `Navigate` (the server's `<Navigate>`, which answers with a 303).
- Internal modules: `Migrations` (the platform's tables, and applying migrations), `Plugins`
  (checking, ordering and logging plugins), `ActorTurn` and `ActorTimers` (an actor's turn and its
  durable timers), `FlashStore` (where a form's flash waits), `ErrorLog` (where a request's failure is
  told), and `HttpResponse` (what
  `Http.fetch!` answers, which apps name `Http.Response`: a module of its own because its `json`
  and `bytes` methods would meet `Http.json` and `Http.bytes` inside `Http`).
- The shared modules, copied from `web/platform` (`shared_modules` in `rocx-cli/Hosts.roc`): `Html`,
  `Solid`, `Repeat`, `Loading`, `Errored`, `Context`, `Router`, `Search`, `Leave`,
  `HttpStatusCode`, `Transition`, `Title`, `Browser`, `Variants`, `Action` (and `Submitted`, what it
  reads, not exposed), and HTTP's `Server`, `Endpoint`, `FormBody`, `Channel`,
  `Middleware`, `Events`. They aren't committed: `just setup`, every `just` recipe that builds or
  checks, and every rocx command on an app write them (`rocx self-build`, `Dev.tools!`), so a fresh
  clone compiles once set up, and a pull that changes web/platform's reaches them at the next build.

The app: `main.roc` calls `App.program({ … })`, and `rocx build` writes `Generated/App` (the
program: routes, middleware, migrations, actors), `Generated/Routes`, `Generated/Api` (the
contract) and `Generated/Handlers`. `site/main.roc` and `examples/*/main.roc` are real ones.

### How a request flows

1. tokio accepts the connection and hyper serves it over HTTP/1.1 (`http::serve`). The socket gets
   a 20 s deadline for unacknowledged writes, so a vanished client is noticed (Channels, below).
2. The host answers some paths itself, without Roc (`http::answer`, in this order):
   - under `--dev`: the reload stream `/__reload`, its script `/__reload.js`, `POST
     /__rocx/dev/log` (a phone's dev client's log, D-063), and `POST /__rocx/dev/failed` and
     `/__rocx/dev/reload`, rocx dev's word for the pages (`dev.rs`, D-240: a failed build's
     reports, shown over each page, or a reload; taken only from this machine and without a
     browser's `Origin`). Under `--dev` a crash answers a request for a page with a page that
     reloads once the fix is built;
   - a plugin's file (`files.rs`, D-050), before the app's middleware can refuse it;
   - under `--debug`: `GET /__rocx/plugin-files` and `GET /__rocx/allocations`;
   - the channels' `/rocx/live` and `/rocx/live/send` (`channels.rs`);
   - for `GET` and `HEAD`, a photo's copy under `/rocx/images/` (D-125), then a `--file` or a file
     in a `--static` directory.

   Among the static files may be `rocx/pages.txt`, the manifest of a wasm split by page (D-226):
   the server reads it as it starts, and a page's bootstrap then names the chunks the page loads
   (`data-chunks`, beside `data-page`), by the number the page's root said; a document that names
   no page (a path no page has) says `data-chunks=""`, main alone (D-253). A page's line names the
   `<Lazy>` parts it may show too, each with its chunks (D-254): the bootstrap names them all
   (`data-parts`), for the browser to load a part's chunks when it first shows, and adds the chunks
   of those the server rendered to `data-chunks`. A document that names no page names every part of
   the build, as its code (the root layout, the error page) is main's, which may show any.

   A browser whose root has no table of the app's pages asks whether a path is one before it
   navigates there or fetches it ahead (D-226: a `GET` with `x-rocx-page: ask`). For any of the
   paths above the host answers the question and sends nothing else: 204, `x-rocx-page: none`,
   `cache-control: no-store`. The router of an app with two or more pages does the same for an
   endpoint's path, before the endpoint or its folders' middleware runs (`Server.asks_page`,
   `Server.not_a_page`); a page answers as ever, and a path nothing has with the error page. A
   read a page makes as it renders (in-process, below) doesn't carry the question.
3. Anything else goes to Roc (`http::from_roc`). The host drops the `x-rocx-channel` and
   `x-rocx-tab` headers (only the host may send them), reads the body (up to `--max-body`, else
   413), and runs `roc::respond` as a coroutine on one of Roc's threads.
4. In Roc, `respond_for_host!` turns the host's record (`HostRequest`: method, target, headers,
   body, peer) into a `Server.Request`, its method read once into a tag (`Server.Method`: `Get`,
   `Post`… or `Other("PROPFIND")`, D-208). A plugin's early path (`Plugin.Early`, under its flag)
   answers first. Otherwise `program.respond!` runs. For an app built by rocx, that is
   `Generated/App`: it sets `request.route`, sends a channel's end (`x-rocx-channel: close`)
   straight to the route's `on_close!`, and runs everything else through the platform's cross-site
   check (`Middleware.same_origin`, unless the app says `cross_site: Allowed`), then the app's
   middleware (`routes/+middleware.roc`) around its routes (`Routes.respond!`, which runs the
   `+middleware.roc` of each directory the route is in, outermost first, D-103) and a path nothing
   answers. Every URL is a route file (D-116): a package's handlers and the OpenAPI document are
   answered by the app's route files that call them. `Server.clear_flash` runs on the way out.
5. `Server.for_host` flattens the `Server.Response` for the host. Its `kind` says which body it
   has (table below).
6. Back in the host, in the same call: a handler's `Router.revalidate!` keys become an
   `x-rocx-revalidate` header. A `Page` is rendered there and then (`render::render_page`), except
   for HEAD. If a read the page made was redirected by its middleware, the page's answer becomes
   that redirect.
7. A crash anywhere in the call is a 500 (`Something went wrong.`, or the message under `--dev`),
   and a `rocx server: Roc crashed` error on the log. The server goes on.
8. The host sends the answer. Text and bytes get a `server-timing` header with Roc's time. Under
   `--dev`, an HTML answer gets the reload script before `</body>`, and any answer without a
   `cache-control` gets `no-store`.

| Body (`Server.Body`) | Made with | `kind` | What the host does |
| --- | --- | --- | --- |
| `Text(Str)` | `Server.response`, `refused`, `redirect`… | 0 | Sends it. |
| `Page(() => Html)` | a route's page | 1 | Renders it in the same call (`render.rs`, with the engine). |
| `Events(Events(Str))` | `Server.events` | 2 | Runs the stream as a call of its own (`stream_for_host!`), writing each event as it comes. |
| `Bytes(List(U8))` | `Server.response`'s `body: Bytes(…)` | 3 | Sends them as they are. |
| `Forward(Upstream)` | `Server.forward` | 4 | Fetches the body from elsewhere and sends it on as it arrives, never through Roc. |
| `Stored(…)` | `Server.stored` | 5 | Sends an object `Blobs` keeps, with ranges and an ETag. |

The boxes an answer doesn't use (the page, the stream) do nothing, and the host releases them.

### How the server starts and stops

1. The file `--env-file` names, if it names one, is read into the environment, in `main`, while
   it is the only thread (`dotenv.rs`, D-088, D-098; Settings, below). A line that isn't a setting,
   or a named file that isn't there, stops the server (exit 2). Then the flags are read
   (`Config::parse`). An unknown flag, or one that is gone (`--migrations`, `--job-workers`,
   `--smtp-url`…), stops the server with a message saying where it went.
2. tokio's runtime starts, then Roc's threads (`coroutine::start`).
3. The host takes its address. A port in use stops the server here (`Address already in use`,
   exit 1), before anything else has started.
4. The host keeps the settings (database URL, `--dev`, `--debug`, the public URL, the context
   file's text) and starts the actors' router.
5. The start runs in Roc, as three calls one after another (`roc::init`, `roc::make_context`,
   `roc::started`):
   - `init_for_host!`: the log takes the app's format; the database opens; the plugins are checked
     (every problem at once stops the server, and so does no database while the app or a plugin
     has tables, outside `--dev` and `--debug`: `no_database!`, D-045); the host learns the kinds
     of actor and the plugins' files and scripts; the migrations run: the platform's, then the
     plugins', then the app's.
   - `context_for_host!`: the app's `init!` makes its context.
   - `started_for_host!`: actors' timers left from the last run are set again, the plugins'
     `starts` run in order, one line names them (`rocx plugins: jobs, email`; what each added at
     debug), and under `--dev` their links go to the host (`Host.dev_links!`, D-111), which lists
     them under its address as it starts to answer.
   An `Err` or a crash in any of them stops the server.
6. The background loops start: the plugins' loops and checks (`roc_background_count`), each a call
   of its own. One that crashes starts again a second later. The intervals the start set
   (`Process.set_interval!`, D-151) start too: each first runs `ms` from now.
7. The host handles SIGTERM and ^C from here on, logs what the file set (`rocx server: settings
   read`), then `rocx server: http://… (Roc, native)`, and answers requests. A stop asked for the
   moment that line is out is a stop, as any later one is (before the start's end, the signal
   ends the process at once).

Stopping (SIGTERM, or ^C): the server logs `rocx server: stopping`, stops listening, and waits up
to ten seconds for the requests and streams still running. The background loops are told to stop
(`Plugin.stopping!`; `Live.next!` answers `Gone`), and so are the intervals (a run under way
finishes, none starts); once the intervals' last runs have ended, the stop hooks run, once each,
in the order they were set (`Process.on_stop!`). The host waits up to ten seconds for all of it.
A job cut short runs again at the next start. The log is flushed before the process exits.

## The app's program

```roc
app [program] { pf: platform "…/server/platform/main.roc" }

program = {
    init!: |started| Ok({ started: started }),  # the app's context, made once at the start
    respond!,                                   # every request, given the context
    database: Postgres,                         # Postgres, Sqlite(path) or Turso(path)
    migrations: [{ name: "0001_tables.sql", sql: tables }],   # import "0001_tables.sql" as tables : Str
    actors: [Actor.handler(Carts.add)],         # every actor method (Actors, below)
    plugins: plugins.map(Plugin.running),       # what packages add (Plugins, below)
    routes: [],                                 # the app's own routes, which plugins' root files mustn't meet
}
```

`main.roc`'s `requires` section is the authority for these fields. An app with routes never
writes this record. `rocx build` writes `Generated/App`, and the app's `main.roc` calls it:

```roc
program = App.program({
    init!: |_started| Ok({}),
    database: Sqlite("data/plate.db"),          # optional: Sqlite("data/app.db") by default
    cross_site: Refused,                        # optional: Refused by default
    plugins: [Email.plugin({})],                # optional: none by default
    links: [{ label: "Jobs", path: "/admin/jobs" }],   # optional: listed under --dev (D-111)
})
```

`App.program` fills in the rest: every route behind its directories' middleware (`+middleware.roc`
files under `routes/`, `routes/+middleware.roc` around every request: every URL is a route file,
D-116), the migrations in `migrations/*.sql` (embedded), the actor methods the app's modules
define, and the routes' claims. A plugin of its own, named `app`, comes
first and adds only links: the app's stories, its OpenAPI page or document, then `links`.
`App.jobs` lists the kinds of job the modules define, for the jobs plugin. The log's format is no
field: `ROCX_LOG` says it (The log, below). The OpenAPI document is no field either: an app serves
it from route files of its own with packages/openapi (`routes/openapi.json/+server.roc` calling
`OpenApi.document_route(request, Api.openapi)`, `routes/openapi.html/+server.roc` calling
`OpenApi.page_route(request, Swagger)` or `Scalar`; README.md, "OpenAPI"), and rocx writes
`Api.openapi` only for an app whose code names it.

### `init!` and the app's context

`init!` runs once, when the server starts, after the migrations, so it may read the database. It
is given the text of `--context-file` (empty without one). Its `Err` stops the server.

The context it makes is whatever the app wants to read everywhere: settings, handles, even
functions. The host keeps it boxed for as long as the server runs (D-065) and hands it to every
call that runs the app's code: a request (`respond!`), a job's run, an actor's turn, and a
plugin's calls, loops, starts and checks. Nothing changes it, and Roc's reference counts are
atomic, so calls on every thread share it at once. It is never copied or freed.

A call made while `init!` runs can't have the context yet. If `init!` asks an actor, for example,
the ask is refused with a message saying so; only the platform's own calls run before the context
exists. `server/test/context.test.mjs` checks all of this.

## Endpoints: the contract and its handlers (D-037)

An endpoint is a method in a route's `+server.roc`. `rocx build` turns the route files into two
modules: a contract that both programs share, and the handlers only the server has.

```roc
# routes/(members)/api/b/[board]/+server.roc, the data of the page at /b/<board> (D-100)
# every handler is annotated; rocx build copies its types into Api
get! : { request : Server.Request, params : { board : Str }, context : Middlewares.Member } => Try(Board.Data, Endpoint.Refusal)

# Generated/Api.roc, the contract: the same in the browser's copy; any module may import it
get_b_board : { board : Str } -> Endpoint(context, {}, Board.Data)
get_b_board = |params| Endpoint.remote(Get, "/api/b/${Server.encode_segment(params.board)}")

# Generated/Handlers.roc, the server's alone: what Routes answers with
get_b_board = |params| Endpoint.bind(Api.get_b_board(params), |request, context, {}| Route_MembersApiBBoardServer.get!({ request, params, context }))

# a page reads it; any module's handler (an MCP server's tools too) sends it, in-process, through
# the route and its middleware (D-102)
board = Api.get_b_board({ board: "launch" }).read!()
sent = Api.get_b_board({ board: "launch" }).send!({})      # Try(Board.Data, Server.Problem)
```

**`Generated/Api`** says what each endpoint is: its method, its URL, and the types its handler's
annotation gives (its params, its body, its answer; a channel's `Channel(who, message, said)`;
what `events!` streams). Its context type is left open. It imports the modules those types name,
and no route file. So a store module, a job, an actor or another route can import it and call
`Api.channel_b_board({ board: board }).publish!(news)` with full types. Its method is an `Endpoint.Method`: `Get`,
`Post`, `Put`, `Patch` or `Delete`, and `Channel` for a channel's (an `events!` is a `Get`). An
endpoint of the app's own outside the routes (a test's) is made the same way:
`Endpoint.local(Post, "/shout", |request, context, said| Ok(said))`.

Each endpoint is named by its method and its path's parts, a leading `api/` left out (D-215):
`get_b_board` for `get!` in `routes/(members)/api/b/[board]/`, `post_tasks_toggle` for `post!` in
`routes/api/tasks/toggle/`. Only the first part goes, and only with more after it:
`routes/api/+server.roc` is `get_api`, and `routes/admin/api/stats/` is `get_admin_api_stats`. Two
endpoints that would have one name (a `get!` in `routes/x/` and in `routes/api/x/`) are refused by
every build, which names both files; a file that only answers by hand (`respond!`) has no name in
Api.

A page's endpoints are under `api/` at the page's path (D-100): a path is a page or an endpoint,
and a folder with both is refused by every build (D-172).

`rocx build` refuses, at the handler's line: a handler without an annotation, an annotation it
can't read, and a type defined in the route file itself (Api can't import the route file, so move
the type into a module of its own).

**Typed params (D-092).** A param is `Str` unless the annotation says otherwise:
`params : { id : I64 }` (a number, `Bool`, or a union of tags written out, `[Draft, Live]`, as
well). The router reads the path's part as that type (with `FormBody`, as a form's field), and a
part that doesn't read is no match: a 404, before the route's middleware or handler runs. The type
is the param's directory's: the handlers and the page in `[id]/` that name it must agree, and the
pages and layouts below are given it. A page says its own with a type in the page,
`Params : { id : I64 }` (D-101). Nothing is read across directories, so a page whose endpoint is
under `api/` says the type again. Api's and Paths' URLs write it back with
`Server.encode_param` (`Paths.monitors_id({ id: 7 })`), and the OpenAPI document gives the
parameter its type's schema.

```roc
# routes/api/monitors/[id]/+server.roc
get! : { request : Server.Request, params : { id : I64 }, context : {} } => Try(Report.Detail, Endpoint.Refusal)
get! = |{ params, .. }| Ok(Status.detail!(params.id)?)

# routes/monitors/[id]/+page.rocx
Params : { id : I64 }

# Generated/Api.roc
get_monitors_id : { id : I64 } -> Endpoint(context, {}, Report.Detail)
get_monitors_id = |params| Endpoint.remote(Get, "/api/monitors/${Server.encode_param(params.id)}")
```

**`Generated/Handlers`** binds each contract to its handler with `Endpoint.bind`, so the compiler
checks that they agree. It imports every route file. `Generated/Routes` answers requests with these
endpoints. Code that calls an endpoint on the server sends Api's contract (`.send!(arg)`): the
host answers it in-process (`roc_fetch`, then `in_process`), through the app's `respond!`, so the
endpoint's middleware runs, with the request's headers (cookies, `authorization`), the method, the
body and its `content-type` (D-103). A route file that answers with another route's handler
directly binds it itself, as `site/routes/api/calls/+server.roc` does:
`Endpoint.bind(Api.x(params), |r, c, b| Route_XServer.post!(…))`, importing the route's module
(`Generated/Route_XServer`: every route's module's name starts with `Route_`, D-246).

**An answer of its own (D-106).** A handler's `Ok` is sent as JSON, unless its annotation's answer
is `Server.Response`: then `Ok(response)` is sent as it is, a text, a file, a redirect that sets a
cookie, and its refusals are as any handler's. `Generated/Routes` answers it with
`Endpoint.respond_as_is!` (the rest with `Endpoint.respond!`), and `/openapi.json` gives it any
type and no schema (`OpenApi.as_is`). Its contract's answer is `Server.Response` too, which the
typed client doesn't read: a page links to it, posts a form to it (a redirect is followed, D-095),
or reads a submission's `error!()`, never its `result!()`.

```roc
# routes/api/_verify/[file]/+server.roc: the file a service fetches to check the site is ours
get! : { request : Server.Request, params : { file : Str }, context : c } => Try(Server.Response, Endpoint.Refusal)
get! = |{ params, .. }|
	if params.file == "token.txt" {
		Ok(Server.response({ type: "text/plain; charset=utf-8", body: Text("token=abc") }))
	} else {
		Err(NotFound)
	}
```

A handler that answers JSON but sometimes its own (a cookie with its result, a plain form's
redirect) keeps its result's type and answers those with the refusal `Answer(response)`, sent as it
is too.

**A failure on the server's side (D-163).** A query that failed, or a service that didn't answer,
is the refusal `Failed(why)`. `why` goes on the server's log, an error with the request's `path`,
`method` and `route`, and the client gets a plain 500, `Internal server error`, never why: a
database's text can name the app's tables, columns and values. A plain form's flash says the same.

A database's errors are refusals as they come (D-208), so a handler `?`s a query, or a store
function of its own whose errors are `Db`'s: `NotFound` (`Db.one!` read no row) is a 404, and
`DbErr` and `BadRow` are logged and answered as `Failed` is.

```roc
get! = |{ params, .. }| {
	note : { body : Str }
	note = Db.one!("select body from notes where id = $1", [Int(params.id)])?
	Ok(note)
}
```

```
14:03:12 error rocx server: a request failed  path=/api/notes/7 method=GET status=500 error="no such table: notes" route=/api/notes/[id]
```

A handler that makes its own answers (a route's `respond!`, a package's handler) answers
`Server.failed!(request, why)`, which does the same. Endpoint.roc and Server.roc are shared with
the browser's platform, which answers no request, so where `why` goes is each platform's own
`ErrorLog` module (as `FlashStore` is): the server's log, and nowhere in the browser.

How endpoints read their bodies and answer forms is under Forms, below.

## The database: `Db`

### Choosing a database (D-045, D-046)

An app names its database in its program and writes its SQL for that database. Nothing is
translated.

| Program says | Where | Notes |
| --- | --- | --- |
| `Sqlite(path)` (the default: `Sqlite("data/app.db")`, D-105) | A file at `path`, relative to where the server starts | Made, with its directory, when missing: the app runs with nothing set. `--database-url sqlite:<path>` puts it elsewhere. |
| `Postgres` | `--database-url`, or `DATABASE_URL` | Without a URL the app has no database, and every statement says so; but if the app or a plugin has tables (migrations), the server doesn't start without one, outside `--dev` and `--debug` (where a line on the log says so). |
| `Turso(path)` | The same, on Turso's engine | `turso:<path>` runs a SQLite app on Turso; `sqlite:<path>` runs a Turso app on SQLite. |

A URL of the wrong kind (a `postgres://` URL for a SQLite app, say) stops the server at start,
saying which kind the app wants. `Db.engine!` answers `Postgres`, `Sqlite`, `Turso` or `None`. A
package with SQL for both (packages/jobs) matches it, Turso running SQLite's (D-207):
`match Db.engine!() { Postgres => … Sqlite | Turso => … None => … }`.

A package says which databases it works with in its plugin's `needs` (`Database` for either,
`Postgres`, or `Sqlite`, which Turso meets), and each of its migrations says which it is for
(`on: Postgres`, `on: Sqlite`, or `Any`, the default). The start refuses a plugin that needs the
other kind, and applies only the migrations for the app's kind.

### The backends

The host has one backend per kind in `host/src/db/`, behind the same functions (`db/mod.rs`).

- **Postgres** (`postgres.rs`): a pool of up to 16 connections (deadpool), opened as they are
  needed, plus one connection that `LISTEN`s for `Db.notify!`. Connections use TLS when the server
  offers it, or when the URL's `sslmode` requires it, checked against the web's certificate
  authorities.
- **SQLite** (`sqlite.rs`): rusqlite, with SQLite compiled in (FTS5 and JSON included), in WAL
  mode. A pool of 8 connections whose calls run on tokio's blocking threads, so a paused call
  holds no Roc thread. Reads go on beside a write. Writes take turns, each waiting up to 10 s for
  the one before. A transaction begins `immediate`, taking the write lock at its start, so two
  transactions never deadlock: keep anything slow (`Http.fetch!`, a sleep) out of one, since it
  holds back every other write. A statement still running at its call's time limit (a job's) is
  interrupted, and its connection closed.
- **Turso** (`turso.rs`, D-046): `turso_core`, SQLite rewritten in Rust, on a file in SQLite's
  format. It mirrors `sqlite.rs`: 8 connections on blocking threads, statements prepared once per
  connection, interruption at the time limit. It drives each statement's steps itself, sleeping
  the delay Turso asks for before retrying a lock. While the server runs, Turso holds an OS lock
  on the file, so no other program (`sqlite3`) can open it. Turso has no FTS5, and no `order by`
  inside an aggregate (`json_group_array(value order by key)`, which examples/board uses).

SQLite is in every host; Postgres and Turso are cargo features of server/host (`postgres`,
`turso`), both on by default. `rocx build` and `rocx build --image` build the host with the engine
the app's program names and SQLite alone (D-104), so a SQLite app's release refuses a `turso:` URL
as it starts, while a Turso app's still runs on a `sqlite:` one.

**Turso writes concurrently (D-049).** Its file is in MVCC mode. `Db.transaction!` begins
`concurrent`, each transaction on its own snapshot. When it loses to another transaction's write
to the same row (`Conflict: …`), the host notes it (`Host.db_conflicted!`) and `transaction!` runs
its body again, after a random pause that grows each time so a slow writer isn't starved. A write
outside a transaction is a concurrent transaction of its own, retried by the host (up to 100
times). A schema change must run exclusive: a statement refused for that (`Exclusive: …`, as a
migration's first run is) makes the call's next transaction begin `immediate`. In MVCC mode the
file is Turso's alone, and SQLite's backend refuses it; start once with `turso:<path>?mvcc=off` to
give it back (writes then take turns, as on SQLite).

### Statements, parameters and rows

```roc
notes : Try(List({ id : I64, body : Str, note : Db.Nullable(Str) }), [DbErr(Str), BadRow(Str)])
notes = Db.all!("select id, body, note from notes where author = $1", [Int(author)])

note : Try({ body : Str }, [NotFound, DbErr(Str), BadRow(Str)])
note = Db.one!("select body from notes where id = $1", [Int(id)])        # the one row, or NotFound

saved : Try([Found({ theme : Str }), Missing], [DbErr(Str), BadRow(Str)])
saved = Db.maybe!("select theme from settings where person = $1", [Int(person)])   # Found, or Missing

added = Db.run!("insert into notes (body) values ($1)", [Text(body)])     # the rows changed

Db.transaction!(|| {
    _ = Db.run!("insert into orders …", […])?
    Job.enqueue!(receipt, { order }, {})?                 # queued only if this commits
    Ok(order)
})
```

Parameters are `$1`, `$2`… on both kinds, each a `Db.Value`: `Null`, `Text(Str)`, `Int(I64)`,
`Bool(Bool)` or `Dec(Dec)`. They reach the host as JSON, a decimal as its digits
(`{"dec":"12.5"}`, D-207).

- Postgres is sent each one as text, and reads it as the type its place in the statement wants
  (`where id = $1` reads `Int(7)` as an integer, `price = $2` reads `Dec(12.5)` as a `numeric`,
  exactly).
- SQLite binds each as what it is (a `Bool` as 1 or 0, a `Dec` as a `real`: the nearest double,
  which reads back as the same `Dec` up to 15 digits), by name.
- On both, a parameter given and unused, or used and not given, is an error.
- A list is one parameter. On Postgres use `Db.array` (an array in Postgres's text form,
  `{"a","b c",NULL}`, each text quoted): `where tag = any($1)`, `tags @> $1`,
  `unnest($1::bigint[])`, given `Db.array(tags.map(|tag| Text(tag)))`. On SQLite, pass JSON text
  and read it with `json_each($1)`.

Rows come back as JSON, and `Json.parse` decodes each into the record the caller annotated, by
column name. `Db.one!` (D-096) reads one row: `NotFound` when the statement reads none, and the
first when it reads several, so a statement that may read several says which with `order by …
limit 1`. `NotFound` is an error, a 404 from an endpoint. `Db.maybe!` (D-242) is for a row that
may not be there, which is no error: a setting not saved yet, a lookup before an insert, a `delete
… returning` of a row gone already. It answers `Found(row)` or `Missing`, read as `one!` reads,
and its caller `?`s the database's errors and matches the two. A column that may be null is read
as `Db.Nullable(a)` (`Null` or `Some(a)`, `null` or the value in JSON). A null in a column read as
a plain value is `BadRow`, naming the column. The record says what may be null, so the host never
asks the catalog (D-022).

| From | Read as |
| --- | --- |
| Postgres | booleans, integers, floats, text, `json`/`jsonb`, `uuid`, timestamps and dates. Anything else needs a cast (`::text`; a `numeric` read as a `Dec`, `::float8`). |
| SQLite and Turso | each value as what it is (an integer or a real a number, text a string). A column declared `boolean` is a `Bool`; one declared `json` is its JSON. A boolean computed in a statement (`exists (…)`) is 0 or 1, an `I64`. Read a blob through `hex(…)`. |

Each function's error is an open union (`[DbErr(Str), ..others]`), so one body can `?` a statement
beside other errors (packages/jobs' `JobErr`, the app's own). `Db.Problem` names all a query can
fail with, `[NotFound, DbErr(Str), BadRow(Str)]` (D-250). A store's function that may answer
`NotFound` (it runs `one!`) answers it (`note! : I64 => Try(Note, Db.Problem)`); one that can't
keeps the narrower union of what it runs (`[DbErr(Str), BadRow(Str)]` for `all!` and `maybe!`).
An endpoint `?`s either.

### Transactions and notifications

`Db.transaction!` keeps one connection for the call. What the body writes, and the jobs it queues,
stay only if it returns `Ok`. An `Err`, a failing statement or a crash rolls everything back. A
call that ends with a transaction still open has it rolled back (and logged).

A `Db.transaction!` inside one (an app's helper with a transaction of its own, called in another,
as packages/auth's `admit!` is) is a level of it, a savepoint (D-076). The host keeps a count of the
call's levels and picks the SQL: `savepoint rocx_<n>` to begin one, `release savepoint rocx_<n>`
when its body returns `Ok`, and `rollback to savepoint rocx_<n>` (then `release`) when it returns
`Err` or a statement of it fails. So an inner `Ok` keeps its writes in the level around it, which
commits them or not; an inner `Err` undoes only its own writes and comes back to the body around
it, which may handle it and go on. What a rolled-back level notified is dropped (Postgres drops
it itself), so a job it queued is never queued and wakes nobody. A crash rolls everything back, as
before. All three engines have savepoints: Postgres, SQLite, and Turso in MVCC and WAL
mode. On Postgres a failing statement aborts the transaction until its level rolls back: a level
whose body drops such an error and returns `Ok` can't be released, so the host undoes it and the
inner `transaction!` returns the error.

On Turso's MVCC a level that loses to another's write isn't run again on its own: Turso has rolled
the whole transaction back already. The host marks the transaction broken: every statement after
that fails with the conflict at once (none runs outside the transaction), and so does its commit.
`Host.db_conflicted!` answers false while a transaction is open, so only the outermost
`transaction!` runs its body again, once the error has reached it.

`Db.script!` runs statements with no parameters. `Db.notify!(channel, payload)` tells
`Db.listen!`'s listeners (the live topic `db:<channel>`, read with `Live.next!`) when the call's
transaction commits, never if it (or the level it was told in) rolls back, or at once outside a
transaction. On Postgres it is `pg_notify` (the listening connection publishes what it hears); on
SQLite it is the server's own. This is how the job workers hear that a job was queued.

### Migrations

Migrations are compiled into the executable: `program.migrations` lists them, each a name and its
SQL (`import "migrations/0001_tables.sql" as tables : Str` reads a file at compile time;
`App.program` embeds `migrations/*.sql` for you). At start they run in order:

1. the platform's own tables (`rocx/0001 jobs and actors`, … : actors' state and timers),
2. the plugins' tables, each recorded as `<plugin>/<name>` (the jobs plugin's is `jobs/0001_jobs`),
3. the app's.

Each runs once, in a transaction of its own, and is recorded by name in `rocx_migrations`. One
that fails stops the server. Two servers starting at once (a deploy's old and new) take turns: on
Postgres with an advisory lock, on SQLite with its write lock.

### Checked queries: `rocx check --sql` (D-058)

`rocx check --sql <app>` checks an app's SQL against its own database engine:

1. rocx finds each `Db.all!`, `Db.one!`, `Db.maybe!` and `Db.run!` whose SQL is a string literal at
   the call.
2. It builds the app's server (as `rocx dev` builds it) and runs it with `--describe-sql FILE`.
   That answers no HTTP. It runs the platform's start on a scratch database of the app's kind
   (every migration applied), prepares each statement without running it, prints what the engine
   says of each as JSON, and removes the scratch database (`db/check.rs`).
   - SQLite and Turso: a file in a directory of its own under the system's temporary directory.
   - Postgres: a database (`rocx_check_…`) made on the server `--database-url` names and dropped
     after, which needs `CREATEDB`. The check never migrates a database nobody named for it,
     since the app's URL may be a real one. Without `CREATEDB` it fails, saying to grant it or to
     name a database it may migrate (`--sql-database URL`, or `ROCX_SQL_DATABASE`).
3. For each statement the engine gives its error, or its parameters and columns: each column's
   name, type, how the host reads it (`kind`), and, for a column straight from a table, that
   column and whether it is `not null` (from SQLite's column metadata, Turso's plan, or Postgres's
   `pg_attribute`). rocx reports what the engine refused, and a call whose parameter list isn't
   `$1` to `$n`, at the call's line.
4. Then it checks rows with the compiler. For each `Db.all!`, `Db.one!` or `Db.maybe!` whose row
   type rocx can read (a binding's annotation, `rows : List(T)` for `all!`, `row : T` or `Try(T,
   …)` for `one!`, `row : [Found(T), Missing]` or a `Try` of it for `maybe!`, each or an alias of
   it such as `Rows : List(Row)`, or the result type of the function the call is the whole body
   of, on its line or the next), rocx writes a check app
   beside a copy of the app's sources (`build/sql/check`), with a `DbCheck.Rows(T, Tags)` for
   each, and runs `roc check`. A type the call's module declares is named through the module
   (`Store.Row`), and an alias the module keeps to itself (`Row : …` outside `Store := [].{ … }`,
   which the check app can't name) is written out in its place. `packages/dbcheck` reads `T`'s
   shape and refuses a field the statement doesn't return, a type the column's values can't decode
   into, or a plain field over a column that may be null. rocx reports each at the call.

A check app that doesn't compile for another reason fails the check (exit 1), saying what the
compiler said, since its rows weren't all checked. So does a server that can't describe the
statements. The summary counts what it couldn't check, and `--verbose` lists each with why:

- Calls not checked are SQL rocx couldn't read: interpolated (`${…}`), in a variable, or
  `Db.unchecked(sql)` (which marks a statement on a table the app makes at runtime).
- Rows not read are counted beside the rows checked. Their statement is checked, but not their
  type: the call isn't a binding's whole value or a function's body (`Ok(Db.all!(…)?)`, a helper
  around it, `.map_ok(…)` after it, a match's arm), its binding or function has no annotation, or
  the check app can't name the type (an alias a module keeps to itself that takes parameters, a
  nominal one, a type of a route file's own). `rocx dev`'s ✓ line says how many.

The summary points at `--verbose` once, after the last of those counts:

```
rocx check --sql: 34 statements checked on SQLite (the rows of 21 against their records, 2 not read; --verbose lists them): no problems
rocx check --sql: 18 statements checked on SQLite (the rows of 14 against their records, 2 not read): 11 problems, 2 calls not checked (--verbose lists them, and the rows not read)
```

`--engine turso` checks a SQLite app on Turso (`sqlite` the other way). `rocx dev` runs the check
after each build, and `just examples` runs it on every example. `test/check-sql.test.mjs` tests it
on this platform's Postgres test app.

### Time zones, and roc-pg

`Time.offset!(zone, at)` gives an IANA time zone's offset from UTC at a moment (the host's
chrono-tz), which a SQLite app uses to work out a local day, since SQLite knows no zones.

[roc-pg](https://github.com/niclas-ahden/roc-pg), a Postgres client written in Roc that checks its
queries against a schema at compile time, runs on this platform: it connects with `Tcp.connect!`
and logs in with `Random.seed_u64!`. `server/examples/roc-pg` uses the same `schema.sql` as its
migration and as what roc-pg checks against; `server.test.mjs` builds and runs it (it downloads
roc-pg on its first build).

## Jobs, cron and email: plugins

Jobs, cron and email are packages, each a plugin built on the platform's general effects. They are
not part of the platform.

- **Jobs and cron** (packages/jobs, D-034): `Job.plugin({ jobs: App.jobs, crons })` adds the
  queue's table, its workers (background loops), its schedules, and a sweep of finished jobs
  (`jobs.sweep`: at start and every hour, done ones a week after they finished, failed and
  canceled ones after 30 days; `keep_done_ms`, `keep_failed_ms`, `sweep_ms`), on Postgres or
  SQLite. They use the database and its notifications, background loops, and isolated calls with
  time limits. A job is queued with `Job.enqueue!(kind, input, {})`, the options a record with
  defaults (`{ when: At(ms) }`, `{ key, … }` for `enqueue_keyed!`). The jobs console is
  packages/admin's, a route tree the app mounts (`+mount.roc`, D-167). See the docs site's
  [jobs page](https://roc-solid.github.io/ecosystem/jobs).
- **Email** (packages/email, D-035): `Email.plugin({})` sends over SMTP (`SMTP_URL`, `MAIL_FROM`)
  on `Tcp` with TLS. Without an SMTP server it keeps mail in `Kv` only under `--dev` (the dev
  mailbox at `/__rocx/mail`, an early path) or `--debug` (for tests); anywhere else its start
  fails, so the server doesn't start rather than lose every email (D-079). It checks the SMTP
  server once the server has started. See the docs site's
  [email page](https://roc-solid.github.io/ecosystem/email).

## Requests to other servers: `Http`

```roc
weather = Http.fetch!("${api}/forecast", { query: [{ name: "city", value: city }] })?.json()?

granted : { access_token : Str }
granted = Http.fetch!("https://oauth2.example.com/token", { method: Post, body: Http.form([{ name: "grant_type", value: "authorization_code" }, { name: "code", value: code }]) })?.json()?

authed : Http.Init
authed = { headers: [{ name: "authorization", value: "Bearer ${granted.access_token}" }] }
placed = Http.fetch!("${shop}/orders", { ..authed, method: Post, body: Http.json(order) })?
res = Http.fetch!("${shop}/orders/${id}", { ..authed, method: Delete })?
if (res.ok) res.text() else …

# a document someone else names: 5 s, 5 KiB, a redirect is the answer
doc = Http.fetch!(url, { timeout_ms: 5_000, max_bytes: 5_120, redirect: Manual })

# through a proxy this request names (else HTTPS_PROXY / HTTP_PROXY, unless NO_PROXY says)
res = Http.fetch!(url, { proxy: Via("http://user:secret@proxy.internal:3128") })?

# an answer as it comes, its head and then each chunk: a model's words, passed on as they arrive
Http.fetch_chunks!(url, { method: Post, body: Http.json(prompt), timeout_ms: 0 }, {}, |{}, received|
    match received {
        Head(res) => if (res.ok) Ok({}) else Err(Refused(res.status))
        Chunk(bytes) => send!(Str.from_utf8_lossy(bytes))
    })?
```

### `Http.fetch!`

`Http.fetch!(url, init)` works like JavaScript's `fetch`, but waits for the whole answer (D-024).
Every field of `init` (an `Http.Init`) has a default, so `{}` is a GET:

| Field | Default | Meaning |
| --- | --- | --- |
| `method` | `Get` | `Get`, `Post`, `Put`, `Patch`, `Delete`, `Head`, `Options`, `Other(Str)` |
| `headers` | `[]` | `{ name, value }` records, as a `Server.Request`'s and a `Server.Response`'s |
| `query` | `[]` | `{ name, value }` records, percent-encoded onto the URL (after an `&` if it has a query already) |
| `body` | `Empty` | `Http.json(value)`, `Http.form(fields)`, `Http.plain_text(text)`, `Http.bytes(list)` |
| `timeout_ms` | 30 000 | from connecting to the body's last byte; 0 for none |
| `max_bytes` | 64 MiB | the most the body may be; 0 for any |
| `redirect` | `Follow` | or `Manual`: a redirect is the answer |
| `proxy` | `FromEnv` | or `Direct`, or `Via(url)` (below) |

The body helpers set a `content-type` unless `headers` has one: `application/json`,
`application/x-www-form-urlencoded`, `text/plain; charset=utf-8`, and none for bytes. Annotate a
record you build on as `Http.Init`, so record updates (`{ ..authed, … }`) type-check.

Any status is an answer: `Ok(Http.Response)`, with `res.status`, `res.ok` (2xx), `res.headers`
(`{ name, value }` records, names in lower case), `res.header(name)` (any case), `res.text()` (UTF-8, lossy), `res.json()`
(the type wanted, or `Err(InvalidJson(why))`) and `res.bytes()`. An `Err` means there was no
answer:

- `HttpErr(why)`: the address, the connection, TLS, HTTP itself, or a header with a line break;
- `TimedOut`: no whole answer in time;
- `TooLarge`: a body over `max_bytes`, refused by its `content-length` or as it passes the limit.

### Streaming an answer: `Http.fetch_chunks!`

`Http.fetch_chunks!(url, init, start, step!)` makes the same request but never holds the body
whole. It calls `step!` with `Head(res)` first (status and headers, body empty), then with
`Chunk(bytes)` for each part of the body as it arrives. Each call gets what `step!` answered last
(`start` first); its answer after the last chunk is the result. An `Err` from `step!`, or a crash
in it, ends the request and closes its connection (`Err(Stopped(why))`). `timeout_ms` runs from
the request to the body's last byte, and `max_bytes` counts every chunk, so set both to 0 for a
long stream. The host keeps the open body for the call, as it keeps `Tcp` sockets (D-056).

### How the host makes requests

`host/src/client.rs` uses hyper's HTTP/1.1 client over rustls, checked against `webpki-roots`. The
call pauses while it waits, as for `Db` and `Tcp`.

- **Redirects** are followed as `fetch` follows them, at most 20: a relative `location` against
  the URL that answered; a 303 (or a 301 or 302 to a POST) becomes a GET without its body;
  `authorization` and `cookie` are not sent on to another origin.
- **Headers:** `host` and `content-length` are added unless given. Names go in title case, as
  browsers and curl write them (`user-agent` is sent `User-Agent`): HTTP/1.1 reads them in any
  case, but some sites' firewalls refuse a request whose names are all lower case. Nothing is
  decompressed: send `accept-encoding` and you get the body as the server sent it. An answer to a
  HEAD has no body.
- **Kept-alive connections** (D-056): a pool of idle connections per place (scheme, host, port,
  and the proxy on the way), at most 32 idle per place, any number open at once. An idle one is
  kept 30 s, or a second less than its server says (`keep-alive: timeout=5`). A connection goes
  back to the pool once its body has been read to the end: `Http.fetch!` puts it back before it
  answers, so a request made right after finds it (unless the request is still being sent, to a
  server that answered before reading all of it). A body dropped part-read (over
  `max_bytes`) is drained if the rest has arrived, else its connection is closed. When a kept
  connection turns out to be closed by its server, the request is made again once on a new one,
  if it was never sent or may be sent twice (GET, HEAD, OPTIONS, TRACE, PUT, DELETE, or a request
  with an `idempotency-key`), as Go's client does. `Server.forward` uses the same pool.
- **Proxies** (D-056, `proxy.rs`): `FromEnv` reads the environment as Go does: `HTTPS_PROXY` for an
  `https` URL, `HTTP_PROXY` for an `http` one (lower case too, upper case first). It never proxies
  `localhost`, a loopback address, or a host `NO_PROXY` names (a comma list of `*`, addresses,
  ranges such as `10.0.0.0/8`, `example.com` for it and its subdomains, `.example.com` for the
  subdomains only, each with an optional `:port`). `Direct` uses no proxy; `Via(url)` uses that
  proxy for every host, loopback too. A proxy URL is `http://` or `https://` (TLS to the proxy),
  with optional percent-encoded credentials sent as `proxy-authorization`; `host:port` alone means
  `http://`. Anything else (`socks5://`) is an `HttpErr`, never a silent bypass. An `http` request
  goes to the proxy whole (absolute URL in the request line); an `https` request goes through a
  `CONNECT` tunnel with TLS to the server inside it, so the proxy sees none of it. A refused tunnel
  is `HttpErr("the proxy … refused a tunnel to host:443: HTTP/1.1 407 …")`.

## Files: packages/file-storage and `Blobs` (D-047)

Files are a package (`packages/file-storage`) that names this platform. An app makes a bucket from a
URL in its environment; the URL's scheme picks the backend:

- `s3://…`: any S3 (rustfs or MinIO in development, R2 or AWS in production), each operation a
  signed request over `Http`;
- `file:<dir>`: a directory beside the server;
- `memory:`: the server's memory, for tests.

```roc
# main.roc's header: file_storage: "../packages/file-storage/main.roc"
bucket = FileStorage.from_url(Env.var!("STORAGE_URL") ?? "")?
FileStorage.put!(bucket, "images/${id}", bytes, { content_type: "image/jpeg" })?
FileStorage.serve!(bucket, "videos/${id}", request, { content_type: "video/mp4", cache_control: "private" })   # an answer
```

The host keeps `file:` and `memory:` objects (`host/src/blobs.rs`, the platform's `Blobs`): put,
get, a range, head, delete, the keys under a prefix, and joining parts in order (a multipart
upload's end). `Blobs.put!` and `Blobs.compose!` take one record, each part named
(`{ root, key, bytes, content_type }`, D-207); nothing at a key is `NotFound`, a tag the host's code
for it becomes. A put is written to a temporary file and then renamed into place, so a crash never
leaves half an object. Each object's content type and ETag (its MD5) are kept beside it, in
`<dir>/.storage/`. A key that would leave its root (`..`, a leading `/`, an empty segment) is
refused. File operations run on tokio's blocking threads.

`FileStorage.serve!` never brings an object into Roc. From S3 it answers with a `Forward` (below). From
a directory or memory it answers with `Stored` (`Server.stored(root, key, request, headers)`),
which the host sends as it is: with its length, type, ETag and `last-modified`; 206 for one
`Range` (416 past the end; the whole object when `If-Range` names another one); 304 for a matching
`If-None-Match`. Signed URLs for a directory or
memory are answered at `/_storage` (or the path `signed_url!`'s `at` gives) by the app's route
file that calls `FileStorage.signed_route!` (D-116). The docs site's
[storage page](https://roc-solid.github.io/ecosystem/file-storage) has the rest: URLs, operations,
errors, signed URLs and limits.

## Bodies as bytes: `request.body` and `Bytes`

```roc
Server.text_of(request)                  # the body as text (UTF-8; U+FFFD where it isn't): JSON, a form
FileStorage.put!(bucket, "images/${id}", request.body, { content_type: "image/jpeg" })?  # the bytes as they came
Server.response({ type: "image/jpeg", body: Bytes(cover) })   # sent as they are
```

A request's body is `List(U8)`, never decoded on the way, so an upload is exactly the bytes the
client sent. `Server.text_of` reads it as text.

An endpoint reads its body only when the request says it is JSON (`application/json`, or a type
ending `+json`) or a form. For an upload of any other type (or none), the handler is given `{}` and
reads `request.body` itself. A body of another type sent to a handler that wants an arg is a 415.

`Server.request!()`, the request a page or endpoint is answering, comes from the host as text,
so its body is `text_of`'s. A `Bytes` answer is sent as it is (compressed on the way when its type
compresses, D-245, which the client undoes); `Server.body_text` reads one as text. Bytes are held
whole in memory, so send a very large answer as a `Forward` instead.

## Bodies from elsewhere: `Server.forward`

```roc
upstream = { method: Get, url: "https://cdn.example/videos/41.mp4", headers: Server.passed_on(request) }
Server.forward(upstream, [{ name: "content-type", value: "video/mp4" }, { name: "cache-control", value: "private" }])
```

A `Forward` answer's body never passes through Roc. The host makes the request (`client.rs`'s
`open`, redirects followed) and sends the answer on as it arrives, so a 500 MB video costs Roc
nothing and starts at once.

- **Status and headers:** upstream's status is the answer's (200, 206 for a range, 304, 404…), with
  upstream's `content-type`, `content-length`, `content-range`, `accept-ranges`, `etag` and
  `last-modified`. The answer's own headers are added, or replace those. The answer's own status
  is ignored.
- **What upstream is sent:** `upstream.headers`, and nothing else. The host passes on nothing of
  the request: its cookies, range and cache questions stay here. `Server.passed_on(request)` gives
  the request's `Range`, `If-Range`, `If-None-Match` and `If-Modified-Since` for you to pass on; an
  app that changes the request record (drops a range that doesn't fit) changes what is asked.
- **HEAD** gets the headers and no body.
- **Errors:** an error upstream (400 or more) is answered with its status and reason (`Not Found`)
  as text, never with upstream's body (S3's XML names the bucket) nor the answer's headers; a 416
  keeps its `content-range`. Upstream not answering, a URL that isn't `http` or `https`, or a
  redirect that can't be followed is a 502; no head within 30 s is a 504. These are logged without
  the URL's query (a presigned URL's signature is there), as is an upstream error other than 404
  or 416.
- **Once the body flows,** each piece may take up to 60 s. If upstream stops short, the client's
  connection is closed, so a cut body is never passed off as whole.

## Cookies: `Server.set_cookie`

```roc
Server.set_cookie(answer, "__Host-session", token, { ..Server.cookie_defaults, secure: Bool.True, max_age_s: 30 * 86_400 })
Server.set_cookie(answer, "review", token, { ..Server.cookie_defaults, expires_ms: link.expires })   # until then
Server.clear_cookie(answer, "__Host-session", { ..Server.cookie_defaults, secure: Bool.True })
Server.with_cookie(answer, "member", name)               # set_cookie with cookie_defaults
```

`Server.CookieOpts` holds `Set-Cookie`'s attributes:

- `max_age_s` (`Max-Age`) and `expires_ms` (`Expires`, milliseconds since the epoch), each left out
  at 0. With neither, the cookie ends when the browser closes.
- `secure`, `http_only`, `same_site` (`Lax`, `Strict`, `None`), `path` and `domain` (each left out
  when empty).

`Server.cookie_defaults` is `Path=/`, `HttpOnly`, `SameSite=Lax`, this host only, until the browser
closes, over HTTP too. Behind a public URL of HTTPS (`--public-url`, `PUBLIC_URL`), the platform makes
every cookie an answer sets `Secure` as it sends it (D-123, `Server.secure_cookies`; SvelteKit's
cookies are `secure` but on `http://localhost`), so a deployed app's are sent back over HTTPS alone
with nothing to remember, and development over `http://localhost` works as it is. A `__Host-` cookie needs `secure`, `path: "/"` and no domain, and
`SameSite=None` needs `secure`: browsers drop cookies that break these rules. Give `clear_cookie`
the path, domain and `secure` the cookie was set with. Values are `%XX`-encoded, and
`Server.cookie(request, name)` decodes them. These functions are shared with the browser platform
(`web/platform/Server.roc`).

## Forms: typed bodies, files and the flash

```roc
# routes/api/members/join/+server.roc: the form on /members/join posts { name }
post! = |{ body, .. }| if body.name.trim().is_empty() Err(BadRequest("a member has a name")) else Ok("Welcome, ${body.name}")

# the page it was posted from
Server.flash!()      # Ok({ url: "/api/members/join", fields: [{ name: "name", value: "" }], status: 400, body: "a member has a name" })

# routes/api/orders/+server.roc: a form's fields, read by the body's types (D-038)
# item=tea&count=2&gift=on&toppings=milk&toppings=honey&size=Large
post! : { …, body : { item : Str, count : U64, gift : Bool, toppings : List(Str), size : [Small, Large] } } => …
```

### Typed bodies (D-038)

An endpoint's body has one type however it is sent. JSON (an action, a script) is read as JSON,
strictly. A form's fields (a plain form, or one the browser runtime sent) are read by the body's
types (`FormBody`):

- a number is read from its text (surrounding spaces dropped);
- a `Bool` is `on`, `true` or `1`, or `false`, `0` or empty; a missing one (an unticked box) is
  false;
- a `List` is every value its name has, in order; missing is `[]`;
- a tag without a payload is the one its text names (a `<select>`);
- a `Str` is the text as typed.

A missing `Str` or number (an empty number too), or text that isn't its type, is a 400 naming the
field (`the field count needs a whole number, 0 or more, not "two"`). A non-list field sent twice
takes its last value (a hidden default before a checkbox). Fields the record doesn't have are
ignored.

`Endpoint.remote` makes the form reader where `Generated/Api` gives the contract its types, and
`bind` keeps it (`Endpoint.local` makes one too). A function generic in its arg as JSON alone
(packages/mcp's tools) makes its endpoints with `Endpoint.local_json`, which reads a form's fields
as strings. In the browser, submissions read a form the runtime sent with the same reader
(`input!`, `pending_inputs!`).

### Checked bodies (D-093)

A route file may name the rules its method's body is read with, beside the handler: a value of
another module's with `parse(fields)` and `json_schema()`, which packages/forms' `Form(a)` is.

```roc
# routes/signup/+server.roc
## What POST /signup is sent: an account, read and checked by the form.
post_body = Signup.form

post! : { request : Server.Request, params : {}, context : c, body : Signup.Account } => Try({ welcome : Str }, Endpoint.Refusal)
post! = |{ body, .. }| Ok({ welcome: "Welcome, ${body.name}" })
```

`Generated/Api` makes the contract `Endpoint.checked(Endpoint.remote(Post, "/signup"),
Signup.form)` (in both copies, importing `Signup`, so the platform never depends on packages/forms),
and then:

- a form's fields (URL-encoded or multipart, with the URL's) or a JSON object's (text, numbers and
  yes-or-no as written, a list's items each a value, `null` none) are given to the rules, and what
  they read is the handler's `body`; a JSON body that isn't an object of such fields is a 400;
- what doesn't pass is refused before the handler runs: a 422 whose body is the issues as JSON,
  `application/json` (a plain form's comes back to its page in the flash, as any refusal does);
- in the browser, a submission to it is read with the same rules (`input!`, `pending_inputs!`:
  nothing for one that doesn't pass);
- `/openapi.json` documents the body with `rules.json_schema()`, as JSON, URL-encoded and
  multipart.

The body's type is the rules' record, the endpoint's arg, so it is a type JSON reads and writes (a
day, packages/time's `Date`, is its text; a `Try(x, [Missing])` field is one JSON may leave out). `.send!(arg)`
and an action send it as JSON, which the rules read again. `post_body` must be `Module.name` (Api
copies it, and imports no route file), and only `post!`, `put!` and `patch!` have one; rocx build
says so at its line. A handler refuses what only it can check with the same shape:
`Err(Issues.refusal(issues))`, the platform's `Json(422, json)` refusal, sent as `application/json`.

### Files and fields in the URL (D-054)

A form with files (`multipart/form-data`: a form with an `<input type="file">`, or an action given
a file the page has) is read the same way: its text parts are fields, and a file's field holds the
file's name. `Server.file(request, "photo")` gives the file (`Server.Upload`: field, name, type and
bytes), `Server.files(request)` gives all of them, and `FileStorage.put_upload!(bucket, key, upload)`
stores one.

A form's URL query counts as fields too, before the body's (fields given ahead of time, Solid
Router's `action.with`: `action="/todos/toggle?id=7"`, which
`Endpoint.url_of(toggle.with_query([{ name: "id", value: "7" }]))` writes). For a non-list field both have, the
body's wins.

A file is part of the request body, read whole: over `--max-body` (16 MiB by default) it is a 413,
`the request's body is too large`, before Roc sees it.

A handler says which of the page's reads its result should refresh with
`Router.revalidate!(keys)` (Solid Router's revalidate keys). The host puts them in the answer's
`x-rocx-revalidate` header for the browser runtime. Without it, the runtime refreshes every GET the
page read.

```roc
# routes/api/photos/+server.roc: a title and a photo, from a form with a file
post! : { request : Server.Request, params : {}, context : c, body : { title : Str, photo : Str } } => Try(Str, Endpoint.Refusal)
post! = |{ request, body, .. }|
	match Server.file(request, "photo") {
		Ok(upload) =>
			match FileStorage.put_upload!(bucket, "photos/${upload.name}", upload) {
				Ok({}) => {
					Router.revalidate!([Endpoint.url_of(Api.get_photos({}))])
					Ok(body.title)
				}
				Err(_) => Err(Status(503, "the photo wasn't kept"))
			}
		Err(NoFile) => Err(BadRequest("no photo"))
	}
```

### Plain forms and the flash

A plain `<form method="post">` posted without the runtime (a form body, from a page,
`accept: text/html`) would otherwise land on a page of JSON or text. So `Endpoint.respond!` answers
it with `Server.flash_back!` instead, for a result, a refusal, or a body it can't read (400):

1. A 303 back to the page the form came from (`Referer`, when it is this site's; `/` otherwise).
2. A flash: the URL posted to, the form's body as posted (however long), the status and the body.
   It is kept in the server's memory (the store `Kv` uses) for one minute, under a random id. The
   cookie `rocx-flash` holds only that id (`Path=/; HttpOnly; SameSite=Lax; Max-Age=60`).
3. Under `--debug` or `--dev`, the 303 also has `x-rocx-flash`: the flash's URL, status and body,
   never the fields, for tests (packages/testing's `flash`).

An answer of the endpoint's own (a handler's `Ok` whose answer is `Server.Response`, D-106, or
`Err(Answer(…))`: a redirect that sets a cookie, say) is sent as it is.

The page the browser lands on reads the flash with `Server.flash!()`, or as its form's
submission (`Router.use_action!(endpoint)`, whose latest reads the flash when it is for that
endpoint): what was typed, and the result or refusal. The first read during a render takes the
flash from the store, so a replayed cookie finds nothing. The host keeps it for the page's other
reads and writes it into `<script type="application/json" class="rocx-flash">`, before the
answers, so the browser renders what the server did.

Passwords never come back: `Html` never writes a `value` into an `<input type="password">`, and the
page's note of the flash leaves out every field the page has as a password input.

`App.program` clears the flash cookie on the browser's next GET of a page (`Server.clear_flash`),
read or not, so a reload doesn't show it again. An app that writes its own program calls
`Server.clear_flash(request, answer)` itself.

### Forms the runtime sends, actions and scripts

With the browser runtime, a form posting to one of the app's endpoints is sent with `fetch`
(D-095). One its page reads the submission of goes with `x-rocx-submission: 1` and
`accept: application/json`, and gets the endpoint's result as JSON, or its refusal. One nothing on
the page reads goes as the browser would post it (`accept: text/html`, no `x-rocx-submission`), with
`x-rocx-in-place: 1` (D-118): `Endpoint.posted_by` says `PlainForm`, and it is answered as a plain
form is, its result or refusal flashed back to the page it came from. A redirect answering either
(an endpoint's own, a middleware's, a plain form's flash back) comes back as 200 with
`x-rocx-redirect` (`Endpoint.for_runtime`, which the platform answers every request through: fetch
would follow a 303 before the runtime could read it), its cookies kept, and the runtime goes there,
in place.

An action's `send!` (`Router.use_action!`, D-030) is sent by the runtime as JSON with
`x-rocx-submission: 1`; on success the runtime re-reads the page's reads. The server sees plain
requests, and an endpoint's own answer (`Ok` of `Server.Response`, or `Err(Answer(…))`: JSON with a
cookie, as the docs site's planner keeps a reader's week) is sent as it is. A script's post (JSON, or a form not from a page) gets the
endpoint's answer as always.

A handler that must answer each kind its own way asks `Endpoint.posted_by(request)`: `PlainForm`
(a form posted with no JavaScript, or before the runtime is there), `Runtime` (a form the runtime
sent, or an action) or `Other` (a script). examples/tasks' delete does this: a plain form is sent to
the list, and the runtime gets the list's id, which the task's own page goes to.

## Settings: `Env`

```roc
key = Env.var!("APP_SECRET")                                # Try(Str, [NotFound]), trimmed
link = "${Env.public_url!()}/unsubscribe?token=${token}"  # PUBLIC_URL, or where it listens
if (Env.dev!()) dev_sign_in else Server.refused(404, "No page here.")     # started with --dev
```

`Env.var!` reads the server's environment: the app's secrets and whatever differs between machines,
read the same way in a request, a job or a schedule (twelve-factor; Phoenix's `runtime.exs`). Its
value comes without the spaces and line ends around it, and a variable that is set but empty (or
only spaces) is `NotFound`, as one that isn't set (D-207): `SMTP_URL=` says no more than leaving it
out, so a caller has one case to handle.

**`--env-file`** (D-088, D-098): as it starts, before anything else (its own settings, the log's,
the app's), the server reads the file `--env-file FILE` names (which must be there) into its
environment, so a key kept there (`ANTHROPIC_API_KEY`, `STRIPE_SECRET_KEY`, `SMTP_URL`,
`DATABASE_URL`) is read as if the shell had exported it, by the app and by every plugin. A variable
the environment already has keeps its value: the file is the default, the environment says
otherwise. An empty one doesn't, when the file has a value (D-202): some tools start programs with
a secret's name set and nothing in it. `rocx dev` names the `.env` in the folder it runs in, when there is one, for its server
and its SQL check, and listens on the `PORT` it sets (D-230); when another server has that port, it offers the next free one at a terminal, and off one stops and names it (D-234). Without the flag no file is read, a `.env` beside the server neither: a server
started by a test, by CI or in production has the environment it was given and nothing else, with
nothing for a harness to turn off. A flag, and no variable, names the file, as a variable would
reach every server started under it. The lines are dotenv's: `NAME=value`, `export
NAME=value`, `# comments`, a value in single quotes as it is, in double quotes with `\n`, `\t`, `\r`,
`\"` and `\\`, either over several lines; no `${NAME}` expansion. A line that isn't a setting stops the
server, saying which. The log names what was set and what the environment kept, never a value
(`rocx server: settings read`, as the server listens, in the log's format). Keep `.env` out of
git: the repository's `.gitignore`, and `rocx new`'s, list it. The context file is for what
`init!` is given. `Env.dev!` says whether the server was started with `--dev`, and `Env.debug!`
with `--debug` (as tests start it). `Env.public_url!` is where the app is, for links it sends
(Running, below). The platform's own settings stay flags or their variables (`DATABASE_URL`, …); a
plugin reads its own (`SMTP_URL`, for packages/email).

## Time: `Time`

`Time.now_millis!` and `Time.now_nanos!` (D-026) read the clock. `Time.sleep!(ms)` waits: the call
pauses and holds no thread (D-027), so a request that waits on purpose (a retry's pause, a demo's
slow endpoint) holds up only itself. A job's time limit ends its wait. `Time.offset!(zone, at)`
is under The database, above.

## Sockets and randomness: `Tcp`, `Random`

`Tcp.connect!(host, port)` (or `connect_tls!`, or `start_tls!` on an open socket) opens a socket
for the call. `write_bytes!`, `read_exactly!`, `read_up_to!` and `read_until!` use it, and the call
pauses while each waits: 10 s at most to connect, 60 s for each read or write. The host uses
tokio's sockets, and tokio-rustls for TLS, checked against `webpki-roots`.

`read_exactly!` answers `UnexpectedEndOfInput`, and `read_until!` `EndOfInput`, when the connection
ends before what they wait for comes. `Tcp.read_within!(tcp, max, ms)` (D-152) waits as long as it
is told: up to `max` bytes as soon as any come, or `TimedOut` after `ms` milliseconds with none, the
connection still open and nothing lost. Each of these tags is a code the host answers beside why
(`{ code, why }`, D-207, D-256), never its words. A loop that must send something every so often
while it waits (a WebSocket's heartbeat: packages/websocket) reads with it, and can tell a quiet
connection from a broken one. A read given up on takes no bytes: tokio's `TcpStream` read and
tokio-rustls's are both cancel-safe (the host's own tests check both, and `server/test` the plain
one through Roc). A job's time limit still ends the wait.

A socket belongs to its call. The host keeps it in a table of the thread the call runs on, taken
out while the call is paused, so nothing about it is locked or shared, and its id means nothing
to another call. A socket the call leaves open is closed when the call ends.

`Random.seed_u64!` and `Random.bytes!(count)` are the operating system's randomness (`ring`). If
the system gives none, the call crashes rather than make a key from anything weaker.

## Crypto: `AesGcm`, `P256`, `Password`, and `packages/crypto`

```roc
sealed = AesGcm.seal!(app_key, plaintext)?                         # nonce ++ ciphertext ++ tag
opened = AesGcm.open!(app_key, sealed)                             # Try(List(U8), [BadKey, Forged])
signature = P256.sign!(private_key, public_key, message)?          # ES256: 64 bytes, r ++ s
{ public_key, secret } = P256.ecdh!(peer)?                         # a key pair for this call alone
{ public_key, private_key } = P256.generate!()                   # a new pair: 65 and 32 bytes
record = AesGcm.seal_with_nonce!(key, nonce, plaintext)?           # ciphertext ++ tag
stored = Password.hash!(password, Password.default)                # $argon2id$v=19$m=19456,t=2,p=1$…
match Password.check!(password, stored, Password.default) { Right => …, Rehash => …, Wrong => … }
```

`AesGcm` is the host's (`ring`'s AES-256-GCM): a 32-byte key (`BadKey` otherwise) and a fresh random
12-byte nonce for each seal. Its output is Web Crypto's with the nonce in front, so each can open
the other's. `BadKey`, `Forged` and `BadNonce` are codes the host answers, made tags once (D-256). A
failure of the host's own (a panic, no random nonce) has no tag: `open!` answers it as `Forged`, the
seals as `BadKey`. Make the key with `Random.bytes!`, or derive it from the app's secret with HKDF.

`P256` is the elliptic curve P-256, also `ring`'s, as much as Web Push needs (packages/push, D-080):
ES256 signatures by a key pair (the private key's 32-byte scalar, the public key's 65-byte
uncompressed point; `BadKey` unless they are a pair), and ECDH with a key pair the host makes for
one call and forgets, answering its public key and the 32-byte shared secret (`BadKey` unless the
peer's key is on the curve). `P256.generate!` makes a pair to keep, in those two forms (D-097: the
push plugin's VAPID keys under `--dev`). `AesGcm.seal_with_nonce!` is AES-GCM with the caller's
12-byte nonce, for a protocol that derives its own (RFC 8188's `aes128gcm`): AES-128 under a 16-byte
key, AES-256 under a 32-byte one, the ciphertext then the tag. Anything else should use `seal!`: a
nonce used twice under one key gives the key away.

`Password` keeps passwords as hashes (D-260): `hash!` is Argon2id with the `Password.Settings` it
is given (memory in KiB and passes, one lane; `Password.default` is OWASP's, 19 MiB and two passes)
and a 16-byte salt from `ring`, as a PHC string; `check!` answers `Right`, `Wrong`, or `Rehash` for
a right password under a hash that isn't what `hash!` makes with the settings it is given: Argon2
with other settings, or bcrypt (`$2a$`, `$2b$`, `$2y$`) brought from another system. The host keeps
settings in bounds (at least OWASP's memory for the passes, at most 10 passes and 1 GiB) and warns
once when it had to; it doesn't check a stored hash costlier than those bounds. Both are RustCrypto's crates (`argon2`,
`bcrypt`), run on tokio's blocking threads, at most one a core at once (`hashing` in `hosted.rs`), so
a burst of sign-ins takes turns instead of taking the memory of each at once, and the call pauses meanwhile. A hash
that can't be read (`""` for an address nobody has) is checked as one made once at random with the same settings, so it
answers `Wrong` after as long as a real check.

The rest is pure Roc, so it is a package on no platform (`packages/crypto`, D-025), which a page in
the browser may use too: `Sha256`, `Hmac` (HMAC-SHA256, and HMAC-SHA1 for TOTP, with a
constant-time comparison), `Hkdf`, `Base64` (both alphabets, strict), `Base32` (an authenticator
app's secret), `Hex`, `Sha1` (for TOTP alone: D-081), and `Uuid` (version 7 and 4 as text, given
`Time.now_millis!` and `Random.bytes!`: D-133), each checked by `expect`s against published vectors
(NIST, RFC 2202, RFC 4231, RFC 4648, RFC 5869, RFC 9562).

## Values in memory: `Kv`

```roc
Kv.set!("cache:${url}", page, { ttl_ms: 60_000 })                  # any type JSON writes; 0: until a stop
page = Kv.get!("cache:${url}")?                                     # Try(value, [NotFound, BadValue(Str)])
tries = Kv.increment!("login:${address}", 1, { ttl_ms: 60_000 })?   # a window a minute long
Kv.add!("seen:${request_id}", {}, { ttl_ms: 86_400_000 })?          # Err(Exists): one request gets in
Kv.update!("visits:${page}", 0, |n| Ok({ value: n + 1, out: n + 1 }), {})?   # read, changed, kept: 42
state = Kv.take!("oauth:${given}")?                                 # good once
Kv.push!("email:mailbox", message, { keep: 100 })                    # a capped list, newest first
Kv.list!("email:mailbox")?
```

`Kv` keeps values by key in the server's memory, for `ttl_ms` milliseconds (0, the default: until
the server stops). Nothing is written to disk, so use it for what is cheap to lose and read on
every request: rate limits, caches, one-time tokens, the dev mailbox. A value is kept as JSON and
read back as the type its reader asks for. Each operation is atomic. A new counter's or list's
time to live starts when it is made; later increments and pushes don't extend it. By convention a
key starts with its owner (`email:mailbox`).

`update!` is the one read-modify-write (D-043, D-207): it reads a value (its `start` when there is
none), gives it to a pure function, and keeps what that answers only if nothing changed the key
meanwhile, else reads and changes it again. The function answers `Ok({ value, out })`: the next
value, and what the call answers (a decision, the new count, anything). Or it refuses, `Err(why)`:
nothing is written, and the call answers `Refused(why)` (a lease someone else holds). A next value
that is what was there is written only to renew a time to live. A change that keeps losing to others
isn't starved: after three lost tries each waits up to 4 ms, chosen at random, so colliding writers
spread out; after a thousand it gives up (`Busy`).

```roc
taken = Kv.update!("lease:${card}", free, |was| if (was.held and was.person != me) Err(HeldBy(was.name)) else Ok({ value: mine, out: {} }), { ttl_ms: 30_000 })
```

The host keeps one map behind one lock (`host/src/kv.rs`), and nothing is awaited while the lock
is held. Expired entries go at the next operation. Past `--kv-max-mb` (64 MiB by default) the
least recently read or written entries go, never the one just written.

## Other apps' server halves: `Wasm` (D-184)

A server can answer some requests with another app: that app's server half built for wasm32, with
a host of its own inside the module (its Roc, the engine, SQLite on a file the server gives it), run
by wasmtime (`wasm.rs`, the host's `wasm` feature: in `rocx dev`'s host, and in a release's when the
app imports `pf.Wasm`). The answering app's code can do only what the module's imports let it, which
is little:

- read and write two files of its data directory, its database and that database's journal, by
  number, never by path; and take and give back that database's locks, which the server keeps for
  the directory (SQLite's SHARED, RESERVED, PENDING and EXCLUSIVE), so several instances share it;
- log (a line on the server's log, with the module's path), read the clock and chance, sleep;
- fetch with GET the URLs the caller allows, each a prefix; a name that leads to a private address
  (this machine, the local network, link-local) is refused, and redirects are answers.

```roc
given = { wasm: "apps/notes.cwasm", data: "data/projects/acme", http: ["https://api.example.com/"] }
Wasm.migrate!(given)?    # a deploy, once for each build and directory
match Wasm.respond!(given, request) {
    Ok(answer) => answer
    Err(NotMigrated(_)) => Server.refused(503, "This app is being updated.")
    Err(Busy) => Server.refused(503, "This app is busy. Try again in a moment.")
    Err(WasmErr(why)) => Server.response({ status: 502, body: Text(why) })
}
```

A module's directory is migrated by `Wasm.migrate!`, which a deploy calls once for each build and
directory, never by a request: until then `respond!` answers `NotMigrated`, naming the migrations
the directory hasn't had. A module is loaded when first asked for (again when its file changes): a
`.cwasm` is mapped as it is, a `.wasm` compiled here, which takes a compiler's memory (a few hundred
MB for an app's 3 MB module). A module on a directory (a space) has one instance (D-186), started
(`rocx_start`: the app's context) by the first request and kept for the next; it answers one request
at a time, so a request that finds it busy waits for it, and past ten seconds is refused
(`Err(Busy)`). Each instance has 64 MiB of memory at most; each call 20 billion units of fuel (about
a second of computing) and ten seconds. An instance that traps (out of fuel or time, a crash it didn't catch) is thrown away,
its locks with it, and the request is an `Err`; a crash its engine guards is caught inside it (the
import `guarded` calls back into the module, and the server puts the module's stack pointer back),
and is its own answer. wasmtime's traps don't use signals here (the host's coroutines have handlers
of their own), so its code checks bounds itself.

**What isn't used goes.** A hosted app's data is in its database, so nothing is lost when its
instance goes: the next request starts another (milliseconds), and loads its module again if it
went too (about 16 ms for a `.cwasm`). A sweep every ten seconds lets go of an instance idle for two
minutes, unloads a module with no instance that hasn't been asked for in fifteen (and, past 256
loaded, the least recently used with no instance), and closes a directory nothing holds; each is a
line on the log (`wasm: an idle instance let go of`, with its memory; `wasm: a module unloaded`;
`wasm: a directory closed`). These limits, the 64 MiB and the ten seconds a request waits are
constants of `wasm.rs`, not settings.

**Precompiling.** `<server> --precompile app.wasm app.cwasm` compiles a module with this server's
wasmtime and configuration, writes it, and exits; the runner then maps the `.cwasm` rather than
compiling. A `.cwasm` is native code that wasmtime runs as it is: it checks that this wasmtime, with
this configuration, made the file (another's is refused as it loads), not what the code does. So a
`.cwasm` is trusted as the server's own binary is: only the embedding app's build makes them, and
whoever could write one the app loads could as well replace the server. A module from elsewhere is
given as its `.wasm`.

### The module's contract

What a module exports, each a step of its life on a directory, and the text it reads and writes.
Text goes in as fields (each a u32 length, little-endian, then its bytes) written where
`rocx_input(len)` says, and comes out as `rocx_output_ptr()`, `rocx_output_len()`.

| Export | Signature | What it does |
| --- | --- | --- |
| `rocx_migrate` | `() -> i32` | Once a build for each directory: the platform's start (its checks, its migrations). 0 done, 1 failed (the output says why) |
| `rocx_start` | `() -> i32` | Once an instance: the app's context. 0 started, 1 failed (why), 2 not migrated (the output names the migrations the directory hasn't had, a line each) |
| `rocx_handle` | `() -> i32` | A request, its fields method, target, headers (`name: value` a line), body; its answer's fields status, headers, body. 0 answered, 1 no answer (why) |
| `rocx_input` | `(len: i32) -> i32` | Where the next call's input goes, room for `len` bytes |
| `rocx_output_ptr`, `rocx_output_len` | `() -> i32` | The last call's output |
| `rocx_call` | `(call: i32, data: i32)` | The guard's way back in: runs the function `call` with `data` |
| `memory`, `__stack_pointer` | | Its memory, and its stack pointer (put back after a guarded call traps) |

What it may import, all from the module `rocx` (and `env.roc_mount`, the browser's start, which
traps if called). A file is `0`, the database, or `1`, its journal. A pointer and length outside the
module's memory trap the instance.

| Import | Signature | What it does |
| --- | --- | --- |
| `file_read` | `(id: i32, offset: i64, ptr: i32, len: i32) -> i32` | Reads into the module's memory: the bytes read (fewer at the end of the file), or -1 |
| `file_write` | `(id: i32, offset: i64, ptr: i32, len: i32) -> i32` | Writes from the module's memory: 0, or 1 |
| `file_size` | `(id: i32) -> i64` | The file's size (0 for a journal there isn't), or -1 |
| `file_truncate` | `(id: i32, size: i64) -> i32` | 0, or 1 |
| `file_sync` | `(id: i32) -> i32` | Waits until the file is on the disk (`F_FULLFSYNC` on macOS): 0, or 1 |
| `file_delete` | `(id: i32) -> i32` | The journal alone: 0 (also when there was none), or 1 |
| `file_exists` | `(id: i32) -> i32` | 1 or 0 (the database always is) |
| `lock` | `(level: i32) -> i32` | The database's lock at `level` (1 SHARED, 2 RESERVED, 4 EXCLUSIVE, by way of 3 PENDING): 0, or 5 busy. SHARED and EXCLUSIVE wait for the others up to two seconds; RESERVED never waits (two would-be writers holding SHARED would wait for each other) |
| `unlock` | `(level: i32) -> i32` | Down to `level` (1 or 0): 0 |
| `check_reserved` | `() -> i32` | 1 when some instance holds RESERVED or more |
| `sleep_us` | `(us: i64)` | Sleeps, a second at most |
| `now_ms` | `() -> i64` | Milliseconds since the Unix epoch |
| `random` | `(ptr: i32, len: i32)` | `len` random bytes into the module's memory |
| `log_line` | `(level: i32, ptr: i32, len: i32)` | A line on the server's log (0 debug, 1 info, 2 warn, 3 error) |
| `guarded` | `(call: i32, data: i32) -> i32` | Calls back `rocx_call(call, data)`: 0, or 1 when that call trapped (`escape`) |
| `escape` | `()` | Ends the guarded call it is in (a trap), never returns |
| `http_fetch` | `(method_ptr: i32, method_len: i32, url_ptr: i32, url_len: i32) -> i32` | A GET of an allowed URL: its status, or -1 refused or failed; its body kept for `http_take` |
| `http_len` | `() -> i32` | The kept body's length |
| `http_take` | `(ptr: i32)` | The kept body, into the module's memory |

The smallest module that keeps it is `server/test/wasm/module`; `server/test/wasm.test.mjs` runs it.

## Programs and files: `Cmd` and `File` (D-185)

A server runs a program on its machine with `Cmd`, and reads and writes files with `File`: the
command-line platform's two modules (cli/platform), with the same names and signatures, so a module
written against them compiles on either.

```roc
import pf.Cmd
import pf.File

checked = Cmd.new("roc").args(["check", "main.roc"]).cwd(dir).timeout_ms(120_000).output!()?
if checked.code != 0 {
    File.write!("${dir}/errors.txt", checked.stderr)?
}
```

| `Cmd` | |
| --- | --- |
| `new`, `args`, `arg`, `cwd`, `env`, `stdin` | The program (no shell: its arguments go to it as they are), its directory ("" for the server's), a variable added to the server's environment, its input (none by default, never the server's) |
| `clear_env` | Starts it with no environment at all: only the variables given after it (`env`) reach it, so the server's secrets don't (its program is still found on the server's `PATH`). The command-line platform's `Cmd` has it too |
| `timeout_ms` | How long it may run: a minute by default, 0 for no limit. When the time is up it is killed with everything it started (a process group of its own), its code 137 and why at the end of its stderr. The server's only |
| `max_output` | How much of each output is kept: 16 MiB by default, 0 for all. The rest is read and dropped, a line at the end saying where it was cut. The server's only |
| `output!` | Its exit code (128 plus the signal's number when a signal ended it), its stdout and its stderr; `CantStart` when it couldn't be started |
| `merged!` | Its code, and its stdout and stderr as one text in the order it wrote them |
| `status!` | Its code alone; what it writes is dropped (the server's own output is its log) |

`File` has `exists!`, `is_dir!`, `modified!` (nanoseconds since the epoch, 0 for nothing there),
`read!`, `read_bytes!`, `write!` and `write_bytes!` (the directory made first), `rename!`,
`real_path!`, `make_dirs!`, `list!` (the names, sorted), `delete!` (a file, or a directory and
everything in it; nothing there is fine), `copy!` (a file or a directory), `symlink!` (made beside
and renamed into place, never over a directory) and `create_new!` (only if nothing is there, in one
step: a lock), each with the command-line platform's errors (`CantRead`, `CantWrite`, …).

- **A call waits, the server doesn't.** A command and a file operation run on a blocking thread;
  the call that asked waits for them, and the server's other calls go on meanwhile.
- **Nothing confines them.** A path is relative to the directory the server started in, or
  absolute, and reaches whatever the server's user may; a command can do whatever that user can,
  with the server's environment (its secrets too, unless `clear_env` drops it). An app that takes a path, a program or an
  argument from a request must check it first; one that wants a confined area writes it on top
  (a directory of its own, names it checks).
- **Not on the server:** `spawn!` and `Child` (a command outliving the call that started it),
  `exec!` (the server replaced), `log`. A command that starts a session of its own escapes its
  process group, and so the kill at its time limit.
- **Server-only.** The browser's copy of an app that reaches `pf.Cmd` or `pf.File` gets the usual
  warning, as for `pf.Db`.

## Every so often, and as it stops: `Process` (D-151)

```roc
init! = |started| {
    _clear = Process.set_interval!(10_000, flush!)   # every 10 s once started; clear!() stops it
    Process.on_stop!(flush!)                          # once, as the server stops
    Ok(started)
}
```

`Process.set_interval!(ms, tick!)` runs `tick!` every `ms` milliseconds while the server runs;
`Process.on_stop!(last!)` runs `last!` once as it stops. They are set while the server starts, in
the app's `init!` or a plugin's start (packages/auth writes who was seen this way, packages/posthog
sends what it kept): set anywhere else, the call crashes. That is what makes them safe: the host
keeps the function, and a function a request made belongs to that request until it returns, so one
that crashed after handing it over would free it under the host. A crash at the start stops the
server before anything runs.

- Each run is a call of its own, as a background loop is: it may use the database, `Kv`, `Http`.
  It starts `ms` after the last one ended, so runs never overlap and never pile up. A run that
  crashes is logged (`an interval's run crashed`), and the next one runs as set.
- `clear!()` (what `set_interval!` returns) may be called from anywhere, any time: the run under
  way finishes, and none follows. Called during the start, the interval never runs.
- As the server stops, no run starts after the stop; one under way finishes. Then the stop hooks
  run, in the order they were set, within the server's ten seconds of grace. Their waits (the
  database, a request to another server) don't end because the server is stopping.
- Nothing polls: an interval's task in the host (`host/src/timers.rs`) waits on a timer, its
  clearing and the stop at once. The function is kept as the app's context is (Roc's counts are
  atomic, and nothing changes it), and let go of when the interval is cleared or ends.
- In memory, for this process. What must run on a schedule however often the server restarts (a
  daily report) is a job's schedule (packages/jobs' `crons`), kept in the database.

## Live topics and rooms: `Live`

```roc
# Who is here: each stream counts until it ends, and hears when others come and go.
Events.stream(|{ send!, .. }| {
    Live.join!("online")
    var $open = Bool.True
    while $open {
        send!({ online: Live.count!("online") })?
        $open = Live.next!(15_000) != Gone       # Heard(…), Quiet after 15 s, or Gone
    }
    Ok({})
})
```

Topics carry messages (`Live.publish!`) to every call listening (`Live.listen!`, then
`Live.next!`). Rooms count who is in them (`Live.join!`, `Live.count!`), and tell those listening
`join` and `leave`. What a call joins or listens to lasts until the call ends: for a stream, until
its client goes or it crashes. Each topic keeps a backlog of 256 messages; a listener further
behind misses the oldest. It is all in the server's memory (`live.rs`): there is one server, so
there is no broker. Channels are built on these topics.

## Channels (D-020, D-057)

A channel is a stream of live messages for a page, guarded by a route. The page subscribes to it
(`Api.channel_org_org_news({ org: org }).subscribe!(heard!)`; `web/README.md` has the browser's side).

```roc
# routes/org/[org]/news/+server.roc: behind the route's middleware, which hands on who is asking
channel! : { request : Server.Request, params : { org : Str }, context : Member } => Try(Channel(Str, News, [Hello(Str)]), Endpoint.Refusal)
channel! = |{ params, context, .. }| if context.org == params.org Ok(Channel.allow(context.name)) else Err(Forbidden)

receive! = |{ who, said, channel, .. }|        # what a page says: channel.say!(Hello("hi"))
    match said {
        Hello(words) => Ok(channel.publish!({ title: "${who} says ${words}" }))
    }
on_open! = |{ who, .. }| [{ title: "welcome, ${who}" }]   # sent first, after each Resync
on_close! = |{ who, tab, why, .. }| Log.info!("left", { who, tab })   # why: Dropped, Gone, or Refused(why)

# anywhere on the server: a request, a job, an actor
Api.channel_org_org_news({ org: "acme" }).publish!({ title: "Launch" })
Api.channel_rooms_room({ room: room }).publish_latest!(member, cursor)   # only the newest per key
```

### A channel route

A route's `channel!` is its check: it answers who the subscriber is (`Channel.allow(who)`), or a
refusal. Its type is `Channel(who, message, said)`. `rocx build` puts it in `Generated/Api` as
`Api.channel_<path>(params)` (method `CHANNEL`), typed from `channel!`'s annotation. Because Api
imports no route file (D-037), a job, an actor or a store module can import `Generated/Api` and
publish by name, typed: what it publishes must be the channel's `message`. The module that defines
that type can't import Api too (Api imports it); `rocx build` says so, and says to move the type
into a module of its own.

The route's hooks are all optional. Each is given the path's params, `who`, the tab's id and the
channel:

- `receive!`: what pages say (`.say!`), after the same middleware and check;
- `on_open!`: messages sent first, each time a page subscribes (and after each resync);
- `on_close!`: told when a subscription ends, outside the middleware, and why:
  - `Dropped`: the page no longer subscribes (the component or effect that subscribed went), while
    the tab stays;
  - `Gone`: the tab's stream went (the tab closed or reloaded, its network went, the server
    stopped);
  - `Refused(why)`: the check, run again at a beat, now refuses.

### The tab's stream: `/rocx/live`

The host answers the tab's stream itself, on the async side, holding no Roc thread
(`host/src/channels.rs`): `GET /rocx/live?tab=<id>&c=<url>&c=<url>…`, as server-sent events. Roc
runs only briefly, one call at a time, for a check or a hook.

- **Hello.** The stream says its id first (`event: hello`): 192 random bits, the stream's alone,
  bound to its tab.
- **Opening a channel.** Each channel's check is a request the host makes of the app for the
  channel's own path, with the stream's headers (its cookies), `accept: application/json` and
  `x-rocx-channel: open`, behind the app's middleware and the route's, as a GET would be. A refused
  channel is `event: refused`, and the stream goes on for the others. One let in is
  `event: resync`, then its `on_open!` messages, then whatever is published on it. Its topics are
  listened to before the check runs, so nothing published meanwhile is missed (a message may come
  twice around a resync; a subscriber re-reads its data on `Resync` anyway).
- **Changing what a stream carries** (D-057). The page's hub posts
  `{"channel":"<url>","subscribe":true}` or `{"channel":"<url>","unsubscribe":true}` to
  `POST /rocx/live/send?tab=<id>&stream=<id>`. The stream opens the channel (check, `resync`,
  `on_open!`) or drops it (`on_close!` told `Dropped`, nothing more sent). The post's request
  headers (the tab's cookies as they are now) are used for that check and every later beat, so a
  page that signs in without a reload reaches the channels a member may. Hooks come in order on
  one stream: a channel dropped and subscribed again in one post hears its end before its start.
  One naming no open stream of its tab (none, a wrong id, another tab's, one that ended) is
  refused with 404 among the post's `refused` (below), and the hub opens a new stream.
- **Beats.** Every `--live-beat-ms` (15 s) the stream sends `: beat` and runs each channel's check
  again (`x-rocx-channel: check`). One that now refuses is `event: ended`, and its `on_close!` is
  told `Refused(why)`. A server error (500) at a beat ends nothing.
- **What pages say.** `POST /rocx/live/send?tab=<id>&stream=<id>` takes a JSON list of
  `{"channel":"<url>","message":…}` (each goes to the route's `receive!`, after its middleware and
  check: `x-rocx-channel: receive`), `{"channel":"<url>","resync":true}` (the stream resyncs that
  channel), and the subscribes and unsubscribes above. It answers 204, or 200 with
  `{"refused":[{"index":…,"status":…,"why":…}]}`. It takes JSON only, so another site's form can't
  send it without a preflight, and a post whose `Origin` isn't this host (as
  `Middleware.same_origin` reads it) is refused with 403, since the app's middleware never sees it.
- **A subscription's end** (dropped by the page, the client gone, the server stopping, or refused
  at a beat) is a request with `x-rocx-channel: close`, its body who the check said and why.
  `Generated/App` answers it outside the middleware, with the route's `on_close!`.
- **One stream per tab.** A new stream for a tab (the hub's, after a drop) first ends the tab's old
  one (`event: replaced`, for a page still reading it: a duplicated browser tab, which then takes
  an id of its own), and waits up to 10 s for its `on_close!`s before running its own checks. So a
  tab's hooks come in order: an old subscription's end before a new one's start.
- **Headers.** The host drops `x-rocx-channel` and `x-rocx-tab` from every request it is sent, so
  only the host can ask these questions. A channel's check reads which one it is asked with
  `Endpoint.channel_asked(request)`: `Open` (the stream opened), `Check` (a beat) or `Receive` (a
  page said something), as in `if Endpoint.channel_asked(request) == Check { … }`. An end doesn't
  run the check (`on_close!` hears it), and `None` is any request that isn't the host's.
- **Middleware.** `/rocx/live` never reaches the app's middleware, so an auth middleware has nothing
  to let through. Each channel's check runs behind its own directories' middleware instead.
- **Limits.** A stream carries at most 64 channels; a post at most 256 items and 1 MiB.

### Order, backlog and lost clients

- A channel's messages arrive in the order they were published: `Live`'s order per topic, one queue
  per stream. Messages are published on the `Live` topic `channel:<url>`.
- A subscriber that falls behind its topic's backlog (256 messages) gets `resync` (and `on_open!`'s
  messages) instead of what it missed.
- `publish_latest!` messages are a topic of their own, `latest:<url>`. A subscriber that falls
  behind gets only the newest per key, never a resync. They aren't ordered with the others.
- When a client's network goes away, the host notices through a 20 s deadline on unacknowledged
  writes (`TCP_USER_TIMEOUT` on Linux, `TCP_RXT_CONNDROPTIME` on macOS). A beat's write then ends
  the stream about 35 s after the client vanished, and `on_close!` is told `Gone`.

## Actors: `Actor`

An actor is state that outlives a request, changed one turn at a time. Use one when many requests
must update the same thing in order (a cart, a quota, a game room) without locks.

```roc
# Acme.roc: the app's own types, named after it.
Acme := [].{
    # What the app's init! makes.
    Context : {}

    # A method of one of the app's kinds: the kind, its input and its reply.
    Method(kind, input, reply) : Actor.Method(kind, Acme.Context, input, reply)
}
```

```roc
# Carts.roc
Carts := [].{
    State : { items : List(Str) }

    # The kind (D-068): its name (its actors' state is kept under it) and a new cart. The type of
    # initial says what a key is (Str) and what a cart keeps (State).
    name = || "cart"
    initial : Str -> State
    initial = |_member| { items: [] }

    add : Acme.Method(Carts, Str, U64)
    add = Actor.method("add", |{ state, input, .. }| { state: { items: state.items.append(input) }, reply: state.items.len() + 1 })

    clear : Acme.Method(Carts, {}, {})
    clear = Actor.method("clear", |{ .. }| { state: { items: [] }, reply: {} })
}

count = Carts.add.ask!(member, "a book")?        # waits for the reply: a U64
Carts.clear.tell!(member, {})                    # doesn't
timer = Carts.clear.tell_after!(member, 60_000, {})
Actor.cancel!(timer)
```

### Kinds and methods

A kind of actor is a type of the app's (D-068) with `name` (unique in the app) and `initial` (the
state of a new actor, from its key). `Actor.Kind` is a where alias: nothing declares it, and any
type with those two is a kind. Its methods are values (D-066), each `Actor.method(name, run!)` and
annotated with the app's `Method` and the kind, which says whose method it is. You call a method on the
method: `ask!` (wait for the reply), `tell!` (don't), `tell_after!` (later).

A method's type is `Actor.Method(kind, context, input, reply)`. The key and the state aren't in
it (D-237): they are the kind's, read from the type of its `initial`, so annotate `initial`
(`initial : Str -> State`). The context is the app's, what its `init!` makes (`{}` when it makes
nothing), and the platform can't name it. So the app names it once, in a module of its own named
after the app (`Acme.roc` above), with the methods' type that fills it in, and every method is
annotated with that: `Acme.Method(Carts, Str, U64)`. Not `App` (rocx writes `Generated/App`) or
`Context` (the platform's module of contexts for components). A package doesn't know the app's
context, so its alias keeps it as a parameter (`Method(context, input, reply)`), written `_` where
it is used (`Otel.Method(_, …)`).

### Keys (D-067)

A key is any type with `to_str`, which names its actor (in the host, the log and the database),
and `from_quote`, which reads that back (`Actor.Keyed`). `Str` has both. A type of the app's adds
them, and `from_quote` also lets a string literal be a key, checked when the app is built. A turn
is given the key as it is typed (`me.key()`), and so is `initial`, so an actor matches on its key
rather than parsing it:

```roc
Key := [YouTube, Instagram(Str)].{
    to_str = |key| match key { YouTube => "youtube"  Instagram(id) => "instagram:${id}" }
    from_quote = |written| …                           # Try(Key, [BadQuotedBytes(Str)])
}

Quota.reserve.ask!(Instagram(account), { units: 1, limit })   # a post's id here doesn't compile
Quota.reserve.ask!("youtube", { units: 1, limit })            # a literal, read when the app is built
```

### How turns run

An actor is a kind and a key. Nobody makes or ends one: a call to any key finds it as its last turn
left it, or new (`initial(key)`). A turn of a method is given `{ me, context, state, input }` and
answers `{ state, reply }`. An actor takes one turn at a time, whichever method each is, in the
order the messages came (an urgent method's go first: below).

In the host (`host/src/actors.rs`), one task, the router, owns the table of awake actors and the
timers, and passes every ask, tell and timer to its actor's mailbox. Each awake actor is a task of
its own that runs its turns one after another, each a call into Roc (`actor_for_host!`). Nothing is
locked: the router's table is its alone, and the tasks talk over unbounded `tokio::sync::mpsc`
channels and `oneshot`s. So an actor takes what one sender sends it in the order it was sent, and
a hundred asks at once each see the state the one before left.

### Full mailboxes and urgent methods (D-239)

A mailbox holds 1000 calls its actor hasn't taken (`--actor-mailbox`). Past that, a call waits in
the router, behind the ones before it, and goes in as its actor takes one:

- A `tell!` waits with it (backpressure): it returns once its call is in the mailbox. One that finds
  no room in 30 s is dropped, logged as an error (`rocx actor: a message dropped: its actor's mailbox
  stayed full for 30 s`).
- An `ask!` waits anyway; the wait is part of its 30 s.
- A timer, and an actor's tell to itself or to one up its chain of asks, wait without holding up
  their sender, since the room would come only once the sender's own turn had ended.

A method made with `Actor.urgent` in place of `Actor.method` has a mailbox of its own, with the same
limit, which its actor takes from first:

```roc
## How many items, at once, though a thousand adds wait before it.
size : Acme.Method(Carts, {}, U64)
size = Actor.urgent("size", |{ state, .. }| { state, reply: state.items.len() })
```

Its calls go ahead of the others waiting, in the order they came among themselves, and never stop
a turn that has begun. While urgent calls wait, the others do, so keep urgent methods few and quick:
a cancel, a stop, a look at the state behind a queue of work.

A method is given the actor itself (`me`): its key (`me.key()`), and its own timers
(`me.after!(ms, method, input)`, for a method of its own kind; another kind's doesn't compile). A
timer that repeats is one that sets the next.

`rocx build` lists the methods an app's modules define (`Actor.method` or `Actor.urgent`, at the top
of a module's block) in `program.actors`, and checks that each kind's name (`name = || "…"`) is its own. Two
methods of one kind with one name stop the server at start, and the host refuses a call to a kind
the app doesn't have.

A call crosses to the host as the method's name and its input as JSON; replies and state are JSON
too. These are logged as errors (`rocx actor: a message failed`, with `actor`, `key` and `error`)
and told to the asker, and the actor goes on with its state unchanged:

- an input the method doesn't take (a caller built against an older kind, say);
- a method its kind doesn't have, or a kind the app has none of;
- a crash in the method.

An actor may ask another. An ask that would wait on itself (the actor asks itself, or any actor up
its chain of asks) is refused at once. An ask not answered in 30 s (a cycle through two mailboxes)
is given up on, and a message whose asker gave up before its turn came is dropped, with a warning.

### State and timers across restarts

With a database, an actor's state is read from `rocx_actors` on its first turn and written after
each turn that changes it, so it survives a restart. An actor idle for `--actor-idle-ms` (15
minutes; 0 for never) tells the router, which lets it go if nothing was sent to it meanwhile; the
next message wakes it as the database has it. Without a database, its state lives in its task
alone, and it stays awake.

Tells are in memory: a restart loses those not yet handled. Use a job for work that must survive a
restart.

Timers survive a restart when there is a database (D-057, like Orleans' reminders). Each is a row of
`rocx_actor_timers` (its number, whom it tells what, and when):

- `tell_after!` and `after!` write the row at once, in a call of their own, outside any transaction
  the caller has open (as a tell is sent at once).
- The row is deleted once the turn that handled the timer has ended, however it ended, so a
  message that crashes its actor isn't told again after every restart.
- The platform's start sets every row it finds again, for the time it has left (now, if that has
  passed). The host keeps the waiting timers.
- So a timer's message is told at least once: a server killed during its turn, or before its row
  was deleted, tells it again after the restart.
- A timer's number is random (63 bits), so one kept in an actor's state still names its timer
  after a restart.
- `Actor.cancel!` stops a timer that is waiting, or one that has fired but whose turn hasn't come
  (its message is dropped), and deletes its row.

Without a database, timers are in memory, and a restart loses them.

## Rendering pages of components

A route that answers `{ status, headers, body: Page(view!) }` has the host render the page, in the
same call that answered it (`render_page` in `host/src/render.rs`), with the engine every target
shares (rocx-engine, `engine/`, in its server mode: `engine/src/server.rs`, D-158). The render is an
engine of its own, taken out of the thread and put back whenever the request pauses. The page's box
runs as its root (`roc::run_kept`), under the answer's own list of allocations, and gives its markup
as JSON (`Html.serialize!`); the engine builds its document from it, running each hole once, and
writes it as HTML. Hydrating in the browser takes that HTML over as written, since the same engine
renders it there: site/test and test/e2e compare the server's pages, byte for byte, with the app's
browser half rendering them in Node (a test build of its wasm, in the same server mode). What each
computation allocates joins the page's list, a failed one's too (the engine lets go of what such a
run handed it, as in the browser), and the page frees it all when it is written. The browser and
the phones keep rocx-memory (`web/memory`, D-091) instead: the server runs Roc on several threads,
in coroutines, and frees a call's list whole.

While rendering:

- Every hole runs once, with no tracking. A memo is computed when it is made.
- `<Loading>` renders what is inside it; nothing waits.
- A failure shows the nearest `<Errored>`'s fallback.
- An endpoint a component reads (`.read!()`) is answered in-process and noted (next section).
- Effects, cleanups and timers (`create_effect!`, `on_settled!`, `on_cleanup!`, `set_interval!`,
  `set_timeout!`) don't run, as in Solid. Their boxes are let go of, since nothing they would undo
  started. `is_pending!` is false.
- A `<NoHydration>` is static markup between its own markers, with no markers inside. The browser
  leaves it as it is. A handler inside one is refused (500), since it would never run.
- Inside `<title>` and `<textarea>` (RCDATA, which the HTML parser reads as text), holes are
  written without their comments, which would show. The browser binds them to the element's text.
  A `<textarea>`'s `value` is written as its text (the parser reads no `value` attribute on one),
  escaped, with a newline more where it starts with one (D-244).
- Escaping writes a carriage return as `&#13;`, in text and in attributes alike. The parser reads
  one written as it is as a line feed (`\r\n` as `\n`), so a value a plain form posted, whose lines
  end with `\r\n`, wouldn't hydrate; the reference it keeps.
- `<HttpStatusCode code={404} />` sets the answer's status (`Host.status!`). `<Navigate href>`
  makes the answer a 303 to `href`.
- A name markup can't have is never written (D-079): a tag that isn't an ASCII letter then
  letters, digits and `-`; an attribute name that isn't an ASCII letter then letters, digits, `-`,
  `_`, `.` and `:`, or that starts with `on` (an inline handler); a `<script>` whose children
  aren't the text a `.rocx` file wrote (`Html.source_text`). What isn't plain is left out (an
  element with what is inside it, or the attribute), the page renders around it, and the render
  logs one warning, `rocx server: markup named what a page can't have, which wasn't written`, with
  its `path` and the `names` (`plain_tag`, `plain_attribute`, `written_element` in
  `engine/src/server.rs`).

The answer is the whole document (`engine/src/server.rs`'s `document`, `titled` and `headed`):

- `<!doctype html>` first, unless the markup begins with one (`Html.doctype`);
- the last `<Title>` rendered (`Host.title!`) as `<title data-rocx>…</title>`, first in `<head>`
  (before the layout's own `<title>`), which hydration passes over, so the layout's `<head>`
  hydrates as it rendered;
- the `<Meta>`, `<Link>` and `<Style>` elements the page rendered (`Host.head!`), before
  `</head>`, a later one with an earlier one's key taking its place;
- just before `</body>`: the flash the page read (`class="rocx-flash"`), the answers its reads
  got (`<script type="application/json" class="rocx-answers">`), each plugin's script, and
  `<script type="module" data-rocx src="/rocx/start.js?v=…">` (its version, D-148, but under
  `--dev`; with the build's id when the root told it, `Router.app!`), which hydrates the page in the
  browser.

It is `text/html; charset=utf-8` unless the answer says otherwise. Its status is the answer's, or
the one the page set while rendering. A HEAD isn't rendered: it gets the answer's status and
headers, and the page's box is released. A crash, or a failure no `<Errored>` catches, is a 500
(with the message under `--dev`). Whatever happened, the page's box and everything the render
held are freed when it ends.

### Endpoint reads while rendering

A component reads a GET endpoint with `endpoint.read!()` (or `endpoint.send!({})`, which gives a
refusal as a value; `endpoint.with_query([{ name: "q", value: q }])` adds a query). That asks the host (`Host.fetch!`, `roc_fetch` in
`render.rs`; while a page renders, the engine's `server::fetch`, through its platform's `read`).

While the host renders a page, a GET of one of the app's own paths (`/…`) is made in-process:
`respond!` answers it as it would the browser's GET, behind the route's middleware. The request
carries the page's headers (cookies included) except its conditions and range, `origin` set to
this host, and `accept: application/json`; it has its own guard and allocations.

- Its answer, whatever its status, is kept as `{"status":…,"body":…}` for the rest of the render,
  so a URL is asked once. It is noted for the page under `GET <url>`, unless it was read inside a
  `<NoHydration>`.
- A crash in it is a 500 (why, under `--dev`), logged.
- An answer that is a stream of events, a page or a body from elsewhere can't be read, and fails
  the read.
- Any other request (a POST, another site's URL) belongs to a browser handler: the render fails it.

A read that isn't 200 fails what read it, and the nearest `<Errored>` shows its fallback, given
the failure as a value (`Refused({ method, url, status, why })`, D-208). If no `<Errored>` of the
page's catches it, it reaches the root one rocx writes, whose fallback is the app's `+error.rocx`
(given `Errored.text(failure)` as its `problem`). That page is answered with the refusal's status
when it is a 4xx (the generated root's `status_of`: a `NotFound` is the page's 404, as for a path
no page has), else 500. A
boundary of the page's own that catches it shows its fallback, and the page is answered normally
(200, unless that fallback says otherwise with `<HttpStatusCode>`), as in the browser.

A read that its middleware answers with a redirect (a status from 300 to 399 with a `location`: a
signed-out visitor sent to sign in) makes the whole page that redirect, with the cookies it sets,
whether an `<Errored>` catches it or not (SolidStart does the same, D-019). In the root layout no
boundary is above the layout's own holes (the root `<Errored>` is inside it), so a failed read
there is a 500: a layout whose holes read the server should put its own `<Errored>` around them,
since those endpoints answer every page's visitors.

`Host.request!` is the request being answered, whole; `Host.location!` its path and query
(`Router.location!`); `Host.status!` the status its page is to be answered with.

An endpoint's handler runs only on the server, so it may use `Db`, `Job` and the rest. In the
browser's copy of the app, `Api` is the same contract, there are no handlers
(`Generated/Handlers` is the server's alone), and route files have no middleware.

### Photos' copies: `enhanced:src` (D-125)

`<img enhanced:src={path} alt="…">` names a photo of this site that the server makes smaller copies
of. rocx writes it as the `src` and a mark (`["e"]`), with `loading="lazy"` and `decoding="async"`
unless the markup says otherwise; the host, writing the page (the engine, through `render.rs`'s
platform), asks
`server/host/src/images.rs` whether the photo's copies are made:

- **Made:** the page gets their `srcset`; `sizes`, unless written (`100vw`, or with a written
  `width` of 1200, `(max-width: 1200px) 100vw, 1200px`: never wider than the window, nor than the
  written width, which is often the photo's own, fitted to a narrower screen by CSS); and the
  photo's `width` and `height`, or the one not written, in its shape.
- **Not yet:** the page gets the `src` alone, and the photo is queued. Two workers (threads of their
  own, not tokio's or Roc's) make one photo each at a time; a photo many pages ask for is made once.
  The next page that shows it has its copies. A page never waits, but on a static build's server
  (`--images-wait`).

| What | Is |
| --- | --- |
| The copies | WebP (quality 80) at 160, 320, 640, 960, 1280 and 1920 pixels wide under the photo's own width, and its own (up to 1920); upright by its EXIF orientation, no metadata |
| What is read | JPEG, PNG and WebP, up to 64 megapixels and 64 MiB; anything else keeps its `src` (said once in the log, remembered until the source changes). An SVG (by its extension) is drawn at any size: it keeps its `src`, and isn't tried |
| A source | A path of this site: a file in a `--static` directory, or else the app's answer to a signed-out GET of it (the server asks itself, with no cookies; 200 or nothing). Never another site's URL |
| Where they are kept | `data/images` from where the server starts (`--images-dir`): `<hash>-<width>.webp`, `<hash>.txt` (the photo's size and the widths, written last), and `<path hash>.src` (which photo a source is) |
| Where they are served | `/rocx/images/<hash>-<width>.webp`, with `cache-control: public, max-age=31536000, immutable`; a name it has no copy by is a 404 |
| A source that changed | A file whose length or modified time changed is a photo not known yet (its `src` until its copies are made); a route's answer is asked for again when a page shows it 5 minutes after the last time, its copies shown meanwhile |
| Pruning | A `.txt`'s modified time is when a page last named the photo (written once a day at most). As the server starts, and daily, photos no page named for 30 days are removed, then the least recently used while the directory is over `--images-max-mb` (1024). A removed photo is made again the next time a page shows it |

The directory is its own index: what the server keeps in memory is read from it as it starts, and
what a crash left half written is removed then. A static build (`rocx build --static`) starts its
server with `--images-wait` and `--images-dir <app>/build/images`, and copies the copies its pages
name. The image code (the `images` cargo feature) is in a release only when the app's markup writes
an `enhanced:src`; without it, an `enhanced:src` is its `src`.

## An app's tests: `Test` (D-218)

A test that does things (sends requests, reads the database) is a function the app's server runs,
checked with Roc's own inline `expect`s. A module of the app's defines it at the top of its block,
as it defines a job, and rocx build lists every one in a dev build's `Generated/App` (`App.tests`),
with the plugin that runs them (`Test.plugin`); a release has neither.

```roc
import pf.Test
import testing.Dom
import ../Generated/Api

Sessions := [].{
	recorded = Test.define("a session recorded: today's count after it", || {
		first = Api.post_sessions({}).send!({ minutes: 25 })?
		expect first == { done: 1, goal: 8 }
		page = Test.fetch!("/", {})?
		expect page.status == 200
		expect Dom.parse(page.text()).contains(Text("1 of 8 focus sessions today"))
		Ok({})
	})
}
```

- **Stories are tests too (D-224).** In a dev build `App.tests` also lists every `<story>`, each
  as `Test.story(name, path, check)`: the story's page (`/__rocx/stories/<id>`, the story in the
  app's layout) asked of the server as a browser first asks for it. It fails, saying why in words,
  on a 5xx (the story crashed or failed as the server rendered it), when the story's own part isn't
  on the page (something in it failed, a read refused with a 404, say, and a boundary around it,
  the app's error page, say, shows in its place), and on each false `expect` of the story's `test`,
  a function given the story's own part of the page's HTML (D-258): what is between the comments
  the server writes around it (`<!--story-->…<!--/story-->`, `Html.story`; `Test.story_part`),
  without the layout around it. Any other status passes: a 404 that a "not found" story sets in its
  own part (`<HttpStatusCode code={404} />`), say.
  `<story name="Signed in" test={|page| { expect page.contains("Sign out") }}>`. An app whose
  only tests are its stories has the plugin too. `GET /__rocx/test` lists a story's page beside its
  name (`"story"`), which `rocx test --browser` opens in Chromium after its test passed.
- **What a test reaches.** `Api.x(p).send!(arg)` is answered in-process, by its route behind its
  middleware, as a handler's call is (D-103), with the test's request's headers (no cookies).
  `Test.fetch!(path, init)` asks the server itself over HTTP (`Http.fetch!` at `Test.url!()`, where
  it listens), for what only a browser's request gets: a page rendered, a static file, the
  headers. `Test.visit!(who, path, init)` does it as a browser named `who`: it sends the cookies
  that browser was given (kept in `Kv`, one jar a name), keeps the ones each answer sets, sends the
  app's `origin` with a change, and follows a redirect as a browser does (`redirect: Manual` says
  not to). `Test.send!(who, endpoint, arg)` is a typed endpoint sent that way: a signed-in
  person's call. `Test.keep!(who, response)` gives that browser the cookies a response sets: a
  session the test starts in the server itself (`Auth.sign_in!`). The test may use any of the
  server's modules too: `Db`, `Kv`, `Job`, the app's own.
- **What fails it.** An inline `expect` whose condition is false (the host keeps the call's
  failures: `roc_expect_failed`, `Host.expects_failed!`; D-220). The compiler names its module alone
  (`expect failed at Visits.roc:41:4: statuses == [200, 429]`), and `rocx test` finds it among the
  app's files and says it as `rocx check` says a problem: the file from where it runs, the `.rocx`
  one for a component's module (a story's `test`), the line and column, and the line with a caret
  under it (`✗ test/Visits.roc:41:4: expect failed: statuses == [200, 429]`). One it can't place for
  certain (a package's module, outside the app) is said as it came. The same one false again, in a
  loop, is said once, with how many times (`(×500)`). An `Err` it returns, shown as
  `returned Err: …` with `Str.inspect`; a crash, which ends only that test's request (a 500, with
  why under `--dev`). An inline `expect`'s condition is pure and can't use `?`: bind the
  effect's result first. Optimized builds leave inline `expect`s out, which is why `rocx test`
  builds a dev one.
- **How `rocx test` runs them.** After the app's top-level `expect`s (`roc test`), it builds the
  server as `rocx dev` does, starts it with `--dev --test` on a free port in `build/rocx-test/` (its log
  in `build/rocx-test/server.log`), on a new SQLite file there for a SQLite or Turso app, or
  `DATABASE_URL` for a Postgres one, and no `.env`. It asks `GET /__rocx/test` for the tests, then
  sends `POST /__rocx/test/<n>` for each in turn, printing `✓` or `✗` with what failed. The tests
  share that database and the server's memory, in the order rocx found them. With `--browser`
  (D-258), each story's page whose test passed is opened in Chromium's headless shell too
  (packages/headless). As it loads and hydrates, and for two frames after, it must hydrate
  strictly, and nothing may reach `rocx:error` or come to the console as an error or a warning
  (what it throws, an error or a warning it logs), each said after `in Chromium:`; what it says
  later isn't seen. A page has 10 s to load and 10 s to hydrate; one that stops answering (a script
  that never ends) fails then, and after any problem the next story gets a new tab. Chromium is
  looked for first (`$CHROME`, else Playwright's newest headless shell); with none, `rocx test`
  says how to get one and runs nothing. Gecko isn't driven from Roc yet.

## The log: `Log`

```roc
Log.info!("gate failed", { path: request.path, error: why })   # also debug!, warn!, error!
Log.info!("migrated", {})                                      # a message alone: no fields
```

```
14:03:12 info  gate failed  path=/admin error="no session"
{"time":"2026-11-21T13:03:12.345Z","level":"info","msg":"gate failed","error":"no session","path":"/admin"}
```

Pretty (D-111): the local time, the level in lower case, the message, then two spaces and the
fields. At a terminal the time and the fields' names are dimmed and the level coloured (debug
grey, info cyan, warn yellow, error a bold red), so the message and the values stand out.

The fields (D-113): a request's first, in the order they are read (`path`, `method`, `status`),
then the durations, then the rest in their order. A duration is a number whose name ends in `_ns`,
`_us` or `_ms`, shown without the suffix in the unit that reads best: below 2 µs in ns, below
2 ms in µs, below 2 s in ms, then seconds (`duration_ns=12345` is `duration=12µs`). An event with
no message is its fields alone, a request's line as an app may write it:

```
11:04:20 info  path=/posts method=GET status=200 duration=12µs body=page
```

JSON keeps the fields as they are, numbers with their units in their names.

Under `--dev`, the server lists the places to open under its address as it starts: the app's
stories, its OpenAPI document (the page if a route of the app's answers `/openapi.html`, else the
document if one answers `/openapi.json`, D-116), what each plugin adds (`Plugin.Link`: the mailbox,
the sign-in page) and what the app names itself (`App.program({ links: […] })`: its jobs console, say). A
path is the server's; a whole URL is listed as it is. In JSON it is one event, `rocx server:
links`, a link a field.

```
10:36:32 info  rocx plugins: jobs, email, auth
10:36:32 info  rocx server: http://127.0.0.1:8080 (Roc, native)
               ➜ Stories   http://127.0.0.1:8080/__rocx/stories
               ➜ OpenAPI   http://127.0.0.1:8080/openapi.html
               ➜ Mailbox   http://127.0.0.1:8080/__rocx/mail
               ➜ Sign in   http://127.0.0.1:8080/sign-in
```

Every line the server writes to stderr is an event: a level, a message and fields. The host's own
lines, the platform's Roc, its plugins and the app all go through one formatter in the host
(`logging.rs`). Fields are any record (`Json.Encodable`), written as JSON; `{}` is none. A record
with a single field must name it twice (`{ id: id }`), because `{ id }` alone is a block whose
value is `id`.

The platform and plugins log a fixed message and put the details in fields (D-056), so the lines
can be searched:

| Message | Level | Fields |
| --- | --- | --- |
| `rocx server: http://… (Roc, native)` | info | (the address is in the message) |
| `rocx server: settings read` | info | `file`, `set`, `kept` (names, never values: `--env-file`'s, D-088) |
| `rocx server: no database, so these tables aren't made, and what reads them fails` | warn | `tables` (under `--dev` or `--debug`) |
| `rocx server: Roc crashed` | error | `method`, `target`, `error` |
| `rocx server: migrated` | info | `migration` |
| `rocx plugins: <names>` | info | (the plugins started, in their order, in the message; one that adds nothing but links isn't named) |
| `rocx plugins: added` | debug | `plugin`, `adds` (under `--debug`) |
| `rocx server: links` | info | a link a field, its label its name (under `--dev`, D-111) |
| `rocx actor: a message failed` | error | `actor`, `key`, `error` |
| `rocx jobs: a job failed, and runs again` | warn | `kind`, `id`, `attempt`, `of`, `again_in_ms`, `error` |
| `rocx jobs: a job failed for good` | error | `kind`, `id`, `attempts`, `error` |
| `rocx jobs: finished jobs swept` | info | `count`, `keep_done_ms`, `keep_failed_ms` |
| `rocx cron: a schedule's job wasn't queued` | error | `cron`, `error` |
| `email: kept, not sent (no SMTP_URL)` | info | `to`, `subject` |

A plugin's check logs its message with `check` (`email.smtp`). Grep `host/src` and
`server/platform` for `"rocx ` to find the rest.

### The format

`ROCX_LOG`'s format (`pretty` or `json`) if it names one; otherwise pretty when stderr is a
terminal, and JSON when it isn't (a server whose log is collected). The program has no say
(D-170): where the server runs decides, so the same build logs pretty lines in a terminal and JSON
under a log collector.

- **Pretty:** the local time, the level (coloured on a terminal), the message, then `key=value`. A
  value is quoted when it has a space, a quote, an `=` or a control character, or is empty; objects
  and lists are written as JSON.
- **JSON:** `time` (RFC 3339, UTC), `level` and `msg`, then the fields beside them.
- In both, a field named `time`, `level` or `msg` is written as `fields.time` (and so on), so it
  can't replace the line's own. A line is always one line.

### The level

The log leaves out what is below its lowest level, info by default (D-143): debug's lines (an app's
`Log.debug!`, a phone's render timings under `rocx dev --android`, the plugins' additions) are
written only when asked for. `ROCX_LOG` names another, alone or beside the format, a comma between:
`ROCX_LOG=debug`, `ROCX_LOG=warn`, `ROCX_LOG=json,debug`. Under `--debug` (as tests start a server)
it is debug, unless `ROCX_LOG` names one. A line below it is dropped where it is logged, before
anything is made of it. A word `ROCX_LOG` doesn't know is said as the server starts, and left out.

### Off the request path

`Host.log!` and the host's own calls put a record on one queue and return at once. One writer
thread takes the records in order, formats them (parsing Roc's fields there), and writes them
through a 64 KiB buffer, which it flushes whenever the queue is empty. So a line is out at once on a
quiet server, and lines go out together on a busy one. With one first-in-first-out queue, a
request's lines come out in the order it logged them, and whole.

The queue holds 64k events. When it is full, a call that logs waits for room rather than dropping a
line. A log that loses lines when the server is busiest loses the ones most worth reading, and one
that grows without bound turns a flood of lines into a server out of memory. Waiting slows callers
to what stderr can take. The queue is flushed before the process exits: after a stop, after a
server that couldn't start, before an abort (a crash outside a guarded call, out of memory), and on
a panic (itself an event, `rocx server: the host panicked`). `--help` prints its usage as plain
text.

## Traces: `Trace` (D-199)

Every call into Roc carries its trace, kept by the host in the call's context, so no one passes ids
around. Packages record spans where their work happens, and an exporter (packages/otel over OTLP;
packages/posthog for the AI's) takes the finished ones and sends them.

```roc
# who the trace is for, in one place: every span of it carries it, in the jobs it queues too
Trace.baggage!([{ name: "enduser.id", value: Text(member.id) }])

# a span around work, the child of the current one; its answer is the function's
made = Trace.span!("invoice", [{ name: "invoice.lines", value: Int(List.len(lines).to_i64_wrap()) }], || Invoices.make!(order))

# what went wrong, on the current span
Trace.failed!("the card was declined")
```

- **A request** is a span of its own, `http.request`: named `<method> <route>` (the generated
  program sets `http.route`, the route's pattern, never its path), with `http.request.method`,
  `url.path` and the answer's `http.response.status_code`, an error from 500. It closes when the
  answer is made, the page rendered. A request with a `traceparent` header (W3C Trace Context)
  continues that trace.
- **A call run inside another** (`Plugin.isolated!`, so a job's run) is part of its caller's trace:
  its first span is the child of the caller's current one.
- **Any other call** (a loop, an interval's tick, a start) has no trace until it opens a span, which
  starts one. `Trace.start!({ from, name, attributes }, run!)` opens a span that begins a trace of
  its own, or continues the one `from` carries (`Trace.current!` in another call): packages/jobs
  keeps it with each job it queues and runs the job in it, so a request and its jobs are one trace.
- **The log**: a line written inside a span has `trace_id` and `span_id` among its fields, in JSON;
  a pretty line leaves them out.
- **Attributes** are `{ name, value }` records, a name (dotted, as OpenTelemetry's:
  `http.route`) and a `Trace.Value`: `Text`, `Int`, `Float` (a `Dec`), `Bool` or `Json`. Nothing private belongs in them: a span goes
  wherever an exporter sends it.
- **Exporters**: a plugin's start subscribes (`Trace.subscribe!(name)`), its loop takes what
  finished since (`Trace.take!(name)`: the spans, oldest first, and how many were dropped). The host
  keeps the newest 4,096 for each subscriber. With none, a span is its ids and a clock read, and is
  gone as it closes.
- A span still open when its call ends (a crash, a cut-off) is closed then, as an error. The
  platform's own effects (a query, a request to another server, a command) open no spans yet.

## Plugins: `Plugin` (D-033)

A plugin is what a package adds to an app, as one value the app lists.

```roc
# main.roc: the header names the package, `plugins` lists what it adds
app [program] { pf: platform "../server/platform/main.roc", acme: "../packages/acme/main.roc" }

import acme.Acme

program = App.program({ init!, plugins: [Acme.plugin()] })
```

### What a plugin adds

A plugin is a `Plugin.Value(context)`: a name, plus any of these fields (each defaults to `[]`).
`context` is the app's context (its `init!`'s), which a plugin doesn't know the type of. A plugin
adds no routes (D-116, below).

| Field | What it is |
| --- | --- |
| `early` | Paths under `/__rocx/`, answered before the app, only under `--dev` or `--debug` (as each says). |
| `files` | Served before anything else, the app's middleware included (D-050, below); compressed once where their type compresses (D-245). |
| `scripts` | Paths of the plugin's own files that every rendered page loads. |
| `migrations` | Applied after the platform's and before the app's, recorded as `<plugin>/<name>`; each says which database it is for (`on`). |
| `calls` | Named functions run in a call of their own (`Plugin.isolated!("acme.render", input, limit_ms)`), so a crash ends only that call. |
| `loops` | Background loops, run until the server stops (`Plugin.stopping!`); one that crashes starts again a second later. |
| `starts` | Run after every migration and the app's `init!`; an `Err` stops the server. |
| `checks` | Run once in the background after the start; what they say is logged (an `Err` as a warning). |
| `needs` | Checked at start: `Env("ACME_KEY")`, `Database`, `Postgres`, `Sqlite`, `Plugin("other")`. |
| `links` | Places a person may want to open (`Plugin.Link`: `{ label, path }`, a path of the app's or a whole URL), listed under the server's address under `--dev` (D-111). |

Calls, loops and checks are named `<plugin>.<name>`, and are given the app's context. A package
makes its plugin from options of its own (a nominal record whose fields without a default are
required). A plugin generic in the app's context is a function even with no options
(`Acme.plugin()`).

### A package's routes are the app's files (D-116, D-167)

Every URL an app answers is a file under its `routes/`. A package that answers requests offers
handlers instead of routes: functions of the request (and whatever the route concerns) that answer
it, each checking its methods (405 for any other). The app calls one from a route file of its own,
at the path it wants, behind the middleware of the folder it puts the file in:

```roc
# routes/push/key/+server.roc
respond! = |{ request, .. }| Push.key_route!(request)
```

A package with pages of its own offers a route tree (D-167): its own `routes/` folder, with its root
layout, pages, endpoints and error page, which a `+mount.roc` puts at its folder's path, behind that
folder's middleware. Its endpoints read what the mount gives them (`Mount.config`):

```roc
# routes/(admin)/admin/jobs/+mount.roc, behind routes/(admin)/+middleware.roc
import admin.Jobs

mount = Jobs.mount({ back: { label: "Status", href: "/admin" } })
```

So a folder guards a package's handlers as it guards the app's own routes, `rocx routes` lists
them with the middleware around them, and a handler's change is a compile error at the line that
calls it. What a route concerns is the handler's argument, not a plugin's option: who gets in
(packages/auth's `admit!`), whose a push subscription is (what the folder's middleware handed on),
what the app does with a Stripe event (`on_event!`).

| Package | Handlers | Route files (as the examples put them) |
| --- | --- | --- |
| packages/auth | `Auth.code_route!`, `sign_out_route!`, and the app's `Auth.Steps`' (`Accounts.steps`): `provider_route!`, `callback_route!`, `link_route!`, `dev_route!`, `app_route!` | `routes/auth/[provider]/`, `[provider]/callback/`, `link/`, `code/`, `sign-out/`, `dev/`, `app/[step]/` |
| packages/push | `Push.key_route!`, `subscribe_route!`, `unsubscribe_route!` | `routes/push/key/`, `subscribe/`, `unsubscribe/` |
| packages/posthog | `PostHog.errors_route!`, `script_route` | `routes/rocx-errors/`, `routes/rocx-errors.js/` |
| packages/stripe | `Stripe.webhook_route!` | `routes/stripe/webhook/` |
| packages/oauth | `OAuth.metadata_route!`, `register_route!`, `token_route!` | `routes/.well-known/oauth-authorization-server/`, `routes/oauth/register/`, `routes/oauth/token/` |
| packages/slack | `Slack.events_route!` | `routes/slack/events/` |
| packages/consent | `ConsentServer.choose_route!` | `routes/api/consent/` |
| packages/file-storage | `FileStorage.signed_route!` | `routes/_storage/`, where its signed links point |
| packages/admin | its jobs tree, `mount = Jobs.mount({ … })` | `routes/(admin)/admin/jobs/+mount.roc` |
| packages/openapi | `OpenApi.document_route`, `OpenApi.page_route` | `routes/openapi.json/`, `routes/openapi.html/` |

An app writes a file only for the steps it uses (an app that signs people in itself has none of
packages/auth's sign-in steps). A plugin's early paths and files aren't routes: the platform
answers them before the app (the table above).

### Checks at start

At start, every problem with the plugins is collected, and any of them stops the server, a line
each (`Plugins.roc`):

- a name used twice, or not made of lowercase letters, digits and `-`;
- a call, loop or check not named `<plugin>.<name>`;
- an early path outside `/__rocx/`, or two plugins' early paths at one method and path, `Get` and
  `Head` being one (a plugin has no routes, D-116, and the app's are `rocx build`'s to check);
- an unset variable, no database (or the other kind), a plugin not in the list, or needs in a
  circle;
- a file whose path isn't relative, a root file under `rocx/` or `__rocx/`, two files at one place,
  a root file where one of the app's routes is (`Routes.claims`), or a script that isn't one of the
  plugin's files.

Then the plugins are ordered by their needs (the list's order breaks ties), and the log names them
on one line (`rocx plugins: jobs, acme`), and under `--debug` says at debug what each added (`rocx
plugins: added plugin=acme adds="1 early route, 2 files, 1 script, 1 migration"`). A plugin's
`links` (D-111) are the places it adds that a person may want to open: under `--dev` the server
lists them under its address.

### Files and scripts (D-050)

A file is a `Plugin.File`, `{ path, at : [Plugin, Root], content_type, body : List(U8) }`, its bytes
embedded at build time (`import "static/acme-sw.js" as worker : List(U8)`). It is served at
`/rocx/plugins/<plugin>/<path>`, or at `/<path>` with `at: Root` (a service worker, whose scope is
where it is; `/.well-known/…`).

The start hands each file to the host once (`Host.plugin_file!`). The host serves it before
anything else, without calling into Roc: `GET` and `HEAD`, with its type, an ETag of its bytes (304
when `If-None-Match` has it), and `cache-control: no-cache` (`no-store` under `--dev`); any other
method is a 405. So an app's guard never blocks it. A file of a type that compresses (D-245) is
compressed as it is handed over, as `rocx build` compresses a release's files: brotli at quality
11 and gzip at level 9, each copy kept where it is smaller. A request gets the copy it takes best,
with `content-encoding`, an ETag of the copy's bytes (`"br-…"`, `"gz-…"`) and `vary:
accept-encoding`; a HEAD, the length and coding its GET would get.

Every page the host renders has a `<script type="module" data-rocx src="…">` for each script, after
the answers and before `start.js`, so a script has registered its effects
(`window.rocxEffects["acme.ping"]`, which `Browser.call!` finds) before the page wakes. Under
`--debug`, `GET /__rocx/plugin-files` lists the files (each URL, type, and whether it is a script):
`rocx build --static` reads it to copy them into a static copy of an app (D-073).

### Packages that use the platform

A package whose modules use the platform names it in its header, as an app does
(`package [Acme] { pf: platform "../../server/platform/main.roc" }`). It must be the same file the
app names. Modules both halves can compile go in a second header beside it, `browser.roc`, which
`rocx generate` names for the browser's half instead. Without one, the browser's half doesn't
see the package, and a page that imports it is told where. `server/test/fixture` is a plugin
package, for the tests.

## How a call runs

### Coroutines on Roc's threads (D-027)

Roc runs on threads of its own, one per core unless `--roc-threads` (or `ROCX_ROC_THREADS`) says
otherwise. tokio's threads, beside them, answer HTTP and drive every socket and timer
(`host/src/coroutine.rs`).

Each call into Roc (a request and the page it renders, a stream, an actor's turn, a background
loop, the platform's start) is a stackful coroutine with a stack of its own: 8 MiB, Roc's default,
reserved rather than used, above a 256 KiB guard. Whichever Roc thread is free starts it (they take
new calls from one queue), and it stays on that thread until it ends.

When an effect waits (Postgres, a socket, another server, a sleep, an actor's answer), the call
pauses: its stack stays as it is, its thread runs other calls, and the thread resumes it when the
future it waits on is done (`hosted::wait`). So a call that waits holds no thread, and any number
can wait at once: eight requests that each wait 0.3 s on Postgres take about 0.3 s together, and
the tests answer 2,000 requests that each wait a second, on two Roc threads, in about a second.

What the host keeps per call in thread-locals (its context, Roc's list of allocations, the jump
target, the page it renders, its sockets) is taken out while the call is paused and put back when
it resumes. A call never moves to another thread, because compiled code may keep a thread-local's
address across a call.

The costs:

- Roc that computes for a long time without an effect can't pause, so other calls on its thread
  wait for it (new calls go to the other threads). A call with a time limit is cut off anyway
  (below).
- A paused call keeps its stack, but only the pages it touched cost memory: a few tens of KiB for
  most.
- Profilers and debuggers see calls on their own stacks, not threads'.
- A call that overflows its stack hits the guard and the process ends, as a thread's overflow
  would. First it says so on stderr (`rocx server: a call into Roc overflowed its stack (8 MiB):
  the process ends`, in the log's format).
- Logging is the one wait that blocks a thread instead of pausing a call: when the log's queue is
  full, the call waits for room.

### Streams

A stream of events is a loop (`Events.stream(|{ send!, sleep! }| …)`), a call of its own for as
long as it is open. `send!` writes to the response, pausing while the client reads slower than it
writes. `sleep!` pauses, waking early if the client goes, so the next `send!` answers `Err(Gone)`
and `?` ends the loop. An open stream, or a background loop, holds no thread while it waits: the
tests hold 2,000 streams open on two threads and a request still answers at once.

A channel stream (`/rocx/live`) isn't a call at all: the host holds it, and Roc runs only for a
check or a hook.

### Crashes and memory

A crash ends the call it happened in, not the server. Roc's ABI says `roc_crashed` must never
return: it may end the process, or `longjmp` out of the Roc code that called it. The host does the
second. The guard (`engine/src/guard.c`) sets a jump target around every call, and `roc_crashed`
jumps back to it. Then the request is answered 500 (with the message under `--dev`), a stream ends,
an actor's turn fails, or a job runs again later.

What the call allocated is freed (`host/src/roc.rs`). While a call runs, each allocation is linked
into the call's list.

- If the call returns, the answer's strings are copied out and freed. A stream keeps its list
  until the call that sends it; a page keeps its list while it renders (what its computations make
  goes in it too) and frees all of it at the end. A computation that fails may never give back its
  reference to the box it ran (in Roc's optimized code), so the list frees that box anyway.
- If the call crashes, everything in its list is freed.

The tests crash 200 requests at once, half after allocating 2,000 strings, and check that Roc holds
no allocations afterwards (`--debug`, `GET /__rocx/allocations`).

Calls nest (an isolated call, `Host.isolated!`; a job inside its worker), each with its own list,
jump target and context. The frames a crash skips are Roc's and a trampoline's, never the host's.
What a call holds (a transaction, sockets, rooms) is given back when it ends. An isolated call is
passed strings, which it copies, so a crash frees everything it was given; so is an actor's turn
(its kind, key, state and message), a call of its own that its actor's task starts.

An isolated call may have a time limit (a job's). The calls it runs share its deadline, and the
first effect that waits past it ends the call as a crash would (`cut_off` in
`host/src/hosted.rs`). The only host frame that skips is that effect's own, which holds nothing by
then.

### Cutting off Roc that never waits (D-057)

Roc that loops without an effect is cut off at its deadline too, in every build
(`host/src/preempt.rs`):

1. Each Roc thread keeps the deadline of the call running on it (none while it is paused).
2. A watchdog thread signals a thread whose call is past its deadline (SIGURG, with
   `pthread_kill`, to that thread alone), every few milliseconds until the call ends.
3. Each thread also has an "in Roc" flag. The guard's trampoline sets it once the jump target is
   set. Every function Roc calls in the host clears it on entry and restores it on return: its
   first line is `let _host = preempt::host();` (`roc_alloc` and its kin, every hosted function,
   the `RocHost` callbacks). `server/test/host-entries.test.mjs` fails on a function that lacks it.
4. The signal handler looks at where the thread was. With the flag set and the thread in the
   executable's own code (not a library's), it is in Roc's code, or in code that holds nothing a
   crash wouldn't. The handler makes the thread call into the host there, as `roc_crashed` would
   be called, and the call ends as a crash ends, skipping only Roc's frames.
5. Anywhere else (a hosted function, the allocator, a library, where a lock may be held) it only
   notes the deadline. The call ends at the next allocation Roc asks for (which only Roc's code
   calls), or at the next signal that finds it in Roc's code.

The tests cut off two jobs that loop forever without an effect (one on numbers alone, one making
and dropping text) within their time limit, with nothing left held, in a dev build and an optimized
one, and check that a parent process trapping SIGURG hears none.

### Background loops

At start the host asks the platform's Roc how many background loops to run
(`roc_background_count`): the plugins' loops and checks (the jobs plugin's workers, its
schedules' loop and its sweep of finished jobs, the email plugin's look at the SMTP server). Each runs as a call of its own until
the server stops; one that crashes is started again a second later (`rocx server: a background
loop crashed, and starts again in a second`). `Live.next!` in a loop answers `Gone` when the
server stops.

### Who owns a value

A value Roc makes belongs to its call until the call returns. After that the host owns it and
moves it (a stream to the call that sends it), never sharing it. Roc's reference counts are atomic
in LLVM builds anyway (`ldadd`/`ldaddal` in the app's object code), which is what lets every call
share the app's context.

## Building

`rocx build <dir>` builds an app with routes as it is deployed (`--out`, `--target`, `--opt`; the
docs' server page, "Deploying"). Under it are two steps, which a bare `app.roc` on the platform (a test's app,
say) takes by hand: `rocx self-build --host server` builds the host with cargo into
`server/platform/targets/<target>/libhost.a` (first copying the shared modules from
`web/platform`), then `roc build` links the app and the host into one executable:

```sh
bin/rocx self-build --host server [--target arm64mac|x64mac|arm64musl|x64musl]
.tools/roc-active build --opt=speed --specialize=no [--target=…] --output=out/app app.roc
```

The repository's JavaScript does the same through `test/repo.mjs` (`buildHost`, `buildApp`).

- **Toolchain:** cargo is the one on `PATH` (from Nix, say), or else `.tools/rust` from
  `just setup`. Roc is the fork `just setup` links as `.tools/roc-active`, or else `$ROC`; never
  the `roc` on `PATH`, which may lack the fork's fixes.
- **Targets:** `arm64mac` and `x64mac` link against the system. `arm64musl` and `x64musl` are
  static Linux executables, cross-compiled from macOS: Rust's musl target supplies `rcrt1.o`,
  `libc.a` and `libunwind.a`, and Zig compiles the host's C (the engine's `guard.c`, and `ring`'s C
  for TLS).
  The test app built for `arm64musl` has run in a container against `just db`'s Postgres, and CI
  builds and tests every app for it, natively, on Linux arm64 runners (D-069).
- **`--opt`:** `dev` (the default), `size` or `speed`.
- **`--specialize` (D-064):** an optimized server uses boxy lowering (`--specialize=no`; an app's wasm
  is specialized, `rocx-cli/AppWasm.roc`) unless you
  pass `--specialize=yes` (`specialize: true` to `buildApp` or packages/testing's
  `buildForTests`), or set `ROCX_SPECIALIZE=yes` for every build. Specialized, Roc inlines every
  closure of a lambda set into the function that calls through it. An app's pages all sit behind
  one such call, so that function's stack frame grows with the app: with the Roc nightly, the docs
  site's reached 12.4 MB, past the 8 MiB a render runs on (`test/compiler-bugs/huge-frame-opt-speed`).
  Boxy calls a closure through a pointer: the site's largest frame is 28 KiB, pages render as fast,
  and builds take a fraction of the time. The fork's fixes shrink a specialized site's largest
  frame a long way, but not all of it (TODO.md, `huge-frame-opt-speed`); whether specialization
  becomes the default again is D-064's to decide.

An app with routes is built to deploy with `rocx build [dir] [--out dist] [--target …]` (D-107),
which needs no Node: the browser's copy and its wasm, then the server's host when it changed and
the app on it, optimized for speed (boxy, as above; the browser's wasm for size, D-284), into `dist/server`, with what it serves in
`dist/static`. The wasm of an app with two or more pages is cut by page there (D-226):
`dist/static/rocx/app.wasm` is main (over the engine's, `engine-<16 hex digits>.wasm`, D-279), beside it `chunk-<16 hex digits>.wasm` for the code only some
pages reach, and `pages.txt`, which the server reads as it starts (deploy the folder whole: a
server started without the manifest names no chunks, and its pages can't run). `--opt speed|size|dev` (D-111) builds both programs at that level instead; `rocx dev` builds both at `dev` unless its `--opt`
says another. `rocx build --image` (D-099) writes the release as a container image itself, with no
Dockerfile and no Docker (`<name>.tar`, for `docker load -i`), and `--static` (D-073) every page as
files.

A release's host has only the database engine the app's program names (D-104): SQLite is in every
host, and Postgres and Turso are cargo features of `host/` (`postgres`, `turso`), on by default for
`rocx dev`, the tests and `rocx check --sql`. `Hosts.engines_of` reads the engine from the app's
`main.roc` (SQLite when it names none, D-105), and each set of engines is built in a target
directory of its own (`host/target/engines-<name>`). A server started with an engine it wasn't
built with stops, saying what to write in the program. Those hosts, which only a release links, are
optimized at link time (D-222: `lto = "fat"`, one codegen unit; a release's server is a quarter
smaller for it), and the platform's own host, built again after each edit, isn't. A musl release's
server loses its debug info (`llvm-strip --strip-debug`) and keeps its symbols, for a backtrace's
names.

`just glue` regenerates `host/src/roc_platform_abi.rs` after a change to `platform/main.roc`'s
header (with the other platforms' glue).

## Running

```
<app> --port 8080 --host 127.0.0.1        where to listen (PORT)
      --static DIR, --file /PATH=FILE     files served as they are
      --context-file FILE                 what the app's init! is given, once, as it starts
      --env-file FILE                     settings for the environment, read as it starts (none without it: a .env here isn't read unless named); the environment wins, but for an empty variable
      --database-url URL                  the database (DATABASE_URL): postgres://…, or sqlite:<path> (turso:<path>) for a SQLite (Turso) app's file elsewhere
      --actor-idle-ms 900000              an actor idle this long is let go (0: never; kept in the database)
      --actor-mailbox 1000                the messages an actor's mailbox holds (each of its two lanes): past it, a tell waits for room
      --kv-max-mb 64                      the key-value store's limit (KV_MAX_MB): the least recently used goes past it
      --images-dir data/images            where enhanced:src's copies of photos are kept (D-125)
      --images-max-mb 1024                the most they take: the least recently used go past it (and any unused for 30 days)
      --images-wait                       a page waits for its photos' copies (a static build's server)
      --max-body 16MiB                    the most a request's body may be (MAX_BODY): bytes, or KiB, MiB, GiB; 413 beyond
      --public-url https://app.example    where the app is, for links it sends (PUBLIC_URL; else where it listens)
      --tls-cert FILE --tls-key FILE      HTTPS, with this certificate (its chain) and key, PEM files; plain HTTP on the
                                          same port is answered only for this machine, and a browser's sent to https://
      --dev                               reload pages on restart, show crashes, plugins' dev pages (/__rocx/mail)
      --debug                             GET /__rocx/allocations and /__rocx/plugin-files, and plugins' debug paths
      --test                              the app's tests at /__rocx/test, for `rocx test` (never in a deploy)
      --live-beat-ms 15000                how often a channel stream beats, and its checks run again
      --roc-threads N                     the threads Roc runs on (ROCX_ROC_THREADS; one a core)
      --describe-sql FILE                 answer no HTTP: describe each statement FILE lists (a JSON array of SQL) on a scratch
                                          database the program's migrations are applied to, print what the database says, exit
      --sql-database URL                  for --describe-sql, a database it may migrate, in place of a scratch one (ROCX_SQL_DATABASE)
      --precompile IN.wasm OUT.cwasm      serve nothing: compile a module for Wasm.respond! (a host with the wasm feature), write it, exit
```

This is the host's own `--help` (`USAGE` in `http.rs`). Some details:

- **`--dev`** also makes `Env.dev!` true, adds `x-rocx-flash` to a flash's 303, and sends
  `cache-control: no-store` on answers that set none.
- **`--debug`** also adds `x-rocx-flash`. A plugin's early path names its method (a
  `Server.Method`: `Get` answers HEAD too, D-256) and the flags it answers under (`--dev`,
  `--debug`, `--test`, or several: the jobs plugin's `POST /__rocx/jobs/wake` answers under either
  of the first two).
- **`--test`** (D-218) makes `Env.test!` true and lets the app's tests answer: `GET /__rocx/test`
  lists them and `POST /__rocx/test/<n>` runs one (`Test`, below). The server warns as it starts
  with it. `rocx test` passes it, with `--dev`; a deploy never does.
- **Static files.** `--static` and `--file` serve files for `GET` and `HEAD`, typed by their
  extension in either case (`text/css; charset=utf-8`, `application/pdf`, `video/mp4`, …;
  `application/octet-stream` for one the server doesn't know), with `cache-control: no-store` under
  `--dev`. A file directly under `/rocx/` whose name ends in `-`
  and 16 hex digits before its extension is one rocx build named by its content (the app's
  stylesheet, `/rocx/styles-0123456789abcdef.css`, beside `start.js`; a chunk of the wasm,
  `/rocx/chunk-0123456789abcdef.wasm`, D-226; the engine's wasm, `/rocx/engine-0123456789abcdef.wasm`,
  D-279, which a page's `<head>` asks for by that name). Another content gets another
  name, so it is answered with `cache-control: public, max-age=31536000, immutable` and the browser
  never asks again (D-040). What a page loads to start, `/rocx/start.js` (the engine's page side
  in it, D-158) and `/rocx/app.wasm`, have fixed names: as it starts, the server hashes the two
  (FNV-1a, 64 bits, their paths and bytes) into the version each page's bootstrap names start.js
  with (`/rocx/start.js?v=<16 hex digits>`), and start.js asks for the wasm with the same `?v=`. A
  request for one of them with this run's version is answered as a file named by its content is,
  kept a year; without it, or with another (a page from before a deploy), it gets today's file, not
  kept (D-148). Under `--dev` there is no version. A file of the app's own `static/` that its markup
  names is served by its content's hash too (D-281): `rocx build` writes `/theme-0123456789abcdef.css`
  beside `/theme.css`, the page asks for that one, and it is kept a year. The server knows those names
  from the list the build wrote (`/rocx/files.txt`), so a file you named `photo-0123456789abcdef.png`
  yourself isn't taken for one. A name with another hash (an open tab, a page from a cache or an
  installed app, from before a deploy) gets today's file with `cache-control: no-store`; a static host
  answers it 404. Any other file is answered with `cache-control: no-cache`: a browser, and a CDN in front, asks again before each use, so nobody gets a file from
  before a deploy (D-280). Every file but under `--dev` has an `ETag` (of its bytes, read once for
  the file as it is), and a request that gives it back in `If-None-Match` is answered
  `304 Not Modified` with no body: the browser's copy is still the file (D-223).
  A file with copies beside it (`app.wasm.br` and `app.wasm.gz` beside `app.wasm`: `rocx build`
  writes both for each file of `dist/static` that compresses) is answered with the copy the
  request's `Accept-Encoding` takes best (below), `content-encoding: br` or `gzip`, or with the file
  when it takes neither, and with `vary: accept-encoding` either way; each copy has an `ETag` of its
  own. A file is never compressed as it is sent: a copy is sent only after checking, once, that it
  is a copy of the file as it is now (the CRC-32 and length gzip ends with; brotli's
  decompressed), and one left from before an edit in place is passed over. Not under `--dev`
  (D-225, D-229).
  A `GET` with a `Range` is answered with that part (206), under `--dev` too: a player seeks in a film
  before all of it is there, and a download goes on where it stopped (D-285). It is a part of what
  would be sent whole, the file or its copy. A range that starts past the end is a 416; several ranges, or one
  that can't be read, get the whole; so does one whose `If-Range` names another `ETag` than the
  file's now. A file is read as it is sent, 256 KiB at a time, never whole into memory.
- **What nobody keeps** (D-280). An error (4xx, 5xx) and a redirect that isn't for good (302, 303,
  307) are sent with `cache-control: no-store` unless they say something themselves. A CDN keeps
  such answers by rules of its own, by the address's extension: without it, a 404 for a file asked
  for during a deploy is answered for as long as the CDN likes.
- **Compression** (D-245). A page or a JSON answer of 1 KiB or more is compressed as it is sent,
  for a request that takes it: brotli at quality 5 (the docs site's 39.6 KB front page in about
  0.2 ms, to 7.1 KB), else gzip at level 6 (7.5 KB); up to 16 KiB on the thread that answers, above
  on tokio's blocking pool. Below 1 KiB an answer and its headers fit in one TCP segment either way.
  It says `vary: accept-encoding` whether it went compressed or not. Any text type compresses
  (`text/*` but `text/event-stream`), JSON, JavaScript, XML (and every `+json` and `+xml` type),
  SVG, wasm, TTF and OTF; a body of another type, or none, goes as it is. So do an answer with a
  `Content-Encoding` of its own, a part (206, `Content-Range`) or one that says it takes ranges
  (`Accept-Ranges`), a 204 or 304, a stream of events, a forwarded answer and a stored object. A
  plugin's file is compressed once, as the server starts (Plugins, "Files and scripts"). Under
  `--dev` all of it is as in a deploy: a page gets the reload script, then is compressed.
  `Accept-Encoding` is read as RFC 9110 has it: the coding it weighs highest above zero (its own
  `q`, else `*`'s), brotli between equals; the body as it is when the request weighs `identity`
  (or `*`) higher, or takes neither coding (`gzip;q=0, br;q=0`). Browsers take brotli over HTTPS
  and from `localhost`; Node's `fetch` over HTTP, a browser over plain HTTP to another host and
  the phones' dev client take gzip.
  - **Secrets (BREACH).** A page that has a secret (a token, an address) and repeats what the
    request says (a search) gives the secret away by its compressed length, to a site that sends
    the browser guesses (hundreds or thousands) and watches how long the answers are. So a request
    another site sent (`sec-fetch-site: cross-site`, which every browser in use sends) is answered
    as it is, but a person's click on its link that opens the page (`sec-fetch-mode: navigate`,
    `sec-fetch-dest: document`, `sec-fetch-user: ?1`): a visitor's first page from a search engine
    or an email is compressed, and a site gets a few guesses for each click. The site's own
    requests, and a page a person types in or opens from a bookmark, are compressed. Not covered:
    a browser too old to say; the navigations another site's page makes in the seconds after a
    click (it may open the page again and again in a window it opened before); guesses from
    another subdomain of the site (`same-site`); and a page's script that sends on, in its own
    request, what a link from another site put in the address. To send any answer as it is, give
    it `cache-control: no-transform` (with whatever else it says: `private, no-transform`), or
    make the secret new on each answer.
  - **ETags.** The compressed bytes get a tag of their own, the app's with the coding's name after
    it (`"v1"` as `"v1-br"` or `"v1-gz"`, `W/"v1"` as `W/"v1-br"`), and the app needn't know it:
    in a request's `If-None-Match` and `If-Match` the server adds the app's tag after each such tag
    (`"v1-br"` as `"v1-br", "v1"`). Either header is met by any tag it lists, so the app compares
    the tags it made, weakly or strongly, and its own tag that ends in `-br` is met as it was. In
    `If-None-Match` the server adds it only for a coding the request still takes, so a browser that
    holds a copy it can no longer use gets a 200. A 304 goes with the tag of the copy the browser
    holds, and with `vary: accept-encoding` unless its headers say its 200 couldn't have been
    compressed (`no-transform`, a coding of its own, a type that doesn't compress). A HEAD gets the
    headers its GET would (a page, which a HEAD doesn't render, as one of 1 KiB or more). The one
    limit: an app that tags two versions `"x"` and `"x-br"` (or `"x-gz"`) meets a request for one
    with the other.
- **`--max-body`** (D-056): 16 MiB unless it, or `MAX_BODY`, says otherwise: a number of bytes, or
  of KiB, MiB or GiB (`64MiB`). 0 or anything unreadable stops the server. The host reads a body
  whole before Roc runs, so this is the most any request holds in memory. A body past it is a 413,
  answered once what the client still sends is read and dropped (for up to five seconds and 64 MiB),
  so the client reads it rather than a connection reset under its upload.
- **Proxies.** Requests to other servers go through `HTTPS_PROXY` and `HTTP_PROXY` when they are
  set, except to a host `NO_PROXY` names (`Http`, above).
- **`ROCX_LOG`** chooses the log's format (`pretty` or `json`), and its
  lowest level (`debug`, `info`, the default, `warn` or `error`), a comma between (`json,debug`).
- **The public URL** (`Env.public_url!`) is `--public-url` or `PUBLIC_URL` (an `http://` or
  `https://` URL, its trailing `/` dropped; anything else stops the server), for an app behind a
  proxy. Without either, it is where the server listens (`http://127.0.0.1:8080`, or the port the
  system gave `--port 0`; an all-interfaces address becomes loopback; `https://` with `--tls-cert`). It is never taken from a
  request's `Host`, which whoever asks controls.
- **HTTPS** (D-241): `--tls-cert` and `--tls-key` name PEM files, the certificate's chain and its
  key (as mkcert, certbot or openssl write them), read once as the server starts; either without the
  other, or a file it can't read, stops it. The server then speaks HTTPS (HTTP/1.1, as it always
  does), and plain HTTP on the same port too, told apart by the first byte a client sends. Plain
  HTTP is answered only for this machine's own requests, which come without
  `Upgrade-Insecure-Requests` (`rocx dev`'s word to the pages, enhanced:src's reads of the app's
  routes, a test's). A browser asks for HTTPS with that header on every page it opens, and is sent
  to the same address under `https://` with a 307, as is anything from another machine; a 307, so no
  browser keeps it for a later run without TLS. Without `--public-url`, the public URL is then
  `https://127.0.0.1:<port>`, so cookies are `Secure`. `rocx dev --https` passes these flags, with
  a certificate mkcert made. A deploy behind a proxy that holds the certificate needs neither.
- **Exit codes:** 2 for a flag the host can't read (or `--help`) and for an `--env-file` it can't
  read (a line that isn't a setting, a file that isn't there), 1 for a server that can't start
  (a port in use, a migration that fails, a plugin problem, no database while the app or a plugin
  has tables, `init!`'s `Err`).

## Tests

`just test-server` runs this platform's tests, then every package's that git tracks
(`packages/<name>/test/*.test.mjs` and `packages/<name>/example/test/*.test.mjs`: packages/testing's,
posthog's, slack's and headless's, and the flags, push, auth, consent, oauth, stripe, ai, video and
websocket examples', each against an app it builds), each package example's `rocx test` (its
`expect`s, its tests in Roc and its stories), and `rocx new`'s template's (`templates/test`). A `.env`
here reaches none of their servers, which aren't given one. The packages' and the template's
servers don't inherit `DATABASE_URL` either: packages/testing's `startServer` gives each the
database its test names, so a SQLite app's tests pass with it set. Run one file with `node --test
server/test/server.test.mjs`. They skip what they can't run:

- without Roc or Rust (`just setup`), everything;
- without `DATABASE_URL` (`just db`), what needs Postgres;
- without `STORAGE_URL` (an S3 bucket the tests may write to: rustfs or MinIO in Docker, with a
  bucket made), packages/file-storage on S3; the `file:` and `memory:` tests always run;
- without `ROCX_TEST_INTERNET=1`, the request over the internet;
- where GitHub can't be reached, roc-pg's example, unless Roc has roc-pg from an earlier build.

`ROCX_TEST_OPT=speed` builds the test apps optimized (boxy, as an app ships; with
`ROCX_SPECIALIZE=yes`, specialized).

**`server/test/server.test.mjs`** builds `server/test/app` (and the smaller apps beside it) and asks
it over HTTP. It covers calls and memory (crashes and overflows answered as 500s with nothing held,
thousands of calls that wait on two Roc threads, a stop in the middle of a request, and no
allocation left at the end but the background loops'); bodies as bytes and `--max-body`;
`Forward`; pages of components; endpoint reads while a page renders; forms and the flash; the
database on Postgres; plugins (the fixture package in `server/test/fixture`); jobs and cron; email;
`Tcp`, `Http`, `Env`, crypto and randomness; the log; live topics and channels; `Kv`; actors;
storage (on memory, a directory, and S3); and the docs' samples (`server/test/app/Samples.roc`,
which the site's platform pages show, run as the pages say). Each test's name says what it checks.

**`server/test/context.test.mjs`** builds `server/test/context`: the app's context made once,
shared by every request (many at once, and across a pause), whole after a crash, read by a stream
after its request ended, given to a job, an actor's turn and a plugin's call, loop, start and check;
an actor `init!` asks refused; and `init!`'s `Err` stopping the server.

**`server/test/sqlite.test.mjs`** builds `server/test/sqlite`, an app on SQLite, and needs no
database server: its file where the program or `--database-url` says, a Postgres URL refused, typed
parameters and rows, transactions and a failing script, 40 read-then-write transactions at once
that each see the one before, a read beside a held write, notifications on commit only, the
platform's and a plugin's tables made once, actors' state and timers across a restart, a plugin
that needs Postgres refused, jobs (in a transaction, retried, keyed, cut off at their time limit
with the statement interrupted and the transaction rolled back), cron, the jobs console's data,
packages/admin, and transactions inside transactions (`nested-checks.mjs`: on Turso in WAL mode
too, and a level that loses to another's write on Turso's MVCC).

**`server/test/envfile.test.mjs`** builds `server/test/envfile`, an app that answers
`GET /env/<NAME>`, and starts it in directories of its own (D-088, D-098): `--env-file`'s file read
into its environment, the environment's own value winning, no file without the flag (a `.env` where
it starts neither, `ROCX_ENV_FILE` neither), the log's line naming what was set and kept in the
log's format, a bad line or a missing named file stopping the server.

**`server/test/cmd.test.mjs`** builds `server/test/cmd`, an app that runs one case of `Cmd` or `File` a
path (D-185). **`server/test/wasm.test.mjs`** builds `server/test/wasm`, which hands every request to a
small module it builds too (`Wasm`, D-184).

**`server/test/host-entries.test.mjs`** builds nothing: it reads the host's sources and checks that
every function Roc can call (the glue's runtime and hosted symbols, every exported function, the
`RocHost` callbacks) begins with `let _host = preempt::host();` (D-057), and every hosted function
of the engine's (`engine/src/hosted.rs`, the server's symbols for web/platform's part of `Host.roc`)
with `let _host = roc::entered();`, which sets the same flag through the server's hooks. It also
checks that `platform/Host.roc` declares each of web/platform's `Host.roc` hosted functions with
the same type: its signals section is a copy, and the engine defines them once for both.

**The host's own Rust tests** (`#[test]`s in `host/src`) run with `cargo test` in `host/`, which
`just test-engine` runs, with the CLI host's (`cli/host`): a socket's read given up on losing no
bytes, plain and over TLS (`tcp.rs`), the proxy a request takes (`proxy.rs`), the log's settings
(`logging.rs`), `Kv` (`kv.rs`), `.env`'s parser (`dotenv.rs`), photos' copies (`images.rs`),
compression (`compression.rs`), password hashes (`hosted.rs`), traces (`trace.rs`), which `Wasm`
instances and modules are let go of (`wasm.rs`), and how static files are named, tagged and kept, with
the version in the scripts' URLs (`http.rs`, D-148). The library's `main` is left out of a test build, and the test
executable keeps nothing that calls into an app, so it links without one.

Elsewhere: `site/test/site.test.mjs` runs the docs site on this platform, in Chromium and Gecko, and compares
its pages with the site's browser half rendering them in Node (the same engine, in wasm); `test/check-sql.test.mjs` covers
`rocx check --sql`, `test/images.test.mjs` photos' copies (D-125), `test/image.test.mjs` the
container image (D-099, D-104), and `test/dev.test.mjs` `rocx dev` naming its `.env` (D-098).

## Not yet

- `rocx check --sql` (D-058) checks only SQL written as a string literal at the call: SQL put
  together (`${…}`) or passed in a variable isn't checked (counted as calls not checked), nor a row
  whose type rocx can't read from an annotation or name in its check app (counted as rows not
  read); `--verbose` lists each. A column from the outer side of a `left
  join` is taken as its table's `not null` says, and SQLite doesn't type an expression, so neither
  is checked for nulls (sqlx reads the statement's plan for these).
- Actors' timers survive a restart, but are all set again at start, each a task in memory: an app
  with millions of far-off timers would want them read a window at a time.
- `Http`: HTTP/1.1 only (no HTTP/2), no SOCKS proxy, and a request's own body is sent whole (an
  answer's may come in chunks: `fetch_chunks!`).
- `Forward`: an upstream's body only, not the other way. An upload is still read whole (16 MiB at
  most unless `--max-body` says more) rather than streamed to S3 as it comes.
- `enhanced:src` (D-125) copies a photo's pixels as if they were sRGB: one in another colour space
  (a phone's Display P3, with its ICC profile) comes out slightly paler. No AVIF, no HEIC (an
  iPhone's own format), and no photos of other sites (a list of allowed hosts would let them in).
- Compression (D-245) is brotli's and gzip's, not zstd's (its encoder for Rust is C's libzstd). A
  stream of events, a forwarded answer and a stored object go as they are.
- A stack overflow in Roc still ends the process.
- `Db`: a Postgres `numeric` column isn't read yet (a `Dec` is written to one exactly, and read
  back with `::float8`, the nearest double); exactly, it would need JSON numbers of any precision in
  the host. A unique constraint's violation is a `DbErr` like any other, its text
  `23505: duplicate key…` on Postgres and `ConstraintViolation: UNIQUE constraint failed: …` on
  SQLite: a statement that would rather not fail says so in its SQL (`on conflict do nothing`, or
  `where not exists (…)`), and reads its count.
- Traces (D-199): the platform's own effects (a query, a request to another server, a command) open
  no spans, an outgoing request doesn't send its `traceparent`, and a trace isn't sampled: every
  span is kept for every subscriber, the newest 4,096.
- The engine's server mode (D-158) is tested through the pages it writes (site/test, test/e2e, the
  server's tests) and its writer's own cargo tests, not on its own. Reading the code found a few
  cases where it does otherwise than signals.rs did, none met by the site or the examples: a list
  whose entries repeat a key renders that row once; a selector whose computation fails fails its
  `<Errored>` at once; a read of a memo already gone says so in other words; a missing row's index
  is 0.
- A release's server links the whole engine, navigation and channels included, which it never runs:
  832 KB more than before D-158 as it landed (examples/hello's release server: 9.46 MB against 8.61;
  on 2026-12-28 it is 8.8 on a Mac).
- The server speaks HTTP/1.1 only, HTTPS's too (`--tls-cert`, D-241): no HTTP/2.
- `x64musl` hosts are built for a release, whose smoke test runs one in Alpine on x86_64, and
  `x64mac` is configured; neither has run here, D-057's x86_64 interrupt paths included.
- `roc test` on a module with no `expect` (`Migrations.roc`) never ends.
- D-057's interrupt tells Roc's code by a flag that every function Roc calls clears. Roc's code in a
  section of its own from the fork's LLVM backend, with start and end symbols the host reads, would
  tell it by address, the cleaner answer, but that is a compiler change, and a PR the maintainer
  opens.
