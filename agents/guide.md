# Working on a Roc Solid app

A guide for coding agents (and people) working on an app built with Roc Solid and its command,
`rocx`. It ships with each version, so it describes the one at `.rocx/`, which the app builds
with. It says how an app is laid out, the rules that keep it working, and where the details are:

- `.rocx/web/README.md`: components, reactivity, forms, navigation, the browser's runtime;
- `.rocx/server/README.md`: endpoints, the database, settings, plugins, live data, running;
- `.rocx/packages/<name>/README.md`: each package in short (auth, jobs, email, file-storage, ai,
  testing…): installing it, the settings it reads, the route files it wants and its main API, with
  a link to its page on the docs site (`/ecosystem/<name>`), which has the rest;
- the platform's modules, `.rocx/server/platform/*.roc`: every function's comment says what it does;
- `.rocx/DECISIONS.md`: why each API is as it is, by the numbers the READMEs cite (`D-170`);
- the docs online, https://roc-solid.github.io/, which describe rocx's master, often ahead of the
  app's version: the bar at the top says which (`rocx 2026.11.29`, or how many changes after it).
  Where they and `.rocx/` disagree, `.rocx/` is right for this app.

`rocx agents` writes a short block of these rules into the app's AGENTS.md, and rewrites it when
rocx changes. Write the app's own notes outside that block.

## What's where

| Path | What it is |
| --- | --- |
| `main.roc` | The program: `App.program({ init!, plugins, … })`; the database it names (SQLite's `data/app.db` unless it says otherwise) |
| `routes/` | Pages (`+page.rocx`), endpoints (`+server.roc`), layouts (`+layout.rocx`), the error page (`+error.rocx`), middleware (`+middleware.roc`), a package's route tree mounted here (`+mount.roc`) |
| `components/`, other folders | `.rocx` components and plain `.roc` modules, imported by relative path |
| `migrations/*.sql` | The app's tables, run in order at start, each once |
| `static/` | Files served as they are, at `/<name>`; one your markup names is kept for good by its content's hash (below) |
| `android/` | Optional: Kotlin "phone halves" for page scripts the Android host can't run (an experiment) |
| `Generated/` | Written by rocx (routes, `Api`, `Paths`, `App`, styles): never edit, never commit |
| `components/*.roc` beside a `.rocx` | Written by rocx from the `.rocx`: edit the `.rocx` |
| `.rocx/`, `.rocx-version` | The rocx the app builds with (a link, not committed), and its version (committed) |

### Files in `static/`

Write a file's plain address in markup: `<link rel="stylesheet" href="/theme.css" />`,
`<script src="/menu.js">`, `<img src="/logo.svg" />`. `rocx build` writes its content's hash into it
(`/theme-0123456789abcdef.css`), so browsers and CDNs keep the file for good and a deploy that changes it
gives it another name. Never put a hash or `?v=` there yourself. What a stylesheet names (`url()`,
`@import`) and a script imports (`import … from "./part.js"`) gets its hash the same way.

An address that Roc computes, or passes to a component, isn't seen in the markup. Take it from
`Generated/Files`, which has a definition for each file (`static/img/logo.svg` is `img_logo_svg`), so a
file that isn't there doesn't compile:

```roc
import ../Generated/Files

<img src={if (dark!()) Files.img_logo_dark_svg else Files.img_logo_svg} alt="Acme" />
```

A link to a file (`<a href="/report.pdf">`), an address in a script's own strings (`fetch("/data.json")`) and
one written in a Roc string keep the plain name. That is correct too: the browser asks each time whether the
file changed. Under `rocx dev` every name is plain.

## Commands

- `rocx dev`: serves the app at http://localhost:8080 under `--dev`, rebuilt and reloaded as you
  save, its SQL checked after each start. It passes the folder's `.env` to the server, and
  listens on its `PORT` (`--port` wins); it warns when the `.env`'s `ORIGIN` or `PUBLIC_URL` is
  this machine at another port. When another server has the port, it asks at a terminal whether
  to use the next free one; off a terminal it stops and names a free port to pass as `--port`.
  A failed build shows its errors over the open pages too; a change under `static/` reloads them;
  saving the `.env` restarts the server. One `rocx dev` per app: a second in the same folder exits
  at once, naming the first, so use the one already running. `--lan` serves this network too, and
  prints its address. `--https` serves over HTTPS with a certificate mkcert makes (it needs mkcert,
  and `mkcert -install` run once; `--tls-cert F --tls-key K` take your own); a browser's `http://`
  to that port is sent to `https://`, and an `ORIGIN` in the `.env` should say `https://` then.
  `--android` sends each build to the Android dev client too, on a phone or
  an emulator over adb (with `--lan`: a phone on the same Wi-Fi); an experiment, it needs the
  Android SDK and Java (Android Studio has both).
- `rocx run`: the `.apk` or `.app` that `rocx build --android` or `--ios` made (an experiment; iOS's
  from a clone of rocx), installed and opened on an emulator, a phone on USB or the booted simulator;
  `--path /login` for a page, `--device` when several run.
- `rocx check`: rocx's own checks (among them, no `Html.source_text` in hand-written Roc), then the
  compiler on the server's program and the browser's; each problem is reported at its `.rocx`
  line. Exit 1 on an error, 2 on warnings alone. Run it before saying a change is done. `rocx check --sql` checks the SQL against the app's engine
  (`rocx check --sql -- --env-file .env` for the settings in `.env`).
- `rocx check --fix`: after `rocx upgrade`, rewrites in place the app's code that uses what the
  new version removed, where the move is mechanical (a renamed import or call, a package that
  moved, the header too, `key??={…}`), prints each file and line it changed, then checks. Make by
  hand what it still names, with the message's new form; never bring a removed API back.
- `rocx test`: the app's `expect`s, then its tests that do things (`Test.define`: requests, the
  database) and its components' stories, each asked for as a page, in its own server.
  `rocx test --browser` opens each story's page in Chromium's headless shell too: as it loads and
  hydrates, and for two frames after, it must hydrate strictly, with no error or warning on the
  console and nothing on `rocx:error` (it needs Chromium: `$CHROME`, or
  `npx playwright install --only-shell chromium`). Browser tests that click and type use
  packages/testing from Node; a browser test is written once and runs in Chromium and in Gecko
  (`eachEngine`).
- `rocx fmt <paths>`: formats `.roc` and `.rocx` files; `--check` only reports.
- `rocx lsp`: a language server for `.rocx` files, for an editor (VS Code's extension starts it).
- `rocx routes`: every route with its methods and the middleware around it; `--server` lists only
  the endpoints, `--client` only the pages.
- `rocx build`: the release in `dist/`; `--image` a container image; `--static` plain files; `--android` and `--ios` a phone's
  app (an experiment: Android's needs the Android SDK and Java, iOS's a clone of rocx's repository and Xcode);
  `--out` puts it elsewhere. A phone's app reads `mobile.properties` beside `main.roc`, `name=value` lines:
  `id`, `label`, `version` (`1.2.0`), `icon` (`icon.png`: square,
  512 pixels at least), `origin` (its server, `https://…`, or `none`: a phone needs the address, as the app's
  URLs are relative), `updates`, `google`; flags win over it. `updates=/updates` builds an app that takes updates
  over the air from its server, and `--android --update` writes one into `static/updates` (signed with
  `ROCX_UPDATES_KEY` in the `.env`). `ROCX_ANDROID_KEYSTORE` (base64) and `ROCX_ANDROID_KEYSTORE_PASSWORD` in
  the `.env` sign the APK with the app's own key, which it needs before anyone installs it. `--android --aab` makes
  an app bundle for Google Play, signed with that key.
- `rocx generate`: writes `Generated/` and the `.roc` beside each `.rocx` without building, for
  editors; `--client <dir>` writes the browser's copy of the app too.
- `rocx agents`: rewrites the rocx block in AGENTS.md (this guide's summary).
- `rocx upgrade [version]`: moves the app onto the latest release (or the one named), and says
  where the notes of the releases it moved past are. Read them: each lists what it took away, with
  what to write instead, and the decisions made. Then `rocx check --fix` (above), and `rocx agents`
  when `rocx check` says the AGENTS.md block is the old version's. Commit `.rocx-version`.

## Routes

- A folder is a path part; `[id]` is a param; `(name)` is a group, which adds nothing to the path
  and gives its files a `+middleware.roc` and a `+layout.rocx` of their own.
- **A path is a page or an endpoint, not both** (every build refuses a folder with both). A page's
  data and its forms' actions live at the same path under `routes/api/`: the page
  `routes/lists/[id]/+page.rocx` reads `routes/api/lists/[id]/+server.roc` (`Api.get_lists_id`:
  an endpoint's name in Api is its method and its path, a leading `api/` left out) and its forms
  post there.
  Endpoints whose URL is fixed by someone else (a webhook, an OAuth callback, `/.well-known/…`)
  stay where their URL must be.
- Params are `Str` unless a type says otherwise: a handler's `params : { id : I64 }`, and a page's
  own `Params : { id : I64 }` alias. Nothing is read across folders, so a page and its endpoint
  under `api/` each say the type. A path part that doesn't read as its type is a 404 before
  anything runs.
- Links use `Paths` (`Paths.lists_id({ id: id })`), which rocx writes from the routes: a wrong param
  doesn't compile.

## Endpoints

A `+server.roc` has a handler per method: `get!`, `post!`, `put!`, `patch!`, `delete!`; `events!`
for a stream of events; `channel!` for a live channel. Every handler is annotated; rocx copies the
types into `Generated/Api`, the contract both programs use, so an annotation it can't read, or a
type defined in the route file itself, is refused (put the type in a module of its own).

```roc
get! : { request : Server.Request, params : { id : I64 }, context : Gate.Member } => Try(Report, Endpoint.Refusal)
post! : { request : Server.Request, params : {}, context : Gate.Member, body : { name : Str } } => Try(Str, Endpoint.Refusal)
```

- `Ok(value)` is sent as JSON. A refusal is `BadRequest(why)`, `Unauthorized`, `Forbidden`,
  `NotFound`, `Conflict(why)`, `Status(code, why)`, `Json(code, json)` (a form's issues) or
  `Failed(why)`: something that failed on the server's side (a query, a service). Its why goes on
  the server's log with the request's path, method and route, and the client gets a plain 500
  (`Internal server error`), since a database's text can name the app's tables, columns and
  values. A database's errors are refusals as they come: `?` a query (or a store function, whose
  errors are `Db.Problem` or part of it) in the handler, `note = Store.note!(id)?`; `NotFound` is a 404, `DbErr` and
  `BadRow` are logged as `Failed` is. Don't write a mapper. A handler that makes its own answers (a
  route's `respond!`) answers `Server.failed!(request, why)`, which does the same.
- A response of its own is `Server.response({ status, type, headers, body: Text(…) })` (or
  `Bytes(…)`); every field may be left out (200, no type, no headers, empty text).
- `request.method` is a tag (`Get`, `Post`, … `Other("PROPFIND")`): match it, and write
  `Endpoint.not_allowed(request, [Post])`. `Server.method_name(method)` is for log lines.
- **An answer of its own**: a handler whose every success is a response it makes (a file, a
  redirect that sets a cookie, text a service fetches) is annotated
  `=> Try(Server.Response, Endpoint.Refusal)` and answers `Ok(Server.redirect(…))`. Its typed
  client reads nothing: pages link to it or post forms to it. A handler that answers JSON but
  sometimes a response of its own (a result with a cookie) keeps its type and answers those with
  `Err(Answer(response))`.
- `body` is read from JSON or from a form's fields by its type; `post_body = …` in the route file
  names rules that check it (packages/forms), refused with the issues before the handler runs. A
  typed call to such an endpoint (`send!`, `use_action!`) sends the record as the form's fields,
  written back by the form, so name each record field as the form field it holds. A form with a
  `.map` or `.try_map` has no way back: its call goes as JSON, which the same rules read, and the
  console (or the server's log) says which field. A choice's and a constant's values are written as
  JSON (`Form.choice`, `Form.always` need `Json.Encodable`): make them tags, not a nominal type
  (`:=`). Rules of the app's own for `Endpoint.checked` have `parse`, `write` and `json_schema`.
- The `##` comment above a handler is its OpenAPI description, and its first sentence its summary:
  start it with what the endpoint does, `## POST /notes: a new note.`
- `respond!` answers every method by hand (an MCP server, a proxy): reach for it only when the
  methods above can't say it, since it gives up the contract and rocx's 405.
- Code that calls an endpoint on the server (a job, an MCP tool, another route) sends its contract,
  `Api.post_x(params).send!(arg)`: it goes through the endpoint's middleware, in-process.

## Middleware

- `routes/+middleware.roc` is the app's, around every request. A `+middleware.roc` in a folder
  wraps the pages, endpoints and channels in that folder and below it, outermost first, each given
  what the one around it handed on. A handler's `context` type says what it needs, and only
  compiles behind middleware that provides it.
- Put a guard on a group: `routes/(members)/+middleware.roc`, with the members' pages and their
  `api/` endpoints inside `(members)/`, and public pages outside.
- A route file never names middleware; rocx refuses one that does.
- `Middleware.make(|request, context, next!| …)` makes one; `a.then(b)` chains two.
- `Middleware.when(|request, context| …, guard)` runs `guard` only where the predicate (which may
  look things up) says: `Middleware.when(|request, _| Server.changes(request), limit)`. Use it
  rather than an `if` around `Middleware.run!`.

## Pages and components

- A `.rocx` file is a Roc module with markup in it. A page has `view! = |{ params, .. }| …` and
  may have `meta = { title: … }`. A component is a type with a block, `Card := [].{ … }` (a file
  may have several), that has `view` (pure: markup from its props), or `view!` when it makes signals
  or memos, reads a context or reads an endpoint. Write its type above it, its props:
  `view : { title : Str } -> Html`, `view! : {} => Html` (rocx refuses a view without one). A
  `Props := { … }` type is optional, for defaults (`title : Str ?? ""`): `view : Props -> Html`. `<Card …>` names such a type; a plain function is called in a hole,
  `{card({ title: t })}`, never written as a tag.
- Holes: `{x}` shows text, a number or markup, by its type.
  `{...items.map(|item| <li key={item.id}>…</li>)}` shows a list. `{if …}` and `{match …}` in a
  hole make a part that's made again only when the branch changes.
- **Key every row of a list that changes by a stable id** (`key={post.id}`; `key={i}` with
  `map_with_index` for rows by position). A changing list without keys is refused.
- Attributes: `name={expr}` by its type (text, a number's digits, or a `Bool`: bare while true,
  left out while false, as `disabled={busy!()}`), `name??={str}` (left out when empty),
  `class:name={bool}`, `style:--var={str}`, `on:click={handler!}`. An `aria-*` attribute (and
  `draggable`, `spellcheck`, `contenteditable`, `translate`) takes text, never a `Bool`:
  `aria-pressed={if (on!()) "true" else "false"}`. No inline `onclick="…"`, no
  `style={…}` computed whole, no `@click`, `bind:value` or `use:`: rocx refuses them and says what
  to write.
- A `view!`'s props are getters: it reads the newest value where it uses one. A pure `view`'s are
  values, and its call is made again when one changes (pass `name!={…}`, an accessor, to keep its
  elements). Components run once; holes and effects run again as what they read changes.
- Where an element is on the screen: `on:inview={|shown| …}` (whether any of it shows: a fade-in, a
  video paused off the screen) and `on:passing={|passing| …}` (`Html.Passing`, how far it has gone
  through the screen, 0 to 1: a scroll-told section, a spring over it with `on_frame!`). Neither
  runs on the server: render what shows before it is seen.
- `<style>` in a component is scoped to it. `transition={Transition.fade}` (`import pf.Transition`)
  animates a row or a part as it comes and goes.
- A heavy part shown later (a dialog, a tab, an editor behind a button) goes in `<Lazy>…</Lazy>`:
  `rocx build` keeps its code out of the page's first load and loads it the first time it shows.
  Put its `<Loading>` inside what shows it, `{if (open!()) <Loading fallback={…}><Lazy><Editor
  /></Lazy></Loading>}`: a `<Loading>` already showing keeps its children while the part waits.
  A part in the first render saves nothing, and a small one little.
- To compare designs, a component with `view!` may hold others beside it: `<variant name="Behind">`
  blocks in its block, each with a `view!` of the same props and a `<style>` of its own (the
  component's top `<style>` is its own `view!`'s alone). A dev build shows a "Variants" button in
  the page's corner that switches each in place; `rocx build` refuses a component with variants, so
  keep the one picked (its `view!` and `<style>` in place of the component's) and delete the rest.

## Data and reactivity

- `create_signal!`, `create_memo!`, `create_effect!(compute, apply)`, `untrack!`: Solid 2.0's,
  in Roc (`import pf.Solid exposing [create_signal!, create_memo!, …]`). A read (`count!()`) is
  tracked in a hole, an attribute, a memo or an effect's first function. In a component's body it
  is read once (`untrack!` says that is meant); in a handler it is the current value.
- A memo compares its new value with its last by `==`, and an equal one tells no one, so its value
  must be data: no functions, no markup (compute those in a plain function).
- A signal's setter compares too: given a value `==` the one it has, it does nothing, so don't guard
  a setter with your own `if`. A signal of a value that holds a function (a timer's `clear!`, a
  `Leave`) is made by `create_signal_with!(value, { equals: Never })`.
- What moves each animation frame: `on_frame!(|ms| …)` in the component's body (frames for as
  long as it lives), or `create_effect!(moving!, |on| if on { on_frame!(|ms| …) })` with `moving! =
  create_memo!(|| drawn!() != goal!())`, so a page where nothing moves asks for no frames. There is
  no `on:frame` attribute. Timers are `set_interval!` and `set_timeout!`; each stops with what
  started it. An interval only while something holds (polling while a job runs) is started the same
  way, `create_effect!(busy!, |on| if on { _ = set_interval!(2_500, || refresh!(job!)) })`, never a
  timer that checks a flag on every tick.
- A page reads its data with `Api.get_x(params).read!()` inside a memo. While the server renders,
  the read is answered in-process and the answer travels with the page, so hydrating fetches
  nothing. A refusal fails the read for the nearest `<Errored>`, whose fallback
  (`|failure, retry!| …`) is given it as a value: match `Refused({ status: 404, .. })`, and show
  `Errored.text(failure)` for the rest. Use `.send!({})` to get it as a value instead.
  `.with_query([{ name: "q", value: q!() }])` asks it with a query, each value encoded (never
  build one by hand); the page's own query is `use_search_params!().all!()`, read inside the memo.
- **Data that changes**: hand components the memo's accessor (`data!`) and read it where it's
  shown. `refresh!(data!)` asks the server again and keeps the old value showing until the new one
  is in (`is_pending!` says it's waiting). Rows keyed by id then update in place, and a memo of the
  part a view shows (`title! = create_memo!(|| data!().title)`) stays quiet when that part is the
  same. Don't wrap a view in `[data].map(|d| <View key={d} …/>)` to show a new answer: every
  refresh would remount the whole view.
- Live updates: an endpoint's `events!` streams values; a page listens with
  `Endpoint.listen!(Api.events_x({}), |heard| …)` inside an effect (it stops when the page
  goes) and `refresh!`es what the news is about, not everything. A channel (`channel!`) is
  subscribed to the same way: `Endpoint.subscribe!(Api.channel_x(params), heard!)`.

## Forms and actions

- A form posts to an endpoint: `<form method="post" action={Endpoint.url_of(Api.post_x({}))}>`.
  It works before the runtime loads and without JavaScript: the server sends the browser back to
  the page with a flash. With the runtime, a form whose endpoint a component has
  the action of (`use_action!`) goes by `fetch` for that component; one nothing reads is answered as
  a plain form, in place. Either way
  the page's reads are read again, and an endpoint's own redirect is followed.
- `adds = use_action!(Api.post_x({}))` is one value for sending to an endpoint and for how it went:
  `adds.url()` is the form's `action`, and `adds.send!(arg)` sends from a handler (a drag, a toggle),
  which doesn't wait. `pending!()` is true while any is on its way. The latest submission: `error!()`
  (a refusal), `result!()`,
  `input!()` (what was sent, as the endpoint reads it), `field!(name)` (a field as typed),
  `emptied!()`, `clear!()`, `retry!()`. Each of several: `all!()`, `refused!()` (`{ id, input, why }`),
  `forget!(id)`, `forget_refused!()`, `resend!(id)`. Show refusals where the form is: one nobody reads
  shows nothing. A form nothing reads that fails (a 500) shows it in the nearest `<Errored>`.
- A form that succeeded is reset (`data-rocx-keep` on it keeps what was typed), and
  `emptied!()` says so; `field!` is "" after a success that emptied it and what was typed after a
  refusal, so `value={adds.field!("name")}` puts it back. A `LiveForm` starts afresh with
  its emptied form by itself.
- To show a change before the server answers, write it in the action's `on_submit!`, which runs with
  what is sent each time it is: by `send!`, by a form the runtime sends (no `on:submit` needed), or
  by `retry!`. Write it not in a
  signal, which keeps what is written, but in an optimistic value: it is the server's, and a write
  covers it only until that submission is done. (Written in another handler, it lasts until
  everything that handler sent is done; with nothing sent, it is undone at once.)
  `create_optimistic!` for one value, and `create_optimistic_store!` for a list
  several submissions change at once, each write a function that is its own guess
  (`set_cards!(|cards| cards.map(|c| if (c.id == id) { ..c, day } else c))`), undone on its own when
  its submission is refused. Write what a row becomes, not a step, and add a row only if it isn't
  there. A new
  row gets a key in the handler (`Uuid.v4(Random.bytes!(16))`, packages/crypto), sent with it and
  kept by the endpoint, and the list's rows are keyed by it, so the server's row is the guessed one.
  A `LiveForm` shows its endpoint's issues at the fields; say what else went wrong (a 404, a 500, no
  answer) by its button, from `live.problem!()`.
  In an app of several languages, `.saying(|issue| …)` on it says its issues in the reader's.
  A form with a `LiveForm` stays `LiveForm.of!(form, endpoint)`; its handler parses
  `live.fields!()`, sends, then `live.reset!()` (or `live.show_all!()` when it doesn't parse).

  ```roc
  (cards!, set_cards!) = create_optimistic_store!(|| board.read!())
  moves = use_action!(Api.post_move({})).on_submit!(|move|
      set_cards!(|cards| cards.map(|c| if (c.id == move.card) { ..c, day: move.day } else c))
  )
  ```
- To show what is on its way as such (a count of what is waiting), read the action's
  `pending_inputs!()`: what those still on their way sent.

## Navigation

- Links to the app's own pages navigate in place: the next page is fetched as a document and
  swapped in, its layouts kept when they're the same.
- `<html data-rocx-transitions>` in the root layout makes each one a View Transition; give lasting
  parts (a header) a `view-transition-name` so they stay put. While one runs the browser takes no
  clicks, so keep them short.
- `Router.location!()` reads the path and query; read it where it's used, not once at the top
  of a layout (a layout that does is made again on every navigation, and a dev build says so).
- `data-rocx-reload` on a link or a form (or around it) leaves it to the browser: a whole load,
  for a sign-out that must drop every state.

## Tests

- A pure function or a pure component: a top-level `expect` beside it (`Dom.parse(Html.to_str(…))`
  with packages/testing's `Dom` for markup).
- What the app does over HTTP: a test in a module under `test/`, `name = Test.define("what it
  checks", || { …; Ok({}) })` at the top of the module's block (`import pf.Test`). It runs in the
  app's server under `rocx test`. `Api.x({}).send!(arg)` answers in-process; `Test.fetch!(path,
  init)` asks the server over HTTP (a page, headers, a file); `Test.visit!(who, path, init)` and
  `Test.send!(who, Api.x({}), arg)` do it as a browser named `who`, keeping its cookies (sign in
  once, then act as that person).
- A component's `<story>` is a test: `rocx test` asks the server for each story's page, and one
  that crashes or fails as it renders fails the run, as does one whose part isn't on the page (a
  read in it refused, so the app's error page shows instead). To show a "not found" state, render
  the component that shows it (with `<HttpStatusCode code={404} />`), not a read that fails. To
  check what a story shows, give it a `test`, a function over the story's HTML with `expect`s in
  it: `<story name="Signed in" test={|page| { expect Dom.parse(page).contains(Named("button",
  "Sign out")) }}>`. It is given the story's own part of the page, without the app's layout
  around it: test what the story shows, not the layout. This is the way to test a component with
  signals, which `Html.to_str` can't render. `rocx test --browser` checks each story's page
  hydrates in Chromium too.
- Inside a test, check with inline `expect`s. Their conditions are pure and can't use `?`: bind
  first (`page = Test.fetch!("/", {})?`, then `expect page.status == 200`). An `Err` returned fails
  the test too. The tests share one database, in the order rocx finds them.
- No schedule (packages/jobs' `crons`) comes round under `rocx test`. A test that wants a schedule's
  job queues it itself, `Cron.trigger!("nightly 0 3 * * *")` (its job's name, then its schedule)
  or `Job.enqueue!(Jobs.nightly, {}, {})`, and the server's workers run it.
- Keep in Node (packages/testing) only what needs a real browser, a stream read as it comes, or
  the server started differently.

## The database

- `Db.all!`, `Db.one!` (a row or `NotFound`, a 404), `Db.maybe!` (`Found(row)` or `Missing`, for
  a row that may not be there), `Db.run!` and `Db.transaction!`, with `$1`, `$2` parameters, each
  `Text(…)`, `Int(…)`, `Dec(…)`, `Bool(…)` or `Null` (a list is `Db.array`, on Postgres), never strings joined into SQL.
- A row that may be absent is `Db.maybe!`'s: `?` it and match `Found` and `Missing`. Don't turn
  `Db.one!`'s `NotFound` into a value, nor take `.first()` of `Db.all!`'s rows.
- A store's function that may answer `NotFound` (it runs `Db.one!`) answers `Db.Problem`, all a
  query can fail with: `note! : I64 => Try(Note, Db.Problem)`. Don't name that union again. One
  that can't keeps the narrower union of what it runs, so its callers don't handle a case it never
  answers: `people! : () => Try(List(Person), [DbErr(Str), BadRow(Str)])` (`Db.all!`, `Db.maybe!`).
- Write SQL for the engine `main.roc` names (SQLite by default): nothing is translated.
- Tables come from `migrations/*.sql`, each run once in order. Add a migration; never edit one
  that has run anywhere.
- `rocx check --sql` prepares every statement on a scratch database built from the migrations,
  and checks each row against its columns when an annotation gives its type: the binding's
  (`rows : List(Note)`) or the result of the function the call is the whole body of. The summary
  counts the rows it couldn't read (`2 not read`), and `--verbose` lists them with why.

## Settings and secrets

- `Env.var!("NAME")` reads the server's environment, in a request, a job or a schedule alike:
  trimmed, and `NotFound` for a variable that is empty as for one that isn't set, so
  `Env.var!("NAME") ?? "default"` needs no `is_empty` check. `Env.dev!` says whether it runs under
  `--dev`.
- A `.env` file is read only when the server is started with `--env-file` (`rocx dev` passes the
  folder's own). Tests, CI and production get exactly the environment they're given. Never commit
  `.env`.
- Outside `--dev` the platform and its plugins refuse to start without what they need (email
  without `SMTP_URL`, AI help without its key) rather than run half-working. Don't work around it
  with a default: give the setting.
- A plugin reads its secrets from the variables its README lists, once, as the server starts. To
  take one from elsewhere, give the plugin's option a function, never the value itself:
  `Email.plugin({ smtp_url!: || Vault.smtp_url!() })`, `Auth.plugin({ app_secret!: … })`.

## Plugins and packages

`main.roc` lists plugins: jobs and schedules (packages/jobs), email (packages/email), sign-in and
sessions (packages/auth), AI (packages/ai) and more. A plugin adds no routes (D-116): every URL is a
file under `routes/`. A package that answers requests (auth's sign-in steps, file-storage's signed links)
offers handlers a route file calls with a one-line `respond!`; one with pages of its own (packages/
admin's jobs console and tables admin) offers a route tree, which a `+mount.roc` puts at its
folder's path, behind that folder's middleware: `mount = Jobs.mount({ back: { label: "Admin", href:
"/admin" } })` with `import admin.Jobs`, or `mount = Tables.mount({ access, tables })` with
`import admin.Tables` (D-167, D-168). The tree has its own document; none of your layouts reach into it. Each
package's README says what it adds, the settings it reads and the route files it wants. Import a
package's module by its name (`import auth.Auth`); never copy a package's code into the app.

Packages that ask who someone is (guard's `Guard.user`, posthog, push, flags, consent) take
`[Nobody, User(Str)]`, `User` with the app's id, never a `Str` with `""` for nobody: keep it in
the context once (`user : Guard.Who`) and pass it to each. A rate limit's key answers `Limit(text)`,
or `Unlimited` only where there is nothing to count by and the route refuses the request anyway.
A package's options are one record with defaults (`Guard.rate_limit({ name, policy, key })`,
`Push.broadcast!({ title, body })`), and its errors are tags to match plus one `<Package>Err(why)`.

Tracking from the server (packages/posthog's `track!` and page views) stores nothing on the device,
so it usually needs no consent banner; it is still personal data, so the app's privacy page says
what it counts. A script that tracks on the device (posthog-js for replay, an ad pixel, an embed
that follows people) is a `<ConsentScript purpose src>` of packages/consent, never a bare
`<script>`. Before the server ties events to a signed-in person's id, it asks
`ConsentServer.choice!`, and sends them anonymously for someone who said no.

Every request, job and call to a model is a span of a trace the platform carries (`Trace`, D-199):
say who it is for once, in the middleware that knows
(`Trace.baggage!([{ name: "enduser.id", value: Text(member.id) }])`), and wrap the app's own slow
steps in `Trace.span!(name, attributes, || …)`. packages/otel sends the spans to a collector,
packages/posthog a model's calls to PostHog's AI observability. Never put prompts, bodies or addresses in a span's attributes.

packages/auth keeps the app's users (`Auth.user_for!` in the app's `admit!`, `Auth.user!`; what else
the app knows of a person is a table of its own, keyed by their id) and their roles (`Roles.current!`).
`admit!` turns each of `user_for!`'s refusals (`NoAddress`, `AddressTaken`: no user can be kept for
the sign-in, and the package logs why) into the words its sign-in page shows.
Its sign-in steps are made once, `steps = Auth.steps({ providers: Accounts.providers, admit!:
Accounts.admit! })` in `Accounts`, and each file under `routes/auth/` calls one of its methods
(`Accounts.steps.callback_route!(request, params.provider)`), or `Auth.code_route!` and
`Auth.sign_out_route!`. What a person's input decides is a call's answer, a tag to match: `match
Auth.two_factor_confirm!(user, code)? { Confirmed(codes) => … WrongCode => … }`; its error is the
database's, which a handler `?`s. Passwords are the package's too (`routes/auth/password/` calls
`Accounts.steps.password_route!`; `Auth.password!(user, password)` sets one, `Changed` or
`TooShort`): never hash or compare a password yourself, and never keep one anywhere but through
`Auth.password!` (users brought along keep their bcrypt hash: `Auth.password_hash!`).

An app whose people connect AI apps or tools to it issues their tokens with packages/oauth
(`OAuth.plugin({ resource: "/mcp" })`): its route files call `OAuth.metadata_route!`,
`OAuth.token_route!(request, { allowed! })` (the app's answer to whether a person may still let a
client act) and, with `registration: Open(path)`, `OAuth.register_route!`. The consent page is the
app's, behind its sign-in and never framed: `OAuth.asked!(query)` checks the request, and
`OAuth.approve!(asked, { user, tenant })` or `OAuth.declined(asked)` says where the person goes.
The resource's middleware checks a token with `OAuth.check!` and answers a missing one with
packages/mcp's `Bearer.challenge`.

A kind of job is `Job.define({ name: "welcome" }, |_context, input| …)`, with `attempts` (5) and
`timeout_ms` (0, none) in the record when they differ. A job's state is a tag (`Job.State`:
`Queued`, `Running`, `Done`, `Failed`, `Canceled`), and `Job.cancel!` and `Job.move!` take the jobs
by `Id(id)` or `Key(key)`.

An actor's kind is a type with `name = || "cart"` and an annotated `initial : Str -> State` (its
type says the key and the state). The app names its context and its methods' type once, in a module
named after it (`Acme.roc`: `Context : {}` and `Method(kind, input, reply) : Actor.Method(kind,
Acme.Context, input, reply)`), and each method is `add : Acme.Method(Carts, Str, U64)`, `add =
Actor.method("add", |{ state, input, .. }| { state: …, reply: … })`, called as
`Carts.add.ask!(key, input)` or `.tell!(key, input)`.

What a user may do is the app's own pure function of what the request knows
(`Policy.can(context, Edit(post))`, and `Policy.need(context, Edit(post))?` in a route), never a
stored list: the docs site's Auth page, "What a user may do"
(https://roc-solid.github.io/ecosystem/auth#permissions).

## Deploying

`rocx build` makes `dist/server` and `dist/static`; run `dist/server --static dist/static` behind a
TLS proxy, with the environment the app needs. An app with two or more pages has its browser wasm
cut by page (and by `<Lazy>` part) in `dist/static/rocx/`: `app.wasm`, `chunk-<hash>.wasm` files,
the engine they run over (`engine-<hash>.wasm`) and `pages.txt`, which the server reads as it starts: deploy the folder whole. `rocx build --image`
writes a container image (`<name>.tar`, for `docker load -i`): it runs on PORT 8080 as a non-root
user, with `/app/data` for a volume (a SQLite database lives there).

## On a phone

Android, and iOS on its simulator, can run the app's pages as native views, with no WebView (an experiment: "Phones" in
`.rocx/web/README.md`). The pages are the same on both: never change a page, its CSS or
its scripts for the phone. A page script the phone can't run (a custom element's, or a listener on
`window`) gets a Kotlin half in `android/`, `object Name : ElementHalf("tag")` or
`object Name : PageHalf()`, which `rocx dev --android` builds with the app; iOS has no such halves yet.

A phone draws the pages itself and asks the server only for their data (D-160): guard data in its
endpoints, since a page's own middleware runs only on the requests that reach the server, and read
it in markup or a memo, not in a component's body (a body's read makes the phone wait for the page's
document). What the
person keeps on the device (settings, a draft, a game) is packages/device's `Storage.signal!`, read once
the page is drawn (`Storage.loaded!`): in a browser too, with no server. What grows (a history, notes) is
a `Storage.list`, each item kept by itself: `put!`, `get!`,
`remove!`; a page shows it as `games = Acme.games.signal!({ limit: 20 })`: `games.items!()`, `games.more!()`,
`games.load_more!()`, and `games.remove!(id)`, which shows the change. An Android app built with
`updates` has a newer version of its pages at its next start; `Updates.ready!()` says one waits and
`Updates.restart!()` starts it; `Updates.needs_install!()` says a newer version needs a new APK installed, so
link where the app is (packages/device). An app with no server makes
its language's store with packages/intl's `Language.device_store!`: the default as rendered, then
the language picked before (kept with `Storage`), else the device's (`Browser.languages!`); what
would flash by in the default waits for the store's `settled!()`
(https://roc-solid.github.io/ecosystem/intl#no-server).

## Mistakes to avoid

- Editing `Generated/`, a component's generated `.roc`, or `.rocx/`: rocx overwrites them.
- A module or component named `Route_…`: rocx names the modules it writes from route files so
  (`routes/blog/+page.rocx` is `Generated/Route_BlogPage`), and refuses any other.
- A module or component named `Lazy`: `<Lazy>` is rocx's tag, so rocx refuses it.
- A page and an endpoint in one folder; middleware named in a route file.
- A list that changes without `key`s, or keyed by position when items move.
- Remounting a view on each new answer (`key={data}`) instead of passing an accessor.
- Answering a success as `Err(Answer(…))` when every success is a response of its own: annotate
  `Try(Server.Response, Endpoint.Refusal)` and answer `Ok`.
- A form's refusal that nothing on the page reads.
- Strings joined into SQL; a migration edited after it ran.
- A function of no arguments written with `{}`: it takes `()` (`now! = || …`, called `now!()`,
  typed `() => X`), as `Time.now_millis!()`, `Env.dev!()` and `Db.transaction!(|| …)` do. Options,
  an endpoint's params (`Api.get_x({})`) and a component's props are records, `{}` when empty.
- A `var` used in a function inside the one that declares it (`rows.any(|row| row.id == $id)`): Roc refuses
  it. Read it into a constant first (`id = $id`) and use that.
- Names and values as tuples (`[("days", "30")]`): every such list in the API is a list of
  records, `[{ name: "days", value: "30" }]` (a query, form fields, headers, a span's attributes,
  a metric's labels, a message's arguments); a drag's items are `{ type, value }`.
- Reading secrets from a file the server finds by itself, or defaulting a required setting.
- Changing a page, its CSS or its scripts for the phone: give the phone a half in `android/`.
- Saying a change works without `rocx check` (and `rocx test`, where there are tests).
