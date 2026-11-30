# Roc Solid's browser platform (`web/`)

The browser platform runs a Roc Solid app's components in the browser. An app's `.rocx` files
compile to one WebAssembly module, linked with rocx-engine (`engine/`, D-158): the Rust engine that
keeps the signals, runs the computations and keeps a document of its own. It is the engine the
phones run and the server renders with. Roc's calls into it are Rust calls inside the wasm. A small
script, `engine.js`, applies the engine's changes to the DOM and does what only a browser can.

The server platform (`server/`) renders the same components to HTML, with the same engine. This
platform then **hydrates** that HTML: it takes over the nodes the server sent, without building
them again, and keeps the page live from then on. The two platforms share most of their Roc
modules. Those modules are written here, in `web/platform`, and each build copies them into
`server/platform` (`rocx-cli/Hosts.roc`'s `shared_modules`; `server/build.mjs`'s `SHARED_MODULES`
for the tests), so the same component code compiles on both.

Read this before you change `web/platform/*.roc`, `engine.js`, `start.js`, `host/` or `engine/`.
It explains how the pieces fit, how each feature works inside, and which tests cover it. For how to
*use* the features, see the docs site (`site/routes/`: the components, syntax and platform pages)
and the platform reference (`/platform/reference`, generated from the modules' `##` comments).
Decision numbers (D-0xx) point into `DECISIONS.md`, which records why things are the way they are.

## Contents

- [Terms used here](#terms-used-here)
- [Quick start](#quick-start)
- [The big picture](#the-big-picture): the pieces, how a page comes alive, the modules, what an app ships
- [Markup: what Roc hands the engine](#markup-what-roc-hands-the-engine)
- [Reactivity](#reactivity): tracking, the flush, waiting, `is_pending!`, effects, ownership, timers, stores, selectors
- [Components, props and control flow](#components-props-and-control-flow): props as getters, `if` and `match`, `.map`'s rows, `<Repeat>`, contexts
- [Talking to the server](#talking-to-the-server): reads, forms, actions, optimistic values, the flash, channels
- [Rendering on the server, and hydrating](#rendering-on-the-server-and-hydrating): documents, `<NoHydration>`, titles and the head
- [Navigation in place (D-040)](#navigation-in-place-d-040): which clicks, links that say where the page is, kept levels, prefetch, leaving
- [Events and the DOM](#events-and-the-dom): keys, `<Document>`, the page's own functions, drags, transitions, glides
- [Phones (`native/`)](#phones-native)
- [Tests](#tests)
- [Not yet](#not-yet)

## Terms used here

- **The runtime**: rocx-engine in the app's wasm, and `engine.js` beside it. Where it matters which
  half does something, this file says **the engine** (Rust: what is decided, `engine/src/`) or
  **engine.js** (what the browser does).
- **Op**: one change to the engine's document (an element made, a node inserted, a text set…).
  After each flush the engine sends the page the flush's ops as one batch (`engine/src/dom.rs`).
- **Box**: a Roc closure handed to the engine (`Host.keep!`). The engine keeps it under an id and
  asks Roc to run it (`roc_run`).
- **Computation**: a box the runtime runs again when something it read changes. Holes, computed
  attributes, memos, an effect's `compute`, the makers of parts and rows, and the root are all
  computations.
- **Hole**: `{x}` in markup. A **static** hole reads nothing that changes and is written once. A
  hole that reads a signal, a memo or a getter is a computation.
- **Handler**: a box run for an event, a timer's tick or an effect's apply. Its signal writes are
  queued and applied together when it is done.
- **Flush**: one pass, in a microtask, that runs every dirty computation and then the effects whose
  apply is due.
- **Owner**: the run that made something (a component, a computation, a handler's element). What a
  run makes goes when the run goes.
- **Part**: the markup one branch of a hole's `if` or `match` makes, or a boundary's fallback.
  **Row**: the markup one item of a `.map` makes.
- **Region**: what is inside a `<NoHydration>`, which only the server renders.
- **Answers**: the results of the GET endpoints a page read while the server rendered it. The page
  carries them, so hydrating asks the server for nothing again.

## Quick start

```sh
just setup        # the toolchain: the Roc fork, Zig, Rust (with its wasm32 target), Node. Once.
just web-host     # host/ (the engine for wasm32) -> platform/targets/wasm32/host.wasm (the tests build it too)
just test-web     # web/memory's cargo tests, then this platform's tests and the docs site's, in Chromium and Gecko
(cd engine && cargo test --features dynamic && cargo test --features server)   # the engine's own

# One suite, or the tests whose name matches:
node --test --test-concurrency=1 web/test/platform.test.mjs
node --test --test-concurrency=1 --test-name-pattern="stores" web/test/platform.test.mjs
```

## The big picture

### The pieces

| Piece | Where | What it does |
| --- | --- | --- |
| Platform header | `platform/main.roc` | Says what an app provides (`main! : {} => Html`, its root), what the platform exposes, and which Roc function each hosted symbol is (`"roc_fetch": Host.fetch!`, …). Gives the host two entry points: `roc_mount` (the root's markup, as JSON) and `roc_run` (run a kept box). Its targets: `wasm32` for the browser, and `arm64musl` and `arm64mac` archives for the phones (below). |
| Platform modules | `platform/*.roc` | What components are written with: `Html`, `Solid`, `Router`, `Endpoint`… ([the modules](#the-modules)). |
| Host interface | `platform/Host.roc` | Every hosted function, each a call into the engine: signals, memos, rows, contexts, fetches, timers, submissions, navigation. Its `##` comments say what each does. |
| Engine | `../engine/` | rocx-engine (D-158), the same crate on every target: every hosted function (`hosted.rs`), boxes, signals, memos and computations; what reads what; the flush; a document of its own (`dom.rs`) and the ops that change it; hydration's render; navigation, actions, submissions and channels (`nav.rs`, `live.rs`); what a form sends (`forms.rs`); events' dispatch; transitions' and glides' decisions; head tags; and its server mode (`server.rs`). What it can't do itself it asks of a `Platform` (`platform.rs`). |
| Host | `host/` | rocx-engine built for wasm32 with no std (its `hosted` and `browser` features), linked into the app's wasm, with the page as its `Platform` (`Page`, `host/src/lib.rs`): its `js_*` imports (a flush's batch, a request, a stream, a timer, the clock, history, focus, `Browser.call!`) and `rocx_*` exports (start, an event, an answer, a timer fired, a link's click, a submit, the document described for hydrating). Roc's memory is rocx-memory's, the next row's. `just web-host` builds it with cargo for wasm32 and makes the relocatable object Roc links (`zig wasm-ld -r`): `platform/targets/wasm32/host.wasm`. Its glue is the engine's, `engine/src/roc_platform_abi.rs` (`just glue`). Its `render` feature, in the tests' builds alone, adds the engine's server mode (`rocx_render`). |
| Memory | `memory/` | rocx-memory (D-091), a Rust crate with no std that the engine uses in the browser and on a phone: the allocator (`memory/src/brk.rs`, slots of a power of two, as Zig's allocator for wasm has them), and each run's allocations noted, so a run that unwinds can be freed (`memory/src/lib.rs`; [Waiting](#waiting-reads-that-arent-in-yet)). The server keeps its own lists per call. `just test-web` runs its `cargo test`. |
| Page side | `engine.js` | What only a browser can do, and nothing that decides: applies each batch of ops to the DOM; hydrates by claiming the server's nodes for the engine's; listens for events and passes them in (the engine answers at once whether a handler took the default); fetches, reads event streams, runs timers, keeps history, scroll and focus; plays transitions, glides and View Transitions; drags by touch; the document cache and prefetch; tells the observer. About 3,000 lines. |
| Bootstrap | `start.js` | The script the server puts before `</body>`. `rocx build` writes `engine.js` and it into one file, `/rocx/start.js`, which loads `app.wasm` from beside itself and hydrates the document. |
| Tests | `test/` | Two test apps (`test/app`, `test/nav`), a scripted server (`serve.mjs`), a browser driver (`browser.mjs`) and two suites ([Tests](#tests)). |

### How a page comes alive

1. **Build.** `rocx generate` writes the browser's copy of the app (`build/client`, or
   `--client <out>`): the `.rocx` files as Roc, a `main.roc` whose `main!` is `Generated/Root`, and
   every `<NoHydration>` emptied. It writes `engine.js` and `start.js` as one file,
   `build/client/static/rocx/start.js` (minified, but in a dev build). Then
   `roc build --target=wasm32` links the copy with `host.wasm` into `app.wasm` beside it.
   `rocx dev`, `rocx build` and `site/build.mjs` run both steps ([What an app
   ships](#what-an-app-ships)).
2. **Server render.** The server platform renders the page (rocx-engine's server mode,
   `engine/src/server.rs`, through `server/host/src/render.rs`). Every hole runs once. Comments mark
   where each computed hole, part and row is (`<!--x-->…<!--/x-->`). Before `</body>` it writes the
   flash (if the page read one), the answers, the plugins' scripts and
   `<script type="module" data-rocx src="/rocx/start.js?v=…">` (its version, D-148; none under
   `--dev`).
3. **Bootstrap.** `start.js` fetches `app.wasm` from beside itself and calls
   `Engine.load(wasm, { base })`. The base is the directory above `start.js`, so a site
   served under a path of its own works: at `example.github.io/rocx/`, `start.js` is
   `/rocx/rocx/start.js` and the base is `/rocx/`. Then it calls
   `runtime.hydrateDocument(document)` and dispatches `rocx:ready` on the document, with
   `{ runtime, ms }` (`runtime` is the page side, `Engine`).
4. **Mount.** engine.js calls the wasm's `rocx_start`. The engine runs `main!`, which serializes
   its markup (`Html.serialize!`). Each closure in the markup is handed to the engine as a box, and
   the JSON names it by id. The engine builds its document from that, running each computation once,
   with the reads the server answered taken from the page's answers script.
5. **Hydrate.** That first render isn't applied. engine.js reads the engine's whole document
   (`rocx_describe`) and walks it beside the server's DOM, claiming each node for the engine's id
   ([Hydrating](#hydrating)). Nothing is built or asked for again.
6. **Interact.** engine.js passes a click to the engine (`rocx_event`), which runs its handler's
   box (`roc_run`). The handler's signal writes apply when it is done; each schedules the
   computations that read the signal. A flush runs them, in a microtask. Each answers JSON again,
   the engine changes only its own node, and engine.js applies the flush's ops.
7. **Wait.** A read whose answer isn't in yet (`Endpoint.read!` of a new URL) ends the call into
   Roc early. The engine runs the computation again once engine.js brings the answer. Meanwhile the
   nearest `<Loading>` shows its fallback (the first time) or the old value stays (after that).

### The modules

Most modules are **shared**: written here and copied into `server/platform` by each build
(`rocx-cli/Hosts.roc`'s `shared_modules`, `server/build.mjs`'s `SHARED_MODULES`). A few are each
platform's own, under the same name.

| Module | Shared | What it is for |
| --- | --- | --- |
| `Html` | yes | Markup: elements, holes, attributes, handlers, parts, rows, boundaries. Its serializer, its escaping, and the safe-URL and safe-CSS checks. |
| `Solid` | yes | `create_signal!`, `update!`, `create_memo!`, `create_selector!`, `create_store!`, `create_optimistic!`, `create_effect!`, `create_render_effect!`, `create_effect_with!`, `on_cleanup!`, `on_settled!`, `refresh!`, `is_pending!`, `latest!`, `untrack!`, `use_context!`, `set_interval!`, `set_timeout!`. |
| `Store` | yes | A store's reads by part (`get!`) and `Store.of(accessor)`. |
| `Repeat` | yes | `<Repeat>`: rows for a range of indexes. |
| `Loading`, `Errored` | yes | The boundaries: a fallback while values come in, and one for a failure (`Errored.status_of`). |
| `Context` | yes | Contexts and their providers. |
| `Transition` | yes | What `transition`, `transition:in`, `transition:out` and `transition:move` play: `fade`, `fly`, `scale`, `grow`, `glide`, `style`, adjusted with `ms`, `delay`, `easing`, `origin`, `plus`. |
| `Title` | yes | `<Title>`. (`<Meta>`, `<Link>` and `<Style>` are rocx's own tags, D-054.) |
| `HttpStatusCode` | yes | `<HttpStatusCode code={404} />`: the status the server answers the page with. |
| `Browser` | yes | `call!`: the page's own JavaScript, from a handler; `ask!`: a page's function that answers at once, anywhere (D-159); `focus!`. |
| `Router` | yes | `location!`, `navigate!`, `navigate_with!`, `is_routing!`, `use_search_params!`, `use_before_leave!`, `use_submission!`, `use_submissions!`, `use_action!`, `revalidate!`, and `app!` (what `Generated/Root` tells the runtime about the app). |
| `Search`, `Leave` | yes | The query (`get!`, `all!`, `set!`, `set_with!`); a navigation about to leave (`to`, `from`, `options`, `delta`, `default_prevented`, `prevent!`, `retry!`). |
| `Navigate` | no | `<Navigate href>`: here, a navigation that replaces the history entry; the server's is a 303. |
| `Call` | yes | `fetch!` (a request) and `listen!` (a stream of server-sent events). |
| `Endpoint` | yes | An endpoint as a typed value, its methods called on it (D-102): read it (`read!`, `with_query`), send it (`send!`), listen to it (`listen!`), subscribe to a channel (`subscribe!`, `say!`, `resync!`, and on the server `publish!`, `publish_latest!`), bind a form (`url_of`, `with_fields`), check its body by the app's rules (`checked`, D-093), and, on the server, bind and answer it (`bind`, `respond!`, `for_runtime`, `posted_by`). |
| `Submission`, `Submissions` | yes | A form's or an action's submissions: `pending!`, `input!`, `field!`, `result!`, `error!`, `emptied!`, `clear!`, `retry!`; `all!`, `pending_inputs!`. |
| `FormBody` | yes | Reads a form's fields as the endpoint's body type (D-038). |
| `Channel` | yes | What a route's `channel!` answers (`Channel.allow(who)`) and what a subscriber hears. |
| `Server`, `Middleware`, `Events` | yes | HTTP's: requests and responses, cookies, the flash, uploads; middleware; event streams. Only the server runs most of them; Roc compiles only what a program reaches, so they cost the wasm nothing. (The OpenAPI document is packages/openapi's.) |
| `FlashStore` | no | Where `Server` keeps and reads flashes. The browser reads the flash the page carried. |
| `Time` | no | The clock: `now_millis!`, `now_nanos!`, under the server's names. |
| `Host` | no | The hosted functions (above). |

`Generated/Api` (written by rocx) is the app's contract: each endpoint's method, URL and
types, the same in the browser's copy as on the server (D-037). The browser answers no requests:
the server platform answers every endpoint, the GETs a page reads among them.

### What an app ships

A page loads two files of rocx's beside the app's stylesheet: `/rocx/start.js` (engine.js and the
bootstrap in one file) and `/rocx/app.wasm` (the app's Roc linked with the engine). The server names
both with its version of them (`?v=`, D-148), so a browser keeps them a year. `rocx build`
(`dist/`, `--image` and `--static` alike) minifies start.js (D-075) and builds the wasm
`--opt=size`; `rocx dev` and the tests use them as written.

Both are made with only what the app uses (D-087's way, on the engine since D-158;
`rocx-cli/Static.roc`'s `browser!`):

- **The engine's features.** Nine parts of the engine are cargo features (`engine/Cargo.toml`, passed
  on by `web/host/Cargo.toml`): `nav` (navigating in place), `live` (`listen!` and channels),
  `motion` (transitions and glides), `drag` (a drag's data and image), `point`
  (`on:<event>.point`), `frames` (`on:frame`), `forms` (a form's submit sent by the engine), `files`
  (file inputs, `fileOf`, multipart) and `templates` (a list's rows as copies of a template).
  `Static.features!` reads the browser's copy of the app's code and its packages' folders for the
  words each is written with (`Html.transition`, `subscribe!`, a `"form"`, more than one page…), and
  `Hosts.web_host_for!` builds `web/host` with those alone, once per set of features
  (`web/host/target/features/<set>/`), the browser build taking it in place of web/platform's
  (`roc build --replace-dep`). Without a feature the engine's calls for it do nothing, and the first
  an app makes says on the console that its build left it out (a word `features!` missed shows at
  once). Without `nav` a browser loads each page; without `forms` it sends each form itself.
- **What only a phone does** is never in a browser's wasm (web/host's `browser` feature:
  `crate::BROWSER`): the default actions after an event's handlers, the page and element halves'
  hooks, the stylesheets and regions a phone reads from a page's document.
- **A panic's message** (web/host's `messages`) is in the default host only (`rocx dev`, the tests):
  a release build says the engine panicked and traps, as reading the message keeps every panic's
  formatting in the wasm.
- **start.js, shaken** (`rocx-cli/Shake.roc`), then minified: the entries of `Engine.imports` the
  wasm doesn't import go (its import section says which; a host without `live` imports no
  `js_stream`), then every member of `Engine` no kept code names (`.name`), starting from what is
  outside the class, the constructor, the fields, the imports kept and what `start.js`, the tests
  and pages' scripts call (`Shake.kept`); and a line tagged with a feature (`… //#nav`) goes where
  the app doesn't use it.

Shake reads `engine.js` by its lines, as it is written: a member starts at one tab and ends at the
next line that is one tab and `}` (or is one line, `flush() {}`), and the imports are the entries at
three tabs. Keep that shape, and put a feature's tag on a whole statement (call a member from one
line, as `glidesBefore`). An engine written another way ships whole, with a warning. A member reached
only by a name built at run time (`this[name]`) would be left out: the engine has none.

`rocx generate`, `rocx dev`, an installed rocx (it has the host's object, not its Rust) and the
tests that load `engine.js` in Node use the default host, with every feature, and `engine.js` whole.
packages/testing's `buildForTests` and the docs site's build make the browser half as `rocx build`
does (`rocx internal`'s `browser`), so an app's suite runs what it ships. Both web host builds write
source paths from the repository and the home directory (`--remap-path-prefix`), so a panic's place
in the wasm names neither.

## Markup: what Roc hands the engine

### Markup is JSON

A component returns `Html`. `Html.serialize!` turns it into JSON for the engine (`engine/src/json.rs`
reads it). Every closure in it is handed over as a box (`Host.keep!`), and the JSON holds the box's
id (`"r": id`). Running a hole means `roc_run(box)`, and its answer is JSON again: a string for
text, or markup.

| Node `t` | Written by | What it is |
| --- | --- | --- |
| `e` | `Html.element`, `Html.void` | An element: its `tag`, attributes `a`, children `c`. |
| `s` | `Html.text`, a static hole's text | Static text. |
| `raw` | `Html.source_text` | A `<script>`'s or `<style>`'s text, as the `.rocx` file has it. |
| `doctype` | `Html.doctype` | `<!doctype html>`. |
| `f` | `Html.join`, `<>…</>` | A fragment. |
| `hx` | `Html.hole_of` | A hole that reads what changes (D-070). Its run answers a JSON string while it shows text alone, and markup's JSON otherwise. |
| `x`, `h` | `Html.text_of`, `Html.html_of` | A hole that always shows text, or always markup. rocx writes `h` for a pure component's call that reads what changes; `x` is for hand-written Roc. |
| `l` | `Html.list_of` | A list hole (`{...xs}`) whose list changes but isn't a `.map`'s rows: remade whole each time. |
| `show` | `Html.branched` (`"b": 1`), `Html.switched` | A part. `r` answers the name of the branch that holds (`"#0"`), or `false`; `with` makes the part. |
| `for` | `Html.each` (`Html.rows!`, `Html.rows_at!`, `<Repeat>`) | Rows. `r` answers `[{k, r}]`: each row's key and the box that makes it. |
| `tpl` | `Html.template` | A `.map`'s row as a template (D-084): its site's id `s`, its skeleton `k` the first time, and its parts `p` ([below](#a-maps-rows-d-071)). |
| `c` | `Html.component` | A component, run where it is rendered. |
| `loading`, `errored` | `<Loading>`, `<Errored>` | Boundaries: `<Loading>`'s fallback, and a box that makes `<Errored>`'s. |
| `ctx` | `Context.provide!` | A context's value for what is inside. |
| `nh` | `Html.no_hydration` | A `<NoHydration>` region. |
| `listen` | `Html.on_document`, `Html.on_window` | Handlers on the document or the window. |

Attributes are arrays, their kind first:

| Kind | Written by |
| --- | --- |
| `v`, `vo` | `Html.attr` (and `Html.attr_literal`, a value written in the file), `Html.attr_of` (computed: a box) |
| `o`, `oo` | `Html.optional`, `Html.optional_of`: there only while not empty (`name??={…}`) |
| `sv`, `so` | `Html.style_var`, `Html.style_of`: `style:color`, `style:--size` |
| `f`, `fo` | `Html.flag`, `Html.flag_of`: a boolean attribute |
| `ci`, `co` | `Html.class_if`, `Html.class_of`: `class:name={…}` |
| `on` | `Html.on`, `on_value`, `on_checked` (and `on_visible`, written as one), `on_named_key` (a fourth item: the key, `"Shift+Enter"`), `on_data` (`".data"`), `on_files` (`".files"`) |
| `onk` | `Html.on_keys` (a fourth item, `"keys"`) |
| `onp` | `Html.on_prevent`: `on:click.prevent` |
| `frame`, `view`, `pt` | `Html.on_frame`, `Html.on_viewport`, `Html.on_point` |
| `dd`, `ddo` | `Html.drag_data`, `Html.drag_image`, and their computed forms |
| `k`, `ko` | `Html.key`, `Html.key_of` |
| `tr`, `tro` | `Html.transition`, `Html.transition_of` |
| `e` | `Html.enhanced`: `enhanced:src` (D-125), the mark beside the `src` that the server writes a photo's copies (`srcset`) and size for. Hydrating keeps them. When the `src` changes, the engine takes away the `srcset`, `sizes`, `width` and `height` the markup doesn't write (`Engine::enhanced`): they were the last photo's. After a navigation in place, the page's get them from the document (engine.js's `enhancedFrom`) |

An element's own `class` (`v`, `o`, `vo`, `oo`) and its `class:name`s (`ci`, `co`) are one `class`
attribute, in the markup's order, wherever it is written (the engine's server mode, `Html.to_str`)
and as the engine builds and patches it (`Dom::attributes`): a computed class's new value keeps the
`class:name`s that are on, and a `class:name` keeps the computed value (D-112). The same for
`style` and its `style:name`s (`sv`, `so`).

Data can't write code into a page. Text and attribute values are escaped wherever markup is written
as HTML (the engine's server mode, `Html.to_str`), and engine.js sets them as text. A URL attribute
(`href`, `src`, `action`…) whose scheme isn't `http`, `https`, `mailto` or `tel` becomes
`about:invalid#rocx-unsafe-url` (an image's `data:image/…` is allowed; `safe_value`). A style's
value goes through `safe_css`, which drops anything that could end the declaration and any CSS
function except those that compute a value (`rgb(…)`, `calc(…)`, `var(…)`; never `url(…)`). `Html`
never writes a `value` into an `<input type="password">`, whatever a component gives it. Names are
checked wherever markup is written or built (D-079: the engine's `names.rs`, on every target and the
server, and `Html.to_str`): an element whose tag isn't a plain name (an ASCII letter, then letters,
digits and `-`), or a `<script>` whose children aren't all `raw` (a `.rocx` file's text), is left
out, and so is an attribute (`v`, `vo`, `o`, `oo`, `f`, `fo`) whose name isn't one (letters, digits,
`-`, `_`, `.`, `:`, starting with a letter) or starts with `on`. The server logs each page's; in the
browser and on a phone the engine warns once a name.

### Static holes and computed holes

rocx decides how to write a hole from what it calls:

- A hole that calls nothing named with `!` reads nothing that changes. rocx writes it as
  `Html.shown(x)` (what `Html.hole(x)` shows, marked as a value, for templates: D-084), and such
  an attribute as `Html.attr`, `Html.class_if`, `Html.style_var`…; an attribute's value written
  in the file is `Html.attr_literal`. No box is kept, and the server writes no comments around it.
- A hole that calls something named with `!` is a computation: `Html.hole_of(|| Html.hole(x))`.
  `Html.hole` shows text, a number or markup, picked by `x`'s type through Roc's encoding
  (`Html.Hole`). A value of any other type, a record or a `Bool`, is a compile error at the hole.

The transpiler can't always tell. A hole that calls a getter (a prop, D-039) is a computation, even
when the prop was given a constant. So the engine checks after the first run (D-052): a run that
made no tracked read and made nothing is **inert** (`inert` in `engine/src/engine.rs`). A tracked
read is one of a signal, a memo, a row's item, a submission, an endpoint or `is_pending!`, outside
`untrack!`. Making something means a signal, memo, effect, cleanup, timer, listen, subscription or
title. An inert hole is static after all:

- The server notes the same calls (the engine's `touch`, in its server mode) and writes such a
  hole without its comments.
- Hydrating runs it, finds it inert, and takes the server's text as static text (splitting it off
  the text the HTML parser joined it to), or its markup in place. Strict hydration accepts this.
- Its computation isn't kept. A markup hole's stays as the owner of what is inside, but never runs
  again. A computed attribute whose run read nothing isn't kept either.

### Raw text, the doctype, and `Html.to_str`

A `<script>`'s or `<style>`'s text is `{"t":"raw"}`. Hydrating takes it without comparing it. A
`<script>` the engine builds doesn't run, as in Solid; the server's ran when the browser read the
page. `Html.to_str` renders markup that has nothing to run (an email's HTML, an `expect`'s
markup). A computation, a part, rows or a component in it is an error.

## Reactivity

### Tracking and the flush

A computation runs with the engine noting what it reads (`Host.signal_get!`, `Host.memo_get!`, a
row's item, the location…). A signal's setter, called in a handler, queues the write. When the handler
is done, the writes apply, and each schedules the computations that read the signal. The
flush runs in a microtask. A value a node already has isn't patched again.

A read in the handler still gives the value before its writes, as Solid 2.0's does. `Solid.update!`
(D-094) is the setter's function form: it reads through the accessor with `Host.own_writes!` on,
and while it is, `Host.signal_get!` gives the handler's latest queued write to that signal (a plain
write or an optimistic one), else its value. So two updates in one handler compose, and nothing
else sees a write before it applies. A handler run again after a wait starts with no writes and
`own_writes!` off.

A setter can't compare Roc values, so every write runs the signal's readers. (Memos and store
selections do compare, below.) Keep state that nothing shows in a signal nothing reads.

The flush runs what is dirty **oldest first**: a memo before what reads it, and an owner before what
it made. Then, with nothing dirty, it runs the effects whose apply is due, oldest first. Both wait
in ordered sets (`dirty` in `engine/src/engine.rs`: by id, the oldest first), so taking the next of
D waiting costs log D. That matters when one signal has many readers: a grid whose thousand boxes
read one signal puts a thousand computations in the flush at once.

`untrack!(read!)` (Solid's `untrack`) runs `read!` with the running computation's reads not
noted (`Host.untrack!` on, then off). A memo made inside it tracks its own reads, and a read that
waits still waits. `latest!(read!)` (Solid 2.0's `latest`) is just `read!()`. A memo read again
already shows the value it last settled at, because nothing holds writes back until a change is
done, as Solid 2.0's transitions do. It would differ only if writes were held back.

### Waiting: reads that aren't in yet

A read whose value isn't in (an endpoint's answer, a memo waiting for one) ends the running call
into Roc (`roc::abort`, `engine/src/roc.rs`). In the browser every call into Roc is made inside a
`try` in JavaScript (`js_guarded`), and the call ends with a throw through the wasm frames
(`js_escape`), Roc's stack pointer put back; on a phone, a jump to the C guard (`engine/src/guard.c`).
The engine runs the computation again when the value comes. A handler that waits drops its writes
and runs again later. The answers its calls already got are kept, so a command is sent once.

Ending early skips the drops Roc would run on the way out, so rocx-memory keeps count:

1. The engine opens a **frame** around each call into Roc (`roc::guarded`, rocx-memory's
   `frame_begin`). While it is open, every allocation made and every box handed to the engine is
   noted.
2. A call that returns closes its frame (`frame_end`). Its notes go to the frame around it, if
   any (a memo made inside a component's run, say).
3. A run that unwinds keeps its notes (`frame_unwound`, `roc::Unwound`) until the engine has let go
   of what the run made: its computations, signals, cleanups and boxes.
4. Then whatever the run allocated and still holds is held only by the unwound frames, and they
   are freed (`reclaim`).

This is safe because Roc's values are immutable, and a value the engine gives Roc comes with a
reference of the engine's own: nothing older can point at what the run made. If a box the run
handed over is still allocated, nothing is freed. That would be a leak, never a use after free.
A run that fails, and a probe or a handler that waits, is reclaimed the same way. What the
unwound frames held of older values (a value read, counted once more) stays counted. That is why a
hosted function lets go of what it holds before it ends the call (the frame that calls
`roc::abort` holds nothing to drop). The server ends calls the same way but keeps its own lists
per call ([server/README.md](../server/README.md), "Rendering pages of components").

The nearest `<Loading>` shows its fallback until everything inside has its first values. After
that, a memo read again keeps showing its last value while it waits, and `is_pending!` says so. A
failure shows the nearest `<Errored>`.

A memo computed again compares its value with the last by Roc's `==` (D-109), as a store's
selection does (`Host.memo_last!`, then `memo_done!`'s `same`): an equal one tells no one, so its
readers run only when it changed. `create_memo!` asks for `a.is_eq`: a memo holds data.

A signal's setter compares too (D-145, Solid's `createSignal`): given a value `==` the one the
handler's writes so far leave (`Host.signal_latest!`), it writes nothing, so nothing runs again.
`create_signal!` asks for `a.is_eq`. A signal of what doesn't compare, a value holding a function
(a timer's `clear!`, a `Leave`) or a type of one's own without `is_eq`, is made by
`create_signal_with!(value, { equals: |_, _| Bool.False })`, Solid's `equals: false`, which writes
whatever it is given; `equals` may compare as it likes.

### `is_pending!`

`is_pending!(read!)` is Solid 2.0's `isPending`: whether what `read!` reads is waiting for a new
value while it shows an old one.

- A memo whose run waits while it has a value (and hasn't failed) is **refreshing**, from the flush
  that started that run until it settles or fails.
- A memo is **stale** if it is refreshing, or a memo it reads is stale. This is set again after
  each run and passed down to the memos that read it.
- `is_pending!(read!)` runs `read!` once as a probe, as `refresh!` does: its reads untracked, a wait
  or a failure only stopping it. It answers whether a memo it read is stale.
- The caller tracks each such memo's `pending` node, not its value, and keeps the probe. When one
  flips, settles or fails, the caller goes in the flush as a **recheck**: the probe runs again, and
  the caller runs only if the answer, or the memos read, changed.

So a reader runs again when its answer changes, and only then. A memo that becomes pending again
before the reader's turn (one that reads another that just settled) doesn't make it flicker. On
the server, `is_pending!` answers false.

### Effects

Effects are Solid 2.0's split ones: `create_effect!(compute, apply)`.

- The engine makes a computation of `compute`, tracked and owned by the component or computation
  running. Its answer is the id of a box holding `apply` with `compute`'s value inside.
- `apply` runs after the flush, once nothing is dirty, oldest first: the markup is on the page by
  then. It runs as a handler (untracked, its writes applied when it is done), after the last
  apply's cleanups.
- A `compute` that waits runs again when its value is in. It holds no `<Loading>`. One that fails
  shows the nearest `<Errored>`.
- Solid's apply returns its cleanup. Here it calls `on_cleanup!`, since a Roc function can't return
  "nothing". Neither half is given the previous value.
- `on_settled!(f)` is `create_effect!(|| {}, |_| f())`. A `compute` that reads nothing never runs
  again, so `f` runs once, after the flush that put the component on the page, and never on the
  server.

Two more of Solid 2.0's (D-052). Each is an effect whose `compute` first tells the engine its
options (`Host.effect_options!`):

- `create_render_effect!(compute, apply)` (`createRenderEffect`) runs `apply` as soon as `compute`
  has answered, as the render does, not after the flush. Made in a component, it runs before the
  component's markup is built; run again in a flush, it runs before the effects' applies.
- `create_effect_with!(compute, { apply, error })` (`createEffect(compute, { effect, error })`)
  keeps a box for `error`. A `compute` that fails calls `error` with why (`Host.event_value!`),
  in the apply's place (after the flush, as a handler, the last apply's cleanups first), and no
  `<Errored>` shows. If `compute` answers again before then, `apply` runs instead. `error` answers
  `Ok({})`, or `Err(why)` to pass it on (Solid's rethrow): the Roc side fails the handler with why,
  and the engine shows the nearest `<Errored>` around the effect, where any other handler's
  failure is only logged.

On the server, neither half of any effect runs. (Solid's server runs both halves of a render
effect.) What a render effect's first apply writes is patched in as the page hydrates.

### Ownership and cleanups

Ownership is Solid's (RFC 02). What a run makes is its own: child computations, effects, cleanups,
timers, listens, and the endpoints whose forms it sends. It goes with the run, in unwind order: the
last child first, then its cleanups, the last first.

- A computation's cleanups run before it runs again. An effect's apply's cleanups run before the
  next apply.
- `on_cleanup!` in an event handler fails, since nothing would run it.
- A listen (`Call.listen!`) started in an owner is aborted when that owner is cleaned up. One
  started from a handler runs to the stream's end. A stream is fetched past the browser's HTTP
  cache (`cache: "no-store"`): in Firefox a stream written into the cache held its entry, and a read
  of the same URL (an endpoint's `read!` beside its `events!`) waited behind it for good.

### Timers and the clock

`set_interval!(ms, tick!)` is `setInterval`, and `set_timeout!(ms, done!)` is `setTimeout`
(`Host.interval!`, `Host.timeout!`). Their handlers run as a click's do. Each answers its
`clear!` (`Host.clear_timer!`).

A timer belongs to what started it, and stops with that run's cleanups, as if it had called
`on_cleanup!(clear!)`:

- started in a component or a computation (an effect's `compute` too): when the computation runs
  again, or the component goes;
- started in an effect's apply: before the next apply;
- started in an event handler: when the element whose handler it is goes.

`runtime.timers` (the page side's) holds the running ones. On the server none starts, and the id
is 0.

`Time.now_millis!({})` is `Date.now()`. `Time.now_nanos!({})` is
`performance.timeOrigin + performance.now()` in nanoseconds, which doesn't go back while the page
is open. web/host turns JavaScript's floats into whole numbers. Use the clock in handlers,
effects' applies and timers, not while rendering: markup made from the time would differ from the
server's, and hydration would refuse it. A date that decides what a page shows comes from the
server, and so does a deadline (a countdown counts to it by this clock). There is no
`Time.sleep!` here: `set_timeout!` waits.

### Stores (D-053)

A store is Solid 2.0's `createStore`. The design, and what was weighed, is in
`spike/stores/DESIGN.md`.

```roc
(todos, set_todos!) = create_store!({ items: [], filter: All })
<p>{Filter.name(todos.get!(|s| s.filter))}</p>
<button on:click={|| set_todos!(|s| { ..s, filter: Done })}>Done</button>
```

`create_store!` makes a signal of the whole value and a `Store(s)` over it. Roc has no proxies, so
a read can't see which field it touched. Instead, a read **selects** (`todos.get!(|s| s.filter)`)
and is tracked by what it selected:

- In a computation that tracks (a hole, an attribute, a memo, an effect's `compute`), `get!` makes
  a **selection**: a memo of the part, owned by the reader's run. When the store changes, the
  selection computes its part again and compares it with the last one by Roc's `==`
  (`Host.memo_last!`). If equal, it says so (`Host.memo_done!`'s `same`), and the engine doesn't
  tell its readers. So a write runs every live selection of the store once (a pure function and a
  comparison each), and only the readers whose part changed run again.
- Anywhere else (a handler, a component's body, a part's first run, inside `untrack!`, or on the
  server: whatever `Host.tracking!` says isn't tracking), `get!` applies the selector once, and
  nothing is made.
- A part must compare (`where [a.is_eq : …]`). Records, tags, lists, text and numbers do; a type of
  your own needs its `is_eq`. A function or markup can't be selected, which keeps selections to
  data.
- The setter takes a function of the state, Solid 2.0's draft setter. It starts from the running
  handler's own pending write, if it made one (`Host.signal_latest!`), so two writes in one
  handler compose.
- `Store.of(accessor)` reads any accessor by parts (an endpoint's answer, a memo, a prop's getter),
  with no setter.

A selection belongs to its reader's run and is made anew when the reader runs again.
`runtime.stats.selections` counts the selections' runs (the engine's count, `rocx_counts`); the
tests read it.

### Selectors: `create_selector!` (D-083)

`is_picked! = create_selector!(picked!)` is Solid's `createSelector`, for a list where one row is
picked: `class:picked={is_picked!(row.id)}` runs, when the pick moves, only the rows it leaves and
comes to.

- `Host.selector_new!` makes a computation of kind `selector` that answers its source's key, as
  `Str.inspect` writes it, run now and again when what it reads changes.
- `is_picked!(key)` (`Host.selector_is!`) answers whether `key`, inspected the same way, is it,
  and is tracked by a source of that key alone (`selector.keys`).
- When the key changes (`settle`), the readers of the key it was and of the key it is are
  scheduled, and no other. A key no reader reads any more goes as its last reader goes, and the
  keys are swept once there are twice as many as the last sweep left, so a pick costs the same
  however many rows there are.
- It is `CompKind::Selector` in `engine/src/engine.rs`, the same on every target. On the server it
  is computed once.

Keys compare as text: a key is inspected once per read.

### A read made once, said in a dev build (D-052)

A component's body runs once, so a read there doesn't follow what it read. This is Solid 2.0's
`STRICT_READ_UNTRACKED` dev warning:

- A dev build (`rocx dev`, or `rocx generate --dev`) writes each accessor a component's body calls
  (`goal!()`, a prop's getter `label!()`) as `Html.read_at!("Ui/Chart.rocx:44:39", goal!)`, which
  tells the engine where the read is while it runs (`Host.read_at!`).
- A tracked read there, while a component runs, is a console warning, once per place:
  `rocx: Ui/Chart.rocx:44:39 reads a value that changes (a signal, a memo or a prop) in a
  component's body, once, as the component runs: what it shows won't follow it…`.
- `untrack!` says the one read is meant, and silences it:
  `create_signal!(untrack!(|| goal))`, as the charts start.
- A prop given a constant reads nothing, so it is never warned of. Neither is a read the
  transpiler doesn't see as a call of an accessor (`helper!(x)`).
- Other builds write no `read_at!` and warn of nothing; the server never warns.

rocx also warns, as it writes the code, when a match arm's value or a `.map` row's item is given
to a component that reads it once in its body. `rocx check` counts that warning (exit 2).

## Components, props and control flow

### Components run where they are rendered

rocx writes `<Picks />` as `Html.component(|| Picks.view!({}))`. The engine runs that box as it
builds that place, once, its reads untracked, so the component sees the contexts provided above
it. A signal belongs to the run that made it, and goes with it: when an `if`'s branch switches,
or a row goes.

Two rules follow, and the engine enforces both:

- **Read async values in holes, not in a component's body.** A body that reads a value that isn't
  in yet is an error ("read it in a hole ({…}), which waits"), since running the body again would
  make its memos again and ask the server again, forever.
- **Write signals only in handlers.** An effect's apply, a cleanup and a timer's tick are
  handlers. A write while computing fails ("a signal is written in a handler, not while
  computing").

### Props are getters (D-039)

Props are getters, as Solid's are. rocx writes `<Shows label={word!()} />` as
`Html.component(|| Shows.view!({ label: || word!() }))`. Every value prop is a function that
computes it (a constant too: `size: || 2`). rocx also rewrites the component, as its author wrote
it (`view! : { label : Str } => Html`, `|{ label }|`), to take them:

- its type becomes `{ label : () => Str }`; a default `max : U64 ?? 5` becomes
  `(() => U64) ?? (|| 5)`;
- its pattern becomes `|{ label: label! }|`;
- each read of `label` in its definition becomes `label!()`, where it is written.

So the read runs where the code is:

- in a hole, a computed attribute, a memo or an effect's `compute`: tracked there, and only that is
  patched; the component and its signals are kept;
- in a handler, an effect's apply or a timer: the current value, when it runs;
- in the component's body: once, as it runs (`first = label` keeps the first), as `props.label`
  at a Solid component's top.

A few cases need care:

- **A lambda that may be pure** (given to `.map` or `.keep_if`, or bound to a name without `!`)
  can't call a getter. rocx reads the prop where that lambda is made,
  `(|label| |x| … label …)(label!())`, so in a hole the hole tracks it. A lambda known to run as
  an effect reads the prop when it runs: `|| …`, a handler, a function child, one given to a `!`
  function (`create_effect!(…, |r| …)`), or one bound to a `!` name.
- **A component that names its whole record** (`|props|`) reads `(props.label)()`. So does one that
  names the rest of it (`|{ kind, ..rest }|`: Solid 2.0's `omit`, D-052).
- **Passing props on.** `<Base {...rest} size={3} />` is JSX's spread (Solid 2.0's `merge`: the last
  of a name wins). The fields stay getters. Where the view's props are annotated, rocx writes them
  out one by one (`label: rest.label, size: || 3`), so attributes may add more. Otherwise it uses
  Roc's record update (`{ ..rest, size: || 3 }`), which needs the component's props to be the
  record's type; `rocx check` adds a hint under the compiler's report there. A spread goes only
  to a component written in rocx (a `view!`): the platform's components take their own types, and
  a pure one takes values.
- **Not getters:** a prop named as an effect (`label!={word!()}`: an accessor, `|| word!()`, which
  the child types and calls itself), `children` (markup, whose holes are already live), and the
  props of the platform's own components (`<Loading>`, `<Errored>`…).
- **Where a prop's expression runs.** It runs where the child reads it. A context it reads is that
  place's. An async read in it waits in the child's hole (and, read in the child's body, is
  refused, as the component's own would be). Each read computes it again, as a Solid getter does;
  a memo shares the work.
- **A `.roc` component written by hand** types its value props as getters (`label : () => Str`).

### Pure components

A pure component's (`view`, no `!`) props are values, and its call runs where it is written. Given
a value read from what changes, the call becomes a hole of its own
(`Html.html_of(|| Heading.view({…}))`), made anew when the value changes.

That is a choice (D-053). To be patched in place, as Solid patches a component, a pure component
would have to take getters and read them in its holes. A pure function can't call them, and
`Html.to_str` can't run them, so every call from plain Roc (an `expect`'s
`Html.to_str(Avatar.view({ name }))`, an email's HTML) would break. A pure component that reads a
prop in its body (examples/journal's do) would be made anew anyway. Solid's way is still there:
a `view!` is kept and patched, and a pure component may take an accessor (`left! : () => U64`)
that its holes read, which keeps it (examples/quiz's `Countdown`). Made anew, a pure component
loses no state, since it has none. It loses only what the browser keeps in its elements: the
focus, a field's text, the scroll.

### A hole's `if` and `match` (D-070)

```roc
{if (count!() > 3) <Timer /> else <></>}
{match card!() { Ok(card) => <Card card={card} />, Err(_) => <p>No card</p> }}
```

A hole whose code is an `if` (with any `else if`s) or a `match`, and whose conditions or value
read what changes, is the **part** its branch makes, as Solid's `<Show>` and `<Switch>` make
theirs. rocx writes it as `Html.branched(case!, made!)`:

- `case!` names the branch that holds (`"0"`, `"1"`…), and `made!` makes that branch's part.
- The runtime makes the part anew only when the name changes. So the `<Timer>` above, and its
  signals, stays as the count goes from 4 to 5.
- Each branch is a hole of its own, so what a branch reads itself still follows.
- A match arm's names are getters (D-039's): `Ok(card) => <Card card={card} />` keeps the arm while
  the card changes, and `card` reads the newest value (the getter matches the value again). Read
  after its arm stopped holding, it calls `Html.unmatched!`, a failure. That shouldn't happen: the
  arm is made anew first.
- An `if` in a hole needs no `else` (`{if open!() { <Panel /> }}`): rocx gives it `Html.empty({})`.
- Text in every branch (`{if (busy!()) "Saving…" else "Save"}`) stays a text hole, with no part.
- A part whose case read nothing that changes is static: the server writes it without comments,
  and hydrating adopts it as it is.
- For a part made anew for each value, use a `.map` over a list of one, keyed by the value
  ([rows](#a-maps-rows-d-071)).

The node is `{"t":"show","b":1}`: its `r` answers the case's name (`"#0"`…) or `false`, and
`with` makes the part (`settle_show` in `engine/src/engine.rs`). The part is made by a computation of its own, run once and
untracked, as a component is. Routes' **levels** (D-040) use the same node through
`Html.switched`. The difference: a level's part is made with `scope.level` set to itself, while an
`if`'s or `match`'s part belongs to the level around it. The run that picks the branch reads the
condition again, and that read doesn't count as a read of the location made once (`choosing`).

### A `.map`'s rows (D-071)

```roc
{...todos!().map(|todo| <li key={todo.id}>{todo.title}</li>)}
{...steps!().map_with_index(|step, i| <li key={i}>{step}</li>)}
```

A list hole whose `.map` reads a list that changes is a list of **rows**, kept as Solid 2.0's
`<For>` keeps them: made once per key, moved when the list reorders, dropped when the key goes.

- **A row per key.** rocx writes `Html.rows!(|| todos!(), |todo| todo.id, make)`. The key is the
  `key={…}` on the row's root: an element or a component (on a component, `key` is the row's key,
  never a prop, and on a component that is no row's root it is refused). In a row that is an `if`, each branch's root gives one; the first key on the
  row's outermost markup is the row's. A key may be any value: `Html.key_text` writes a string as
  it is and any other value as `Str.inspect` does (`7`, `Done`).
- **A row per position.** `.map_with_index(|step, i| … key={i})` is `Html.rows_at!`, Solid's old
  `<Index>`. A key made from the index any other way (`key={"r${i}"}`) is refused: write `key={i}`.
- **No key, no rows.** A changing list whose row's root has no `key` is refused at the row, with a
  message saying what to write. A `.map` whose list reads nothing that changes isn't rows: it is
  made once, as plain markup. So is any `.map` inside a `<NoHydration>`.
- **Names are getters.** In the row, the item's name reads the item held under the row's key now.
  In a row per key, the index is a getter too (`Host.row_index!`, tracked: it changes as the row
  moves). In a row per position, the index is a plain value.
- **Equal keys.** A key seen before gets a suffix (`#1`, `#2`…), so it is another row. The counts
  are kept in a `Dict`: ten thousand rows take ten thousand lookups.

How it runs. The rows node is `{"t":"for"}`. Each time the list is read again, every row's item
is set again (`Host.row_set!`) with whether it is `==` the item the row had (`Host.row_last!`).
Only a row whose item changed is told. So one changed item in a thousand runs that row's holes
alone: the tests count 3 runs (the list and the row's two holes) against 2,001 when every item
changes. Items must compare, as a store's parts do: a list of records holding functions or markup
can't be rows.

`settle_for` keeps a row whose key is still there, and moves its nodes if its place changed. A new
key gets a row made by a computation of its own, run once and untracked (Solid's `mapArray` and
`untrack`), so a change of what it read at its top doesn't remake it. (A read that waits does run
it again, once its value is in.) Its holes, and the getters it gives its components, follow the
item. A row may hold another `.map` or an `if`, owned by the row (D-036). A key that is gone drops
its row, after the row's transitions out.

**A row is a template (D-084).** rocx writes a row's markup as `Html.template(site, …)`, `site`
naming the module and how many `.map`s come before it there. It also marks what was written in the
file: an attribute's literal value is `Html.attr_literal`, and a hole that reads nothing that
changes is `Html.shown` (a value, even when it is text). Once the page is up, the first row made at
a site sends the engine its skeleton: its elements with their literal attributes, its literal text,
and a slot for everything else (`{"t":"tpl","s":id,"k":…,"p":[…]}`). Each row after that sends only
its parts (`"p"`: its holes, handlers, keys, attributes from values, components), in its slots'
order. The engine sends the page the skeleton's markup once (op 12, TEMPLATE); each row is then a
copy the page makes in one step (op 13, CLONE: engine.js's `cloneNode`), and the engine fills each
slot by its path with the code `element` uses (`instantiate`, `fill`). So a row costs Roc a walk and
a short JSON, not its whole markup, and the browser one copy, not an element at a time (D-084
measured creating 1,000 js-framework-benchmark rows go from 110 allocations a row to 39, and from
about 30 ms to 24, on runtime.js). On the server, on a phone and while hydrating (the nodes there
must be the server's, node for node), and once engine.js's `refuseTemplates()` was called (the
tests'), `Host.template!` answers 0, and a row is its markup, as before; so is a row whose root
isn't an element, or that holds a `<script>`, `<style>`, `<title>` or `<textarea>` or a name markup
can't have (D-079).

### `<Repeat>`

`<Repeat count!={n!()} from!={first!()}>{|index| …}</Repeat>` is Solid 2.0's: rows with no list
behind them, one per index from `from!` (0 by default) up to `from! + count!`. Each is keyed by its
index (`Html.each`, the node `.map`'s rows use, so the server renders it and hydrating adopts it as
one). When the range moves, only the rows that enter it are made and only those that leave it go.
The child is given its index, which doesn't change, so a kept row has nothing to run again. Its
`fallback` shows while the count is 0. Virtual lists render the rows that show with it
(packages/virtual).

### Fallbacks are made as they show

A fallback (a `<Loading>`'s) is serialized as a component node (`{"t":"c"}`, `Html.serialize!`'s
`made!`). Its box runs where the fallback is rendered: once, untracked, owned by the part, and
again each time the fallback shows again. So the holes inside it aren't kept until then.

### Contexts

rocx names each context after its module's path and its definition
(`Context.required("Demos/Picks.picks_context")`), since Roc's values have no identity to tell two
contexts apart. `create_context(…)` needs `import pf.Context` in the file. A
provider's value is kept by the engine under an id (`Host.context_value!`), and the engine
carries provided values down the tree as it builds. `use_context!` finds the nearest provider
(`Host.context_find!`). A context with no default, provided by nothing above, fails, and the
nearest `<Errored>` says why.

## Talking to the server

### Endpoint reads

`endpoint.read!()` reads a GET endpoint as a plain value (`endpoint.send!({})` gives a refusal
as a value; `endpoint.with_query(query)` adds a query). Both go through `Host.fetch!`:

- In the browser, the engine's `fetch_for` asks engine.js to fetch it from the server
  (`Platform::request`, `accept: application/json`). Until the answer is in, the read waits ([Waiting](#waiting-reads-that-arent-in-yet)). An answer that isn't
  200 fails the reader, and the nearest `<Errored>` shows why.
- A GET (a read, a page's document) that gets no answer at all (a server being restarted) is
  asked again for 3 s (engine.js's `RETRY`) before it fails. A submission isn't: the browser can't
  tell a refused connection from one lost after the body went out.
- A computation's answers are kept by method, URL and body, so a run again reads them without
  asking. The answers a run didn't ask for are dropped.
- While hydrating, a read the page's answers script has is answered from it.
- Every computation that read a GET is remembered, for revalidation after a submission (below).

Under a base (`Engine.load(source, { base: "/rocx/" })`), a URL Roc gives that begins with `/` (an
endpoint's read, a fetch, a stream) is asked for under the base (engine.js puts it there: the
engine's paths are the app's), and `Router.location!` takes the
base off the page's path. So the browser sees `/rocx/syntax` as the server sees `/syntax`.

### Forms and submissions

The route table rocx writes (`Router.app!`, D-040) lists the paths of the app's endpoints that take
a POST (`posts`: each `+server.roc` with a `post!`, `/lists/[id]` matching any one segment).
`use_submission!(endpoint)` and `use_submissions!` (not `use_action!`) register the endpoint's URL
with the engine too, by its path without the site's base, while their component is there.
engine.js listens for `submit` on the page, after the page's own listeners, and asks the engine
(`rocx_submit`, `submitted` in `engine/src/engine.rs`), which sends a form with `fetch` when the
form (D-095):

- posts (`method="post"`) to one of the app's endpoints, or to a registered URL, on this site
  under its base, and isn't `text/plain`;
- goes into this tab (no `target`, or `_self`);
- has no `data-rocx-reload`, nor its button, nor an element around them (D-124; `"off"` takes it
  back for what is inside);
- wasn't prevented by a handler (an `on:submit` handler prevents it).

Any other form is the browser's: another site's, a path no endpoint has a `post!` for (a
`+server.roc` that answers with `respond!`, such as `/auth/sign-out` calling packages/auth's
`Auth.sign_out_route!`), or one posted before the wasm is there.

Whether a form goes with `fetch` doesn't depend on whether a component reads its submissions; how
it goes does (D-118):

- **Read by a component** (its endpoint registered): it goes as the engine's, for its result or
  refusal (below).
- **Read by nothing**: it goes as the browser would post it (`accept: text/html`, no
  `x-rocx-submission`), with `x-rocx-in-place: 1`. The endpoint answers it as a plain form (its
  result or refusal flashed back to the page it came from, or its own redirect), the server gives
  the page that redirect (`Endpoint.for_runtime`), and the engine follows it in place. So the
  page shows what a plain post would show, the flash among it, and only what changed changes. An
  answer that isn't where to go (a crash's 500, a middleware's refusal, no answer at all) is shown
  where the form is (D-121, `fail_around`): the nearest `<Errored>` around it shows its fallback (the
  app's error page, around the page, at the least), given `POST /notes: 500: …` and a retry.
- **Succeeded** (a result, or a redirect that isn't a refusal coming back in a plain form's flash):
  the form is reset, its fields their own values again, as the page a plain post comes back to has
  it and SvelteKit's are (D-122: the engine's `emptied` asks engine.js to reset it), unless it, or
  what is around it, says `data-rocx-keep`. The submission says which (`emptied!()`, its entry's
  `emptied`, set as it ends, so a reader hears both at once): `field!` is "" after a result that
  emptied its form, so an input bound to it starts empty too, and what was typed after one that
  kept it; packages/forms' `LiveForm` starts afresh with its emptied form.

A submission is kept under its endpoint's path (its query is fields, `with_fields`').

A form a component reads goes with its fields URL-encoded, `accept: application/json` and
`x-rocx-submission: 1`. A form with files (`enctype="multipart/form-data"`, D-054) goes as the
browser's `FormData`; its input is its fields URL-encoded, a file's field being the file's name. A form whose URL is a known
endpoint's with fields after it (`Endpoint.with_fields(endpoint, { id })`, Solid Router's
`action.with`: `/todos/toggle?id=7`) belongs to that endpoint. The URL's fields come first in its
input, as the server reads them, with or without JavaScript.

The submissions to each URL are a list that computations read (`Host.submission!`, the latest;
`Host.submissions!`, all). Each is pending, then has the answer's status and body (status 0, and
why, when there was no answer). Then:

- `x-rocx-redirect` (a redirect answering the runtime, which the server platform gives the page as
  a 200: `Endpoint.for_runtime`), or a redirect that `fetch` followed, sends the browser there, in place when it is one of
  the app's pages. What the navigation keeps (a layout the two pages share) reads again what the
  new document says (D-119), and what that didn't carry, from the server (D-117: every read, or those
  the answer names, `Router.revalidate!`). So a form that signs someone in, switches the org they act
  in, or adds what a layout lists, shows it in the layout too, whether its endpoint is a `post!` or a
  `respond!`. When the answer brings back the page it is on (a plain form's flash back, D-118), the
  page is kept, not made anew: its signals, its scroll and its focus stay, and its reads and the
  flash follow the document.
- `clear!` forgets the latest: there is none until the next, nor the flash.
- With no submission in the browser, `Submission` reads the flash.

A form's fields are read by the endpoint's body type (D-038, `FormBody`), in the browser as on the
server. `Endpoint.remote` makes the reader and `Endpoint.form_of` gives it, and it goes with the
submissions `use_submission!` and `use_submissions!` make. So `input!` and `pending_inputs!` of a
form the engine sent are the arg the endpoint reads. An endpoint whose body is checked by rules
(`post_body = Signup.form`, `Endpoint.checked`, D-093) reads them with those rules here too: a
submission that doesn't pass them has no input (`Err(NoInput)`; `pending_inputs!` leaves it out),
as the server refuses it (422, the issues as JSON).

### Actions and optimistic values (D-030)

`use_action!(endpoint)` gives a function a handler calls with the endpoint's arg (`Host.submit!`).
The call is queued with the handler's writes, so a handler that waits and runs again sends it once.
It is sent as `Endpoint.send!` sends it (JSON, with `x-rocx-submission: 1`), as a new submission in
the endpoint's list. Nothing waits for it. A refusal, or no answer, of an action whose endpoint no
`use_submission!` or `use_submissions!` reads shows nothing on the page, so the console says so
(`unread`), in every build.

`use_submissions!(endpoint)` reads that list: `all!` (records with `id`, `pending`, `input`,
`result`, `error`), `pending!`, `pending_inputs!` (what those still on their way sent, parsed as the
endpoint reads it) and `clear!(id)`. An **optimistic value** is a memo of the server's data with
the inputs on their way applied:

```roc
create_memo!(|| moves.pending_inputs!().fold(board.read!(), moved))
```

How a submission ends:

- **Answered 200.** It isn't done at once. First the engine reads the page's reads again
  (`revalidate`): every computation that read a GET has its answers cleared and runs again,
  showing its last value meanwhile (`is_pending!` is true for those memos). If the answer names
  what to read again in `x-rocx-revalidate` (its handler's `Router.revalidate!(keys)`, Solid
  Router's revalidate keys), only the reads whose URL is a key, or begins with a key followed by
  `/` or `?`, run again; `[]` means none, and the submission is done at once.
- Then it is marked done in the run of the last read to get its answer (or fail, or go). So what
  reads both sees the server's new data and the submission's end in one flush, and the optimistic
  value gives way with no frame of the old data. Its form is reset (D-122), and a `<NoHydration>`
  that read data is taken again from the page's document (D-120, engine.js's
  `refreshRegionsFromServer`).
- **Refused** (any other status, or no answer). It is done at once: its input isn't applied any
  more, the value is the server's again, and the refusal is in `error`.

Several may be on their way at once, each answered on its own. An input still on its way is applied
to the data read again, so applying one should be idempotent (set a card's day, rather than add
one more). `retry!` (Solid's) sends one again, by its id or the latest, with what it sent: the
same submission, pending again. In a handler, `Router.revalidate!(keys)` reads those reads again
itself.

An action whose arg has a top-level field holding the URL of a file the page has (one that
`on:drop.files`, `on:paste.files` or `on:change.files` gave, kept by engine.js by its `blob:` URL), or a list of them, is sent
as a form with files. Each file is a part named after its field; the other fields go as a form's.
Its input stays the JSON, so a pending input's file is its URL, which an `<img>` can show while it
is on its way.

On the server there are no submissions: `all!` is the flash or nothing, and nothing is applied,
so the page hydrates as rendered. The contract (`Generated/Api`, D-037) types the submissions in
both copies of the app: `use_submissions!(Api.post_move({}))` is a `Submissions(Move, Str)`.

### `create_optimistic!` (D-054)

`create_optimistic!` is Solid 2.0's `createOptimistic`: a signal whose value is a memo's
(`|| board.read!()`) until a handler writes it.

- The write is held by a **transition** the engine opens as the handler's writes apply. The
  transition stays open for the rest of that task, so submissions sent meanwhile join it (the
  handler's actions, and the form its `submit` sends).
- When they are all done (a result after its reads are read again; a refusal at once), the
  transition's writes are undone in that same flush. The server's data takes the value's place with
  no frame of the old. With no submission sent, the write is undone at once.
- With several held, the latest still held shows.

Use the D-030 memo over `pending_inputs!` for many submissions on their way at once, each applied
to the server's latest data. Use `create_optimistic!` for a value a handler knows.

### The flash

A plain form's post (no JavaScript) comes back as a redirect with a **flash**: what was typed, and
the result or the refusal (server/README.md, "Plain forms and the flash").

- On the server, `Server.flash!` takes the flash from the server's memory, by the id in the
  `rocx-flash` cookie. The host notes what the page read (`Host.flash!`), leaving out the fields
  the page has as `<input type="password">`.
- The page carries it in `<script type="application/json" class="rocx-flash">`, before the
  answers. Hydrating reads it and takes it out, so the browser's first render is the server's.
- Each platform has its own `FlashStore`, which `Server` keeps and reads flashes through.
  Rendering as the server does in the tests' build (`renderToString`), the flash is read from the
  cookie itself.

### Channels (D-020)

```roc
create_effect!(|| org!(), |org| Endpoint.subscribe!(Api.channel_org_org_news({ org }), heard!))
```

`Endpoint.subscribe!` subscribes to a route's `channel!` (server/README.md, "Channels") until the
effect runs again or its component goes. Subscribing from a handler fails, since nothing would
end it. `heard!` is given, one at a time and in order (the next once its handler is done, waiting
or not):

- `Resync`: read your data again. Sent on each connect and reconnect, when the server saw the
  subscriber fall behind, on `Endpoint.resync!`, and in place of a message it can't read as the
  channel's `message` type;
- `Message(message)`;
- `Refused(status, why)` or `Ended(why)`.

The engine's hub (`engine/src/live.rs`) keeps every subscription in the tab on **one stream**,
`GET /rocx/live?tab=…&c=<url>…`, which engine.js reads (`Platform::stream`). Two subscribers to one
channel share it.

- The stream says its id first (`event: hello`).
- When the set of channels changes, once the render that changed it is done, the hub tells the
  stream what it subscribes to now and what it dropped, in one post naming the stream (D-057).
  The stream stays open, and the route's `on_close!` hears `Dropped`. A change made before the
  stream said hello is told once it has. With nothing left to subscribe to, the hub tells the
  stream, then closes it.
- A stream that never says hello (an older server), or a change refused because the stream has
  gone, is opened again with the set as it is.
- When the stream drops, the hub opens it again after 0.5 s, doubling each time up to 30 s (plus up
  to a quarter more, at random), and starting over once a stream has stayed up 10 s.
- A new subscriber to a channel the stream already has asks the server for its resync.
- `Endpoint.say!(channel, said)`, from a handler, goes with the frame's other sayings in one
  `POST /rocx/live/send`. A refusal is a warning in the console.
- The tab's id is random and kept in `sessionStorage` (`Platform::stored`; a reload keeps it; a
  duplicated tab copies it). A tab has one stream: the server ends a tab's old stream when a new one comes, telling it
  `event: replaced`. A page that hears that is a duplicated tab, and takes an id of its own before
  it connects again.
- Where no server answers (a static copy: a 404, a 405, or no stream), every subscriber hears
  `Refused(404, …)`, and the hub asks for nothing more.

On the server, nothing is subscribed to. `Endpoint.publish!` is the server's: in the browser it
fails.

### JSON across the boundary

What crosses as JSON (an endpoint's body, result and events, `Browser.call!`'s argument) is
written with `Json.to_str_try`, so an `F64` goes as a number. A value JSON can't write (NaN, an
infinity) fails the call; an endpoint's result is then a 500 that says so. The where clauses read
`Json.Encodable(e)`. A `Try` goes as its tag: `{"Ok":5}`, `{"Err":"Empty"}` (D-054). Two shapes
are JSON's own instead: `Try(a, [Null])` is a value that may be `null`, and a record field's
`Try(a, [Missing])` is a field that may be left out.

## Rendering on the server, and hydrating

### Rendering as a server would

The server renders with the engine's server mode (`engine/src/server.rs`, D-158). The tests render
the same way in Node, with the same code: a test build of an app's wasm has web/host's `render`
feature (built on a copy of web/platform beside it, `web/test/build/render-platform/`:
`server/build.mjs`'s `renderPlatform`), and engine.js's `renderToString` calls its `rocx_render`.
That is the server's writer, in wasm, so site/test and test/e2e compare the native server's pages
with it byte for byte. An app's own build has no `render`. On a server, nothing waits:

- every hole runs once; no effect or timer runs, and no cleanup is kept;
- an endpoint's read is answered from the answers given (`renderToString({ answers })`, a page's
  answers script) and noted under `GET <url>`; one not there fails with 599;
- the HTML has a pair of comments around each computed hole, part and list, named by its kind,
  with the answers in a script beside it: `<!--x-->…<!--/x-->` around a text hole, `<!--html-->` a markup hole,
  `<!--list-->`, `<!--show-->` a part, `<!--for-->` with a `<!--row-->` per row or a
  `<!--fallback-->`, `<!--loading-->`, `<!--errored-->` (`<!--errored:failed-->` once it has
  failed), and `<!--app-->` around an app that isn't a whole document.

`renderToString({ path, headers, answers, regions, scripts })` returns `{ html, answers }`. Markup
with `<html>` at its top is rendered as the server platform answers a page (`server.rs`'s
`document`):

1. `<!doctype html>` first, unless the markup has one;
2. the `<Title>`'s `<title data-rocx>` and the `<Meta>`/`<Link>`/`<Style>` elements in `<head>`
   (below);
3. just before `</body>`: the flash the page read (if it did), the answers script, the plugins'
   scripts (`scripts`, by URL) and the bootstrap, with the build's id (`data-build`).

Any other markup is an app's range, `<!--app-->…<!--/app-->`, for `hydrate(container)`.
`mount(container)` builds an app from nothing (the tests' profile app).

### Hydrating

Hydrating is a **claim**. engine.js reads the answers and the flash and takes their scripts out;
the engine renders the app as if anew, its reads answered from them, and its first batch of ops
isn't applied (but for the templates it sends). engine.js then reads the engine's whole document
(`rocx_describe`: every element with its attributes in the markup's order, texts, the comments'
labels) and walks it beside the server's DOM (a `Cursor`), claiming each node for the engine's id:
an element by its tag, its attributes set where they differ; a live text hole's text set; static
text taken by its start, the text the HTML parser joined to it split off; the engine's own empty
comments, which the server never writes, made and put in. Nothing is asked again or made again.
With `{ strict: true }` (the tests'), hydrating that asks the server for anything the page didn't
carry throws.

**A whole document** (`hydrateDocument(document)`): the root's markup is walked beside
`document.childNodes`. There is no `<!--app-->` range.

- The doctype takes the DocumentType node, and `<html>` takes `documentElement`. Where the markup
  doesn't take the DocumentType (the host writes a doctype when the markup begins without one, or
  with a hole's comment, as an `<Errored>` around the document does), it is passed over.
- The walk passes over the host's elements, marked `data-rocx` (the bootstrap, the dev reload
  script). It also passes over the whitespace the HTML parser drops before `<html>` and `<head>`
  or moves into `<body>` from after `</body>`, and over the empty `<head>` it makes for a document
  that has none.
- It passes over an element it doesn't expect straight in `<html>`, `<head>` or `<body>`, where a
  browser extension puts its own (a password manager's popup, a grammar checker's, a dark theme's
  style) before the page hydrates (D-112). The element stays where it is.
- A page that doesn't match otherwise (the parser repaired the markup; an extension's node inside
  the app's own elements) gets a warning, and `<body>`'s children are made again from the engine's
  document. What isn't the app's stays: the host's elements, the elements hydrating passed over,
  and any element after the host's last (the bootstrap, the last the server writes). `<head>` is
  left alone, since rendering it again would run its scripts again and flash its styles; its
  computations are bound to it if it matches, or to an unseen copy if not.
- A mismatch says what it found and where: `expected <circle>, found <rect> in body > svg.dot`.
  The warning gives the console the node itself, to inspect, and the document gets a
  `rocx:mismatch` event (`detail: { message, node }`) for an app's error reporting
  (packages/posthog's page script sends it).
- With `{ strict: true }` a mismatch throws instead, and nothing is passed over. `start.js` passes it
  when the page set `window.rocxStrict = true` before it ran (the tests do), or when the browser's
  `localStorage` has `rocx:strict` set to `"1"`: `localStorage.setItem("rocx:strict", "1")` in
  the console, then a reload, to look into a page in one's own browser.

**RCDATA.** Inside `<title>` and `<textarea>` the HTML parser reads everything as text, comments
too. So the server writes their holes without comments. Hydrating keeps the engine's nodes for the
element (its own empty comments among them) in a fragment of their own, gives the element their
text alone (again after each batch), and checks the server's text against it.

### `<NoHydration>`

`<NoHydration>` (Solid's name; `Html.no_hydration`) is markup only the server renders: prose,
listings, anything that never changes in the browser. One whose markup read an endpoint as the
server rendered it opens with `<!--nohydration:read-->` (D-120): after a form's result, engine.js
takes such regions again from the page's document (`refreshRegionsFromServer`), as no read of the
browser's runs them; a page whose regions read nothing asks for nothing.

- **On the server**, what is inside renders as anywhere else, every hole run once, but as static
  markup between `<!--nohydration-->` and `<!--/nohydration-->`, with no comments of its own
  inside. (One region inside another is just part of it.) An endpoint read inside isn't noted in
  the answers, since the browser never reads it.
- **In the browser's copy** of a `.rocx` file (`rocx generate`), it has no children. An
  import only those children used is dropped, as is one only a route file's `middleware` used:
  none of it is in the wasm. A name only they used is rewritten where it is bound (a record
  pattern's field as `params: _`, a parameter or a local as `_lang`), so the browser's build has
  no warning of it (D-044). What is left is a placeholder.
- **Hydrating** claims the region's opening comment for the engine's empty range
  (`nohydration`), and never builds, claims or patches the server's nodes between the markers. A `<body>` rendered again after a mismatch keeps the server's regions, in order.
  One the browser builds where the server rendered none (an `if` switching to a part that has one)
  is empty, with a warning.
- **What may go inside:** anything the server can render. Elements, text, holes (computed ones run
  once), pure and `view!` components (run once, never hydrated, as Solid's), parts, rows,
  `<Loading>`, `<Errored>` and endpoint reads all render once. Nothing inside runs in the
  browser, so rocx refuses a handler (`on:…`), a `key` or a transition written inside, at its
  line. The server refuses to render a handler a component put there: a 500 naming the element,
  rather than a dead button. A `<Title>` inside sets the page's title on the server only.
- **`renderToString({ answers, regions })`** renders the browser's build against a page the server
  rendered, for the byte-for-byte check. `answers` are the page's answers script: each read is
  answered from it and recorded as the page has it (one the server didn't make fails, 599).
  `regions` are what the page has inside each `<NoHydration>`, in order
  (`Engine.regionsOf(html)`), written as they are there. Outside the regions the output matches
  byte for byte. Without `regions`, a placeholder renders empty.
- **Static exports and navigation.** The static export (GitHub Pages) GETs each page from the
  native server, regions and all. A navigation in place has no copy of a region in the wasm
  either: it fetches the page's document and takes its regions from there (engine.js's
  `refreshRegions`). A phone, which never has the server's nodes, fills its empty ranges from the
  page's document too (`nav.rs`'s `fill_regions`), so a layout's stylesheet link in one reaches it.

### The document's title: `<Title>`

`<Title>` (`Title.view!`, `import pf.Title`) works as @solidjs/meta's does: the last `<Title>`
rendered that is still there is the title, wherever it is.

- It is `Html.document_title(children)`: a text hole of its own that renders nothing
  (`<!--x--><!--/x-->`). Its run computes the children's text (their holes run, so it tracks what
  they read) and tells the engine (`Host.title!`).
- The engine keeps each `<Title>`'s text by its hole's computation, in the order
  of their first runs (a page's after its layouts'; one shown again by an `if`'s part is new, so
  last). Each is taken back with that computation's cleanups.
- After a flush in which one changed, engine.js puts the latest's text in a `<title data-rocx>`
  first in `<head>` (made if the server didn't), which `document.title` reads. With none left, that element
  goes and the root layout's own `<title>` stands.
- Rendering as a server would, the last title told is the page's: `titled` in
  `engine/src/server.rs` puts `<title data-rocx>…</title>` before the `<head>`'s first `<title>`,
  or before `</head>`.

Why a separate element rather than the layout's own `<title>`: writing the page's title into it
would make the layout's `<head>` differ from what the layout renders, and strict hydration would
refuse it. An element the host owns (`data-rocx`, which hydration passes over, as it does the
bootstrap) keeps the layout's markup exactly as rendered, needs no context or provider, and leaves
the layout's `<title>` as the fallback, holes and all. The cost: with a `<Title>`, a page's
`<head>` has two `<title>`s; the first is the one browsers and crawlers use.

### The head's other elements: `<Meta>`, `<Link>`, `<Style>` (D-054)

These are @solidjs/meta's, written as rocx's own tags, as `<Document>` is (no import; a module of
that name is a component instead). They are written as a `<meta>`, `<link>` or `<style>` would
be, holes and all; `<Style>`'s CSS is static, as written.

- Each is `Html.document_head(element)`: a hole that renders nothing where it is. Its run computes
  the element's attributes and tells the engine its markup, with `data-rocx` on it, and its key
  (`Host.head!`). A `<Meta>`'s key is its `name` (or `property`), `http-equiv`, `charset` or
  `itemprop`, with its `media`. `<Link>` and `<Style>` have none.
- They go in `<head>` in the order of their first runs (a layout's before its page's). A later one
  with an earlier one's key takes its place (a page's description over its layout's), while their
  holes are there.
- Rendering as a server would, they go before `</head>`, after the title (`headed` in
  `engine/src/server.rs`).
- In the browser, after a flush in which one changed, engine.js makes the head's `[data-rocx]`
  elements (except `<title>`) match: one equal to what is there is kept (`isEqualNode`; hydrating, the
  server's, so a stylesheet isn't loaded again), one that differs is replaced, an extra one is
  added at the end, a missing one is removed.
- The plugins' scripts go before `</body>`, so nothing else of the host's is in `<head>`. A
  `<meta>` written in the layout's own `<head>` isn't one of these: give a default with a
  `<Meta>` in the layout, and a page's takes its place.

## Navigation in place (D-040)

A click on a link to another page of the app renders that page without a load: the page's
document is fetched, as the server answers it, and the page is rendered from the answers and
regions in it. The engine decides (`engine/src/nav.rs`: which link, asking to leave, the query in
place, the commit, what a navigation keeps), and engine.js does the browser's half (the fetch and
its cache, `<head>`, the regions, history, scroll, focus, View Transitions, prefetch). A phone
navigates with the same `nav.rs` (D-138). `spike/client-nav/DESIGN.md` has the design and its
phases (§ numbers below are its sections).

### Setting up

`Generated/Root` calls `Router.app!` first, with the build's id, whether it is a dev build, and the
route table (JSON: each page's path and its levels' code, root layout first, a dev build's stories
among them; the error page's code; §18's ids, kept for wasm splitting later; and `posts`, the paths
of the endpoints that take a POST, for [forms](#forms-and-submissions), D-095). The build's id is also on every page's bootstrap, as
`data-build`.

As it hydrates the document, the runtime:

- notes where the page is (`committed`). `Router.location!` reads it as a source, so what read it
  runs again when a navigation commits another location;
- gives the history entry a key and an index (`{ rocx: { key, index } }` in its state);
- takes over scrolling (`scrollRestoration` manual, each entry's scroll kept in `sessionStorage`, a
  reload's put back);
- listens on the document for clicks, `pointerover`/`pointerout`, keyboard focus, `touchstart` and
  `submit`, and on the window for `popstate` and `pagehide`.

### Which clicks navigate in place

A click navigates in place (engine.js's `clicked` and `linkOf`, then `nav::link`) when all of
these hold:

- the main button, with no modifier key, and nothing prevented it;
- on an `<a>` (an SVG one too) with an `href` and no `download`;
- no `rel` containing `external`, and no `target` other than `_self`;
- to this origin, under the base, at a path the route table has a page for (`nav::is_ours`);
- not just to another hash on this page.

`<html data-rocx-navigation="off">` turns it off. `"explicit"` limits it to links with
`data-rocx-link`. `data-rocx-reload` on a link, a form, a form's button or an element around them
leaves that one to the browser (D-124, SvelteKit's `data-sveltekit-reload`; `"off"` takes it back
for what is inside). A GET form to one of the app's pages is a navigation to its URL with its
fields as the query, by a link's rules.

### Links say where the page is (D-086)

There is no `<A>`: every `<a>` whose `href` is one of the app's own paths (`/…`, not `//…`), and
whose markup writes no `aria-current` of its own, is marked (`nav::link_mark`):

- `aria-current="page"` where the page is: its path, and its query too if the link has one;
- `aria-current="true"` at a path the page is under (`/lists` while at `/lists/7`; never `/`);
- nothing otherwise. A relative `href` or another origin's is never marked.

The server writes the mark last on the element (`current` in `engine/src/server.rs`). The engine
marks a link it makes (`element`, a template's copy) or claims, again when its `href` changes, and
every link it keeps when a navigation in place commits a location (`nav::mark_links`). Styling is CSS: `a[aria-current="page"]` for a link to the page alone,
`a[aria-current]` for one above it too.

### What a navigation does

`navigate(url, { replace, scroll, pop })` is what a click, a handler's `navigate!` (queued with its
writes) and a submission's redirect (unless the visitor navigated since it was sent) call:

1. **Ask to leave** (`may_leave`), unless forced: the `use_before_leave!` listeners (below).
2. **The query in place.** A navigation to the page's own path with another query is made in place
   (`in_place`) when no level read the location once and no `<Errored>` on the page shows its
   fallback. (Otherwise those would be made anew from the page's document, so it is fetched.) No
   document is fetched: the address is pushed (or replaced; back and forward leave it), the
   location is committed, and what read it runs again in one flush. A read whose URL changed asks
   its endpoint, showing its last value meanwhile. The scroll goes as told; the focus stays.
3. **Fetch.** `is_routing!` turns true. engine.js's `pageFor(url)` fetches the document
   (`accept: text/html`, `x-rocx-navigate: 1`; one wasm holds every page's code). The last 8 pages
   are cached, and one fetched under 10 s ago is used again (`Engine.CACHE`, `Engine.FRESH`). A submission's result, or its redirect, empties the cache. A newer
   navigation aborts this one's fetch if it was its own and for another page.
4. **Check.** A redirect's address is where the navigation ends (one that only adds a trailing
   slash is the link's). The runtime loads the URL the ordinary way instead (`location.assign`, or
   `reload` for back and forward) when the answer isn't HTML, has no bootstrap or another build's
   (`app_document`), or the fetch failed (offline, a redirect to another site).
5. **Commit** (`nav.rs`'s `commit`): the document's answers and flash seeded; the address pushed
   (or replaced, or, for back and forward, left); the location committed and the root run again,
   in one flush. The document is rendered anew:
   - `<head>` is reconciled with the document's (engine.js's `reconcileHead`): a node equal to one there is
     kept in place, others are imported, a script is made inert, a stylesheet that goes is removed
     once the new ones have loaded, and the host's elements are left alone;
   - `<body>` is made anew, with the document's regions;
   - `<html>`'s and `<body>`'s attributes the app writes are set to the document's. One a page
     script set (site.js's `data-hydrated`) stays.

   Nothing is asked of the server meanwhile (strictly, asking throws), and the effects' applies
   wait.
6. **After the flush**: the page's `<NoHydration>` regions are matched one for one with the
   document's (engine.js's `refreshRegions`). One that differs gets the document's content (a
   script inert), so a kept level's region follows the page and a new level's (made empty) is
   filled. The finished submissions of endpoints no component on the page asks for are forgotten.
7. **Settle.** The scroll (the top, the hash's element, or the entry's kept scroll); the focus (an
   `autofocus` element, the hash's target, or the start of `<body>`, given a `tabindex` it later
   gives back); a live region of the host's announces the title; `rocx:navigated` is dispatched
   (`{ url, ms }`; `rocx:navigate` was dispatched as it started); then the effects run.

**View Transitions.** With `<html data-rocx-transitions>`, where `document.startViewTransition`
exists and reduced motion isn't asked for (engine.js's `transitionsWanted`), the commit, the
regions and the scroll run in the transition's update; the focus, the announcement and `rocx:navigated` come
once it is done.

### Kept levels (phase 2)

`Generated/Root` renders the root layout (the root computation: the document) around the levels
below it. Each layout and the page is a **level**: a keyed part (`Html.switched`, the
`{"t":"show"}` node), keyed by its file and its own params, on a memo of the location. A
navigation makes anew the levels whose key changed and keeps the rest. The root runs again only
when the root layout read the location once, or the same page is navigated to again
(`remake_root`), but not when a submission's answer brings the page it is on back (D-119): that page
is kept, where it is, its focus too.

What a navigation keeps follows the server's data, asking no one (`refresh_kept`, D-119): the
document a navigation fetches carries an answer for every read its layouts made as the server
rendered them, so each kept computation whose reads it answered, one of them now differently, runs
again, reading them from those answers, and what reads the flash runs again when the document
brings another. A kept header that counts what is waiting so shows the count of the page the
navigation is to. After a submission's redirect, a kept computation whose reads the document didn't
all carry reads them from the server (D-117).

A read of the location that won't follow it (`read_once`: in a component's body, or in a part made
once; not inside `untrack!`) notes the level it is in, or the root. A navigation makes a noted
level anew as if its key had changed. A dev build says which in the console, and
the observer hears `remade`. A boundary showing its fallback before the navigation is tried again
once the levels are there, with the document's answers.

### Prefetch (phase 3)

What a page needs is one cache entry with one age (engine.js's `pageFor`, §18: its document, and
its levels' code once wasm splitting fills it), so a navigation and a prefetch share it.
`prefetch(url)` asks with `x-rocx-navigate: preload` (`nav::document_request`) and a low priority,
quietly: one that fails, or is of another build, is dropped. A link (by `linkOf`, the click's own
rules) is prefetched when:

- the pointer rests on it for `Engine.REST` ms (65; `hovered`);
- the keyboard focuses it (`:focus-visible`; a click focuses its link too);
- it is touched;
- it comes into sight, where `data-rocx-preload="viewport"` is on it or above it (`watchSight`: an
  `IntersectionObserver`, plus a `MutationObserver` for links added later, only while the page has
  such a link).

The nearest `data-rocx-preload` decides; `off` means never.

### Leaving: `use_before_leave!`

`use_before_leave!` is Solid Router's `useBeforeLeave`.

- `Host.before_leave!` makes the listener a computation of kind `leave`, owned by what is running
  (a component's run: it is disposed with it, and forgotten). Its box is kept by id.
- A navigation asks first (`may_leave`) unless it is forced (a retry's) or already asked (back and
  forward's). Each listener runs in the order they came, as a handler with
  `again: false`: one that waits for the server isn't run again, and the navigation is decided at
  once (a dev build warns). Its event is the leave, as lines: its id, `to` as
  `Router.location!` writes it, the path and query it leaves, `replace`, `scroll`, `delta`, and
  whether one before stopped it.
- `Leave.prevent!` (`nav::prevent(id)`) stops the leave being asked.
- The leaves asked lately are kept (16, `LEAVES` in `nav.rs`, by id) for `Leave.retry!`
  (`nav::retry(id, force)`), a write applied when its handler is done, after the navigation it
  stopped has been decided: a navigation to its URL with its options and `force`.

**Back and forward.** Each history entry's state is `{ rocx: { key, index } }`, the index one more
for each entry pushed (and for the browser's own entry for a hash). So `nav::popped` knows how far
it went (`delta`). The address has changed already, so a leave stopped there has the browser go back
the other way (`history.go(-delta)`; the `popstate` that makes, `restoring`, is passed over), as
Solid Router does; the page never changed. Its retry goes `history.go(delta)` again with the
listeners passed over (`forcing`) while the page is on the entry it was left from, and otherwise
navigates to its URL. An entry the engine didn't index isn't asked about.

**A load** (leaving the site, a reload, closing the tab) can't be held. So each listener is asked
about a leave to nowhere (`nav::would_stop`): run as a handler, its event's id 0 and `to` `""`,
its writes let go of. engine.js listens for `beforeunload` only while some listener would stop a
load (asked after each batch), asks again as the event comes (`rocx_would_stop`), and cancels it,
so the browser asks in its own words (`guardUnload`). (A page with such a listener may be kept out
of the back-forward cache.) A load the engine starts after the listeners let a navigation go isn't
asked again for a second.

**Under a base**, the URLs engine.js writes into the page (an `href`, `src` or `action` the engine
builds or patches) get the base, as the static export gives the server's.

## Events and the DOM

### Event handlers and keys

- `on:click` runs a handler. `.value` and `.checked` give it what the event says.
- A key's name (`on:keydown.ArrowUp`) runs it for that key only, with no modifier key held, and
  prevents the key's default. So does a combination (`on:keydown.Shift+Enter`, `Mod+K`,
  `Ctrl+Alt+Delete`), with exactly those modifier keys held, so Shift+Enter isn't Enter
  (the engine's dispatch, `engine/src/engine.rs`). `Mod` is ⌘ on macOS and iOS, Ctrl elsewhere. A letter or digit matches in either
  case, and by its place on the keyboard (`event.code`) when the layout types something else there
  (Alt+K on macOS types ˚). Nothing matches while an input method is composing.
- `.keys` (`Html.on_keys`) gives the handler an `Html.Keys` record: `key`, `shift`, `ctrl`, `alt`,
  `meta`, `mod`.
- `.prevent` prevents the default first (a link's click taken over).
- `on:frame.ms` runs every animation frame while its element is on the page, given the
  milliseconds since the last (at most 100).
- `on:viewport` (`Html.on_viewport`) gives an `Html.Viewport` (`top`, `left`: how far it is
  scrolled; `width`, `height`: what shows inside its borders; whole pixels): once the element is on
  the page, then each time it scrolls or changes size, at most once an animation frame and only
  when one of the four changed (a scroll listener and a `ResizeObserver`, taken off with the
  owner's cleanups). The server measures nothing, so render a first view both agree on, and let
  the measure replace it.
- `on:pointermove.point` (`Html.on_point`) gives an `Html.Point`: shares of the element's box (`x`,
  `y`, 0 to 1, to thousandths). A move (`pointermove`, `mousemove`, `touchmove`) runs it at most
  once an animation frame, with the latest place. On `<Document>` and `<Window>`, shares of the
  viewport.
- `on:visibilitychange.visible` (`Html.on_visible`) gives whether the page shows
  (`document.visibilityState` isn't `hidden`).

### `<Document>` and `<Window>`

`<Document on:keydown.Mod+K={open!} />` puts handlers on the whole document; `<Window on:resize={…}
/>` on the window. They are written as an element's are, any but `on:frame.ms`. rocx writes
`Html.on_document([…])` (`{"t":"listen","to":"document"}`), unless the file has a module of that
name, which is then a component. It renders nothing, on the server or in the browser, and
hydrating takes no node for it. The engine takes its handlers where it is built or claimed, with an
element's handler code, and lets go of them with its owner's cleanups; engine.js listens on the
document or the window for the names the engine says it handles (when it runs again, or goes: an `if` hiding it), as solid-primitives'
`makeEventListener` does. Svelte's `<svelte:document>` and `<svelte:window>` are the same idea.

### The page's own functions: `Browser.call!`

`Browser.call!(name, arg)` calls a JavaScript function the page gave engine.js:
`Engine.load(source, { effects: { vibrate(arg) {…} } })`, or `window.rocxEffects` for a page that
`start.js` wakes up (`Platform::call`; a phone answers by name too: AGENTS.md, "Ecosystem packages
on every target").

- The call is queued with the handler's writes, so a handler that waits for the server and runs
  again calls once.
- It is made once the flush after the handler has patched the page, with the argument parsed from
  JSON and `{ under }` (`under(url)`: a URL that begins with `/`, put under the site's base).
- An effect's apply is a handler too: what it calls runs at the end of the flush it is part of,
  once the page shows what it wrote.
- A function that isn't there, or throws, is reported on the console. A call while computing (an
  effect's `compute` among it) fails.
- A plugin's script (D-050: every page the server renders loads it before `start.js`) registers
  its functions on `window.rocxEffects`, named `<plugin>.<effect>` (`audio.play`).
- Names beginning with `rocx:` are rocx's own. `rocx:focus` (`Browser.focus!(id)`) moves the
  keyboard's focus to the element with that id, once the page shows what the handler wrote; from
  an effect's apply, `on_settled!(|| Browser.focus!(…))` focuses a field as its part shows.

### A question for the page: `Browser.ask!` (D-159)

`Browser.ask!(name, arg)` asks the page's function `name` at once and reads what it returns as
JSON, typed: `Err(Unanswered)` when nothing answers, `Err(BadAnswer(why))` for an answer of another
type. It is the one call that answers where Roc asks (`Platform::ask`, outside the engine's
borrow, as the clock is read).

- The page gives the function as `Engine.load(source, { asks: { "local.get"(arg) {…} } })` or on
  `window.rocxAsks`; a plugin's script registers its own there (packages/local's `local.get` and
  `local.set`). It is given the argument parsed and `{ under }`, as an effect is, and what it
  returns is written back as JSON (`js_ask`, the answer in the result buffer). A function that
  returns nothing (`undefined`) is unanswered.
- Anywhere: a handler, an effect's apply, a component's body, a memo. Nothing tracks it.
- A name nothing answers is said once on the console (with the plugin whose script would answer
  it); a function that throws is said, and unanswered.
- The server's render has no page: everything is unanswered there. So reading what the device
  keeps while the page hydrates would make the browser's first render differ from the server's
  (a `Mismatch` where a branch or a row differs). Ask after it, in an effect's apply
  (`on_settled!`), as packages/local does.
- On a phone the shell answers by the same names (AGENTS.md, "Ecosystem packages on every target").
- Names beginning with `rocx:` are rocx's own questions, answered by engine.js (`builtinAsks`) and on
  a phone by rocx-native, never by a page's script. `rocx:languages` is `Browser.languages!` (D-164):
  the person's languages, most wanted first, as BCP 47 tags (`navigator.languages`; a phone's
  system's), for an app with no server to pick its language by, as a server reads
  `Accept-Language`. None in the server's render; ask in `on_settled!`. examples/rack does.

### Drag and drop (D-029)

Drag and drop are events too (engine.js's `dragAndDrop`; the engine says which elements take
which drag events, `rocx_listens`):

- An element with a drop handler is a drop target. Its dragenter's and dragover's default is
  prevented, its `dropEffect` is a move (unless the drag allows only a copy or a link), and its
  drop's default is prevented (a dropped link or file doesn't open). `on:drop.value` is the dropped
  text (`text/plain`).
- An element's dragenter and dragleave handlers run when a drag comes over it from outside and
  leaves it for outside, as mouseenter and mouseleave do (engine.js counts the browser's enters
  and leaves). Dragleave's also runs when a drop or the drag's end (one page listener) leaves it.
- An element with a dragstart handler puts data on its drag (`application/x-rocx`), which Firefox
  needs to start one.
- What is dragged is the app's business: a signal its handlers set. A source removed by the drop
  (its row moved elsewhere) gets no dragend handler run, since its box went with its row. Clear
  what dragstart set in the drop handler too.

### Drags by touch and pen (D-055)

Many browsers start no drag from a touch, so engine.js makes one (`pointerDown`,
`pointerDragStart`; `POINTER_DRAG` holds the numbers):

- A pointer that isn't a mouse, pressed on an element that starts drags (a dragstart handler,
  `drag:data` or `drag:image`; and `draggable`, as the browser asks), held still a quarter second
  (it may move 8 px; a swipe scrolls and a tap clicks), starts a drag.
- The drag is made of the browser's own events, so D-029's drop targets and the app's handlers
  take it as one: dragstart on the element (which may call it off), then each animation frame
  drag, dragenter on what `elementFromPoint` finds under the finger (and dragleave on the one it
  left), dragover; on the lift, drop where a dragover's default was prevented (else dragleave), and
  dragend.
- They are `DragEvent`s carrying one `DataTransfer` (its `effectAllowed` and `dropEffect`
  engine.js's, since Chromium's made-up one ignores both; one of engine.js's own where the browser
  can't make one), bubbling and untrusted.
- A copy of the element (or of `drag:image`'s) follows the finger in the top layer, held where the
  element was taken. Near the edge of a box that scrolls, or of the page, it scrolls, faster
  nearer the edge.
- While it is held and drags, the element has no long-press callout and selects no text. While it
  drags, the touch scrolls nothing (a non-passive `touchmove` on the element, there before the
  touch starts), the browser's own drag is called off if a long press started one, and the lift's
  click doesn't come.

A mouse keeps the browser's own drag, which carries data and files to other windows.

### What a drag carries and shows (D-055)

- `drag:data={[(type, value), …]}` (`Html.drag_data`, or computed) is put on the drag as dragstart
  ends, each by its type. A drag with none still carries `application/x-rocx`.
- `drag:image={id}` (`Html.drag_image`) is what the drag shows: a copy of the element with that id
  (hidden or not, its ids taken off, `data-rocx-drag-image` on it for the app's CSS), put just
  after it so what styles it there styles the copy, held at the point the element was taken. The
  browser's drag uses `setDragImage`; engine.js's puts it under the finger.
- `on:drop.data` (`Html.on_data`) gives every piece a drop or a paste carries except its files
  (`Html.DragItem`: `type`, `value`).
- `on:drop.files`, `on:paste.files` and a file input's `on:change.files` (`Html.on_files`) give its
  files (`Html.File`: `name`, `type`, `size`, `url`). Each is read by a `blob:` URL engine.js
  keeps (an action posting that URL sends it as the file: D-054): the newest 256, not let go of
  with the element's owner as runtime.js did ([Not yet](#not-yet)).

### Transitions

`transition`, `transition:in` and `transition:out` take a `Transition` (`Transition.roc`).

- A new row, or a new part of an `if` or `match`, plays its own elements' transitions in once the
  flush that made it is on the page. Nothing plays the first time a list or a part settles: those
  come with the page.
- A row whose key is gone, or a part switched away, stays where it was, inert and `aria-hidden`,
  its computations disposed at once, while its elements' transitions out play
  (`element.animate`, backwards, holding the hidden style). Then it is removed.
- Rows being put in order pass over the rows leaving. Rows inside a part that is leaving stay until
  it goes.
- With `prefers-reduced-motion: reduce`, nothing plays.

### Moves: `transition:move` (D-031)

An element with a move transition glides to its new place (FLIP):

- It is measured (`getBoundingClientRect`) before a flush first changes the page's structure (a
  row comes, goes or moves, a part switches, a hole's markup is made anew: the engine says which,
  by element and by key), and after it (engine.js's `glide`). One that moved plays the difference back with `translate`, at the transition's
  pace. One whose size changed also scales (`glideFrames`) from its old size about its own
  `transform-origin`, so it starts exactly in its old box. What is inside is scaled with it: a
  card gliding into a narrower column has its text squeezed for the glide, rather than laid out
  again each frame.
- An element with a key (`["k",…]`, or `["ko",…]` computed) that appears in the flush as one with
  the same key went (taken away, or on its way out) is that one, moved. It glides from the other's
  box, its transition in doesn't play, and the other, if leaving, goes at once.
- An element inside another that glides moves with it. A glide playing is stopped, and the next
  starts from where the element is seen.
- **Lifting.** One that glides out of a box that scrolls or clips (`overflow` other than `visible`,
  `contain: paint`) into another (a card into another column's scrolling list), where the clipping
  would hide where it was, is lifted for its glide: fixed where it lands, above the page,
  a hidden stand-in of its size keeping its place. It stays where it is in the document, so its
  styles and handlers are its own, and is put back, its style as it was, when the glide ends or
  another starts. It is clipped as the boxes it leaves and lands in clip it (`clip-path`, from
  what showed of it where it was to what will show where it lands), so one whose new place is
  scrolled out of sight slides under its box's edge.
- Inside a box that makes fixed elements its own (a `transform`, a `filter`, `contain`, a
  container's box: `holdsFixed`), it is lifted into the top layer instead (a manual popover, its
  own look kept over the popover's), which no box holds or clips. Where the browser has no
  popovers, it is placed where it is seen to be, inside that box.
- A glide within one box, or one whose old place the box shows, isn't lifted. What lifting costs
  is a walk up from the element, each box's style read once a flush.

Hydrating and mounting measure nothing. With `prefers-reduced-motion: reduce`, nothing glides.
The server writes nothing for moves.

### Watching the runtime: `runtime.observer`

Set `runtime.observer` (the page side, `Engine`) to an object with any of these methods, and
engine.js calls them as the engine works (`notify`; a markup hole made anew comes as op 16, REMADE,
which only the observer reads). The docs' inspectors and the showcase's frame meter use it. Hydrating isn't a
patch.

| Kind | When |
| --- | --- |
| `seeded` | a read answered from the page's answers, not asked of the server |
| `fetch`, `fetched` | a request went out, and its answer came |
| `listen`, `heard`, `unlisten` | an event stream |
| `patch`, `row`, `show` | a node patched; a row made, moved or dropped; a part switched |
| `frame`, `effect`, `apply` | an element's `on:frame` handler ran; a call of the page's own function; an effect's apply |
| `submit`, `submitted`, `revalidate` | a submission sent and answered; a result reading the page's reads again |
| `glide` | an element moving |
| `subscribe`, `unsubscribe`, `connect`, `hello`, `replaced`, `dropped` | the channel hub |
| `navigate`, `navigated`, `transition`, `leave`, `remade` | navigation in place |
| `warn` | a dev build's read-made-once warning |

## Phones (`native/`)

The same platform runs on a phone (an experiment: `rocx dev --android`, and iOS on the simulator).
`main.roc` builds the app as an `arm64musl` archive (Android: Roc has no Android target, and its
static Linux objects link as Android's) or an `arm64mac` one (the Mac runner, and iOS's simulator
with its objects relabelled), and `native/` links it with the engine:

- `engine/` (rocx-engine): the same hosted functions and engine as in the browser (D-158). A phone
  records no ops: it reads the engine's document itself.
- `native/core` (rocx-native): what a phone has beside the engine. After each flush it projects the
  engine's document onto native views (CSS, Taffy's layout, motion, SVG) and sends what changed as
  one batch of view ops (`native.rs`); and it is the engine's `Platform` on a phone (`Phone`:
  requests over its own HTTP client with a cookie jar, streams, timers, each on a thread of its own).
- `native/android`: Android's shell. Kotlin applies each batch of view ops to Android views in one
  JNI call, and sends the views' events back. `native/android-dev` is the dev client, which loads
  the app's library at run time (`rocx dev --android`).
- `native/ios`: iOS's shell, in Rust and objc2: the same view ops applied to UIKit views, text by
  CoreText, frames by the display link (`native/ios/build.sh`, `run.sh`; the simulator only).
- `native/mac`: runs an app as a phone would, on the Mac, with a recording renderer in place of
  the phone's views, printing the screen after each step. The conformance suite drives it.

A phone mounts from nothing (it has no server nodes to claim), fills each `<NoHydration>` from the
page's document (`nav.rs`'s `fill_regions`), and covers part of CSS (`spike/native-apps/README.md`'s
"Gaps and next steps"). After a navigation it focuses nothing (the browser focuses `<body>`'s
start): focusing a container would make Android's ScrollView follow it. A hosted function is the
engine's on every target (AGENTS.md, "Targets").

## Tests

Both suites need the toolchain (`just setup`) and the browsers: each test runs in Chromium and in
Gecko (Zen or Firefox), in a suite of its own for each (`browser.mjs`'s `eachEngine`; `CHROME` and
`GECKO` name them, `ROCX_ENGINES=chromium` or `gecko` runs one). Navigation's two run side by side;
the platform's one after the other, as its scripted server is the file's. Without a browser its
tests skip, said once on the console; in CI (`CI` set), or with `ROCX_BROWSERS=required`, they
fail instead (`browser.mjs`'s `browsersRequired`). Before the tests run, `platform.test.mjs` builds
what it needs: the test app through rocx, the browser's copy of it, a dev build of one component,
the host, and each app's wasm, on the tests' copy of the platform whose host has the `render`
feature ([Rendering as a server would](#rendering-as-a-server-would)), so the same wasm renders a
page in Node as the server does and runs it in each browser.

The engine's own tests are Rust: `cargo test --features dynamic` and `cargo test --features
server` in `engine/` (the writer, labels, the markup's order, take and put, which forms the engine
sends), which `just test-engine` runs with rocx-native's. A few of the suites' checks read the engine's accounting rather than the DOM (an observer
op for a markup hole made anew, templates refused, the counts in `runtime.stats`), where they read
runtime.js's before D-158. `just conformance` runs web/test's pages on the browser's engine (in
Chromium and in Gecko) and on the phone's, step by step, against documents recorded from runtime.js before D-158 (README.md,
"Tests"); CI runs it.

### `test/platform.test.mjs`

The test app (`test/app`, in rocx) is built several ways: the profile from the dev backend and
optimized (`--opt=size`), mounted from nothing (`main.roc`); the others as each test needs. Each
`*_app.roc` is an app whose root is one of the `.rocx` files. Most tests render a page as the server would (from the answers a
scripted server gave), hydrate it strictly in a browser, then click and type. What they cover, by
area:

- **Loading and failures** (`Profile.rocx`: five answers, one spinner, regions that fail on their
  own, a rename that waits for the server): what shows while answers come, what a click patches,
  failures and retries. `Upstream.rocx`: an `<Errored>`'s retry reads again the failed read a memo
  it shows reads.
- **Control flow and rows.** `Picks.rocx` (a `.map` by key and by position, an `if` and a
  `match`), rendered on the server and hydrated, the server's rows kept. `Nested.rocx`: a `.map`
  in a row and in a `match` arm. `Control.rocx` (D-070): an `if` with an `else`, a `match` on a
  `Try` and one on a mode's kind, and a one-row `.map` keyed by the value, each part with a counter
  of its own, rendered from four queries. An equal value keeps every part; a renamed card keeps the
  `if`'s and the `match`'s parts (the arm's name following) and makes the keyed row anew; a
  `match` changes part when another arm holds. `Rows.rocx` (D-071): a thousand rows; one changed
  item runs one row's holes (3 runs), every item changed runs every row's (2,001), with patches and
  allocations counted; a selector (D-083) runs only the rows a pick leaves and comes to; rows made
  once the page is up come from one skeleton, the same nodes `element` makes (D-084).
- **Names markup can't have** (`names_app.roc`, D-079): a tag that isn't a plain name, an inline
  handler, an attribute name that would end the tag and a `<script>` of data are never written,
  rendered, hydrated or built, each said once on the console, and what is around them works.
- **`<Repeat>` and `on:viewport`** (`Scroller.rocx`): ten thousand rows in a box, those that show
  rendered on the server, hydrated, then scrolled and made taller, the rows still in range kept.
- **Props** (`Props.rocx`, D-039): value props given in a hole, outside one, in an `if` and in a
  row, read every way a component may (in its body, once; in a pure lambda, by its hole; in an
  effect and a handler, as they run), an accessor, and props passed on with `{...rest}` (D-052).
  The component is kept with its signals, and only what reads the prop is patched.
- **Static holes and untracked reads** (`Untracked.rocx`, D-052): `untrack!` in a hole, a memo and a
  body, `latest!`, a component given constants beside one given what changes, written without
  comments and taken as text, strictly, and never patched. A memo computed again to the same value
  telling no one, and the pure view given it kept (D-109). Built with `--dev` from a copy: the
  warning of a read in a body, once for two runs of its place.
- **Effects and timers.** `Effects.rocx`: an effect run after hydration and again after its
  cleanup (none on the server), a timer and a listen stopping with their component.
  `RenderEffects.rocx`: an effect, a render effect and an effect with an error handler, noting
  their applies. `Timers.rocx`: none started on the server; timers run as handlers, stop with
  their `clear!` and go with what started them; a handler reads the clock; a handler calls the
  page's own function once the page is patched, given `{ under }`, and one the page hasn't is
  reported.
- **Stores** (`Stores.rocx`, D-053): a filter, a count and a list of todos in one store, each part a
  hole of its own, a `.map` of the list, two writes in one handler, a handler reading it,
  `Store.of` over a memo, and a grid of four hundred selections of one store: which holes each
  write patches, how many selections it runs, and nothing left allocated. A signal's `update!`s
  (D-094): two in one handler adding two, a read after them the value before, a write then an
  update.
- **Server reads.** `Echo.rocx`: a GET read with what is typed, rendered from the server's answer,
  hydrated without asking again, and asked again as one types. `Reads.rocx`: a GET read with the
  page's query, hydrated strictly, read again when its events say so. `Pending.rocx`:
  `is_pending!` false on the first load, true while a refresh is on its way, false on the server.
- **Documents** (`Document.rocx`; inside an `<Errored>`, `Wrapped.rocx`): rendered in Node as the
  server platform answers a page and hydrated by `start.js`; a tampered document's `<body>`
  rendered again (strictly, a throw); the host's `data-rocx` elements passed over; an extension's
  elements in `<body>` and `<head>` passed over and kept, a mismatch inside an `<svg>` named, with
  `rocx:mismatch` (D-112); `start.js`
  under `/rocx/` asking for nothing outside it; a `<NoHydration>` the browser's wasm hasn't (its
  nodes kept, strictly and after `<body>` is rendered again; the browser's build rendered against
  the page's answers and regions, byte for byte). `RawText.rocx`: raw text and a doctype.
- **The docs' demos** (`Docs.rocx`: one document, its parts far apart, the picks and the tally
  sharing a store through a context). `Alone.rocx`: the tally with nothing to provide its store,
  whose context has no default, fails, and `<Errored>` says why.
- **Titles and the head.** `Titles.rocx`: the document's title kept to the last `<Title>` there,
  hydrated strictly, the server's `<title data-rocx>` first in `<head>`. `Actions.rocx` (D-054):
  `<Meta>`, `<Link>` and `<Style>` rendered before `</head>`, kept hydrating strictly, following
  their holes and gone with their part.
- **Forms, actions and optimistic values.** `Form.rocx`: a flash hydrated as the server rendered
  it, a form sent with `fetch` (pending, refused, answered, redirected). `Actions.rocx`: revalidate
  keys (a result reading again only the reads its answer names, or none; a handler's own
  `revalidate!`), a form's fields given in its URL, `retry!` of a refused submission,
  `create_optimistic!` (shown at once, held while its action is on its way, then the server's with
  no frame of the old; back at once when refused or with nothing sent; two `update!`s of it in one
  handler composing), a form with a file and an action given a file's URL, sent as multipart.
- **Channels** (`Channels.rocx`: two feeds on one org's news, a third on another's, against a
  scripted `/rocx/live`): one stream for three subscriptions (one refused), messages in order, a
  frame's sayings in one post, a late subscriber resynced without a reconnect, one reconnect for a
  change, waits that double after drops, a server with nothing left closed, an older server's
  stream, and a host with no server asked once.
- **Drags and glides.** `Planner.rocx`: a card dragged to another day (a real drag, CDP's
  `Input.dispatchDragEvent`), shown there before the slow endpoint answers and kept while the
  board is read again, never shown where it was; two on their way at once, the refused one back;
  a list with no drop handler taking no drop; a link's click taken over (`on:click.prevent`).
  `Glides.rocx`: glides (none with less motion asked for), one into a narrower box in a
  transformed one scaling from its old size, in the top layer, under its new box's edge.
  `Drags.rocx` (D-055): a drag by touch in Chromium and in Gecko (held, it starts; its image under
  the finger; the page still; a swipe starts none; a box scrolls under a finger at its edge), a
  tap's click, a mouse's drag carrying `drag:data` and showing `drag:image`, files dropped and
  read by their URLs, `.point` and `.visible`.
- **Transitions** (`Fades.rocx`): rows and a part with transitions, a computed one, a list inside
  the part; rows and parts that stay until their transitions are over, and none with less motion
  asked for.
- **Keys** (`Shortcuts.rocx`): a key's handler and a combination's, each preventing the default;
  `.keys`; `Browser.focus!` once the handler is done, or as a part shows; `<Document>` and
  `<Window>`.
- **Memory.** No allocation left behind after many runs that waited (refreshes, new pages, memos
  made again: `Upstream.rocx`), and after rendering the docs' demos again and again.

### `test/navigation.test.mjs` (D-040)

`test/nav` is an app of routes: a layout with links of every kind; home; A with a `<Title>`, a
timer, an effect and a channel; an item; a guarded page; and, for phase 2, a shop (a layout below
the root keyed by its own `cat`, a page per item reading the query), a layout that reads the
location in its body, and a page that renders `<Navigate>`; and notes, a page of forms whose
submissions nothing reads, to its own endpoint and an item's (D-095). Its server half renders each
document with `renderToString` (the engine's server mode, in the test build's wasm), and a
scripted server serves them (slowly, redirected, refused or crashed
when told to). In Chromium, strictly, the tests check:

- **A click renders the next page without a load** (a value on `window` survives): its document
  fetched once as a navigation and nothing else asked; its title, `<Title>`, head, regions and
  attributes the document's; the stylesheet kept (one that differs swapped, the new one in before
  the old one goes); the page announced; the focus at `<body>`'s start; the page the same as a load
  renders, byte for byte outside the host's elements.
- **Every opt-out is left to the browser:** modifier keys, `target`, `download`,
  `rel="external"`, another origin, a path no page has, a file, a place on this page, `off`,
  `explicit`.
- **Prefetch** on a rest of the pointer (not a pass), keyboard focus and touch; a click then asking
  nothing more; one older than 10 s fetched again; a submission's result emptying the cache; `off`
  on a link and on `<html>`; `viewport` once in sight.
- **View Transitions** only when asked for and the browser has them, never with less motion asked
  for.
- **Navigating from code:** `navigate!` from a handler that waits for the server, once;
  `navigate_with!`'s replace; `<Navigate>` replacing its entry; a GET form navigating in place.
- **History:** back and forward with the scroll restored and the document used again within 10 s
  and fetched after; a hash, `noscroll`, a reload's scroll.
- **`is_routing!`** while a slow document is on its way, and after one overtaken.
- **Falling back to a load:** a middleware's redirect landing with its address; a text 401, a
  crash, a refused fetch, another build and a redirect to another site each loaded.
- **`use_before_leave!`** on an editor page (a draft's listener and a strict guard of its own): a
  link and `navigate!` stopped, the page, its address and its history as they were, nothing
  fetched; each listener told where it goes and whether one before stopped it; a retry from the
  dialog forced past the second listener, or asking again; back stopped with the address put back
  (its index unchanged), retried back with force; forward from a page with none not asked; forward
  stopped and staying; a listener gone with its component and with its page; `beforeunload`
  listened for only while the draft is unsaved, a synthetic one cancelled then, a reload asking
  with the browser's dialog and staying, nothing told and no dialog from the asking ahead.
- **Lifecycles:** the old page's effects, timer and channel stopping, the new page's starting, no
  stream opened again for the same channels; 200 navigations leaving no allocation behind.
- **Under `/rocx/`:** all of the above, the URLs engine.js writes under the base.
- **Kept levels** (phase 2): a kept layout's signal, a field's text and its region survive a
  navigation within it, and a new `cat` makes it anew; a page with new params is made anew; the links'
  `aria-current` follows (D-086); the page with its layouts kept is the page a load renders,
  byte for byte.
- **The query in place:** `set!` merges, `""` takes a name out, `set_with!`'s replace, back between
  queries, and a plain link to a query, all in place, no document fetched and only the read whose
  URL changed asked again; the layout that read the location once made anew and named (`remade`),
  and a query change under it fetching the document.
- **Forms to the app's endpoints** (D-095, D-118): which form URLs the route table makes an
  endpoint's (a Rust test now: `which_forms_the_engine_sends` in `engine/src/engine.rs`); in a browser, forms nothing asks about posted as the browser would
  (`x-rocx-in-place`), answered as plain forms and followed in place, no load: a result and a refusal
  back to the page, kept, a path with a param and fields in its query, a redirect of the endpoint's
  own; a form into a frame and one to a path no endpoint has left to the browser.
- **After a form:** a submission's redirect followed in place, the layout it keeps reading again
  what the new document says, asking no one (D-117, D-119); a server failure shown in the page's
  `<Errored>` (D-121); a form or a link marked `data-rocx-reload` left to the browser (D-124); a
  form that succeeded emptied, one marked `data-rocx-keep` not (D-122); a result taking again the
  `<NoHydration>` regions that read data, and asking nothing for those that didn't (D-120).

The docs site's own tests (`site/test/`) run the site on the native server and compare each page
with the site's browser half rendering it in Node (the same engine, in wasm), byte for byte outside
its `<NoHydration>`s.

## Not yet

- **What the browser downloads** (D-158): the engine in every app's wasm, 79 to 125 KB more with
  brotli than runtime.js was, after the size work (examples/hello 135.0 KB against 56.0, the docs
  site 493.5 against 368.3). js-framework-benchmark after the clearing fix: CPU 0.92x runtime.js,
  updating every tenth row 1.28x by its mean (3 samples in 10 much slower than the rest). Wasm
  memory grown by a page isn't given back.
- **Files a handler is given** are kept by their `blob:` URL, the newest 256, not let go of with
  their owner as runtime.js did.
- **Navigation in place** (D-040): a query that only server-rendered markup reads (a
  `<NoHydration>` listing results) doesn't follow a change of the query in place, since the
  browser has no code for it. (A page-wide "fetch my document on every query change" can come if
  an app needs one.) `use_before_leave!` can't hold a navigation while it waits for the server: a
  listener decides from what the page has. Solid Router's `state` option isn't kept with an entry
  (§6.1).
- **The rest of Solid 2.0's stores** (D-053): derived stores (`createStore(fn, seed)`,
  `createProjection`; a memo is the derived read), `createOptimisticStore` (D-030's optimistic
  memos cover actions), `reconcile` and `storePath` (a new list written whole, and Roc's record
  update, do their work). A write runs every live selection of its store, where Solid's touches
  only the paths written: four hundred take about half a millisecond a write (measured in D-053).
  Within a row, a changed item runs all of the row's holes that read it; a row that wants finer
  reads its item by parts (`Store.of(todo!).get!(|t| t.done)`).
- **The dev warning sees only calls of accessors** in a component's body (`count!()`, a prop's
  getter). One a helper makes (`total!(items)`) isn't reported, nor one at the top of a `.map`'s row
  (made once too).
- **The rest of Solid Router's actions and Solid 2.0's optimistic values:** `createOptimisticStore`;
  `.with` binds a form's fields (`Endpoint.with_fields`), and an action's values are bound by a
  closure instead; a revalidate key is a URL or the start of one, not a query's name and
  arguments; an optimistic write is a value, not a function applied again to the source's new
  value; a file is read whole with the request's body (`--max-body`), not streamed as it comes.
- **Drags:** a keyboard drag (a sensor that moves a thing with the arrow keys) isn't the
  platform's: an app gives keyboard users another way, as the docs' planner's menus do.
  engine.js's drag by touch stays in its page: another window or program can't take it. (A drag into
  the page from elsewhere is the browser's own, and arrives as one.)
- **Moves that resize:** what is inside an element that glides to another size is scaled with it
  for the glide (its text squeezed or stretched, FLIP's way), not laid out again each frame.
  Counter-scaling its children, as Framer Motion's layout animations do, would cost a pass a frame
  over everything inside. Where the browser has no popovers (Chrome before 114, Safari before 17,
  Firefox before 125), an element lifted inside a box that makes fixed elements its own stays
  clipped by that box.
