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
  WebAssembly and linked with rocx-engine, the Rust engine that keeps their signals and their
  document, and a small script applies its changes to the page. The same engine renders pages on
  the server and runs them on phones (an experiment).
- **The ecosystem**: packages any app can use, in `packages/`. Sign-in (mailed links, Google,
  GitHub, OpenID Connect; users and roles), payments, subscriptions and a billing page through
  Stripe, Claude from the server (streamed answers, typed answers, the app's functions as tools,
  agents as tools), charts, forms, Markdown, intl, an admin, guards (rate limits, feature flags),
  jobs and cron, email, MCP, presence, Web Push, OpenTelemetry, PostHog error tracking, storage
  (S3, files, memory), crypto (UUIDs too), QR codes, audio, vibration, testing helpers, virtual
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

One command puts rocx, the Roc compiler it builds with, and both platforms prebuilt into
`~/.rocx` (macOS on Apple silicon, Linux on arm64 or x86_64), with no Rust, Zig or Node:

```sh
curl -fsSL https://github.com/Roc-Solid/rocx/releases/latest/download/install.sh | sh
```

It checks each download's SHA-256, adds `~/.rocx/bin` to your shell's PATH (`sh -s --
--no-modify-path` doesn't), and says how to remove it all (`rm -rf ~/.rocx`). With Nix: `nix profile install
github:Roc-Solid/rocx`, or `nix run github:Roc-Solid/rocx -- new my-app`. The releases, each with its notes and checksums,
are on [GitHub](https://github.com/Roc-Solid/rocx/releases); the first is 2026.11.29.

### A new app

```sh
rocx new my-app          # asks which database: SQLite (the default), Postgres or Turso (--db to say)
cd my-app
rocx dev                 # http://localhost:8080, rebuilt and reloaded as you save
rocx build               # dist/: the server and what it serves, to deploy (--image: a container image)
```

The app signs people in from the start (packages/auth: a link by email, Google and GitHub once
their keys are set, and under `rocx dev` any address at once; two-factor sign-in for those who turn
it on), keeps its users in its own table,
refuses other sites' posts, sends guard's security headers, and limits the sign-in mail. Its
`README.md` says what to change first, and how to test it (`rocx test`), deploy it (`rocx build`,
behind a TLS proxy, or `rocx build --image`) and upgrade it (`rocx upgrade`). It names its version of rocx
in `.rocx-version` (commit it) and reaches the platform through `.rocx`, a link rocx makes
(gitignore it). Its `AGENTS.md` holds rocx's rules for coding agents, in a block `rocx agents`
rewrites as rocx changes, pointing at `.rocx/agents/guide.md`, the guide for the version the app
builds with; its `CLAUDE.md` imports `AGENTS.md` (D-108).

### From a clone

To work on Roc Solid itself:

- macOS or Linux, with `git`, `curl` and [`just`](https://github.com/casey/just) (and `python3`
  when `just setup` downloads Zig: it reads Zig's checksum with it).
- Zig 0.17.1 and Rust 1.85 or newer, with Rust's `wasm32-unknown-unknown` target (the browser's
  host is Rust, built for it; Zig makes it the object Roc links, and builds the Roc fork). If the
  ones on your PATH (from Nix, say) match, they are used, and `just setup` adds the wasm32 target
  with `rustup` when it is missing; otherwise it downloads them into `.tools/`.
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
| `just setup` | The toolchain into `.tools/` (Zig and Rust if need be, the pinned Roc nightly, the Roc fork), then `bin/rocx` |
| `just dev [port]` | The docs site at http://localhost:8080: its native server answers each page; it is rebuilt, restarted and reloaded on save |
| `just check` | Checks formatting and that no package is copied into an app by hand (`test/no-copies.test.mjs`), then type-checks the site's two programs (errors at `.rocx` lines) and every example's (`just examples-check`), and lints them |
| `just test` | Everything, in four parts: `just test-rocx` (the transpiler, routing, the `rocx` commands, every Roc module's `expect`s), `just test-web` (the hosts' shared memory, `web/memory`; the browser platform in Node and in both browser engines; the docs site in both), `just test-server` (the server platform, the packages' own test suites and examples, packages/headless, and `rocx new`'s template on each database), `just test-engine` (rocx-engine's and the phones' Rust tests) |
| `just examples [name…]` | Builds, checks and tests every example app, or the ones named |
| `just examples-release [name…]` | Every example app and package example as it is deployed: `rocx build`, then its tests against a server built `--opt=speed` (`ROCX_TEST_OPT=speed`), where compiler bugs a dev build hides show. Run it before a compiler pin bump |
| `just fmt` | Formats the Roc in every `.rocx` file and hand-written `.roc` file |
| `just db` | A Postgres in Docker for the server platform's Postgres tests; prints its `DATABASE_URL`. SQLite apps need none |
| `just site` | The docs site as static files in `site/dist`, every page as its server renders it |
| `just deploy-pages` | Builds that and publishes it to roc-solid.github.io (maintainers) |
| `just compiler-bugs` | Runs each Roc compiler bug rocx has met, with the nightly and with the fork |
| `just compiler-bugs-upstream [tag]` | Each of those bugs with the fork and with upstream's newest nightly (or one named): which of the fork's fixes upstream has (a weekly CI workflow runs it) |
| `just grammar-check`, `just vscode-extension`, `just orca-plugin` | Editor support (see [In an editor](#in-an-editor)) |
| `just example-apps`, `just example-shots`, `just db-bench` | Measure the example apps, take their screenshots and run the SQLite-against-Turso benchmark, for the docs' examples pages |
| `just conformance` | The same pages, step by step, in the browser and on the phone's engine, their documents compared with a recorded reference ([Tests](#tests)) |
| `just js-bench` | Roc Solid in js-framework-benchmark: builds its entries into the benchmark's clone and measures them beside other frameworks, into `site/js-framework-benchmark.json` ([`benchmarks/jsframework`](benchmarks/jsframework)) |
| `just check-times` | How long checking each example and the site takes, as CI measures it |
| `just sizes` | Each app's browser download (wasm and start.js, raw and compressed) as `just examples` and `just site` built it, as CI reports it |
| `just next-decision` | The next free DECISIONS.md number, from master, every branch and every worktree (AGENTS.md says when to run it) |
| `just release-hosts`, `release-compilers`, `release-pack`, `release-test` | A release of rocx, in `release/out/`: what is built per target, the fork's compilers, the archives with `install.sh`, and an install of them tested (the release workflow runs these) |
| `just roc-fork-linux [arch]`, `just publish-roc-fork` | Cross-build the fork's compiler for Linux, and publish the compilers built here for `just setup` to download (maintainers, with the fork) |
| `just rocx-bootstrap` | Builds `bin/rocx` from nothing, without Node (`just setup` runs it when needed) |
| `just glue` | Regenerates the platforms' glue after a change to a platform's header |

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
  SQLite, packets looked up by barcode in Open Food Facts, recipes, targets worked out from a
  profile, and trends charted.
- [`rack`](examples/rack): Rack, a score keeper for letter-tile word games, with no server. Each
  move typed onto its own board and scored as it is typed, in Polish or English tiles, usable by
  keyboard and screen reader; the players, the game in progress and the games played kept on the
  device (packages/local), so it runs as a static copy in a browser (`rocx build --static`) and as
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

Every `.rocx` file is made of components, written with the platform's `Html` module
(`import pf.Html`). A component is a type whose `view` (or `view!`) is a function from props to
`Html` (`Card := [].{ view = |{ title }| <h2>{title}</h2> }`, one of several a file may define), and
`<Card title="Hi" />` calls it. A plain function that makes markup is called in a hole,
`{badge({ count: 3 })}`, never written as a tag (D-169). The same component runs on the
server, which renders it to HTML, and in the browser, which hydrates it. Pages, layouts and the
error page are components too. So a page can put a component wherever it wants one, as
`<Todos first={…} />`, and wrap it in the contexts it provides.

A component is **pure** or **effectful**, and Roc checks which:

- An **effectful component**, `view!`, may make signals, read a context or read an endpoint. It
  runs once, where it is rendered (rocx writes the call as
  `Html.component(|| Counter.view!({ start_value: || 3 }))`). Its props are **getters**, as Solid's
  props are: you write `start_value : I64` and `|{ start_value }|`, and each place that reads
  `start_value` reads the current value. A hole that reads a prop is patched when the prop changes,
  and the component itself is kept.
- A **pure component**, `view` (no `!`), can't do any of that. It makes markup from its props,
  which are plain values, and it is called where it is written
  (`Heading.view({ id: "why", children: […] })`). When it is given a value that changes, its call
  becomes a hole of its own and runs again. Its holes may still read accessors it was given.

rocx writes whichever call fits, so a component's callers don't change when it changes
from one kind to the other. The docs site's
[components page](https://roc-solid.github.io/components) covers all of this with live demos.

### Styles

A `<style>` inside a component's block, beside its definitions, styles that component's markup and
nothing else, as in Svelte. rocx gives each element written in the block a class named after the
component (`rx-49lxy6`) and adds it to each selector: `.card .title` becomes
`.card.rx-49lxy6 .title:where(.rx-49lxy6)`, one class more specific than written. Two components'
`.card` rules never meet, even in one file, and a component's styles don't reach into the
components it renders.

```roc
Counter := [].{
	view! = |{ start_value }| <div class="counter">…</div>

	<style>
		.counter { display: flex }
		.counter.negative output { color: crimson }
	</style>
}
```

- A page or a layout has no block, so its `<style>` goes at the top level of its file and covers
  the whole file.
- `:global(…)`, `.a :global .b` and `:global { … }` are left as written. A component's
  `@keyframes` are its own; name one `-global-name` to share it.
- A file may define several components (`Stepper := [].{ … }`), and `<Stepper />` calls the file's
  own.

rocx puts every `<style>` into one stylesheet, `Generated/Styles.roc`. The root layout puts
it in its `<head>` with `{Styles.style}`, which renders a
`<link rel="stylesheet" href="/rocx/styles-<hash>.css">`. The file is written beside `start.js`,
named by a hash of its content, so the browser downloads it once for every page, and the server
tells browsers to keep it for good (`cache-control: public, max-age=31536000, immutable`). A change
to any `<style>` gives it a new name. A build with no browser copy has nowhere to put the file, so
the stylesheet stays inline, in a `<style>`.

### Stories

A component's **stories** are the ways it looks, written beside it, as in Storybook: a
`<story name="Tip">…</story>` in its block, among its definitions.

```roc
Callout := [].{
	view = |{ kind, title, children }| <aside class={"callout callout-${kind}"}>…</aside>

	<story name="Tip">
		<Callout kind="tip" title="Name holes by what they hold"><p>…</p></Callout>
	</story>
}
```

Each story becomes a definition in its place (`story_tip! = |{}| …`), so every build type-checks it
against the component. Only a dev build has them (`rocx dev` serves them; `rocx generate --dev`
writes them into the code): a catalog at `/__rocx/stories`, with every story listed down the side and the one you pick in a frame
that can fill the window. A story the browser hasn't shown yet is marked new (a dot beside it, its
component and its part), and `N` opens the next one. The side's parts and components fold, and its
edge drags it wider. The browser keeps what it has seen, what is folded and the width. A story is
rendered as the app's own page at its path, inside the root layout, and hydrated. It can tell it is
a story by its path (`/__rocx/stories/…`).

An app's `stories/` directory holds modules of stories alone, such as drafts of a page side by side.
Only a dev build includes it, so nothing in it is published (`site/stories/Marks.rocx` holds Roc
Solid's marks together, as the pages draw them). Drafts to pick from go there too, until one is
picked.

Any stories can be compared side by side: the pin beside a story (or `P`) picks it, from any
component, and "Compare … side by side" (`C`) opens the picked ones. A story with a video in it
([packages/video](packages/video)'s `<Player>`) gets a transport: play and pause (`Space`), a frame
at a time (`←`, `→`), a scrubber, a speed and looping. Every video shown follows that one clock, so
videos side by side play in step, and Render copies the command that films them to MP4 and WebM
(`rocx render`).

### Packages with components

A Roc package can't hold components for a Roc Solid app directly. The compiler lets a package name
a platform only if it is the very one the app names, and a Roc Solid app is built for two
platforms. So a package keeps its components in a `components/` directory beside its `main.roc`.
When an app's header names the package by a relative path (`charts: "../packages/charts/main.roc"`),
rocx copies each component into the app (`Generated/charts/BarChart.roc`), where `pf` is whichever
platform that half is built for. In a `.rocx` file, `import charts.BarChart` imports that copy. Its
`<style>` joins the app's stylesheet, and the compiler's reports point at the package's own file.

```roc
import charts.BarChart
import charts.Format

<BarChart data!={rain!()} label="Rain each month" format={|mm| Format.num(mm, 0)} />
```

`packages/charts` is one: its `Scale`, `Band`, `Ticks`, `Path`, `Format`, `Ease` and `Keys` modules
are plain Roc, and `<BarChart>`, `<StackedBarChart>`, `<LineChart>`, `<StackedAreaChart>`,
`<Sparkline>`, `<DonutChart>`, `<ScatterChart>` and `<Heatmap>` are its components. A bar's, a
slice's or a band's `color` (any CSS colour) comes with the data.

## Syntax

A quick reference. The docs site's [syntax](https://roc-solid.github.io/syntax) and
[components](https://roc-solid.github.io/components) pages explain each item, and every example
there is a real file the build compiles.

### Markup

| You write | It means |
|---|---|
| `<tag attr="text" other={expr}>…</tag>` | An element. An attribute's `{expr}` must be a `Str` |
| `<input type="checkbox" checked?={bool} required />` | `?=` sets a boolean attribute when the value is true. A bare name (`required`) is always on |
| `<a rel??={str}>` | `??=` leaves the attribute out when the string is empty |
| `<li class="row" class:active={bool}>` | `class:name` adds the class when the value is true. All of them end up in one `class` |
| `<use xlink:href="#icon" />` | An attribute's name starts with a letter. Its namespace is rocx's (`on:`, `class:`, `style:`, `transition:`, `drag:`, `enhanced:`) or SVG's and XML's (`xlink:`, `xml:`, `xmlns:`), written as it is; any other (`bind:value`, `use:x`, `in:`) and `@click` are refused, with what to write instead |
| `<img enhanced:src={path} alt="…" />` | A photo of this site the server makes smaller copies of (D-125): once they are made (in the background, after the first page shows it), the page gets their `srcset`, a `sizes` and the photo's `width` and `height`; until then, its `src`. `loading="lazy"` unless `loading` or `fetchpriority` is written, and `decoding="async"` unless `decoding` is; a `src` or `srcset` beside it is refused. See the server's README, "Photos' copies" |
| `<h1 style:color={str}>`, `<span style:--size={str}>` | Sets one CSS property, or a custom property, joined with any static `style`. A value that could end the declaration, or that loads something (`url(…)`), is left out. Works in `Html.to_str` too (an email's colours) |
| `{expr}` among children | A **hole**: text (a `Str`, escaped), a number (its digits) or markup (`Html`), chosen by the expression's type. A value it can't show (a record, a `Bool`) is a compile error at its line |
| `{...expr}` | A **list hole**: a `List(Html)`, joined |
| `{# a comment }`, `<!-- a comment -->` | Nothing |
| `<StatusPill status={s} />` | A component: `StatusPill.view({ status: s })`, or `StatusPill.view!` when it is effectful, where `StatusPill` is a type with a view in its block (`StatusPill := [].{ view = … }`), in this file or imported. A tag that names no such type is refused: a plain function is called in a hole, `{status_pill({ status: s })}`. Children become a `children : List(Html)` prop; a function as the only child is the `children` itself (`<Repeat>`) |
| `<>…</>`, `<!doctype html>` | A fragment (`<></>` is empty markup); the doctype |
| `<script>…</script>`, `<style>…</style>` in markup | Their text as written, braces too, never with values in it |
| `<style>…</style>` beside a component's definitions | CSS for that component's markup only ([Styles](#styles)). A page's or a layout's goes at the top level of its file |
| `<story name="Tip">…</story>` beside a component's definitions | One way it looks, for a dev build's catalog ([Stories](#stories)) |
| `&amp;`, `&middot;`, `&#x2014;` | The character |

**Whitespace** follows HTML, as in Svelte, not JSX: each run of spaces, tabs and line breaks is one
space. Whitespace that includes a line break next to an element's own opening or closing tag is
dropped, while a space on the tag's line stays (`<b>Note: </b>`). Inside `<pre>` and `<textarea>`,
text stays as written. To write a literal `<`, `>`, `{` or `}` in text, use an entity or a string
(`{"<"}`).

**Where markup starts.** `<` starts markup only where an expression can begin (after `=`, `(`, `[`,
`,`, `=>`, `??`, a lambda's `|…|`, an `if (…)` condition, `else`, `return`, or first on its line), and
only when a letter or `>` follows. After a value on the same line (`a < b`), it is a comparison.

### Control flow in holes

In an effectful component, an `if`, a `match` or a `.map` in a hole is control flow: rocx reads its
branches before the compiler does, as Svelte reads `{#if}`. Each part it makes is made once and kept
while it holds, so the signals and the DOM inside it (focus, typing, a component's state) survive.

| You write | It means |
|---|---|
| `{if ready!() { <Panel /> } else { <p>Waiting</p> }}` | The part the true branch makes: made when the branch holds, kept while it does, and made again only when another branch takes over (Solid's `<Show>`). Each branch's own holes follow what they read. With no `else`, nothing shows otherwise. `else if` chains work, and text in every branch is a text hole |
| `{match card!() { Ok(card) => <Card card={card} />, Err(_) => <p>None</p> }}` | The part of the arm that matches, kept while it matches (Solid's `<Switch>`/`<Match>`). The arm's names (`card`) are getters: they read the newest value where the arm uses them. Guards (`Ok(n) if n > 3 =>`) work too |
| `{...rows!().map(\|row\| <li key={row.id}>{row.title}</li>)}` | A list's **rows**, one per `key` (Solid's `<For>`): each made once, moved with its key, dropped with it. The key goes on the row's root element and may be any value. It is required when the list changes (a row without one is refused at its line). The row's name reads its item's newest value, and a row is told its item changed only when the new one isn't `==` to the old, so one changed item of a thousand runs one row's holes |
| `{...rows!().map_with_index(\|row, i\| <li key={i}>…</li>)}` | A row per position: the row at index 3 stays, and its name reads whatever item is there now |
| `<Repeat count!={n!()} from!={first!()}>{\|index\| …}</Repeat>` | A row per index from `from!` (0 by default), with no list behind them (`import pf.Repeat`; `fallback` for none). Only rows that come into the range are made. With `on:viewport`, a virtual list ([packages/virtual](packages/virtual)) |

A row runs once where it is made, untracked, as a component does (Solid's `mapArray`), so it may
hold another `.map` or an `if`. A component at a row's root takes the row's `key`, and the key is
never passed to it as a prop; on a component anywhere else, `key` is refused. To
make a part anew for each value (Solid's keyed `<Show>`), map over a list of one, keyed by the value:
`{...[card].map(|one| <Editor key={one} card={one} />)}`.

**A warning to know.** A component whose body reads a prop once, as it runs (`shown = card` at its
top), keeps what it read then. Given a match arm's name or a row's item, which change while the part
is kept, it would show stale data. rocx warns at the call (and `rocx check` exits with 2),
and offers three ways out: read the prop where it is used (in markup, a memo or a handler), wrap the
read in `untrack!(|| card)` if one read is what you mean, or key the part by the value.

A list that reads nothing that changes, or one inside a `<NoHydration>`, is plain Roc: its rows are
made once and need no key.

### In a component

The names below come from `pf.Solid` unless the row says otherwise
(`import pf.Solid exposing [create_signal!, create_memo!, …]`).

**Signals and computations**

| You write | It means |
|---|---|
| `(count!, set_count!) = create_signal!(0)` | A **signal**: an accessor that reads it and a setter that writes it |
| `update!(count!, set_count!, \|c\| c + 1)` | The setter's function form (Solid's `setCount((c) => c + 1)`), in a handler: the function is given the value the handler's writes so far leave, so two in one handler add two. A plain read there (`count!()`) is the value before them, so `set_count!(count!() + 1)` twice adds one. It takes an optimistic value's pair too |
| `total! = create_memo!(\|\| …)` | A **memo**: a value computed from others, again when they change. Computed again to a value `==` the last, it tells no one (D-109), so its value must compare: data, not a function or markup (make those a plain function, `doubled! = \|\| count!() * 2`). One that reads an endpoint waits for it, and is read as a plain value |
| `filter! = create_memo!(\|\| todos!().filter)` | A **part of a value** (what Solid 2.0's `createStore` reads): a memo of it, so its readers run again only when that part changes (by `==`); `update!(todos!, set_todos!, \|s\| { ..s, filter: Done })` writes the whole |
| `is_picked! = create_selector!(picked!)` | A **selector** (Solid's `createSelector`): `is_picked!(row.id)` is whether `row.id` is what `picked!` holds, tracked by that key alone, so a pick runs the holes of the row it leaves and the row it comes to, not every row's |
| `untrack!(\|\| base!())` | A read that isn't tracked: what reads it doesn't run again when `base!` changes. In a component's body, where every read happens once, it says that is meant (`create_signal!(untrack!(\|\| start))`). A dev build warns in the browser's console about a tracked read there, once per place |
| `<ul class:dim={is_pending!(plans!)}>` | Whether a memo that is being read again (after `refresh!(plans!)`, or an action's result) is waiting for its new value, while the last one still shows (Solid 2.0's `isPending`). Always false on the server. Solid 2.0's `latest` (the last settled value) is the read itself: `plans!()` |
| `picks_context = create_context()`, `<PicksContext value={…}>`, `use_context!(picks_context)` | A **context** (Solid's): rocx names the provider after the definition. `create_context` is a definition at the module's top level, in a file with `import pf.Context` |

**Effects and timers.** An **effect** runs code with side effects after the page shows a change. None
of these run on the server.

| You write | It means |
|---|---|
| `create_effect!(\|\| room!(), \|room\| …)` | Solid 2.0's split effect: the first function is tracked, and the second runs with its result once the page shows it, and again after each change |
| `create_render_effect!(\|\| query!(), \|_\| set_page!(1))` | A render effect (Solid 2.0's `createRenderEffect`): its second function runs as soon as the first has, during rendering, not after the page is updated |
| `create_effect_with!(\|\| room!(), { apply, error })` | An effect whose failed first half calls `error` with why, instead of the nearest `<Errored>`; `error` answers `Ok({})`, or `Err(why)` to pass it on to the `<Errored>` after all |
| `on_cleanup!(\|\| …)` | Runs before the computation it is in runs again (an effect's next run), and when that computation or its component goes |
| `on_settled!(\|\| …)` | Runs once, in the browser, once the component is on the page (Solid 2.0's `onSettled`) |
| `stop! = set_interval!(1000, \|\| set_seconds!(seconds!() + 1))` | The browser's timer, run as a handler; `set_timeout!(ms, done!)` runs once. Each returns a function that stops it. It also stops by itself when what started it is cleaned up: its component goes, or its effect runs again |
| `Time.now_millis!({})` | The clock, in a handler, an effect or a timer; never while rendering, since markup made from it wouldn't hydrate (`import pf.Time`) |

**Handlers and events.** A **handler** is a Roc function the runtime calls when an event reaches the
element.

| You write | It means |
|---|---|
| `<button on:click={\|\| set_count!(1)}>` | A handler |
| `<input on:input.value={set_draft!}>` | The handler gets the value (`Str => {}`). `.checked`: whether it is ticked. `.keys`: the key (`keys.key`) and the modifier keys held (`Html.Keys`) |
| `<div on:keydown.ArrowUp={up!}>` | For that key only (`.Space`, `.w`), with no modifier key held; it keeps the key from scrolling the page |
| `<input on:keydown.Shift+Enter={send!}>` | For that key with exactly those modifier keys held: `Shift`, `Ctrl`, `Alt`, `Meta`, and `Mod` (⌘ on macOS, Ctrl elsewhere) |
| `<a href="/next" on:click.prevent={go!}>` | The event's default is prevented before the handler runs |
| `<Document on:keydown.Mod+K={open!} />`, `<Window on:resize={…} />` | Handlers on the whole document or window, while the component that renders them is on the page. They render nothing |
| `<li draggable="true" on:dragstart={…}>`, `<ul on:drop={…}>` | Drag and drop. An element with a drop handler takes drops (`on:drop.value`: the text dropped); its `on:dragenter` and `on:dragleave` run once as a drag comes over it and leaves, not once per child. Touch and pen drags work too (hold a quarter second, then drag), in the same events |
| `<li drag:data={[("text/uri-list", url)]} drag:image="ghost">` | What a drag of it carries for other pages and programs, by type, and the element it shows while dragged. `on:drop.data` gives a drop every piece (`Html.DragItem`); `on:drop.files`, `on:paste.files` and a file field's `on:change.files` give files (`Html.File`) |
| `<div on:pointermove.point={moved!}>` | Where the pointer is over the element, as shares of its box (`Html.Point`, 0 to 1), at most once a frame |
| `<Document on:visibilitychange.visible={shown!} />` | Whether the page is showing |
| `<i on:frame.ms={tick!}>` | Every animation frame while the element is on the page, given the milliseconds since the last |
| `<div on:viewport={\|view\| …}>` | When the element shows, scrolls or changes size, given what of it shows (`Html.Viewport`) |
| `Browser.focus!("card-title")` | Moves the keyboard focus to the element with that id once the page is patched (`import pf.Browser`) |
| `Browser.call!("vibrate", { ms: 50 })` | Calls the page's own JavaScript function `vibrate` (given to the engine as `Engine.load(wasm, { effects })`) with the argument as JSON, once the handler is done |
| `Browser.ask!("local.get", { key: "theme" })` | Asks the page's own function (a phone's shell's, on a phone) at once, anywhere, and reads its answer as a typed value: `Err(Unanswered)` where nothing answers, and in the server's render (D-159) |
| `Browser.languages!({})` | The person's languages, most wanted first (`["pl-PL", "en"]`): the browser's, a phone's system's; none in the server's render (D-164) |
| `Local.signal!("rack.games", [])` | A signal kept on the device, read once the page is drawn (`packages/local`, a plugin) |
| `Audio.play!("/sounds/eat.wav")` | Plays a sound file once the handler is done (`packages/audio`, a plugin) |
| `Vibrate.pattern!([300, 150, 300])` | Buzzes the phone: milliseconds on, off, on (`packages/vibrate`, a plugin) |

**Animation**

| You write | It means |
|---|---|
| `<li transition={Transition.fade}>` | An animation the element plays as the part it is in (a `.map` row, an `if` or `match` branch) comes and goes; `transition:in` and `transition:out` for one direction. An element that leaves stays until its animation ends (`import pf.Transition`: `fade`, `fly`, `scale`, `grow`, `style`; `.ms(n)`, `.delay`, `.easing`, `.origin` and `.plus` change one) |
| `<li key={card.id} transition:move={Transition.glide}>` | Glides to where a change puts it, and to its new size. An element that leaves one place as one with the same `key` comes in elsewhere glides from there |

**Props**

| You write | It means |
|---|---|
| `<Shows label={word!()} />` | A prop is a getter: rocx passes `label: \|\| word!()`. The child, written with `label : Str` and `\|{ label }\|`, reads it where its code says `label`: tracked in a hole, a memo or an effect (only that part is patched, the child kept), current in a handler, once in its body |
| `<Heading text!={user!().name} />` | A prop named with `!` is an accessor: the same getter, which the child types as `text! : () => Str` and calls as `text!()` |
| `view! = \|{ kind, ..rest }\| <Base {...rest} size={3} />` | Props passed on: `..rest` keeps the props the pattern doesn't name (Solid's `omit`), and `{...rest}` gives them to a component as they are, still getters, the last of a name winning (Solid's `merge`) |

**The document's head**

| You write | It means |
|---|---|
| `<Title>{post!().title} · Notes</Title>` | The document's title, from anywhere in the page: the last one rendered that is still there (`import pf.Title`) |
| `<Meta name="description" content={…} />`, `<Link rel="canonical" href={…} />`, `<Style>…</Style>` | The head's other elements (@solidjs/meta's), from anywhere in the page, put in `<head>`. A later `<Meta>` with the same name takes an earlier one's place. Nothing to import |

**Waiting, failing and server data.** [Talking to the server](#talking-to-the-server) explains these.

| You write | It means |
|---|---|
| `<Loading fallback={…}>`, `<Errored fallback={\|problem, retry\| …}>` | What shows while answers are on their way; what shows when something inside failed (`import pf.Loading`, `import pf.Errored`) |
| `Api.get_api_shelf({}).read!()` | A GET endpoint's answer, as a plain value. The server answers it as it renders the page, and the page carries the answer to the browser. `.send!({})` instead gives a refusal as a value |
| `submission = use_submission!(Api.post_join({}))` | The latest submission of a form to an endpoint: `pending!()`, `input!()`, `field!(name)`, `result!()`, `error!()`, `clear!()`, `retry!()` (`import pf.Router exposing [use_submission!]`) |
| `move! = use_action!(Api.post_move({}))`, `moves = use_submissions!(Api.post_move({}))` | An **action**: `move!(arg)`, in a handler, sends to the endpoint without a form or waiting. `moves` is every submission to it (`all!()`, `pending!()`, `pending_inputs!()`, `clear!(id)`, `retry!(id)`), for an optimistic value: the server's data with `pending_inputs!()` applied |
| `(cards!, set_cards!) = create_optimistic!(\|\| board.read!())` | Solid 2.0's optimistic value: the server's, until a handler writes it; the write holds until what that handler sent is done |

**Navigation** (`import pf.Router exposing […]` unless the row says otherwise)

| You write | It means |
|---|---|
| `<a href={Paths.lists_id({ id })}>`, `<a href={…} replace noscroll>` | A link to one of the app's pages is rendered in place, without loading a document. `replace` replaces the history entry, `noscroll` keeps the scroll position. `rel="external"`, a `target`, `download`, a modifier key or `data-rocx-reload` (on it or above it) leave the link to the browser |
| `a[aria-current="page"]`, `a[aria-current="true"]` (CSS) | Every link to one of the app's pages says where the page is, as Solid Router's `<A>` did (D-086): `aria-current="page"` at its path (and its query, if it has one), `"true"` at a path under it (never `/`). The runtime keeps it right as you navigate; a link that writes its own `aria-current` is left alone. `data-rocx-preload="off"` stops its prefetch |
| `navigate!(Paths.tasks_id({ id: task!().id }))` | In a handler: goes to one of the app's pages, rendered in place, once the handler is done (Solid Router's `useNavigate`). `navigate_with!(to, { replace: Bool.True, scroll: Bool.True })`. Another site, or a path no page has, is loaded by the browser |
| `{if signed_in!() { … } else { <Navigate href={Paths.sign_in} /> }}` | Sends the visitor elsewhere as the page renders: the server answers a 303, the browser navigates there, replacing the entry (`import pf.Navigate`) |
| `<div class="progress" class:on={Router.is_routing!({})}>` | Whether a navigation in place is on its way: true from the click until the new page is on screen (Solid Router's `useIsRouting`). False on the server |
| `search = use_search_params!({})`, `search.get!("days") ?? "7"`, `search.set!([("days", "30")])` | The page's query string (Solid Router's `useSearchParams`). `get!` and `all!` read it, tracked; `set!` merges into it from a handler (`""` removes a name) and navigates in place, keeping the page |
| `use_before_leave!(\|leave\| if (dirty!()) leave.prevent!() else {})` | Asked before each navigation away from the page, which it may stop ([Leaving the page](#leaving-the-page)) |

## Routing

Under an app's `routes/` directory, as in SvelteKit:

- a `+page.rocx` is a **page** at the path its directory names;
- each `+layout.rocx` above it is a **layout** that wraps it;
- a `+server.roc` answers HTTP methods at that path: its **endpoints**;
- `+error.rocx` is the **error page**, shown for a path nothing answers (404) and for a page that
  failed.

```
routes/+layout.rocx                  view! = |{ meta, children, .. }| <html>…{...children}…</html>
routes/+page.rocx                    /
routes/blog/[slug]/+page.rocx        /blog/:slug; its view is given params : { slug : Str } (or the type its Params or handlers give it)
routes/api/blog/[slug]/+server.roc   /api/blog/:slug, the page's endpoints: get! = |{ params, .. }| …, put! = …
routes/sitemap.xml/+server.roc       /sitemap.xml (a directory may name a file)
routes/+error.rocx                   where nothing is
```

A path is a page or an endpoint, not both (D-100): a page's endpoints (its data, its forms'
actions) live under `routes/api/`, at the page's path, so `/blog/:slug` is the page and
`/api/blog/:slug` its data. A directory may still hold both, and then a browser's GET is the page and
anything else the endpoint's, each answer saying `Vary: Accept` so a cache keeps them apart; the
examples and the template keep them apart.

A directory is a part of the path in lower case (`blog`, `getting-started`), with dots between
letters or digits for a file's name (`sitemap.xml`, whose name in `Api` and `Paths` is
`sitemap_xml`), or a param in brackets (`[slug]`). It may start with an underscore, for a path
another service names (`_verify`, whose name is `verify`).

A page, a layout and the error page are components: a page is `view! = |{ params }| …`, a layout
`view! = |{ meta, children, params }| …`, the error page `view! = |{ status, problem }| …`. Roc's
record patterns are closed, so write `..` for the fields a view doesn't read. A route file may also
define components of its own (`Board := [].{ view! = … }`) before its other definitions or after
them, but not between. `<Board />` calls the file's own, and it can use the file's definitions as
the page does.

### What rocx generates

rocx writes each route file as a module under `Generated/`, keeping its lines, and writes these
beside them:

- `Generated/Routes.roc`: `Routes.respond!(request, context)` answers a request. A GET from a
  browser gets the page inside its layouts; other requests get the endpoint for their method (a
  JSON GET too); a method the path doesn't have gets a 405 with `Allow`; a path nothing answers gets the error page (plain text
  for a client that isn't a browser).
- `Generated/Paths.roc`: a function for every page's path (`Paths.blog_slug({ slug })`), so a link
  to a page that doesn't exist doesn't compile. A name Roc reserves gets a `_` (`Paths.platform_`).
- `Generated/Api.roc`, for an app with endpoints: the app's contract. A function for every endpoint
  and channel, with its method, its URL and the types its handler's annotation gives
  (`get_api_blog_slug : { slug : Str } -> Endpoint(context, {}, Post)`). The browser's copy has the
  same contract and imports no route file, so any module may import `Api`: a store, a job, an actor
  that publishes on a channel.
- `Generated/Handlers.roc`, beside `Api`, on the server only: each endpoint bound to its handler,
  which the router answers with. Code that calls an endpoint sends `Api`'s (below).
- `Generated/App.roc`: the app's server program ([The server's program](#the-servers-program)).
- For an app with pages, `Generated/Root.roc` ([How a page is put together](#how-a-page-is-put-together)).
- `Generated/Styles.roc`, the app's stylesheet ([Styles](#styles)); in a dev build,
  `Generated/Stories.roc` ([Stories](#stories)); each package's components the app uses, as
  `Generated/<package>/<Component>.roc`; and each folder under `content/` as
  `Generated/Content/<Name>.roc`.

Every handler must be annotated, for example
`get! : { request : Server.Request, params : { slug : Str }, context : c } => Try(Post, Endpoint.Refusal)`.
rocx refuses one that isn't, since the annotation is where `Api` gets its types.

A route file may name the rules its method's body is read with: `post_body = Signup.form` (a form
of packages/forms, or any value with `parse` and `json_schema`). The body, a form or JSON, is read
and checked by them before the handler runs, whose `body` is their record; what doesn't pass is a
422 with the issues as JSON, and `/openapi.json` documents the rules' schema (D-093).

A param is a string unless the annotation gives it another type: `params : { id : I64 }` (a number,
`Bool`, or a union of tags written out). The path's part is read as that type before anything runs,
and one that doesn't read is a 404, as a path nothing answers is. The pages and layouts under the
param's directory are given the same type, and `Paths` and `Api` take it (D-092). A page whose
endpoints are under `api/` (D-100) says its own, as a type in the page: `Params : { id : I64 }`
(D-101). rocx never takes a page's types from the `api/` directory: each file says what it reads.

**Middleware** (the platform's `Middleware`) runs around answers, and goes by folder (D-103). A
`+middleware.roc` names one (`middleware = Middlewares.signed_in`) that runs around every page,
endpoint and channel in its directory and the directories below it, outermost first;
`routes/+middleware.roc` runs around every request the app answers. Every URL is a route file
(D-116): a package that answers requests (packages/auth's sign-in steps) offers handlers the app's
route files call, a package with pages of its own (packages/admin's jobs console) offers a route
tree that a `+mount.roc` puts at its folder's path, in a document of its own (D-167), and the
OpenAPI document is a route file too, so a folder's middleware is around them as around the app's
own pages. A directory in parentheses is a **group**
(`routes/(members)/`): it adds nothing to the path, so a page and its endpoints under `api/` share
one guard (`routes/(members)/account/+page.rocx` is `/account`,
`routes/(members)/api/account/+server.roc` is `/api/account`), and the sign-in pages sit outside it.
A route file can't name middleware: rocx refuses `middleware = …` in a page, an endpoint, a
layout or the error page, saying which `+middleware.roc` to move it to. A middleware may answer by
itself (a redirect to sign in) or pass the request on, with a **context** for the handlers (who is
signed in); a handler reads it as `context`, typed: one that reads `context.user` compiles only
behind a middleware that adds it. `Middleware.when(Server.changes, guard)` runs `guard` for writes
alone. Before any of them, the platform refuses a change another site's page sends (a POST, PUT,
PATCH or DELETE whose `Origin` isn't the server's), unless the app says `cross_site: Allowed`.
`rocx routes` (in the app's folder) lists what runs around each route; `--server` lists the
endpoints alone, `--client` the pages.

### How a page is put together

`Generated/Root.roc` is in both programs. `Root.view!` tells the runtime about the app (its build's
id, a hash of what the app is built from, and its route table), matches the location against the
routes as `Routes` does, and renders the page inside its layouts.

- The root layout is the document (`<html>…`). Without one, rocx uses a default. It is given the
  page's `meta`.
- Below the root layout, each other layout above the page, and then the page, is a **level**. A
  level is keyed by its file and its own params (`routes/lists/[id]/+page.rocx id=7`). When you
  navigate in place, every level whose key stays the same is kept, with its state; the others are
  made anew.
- Around the levels, inside the root layout, is an `<Errored>`. A failure nothing else catches shows
  the error page with status 500, or with the status a read was refused with when it is a 4xx (so
  a `read!` of a note that isn't there makes the page a 404). A path no page has shows the
  error page with a 404.
- A layout is given its own params (`routes/[lang]/+layout.rocx` gets `lang`; the root layout's
  are `{}`), not the page's, and the page's `meta` as a getter that follows the page while the
  layout is kept. Every page under a layout that takes `meta` must give it the same type; rocx build
  says so at a page whose `meta` differs.
- A layout is kept across navigations unless its body read the location once
  (`Router.location!({})` outside a hole or memo). Then the runtime makes that level anew on each
  navigation, so it never shows what the last page knew, and a dev build says so in the console.
  Read the location where you use it (in markup, a memo) and the layout is kept, with its
  sidebar's scroll, an open menu and its signals.

With `--client <out>`, `rocx generate` also writes the browser's copy of the app: `<out>/main.roc`
(the browser's program, `Root.view!`) and `<out>/static/rocx/` with `start.js` (the bootstrap and
`web/engine.js` in one file, minified: its comments and indentation gone, D-075; as written under
`--dev`) and the stylesheet. Build the wasm beside them
(`roc build --target=wasm32 --opt=size --specialize=yes --output=<out>/static/rocx/app.wasm <out>/main.roc`,
as `rocx build` builds it) and serve the directory with the server's `--static <out>/static`. A
page's `/rocx/start.js` loads the wasm. `rocx dev` does all of this for you.

`rocx build --static` writes the app as static files (into `dist/`, or `--out`), for a host with no
server (GitHub Pages, a CDN): it builds the app for production, starts its server on a free port, and asks
it for `/`, each page whose path has no params and every page those link to, each written as
`<path>/index.html`, then `404.html`, the plugins' files, `static/` and `rocx/` (D-073). A page carries
the answers to the reads it made while rendering. `--base /docs/` puts every URL under a path;
`--route <path>` asks for one no page links to (a page with params, `/feed.xml`); `--built <build>`
uses a build already made. What only a server answers (methods that write, events, channels, a page
behind a directory's middleware) isn't in the copy, and the build lists it. The docs site is built this
way. The copy's browser half, as a release's, has only what the app uses (D-087): its wasm is linked
with the engine's features its code uses (navigating in place only for an app of more than one page
or one that navigates; live updates, transitions, drags, a pointer's point, `on:frame`, forms, files
and templates only where its code has them), and its `start.js` has the engine's page code that
wasm and those features reach (web/README.md, "What an app ships"). examples/hello downloads 135.0
KB with brotli (2026-11-29), against 197.0 KB with the whole engine and 56.0 with runtime.js.

The browser's copy keeps each endpoint's method, URL and types but not its handler, and nothing it
builds reaches a `+middleware.roc`. If a page or component reaches a module that imports what only the
server has (`pf.Db`, directly or through another module), the build warns at that import: the
browser's program couldn't compile it. An app of endpoints alone has no browser's `main.roc`, and
the build says so.

### Navigating in place

In the browser, clicking a link to one of the app's own pages (same origin, under the site's base
path, a path the route table has a page for), calling `navigate!`, and going back or forward don't
load a new document. This works as in Solid Router, and apps change nothing to get it:

1. The runtime fetches the new page's document as the server would answer a full load (through its
   middleware, with its reads answered on the server), adding `x-rocx-navigate: 1` so a middleware
   can tell the two apart.
2. The old page stays on screen meanwhile (`Router.is_routing!` is true).
3. The runtime renders the new page from the wasm, using the answers that document carries. Nothing
   else is fetched.
4. It pushes the address, updates `Router.location!`, keeps the levels whose key is the same and
   makes the others anew, reconciles `<head>` with the new document's (an equal element, such as a
   stylesheet, is kept) and takes `<html>`'s and `<body>`'s attributes from it.
5. It scrolls to the top (or to the hash's element; back and forward restore the old position),
   moves the focus where a load would (an `autofocus` element, the hash's target, or the start of
   `<body>`), and announces the new title to screen readers.

Documents fetched in the last 10 seconds are used again. Anything that isn't an app document of
this build is loaded by the browser instead: a text answer, a crash, a page from a newer deploy. So
are links with `rel="external"`, a `target`, `download` or a modifier key, paths no page has, and a
place on the same page, and a link or a form with `data-rocx-reload` on it or above it
(`data-rocx-reload="off"` takes that back for what is inside). The document dispatches
`rocx:navigate` and `rocx:navigated` (`{ url, ms }`)
events. A `<script>` a page renders runs on a full load only, so page JavaScript that sets itself up
on `rocx:ready` should do so again on `rocx:navigated`. `<html data-rocx-navigation="off">` turns
navigation in place off; `"explicit"` keeps it for links marked `data-rocx-link` alone.

**Prefetching.** A link to one of the app's pages is prefetched when the pointer rests on it for
65 ms, when the keyboard focuses it, or when a finger touches it: its document (with
`x-rocx-navigate: preload`, at a low priority) and its code go into the cache a navigation reads, so
the click asks for nothing more. `data-rocx-preload="off"` on a link, or on an element above it
(`<html>` for the whole app), turns it off; `"viewport"` prefetches links as they scroll into sight.
A prefetch renders a page on the server: a middleware that counts views should ignore
`x-rocx-navigate: preload`, and an app whose pages are costly can set `off`.

**View Transitions.** `<html data-rocx-transitions>` makes each navigation a
[View Transition](https://developer.mozilla.org/docs/Web/API/View_Transition_API) (the browser's
cross-fade, with `view-transition-name` pairing elements across pages), where the browser supports
them and the user hasn't asked for less motion.

### Leaving the page

A component that holds unsaved work registers a listener with `use_before_leave!(|leave| …)`
(Solid Router's `useBeforeLeave`). The runtime runs it as a handler before each navigation in place:
a link, `navigate!`, `<Navigate>`, a GET form, a submission's redirect, a change of the query alone,
back and forward.

The listener gets the leave (`Leave`: `to`, `from`, `options`, `delta` for back and forward,
`default_prevented`). It may stop it with `leave.prevent!()`: the page and its address stay (back
and forward, whose address had already changed, are undone). It may also keep the leave and let it
go later from another handler, such as your own "Discard your changes?" dialog:
`leave.retry!(Bool.True)` goes without asking the listeners again, `retry!(Bool.False)` asks them
again. The listener goes when its component goes.

```roc
(leaving!, set_leaving!) = create_signal!(Err(Staying))
use_before_leave!(|leave|
	if unsaved!() {
		leave.prevent!()
		set_leaving!(Ok(leave))
	})
# The dialog's button: <button on:click={discard!}>Leave without saving</button>
discard! = || match leaving!() {
	Ok(leave) => leave.retry!(Bool.True)
	Err(_) => {}
}
```

A listener must decide from what the page already has: one that waits for the server can't hold a
navigation. A full load (leaving the site, reloading, closing the tab) can't be held by the page at
all. For those, the runtime asks each listener ahead of time (with `to` as `""`, its writes
dropped), again whenever what it read changes, and listens for `beforeunload` only while a listener
would stop a load; the browser then asks the user in its own words. On the server,
`use_before_leave!` does nothing.

### The server's program

Every app with routes gets its program in `Generated/App.roc`. What you write besides the route
files and their modules is `main.roc`, which says what only you can:

```roc
app [program] { jobs: "../packages/jobs/main.roc", pf: platform "../server/platform/main.roc" }

import jobs.Cron
import jobs.Job
import Generated/App
import Jobs

program = App.program({
	init!: |started| Ok({ facts: started }),
	plugins: [Job.plugin({ jobs: App.jobs, crons: [Cron.every("0 3 * * *", Jobs.nightly, {})] })],
})
```

`App.program` takes:

- `init!`: makes the app's context once, when the server starts (after the migrations, so it may
  read the database), from the text of `--context-file`. Put settings read once, handles, anything
  in it. The host keeps it for as long as the server runs, and every call into the app's code is
  given it: each request's middleware, a job's run, an actor's methods, a plugin's calls and loops.
  An `Err` stops the server.
- `cross_site`: `Refused` (the default) or `Allowed`: whether the platform refuses a change another
  site's page sends, before any middleware. (The middleware isn't here: it is
  `routes/+middleware.roc`, and each directory's.)
- `database`: `Sqlite(path)` (a file in the server's process; `Sqlite("data/app.db")` by default),
  `Postgres` (at `--database-url` or `DATABASE_URL`), or `Turso(path)` (the same SQL on Turso's
  engine).
  `--database-url sqlite:<path>` or `turso:<path>` overrides the path or the engine (under `rocx
  dev`: a release's server has the program's engine alone, D-104).
- `plugins`: what packages add to the app (tables, jobs, loops, files, checks), never a route
  (D-116): a package that answers requests offers handlers, which the app's route files call.
- `links`: places of the app's a person may want to open (`{ label, path }`), which the server
  lists under its address under `--dev`, after the stories and the OpenAPI page (D-111).

Every request is answered by `Routes.respond!`, behind `routes/+middleware.roc`.
`App.jobs` lists the jobs the app's modules define, for the jobs plugin (`packages/jobs`). Each is
defined at the top of its module's block (`welcome = Job.define("welcome", |context, input| …)`, or
`Job.define_with`); one defined elsewhere, two with one name, or jobs with no jobs package in the
header fail the build. The migrations are the app's `migrations/*.sql`, embedded, run in the order
of their names.

**Logs.** The server's log lines and the app's (`Log.info!("gate failed", { path: request.path,
error: why })`, and `debug!`, `warn!`, `error!`) are events with fields. The format is
`ROCX_LOG`'s (`pretty` or `json`) if it is set, else pretty on a terminal and JSON elsewhere. See
`server/README.md`, "The log".

## Talking to the server

A route's `+server.roc` is the one way an app talks to its server. Its endpoints are a method at a
path, typed at both ends, and anything else that speaks HTTP can call them too. What goes and comes
is JSON. The docs site's [Talking to the server](https://roc-solid.github.io/calls) page has live
demos of each.

**Reads.** A component reads a GET endpoint as a plain value with
`Api.get_api_shelf({}).read!()`. An answer that isn't 200 fails the computation that read it,
and the nearest `<Errored>` shows why. `(…).send!({})` gives a `Try(result, Server.Problem)`
instead. `Api.get_api_shelf({}).with_query([("q", q)])` adds a query, each pair encoded, which the handler
reads as `request.query` (`Search.pairs` gives the pairs back). What the route's directories' middleware handed on is the handler's `context`
(`get! = |{ params, context, .. }| Ok(…)`).

- A page's own data is its endpoint under `api/`, at the page's path: `routes/(members)/api/members/+server.roc`
  answers `GET /api/members`, which the page at `/members` (`routes/(members)/members/+page.rocx`)
  reads, both behind their group's middleware (D-100, D-103). A layout, which many pages share, reads an endpoint of its own (the docs site's footer
  reads `GET /api/facts`).
- A handler runs only on the server, so it may use what only the server has (`Db`, `Job`). The
  browser's copy of `Api` is the same contract, so a type a route's annotation names must compile
  in the browser too: rocx refuses one from a module that imports `pf.Db`, naming the route,
  the type and the module. A wrong body or answer type doesn't compile in either program.
- An `F64` travels as a JSON number; one JSON can't write (NaN, an infinity) is a 500 that says so.
  A `Try` travels as its tag union (`{"Ok":3}`, `{"Err":"Empty"}`), except two of JSON's own:
  `Try(a, [Null])` is a value that may be `null`, and a record field's `Try(a, [Missing])` may be
  left out.

**Reads while the server renders.** While the server renders a page, each GET a component reads is
answered in the same process, through the endpoint's route, as the browser's request would be: with
`accept: application/json`, the page's cookies and headers, behind the route's middleware. Each URL
is asked once per render. Its answer (any status) goes into the page, so when the browser hydrates
it reads the answer there and asks the server nothing. (Reads inside a `<NoHydration>` aren't
carried, since the browser never runs that markup.) A later read (`refresh!(memo!)`, a URL built
from a signal) fetches the endpoint's URL. A read that its middleware answers with a redirect (a
signed-out visitor sent to sign in) makes the whole page that redirect.

**From handlers.** A handler sends to any endpoint with
`Api.post_api_shout({}).send!(draft!())`. On the server, one of the app's own endpoints
is answered in-process, through its route and its middleware, with the request's headers (its
cookies, its `authorization`): what guards an endpoint guards every way to it, an MCP tool's call
too (D-103).

**Forms.** `<form method="post" action={Endpoint.url_of(join)}>` posts to an endpoint. The endpoint
reads the form's fields by its body's type: a number from its text, an unticked box as `Bool.False`,
a name given several values as a `List`. A field that is missing or wrong is a 400 naming it. So an
action's JSON and a plain form post arrive as the same typed record.

`submission = use_submission!(join)` is the form's latest submission (Solid Router's
`useSubmission`): `submission.pending!()`, `input!()` (what was typed, as the endpoint reads it),
`field!("name")`, `result!()`, `error!()`, `clear!()`, `retry!()`.

- With the runtime loaded, the form is sent with `fetch` and only the page changes: every form
  that posts to one of the app's endpoints (D-095). One a component reads the submission of gets
  its result or refusal for that component; one nothing reads is answered as a plain form (below)
  and the runtime goes where that answer goes, in place: back to its page with the flash, or the
  endpoint's own redirect (D-118). Either way the page shows what it would show without
  JavaScript. One nothing reads that fails (a 500, a middleware's refusal) shows in the nearest
  `<Errored>` (D-121).
- Without it (before it loads, or with JavaScript off), the browser posts the form, and the
  endpoint sends it back to the page with a **flash**: what was typed and the result or refusal,
  kept on the server for a minute (a cookie holds its id) and read once. The submission reads it
  (`Server.flash!({})` reads it on the server). A password typed is never sent back.
- Either way, a redirect of the endpoint's own is followed.
- A form the runtime sent is reset once it succeeded, unless it (or what is around it) says
  `data-rocx-keep` (D-122): `field!` is `""` after a result, and what was typed after a refusal.
  `data-rocx-reload` leaves a form to the browser (D-124).

A result makes the page's reads read again (Solid Router's revalidation), and the submission stays
pending until they are in. A handler on the server can say which reads to refresh with
`Router.revalidate!(keys)`. A `<NoHydration>` part that read an endpoint as the server rendered it
is taken again from the page's new document (D-120). After a redirect followed in place, what the
navigation kept follows the new document, and what it didn't carry is read again (D-117, D-119).

**Actions.** `move! = use_action!(endpoint)` is a function a handler calls with the endpoint's
argument: a submission of its own, sent without a form and without waiting (Solid Router's
`useAction`). `use_submissions!(endpoint)` lists every submission to it (`all!()`, `pending!()`,
`pending_inputs!()`, `clear!(id)`, `retry!(id)`).

An **optimistic value** shows a change at once, before the server confirms it. Write it as a memo of
the server's data with `pending_inputs!()` applied: it gives way to the server's data, read again,
with no frame of the old in between, and a refusal puts it back. Or write it as Solid 2.0 does,
`create_optimistic!(|| board.read!())`: a value a handler writes ahead of the server, held
until what that handler sent is done.

A form's fields given ahead of time (Solid Router's `action.with`) are its URL's query:
`action={Endpoint.url_of(toggle.with_query([("id", id)]))}`. A form with files, or an action given a dropped or picked file, is sent as multipart and read with
`Server.file`.

**Events.** An endpoint's `events!` streams server-sent events: a loop that sends and sleeps, a call
of its own on the server, ended by `?` when the client goes. A component listens with
`Endpoint.listen!(Api.events_…(params), |event| …)`, and each event runs the handler.
Start it in an effect (`create_effect!(|| org!(), |org| Endpoint.listen!(…))`): it listens while
its component is on the page, starts again when what the effect read changes, and stops when the
component goes.

**Channels.** A **channel** carries live messages for pages that follow some data. A route's
`channel!` checks who may subscribe (behind the route's middleware, and again every 15 seconds) and
types what is published on it and what pages may say. A component subscribes from an effect with
`Endpoint.subscribe!(Api.channel_…(params), heard!)` and hears `Resync` (read your data again), then
each `Message`. The server publishes with `Endpoint.publish!` from a request, a job or an actor.
Every channel a tab subscribes to shares one stream, `/rocx/live`. See `server/README.md` and the
docs' [live page](https://roc-solid.github.io/platform/live).

**OpenAPI.** An app can serve its endpoints' OpenAPI 3.2 document, which rocx writes as
`Api.openapi` once the app's code names it: each path and its params, each method with its
handler's doc comment (its first sentence, without the method and path it may start with, is the
summary Swagger UI and Scalar list it by), and the JSON Schemas of what it is sent and answers, from
the handlers' types (written or inferred). The writing is packages/openapi's, which the app's header
names (`openapi: "…/packages/openapi/main.roc"`). An app serves the document from route files of its
own (D-116), and nothing is written or served without them:

```roc
# routes/openapi.json/+server.roc: GET /openapi.json
import openapi.OpenApi
import ../../Generated/Api

respond! = |{ request, .. }| OpenApi.document_route(request, Api.openapi)
```

```roc
# routes/openapi.html/+server.roc: GET /openapi.html, which reads openapi.json beside it
import openapi.OpenApi

respond! = |{ request, .. }| OpenApi.page_route(request, Scalar)   # or Swagger
```

The page is the document in Swagger UI or Scalar (pinned on jsDelivr and checked against its hash).
Both are routes, so the middleware of the folder they are in is around them, and `rocx routes`
lists them; under `--dev` the server lists the page (else the document) among the places to open.
How, without reflection: a type's parser works with any format, and packages/openapi's `OpenApi` is
a format that reads nothing and writes the schema of each shape it is asked to read. A body a form
can send is listed as a form's too (URL-encoded and multipart), beside JSON.

**No server functions.** Roc Solid has no `server!` functions; rocx refuses one at its line.
Write a `get!` in a route's `+server.roc` instead (its input is the path's params or the query) and
read it with `Api.get_…(params).read!()` where you would have called it.

## Safety

- `Html` is opaque: nothing outside the module can wrap a string as markup. Text and attribute
  values are escaped.
- `href`, `src`, `action`, `formaction`, `poster` and `cite` take only relative URLs or `http`,
  `https`, `mailto` and `tel` ones (`java\tscript:` is caught too). Anything else becomes
  `about:invalid#rocx-unsafe-url`. An image's URL (`<img src>`, `<link href>`, `<source src>`,
  `<video poster>`) may also be a `data:image/…` URL, SVG included, since the browser shows it as a
  picture with its scripts off.
- Inline handlers (`onclick=`), a computed `style` and unquoted values are refused when building.
  Handlers are Roc functions, never text in the page.
- Markup built by hand in Roc (`Html.element`, `Html.void`, `Html.attr`) has its names checked by
  every renderer (D-079): a tag is an ASCII letter, then letters, digits and `-`; an attribute's
  name may also have `_`, `.` and `:`, and never starts with `on` (an inline handler); a
  `<script>` is written only with its text as a `.rocx` file has it. What isn't is left out, never
  a failed page: the server logs the page's path and the names, and the browser warns on the
  console.
- The browser's page side (`web/engine.js`) builds elements with `createElement` and sets text and
  attributes as such.
- `rocx lint` refuses `Html.source_text` (raw HTML) in hand-written `.roc` files.
- The platform refuses a change (a POST, a PUT…) that another site's page sends, before any
  middleware, unless the app says `cross_site: Allowed` (then `Middleware.same_origin` puts the
  check back in a directory's `+middleware.roc`).
- Behind HTTPS (an `https` public URL), every cookie an answer sets is `Secure` (D-123).

The docs site's [safety page](https://roc-solid.github.io/safety) shows each rule at work.

## Commands

`rocx help` lists them by what they're for, and `rocx help <command>` (or `rocx <command> --help`)
gives one's options.

```sh
rocx new [dir]           # a new app from rocx's template (sign-in, its users, security headers,
                         # AGENTS.md), its .rocx link made, and its .rocx-version (an installed rocx's
                         # version; from a clone, none, and .rocx links to the clone); the directory
                         # asked for at a terminal when not given
  --db sqlite            # its database: sqlite (the default), postgres or turso; asked at a terminal
rocx dev [dir]           # build the app (a directory with routes/) and serve it at :8080 with the
                         # server's --dev; rebuilt and restarted on each save, open pages reloaded;
                         # a mistake shown at its .rocx line; writes the smallest main.roc if there is
                         # none; checks the app's SQL after each start (as rocx check --sql); gives
                         # the server the .env where it runs (--env-file .env)
  --port 8080            # where (or PORT)
  --opt dev              # how hard the compiler works on both programs: dev (the default, seconds),
                         # or size or speed, as a release builds them, to try what ships
  --android [--lan]      # each build for the Android dev client too (a phone or emulator over adb;
                         # --lan: phones on this Wi-Fi, a QR code shows the way); see examples/pomodoro
  -- <server options>    # given to the app's server (--database-url URL, …; below)
rocx build [dir]         # the app (here, or in dir) built to deploy: dist/server (optimized for
                         # speed) and dist/static (the app's static/ and the browser's files, its wasm
                         # optimized for size); run dist/server --static dist/static behind a proxy
                         # that speaks TLS; its host has the database engine the program names
                         # alone, and a Linux one no debug info
  --out dist             # where it goes
  --target arm64musl     # for another machine (arm64mac, x64mac, arm64musl, x64musl: a musl one is
                         # a static Linux executable); this one's by default
  --opt speed            # both programs at this level (speed, size or dev); without it, the
                         # server for speed and the browser's wasm for size
rocx build [dir] --image # the release as a container image, which rocx writes itself (no Dockerfile,
                         # no Docker): <name>.tar, one layer, /app/server and /app/static, run as
                         # 65532 in /app on PORT 8080, /app/data for a volume; docker load -i it
  --out app.tar          # where it goes
  --tag name:tag         # the image's name (the directory's, :latest, by default)
  --target x64musl       # arm64musl or x64musl; this machine's processor by default
  --opt speed            # as above
rocx build [dir] --static  # the app as static files in dist/, for a host with no server: every page
                         # its server answers, as <path>/index.html, with 404.html, static/ and rocx/
  --out dist             # where it goes
  --base /docs/          # every URL under a path
  --route /feed.xml      # also ask for a path no page links to (a page with params, a file)
  --built <build>        # use a build already made (its server and client/static)
  -- <server options>    # given to the app's server while it answers
rocx generate [dir]…     # what rocx build and rocx dev do first, and nothing else: each .rocx file
                         # under the directories becomes the .roc file beside it; an app's routes/
                         # become Generated/ (Routes, Paths, Styles, App; Api and Handlers for an app
                         # with endpoints, Root for one with pages); each folder under content/
                         # becomes Generated/Content/<Name>.roc
                         # (its Markdown files: packages/markdown's README)
  --client <out>         # and the browser's copy of the app in <out> (main.roc, static/rocx/)
  --dev                  # and the stories, served at /__rocx/stories
rocx check [dir]         # the app (here, or in dir) checked from its sources: rocx generate as rocx
                         # dev runs it, then the compiler on the server's program and the browser's, each
                         # problem at its .rocx line; exit 1 on an error, 2 on warnings alone
rocx check -- <command>  # run a command (roc check …), its reports pointed into .rocx files
rocx check --sql [dir]   # the app's SQL checked by its own database engine, and its rows by the
                         # compiler: each literal statement at a Db.all!/one!/run! is prepared on a
                         # scratch database built from the app's migrations; what the engine refuses,
                         # parameters that don't match the call, and a row record that doesn't fit the
                         # columns (a missing field, a type, a nullable column read as a plain value)
                         # are reported at their lines; exit 1 if any
  --engine turso         # on Turso (for a SQLite app), or sqlite (for a Turso app), instead
  --verbose              # also list the calls it can't check (interpolated SQL, SQL in a variable,
                         # Db.unchecked)
  -- <server options>    # given to the app's server (--database-url, --env-file .env, or
                         # --sql-database for Postgres)
rocx test [dir]          # rocx generate as rocx check runs it, then the app's expects (roc test main.roc,
                         # with the compiler rocx has), each failure at its .rocx line
rocx lint <dir>…         # refuse Html.source_text in hand-written .roc files; warn of a page and
                         # an endpoint at one path (--pairs error: fail on it; --pairs off)
rocx routes [dir]        # list an app's routes: method, path, and the middleware around it
  --server               # only the endpoints
  --client               # only the pages (the error page too)
rocx fmt <path>…         # format the Roc in .rocx files and hand-written .roc files with roc fmt
  --check                # only say which files aren't formatted
rocx agents [dir]        # rocx's rules for coding agents in the app's AGENTS.md: a block between two
                         # markers, rewritten as rocx changes (nothing outside it), and a CLAUDE.md
                         # importing AGENTS.md where there is none; rocx check says when the block is
                         # another rocx's (D-108)
  --force                # replace a block that was edited since rocx wrote it
rocx render <url>        # film the video on a page (packages/video's <Player>) a frame at a time in
                         # Chromium's headless shell, to MP4 and WebM by ffmpeg (D-128)
  -o out.mp4             # a file to write, again for more: .mp4, .webm, or a folder/ for PNGs
  --player 0             # the page's player, by index or aria-label (the first by default)
  --scale 2              # device pixels to a CSS pixel
  --from 0 --to 120      # the frames to film (the whole video by default)
  --crf 18               # H.264's quality (lower is better and bigger)
rocx qr <text>           # the text as a QR code in the terminal (--pbm: as a PBM image)
rocx upgrade [<version>] # install a version of rocx (the latest by default) and make it the default;
                         # in an app, move the app onto it (.rocx-version, .rocx)
rocx --version           # which rocx this is (an installed version's VERSION; a clone's commit)
                         # and the Roc compiler it runs (`roc rocx-fork-… (<path>)`)
rocx help [command]      # the commands, or one command's options (rocx <command> --help too)
```

At a terminal, rocx draws each step of a build as it runs (`◌`, then `✓` and its time) in colour;
in a pipe, in CI, or with `NO_COLOR` set, the same lines come as plain text, one each.

An app outside this repository names the version of rocx it is built with in `.rocx-version`
(committed), and reaches the platform and the packages through `.rocx`, a link to that version
(gitignored): its header says `pf: platform "./.rocx/server/platform/main.roc"`. Every command on an
app (`dev`, `build`, `generate`, `check`, `test`, `routes`, `lint`) makes the link (and mends it), and when the
app wants another version than the one running, that version runs the command instead, installed
first if it isn't (into `ROCX_HOME`, `~/.rocx` by default). rocx from a clone links apps to the clone.

In a clone, `rocx` is `bin/rocx`, a native executable built from its Roc (`rocx-cli/`). `just
setup` builds it, and any script in this repository builds it again when `rocx-cli/` has changed.
From another directory, run `<repo>/bin/rocx …`, or put `<repo>/bin` on your PATH. A Node script
gets its path from `rocxBinary()` (`import { rocxBinary } from "<repo>/server/build.mjs"`), which
builds it if it is missing or stale. An install's is `~/.rocx/bin/rocx`, which runs the default
version (`~/.rocx/current`).

- Code generation (`generate`, and the first step of `dev`, `check` and `build`) writes a file only
  when its content changes, deletes `.roc` files it wrote whose `.rocx` is gone, and stops at the
  first markup problem with its line and column.
- Because the lines match, the compiler's reports are already at the right line. `check` rewrites
  `Page.roc:22:48` to the `.rocx` file and column, quotes the `.rocx` line, and moves the caret onto
  the same code there.
- `fmt` runs `roc fmt` (the compiler rocx builds with: an installed version's, a clone's
  `.tools/roc-active`, else `$ROC` or the `roc` on the PATH) on
  each `.rocx` file under the paths and each `.roc` file rocx didn't write. Markup, and the Roc in its
  holes, are left as written: markup moves only with the code around it, and the text of a `<pre>`
  or `<textarea>` never moves. `just fmt` formats this repository, and `just check` fails on a file
  that isn't formatted.

**The server's options.** An app's server is one executable (`build/server` under `rocx dev`). Its
options, each also read from the environment variable in parentheses:

```sh
--port 8080 --host 127.0.0.1   # where to listen (PORT)
--static DIR                   # files served as they are (also --file /PATH=FILE)
--database-url URL             # postgres://…, or sqlite:<path> / turso:<path> (DATABASE_URL)
--context-file FILE            # the text init! is given
--env-file FILE                # settings read into the environment as it starts (none without it)
--public-url URL               # where the app is, for links it sends (PUBLIC_URL)
--max-body 16MiB               # the largest request body (MAX_BODY)
--kv-max-mb 64                 # the key-value store's limit (KV_MAX_MB)
--dev                          # reload pages on restart, show crashes in the page, plugins' dev pages
--debug                        # memory and plugin debug paths under /__rocx/
```

`--help` lists the rest: `--roc-threads`, `--actor-idle-ms`, `--live-beat-ms`, where
`enhanced:src`'s copies of photos go and how much they take (`--images-dir`, `--images-max-mb`),
and the SQL check's (`--describe-sql`, `--sql-database`).

As it starts, the server reads the file `--env-file` names (which must be there), so a key kept
there (`SMTP_URL=…`, `ANTHROPIC_API_KEY=…`) reaches `Env.var!`, the app's plugins and the server's
own settings. `rocx dev` names the `.env` in the folder it runs in, when there is one; a server
started any other way (a test's, CI's, production's) reads no file unless it is named, so a `.env`
left beside it never decides its settings. A variable the environment already has keeps its value.
A line that isn't a setting stops the server, saying which; the log names what it set, never a
value. Keep `.env` out of git (`rocx new`'s `.gitignore` does).

### In an editor

`editors/` (see its README) has one TextMate grammar for `.rocx` files (Roc, markup, Roc again in
holes, CSS in `<style>`), which two editor packages use:

- `just vscode-extension` installs the VS Code extension: highlighting, and a `rocx` task type.
  Run Task lists `dev <dir>` and `check <dir>` for each app in the workspace (or any command, such
  as `just dev`), and each build's output becomes problems at their `.rocx` lines.
- `just orca-plugin` installs the [Orca](https://github.com/stablyai/orca) plugin, which highlights
  `.rocx` and `.roc` files.

There is no language server yet: what the editor shows is what the build says. `just grammar-check`
tokenizes every `.rocx` file, fails on one whose markup the grammar leaves open, and then runs the
extension's tests.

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
  encryption (`AesGcm`), P-256's key pairs, ES256 and ECDH (`P256`) and random bytes; values in
  memory by key (`Kv`: TTLs, atomic counters, a size limit); channels (typed live updates, one
  stream per tab, told when a subscription was dropped or its tab went); and actors (typed asks,
  tells and timers, one message at a time, their state and timers kept in the database when there
  is one).
- Some things are packages rather than platform features: files (`packages/storage`: S3, a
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
  dist/, from a Mac too, with the database engine the app's program names alone and no debug info;
  `rocx build --image` puts it in a container image with nothing else in it, written by rocx (no
  Dockerfile, no Docker to build it): a hello world's is 3.7 MB to send.

`server/README.md` has every module's API, and the docs' [platform pages](https://roc-solid.github.io/platform)
and [reference](https://roc-solid.github.io/platform/reference) cover each part.

**The browser platform** (`web/`). The app's page is one wasm module: the app's Roc linked with
rocx-engine (`engine/`, D-158), which keeps the graph of signals, memos and computations and a
document of its own, so Roc's calls to it never leave the wasm. A small script, `web/engine.js`,
applies each change to the page, hydrates the server's HTML by claiming its nodes for the engine's,
passes events in, and does what only a browser can (requests and streams, history, animations).
`web/README.md` explains how.

**A native host for phones** (`native/`, an experiment). `rocx dev --android` runs an app's pages
as Android's own views, with no WebView and no JavaScript: the same engine, under rocx-native
(`native/core`), the phones' renderer and services (CSS, layout, motion, HTTP). An iOS shell
(`native/ios`, Rust and objc2) runs the same pages in the simulator. See
`spike/native-apps/README.md`, `spike/one-runtime/REPORT.md` and `examples/pomodoro`.

## Repository layout

| Where | What |
|---|---|
| `rocx-cli/` | rocx itself, in Roc on the CLI platform: the command (`main.roc`), the transpiler (`Transpile.roc`), scoped styles (`Styles.roc`), routing (`Routes.roc`), the build (`Build.roc`) and its warning when the browser's copy reaches server-only code (`ServerOnly.roc`), stories, error remapping (`Remap.roc`), `rocx fmt`, `rocx dev` (`Dev.roc`; `SiteDev.roc` for `just dev`), `rocx check --sql` (`CheckSql.roc`), `rocx build`'s release (`Release.roc`), image (`Image.roc`) and static copy (`Static.roc`), what a page loads made smaller for them (`Minify.roc`, `Shake.roc`), `rocx new` (`New.roc`), `rocx agents` (`Agents.roc`), `rocx render` (`Render.roc`), the help and the steps' look (`Help.roc`, `Term.roc`), versions and `rocx upgrade` (`Versions.roc`), the hosts and compiler it builds with (`Hosts.roc`), and the docs site's generated modules (`Site.roc`, `SiteSources.roc`, `SiteReference.roc`). Built into `bin/rocx`. `rocx-cli/rocx.mjs` lets the JavaScript tests call its functions by name (`rocx internal`) |
| `cli/` | The command-line platform rocx runs on: its Roc modules (`cli/platform`: output, files, commands, a watched directory tree, signals, a GET of a local server, a WebSocket, and `Events.next!`, the one wait) and its Rust host (`cli/host`); see its README |
| `agents/` | What rocx tells coding agents (D-108): `block.md`, the block `rocx agents` writes into an app's AGENTS.md, and `guide.md`, the guide it points at (`.rocx/agents/guide.md` in an app). Both ship with each version |
| `server/` | The server platform: native Roc in a Rust host (tokio, hyper, Postgres or SQLite, plugins, channels, actors, `Kv`); see `server/README.md` |
| `web/` | The browser platform: the modules components are written with (`Html`, `Solid`, `Router`, …) and HTTP's (`Server`, `Endpoint`, `Channel`, `Events`, `Middleware`), which the server platform shares; its host (`web/host`: rocx-engine built for wasm32, linked into each app's wasm), Roc's memory there and on the phones (`web/memory`), and the page's side, `engine.js` and `start.js`; see `web/README.md` |
| `packages/` | The ecosystem. Each package has a README, a `PROPOSALS.md` of what it waits on, and a page on the docs site. A package whose modules use the server platform names it in its `main.roc`, with a `browser.roc` beside it for what the browser's half sees |
| `packages/charts` | Bar, stacked bar, line, stacked area, sparkline, donut, scatter and heatmap charts, styled by custom properties or coloured by their data: the arithmetic in plain Roc (scales, round ticks, SVG paths, in `Dec`), the components copied into each app |
| `packages/forms` | Zod-like schemas: one for the page and the endpoint, issues shown in place, `LiveForm` |
| `packages/auth`, `stripe`, `jobs`, `email`, `push`, `audio`, `vibrate`, `local` | Plugins: sign-in by mailed links and at providers, with sessions, middleware, two-factor sign-in, the app's users and their roles (`Auth.plugin`), payments and subscriptions through Stripe's Checkout and Customer Portal or the app's own billing page, its webhook kept in step (`Stripe.plugin`), jobs and cron in the app's database (`Job.plugin`), email over SMTP or the dev mailbox (`Email.plugin`), Web Push (`Push.plugin`, `<PushButton>`), sound files from a handler (`AudioPlayer.plugin`), the phone's vibration (`Vibrator.plugin`), signals kept on the device (`LocalStore.plugin`, `Local.signal!`) |
| `packages/ai` | Claude from the server, through Anthropic's Messages API: an answer whole (`Ai.ask!`), streamed to a page as it is written (`Ai.stream!`), read into a Roc type (`Ai.extract!`), a model that uses the app's functions as tools, packages/tools' `Tool`s (`Ai.run!`), and agents, each usable as another's tool (`Agent`); conversations kept exactly (`Message`), each turn's tokens on the log (`Ai.plugin`) |
| `packages/tools` | What a tool is, for a model to use (`Tool`, what it answers, `Content`, and any JSON, `JsonValue`), on no platform: packages/ai gives tools to Claude and packages/mcp serves the same tools over MCP |
| `packages/storage`, `crypto`, `qr`, `websocket` | Files in a bucket whose URL says where (S3, a directory, memory) with signed URLs; SHA-256, HMAC, HKDF, Base64, hex and UUIDs (version 7 and 4) in plain Roc (and SHA-1 and Base32, for authenticator codes); QR codes and `<QrCode>`; a WebSocket client (`ws://`, `wss://`) on the server's `Tcp` |
| `packages/admin`, `guard`, `intl`, `markdown`, `mcp`, `otel`, `posthog`, `presence`, `testing`, `video`, `virtual` | A Django-style admin for the app's tables (and the jobs console, a route tree an app mounts); rate limits, feature flags and request guards; formatting and translations; Markdown with typed frontmatter; an MCP server; OpenTelemetry metrics and logs; PostHog error tracking; who is here; test helpers; videos made of components, played live or rendered to MP4 and WebM; virtual lists |
| `packages/dbcheck` | What `rocx check --sql` checks rows with; apps don't import it |
| `packages/headless` | Chromium's headless shell driven from Roc, on the CLI platform: what `rocx render` films videos with; apps don't import it |
| `examples/` | Whole apps, each with its README and tests ([Examples](#examples)) |
| `templates/` | The app `rocx new` copies (`templates/app`), and its tests (`templates/test`) |
| `release/`, `flake.nix`, `nix/` | A release of rocx: what is built per target, the archives, `install.sh` (from `install.sh.in`) and its smoke test; the Nix flake, and the release it names (`nix/release.json`) |
| `benchmarks/` | Roc Solid's entries in js-framework-benchmark, and the script that measures them |
| `site/` | The docs site: pages in `routes/`, components in `Ui/`, demos in `Demos/`, real examples in `examples/`, its program in `main.roc` ([The docs site](#the-docs-site)) |
| `editors/` | The `.rocx` grammar, the VS Code extension and the Orca plugin |
| `engine/` | rocx-engine, the one engine every target runs (D-158): web/platform's hosted functions, signals, memos, effects, the document, navigation, actions, channels, and the server's render (its server mode, which writes the HTML). Rust with no std, one thread; what it can't do itself it asks of each target's `Platform` |
| `native/` | The phones' hosts, an experiment: rocx-native (`core`: the renderer and services under rocx-engine: CSS, layout, motion, SVG, HTTP), Android's shell (`android`, `android-dev`), iOS's (`ios`, Rust and objc2, on the simulator), and a Mac runner (`mac`) that renders without drawing, for tests |
| `test/`, `web/test/`, `site/test/`, `server/test/` | Tests: the transpiler, routing and `rocx` commands; the browser platform; the docs site in a browser; the server platform |
| `spike/` | Experiments and designs, each with a `README.md` or `DESIGN.md` |
| `ARCHITECTURE.md`, `DECISIONS.md`, `TODO.md` | How the pieces fit now, why things are as they are (D-001 onward), and work still to do |

## The docs site

`site/` is a Roc Solid app and uses everything above. Its pages, in `site/routes`, are Roc Solid's
front page (`/`) and four parts: rocx (`/rocx`, `/syntax`, `/components`, `/routing`, `/calls`,
`/safety`, `/tooling`, `/showcase`), the platform (`/platform`, …), the ecosystem (`/ecosystem`, and a
page for each package: `/ecosystem/charts`, …), and the examples (`/examples`, and a page for each
app). `site/main.roc` is its program.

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
- **Under a path.** `node site/build.mjs --base=/rocx/` builds it for a host that serves it under a
  path, as a GitHub project site would: every URL in a page begins with it.
- **Publishing.** `just deploy-pages` publishes `just site`'s output to https://roc-solid.github.io/
  as the one commit of the `main` branch of Roc-Solid/roc-solid.github.io, force-pushed: `site/dist`
  alone, no source. It refuses a dev build, and any file that holds a private path.
- **Developing.** `just dev` (`rocx site dev`) builds with Roc's dev backend on each save and
  restarts the server, and open pages reload. An edit to rocx itself builds rocx again, and the loop
  goes on in the new one.

## Tests

```sh
just test
```

- `test/transpile.test.mjs` covers the syntax, `test/routes.test.mjs` routing, and
  `test/e2e.test.mjs` builds an app with routes and checks where a type error is reported. Other
  files in `test/` cover `rocx check`, `rocx check --sql`, `rocx dev`, `rocx new`, `rocx agents`,
  versions and the install, `rocx build --static` (a copy served as files and used in a browser) and
  `--image`, photos' copies (`enhanced:src`), a package's components copied into an app, stories,
  styles, formatting, content, and that no package is copied into an app by hand.
- `roc test` runs every Roc module's `expect`s: rocx's own (`rocx-cli/main.roc`), the site's
  (`site/main.roc` imports the platform's modules, the pages and their components, the demos' rules,
  the highlighter) and each package's (`packages/<name>/main.roc`).
- `web/test/platform.test.mjs` builds components on the browser platform, renders them in Node as
  the server does (the engine's server mode, in a test build of the same wasm: web/host's `render`
  feature), then hydrates and uses them in a browser: signals, `if`, `match` and `.map` in holes,
  boundaries, contexts, documents, memory. `web/test/navigation.test.mjs` covers navigation in place.
  Before them, `cargo test` runs `web/memory`'s own tests (a run that unwinds freed, a box handed
  over still held).
- `just test-engine` runs the engine's own Rust tests, with the features the phones' dev client and
  the server build it with (`cargo test --features dynamic` and `--features server` in `engine/`),
  and the phones' (`cargo test -p rocx-native --features dynamic` in `native/`: the projection, CSS,
  layout).
- `just conformance` (`test/conformance/`) runs web/test's pages step by step on each target: the
  browser on the engine in Chromium and in Gecko, and the phone's engine through
  the phones' runner (`native/mac`, on macOS or Linux), comparing the documents after each step with
  the recorded reference (`test/conformance/reference/`) and listing what differs; `--check` fails
  on a difference. The reference is runtime.js's documents, from master's last commit before D-158,
  for every page it rendered; a page changed since is recorded again from the engine (`--record
  --pages <page> --targets web-engine`), its diff reviewed as the change it is.
  `test/conformance/compare-hosts.sh` and `compare-server.mjs` compare the server's
  pages, byte for byte, with a host from before D-158; `just measure` (`benchmarks/measure/`)
  measures two trees side by side (downloads, render times, js-framework-benchmark).
- `site/test/site.test.mjs` builds the docs site, starts its server, hydrates every page strictly and
  uses every demo in a browser (the game with real keys). It compares every page the server renders
  with the site's browser half rendering it in Node (the same engine, in wasm), byte for byte
  outside its `<NoHydration>`s, both natively and as the files GitHub Pages serves.
- `server/test/server.test.mjs` calls a small app on the server platform over HTTP: crashes and
  memory, streams, pages of components and, with `DATABASE_URL` set (`just db`), Postgres,
  transactions, migrations, jobs, cron, email over SMTP, live rooms, actors across a restart, and a
  graceful stop. `server/test/sqlite.test.mjs` does the same database, jobs and cron tests on SQLite
  and on Turso, which need no database server. Beside them: the app's context
  (`context.test.mjs`), `--env-file` (`envfile.test.mjs`), and the host's entries from Roc
  (`host-entries.test.mjs`, which also checks that `server/platform/Host.roc` declares
  web/platform's hosted functions as web/platform's `Host.roc` does). The server host's own Rust
  tests (`server/host`: a socket's read given up on losing no bytes, plain and over TLS, and the
  proxy, log, `Kv`, `.env`, photo and static file modules' own) aren't part of it: `cargo test
  --lib` in `server/host` runs them.
- `packages/testing/test/` tests that package's helpers against an app it builds; posthog, slack,
  and the guard, push, auth, stripe, ai, video and websocket packages' examples, have tests of their
  own (stripe's against a stand-in for Stripe's API, ai's against one for Anthropic's Messages API,
  slack's against one for Slack's Web API and Socket Mode, video's running `rocx render`,
  websocket's against a WebSocket server written in the test);
  packages/headless's drive Chromium from a Roc program (the DevTools protocol, which Gecko doesn't
  speak: Chromium alone there).
- `templates/test/template.test.mjs` makes an app from `templates/app` as `rocx new` would, for
  each database (SQLite, Turso, and Postgres with `DATABASE_URL`), checks it (`rocx check`,
  `rocx lint`, `rocx check --sql`, its expects), then builds and starts it and signs in as people
  do, in a browser too on SQLite.
- `release/test-install.sh` (`just release-test`) installs a release from its own archives and
  takes a first app from `rocx new` to signed in: the release workflow's smoke test.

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
its element to hold still and presses the middle of its first box that is it (a link may wrap).

**CI** (`.github/workflows/ci.yml`) runs six jobs side by side on every push to master and every
pull request, on GitHub's Linux runners on arm64, with the fork's compiler prebuilt for them:
`just check`; `just site`; `just test-rocx` and `just test-web` (with Chromium and Firefox);
`just test-server` (with a Postgres); `just test-engine` and `just conformance --check`; and `just
examples`. After `just check`, it times checking (`just check-times`: each example's and the site's
`rocx generate` and `rocx check`, with no cache) into the job's summary, against the last green
master run, and warns when a check got slower by half. After `just site` and `just examples`, `just
sizes` puts each app's browser download, raw and compressed, in the job's summary against master's
last run: information, never a failure. A scheduled workflow (`.github/workflows/compiler-bugs.yml`,
weekly and by hand, on macOS) runs `just compiler-bugs-upstream`: each compiler bug's repro with the
fork and with upstream's newest nightly, saying which of the fork's fixes upstream has. A change to `roc_fork_commit` in the Justfile needs its compilers published first, on the machine
with the fork: `just setup` (the Mac's), `just roc-fork-linux` (Linux's on arm64, cross-built by
Zig; `just roc-fork-linux x86_64` too, for a release), `just publish-roc-fork`, then the SHA-256s it
prints in `roc_fork_sha256_<platform>`.

**Releases** (`.github/workflows/release.yml`) run on a tag a maintainer pushes, a date
(`v2026.11.25`). It builds what each target needs (`just release-hosts`, on Linux and on a Mac),
packs the archives with the fork's compilers (`just release-compilers`, `just release-pack`),
installs each from them and takes a first app to signed in (`release/test-install.sh`) on macOS and
in bare Alpine on arm64 and x86_64, then publishes the GitHub release and commits the
`nix/release.json` the flake reads. Run by hand, it is a dry run that publishes nothing.

## License

MIT: see [LICENSE](LICENSE). A release's `NOTICES` lists the licenses of what its binaries are
built from.
