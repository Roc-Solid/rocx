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
`server/platform` (`rocx-cli/Hosts.roc`'s `shared_modules`; git ignores the copies), so the same
component code compiles on both.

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
- [Reactivity](#reactivity): tracking, the flush, waiting, `is_pending!`, effects, ownership, timers, a value read by parts, selectors
- [Components, props and control flow](#components-props-and-control-flow): props as getters, `if` and `match`, `.map`'s rows, `<Repeat>`, contexts
- [Talking to the server](#talking-to-the-server): reads, forms, actions, optimistic values, the flash, channels
- [Rendering on the server, and hydrating](#rendering-on-the-server-and-hydrating): documents, `<NoHydration>`, titles and the head
- [Navigation in place (D-040)](#navigation-in-place-d-040): the split by page, `<Lazy>` parts, which clicks, links that say where the page is, kept levels, prefetch, leaving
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
just web-host     # host/ (the engine for wasm32) -> platform/targets/wasm32/host.wasm and engine.wasm (the tests build them too)
just test-web     # web/memory's cargo tests, then this platform's tests, in Chromium and Gecko
(cd engine && cargo test --features std && cargo test --features server)   # the engine's own

# One suite, or the tests whose name matches:
node --test --test-concurrency=1 web/test/platform.test.mjs
node --test --test-concurrency=1 --test-name-pattern="a value read by parts" web/test/platform.test.mjs
```

## The big picture

### The pieces

| Piece | Where | What it does |
| --- | --- | --- |
| Platform header | `platform/main.roc` | Says what an app provides (`main! : () => Html`, its root), what the platform exposes, and which Roc function each hosted symbol is (`"roc_fetch": Host.fetch!`, …). Gives the host two entry points: `roc_mount` (the root's markup, as JSON) and `roc_run` (run a kept box). Its target, `wasm32`, is an archive of the app's object, which rocx links (`rocx-cli/AppWasm.roc`). |
| Platform modules | `platform/*.roc` | What components are written with: `Html`, `Solid`, `Router`, `Endpoint`… ([the modules](#the-modules)). |
| Host interface | `platform/Host.roc` | Every hosted function, each a call into the engine: signals, memos, rows, contexts, fetches, timers, submissions, navigation. Its `##` comments say what each does. |
| Engine | `../engine/` | rocx-engine (D-158), the same crate on every target: every hosted function (`hosted.rs`), boxes, signals, memos and computations; what reads what; the flush; a document of its own (`dom.rs`) and the ops that change it; hydration's render; navigation, actions, submissions and channels (`nav.rs`, `live.rs`); what a form sends (`forms.rs`); events' dispatch; transitions' and glides' decisions; head tags; and its server mode (`server.rs`). What it can't do itself it asks of a `Platform` (`platform.rs`). |
| Host | `host/` | rocx-engine built for wasm32 with no std (its `browser` feature), a wasm of its own that the app's runs over (D-279, [below](#what-an-app-ships)), with the page as its `Platform` (`Page`, `host/src/lib.rs`): its `js_*` imports (a flush's batch, a request, a stream, a timer, the clock, history, focus, `Browser.call!`) and `rocx_*` exports (start, an event, an answer, a timer fired, a link's click, a submit, the document described for hydrating). Roc's memory is rocx-memory's, the next row's. `just web-host` builds it with cargo for wasm32 and makes one relocatable object (`zig wasm-ld -r`), `platform/targets/wasm32/host.wasm`, and from it the engine with everything it can do, `engine.wasm` beside it. Its glue is the engine's, `engine/src/roc_platform_abi.rs` (`just glue`). Its `render` feature, in the tests' builds alone, adds the engine's server mode (`rocx_render`). |
| Memory | `memory/` | rocx-memory (D-091), a Rust crate with no std that the engine uses in the browser and on a phone: the allocator (`memory/src/brk.rs`: slots of four sizes to each doubling, carved from pages the sizes share, a freed one kept on its size's list as Zig's allocator for wasm keeps them, D-206), and each run's allocations noted, so a run that unwinds can be freed (`memory/src/lib.rs`; [Waiting](#waiting-reads-that-arent-in-yet)). The server keeps its own lists per call. `just test-web` runs its `cargo test`. |
| Page side | `engine.js` | What only a browser can do, and nothing that decides: applies each batch of ops to the DOM; hydrates by claiming the server's nodes for the engine's; listens for events and passes them in (the engine answers at once whether a handler took the default); fetches, reads event streams, runs timers, keeps history, scroll and focus; plays transitions, glides and View Transitions; drags by touch; the document cache and prefetch; tells the observer. About 3,000 lines. |
| Bootstrap | `start.js` | The script the server puts before `</body>`. `rocx build` writes `engine.js` and it into one file, `/rocx/start.js`, which loads `app.wasm` and the engine's wasm from beside itself and hydrates the document. |
| Tests | `test/` | Two test apps (`test/app`, `test/nav`), a scripted server (`serve.mjs`), a browser driver (`browser.mjs`) and two suites ([Tests](#tests)). |

### How a page comes alive

`ARCHITECTURE.md`'s ["A page's life in the browser"](../ARCHITECTURE.md#a-pages-life-in-the-browser)
tells it: load, mount, hydrate, use, forms, navigate and live; its "A request on the server" tells
the render before them, and "The build and what it makes" the copy the browser runs. Two things only the page side knows: `start.js` calls `Engine.load(wasm, { over, base })` (`over`: the engine's wasm) with the
directory above itself as the base, so a site served under a path works (at
`example.github.io/rocx/`, `start.js` is `/rocx/rocx/start.js` and the base is `/rocx/`); and once
the document is hydrated it dispatches `rocx:ready` on the document, with `{ runtime, ms }`
(`runtime` is the page side, `Engine`). How each step works is below: [Markup is
JSON](#markup-is-json), [Tracking and the flush](#tracking-and-the-flush),
[Waiting](#waiting-reads-that-arent-in-yet), [Rendering as a server
would](#rendering-as-a-server-would), [Hydrating](#hydrating) and [What an app
ships](#what-an-app-ships).

### The modules

Every module, each function and what it does, is in the docs site's [platform
reference](https://roc-solid.github.io/platform/reference), which `rocx site prepare` makes from
the modules' `##` comments (`rocx-cli/SiteReference.roc`; the site's test fails on an effect with
none), so it can't fall behind the code as a table here did. Most modules are **shared**: written
here and copied into `server/platform` by each build (`rocx-cli/Hosts.roc`'s `shared_modules`);
`FormBody` and `Submitted` among them aren't exposed. A few are each platform's own, under the same
name, and the reference shows the server's: `Navigate` (here a navigation that replaces the
history entry, on the server a 303), `Time` (here the browser's clock, under the server's names),
and, not exposed, `FlashStore` (here the flash the page carried), `ErrorLog` and `Host` (the hosted
functions, [above](#the-pieces)).

`Generated/Api` (written by rocx) is the app's contract: each endpoint's method, URL and
types, the same in the browser's copy as on the server (D-037). Each is named by its method and
path, a leading `api/` left out (D-215): `Api.get_tasks_id` for `routes/api/tasks/[id]/`. The browser answers no requests:
the server platform answers every endpoint, the GETs a page reads among them.

### What an app ships

A page loads three files of rocx's beside the app's stylesheet: `/rocx/start.js` (engine.js and the
bootstrap in one file), `/rocx/app.wasm` (the app's Roc) and `/rocx/engine-<hash>.wasm` (the engine it
runs over, D-279). The server names the first two with its version of them (`?v=`, D-148), and the third
is named by its bytes, so a browser keeps all three a year, and the engine across the app's deploys, until
the app uses something of it that it didn't or rocx changes. `rocx build`
(`dist/`, `--image` and `--static` alike) minifies start.js (D-075) and builds the app's wasm
`--opt=size` (D-284); `rocx dev` and the tests use start.js and the engine as written (`/rocx/engine.wasm`, with
everything it can do).

**The two modules** share one memory, one table and one stack, the engine's. The app's wasm imports them and
the functions it calls (Roc's own `roc_alloc` and the hosted ones: a direct call, with no JavaScript
between). Its data is at 2 MiB and its functions from the table's place 4,096, above anything of the
engine's (`split/src/app.rs`; the build fails if an engine outgrows that), and its section `rocx.app` says
how many pages and places it needs, and where its two entries are. `Engine.load` instantiates the engine,
grows its memory and table before anything of it runs (its allocator takes the memory after what is there),
instantiates the app, and tells the engine the entries (`rocx_entries`). A phone does the same with its own
module in the engine's place ([Phones](#phones-native)).

The engine and start.js are made with only what the app uses (D-087's way, on the engine since D-158;
`rocx-cli/Static.roc`'s `browser!`):

- **The engine's features.** Nine parts of the engine are cargo features (`engine/Cargo.toml`, passed
  on by `web/host/Cargo.toml`): `nav` (navigating in place), `live` (`listen!` and channels),
  `motion` (transitions and glides), `drag` (a drag's data and image), `point`
  (`on:<event>.point`, `on:wheel.turn`), `frames` (`on_frame!`), `forms` (a form's submit sent by the engine), `files`
  (file inputs, `fileOf`, multipart) and `templates` (a list's rows as copies of a template).
  `web/host` has one of its own, `lazy` (a `<Lazy>` part's code asked of the page, D-254).
  `Static.features!` finds which the app uses (D-283): those a hosted function does (`live`, `nav`, `frames`,
  `lazy`) by what the app's wasm imports, so code of a package that no page reaches brings
  nothing; the markup's by the words each is written with (`Html.transition`, a `"form"`…), in the browser's
  copy of the app's code and its packages' folders. `Hosts.web_host_for!` builds `web/host` with
  those alone, once per set of features (`web/host/target/features/<set>/`). Without a feature the engine's
  calls for it do nothing, and the first an app makes says on the console that its build left it out (a word
  `features!` missed shows at once). Without `nav` a browser loads each page; without `forms` it sends each form itself.
- **The engine's functions**: its wasm is linked for the app (`AppWasm.engine!`), keeping what the app's
  wasm imports and the page calls, and what those reach.
- **What only a phone does** is never in a browser's wasm (web/host's `browser` feature:
  `crate::BROWSER`): the default actions after an event's handlers, the page and element halves'
  hooks, the stylesheets and regions a phone reads from a page's document.
- **A panic's message** (web/host's `messages`) is in the default engine only (`rocx dev`, the tests):
  a release build says the engine panicked and traps, as reading the message keeps every panic's
  formatting in the wasm.
- **start.js, shaken** (`rocx-cli/Shake.roc`), then minified: the entries of `Engine.imports` the
  engine's wasm doesn't import go (its import section says which; a host without `live` imports no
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
| `for` | `Html.each` (`Html.rows!`, `Html.rows_at!`, `<Repeat>`) | Rows. `r` answers the rows: a new one is `{k, r}`, its key and the box that makes it; one the list has already is its key alone (D-197). |
| `tpl` | `Html.template_row!`, `Html.template` | A `.map`'s row as a template (D-084): its site's id `s`, its skeleton `k` the first time, and its parts `p` ([below](#a-maps-rows-d-071)). |
| `c` | `Html.component` | A component, run where it is rendered. |
| `loading`, `errored` | `<Loading>`, `<Errored>` | Boundaries: `<Loading>`'s fallback, and a box that makes `<Errored>`'s. |
| `ctx` | `Context.provide!` | A context's value for what is inside. |
| `nh` | `Html.no_hydration` | A `<NoHydration>` region. |
| `story` | `Html.story` | A story a dev build shows (D-258): its children between comments of its own, so a story's test finds its part of the page. |
| `listen` | `Html.on_document`, `Html.on_window` | Handlers on the document or the window. |

Attributes are arrays, their kind first:

| Kind | Written by |
| --- | --- |
| `v`, `vo` | `Html.attr` (and `Html.attr_literal`, a value written in the file), `Html.attr_of` (computed: a box, its value through `Html.attr_value`), given text or a number |
| `o`, `oo` | `Html.optional`, `Html.optional_of`: there only while not empty (`name??={…}`) |
| `sv`, `so` | `Html.style_var`, `Html.style_of`: `style:color`, `style:--size` |
| `f`, `fo` | `Html.attr`, `Html.attr_of` given a `Bool`: a boolean attribute, there while true (D-180) |
| `ci`, `co` | `Html.class_if`, `Html.class_of`: `class:name={…}` |
| `on` | `Html.on`, `on_value`, `on_checked` (and `on_visible`, written as one), `on_named_key` (a fourth item: the key, `"Shift+Enter"`), `on_data` (`".data"`), `on_files` (`".files"`) |
| `onk` | `Html.on_keys` (a fourth item, `"keys"`) |
| `onp` | `Html.on_prevent`: `on:click.prevent` |
| `view`, `pt` | `Html.on_viewport`, `Html.on_point`, `Html.on_turn` (as the event `turn`) |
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
- An attribute's value is picked the same way, in the same format (D-180): `Html.attr(name, x)`
  and `Html.attr_of(name, || Html.attr_value(x))` encode `x` in `Html.Hole`, which makes text or a
  number's digits a `Valued` (`v`, `vo`) and a `Bool` a `Flagged` (`f`, `fo`: there while true, as
  Solid's `setAttribute` does); markup is a `Markup`, which only a hole takes. One format and one
  result for both is what lets a value whose type isn't known yet (an unannotated prop) be shown
  in a hole and given to an attribute: Roc gives a type one `encode`. For a computed attribute, the
  compiler picks the kind from the type alone (`Valued.computed` or `Flagged.computed`), so the
  engine is told which before it ever runs. The value is encoded inside the closure rocx writes,
  as a hole's is, and the closure is kept as it is: wrapping each in a closure of the platform's
  made a browser's build (lambda-set specialization) take minutes on a page with hundreds of them. An `aria-*` attribute, `draggable`, `spellcheck`,
  `contenteditable` and `translate` take their state spelled out: rocx writes their value through
  `Html.token`, which takes no `Bool`, so one there is a compile error at its line.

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
waits still waits. Solid 2.0's `latest` has no name here (D-171): a memo read again already shows
the value it last settled at, because nothing holds writes back until a change is done, as Solid
2.0's transitions do.

### Waiting: reads that aren't in yet

A read whose value isn't in (an endpoint's answer, a memo waiting for one) ends the running call
into Roc (`roc::abort`, `engine/src/roc.rs`). In the browser every call into Roc is made inside a
`try` in JavaScript (`js_guarded`), and the call ends with a throw through the wasm frames
(`js_escape`), Roc's stack pointer put back; on a phone, the interpreter that runs the app's module unwinds it
(D-267); in the server's render, a jump to the C guard (`engine/src/guard.c`).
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
failure shows the nearest `<Errored>`, whose fallback is given what failed as a value,
`Errored.Failure` (D-208): `Refused({ method, url, status, why })` for a read the server refused,
`Failed(why)` for anything else (no answer, a context nothing provides, a crash). The engine carries
a failure as a string it doesn't read: `Endpoint.read!` fails with a refusal as lines
(`Errored.wire`: `refused`, the method, the status and the URL, then why, D-231), and the fallback
reads it back (`Errored.of`); any other text, the engine's own failures among it, is `Failed`. Not
JSON: every page is inside the root's `<Errored>`, so reading JSON there would put a JSON decoder in
every app's wasm (35 KB in js-framework-benchmark's entry). `Errored.text(failure)` says one as text
(`GET /api/notes/9: 404: Not found`).

What went wrong that the app didn't handle tells the page as well as the console: a Roc crash (a
`crash`, an overflow) in a component, a memo or a handler, and a failure the nearest `<Errored>`
shows or nothing catches. After the call into the wasm, the document gets a `rocx:error` event
(`detail: { kind, message }`, `kind` `"crash"` or `"error"`) for an app's error reporting
(packages/posthog's page script sends it as `RocCrash` or `RocError`). A failure an effect's error
handler takes is the app's own, and tells no one. The engine says it through `Platform::fault`;
a phone only logs it, and a server's render answers 500.

A memo computed again compares its value with the last by Roc's `==` (D-109), as a store's
selection does (`Host.memo_last!`, then `memo_done!`'s `same`): an equal one tells no one, so its
readers run only when it changed. `create_memo!` asks for `a.is_eq`: a memo holds data.

A signal's setter compares too (D-145, Solid's `createSignal`): given a value `==` the one the
handler's writes so far leave (`Host.signal_latest!`), it writes nothing, so nothing runs again.
`create_signal!` asks for `a.is_eq`. A signal of what doesn't compare, a value holding a function
(a timer's `clear!`, a `Leave`) or a type of one's own without `is_eq`, is made by
`create_signal_with!(value, { equals: Never })`, Solid's `equals: false`, which writes
whatever it is given; `equals: By(|a, b| …)` compares as it likes (D-208).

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
  keeps a box for `error`. A `compute` that fails calls `error` with what failed
  (`Errored.Failure`, read from `Host.event_value!`), in the apply's place (after the flush, as a
  handler, the last apply's cleanups first), and no `<Errored>` shows. If `compute` answers again
  before then, `apply` runs instead. `error` answers `Ok({})`, or `Err(failure)` to pass it on
  (Solid's rethrow): the Roc side fails the handler with it,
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
- A listen (`Endpoint.listen!`) started in an owner is aborted when that owner is cleaned up. One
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

An interval only while something holds is started in an effect's apply (D-208): it starts when
what `compute` answers turns true, and the next apply's cleanups stop it. A memo (or a signal)
compares, so a change that leaves it true doesn't restart it. This polls while a job runs, and
nothing ticks between:

```roc
running! = create_memo!(|| job!().running)
create_effect!(running!, |on| if on { _ = set_interval!(2_500, || refresh!(job!)) })
```

`runtime.timers` (the page side's) holds the running ones. On the server none starts, and the id
is 0.

`Time.now_millis!()` is `Date.now()`. `Time.now_nanos!()` is
`performance.timeOrigin + performance.now()` in nanoseconds, which doesn't go back while the page
is open. web/host turns JavaScript's floats into whole numbers. Use the clock in handlers,
effects' applies and timers, not while rendering: markup made from the time would differ from the
server's, and hydration would refuse it. A date that decides what a page shows comes from the
server, and so does a deadline (a countdown counts to it by this clock). There is no
`Time.sleep!` here: `set_timeout!` waits.

`Random.seed_u64!()` and `Random.bytes!(count)` (D-249) are the server's names for chance, here 64
bits at a time from `crypto.getRandomValues` (the engine's `Platform::random`, which the tab's id
reads too; on a phone, rocx-native's, which reads `/dev/urandom`). The same rule holds: read it in a handler, never while
rendering. A key for a row the page shows before the server has it is
`Uuid.v4(Random.bytes!(16))` (packages/crypto).

### Frames (D-183)

`on_frame!(|ms| …)` runs its handler every animation frame, as a click's runs, given the
milliseconds since the last frame (at most 100, so a tab that comes back resumes rather than
jumps; 16.7 the first time). It is a hook, like a timer: called in a component's body, it runs from
the first frame the component's markup is on the page (one a `<Loading>` holds back waits) for as
long as the component lives; in a computation, until it runs again; in an effect's apply, until the
next apply. In an event handler it fails, since nothing would stop it.

Frames only while something holds are started the same way, in an effect's apply: the effect of
`moving!` calls `on_frame!` when it turns true, and its cleanup stops the frames when it turns
false. A page where nothing moves asks for no frames. Each run begins again, its first `ms` 16.7.

```roc
(drawn!, set_drawn!) = create_signal!(untrack!(goal!))
moving! = create_memo!(|| drawn!() != goal!())
create_effect!(moving!, |on| if on { on_frame!(|ms| set_drawn!(glide(drawn!(), goal!(), ms))) })
```

The engine (`engine/src/engine/motion.rs`, `Host.frames!`) keeps each handler with its owner's
cleanups and asks its front end for frames while any is left: the browser's
`requestAnimationFrame` (web/engine.js's `wantFrames`, from the batch's `frames`), a phone's display
(native/README.md). The page's observer is told which ran by the component's first element
(`frame`, below). Solid has no frame primitive: Solid Primitives' `createRAF` is the nearest, a
loop started and stopped by hand, where here an owner's cleanups stop it and `running` starts it.
The server runs no frame.

### A value read by parts (D-171)

Solid 2.0's stores (`createStore`) aren't here: D-053 had them, read by selections, and D-171
took them out, since a memo does what a selection did. Keep a value of many parts in a signal, and
read each part through a memo of it:

```roc
(todos!, set_todos!) = create_signal!({ items: [], filter: All })
filter! = create_memo!(|| todos!().filter)
<p>{Filter.name(filter!())}</p>
<button on:click={|| update!(todos!, set_todos!, |s| { ..s, filter: Done })}>Done</button>
```

- A write computes each memo of the value again and compares the part with its last one by Roc's
  `==` (`Host.memo_last!`). If equal, it says so (`Host.memo_done!`'s `same`), and the engine
  doesn't tell its readers (D-109). So a write runs every memo of the value once (a pure function
  and a comparison each), and only the readers whose part changed run again.
- A part must compare (`where [a.is_eq : …]`). Records, tags, lists, text and numbers do; a type of
  your own needs its `is_eq`.
- `update!` is Solid 2.0's draft setter: it starts from the running handler's own pending write, if
  it made one (`Host.signal_latest!`), so two writes in one handler compose.

`runtime.stats.selections` counts the memos' comparisons (the engine's count, `rocx_counts`); the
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

A component's body runs once (and so does the root's, D-252), so a read there doesn't follow what
it read. This is Solid 2.0's `STRICT_READ_UNTRACKED` dev warning:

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
it. The app's root (`main!`, or the page a server renders) runs once too, as Solid's `render` runs
its code (D-252): a read in its body, a component's where `main!` calls a view itself (the
playground's `main! = || App.view!({})`), never makes the app again with its signals anew. One of
the location there makes the app anew on a navigation (D-040's `remake_root`). A signal belongs to
the run that made it, and goes with it: when an `if`'s branch switches, or a row goes.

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

### Variants: designs to compare in place (D-209)

A component with `view!` may hold other versions of itself beside its own, to compare while its
design is being picked. Each is a `<variant name="…">` block in the component's block, with a
`view!` of the same props and, if it wants one, a `<style>` of its own:

```roc
Proof := [].{
	view! = |_|
		<section class="wall">…</section>

	<style>
		/* the default's alone */
		.wall { margin-top: 0; }
	</style>

	<variant name="Behind">
		view! = |_|
			<section class="wall">…</section>

		<style>
			/* Behind's alone */
			.wall { margin-top: -260px; }
		</style>
	</variant>
}
```

- **What rocx writes.** Each `view!` becomes a definition in its place (`variant_default!`,
  `variant_behind!`), its lines kept, and the component's `view!` is `Html.variants!(key, title,
  names, render!)`, which renders the one picked: through `Html.branched`, so a pick makes the part
  anew. The props pass through as getters (D-039), so every variant takes the same props; a pure
  `view` is refused.
- **Styles.** The component's top `<style>` scopes its own `view!`'s markup and none of a
  variant's; each variant's `<style>` scopes that variant's (its class is named for the module, the
  component and the variant). Markup a variant gets from a helper or another component carries that
  place's class: reach it with `:global(…)`.
- **The bar.** When an app has a component with variants, the generated Root wraps the page in
  `Variants.root!` (an app without any gets the Root it always had). It
  provides `Variants.context`, which `Html.variants!` reads (with no provider, the default renders),
  and once the page has settled and holds a component with variants, it shows a "Variants" button in
  the page's corner. It opens a panel with each such component and a button for each version, the
  one shown pressed. A pick is kept in `localStorage` (`rocx:variants`, through the
  `rocx:variants.get` question and the `rocx:variants.set` call), so a reload keeps it. The server
  renders the default; the browser hydrates it and then switches to the pick.
- **A release build** (`rocx build`, `--static`) refuses a component with variants: a release has
  one version of each. Keep the one picked: its `view!` and `<style>` in place of the component's
  own, and the `<variant>` blocks gone.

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
- An `if` in a hole needs no `else` (`{if open!() { <Panel /> }}`): rocx gives it `Html.empty()`.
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
Only a row whose item changed is told. `row_set!` answers whether the list has that row already: a
row kept is then its key alone in what the list's run answers (`"7"`), and only a new one comes
with the box that makes it (`{"k":"7","r":…}`), so a long list read again makes no box for the rows
it keeps (D-197). So one changed item runs that row's holes alone: of web/test's twenty rows, each
with three holes, the tests count 4 runs (the list and the row's three holes) against 61 when every
item changes. Items must compare, as a store's parts do: a list of records holding functions or
markup can't be rows.

`settle_for` keeps a row whose key is still there, and moves its nodes if its place changed. A new
key gets a row made by a computation of its own, run once and untracked (Solid's `mapArray` and
`untrack`), so a change of what it read at its top doesn't remake it. (A read that waits does run
it again, once its value is in.) Its holes, and the getters it gives its components, follow the
item. A row may hold another `.map` or an `if`, owned by the row (D-036). A key that is gone drops
its row, after the row's transitions out.

**A row is a template (D-084).** rocx writes a row whose root is an element as
`Html.template_row!(site, parts, make)` (D-201), `site` naming the module and how many `.map`s come
before it there. `parts` is what the row doesn't share with every other row of its site, in the
order it is written: each attribute not written in the file (`Html.part`, with its element's tag)
and each child that isn't an element or text written in the file (`Html.slot`: a hole, a
component, rows of its own). `make` is the row's markup with each part read where it goes
(`Html.part_at`, `Html.kept_at`, `Html.slot_at`):

```roc
# <li key={todo.id} class="todo"><b>{todo.title}</b></li>
Html.template_row!("Todos:0", [
	Html.part("li", Html.key(todo!().id)),
	Html.slot(Html.hole_of(|| Html.hole(todo!().title))),
], |rocx_row_parts| Html.element("li", [Html.part_at(rocx_row_parts, 0), Html.attr_literal("class", "todo")], [
	Html.element("b", [], [Html.kept_at(rocx_row_parts, 1)]),
]))
```

Each part's code is on the line it is written on, and the markup on the row's last. What was
written in the file is marked as such: an attribute's literal value is `Html.attr_literal`, and a
hole that reads nothing that changes is `Html.shown` (a value, even when it is text). A child rocx
can't tell from an element (a pure component's call) is one part whatever it turns out to be
(`Html.slot_at`). A row is written whole instead, `Html.template(site, markup)`, when its root is
a component, when it holds a `<script>` or a `<style>`, or when it has an `<input>` whose `value`
the runtime may leave out (a password's: its `type` a password, or not written in the file). Once
the page is up, the first row made at
a site sends the engine its skeleton: its elements with their literal attributes, its literal text,
and a slot for everything else (`{"t":"tpl","s":id,"k":…,"p":[…]}`). Each row after that sends only
its parts (`"p"`: its holes, handlers, keys, attributes from values, components), in its slots'
order. The engine sends the page the skeleton's markup once (op 12, TEMPLATE); each row is then a
copy the page makes in one step (op 13, CLONE: engine.js's `cloneNode`), and the engine fills each
slot by its path with the code `element` uses (`instantiate`, `fill`). A child's slot is a text node
of one space where it stands between elements or alone in its parent, and a part that is text
alone is put in that node, nothing made or replaced; elsewhere, and for any other part, the slot is
a comment that the part takes the place of (D-197). `Html.template_row!` asks the engine, as the
row is made, whether it has the site's skeleton: once it has, `make` isn't called, and Roc makes
the row's parts and none of the markup every row shares (a row written whole is still built, and
walked for its parts). So a row costs Roc its parts and a short JSON,
not its whole markup, and the browser one copy, not an element at a time (D-084
measured creating 1,000 js-framework-benchmark rows go from 110 allocations a row to 39, and from
about 30 ms to 24, on runtime.js). While hydrating, rows are copies too, in the engine's own
document, whose nodes then claim the server's: hydrating's first batch makes the skeletons alone. On
the server, on a phone, and once engine.js's `refuseTemplates()` was called (the tests'),
`Host.template!` answers 0, and a row is its markup (what `make` builds of its parts); so is a row
whose root isn't an element, or that holds a `<script>`, `<style>`, `<title>` or `<textarea>` or a
name markup can't have (D-079).

A row that may be one shape for one row and another for the next is no template at all: rocx writes
its markup alone, built node by node. That is any row whose value isn't markup written in the file,
as an `if` or a `match` is, whether it is the row or a block's last expression:

```roc
# {...links!().map(|link| {
# 	label = link.name.trim()
# 	if (link.live) <a key={link.id} href={link.href}>{label}</a> else <span key={link.id}>{label}</span>
# })}
Html.rows!(|| links!(), |link| link.id, |link!, _| {
	label = link!().name.trim()
	if (link!().live) Html.element("a", …) else Html.element("span", …)
})
```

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
as a value; `endpoint.with_query([{ name: "q", value: q }])` adds a query, each name and value
encoded). Both go through `Host.fetch!`:

- In the browser, the engine's `fetch_for` asks engine.js to fetch it from the server
  (`Platform::request`, `accept: application/json`). Until the answer is in, the read waits ([Waiting](#waiting-reads-that-arent-in-yet)). An answer that isn't
  200 fails the reader, and the nearest `<Errored>` is given it (`Refused({ status, why, .. })`).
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
`use_action!(endpoint)` (D-249, D-264) registers the endpoint's URL
with the engine too, by its path without the site's base, while its component is there.
engine.js listens for `submit` on the page, after the page's own listeners, and asks the engine
(`rocx_submit`, `submitted` in `engine/src/engine/submissions.rs`), which sends a form with `fetch`
when the form (D-095):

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
  app's error page, around the page, at the least), given `Failed("POST /notes: 500: …")` and a
  retry.
- **Succeeded** (a result, or a redirect that isn't a refusal coming back in a plain form's flash):
  the form is reset, its fields their own values again, as the page a plain post comes back to has
  it and SvelteKit's are (D-122: the engine's `emptied` asks engine.js to reset it), unless it, or
  what is around it, says `data-rocx-keep`. The submission says which (`emptied!()`, its entry's
  `emptied`, set as it ends, so a reader hears both at once): `field!` is "" after a result that
  emptied its form, so an input bound to it starts empty too, and what was typed after one that
  kept it; packages/forms' `LiveForm` starts afresh with its emptied form.

A submission is kept under its endpoint's path (its query is fields given ahead of time).

A form's fields are its own wherever they are, as the browser's `form.elements` has them: those
inside it, and those elsewhere on the page that name it (a `<select name="org" form="approve">`
beside `<form id="approve">`), but not those inside it that name another form. The engine sends
them, empties them once the form succeeds, and on a phone checks them, sends the form from a button
that names it, and from Enter in a field that does (`owner` and `elements` in `engine/src/forms.rs`).

A form a component reads goes with its fields URL-encoded, `accept: application/json` and
`x-rocx-submission: 1`. A form with files (`enctype="multipart/form-data"`, D-054) goes as the
browser's `FormData`; its input is its fields URL-encoded, a file's field being the file's name. A form whose URL is a known
endpoint's with fields in its query (`Endpoint.url_of(toggle.with_query([{ name: "id", value: "7" }]))`, Solid
Router's `action.with`: `/todos/toggle?id=7`) belongs to that endpoint. The URL's fields come first in its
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
- With no submission in the browser, `Action` reads the flash.

A form's fields are read by the endpoint's body type (D-038, `FormBody`), in the browser as on the
server. `Endpoint.remote` makes the reader and `Endpoint.form_of` gives it, and it goes with the
action `use_action!` makes. So `input!` and `pending_inputs!` of a
form the engine sent are the arg the endpoint reads. An endpoint whose body is checked by rules
(`post_body = Signup.form`, `Endpoint.checked`, D-093) reads them with those rules here too: a
submission that doesn't pass them has no input (`Err(NoInput)`; `pending_inputs!` leaves it out),
as the server refuses it (422, the issues as JSON).

### Actions and optimistic values (D-030)

`use_action!(endpoint)` gives the endpoint's `Action` (D-264): Solid Router's `useAction`,
`useSubmission` and `useSubmissions` in one value. Its `send!` is called from a handler with the
endpoint's arg (`Host.submit!`).
The call is queued with the handler's writes, so a handler that waits and runs again sends it once.
It is sent as `Endpoint.send!` sends it (`Endpoint.to_request!`: JSON, or, to an endpoint checked by
a form, the form's fields as the form writes the arg back, D-249; with `x-rocx-submission: 1`), as a
new submission in the endpoint's list, its input the arg as JSON. An arg the form doesn't write (a
field made into another with no way back, packages/forms' `map`) goes as JSON, which the server
reads by the same rules, and the console says why, once for the endpoint (`ErrorLog.unwritten!`,
`Host.warn!`). A field holding a picked file's URL sends the file either way
(`multipart/form-data`). Nothing waits for it. A refusal, or no answer, of a submission nothing on
the page reads (its action's `error!`, `refused!`, `all!` and the like) shows nothing on the page, so the console says so (`unread`), in every
build. `Action.form!` says where the latest
submission is when it is a form's (one the engine sent, or a plain post's flash), and `Unsent` when
a handler sent it: packages/forms'
`LiveForm` follows only its form's. `clear!` forgets the submission that was the latest when its
handler called it, so one the handler sends after it stays.

An action reads that list too: `all!` (records with `id`, `pending`, `input`,
`result`, `error`), `pending!`, `pending_inputs!` (what those still on their way sent, parsed as the
endpoint reads it), `refused!`, `forget!(id)` and `forget_refused!`. An **optimistic value** is a memo of the server's data with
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
one more). `retry!` (Solid's) sends the latest again, and `resend!(id)` any, with what it sent: the
same submission, pending again. In a handler, `Router.revalidate!(keys)` reads those reads again
itself.

An action whose arg has a top-level field holding the URL of a file the page has (one that
`on:drop.files`, `on:paste.files` or `on:change.files` gave, kept by engine.js by its `blob:` URL), or a list of them, is sent
as a form with files. Each file is a part named after its field; the other fields go as a form's.
Its input stays the JSON, so a pending input's file is its URL, which an `<img>` can show while it
is on its way.

On the server there are no submissions: `all!` is the flash or nothing, and nothing is applied,
so the page hydrates as rendered. The contract (`Generated/Api`, D-037) types the submissions in
both copies of the app: `use_action!(Api.post_move({}))` is an `Action(Move, Str)`.

### `Action.on_submit!` (D-266)

`on_submit!` is Solid Router 2.0's `onSubmit`: a function given what is sent, run as each submission
of the action is, whoever sends it (`send!`, a form the engine sends, `retry!`, `resend!`). It is
where optimistic values are written:

```roc
moves = use_action!(Api.post_move({})).on_submit!(|move| set_cards!(|cards| moved(cards, move)))
```

- It runs as a handler, before the submission is in the endpoint's list: `clear!` in it forgets the
  one before. A submission whose fields the endpoint can't read doesn't call it.
- Its optimistic writes are held by a **transition** of that submission's own, so each of two sent by
  one handler takes back its own. One that waits for a read and is run again once its submission is
  answered writes no guess.
- It belongs to the component that called it (`Host.on_submit!`, the engine's `submit_hooks`), and
  goes with it. Every one for the endpoint's URL runs, in the order made. On the server, none.

### `create_optimistic!` (D-054)

`create_optimistic!` is Solid 2.0's `createOptimistic`: a signal whose value is a memo's
(`|| board.read!()`) until it is written, in an `on_submit!` or another handler.

- In an `on_submit!`, the write is held by its submission's transition (above). In another handler,
  by one the engine opens as the handler's writes apply, which stays open for the rest of that task, so submissions sent meanwhile join it (the
  handler's actions, and the form its `submit` sends).
- When they are all done (a result after its reads are read again; a refusal at once), the
  transition's writes are undone in that same flush. A submission forgotten on its way (`forget!`)
  still holds them until it is answered. The server's data takes the value's place with
  no frame of the old. With no submission sent, the write is undone at once.
- Writes from several handlers held at once are one guess (D-171), as Solid 2.0 entangles writes to
  one value (its RULES-DERIVED's D-33): the latest shows until the last of their transitions ends,
  then the server's. So a later write, which may have been made from an earlier one, never gives
  way to the earlier one alone, and a refusal among them shows once they are all done.

Use `create_optimistic!` for one value (a name, a count). For a list that several
submissions change at once, each applied to the server's latest data and each going on its own,
use `create_optimistic_store!` (below).

### `create_optimistic_store!` (D-181)

`create_optimistic_store!` is Solid 2.0's `createOptimisticStore`: a value that is a memo's (the
server's data, `|| board.read!()`), with each write a guess of its own.

```roc
(cards!, set_cards!) = create_optimistic_store!(|| board.read!())
moves = use_action!(Api.post_move({})).on_submit!(|move|
    set_cards!(|cards| cards.map(|c| if (c.id == move.card) { ..c, day: move.day } else c))
)
```

- A write is a function from the value to what it will be once the server has the change. Solid's
  store setter is given a draft to change; Roc changes nothing in place, so the function answers the
  new value. An insert and a delete are writes like any other.
- Each guess is held by its submission's transition (or its handler's), as `create_optimistic!`'s
  write is, and goes when that transition ends: once its submissions are done and the page's reads are
  in, or at once on a refusal. The store's other guesses stay. They aren't entangled, as one
  optimistic value's writes are (Solid 2.0 entangles a store's writes to one row, its RULES-DERIVED's
  D-33): a guess is a function, applied again to what is there, so none is a value the others
  were made from.
- The engine keeps the guesses under the store's own signal, in the order written (`Host.guess!`;
  `Host.guess_at!` reads one, tracked as a read of the store). A read applies them, oldest first,
  to the source as it is then: what nobody guesses is the server's, and what the server's data
  brings meanwhile (read again after another submission, a channel's news) shows at once, under the
  guesses.
- So write what a row becomes (`day: "wed"`), not a step (`count + 1`), and add a row only if it
  isn't there: the source may have the change before its submission is done.
- The store has no key: rows are kept by the `key` they are shown with (`.map`, D-071), so a
  guessed row that moves glides.
- On the server no handler runs, so there are no guesses: the page hydrates as rendered.

The D-030 memo over `pending_inputs!` (Solid Router's submissions' `input`) does what the store
does from what the submissions sent. The examples show a change ahead of the server with the store,
each guess written as it is sent (`on_submit!`). They read the submissions (`pending_inputs!`,
`all!`) where what is on its way shows as such: a row the server
hasn't given an id yet shows dimmed (examples/board's new cards and checklist lines).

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
the same way in Node, with the same code: the app's wasm over an engine built with web/host's `render`
feature (`test/repo.mjs`'s `webEngine({ render: true })`), whose `rocx_render` engine.js's
`renderToString` calls.
That is the server's writer, in wasm, so site/test and test/e2e compare the native server's pages
with it byte for byte. The engine an app ships has no `render`. On a server, nothing waits:

- every hole runs once; no effect or timer runs, and no cleanup is kept;
- an endpoint's read is answered from the answers given (`renderToString({ answers })`, a page's
  answers script) and noted under `GET <url>`; one not there fails with 599;
- the HTML has a pair of comments around each computed hole, part and list, named by its kind,
  with the answers in a script beside it: `<!--x-->…<!--/x-->` around a text hole, `<!--html-->` a markup hole,
  `<!--list-->`, `<!--show-->` a part, `<!--for-->` with a `<!--row-->` per row or a
  `<!--fallback-->`, `<!--loading-->`, `<!--errored-->` (`<!--errored:failed-->` once it has
  failed), `<!--story-->` around a story a dev build shows (D-258), and `<!--app-->` around an app
  that isn't a whole document.

A browser's paged root (D-226) has no table to find the page by, so its render is given the number
the server's document names: `renderToString({ page: Engine.pageOf(html) })`, which writes it on the
bootstrap again (`data-page`). Where the wasm is split, its `chunks` too
(`renderToString({ chunks: Engine.chunksOf(html) })`), and an engine loaded with the chunks' bytes
(`Engine.load(main, { over, chunks: { bytes } })`) instantiates exactly those for the render: the render
check, which compares each page so rendered with the wasm in one file. Given a page's line of the
manifest instead, it instantiates the chunks of the `<Lazy>` parts the page may show too (D-254). A
server's half (a root with the table, which says the page's number itself) is given the split's
manifest instead (`renderToString({ manifest })`, its lines), and names the chunks of the page its
root said, as the server does from `rocx/pages.txt`: web/test/navigation.test.mjs serves its split
build's documents so.

`renderToString({ path, headers, answers, regions, scripts, version, page, chunks, manifest, engineWasm })`
returns `{ html, answers, status }` (`chunks` or `manifest`, not both). Markup with `<html>` at its
top is rendered as the server platform answers a page (`server.rs`'s `document`):

1. `<!doctype html>` first, unless the markup has one;
2. the `<Title>`'s `<title data-rocx>` and the `<Meta>`/`<Link>`/`<Style>` elements in `<head>`
   (below);
3. at the end of `<head>`, after the page's stylesheets, a `<link data-rocx="preload" rel="preload"
   as="fetch" crossorigin fetchpriority="low">` for the engine's wasm, one for `app.wasm` (with the run's version) and one for
   each chunk the page loads (D-228): the browser asks for the wasm as the document arrives, not
   once start.js has come and run, and start.js's fetches are handed those answers. Low priority, so
   the stylesheets come first and the first paint doesn't wait behind the wasm. The engine's
   `showHead` passes over them, and hydrating does, as it does every `data-rocx` element;
4. just before `</body>`: the flash the page read (if it did), the answers script, the plugins'
   scripts (`scripts`, by URL) and the bootstrap, with the build's id (`data-build`) and the page's
   number where the root said one (`data-page`).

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
comments, which the server never writes, made and put in. Texts side by side are joined first
(D-263): the parser leaves none, but a script that ran before may, as the one that puts back an
e-mail address a proxy hid (Cloudflare's Email Address Obfuscation). Nothing is asked again or made
again.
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
- Where the page doesn't match otherwise (the parser repaired the markup; an extension's node inside
  the app's own elements), the element whose children don't gets them made again from the engine's
  document, with a warning, and the rest of the page is claimed as it is (D-263): its nodes, what
  was typed in it, its video stay. If the elements around it don't match either (the parser moved a
  `<div>` out of a `<p>`), theirs are made again in turn, up to `<body>`'s, each with a warning.
  What isn't the app's stays: the host's elements, the `<NoHydration>` regions, and in `<body>` the
  elements hydrating passed over and any element after the host's last (the bootstrap, the last the
  server writes). `<head>` is left alone, since rendering it again would run its scripts again and
  flash its styles; its computations are bound to it if it matches, or to an unseen copy if not.
- A mismatch says what it found and where, and what is made again: `expected <circle>, found <rect>
  in body > svg.dot`, `rendering <svg.dot> again`. The warning gives the console the node itself, to
  inspect, and the document gets a `rocx:mismatch` event for each (`detail: { message, node }`) for
  an app's error reporting (packages/posthog's page script sends it).
- With `{ strict: true }` a mismatch throws instead, and nothing is passed over. `start.js` passes it
  when the page set `window.rocxStrict = true` before it ran (the tests do), or when the browser's
  `localStorage` has `rocx:strict` set to `"1"`: `localStorage.setItem("rocx:strict", "1")` in
  the console, then a reload, to look into a page in one's own browser.

**RCDATA.** Inside `<title>` and `<textarea>` the HTML parser reads everything as text, comments
too. So the server writes their holes without comments. Hydrating keeps the engine's nodes for the
element (its own empty comments among them) in a fragment of their own, gives the element their
text alone (again after each batch), and checks the server's text against it.

**A `<textarea>`'s `value`** (`<textarea value={draft!()}>`, D-244) is its field's value, as an
`<input>`'s is and as Solid sets it: engine.js sets the property as the app's value changes, typed
in or not, and never a `value` attribute, which a textarea doesn't read. The parser reads a
textarea's value from its text alone, so the server writes the value as its content (`server.rs`'s
`textarea_text`), escaped, with a newline more where it starts with one (the parser drops the
first); `Html.to_str` writes it the same way. A carriage return is written as `&#13;`, which the
parser keeps, so a value a plain form posted (its lines ended with `\r\n`) comes back whole. Its
text in the page follows the value (`rcdataText`), so hydrating checks the server's text against
the value, and a form's reset goes back to it. Text written inside a `<textarea>` is HTML's default
value, what the field starts with, which typing leaves; with a `value` too, the value is what
shows.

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
  (`nohydration`), and never builds, claims or patches the server's nodes between the markers. An element rendered again after a mismatch keeps the server's regions in it, in order.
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
among them; the error page's code; §18's ids; and `posts`, the paths
of the endpoints that take a POST, for [forms](#forms-and-submissions), D-095). The build's id is also on every page's bootstrap, as
`data-build`.

**An app with two or more pages has a second root for the browser** (D-226): `Generated/Paged`, in
the browser's copy alone, which `paged.roc` beside `main.roc` renders and the browser's wasm is
built from (`rocx dev`, `rocx build`, `rocx check` and the tests' builds pick it:
`Build.browser_program!`, test/repo.mjs's `browserProgram`). A phone builds `main.roc`, whose root
is `Generated/Root`. The paged root has no table of the app's pages:

- `Generated/Root` says each page's number as it picks the page (`Router.set_page!`, the server's;
  the numbers are the route table's order, a dev build's stories one more, then each mounted tree's
  pages), and the server writes it on the bootstrap: `data-page="17"`. A path no page has gets a
  document that names none (`Router.no_page`).
- `Generated/Paged` asks which page the document is (`Router.page!`, tracked as `location!` is) and
  starts it from a list: a boxed function for each page, which answers the page's levels (each with
  the key `Generated/Root` gives it) and its `meta` from the path, reading its own params from it.
  A box erases what it holds, so what a page reaches is reached through its item alone: where
  the build is cut by page (below).
- Its `Router.app!` table lists no pages, only `posts`, and, where the app mounts trees (D-167),
  `trees` (each tree's path) and `tree` (which of them the root is of). The engine takes that as no
  table: any path of the root's own tree may be a page (`nav::is_page`), which the server's answer
  settles.
- The engine keeps the number from the load (start.js hands it the bootstrap's `data-page`) and
  from each navigation's document (`nav::page_of`, in `commit`, before what reads the location runs
  again).

**Its wasm is split by page** (D-226), by `rocx build` (`rocx dev` builds it in one file). rocx
links an app's wasm itself, with Zig's wasm-ld (a clone's Zig, or the `bin/zig` a release
carries), keeping the relocations its splitter reads:

- `rocx/app.wasm` is main: what every page reaches. Beside it are chunks,
  `rocx/chunk-<16 hex digits>.wasm`, each the functions and data only some pages reach, named by its
  bytes (so a browser keeps it a year), and `rocx/pages.txt`, the manifest: line N is the chunks
  page N loads, at most three, then the `<Lazy>` parts it may show
  ([below](#lazy-a-part-whose-code-loads-when-it-shows-d-254)). The splitter is a crate of rocx's
  own (`split/`), in rocx's host; the build says what it made
  (`browser wasm · split · 72 pages, 25 chunks, main 947 KB`).
  A chunk every page would load is main's, and the splitter proves its plan before it writes
  anything: no page can come to a function or data it hasn't loaded (`split/src/proof.rs`). A
  one-page app, and an app with nothing to move, stay one file.
- The server reads the manifest as it starts and writes each page's chunks beside its number:
  `data-page="17" data-chunks="chunk-… chunk-…"`. Every document of the app says `data-chunks`,
  which is how start.js knows the wasm is split: `""` for a page that loads main alone, and for a
  path no page has, whose error page is main's (D-253), so a link out of it has its page's chunks
  in too.
- start.js asks for main and those chunks together; engine.js instantiates each chunk over main's
  exports (`{ main }`: it writes its functions into main's table and its data into main's memory)
  before the page hydrates (`Engine.load`'s `chunks`, `chunk`). A navigation's document, and one
  fetched ahead, has its chunks in before the engine is given it (`pageFor`).
- A chunk that can't be fetched is tried again; then, at a navigation, the browser loads the page,
  and at a first load the page stays as the server rendered it and the failure is said
  (`rocx:error`). Nothing waits for a chunk: a call through a place in the table whose chunk isn't
  in traps, and a trap inside a call into Roc is said as a crash is (`lateCall`).
  A fetch the browser itself aborts, as it does when the page is left while its wasm is still on
  the way, is no failure: the page's script ends there and says nothing.
- A navigation's document that names chunks, where the page loaded first named none (so the engine
  has no loader), isn't rendered: the browser loads it, and why is said on the console, once
  (D-253). A server whose manifest has no line for a page's number says so once on its log.
- The lines that do this are marked `//#split`, and `rocx build` leaves them out of the start.js
  of an app whose wasm is one file.

As it hydrates the document, the runtime:

- notes where the page is (`committed`). `Router.location!` reads it as a source, so what read it
  runs again when a navigation commits another location;
- gives the history entry a key and an index (`{ rocx: { key, index } }` in its state);
- takes over scrolling (`scrollRestoration` manual, each entry's scroll kept in `sessionStorage`, a
  reload's put back);
- listens on the document for clicks, `pointerover`/`pointerout`, keyboard focus, `touchstart` and
  `submit`, and on the window for `popstate` and `pagehide`.

### `<Lazy>`: a part whose code loads when it shows (D-254)

`<Lazy>` marks a part of a page, a component or any markup, whose code a split wasm keeps in chunks
of its own, loaded the first time the part renders. It is Solid 2.0's `lazy`, marked where the part
is used, as Roc has no dynamic import:

```rocx
<button on:click={|| set_editing!(Bool.True)}>Edit</button>
{if (editing!())
	<Loading fallback={<p>Loading the editor…</p>}>
		<Lazy><Editor source={source!} /></Lazy>
	</Loading>}
```

- **What it is.** rocx writes `<Lazy>…</Lazy>` as `Html.lazy(name, Box.box(|| { mark, children }))`:
  `name` is the part's name in the app (eight hex digits, a hash of its module and place), and the
  box is what the compiler erases (as a page's item is), so the part's code is reached through it
  alone. `mark` is `rocx:lazy part <name>`, a string nothing reads, by which the splitter finds the
  box's function (`split/src/pages.rs`'s `parts`). `Html.lazy` is an `if`'s part whose case asks for
  the part's code (`Host.part!`, `engine::lazy_part`): made once its code is in, waiting until then
  as a read waits.
- **What shows meanwhile** is the nearest `<Loading>`'s fallback, and a chunk that can't be had
  (tried twice, as a page's) fails the part into the nearest `<Errored>` (`Failed`, naming the
  part), whose retry asks for the chunks again. A `<Loading>` shows its fallback only as it first
  renders (Solid 2.0's): one already showing its children keeps showing them while a part inside
  waits. So a part that shows later, on a click, wants its `<Loading>` inside what shows it, as
  above.
- **The split.** A part is a unit of loading, as a page is: its code is what it reaches that no
  page reaches otherwise, in chunks of its own (at most three), and code it shares with a page is in
  a chunk both load. A page shows the parts its code opens, those main's code opens (a part in the
  root layout or the error page: every page's), and those its shown parts open. Its line of the
  manifest names, after its chunks, each part it may show with that part's chunks, a part whose
  code is in main or in the page's chunks with none: `chunk-a | 3fa2b91c:chunk-b,chunk-c
  5d0e7a21:`. The proof takes a reference to a part's box as a way in only where every page that
  may make it shows the part. A mark that isn't a box of that shape (a part the optimizer inlined,
  say) is left: its code loads with the page, and `split/`'s report counts it (`parts_left`). So
  is every part where the host can't load one (the module doesn't import `js_part`: a build that
  didn't see the app write `Html.lazy`). `rocx build` says how many parts it found (`split · 12
  pages, 2 <Lazy> parts, 7 chunks, main 953 KB`).
- **The bootstrap.** The server notes the parts a page rendered (`server::Render::parts`) and
  writes their chunks after the page's own (`data-chunks`), so start.js has them in before the
  page hydrates: a part the server rendered costs the first load what it did without `<Lazy>`.
  The parts the page may show, each with its chunks, are `data-parts` (`server.rs`'s `loads`). A
  document that names no page (a path no page has, D-253) names every part of the build
  (`pageless`), as its code, the error page in the root layout, is main's, which may show any.
  engine.js keeps them (`partsAre`) from the first document and each navigation's (`pageFor`).
- **In the browser** the engine asks the page (`Platform::part`, engine.js's `js_part` and
  `partIn`; web/host's `lazy` feature, which a build turns on where the app writes `<Lazy>`):
  where the page names no chunks for the part, or they are all in, the part renders at once;
  otherwise the chunks are fetched now and the answer comes back as a read's (`rocx_answered`, or
  `rocx_failed` with why). A part no document named is a mistake of the server's (a manifest of
  another build, say): it fails into the nearest `<Errored>`, saying so, rather than call into a
  place of the table that is empty. On the server, on a phone, under `rocx dev` and in an app
  whose wasm is one file (one page), the part renders at once.
- **A part the server rendered whose chunk can't be had** at the first load is a chunk of the page's
  load like any other: tried twice, then the page stays as the server rendered it, unhydrated, and
  the failure is said (`rocx:error`), as for a page's own chunk. It doesn't reach the part's
  `<Errored>`, as nothing of the page runs. So at a navigation in place: the chunks of a part the
  next page's document rendered are that document's, and one that can't be had has the browser load
  the page. A part that shows later fails into its `<Errored>`.
- **What it refuses.** `<Lazy>` takes no attributes (what shows meanwhile is a `<Loading>`'s), holds
  something (not `<Lazy />`, nor whitespace and comments alone), takes no function child, and isn't
  inside a `<NoHydration>`, whose code the browser never has. A module named `Lazy` is refused as
  rocx reads the app, as its tag would be rocx's.

### Which clicks navigate in place

A click navigates in place (engine.js's `clicked` and `linkOf`, then `nav::link`) when all of
these hold:

- the main button, with no modifier key, and nothing prevented it;
- on an `<a>` (an SVG one too) with an `href` and no `download`;
- no `rel` containing `external`, and no `target` other than `_self`;
- to this origin, under the base, at a path the route table has a page for (`nav::is_ours`);
- not just to another hash on this page.

Where the table lists no pages (a paged root's, D-226), any path at the origin under the base
counts (but another mounted tree's), and the engine asks the server whether it is a page as it
fetches its document: the request says `x-rocx-page: ask` (`nav::document_headers`). What isn't a
page answers the question and nothing else, before anything of it runs (204, `x-rocx-page: none`:
the generated router for an endpoint, the server's host for a file), and the engine has the
browser load it, once. So a link to an endpoint is never run by the pointer resting on it, and
runs once when it is followed. engine.js keeps the paths it learned are no page for the tab and
this build (`loadsOf`, in sessionStorage): a link to one is the browser's, not asked about again.
With no server to ask (a static copy), a file that isn't HTML is none by its headers, its body
left unread. A path nothing has answers with the app's 404 document, which is rendered in place.
`download`, `target`, `rel="external"` and `data-rocx-reload` skip the question.

`<html data-rocx-navigation="off">` turns it off. `"explicit"` limits it to links with
`data-rocx-link`. `data-rocx-reload` on a link, a form, a form's button or an element around them
leaves that one to the browser (D-124, SvelteKit's `data-sveltekit-reload`; `"off"` takes it back
for what is inside). A GET form to one of the app's pages is a navigation to its URL with its
fields as the query, by a link's rules.

A link, a GET form or `navigate!` to the page on screen (the same path and query, no hash) does
nothing (D-236, as Solid Router drops a write of where it is headed; `/a/` is `/a`): nothing fetched, nothing made
anew, the scroll and the history as they were. The click is still the engine's, so the browser
doesn't reload either. One to the page a navigation on its way goes to leaves that one going; one
to the page on screen while another is on its way lets that one go. A form's post and a
submission's redirect to the page on screen still go (D-119). For the server's data again, call
`Router.revalidate!`.

The app may start navigations on its own (`<Navigate>`, `navigate!` in an effect, a read's
redirect, a handler's `navigate!` with no pointer or key of the visitor's before it), but twenty in
a row, each within a second of the page before arriving, is taken for a
loop (D-238: two pages sending each to the other), as a browser stops a server's redirects after
twenty: the next isn't gone to, and the console says so. A link, a form, back or forward, the
visitor pressing a pointer or a key, or a page's script navigating (`runtime.navigate`, its own to
bound) starts the count again.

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
   (`accept: text/html`, `x-rocx-navigate: 1`, which the server reads as `Server.intent`'s
   `Navigate`; one wasm holds every page's code). The last 8 pages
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
7. **Settle.** The scroll (the top, the hash's element, or the entry's kept scroll; a hash whose
   element isn't there yet is scrolled to as it comes, as a browser keeps looking while a page
   loads, until the visitor scrolls or acts, or ten seconds: engine.js's `waitForHash`, D-238); the focus (an
   `autofocus` element, the hash's target, or the start of `<body>`, given a `tabindex` it later
   gives back); a live region of the host's announces the title; `rocx:navigated` is dispatched
   (`{ url, ms }`; `rocx:navigate` was dispatched as it started); then the effects run.

**View Transitions.** With `<html data-rocx-transitions>`, where `document.startViewTransition`
exists and reduced motion isn't asked for (engine.js's `transitionsWanted`), the commit, the
regions and the scroll run in the transition's update; the focus, the announcement and `rocx:navigated` come
once it is done.

### Kept levels (phase 2)

`Generated/Root` (and `Generated/Paged`, the browser's root in an app with two or more pages, with
the same keys) renders the root layout (the root computation: the document) around the levels
below it. Each layout and the page is a **level**: a keyed part (`Html.switched`, the
`{"t":"show"}` node), keyed by its file and its own params, on a memo of the location. A
navigation makes anew the levels whose key changed and keeps the rest. The root runs again only
when the root layout read the location once, or the same page is navigated to again by a
guard's document (`remake_root`; a link to it does nothing, D-236), but not when a submission's answer brings the page it is on back (D-119): that page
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
the chunks of the wasm it names, D-226, instantiated before the entry resolves), so a navigation
and a prefetch share it.
`prefetch(url)` asks with `x-rocx-navigate: preload` (`nav::document_request`; `Preload` to
`Server.intent`, so a middleware that counts views can leave it out) and a low priority,
quietly: one that fails, or is of another build, is dropped. A link (by `linkOf`, the click's own
rules) is prefetched when:

- the pointer rests on it for `Engine.REST` ms (65; `hovered`);
- the keyboard focuses it (`:focus-visible`; a click focuses its link too);
- it is touched;
- it comes into sight, where `data-rocx-preload="viewport"` is on it or above it (`watchSight`: an
  `IntersectionObserver`, plus a `MutationObserver` for links added later, only while the page has
  such a link).

The nearest `data-rocx-preload` decides; `off` means never. A link that changes the query alone (a
filter's, a range's) is never fetched ahead: it is navigated in place, with no document
(`nav::document_request` answers nothing for it).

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
  stopped has been decided: a navigation to its URL with its options, forced for
  `leave.retry!(Force)` (Solid's `retry(true)`) and asked again for `leave.retry!(AskAgain)`.

**Back and forward.** Each history entry's state is `{ rocx: { key, index } }`, the index one more
for each entry pushed. The browser makes its own entry for a hash on the page (a link to `#x`), with
no state: on its `hashchange` engine.js has the engine add it to its history too (`nav::hashed`,
D-238) and writes its index into it. Back or forward between two entries of the page on screen
fetches nothing and makes nothing anew: the scroll goes where that entry was. So `nav::popped` knows how far
it went (`delta`). The address has changed already, so a leave stopped there has the browser go back
the other way (`history.go(-delta)`; the `popstate` that makes, `restoring`, is passed over), as
Solid Router does; the page never changed. Its retry goes `history.go(delta)` again with the
listeners passed over (`forcing`) while the page is on the entry it was left from, and otherwise
navigates to its URL. An entry the engine didn't index isn't asked about: the page at its address is
shown, in place, unless it is the page on screen (`nav::unknown_entry`).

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
- Frames aren't an element's event: `on_frame!(|ms| …)` is a hook in the component's body
  ([Frames](#frames-d-183)). `on:frame.ms` is refused with what to write.
- `on:viewport` (`Html.on_viewport`) gives an `Html.Viewport` (`top`, `left`: how far it is
  scrolled; `width`, `height`: what shows inside its borders; whole pixels): once the element is on
  the page, then each time it scrolls or changes size, at most once an animation frame and only
  when one of the four changed (a scroll listener and a `ResizeObserver`, taken off with the
  owner's cleanups). The server measures nothing, so render a first view both agree on, and let
  the measure replace it.
- `on:inview` (`Html.on_in_view`, D-198) gives a `Bool`: whether any of the element is on the
  screen, once it is on the page, then each time that changes (one `IntersectionObserver` for every
  such element; a box that scrolls and clips it counts). A section's fade-in, a video paused off the
  screen, the next page of a list as its end comes into view. Solid Primitives'
  `createVisibilityObserver`.
- `on:passing` (`Html.on_passing`, D-198) gives an `Html.Passing`: how far the element has gone
  through the screen as the page (or a box it is in) scrolls, shares from 0 to 1 in
  ten-thousandths. `through` runs from its top coming in at the bottom (0) to its bottom going out
  at the top (1): a parallax, a reading bar. `within` runs while it covers the screen, from its top
  at the top to its bottom at the bottom (for one shorter than the screen, while all of it shows,
  from its bottom at the bottom to its top at the top): a tall section whose sticky content changes
  as it scrolls. Once it is on the page, then at most once an animation frame while anything
  scrolls or the element or the window changes size, and only when a share changed. A spring or a
  glide over it is the app's, with `on_frame!` in an effect.

  ```roc
  (goal!, set_goal!) = create_signal!(0.0)
  <section class="story" on:passing={|passing| set_goal!(passing.within)}>…</section>
  ```

  Neither runs on the server, and neither is `<Window>`'s or `<Document>`'s. On a phone, rocx-native
  works them out from its layout, the scroll of each scroll view above the element and the screen's
  (which each shell tells it, D-198).
- `on:pointermove.point` (`Html.on_point`) gives an `Html.Point`: shares of the element's box (`x`,
  `y`, 0 to 1, to thousandths). A move (`pointermove`, `mousemove`, `touchmove`) runs it at most
  once an animation frame, with the latest place. On `<Document>` and `<Window>`, shares of the
  viewport.
- `on:wheel.turn` (`Html.on_turn`, D-227) gives an `Html.Turn`: how far the wheel turned over the
  element since the last frame, in CSS pixels (`dx` to the right, `dy` down; a mouse's notch is
  about 100, a trackpad's swipe many small ones, a pinch `dy`), and where the pointer is (`x`, `y`,
  shares of the element's box as a point's). At most once an animation frame, the frame's turns
  added up. The handler has the wheel: the page doesn't scroll while the pointer is over the
  element, so it belongs on what a turn moves or zooms (a chart, a map). A phone has no wheel, and
  nothing runs there.

  ```roc
  <div class="plot" on:wheel.turn={|turn| if turn.dy < 0.0 zoom_in!(turn.x) else zoom_out!(turn.x)}>…</div>
  ```
- `on:visibilitychange.visible` (`Html.on_visible`) gives whether the page shows
  (`document.visibilityState` isn't `hidden`).

### `<Document>` and `<Window>`

`<Document on:keydown.Mod+K={open!} />` puts handlers on the whole document; `<Window on:resize={…}
/>` on the window. They are written as an element's are. rocx writes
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

- The page gives the function as `Engine.load(source, { asks: { "storage.get"(arg) {…} } })` or on
  `window.rocxAsks`; a plugin's script registers its own there (packages/device's `local.get` and
  `local.set`). It is given the argument parsed and `{ under }`, as an effect is, and what it
  returns is written back as JSON (`js_ask`, the answer in the result buffer). A function that
  returns nothing (`undefined`) is unanswered.
- Anywhere: a handler, an effect's apply, a component's body, a memo. Nothing tracks it.
- A name nothing answers is said once on the console (with the plugin whose script would answer
  it); a function that throws is said, and unanswered.
- The server's render has no page: everything is unanswered there. So reading what the device
  keeps while the page hydrates would make the browser's first render differ from the server's
  (a `Mismatch` where a branch or a row differs). Ask after it, in an effect's apply
  (`on_settled!`), as packages/device does.
- On a phone the shell answers by the same names (AGENTS.md, "Ecosystem packages on every target").
- Names beginning with `rocx:` are rocx's own questions, answered by engine.js (`builtinAsks`) and on
  a phone by rocx-native, never by a page's script. `rocx:languages` is `Browser.languages!` (D-164):
  the person's languages, most wanted first, as BCP 47 tags (`navigator.languages`; a phone's
  system's), for an app with no server to pick its language by, as a server reads
  `Accept-Language`. None in the server's render; ask in `on_settled!`, as packages/intl's
  `Language.device_store!` does (D-247).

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

- `drag:data={[{ type, value }, …]}` (`Html.drag_data`, or computed) is put on the drag as dragstart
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

The values of `on:viewport`, `on:passing`, `.point`, `on:wheel.turn`, `.data` and `.files` reach
a handler as records the engine reads from what the front end said (numbers between commas, JSON):
`Host.event_viewport!`, `event_passing!`, `event_point!`, `event_turn!`, `event_drag_items!` and
`event_files!` (D-233). No app's Roc parses them, which matters in an app of several pages: its
pages are boxed for the split (D-226), so the compiler can't tell which events a page uses, and
every one's handler is in the wasm.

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
- An element whose transition moves it (a `fly`, a `scale`, a `grow`: a hidden style with
  `translate`, `scale`, `rotate`, `transform`, `offset-*` or a custom property) is no scroll anchor
  while it plays, as a gliding one isn't ([Moves](#moves-transitionmove-d-031)); one that only fades
  stays one. Gecko measures its anchor with its transform: a page scrolled to a row flying 40 px in
  or out scrolled, at its next change, by as far as the row had flown meanwhile (27 px halfway in,
  13 px halfway out).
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
- While it glides, an element is no scroll anchor (`overflow-anchor: none`), so the browser keeps
  something that stands still in place as the page changes. Its own value (an inline one; a
  stylesheet's is never touched) is put back when the last animation moving it ends, so one that
  glides while it flies in anchors again once both have (engine.js's `unanchor`, which
  [transitions](#transitions) that move an element share). Gecko measures its anchor with its
  transform: a page anchored on a gliding card scrolled, at its next change, by however far the
  card had glided meanwhile, and that change's glides started that far off.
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
| `frame`, `effect`, `apply` | an `on_frame!` handler ran (its `node`: its component's first element); a call of the page's own function; an effect's apply |
| `submit`, `submitted`, `revalidate` | a submission sent and answered; a result reading the page's reads again |
| `glide` | an element moving |
| `subscribe`, `unsubscribe`, `connect`, `hello`, `replaced`, `dropped` | the channel hub |
| `navigate`, `navigated`, `transition`, `leave`, `remade` | navigation in place |
| `warn` | a dev build's read-made-once warning |

## Phones (`native/`)

The same platform runs on a phone (an experiment: `rocx dev --android`, and iOS on the simulator).
The app's module is built as a browser's is (`AppWasm.roc`, D-279), and the phone's native host runs it in an
interpreter (D-267), over a module of its own (`native/module`) in the place of the engine's wasm:

- `engine/` (rocx-engine): the same hosted functions and engine as in the browser (D-158). A phone
  records no ops: it reads the engine's document itself.
- `native/core` (rocx-native): what a phone has beside the engine. After each flush it projects the
  engine's document onto native views (CSS, Taffy's layout, motion, SVG) and sends what changed as
  one batch of view ops (`native.rs`); it runs the app's module (`machine.rs`); and it is the engine's `Platform` on a phone (`Phone`:
  requests over its own HTTP client with a cookie jar, streams, timers, each on a thread of its own).
- `native/android`: Android's shell. Kotlin applies each batch of view ops to Android views in one
  JNI call, and sends the views' events back. The dev client (`rocx dev --android`) is the same,
  with no app in it: it fetches each build's module.
- `native/ios`: iOS's shell, in Rust and objc2: the same view ops applied to UIKit views, text by
  CoreText, frames by the display link (`rocx build --ios`, `rocx run`; the simulator only).
- `native/mac`: runs an app as a phone would, on the Mac, with a recording renderer in place of
  the phone's views, printing the screen after each step. The conformance suite drives it.

A phone mounts from nothing (it has no server nodes to claim), fills each `<NoHydration>` from the
page's document (`nav.rs`'s `fill_regions`), and covers part of CSS (`native/README.md`'s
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

**`test/platform.test.mjs`** builds the test app (`test/app`, in rocx) several ways: the profile
from the dev backend and optimized (`--opt=size`), mounted from nothing (`main.roc`), and each
`*_app.roc`, an app whose root is one of the `.rocx` files, as a test needs it. Most tests render a
page as the server would, from the answers a scripted server gave, hydrate it strictly in a
browser, then click and type. They cover loading and failures; control flow and rows; names markup
can't have; `<Repeat>` and `on:viewport`; `on:inview` and `on:passing`; props; static holes and untracked reads; effects and
timers; a value read by parts; server reads; documents; the docs' demos; titles and the head;
forms, actions and optimistic values; channels; drags and glides; transitions; keys; and memory (no
allocation left behind after many runs that waited). Each test's name says what it checks:
[Quick start](#quick-start) runs one suite, or the tests whose names match.

**`test/navigation.test.mjs`** (D-040) runs `test/nav`, an app of routes: a layout with links of
every kind, a guarded page, a shop whose layout is keyed by its own param, pages that read the
query, one that renders `<Navigate>`, and a page of forms whose submissions nothing reads. Its
server half renders each document with the engine's server mode (`renderToString`, in the test
build's wasm), and a scripted server serves them, slowly, redirected, refused or crashed when told
to. It checks that a click renders the next page without a load, the same as a load renders it;
what is left to the browser; prefetch; View Transitions; navigating from code; history;
`is_routing!`; falling back to a load; `use_before_leave!`; lifecycles; all of it again under a
base path (`/rocx/`); kept levels and the query in place; the ways out of an error page loaded
first, a 404's and a failed page's (D-253); and forms to the app's endpoints and what follows them
(D-095, D-117 to D-122, D-124). The suite runs three times, on each of an app's roots (D-226): the
paged one, the one with the route table, and the paged one with its wasm split by page, served
with its chunks. The split one adds the loader's tests (a page's chunks asked for with main, a
navigation's and a prefetch's in before the page is, a chunk refused, a call into a chunk that
isn't in) and the `<Lazy>` parts' (D-254: a part the server rendered loaded with the page and
hydrated, one shown on a click asked for then, behind its `<Loading>`, and one whose chunk can't be
had failing into its `<Errored>`, whose retry loads it), and before the browsers the render check
runs in Node: every page of the app rendered
from main and its own chunks alone is, byte for byte, what the wasm in one file renders. Links to
what isn't a page (an endpoint that counts its calls, a file, an endpoint that redirects away) are
`test/e2e.test.mjs`'s, at the repo's root, against a real server.

The docs site's own tests (`site/test/`) run the site on the native server and compare each page
with the site's browser half rendering it in Node (the same engine, in wasm), byte for byte outside
its `<NoHydration>`s. `just test-site` runs them, and `just test-web` this platform's.

## Not yet

- **What the browser downloads** (D-158): the engine in every app's wasm, 79 to 125 KB more with
  brotli than runtime.js was, after the size work (examples/hello 135.0 KB against 56.0, the docs
  site 493.5 against 368.3), and 12 KB more since the engine is built for speed in it (D-205:
  hello's wasm 143.6 KB with brotli, where built for size it is 131.4). On 2026-12-04 hello's wasm
  is 144.9 KB with brotli (509.7 KB raw): 3.7 KB less than the day before, as the engine no longer
  formats anything with `Debug` in a browser. A pass of Binaryen's `wasm-opt` over a release's wasm
  (`-Oz`, `-O3`; hello's and the docs site's) takes 0.3% off, so `rocx build` runs none.
  js-framework-benchmark's run of 2026-12-07, beside the other frameworks: CPU 1.46x the fastest
  (1.68x on runtime.js), but the page's download 181 KB with brotli (67.7 on runtime.js), ready to
  use cold 853 ms (262), most of it the benchmark's server compressing the 600 KB wasm as it sends
  it, and the first paint 78 ms (30; why it is later isn't known yet). Updating every tenth row is
  22.4 ms by its mean, 15 by each round's median (a few samples much slower than the rest). Wasm
  memory grown by a page isn't given back (a wasm's memory can't shrink): a thousand rows of that
  benchmark take 6.6 MB of it over the page's 1.9, and making and clearing them again and again
  takes no more (D-196).
- **The wasm split by page** (D-226) is cut at pages and at `<Lazy>` parts (D-254): a layout's code
  is in main or in its pages' chunks, never a download of its own, and a page's start is its item of
  the list, not smaller. A `<Lazy>` part loads when it first renders, never ahead (Solid's
  `preload()`), and one the server rendered loads with the page, before it hydrates: the page
  doesn't hydrate without it (selective hydration, TODO.md). An app with a part has 4 KB more in
  main (1 with brotli), and a part of a few kilobytes saves little: the merges are greedy, so giving
  one page its parts can move other pages' small pieces (D-254's "Measured": in web/test/nav the
  parts page's first load grew; in test/static's app, /about's shrank by 10 KB). A chunk is
  compressed alone, so every file of an app together is more than its one wasm was (the docs site:
  720 KB with brotli against 648). Binaryen isn't run over the pieces. A link the build can see
  points at an endpoint or a file still asks the server whether it is a page (once a tab, then
  remembered). `rocx dev` builds one file, so a dev build doesn't show what a page loads. An app of
  several hundred pages can't be built specialized on a 32 GB machine, split or not (the compiler's
  memory: TODO.md).
- **Files a handler is given** are kept by their `blob:` URL, the newest 256, not let go of with
  their owner as runtime.js did.
- **Navigation in place** (D-040): a query that only server-rendered markup reads (a
  `<NoHydration>` listing results) doesn't follow a change of the query in place, since the
  browser has no code for it. (A page-wide "fetch my document on every query change" can come if
  an app needs one.) `use_before_leave!` can't hold a navigation while it waits for the server: a
  listener decides from what the page has. Solid Router's `state` option isn't kept with an entry
  (§6.1).
- **Solid 2.0's stores** (D-053 had `createStore`; D-171 took it out): a signal and a memo of each
  part do what a store's reads do (`createStore(fn, seed)` and `createProjection` are memos too;
  a new list written whole, and Roc's record update, do `reconcile`'s and `storePath`'s work). A
  write computes every memo of the value again, where Solid's touches only the paths written: four
  hundred take about half a millisecond a write (measured in D-053). Within a row, a changed item
  runs all of the row's holes that read it; a row that wants finer reads its item through memos
  (`done! = create_memo!(|| todo!().done)`).
- **The dev warning sees only calls of accessors** in a component's body (`count!()`, a prop's
  getter). One a helper makes (`total!(items)`) isn't reported, nor one at the top of a `.map`'s row
  (made once too).
- **The rest of Solid Router's actions and Solid 2.0's optimistic values:** `createOptimisticStore`;
  `.with` is the form's URL's query (`Endpoint.url_of(toggle.with_query([{ name: "id", value: id }]))`), and an
  action's values are bound by a closure instead; a revalidate key is a URL or the start of one, not a query's name and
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
