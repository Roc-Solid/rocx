# AGENTS.md

Roc Solid (`rocx`) is a web framework in Roc. It has a server platform (native Roc in a Rust host)
and a browser platform (Roc in wasm). One Rust engine, rocx-engine (`engine/`), runs an app's
components in the browser (in the app's wasm, with `web/engine.js` applying its changes to the
page), in the server's render, and on phones (an experimental native host). On top of those sit
`.rocx` components, routes from files and ecosystem packages. This file is for coding agents
working on this repository. Apps built with Roc Solid get their own rules from `agents/block.md`
and `agents/guide.md`, which `rocx agents` writes into an app. Keep those two up to date whenever
what an app writes changes. A nested repository with an AGENTS.md of its own follows that file
first.

## Where things are

- `README.md`: what Roc Solid is. For contributors, see "From a clone" (setup), "Working on this
  repository" (every `just` recipe), "Repository layout", and "Tests" (what each suite covers, CI,
  releases).
- `ARCHITECTURE.md`: how Roc Solid works now: the pieces, how a request and a page go through
  them, what the build makes, where to look, and which DECISIONS entries still hold. A change to how
  the pieces fit updates it.
- `DECISIONS.md`: every platform decision from D-001 on, each with its context, options, choice,
  API and reasons. Where it disagrees with the code, the code is right. A change of direction gets
  a new entry, and updates the Status line of each entry it changes or replaces (D-178); then
  `just decisions-index` rewrites ARCHITECTURE.md's index of the entries that hold.
- `TODO.md`: open work, as pointers to where the details are. When you find work for later, add a
  line in the same commit. When that work lands, delete the line in the commit that lands it.
  Check an item against master before you act on it.
- `web/README.md`, `server/README.md`: references for the two platforms. Each has a "Not yet"
  section.
- `packages/<name>/`: each package has a `README.md` and a page on the docs site (dbcheck, which no
  app imports, is on the database page), and a `PROPOSALS.md` when it is waiting on something.
- `split/`: rocx-split, the crate that cuts an app's browser wasm by page (D-226); rocx's host
  (`cli/host`) is built with it. Its crate's comments explain each module.
- `engine/`: rocx-engine, the one engine every target runs (D-158). Its crate's comments explain
  each module; `web/README.md` says how the browser uses it, `server/README.md` the server.
- `native/`: the phones' hosts (Android, and iOS on the simulator), an experiment. Its
  `README.md` says how they work and run, and `DESIGN.md` is their design.
- `test/compiler-bugs/`: every Roc compiler bug rocx has met, each as a small repro with a README
  (`just compiler-bugs`).
- `site/`: the docs site, published at https://roc-solid.github.io/.

## Toolchain

- `just setup` installs the toolchain into `.tools/` and builds `bin/rocx`. Zig and Rust come from
  PATH (Nix, say) when their versions match.
- Roc is a fork of upstream main, pinned in the Justfile (`roc_fork_commit`). A `roc` on PATH is
  never used.
- Make compiler fixes in a local clone of the fork:
  - Search upstream's issues and PRs first.
  - Each fix is two commits: a minimal failing test, then the fix.
  - Write a short report that a newcomer can follow.
  - Never push the fork, and never open issues or PRs upstream. The maintainer does that.
- Fix compiler bugs instead of working around them. If a workaround can't be avoided, give it a
  comment, a repro in `test/compiler-bugs/`, and a line in TODO.md. Always say whether a bug is in
  Roc or in rocx.
- `rocx check` checks the dev build, so a miscompile can show up only in optimised builds. Run
  `just examples-release` before a pin bump, and after any change that could behave differently
  under `--opt=speed`.
- A pin bump whose glue is the same (`just glue-check`) reaches the Android apps already installed (D-296). Before
  it lands, take an update built with the new compiler on an app built with the old one, on an emulator.
- `.tools/roc-active` is one link shared by every worktree that links `.tools`, so `just setup` in
  one worktree switches the compiler for all of them. To try another compiler, give your worktree
  its own `.tools`.

## Working beside other agents

Several agents often work on this repository at once. The maintainer's own `just dev` runs in the
main checkout, on port 8080.

- Keep the main checkout on master and clean. Work on a branch in its own worktree:
  `git worktree add ~/rocx-wt/<topic> -b <topic> master`. Link `.tools` from the main checkout,
  use your own ports (never 8080), and use your own database if you run the Postgres tests.
- Before a change that cuts across areas (a rename, a platform API), find out who else is working
  and tell them which files you will touch.
- Never `git stash`: the stash is shared by every worktree.
- To land a branch:
  1. Rebase it on master and run the checks again.
  2. Merge it into master in the main checkout (`git merge --ff-only <topic>`), scan the unpushed
     commits (below) and push.
  3. Remove the worktree, the branch and the database.

  Whoever merges keeps master working. After your push, look at your commit's run
  (`gh run list --branch master`); whatever your merge broke is yours to fix, right away.

  Work that isn't on master isn't done, because master is what the maintainer looks at.
- DECISIONS numbers get taken on branches before they reach master. `just next-decision` prints
  the next free one, from master, every branch and every worktree, and lists who took the numbers
  above master's last. Run it right before you commit an entry, and again before you land. If your
  number was taken meanwhile, renumber.
- Heavy runs (`just test`, `just site`, the examples) share one machine, so run only what your
  change needs. Some timing tests in the site and server suites flake under load: rerun them before
  you blame your change. Run benchmarks only when the maintainer says the machine is quiet.
- Clean up what you start: servers, browsers, worktrees and scratch databases.
- Builds fill the disk fast, and a full disk stops every session's builds. A rocx worktree's cargo
  targets take about 9 GB, a fork worktree's Zig cache about 20, and the Roc compiler's own cache
  has no limit (a day of builds adds gigabytes).
  `just prune` removes the build artifacts nothing has written to for two days and says how much
  is free; `just setup` ends with it. Run it before a heavy build when little is
  free, and remove a fork worktree's `.zig-cache` when its fix is done.

## The repository is public

A private app lives in `examples/`, ignored through `.git/info/exclude`. Never name it in files,
samples or commit messages. Never write the maintainer's home directory, their names, or anything
from a `.env` into the repository either.

- Samples use made-up names, such as Acme and example.com.
- In commits and in DECISIONS, paraphrase the maintainer. Never quote them.
- Before every push, scan every unpushed commit, messages included, for your home directory. Push
  only if the count is zero:

  ```sh
  h=$(git log -p origin/master..master | grep -c -F "$HOME")
  [ "$h" -eq 0 ] && git push origin master
  ```

  If an unpushed commit leaks, rewrite only the unpushed commits. If a leaked commit was already
  pushed, tell the maintainer.
- These steps wait for the maintainer's go: a release tag, `just deploy-pages`,
  `just publish-roc-fork`, and any force-push.
- Never push a `gh-pages` branch to this repository. Its Pages site would take over the docs'
  `/rocx/` paths.
- Don't deploy from a tree where `just dev` is running. Build in a temporary worktree.
- A question from the maintainer, or a thought said aloud, is not a go-ahead.

## Before you say it's done

- Run `just check`. It checks formatting, checks that no package is copied into an app, type-checks
  the site, every example app and every package's example (with errors at their `.rocx` lines), and
  runs the lints.
- Then run the suites your change touches: `just test-rocx`, `just test-web`, `just test-site`,
  `just test-server`, `just examples <name>`, and for a change in `engine/` or `native/` `just test-engine` (their
  cargo tests) and `just conformance`. A change to any Rust (a `.rs` file or a `Cargo.toml`) runs
  `just fmt-rust` (rustfmt, by `rustfmt.toml`), then `just lint-rust`, which checks the formatting
  and runs clippy; `just check` leaves both out. README's "Tests" says what each covers. An unsafe
  block says why it is sound in a `// SAFETY:` comment: the invariant, and what upholds it (a
  module's header can state one that many blocks name).
- A fix in `engine/` starts with a failing cargo test of the behaviour in `engine/src/tests/`: a
  page of the stand-in app (that module's comment says how). `just test-engine` runs it.
- A change to a page in `web/test/app` or `web/test/nav` records that page's conformance reference
  again (`just conformance --record --pages <page> --targets web-engine`), and you review its diff.
  CI runs `just conformance --check` and fails on any difference.
- A change to the API or the syntax moves everything to the new form in the same change: every
  example, the site, `templates/app`, the docs and `agents/`. The private app has its own
  repository, so tell its sessions what moved. Old code should fail `rocx check`, with a message
  that says what to write instead: a rule in `rocx-cli/Retired.roc`, or an entry in its
  `refusals` for one the transpiler raises, with `since` today's date, and a `rewrite` for
  `rocx check --fix` when the move is mechanical and certain. An entry goes once two releases
  newer than the first one it shipped in exist; `just test-rocx` names those due, and you delete
  each with what raises it.
- Check what people will see in a real browser, in Gecko as well as Chromium. The maintainer
  browses with a Firefox-based browser, and headless runs miss compositor glitches.
- Write a browser test once, for both engines: a suite of `eachEngine` (packages/testing's README,
  "In a browser"), using the driver's methods rather than one engine's protocol. A test that only
  one engine can run stays in it and says why. `ROCX_ENGINES=chromium` runs one engine locally.
- Say what you ran and what you didn't. Don't call a change working until those checks pass.

## Design principles

- **SolidJS 2.0 is the north star** for the reactive API. Match its names, shapes and semantics,
  and check them against Solid's docs, not memory. Diverge only where Roc forces it, or where
  Roc's own construct reads better (`if`, `match` and `.map` in holes instead of `<Show>`,
  `<Switch>` and `<For>`: D-070, D-071). Say so when you diverge.
- **One way to do each thing, and no magic.** Routes and middleware follow the folders exactly
  (`+page`, `+server`, `+middleware`, `(group)/`). A path is a page or an endpoint, not both.
  Compare with Solid and SvelteKit: the natural way should be the right way.
- **Lean platforms.** A module belongs in a platform only if it needs the host or the transpiler
  (D-025). Start every feature as a package (a plugin, middleware, `Kv`, an actor). Then list
  exactly what the package can't do, and offer the smallest platform change as an option.
  Plugins add no routes: a package exports `*_route!` handlers, and an app's route file calls them
  (D-116).
- **Dogfood the packages.** Apps, examples and the site use this repo's packages and components.
  When a package lacks something, extend it instead of reimplementing it, and discuss any change
  to its API first. Packages provide handlers and parts, not whole screens: auth has no login
  pages, and `rocx new`'s template does.
- **Build real primitives, not special cases.** If an effect is missing, build it. Don't fake it
  for one caller.
- Prefer types to strings (tag unions, nominal ids), and one record argument to extra positional
  ones. Calls go straight to what they call, without middlemen or repeated words
  (`Api.x(params).send!(arg)`).
- **Match on unions, not on strings.** A value with a fixed set of cases (a state, a kind, a
  mode, an icon, an engine) is a tag union in Roc and an enum in Rust, not a `Str` compared with
  literals. Then the compiler checks that every `match` covers every case, and a renamed or added
  case is a compile error at each place that must handle it, not a silent fall into `_`.
  - Text from outside (a request, a database column, a vendor's JSON, the host, a file the
    transpiler reads) becomes the union once, in one decoder where it arrives, with a case for
    what it didn't know. Matching literals is right there, and only there; the union is what
    travels on.
  - Never turn a union back into text to match it later, and never match the words of an error
    message: what the host or a package answers for a closed set is a tag (or a code the
    platform turns into one).
  - Text that is data stays text: an HTML tag or entity name, a CSS property, a header name, a
    route's path in a test's app.

  ```roc
  # Not this: a typo, or a state added later, falls into `_` without a word.
  label = |state|
  	match state {
  		"queued" => "Waiting"
  		"failed" => "Failed"
  		_ => ""
  	}

  # This: the column's text becomes a State once, and every match covers every case.
  State : [Queued, Running, Done, Failed]
  label = |state|
  	match state {
  		Queued => "Waiting"
  		Running => "Running"
  		Done => "Done"
  		Failed => "Failed"
  	}
  ```
- Use plain SQL with `$1` parameters: no ORM, no query builders, no generators. SQLite is the
  default database. Store roles, and work out what a user may do from them. Never store
  permissions.
- An app runs as one server instance. Never design for several: no leases, no heartbeats.
- Host code uses the simplest correct concurrency. A lock around a map is fine. Actors keep their
  mailboxes.
- Defaults are secure, and optional features are off by default. Stores are bounded (TTL, LRU,
  pruning). When something goes wrong, degrade gracefully (log an error, or warn) instead of
  crashing.
- Features and speed come before size. Don't cut features to save wasm bytes; report sizes as
  information.
- The repo uses two languages, Roc and Rust. Node is only for this repository's tests and scripts,
  and its share keeps shrinking.
- Apps work outside this repository. `rocx new` makes one anywhere, linked to its version of rocx
  through `.rocx/`, never by a path into a clone. The promise is `rocx new`, `rocx dev` and
  `rocx build`.
- The CLI has sensible defaults, prints something right away, and has one command per job. A log
  line reads as path, method, status and `duration=`.

## Targets: web, Android, iOS

The web is the primary target. One engine, rocx-engine (`engine/`, D-158), runs an app's pages on
every target: in the browser, on Android and iOS, and in the server's render. Under it, each target
shows the engine's document its own way: `web/engine.js` applies its ops to the DOM; rocx-native
(`native/core`) makes a phone's views of it, with a shell for Android (`rocx dev --android`) and one
for iOS (`native/ios`, the simulator), both experiments; the server writes it as HTML.

- Phone work never changes what a browser gets: not `web/`, and not an app's `.rocx`, CSS or page
  scripts. The phone reads what the app already has. Anything it can't read either becomes Kotlin
  in the app's `android/` folder (element and page halves) or gets reported. Server additions are
  fine, as long as what browsers get stays the same.
- A change in `engine/` reaches every target. One made for a phone either does what the browser
  already does or sits behind the phone's `Platform`. Run the browser's suites and the conformance
  suite (`just conformance`), and look at a phone, or the Mac runner (`native/mac`) at least.
- A hosted function is written once, in `engine/src/hosted.rs`; the browser, the phones and the
  server's render all link it. What a target has to do for it is a `Platform` method
  (`engine/src/platform.rs`), and each target implements it: web/host's `Page` with `web/engine.js`,
  rocx-native's `Phone` with its shells, the server's in `server/host/src/render.rs`. When the
  server's copies of the shared modules call it, `server/platform/Host.roc` declares it too.
- Each phone decision says what is the phone's own: rocx-native's, or a shell's.

### Ecosystem packages on every target

Ideally a package considers every target an app runs on: the browser, Android, and iOS (on the
simulator so far). On each one it should either work or say clearly what it does.

- Pure Roc and server-side code run the same everywhere, so prefer them.
- Anything that reaches past Roc on the client needs a half for each target. That covers a
  `Browser.call!` effect, a `Browser.ask!` question (D-159: answered at once), a script in the
  package's `static/`, and a custom element:
  - In the browser, the package's script handles it (`window.rocxEffects`, `window.rocxAsks`).
  - On Android, a native handler with the same name handles it: `native/android/…/Calls.kt` for
    calls (`Calls.call`) and questions (`Calls.answer`), or an element or page half for scripts.
  - On iOS, the shell (`native/ios/src/shell.rs`, `Ios::call` and `Ios::ask`) answers only
    `clipboard.write` and packages/device's `storage.*` so far (rocx-native answers
    rocx's own calls, such as `Browser.focus!`, on both phones), and has no element or page halves
    yet (TODO.md).
- Keep that contract to a name and JSON arguments, with nothing only a browser has, so an iOS half
  can answer it the same way.
- Where a target can't do something, the call does nothing and doesn't fail (`vibrate` on a
  desktop browser, for example), and the README says so.
- A native-only feature ends up in an app only when the app uses it.
- The package's README has an "On a phone" section that says what each target does. See
  `packages/device`, one section for each of its features.

## Docs and commits

- A change updates every doc it affects, in the same commit:
  - the READMEs and the docs site's pages;
  - the package's README and PROPOSALS;
  - the platforms' `##` comments (the platform reference is generated from them, and its test fails
    on an undocumented effect);
  - DECISIONS.md and TODO.md, and ARCHITECTURE.md when how the pieces fit changes;
  - `agents/`, when the code an app writes changes.
- Prose is short and plain, complete enough for a newcomer, with small examples. Write "Roc Solid"
  in prose, and `rocx` for the command, `.rocx` files and code names. In `.rocx` files write `<></>`,
  not `Html.empty()`.
- On the docs site, content grids have at most two columns, and cards are used sparingly. Demos
  must work from the static copy that GitHub Pages serves: answered as the page renders, or listed
  in `STATIC_GETS`.
- For visual work, draft several designs as stories and let the maintainer pick. Once one is
  chosen, remove the rest.
- A commit message starts with a subject of 72 characters or fewer that says what changed, then
  an empty line, then what changed and why, in prose, then `Docs:` and `Tests:` (what you ran). The
  log's older commits put all of it in the subject; don't follow them. DECISIONS entries follow
  that file's shape.
- For a design choice, show the options as code and recommend one. Number your open questions, and
  split them into those that need the maintainer's choice and those with an obvious fix.

## Roc gotchas

These hold on the pinned compiler:

- `{ x }` on its own is a block that evaluates to `x`, not a record. Write `{ x: x }`.
- An unannotated `0` is a `Dec`. Write `0.U64`, or annotate it.
- A function with no arguments takes `()`: written `|| …`, called `f!()`, typed `() => X`. One that
  returns nothing still returns `{}`: there is no `()` value (`|| ()` is refused). A record of
  options, an endpoint's params (`Api.get_x({})`) and a component's props stay records, `{}` when
  empty (D-214).
- A nominal type (`:=`) has no `==` until it gets an `is_eq` method, and no JSON encoding. Use
  structural aliases for wire types.
- `where`, `var` and `import` are reserved, even as record field names (`var` starts a mutable
  variable, so `|var| …` fails with "expected var name"). A header's words (`app`, `module`,
  `package`, `platform`) aren't, outside the header.
- A function can't use a `var` of the function around it (`closing over a var`). Read it into a
  constant first (`count = $count`), and use that. In a `while`'s condition, ask a list instead
  (`while taken.contains($name)`).
- A type's method names are in scope across its whole module, so a local or parameter with the
  same name shadows them.
- A parameter or local with the name of a top-level definition of its file, even one further down
  (an `expect`'s helper), is a warning, `duplicate definition`, and warnings fail `rocx check` with
  2. Name the helper for what it makes (`example_client`, `status_of`).
- `List.map` takes no effectful function. Use a `for` loop.
- `roc` still writes a program after errors, and that program crashes where the error was. Read the
  exit code: 1 means errors, 2 means warnings only.
- A stray `main.roc` in a folder above a module without a header (your home directory, say) gets
  checked in its place, and `roc check` reports that file's errors.
- `server/platform/` holds copies of 22 `web/platform/` modules (`Endpoint`, `Html`, `Server` and
  more; see `Hosts.shared_modules`). Git ignores them, and `rocx self-build` (so every `just`
  recipe), each rocx command on an app and each build write them again, so edit the `web/platform`
  ones. A `roc` run by hand right after a pull may see the old copies until then.
- `node --test <dir>` fails on Node 24. Pass a glob.
