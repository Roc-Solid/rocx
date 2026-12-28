# Roc Solid

Roc Solid is a web framework for [Roc](https://www.roc-lang.org). You write a whole web app in Roc,
from the database queries to the buttons in the browser, and the Roc compiler checks all of it. The
docs are at https://roc-solid.github.io, built from `site/` in this repository.

Roc Solid has three parts:

- **rocx**, the markup and the tool. A `.rocx` file is Roc in which HTML-like markup may stand
  wherever an expression can. rocx turns each `.rocx` file into a plain `.roc` file, line for line,
  so the compiler type-checks every value you put in a page and reports errors at your own lines.
  `rocx` is also the command-line tool (`rocx new`, `rocx dev`, `rocx build`, `rocx check`). It is
  written in Roc too, on a small command-line platform in `cli/`.
- **The platforms** an app runs on. On the **server platform** (`server/`), your Roc is compiled to
  native code inside a Rust host. It serves HTTP and gives the app a database (Postgres, or SQLite
  inside the server's process, on SQLite's engine or Turso's), live channels, a key-value store,
  actors and plugins. On the **browser platform** (`web/`), the same components are compiled to
  WebAssembly and run over rocx-engine, the Rust engine that keeps their signals and their
  document, and a small script applies its changes to the page. The same engine renders pages on
  the server and runs them on phones (an experiment).
- **The ecosystem**: packages any app can use, in `packages/`. Sign-in (mailed links, Google,
  GitHub, OpenID Connect; users and roles), payments, subscriptions and a billing page through
  Stripe, Claude from the server (streamed answers, typed answers, the app's functions as tools,
  agents as tools), chat bots (Slack), charts, forms, Markdown, intl, dates, an admin, guards (rate
  limits), consent before tracking, an OAuth server of the app's own, feature flags, jobs and cron,
  email, MCP, tools for models, an OpenAPI document, presence, Web Push, OpenTelemetry, PostHog
  (errors and events), storage (S3, files, memory), a WebSocket client, crypto (UUIDs too), QR
  codes, sounds, vibration and data kept on the device, testing helpers, headless Chromium, virtual
  lists, and videos made of components (played live, or rendered to MP4 and WebM).

## How it works

Components work as in [SolidJS](https://www.solidjs.com) 2.0. A component is a function that runs
**once** and returns markup. It may make **signals**: values that change, read through an
**accessor** such as `count!()` (Roc marks effectful functions with `!`). In markup, `{…}` is a
**hole**. A hole that reads a signal is a small computation of its own: when the signal changes, the
engine runs that hole again and patches its own DOM node. Nothing else renders again.

The server renders each page to HTML first. Then the browser loads the same components, compiled to
WebAssembly, and **hydrates** the page: it takes over the HTML the server sent and attaches the
handlers and signals, without building the page again.

```roc
import pf.Html
import pf.Solid exposing [create_signal!]

Counter := [].{
	view! : { start_value : I64 } => Html
	view! = |{ start_value }| {
		(count!, set_count!) = create_signal!(start_value)
		<p class="counter" class:negative={count!() < 0}>
			<button on:click={|| set_count!(count!() - 1)}>−</button>
			<output>{count!().to_str()}</output>
			<button on:click={|| set_count!(count!() + 1)}>+</button>
		</p>
	}
}
```

`Counter.view!` runs once. It makes a signal (`count!` reads it, `set_count!` writes it) and returns
a `<p>`. Two parts of that markup read the signal: the `<output>`'s text and the `negative` class.
When a button sets the count, only those two run again.

An app is two programs built from one set of files: the server's (native code) and the browser's
(WebAssembly). They talk over HTTP, through typed **endpoints**.

## Getting started

### Install

One command puts rocx, the Roc compiler it builds with, the linker it cuts an app's browser wasm
with, both platforms and the phones' half prebuilt into `~/.rocx` (macOS on Apple silicon, Linux on
arm64 or x86_64), with no Rust, Zig or Node. It is a download of 140 to 160 MB, about 1 GB unpacked:

```sh
curl -fsSL https://github.com/Roc-Solid/rocx/releases/latest/download/install.sh | sh
```

It checks each download's SHA-256, adds `~/.rocx/bin` to your shell's PATH (`sh -s --
--no-modify-path` doesn't), and says how to remove it all (`rm -rf ~/.rocx`). With Nix: `nix profile install
github:Roc-Solid/rocx`, or `nix run github:Roc-Solid/rocx -- new my-app`. The releases, each with its notes and checksums,
are on [GitHub](https://github.com/Roc-Solid/rocx/releases); the first is 2026.11.29. A release's
notes say what it took away, each with what to write instead, and the decisions made since the one
before. The [docs site](https://roc-solid.github.io/) describes master, which is often ahead of the
latest release: its bar says which (`rocx 2026.11.29`, or how many changes after it), and its
[Changes](https://roc-solid.github.io/changes) page lists what those changes mean for an app (D-187).

### A new app

```sh
rocx new my-app          # asks which database: SQLite (the default), Postgres or Turso (--db to say)
cd my-app
rocx dev                 # http://localhost:8080, rebuilt and reloaded as you save
rocx build               # dist/: the server and what it serves, to deploy (--image: a container image)
```

The app signs people in from the start (packages/auth: a link by email, Google and GitHub once
their keys are set, and under `rocx dev` any address at once; two-factor sign-in for those who turn
it on), keeps its users (packages/auth's tables),
refuses other sites' posts, sends guard's security headers, and limits the sign-in mail. Its
`README.md` says what to change first, and how to test it (`rocx test`), deploy it (`rocx build`,
behind a TLS proxy, or `rocx build --image`) and upgrade it (`rocx upgrade`, then `rocx check --fix`,
which rewrites the app's code off what the new version removed where the move is mechanical, and
names the rest at its lines). It names its version of rocx
in `.rocx-version` (commit it) and reaches the platform through `.rocx`, a link rocx makes
(gitignore it). Its `AGENTS.md` holds rocx's rules for coding agents, in a block `rocx agents`
rewrites as rocx changes, pointing at `.rocx/agents/guide.md`, the guide for the version the app
builds with; its `CLAUDE.md` imports `AGENTS.md` (D-108).

### From a clone

To work on Roc Solid itself:

- macOS or Linux, with `git`, `curl` and [`just`](https://github.com/casey/just) (and `python3`
  when `just setup` downloads Zig: it reads Zig's checksum with it).
- Zig 0.17.1 and Rust 1.97 or newer, with Rust's `wasm32-unknown-unknown` target (the browser's
  host is Rust, built for it; Zig makes it the object Roc links, and builds the Roc fork). If the
  ones on your PATH (from Nix, say) match, they are used, and `just setup` adds the wasm32 target
  with `rustup` when it is missing; otherwise it downloads them into `.tools/`, Rust with clippy
  and rustfmt (`just lint-rust` and `just fmt-rust` use the PATH's when it has them, else add them
  with `rustup`).
- Roc: Roc Solid builds with a fork of Roc's main, at a pinned commit, that carries the compiler
  fixes rocx needs. `just setup` builds it from a local clone of the fork (`~/roc-fork`, or
  `$ROC_FORK`), or, without one, downloads it prebuilt from this repository's releases (macOS on
  Apple silicon, Linux on arm64 or x86_64; elsewhere you need the fork's source). A `roc` on your
  PATH is never used. `rocx --version` names the compiler rocx runs.
- Node.js only for this repository's checks, tests and build scripts (`just check`, `just test`,
  `just site`); rocx itself and your apps don't need it. Docker only for `just db`.

```sh
git clone https://github.com/Roc-Solid/rocx && cd rocx
just setup                     # the toolchain into .tools/, then bin/rocx
export PATH="$PWD/bin:$PATH"   # so `rocx` runs from anywhere
rocx new ../my-app             # an app linked to this clone
```

### An app by hand

An app is a directory with a `routes/` directory in it, anywhere on disk. Without `rocx new`, make
one page:

```sh
mkdir -p ../my-app/routes && cd ../my-app
```

Put this in `routes/+page.rocx`, the page at `/`:

```roc
import pf.Html
import pf.Solid exposing [create_signal!]

## The page at /: rendered by the server, then live in the browser.
view! = |_| {
	(count!, set_count!) = create_signal!(0.I64)
	<main>
		<h1>Hello, Roc Solid</h1>
		<button on:click={|| set_count!(count!() + 1)}>
			Clicked {count!().to_str()} times
		</button>
	</main>
}
```

Then run it:

```sh
rocx dev                       # http://localhost:8080, built again on each save
```

The first run writes `main.roc` beside `routes/`. That is the app's server program, the smallest
one, and yours to change from then on. From a clone, it also builds the platforms' hosts (Rust),
which takes a few minutes, once; an install has them prebuilt. `rocx dev <dir>` serves an app in
another directory.

[`examples/hello`](examples/hello) is this app, plus an endpoint at `GET /hello`. Next, read
[`examples/tasks`](examples/tasks), the example written to be read first, and the docs site's
[components](https://roc-solid.github.io/components) and
[routing](https://roc-solid.github.io/routing) pages.

## Working on this repository

Coding agents (and people) working here: read [AGENTS.md](AGENTS.md) first.
[ARCHITECTURE.md](ARCHITECTURE.md) is the map: the pieces, how a request and a page go through
them, what the build makes, and which decisions still hold.

| Command | What it does |
|---|---|
| `just setup` | The toolchain into `.tools/` (Zig and Rust if need be, the pinned Roc nightly, the Roc fork), then `bin/rocx`. Run it again after a pin moves: it replaces what an earlier pin left |
| `just dev [port]` | The docs site at http://localhost:8080: its native server answers each page; it is rebuilt, restarted and reloaded on save |
| `just check` | Checks formatting and that no package is copied into an app by hand (`test/no-copies.test.mjs`), then type-checks the site's two programs (errors at `.rocx` lines; its prepare step refuses `Html.source_text` in its hand-written Roc) and checks every example app and every package's example (`rocx check`: `just examples-check`) |
| `just test` | Everything, in five parts: `just test-rocx` (the transpiler and its corpus, `just corpus`; routing, the `rocx` commands, every Roc module's `expect`s), `just test-web` (the hosts' shared memory, `web/memory`; the browser platform in Node and in both browser engines), `just test-site` (the docs site in both, and its stories), `just test-server` (the server platform, the packages' own test suites and examples, packages/headless, and `rocx new`'s template on each database), `just test-engine` (the Rust crates' own tests: rocx-engine's, the server's and the CLI's hosts', the phones') |
| `just corpus [--record [name…]]` | The transpiler's corpus (`test/transpile/`) and what `rocx generate` writes for two apps (`test/generate/`), checked against what this tree's rocx writes; `--record` records them again, all of them or the cases and apps named, for their diff to be reviewed with the change ([Tests](#tests)) |
| `just lint-rust` | That every Rust crate is formatted (`just fmt-rust --check`), then clippy on every Rust crate, each with the targets and features it is built with, its tests too, every warning an error, an unsafe block without a `// SAFETY:` comment too ([Tests](#tests)) |
| `just examples [name…]` | Builds, checks and tests every example app, or the ones named |
| `just examples-release [name…]` | Every example app and package example as it is deployed: `rocx build`, then its tests against a server built `--opt=speed` (`ROCX_TEST_OPT=speed`), where compiler bugs a dev build hides show. Run it before a compiler pin bump |
| `just fmt` | Formats the Roc in every `.rocx` file and hand-written `.roc` file |
| `just fmt-rust` | Formats the Rust of every crate with rustfmt (`rustfmt.toml`); `just fmt-rust --check` only says what isn't |
| `just db` | A Postgres in Docker for the server platform's Postgres tests; prints its `DATABASE_URL`. SQLite apps need none |
| `just site` | The docs site as static files in `site/dist`, every page as its server renders it |
| `just deploy-pages` | Builds that and publishes it to roc-solid.github.io (maintainers) |
| `just deploy-rack` | Builds examples/rack (the web copy, the APK, an update for the apps installed) and publishes it to roc-solid.github.io/rack/ (maintainers) |
| `just compiler-bugs [tag]` | Each Roc compiler bug rocx has met, with the fork and with upstream's newest nightly (or the one named): which of the fork's fixes upstream has (a weekly CI workflow runs it) |
| `just grammar-check`, `just vscode-extension`, `just orca-plugin` | Editor support (`editors/`): the `.rocx` grammar checked against every `.rocx` file git tracks (failing on markup it leaves open), then the extension's tests; the VS Code extension and the Orca plugin installed (the docs' [tooling page](https://roc-solid.github.io/tooling#editors)) |
| `just example-apps`, `just example-shots`, `just db-bench` | Measure the example apps, take their screenshots and run the SQLite-against-Turso benchmark, for the docs' examples pages |
| `just conformance` | The same pages, step by step, in the browser and on the phone's engine, their documents compared with a recorded reference ([Tests](#tests)) |
| `just js-bench` | Roc Solid in js-framework-benchmark: builds its entries into the benchmark's clone and measures them beside other frameworks, into `site/js-framework-benchmark.json` ([`benchmarks/jsframework`](benchmarks/jsframework)) |
| `just check-times` | How long checking each example and the site takes, as CI measures it |
| `just sizes` | Each app's browser download (wasm and start.js, raw and compressed) as `just examples` and `just site` built it, as CI reports it |
| `just prune [days]` | Frees the disk of build artifacts nothing wrote to for two days (or `days`): the Roc compiler's cache, Zig's in the fork's worktrees, old fork compilers in `.tools/`, cargo's targets in other worktrees. `just setup` ends with it |
| `just next-decision` | The next free DECISIONS.md number, from master, every branch and every worktree (AGENTS.md says when to run it) |
| `just decisions-index` | Writes ARCHITECTURE.md's "Which decisions hold" from DECISIONS.md's Status lines (`test/decisions.test.mjs`, in `just test-rocx`, fails when it is stale) |
| `just release-hosts`, `release-compilers`, `release-linkers`, `release-pack`, `release-test` | A release of rocx, in `release/out/`: what is built per target and the phones' half (D-277), the fork's compilers, Zig's binary for each archive (the linker an install cuts an app's wasm with, D-226), the archives with `install.sh`, and an install of them tested (the release workflow runs these) |
| `just roc-fork-linux [arch]`, `just publish-roc-fork` | Cross-build the fork's compiler for Linux, and publish the compilers built here for `just setup` to download (maintainers, with the fork) |
| `just rocx-bootstrap` | Builds `bin/rocx` from nothing, without Node (`just setup` runs it when needed) |
| `just glue` | Regenerates the platforms' glue after a change to a platform's header |
| `just glue-check` | `just glue`, then fails if the glue the repository holds differs from what it wrote (CI runs it after `just check`) |

In a clone, `rocx` is `bin/rocx`, a native executable built from its Roc (`rocx-cli/`). `just setup`
builds it, and every recipe and script builds it again when `rocx-cli/` has changed: `bin/rocx
self-build` rebuilds it when it is stale, and builds the hosts too (`rocx self-build --host
server|web|cli`, which `just server-host`, `just web-host` and the release run). From another
directory, run `<repo>/bin/rocx …`, or put `<repo>/bin` on your PATH. A Node script gets its path
from `rocxBinary()` (`import { rocxBinary } from "<repo>/test/repo.mjs"`). `just fmt` formats the
repository's Roc (`rocx fmt`), and `just check` fails on a file that isn't formatted. `just fmt-rust`
formats its Rust (rustfmt, by `rustfmt.toml` at the root: lines of 100, as the comments are
wrapped), and `just lint-rust` fails on a crate that isn't formatted. The commit that first
formatted the Rust is listed in `.git-blame-ignore-revs`: `git config blame.ignoreRevsFile
.git-blame-ignore-revs` once in a clone makes `git blame` look past it (GitHub's blame does already).

## Examples

Each example is a whole app in `examples/<name>`, small enough to read end to end. Each has a
README that tours it, maps each feature to the file that shows it, and says what it asked of the
platform. Each has its tests. `just examples` builds, checks and tests them all, and
`just examples tasks` does one. The docs site's [examples page](https://roc-solid.github.io/examples)
shows what each one's browser half weighs and what it is made of, with screenshots.

Every example with a database uses SQLite: a file beside its server, so each one runs with nothing
else installed.

- [`hello`](examples/hello): the app from [An app by hand](#an-app-by-hand), a counting button and
  `GET /hello`. Its `main.roc` is the one `rocx dev` writes.
- [`tasks`](examples/tasks): Tasks, a small team's task lists. **Start here.** File routing, a
  middleware, a database, pages that read endpoints, forms that work without JavaScript, and
  optimistic actions, written the plain way, with comments throughout.
- [`journal`](examples/journal): Journal, a small publication in English and Polish. Markdown
  posts with typed frontmatter, compiled into the server, the intl package, feeds, and a search that
  follows the typing. No database.
- [`board`](examples/board): Board, a live kanban board several people use at once. Drag and drop,
  optimistic moves, channels, presence, and an edit lease kept in `Kv`.
- [`quiz`](examples/quiz): Pinwheel, a live quiz for a room full of phones. An actor per room with
  its own timers, a channel to every phone, and charts of how the room answered.
- [`uptime`](examples/uptime): Status, an uptime monitor and its status page. Checks run by jobs
  and cron, incidents that open and close themselves, email alerts, metrics, the admin's tables, and
  a page that follows it all live over a channel.
- [`notes`](examples/notes): Notes, personal notes in Markdown that AI agents use over MCP. Sign-in
  by a mailed link (packages/auth), personal access tokens kept as hashes, full-text search, a live
  preview, and a JSON API with its OpenAPI page.
- [`pomodoro`](examples/pomodoro): Pomodoro, a focus timer. The same page runs in a browser and as
  an Android phone's native views (`rocx dev --android`), with a chime and a buzz when a session
  ends.
- [`plate`](examples/plate): Plate, a food diary for a phone. The USDA's 7,500 foods seeded into
  SQLite, packets looked up by barcode in Open Food Facts, a photo's calories estimated by Claude
  (packages/ai), recipes, targets worked out from a profile, and trends charted. In English and
  Polish, and an Android app its own server hands out by a QR code.
- [`rack`](examples/rack): Rack, a score keeper for letter-tile word games, with no server. Each
  move typed onto its own board and scored as it is typed, in Polish or English tiles, usable by
  keyboard and screen reader; the players, the game in progress and the games played kept on the
  device (packages/device), so it runs as a static copy in a browser (`rocx build --static`) and as
  an app on Android and iOS built with no server address.
- [`checkboxes`](examples/checkboxes): Million, a million checkboxes that everyone with the page
  open shares, live. A virtual list that renders only the rows that show, the boxes kept in the
  server's memory (`Kv`), and a channel that sends each chunk that changes.
- [`echo`](examples/echo): the smallest app on the server platform, two endpoints, for measuring the
  server and what reading and writing JSON adds (`bench.sh`).
- [`sqlite-vs-turso`](examples/sqlite-vs-turso): the same database work timed in Roc on SQLite and
  on Turso: writes, reads, scans, JSON, a recursive query, eight actors writing at once, and a
  million rows. `just db-bench` puts its numbers on its docs page.

## Components

A `.rocx` file is made of components, as in Solid. A component is a type whose `view` (a **pure**
component: markup from its props) or `view!` (an **effectful** one: it runs once and may make
signals, read a context or read an endpoint) is a function from props to `Html`, and
`<Card title="Hi" />` calls it. A component's `<style>` styles its own markup alone, and its
`<story>`s show the ways it looks in a dev build's catalog, and `rocx test` runs each as a test. A package keeps its components in a
`components/` directory, which rocx copies into each app that names the package. The docs site's
[components page](https://roc-solid.github.io/components) covers all of this with live demos.

## Syntax

A `.rocx` file is Roc with HTML-like markup wherever an expression can stand: `{…}` holes for
values, attributes such as `class:active={…}` and `on:click={…}`, and `if`, `match` and `.map` in
holes as control flow. The docs site's [syntax page](https://roc-solid.github.io/syntax) is the
reference, every example a real file the build compiles, and its
[components page](https://roc-solid.github.io/components) has what a component uses: signals,
memos, effects, handlers, transitions, actions and navigation (`pf.Solid`, `pf.Router`).

## Routing

Under an app's `routes/`, as in SvelteKit: a `+page.rocx` is a page at its directory's path, each
`+layout.rocx` above it wraps it, a `+server.roc` answers HTTP methods (its endpoints), a
`+middleware.roc` runs around its directory's routes, `+error.rocx` shows where nothing is, a
`(group)/` adds nothing to the path, and a `+mount.roc` puts a package's pages at its path. A path is
a page or an endpoint, not both: a page's data lives under `routes/api/`. rocx writes the router,
typed links (`Paths`) and the app's typed contract (`Api`) into `Generated/`, and links to the
app's pages navigate in place, as in Solid Router. The docs site's
[routing page](https://roc-solid.github.io/routing) explains each, and its
[tooling page](https://roc-solid.github.io/tooling#setup) the app's `main.roc`. How a page is put
together and kept as you navigate is ARCHITECTURE.md's
["A page's life in the browser"](ARCHITECTURE.md#a-pages-life-in-the-browser).

## Talking to the server

A route's `+server.roc` is the one way an app talks to its server. Its endpoints are typed at both
ends: a component reads one as a plain value (`Api.get_shelf({}).read!()`, answered as the
server renders the page and carried in it), and a handler or a form sends to one (`.send!(arg)`,
`use_action!`, and an optimistic store whose guesses, written as a change
is sent, show it before the server has it; a form works without JavaScript too). Events
and channels carry live data. There are no server functions. The docs site's
[Talking to the server](https://roc-solid.github.io/calls) page has a live demo of each, and its
[live page](https://roc-solid.github.io/platform/live) covers channels.

## Safety

`Html` is opaque, and text and attributes are escaped. URL attributes take only safe URLs, inline
handlers, computed styles and raw HTML are refused, markup built by hand has its names checked, the
platform refuses changes that other sites' pages send, and cookies are `Secure` behind HTTPS. The
docs site's [safety page](https://roc-solid.github.io/safety) shows each rule at work.

## Commands

`rocx help` lists the commands by what they're for, and `rocx help <command>` (or
`rocx <command> --help`) shows one's page: how it is written, what it does, and its options. The
docs site's [tooling page](https://roc-solid.github.io/tooling#commands) shows the same pages
(`rocx-cli/Help.roc` is their one source), how errors are reported at your `.rocx` lines, and the
editor support. An app's server takes its port, database and settings as options or environment
variables, `.env` too: the [server page](https://roc-solid.github.io/platform/server#running) lists
them.

## The platforms

**The server platform** (`server/`). An app gives it a record (`App.program` writes it): `init!`,
which makes the app's context once at start, `respond!`, whose answer may be a page of components
or a stream, and its database, migrations, actors, log format, plugins and routes.

- Each call into Roc runs as a coroutine on one of a few threads of Roc's own. It pauses while an
  effect waits, so a call that waits holds up nothing else and holds no thread.
- A crash ends only its own call (a 500, a stream ended, a job run again); its memory is freed and
  its transaction rolled back.
- It renders a page of components with the engine the browser runs (rocx-engine's server mode),
  so the browser takes the HTML over as written.
- It gives the app a database (Postgres, or SQLite in the server's process on SQLite's engine or
  Turso's: `Db`, migrations, transactions, notifications); plugins (what a package adds to an app:
  tables, loops, files, paths for development, checked when the server starts; never a route,
  D-116); requests to other servers (`Http.fetch!(url, init)`, like JavaScript's `fetch`); bodies
  as bytes, and forwarded from elsewhere (`Server.forward`); cookies; settings (`Env`);
  commands (`Cmd`); other apps' server halves as WebAssembly modules (`Wasm`);
  encryption (`AesGcm`), P-256's key pairs, ES256 and ECDH (`P256`), passwords (`Password`:
  Argon2id, and bcrypt checked) and random bytes; values in
  memory by key (`Kv`: TTLs, atomic counters, a size limit); channels (typed live updates, one
  stream per tab, told when a subscription was dropped or its tab went); and actors (typed asks,
  tells and timers, one message at a time, their state and timers kept in the database when there
  is one).
- Some things are packages rather than platform features: files (`packages/file-storage`: S3, a
  directory or memory), crypto written in Roc (`packages/crypto`), jobs and cron (`packages/jobs`, a
  plugin, with a jobs console in `packages/admin`) and email (`packages/email`, a plugin: SMTP, or a
  dev mailbox at `/__rocx/mail`). The rule: something goes in the platform only if it needs the
  host or the transpiler; everything else is a package.
- The Rust host gives general things (HTTP, database connections, TCP and TLS, background loops,
  isolated calls, the key-value store, channels' streams, actors' mailboxes and timers). Migrations,
  plugins, and actors' state and timers are the platform's Roc, written on top of them.
  [roc-pg](https://github.com/niclas-ahden/roc-pg), a Postgres client whose queries are checked at
  build time, runs on the platform's `Tcp`.
- `rocx build --target arm64musl` builds one static Linux executable (and what it serves) into
  dist/, from a Mac too, with SQLite and the database engine the app's program names, and no debug info;
  `rocx build --image` puts it in a container image with nothing else in it, written by rocx (no
  Dockerfile, no Docker to build it): examples/hello's is 4.9 MB to send.

`server/README.md` has every module's API, and the docs' [platform pages](https://roc-solid.github.io/platform)
and [reference](https://roc-solid.github.io/platform/reference) cover each part.

**The browser platform** (`web/`). The app's page is two wasm modules in one memory: rocx-engine
(`engine/`, D-158), which keeps the graph of signals, memos and computations and a
document of its own, and the app's Roc, which calls it directly, with no JavaScript between (D-279). A
browser keeps the engine's when the app is deployed again, and a phone runs the same `app.wasm`. A small script, `web/engine.js`,
applies each change to the page, hydrates the server's HTML by claiming its nodes for the engine's,
passes events in, and does what only a browser can (requests and streams, history, animations).
`rocx build` cuts the module of an app with two or more pages by page (D-226): `app.wasm` keeps
what every page uses, and a page loads beside it only the chunks with its own code
(`dist/static/rocx/chunk-<hash>.wasm`, at most three), so a first load doesn't grow with the app.
`web/README.md` explains how.

**A native host for phones** (`native/`, an experiment). `rocx dev --android` runs an app's pages as
Android's own views, with no WebView and no JavaScript: the same engine, under rocx-native
(`native/core`), the phones' renderer and services (CSS, layout, motion, HTTP). An iOS shell
(`native/ios`, Rust and objc2) runs the same pages in the simulator. `rocx build --android` makes an
APK (`--aab`, a bundle for Google Play), which may take updates over the air, and `rocx build --ios`
an app for the simulator. See `native/README.md`, `spike/one-runtime/REPORT.md` and
`examples/pomodoro`.

## Repository layout

| Where | What |
|---|---|
| `rocx-cli/` | rocx itself, in Roc on the CLI platform: the command (`main.roc`), the transpiler (`Transpile.roc`), scoped styles (`Styles.roc`), routing (`Routes.roc`), the build (`Build.roc`) and its warning when the browser's copy reaches server-only code (`ServerOnly.roc`), stories, error remapping (`Remap.roc`), `rocx fmt`, `rocx dev` (`Dev.roc`; `SiteDev.roc` for `just dev`), `rocx check --sql` (`CheckSql.roc`), `rocx check --fix` (`Fix.roc`, making the rewrites `Retired.roc` keeps beside its rules for removed APIs), `rocx test` (`AppTests.roc`, `StoryPages.roc`), an app's wasm and the engine's it runs over (`AppWasm.roc`), static files named by their content (`Hashed.roc`, `Address.roc`), `rocx build`'s release (`Release.roc`), image (`Image.roc`), static copy (`Static.roc`) and phones' apps (`Phone.roc`, `Android.roc`, `Ios.roc`, `Native.roc`), their settings and updates (`Mobile.roc`, `Updates.roc`), `rocx run` (`Run.roc`), what a page loads made smaller for them (`Minify.roc`, `Shake.roc`), `rocx new` (`New.roc`), `rocx agents` (`Agents.roc`), `rocx render` (`Render.roc`), `rocx lsp` (`Lsp.roc`, with `Lowered.roc`), the help and the steps' look (`Help.roc`, `Term.roc`), versions and `rocx upgrade` (`Versions.roc`), the hosts and compiler it builds with (`Hosts.roc`), a release's notes and the docs site's stamp of its version (`Notes.roc`), and the docs site's generated modules (`Site.roc`, `SiteSources.roc`, `SiteReference.roc`, `Playground.roc`). Built into `bin/rocx`. `rocx-cli/rocx.mjs` lets the JavaScript tests call its functions by name (`rocx internal`) |
| `cli/` | The command-line platform rocx runs on: its Roc modules (`cli/platform`: output, files, commands, a watched directory tree, signals, HTTP to a local server, a WebSocket, an app's wasm cut by page, and `Events.next!`, the one wait) and its Rust host (`cli/host`); see its README |
| `split/` | rocx-split (D-226): the crate that cuts an app's browser wasm by page, into main and a chunk for each set of pages, reading and writing wasm with code of its own. `cli/host` is built with it (`Wasm.app!`), and `rocx build` calls it; `cargo run --manifest-path split/Cargo.toml -- --help` tries it on a module by hand |
| `agents/` | What rocx tells coding agents (D-108): `block.md`, the block `rocx agents` writes into an app's AGENTS.md, and `guide.md`, the guide it points at (`.rocx/agents/guide.md` in an app). Both ship with each version |
| `server/` | The server platform: native Roc in a Rust host (tokio, hyper, Postgres or SQLite, plugins, channels, actors, `Kv`); see `server/README.md`. Its copies of web/platform's shared modules aren't committed: `just setup`, every recipe and every build write them |
| `web/` | The browser platform: the modules components are written with (`Html`, `Solid`, `Router`, …) and HTTP's (`Server`, `Endpoint`, `Channel`, `Events`, `Middleware`), which the server platform shares; its host (`web/host`: rocx-engine built for wasm32, a wasm of its own that each app's runs over, D-279), Roc's memory there and on the phones (`web/memory`), and the page's side, `engine.js` and `start.js`; see `web/README.md` |
| `packages/` | The ecosystem. Each package has a README and a page on the docs site (dbcheck's part is on the database page), and a `PROPOSALS.md` of what it waits on when it waits on something. A package whose modules use the server platform names it in its `main.roc`, with a `browser.roc` beside it for what the browser's half sees |
| `packages/charts` | Bar, stacked bar, line, stacked area, multi-line, sparkline, donut, scatter and heatmap charts, styled by custom properties or coloured by their data: the arithmetic in plain Roc (scales, round ticks, SVG paths, in `Dec`), the components copied into each app |
| `packages/forms` | Zod-like schemas: one for the page and the endpoint, issues shown in place, `LiveForm` |
| `packages/time` | One `Date` (a day: ISO text, days since 1970, days and months added, compared), a form's field and JSON's text, and a moment as ISO 8601, HTTP and email write it, in plain Roc |
| `packages/auth`, `stripe`, `jobs`, `email`, `push`, `flags`, `device` | Plugins: sign-in by mailed links and at providers, with sessions, middleware, two-factor sign-in, the app's users and their roles (`Auth.plugin`), payments and subscriptions through Stripe's Checkout and Customer Portal or the app's own billing page, its webhook kept in step (`Stripe.plugin`), jobs and cron in the app's database (`Job.plugin`), email over SMTP or the dev mailbox (`Email.plugin`), Web Push (`Push.plugin`, `<PushButton>`), feature flags with overrides that outlive a restart (`FeatureFlags.plugin`), and the device: sound files from a handler (`AudioPlayer.plugin`), the phone's vibration (`Vibrator.plugin`), signals and lists kept on the device (`BrowserStorage.plugin`, `Storage.signal!`, `Storage.list`), an Android app's updates over the air (`Updater.plugin`, `Updates`), a plugin a feature |
| `packages/consent` | Asking before an app tracks people: a banner that works without a script, the answer kept in a cookie or on the account (`ConsentServer.plugin`), and third parties' scripts loaded only once their purpose is granted |
| `packages/oauth` | The app as its own OAuth 2.1 authorization server, for the AI apps and tools that act for its people (`OAuth.plugin`): its metadata, clients known by their metadata documents or registering, the token endpoint with PKCE and rotated refresh tokens, the consent page's parts and the check of an access token |
| `packages/ai` | Claude from the server, through Anthropic's Messages API: an answer whole (`Ai.ask!`), streamed to a page as it is written (`Ai.stream!`), read into a Roc type (`Ai.extract!`), a model that uses the app's functions as tools, packages/tools' `Tool`s (`Ai.run!`), and agents, each usable as another's tool (`Agent`); conversations kept exactly (`Message`), each turn's tokens on the log (`Ai.plugin`) |
| `packages/tools` | What a tool is, for a model to use (`Tool`, what it answers, `Content`, and any JSON, `JsonValue`), on no platform: packages/ai gives tools to Claude and packages/mcp serves the same tools over MCP |
| `packages/chat`, `slack` | Chat platforms behind one interface: a handler written once for a `Chat.Message` and its client's methods (`reply!`, `edit!`, `react!`, `working!`, `history!`, `download!`), in plain Roc; and a Slack bot (`Slack.plugin`), whose client has those methods and calls any of Slack's Web API, over Socket Mode or the Events API, with no SDK |
| `packages/openapi` | An app's endpoints as an OpenAPI 3.2 document, `Api.openapi`, which rocx writes from the routes and the handlers' types, and the route files that serve it |
| `packages/file-storage`, `crypto`, `qr`, `websocket` | Files in a bucket whose URL says where (S3, a directory, memory) with signed URLs; SHA-256, HMAC, HKDF, Base64, hex, percent-decoding and UUIDs (version 7 and 4) in plain Roc (and SHA-1 and Base32, for authenticator codes; RSA signatures and JSON Web Tokens checked); QR codes and `<QrCode>`; a WebSocket client (`ws://`, `wss://`) on the server's `Tcp` |
| `packages/admin`, `guard`, `intl`, `markdown`, `mcp`, `otel`, `posthog`, `presence`, `testing`, `video`, `virtual` | A Django-style admin for the app's tables (and the jobs console, a route tree an app mounts); rate limits and request guards; formatting and translations; Markdown with typed frontmatter; an MCP server; OpenTelemetry metrics, traces and logs; PostHog error tracking and events; who is here; test helpers; videos made of components, played live or rendered to MP4 and WebM; virtual lists |
| `packages/dbcheck` | What `rocx check --sql` checks rows with; apps don't import it |
| `packages/headless` | Chromium's headless shell driven from Roc, on the CLI platform: what `rocx render` films videos with; apps don't import it |
| `examples/` | Whole apps, each with its README and tests ([Examples](#examples)) |
| `templates/` | The app `rocx new` copies (`templates/app`), and its tests (`templates/test`) |
| `release/`, `flake.nix`, `nix/` | A release of rocx: what is built per target, the archives, `install.sh` (from `install.sh.in`) and its smoke test; the Nix flake, and the release it names (`nix/release.json`) |
| `benchmarks/` | Roc Solid's entries in js-framework-benchmark, and the script that measures them |
| `site/` | The docs site: pages in `routes/`, components in `Ui/`, demos in `Demos/`, real examples in `examples/`, its program in `main.roc` ([The docs site](#the-docs-site)) |
| `editors/` | The `.rocx` grammar, the VS Code extension and the Orca plugin |
| `engine/` | rocx-engine, the one engine every target runs (D-158): web/platform's hosted functions, signals, memos, effects, the document, navigation, actions, channels, and the server's render (its server mode, which writes the HTML). Rust with no std, one thread; what it can't do itself it asks of each target's `Platform` |
| `native/` | The phones' hosts, an experiment (`README.md`: how they work and run; `DESIGN.md`; the screen they were built on, `phone-hello`): rocx-native (`core`: the renderer and services under rocx-engine: CSS, layout, motion, SVG, HTTP), what the app's `app.wasm` runs over there, in an interpreter (`module`, `bridge`, D-267, D-279), Android's shell (`android`), iOS's (`ios`, Rust and objc2, on the simulator), and a Mac runner (`mac`) that renders without drawing, for tests |
| `test/`, `web/test/`, `site/test/`, `server/test/` | Tests: the transpiler (its corpus, `test/transpile/`), what `rocx generate` writes (`test/generate/`), routing and `rocx` commands; the browser platform; the docs site in a browser; the server platform |
| `spike/` | Experiments' write-ups and designs (a `README.md`, `DESIGN.md` or `REPORT.md` each); the code an experiment had is in git's history, at the commit its write-up names |
| `ARCHITECTURE.md`, `DECISIONS.md`, `TODO.md` | How the pieces fit now, why things are as they are (D-001 onward), and work still to do |

## The docs site

`site/` is a Roc Solid app and uses everything above. Its pages, in `site/routes`, are Roc Solid's
front page (`/`) and four parts: rocx (`/rocx`, `/syntax`, `/components`, `/routing`, `/calls`,
`/safety`, `/tooling`, `/changes`, `/showcase`), the platform (`/platform`, …), the ecosystem (`/ecosystem`, and a
page for each package: `/ecosystem/charts`, …), and the examples (`/examples`, and a page for each
app); and the playground (`/playground`), one page. `site/main.roc` is its program.

- **Design.** `site/static/site.css` holds the tokens (`:root`: neon on near black, always dark;
  colours, one type scale and one space scale, radii, glow) and the base styles (elements only, no
  classes). The components in `site/Ui` (`PageHero`, `Button`, `Feature`, `Demo`, `Topbar`,
  `Sidebar`, …) and the demos in `site/Demos` each have their own scoped `<style>`, and the
  components have stories, which `just dev` shows at `/__rocx/stories` (`Ui/Tokens.rocx` shows the
  tokens). Pages are written with these components, not with site-wide classes; what only one page
  needs is in a `<style>` at the top of its file.
- **Demos.** Each demo in `site/Demos` is on the page that shows it: a counter, a to-do list, a
  shelf and a bag sharing a store, a planner whose plans are dragged between days, Snake, and a flock
  of birds, frame by frame, with sounds (files in `site/static/sounds`, made by `site/sounds.mjs`,
  played with `Audio.play!`). The docs' prose and code listings are inside `<NoHydration>`, so the
  browser downloads no code for them.
- **Code it shows.** A page shows the repository's own files, not copies of them: each example in
  `site/examples` beside the Roc rocx wrote for it, and the parts `site/sources.json` lists. A part
  is a name, a file and what to show of it: the whole file, its first lines, definitions by name, or
  the lines found by how they start (each start finds the next line that starts with it):

  ```json
  { "name": "signals_rename", "file": "web/test/app/Profile.rocx", "pick": ["rename! = || {", "_ = Api.rename!", "refresh!(user!)", "}"] }
  ```

  A page shows it as `Sources.signals_rename`. `rocx-cli/SiteSources.roc` says what each key does.
  Changing what a page shows is an edit to `site/sources.json`, which rebuilds no rocx.
- **Building.** `site/build.mjs` builds it: `.rocx` to `.roc`, and `site/Generated/Sources.roc`, the
  code the pages show (both by `rocx site prepare`); the browser's wasm (`app.wasm`, from the copy
  in `site/build/client`); the server, native; then it measures the wasm. `just site` then writes
  the static copy with `rocx build --static` (from that build, `--built site/build`): every page
  the server answers, into `site/dist`, with what the demos ask for besides
  pages (the shout's words, `/openapi.json`, `/openapi.html`) as files: a copy of the site that is
  only files and still works. Most demos need no server, because the server rendered their answers
  as the site was built. A demo that sends or follows something (the planner's moves, the lobby's
  channel) says that no server answers.
- **Playground.** `/playground` runs a component you write, with no server (D-200). The page
  transpiles `App.rocx` on each keystroke in the site's own wasm (the transpiler is rocx's,
  `rocx-cli/Transpile.roc` and the seven modules it imports, which `rocx site prepare` copies into
  `site/Generated/Syntax`), and hands the Roc it makes to `<roc-playground>`
  (`site/static/playground-files/element.js`). The element compiles it in a worker with the pin's
  Roc compiler built as wasm (a progress bar while it downloads), and runs the app in a frame of
  its own. `rocx site prepare`
  (`rocx-cli/Playground.roc`) puts beside the element what it loads: the compiler (`just setup`
  builds or downloads it beside `roc`), the two images it links with (`roc build --wasm-images`),
  web/platform's sources and `engine.js`. A pin with no compiler built as wasm leaves them out,
  and the element says so.
- **Under a path.** `node site/build.mjs --base=/rocx/` builds it for a host that serves it under a
  path, as a GitHub project site would: every URL in a page begins with it.
- **Version.** The bar at the top says which version of rocx the site describes, from git as it is
  built (`site/Generated/Version.roc`, which `rocx site prepare` writes): `rocx 2026.11.29` built
  from a release's commit, `master, 114 changes after 2026.11.29` after one, `version unknown` without
  the history and tags to say. It links to `/changes`: what those changes mean for an app, as the next
  release's notes will say it (D-187).
- **Publishing.** `just deploy-pages` publishes `just site`'s output to https://roc-solid.github.io/
  as the one commit of the `main` branch of Roc-Solid/roc-solid.github.io, force-pushed: `site/dist`
  alone, no source. It refuses a dev build, and any file that holds a private path. `just deploy-rack`
  puts [Rack](examples/rack) beside it, at https://roc-solid.github.io/rack/: the web copy, the APK and
  the updates its installed apps look for. Each leaves the other's files as they are.
- **Developing.** `just dev` (`rocx site dev`) builds with Roc's dev backend on each save and
  restarts the server, and open pages reload. An edit to rocx itself builds rocx again, and the loop
  goes on in the new one.

## Tests

```sh
just test
```

- `test/transpile/` is the transpiler's corpus: each case a `.rocx` file covering a part of the
  syntax (holes, `if`, `match` and `.map` in holes, every family of attribute, handlers, components
  and their props, `<style>`, variants, stories, `<NoHydration>`, and each refusal), with what rocx
  writes for it beside it: its `.roc` or its `.error` (file, line, column and reason), the browser's
  copy where it differs (`.client.roc`), what else the transpiler says of it (`.module.json`) and
  what rocx check says it uses that is gone (`.retired`). A case's options (a dev or a release
  build, other modules' views and contexts) are its `.options.json`. `test/generate/` is what `rocx
  generate` writes in `Generated/` for `test/e2e/app` and for `templates/app`. `test/corpus.mjs`
  (`just corpus`) checks both against what this tree's rocx writes, as `just conformance` does
  pages; `just corpus --record` records them again for a change to what rocx writes, and the diff is
  reviewed as the change. `test/routes.test.mjs` covers routing, and `test/e2e.test.mjs` builds an
  app with routes and checks where a type error is reported. Other files in `test/` cover `rocx
  check`, `rocx check --sql`, `rocx dev`, `rocx new`, `rocx agents`, `rocx lsp`, the phones' builds
  and `rocx run` (with stand-ins for Android's and Apple's tools), versions and the install (an
  installed rocx's build split by page, and refused where the install has no linker), `rocx build
  --static` (a copy served as files and used in a browser) and `--image`, photos' copies
  (`enhanced:src`), static files named by their content, a package's components copied into an app,
  stories, styles, formatting, content, that no package is copied into an app by hand, and that no
  refusal of a removed API has outlived its two releases (`test/retired.test.mjs`, D-188).
- `roc test` runs every Roc module's `expect`s: rocx's own (`rocx-cli/main.roc`), the site's
  (`site/main.roc` imports the platform's modules, the pages and their components, the demos' rules,
  the highlighter) and each package's (`packages/<name>/main.roc`).
- `web/test/platform.test.mjs` builds components on the browser platform, renders them in Node as
  the server does (the engine's server mode: the same wasm over an engine built with web/host's `render`
  feature), then hydrates and uses them in a browser: signals, `if`, `match` and `.map` in holes,
  boundaries, contexts, documents, memory. `web/test/navigation.test.mjs` covers navigation in place, on each of an app's roots: the one with the route table, the paged one, and the paged one with its wasm split by page (D-226: the loader, and the render check).
  Before them, `cargo test` runs `web/memory`'s own tests (a run that unwinds freed, a box handed
  over still held).
- `just test-engine` runs the engine's own Rust tests, with the features the phones and the server
  build it with (`cargo test` in `engine/` with `--features std`, then `std,render` for the
  hydration tests, then `server`). Its behaviour is tested with no browser and no app
  (`engine/src/tests/`): a stand-in for the app's Roc, in Rust, sends the markup and calls the
  hosted functions as web/platform's Roc does, and each test mounts it as a phone or a browser does
  (or claims a server's render of it), clicks, types, answers its requests, then reads the document,
  the ops a browser is sent and the runs. Those tests cover text and attributes, events, keyed rows
  (js-framework-benchmark's cases: append, insert, remove, swap, replace all, a pick), `if`, `match`
  and `.map` holes, templates, hydration, boundaries, effects and their cleanups' order, timers, and
  memory. A fix in the engine starts with its failing test there. Then the hosts' (`cargo test` in
  `server/host` and in `cli/host`: a socket's read given up on losing no bytes, plain and over TLS,
  the proxy a request takes, the log's settings, `Kv`, `.env`'s parser, photos' copies, the scripts'
  version; the CLI's HTTP client and WebSocket), the splitter's (`cargo test` in `split/`, D-226:
  modules made for the tests, cut and run in Node where there is one: a page from main and its own
  chunk, calls between files, data moved at its address, the plan's proof, mounted trees' lists),
  and the phones' (`cargo test -p rocx-native -p rocx-bridge` in `native/`: the projection, CSS,
  layout, what runs an app's wasm, updates). A host's library defines `main` for Roc, so a test
  build leaves it out, and links with no app, as nothing the tests run calls into one.
- `just lint-rust` checks first that every crate is formatted (`just fmt-rust --check`: rustfmt by
  `rustfmt.toml`, the glue left as `just glue` writes it), then runs clippy on every crate, as each
  is built: rocx-engine with the server's features, the phones', its tests' (`std`, alone and with
  `render`) and a browser's (on wasm32: every feature, none, and the tests' `render`), the hosts
  (server/host with every database engine and with SQLite alone, cli/host, web/host and web/memory),
  the splitter, native/'s crates, here and for Android and the iOS simulator when their targets are
  installed (Android with its NDK, iOS on macOS; it says which it skipped), and their tests. rustc's
  warnings and clippy's default lints are errors; the recipe holds the few allowed everywhere, each
  with why, and a lint allowed in one place says why there (`reason = "…"`). An unsafe block without
  a `// SAFETY:` comment saying why it is sound is an error too, but in the glue. It isn't part of
  `just check` (a worktree's first run builds the crates' dependencies for clippy: a minute or more,
  and 1.5 GB); a change to Rust runs it.
- `just conformance` (`test/conformance/`) runs web/test's pages step by step on each target: the
  browser on the engine in Chromium and in Gecko, and the phone's engine through
  the phones' runner (`native/mac`, on macOS or Linux), comparing the documents after each step with
  the recorded reference (`test/conformance/reference/`) and listing what differs; `--check` fails
  on a difference. The reference is runtime.js's documents, from master's last commit before D-158,
  for every page it rendered; a page changed since is recorded again from the engine (`--record
  --pages <page> --targets web-engine`), its diff reviewed as the change it is. `just measure`
  (`benchmarks/measure/`) measures two trees side by side (downloads, render times,
  js-framework-benchmark).
- `site/test/site.test.mjs` builds the docs site, starts its server, hydrates every page strictly and
  uses every demo in a browser (the game with real keys), and checks the version its bar says
  against git. It compares every page the server renders
  with the site's browser half rendering it in Node (the same engine, in wasm), byte for byte
  outside its `<NoHydration>`s, both natively and as the files GitHub Pages serves, and every page
  rendered from main and its own chunks alone with the wasm in one file rendering it (the render
  check, D-226). `just test-site` then runs the site's stories as tests (`rocx test site`, D-224),
  each page opened in Chromium too (`--browser`, D-258).
- `server/test/server.test.mjs` calls a small app on the server platform over HTTP: crashes and
  memory, streams, pages of components and, with `DATABASE_URL` set (`just db`), Postgres,
  transactions, migrations, jobs, cron, email over SMTP, live rooms, actors across a restart, and a
  graceful stop. `server/test/sqlite.test.mjs` does the same database, jobs and cron tests on SQLite
  and on Turso, which need no database server. Beside them: the app's context
  (`context.test.mjs`), `--env-file` (`envfile.test.mjs`), commands (`cmd.test.mjs`), other apps'
  server halves (`wasm.test.mjs`), and the host's entries from Roc
  (`host-entries.test.mjs`, which also checks that `server/platform/Host.roc` declares
  web/platform's hosted functions as web/platform's `Host.roc` does). The server host's own Rust
  tests are `just test-engine`'s. A server those files start (`server/test/servers.mjs`) that
  doesn't say it listens, or doesn't stop, within 30 s (times `ROCX_TIME_SCALE`) is killed and
  fails its test, and none outlives its file, so a stuck server fails a test rather than hold the
  run. No server a test starts inherits `DATABASE_URL` (`test/repo.mjs`'s `start`, which
  test/e2e and the site's tests use too, leaves it out): a test names a server's database
  (`--database-url`), so a SQLite app's tests pass with `DATABASE_URL` set as without.
  `server.test.mjs` gives its app, which is Postgres's, the variable on purpose.
- `packages/testing/test/` tests that package's helpers against an app it builds; posthog, slack,
  and the guard, flags, push, auth, oauth, consent, stripe, ai, video and websocket packages' examples, have tests of their
  own (stripe's against a stand-in for Stripe's API, ai's against one for Anthropic's Messages API,
  slack's against one for Slack's Web API and Socket Mode, video's running `rocx render`,
  websocket's against a WebSocket server written in the test);
  packages/headless's drive Chromium from a Roc program (the DevTools protocol, which Gecko doesn't
  speak: Chromium alone there). `just test-server` runs every `packages/<name>/test/*.test.mjs` and
  `packages/<name>/example/test/*.test.mjs` git tracks, so a new package's tests run with it. A server
  they start (`startServer`) doesn't inherit `DATABASE_URL`: its database is the one the test gives
  it, so a SQLite app's tests pass with `DATABASE_URL` set as without.
- An app's tests that do things are Roc (D-218): modules under its `test/` define them
  (`Test.define`), and `rocx test` runs them in the app's server under `--test`, with every
  component's story after them (D-224: its page asked for, and its `test`'s `expect`s over its own
  part of it), and with `--browser` each story's page in Chromium, hydrated strictly with no error
  or warning on its console as it loads (D-258). The examples' run in `just examples`, and every package's example's in
  `just test-server`, with `--browser` where the browser tests run in Chromium (the Justfile's
  `story_browser`). What needs clicks in a real browser, a stream read as it comes, things done at
  the same time or the server started differently stays in each app's `test/*.test.mjs`.
- `test/release-notes.test.mjs` holds `rocx release-notes` (a release's notes) to a range pinned at
  both ends (v2026.11.29 to a later commit, `test/release-notes/`; `ROCX_RECORD=1` writes it again
  after a change to the notes' shape), and today's `Retired.roc` to the notes up to HEAD. It needs the
  repository's history and tags, which CI's checkout has; a clone without them skips it.
- `templates/test/template.test.mjs` makes an app with `rocx new` (from `templates/app`), for
  each database (SQLite, Turso, and Postgres with `DATABASE_URL`), checks it (`rocx check`,
  `rocx check --sql`, `rocx test`), then builds and starts it and signs in as people do, in a
  browser too on SQLite.
- `release/test-install.sh` (`just release-test`) installs a release from its own archives and
  takes a first app from `rocx new` to signed in, its wasm cut by page by the install's own linker
  (`bin/zig`), with nothing but the install on PATH, then makes an update over the air for an Android app of
  it (D-277), and its APK where the Android SDK and Java are: the release workflow's smoke test.

Every browser test runs in both engines a person may browse with: Chromium, and Gecko (Firefox,
Zen). A test is written once, in a suite `eachEngine` makes for each engine (packages/testing's
README, "In a browser"); a test that needs what only one engine's automation can do says so and
stays in it (packages/headless and `rocx render`, which speak Chromium's DevTools protocol). The
tests drive Chromium's headless shell over the DevTools protocol and Gecko, headless, over WebDriver
BiDi, with no npm dependencies (web/test/browser.mjs): `$CHROME` and `$GECKO`, or the ones Playwright
keeps in its cache (and Zen or Firefox where they are installed). `ROCX_ENGINES=chromium` (or
`gecko`) runs one engine's; both run when it is unset. Without a browser its tests are skipped, and
the run says so once. In CI (`CI` set), or with `ROCX_BROWSERS=required`, a missing browser fails
the tests instead (`ROCX_BROWSERS=optional` lets them skip), so a browser install that broke can't
leave CI green. A tab is 800 by 600 in both, its pages in light with motion, and a click waits for
its element to hold still and presses the middle of its first box that is it (a link may wrap). A
test waits for what it checks, not for time: a page's `wait` polls until its expression holds (a
poll a load cut off is polled again), and a demo that runs every frame is followed frame by frame
(site.js's `rocx:frame`, and the runtime's `frameWanted`), however long a slow runner's frames take.

**CI** (`.github/workflows/ci.yml`) runs eight jobs side by side on every push to master and every
pull request, on GitHub's Linux runners on arm64, with the fork's compiler prebuilt for them:
`just check` and `just glue-check`; `just site`; `just test-rocx`, `just test-web` and `just test-site` (each with Chromium and Firefox);
`just test-server` (with a Postgres); `just test-engine`, `just lint-rust` (Android's and iOS's
crates for this machine only: the runners have neither target) and `just conformance --check`; and
`just examples`. Each job sets up with `.github/actions/setup`: Rust at the Justfile's `rust_version`, and
`bin/rocx` with its CLI host from a cache keyed on what they are built from (the fork's commit,
Rust's version, `rocx-cli/`, `cli/`, `split/` and the packages rocx imports), so only a change to those builds
them again. Every download in it and in `just setup` (just, the compilers, Zig, the glue spec, the
browsers) is tried again on a network error, and checked before it is unpacked, so a network blip
doesn't lose a job. After `just check`, it times checking (`just check-times`: each example's and the site's
`rocx generate` and `rocx check`, with no cache) into the job's summary, against the last green
master run, and warns when a check got slower by half. After `just site` and `just examples`, `just
sizes` puts each app's browser download, raw and compressed, in the job's summary against master's
last run: information, never a failure. A scheduled workflow (`.github/workflows/compiler-bugs.yml`,
weekly and by hand, on macOS) runs `just compiler-bugs`: each compiler bug's repro with the
fork and with upstream's newest nightly, saying which of the fork's fixes upstream has. A change to `roc_fork_commit` in the Justfile needs its compilers published first, on the machine
with the fork: `just setup` (the Mac's), `just roc-fork-linux` (Linux's on arm64, cross-built by
Zig; `just roc-fork-linux x86_64` too, for a release), `just publish-roc-fork`, then the SHA-256s it
prints in `roc_fork_sha256_<platform>` and, for the compiler built as wasm (the docs' playground's),
`roc_fork_sha256_wasm`.

**Releases** (`.github/workflows/release.yml`) run on a tag a maintainer pushes, a date
(`v2026.11.25`). It builds what each target needs (`just release-hosts`, on Linux and on a Mac) and
the phones' half, which an installed rocx builds Android apps with (D-277: `just release-hosts android`),
packs the archives with the fork's compilers and a linker each (`just release-compilers`, `just
release-linkers`, `just release-pack`; each archive has the platforms, the packages, their READMEs
and `DECISIONS.md`, which they cite, and `bin/zig`, its target's Zig binary, which an installed
rocx links an app's browser wasm with to cut it by page, D-226), and
writes the release's notes (`bin/rocx release-notes --version <v> --from <the tag before> --to
<the tag>`: what an app may still have that rocx refuses now, with what to write instead, and the
decisions made since the release before). It installs each archive and takes a first app to signed
in (`release/test-install.sh`) on macOS and in bare Alpine on arm64 and x86_64, then publishes the
GitHub release with those notes and commits the `nix/release.json` the flake reads. Run by hand, it
is a dry run that publishes nothing, and its pack job's summary shows the notes the commit would
get.

## License

MIT: see [LICENSE](LICENSE). A release's `NOTICES` lists the licenses of what its binaries are
built from.
