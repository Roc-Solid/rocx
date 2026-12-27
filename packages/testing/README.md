# testing

Helpers for testing a Roc Solid app. A test finds things in a page the way a person does: by role
and name, by text, by label. The same queries work in a Roc `expect` and from `node:test`. From
Node, a test can also build the app and start its server, ask it what a browser would, read the
mail it sent, give itself a database of its own, run the app's jobs, and use its pages in a real
browser.

The docs site's [Testing page](https://roc-solid.github.io/ecosystem/testing) is the reference: a
first test, the four ways to test, the queries and their rules, `Dom`, testing from Node (pages,
forms, endpoints, events, mail), a database and jobs, browsers, every JavaScript module in full,
how the package is tested, and what isn't there yet.

```roc
import testing.Dom

expect Dom.parse(Html.to_str(Greeting.view({ name: "Ada" }))).contains(Named("button", "Wave"))
```

`rocx test` runs an app's `expect`s, each failure at its line in the `.rocx` file. A test that
does things (requests, the database) is Roc too, run in the app's own server: the server
platform's `Test` (D-218, server/README.md "An app's tests"), with `Dom` for its pages.

```roc
seen = Test.define("the page names the app", || {
	page = Test.fetch!("/", {})?
	expect Dom.parse(page.text()).contains(Named("heading", "Notes"))
	Ok({})
})
```

From Node, this package tests what needs a real browser, a stream read as it comes, or the server
started another way:

```js
const page = await app.client().get("/");
page.dom.getByRole("heading", { name: "Notes" });
```

## Installing it

The Roc half (`Dom`) is plain Roc on no platform (`main.roc` is `package [Dom] {}`), so any module
of an app can import it, on either platform. Name it in the app's header:

```roc
app [program] { pf: platform "…/server/platform/main.roc", testing: "…/packages/testing/main.roc" }
```

The JavaScript half is a set of `.mjs` files with no dependencies. Import them by path, all at once
from `index.mjs` or one module at a time:

```js
import { buildForTests, startServer, testSqlite, launchBrowser } from "../packages/testing/index.mjs";
```

They use the Roc Solid repository they are in (or the one `ROCX_ROOT` names): its compiler, its
`bin/rocx`, and its browser driver. The platforms' hosts must be built there (`just test` builds
them). An installed release has no `.mjs` files, so tests from Node need a clone.

The JavaScript reads these variables:

| Variable | What it does |
|---|---|
| `ROCX_ROOT` | The Roc Solid repository to use, if not the one the files are in. |
| `ROCX_TEST_OPT` | `buildForTests`' server optimization: `dev` (the default) or `speed`, as a release is built. |
| `ROCX_SPECIALIZE` | `yes`: a `speed` server is built with lambda-set specialization. |
| `DATABASE_URL` | The Postgres `testDatabase()` makes its databases in. A server `startServer` starts doesn't inherit it: its database is the one its `database` option names. |
| `ROCX_ENGINES` | The engines browser tests run in: `chromium`, `gecko`, or both (the default). |
| `CHROME`, `GECKO` | The browsers to launch, instead of the ones it looks for. |
| `ROCX_BROWSERS`, `CI` | `required` (the default when `CI` is set): a missing browser is an error; `optional`: its tests skip. |

## API

`Dom.Query` is `Role(role)`, `Named(role, name)`, `Text(text)`, `Label(text)`, `TestId(id)`,
`Tag(tag)` or `Attr(name, value)` ([the queries](https://roc-solid.github.io/ecosystem/testing#queries)).

| Function | Answers |
|---|---|
| `Dom.parse(html)` | `Dom`: the document, or a fragment of one |
| `node.get(query)` | `Try(Dom, [NotFound(Str), TooMany(Str)])`: the one element, or an error that says what there is instead, or how many matched |
| `node.first(query)` | `Try(Dom, [NotFound(Str)])`: the first match |
| `node.all(query)` | `List(Dom)`: every match, in the page's order |
| `node.contains(query)`, `node.count(query)` | whether anything matches; how many do |
| `node.text_of(query)` | `Try(Str, [NotFound(Str), TooMany(Str)])`: the text of the one match |
| `node.texts(query)` | `List(Str)`: the text of each match (a list's items, a column's cells) |
| `node.text()` | what a reader reads in it, without `<script>`, `<style>` and `<template>`, whitespace collapsed |
| `node.attr(name)` | `Try(Str, [Missing])`; `""` for an attribute written bare, as `checked` |
| `node.tag()` | its tag name in lower case; `""` for text, a comment or the document |
| `node.has_class(class)` | whether `class` is one of its classes |
| `node.roles()` | `List({ role : Str, name : Str })`: the role and accessible name of every element a reader can reach, in order (Testing Library's `logRoles`) |

The JavaScript modules (`dom.mjs`, `server.mjs`, `postgres.mjs`, `sqlite.mjs`, `browser.mjs`,
`build.mjs`) are on the page, each in full
([The JavaScript modules](https://roc-solid.github.io/ecosystem/testing#javascript)).

## In a browser

A browser test is written once and runs in both engines a person may browse with: Chromium, and
Gecko (Firefox, Zen). `eachEngine(title, options, suite)` calls `suite(engine)` inside a suite of
its own for each, `in Chromium` and `in Gecko`, under `title`; the suite launches that engine's
browser, `launchBrowser({ engine })`, in its own `before`, and starts its own server there when its
tests change what a server holds. `options` are node:test's for the suite (`skip`, `timeout`), and
`parallel: true` runs the two engines' suites side by side, each one's tests still in order, for
suites that share nothing (each test of one engine waits for the one before: a browser shows one
tab at a time).

```js
import { after, before, test } from "node:test";
import { eachEngine, launchBrowser } from "../packages/testing/index.mjs";

eachEngine("the counter", { skip: noDatabase }, (engine) => {
	let browser;
	before(async () => (browser = await launchBrowser({ engine })));
	after(() => browser?.close());

	test("a click counts", async () => {
		const tab = await browser.open(`${app.url}/`);
		await (await tab.getByRole("button", { name: "Add one" })).click();
		await tab.findByText("2");
		await (await tab.getByLabelText("New note")).fill("milk");
		await tab.drag(await tab.getByText("Milk"), await tab.getByRole("list", { name: "Done" }));
		assert.deepEqual(tab.errors, []);
	});
});
```

`ROCX_ENGINES` says which engines run: `chromium`, `gecko`, or both, comma-separated (both when it
is unset). The engine it leaves out is a skipped suite that says so. `launchBrowser({ engine })`
starts Chromium's headless shell (`$CHROME`, or the one Playwright keeps in its cache) or a Gecko
browser, headless (`$GECKO`, Zen, Firefox, or the Firefox Playwright keeps). When there is none,
`launchBrowser` answers `null` and `eachEngine` skips that engine's suite, and the run says so once
on the console. In CI (`CI` set, as GitHub Actions sets it), or with `ROCX_BROWSERS=required`, a
missing browser is an error instead, so a CI whose browser install broke fails rather than passing
with its browser tests skipped. `ROCX_BROWSERS=optional` lets them skip.

A test uses the tab's methods, which are the same in both engines, rather than one engine's
protocol: `browser.open(url)` opens a tab and waits for the page to hydrate, strictly; the tab has
the same queries, and its elements are used with real clicks and keys (one that was found is that
element wherever it moves on the page; once it has gone, using it is an error); `tab.drag` and
`tab.touchDrag` drag by mouse and by touch; and `tab.page` is the driver's page
(web/test/browser.mjs). The page's [In a browser](https://roc-solid.github.io/ecosystem/testing#browser)
says how each works in each engine, and how a component with signals is tested through its story.
(`rocx test` already asks the server for every story's page, and a story's `test` checks its own
part of it with `Dom`; `rocx test --browser` opens each page in Chromium too, hydrated strictly,
with no error or warning on the console as it loads: the tooling page's Stories. Clicks in a story stay this package's.)

## On a phone

`Dom` is plain Roc, so it reads HTML the same on every target, and an `expect` that uses it runs
wherever `rocx test` runs it. The JavaScript half tests the web: the server over HTTP, and pages in
Chromium and Gecko. Nothing here drives an Android or iOS app yet; look at a phone (`rocx dev
--android`, or `native/ios` on the simulator) by hand.

`PROPOSALS.md` says what it waits on.
