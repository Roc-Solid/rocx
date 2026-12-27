// File-based routing, without the compiler: which routes there are, what rocx writes for them.
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative } from "node:path";
import { build } from "../rocx-cli/rocx.mjs";
import { actorsIn, apiModule, appModule, clientMainModule, contractProblems, definitions, findRouteFiles, handlersModule, idleMiddlewares, jobsIn, matches, metaProblems, middlewareProblems, migrationsIn, pagedMainModule, pagedModule, pathsModule, rootModule, routeList, routeModule, routesModule, routesTable, routeTable, tagNames, viewProblems } from "../rocx-cli/rocx.mjs";

const files = ["+layout.rocx", "+page.rocx", "+error.rocx", "blog/+layout.rocx", "blog/+page.rocx", "blog/[slug]/+page.rocx", "api/blog/[slug]/+server.rocx", "blog/new/+page.rocx", "getting-started/+page.rocx", "feed/+server.roc"];

test("routes: each page's path, params, name and layouts; the fixed tried before params", () => {
	const table = routeTable(files);
	assert.deepEqual(
		table.pages.map((page) => [page.path, page.name, page.module, page.layouts.map((layout) => layout.module)]),
		[
			["/blog/new", "blog_new", "Route_BlogNewPage", ["Route_RootLayout", "Route_BlogLayout"]],
			["/blog", "blog", "Route_BlogPage", ["Route_RootLayout", "Route_BlogLayout"]],
			["/getting-started", "getting_started", "Route_GettingStartedPage", ["Route_RootLayout"]],
			["/", "root", "Route_RootPage", ["Route_RootLayout"]],
			["/blog/[slug]", "blog_slug", "Route_BlogSlugPage", ["Route_RootLayout", "Route_BlogLayout"]],
		],
	);
	assert.deepEqual(table.pages.at(-1).params, [{ name: "slug", at: 1 }]);
	assert.equal(table.error.module, "Route_RootError");
	assert.throws(() => routeTable(["Blog/+page.rocx"]), /a directory is a path's part in lower case/);
	assert.deepEqual(routeTable(["if/+page.rocx", "platform/+page.rocx", "all/+page.rocx"]).pages.map((page) => page.name).sort(), ["all_", "if_", "platform_"], "a word Roc keeps (or Paths.all) gets a _");
	assert.throws(() => routeTable(["a-b/+page.rocx", "a_b/+page.rocx"]), /would both be/);
	assert.throws(() => routeTable(["blog/+error.rocx"]), /an error page is the app's/);
	assert.throws(() => routeTable(["feed/+server.roc", "feed/+server.rocx"]), /the same route: keep one/);
	// An endpoint's name in Api leaves out a leading api/ (D-215), and only that one.
	assert.deepEqual(
		routeTable(["api/tasks/[id]/+server.roc", "(members)/api/account/+server.roc", "api/+server.roc", "admin/api/stats/+server.roc", "[api]/x/+server.roc"]).servers.map((server) => server.name).sort(),
		["account", "admin_api_stats", "api", "api_x", "tasks_id"],
	);
	assert.equal(routeTable(["api/+page.rocx"]).pages[0].name, "api", "a page's Paths name keeps it");
	// Two endpoints with one name in Api clash; only what is in Api counts (D-215).
	const typedGet = "import pf.Server\nimport pf.Endpoint\n\nget! : { request : Server.Request, params : {}, context : c } => Try(Str, Endpoint.Refusal)\nget! = |_| Ok(\"ok\")\n";
	const typedPost = typedGet.replaceAll("get!", "post!").replace("context : c }", "context : c, body : {} }");
	const byHand = "import pf.Server\n\nrespond! = |_| Server.response({ body: Text(\"ok\") })\n";
	const clashes = (one, two) => {
		const files = ["health/+server.roc", "api/health/+server.roc"];
		return contractProblems(routeTable(files), new Map([[files[0], definitions(one)], [files[1], definitions(two)]]));
	};
	assert.deepEqual(clashes(typedGet, typedGet), ["✗ routes/health/+server.roc: it and routes/api/health/+server.roc would both be Api.get_health, as an endpoint's name in Api leaves out a leading api/ (D-215): move one of them, or rename one of their directories"]);
	assert.deepEqual(clashes(byHand, typedGet), [], "a file that answers by hand has no name in Api");
	assert.deepEqual(clashes(typedPost, typedGet), [], "Api.post_health and Api.get_health");
});

test("routes: what a route file defines; a path matched against a route", () => {
	assert.deepEqual(definitions("import pf.Html\n\nmeta = {}\n\nview! = |_| x"), { view: "view!", meta: true, methods: [], middleware: null, docs: {} });
	assert.deepEqual(definitions("view = |_| x"), { view: "view", meta: false, methods: [], middleware: null, docs: {} });
	assert.deepEqual(definitions("middleware = Guards.member\n\nget! = |_| Ok(1)\n\ndelete! = |_| Ok({})\n\nhelper = 1"), {
		view: null,
		meta: false,
		methods: ["get!", "delete!"],
		middleware: "Guards.member",
		docs: {},
		handlers: { "get!": { line: 3, unannotated: true }, "delete!": { line: 5, unannotated: true } },
		imports: [],
	});
	assert.ok(matches("/blog/[slug]", "/blog/rocx"));
	assert.ok(matches("/", "/"));
	assert.ok(!matches("/blog/[slug]", "/blog"));
	assert.ok(!matches("/blog/new", "/blog/old"));
});

test("routes: a route file's module keeps its lines: imports moved, the module's line on the blank one", () => {
	const code = "import pf.Html\nimport ../../Ui/Card\n\nview! = |_| x\n\n# rocx: generated from +page.rocx: edit that file\n";
	const module = routeModule(code, { name: "BlogPage", source: "/app/routes/blog/+page.rocx", generated: "/app/Generated/BlogPage.roc" });
	assert.deepEqual(module.split("\n").slice(0, 5), ["import pf.Html", "import ../Ui/Card", "BlogPage := [].{", "view! = |_| x", "}"]);
	assert.match(module, /# rocx: generated from \.\.\/routes\/blog\/\+page\.rocx: edit that file/);
	// No blank line after the imports, or no imports: the module's line at the start of the first
	// definition's, the lines kept; a file of imports alone has nothing to open.
	const at = { name: "X", source: "/a/routes/+page.rocx", generated: "/a/Generated/X.roc" };
	assert.deepEqual(routeModule("import pf.Html\nview! = |_| x\n", at).split("\n").slice(0, 3), ["import pf.Html", "X := [].{ view! = |_| x", "}"]);
	assert.deepEqual(routeModule("## GET /hello.\nget! = |_| Ok(1)\n", at).split("\n").slice(0, 3), ["## GET /hello.", "X := [].{ get! = |_| Ok(1)", "}"]);
	assert.deepEqual(routeModule("get! = |_| Ok(1)", at).split("\n").slice(0, 2), ["X := [].{ get! = |_| Ok(1)", "}"]);
	assert.throws(() => routeModule("import pf.Html", at), /defines its view, meta or methods after its imports/);
});

test("routes: a route file's own components are types beside its module, not in its block, where their view! would be the page's again", () => {
	const where = { name: "LocalPage", source: "/app/routes/local/+page.rocx", generated: "/app/Generated/LocalPage.roc" };
	const after = ["import pf.Html", "", "meta = { title: \"Local\" }", "", "view! = |_|", "\t<p>x</p>", "", "## A board.", "Board := [].{", "\tview! = |_| y", "}", "", "Tag := [].{", "\tview = |_| z", "}", ""];
	assert.deepEqual(routeModule(after.join("\n"), where).split("\n").slice(0, 15), ["import pf.Html", "LocalPage := [].{", "meta = { title: \"Local\" }", "", "view! = |_|", "\t<p>x</p>", "}", "## A board.", "Board := [].{", "\tview! = |_| y", "}", "", "Tag := [].{", "\tview = |_| z", "}"], "closed on the blank line before the first, its comment with it; lines kept");
	const before = ["import pf.Html", "", "Board := [].{", "\tview! = |_| y", "}", "", "view! = |_| x", ""];
	assert.deepEqual(routeModule(before.join("\n"), where).split("\n").slice(0, 8), ["import pf.Html", "", "Board := [].{", "\tview! = |_| y", "}", "LocalPage := [].{", "view! = |_| x", "}"], "opened on the blank line after them");
	const tight = ["import pf.Html", "", "view! = |_| x", "Board := [].{", "\tview! = |_| y", "}"];
	assert.equal(routeModule(tight.join("\n"), where).split("\n")[3], "} Board := [].{", "no blank line: closed at the start of the component's");
	const tightBefore = ["import pf.Html", "", "Board := [].{", "\tview! = |_| y", "}", "view! = |_| x"];
	assert.deepEqual(routeModule(tightBefore.join("\n"), where).split("\n").slice(4, 7), ["}", "LocalPage := [].{ view! = |_| x", "}"], "no blank line after them: opened at the start of the first definition's");
	assert.throws(() => routeModule(["import pf.Html", "", "meta = 1", "Board := [].{", "\tview! = |_| y", "}", "view! = |_| x"].join("\n"), where), /local\/\+page\.rocx:7: put the file's own components \(Board\) before its definitions or after them, not between/);
});

test("routes: a route file's own components see its definitions, each one it uses named on the component's line", () => {
	const where = { name: "LocalPage", source: "/app/routes/local/+page.rocx", generated: "/app/Generated/LocalPage.roc" };
	const source = [
		"import pf.Html",
		"",
		"Intro := [].{",
		"\tview = |_| <p>{greeting}</p>",
		"}",
		"",
		"meta = { title: \"Local\" }",
		"",
		"view! = |_| <Board />",
		"",
		"greeting = \"Hello\"",
		"shown : U64 -> Str",
		"shown = |count| count.to_str()",
		"beat! = || {}",
		"count = 3",
		"label = \"x\"",
		"unused = 1",
		"",
		"## A board.",
		"Board := [].{",
		"\tview! = |_| {",
		"\t\tbeat!()",
		"\t\tlabel = shown(count)",
		"\t\tsaid = \"unused ${Board.tally(LocalPage.greeting)}\" # and unused here",
		"\t\t<p>{label} {said}</p>",
		"\t}",
		"",
		"\ttally = |greeting| greeting",
		"}",
		"Tag := [].{ view = |{ text }| text }",
		"",
	];
	const lines = routeModule(source.join("\n"), where).split("\n");
	assert.equal(lines[2], "Intro := [].{ greeting = LocalPage.greeting", "a component before the page's definitions");
	assert.equal(lines[19], "Board := [].{ shown = LocalPage.shown beat! = LocalPage.beat! count = LocalPage.count", "after them: a function, an effect, a value; in the order the file defines them");
	assert.equal(lines[29], "Tag := [].{ view = |{ text }| text }", "one that uses none, as it was");
	assert.deepEqual(lines.slice(20, 29), source.slice(20, 29), "the component's other lines as they were");
	assert.equal(lines.length, source.length + 2, "line N is line N (and the marker after)");
	// Not a name it binds (Roc would say it is defined twice), nor one in a string or a comment, nor
	// one after a `.`; a component's own member is bound by it.
	const own = routeModule(["import pf.Html", "", "view! = |_| x", "", "helper = 1", "", "Card := [].{", "\tview = |{ n }| helper(n)", "\thelper = |n| n", "}"].join("\n"), where).split("\n");
	assert.equal(own[6], "Card := [].{", "its own helper: its own");
	const tight = routeModule(["import pf.Html", "", "view! = |_| x", "helper = 1", "Card := [].{", "\tview = |_| helper", "}"].join("\n"), where).split("\n");
	assert.equal(tight[4], "} Card := [].{ helper = LocalPage.helper", "closed at the start of the component's line, its names after the block's opening");
	const bound = routeModule(["import pf.Html", "", "view! = |_| x", "", "a = 1", "b = 2", "c = 3", "d = 4", "", "Card := [].{", "\tview = |{ n }| {", "\t\tf = |a| a + n", "\t\tfor b in [] {}", "\t\tmatch n { c => c }", "\t\td + f(1)", "\t}", "}"].join("\n"), where).split("\n");
	assert.equal(bound[9], "Card := [].{ d = LocalPage.d", "a lambda's parameter, a for's, a match arm's are its own");
});

test("routes: Routes answers a request: a page (Root's) for a browser's GET; an endpoint for its method; 405, 404", () => {
	const guarded = files.concat(["blog/new/+middleware.roc", "blog/[slug]/+middleware.roc", "api/blog/[slug]/+middleware.roc"]);
	const table = routeTable(guarded);
	const methods = { "api/blog/[slug]/+server.rocx": ["get!", "put!"], "feed/+server.roc": ["get!"] };
	const middleware = { "blog/new/+middleware.roc": "Guards.writer", "blog/[slug]/+middleware.roc": "Guards.member", "api/blog/[slug]/+middleware.roc": "Guards.member" };
	// The post's handlers' types, as their annotations give them; the feed's, none (a source made by hand).
	const typed = {
		"api/blog/[slug]/+server.rocx": {
			handlers: { "get!": { line: 6, body: "", answer: "Post.Full" }, "put!": { line: 9, body: "Post.Edit", answer: "{}" } },
			imports: ["import pf.Server", "import pf.Endpoint", "import ../../../../Post", "import ../../../../Guards"],
		},
	};
	const sources = new Map(guarded.map((file) => [file, { view: file.endsWith("+middleware.roc") ? null : "view!", meta: file.endsWith("+page.rocx"), methods: methods[file] ?? [], middleware: middleware[file] ?? null, ...typed[file] }]));
	const routes = routesModule(table, { sources });
	assert.match(routes, /if \(segments == \["blog", "new"\]\) \{\n\t\t\tif \(method == Get\) \{\n\t\t\t\tMiddleware\.run!\(Route_BlogNewMiddleware\.middleware, request, context, \|_passed, _handed\| Routes\.page\(200\)\)/, "its directory's middleware, before Root renders the page");
	// A page, and its endpoints under api/ (D-172): each behind its own directory's middleware
	// (D-103), and neither chosen by Accept.
	assert.match(routes, /else if \(segments\.len\(\) == 2 and segments\.get\(0\) == Ok\("blog"\)\) \{\n\t\t\tif \(method == Get\) \{\n\t\t\t\tMiddleware\.run!\(Route_BlogSlugMiddleware\.middleware, request, context, \|_passed, _handed\| Routes\.page\(200\)\)\n\t\t\t\} else \{\n\t\t\t\tEndpoint\.not_allowed\(request, \[Get\]\)/, "a page reads no params: Root reads them");
	assert.match(routes, /else if \(segments\.len\(\) == 3 and segments\.get\(0\) == Ok\("api"\) and segments\.get\(1\) == Ok\("blog"\)\) \{\n\t\t\tparams = \{ slug: segments\.get\(2\) \?\? "" \}\n\t\t\tif \(method == Get\) \{\n\t\t\t\tMiddleware\.run!\(Route_ApiBlogSlugMiddleware\.middleware, request, context, \|passed, handed\| Endpoint\.respond!\(Handlers\.get_blog_slug\(params\), passed, handed\)\)\n\t\t\t\} else if \(method == Put\) \{\n\t\t\t\tMiddleware\.run!\(Route_ApiBlogSlugMiddleware\.middleware, request, context, \|passed, handed\| Endpoint\.respond!\(Handlers\.put_blog_slug\(params\), passed, handed\)\)\n\t\t\t\} else \{\n\t\t\t\tEndpoint\.not_allowed\(request, \[Get, Put\]\)/);
	assert.doesNotMatch(routes, /and wants_html|Routes\.by_accept\((Middleware|Endpoint|Routes\.page\(200)/, "Accept chooses nothing but the 404");
	assert.match(routes, /if \(segments == \["feed"\]\) \{\n\t\t\tparams = \{\}\n\t\t\tif \(method == Get\) \{\n\t\t\t\tEndpoint\.respond!\(Handlers\.get_feed\(params\), request, context\)/, "an endpoint with no page, and no middleware of its own");
	assert.match(routes, /if \(wants_html\) \{\n\t\t\t\tRoutes\.by_accept\(Routes\.page\(404\)\)/, "the 404 is chosen by Accept: Vary says so");
	assert.match(routes, /^import pf\.Server\nimport pf\.Endpoint\nimport pf\.Middleware\nimport Handlers\nimport Root\n/m, "the platform's modules; each endpoint with its handler (Handlers); no Html: no page is rendered here");
	assert.doesNotMatch(routes, /^import Api$/m, "Api only for a channel's hooks");
	assert.match(routes, /^import Route_ApiBlogSlugMiddleware\nimport Route_BlogNewMiddleware\nimport Route_BlogSlugMiddleware$/m, "the directories' middleware");
	assert.doesNotMatch(routes, /^import (Route_FeedServer|Route_ApiBlogSlugServer)$/m, "an endpoint's module only for its respond! or a channel's hooks");
	assert.deepEqual(
		routeList(table, sources).map((row) => [row.method, row.path, row.file, row.middleware].join(" ")),
		["GET / routes/+page.rocx ", "GET /api/blog/[slug] routes/api/blog/[slug]/+server.rocx Guards.member", "PUT /api/blog/[slug] routes/api/blog/[slug]/+server.rocx Guards.member", "GET /blog routes/blog/+page.rocx ", "GET /blog/[slug] routes/blog/[slug]/+page.rocx Guards.member", "GET /blog/new routes/blog/new/+page.rocx Guards.writer", "GET /feed routes/feed/+server.roc ", "GET /getting-started routes/getting-started/+page.rocx ", "* (anything else) routes/+error.rocx "],
	);
	const paths = pathsModule(table);
	assert.match(paths, /^import pf\.Server$/m);
	assert.match(paths, /\tblog_slug : \{ slug : Str \} -> Str\n\tblog_slug = \|params\| "\/blog\/\$\{Server\.encode_segment\(params\.slug\)\}"/);
	assert.match(paths, /\tgetting_started = "\/getting-started"/);
	assert.match(paths, /\tall = \["\/blog\/new", "\/blog", "\/getting-started", "\/"\]/);
	assert.doesNotMatch(paths, /feed/, "an endpoint isn't a page to link to");
	// Api, the contract (D-037): each endpoint's method, URL and types, the handler's annotation's;
	// the same in the browser's copy, but for the OpenAPI document. No route file.
	const api = apiModule(table, { sources });
	assert.match(api, /\t## PUT \/api\/blog\/\[slug\], from routes\/api\/blog\/\[slug\]\/\+server\.rocx\n\tput_blog_slug : \{ slug : Str \} -> Endpoint\(context, Post\.Edit, \{\}\)\n\tput_blog_slug = \|params\| Endpoint\.remote\(Put, "\/api\/blog\/\$\{Server\.encode_segment\(params\.slug\)\}"\)\n/, "its params, its body, its answer; any context");
	assert.match(api, /\tget_blog_slug : \{ slug : Str \} -> Endpoint\(context, \{\}, Post\.Full\)\n/, "a GET is sent nothing");
	assert.match(api, /\t## GET \/feed, from routes\/feed\/\+server\.roc\n\tget_feed = \|_params\| Endpoint\.remote\(Get, "\/feed"\)\n/, "a handler whose types rocx doesn't have: no annotation (rocx build refuses one)");
	assert.match(api, /^import pf\.Endpoint\nimport pf\.Server\nimport \.\.\/Post\n\nApi := /m, "the module its types name, from Generated/; not Guards, which they don't; no route file; no OpenApi, as nothing names Api.openapi");
	assert.doesNotMatch(api, /Route_ApiBlogSlugServer|Route_FeedServer/, "nothing a handler does");
	const browser = apiModule(table, { sources, client: true });
	assert.match(browser, /^import pf\.Endpoint\nimport pf\.Server\nimport \.\.\/Post\n\n/m);
	const documented = apiModule(table, { sources, openapi: "openapi" });
	assert.equal(browser.slice(browser.indexOf("Api := ")), documented.slice(documented.indexOf("Api := "), documented.indexOf("\t## The OpenAPI document")) + "}\n\n# rocx: generated from the routes: rocx build writes it.\n", "the browser's copy: the same contract");
	assert.equal(browser.slice(browser.indexOf("Api := ")), api.slice(api.indexOf("Api := ")), "and the server's whole, when the app serves no document");
	// Handlers: each of Api's endpoints with its handler, the server's alone.
	const handlers = handlersModule(table, { sources });
	assert.match(handlers, /^import pf\.Endpoint\nimport Api\nimport Route_ApiBlogSlugServer\nimport Route_FeedServer\n\nHandlers := /m);
	assert.match(handlers, /\tput_blog_slug = \|params\| Endpoint\.bind\(Api\.put_blog_slug\(params\), \|request, context, body\| Route_ApiBlogSlugServer\.put!\(\{ request: request, params: params, context: context, body: body \}\)\)\n/);
	assert.match(handlers, /\tget_feed = \|params\| Endpoint\.bind\(Api\.get_feed\(params\), \|request, context, \{\}\| Route_FeedServer\.get!\(\{ request: request, params: params, context: context \}\)\)\n/);
});

test("routes: events! answers a GET that asks for events; beside get!, a GET that asks for them is events!'s, any other get!'s", () => {
	const table = routeTable(["+page.rocx", "live/+page.rocx", "api/live/+server.roc", "ticks/+server.roc"]);
	const methods = { "api/live/+server.roc": ["get!", "events!"], "ticks/+server.roc": ["events!"] };
	const sources = new Map(["+page.rocx", "live/+page.rocx", "api/live/+server.roc", "ticks/+server.roc"].map((file) => [file, { view: "view!", meta: false, methods: methods[file] ?? [], middleware: null }]));
	const routes = routesModule(table, { sources });
	assert.match(
		routes,
		/if \(segments == \["api", "live"\]\) \{\n\t\t\tparams = \{\}\n\t\t\tif \(method == Get and wants_events\) \{\n\t\t\t\tEndpoint\.stream!\(Handlers\.events_live\(params\), request, context\)\n\t\t\t\} else if \(method == Get\) \{\n\t\t\t\tEndpoint\.respond!\(Handlers\.get_live\(params\), request, context\)\n\t\t\t\} else \{\n\t\t\t\tEndpoint\.not_allowed\(request, \[Get\]\)/,
	);
	assert.match(routes, /if \(segments == \["live"\]\) \{\n\t\t\tif \(method == Get\) \{\n\t\t\t\tRoutes\.page\(200\)\n/, "the page, a GET of its own");
	assert.match(routes, /if \(segments == \["ticks"\]\) \{\n\t\t\tparams = \{\}\n\t\t\tif \(method == Get\) \{\n\t\t\t\tEndpoint\.stream!\(Handlers\.events_ticks\(params\), request, context\)/, "alone, events! answers any GET");
	assert.match(routes, /\t\twants_events = \(Server\.header\(request, "accept"\) \?\? ""\)\.contains\("text\/event-stream"\)/);
	assert.doesNotMatch(routesModule(routeTable(["feed/+server.roc"]), { sources: new Map([["feed/+server.roc", { view: null, meta: false, methods: ["get!"], middleware: null }]]) }), /wants_events|wants_html/, "neither, where nothing reads them");
	assert.match(apiModule(table, { sources }), /\t## GET \/ticks, its events \(`Endpoint\.listen!`\), from routes\/ticks\/\+server\.roc\n\tevents_ticks = \|_params\| Endpoint\.remote\(Get, "\/ticks"\)/);
	assert.match(handlersModule(table, { sources }), /\tevents_ticks = \|params\| Endpoint\.bind\(Api\.events_ticks\(params\), \|request, context, \{\}\| Route_TicksServer\.events!\(\{ request: request, params: params, context: context \}\)\)/);
	assert.deepEqual(routeList(table, sources).map((row) => `${row.method} ${row.path}`), ["GET /", "GET /api/live", "EVENTS /api/live", "GET /live", "EVENTS /ticks"]);
});

test("routes: a page and an endpoint at one path are refused, saying where the endpoint goes: api/ at the page's folders, groups left out (D-172)", () => {
	assert.throws(() => routeTable(["lists/[id]/+page.rocx", "lists/[id]/+server.roc"]), /^Error: ✗ routes\/lists\/\[id\]\/\+server\.roc: it and routes\/lists\/\[id\]\/\+page\.rocx are an endpoint and a page at one path \(\/lists\/\[id\]\): a path is one or the other, and a page's endpoints go under api\/: move the endpoint to routes\/api\/lists\/\[id\]\/\+server\.roc$/, "said at the endpoint, which moves");
	assert.throws(() => routeTable(["(members)/team/+page.rocx", "team/+server.roc"]), /move the endpoint to routes\/api\/team\/\+server\.roc/, "in two groups, still one path");
	assert.throws(() => routeTable(["+page.rocx", "+server.roc"]), /move the endpoint to routes\/api\/\+server\.roc/);
	assert.equal(routeTable(["lists/[id]/+page.rocx", "api/lists/[id]/+server.roc"]).paths.length, 2);
});

test("routes: what each method's comment says: the ## lines right above it, or, with one method, the file's", () => {
	const source = "import pf.Server\n\n## Who you are.\nmiddleware = Guards.member\n\n## What the post is.\n## In **markdown**.\nget! : () => Try(Str, Refusal)\nget! = |_| Ok(\"\")\n\nput! = |_| Ok({})\n";
	assert.deepEqual(definitions(source).docs, { "get!": "What the post is.\nIn **markdown**." }, "a method with no comment right above it has none");
	assert.deepEqual(definitions("## GET /words: the words.\n\nget! = |_| Ok([])\n").docs, { "get!": "GET /words: the words." }, "one method: the file's comment, at its top");
	assert.deepEqual(definitions("import pf.Server\n\n## The member.\nmiddleware = Guards.member\n\nget! = |_| Ok(1)\n").docs, { "get!": "The member." }, "one method: the file's first comment");
});

test("rocx routes: every route with what runs around it; only the endpoints (--server) or only the pages (--client)", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-routes-list-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	try {
		put("routes/+page.rocx", "import pf.Html\n\n## The page at /: rendered by the server, then live in the browser.\nview! = |_| <p>Hi</p>\n");
		put("routes/+error.rocx", "import pf.Html\n\n## What a path no page has shows.\nview! = |_| <p>No</p>\n");
		put("routes/hello/+server.roc", "import pf.Server\n\n## GET /hello: a greeting, as JSON. Nothing else.\nget! = |_| Ok(\"Hello\")\n\n## POST /hello (`name`: who): a greeting for `name`, written down for good and kept on the server forever.\npost! = |_| Ok({})\n");
		put("routes/quiet/+server.roc", "import pf.Server\n\nget! = |_| Ok(1)\n");
		const lines = (text) => text.split("\n").map((line) => line.split(/ {2,}/));
		assert.deepEqual(lines(routesTable(dir)), [
			["METHOD", "PATH", "MIDDLEWARE (outermost first)"],
			["GET", "/", "-"],
			["GET", "/hello", "-"],
			["POST", "/hello", "-"],
			["GET", "/quiet", "-"],
			["*", "(anything else)", "-"],
		]);
		assert.deepEqual(lines(routesTable(dir, "server")).map((row) => `${row[0]} ${row[1]}`), ["METHOD PATH", "GET /hello", "POST /hello", "GET /quiet"], "--server: the endpoints");
		assert.deepEqual(lines(routesTable(dir, "client")).map((row) => `${row[0]} ${row[1]}`), ["METHOD PATH", "GET /", "* (anything else)"], "--client: the pages, and the error page");
		assert.ok(routesTable(dir).split("\n").every((line) => line === line.trimEnd()), "no spaces at a line's end");
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("routes: the names that could be tags: capitalized, outside comments and strings, not before a `.`", () => {
	const code = [
		"import pf.Server",
		"## Says Hello, in a Comment",
		'paint : Colour -> Try(Str, [BadRequest(Str), Gone]) # not Here',
		'paint = |colour| match colour { Red => Ok("Not \\"A\\" Tag") \n Rgb(r, _, _) => Err(Server.Unseen) }',
		"\\\\ A Multiline String",
	].join("\n");
	assert.deepEqual(tagNames([code, "x = [Red, Blue]"]), ["BadRequest", "Blue", "Colour", "Err", "Gone", "Ok", "Red", "Rgb", "Str", "Try", "Unseen"]);
});

test("routes: Api.openapi, the endpoints' OpenAPI document, which the app serves from route files of its own (D-116)", () => {
	const table = routeTable(["+page.rocx", "live/+page.rocx", "api/live/+server.roc", "blog/[slug]/+server.roc"]);
	const sources = new Map([
		["+page.rocx", { view: "view!", meta: false, methods: [], middleware: null, docs: {} }],
		["live/+page.rocx", { view: "view!", meta: false, methods: [], middleware: null, docs: {} }],
		["api/live/+server.roc", { view: null, meta: false, methods: ["get!", "events!"], middleware: null, docs: { "get!": "The count.", "events!": "Each tick, as it comes." } }],
		["blog/[slug]/+server.roc", { view: null, meta: false, methods: ["put!", "delete!"], middleware: null, docs: { "put!": 'The post, "edited": ${not code}.' } }],
	]);
	const api = apiModule(table, { sources, tags: ["Gone", "Red"], title: "blog", openapi: "openapi" });
	assert.match(api, /^import openapi\.OpenApi$/m, "packages/openapi, by the name the app's header gives it");
	assert.doesNotMatch(apiModule(table, { sources, tags: ["Gone", "Red"], title: "blog" }), /OpenApi|openapi :/, "an app whose code doesn't name Api.openapi has none, and needs no package");
	assert.match(api, /\topenapi : Str\n\topenapi = \{\n\t\ttags = \[\n\t\t\t"Gone", "Red",\n\t\t\]\n\t\tOpenApi\.document\("blog", \[/);
	assert.match(api, /\t\t\tOpenApi\.path\("\/api\/live", \[\], \[\n\t\t\t\tOpenApi\.operation\("get", "The count\.", "The count\.\\n\\nEach tick, as it comes\.", "", \[OpenApi\.answer\(Api\.get_live\(\{\}\), tags\), OpenApi\.events\(Api\.events_live\(\{\}\), tags\)\]\),\n\t\t\t\]\),/, "get! and events! are one GET");
	assert.match(api, /\t\t\tOpenApi\.path\("\/blog\/\{slug\}", \["slug"\], \[\n\t\t\t\tOpenApi\.operation\("put", "The post, \\"edited\\": \\\$\{not code\}\.", "The post, \\"edited\\": \\\$\{not code\}\.", OpenApi\.sent\(Api\.put_blog_slug\(\{ slug: "" \}\), tags\), \[OpenApi\.answer\(Api\.put_blog_slug\(\{ slug: "" \}\), tags\)\]\),\n\t\t\t\tOpenApi\.operation\("delete", "", "", "", \[OpenApi\.answer\(Api\.delete_blog_slug\(\{ slug: "" \}\), tags\)\]\),/);
	const routed = new Map([...sources, ["api/live/+server.roc", { ...sources.get("api/live/+server.roc"), docs: { "get!": "GET /api/live: the count, as it is now. It changes.", "events!": "Each tick." } }]]);
	assert.match(apiModule(table, { sources: routed, openapi: "openapi" }), /OpenApi\.operation\("get", "The count, as it is now\.", "GET \/api\/live: the count, as it is now\. It changes\.\\n\\nEach tick\.", /, "the summary: the comment's first sentence, without the method and path it starts with; the description, the whole comment");
	assert.doesNotMatch(apiModule(table, { sources, client: true, openapi: "openapi" }), /OpenApi|openapi/, "the browser's copy has no document");
	const routes = routesModule(table, { sources });
	assert.doesNotMatch(routes, /openapi/, "the router doesn't serve it: an app's route file does (D-116)")
	const app = appModule({});
	assert.doesNotMatch(app, /import Api|OpenApi|openapi :/, "App.program serves no document: the app's routes do (D-116)");
	assert.match(app, /\t\t\t\tchecked! = \|asked, context\| Routes\.respond!\(asked, context\)\n\t\t\t\t# [^\n]*\n\t\t\t\tanswer = if/, "no middleware: the routes alone");
	// routes/+middleware.roc (D-103): around every request the app answers, every URL a route file (D-116).
	const guarded = appModule({ middleware: "RootMiddleware" });
	assert.match(guarded, /^import pf\.Plugin\nimport pf\.Trace\nimport RootMiddleware\nimport Routes\n/m);
	assert.match(guarded, /\t\t\t\t# [^\n]*\n\t\t\t\tchecked! = \|asked, context\| Middleware\.run!\(RootMiddleware\.middleware, asked, context, \|answered, handed\| Routes\.respond!\(answered, handed\)\)\n\t\t\t\t# [^\n]*\n\t\t\t\tanswer = if \(config\.cross_site == Allowed\) checked!\(request, given\) else Middleware\.run!\(Middleware\.same_origin\(\), request, given, checked!\)\n\t\t\t\t# [^\n]*\n\t\t\t\tServer\.clear_flash\(request, answer\)\n/, "the app's middleware around every request; a change another site's page sends refused first, unless the app says Allowed");
	assert.match(guarded, /\t\tcross_site : \[Refused, Allowed\] \?\? Refused,\n/);
	assert.doesNotMatch(guarded, /\tmiddleware : /, "the app's middleware is a file, not a field");
});

test("no server functions (D-023): Routes answers nothing at /rocx/call/, and imports no ServerFunctions", () => {
	const table = routeTable(files);
	const sources = new Map(files.map((file) => [file, { view: "view!", meta: false, methods: file.endsWith("+server.rocx") || file.endsWith("+server.roc") ? ["get!"] : [], middleware: null }]));
	const routes = routesModule(table, { sources });
	assert.doesNotMatch(routes, /ServerFunctions|rocx\/call/);
	assert.match(routes, /^import pf\.Endpoint$/m, "its endpoints use Endpoint");
	const pagesOnly = routesModule(routeTable(["+page.rocx"]), { sources: new Map([["+page.rocx", { view: "view!", meta: false, methods: [], middleware: null }]]) });
	assert.match(pagesOnly, /^\trespond! = \|request, _context\| \{$/m, "an app whose routes use no context names it _context, so the compiler doesn't warn");
});

// ---- Route files are components (`import pf.Html`, `view!`): Root, Routes' page answers, App ----

/** A page's, layout's or error page's definitions, as rocx build reads them. */
const component = (extra = {}) => ({ view: "view!", meta: false, methods: [], middleware: null, docs: {}, ...extra });

test("Root: the page at where it is, as levels (D-040): the root layout, its <Errored>, then a keyed part for each layout below it and the page", () => {
	const files = ["+layout.rocx", "+page.rocx", "+error.rocx", "blog/+layout.rocx", "blog/[slug]/+page.rocx", "blog/new/+page.rocx", "feed/+server.roc", "api/blog/[slug]/+server.roc"];
	const table = routeTable(files);
	const takes = new Set(["+layout.rocx"]);
	const metas = new Set(["+page.rocx", "blog/[slug]/+page.rocx", "blog/new/+page.rocx", "+error.rocx"]);
	const methods = { "feed/+server.roc": ["get!"], "api/blog/[slug]/+server.roc": ["post!", "delete!"] };
	const sources = new Map(files.map((file) => [file, file.endsWith("+server.roc") ? { view: null, meta: false, methods: methods[file], middleware: null, docs: {} } : component({ meta: metas.has(file), takesMeta: takes.has(file) })]));
	const root = rootModule(table, { sources });
	assert.match(root, /^import pf\.Html\nimport pf\.Router\nimport pf\.Solid\nimport pf\.Server\nimport pf\.Errored\nimport pf\.HttpStatusCode\nimport Route_BlogLayout\nimport Route_BlogNewPage\nimport Route_BlogSlugPage\nimport Route_RootError\nimport Route_RootLayout\nimport Route_RootPage\n\nRoot := \[\]\.\{$/m, "the component route files; no endpoint");
	assert.match(
		root,
		/\tview! : \(\) => Html\n\tview! = \|\| \{\n\t\tRouter\.app!\(\{ build: Root\.build, dev: Bool\.False, routes: Root\.routes \}\)\n\t\troute! = Solid\.create_memo!\(\|\| Root\.route\(Router\.location!\(\)\.path\)\)\n\t\tmeta! = Solid\.create_memo!\(\|\| Root\.meta\(route!\(\)\)\)\n\t\tRouter\.set_page!\(Root\.number\(Solid\.untrack!\(route!\)\)\)\n\t\tHtml\.component\(\|\| Route_RootLayout\.view!\(\{ params: \|\| \{\}, meta: meta!, children: \[Root\.guarded!\(\[Root\.level!\(route!, meta!, 1\)\]\)\] \}\)\)\n\t\}/,
		"the app first, for the runtime; the route a memo of the location, the page's meta one of the route (computed once a navigation, in one place); the page's number said (D-226: the app has more than one page); the root layout given no params and the meta, the levels below it inside its <Errored>",
	);
	// The page's number (D-226), in the order of the route table, for the browser's paged root: the
	// server writes it on the document. No page: the number that is none's.
	assert.match(root, /\tnumber : Route -> U64\n\tnumber = \|at\|\n\t\tmatch at \{\n\t\t\tPageBlogNew => 0\n\t\t\tPageRoot => 1\n\t\t\tPageBlogSlug\(_\) => 2\n\t\t\tMissing\(_\) => Router\.no_page\n\t\t\}\n/);
	assert.match(root, /\tRoute : \[PageBlogNew, PageRoot, PageBlogSlug\(\{ slug : Str \}\), Missing\(Str\)\]/, "a tag for each page, its params with it");
	assert.match(root, /\troute = \|path\| \{\n\t\tsegments = path\.split_on\("\/"\)\.keep_if\(\|segment\| !segment\.is_empty\(\)\)\.map\(Server\.decode_segment\)\n\t\tif \(segments == \["blog", "new"\]\) \{\n\t\t\tPageBlogNew\n/, "matched as Routes matches, the fixed first");
	assert.match(root, /\} else if \(segments\.len\(\) == 2 and segments\.get\(0\) == Ok\("blog"\)\) \{\n\t\t\tPageBlogSlug\(\{ slug: segments\.get\(1\) \?\? "" \}\)\n\t\t\} else \{\n\t\t\tMissing\(path\)\n\t\t\}/);
	assert.match(root, /\tmeta = \|at\|\n\t\tmatch at \{\n\t\t\tPageBlogNew => Route_BlogNewPage\.meta\n\t\t\tPageRoot => Route_RootPage\.meta\n\t\t\tPageBlogSlug\(_\) => Route_BlogSlugPage\.meta\n\t\t\tMissing\(_\) => Route_RootError\.meta\n\t\t\}/, "each page's meta, and the error page's for no page");
	assert.match(
		root,
		/\t\t\tPageBlogSlug\(params\) => if \(depth == 1\) "routes\/blog\/\+layout\.rocx" else "routes\/blog\/\[slug\]\/\+page\.rocx slug=\$\{Server\.encode_segment\(params\.slug\)\}"\n/,
		"a level's key: its file and its own params, so the blog's layout is kept from one post to another",
	);
	assert.match(root, /\t\t\tMissing\(path\) => "404 \$\{path\}"\n/);
	assert.match(root, /\tlevel! = \|route!, meta!, depth\| Html\.switched\(\|\| Ok\(Root\.key\(route!\(\), depth\)\), \|\| Root\.made!\(route!, meta!, depth\), Html\.empty\(\)\)/, "a keyed part, as a keyed <Show> is");
	assert.match(
		root,
		/\t\t\tPageBlogSlug\(params\) => if \(depth == 1\) Html\.component\(\|\| Route_BlogLayout\.view!\(\{ params: \|\| \{\}, meta: \|\| \{\}, children: \[Root\.level!\(route!, meta!, 2\)\] \}\)\) else Html\.component\(\|\| Route_BlogSlugPage\.view!\(\{ params: \|\| params \}\)\)\n/,
		"the blog's layout given its own params (none), no meta (it takes none), and the next level (the meta memo passed on, for a layout below that takes it); the page its params",
	);
	assert.match(root, /\t\t\tPageRoot => Html\.component\(\|\| Route_RootPage\.view!\(\{ params: \|\| \{\} \}\)\)\n/);
	assert.match(root, /\t\t\tMissing\(path\) => Root\.failed\(404, "nothing at \$\{path\}"\)\n/, "no page: the error page");
	assert.match(root, /\tguarded! = \|children\| Errored\.view!\(\{ fallback: \|failure, _retry\| Root\.failed\(Root\.status_of\(failure\), Errored\.text\(failure\)\), children: children \}\)/, "its status the failure's: a refused read's 4xx, else 500");
	assert.match(root, /\t\t\tRefused\(\{ status, \.\. \}\) if status >= 400 and status <= 499 => status\n\t\t\t_ => 500/);
	assert.match(root, /\tfailed = \|status, problem\| Html\.join\(\[Html\.component\(\|\| HttpStatusCode\.view!\(\{ code: status \}\)\), Html\.component\(\|\| Route_RootError\.view!\(\{ status: \|\| status, problem: \|\| problem \}\)\)\]\)/);
	assert.doesNotMatch(root, /document|Styles/, "the root layout is the document");
	// The app, for the runtime (D-040): the build's id, and the route table the browser navigates
	// by, each page with its levels' code (§18), in the order Root tries them; and the paths of the
	// endpoints that take a POST, whose forms it sends with fetch (D-095).
	assert.match(root, /^\tbuild : Str\n\tbuild = "0badc0de"$/m);
	const routes = JSON.parse(JSON.parse(/^\troutes = (".*")$/m.exec(root)[1].replace(/\\\$/g, "$")));
	assert.deepEqual(routes, {
		pages: [
			{ path: "/blog/new", levels: [{ code: "Route_RootLayout", path: "/" }, { code: "Route_BlogLayout", path: "/blog" }, { code: "Route_BlogNewPage", path: "/blog/new" }] },
			{ path: "/", levels: [{ code: "Route_RootLayout", path: "/" }, { code: "Route_RootPage", path: "/" }] },
			{ path: "/blog/[slug]", levels: [{ code: "Route_RootLayout", path: "/" }, { code: "Route_BlogLayout", path: "/blog" }, { code: "Route_BlogSlugPage", path: "/blog/[slug]" }] },
		],
		error: "Route_RootError",
		posts: ["/api/blog/[slug]"],
	});
	assert.match(rootModule(table, { sources, build: "7f3a91c2", dev: true }), /Router\.app!\(\{ build: Root\.build, dev: Bool\.True, routes: Root\.routes \}\)\n[\s\S]*\tbuild = "7f3a91c2"/, "a dev build says so");
	// A layout under a param is given that param alone; one level deep, no depth.
	const lang = routeTable(["+layout.rocx", "[lang]/+layout.rocx", "[lang]/blog/[slug]/+page.rocx"]);
	const langRoot = rootModule(lang, { sources: new Map(["+layout.rocx", "[lang]/+layout.rocx", "[lang]/blog/[slug]/+page.rocx"].map((file) => [file, component()])) });
	assert.match(langRoot, /PageLangBlogSlug\(params\) => if \(depth == 1\) Html\.component\(\|\| Route_LangLayout\.view!\(\{ params: \|\| \{ lang: params\.lang \}, meta: \|\| \{\}, children: \[Root\.level!\(route!, 2\)\] \}\)\)/);
	assert.match(langRoot, /PageLangBlogSlug\(params\) => if \(depth == 1\) "routes\/\[lang\]\/\+layout\.rocx lang=\$\{Server\.encode_segment\(params\.lang\)\}" else /);
	// No root layout, no error page: a default document, and a default error page.
	const bare = routeTable(["+page.rocx", "blog/+layout.rocx", "blog/+page.rocx"]);
	const bareSources = new Map(["+page.rocx", "blog/+layout.rocx", "blog/+page.rocx"].map((file) => [file, component()]));
	const plain = rootModule(bare, { sources: bareSources });
	assert.match(plain, /\t\tRoot\.document\(\[Root\.guarded!\(\[Root\.level!\(route!, 1\)\]\)\]\)\n/);
	assert.match(plain, /\t\t\tPageBlog => if \(depth == 1\) Html\.component\(\|\| Route_BlogLayout\.view!\(\{ params: \|\| \{\}, meta: \|\| \{\}, children: \[Root\.level!\(route!, 2\)\] \}\)\) else Html\.component\(\|\| Route_BlogPage\.view!\(\{ params: \|\| \{\} \}\)\)/);
	assert.doesNotMatch(plain, /\tmeta = /, "no layout takes meta: none is computed");
	assert.match(plain, /Html\.element\("main", \[\], \[Html\.element\("h1", \[\], \[Html\.text\(status\.to_str\(\)\)\]\), Html\.element\("p", \[\], \[Html\.text\(problem\)\]\)\]\)/);
	assert.match(plain, /\tdocument : List\(Html\) -> Html\n\tdocument = \|children\|\n\t\tHtml\.join\(\n\t\t\t\[\n\t\t\t\tHtml\.doctype\(\),\n\t\t\t\tHtml\.element\("html", \[Html\.attr\("lang", "en"\)\], \[\n\t\t\t\t\tHtml\.element\("head", \[\], \[Html\.void\("meta", \[Html\.attr\("charset", "utf-8"\)\]\), Html\.void\("meta", \[Html\.attr\("name", "viewport"\), Html\.attr\("content", "width=device-width, initial-scale=1"\)\]\), Styles\.style\]\),\n\t\t\t\t\tHtml\.element\("body", \[\], children\),/);
	assert.match(plain, /^import Styles$/m, "the app's stylesheet, in the default document's <head>");
	assert.match(plain, /\tkey : Route, U64 -> Str\n/);
	// One level below the root layout: no depth to say.
	const flat = routeTable(["+layout.rocx", "+page.rocx", "lists/[id]/+page.rocx"]);
	const flatRoot = rootModule(flat, { sources: new Map(["+layout.rocx", "+page.rocx", "lists/[id]/+page.rocx"].map((file) => [file, component()])) });
	assert.match(flatRoot, /\tlevel! = \|route!\| Html\.switched\(\|\| Ok\(Root\.key\(route!\(\)\)\), \|\| Root\.made!\(route!\), Html\.empty\(\)\)/);
	assert.match(flatRoot, /\t\t\tPageListsId\(params\) => "routes\/lists\/\[id\]\/\+page\.rocx id=\$\{Server\.encode_segment\(params\.id\)\}"\n/);
	// An app of one page says no number: nothing reads one (it has no paged root), and its Root is
	// what it was before D-226. A dev build's stories don't make it two.
	const one = routeTable(["+layout.rocx", "+page.rocx"]);
	const oneRoot = rootModule(one, { sources: new Map(["+layout.rocx", "+page.rocx"].map((file) => [file, component()])) });
	assert.doesNotMatch(oneRoot, /set_page!|number|no_page|D-226/);
	assert.match(oneRoot, /\t\troute! = Solid\.create_memo!\(\|\| Root\.route\(Router\.location!\(\)\.path\)\)\n\t\tHtml\.component\(\|\| Route_RootLayout\.view!\(/);
	// A mounted tree's root (D-167) numbers its pages after the app's own.
	assert.match(rootModule(flat, { sources: new Map(["+layout.rocx", "+page.rocx", "lists/[id]/+page.rocx"].map((file) => [file, component()])), first: 5 }), /\t\t\tPageRoot => 5\n\t\t\tPageListsId\(_\) => 6\n\t\t\tMissing\(_\) => Router\.no_page\n/);
});

test("Paged (D-226): the browser's root for an app with two or more pages: no table, no matcher; a boxed function a page, which answers its levels from the path", () => {
	const files = ["+layout.rocx", "+page.rocx", "+error.rocx", "blog/+layout.rocx", "blog/[slug]/+page.rocx", "blog/new/+page.rocx", "feed/+server.roc", "api/blog/[slug]/+server.roc"];
	const table = routeTable(files);
	const methods = { "feed/+server.roc": ["get!"], "api/blog/[slug]/+server.roc": ["post!", "delete!"] };
	const sourcesOf = ({ takes, metas }) => new Map(files.map((file) => [file, file.endsWith("+server.roc") ? { view: null, meta: false, methods: methods[file], middleware: null, docs: {} } : component({ meta: metas.includes(file), takesMeta: takes.includes(file) })]));
	const pageFiles = ["+page.rocx", "blog/[slug]/+page.rocx", "blog/new/+page.rocx", "+error.rocx"];
	// No layout takes the page's meta: every type is written.
	const sources = sourcesOf({ takes: [], metas: [] });
	const paged = pagedModule(table, { sources });
	assert.match(paged, /^import pf\.Html\nimport pf\.Router\nimport pf\.Solid\nimport pf\.Server\nimport pf\.Errored\nimport pf\.HttpStatusCode\nimport Route_BlogLayout\nimport Route_BlogNewPage\nimport Route_BlogSlugPage\nimport Route_RootError\nimport Route_RootLayout\nimport Route_RootPage\n\nPaged := \[\]\.\{$/m, "the modules Root imports");
	assert.match(
		paged,
		/\tview! : \(\) => Html\n\tview! = \|\| \{\n\t\tRouter\.app!\(\{ build: Paged\.build, dev: Bool\.False, routes: Paged\.routes \}\)\n\t\tat! = Solid\.create_memo!\(\|\| \{ number: Router\.page!\(\), path: Router\.location!\(\)\.path \}\)\n\t\tHtml\.component\(\|\| Route_RootLayout\.view!\(\{ params: \|\| \{\}, meta: \|\| \{\}, children: \[Paged\.guarded!\(\[Paged\.level!\(at!, 0\)\]\)\] \}\)\)\n\t\}/,
		"where the app is: the number of the page its document names and the path, a memo, so the query alone changes nothing; the root layout around the levels, as Root's",
	);
	const code = paged.split("\n").filter((line) => !/^\s*#/.test(line)).join("\n");
	assert.doesNotMatch(code, /Route\b|route!|\troute = |segments ==|segments\.len\(\)|set_page!|Root\./, "no Route, no matcher, nothing of Root's");
	assert.match(paged, /\tAt : \{ number : U64, path : Str \}\n/);
	assert.match(paged, /\tLevel : \{ key : Str, make : Box\(List\(Html\) -> Html\) \}\n/, "what makes a level is given the level below it");
	assert.match(paged, /\tPage : \{ levels : List\(Level\) \}\n/);
	// The list, in the order of Root's numbers: a page without params takes no path; one with reads
	// its own from it, by its route's pattern alone; a layout below the root layout is a level
	// before the page, given the level below it.
	assert.match(
		paged,
		/\tpages : List\(Box\(Str -> Page\)\)\n\tpages = \[\n\t\t# \/blog\/new \(routes\/blog\/new\/\+page\.rocx\)\n\t\tBox\.box\(\n\t\t\t\|_\| \{\n\t\t\t\t\{\n\t\t\t\t\tlevels: \[\n\t\t\t\t\t\t\{ key: "routes\/blog\/\+layout\.rocx", make: Box\.box\(\|below\| Html\.component\(\|\| Route_BlogLayout\.view!\(\{ params: \|\| \{\}, meta: \|\| \{\}, children: below \}\)\)\) \},\n\t\t\t\t\t\t\{ key: "routes\/blog\/new\/\+page\.rocx", make: Box\.box\(\|_\| Html\.component\(\|\| Route_BlogNewPage\.view!\(\{ params: \|\| \{\} \}\)\)\) \},\n\t\t\t\t\t\],\n\t\t\t\t\}\n\t\t\t\},\n\t\t\),\n\t\t# \/ \(routes\/\+page\.rocx\)\n/,
	);
	assert.match(
		paged,
		/\t\t# \/blog\/\[slug\] \(routes\/blog\/\[slug\]\/\+page\.rocx\)\n\t\tBox\.box\(\n\t\t\t\|path\| \{\n\t\t\t\tsegments = path\.split_on\("\/"\)\.keep_if\(\|segment\| !segment\.is_empty\(\)\)\.map\(Server\.decode_segment\)\n\t\t\t\tparams = \{ slug: segments\.get\(1\) \?\? "" \}\n\t\t\t\t\{\n\t\t\t\t\tlevels: \[\n\t\t\t\t\t\t\{ key: "routes\/blog\/\+layout\.rocx", make: Box\.box\(\|below\| Html\.component\(\|\| Route_BlogLayout\.view!\(\{ params: \|\| \{\}, meta: \|\| \{\}, children: below \}\)\)\) \},\n\t\t\t\t\t\t\{ key: "routes\/blog\/\[slug\]\/\+page\.rocx slug=\$\{Server\.encode_segment\(params\.slug\)\}", make: Box\.box\(\|_\| Html\.component\(\|\| Route_BlogSlugPage\.view!\(\{ params: \|\| params \}\)\)\) \},\n\t\t\t\t\t\],\n\t\t\t\t\}\n\t\t\t\},\n\t\t\),\n\t\tPaged\.last,\n\t\]\n/,
		"the keys are Root's, so the blog's layout is kept from one post to another; the list ends with `last`",
	);
	// The pages are in the order of Root's numbers.
	const root = rootModule(table, { sources });
	const numbers = [...root.matchAll(/^\t\t\tPage(\w+?)(?:\(_\))? => (\d+)$/gm)].map((match) => [match[1], Number(match[2])]);
	assert.deepEqual(numbers, [["BlogNew", 0], ["Root", 1], ["BlogSlug", 2]]);
	assert.deepEqual([...paged.matchAll(/^\t\t# (\S+) \(routes\//gm)].map((match) => match[1]), ["/blog/new", "/", "/blog/[slug]"]);
	assert.match(paged, /\tpage : At -> Page\n\tpage = \|at\|\n\t\tmatch List\.get\(Paged\.pages, at\.number\) \{\n\t\t\tOk\(found\) => Box\.unbox\(found\)\(at\.path\)\n\t\t\tErr\(_\) => Paged\.missing\(at\.path\)\n\t\t\}\n/, "the page the document names, or the error page");
	assert.match(paged, /\tmissing : Str -> Page\n\tmissing = \|path\| \{\n\t\t\{\n\t\t\tlevels: \[\n\t\t\t\t\{ key: "404 \$\{path\}", make: Box\.box\(\|_\| Paged\.failed\(404, "nothing at \$\{path\}"\)\) \},\n\t\t\t\],\n\t\t\}\n\t\}\n/, "no page: the error page, keyed as Root keys it");
	assert.match(paged, /\tlast : Box\(Str -> Page\)\n\tlast = Box\.box\(\n\t\t\|_\| \{\n\t\t\t\{\n\t\t\t\tlevels: \[\n\t\t\t\t\t\{ key: "rocx:pages, and nothing after them", make: Box\.box\(\|_\| Html\.empty\(\)\) \},\n\t\t\t\t\],\n\t\t\t\}\n\t\t\},\n\t\)\n/, "what ends the list names one text, which the splitter finds the list by (split/'s pages::MARKER)");
	assert.match(paged, /\tkey : At, U64 -> Str\n\tkey = \|at, depth\| \{\n\t\tlevels = Paged\.page\(at\)\.levels\n\t\tmatch List\.get\(levels, depth\) \{\n\t\t\tOk\(level\) => level\.key\n/);
	assert.match(paged, /\tlevel! : \(\(\) => At\), U64 => Html\n\tlevel! = \|at!, depth\| Html\.switched\(\|\| Ok\(Paged\.key\(at!\(\), depth\)\), \|\| Paged\.made!\(at!, depth\), Html\.empty\(\)\)\n/, "a keyed part, as Root's level is");
	assert.match(paged, /\tmade! : \(\(\) => At\), U64 => Html\n\tmade! = \|at!, depth\|\n\t\tmatch List\.get\(Paged\.page\(at!\(\)\)\.levels, depth\) \{\n\t\t\tOk\(level\) => Box\.unbox\(level\.make\)\(\[Paged\.level!\(at!, depth \+ 1\)\]\)\n\t\t\tErr\(_\) => Html\.empty\(\)\n\t\t\}\n/);
	assert.match(paged, /\tguarded! = \|children\| Errored\.view!\(\{ fallback: \|failure, _retry\| Paged\.failed\(Paged\.status_of\(failure\), Errored\.text\(failure\)\), children: children \}\)/);
	assert.match(paged, /\tfailed = \|status, problem\| Html\.join\(\[Html\.component\(\|\| HttpStatusCode\.view!\(\{ code: status \}\)\), Html\.component\(\|\| Route_RootError\.view!\(\{ status: \|\| status, problem: \|\| problem \}\)\)\]\)/);
	assert.match(paged, /^\tbuild : Str\n\tbuild = "0badc0de"$/m);
	// What the runtime is told: no pages (so any path may be one, and the server's document settles
	// it), and the endpoints that take a POST (D-095).
	const told = (module) => JSON.parse(JSON.parse(/^\troutes = (".*")$/m.exec(module)[1].replace(/\\\$/g, "$")));
	assert.deepEqual(told(paged), { posts: ["/api/blog/[slug]"] });
	// What is the same in both roots is the same text: the imports, and from `guarded!` to the end
	// but for the table.
	const tail = (module, name) => module.slice(module.indexOf("\t## What is inside the root layout")).replace(/^\t## (The app's pages, as|What the browser's runtime)[\s\S]*?^\troutes = .*$/m, "").replaceAll(`${name}.`, "X.");
	assert.equal(tail(paged, "Paged"), tail(root, "Root"));

	// A layout that takes the page's meta: the root layout is given a memo of it, and a layout below
	// it one of its own, made as the layout is (`with_meta!`), so the levels' type names no meta. A
	// page's item answers its meta with its levels; the meta's type is the app's own, a hole in the
	// annotations (`_`). The list is annotated all the same: without it the compiler makes no data
	// of it, and what cuts a build by page finds no list.
	const metaSources = sourcesOf({ takes: ["+layout.rocx", "blog/+layout.rocx"], metas: pageFiles });
	const withMeta = pagedModule(table, { sources: metaSources });
	assert.match(withMeta, /\t\tat! = Solid\.create_memo!\(\|\| \{ number: Router\.page!\(\), path: Router\.location!\(\)\.path \}\)\n\t\tmeta! = Solid\.create_memo!\(\|\| Paged\.page\(at!\(\)\)\.meta\)\n\t\tHtml\.component\(\|\| Route_RootLayout\.view!\(\{ params: \|\| \{\}, meta: meta!, children: \[Paged\.guarded!\(\[Paged\.level!\(at!, 0\)\]\)\] \}\)\)\n/);
	assert.match(withMeta, /\t\t\t\t\{\n\t\t\t\t\tmeta: Route_BlogSlugPage\.meta,\n\t\t\t\t\tlevels: \[\n\t\t\t\t\t\t\{ key: "routes\/blog\/\+layout\.rocx", make: Box\.box\(\|below\| Html\.component\(\|\| Paged\.with_meta!\(\|meta!\| Route_BlogLayout\.view!\(\{ params: \|\| \{\}, meta: meta!, children: below \}\)\)\)\) \},\n/);
	assert.match(withMeta, /\twith_meta! = \|layout!\| \{\n\t\tmeta! = Solid\.create_memo!\(\|\| Paged\.page\(\{ number: Router\.page!\(\), path: Router\.location!\(\)\.path \}\)\.meta\)\n\t\tlayout!\(meta!\)\n\t\}\n/);
	assert.match(withMeta, /\tmissing : Str -> \{ meta : _, levels : List\(Level\) \}\n\tmissing = \|path\| \{\n\t\t\{\n\t\t\tmeta: Route_RootError\.meta,\n\t\t\tlevels: \[/, "no page: the error page's meta, as Root's");
	assert.match(withMeta, /\tpages : List\(Box\(Str -> \{ meta : _, levels : List\(Level\) \}\)\)\n\tpages = \[\n/);
	assert.match(withMeta, /\tpage : At -> \{ meta : _, levels : List\(Level\) \}\n/);
	assert.match(withMeta, /\tlast : Box\(Str -> \{ meta : _, levels : List\(Level\) \}\)\n/);
	assert.match(withMeta, /\tlevel! : \(\(\) => At\), U64 => Html\n\tlevel! = \|at!, depth\| /, "the levels as without a meta");
	assert.doesNotMatch(withMeta, /^\tPage : /m);
	assert.doesNotMatch(paged, /with_meta!/, "no layout below the root layout takes the meta: nothing makes a memo of it");
	// The root layout alone takes it: no layout below needs a memo.
	assert.doesNotMatch(pagedModule(table, { sources: sourcesOf({ takes: ["+layout.rocx"], metas: pageFiles }) }), /with_meta!/);

	// A layout under a param is given that param alone, read by the page's item.
	const langFiles = ["+layout.rocx", "[lang]/+layout.rocx", "[lang]/blog/[slug]/+page.rocx", "+page.rocx"];
	const lang = pagedModule(routeTable(langFiles), { sources: new Map(langFiles.map((file) => [file, component()])) });
	assert.match(
		lang,
		/\t\t\t\tparams = \{ lang: segments\.get\(0\) \?\? "", slug: segments\.get\(2\) \?\? "" \}\n\t\t\t\t\{\n\t\t\t\t\tlevels: \[\n\t\t\t\t\t\t\{ key: "routes\/\[lang\]\/\+layout\.rocx lang=\$\{Server\.encode_segment\(params\.lang\)\}", make: Box\.box\(\|below\| Html\.component\(\|\| Route_LangLayout\.view!\(\{ params: \|\| \{ lang: params\.lang \}, meta: \|\| \{\}, children: below \}\)\)\) \},\n\t\t\t\t\t\t\{ key: "routes\/\[lang\]\/blog\/\[slug\]\/\+page\.rocx lang=\$\{Server\.encode_segment\(params\.lang\)\} slug=\$\{Server\.encode_segment\(params\.slug\)\}", make: /,
	);

	// No root layout, no error page: Root's default document and error page; no page with params,
	// so nothing reads a path's parts.
	const bareFiles = ["+page.rocx", "blog/+layout.rocx", "blog/+page.rocx"];
	const bare = pagedModule(routeTable(bareFiles), { sources: new Map(bareFiles.map((file) => [file, component()])) });
	assert.match(bare, /\t\tPaged\.document\(\[Paged\.guarded!\(\[Paged\.level!\(at!, 0\)\]\)\]\)\n/);
	assert.match(bare, /\tdocument : List\(Html\) -> Html\n\tdocument = \|children\|\n/);
	assert.match(bare, /^import Styles$/m);
	assert.doesNotMatch(bare, /^import pf\.Server$/m);
	assert.match(bare, /Html\.element\("main", \[\], \[Html\.element\("h1", \[\], \[Html\.text\(status\.to_str\(\)\)\]\), Html\.element\("p", \[\], \[Html\.text\(problem\)\]\)\]\)/);

	// A mounted tree's (D-167): its numbers after the app's own, so its list starts later; its
	// table says where the trees are and which it is, for the browser to load another tree's page.
	const tree = pagedModule(table, { sources, first: 7, mounted: [["admin", "jobs"], ["admin", "db"]], tree: 1 });
	assert.match(tree, /\t\tmatch \(if \(at\.number < 7\) Err\(OutOfBounds\) else List\.get\(Paged\.pages, at\.number - 7\)\) \{\n/);
	assert.match(tree, /\{ key: "rocx:pages of a mounted tree, from 7", make: /, "another text than the app's own list's, with its first number");
	assert.doesNotMatch(tree, /rocx:pages, and nothing after them/, "the splitter finds one list by that text: the app's own");
	assert.deepEqual(told(tree), { posts: ["/api/blog/[slug]"], trees: [["admin", "jobs"], ["admin", "db"]], tree: 1 });
	assert.deepEqual(told(pagedModule(table, { sources, mounted: [["admin", "jobs"]] })), { posts: ["/api/blog/[slug]"], trees: [["admin", "jobs"]] }, "the app's own root: no tree of its own");
});

test("Root's meta (D-040): a layout that takes it is given one type for every page under it, which rocx build checks", () => {
	const files = ["+layout.rocx", "+page.rocx", "+error.rocx", "blog/+layout.rocx", "blog/+page.rocx", "about/+page.rocx"];
	const table = routeTable(files);
	const defs = {
		"+layout.rocx": component({ takesMeta: true }),
		"+page.rocx": component({ meta: true, metaFields: ["description", "title"] }),
		"+error.rocx": component({ meta: true, metaFields: ["description", "title"] }),
		"blog/+layout.rocx": component(),
		"blog/+page.rocx": component({ meta: true }),
		"about/+page.rocx": component({ meta: true, metaFields: ["title"] }),
	};
	assert.deepEqual(metaProblems(table, new Map(Object.entries(defs))), [
		"✗ routes/about/+page.rocx: its meta's fields ({ title }) aren't those of routes/+page.rocx's ({ description, title }): routes/+layout.rocx takes its page's meta, and is given one type of it for every page under it (D-040)",
	], "a meta written otherwise (blog's, a call) is Roc's to check");
	const missing = { ...defs, "about/+page.rocx": component() };
	assert.match(metaProblems(table, new Map(Object.entries(missing)))[0], /^✗ routes\/about\/\+page\.rocx: defines no meta: routes\/\+layout\.rocx takes its page's meta/);
	assert.deepEqual(metaProblems(table, new Map(Object.entries({ ...missing, "+layout.rocx": component() }))), [], "a layout that takes no meta is given none");
	const noError = routeTable(["+layout.rocx", "+page.rocx"]);
	assert.match(metaProblems(noError, new Map(Object.entries(defs)))[0], /^✗ routes\/\+layout\.rocx: a path no page has is given no meta: .*add routes\/\+error\.rocx with a meta/);
	assert.deepEqual(definitions("meta = {\n\ttitle: \"A, b } c\", # a comment, d: 1\n\tdescription: Text.join([\"x\", \"y\"]),\n}\n\nview! = |{ meta, children, .. }| x").metaFields, ["description", "title"], "a record's fields: strings and comments passed over");
	assert.equal(definitions("meta = AppNotes.meta(\"tasks\")\n\nview! = |_| x").metaFields, undefined, "a call: no fields to compare");
	assert.equal(definitions("meta = { ..base, title: \"x\" }").metaFields, undefined, "a spread: none either");
	assert.equal(definitions("view! = |{ meta, children, .. }| x").takesMeta, true);
	assert.equal(definitions("view! = |props| x").takesMeta, true, "the whole record named: meta among it");
	assert.equal(definitions("view! = |{ children, .. }| x").takesMeta, undefined);
});

test("Routes: a component page's GET is Root's page, after its directory's middleware; a path nothing has, Root's 404 for a browser", () => {
	const files = ["+layout.rocx", "+page.rocx", "+error.rocx", "members/+middleware.roc", "members/+page.rocx", "blog/[slug]/+page.rocx", "api/blog/[slug]/+server.roc"];
	const table = routeTable(files);
	const sources = new Map(files.map((file) => [file, file.endsWith("+server.roc") ? { view: null, meta: false, methods: ["put!"], middleware: null, docs: {} } : component(file === "members/+middleware.roc" ? { view: null, middleware: "Guards.member" } : {})]));
	const routes = routesModule(table, { sources });
	assert.match(routes, /^import pf\.Server\nimport pf\.Endpoint\nimport pf\.Middleware\nimport Handlers\nimport Root\nimport Route_MembersMiddleware\n\nRoutes := /m, "no Html (no page is rendered here); the directory's middleware");
	assert.match(routes, /\t\t\} else if \(segments == \["members"\]\) \{\n\t\t\tif \(method == Get\) \{\n\t\t\t\tMiddleware\.run!\(Route_MembersMiddleware\.middleware, request, context, \|_passed, _handed\| Routes\.page\(200\)\)\n/);
	assert.match(routes, /\} else if \(segments == \[\]\) \{\n\t\t\tif \(method == Get\) \{\n\t\t\t\tRoutes\.page\(200\)\n/, "no params read: Root reads them");
	assert.match(routes, /\} else if \(segments\.len\(\) == 2 and segments\.get\(0\) == Ok\("blog"\)\) \{\n\t\t\tif \(method == Get\) \{\n\t\t\t\tRoutes\.page\(200\)\n\t\t\t\} else \{\n\t\t\t\tEndpoint\.not_allowed\(request, \[Get\]\)/, "a page with params: Root reads them");
	assert.match(routes, /\} else if \(segments\.len\(\) == 3 and segments\.get\(0\) == Ok\("api"\) and segments\.get\(1\) == Ok\("blog"\)\) \{\n\t\t\tparams = \{ slug: segments\.get\(2\) \?\? "" \}\n\t\t\tif \(method == Put\) \{\n\t\t\t\tEndpoint\.respond!\(Handlers\.put_blog_slug\(params\), request, context\)/, "its endpoint, under api/");
	assert.match(routes, /\t\t\} else \{\n\t\t\tif \(wants_html\) \{\n\t\t\t\tRoutes\.by_accept\(Routes\.page\(404\)\)\n\t\t\t\} else \{\n\t\t\t\tRoutes\.by_accept\(Routes\.text\(404, "nothing at \$\{request\.path\}"\)\)\n\t\t\t\}\n\t\t\}/);
	assert.match(routes, /\tpage : U16 -> Server\.Response\n\tpage = \|status\| \{ status: status, headers: \[\], body: Page\(Root\.view!\) \}/);
	assert.doesNotMatch(routes, /Routes\.html|\thtml :|Route_RootLayout|Route_RootError/);
});

test("Routes.pattern: the route that answers a path, as its directory names it, for Server.Request's route", () => {
	const files = ["+page.rocx", "+error.rocx", "blog/+page.rocx", "blog/new/+page.rocx", "blog/[slug]/+page.rocx", "api/items/[id]/+server.roc"];
	const table = routeTable(files);
	const sources = new Map(files.map((file) => [file, file.endsWith("+server.roc") ? { view: null, meta: false, methods: ["get!"], middleware: null, docs: {} } : component()]));
	const routes = routesModule(table, { sources });
	const pattern = routes.slice(routes.indexOf("\tpattern = |path| {"), routes.indexOf("\ttext : U16"));
	assert.match(pattern, /\t\tif \(segments == \["blog", "new"\]\) \{\n\t\t\t"\/blog\/new"\n\t\t\} else if \(segments == \["blog"\]\) \{\n\t\t\t"\/blog"\n/, "fixed paths, in the order Routes.respond! tries them");
	assert.match(pattern, /\} else if \(segments\.len\(\) == 2 and segments\.get\(0\) == Ok\("blog"\)\) \{\n\t\t\t"\/blog\/\[slug\]"\n/, "a param's route, whatever the param");
	assert.match(pattern, /\} else if \(segments == \[\]\) \{\n\t\t\t"\/"\n/, "routes/ itself");
	assert.match(pattern, /"\/api\/items\/\[id\]"/, "an endpoint's route");
	assert.match(pattern, /\t\t\} else \{\n\t\t\t""\n\t\t\}\n\t\}/, "nothing answers: no route");
	assert.doesNotMatch(routes, /rocx\/call/, "no server functions, no call routes (D-023)");
	assert.match(routesModule(routeTable([]), { sources: new Map() }), /\tpattern = \|_path\| ""\n/, "no routes: none, and no unused variable");
});

test("Routes answers whether a path is a page (D-226): a browser with no table of the pages asks before it navigates, and an endpoint's path says it is none before the endpoint or its middleware runs", () => {
	const files = ["+page.rocx", "+error.rocx", "blog/[slug]/+page.rocx", "admin/+middleware.roc", "admin/+page.rocx", "admin/export/+server.roc", "api/items/[id]/+server.roc", "admin/jobs/+mount.roc"];
	const table = routeTable(files);
	const sources = new Map(files.map((file) => [file, file.endsWith("+server.roc") ? { view: null, meta: false, methods: ["get!"], middleware: null, docs: {} } : component(file === "admin/+middleware.roc" ? { view: null, middleware: "Guards.admin" } : {})]));
	const routes = routesModule(table, { sources });
	// The question, after a mounted tree's paths (its own router answers for them, behind the
	// folder's middleware) and the host's asks about channels, and before every route of the app's:
	// so before an endpoint, and before the middleware of the folder it is in.
	assert.match(
		routes,
		/\t\tif \(segments\.take_first\(2\) == \["admin", "jobs"\]\) \{\n\t\t\tMiddleware\.run!\(Route_AdminMiddleware\.middleware, request, context, \|passed, handed\| AdminJobsRoutes\.respond!\(passed, handed\)\)\n\t\t\} else if \(Endpoint\.channel_asked\(request\) != None\) \{\n\t\t\t[^\n]*\n\t\t\} else if \(Server\.asks_page\(request\) and Routes\.not_page\(request\.path\)\) \{\n\t\t\tServer\.not_a_page\n\t\t\} else if \(segments == \["admin", "export"\]\) \{\n/,
	);
	assert.match(routes, /\tnot_page : Str -> Bool\n\tnot_page = \|path\| \{\n\t\troute = Routes\.pattern\(path\)\n\t\troute != "" and !Routes\.page_routes\.contains\(route\)\n\t\}\n/, "a route of the app's that is no page; a path nothing has is not one (the error page answers it)");
	assert.match(routes, /\tpage_routes : List\(Str\)\n\tpage_routes = \["\/admin", "\/", "\/blog\/\[slug\]"\]\n/, "the pages, by their routes; no endpoint's");
	// A dev build's stories are pages too.
	const story = { file: "Counter.rocx", module_path: "Counter", component: "Counter", name: "At ten", def: "story_at_ten", line: 3, tested: false, id: "Counter/at-ten", alias: "StoryCounter" };
	assert.match(routesModule(table, { sources, stories: [story] }), /\t\troute != "" and !Routes\.page_routes\.contains\(route\) and !path\.starts_with\("\/__rocx\/stories\/"\)\n/);
	// An app of pages alone has nothing to say it of; and in an app of one page nothing asks (its
	// browser's root has the table), so its router is what it was.
	const pagesOnly = ["+page.rocx", "about/+page.rocx"];
	assert.doesNotMatch(routesModule(routeTable(pagesOnly), { sources: new Map(pagesOnly.map((file) => [file, component()])) }), /asks_page|not_page|page_routes/);
	const onePage = ["+page.rocx", "api/items/[id]/+server.roc"];
	assert.doesNotMatch(routesModule(routeTable(onePage), { sources: new Map(onePage.map((file) => [file, file.endsWith("+server.roc") ? { view: null, meta: false, methods: ["get!"], middleware: null, docs: {} } : component()])) }), /asks_page|not_page|page_routes/);
});

test("routes: a +middleware.roc runs around every route file in its directory and below, outermost first; routes/'s is App's; a group adds nothing to the path (D-103)", () => {
	const files = ["+layout.rocx", "+page.rocx", "+error.rocx", "+middleware.roc", "(members)/+middleware.roc", "(members)/+layout.rocx", "(members)/account/+page.rocx", "(members)/account/edit/+page.rocx", "(members)/api/account/+server.roc", "(members)/admin/+middleware.roc", "(members)/admin/+page.rocx", "open/+page.rocx", "api/open/+server.roc"];
	const table = routeTable(files);
	const said = { "+middleware.roc": "Middlewares.default", "(members)/+middleware.roc": "Middlewares.signed_in", "(members)/admin/+middleware.roc": "Middlewares.admin" };
	const sources = new Map(
		files.map((file) => {
			const defs = said[file] ? { view: null, middleware: said[file] } : { "(members)/api/account/+server.roc": { view: null, methods: ["get!"] }, "api/open/+server.roc": { view: null, methods: ["post!"] } }[file];
			return [file, component(defs ?? {})];
		}),
	);
	assert.deepEqual(
		table.pages.map((page) => [page.path, page.name, page.module, page.layouts.map((layout) => layout.module)]).sort(),
		[
			["/", "root", "Route_RootPage", ["Route_RootLayout"]],
			["/account", "account", "Route_MembersAccountPage", ["Route_RootLayout", "Route_MembersLayout"]],
			["/account/edit", "account_edit", "Route_MembersAccountEditPage", ["Route_RootLayout", "Route_MembersLayout"]],
			["/admin", "admin", "Route_MembersAdminPage", ["Route_RootLayout", "Route_MembersLayout"]],
			["/open", "open", "Route_OpenPage", ["Route_RootLayout"]],
		],
		"a group is in a module's name and a layout's reach, not in a path or Paths' name",
	);
	assert.deepEqual(table.middlewares.map((each) => each.module).sort(), ["Route_MembersAdminMiddleware", "Route_MembersMiddleware", "Route_RootMiddleware"]);
	const routes = routesModule(table, { sources });
	const pageAt = (segments) => new RegExp(`if \\(segments == \\[${segments}\\]\\) \\{\\n(?:\\t\\t\\tparams = \\{\\}\\n)?\\t\\t\\tif \\(method == Get(?: and wants_html)?\\) \\{\\n\\t\\t\\t\\t(?:Routes\\.by_accept\\((.+)\\)|(.+))\\n`);
	const pageAnswer = (segments) => {
		const found = pageAt(segments).exec(routes);
		return found?.[1] ?? found?.[2];
	};
	assert.equal(pageAnswer('"account"'), "Middleware.run!(Route_MembersMiddleware.middleware, request, context, |_passed, _handed| Routes.page(200))", "its group's");
	assert.equal(pageAnswer('"account", "edit"'), "Middleware.run!(Route_MembersMiddleware.middleware, request, context, |_passed, _handed| Routes.page(200))", "a directory's runs around the ones below it too");
	assert.equal(pageAnswer('"admin"'), "Middleware.run!(Route_MembersMiddleware.middleware, request, context, |passed_1, handed_1| Middleware.run!(Route_MembersAdminMiddleware.middleware, passed_1, handed_1, |_passed, _handed| Routes.page(200)))", "outermost first, each given what the one around it handed on");
	assert.equal(pageAnswer('"api", "account"'), "Middleware.run!(Route_MembersMiddleware.middleware, request, context, |passed, handed| Endpoint.respond!(Handlers.get_account(params), passed, handed))", "a page's endpoint under api/, in the same group: the same middleware");
	assert.equal(pageAnswer('"open"'), "Routes.page(200)", "routes/'s is App's, around every request: not here");
	assert.match(routes, /^import Root\nimport Route_MembersAdminMiddleware\nimport Route_MembersMiddleware\n\nRoutes := /m);
	assert.doesNotMatch(routes, /Route_RootMiddleware/);
	assert.deepEqual(
		routeList(table, sources).map((row) => `${row.method} ${row.path} ${row.file} ${row.middleware ?? "-"}`),
		[
			"GET / routes/+page.rocx Middlewares.default",
			"GET /account routes/(members)/account/+page.rocx Middlewares.default → Middlewares.signed_in",
			"GET /account/edit routes/(members)/account/edit/+page.rocx Middlewares.default → Middlewares.signed_in",
			"GET /admin routes/(members)/admin/+page.rocx Middlewares.default → Middlewares.signed_in → Middlewares.admin",
			"GET /api/account routes/(members)/api/account/+server.roc Middlewares.default → Middlewares.signed_in",
			"POST /api/open routes/api/open/+server.roc Middlewares.default",
			"GET /open routes/open/+page.rocx Middlewares.default",
			"* (anything else) routes/+error.rocx Middlewares.default",
		],
		"rocx routes says what runs around each, outermost first",
	);
	assert.deepEqual(middlewareProblems(table, sources), []);
	const named = new Map([...sources, ["+layout.rocx", component({ middleware: "Middlewares.signed_in" })], ["api/open/+server.roc", component({ view: null, methods: ["post!"], middleware: "Middlewares.signed_in" })], ["(members)/admin/+middleware.roc", component({ view: null })]]);
	assert.deepEqual(
		middlewareProblems(table, named).map((line) => line.split(": ")[0]),
		["✗ routes/(members)/admin/+middleware.roc", "✗ routes/api/open/+server.roc", "✗ routes/+layout.rocx"],
		"a +middleware.roc that names none; a route file that names its own",
	);
	assert.match(middlewareProblems(table, named)[1], /defines middleware, which nothing would run: a directory's \+middleware\.roc says what runs around its route files\. Move the line to routes\/api\/open\/\+middleware\.roc/);
	// A +middleware.roc with no route file in its directory or below it guards nothing: a warning.
	assert.deepEqual(idleMiddlewares(table), []);
	const emptied = routeTable([...files, "(gone)/+middleware.roc", "(gone)/+layout.rocx", "(members)/old/+middleware.roc"]);
	assert.deepEqual(
		idleMiddlewares(emptied).map((line) => line.split(": ")[0]),
		["⚠ routes/(gone)/+middleware.roc", "⚠ routes/(members)/old/+middleware.roc"],
		"a group with only a layout left, a directory with nothing; routes/'s own runs around every request",
	);
	assert.match(idleMiddlewares(emptied)[0], /guards nothing: no page, endpoint or channel is in its directory or below it/);
	assert.throws(() => routeTable(["(a)/x/+page.rocx", "(b)/x/+page.rocx"]), /both answer \/x/);
	assert.throws(() => routeTable(["(a)/x/+server.roc", "x/+server.roc"]), /both answer \/x/);
	assert.throws(() => routeTable(["+middleware.rocx"]), /plain Roc: call it \+middleware\.roc/);
	assert.throws(() => routeTable(["(Members)/+page.rocx"]), /or a group, which adds nothing to the path/);
	assert.throws(() => routeTable(["(app)/+error.rocx"]), /an error page is the app's/);
});

test("route files' views: a page, a layout and the error page are components, which define view!", () => {
	const files = ["+layout.rocx", "+page.rocx", "+error.rocx", "old/+page.rocx"];
	const table = routeTable(files);
	const sources = new Map([
		["+layout.rocx", component({ view: "view" })],
		["+page.rocx", component()],
		["+error.rocx", component({ view: null })],
		["old/+page.rocx", component()],
	]);
	assert.deepEqual(viewProblems(table, sources), [
		"✗ routes/+layout.rocx: a layout is a component, which defines view!: `view! = |{ meta, children, params }| …`",
		"✗ routes/+error.rocx: an error page is a component, which defines view!: `view! = |{ status, problem }| …`",
	]);
	assert.deepEqual(viewProblems(table, new Map(files.map((file) => [file, component()]))), []);
});

test("App: the program, with the jobs the app's modules define (found by rocx build) and its migrations, in order", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-app-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	try {
		put("Jobs.roc", 'import jobs.Job\n\nJobs := [].{\n\twelcome : Job.Kind({ member : I64 })\n\twelcome = Job.define(\n\t\t{ name: "welcome" },\n\t\t|_| Ok({}),\n\t)\n\n\tnightly = Job.define({ name: "nightly" }, |{}| Ok({}))\n\n\tonce = Job.define({ attempts: 1, name: "once", timeout_ms: 60_000 }, |{}| Ok({}))\n}\n');
		put("Server/Mail.rocx", 'import jobs.Job\n\nMail := [].{\n\t# old = Job.define({ name: "old" }, |{}| Ok({}))\n\tsend = Job.define({ name: "mail" }, |{}| Ok({}))\n}\n');
		put("Server/Mail.roc", 'Mail := [].{\n\tsend = Job.define({ name: "mail" }, |{}| Ok({}))\n}\n\n# rocx: generated from Mail.rocx: edit that file\n');
		put("routes/members/+server.roc", 'import jobs.Job\n\nreminder = Job.define({ name: "reminder" }, |{}| Ok({}))\n\nget! = |_| Ok(1)\n');
		put("Generated/Copy.roc", 'Copy := [].{\n\tx = Job.define({ name: "welcome" }, |{}| Ok({}))\n}\n');
		put("build/client/Jobs.roc", 'Jobs := [].{\n\twelcome = Job.define({ name: "welcome" }, |{}| Ok({}))\n}\n');
		put("migrations/0010_later.sql", "select 2;");
		put("migrations/0002-first.sql", "select 1;");
		put("migrations/README.md", "not a migration");
		const table = routeTable(["members/+server.roc"]);
		const { jobs, problems } = jobsIn(dir, table);
		assert.deepEqual(problems, []);
		assert.deepEqual(
			jobs.map(({ name, define, module, file, line }) => [name, define, module, file, line]),
			[
				["welcome", "welcome", "Jobs", "Jobs.roc", 5],
				["nightly", "nightly", "Jobs", "Jobs.roc", 10],
				["once", "once", "Jobs", "Jobs.roc", 12],
				["mail", "send", "Server/Mail", "Server/Mail.rocx", 5],
				["reminder", "reminder", "Generated/Route_MembersServer", "routes/members/+server.roc", 3],
			],
			"a route file's top is its module's block; Generated/, build/ and the .roc a .rocx file became are rocx's; a kind found by its record's name wherever it is",
		);
		assert.deepEqual(migrationsIn(dir), ["0002-first.sql", "0010_later.sql"]);
		const app = appModule({ jobs, migrations: migrationsIn(dir), jobsPackage: "jobs" });
		assert.match(app, /^import pf\.Server\nimport pf\.Endpoint\nimport pf\.Middleware\nimport pf\.Plugin\nimport pf\.Trace\nimport jobs\.Job\nimport Routes\nimport \.\.\/Jobs as Jobs\nimport Route_MembersServer\nimport \.\.\/Server\/Mail as ServerMail\nimport "\.\.\/migrations\/0002-first\.sql" as m0002_first : Str\nimport "\.\.\/migrations\/0010_later\.sql" as m0010_later : Str\n\nApp := \[\]\.\{$/m);
		assert.match(app, /\tConfig\(given\) := \{\n\t\tinit! : Str => Try\(given, Str\),\n\t\tcross_site : \[Refused, Allowed\] \?\? Refused,\n\t\tdatabase : \[Postgres, Sqlite\(Str\), Turso\(Str\)\] \?\? Sqlite\("data\/app\.db"\),\n\t\tplugins : List\(Plugin\.Value\(given\)\) \?\? \[\],\n\t\tlinks : List\(Plugin\.Link\) \?\? \[\],\n\t\}/, "the app's config: its database SQLite's data/app.db unless it says (D-045, D-105; Turso too, D-046); no openapi (a route file's, D-116); no plugins unless it lists them; its own links (D-111)");
		// Under --dev, its places to open (D-111): no stories here (not a dev build's), the OpenAPI
		// page or document only if a route of the app's answers it (D-116), then its own.
		assert.match(app, /\tlinks : List\(Plugin\.Link\) -> List\(Plugin\.Link\)\n\tlinks = \|own\| \{\n\t\tstories = \[\]\n\t\tserved = \[\]\n\t\tstories\.concat\(served\)\.concat\(own\)\n\t\}/);
		assert.match(appModule({ stories: true, openapi: "/openapi.html" }), /\t\tstories = \[\{ label: "Stories", path: "\/__rocx\/stories" \}\]\n\t\tserved = \[\{ label: "OpenAPI", path: "\/openapi\.html" \}\]\n/, "a dev build's stories, and the OpenAPI page its route serves");
		assert.match(app, /\tprogram : Config\(_\) -> _\n\tprogram = \|config\| \{\n\t\t# [^\n]*\n\t\tinit!: config\.init!,\n\t\t# [^\n]*\n\t\trespond!: \|parsed, given\| \{\n\t\t\t# [^\n]*\n\t\t\trequest = \{ \.\.parsed, route: Routes\.pattern\(parsed\.path\) \}\n\t\t\t# [^\n]*\n\t\t\tTrace\.set!\(\[\{ name: "http\.route", value: Text\(request\.route\) \}\]\)\n\t\t\t# [^\n]*\n\t\t\t# [^\n]*\n\t\t\tif \(Endpoint\.channel_asked\(request\) == Close\) \{\n\t\t\t\tRoutes\.closed!\(request\)\n\t\t\t\} else \{\n\t\t\t\tchecked! = \|asked, context\| Routes\.respond!\(asked, context\)\n\t\t\t\t# [^\n]*\n\t\t\t\tanswer = if \(config\.cross_site == Allowed\) checked!\(request, given\) else Middleware\.run!\(Middleware\.same_origin\(\), request, given, checked!\)\n\t\t\t\t# [^\n]*\n\t\t\t\tServer\.clear_flash\(request, answer\)\n\t\t\t\}\n\t\t\},\n/, "the request as the host gives it (one record, its peer in it), with the route that answers it; every URL a route file (D-116); a page view lets the flash go; a channel subscription's end, outside the middleware");
		assert.match(app, /\t\tdatabase: config\.database,\n\t\tmigrations: \[\{ name: "0002-first\.sql", sql: m0002_first \}, \{ name: "0010_later\.sql", sql: m0010_later \}\],\n\t\tactors: \[\],\n\t\t# [^\n]*\n\t\tplugins: \[Plugin\.running\(\{ name: "app", links: App\.links\(config\.links\) \}\)\]\.concat\(config\.plugins\.map\(Plugin\.running\)\),\n\t\troutes: Routes\.claims,\n\t\}/, "the platform's program: the migrations, no actors (the jobs are App.jobs', for the plugin), and no log format (ROCX_LOG's, or the terminal's guess)");
		const none = appModule({});
		assert.match(app, /^\tjobs = \[Job\.handler\(Jobs\.welcome\), Job\.handler\(Jobs\.nightly\), Job\.handler\(Jobs\.once\), Job\.handler\(ServerMail\.send\), Job\.handler\(Route_MembersServer\.reminder\)\]$/m, "App.jobs: the five, for the jobs plugin");
		assert.match(none, /\t\tmigrations: \[\],\n\t\tactors: \[\],/);
		assert.match(none, /\t\tactors: \[\],\n\t\t# [^\n]*\n\t\tplugins: \[Plugin\.running\(\{ name: "app", links: App\.links\(config\.links\) \}\)\]\.concat\(config\.plugins\.map\(Plugin\.running\)\),\n\t\troutes: Routes\.claims,\n\t\}\n\}/, "App.program has no log format; the platform gets the plugins and the app's routes, to check them at start");
		assert.doesNotMatch(none, /jobs\.Job|pf\.Actor|import "|\tjobs = /, "no jobs package named: no App.jobs");
		// A job outside its module's block, or inside a definition, can't be named; two with one name are refused.
		put("Loose.roc", 'import jobs.Job\n\nloose = Job.define({ name: "loose" }, |{}| Ok({}))\n\nLoose := [].{\n\tmake = |{}| {\n\t\tdeep = Job.define({ name: "deep" }, |{}| Ok({}))\n\t\tdeep\n\t}\n}\n');
		put("Again.roc", 'Again := [].{\n\tagain = Job.define({ name: "welcome" }, |{}| Ok({}))\n}\n');
		assert.deepEqual(jobsIn(dir, table).problems, [
			'✗ Loose.roc:3: the job "loose" is defined outside its module\'s block: define it at the top of `Loose := [].{ … }`, as `\tloose = Job.define(…)`, so Generated/App can name it (`Loose.loose`)',
			'✗ Loose.roc:7: the job "deep" is defined inside a definition: define it at the top of `Loose := [].{ … }`, as `\tdeep = Job.define(…)`, so Generated/App can name it (`Loose.deep`)',
			'✗ Jobs.roc:5: there is a job called "welcome" already (Again.roc:2): the workers find a job by its name, so give each its own',
		]);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("App: the actors' methods the app's modules define (found by rocx build), each Actor.handler, a function of {} called; their kinds' names checked (D-068)", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-actors-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	try {
		put("Carts.roc", 'import pf.Actor\n\nCarts := [].{\n\tname = || "cart"\n\tState : { items : List(Str) }\n\n\tinitial : Str -> State\n\tinitial = |_| { items: [] }\n\n\tMethod(input, reply) : Actor.Method(Carts, {}, input, reply)\n\n\tadd : Carts.Method(Str, U64)\n\tadd = Actor.method("add", |{ state, input, .. }| { state: { items: state.items.append(input) }, reply: state.items.len() })\n\n\tmirror = || Actor.method("mirror", |{ state, .. }| { state, reply: state.items })\n\n\tsize = Actor.urgent("size", |{ state, .. }| { state, reply: state.items.len() })\n}\n');
		put("routes/rooms/+server.roc", 'import pf.Actor\n\ncount = Actor.method("count", |{ state, .. }| { state, reply: state })\n\nget! = |_| Ok(1)\n');
		put("Generated/Copy.roc", 'Copy := [].{\n\tname = || "cart"\n\tx = Actor.method("add", |{ state, .. }| { state, reply: 0 })\n}\n');
		put("Jobs.roc", 'import jobs.Job\n\nJobs := [].{\n\tdaily = Job.define({ name: "daily" }, |_context, {}| Ok({}))\n}\n');
		const table = routeTable(["rooms/+server.roc"]);
		const { actors, problems } = actorsIn(dir, table);
		assert.deepEqual(problems, []);
		assert.deepEqual(
			actors.map(({ define, thunk, module, file, line }) => [define, thunk, module, file, line]),
			[
				["add", false, "Carts", "Carts.roc", 13],
				["mirror", true, "Carts", "Carts.roc", 15],
				["size", false, "Carts", "Carts.roc", 17],
				["count", false, "Generated/Route_RoomsServer", "routes/rooms/+server.roc", 3],
			],
			"the methods (an urgent one too), not the kinds",
		);
		const { jobs } = jobsIn(dir, table);
		const app = appModule({ jobs, actors, jobsPackage: "jobs" });
		assert.match(app, /^import jobs\.Job\nimport pf\.Actor\nimport Routes\nimport \.\.\/Carts as Carts\nimport \.\.\/Jobs as Jobs\nimport Route_RoomsServer\n/m, "each module once, jobs' and actors' alike");
		assert.match(app, /^\tjobs = \[Job\.handler\(Jobs\.daily\)\]$/m);
		assert.match(app, /\t\tmigrations: \[\],\n\t\tactors: \[Actor\.handler\(Carts\.add\), Actor\.handler\(Carts\.mirror\(\)\), Actor\.handler\(Carts\.size\), Actor\.handler\(Route_RoomsServer\.count\)\],\n/);
		// A method outside its module's block, or two kinds with one name: refused. A kind is a type,
		// which may be anywhere.
		put("Loose.roc", 'import pf.Actor\n\nLoose := [].{\n\tname = || "loose"\n\tinitial = |_| 0\n}\n\nstray = Actor.method("stray", |{ state, .. }| { state, reply: {} })\n');
		put("Again.roc", 'Again := [].{\n\tname = || "cart"\n\tinitial = |_| 0\n}\n');
		assert.deepEqual(actorsIn(dir, table).problems, [
			'✗ Loose.roc:8: the method "stray" is defined outside its module\'s block: define it at the top of `Loose := [].{ … }`, as `\tstray = Actor.method("…", |{ me, context, state, input }| …)`, so Generated/App can name it (`Loose.stray`)',
			'✗ Carts.roc:4: there is a kind of actor called "cart" already (Again.roc:2): the host finds an actor\'s kind by its name, and keeps its state under it, so give each its own',
		]);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx generate --client, for an app of component pages: the browser's main.roc and what a page loads; Root in both copies, App in the server's", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-client-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	try {
		// The jobs package names the server platform and has no browser.roc: the browser's half doesn't see it.
		put("packages/jobs/main.roc", 'package [Job, Cron] { pf: platform "../../server/platform/main.roc" }\n');
		put("app/main.roc", 'app [program] { charts: "../packages/charts/main.roc", jobs: "../packages/jobs/main.roc", pf: platform "../server/platform/main.roc" }\n\nimport jobs.Job\nimport Generated/App\n\nprogram = App.program({ context: |s| s, middleware: M.none, plugins: [Job.plugin({ jobs: App.jobs })] })\n');
		put("app/routes/+page.rocx", "import pf.Html\n\nview! = |_| <p>Home</p>\n");
		put("app/Jobs.roc", 'import jobs.Job\n\nJobs := [].{\n\tdaily = Job.define({ name: "daily" }, |{}| Ok({}))\n}\n');
		const said = [];
		assert.equal(build([join(dir, "app")], { client: join(dir, "app", "build", "client"), cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		const out = join(dir, "app", "build", "client");
		const main = readFileSync(join(out, "main.roc"), "utf8");
		const web = join(dirname(new URL(import.meta.url).pathname), "..", "web", "platform", "main.roc");
		assert.match(main, /^app \[main!\] \{ charts: "\.\.\/\.\.\/\.\.\/packages\/charts\/main\.roc", pf: platform "(\.\.\/)+[^"]*web\/platform\/main\.roc" \}$/m, "the server's packages, and the web platform, from there");
		assert.ok(existsSync(join(out, /pf: platform "([^"]+)"/.exec(main)[1])) === existsSync(web), "rocx's own web platform");
		assert.match(main, /^import pf\.Html\nimport Generated\/Root\n\nmain! : \(\) => Html\nmain! = \|\| Root\.view!\(\)\n/m);
		assert.doesNotMatch(main, /answer!/, "the web platform requires main! alone: the browser answers no calls");
		assert.equal(main, clientMainModule({ web: /pf: platform "([^"]+)"/.exec(main)[1], packages: ['charts: "../../../packages/charts/main.roc"'], dir: "app" }));
		// The engine's page side and the bootstrap as pages load them: one file, start.js (web/engine.js,
		// then web/start.js), minified, not under --dev (D-075; test/static.test.mjs has both).
		const shipped = readFileSync(join(out, "static", "rocx", "start.js"), "utf8");
		const source = readFileSync(join(dirname(web), "..", "engine.js"), "utf8");
		assert.ok(shipped.length < source.length * 0.7 && !shipped.includes("/**"), "the engine's page side, minified");
		assert.ok(shipped.includes("hydrateDocument(document"), "and the bootstrap after it");
		assert.ok(!existsSync(join(out, "static", "rocx", "runtime.js")), "no runtime.js");
		assert.equal(readFileSync(join(out, "Generated", "Root.roc"), "utf8"), readFileSync(join(dir, "app", "Generated", "Root.roc"), "utf8"), "Root: the same in both copies");
		// One page: no paged root (D-226), and Root says no page's number: the app's wasm is built from
		// main.roc, as it always was.
		assert.ok(!existsSync(join(out, "paged.roc")) && !existsSync(join(out, "Generated", "Paged.roc")), "one page: no paged root");
		assert.doesNotMatch(readFileSync(join(out, "Generated", "Root.roc"), "utf8"), /set_page!|number/);
		assert.match(readFileSync(join(dir, "app", "Generated", "App.roc"), "utf8"), /^import jobs\.Job$[^]*^\tjobs = \[Job\.handler\(Jobs\.daily\)\]$/m, "App.jobs, for the jobs plugin, as the header names its package");
		assert.ok(!existsSync(join(dir, "app", "reference.roc")) && !existsSync(join(out, "reference.roc")), "no reference.roc: the browser's copy renders from the answers the server's page recorded");
		// Built again: what rocx wrote before goes (a page since removed), but the wasm built from it
		// stays as it was, served until its own build replaces it, so a running server's pages hydrate.
		const wasm = join(out, "static", "rocx", "app.wasm");
		writeFileSync(wasm, "the wasm built before");
		put("app/routes/old/+page.rocx", "import pf.Html\n\nview! = |_| <p>Old</p>\n");
		assert.equal(build([join(dir, "app")], { client: out, cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		assert.ok(existsSync(join(out, "Generated", "Route_OldPage.roc")), "the page's browser module, written");
		// Two pages (D-226): the browser's copy has a second root, Generated/Paged.roc, and a second
		// program, paged.roc, which the browser's wasm is built from; main.roc and Root stay, for a
		// phone. Root, the same in both copies still, says each page's number; the app's own folder
		// has no paged root.
		const paged = readFileSync(join(out, "paged.roc"), "utf8");
		assert.match(paged, /^import pf\.Html\nimport Generated\/Paged\n\nmain! : \(\) => Html\nmain! = \|\| Paged\.view!\(\)\n/m);
		assert.equal(paged, pagedMainModule({ web: /pf: platform "([^"]+)"/.exec(main)[1], packages: ['charts: "../../../packages/charts/main.roc"'], dir: "app" }));
		assert.equal(/^app .*$/m.exec(paged)[0], /^app .*$/m.exec(main)[0], "the header main.roc has");
		assert.equal(readFileSync(join(out, "main.roc"), "utf8"), main, "main.roc as it was");
		const twoRoot = readFileSync(join(out, "Generated", "Root.roc"), "utf8");
		assert.equal(twoRoot, readFileSync(join(dir, "app", "Generated", "Root.roc"), "utf8"), "Root: the same in both copies");
		assert.match(twoRoot, /\t\tRouter\.set_page!\(Root\.number\(Solid\.untrack!\(route!\)\)\)\n/);
		assert.match(twoRoot, /\t\t\tPageOld => 0\n\t\t\tPageRoot => 1\n\t\t\tMissing\(_\) => Router\.no_page\n/);
		const pagedRoot = readFileSync(join(out, "Generated", "Paged.roc"), "utf8");
		assert.deepEqual([...pagedRoot.matchAll(/^\t\t# (\S+) \(routes\//gm)].map((match) => match[1]), ["/old", "/"], "its list in the order of Root's numbers");
		assert.match(pagedRoot, /\{ key: "routes\/old\/\+page\.rocx", make: Box\.box\(\|_\| Html\.component\(\|\| Route_OldPage\.view!\(\{ params: \|\| \{\} \}\)\)\) \},/);
		assert.ok(!existsSync(join(dir, "app", "Generated", "Paged.roc")) && !existsSync(join(dir, "app", "paged.roc")), "the paged root is the browser's copy's alone");
		rmSync(join(dir, "app", "routes", "old"), { recursive: true });
		assert.equal(build([join(dir, "app")], { client: out, cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		assert.equal(readFileSync(wasm, "utf8"), "the wasm built before", "app.wasm, untouched by a rebuild");
		assert.ok(!existsSync(join(out, "Generated", "Route_OldPage.roc")), "what rocx wrote for a page that is gone, gone");
		assert.ok(!existsSync(join(out, "paged.roc")) && !existsSync(join(out, "Generated", "Paged.roc")), "one page again: the paged root gone with it");
		assert.doesNotMatch(readFileSync(join(out, "Generated", "Root.roc"), "utf8"), /set_page!|number/);
		assert.ok(existsSync(join(out, "static", "rocx", "start.js")) && existsSync(join(out, "main.roc")), "and the rest, written again");
		// A route file with the html package's Html is refused at its import: every page is a component.
		put("site/routes/+page.rocx", "import html.Html\n\nview = |_| <p>Home</p>\n");
		said.length = 0;
		assert.equal(build([join(dir, "site")], { client: join(dir, "site", "build", "client"), cwd: dir, log: (line) => said.push(line) }), false);
		assert.match(said.join("\n"), /site\/routes\/\+page\.rocx:1:8: import html\.Html: markup is components, written with the platform's Html, which the server renders and the browser hydrates: import pf\.Html/);
		assert.ok(!existsSync(join(dir, "site", "Generated", "Root.roc")) && !existsSync(join(dir, "site", "build", "client", "main.roc")));
		// One written with pf.Html, but `view` (pure): a page is a component, which defines view!.
		put("site/routes/+page.rocx", "import pf.Html\n\nview = |_| <p>Home</p>\n");
		said.length = 0;
		assert.equal(build([join(dir, "site")], { cwd: dir, log: (line) => said.push(line) }), false);
		assert.match(said.join("\n"), /site\/routes\/\+page\.rocx: a page is a component, which defines view!: `view! = \|\{ params \}\| …`/);
		// An app of endpoints alone: its program, with its jobs and migrations.
		put("api/routes/notes/+server.roc", "import pf.Server\nimport pf.Endpoint\n\nget! : { request : Server.Request, params : {}, context : c } => Try(U64, Endpoint.Refusal)\nget! = |_| Ok(1)\n");
		put("api/Jobs.roc", 'import jobs.Job\n\nJobs := [].{\n\tdaily = Job.define({ name: "daily", attempts: 1, timeout_ms: 0 }, |{}| Ok({}))\n}\n');
		put("api/migrations/0001_notes.sql", "create table notes (id bigint);");
		// Jobs, and no jobs package in the header: refused, saying what to add.
		said.length = 0;
		assert.equal(build([join(dir, "api")], { cwd: dir, log: (line) => said.push(line) }), false);
		assert.match(said.join("\n"), /✗ api\/Jobs\.roc:4: the app defines jobs, and its header names no jobs package: add jobs: "…\/packages\/jobs\/main\.roc" to it, and Job\.plugin\(\{ jobs: App\.jobs \}\) to the app's plugins/);
		put("api/main.roc", 'app [program] { queue: "../packages/jobs/main.roc", pf: platform "../server/platform/main.roc" }\n');
		assert.equal(build([join(dir, "api")], { cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		const api = readFileSync(join(dir, "api", "Generated", "App.roc"), "utf8");
		assert.match(api, /^import queue\.Job$[^]*^\tjobs = \[Job\.handler\(Jobs\.daily\)\]$/m, "the jobs package by the name the header gives it");
		assert.match(api, /migrations: \[\{ name: "0001_notes\.sql", sql: m0001_notes \}\]/);
		assert.ok(!existsSync(join(dir, "api", "Generated", "Root.roc")));
		assert.doesNotMatch(readFileSync(join(dir, "api", "Generated", "Api.roc"), "utf8"), /OpenApi|openapi/, "no route names Api.openapi: no document");
		// A route that serves Api.openapi, with no openapi package in the header: refused, saying what to add.
		put("api/routes/openapi.json/+server.roc", "import doc.OpenApi\nimport ../../Generated/Api\n\nrespond! = |{ request, .. }| OpenApi.document_route(request, Api.openapi)\n");
		said.length = 0;
		assert.equal(build([join(dir, "api")], { cwd: dir, log: (line) => said.push(line) }), false);
		assert.match(said.join("\n"), /✗ api\/routes\/openapi\.json\/\+server\.roc:4: it names Api\.openapi, the endpoints' OpenAPI document, and the app's header names no openapi package: add openapi: "…\/packages\/openapi\/main\.roc" to it/);
		put("packages/openapi/main.roc", 'package [OpenApi] { pf: platform "../../server/platform/main.roc" }\n');
		put("api/main.roc", 'app [program] { doc: "../packages/openapi/main.roc", queue: "../packages/jobs/main.roc", pf: platform "../server/platform/main.roc" }\n');
		assert.equal(build([join(dir, "api")], { cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		assert.match(readFileSync(join(dir, "api", "Generated", "Api.roc"), "utf8"), /^import doc\.OpenApi$[^]*^\topenapi : Str$/m, "the document, with packages/openapi by the name the header gives it");
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx generate --client: a directory's middleware (+middleware.roc) is the server's alone; a page that names its own is refused (D-103)", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-client-middleware-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	try {
		put("app/main.roc", 'app [program] { pf: platform "../server/platform/main.roc" }\n\nimport Generated/App\n');
		put("app/routes/+page.rocx", "import pf.Html\n\nview! = |_| <p>Home</p>\n");
		put(
			"app/routes/members/+middleware.roc",
			[
				"import pf.Server",
				"import pf.Middleware",
				"import ../../Middlewares",
				"import ../../Db/Users",
				"",
				"## Members only.",
				"middleware : Middleware({ started : Str }, { started : Str, member : Str })",
				"middleware = Middleware.make(",
				"\t|request, context, next!| if Users.known!(request) Middlewares.member(request, context, next!) else Server.refused(401, \"no\"),",
				")",
				"",
			].join("\n"),
		);
		put("app/routes/members/+page.rocx", "import pf.Html\nimport pf.Server\nimport ../../Ui/Badge\n\n## Members only.\nview! = |_| <p><Badge /> {Server.encode_segment(\"a b\")}</p>\n");
		put("app/Middlewares.roc", "import pf.Env\n\nMiddlewares := [].{\n\tmember = |request, context, next!| next!(request, context)\n}\n");
		put("app/Db/Users.roc", "import pf.Db\n\nUsers := [].{\n\tknown! = |_| Bool.True\n}\n");
		const said = [];
		assert.equal(build([join(dir, "app")], { client: join(dir, "app", "build", "client"), cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		assert.deepEqual(said.filter((line) => line.startsWith("⚠")), [], "nothing the browser's copy reaches is the server's alone");
		const server = readFileSync(join(dir, "app", "Generated", "Route_MembersMiddleware.roc"), "utf8");
		assert.match(server, /^import \.\.\/Middlewares\n/m, "the server's copy, its imports moved to Generated/");
		assert.match(server, /^Route_MembersMiddleware := \[\]\.\{\n## Members only\.\nmiddleware : Middleware/m, "a module, its line on the blank one after the imports");
		assert.doesNotMatch(readFileSync(join(dir, "app", "build", "client", "Generated", "Route_MembersPage.roc"), "utf8"), /Middleware/);
		assert.match(readFileSync(join(dir, "app", "Generated", "Routes.roc"), "utf8"), /Middleware\.run!\(Route_MembersMiddleware\.middleware, request, context, \|_passed, _handed\| Routes\.page\(200\)\)/);
		// A page that names its own: refused, saying where the line goes.
		put("app/routes/members/+page.rocx", "import pf.Html\nimport ../../Middlewares\n\nmiddleware = Middlewares.member\n\nview! = |_| <p>Members</p>\n");
		const refused = [];
		assert.equal(build([join(dir, "app")], { cwd: dir, log: (line) => refused.push(line) }), false);
		assert.match(refused.join("\n"), /routes\/members\/\+page\.rocx: defines middleware, which nothing would run.*Move the line to routes\/members\/\+middleware\.roc/);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx generate --client: a module the browser's copy reaches that imports what only the server has (pf.Db) is a warning, at the import its author wrote; what the browser doesn't reach isn't", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-client-server-only-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	try {
		put("app/main.roc", 'app [program] { pf: platform "../server/platform/main.roc" }\n\nimport Generated/App\n');
		put("app/Notes.roc", 'import pf.Db\n\nNotes := [].{\n\ttitle = "Notes"\n}\n');
		put("app/Shelf.roc", "import Notes\n\nShelf := [].{\n\tname = Notes.title\n}\n");
		put("app/routes/+page.rocx", "import pf.Html\nimport ../Shelf\n\nview! = |_| <p>{Shelf.name}</p>\n");
		// Read only inside a <NoHydration>: the browser's copy leaves the import out, with what is inside.
		put("app/routes/quiet/+page.rocx", "import pf.Html\nimport ../../Notes\n\nview! = |_|\n\t<NoHydration>\n\t\t<p>{Notes.title}</p>\n\t</NoHydration>\n");
		// A page that imports it itself.
		put("app/routes/direct/+page.rocx", "import pf.Html\nimport pf.Db\n\nview! = |_| <p>{Db.name}</p>\n");
		// A module of components nothing imports: the browser never compiles it.
		put("app/Unused.rocx", "import pf.Html\nimport pf.Db\n\nUnused := [].{\n\tview : {} -> Html\n\tview = |_| <p>unused</p>\n}\n");
		const said = [];
		assert.equal(build([join(dir, "app")], { client: join(dir, "app", "build", "client"), cwd: dir, log: (line) => said.push(line) }), true, "a warning, not a failure: the browser's build says the rest");
		assert.deepEqual(said.filter((line) => line.startsWith("⚠")).sort(), [
			"⚠ app/routes/+page.rocx:2: the browser's copy imports ../Shelf, which imports Notes, which imports pf.Db, which only the server has, so the browser's build can't compile it. Use it in an endpoint (+server.roc) or a directory's middleware (+middleware.roc), which the browser's copy leaves out.",
			"⚠ app/routes/direct/+page.rocx:2: the browser's copy imports pf.Db, which only the server has, so the browser's build can't compile it. Use it in an endpoint (+server.roc) or a directory's middleware (+middleware.roc), which the browser's copy leaves out.",
		]);
		// Without --client, nothing to say.
		const quiet = [];
		build([join(dir, "app")], { cwd: dir, log: (line) => quiet.push(line) });
		assert.deepEqual(quiet.filter((line) => line.startsWith("⚠")), []);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx generate --client, for an app of endpoints alone: the browser's copy has no main.roc (the app's own is the server's program, left out), and the build says so", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-client-endpoints-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	try {
		const server = relative(join(dir, "app"), join(dirname(fileURLToPath(import.meta.url)), "..", "server", "platform", "main.roc"));
		put("app/main.roc", `app [program] { pf: platform "${server}" }\n\nimport Generated/App\n\nprogram = App.program({ context: |_| {}, middleware: M.none })\n`);
		put("app/tools/load.roc", `app [program] { pf: platform "../${server}" }\n\nprogram = {}\n`);
		put("app/routes/echo/+server.roc", "import pf.Server\nimport pf.Endpoint\n\npost! : { request : Server.Request, params : {}, context : c, body : {} } => Try(Str, Endpoint.Refusal)\npost! = |{ request }| Ok(Server.text_of(request))\n");
		put("app/Words.roc", "Words := [].{\n\tall = [\"echo\"]\n}\n");
		const said = [];
		const out = join(dir, "app", "build", "client");
		assert.equal(build([join(dir, "app")], { client: out, cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		assert.ok(existsSync(join(dir, "app", "Generated", "App.roc")), "the server's program, as before");
		assert.ok(!existsSync(join(out, "main.roc")) && !existsSync(join(out, "tools", "load.roc")), "no app on the server platform in the browser's copy");
		assert.ok(existsSync(join(out, "Words.roc")) && existsSync(join(out, "Generated", "Api.roc")), "the rest of the copy, as before");
		assert.ok(!existsSync(join(out, "static")), "nothing a page loads");
		assert.ok(said.includes("rocx: app has no component pages and no app on the web platform, so its browser's copy (app/build/client) has no main.roc: the browser has nothing to build"), said.join("\n"));
		// Given a page, the browser's main.roc is written (and the server's still isn't copied).
		put("app/routes/+page.rocx", "import pf.Html\n\nview! = |_| <p>Home</p>\n");
		said.length = 0;
		assert.equal(build([join(dir, "app")], { client: out, cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		assert.match(readFileSync(join(out, "main.roc"), "utf8"), /^app \[main!\] \{ pf: platform "[^"]*web\/platform\/main\.roc" \}$/m);
		assert.ok(!existsSync(join(out, "tools", "load.roc")) && existsSync(join(out, "static", "rocx", "start.js")));
		assert.ok(!said.some((line) => line.includes("nothing to build")), said.join("\n"));
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx generate --client: an app of components with no routes is checked from its own app on the web platform", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-client-components-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	try {
		const web = relative(join(dir, "app"), join(dirname(fileURLToPath(import.meta.url)), "..", "web", "platform", "main.roc"));
		put("app/widget_app.roc", `app [main!] { pf: platform "${web}" }\n\nimport pf.Html\nimport Widget\n\nmain! = || Widget.view!({})\n`);
		put("app/Secret.roc", 'import pf.Env\n\nSecret := [].{\n\tkey = "k"\n}\n');
		put("app/Widget.rocx", "import pf.Html\nimport Secret\n\nWidget := [].{\n\tview! : {} => Html\n\tview! = |{}| <p>{Secret.key}</p>\n}\n");
		const said = [];
		assert.equal(build([join(dir, "app")], { client: join(dir, "out"), cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		assert.deepEqual(said.filter((line) => line.startsWith("⚠")), [
			"⚠ app/Widget.rocx:2: the browser's copy imports Secret, which imports pf.Env, which only the server has, so the browser's build can't compile it. Use it in an endpoint (+server.roc) or a directory's middleware (+middleware.roc), which the browser's copy leaves out.",
		]);
		assert.ok(existsSync(join(dir, "out", "widget_app.roc")), "its own app on the web platform, kept: it is the browser's program");
		assert.ok(!said.some((line) => line.includes("nothing to build")), said.join("\n"));
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("routes: a directory may name a file (sitemap.xml, feed.xml): a dot between letters or digits, its names without it", () => {
	const files = ["sitemap.xml/+server.roc", "[lang]/feed.xml/+server.roc", "[lang]/+page.rocx"];
	const table = routeTable(files);
	const row = (path) => table.servers.find((server) => server.path === path);
	assert.deepEqual([row("/sitemap.xml").name, row("/sitemap.xml").module], ["sitemap_xml", "Route_SitemapXmlServer"]);
	assert.deepEqual([row("/[lang]/feed.xml").name, row("/[lang]/feed.xml").module], ["lang_feed_xml", "Route_LangFeedXmlServer"]);
	assert.ok(matches("/sitemap.xml", "/sitemap.xml"));
	assert.ok(!matches("/sitemap.xml", "/sitemapxxml"));
	assert.ok(matches("/[lang]/feed.xml", "/en/feed.xml"));
	const sources = new Map(files.map((file) => [file, file.endsWith("+page.rocx") ? { view: "view!", meta: false, methods: [], middleware: null, docs: {} } : { view: null, meta: false, methods: ["get!"], middleware: null, docs: {}, handlers: { "get!": { line: 4, body: "", answer: "Str" } }, imports: [] }]));
	const routes = routesModule(table, { sources });
	assert.match(routes, /if \(segments == \["sitemap\.xml"\]\) \{/);
	assert.match(routes, /Endpoint\.respond!\(Handlers\.get_lang_feed_xml\(params\), request, context\)/);
	// The contract's names, and the handlers' modules, without the dots; its URLs with them (D-037).
	const api = apiModule(table, { sources, openapi: "openapi" });
	assert.match(api, /\t## GET \/sitemap\.xml, from routes\/sitemap\.xml\/\+server\.roc\n\tget_sitemap_xml : \{\} -> Endpoint\(context, \{\}, Str\)\n\tget_sitemap_xml = \|_params\| Endpoint\.remote\(Get, "\/sitemap\.xml"\)\n/);
	assert.match(api, /\tget_lang_feed_xml : \{ lang : Str \} -> Endpoint\(context, \{\}, Str\)\n\tget_lang_feed_xml = \|params\| Endpoint\.remote\(Get, "\/\$\{Server\.encode_segment\(params\.lang\)\}\/feed\.xml"\)\n/);
	assert.match(api, /OpenApi\.path\("\/sitemap\.xml", \[\], \[/);
	const handlers = handlersModule(table, { sources });
	assert.match(handlers, /^import Route_LangFeedXmlServer\nimport Route_SitemapXmlServer$/m);
	assert.match(handlers, /\tget_sitemap_xml = \|params\| Endpoint\.bind\(Api\.get_sitemap_xml\(params\), \|request, context, \{\}\| Route_SitemapXmlServer\.get!\(/);
	// A dot that isn't between two letters or digits would make a name Roc can't read.
	for (const part of ["feed.", "a..b", "a.-b", "a-.b"]) assert.throws(() => routeTable([`${part}/+page.rocx`]), /a directory is a path's part in lower case/, part);
	assert.throws(() => routeTable(["feed.xml/+server.roc", "feed-xml/+server.roc"]), /would both be/);
});

test("routes: a directory may start with an underscore, for a path another service names; its names drop it", () => {
	const table = routeTable(["api/_site_verification/+server.roc"]);
	const [route] = table.servers;
	assert.deepEqual([route.path, route.name, route.module], ["/api/_site_verification", "site_verification", "Route_ApiSiteVerificationServer"]);
	for (const part of ["_", "__x", "_-x", "_X"]) assert.throws(() => routeTable([`${part}/+page.rocx`]), /a directory is a path's part in lower case/, part);
	assert.throws(() => routeTable(["_verify/+server.roc", "verify/+server.roc"]), /would both be/);
});

test("routes: .well-known is routed, and no other directory starting with a dot; respond! answers every method nothing else at its path does", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-routes-"));
	try {
		for (const file of [".well-known/oauth-authorization-server/+server.roc", ".hidden/+page.rocx", "mcp/+server.roc", "+page.rocx"]) {
			mkdirSync(dirname(join(dir, file)), { recursive: true });
			writeFileSync(join(dir, file), "");
		}
		assert.deepEqual(findRouteFiles(dir), ["+page.rocx", ".well-known/oauth-authorization-server/+server.roc", "mcp/+server.roc"]);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
	assert.throws(() => routeTable([".hidden/+page.rocx"]), /a directory is a path's part in lower case/);
	const files = [".well-known/oauth-authorization-server/+server.roc", "mcp/+server.roc", "mounted/+page.rocx", "api/mounted/+server.roc", "mcp/+middleware.roc"];
	const table = routeTable(files);
	const known = table.servers.find((server) => server.file.startsWith(".well-known"));
	assert.deepEqual([known.path, known.name, known.module], ["/.well-known/oauth-authorization-server", "well_known_oauth_authorization_server", "Route_WellKnownOauthAuthorizationServerServer"]);

	assert.deepEqual(definitions("import pf.Server\n\nmiddleware = Guards.bearer\n\nrespond! = |{ request, .. }| Server.redirect(\"/\")\n"), { view: null, meta: false, methods: [], middleware: "Guards.bearer", docs: {}, respond: true });
	const sources = new Map([
		[files[0], { view: null, meta: false, methods: ["get!"], middleware: null, docs: {} }],
		[files[1], { view: null, meta: false, methods: ["post!"], middleware: null, docs: {}, respond: true }],
		[files[2], { view: "view!", meta: false, methods: [], middleware: null, docs: {} }],
		[files[3], { view: null, meta: false, methods: [], middleware: null, docs: {}, respond: true }],
		[files[4], { view: null, meta: false, methods: [], middleware: "Guards.bearer", docs: {} }],
	]);
	const routes = routesModule(table, { sources });
	assert.match(routes, /if \(segments == \["\.well-known", "oauth-authorization-server"\]\) \{\n\t\t\tparams = \{\}\n\t\t\tif \(method == Get\) \{\n\t\t\t\tEndpoint\.respond!\(Handlers\.get_well_known_oauth_authorization_server\(params\), request, context\)/);
	assert.match(
		routes,
		/if \(segments == \["mcp"\]\) \{\n\t\t\tparams = \{\}\n\t\t\tif \(method == Post\) \{\n[^\n]*Handlers\.post_mcp[^\n]*\n\t\t\t\} else \{\n\t\t\t\tMiddleware\.run!\(Route_McpMiddleware\.middleware, request, context, \|passed, handed\| Route_McpServer\.respond!\(\{ request: passed, params: params, context: handed \}\)\)\n\t\t\t\}/,
		"post! for a POST; every other method, respond!, behind its directory's middleware",
	);
	assert.match(routes, /if \(segments == \["api", "mounted"\]\) \{\n\t\t\tparams = \{\}\n\t\t\tRoute_ApiMountedServer\.respond!\(\{ request: request, params: params, context: context \}\)\n\t\t\}/, "respond! alone answers every method");
	assert.match(routes, /^import Route_ApiMountedServer\nimport Route_McpMiddleware\nimport Route_McpServer$/m, "a file with respond! is imported; a page, only for its middleware");
	assert.deepEqual(
		routeList(table, sources).map((row) => `${row.method} ${row.path} ${row.middleware ?? "-"}`),
		["GET /.well-known/oauth-authorization-server -", "* /api/mounted -", "POST /mcp Guards.bearer", "* /mcp Guards.bearer", "GET /mounted -"],
	);
	assert.doesNotMatch(apiModule(table, { sources }), /respond/, "respond! isn't an endpoint in Api");
	// A respond! is an endpoint too: never beside a page (D-172).
	assert.throws(() => routeTable(["live/+page.rocx", "live/+server.roc"]), /✗ routes\/live\/\+server\.roc: it and routes\/live\/\+page\.rocx are an endpoint and a page at one path \(\/live\)/);

});

test("channels: a +server.roc's channel! is Api's channel_<path> (CHANNEL, its URL; the browser's copy that alone); Routes answers the host's asks about it behind its directories' middleware, with its hooks, and App its end outside it; a path a channel alone is at answers no HTTP", () => {
	const room = [
		"import pf.Server",
		"import pf.Endpoint",
		"import pf.Channel",
		"",
		"middleware = Members.signed_in",
		"",
		"## Who is in the room.",
		"channel! : { request : Server.Request, params : { room : Str }, context : Str } => Try(Channel(Str, Str, Str), Endpoint.Refusal)",
		"channel! = |{ context, .. }| Ok(Channel.allow(context))",
		"",
		"receive! = |{ said, .. }| Ok({})",
		"on_open! = |{ who, .. }| [who]",
		"on_close! = |_| {}",
		"",
	].join("\n");
	assert.deepEqual(definitions(room).channel, { hooks: ["receive!", "on_open!", "on_close!"] });
	assert.deepEqual(definitions(room).handlers, { "channel!": { line: 9, body: "", answer: "Channel(Str, Str, Str)", params: "{ room : Str }" } }, "its types, from its annotation: what Api's copy is");
	assert.deepEqual(definitions(room).methods, [], "a channel is no HTTP method");
	assert.deepEqual(definitions("get! = |_| Ok(1)\n").channel, undefined);
	assert.deepEqual(definitions("on_open! = |_| []\n").hooks, ["on_open!"], "a hook with no channel, for rocx build to refuse");
	const table = routeTable(["+page.rocx", "rooms/+middleware.roc", "rooms/[room]/+server.roc", "news/+server.roc"]);
	const sources = new Map([
		["+page.rocx", { view: "view!", meta: false, methods: [], middleware: null, docs: {} }],
		["rooms/+middleware.roc", { view: null, meta: false, methods: [], middleware: "Members.signed_in", docs: {} }],
		["rooms/[room]/+server.roc", { view: null, meta: false, methods: [], middleware: null, docs: {}, channel: { hooks: ["receive!", "on_open!", "on_close!"] }, handlers: definitions(room).handlers, imports: definitions(room).imports }],
		["news/+server.roc", { view: null, meta: false, methods: ["get!"], middleware: null, docs: {}, channel: { hooks: [] } }],
	]);
	const api = apiModule(table, { sources, title: "app", openapi: "openapi" });
	assert.match(api, /\t## The channel at \/rooms\/\[room\], from routes\/rooms\/\[room\]\/\+server\.roc \(`Endpoint\.subscribe!`, `Endpoint\.publish!`\)\n\tchannel_rooms_room : \{ room : Str \} -> Endpoint\(context, \{\}, Channel\(Str, Str, Str\)\)\n\tchannel_rooms_room = \|params\| Endpoint\.remote\(Channel, "\/rooms\/\$\{Server\.encode_segment\(params\.room\)\}"\)\n/, "its Channel(who, message, said), from channel!'s annotation");
	assert.match(api, /^import pf\.Channel$/m, "the module its type names");
	assert.match(api, /\tchannel_news = \|_params\| Endpoint\.remote\(Channel, "\/news"\)/);
	assert.match(handlersModule(table, { sources }), /\tchannel_rooms_room = \|params\| Endpoint\.bind\(Api\.channel_rooms_room\(params\), \|request, context, \{\}\| Route_RoomsRoomServer\.channel!\(\{ request: request, params: params, context: context \}\)\)\n/);
	assert.doesNotMatch(api, /OpenApi\.path\("\/rooms/, "a channel isn't in the OpenAPI document");
	const browser = apiModule(table, { sources, client: true });
	assert.match(browser, /\tchannel_rooms_room = \|params\| Endpoint\.remote\(Channel, "\/rooms\/\$\{Server\.encode_segment\(params\.room\)\}"\)\n/);
	assert.match(browser, /\tchannel_news = \|_params\| Endpoint\.remote\(Channel, "\/news"\)\n/);
	assert.doesNotMatch(browser, /Route_RoomsRoomServer|on_open|receive/, "the browser's copy: its method, URL and types alone");
	assert.match(browser, /\tchannel_rooms_room : \{ room : Str \} -> Endpoint\(context, \{\}, Channel\(Str, Str, Str\)\)\n/);
	const routes = routesModule(table, { sources });
	assert.match(routes, /^import Route_RoomsRoomServer$/m, "the module whose hooks it calls");
	assert.match(routes, /^import Api\nimport Handlers$/m, "Handlers for each channel's check, Api for what its hooks are given");
	assert.match(routes, /\t\tif \(Endpoint\.channel_asked\(request\) != None\) \{\n\t\t\tRoutes\.channel!\(segments, request, context\)\n\t\t\} else if /, "the host's asks first, whatever the path");
	assert.match(
		routes,
		/\tchannel! = \|segments, request, context\| \{\n\t\tif \(segments == \["news"\]\) \{\n\t\t\tparams = \{\}\n\t\t\tEndpoint\.channel!\(Handlers\.channel_news\(params\), request, context, \{ opened!: \|_who, _tab\| \[\], received!: \|_who, _tab, _said\| Err\(Status\(404, "\/news takes nothing pages say: its route has no receive!"\)\), closes: Bool\.False \}\)\n\t\t\} else if \(segments\.len\(\) == 2 and segments\.get\(0\) == Ok\("rooms"\)\) \{\n\t\t\tparams = \{ room: segments\.get\(1\) \?\? "" \}\n\t\t\tMiddleware\.run!\(Route_RoomsMiddleware\.middleware, request, context, \|passed, handed\| Endpoint\.channel!\(Handlers\.channel_rooms_room\(params\), passed, handed, \{ opened!: \|who, tab\| Route_RoomsRoomServer\.on_open!\(\{ params: params, who: who, tab: tab, channel: Api\.channel_rooms_room\(params\) \}\), received!: Endpoint\.receiving\(Api\.channel_rooms_room\(params\), \|who, tab, said\| Route_RoomsRoomServer\.receive!\(\{ params: params, who: who, tab: tab, said: said, channel: Api\.channel_rooms_room\(params\) \}\)\), closes: Bool\.True \}\)\)\n\t\t\} else \{\n\t\t\tRoutes\.text\(404, "no channel at \$\{request\.path\}"\)\n\t\t\}\n\t\}/,
		"each behind its directories' middleware, the hooks it has, defaults for the others",
	);
	assert.match(
		routes,
		/\tclosed! = \|request\| \{\n\t\tsegments = [^\n]*\n\t\tif \(segments\.len\(\) == 2 and segments\.get\(0\) == Ok\("rooms"\)\) \{\n\t\t\tparams = \{ room: segments\.get\(1\) \?\? "" \}\n\t\t\tEndpoint\.closed!\(Api\.channel_rooms_room\(params\), request, \|who, tab, why\| Route_RoomsRoomServer\.on_close!\(\{ params: params, who: who, tab: tab, why: why, channel: Api\.channel_rooms_room\(params\) \}\)\)\n\t\t\} else \{\n\t\t\tServer\.response\(\{ status: 204 \}\)\n\t\t\}\n\t\}/,
		"on_close!, for the channels that have it, outside any middleware",
	);
	assert.doesNotMatch(routes, /if \(segments\.len\(\) == 2 and segments\.get\(0\) == Ok\("rooms"\)\) \{\n\t\t\tparams = \{ room: segments\.get\(1\) \?\? "" \}\n\t\t\tif \(method/, "a path a channel alone is at answers no HTTP request: nothing is there");
	assert.match(routes, /if \(segments == \["news"\]\) \{\n\t\t\tparams = \{\}\n\t\t\tif \(method == Get\) \{\n\t\t\t\tEndpoint\.respond!\(Handlers\.get_news\(params\), request, context\)/, "a channel beside an endpoint's methods leaves them as they were");
	const none = routesModule(routeTable(["+page.rocx"]), { sources: new Map([["+page.rocx", { view: "view!", meta: false, methods: [], middleware: null }]]) });
	assert.match(none, /\t\tif \(Endpoint\.channel_asked\(request\) != None\) \{\n\t\t\tRoutes\.text\(404, "no channel at \$\{request\.path\}"\)\n\t\t\} else /, "with no channels, every ask is a 404");
	assert.doesNotMatch(none, /\tchannel! = /, "and no channel! to ask");
	assert.match(none, /\tclosed! = \|_request\| Server\.response\(\{ status: 204 \}\)\n/);
	assert.deepEqual(
		routeList(table, sources).filter((row) => row.method === "CHANNEL"),
		[
			{ method: "CHANNEL", path: "/news", file: "routes/news/+server.roc", middleware: null, side: "server" },
			{ method: "CHANNEL", path: "/rooms/[room]", file: "routes/rooms/[room]/+server.roc", middleware: "Members.signed_in", side: "server" },
		],
	);
	// rocx build: a +server.roc with a channel alone is fine; a hook with no channel isn't.
	const dir = mkdtempSync(join(tmpdir(), "rocx-channels-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	try {
		put("app/main.roc", 'app [program] { pf: platform "../server/platform/main.roc" }\n\nimport Generated/App\n');
		put("app/routes/+page.rocx", "import pf.Html\n\nview! = |_| <p>Home</p>\n");
		put("app/routes/rooms/[room]/+server.roc", room.replace("middleware = Members.signed_in\n\n", ""));
		const said = [];
		assert.equal(build([join(dir, "app")], { client: join(dir, "app", "build", "client"), cwd: dir, log: (line) => said.push(line) }), true, said.join("\n"));
		assert.match(readFileSync(join(dir, "app", "build", "client", "Generated", "Api.roc"), "utf8"), /channel_rooms_room = \|params\| Endpoint\.remote\(Channel/);
		put("app/routes/lobby/+server.roc", "import pf.Channel\n\non_open! = |_| []\n");
		said.length = 0;
		assert.equal(build([join(dir, "app")], { cwd: dir, log: (line) => said.push(line) }), false);
		assert.match(said.join("\n"), /routes\/lobby\/\+server\.roc: on_open! is a channel's hook, and it defines no channel: define channel!, its check/);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("the contract (D-037): Api's types are copied from each handler's annotation, with the imports they name, from Generated/; a handler rocx can't read is refused", () => {
	const board = [
		"import pf.Server",
		"import pf.Endpoint",
		"import pf.Events",
		"import pf.Channel",
		"import ../../../Board exposing [Card]",
		"import ../../../Store",
		"import shop.Cart as C",
		"import ../../../Guards",
		"",
		"middleware = Guards.member",
		"",
		"## The board.",
		"get! : { request : Server.Request, params : { board : Str }, context : Guards.Member }",
		"\t=> Try(List(Board.Column), Endpoint.Refusal)",
		"get! = |{ params, .. }| Store.columns!(params.board)",
		"",
		"post! : {",
		"\trequest : Server.Request,",
		"\tparams : { board : Str },",
		"\tcontext : Guards.Member,",
		"\tbody : { card : Card, totals : List(C.Total) },",
		"} => Try(Str, Endpoint.Refusal)",
		"post! = |_| Ok(\"\")",
		"",
		"events! : { request : Server.Request, params : { board : Str }, context : c } => Try(Events({ at : U64 }), Endpoint.Refusal)",
		"events! = |_| Ok(Events.from_list([], 0))",
		"",
		"channel! : { request : Server.Request, params : { board : Str }, context : c } => Try(Channel(Str, Board.News, []), Endpoint.Refusal)",
		"channel! = |_| Ok(Channel.allow(\"x\"))",
		"",
	].join("\n");
	const defs = definitions(board);
	assert.deepEqual(defs.handlers, {
		"get!": { line: 15, body: "", answer: "List(Board.Column)", params: "{ board : Str }" },
		"post!": { line: 23, body: "{ card : Card, totals : List(C.Total) }", answer: "Str", params: "{ board : Str }" },
		"events!": { line: 26, body: "", answer: "Events({ at : U64 })", params: "{ board : Str }" },
		"channel!": { line: 29, body: "", answer: "Channel(Str, Board.News, [])", params: "{ board : Str }" },
	}, "an annotation over several lines too; the line each is defined at");
	assert.deepEqual(defs.imports.length, 8);
	const table = routeTable(["b/[board]/+server.roc"]);
	const sources = new Map([["b/[board]/+server.roc", defs]]);
	const api = apiModule(table, { sources });
	assert.match(api, /^import pf\.Endpoint\nimport pf\.Server\nimport pf\.Channel\nimport pf\.Events\nimport shop\.Cart as C\nimport \.\.\/Board exposing \[Card\]\n\nApi := /m, "the packages' modules, then the app's, as Generated/ names them: what the types name (Card exposed, C an alias), not Store or Guards");
	assert.match(api, /\tget_b_board : \{ board : Str \} -> Endpoint\(context, \{\}, List\(Board\.Column\)\)\n/);
	assert.match(api, /\tpost_b_board : \{ board : Str \} -> Endpoint\(context, \{ card : Card, totals : List\(C\.Total\) \}, Str\)\n/);
	assert.match(api, /\tevents_b_board : \{ board : Str \} -> Endpoint\(context, \{\}, Events\(\{ at : U64 \}\)\)\n/);
	assert.match(api, /\tchannel_b_board : \{ board : Str \} -> Endpoint\(context, \{\}, Channel\(Str, Board\.News, \[\]\)\)\n/);
	assert.doesNotMatch(api, /Guards|BBoardServer/, "the context stays any: only the handler cares");
	assert.deepEqual(contractProblems(table, sources), []);
	// What rocx build refuses, each at its handler's line.
	const refused = (source, file = "notes/+server.roc") => contractProblems(routeTable([file]), new Map([[file, definitions(source)]]));
	assert.deepEqual(refused("import pf.Server\n\n## Notes.\nget! = |_| Ok([])\n"), [
		"✗ routes/notes/+server.roc:4: get! has no type annotation, and rocx build copies its types into Generated/Api, the app's contract (D-037): annotate it, as get! : { request : Server.Request, params : {}, context : c } => Try(…, Endpoint.Refusal)",
	]);
	assert.deepEqual(refused("channel! = |_| Ok(Channel.allow(1))\n", "rooms/[room]/+server.roc"), [
		"✗ routes/rooms/[room]/+server.roc:1: channel! has no type annotation, and rocx build copies its types into Generated/Api, the app's contract (D-037): annotate it, as channel! : { request : Server.Request, params : { room : Str }, context : c } => Try(Channel(who, message, said), Endpoint.Refusal)",
	]);
	assert.match(refused("post! : Handler\npost! = |_| Ok(1)\n")[0], /^✗ routes\/notes\/\+server\.roc:2: rocx build can't read post!'s types for Generated\/Api: its annotation should be a record of what it is given, then => and a Try of its answer/);
	assert.match(refused("get! : { request : Server.Request, params : {}, context : c } => Try(a, Endpoint.Refusal) where [a.X]\nget! = |_| Ok(1)\n")[0], /a where clause\?/);
	assert.deepEqual(refused("put! : { request : Server.Request, params : {}, context : c } => Try({}, Endpoint.Refusal)\nput! = |_| Ok({})\n"), [
		"✗ routes/notes/+server.roc:2: put! is sent a body (PUT): its annotation's record needs body : … ({} for none), as put! : { request : Server.Request, params : {}, context : c, body : … } => Try(…, Endpoint.Refusal)",
	]);
	// One module that two route files import differently (one exposing a name): imported once.
	const merged = routeTable(["a/+server.roc", "b/c/+server.roc"]);
	const mergedSources = new Map([
		["a/+server.roc", definitions("import ../../Board exposing [Card]\n\nget! : { request : Server.Request, params : {}, context : c } => Try(Card, Endpoint.Refusal)\nget! = |_| Ok(1)\n")],
		["b/c/+server.roc", definitions("import ../../../Board\n\nget! : { request : Server.Request, params : {}, context : c } => Try(Board.Column, Endpoint.Refusal)\nget! = |_| Ok(1)\n")],
	]);
	assert.deepEqual(contractProblems(merged, mergedSources), []);
	assert.match(apiModule(merged, { sources: mergedSources }), /^import pf\.Server\nimport \.\.\/Board exposing \[Card\]\n\nApi := /m, "once, with what either exposes");
	// Two route files whose types name different modules by one name: Api can't import both.
	const two = routeTable(["a/+server.roc", "b/+server.roc"]);
	const clash = contractProblems(two, new Map([
		["a/+server.roc", definitions("import ../../Store\n\nget! : { request : Server.Request, params : {}, context : c } => Try(Store.Item, Endpoint.Refusal)\nget! = |_| Ok(1)\n")],
		["b/+server.roc", definitions("import shop.Store\n\nget! : { request : Server.Request, params : {}, context : c } => Try(Store.Item, Endpoint.Refusal)\nget! = |_| Ok(1)\n")],
	]));
	assert.deepEqual(clash, [
		"✗ routes/b/+server.roc:4: its get! names Store (shop.Store, as Generated/ has it), and routes/a/+server.roc's get! names another Store (../Store): Generated/Api imports the modules both name, so give one of them another name (import … as …)",
	]);
});

test("typed path params (D-092): the types handlers give a path's params are Api's, Paths', Root's and Routes'; a part that doesn't read as its type is no route", () => {
	// A page and its endpoints beside it, under it (D-172): the param is the directory's, wherever it is read.
	const files = ["notes/[id]/+page.rocx", "notes/[id]/json/+server.roc", "notes/[id]/edit/+page.rocx", "notes/[id]/tags/[tag]/+server.roc", "tags/[tag]/+page.rocx", "tags/[tag]/feed/+server.roc"];
	const page = { view: "view!", meta: false, methods: [], middleware: null, docs: {} };
	const handler = (method, params, answer = "Str") => `${method} : { request : Server.Request, params : ${params}, context : c${method === "delete!" || method === "get!" || method === "channel!" ? "" : ", body : {}"} } => Try(${answer}, Endpoint.Refusal)\n${method} = |_| Ok(x)\n`;
	const sources = new Map([
		["notes/[id]/+page.rocx", page],
		["notes/[id]/edit/+page.rocx", page],
		["tags/[tag]/+page.rocx", page],
		["notes/[id]/json/+server.roc", definitions(handler("get!", "{ id : I64 }") + "\n" + handler("channel!", "{ id : I64 }", "Channel(Str, Str, [])"))],
		["notes/[id]/tags/[tag]/+server.roc", definitions(handler("delete!", "{ id : I64, tag : [Work, Home] }", "{}"))],
		["tags/[tag]/feed/+server.roc", definitions(handler("get!", "{ tag : Str }"))],
	]);
	assert.equal(sources.get("notes/[id]/json/+server.roc").handlers["get!"].params, "{ id : I64 }", "the params' type, from the annotation");
	const table = routeTable(files);
	assert.deepEqual(contractProblems(table, sources), []);

	const api = apiModule(table, { sources, openapi: "openapi" });
	assert.match(api, /\tget_notes_id_json : \{ id : I64 \} -> Endpoint\(context, \{\}, Str\)\n\tget_notes_id_json = \|params\| Endpoint\.remote\(Get, "\/notes\/\$\{Server\.encode_param\(params\.id\)\}\/json"\)/, "a typed param's part, as FormBody reads it back");
	assert.match(api, /\tdelete_notes_id_tags_tag : \{ id : I64, tag : \[Work, Home\] \} -> /);
	assert.match(api, /"\/notes\/\$\{Server\.encode_param\(params\.id\)\}\/tags\/\$\{Server\.encode_param\(params\.tag\)\}"/);
	assert.match(api, /\tget_tags_tag_feed : \{ tag : Str \} -> Endpoint\(context, \{\}, Str\)\n\tget_tags_tag_feed = \|params\| Endpoint\.remote\(Get, "\/tags\/\$\{Server\.encode_segment\(params\.tag\)\}\/feed"\)/, "a Str param as before");
	assert.match(api, /OpenApi\.typed_path\("\/notes\/\{id\}\/json", Api\.get_notes_id_json, tags, \[\n\t+OpenApi\.operation\("get", "", "", "", \[OpenApi\.answer\(Api\.get_notes_id_json\(\{ id: 0 \}\), tags\)\]\),/, "its params' schemas from their types; a value of each to name the endpoint with");
	assert.match(api, /Api\.delete_notes_id_tags_tag\(\{ id: 0, tag: Work \}\)/);
	assert.match(api, /OpenApi\.path\("\/tags\/\{tag\}\/feed", \["tag"\], \[/);

	const paths = pathsModule(table, { sources });
	assert.match(paths, /\tnotes_id : \{ id : I64 \} -> Str\n\tnotes_id = \|params\| "\/notes\/\$\{Server\.encode_param\(params\.id\)\}"/);
	assert.match(paths, /\tnotes_id_edit : \{ id : I64 \} -> Str\n/, "a page below the param's directory: the type is the directory's");
	assert.match(paths, /\ttags_tag : \{ tag : Str \} -> Str\n\ttags_tag = \|params\| "\/tags\/\$\{Server\.encode_segment\(params\.tag\)\}"/);

	const routes = routesModule(table, { sources });
	assert.match(routes, /^import pf\.Endpoint$/m);
	assert.match(routes, /\t\t\tread : Try\(\{ id : I64 \}, Str\)\n\t\t\tread = Endpoint\.read_params\(\[\{ name: "id", value: segments\.get\(1\) \?\? "" \}\]\)\n\t\t\tmatch read \{\n\t\t\t\tOk\(params\) => \{/);
	assert.match(routes, /\t\t\t\tErr\(_\) => if \(wants_html\) \{\n\t+Routes\.by_accept\(Routes\.page\(404\)\)/, "a part that doesn't read: the 404 a path nothing has gets");
	assert.match(routes, /read : Try\(\{ id : I64, tag : \[Work, Home\] \}, Str\)/);
	assert.match(routes, /Ok\(_params\) => \{\n\t+if \(method == Get\) \{\n\t+Routes\.page\(200\)/, "a page's path alone, its params read for the match");
	assert.match(routes, /segments\.len\(\) == 3 and segments\.get\(0\) == Ok\("tags"\) and segments\.get\(2\) == Ok\("feed"\)\) \{\n\t\t\tparams = \{ tag: segments\.get\(1\) \?\? "" \}/, "a Str param read as before");
	assert.match(routes, /Err\(_\) => Routes\.text\(404, "no channel at/, "a channel's");

	const root = rootModule(table, { sources });
	assert.match(root, /^import pf\.Endpoint$/m);
	assert.match(root, /PageNotesId\(\{ id : I64 \}\)[,\]]/);
	assert.match(root, /PageNotesIdEdit\(\{ id : I64 \}\)/, "a page below the param's directory: the directory's type");
	assert.match(root, /PageTagsTag\(\{ tag : Str \}\)/);
	assert.match(root, /Ok\(params\) => \{\n\t+PageNotesId\(params\)\n\t+\}\n\t+Err\(_\) => Missing\(path\)/);
	assert.match(root, /"routes\/notes\/\[id\]\/\+page\.rocx id=\$\{Server\.encode_param\(params\.id\)\}"/);

	// What rocx build refuses: one param given two types, and a type a part isn't read as.
	const refused = (more) => contractProblems(table, new Map([...sources, ...more]));
	assert.deepEqual(refused([["notes/[id]/tags/[tag]/+server.roc", definitions(handler("delete!", "{ id : Str, tag : [Work, Home] }", "{}"))]]), [
		"✗ routes/notes/[id]/tags/[tag]/+server.roc:2: delete! gives the param id the type Str, and routes/notes/[id]/json/+server.roc's get! gives it I64: a path's param has one type wherever it is read (D-092)",
	]);
	assert.deepEqual(refused([["tags/[tag]/feed/+server.roc", definitions(handler("get!", "{ tag : Tags.Tag }"))]]), [
		"✗ routes/tags/[tag]/feed/+server.roc:2: get! gives the param tag the type Tags.Tag: a path's param is Str, a number (U64, I64, Dec…), Bool, or a union of tags written out ([Low, High]), which every module rocx writes can name (D-092)",
	]);
});

test("a page's own Params (D-101): its path's params typed where its endpoints are under api/ (D-100), nothing read across; one type per param still", () => {
	const files = ["monitors/[id]/+page.rocx", "monitors/[id]/history/+page.rocx", "api/monitors/[id]/+server.roc"];
	const pageSource = "import pf.Html\n\nParams : { id : I64 }\n\nview! = |{ params }| <p>{params.id.to_str()}</p>\n";
	const pageDefs = definitions(pageSource);
	assert.deepEqual(pageDefs.params, { text: "{ id : I64 }", line: 3 }, "the record as written, and its line");
	assert.equal(definitions("import pf.Html\n\nview! = |_| <p />\n").params, undefined, "none without one");
	assert.deepEqual(definitions("import pf.Html\n\nParams : {\n\tid : I64,\n\tkind : [Up, Down],\n}\n\nview! = |_| <p />\n").params, { text: "{ id : I64, kind : [Up, Down], }", line: 3 }, "over several lines");
	const plainPage = { view: "view!", meta: false, methods: [], middleware: null, docs: {} };
	const handler = "get! : { request : Server.Request, params : { id : I64 }, context : c } => Try(Str, Endpoint.Refusal)\nget! = |_| Ok(\"up\")\n";
	const sources = new Map([
		["monitors/[id]/+page.rocx", pageDefs],
		["monitors/[id]/history/+page.rocx", plainPage],
		["api/monitors/[id]/+server.roc", definitions(handler)],
	]);
	const table = routeTable(files);
	assert.deepEqual(contractProblems(table, sources), []);
	const paths = pathsModule(table, { sources });
	assert.match(paths, /\tmonitors_id : \{ id : I64 \} -> Str\n/, "the page's own type");
	assert.match(paths, /\tmonitors_id_history : \{ id : I64 \} -> Str\n/, "and the pages below its directory");
	assert.match(rootModule(table, { sources }), /PageMonitorsId\(\{ id : I64 \}\)/);
	assert.match(apiModule(table, { sources }), /\tget_monitors_id : \{ id : I64 \} -> Endpoint/, "the endpoint's, from its handler, as before");
	// Without its Params, the page's param is Str: rocx never reads a type from the api/ directory.
	assert.match(pathsModule(table, { sources: new Map([...sources, ["monitors/[id]/+page.rocx", plainPage]]) }), /\tmonitors_id : \{ id : Str \} -> Str\n/);
	// One type per param, as D-092's: a page's Params and a handler below its directory agree, and a
	// type a path's part isn't read as is refused.
	const below = routeTable(["monitors/[id]/+page.rocx", "monitors/[id]/checks/+server.roc"]);
	assert.deepEqual(contractProblems(below, new Map([["monitors/[id]/+page.rocx", definitions(pageSource.replace("I64", "Str"))], ["monitors/[id]/checks/+server.roc", definitions(handler)]])), [
		"✗ routes/monitors/[id]/+page.rocx:3: Params gives the param id the type Str, and routes/monitors/[id]/checks/+server.roc's get! gives it I64: a path's param has one type wherever it is read (D-092)",
	]);
	const odd = contractProblems(table, new Map([...sources, ["monitors/[id]/+page.rocx", definitions(pageSource.replace("I64", "Monitors.Id"))]]));
	assert.match(odd[0], /^✗ routes\/monitors\/\[id\]\/\+page\.rocx:3: Params gives the param id the type Monitors\.Id: a path's param is Str/);
});

test("checked bodies (D-093): a route file's <method>_body makes its contract Endpoint.checked by those rules, in both copies, which import their module; rocx build refuses rules it can't copy", () => {
	const source = [
		"import pf.Server",
		"import pf.Endpoint",
		"import ../../Signup",
		"",
		"## What POST /signup is sent.",
		"post_body = Signup.form",
		"",
		"post! : { request : Server.Request, params : {}, context : c, body : Signup.Account } => Try(Str, Endpoint.Refusal)",
		"post! = |{ body, .. }| Ok(body.name)",
		"",
	].join("\n");
	const defs = definitions(source);
	assert.deepEqual(defs.bodies, { "post!": { rules: "Signup.form", line: 6 } });
	assert.deepEqual(definitions("post_body =\n\tSignup.form\n\npost! = |_| Ok(1)\n").bodies, { "post!": { rules: "Signup.form", line: 1 } }, "on the lines after its =");
	const table = routeTable(["signup/+server.roc"]);
	const sources = new Map([["signup/+server.roc", defs]]);
	assert.deepEqual(contractProblems(table, sources), []);
	for (const client of [false, true]) {
		const api = apiModule(table, { sources, client });
		assert.match(api, /^import \.\.\/Signup$/m, "the rules' module, as the types' are");
		assert.match(api, /\tpost_signup : \{\} -> Endpoint\(context, Signup\.Account, Str\)\n\tpost_signup = \|_params\| Endpoint\.checked\(Endpoint\.remote\(Post, "\/signup"\), Signup\.form\)\n/);
	}
	assert.doesNotMatch(apiModule(routeTable(["a/+server.roc"]), { sources: new Map([["a/+server.roc", definitions("post! : { request : Server.Request, params : {}, context : c, body : {} } => Try(Str, Endpoint.Refusal)\npost! = |_| Ok(\"\")\n")]]) }), /checked/, "none named: read by its type, as before");
	const refused = (text) => contractProblems(table, new Map([["signup/+server.roc", definitions(text)]]));
	assert.deepEqual(refused(source.replace("post_body = Signup.form", "post_body = Form.text(\"name\", [])")), [
		"✗ routes/signup/+server.roc:6: post_body names its rules as a value of another module's (`post_body = Signup.form`), which Generated/Api copies and imports (it imports no route file): move the rules into a module of the app's, and name them so (D-093)",
	]);
	assert.deepEqual(refused(source.replace("post_body", "put_body")), ["✗ routes/signup/+server.roc:6: put_body names the rules put!'s body is read with, and the file has no put!"]);
	assert.deepEqual(refused(source + "\nget_body = Signup.form\n"), ["✗ routes/signup/+server.roc:11: get_body names rules for a body, and GET is sent none: only post!, put! and patch! are (D-093)"]);
});

test("rocx build (D-037): refuses an unannotated handler; a type's module that imports Api is a cycle, said at that import; the browser's copy reaching pf.Db through Api's types is an error at the route", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-contract-"));
	const put = (path, text) => {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), text);
	};
	const said = [];
	const built = (options = {}) => {
		said.length = 0;
		return build([join(dir, "app")], { cwd: dir, log: (line) => said.push(line), ...options });
	};
	try {
		put("app/main.roc", 'app [program] { pf: platform "../server/platform/main.roc" }\n\nimport Generated/App\n');
		put("app/routes/+page.rocx", "import pf.Html\n\nview! = |_| <p>Home</p>\n");
		put("app/routes/hello/+server.roc", "## GET /hello.\nget! = |_| Ok(\"hi\")\n");
		assert.equal(built(), false);
		assert.deepEqual(said.filter((line) => line.startsWith("✗")), [
			"✗ app/routes/hello/+server.roc:2: get! has no type annotation, and rocx build copies its types into Generated/Api, the app's contract (D-037): annotate it, as get! : { request : Server.Request, params : {}, context : c } => Try(…, Endpoint.Refusal)",
		]);
		put("app/routes/hello/+server.roc", "import pf.Server\nimport pf.Endpoint\nimport ../../News\n\n## GET /hello.\nget! : { request : Server.Request, params : {}, context : c } => Try(News.Said, Endpoint.Refusal)\nget! = |_| Ok({ text: \"hi\" })\n");
		// News defines the answer's type and imports Api, through Feed: Api imports News, so a cycle.
		put("app/News.roc", "import Feed\n\nNews := [].{\n\tSaid : { text : Str }\n}\n");
		put("app/Feed.roc", "import pf.Endpoint\nimport Generated/Api\n\nFeed := [].{\n\thello = Api.get_hello({})\n}\n");
		assert.equal(built(), false);
		assert.deepEqual(said.filter((line) => line.startsWith("✗")), [
			"✗ app/Feed.roc:2: News.roc imports Feed, which imports Generated/Api, and Generated/Api imports News.roc for routes/hello/+server.roc's get!, whose type News.Said names News.Said: a cycle, which Roc refuses. Move News.Said into a module of its own that doesn't import Generated/Api, and name it from there",
		]);
		// The type in a module of its own: no cycle. Feed, which the routes may import, may import Api.
		put("app/News.roc", "News := [].{\n\tSaid : { text : Str }\n}\n");
		// The page reads the endpoint: the browser's copy reaches Api, and what its types name.
		put("app/routes/+page.rocx", "import pf.Html\nimport pf.Endpoint\nimport ../Generated/Api\n\nview! = |_| <p>{Api.get_hello({}).read!().text}</p>\n");
		assert.equal(built({ client: join(dir, "app", "build", "client") }), true, said.join("\n"));
		assert.match(readFileSync(join(dir, "app", "Generated", "Api.roc"), "utf8"), /^import \.\.\/News\n[^]*\tget_hello : \{\} -> Endpoint\(context, \{\}, News\.Said\)\n/m);
		assert.match(readFileSync(join(dir, "app", "build", "client", "Generated", "Api.roc"), "utf8"), /\tget_hello : \{\} -> Endpoint\(context, \{\}, News\.Said\)\n/, "the browser's copy: the same types");
		assert.ok(existsSync(join(dir, "app", "Generated", "Handlers.roc")) && readFileSync(join(dir, "app", "build", "client", ".rocx-client"), "utf8").includes("\napp: ../..\n"), "Handlers, for the server; the copy says where its app is, for rocx check");
		// A type whose module imports pf.Db: the browser's copy of Api can't compile it.
		put("app/News.roc", "import pf.Db\n\nNews := [].{\n\tSaid : { text : Str }\n}\n");
		assert.equal(built({ client: join(dir, "app", "build", "client") }), false);
		assert.deepEqual(said.filter((line) => line.startsWith("✗") || line.startsWith("⚠")), [
			"✗ app/routes/hello/+server.roc:7: get!'s type News.Said names News, a module that imports pf.Db, which only the server has. The browser's copy of Generated/Api, the app's contract (D-037), imports the modules a route's types name, so the browser's build can't compile it: move the type into a module that doesn't import pf.Db, and name it from there",
		]);
		assert.equal(built(), true, "without --client, nothing to say: the server's copy compiles");
		// A type the route file defines itself: Api, which imports no route file, can't name it.
		put("app/routes/hello/+server.roc", "import pf.Server\nimport pf.Endpoint\n\nGreeting : { text : Str }\n\n## GET /hello.\nget! : { request : Server.Request, params : {}, context : c } => Try(List(Greeting), Endpoint.Refusal)\nget! = |_| Ok([{ text: \"hi\" }])\n");
		assert.equal(built(), false);
		assert.deepEqual(said.filter((line) => line.startsWith("✗")), [
			"✗ app/routes/hello/+server.roc:8: get!'s type names Greeting, which this route file defines, and Generated/Api, the app's contract (D-037), imports no route file: move Greeting into a module of its own (Greeting.roc beside routes/) and import it here",
		]);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("mounts (D-167): a +mount.roc in the table, and where rocx refuses one", () => {
	const table = routeTable(["+layout.rocx", "+page.rocx", "admin/+middleware.roc", "admin/jobs/+mount.roc", "admin/jobs/+middleware.roc"]);
	assert.deepEqual(
		table.mounts.map((mount) => [mount.file, mount.module, mount.name, mount.parts]),
		[["admin/jobs/+mount.roc", "Route_AdminJobsMount", "admin_jobs", ["admin", "jobs"]]],
	);
	assert.deepEqual(table.pages.map((page) => page.path), ["/"], "a mount is no page of the app's");
	assert.throws(() => routeTable(["+mount.roc"]), /a tree is mounted at a path of its own/);
	assert.throws(() => routeTable(["blog/[slug]/+mount.roc"]), /at a fixed path, for now: not under a param \(`\[slug\]`\)/);
	assert.throws(() => routeTable(["admin/jobs/+mount.roc", "admin/jobs/runs/+page.rocx"]), /routes\/admin\/jobs\/runs\/\+page\.rocx: routes\/admin\/jobs\/\+mount\.roc mounts a tree here, which answers every path under \/admin\/jobs: move it out of the tree's folder/);
	assert.throws(() => routeTable(["(a)/jobs/+mount.roc", "(b)/jobs/+mount.roc"]), /mounts a tree above it/, "two mounts at one path");
	assert.throws(() => routeTable(["jobs/+mount.rocx"]), /a mount is plain Roc: call it \+mount\.roc/);
});

test("mounts (D-167): a package's tree written under Generated/<Tree>/, the app's router and root handing its paths to it, its own stylesheet, and rocx routes listing it", () => {
	const root = mkdtempSync(join(tmpdir(), "rocx-mounts-"));
	const file = (path, content) => {
		mkdirSync(dirname(join(root, path)), { recursive: true });
		writeFileSync(join(root, path), content);
	};
	const read = (path) => readFileSync(join(root, path), "utf8");
	try {
		file("packages/hello/main.roc", 'package [Hello] { pf: platform "../../server/platform/main.roc" }\n');
		file("packages/hello/browser.roc", "package [Hello] {}\n");
		file("packages/hello/Hello.roc", "Hello := [].{\n\tmount = |config| config\n}\n");
		file("packages/hello/Hello/routes/+layout.rocx", 'import pf.Html\nimport ../Generated/Styles\n\nview! = |{ children, .. }|\n\t<html><head><NoHydration>{Styles.style}</NoHydration></head><body class="tree">{...children}</body></html>\n\n<style>\n\t:global(.tree) {\n\t\tcolor: teal;\n\t}\n</style>\n');
		file("packages/hello/Hello/routes/+page.rocx", "import pf.Html\nimport pf.Solid exposing [create_memo!]\nimport ../Generated/Api\nimport ../Generated/Paths\n\nview! = |_| {\n\tsaid! = create_memo!(|| Api.get_api({}).read!())\n\t<a href={Paths.other}>{said!()}</a>\n}\n");
		file("packages/hello/Hello/routes/other/+page.rocx", "import pf.Html\nimport ../../Generated/Paths\n\nview! = |_| <a href={Paths.root}>Back</a>\n");
		file("packages/hello/Hello/routes/api/+server.roc", "import pf.Server\nimport pf.Endpoint\nimport ../../Generated/Mount\n\n## GET: the greeting the app gave.\nget! : { request : Server.Request, params : {}, context : c } => Try(Str, Endpoint.Refusal)\nget! = |_| Ok(Mount.config.greeting)\n");
		file("my-app/main.roc", 'app [program] { hello: "../packages/hello/main.roc", pf: platform "../server/platform/main.roc" }\n');
		file("my-app/routes/+layout.rocx", 'import pf.Html\n\nview! = |{ children, .. }|\n\t<html><body class="app">{...children}</body></html>\n\n<style>\n\t:global(.app) {\n\t\tcolor: plum;\n\t}\n</style>\n');
		file("my-app/routes/+page.rocx", 'import pf.Html\n\nview! = |_| <a href="/admin/hello">The tree</a>\n');
		file("my-app/routes/admin/+middleware.roc", "middleware = Guards.admin\n");
		file("my-app/routes/admin/hello/+mount.roc", 'import hello.Hello\n\nmount = Hello.mount({ greeting: "Hi" })\n');
		const said = [];
		assert.ok(build([join(root, "my-app")], { client: join(root, "my-app", "build", "client"), cwd: root, log: (line) => said.push(line) }), said.join("\n"));

		// The tree's own modules: its names, the mount's paths. (The app's folder has a `-`, which an
		// import of a path through it couldn't say: a tree's imports never go through it.)
		const api = read("my-app/Generated/AdminHello/Api.roc");
		assert.match(api, /\tget_api : \{\} -> Endpoint\(context, \{\}, Str\)\n\tget_api = \|_params\| Endpoint\.remote\(Get, "\/admin\/hello\/api"\)/);
		const paths = read("my-app/Generated/AdminHello/Paths.roc");
		assert.match(paths, /\troot = "\/admin\/hello"/);
		assert.match(paths, /\tother = "\/admin\/hello\/other"/);
		assert.match(read("my-app/Generated/AdminHello/Mount.roc"), /import \.\.\/Route_AdminHelloMount\n[\s\S]*\tpath = "\/admin\/hello"\n[\s\S]*\tconfig = Route_AdminHelloMount\.mount/);
		assert.match(read("my-app/Generated/AdminHello/Route_RootPage.roc"), /^import pf\.Html\nimport pf\.Solid exposing \[create_memo!\]\nimport Api\nimport Paths\n/, "its ../Generated/ imports, the tree's own modules beside it");
		assert.match(read("my-app/Generated/AdminHello/Route_ApiServer.roc"), /\nimport Mount\n/);
		assert.match(read("my-app/Generated/AdminHello/Routes.roc"), /\nimport \.\.\/Root\n/, "its pages rendered by the app's Root");
		assert.match(read("my-app/Generated/Route_AdminHelloMount.roc"), /mount = Hello\.mount\(\{ greeting: "Hi" \}\)/);

		// The app's router and root hand the tree's paths to it, behind the folder's middleware.
		const routes = read("my-app/Generated/Routes.roc");
		assert.match(routes, /import AdminHello\/Routes as AdminHelloRoutes/);
		assert.match(routes, /if \(segments\.take_first\(2\) == \["admin", "hello"\]\) \{\n\t\t\tMiddleware\.run!\(Route_AdminMiddleware\.middleware, request, context, \|passed, handed\| AdminHelloRoutes\.respond!\(passed, handed\)\)/);
		assert.match(routes, /AdminHelloRoutes\.pattern\(path\)/);
		assert.match(routes, /AdminHelloRoutes\.closed!\(request\)/);
		assert.match(routes, /\.concat\(AdminHelloRoutes\.claims\)/);
		const rootModule = read("my-app/Generated/Root.roc");
		assert.match(rootModule, /import AdminHello\/Root as AdminHelloRoot/);
		assert.match(rootModule, /tree! = Solid\.create_memo!\(\|\| Root\.tree\(Router\.location!\(\)\.path\)\)\n\t\tif \(tree!\(\) == "AdminHello"\) \{\n\t\t\tAdminHelloRoot\.view!\(\)\n\t\t\} else \{\n\t\t\tRoot\.own!\(\)/);
		assert.doesNotMatch(read("my-app/Generated/AdminHello/Root.roc"), /"path":"\/"/, "the tree's route table has its pages alone");
		assert.match(read("my-app/Generated/AdminHello/Root.roc"), /\\"path\\":\\"\/admin\/hello\/other\\"/);

		// The page's number (D-226): the app's own page first, then the tree's two, each root saying
		// its own. The browser's copy has a paged root for each: the app's hands the tree's paths to
		// the tree's, whose list starts at its first number, and each table says where the tree is
		// and which root it is of, so a link from one to the other is the browser's to load.
		assert.match(rootModule, /\t\t\tPageRoot => 0\n\t\t\tMissing\(_\) => Router\.no_page\n/);
		assert.match(read("my-app/Generated/AdminHello/Root.roc"), /\t\tRouter\.set_page!\(Root\.number\(Solid\.untrack!\(route!\)\)\)\n[\s\S]*\t\t\tPageOther => 1\n\t\t\tPageRoot => 2\n\t\t\tMissing\(_\) => Router\.no_page\n/);
		assert.ok(!existsSync(join(root, "my-app/Generated/Paged.roc")) && !existsSync(join(root, "my-app/Generated/AdminHello/Paged.roc")), "no paged root in the app's own folder");
		const paged = read("my-app/build/client/Generated/Paged.roc");
		assert.match(paged, /import AdminHello\/Paged as AdminHelloPaged/);
		assert.match(paged, /tree! = Solid\.create_memo!\(\|\| Paged\.tree\(Router\.location!\(\)\.path\)\)\n\t\tif \(tree!\(\) == "AdminHello"\) \{\n\t\t\tAdminHelloPaged\.view!\(\)\n\t\t\} else \{\n\t\t\tPaged\.own!\(\)/);
		assert.match(paged, /\{ key: "rocx:pages, and nothing after them", make: /);
		assert.match(paged, /^\troutes = "\{\\"posts\\":\[\],\\"trees\\":\[\[\\"admin\\",\\"hello\\"\]\]\}"$/m, "the app's own: the tree's path, and no tree of its own");
		const treePaged = read("my-app/build/client/Generated/AdminHello/Paged.roc");
		assert.deepEqual([...treePaged.matchAll(/^\t\t# (\S+) \(routes\//gm)].map((match) => match[1]), ["/admin/hello/other", "/admin/hello"]);
		assert.match(treePaged, /\t\tmatch \(if \(at\.number < 1\) Err\(OutOfBounds\) else List\.get\(Paged\.pages, at\.number - 1\)\) \{\n/);
		assert.match(treePaged, /\{ key: "rocx:pages of a mounted tree, from 1", make: /);
		assert.match(treePaged, /^\troutes = "\{\\"posts\\":\[\],\\"trees\\":\[\[\\"admin\\",\\"hello\\"\]\],\\"tree\\":0\}"$/m);
		assert.match(read("my-app/build/client/paged.roc"), /^import Generated\/Paged\n/m);

		// A stylesheet each: neither's :global reaches the other's document.
		const appCss = read(join("my-app/build/client/static/rocx", readdirSync(join(root, "my-app/build/client/static/rocx")).find((name) => read(`my-app/build/client/static/rocx/${name}`).includes("plum"))));
		assert.doesNotMatch(appCss, /teal/);
		assert.match(read("my-app/Generated/AdminHello/Styles.roc"), /styles-[0-9a-f]{16}\.css/);
		assert.match(read("my-app/Generated/Styles.roc"), /styles-[0-9a-f]{16}\.css/);
		assert.notEqual(/styles-[0-9a-f]{16}\.css/.exec(read("my-app/Generated/AdminHello/Styles.roc"))[0], /styles-[0-9a-f]{16}\.css/.exec(read("my-app/Generated/Styles.roc"))[0]);
		assert.doesNotMatch(read("my-app/build/client/Generated/AdminHello/Api.roc"), /OpenApi/, "the browser's copy of the tree's Api");

		// rocx routes: the tree's routes, under the mount, behind the folder's middleware.
		const lines = routesTable(join(root, "my-app")).split("\n").map((line) => line.split(/ {2,}/));
		assert.deepEqual(lines.filter((row) => row[1]?.startsWith("/admin")), [
			["GET", "/admin/hello", "Guards.admin"],
			["GET", "/admin/hello/api", "Guards.admin"],
			["GET", "/admin/hello/other", "Guards.admin"],
		]);

		// A mount of a package the header doesn't name, or of a tree that isn't there, is refused there.
		file("my-app/routes/admin/hello/+mount.roc", "import nope.Hello\n\nmount = Hello.mount({})\n");
		const refused = [];
		assert.equal(build([join(root, "my-app")], { cwd: root, log: (line) => refused.push(line) }), false);
		assert.match(refused.join("\n"), /routes\/admin\/hello\/\+mount\.roc: mounts nope\.Hello, and the app's header names no package nope by its path/);
		file("my-app/routes/admin/hello/+mount.roc", "import hello.Hello\n\nmount = 1\n");
		const unsaid = [];
		assert.equal(build([join(root, "my-app")], { cwd: root, log: (line) => unsaid.push(line) }), false);
		assert.match(unsaid.join("\n"), /routes\/admin\/hello\/\+mount\.roc: mount = 1: a mount says which package's tree it mounts/);

		// A problem in the tree is at the tree's file, and names the app's own mount file as it is.
		file("my-app/routes/admin/hello/+mount.roc", 'import hello.Hello\n\nmount = Hello.mount({ greeting: "Hi" })\n');
		file("packages/hello/Hello/routes/+middleware.roc", "middleware = Guards.admin\n");
		const guarded = [];
		assert.equal(build([join(root, "my-app")], { cwd: root, log: (line) => guarded.push(line) }), false);
		assert.match(guarded.join("\n"), /^✗ packages\/hello\/Hello\/routes\/\+middleware\.roc: a tree's own folder has no middleware: the app's folders guard the mount \(a \+middleware\.roc beside routes\/admin\/hello\/\+mount\.roc\), and a folder inside the tree may have its own \(the tree routes\/admin\/hello\/\+mount\.roc mounts\)$/m);
		rmSync(join(root, "packages/hello/Hello/routes/+middleware.roc"));

		// A tree with pages and no root layout: said at the mount, a file (an editor shows no folder).
		rmSync(join(root, "packages/hello/Hello/routes/+layout.rocx"));
		const unlaid = [];
		assert.equal(build([join(root, "my-app")], { cwd: root, log: (line) => unlaid.push(line) }), false);
		assert.match(unlaid.join("\n"), /^✗ my-app\/routes\/admin\/hello\/\+mount\.roc: mounts hello\.Hello, whose tree \(\.\.\/packages\/hello\/Hello\/routes\/\) has pages and no root layout: a tree with pages has its own, \+layout\.rocx, the whole document \(the app's layouts don't reach into it\)$/m);
	} finally {
		rmSync(root, { recursive: true, force: true });
	}
});
