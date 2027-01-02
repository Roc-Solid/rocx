# TODO

What still needs work, and where its details are, so nothing is lost between sessions. This file
only points; the details stay where they live:

- decisions, built or proposed, are in `DECISIONS.md`;
- each package's ideas and questions are in its `PROPOSALS.md`;
- each platform's known limits are in the "Not yet" sections of `web/README.md` and
  `server/README.md`.

When an item lands, delete its line here in the same commit. Check an item against master before
you act on it. The sections: bugs; what waits on the maintainer's decision; the next work, by area;
and what is parked, with why.

## Bugs

- **A `<pre>` or `<listing>` whose text starts with a newline doesn't hydrate**: the HTML parser
  drops a newline just after their start tag, as after `<textarea>`'s, so the server's text is one
  newline short of the engine's. The server (`engine/src/server.rs`'s `write`) and `Html.to_str`
  could write one more, as they do for a textarea (D-244).
- **A stopped leave several entries back is retried one entry back** (read in the code, 2026-12-27, no
  test yet): `engine/src/nav.rs` asks the listeners with how far the leave goes (`may_leave`'s
  `delta`, such as -3 for a history jump), but `retry` goes to the entry before this one for any
  negative `delta`.

Found by running every example and sample on 2026-12-28 (each seen happen; none has a test yet):

- **Data can be lost:**
  - The server doesn't close its databases as it stops (`server/host/src/db`'s pool is a static), so SQLite
    never moves the `-wal` into the file: a copy of `app.db` alone, after a clean stop, can hold no tables.
    The docs say to copy every file; closing the connections would make the plain copy whole.
  - `rocx build` deletes `dist/` whole (`rocx-cli/Release.roc`), a database in `dist/data` with it, and says
    nothing: refuse, or keep what the build didn't write.
- **A page says "Live" after its connection is gone** (examples/checkboxes, quiz and board, cut off through a
  proxy: still green 45 s later). `Channel.Event` has no case for a lost stream, so an app can't know.
- **`rocx dev`:** restarts at each write to a Turso database (`.db-log` isn't among the files `Dev.roc`'s
  `app_edit!` leaves out); misses a `.env` or a `static/` made after it started; doesn't come back, as its
  message says it would, once a deleted `.env` is followed by a save; builds again for any file written in the
  app's folder (a log, `board.tar`).
- **Builds that fail:** a `+mount.roc` at `/admin` on macOS, where `Generated/Admin` and the package's
  `Generated/admin` are one folder; an app whose only pages are mounted ones ("the app's pages weren't found in
  the wasm", `split/src/lib.rs`, though `rocx check` passes); `guard.Checks` in a browser's program, which
  `packages/guard/browser.roc` lists and which imports `pf.Server`.
- **packages/otel:** a file the host sends (`FileStorage.serve!`, `Server.stored`) is counted with status 200
  when the client got a 404, 206, 304 or 416; a gauge with a counter's name and other attributes is sent as
  the counter's point, not dropped (`Points.add`).
- **Examples:** notes' Preview is blank at a phone's width (`.editor:has(.tabs:not([hidden])) .preview` wins over
  `.previewing`, `Ui/Editor.rocx`); uptime's status page is wider than a 320 or 360 px screen, its charts'
  labels leave their card at 1200 px, and it says "failed 1 checks" and "no answer in 0 s"; its alert mails give
  up after five tries in 15 seconds; quiz's podium shows at once though it is written to rise (nothing plays the
  first time a list settles), and "Go on now" is below a 1080 px screen; Rack's ⋯ button's focus ring is
  cut off at 60rem and wider, and its iOS picture is of an older layout.
- **Small:** `yes` sent for a Bool field is refused with "is yes or no (on, true or 1; …), not "yes""; a row's key
  as a string with its index (`key={"r${i}"}`) says "Nothing is named i" and not to write `key={i}`;
  `<VirtualList row_height={0}>` is 0 px high, not 1; a package named by an absolute path isn't found for a
  `content/` collection; the dev mailbox speaks of a week though nothing expires; `rocx help nonsense` and `rocx fmt
  <no such path>` exit 0; "auth: auth:" and "Roc crashed Roc crashed" in two messages; `just db-bench` can't be
  told where to write, so a quick look replaces the committed results; the docs' components page is wider than an
  800 px screen; `pages.txt` names a `<Lazy>` part's chunk that its page already lists.
- **On Android** (each compared with Chromium; `native/README.md` lists the known gaps): a static `style="…"` is ignored,
  so `<VirtualList>` doesn't scroll and stops after its first rows; a select's list on a dark page is black on
  dark; a block `<img>` with a width and a height grows to its picture's shape (inline it doesn't); `aria-label`
  on a button with text is ignored; Tab skips a link inside a line of text, and stops on a radio's `<label>` as
  well as the radio; a required radio group left empty says nothing; `<button>` isn't border-box;
  a `box-shadow` with an offset and a blur is a hard band; an inline background has a hole where an element is
  nested; `<dialog open>` takes the full width; links between a mounted tree and the app's own pages open the
  system's browser, without the app's session; the dev client reloads to `/`, not to the page shown; `--aab`
  with no release key calls Android's debug key the app's upload key; `native/evidence/run.sh` with no argument looks
  a folder above the repository.

## Waiting on the maintainer's decision

- **examples/rack's start screen** (`examples/rack/stories/Intros.rocx`): the app's (a card for a
  new game and one for the games played, with the last game's result) or a plainer draft (two
  buttons). The other goes, and the file with it.
- **examples/rack: how the moves show bonus squares** (`examples/rack/stories/Bonuses.rocx`, three
  drafts: the board's colours on the tiles, labels under them, the points counted). The one picked
  goes into components/Spelled.rocx and the file goes; each letter's bonus is already in
  `Rack.Face`.
- **A small example choice:** examples/quiz's reveal could colour each bar as its choice (`color`,
  D-130).
- **The phones' design:** open questions 3 and 9 in `native/DESIGN.md` §15 (form
  controls; where the conformance suite runs).
- **Roc Solid's actions against Solid Router 2.0's** (D-117 to D-124, D-249): Solid Router 2.0
  (2026-11-17, on Solid 2; its README's migration guide calls it 1.0) renamed `action` to
  `formAction`, deprecated `useAction` with no replacement (code calls the server function or a
  core `action` directly), and dropped `useSubmission`: what is on its way is Solid's optimistic
  primitives' (`createOptimisticStore`), fed by the action's `.onSubmit(...)`, and `useSubmissions`
  lists settled submissions. rocx keeps 0.x's submissions, in one value since D-264 (`use_action!`); D-249's context
  says what moved. Its `onSubmit` is `on_submit!` (D-266). Whether, and how, rocx
  follows (its README's "Form actions" and its migration guide's "Data APIs (Solid 2)").
- **A `<Lazy>` part the server rendered, hydrated on its own (D-254's hydrating (b), then (c)):**
  the page hydrates without waiting for the part's chunks, the part's server HTML kept inert until
  they are in and then claimed in place (React 18's selective hydration); then (c), the chunks asked
  for only when the part comes near the screen or is touched. Either can follow without an app
  changing a line. Today a rendered part's chunks load with the page's, before it hydrates.
- **Packages apps reach for, discussed 2026-11-27** (no UI components for now, the user's call):
  - **packages/teams:** teams, memberships with roles, invitations (auth's `then` already has room
    for an invite's page), team-owned API keys. Open: the team from the URL or the session; fixed
    roles or the app's own; a personal team each; whether stripe's customer can be a team's.
  - **packages/search:** SQLite's FTS5 and Postgres's full-text search behind one index (weights,
    ranking, snippets, escaped queries, prefix matching), kept by triggers. Open: refusing Turso
    (no FTS5) or a `LIKE` fallback; the plugin making the index's tables or the app's migration;
    stemming off by default.
- **Chat bots (D-153).** Telegram and Discord as packages with packages/chat's methods (Discord's
  slash commands need Ed25519, which packages/crypto doesn't check yet); buttons for an approval
  card; replies in a thread without a mention; more than one message answered at once (the
  PROPOSALS.md of packages/chat and packages/slack).
- **packages/ai's next users (D-085).** examples/notes' assistant on its MCP tools (`Ai.run!` over
  `Agents.server.tools`, one tool for both), and Plate's meal from words, as its photo is (`Ai.extract!`).
- **packages/markdown:** open questions 1, 4 and 5 in its `PROPOSALS.md`:
  - trusted HTML;
  - heading ids;
  - whether the CommonMark/GFM spec examples (CC BY-SA 4.0) stay in a public repo.
- **packages/guard:** a question in its `PROPOSALS.md`: the rate-limit headers.
- **packages/flags:** a question in its `PROPOSALS.md`: which variable names the environment.
- **packages/auth:** two-factor sign-in's next steps (D-081), in its `PROPOSALS.md` §5: a user's
  wrong codes counted across sign-ins (today five a sign-in, and a provider's sign-in can start
  again uncounted), trusting a browser for a while, a session that says it passed a code. A password
  reset by mail (§1) and passkeys (§2) wait there too.
- **packages/presence:** the questions at the end of its `PROPOSALS.md` (a room by the page's path,
  the timeout).
- **packages/stripe (D-082):** the question at the end of its `PROPOSALS.md` (`rocx new` offering
  it; `past_due` keeps counting as paying, the maintainer's answer of 2026-11-30), and one run of its example against Stripe's own test
  mode (test keys, `stripe listen`, the prices its README names): its tests met only a stand-in
  written from Stripe's reference, so an object Stripe writes otherwise would show there first. Its
  proposals (fulfilling from the page Checkout goes back to, Stripe Tax, metered billing, plan
  changes from the app, Connect, embedded Checkout) wait for an app that needs them.
- **The other packages' `PROPOSALS.md`** (admin, forms, intl, mcp, otel, push, testing) have more
  ideas and questions waiting.
- **The VS Code extension on the Marketplace**: needs a Marketplace account (the user's call); until
  then `just vscode-extension` installs it from a clone.
- **Fixes prepared on the fork wait for the user to open them as PRs**: each pair of commits of the
  pin's (below, "The Roc compiler"; the one that says where an `expect` failed answers upstream's
  issue 11840, the one for a mistake in a field's default its issue 14294).
  One bug that upstream still has has no issue there: `rigid-row-rematch`, whose `ISSUE.md` is a
  report ready to open (test/compiler-bugs/README.md says what upstream has been told of the
  others).
  Nothing is pushed from here. Its compiler is, as a binary (D-069): a release of this repository
  per pin, for CI and `just setup` without the fork, so a pin bump runs `just publish-roc-fork` and
  puts the SHA-256 it prints in the Justfile before it lands.

## Next work

- **Passwords in Roc again (D-260).** `Password` is the server's host's because Argon2id in pure Roc
  (branch `spike/password-roc`: BLAKE2b, Argon2, bcrypt, checked against the RFCs' vectors) is about
  1.75 times slower than Rust at `--opt=speed` and seconds slow at `--opt=dev`. The cause is the
  compiler's: `List.set` in a loop checks the list's uniqueness each time, so LLVM can't hoist it or
  vectorise the loop. With that fixed in the fork, the spike's code could be packages/crypto's, on
  every target, with the same API.
- **D-052's record update for a component's `view!` could go** (rocx-cli/Getters.roc,
  Transpile.roc): a component's `view!` has a typed record of props since D-217 (an unknown type is
  refused, D-039), so rocx writes a spread's fields out. It isn't dead code yet (checked
  2026-12-04): a route file's `view!` has no type written (`view! = |props|` in a `+page.rocx`), so
  its record's fields aren't known (`View.fields` and `all` empty: every field read as a getter,
  `{...props}` a record update), and a pure `view` and a spread of any other record keep the update
  too. It goes once rocx knows a route file's props as it knows a component's.
- **Stories as tests, next (D-224, D-258).** `rocx test` asks the server for each story's page and
  gives its `test` the story's own part; `--browser` opens each page in Chromium. What it doesn't
  do yet:
  - A story's `test` over the live page's part too, and clicks in a story (a `play`):
    packages/headless's PROPOSALS.md, 4.
  - `rocx test --browser` in Gecko: packages/headless speaks no WebDriver BiDi yet (its
    PROPOSALS.md, 1).
  - `rocx test --browser` watches a page as it loads and hydrates and for two frames after: what
    it says later (a `console.error` in a timer) isn't seen, nor what only the browser's own log
    has (an image that didn't load, a 404): `Log.entryAdded`, read beside `console!`, would have
    it, once a run shows it adds no noise of the browser's own (a favicon, a deprecation).
- **The rest of the apps' JavaScript tests in Roc** (D-218): what still needs Node is a real
  browser (packages/headless's PROPOSALS.md, 4), an event or channel stream read as it comes, and
  things done at the same time. `Test` could gain a stream reader (`Http.fetch_chunks!` to the
  server itself) and run requests at once; `rocx new`'s template's tests (templates/test) move too.
  What the conversions missed, each a test kept in Node or a helper written twice: settings for the
  test server (`rocx test` gives it no environment: `ADMIN_PASSWORD`, a short lease, `OTEL_*`), the
  server's log to read, a cookie set by hand (`Test.set_cookie!`), plain-form and flash helpers,
  and in `Dom` an element's accessible name, a heading's level, a name or text matched in part,
  and an error tag of its own (its `NotFound(Str)` meets `Db.one!`'s `NotFound` under `?`).

### Decided by the maintainer on 2026-11-30, to build

- **An installed rocx builds the engine's crates when cargo is there** (D-158): the app's features
  only, as a build from a clone; with no cargo, the whole engine as now. opt-level z for the engine
  is not taken (speed first).

### The engine and the browser

- **After the engine became a wasm of its own (D-279):**
  - `start.js` and `app.wasm` share one version (`?v=`), so a deploy that changes the app alone has a
    browser download `start.js` again (some 25 KB with brotli). Named by its bytes, as the engine is, it
    would be kept too; it names the engine, so it still changes with it. An old name is answered with
    today's file since D-281, which was D-148's reason not to.
  - Where the engine's data ends and the app's begins is fixed (2 MiB, 4,096 table places:
    `split/src/app.rs`), so a page's memory is at least that; hello's needs a third of it.
  - A phone runs another app's `app.wasm` as well as its own, but has no element to show one in, as a page
    has an `<iframe>`.
- **After the split by page (D-226):** an app's browser wasm is cut at its pages (`split/`, the
  planner in `plan.rs`). What that leaves, each in D-226's "Not in it":
  - A `<Lazy>` part (D-254) loads when it first renders, never ahead: Solid's `preload()` (on a
    hover, say, as a link prefetches) would start its chunks sooner.
  - A one-page app's wasm is one file, so its `<Lazy>` parts load with it: a one-page app with
    parts could be split by its parts alone.
  - The merges are greedy (`plan.rs`): a change to one page can move other pages' small pieces.
    In web/test/nav, giving the parts page its parts (D-254's "Measured") put small pieces of
    other pages into main and into a chunk three pages load: the twelve first loads came to 1.2%
    more. A merge that weighs every page's first load would be steadier.
  - Layouts as downloads of their own: a layout's code is in main, or in the chunks of the pages
    under it.
  - A page's start in the manifest (the last 4 bytes a page): main keeps a pointer a page in its
    list of pages, which the splitter could write into the manifest instead.
  - Binaryen over the pieces: the spike's numbers had `wasm-opt -Oz` over each file (about a sixth
    smaller raw, the same compressed from whole modules); it must keep the slots and addresses.
  - A link whose `href` is written out in markup and names no page could be marked as the
    browser's as rocx generates the app (as `data-rocx-reload` does), sparing it the question
    (`x-rocx-page: ask`) the first time in a tab. The transpiler would need the app's route table
    (its mounted trees' and its base among it), which it doesn't have: D-226 says why it isn't done.
  - A link from one mounted tree (D-167) into another, or into the app's own pages, is loaded by
    the browser, as before. Rendering it in place means making the root anew (another root
    layout, another stylesheet), which nothing does.
  - `rocx dev` builds one file, so only `rocx build` shows what a page loads; whether `rocx dev
    --opt size` should split too is open.
  - Unmeasured: a phone's browser; a slow network, where four files instead of one may matter
    either way. (Updates and memory are measured: D-226's Costs.)
- **The one engine's gaps (D-158; `spike/one-runtime/REPORT.md`, "The gaps"):** what they are is in
  the "Not yet" of `web/README.md` (the browser's download, its speed and memory, the files a
  handler is given) and of `server/README.md` (the server's render). The work on them:
  - The browser's download: what is left is the engine's core, the same in every app (about 330 KB
    raw of hello's wasm): smaller only by writing it otherwise, each a speed question; an
    installed rocx's hosts are above, under "Decided by the maintainer on 2026-11-30, to build",
    which also says opt-level z is not taken. Measured on js-framework-benchmark's keyed entry and
    not taken (the maintainer, 2026-12-08), so not to be tried again without a new reason:
    - One map for every value type: the engine's 21 maps keyed by an id put on one table of
      id → slot and a `Vec` of values each took 21 KB off the raw wasm but 1 to 4 KB with brotli
      (a table's copies for each type are nearly the same bytes, which brotli finds), left speed
      as it was, and took 0.3 MB more memory with 1,000 rows (0.7 after five lists made and
      cleared: each id held twice).
    - `Html.attribute!` with only the kinds an app uses: every kind's case is in every app's
      wasm, but leaving out all the benchmark doesn't use took 2.9 KB off with brotli at most,
      and getting there means each attribute carrying its own writer, which the templates read.
    - Less inlining in `run` and `build_in` (64 and 31 KB with `opt-level = 3`, D-205): by hand,
      a function at a time, each to be measured for speed.
  - The browser's speed and memory: on js-framework-benchmark (2026-11-29), 3 of 10 samples of
    updating every tenth row take about 42 ms where the rest take 15 (runtime.js 17): find what
    lands in those (the idle sweep, a GC, memory growing) under the runner's 16x slowdown. Swapping
    and removing a row measured 1.09x and 1.05x in one run and 0.78x and 0.97x in another (a small
    change to a long list runs the list again: since D-197 a row kept makes no box and its key
    isn't copied to be looked up, a quarter off those two; `settle_for` still hashes each key four
    times a settle, which row keys interned as ids would end). The wasm's memory with 1,000 rows is 7.6 MB (15.5 before D-196,
    which sized a computation to 240 bytes and a node to 64, and sweeps a cleared list's garbage
    before rows are made; 8.4 before D-206's allocator); what is left of it, by size: Roc's own
    boxes (eight a row, each with rocx-memory's header), the row's key copied as text into each map
    and source that names it (17 small allocations a row), and the engine's tables. A list of
    10,000 rows cleared still holds 15 MB of the 56 it took: 10 MB is the document's blocks of
    nodes (157 of 1,024 nodes each, their ids spare), which go back only by ending the ids past the
    last node in use, and every place that reads a node by an id it kept would have to bear an id
    that is gone (the phones' hosts read them so); the rest is the spare ids' list and the
    allocation marks. Memory is never given back to the browser; a `<Loading>`'s fallback nodes
    stay once it reveals (its computations live on).
  - A file a handler or form is given: let go of with its owner, not kept by its `blob:` URL.
  - The server's render: a test each, against master's output, of where it does otherwise than
    signals.rs did; a release server without the parts of the engine it never runs.
  - rocx-memory's frames are per thread, not per engine; a phone's messages carry rocx-native's
    dev-client generation, not the engine's instance.
  - After a navigation a phone focuses nothing (the browser focuses `<body>`'s start): the
    maintainer kept it so (focusing a container makes Android's ScrollView follow it); an
    accessibility focus is the other way.
- **js-framework-benchmark: what is still slower** (D-074; `just js-bench`, `benchmarks/jsframework/`).
  `site/js-framework-benchmark.json` is the runner's run of 2026-12-27 at c350714a, on a Mac mini (the run
  before it was on another machine): CPU 1.48× the fastest (React 2.12×), run memory 3.0 MB (vanillajs
  1.9), the download 174 KB with brotli, three quarters of it the engine. Furthest behind vanillajs: replacing
  1,000 rows (96 ms, 56), swapping two (29, 17) and clearing 1,000 (44, 26). A cold load from a host with brotli
  copies is as soon as the others' (586 ms over fast 4G, vanillajs 567, React 595), most of it the
  benchmark's stylesheets.
  D-197 took a sixth off the script time of making rows and a quarter off a small change to a long
  list (a row kept makes no box, a known site's row isn't checked again, keys aren't copied to be
  looked up). What is left: each hole is a computation of its own; a list read again still runs Roc
  over every item (its key inspected, then made unique by the engine, D-232; a box made for `row_last!`'s fallback, which only a hosted function that takes the item
  itself would end, for about a twentieth of a small change). D-201 has rocx write a row's parts
  apart from its markup, so a row made builds no markup once its site is known (another twelfth
  off making rows). Left there: a pure component in a row is one part, built node by node (rocx
  can't see into it). Measured (2026-12-02, 1,000 rows made): a row with one static component (a
  `<span>` of two attributes) costs 1.25x the row with the span written in it, and one with a
  component whose props read the row too (a hole that makes the component's markup) 1.5x. A
  prototype that made each pure component's root markup a template site of its own (its parts
  apart, as a row's; pure, so the markup is still built, and the page asks for the site as it
  writes it) brought those to 1.1x and 1.33x. It would change what rocx writes for every pure
  component, and each would make its list of parts wherever it runs, the server too: not taken.
  The maintainer's direction (2026-12-02): put off until rows' speed is a problem an app has, and
  then by rocx writing a pure component's markup into the row that uses it, its props replaced by
  what the row passes, so the row's template holds the component's elements and a prop that reads
  the row is a hole of the row's (the row as if written without the component: 1.0x, and nothing
  changes outside rows). Not only for the simple case (a view that is one element reading
  `props.x`): a spike would say what a view with definitions before its markup, defaults,
  `children`, an `if` or a `match` at its root, components inside it, names of its own file
  (helpers, imports, its scoped style) and a rebuild when the component's file changes each take,
  and where an error in the markup written in is reported. Each part's JSON still writes its
  attribute's name again (`json_str` of `"click"`, of a class's name: a copy and a scan each); and
  the server, a phone and a page being hydrated build the parts and then the markup of them
  (a few lookups a row more than before). Running a row's holes' first runs in the
  row's own call (as Joy runs one call an update) would take most of the per-hole cost, but a hole
  that waits would then make its row wait: not done. The engine reads each run's JSON into a tree
  (0.6 ms of the 8 a thousand rows made take in the wasm, and next to nothing of a small change):
  the time is spread over some 25 small values a row, with no one place to take it from (its table
  of names looked up by length changed nothing), so only a reader that walks the text in place
  would, and `build`, `fill` and the templates read the tree in some sixty places. The wasm is the bigger part of what a page downloads. The entries can go
  upstream now: the repository is public and its compiler can be downloaded.
- **A `Failed` refusal's why for packages/posthog (D-163):** its middleware sends a 5xx's body as the
  error, so a `Failed` reaches PostHog as `Internal server error`, its why on the server's log alone.
  The platform's `ErrorLog` could tell the plugins too (a hook for failures, as jobs' `on_failed!`
  is for jobs), or posthog could read it from the log's events.
- **The rest of Solid 2.0 and Solid Router's actions:** see `web/README.md`, "Not yet".
- **D-052's dev warning's blind spots** (`web/README.md`, "Not yet": a read inside a helper call
  that takes arguments, or at the top of a `.map`'s row or a function child). The proposal: wrap
  any `!` call with arguments too, closing the extra `)` through the transpiler's open-bracket
  stack, and mark function children's top level as view bodies are.

### The server

- **Spans around the platform's own effects** (D-199's costs, server/README.md "Not yet"): a query,
  a request to another server and a command as spans of the call's trace, off unless asked (their
  volume), and `traceparent` sent with outgoing requests to the app's own services; then sampling
  (a ratio, or errors kept), so a busy app sends less.
- **A unique constraint's conflict as a 409** (D-208, D-250): `Db.Problem` has no case for it, so
  a store answers it as `DbErr`, a 500: the `Conflict` tag D-207 tried and left out.
- **The server's other limits** are in `server/README.md`, "Not yet": actors' timers set again at
  start, the x64 hosts never run here, D-057's interrupt told by a flag rather than by address.
- **enhanced:src's next steps (D-125):** what `server/README.md`'s "Not yet" says it lacks (colour
  profiles: convert with qcms or lcms2, or keep the profile in the WebP; AVIF beside WebP, in a
  `<picture>`, slow to encode; photos of listed other hosts, Open Food Facts' in Plate); a
  `rocx build` that makes the copies of the paths it can see ahead of a deploy; packages/markdown's
  `<Markdown>` writing its images with it (the journal's own renderer does), and presence's
  avatars; a photo in the journal (its pictures are SVGs, which have no copies); uploads resized as
  they come (a `FileStorage.put!` of a photo, by the same code); a route that refuses a signed-out GET
  (a private photo) is asked again every 5 minutes a page shows it: remembered longer.

- **The hosts' large modules** (audit, 2026-11-30): `engine/src/engine.rs` (7,200 lines, 258
  functions; its section banners are the split: building, rows and switches, events, requests and
  timers, what the hosted functions do, after `engine/{submissions,motion,templates}.rs`) and
  `native/core/src/native.rs` (6,300: the projection, the render and its ops, motion after layout,
  inspecting). No behaviour changes; `just test-engine` and `just conformance --check` cover it.
- **The engine's features are only checked in some sets** (`just lint-rust`: on wasm32 none, all, and
  all with `render`), and an app's browser build picks its own subset (`rocx-cli/Hosts.roc`): a
  `cargo check` loop on wasm32 over each alone.

### The CLI and tooling

- **D-070's leftovers.** `{...x}` is still a list's own hole: a `List` encodes through a
  container protocol (`encode_list`) that a hole's format could join, which would make it `{x}` too.
  A hole's error for a value it can't show names `encode`; `rocx check` could add a hint there, as
  it does for `{...record}` and for a `Bool` on an `aria-*` attribute (D-180). A match arm's name
  getter ends in `_ => Html.unmatched!(…)`, which a one-variant type would call redundant.
- **`rocx check --sql`'s blind spots** (D-058, built; `spike/db-checked/DESIGN.md`, §12, phase 5;
  `server/README.md`, "Not yet"), looked at again on 2026-11-29:
  - a column of an outer join's other side read as nullable: the hosts' `describe`
    (`server/host/src/db/{sqlite,turso,postgres}.rs`) would mark it from the statement's plan
    (SQLite's `EXPLAIN`, Postgres's `EXPLAIN (VERBOSE)`), as sqlx does, and `db::check`'s `Column`
    carry it; today its table's `not null` says (tasks' `lists!` reads a `left join`'s counts only);
  - SQLite's expressions typed (Turso's `get_column_inferred_type`), where SQLite gives none;
  - interpolated SQL: the examples' seven interpolations are calls, not constants (uptime's
    `iso("at")` and `day_ms.to_str()`, notes' `token_columns`, itself made of calls), so checking
    string constants alone would check none of them (only packages/auth's `user_columns`, which no
    app's check reads). Checking them needs each statement as it runs: the server noting each new
    one under `--debug`, for `rocx check --sql` to describe;
  - Postgres parameter types: the host's `describe` answers `param_types` already, which rocx reads
    nowhere. A call gives each parameter as a tag (`Int`, `Text`, `Bool`, `Null`, `Db.array`):
    a `Bool` where an integer is wanted, or an `Int` for a `uuid` or `jsonb`, fails every time and
    could be said; a `Text` can't be (the examples pass ids as text, which Postgres reads);
  - a description cache (sqlx's `.sqlx/`), for a Postgres app's CI without a database;
  - rows rocx has no type for, which the summary counts as not read and `--verbose` lists since
    2026-12-10 (rocx-cli/Sql.roc's `Unread`). The examples' ten are calls inside an expression
    (`Ok(Db.all!(…)?)`, `.map_ok(f)` after one, and sqlite-vs-turso's six under annotated
    bindings, five `said(Db.one!(…))?` and one `said(Db.all!(…))?`, one of them over several lines)
    or in a match's arm or an `if`'s branch. A helper the binding's type passes through unchanged
    (`said`) could be read as `?` is. And rocx could write out an alias with a parameter
    (`Pair(I64)`), one deeper than eight aliases, and a function's local one, as it writes out a
    module's plain alias;
  - packages' SQL checked per backend (packages/jobs, packages/push, packages/admin, packages/auth:
    their SQL is in no app's sources); the checks in the app's own compile; a check at run time
    (blocked by `test/compiler-bugs/two-formats-one-where`).
- **A lock on bin/rocx's build left by a killed Node process holds for ten minutes:**
  test/repo.mjs's `rocxBinary()` makes bin/.rocx-building a directory with no pid in it, which its
  `deadHolder` reads as rocx's pid file (`Hosts.rocx_binary!` writes one) and can't, so only the
  ten minutes take it over. Node could write its pid in it as rocx does.
- **`rocx internal` ignores SIGTERM:** the CLI host turns the signal into an event that `internal!`
  never reads, so only `kill -9` stops a stuck call.
- **A browser test waits forever on a browser that stops answering:** web/test/browser.mjs's `send`
  (and Gecko's) has no deadline, so when headless Zen's parent process spun (2026-12-10, examples/
  uptime's tables admin test in `just examples-release`) the test waited 15 minutes until it was
  killed; a rerun passed in 3 s. A call could fail after a minute, saying which.
- **spawnSync's `input` can stop part-way on macOS** (Node 24, an input past the socket's 8 KiB; it
  hung test/format.test.mjs, and `rocx-cli/rocx.mjs`'s `call` gives rocx its input as a file since
  D-172): benchmarks/measure/common.mjs still pipes a tar archive to `tar` that way.
- **`rocx check` checks the dev build**, whose `Html.read_at!` reads kept
  `effectful-closure-dec-default` from showing; a failure only the release program meets shows in
  `rocx build` alone. rocx could also check the release build's program.
- **`rocx check` and a running `rocx dev` share the app's `build/`**: a check during a dev rebuild
  once reported 111 errors that weren't there.
- **rocx's pid-file locks race** (rocx-cli/Hosts.roc's lock on a host's build and on
  bin/.rocx-building, Site.roc's on the site's build): each is a file made with `create_new!` and a
  pid, taken over when the pid is dead or the file old. Two waiters that both see a dead holder
  can each delete it, and the second deletion removes the lock the first one just made; a reused
  pid holds a dead lock for ten minutes. `File.lock!` (D-240, `flock`) has neither problem, but
  waits for nothing: a blocking form (`LOCK_EX` without `LOCK_NB`, said while waiting) would
  replace all three.
- **`rocx dev`'s watcher skips a directory named in its skip list at any depth** (cli/host/src/
  watch.rs, `skipped` and `walk`): an app's `routes/build/` or `routes/dist/` isn't watched. Only the
  app's own top-level folders should be skipped, but the site's plan and a mounted package's tree
  (its `example/build`) rely on the name matching anywhere: a skip entry for the top level alone
  (`/build`, say) beside the names that match anywhere.
- **`rocx dev`'s error overlay is lost when the server restarts without a build** (the `.env`
  saved while the last build failed, D-240): the overlay comes back with the next build that fails,
  or goes with one that succeeds. rocx dev could tell the restarted server the reports again.
- **`rocx dev --https` with `--android`** (D-241; rocx-cli/Dev.roc refuses the pair): the dev
  client speaks plain HTTP to the server, which sends another machine's plain requests to https://.
  The client would need the server's certificate, or its authority (mkcert's `rootCA.pem`), to trust.
- **rocx on Linux** (D-062, D-069, D-078): on arm64 it runs (CI's), its watching polls (inotify is
  the next step). x86_64: the release builds its host and rocx (cross-built by Zig on the Mac), and its
  fork compiler is published (D-115); neither has run on x86_64 here.
- **What is still Node** (D-062): the tests, `just site`'s full build (it times the wasm's render
  with `web/engine.js`; its static copy is `rocx build --static` since D-073), and the measuring
  scripts. All of `just site` in Roc would need a way to run the wasm, or to drop the measured
  rendering times. The video renderer is Roc since D-128 (`rocx render`, packages/headless);
  `site/example-shots.mjs` (screenshots of the examples) could move onto packages/headless next, and
  packages/testing's browser after it (packages/headless/PROPOSALS.md: Gecko over BiDi, drags and
  touch, `Dom` queries in a tab, an app's tests in Roc).
- **Zed**: needs a tree-sitter grammar for rocx, over faldor20/tree-sitter-roc (Zed's Roc
  extension's). That grammar parsed 524 of this repository's 563 .roc files cleanly (2026-11-24);
  what it doesn't know yet: `where [a.Json.Encodable(e)]`, where aliases (`a.Readable : where
  […]`), `??` defaults in a record type, `"\$"`, negative numbers in a tuple, `{ run! } = …`.
- **The rocx grammar (`editors/grammars`) reads two forms as the transpiler doesn't**: a `<` with
  a space after a lone `?` (`tried = f? <b`, the guess its `markup` comment owns to) opens markup,
  and a self-closing `<script src="/a.js" />` opens a script that never closes. `just grammar-check`
  leaves out the corpus cases that show them (`test/transpile/code/markup-starts.rocx`,
  `text/raw.rocx`); drop those with the fix.

- **Two of the transpiler's values are still text** (after D-248's typed parts): `handler_name`
  gives a handler's event and what it takes (`.value`, `.keys`, …) as `Str`, which `handler_fn`,
  `render_attr`, `is_handler_part` and the handlers' refusals compare with literals (a union, read
  once where the name is read, would be checked by the compiler); and a `.map` row's parts reach
  `row_template` as marked bytes in the code (D-201), as a row's code passes through `read_code`
  as text.
- **Three readers of Roc source still skip strings and comments their own way**, not with
  `rocx-cli/RocLex.roc`: `Transpile.read_code` (it writes the code as it reads it, markup in it),
  `Lowered`'s `in_string` (one place on a line), and the path readers (`Routes.quoted_at`, `Header`,
  `ServerOnly`: by line, by where `=` and `|` sit).
- **`rocx check --fix` stops in a .rocx file at the first markup refusal it has no rewrite for**
  (D-190): a `class:on??={…}` before a `key??={…}` leaves that one, and the rules' rewrites in the
  file's code, for a run after it is moved by hand (and `rocx check` names only that refusal, as
  the build stops there). A transpiler mode that notes each `??=` it refuses and reads on would
  make them all in one run.
- **`web/engine.js`'s op numbers are written twice**, as `case 1:` there and `self.op(1, …)` in
  `engine/src/dom.rs` (17 ops): one table in Rust and a test that reads engine.js against it. And
  `Shake.roc` reads engine.js by its indentation; when it can't (`Unshaped`) a build ships the whole
  file with a note, which this repository's own tests should fail on.
- **`rocx-cli/Value.roc` and `packages/tools/JsonValue.roc` are two JSON values** (numbers as `I64`
  in one, as text in the other), and rocx-cli's header already names `tools`; `pascal`/`snake`
  are written three times in rocx-cli.
- **Packing a release where Rust is Nix's** takes two steps by hand: `release/hosts.sh` finds no
  llvm-strip in that toolchain (`LLVM_STRIP` names one, or one on PATH is taken), and `release/notices.sh` no license
  texts in its sysroot (the pack then fails; `.tools`' rustup toolchain first on PATH has them).
  Either could look in `.tools/rust` by itself, as `just test-engine` does for cargo.
- **A compiler pin bump is five steps by hand, three SHA-256s pasted** (`Justfile`'s
  `roc_fork_commit` and its hashes, `setup` and `release-compilers` each with the per-OS case): one
  small data file that `publish-roc-fork` writes and both read, and a `just pin-bump <commit>`
  that ends with `just examples-release`. `just examples-release` could also run in CI nightly and
  on a push that moves the pin.

### Packages and examples

- **packages/oauth, next** (D-257): scopes, and then packages/mcp's `guarded` asking for one;
  CORS on the token and registration endpoints for a client in a browser page; a client's metadata
  document refused when its host resolves to a private address, as well as when it names one;
  token introspection (RFC 7662) and revocation (RFC 7009) endpoints for a resource server
  apart from the app.
- **packages/consent, next** (D-213): try it on Android and iOS; posthog's page script (replay)
  behind `<ConsentScript>`, with an option of posthog's that starts and stops posthog-js and
  identifies the person; Google's Consent Mode signals; and a line in `rocx new`'s template's
  README that server-side analytics needs no banner.
- **packages/file-storage's requests to S3 name their method as text** (AGENTS.md, "Match on unions,
  not on strings"; D-259 left it): `S3.roc`'s `Exchange` holds `method: "PUT"`, which `method_of`
  matches into an `Http.Method` for `Http.fetch!` and writes into the request SigV4 signs. It could
  hold an `Http.Method`, written as text only where SigV4 signs it. Nothing an app writes changes.
- **packages/file-storage: a signed link for another method, if one is wanted** (D-259): a signed
  link's method is `[Get, Put]` now, so an S3 link that deletes (or one for HEAD), which
  `S3.signed_url!` signed while it took text, can't be made. A `Delete` case would need the
  `file:` and `memory:` buckets' links to answer it too.
- **What D-249 left:** a form with a `.map` or `.try_map` isn't written back (`Err(OneWay)`), so
  a typed call to its endpoint goes as JSON and the log says why: a codec as zod's (`z.codec`), a
  field's way back given beside its way in, would write it. A renamed field inside a record of the record (a form of its
  own) is said only when the form requires it. `Action.retry!()` finds the latest
  when its handler is done, as `clear!` did before D-249: one the handler sent before it is the one
  sent again.
- **packages/auth's other refusals beside the database's** (D-211): `user_for!`'s `NoAddress` and
  `AddressTaken` (D-243), `user_with_address!`'s `NotAnAddress` and `impersonate!`'s `SignedOut`
  are still errors in one union with `DbErr`, where the two-factor functions and `link!` answer
  what a person decided in `Ok`. The maintainer's call whether they move too (their callers are
  `admit!`s, which can't `?` the database's errors into their `Str`, and admin routes).
- **What the examples' sweep (2026-11-30) left:** examples/notes' and examples/board's
  `Middlewares` build the 500 for a person who can't be read by hand (`Log.error!` and
  `Server.refused`) rather than D-163's way; they have the session, not the request. examples/plate's
  entry and ingredient delete bodies are `{ id : Str }` read by `number`: `I64`, as its paths are.
  examples/board's pages read endpoints in plain functions called in markup (`home!`, `people!`),
  where the guide shows a memo.
- **What the examples' review (2026-12-26) left:** examples/checkboxes' store answers `Ok` when a write found the database `Busy`. A guard on a
  match arm in markup that names what the arm binds (`Ok(made) if … made.id … =>`) warns
  `duplicate definition` in the generated code, a bug of rocx's: examples/notes' `just_made!` keeps
  its guard out of the markup.
- **A component's name in an app reaches the packages (seen 2026-12-27):** a second type in one of an app's
  component files that has the name of a package's component (`Notice :=` under the first type of
  `components/Update.rocx`, in an app that mounts packages/admin's pages) fails the app's check at the
  package's own `<Notice>`: `../admin/Notice is in scope, but it has no associated view!`. A bug of
  rocx's; another name for the app's type gets past it.
- **What the package examples' sweep left:** packages/auth's example's link and code
  pages read `?token=` and `?then=` once in their body (`SignInError.field(Router.location!…)`):
  `use_search_params!` where used. packages/stripe's account page goes down whole on a 502 from
  `GET /api/billing`: an `<Errored>` of its own around that part would hold it. packages/intl's
  example has no tests.
- **The rest of the admin pages as Roc Solid pages (D-167), in this order:** the dev mailbox
  (packages/email's `/__rocx/mail`) and the stories catalog (`rocx-cli/catalog.html`, vanilla JS) as
  trees rocx mounts under `/__rocx/` in a dev build, after which `AdminHtml`, `Look`'s HTML helpers
  and a plugin's HTML `early` pages go; then packages/flags' maintenance page (a 503 the app's
  `+error.rocx` draws) and the OpenAPI viewer (a component in a page, not `OpenApi.page_route`'s
  HTML).
- **"Back to the app" in packages/admin's consoles goes to `/`** (`Side`'s `to_app` in
  `Jobs/routes/+page.rocx` and `Tables/routes/+layout.rocx`): the HTML pages it replaced went back to
  the app's page the reader came from (`Look.back_to_app`, a cookie kept from the document's
  `Referer`), which a tree's page can't see. The dev mailbox still does it.
- **Mounted trees' limits (D-167):** on a phone a link into a tree opens the system's browser (the
  phone navigates by the app's table alone: give it each tree's); a static copy leaves trees out; no
  mount under a `[param]`; `rocx dev` watches only the trees mounted when it started.

- **Apps still keeping their own users (D-134):** examples/notes
  (`Store.person_for!`) and packages/stripe's example (`Accounts.made!`) onto `Auth.user_for!`; drop `crypto` from packages/auth/example's header if it
  builds without it.
- **packages/device** (`packages/device/PROPOSALS.md`): two tabs of an app in step (the browser's
  `storage` event; waits on a browser call that answers later, packages/push's PROPOSALS.md §5).
- **packages/presence's stores could compose (D-094).** Each store writes its signal from a read
  (`set_typing!(typing!().started(…))`), so its README says to call a store once per handler: two
  calls in one lose the first. Written with `Solid.update!` they compose, and that rule goes.
- **packages/websocket's next steps (D-152, its `PROPOSALS.md`):** compression (Discord's
  `zlib-stream`, `permessage-deflate`: DEFLATE in Roc or a host function); a background loop that
  waits on its socket and its mailbox at once, so a request can send through a socket the loop holds
  (packages/slack's replies from a handler) without waiting for the loop's next `Quiet`; `wss://`
  through a proxy.
- **packages/video's next steps (D-126):** a player that rests on its poster under
  `prefers-reduced-motion` (a `Platform` method answered by engine.js and by
  each phone's setting; a gap for any app today); one that starts as it scrolls into view (`on:inview`, D-198, is there; the player doesn't use it yet); real input
  scripted at frames (a demo's clicks dispatched, replayed when scrubbed back); `rocx render`
  feeding ffmpeg as it films, not after (D-128: the CLI platform can't write to a child's stdin
  yet); an audio track mixed in by ffmpeg; rendering on the server
  with an app's data (a plugin with Chromium and ffmpeg beside it: a video per post), which the user
  hasn't decided on.
- **examples/rack's next version** (`examples/rack/README.md`, "Later"): checking a word against a
  list kept on the device, under an open licence (the official Polish one has a licence of its
  own); changing a move of a game already finished, as one in progress is changed. Its phone apps in
  the stores wait on an upload to Google Play (its key and AAB are there: D-272, D-278) and on iOS's
  device build and signing (below). Its games' days are written in UTC: the device's time zone, asked as
  `Browser.languages!` asks its languages (D-164), would put a game started after midnight on its
  own day.
- **packages/intl's `Language.device_store!` settles once** (D-247): a device's language changed
  while the app is open (a browser's `languagechange` event, a phone's system setting) is followed
  only at the app's next start. Following it at once needs the change as an event on every target,
  `Browser.languages!` asked again when it comes.
- **Db's open ends (D-207):** a Postgres `numeric` column isn't read (postgres.rs `read`; a `Dec` is
  read back with `::float8`), as exact reading needs JSON numbers of any precision in the host. A
  unique constraint's violation is still `DbErr(Str)`: a `Conflict` tag on `Db.run!` was tried and
  left out, as its error union reaches every function that `?`s a statement (packages/auth's 47,
  then Auth's and every app's); D-207 says the options.

### Phones

- **A finger's pointer events on iOS**, as Android has them (`native/README.md`, "A finger's pointer
  events"): its shell sends no `touch`, so a chart there can't be pointed at. On both phones, an
  `<svg>`'s shapes other than `<rect>` don't hear a finger (`<DonutChart>`, `<ScatterChart>`).
- **A pinch by touch** (D-227): `on:wheel.turn` is the wheel's alone, so `<CandleChart>` zooms on a
  phone and a touch screen only by its menu's ranges. Two pointers held and moved apart would be
  the same `Html.Turn`.
- **`main.roc` isn't type-checked as a phone builds it** in an app with two or more pages:
  `rocx check` checks the browser's program, which is `paged.roc` there (D-226), so the root with
  the table is checked only as the server's `Generated/Root.roc`, not against the browser's copies
  of the app's modules. `rocx dev --android` and the phones' builds would say what it misses.
- **Android's next steps (D-063, D-158; an experiment, the web stays primary).** What the phones do
  now is in `native/README.md`. Next: SVG's gradients and patterns, on both phones
  (drawn as none: the night sky of journal's night-trains cover, its garden cover; an `<img>` of an
  SVG file is drawn since D-162), the ring of examples/board's selected colour, an APK that reads
  from the address it was started with (not the one it was built with), a person's check of the
  four examples (adb's taps drove them), the line in its `.rocx` file for each CSS warning a phone
  build prints and the dev client's builds with their stylesheet compiled (D-156), HTTPS's gaps
  (D-165: HTTP/2, `--trust` scoped to one host, rustls-platform-verifier 0.7 with the shell's move
  to jni 0.22), what `rocx build --android` lacks for a store (a bundle
  uploaded to Google Play, D-278; other ABIs), the app's icon on iOS (D-276), a button whose label wraps because its flex row is narrow (it keeps one
  line's height on Android, where a browser grows it), D-144's https App
  Link in place of its custom scheme (`rocx build --android` taking the URI, the manifest's `autoVerify`
  filter, assetlinks.json; checked on a phone with the release key), Google's sheet below Android
  14 (androidx's Play services path: its libraries), a form's post that leaves the site (a
  payment's checkout) in the tab too, `popover` with light dismiss, inline boxes in a line of text
  (an approximation now), `@font-face`, dark mode, a glide's lift above what clips it and view
  transitions' named groups (D-142's gaps), a dropdown wider than the room to its right (a large
  app's Connect menu runs off the screen's edge: the browser at the same width keeps it on screen)
  and one that opens with its item in an inverted box (the same app's header's More menu: a bottom
  above its top).
- **A phone's table gives every column the same width** (native/core's layout.rs: a row is a flex row,
  its cells alike), where a browser sizes them by what they hold: a heading that has room in a browser
  can wrap on a phone (Rack's score sheet, in Polish), and `vertical-align` isn't read there.
- **A fix in the phone's shell alone reaches no installed Android app** (D-268, D-275; seen 2026-12-27): the
  host's id is made from the platform and its glue, `hosted.rs`, `Calls.kt` and the app's own `android/`, not from the
  rest of `native/android` or from `native/core` (a layout's fix, say), so the installed app sees the same
  host with a new module and offers a restart, which brings the module and not the shell. It offers the new download only when something of the app's
  `android/` changed too. The shell's files in the id would announce every shell change: say which ones should.
- **Where an Android app differs from the page in a browser** (seen on one app, 2026-12-27): a bar with
  `position: fixed; bottom: 0` stands on the keyboard and covers the field, where a browser leaves it under
  (the screen ends at the keyboard: `RocxActivity`'s insets); an empty date field shows nothing, where a
  browser shows its format; an app opened at an address no route matches is blank, not the error page; one
  opened with no connection stays blank, for good, when its root layout reads in its body (the read has no
  answer; the app's own Kotlin half has to say so and offer to try again): the host could; an `<iframe>`
  is an empty box, which an app's page half can put a web view in.
- **What an update's CSS check doesn't see (D-275):** `rocx build --android --update` names the properties the
  oldest installed apps ignore, not a new value, selector or at-rule. `css::known` could list those too,
  once each is in a table as the properties are (`KNOWN`).
- **Updates over the air on iOS (D-268):** Android's work. native/core has the whole of it (`updates.rs`)
  but the shell's part: `Updates.kt`'s, in `native/ios/src/shell.rs` (what to start, the app shown and
  left), and `rocx build --ios --updates`. An iOS app can't end and open itself, so
  `Updates.restart!` needs the engine started again in place, as the dev client's `reload` does it.
  Apple's rule 2.5.2 on code that changes what an app does is to be read again first.
- **Try `rocx build --ios` and `rocx run` of a bundle with Xcode (D-265):** checked with stand-ins
  alone, on a machine without it. Android's were tried on an emulator, not yet on a phone on USB.
- **`rocx build --ios` needs a clone (D-265):** an installed version has Android's half built (D-277), not
  iOS's. A release would carry its shell as a library cargo needn't link.
- **iOS (D-158, an experiment like Android's):** the shell (`native/ios`, Rust and objc2) runs on the
  simulator, with taps through its own hit test, not real touches yet (HTTPS since D-165). Not
  built: a device build (signing; the app's Roc needs no iOS target of the fork since D-267), `rocx dev --ios`, video, the file picker,
  date fields, element and page halves, `Browser.call!` halves but `clipboard.write` (and
  `Browser.ask!`'s but packages/device's, D-159), SVG's gradients, CSS `filter`, sticky, `on:scroll`,
  double-click, `:active`, sign-in through a browser tab, the focused field scrolled into view above
  the keyboard, one emoji glyph. (Its stylesheet is compiled at build time since D-160.)
- **What a screen reader says of a phone's views (D-161):** an element's `aria-label` names its view;
  not yet a button's pressed state (`aria-pressed`, `aria-checked`), a `role`'s kind, an
  `aria-labelledby`'s text, nor a live region (`aria-live`) read out as it changes.

### The Roc compiler (the fork in `~/roc-fork`)

- **A specialized build's time and memory grow faster than the app** (measured for D-226 on a
  made-up app): 7 s at 10 pages, 49 s and 7.5 GB at 50, 461 s at 200, and at 500 it didn't fit in
  32 GB (boxy: 316 s, about 4 GB). Until that changes, an app of several hundred pages can't be
  built for the browser on such a machine, split or not; whether rocx should build one boxy when
  asked is open. `test/compiler-bugs/PROPOSAL.md` has it for upstream, the maintainer's to open,
  with a file and line for every procedure in the debug information and the request for a flag
  that keeps a link's relocations: with that flag, the linker each release carries (`bin/zig`, a
  third of its download) could go. Left for the file: a program that shows the growth on no
  platform of rocx's, each item run with a nightly of upstream's, and a folder with a repro for
  the bug it lists (`--keep-temp` loses a wasm32 build's directory).
- **The compiler's cache has no limit** (`src/compile/artifact_store.zig`: a file an identity,
  never removed but when it is broken): on the maintainer's machine it was 137 GB after eight
  days, in 40 namespaces, one of 46 GB, and with the fork's worktrees' Zig caches (80 GB) it
  filled the disk (2026-12-04). `just prune` removes what is two days old, for this repository; an app's
  author elsewhere has nothing. In the compiler: a size it keeps under, the files read longest ago
  removed first (a fix for the fork, or an issue upstream, the maintainer's to open). Or rocx
  pruning it for its apps, a day at most between two runs. And the fork's worktrees could share
  one Zig cache (`zig build --cache-dir`), which nobody has tried: a new worktree's first build
  would start from the others' work, not from nothing.

- **A record update can't add a field** (record extension, `{ ..context, user: user }` where
  `context` has no `user`): a middleware that hands on more than it was given copies the context's
  fields by hand (site/Middlewares.roc:29, packages' example middlewares). A compiler feature Roc
  doesn't have yet, not something to work around in rocx.

- **The pin is the fork on upstream's main of 2026-12-30** (0b0b3a5d2c on c54e76d9e5, D-291): eight
  fixes, each a commit with a failing test and one with the fix, and the compiler built as wasm.
  test/compiler-bugs/README.md says which of the bugs there upstream has fixed since the last pin.
- **Still open in the compiler:**
  - `huge-frame-opt-speed`, what is left: a list literal's elements all hold a slot until the list
    is made (the site's 400 KB is a list of 161 `Html` values of 2,304 bytes each). Options in its
    README: build the elements in place, box large closure captures, or capture less.
  - Re-raising a rigid row's error by hand (`match … { Err(e) => Err(e) }`) is still refused
    (`rigid-row-rematch`); `?` works.

### Docs and the site

- **An example's first load isn't measured:** `site/example-apps.json` holds each example's wasm
  as `rocx build` ships it, every file together (the engine, main and the chunks). The
  script should also measure a page's first load (at the smallest, the median and the largest).
  The docs site's own facts (`client_*`: the front page's first load, main and its
  chunks) are measured by each `just site`; the published copy has the one wasm's until the next
  `just deploy-pages`. The numbers typed into `web/README.md`'s "Not yet" (hello's, the docs
  site's, from D-158 and D-205) are of 2026-12-04 and earlier.
- **The playground's next steps (D-200):** a build in about 0.1 s rather than 0.8, with
  web/platform's modules checked once and shipped beside the compiler (the compiler's cache already
  files them) and the Builtin module's wasm unit embedded in it (src/build_wasm's table is empty);
  the docs' examples opened in it (`site/examples/*.rocx` are components already, a `view` and a
  `demo` too), the editor a `<Lazy>` part behind the example's button (D-254), so a page of examples
  loads it only when one is opened; packages' sources in its memory, for an app that imports one; an editor better
  than a textarea; a link that carries what was typed.

- **A copy of the docs for each release** (`/v/<version>/`), if it is ever wanted: D-187 chose one
  site from master, stamped with its version, as an app's `.rocx/` has its own version's READMEs and
  DECISIONS.md. It would change `just deploy-pages` to build each release's tree.
- **The release notes read rocx's messages by their shape** (rocx-cli/Notes.roc): a rule's message
  in `Retired.roc` (a string that cites a decision, but not what its list of refusals says of each),
  one of `Transpile.roc` that cites one and says "gone" or "now", a `retired!(…)` call in
  `main.roc`. A refusal raised elsewhere (`Routes.roc`, `BuildArgs.roc`), or a message that cites no
  decision, isn't in the notes. `Retired.refusals` (D-188) names each refusal's file and its text,
  so the notes could read every refusal through it, at the commits that have it.

### Tests and CI

- **`just lint-rust` on CI lints Android's and iOS's crates for Linux only:** the runners have
  neither target (nor the NDK, nor Apple's SDK), so `rocx-android`'s and `rocx-ios`'s own code is
  linted on a Mac with them installed (`just lint-rust` says what it skipped).

- **The conformance suite (D-158, `just conformance`)** covers 28 pages; not yet channels, actions,
  drags, glides, fades, scrolling, or a page that makes the engine focus something. A page added for
  those has no runtime.js documents to start from: record it from the engine, and check it by hand
  in a browser first.
- **web/test/platform.test.mjs's two engines run one after the other** (D-166): its scripted
  server (`server`, `answer`, `READS`) is the file's, and tests change it (`fail`, `name`,
  `tallies`). Made in each engine's suite, the two could run side by side, as navigation's and the
  site's do: about 35 s less on a laptop, more on CI's runners.
- **`test/static.test.mjs` never ends under a `--test-name-pattern` that none of its tests match**
  (on master before D-166 too): Node 24 runs the file's `before`, which builds the copy and starts
  a file server, but not its `after`, which would close it. Seen running test/'s files with a
  pattern (`--test-name-pattern="rocx agents"`); a file with a server in its `before` may do the same.

- **`Http.fetch_chunks!` may leave a request right after it a new connection**
  (`server/host/src/client.rs`): `fetch` keeps its connection before it answers (`Lent::back_now`),
  but a chunked read's goes back from a task of its own (`open`'s `back_later`), so a request made
  as soon as the last chunk is read can find none idle and connect anew (a missed reuse, not a
  wrong answer). `Chunked` could keep its `Lent` and wait for it at the body's end; `let_go` runs
  outside the runtime, so dropping one there would need the runtime's handle to keep it later.

- **`server/test/server.test.mjs` is 169 tests on one server** (4,950 lines, one SMTP stand-in,
  one `server/test/app/main.roc` of 3,100), and `web/test/platform.test.mjs` is 4,050
  lines, some checking five behaviours in one body (audit, 2026-11-30): split the first by its
  topics (HTTP client, jobs and cron, mail, storage, channels, plugins) into files with one
  `harness.mjs`, each with its own server, so `node --test` runs them side by side and a failure
  names its topic.
- **Two thirds of the conformance reference is `parts.txt`** (21,800 of 33,400 lines): web/test/app's
  `Parts.rocx` grid of 400 memos, written out at each of 13 steps, so recording that page again
  gives a diff nobody reads. The 400 are platform.test.mjs's (four hundred memos of one signal,
  counted and timed): the grid's size a prop, small for the conformance page, would do.
- **Master's CI runs don't all finish**: a newer push takes the place of the run waiting behind the
  one in progress (`ci.yml`'s concurrency group is the branch), so about a third of master's
  commits have no run of their own, and its comment says otherwise. Left so, to keep the runners'
  minutes: whoever merges looks at the last run that finished. A run for every commit is the group
  with `github.sha` in it.
- **Docs samples that no build checks** (audit): 172 `source={"…"}` strings on the site and 244
  fenced blocks in READMEs are typed by hand (291 come from compiled files, `site/sources.json`).
  `just test-rocx` could run each through `Retired.problems` and the transpiler's parse. And a
  package's API is written three times (`##` comments, its README's tables, its site page):
  `SiteReference` could make the packages' reference as it makes the platforms'.
- **DECISIONS.md's "Changed" entries don't say what still holds** (about 120 of 278;
  D-053's title is all removed things): a Changed status names what holds, or the entry is
  Superseded. One file an entry (`decisions/`) is the larger step; `test/decisions.mjs` and
  `just next-decision` read headers only.

## Parked

- **packages/charts** (D-290): `<MultiLineChart>` and `<Sparkline>` jump when their number of points
  changes, where the other two charts over time open or close around the points both have (`Glide`).
  And every chart glides whatever `prefers-reduced-motion` says: Roc can't ask it (`transition:` does).
- **packages/charts:** a line chart's ticks along the bottom fall on round numbers of its `x` (days
  since 1970 in steps of 1, 2, 5, 10 or 20; hours in fives), not each Monday or the first of a
  month. Ticks that know days, hours and months wait for an app that needs them.
- **Uploads straight to storage.** A file dropped or chosen (D-055) is kept through the app's
  server, as a field of an action's multipart form (D-054). A browser `PUT` to a signed URL
  (`FileStorage.signed_url!`, D-047; the app's `/_storage` route, D-116) would spare the server a large
  file's bytes, but it is a second way to keep a file, and needs packages/file-storage to have a browser
  half (a plugin script) and a way to tell the app the file landed. Left out of D-055 for one way
  per job; worth it once an app keeps files too big for a request's body.
- **packages/jobs:** a job's log in the jobs console, parked by the maintainer on 2026-11-23 with its
  two options in its `PROPOSALS.md`.
- **`rocx lsp` (D-219), what is next**: a column map from the transpiler, so a place on a line with
  markup is exact instead of found by its word (and columns in UTF-16, as the protocol counts them);
  forwarding document symbols, folding and code actions, which the Roc compiler's server offers;
  tag and attribute names in completion; `.roc` files of an app through it too; a page for setting
  it up in Zed, Neovim and Helix. Orca has no language-server client.
- **`rocx lsp` makes none of the checks `rocx check` makes across an app's files** (D-255): the
  routes' (`Build.route_checks`: params, bodies, middleware, meta, views, jobs, actors, tests), the
  contract's cycles and server-only types, the removed APIs' (`Retired`), what the browser's copy
  reaches that only the server has (`ServerOnly`), and a value read once (`Build.held_once`). The
  editor's check on save shows them, at an open `.rocx` file too, after a save or a file made,
  deleted or moved. As you type, they would need the app's other buffers, not only its files on
  disk, and a run that stays quick on each change. A file changed outside the editor (`git
  checkout`, a script) reaches neither until a save: the extension tells only of what the editor
  does. And a compiler's report that only the browser's copy has, at an app's `.rocx` file open in
  the editor, is shown by neither: rocx lsp lowers the server's copy, and the check leaves the
  compiler's reports there to it, as its output doesn't say which copy a report is of (a line
  before each program's reports would).
- **The Roc compiler's language server stops (SIGTRAP, exit 133) when the server platform's host
  isn't built** (a fresh worktree before `just server-host`): a bug in Roc, not rocx; it wants a
  repro in test/compiler-bugs and a fix in the fork. `rocx lsp` then says the server ended.
- **examples/pomodoro's alert while the app is in the background**, left for later by the
  maintainer: a session that ends with the screen off says nothing until the app is opened again.
  A time the system keeps (AlarmManager, or a notification scheduled for the deadline), and a native
  half the page asks for when the timer starts and cancels when it stops.
- `Wasm` (D-184, server/README.md, "Other apps' server halves"): a fetch checks a name's addresses before the client resolves it again (a name that changes between the two reaches the address the second gives); a module's crash message stays inside it (its engine keeps it for its own guard).
