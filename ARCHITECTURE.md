# How Roc Solid works

This is the map: the pieces of Roc Solid, how a request and a page go through them, what the build
makes, where to look in the tree, and which decisions are the current word on each part. It is for
a newcomer or a coding agent about to change Roc Solid itself. For how to *use* it, start with
`README.md` and the docs site; for how each piece works inside, follow the pointers here.

`DECISIONS.md` is history: D-001 onward, in the order things were decided, and later entries
change earlier ones; each entry's Status line says whether it still holds. "Which decisions hold",
at the end, is the index of those that do. Where any document disagrees with the code, the code is
right.

## The pieces

```
  an app: routes/, components (.rocx), modules (.roc), main.roc, migrations/, static/
     │  rocx generate | dev | check | build        (rocx-cli/*.roc, on the CLI platform, cli/)
     ▼
  each .rocx as a .roc beside it, line for line; Generated/ (Routes, Paths, Api, Handlers,
  App, Root, Styles); the browser's copy (main.roc, static/rocx/start.js, the stylesheet; with
  two or more pages, paged.roc and Generated/Paged, D-226)
     │                               │                               │
     │ roc build, native             │ roc build, wasm32: app.wasm, the app's Roc alone (D-279)
     ▼                               ▼                               ▼
  the server                      a page                          a phone app
  the app + server/platform       app.wasm over engine.wasm       app.wasm over native/module, run by
  + server/host (Rust: HTTP,      (web/host: rocx-engine for      rocx-engine + native/core
  databases, live) + rocx-engine  wasm32, + web/memory)           + a shell (Android, iOS), native
  in its server mode                 ▲  run by start.js              ▲
     │                               │  (web/engine.js,              │
     │                               │  web/start.js)                │
     └───────────────────────────────┴───────────────────────────────┘
                HTTP: pages as HTML, endpoints as JSON, /rocx/live streams
```

**rocx, the command** (`rocx-cli/`, built into `bin/rocx`). Written in Roc on a small platform of
its own, `cli/` (files, commands, a watched tree, a local GET, a WebSocket; its host is Rust,
`cli/host`). `main.roc` reads the command; `Build.roc` writes an app's generated code;
`Transpile.roc` is the `.rocx` transpiler; `Routes.roc` turns `routes/` into modules; `Dev.roc`
is `rocx dev` and `rocx check` (`CheckSql.roc` its `--sql`, `Fix.roc` its `--fix`, which makes
`Retired.roc`'s rewrites); `Problem.roc` is what each of rocx's checks finds in an app's files (the
file, where in it when known, and why) and the one place it is written out as text, which `rocx
check`, `rocx dev` and an editor's task read alike; `Lsp.roc` (`rocx lsp`) shows an open .rocx
file's at its place, and what keeps the app's files from lowering named at the file's top (D-255);
`Release.roc`, `Static.roc` and
`Image.roc` are `rocx build`'s three outputs; `Hosts.roc` builds the hosts and finds the compiler;
`Notes.roc` makes a release's notes from what changed since the release before (`rocx
release-notes`, which the release workflow runs), and the docs site's stamp of the version it
describes (D-187).
In a clone, `rocx self-build` rebuilds `bin/rocx` when its Roc changed, and builds each host for
the Justfile, the release and the JavaScript (`--host server|web|cli`; `test/repo.mjs` runs it for the JavaScript):
`Hosts.roc` is the one implementation of those builds. An app made by `rocx new`
names its version of rocx through `.rocx/`, a link (to an installed version, or a clone), never by
a path written into its files.

**`.rocx` files and the transpiler** (`rocx-cli/Transpile.roc`). A `.rocx` file is Roc in which
markup may stand wherever an expression can. rocx writes it as plain Roc that calls the platform's
`Html`, keeping each line on its line, so the compiler's errors point into the `.rocx` file
(`rocx check` points each report at its `.rocx` line: `Remap.roc`). A hole `{…}` is one
computation; an `if` or `match` in a hole is control flow, and `.map` in a hole makes a list's
rows. A component's `<style>` is scoped (`Styles.roc`), and every one goes into one stylesheet,
`Generated/Styles.roc`.

**Routes from files** (`rocx-cli/Routes.roc`). Under `routes/`: `+page.rocx` (a page),
`+layout.rocx` (wraps the pages below it), `+error.rocx`, `+server.roc` (the endpoints at that
path), `+middleware.roc` (runs around everything in its folder and below), and `(group)/` folders
that add nothing to the path. A path is a page or an endpoint: a page's endpoints live under `api/`
at its path. rocx writes, in the app's `Generated/`: each route file as a module; `Routes.roc`, the
router; `Paths.roc`, a function per page's path; `Api.roc`, the app's contract (each endpoint's
method, URL and types, the same in both programs, named by its method and path with a leading
`api/` left out: `Api.get_tasks_id`, D-215); `Handlers.roc`, each endpoint bound to its
handler (the server's alone); `Root.roc`, the page in its layouts (both programs); `App.roc`, the
server's program. A `+mount.roc` puts a package's route tree at its folder's path (D-167): the tree
(`packages/<pkg>/<Module>/routes/`) gets the same modules under `Generated/<Tree>/` (`AdminJobs`, from
the mount's path), its own stylesheet, and `Mount.roc` with what the app gave it; the app's
`Routes.roc` hands every path under the mount to the tree's, behind the app's folders' middleware,
and the app's `Root.roc` renders the tree's `Root` for its paths, with the tree's own route table,
so a link across the boundary loads the other's document. The docs site's routing page
(`site/routes/routing/+page.rocx`) says it all with examples.

**Endpoints** (`web/platform/Endpoint.roc`). An endpoint is a typed value: `Api.x(params).read!()`
reads it, `.send!(arg)` sends it, `.listen!` and `.subscribe!` follow it. A handler answers with
`Try(value, Endpoint.Refusal)`; its body is read and checked by the types or rules its route file
names. Pages read their data through endpoints, so a page's render, the browser and any other
client meet the same handler behind the same middleware.

**The server platform** (`server/`, `server/README.md`). Its Roc modules (`server/platform`) and a
Rust host (`server/host`): tokio and hyper for HTTP; Postgres, or SQLite in the process on SQLite's
engine or Turso's (`db/`); `Kv`, values in memory (`kv.rs`); channels (`channels.rs`, on
`live.rs`'s topics); actors (`actors.rs`); background loops and intervals (`timers.rs`); images and
blobs. Each call into Roc runs as a coroutine on one of a few Roc threads (one a core,
or `--roc-threads`): it pauses while an effect waits, so it holds no thread (`coroutine.rs`), and a
crash ends only that call. An app gives the platform a record, `program`, which
`Generated/App.roc`'s `App.program` makes from the app's `main.roc`: `init!` (the app's context,
made once), `respond!`, the database, migrations, actors, the log's format, plugins and routes.

**The browser platform** (`web/`, `web/README.md`). The modules components are written with
(`Html`, `Solid`, `Router`, `Endpoint`, `Browser`…), most of them shared: each build
copies them into `server/platform` (`Hosts.roc`'s `shared_modules`; git ignores the copies), so
edit them in `web/platform`. An app's page is two wasm modules (D-279): the
engine's, `web/host`, which is rocx-engine built for wasm32 with no std, its memory `web/memory`
(rocx-memory); and `app.wasm`, the app's Roc alone, which runs over it, in its memory and table, each
calling the other directly. On the page,
`web/engine.js` applies the engine's changes to the DOM, hydrates the server's HTML and does what
only a browser can (requests, streams, timers, history, focus); `web/start.js` loads the two.
rocx's build puts both scripts in one file, `/rocx/start.js`. Where the app has two or more pages, `rocx
build` serves the app's module cut by page (D-226, "The build and what it makes" below): `app.wasm`
with what every page uses, and chunks with the code only some pages reach.

**rocx-engine** (`engine/`, D-158). One engine runs an app's components everywhere: in the
browser, on the phones, and in the server's render. It keeps the signals, memos, effects and
boundaries, and a document of its own (`dom.rs`), built from the JSON that `Html.serialize!`
writes (`json.rs`), with navigation (`nav.rs`), live updates (`live.rs`), forms, actions and the
optimistic writes and stores' guesses their transitions hold (`engine/src/engine/submissions.rs`).
Each hosted function that web/platform's `Host.roc` declares is
written once, in `engine/src/hosted.rs`; the server gives its own for what only it has (the
request, its status, a read while rendering: `server/host`). What
the engine can't do itself it asks of its front end's `Platform` (`engine/src/platform.rs`: a
request, a stream, a timer, the clock, a log line, focus and scroll, `Browser.call!` and
`Browser.ask!`); an answer comes back later as a call into the engine (the clock's and
`Browser.ask!`'s at once). Each target has one:

| Target | Its `Platform` | Where the engine's document goes |
|---|---|---|
| The browser | `Page`, `web/host/src/lib.rs`, with `web/engine.js` | ops, applied to the DOM by engine.js |
| A phone | `Phone`, `native/core/src/lib.rs` | projected onto native views (`native/core/src/native.rs`) |
| The server's render | `Server`, `server/host/src/render.rs` | written as HTML (`engine/src/server.rs`, its server mode) |

The engine's optional parts are cargo features (`nav`, `live`, `motion`, `drag`, `point`,
`frames`, `forms`, `files`, `templates`, and web/host's `lazy`): a release's engine is built with
only those the app's code uses, and linked with only the functions its wasm calls, and start.js keeps only the page code they reach
(`rocx-cli/Static.roc`, `Shake.roc`).

**Phones** (`native/`, an experiment; `native/README.md`). The app's browser program,
built as a WebAssembly module of its Roc alone (D-267: linked with `native/module`, not `web/host`), is
run in an interpreter by a native host that is the same for every app: rocx-engine and rocx-native
(`native/core`: `machine.rs`, which runs the module, CSS, layout by Taffy, motion, SVG, HTTP with
cookies, the phone's `Platform`), under a shell: Android's (`native/android`, Rust and Kotlin) or iOS's
(`native/ios`, Rust and objc2, the simulator). `native/bridge` writes the calls between the two from
`engine/src/hosted.rs`. `native/mac` runs an app as a phone would, without drawing, for tests. Phone work never
changes what a browser gets.

**Packages and plugins** (`packages/`). A package is Roc modules with a `main.roc`; one that needs
the server names the server platform there and lists what the browser may import in a
`browser.roc` beside it. An app names packages in its header; nothing is copied in by hand
(`test/no-copies.test.mjs`), but a package's `components/*.rocx` the app uses are built into
`Generated/<package>/`. A **plugin** is what a package adds to an app's program
(`plugins: [Email.plugin(…)]`): tables, loops, settings it needs, files and page scripts,
development paths under `/__rocx/`. A plugin adds no routes: a package exports `*_route!` handlers,
and the app's own route files call them, so every URL is a route file behind its folder's
middleware; a package with pages of its own ships a route tree, which the app's `+mount.roc` puts
at a path (D-167, D-168: packages/admin's jobs console and tables admin). Something goes into a platform only if it needs the host or the transpiler.

## A request on the server

```
TCP ─► server/host/src/http.rs, answer()
        ├─ under --dev: /__reload and the dev log
        ├─ a plugin's files and page scripts (D-050)
        ├─ /rocx/live, /rocx/live/send ──────────► channels.rs (one event stream per tab)
        ├─ GET: /rocx/images/, then --static files (start.js, app.wasm and its chunks among them)
        └─ anything else: from_roc() ─► a coroutine on a Roc thread ─► the platform's respond
             server/platform/main.roc, respond_for_host!
               ├─ /__rocx/… a plugin's early paths (under --dev or --debug)
               └─ program.respond!  (Generated/App.roc)
                    ├─ another site's write refused (unless cross_site: Allowed)
                    ├─ routes/+middleware.roc
                    └─ Generated/Routes.roc: the path matched, its params read as their types
                         ├─ each +middleware.roc above it, outermost first (they may answer,
                         │  or add to the context the handlers get)
                         ├─ an endpoint: its handler (Handlers.x(params)) ─► JSON, a refusal,
                         │  its events, or an answer of its own (D-106)
                         └─ a page (a browser's GET): Page(Root.view!)
        ◄── a Page answer, rendered in the same call: render.rs ─► the engine's server mode ─► HTML
        ◄── a page or JSON of 1 KiB or more, brotli or gzip as the request takes: compression.rs
```

The router answers a method the path doesn't have with a 405 (unless its `+server.roc` has a
`respond!` of its own for the rest), and a path nothing answers with a 404: the error page for a
browser, plain text for anything else. A page's render runs each hole once, tracks nothing and runs
no effect. A read (`Endpoint.read!`) while it renders is answered in-process: the engine asks the
server's `Platform::read`, which calls `respond` again with the page's cookies, so the endpoint's
middleware runs as for any client. Before `</body>` the HTML gets the flash the page read
(`<script class="rocx-flash">`), the answers its reads got (`<script class="rocx-answers">`), the
plugins' scripts, and `<script type="module" data-rocx src="/rocx/start.js?v=…">`, which names the
build and, in an app with two or more pages, the page's number and the chunks of the wasm it loads
(`data-build`, `data-page`, `data-chunks`: D-226). A redirect a read meets, or a `<Navigate>`,
makes the whole page that redirect. A page or a JSON answer of 1 KiB or more is then compressed
for a client that takes it, unless another site sent the request and no one clicked (D-245), as
plugins' files are once as the server starts and a release's files by `rocx build` (D-225,
D-229); a stream never is. A request that asks whether its path is a page (`x-rocx-page: ask`, a
browser about to navigate in place) is answered 204 with `x-rocx-page: none` where it is none (a
file, an endpoint, one of the host's own paths), before anything of it runs.

The call that answers is a trace's span (D-199), `http.request`, opened as it starts (continuing a
`traceparent` header's trace) and closed once the answer is made, named by the route the generated
program sets. Spans a package or the app opens (`Trace.span!`) nest in it, a call run inside it
(`Plugin.isolated!`, a job's run) inherits it, and the finished ones go to each exporter that
subscribed (`Trace.take!`): `server/host/src/trace.rs`, in the call's context.

## A page's life in the browser

1. **Load.** `start.js` fetches `app.wasm` with its own `?v=` (both kept a year by the browser) and the
   engine's wasm, `engine-<hash>.wasm`, named by its bytes, which a deploy of the app leaves as it was
   (D-279), and calls `Engine.load`, which instantiates the engine, makes the room in its memory and
   table that the app's wasm says it needs, and instantiates the app over them; then `hydrateDocument`. Where the wasm is split by page (D-226), the
   document's bootstrap names the page's number and its chunks (`data-page`, `data-chunks`):
   start.js fetches them with `app.wasm`, and each is instantiated over main's memory and table
   before the page hydrates. Every document of such an app has `data-chunks`, empty for a path no
   page has (D-253): it is how start.js knows to give the engine a loader for the next pages. A
   chunk that can't be fetched leaves the page as the server rendered it, and says so
   (`rocx:error`).
2. **Mount.** engine.js reads the answers and the flash out of the page and calls the engine's
   `rocx_start`. The engine runs the browser's `main!` (`Root.view!`) and builds its document; each
   read finds its answer in what the server sent, so nothing is asked for again.
3. **Hydrate.** The engine's first render isn't applied: engine.js walks the engine's document
   beside the server's DOM and claims each node for the engine's id (`rocx_describe`). A mismatch
   renders the children of the element it is in again, with a warning that names the node (or
   throws, when strict); an extension's elements are passed over. The effects the render made run
   once it is done.
4. **Use.** An event goes in (`rocx_event`); its handler runs; the signals it wrote mark what read
   them; a flush runs those computations, and the engine sends one batch of ops (`js_apply`), which
   engine.js applies. A read whose answer isn't in yet ends its computation early: the nearest
   `<Loading>` shows its fallback, and the computation runs again when engine.js brings the answer.
5. **Forms and actions.** A form to an endpoint is sent with `fetch` (the engine's `forms`
   feature; without it, the browser sends it); one nothing on the page reads is answered as a plain
   form, in place. A page's action (`use_action!`, `Action`) sends and
   says how it went.
6. **Navigate.** A click on a link to one of the app's pages, `navigate!`, back and forward fetch
   the new page's document (`x-rocx-navigate: 1`, so its middleware runs on the server) and read
   only its answers and flash, not its HTML. The levels (layouts, page) whose file and params stay
   the same are kept, with their state; a change of the query alone is made in place. (A release of
   an app with one page that never navigates is built without this, the engine's `nav` feature.)
   The browser of an app with two or more pages has no table of them (D-226): its request asks
   (`x-rocx-page: ask`), and what isn't a page answers 204 with `x-rocx-page: none` before any of
   it runs, so the browser loads it as a link does. A page's document names its number and its
   chunks, which are fetched and instantiated before the engine is given the document; one that
   can't be fetched makes the browser load the page.
7. **Live.** `listen!` follows an endpoint's events; channels (`subscribe!`, `say!`) share one
   server-sent-events stream a tab, `GET /rocx/live`, and say things with `POST /rocx/live/send`.
   A dropped stream comes back after a wait that doubles.

On a phone the same engine runs the same `main!`, but nothing is hydrated: the phone draws each of
the app's pages itself, at once, its reads asking their endpoints (D-160). It asks for a page's
document only where the server has what the app hasn't: a read refused for who is asking, a form's
post, a `<NoHydration>`'s parts, a page that reads a value outside its markup.

## The build and what it makes

- **`rocx generate`**: the code alone. Each `.rocx` file's `.roc`, `Generated/`, and with
  `--client <out>` the browser's copy: `<out>/main.roc`, `<out>/static/rocx/start.js` and the
  stylesheet `styles-<hash>.css`. Without `--dev`, a file of the app's `static/` that its markup names is copied
  there by its content's hash too, and the markup, in both programs, names that copy (D-281: `Address.roc`,
  `Hashed.roc`; the list is `static/rocx/files.txt`, which the server reads). In the copy a `<NoHydration>` has no children, the names only it
  used are gone, and an import of what only the server has is warned of. An app with two or more
  pages has a second root there, `Generated/Paged.roc`, and a second program, `<out>/paged.roc`,
  which the browser's wasm is built from (D-226: the document names its page, and the browser's
  root has no table of the pages, only a list with a boxed function for each); `main.roc` is what
  a phone builds.
- **An app's wasm** (D-279, `rocx-cli/AppWasm.roc`): `roc build` writes the app's object alone, which rocx
  links itself with Zig's wasm-ld (a release carries the linker, `bin/zig`), its relocations kept, at
  places in the memory and the table above the engine's; the splitter (`split/`, a crate linked into
  rocx's host) writes it as `app.wasm`, which says how much room it needs. Every command builds it so:
  a browser's and a phone's are the same file for an app of one page.
- **The split** (D-226): `rocx build` has the splitter cut a browser's by page: `rocx/app.wasm` is main, `rocx/chunk-<hash>.wasm` the code and data only
  some pages reach, `rocx/pages.txt` which chunks each page loads (at most three; a chunk every
  page would load is main's). The splitter proves, before it writes anything, that no page can
  reach code or data it hasn't loaded. The server reads the manifest as it starts and writes a
  page's chunks on its document (`data-chunks`), and start.js has them in before the page runs.
  `rocx dev`, a one-page app and an app with nothing to move build one file. A `<Lazy>` part
  (D-254: `Html.lazy`, a box the transpiler writes, which the splitter finds by the string it
  names) is a unit of loading as a page is: its code is in chunks of its own, which a page's line
  of the manifest names after its own (`| <name>:<chunks>`). The server names on the bootstrap
  every part the page may show, with its chunks (`data-parts`; every part of the build where the
  document names no page), and adds the chunks of the parts it rendered to `data-chunks`; the
  engine asks for a part's chunks the first time it renders (`Host.part!`, `Platform::part`), and
  the part waits as a read does.
- **`rocx dev`**: on each save, the code, then both programs with Roc's dev backend
  (`build/server`, `build/client/static/rocx/app.wasm`), the server restarted with `--dev`, open
  pages reloaded, and `rocx check --sql`'s checks of the app's SQL. `--android` builds the phone's
  too.
- **`rocx check`**: the code, then `roc check` of both programs, with every report pointed at its
  `.rocx` line (with `--fix`, first the rewrites off removed APIs, D-190). It compiles nothing, so a bug only an optimized build meets shows in
  `rocx build` alone (`just examples-release`).
- **`rocx build`**: the build to deploy. `dist/server`, built `--opt=speed --specialize=no` on a
  host with the database engine the program names alone, and `dist/static`, with the app's wasm built
  `--opt=size --specialize=yes` (D-284; there is no second try: a
  build the compiler can't specialize fails, and says so), cut by page where the app has two or
  more, the engine's with the features and functions it uses, and start.js minified and shaken to match, each file that compresses
  with a brotli copy and a gzip copy beside it, which the server sends a browser that takes brotli,
  or else gzip (D-225, D-229). `--opt`
  sets both levels.
  `--image` writes a container image (no Dockerfile), `--static` every page as a file (the server
  started only to render them), `--target` another machine.
- **The hosts**, which rocx builds when their Rust changed (`rocx-cli/Hosts.roc`):
  `server/host` as `server/platform/targets/<target>/libhost.a`; `web/host` as a relocatable
  object (`web/platform/targets/wasm32/host.wasm`, by `zig wasm-ld -r`; once per feature set for a
  release), and the engine's wasm linked from it, whole (`engine.wasm` beside it, for `rocx dev` and the
  tests) or for one app's release; `native/module` as the module a phone has in place of it; `cli/host`
  for rocx itself.
- **Phones**: `rocx build --android` and `--ios` (D-265; `rocx-cli/Android.roc`, `Ios.roc`) build the
  browser's copy as a module (`app.wasm`, D-267, as a browser's is built) and
  the native host, which has in it what that runs over (`native/module`), and package the two (an APK, or with `--aab` an app bundle for Google Play, D-278; a bundle
  for the simulator); `--no-server`
  builds an app that has none. `--updates` builds an Android app that takes updates over the air (D-268),
  and `--update` writes one (`rocx-cli/Updates.roc`; the phone's half is `native/core/src/updates.rs`, which also
  finds when a newer version needs the app installed again, D-275).
  What an app is on both phones (its id, name, version, icon and server) is its `mobile.properties` (`Mobile.roc`, D-269).
  A clone builds the phones' half from `native/`; an installed version has Android's built (D-277: its own
  `native/`, which `release/hosts.sh` makes with `rocx self-build --host android` and `phone-tools`),
  and iOS needs a clone. `rocx run` (`Run.roc`) installs and opens what they made, by adb or simctl.
- **The compiler** is a fork of Roc, pinned in the Justfile and linked as `.tools/roc-active`
  (AGENTS.md, "Toolchain"; `test/compiler-bugs/`).

## Where to look

| To change | Start at |
|---|---|
| The `.rocx` syntax | `rocx-cli/Transpile.roc` (and `Flow.roc`, `Getters.roc`, `Styles.roc`; what is code and what is a string or a comment, `RocLex.roc`); its corpus, `test/transpile/` (`just corpus`) |
| What routes become | `rocx-cli/Routes.roc`, `Build.roc`; the docs site's routing page; what they write for two apps, `test/generate/` |
| A component API (signals, stores, the router) | `web/platform/*.roc`, then `engine/src/engine.rs` and `hosted.rs` |
| How the page changes the DOM, hydrates, navigates | `web/engine.js`, `engine/src/nav.rs`, `web/host/src/lib.rs` |
| The server's HTTP, databases, channels, actors | `server/host/src/`, `server/platform/`; `server/README.md` |
| A page's HTML on the server | `engine/src/server.rs`, `server/host/src/render.rs` |
| How an app's wasm is linked over the engine's (D-279) | `rocx-cli/AppWasm.roc`, `Hosts.roc` (`link_over!`), `split/src/app.rs`; `web/engine.js` (`load`, `room`), `native/core/src/machine.rs` |
| How the browser's wasm is cut by page and by `<Lazy>` part, served and loaded (D-226, D-254) | `split/src/` (the parts in `pages.rs`, the planner in `plan.rs`, its proof in `proof.rs`), `rocx-cli/AppWasm.roc`, `Static.roc` (`browser!`), `Routes.roc` (the paged root); `server/host/src/http.rs` (`MANIFEST`, the page question); `web/engine.js` (the lines marked `//#split`) |
| A phone | `native/core/src/`, `native/android/`, `native/ios/`; `native/README.md` |
| A package | `packages/<name>/`: its README, PROPOSALS.md and docs page |
| `rocx` commands, builds, hosts | `rocx-cli/main.roc`, `Dev.roc`, `Release.roc`, `Static.roc`, `Hosts.roc`; `cli/` |
| What rocx says is wrong in an app's files | the check's module (`Routes.roc`, `Build.roc`, `Sql.roc`, …), `rocx-cli/Problem.roc`; `Lsp.roc`, `editors/vscode/reports.js` |
| The docs site | `site/`; README.md's "The docs site" |
| The docs' playground (the compiler in a browser) | `site/routes/playground`, `site/Playground.roc`, `site/static/playground-files`, `rocx-cli/Playground.roc`; the fork's `src/build_wasm`; D-200 |
| A release, and its notes | `.github/workflows/release.yml`, `release/`, `rocx-cli/Notes.roc`; README.md's "Tests" |
| Tests | README.md's "Tests" says which suite covers what |

## Which decisions hold

Every entry of `DECISIONS.md` that is still the current word, by part: those whose Status line says
`Current`, and those it says are `Changed` by later entries, which this index names (read those
too). An entry not listed is superseded, and its Status line names what replaced it. The index is
made from the Status lines: `just decisions-index` writes it, and `just test-rocx` fails while it is
stale (`test/decisions.mjs`, which also says which part a new entry goes in). The one-runtime
spike's record, behind D-158, is `spike/one-runtime/REPORT.md` and `MERGE.md`.

<!-- decisions index: written by `just decisions-index` from DECISIONS.md -->

### The engine and every front end

- D-074 Roc Solid in js-framework-benchmark
- D-090 The browser's host is Rust (changed by D-158)
- D-091 One memory for the web platform's two hosts (changed by D-158)
- D-112 Hydrating passes over an extension's elements; a mismatch names its node (changed by D-263)
- D-148 The page's own files are kept by the browser: start.js names a version, `?v=` (changed by D-281)
- D-158 One engine for every front end: rocx-engine in the browser, on the phones and in the server's render (changed by D-279)
- D-159 `Browser.ask!`, a call that answers; packages/local keeps signals on the device (changed by D-177 and D-270)
- D-164 `Browser.languages!`: the device's languages, for an app with no server to pick its own (changed by D-247)
- D-196 The engine's memory: what a page has the most of fits the allocator's slots
- D-197 A list read again and a row made cost less: what was done twice, or for nothing
- D-201 A row's parts are written apart from its markup: a row made builds no markup
- D-205 The engine is built for speed in a browser, the rest of its host for size
- D-206 The browser's allocator has four sizes to a doubling, on pages the sizes share (changed by D-232)
- D-221 A Roc crash in the browser tells the page, so an app's error reporting sees it
- D-226 An app's browser wasm is split by page (changed by D-228, D-253, D-254 and D-279)
- D-228 A page's `<head>` preloads its wasm (changed by D-279)
- D-232 A `.map`'s keys are made unique by the engine
- D-233 The engine reads an event's value into its record
- D-253 A split app's every document says its wasm is split, a path no page has with no chunks
- D-254 `<Lazy>`: a part of a page whose code loads when it first renders
- D-263 A mismatch renders its element again, not `<body>`; text left in pieces is one text
- D-270 `Storage` is what the device keeps; files a server keeps are packages/file-storage
- D-271 A list kept on the device: `Storage.list`, SQLite on a phone with no SQL in an app (changed by D-273)
- D-273 A page shows a list kept on the device as a signal
- D-279 An app's wasm is its Roc alone: the engine is a wasm of its own in the browser, and a phone runs the same file (changed by D-284)
- D-283 A page asks the phone about its updates, and an engine's parts are found in the app's wasm
- D-284 An app's wasm is built for size, in a browser and on a phone

### Components and signals (Solid 2.0)

- D-017 Web platform: effects, cleanup, timers (changed by D-171 and D-192)
- D-029 Drag and drop in the browser (changed by D-055)
- D-031 An element that moves glides (changed by D-055 and D-295)
- D-036 A control-flow component's function child is effectful (changed by D-070, D-071 and D-169)
- D-039 A value prop is a getter (changed by D-169)
- D-048 Rows by index, what an element shows, and a flush that scales: virtual lists as a package (changed by D-169)
- D-052 Solid 2.0's primitives: untrack, its dev warning, latest, merge and omit, static holes (changed by D-171 and D-252)
- D-053 Solid 2.0's control flow and stores: keyed `<Show>`, `<Switch>`/`<Match>`, `createStore`; pure components stay values (changed by D-070, D-071, D-171 and D-232)
- D-055 Drags by touch and a pen, what a drag carries and shows, files dropped, moves that resize, presence's cursor and away
- D-070 One hole, and a hole's own `if` and `match` as control flow (changed by D-169 and D-180)
- D-071 A hole's `.map` as a list's rows; `<For>` gone
- D-083 `create_selector!`
- D-084 A `.map`'s row is a template
- D-094 A setter's function form: `update!`
- D-109 A memo computed again to the same value tells no one
- D-145 A signal given the value it has tells no one; `create_signal_with!` takes Solid's `equals` (changed by D-208)
- D-169 One way to write each thing in markup: a component is a type, and what did nothing is refused (changed by D-180)
- D-171 The client platform, trimmed: stores, `latest!`, `with_fields` and `Call` gone; `with_query` takes pairs; optimistic writes entangle (changed by D-181)
- D-180 An attribute's kind comes from its value's type: a `Bool` makes a boolean attribute, and `name?=` is refused
- D-181 An optimistic store: each write a guess of its own (`create_optimistic_store!`) (changed by D-249)
- D-183 Frames are a hook: `on_frame!` and `on_frame_with!` in place of `on:frame` (changed by D-208)
- D-198 Where an element is on the screen: `on:inview` and `on:passing` (changed by D-233)
- D-203 A style's value may divide and multiply
- D-208 The web platform's API, cleaned up: values, not text; one way each (changed by D-231 and D-250)
- D-209 Variants: a component's other designs, compared in place in a dev build
- D-217 A component's view has its type written above it
- D-227 A handler is told how far the wheel turned: `on:wheel.turn` (changed by D-233)
- D-231 A refusal reaches `<Errored>` as lines, not JSON
- D-244 A `<textarea>`'s `value` is its field's value, written as its text
- D-252 The app's root runs once, its reads untracked, as Solid's `render`
- D-295 What comes with another page is new: a navigation glides nothing

### Navigation and forms

- D-018 Web platform: form actions (changed by D-030 and D-095)
- D-030 Actions without a form, every submission, optimistic values (changed by D-264)
- D-040 Client-side navigation (changed by D-086, D-095, D-119, D-158, D-208, D-226, D-236 and D-238)
- D-054 Solid Router's actions, createOptimistic, @solidjs/meta's head elements, form bodies in OpenAPI (changed by D-171)
- D-086 Every link says where the page is; `<A>` is gone
- D-095 A form to an endpoint is always sent with `fetch` (changed by D-118)
- D-117 A submission's redirect reads again what the navigation keeps (changed by D-119)
- D-118 A form nothing on the page reads is answered as a plain form, in place (changed by D-119 and D-249)
- D-119 What a navigation keeps follows its document; a form's answer keeps the page it comes back to (changed by D-236)
- D-120 A `<NoHydration>` that read the server's data follows a form's result
- D-121 A form nothing reads that fails shows it where the form is
- D-122 A form that succeeded starts empty again
- D-124 `data-rocx-reload` leaves a link or a form to the browser
- D-236 A link to the page on screen does nothing
- D-238 Navigation: entries for a hash, a hash's element that comes later, and loops
- D-249 A checked endpoint's typed arg goes as its form's fields; `use_action!` binds a form; a new task is a guess (changed by D-264)
- D-264 One `use_action!` for an endpoint a page changes things with (`Action`) (changed by D-266)
- D-266 `Action.on_submit!`: a guess is written where the action is made, for each submission
- D-286 An `<img>` may show a file the page itself was given (`blob:`)

### Routes, endpoints and middleware

- D-013 Routing edges: raw bodies, `respond!`, `.well-known`
- D-023 Endpoints are how an app talks to its server; server functions are gone (changed by D-100, D-102 and D-171)
- D-037 Generated/Api is the app's contract; the router owns the handlers (changed by D-259)
- D-038 A form's body is read by its endpoint's types
- D-092 A path's params have the types their handlers give them (changed by D-101)
- D-093 A body read and checked by the app's rules (changed by D-249)
- D-100 A path is a page or an endpoint: a page's endpoints under `api/` (changed by D-172)
- D-101 A page says its params' types: `Params : { id : I64 }`
- D-102 An endpoint is read and sent by its own methods: `read!` and `send!` (changed by D-171)
- D-103 Middleware by folder: `+middleware.roc`, groups, and guards that go with an endpoint (changed by D-116 and D-208)
- D-106 An answer of a handler's own is its `Ok`: `Try(Server.Response, Endpoint.Refusal)`
- D-116 A plugin adds no routes: a package offers handlers, and every URL is a route file (changed by D-211)
- D-163 A failure on the server's side is a refusal of its own: `Failed(why)`, logged, a plain 500 (changed by D-208)
- D-215 An endpoint's name in Api leaves out a leading `api/`
- D-246 A route's module's name starts with `Route_`

### The server

- D-001 Binary request and response bodies (changed by D-041 and D-208)
- D-002 Bodies streamed from elsewhere: `Forward`
- D-006 App settings readable everywhere: `Env`
- D-007 Cookie options (changed by D-123)
- D-015 Structured log lines (changed by D-056 and D-170)
- D-020 Channels: typed live updates over one stream per tab (changed by D-057)
- D-021 Actors: registered kinds, mailboxes, typed tells and timers, no locks (changed by D-057, D-066, D-067, D-068 and D-239)
- D-022 Nulls are the reader's to say; sockets are their call's
- D-024 Http as fetch (changed by D-170)
- D-026 A finer clock, and the route that answers a request
- D-027 Roc calls on stackful coroutines
- D-028 Values in memory: `Kv`
- D-041 The host hands over a request as one record, with the connection's address
- D-056 The server's limits: a body limit, the platform's log events, Http's connections and proxies
- D-057 The server's live gaps: dropped or gone, timers that outlive a restart, a deadline for Roc that never waits, flags kept (changed by D-177)
- D-065 The app's context: made once by `init!`, kept by the host, given to everything that runs the app's code
- D-066 Actors' methods: each call its own input and reply (changed by D-067 and D-068)
- D-067 Actors' keys: a kind's own type (changed by D-068)
- D-068 A kind of actor is a type; a method is called on the method (changed by D-237)
- D-079 Safe by default: a page's middleware, email with no SMTP server, names in hand-built markup (changed by D-103 and D-172)
- D-080 P-256 and AES-128-GCM in the server's host, so Web Push sends
- D-098 The server reads a settings file only when `--env-file` names it (changed by D-202)
- D-113 A pretty line's fields: a request's first, durations in their unit
- D-123 Behind HTTPS, every cookie is `Secure`
- D-125 `enhanced:src`: smaller copies of a photo, made by the server as pages show it
- D-143 The server's log leaves out debug's lines unless asked for: `ROCX_LOG` names a lowest level
- D-151 `Process.set_interval!` and `Process.on_stop!`: work done every so often, set at the start
- D-170 The server platform, trimmed: the API before `fetch!`, the program's `logs`, `Log.line!` and `without_cookie` gone; headers one shape; `OpenApi` a package
- D-184 Other apps' server halves: `Wasm`, a module's contract, migrations at deploy, precompiled modules (changed by D-186)
- D-185 A server runs programs and uses files: `Cmd` and `File`
- D-186 A hosted app's instance, one a space, and what isn't used let go of
- D-199 Traces: each call carries its trace, and packages record spans that exporters send
- D-202 An empty environment variable takes `--env-file`'s value
- D-207 The server platform's API, tidied: one way for each thing, and tags where it said text
- D-212 Milliseconds since the epoch are an I64 everywhere
- D-214 A function with no arguments takes `()`
- D-216 Names and values are `{ name, value }` records everywhere, never pairs
- D-223 A static file the browser has already isn't sent again (changed by D-280)
- D-225 A release's files have gzip copies, which the server sends (changed by D-229 and D-245)
- D-229 A release's files have brotli copies too (changed by D-245)
- D-230 `rocx dev` listens on the port its `.env` says
- D-237 An actor method's type is its kind, the context, its input and its reply
- D-239 An actor's mailbox is bounded, and urgent methods have one of their own
- D-245 Pages, JSON answers and plugins' files are sent compressed
- D-256 The platforms hold a closed set as a union, not as text (changed by D-259)
- D-259 rocx and the code it writes hold a closed set as a union, not as text
- D-260 Passwords are hashed by the server's host: `Password.hash!` and `check!`
- D-280 A static file is asked for again before each use, and its tag is of its bytes (changed by D-281)
- D-281 A static file the markup names has its content's hash in its name (changed by D-282)
- D-285 A part of a static file is sent to a request for one

### Databases

- D-016 List parameters and checked queries (changed by D-058)
- D-045 The database is pluggable: Postgres or SQLite, as the app chooses (changed by D-105 and D-207)
- D-046 Turso: SQLite's SQL on Turso's engine, a third backend (changed by D-049 and D-207)
- D-049 Turso writes at once: MVCC by default
- D-058 `Db`'s queries checked at build: the engine describes, the compiler checks rows
- D-076 A transaction inside a transaction is a savepoint of it
- D-096 `Db.one!`: the one row a statement reads (changed by D-242)
- D-105 An app's database is SQLite's `data/app.db` unless its program names one
- D-242 `Db.maybe!`: a row that may not be there, `Found(row)` or `Missing`
- D-250 A store's queries fail with one `Db.Problem`

### Plugins

- D-025 S3 and the crypto written in Roc are packages (changed by D-047)
- D-033 Plugins: what a package adds to an app (changed by D-050, D-116 and D-256)
- D-050 A plugin's files and scripts
- D-051 Push and audio are plugins (changed by D-116, D-177 and D-210)
- D-167 A package's pages are a route tree the app mounts (`+mount.roc`), in a document of its own
- D-168 The tables admin is a mounted tree too: paths for its pages, JSON from its endpoints, the platform's origin check for its forms
- D-177 Packages trimmed: a plugin takes a secret one way, feature flags are packages/flags, and audio, vibrate and local are packages/device (changed by D-210 and D-270)

### The packages

- D-004 Crypto: `Sha256`, `Hmac`, `Hkdf`, `AesGcm`, `Base64`, `Hex`, `Random.bytes!` (changed by D-025)
- D-008 Jobs: attempts and a time limit per kind (changed by D-034, D-057 and D-211)
- D-009 Jobs: keys unique while pending; cancel and move (changed by D-034 and D-211)
- D-010 Jobs: listing and control (changed by D-034 and D-211)
- D-012 The dev mailbox (changed by D-028 and D-035)
- D-034 Jobs and cron are a package, and a plugin (changed by D-116 and D-167)
- D-035 Email is a package, and a plugin (changed by D-079)
- D-043 guard keeps its state in `Kv`, with a compare-and-swap, and names the server platform (changed by D-057, D-177 and D-207)
- D-047 Storage: one package, three backends (S3, files, memory) (changed by D-116, D-207 and D-270)
- D-072 Sign-in as a package: packages/auth (changed by D-116, D-134 and D-182)
- D-077 packages/auth, round two: impersonation, and what moving the apps found
- D-081 Two-factor sign-in: an authenticator app's codes, and recovery codes (changed by D-177 and D-211)
- D-082 Payments and subscriptions through Stripe: packages/stripe (changed by D-116 and D-177)
- D-085 Claude from the server: packages/ai, and packages/tools (changed by D-177 and D-193)
- D-089 Updates: what a page shows while a model works
- D-097 VAPID keys without Node: `P256.generate!`, and the push plugin's own pair under `--dev`
- D-126 Videos made of components: packages/video, a player, a renderer, and the stories' transport (changed by D-128, D-183 and D-203)
- D-127 Roles: what a user holds and why, in packages/auth
- D-128 Chromium driven from Roc: the CLI platform's WebSocket, packages/headless, `rocx render` (changed by D-258)
- D-129 An app's own billing page: the card, the invoices, cancelling and keeping, in packages/stripe
- D-130 A chart's data gives its colours (`color` on a donut's slices and a bar chart's bars), and a donut's shares add up to 100
- D-131 A subscription's items say their price's terms
- D-132 What a user may do: the app's own function of what a request knows
- D-133 UUIDs in packages/crypto: version 7 and version 4, as text
- D-134 packages/auth keeps the app's users (changed by D-243)
- D-135 packages/stripe forgets a user: `Stripe.forget!`
- D-136 A stacked area chart in packages/charts, its bands' colours from the data
- D-146 packages/ai: images and PDFs in a prompt, what each reply cost, and a run kept step by step
- D-147 The auth plugin keeps when each user last signed in and was last seen (changed by D-151)
- D-149 An agent used as a tool counts what it cost in its caller's: a listener's tool answers its cost
- D-152 A WebSocket client as a package, on `Tcp.read_within!`
- D-153 Chat platforms behind one interface (packages/chat), and Slack as the first (packages/slack)
- D-175 A chart's legend can be left out: the donut's and the stacked area's
- D-176 One `Date`: packages/time; percent-decoding in one place
- D-182 A session on a domain's subdomains: packages/auth's cookie domain
- D-193 A model is its family's tag: `Ai.Model`, each the family's newest, and never a setting
- D-195 packages/posthog tracks what people do, from the server, without cookies (changed by D-210)
- D-204 `Ai.extract_with_cost!`: what a typed answer cost
- D-210 Packages: who asks is a union, one function each, and errors as tags
- D-211 Jobs and auth packages tidied: states and answers are tags, one shape per verb, steps made once
- D-213 packages/consent: asking before an app tracks, kept in a cookie or on the account
- D-235 A multi-line chart in packages/charts: lines compared on one scale, each as long as its data
- D-243 A sign-in `Auth.user_for!` can keep no user for is refused
- D-247 packages/intl's `Language.device_store!`: an app with no server settles on its language
- D-251 Packages take a closed set as a tag, not as text
- D-257 packages/oauth: an app as its own OAuth authorization server
- D-261 packages/auth keeps users' passwords
- D-287 A stacked bar chart for counts of a day: its series' colours, no legend, labels that fit
- D-290 A chart over time opens and closes around the days it keeps, and its bands come and go
- D-292 Dragged along, a line chart says what changed between two points (changed by D-293)
- D-293 Dragged over days of amounts, a stacked chart adds them up beside as many before

### rocx, the build, the tests and these docs

- D-042 `rocx build` finds a collection's files
- D-044 A name only `<NoHydration>` used is unbound in the browser's copy
- D-062 rocx on a platform of its own: `rocx dev`, `rocx check --sql` and `just dev` in Roc
- D-064 Every app's optimized server is built with boxy lowering (`--specialize=no`)
- D-069 CI on GitHub's Linux arm64 runners, with the fork's compiler published as binaries
- D-073 A static copy of an app: `rocx build --static` (changed by D-172)
- D-075 The runtime minified in what ships (changed by D-158)
- D-078 A one-command install, and `rocx new` (changed by D-107 and D-226)
- D-099 `rocx build --image`: a container image without a Dockerfile (changed by D-172)
- D-104 A release's host has the app's database engine alone, and no debug info (changed by D-222)
- D-107 `rocx build` is the build to deploy; `rocx generate` writes the code; a CLI that draws its steps (changed by D-172 and D-265)
- D-108 rocx's rules for coding agents: a block in the app's AGENTS.md, a guide in each version
- D-111 A dev server says where to go, a log line easier to read, and the build level a flag (changed by D-113, D-143 and D-279)
- D-115 The fork on upstream's main: `rocx-fixes-5`, and `rocx --version` names its compiler (changed by D-157 and D-179)
- D-157 The pin moves to `rocx-fixes-7`: three more fixes, on upstream's newest main (changed by D-179)
- D-166 Every browser test in both engines: `eachEngine`, and a driver whose two pages do the same
- D-172 rocx's commands, trimmed: `rocx build` read once, `rocx lint` in `rocx check`, a page and an endpoint never at one path, no `rocx qr`, each command described once
- D-174 The hosts and rocx are built by rocx alone; server/platform's copies of web/platform's modules aren't committed
- D-178 Each decision says whether it holds: one Status line, and an index made from them
- D-179 The pin moves to `rocx-fixes-8`: two checker fixes that attributes picked by type need (changed by D-194)
- D-187 Docs that say which version they describe, and release notes made from what changed
- D-188 What refuses a removed API goes two releases after it first shipped: each entry says the day it was added
- D-189 The Rust is formatted by rustfmt, and the lints check it
- D-190 `rocx check --fix`: the mechanical moves off a removed API, made in place
- D-194 The pin moves to `rocx-fixes-9`: the fork's fixes on upstream's main after Roc 0.1 (changed by D-200)
- D-200 The docs' playground: a component written and run in the browser, the compiler there too (changed by D-220)
- D-218 An app's tests that do things are Roc, run in its own server (changed by D-220)
- D-219 `rocx lsp`: a language server for .rocx files, by the Roc compiler's (changed by D-255)
- D-220 The pin moves to `rocx-fixes-10`: a failed inline expect says where it is (changed by D-262)
- D-222 A release's host is optimized at link time
- D-224 A story is a test: its page asked for, and what it says the page has (changed by D-258)
- D-234 `rocx dev` offers another port when its own is taken
- D-240 `rocx dev` shows a failed build over the page, reloads for `static/` and the `.env`, `--lan` alone, one per app
- D-241 HTTPS: `rocx dev --https` with mkcert, and the server's `--tls-cert`
- D-248 The transpiler's corpus, and what `rocx generate` writes, recorded
- D-255 rocx's checks say what they find as one problem type, written out in one place
- D-258 A story's test is given its own part, and `rocx test --browser` opens each story in Chromium
- D-262 The pin moves to the fork on upstream's main of 2026-12-24 (changed by D-274)
- D-265 `rocx build --android` and `--ios`, and `rocx run`: the phones are rocx's, not shell scripts (changed by D-267 and D-277)
- D-274 The pin moves to the fork on upstream's main of 2026-12-26 (changed by D-288)
- D-288 The pin moves to the fork on upstream's main of 2026-12-28 (changed by D-289)
- D-289 The pin moves to the fork on upstream's main of 2026-12-29 (changed by D-291)
- D-291 The pin moves to the fork on upstream's main of 2026-12-30

### Phones

- D-063 iOS and Android apps: the same .rocx files, native views, no JS (changed by D-158 and D-267)
- D-137 A phone lays its views out as CSS does: Taffy, text measured by the platform
- D-138 A phone app navigates as the browser does: the page's document, its own history, a cookie jar (changed by D-160)
- D-139 A phone's controls and media as the browser's, and an app's phone halves of its custom elements
- D-140 Live updates on a phone: `listen!` and channels over the HTTP client's streams
- D-141 An app's page-wide phone halves, and a large app's pages and flows on a phone
- D-142 Motion on a phone: CSS animations and transitions, Roc's transitions, a keyboard's keys, a press's feedback (changed by D-183)
- D-144 A phone app signs in, and connects accounts, through a browser tab that comes back with a ticket (changed by D-177)
- D-150 A phone signs in with Google's own account sheet; an app's APK has its own id, Android's debug key, and its Kotlin as dex parts (changed by D-269 and D-272)
- D-154 The phone's render costs what changed, not the page
- D-155 Boxes that only lay out get no view on the phone
- D-156 The app's stylesheet compiled at build time for the phone (changed by D-281)
- D-160 The phone draws an app's pages itself, with no document: a pure SPA, and apps with no server
- D-161 A phone's views are named for screen readers by their elements' `aria-label`
- D-162 An `<img>` of an SVG file on a phone: drawn by the host as an `svg` view, as a document of its own
- D-165 The phones speak HTTPS (rustls, the phone's own certificate check) and gzip
- D-267 On the phones the app's Roc is a WebAssembly module, run by an interpreter under the native engine (changed by D-279)
- D-268 An Android app takes updates over the air: signed files at an address its build names (changed by D-275, D-283 and D-296)
- D-269 One file says what an app is on both phones: `mobile.properties`
- D-272 A phone's app has a version, and an APK is signed with the app's own key
- D-275 An app that no update can reach is told that a newer one is there (changed by D-283)
- D-276 An app's icon on phones is one square PNG
- D-277 An installed rocx builds Android apps: a release carries the phones' half built (changed by D-279)
- D-278 An app bundle for Google Play is an APK's parts in another zip: `rocx build --android --aab`
- D-282 An installed app keeps its own stylesheets under a newer server
- D-296 A newer compiler alone asks nobody to install an Android app again

<!-- end of the decisions index -->
