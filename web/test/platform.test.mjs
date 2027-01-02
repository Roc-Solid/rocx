// The web platform in Node and in each browser engine (Chromium, and Gecko: Zen or Firefox), one
// after the other (the scripted server is the file's): the test app (web/test/app, Solid-style
// components in rocx) built on it, against a scripted server (answers after a delay; told which
// calls fail): the profile, mounted; the picks and the echo, rendered by the runtime as the server
// would (`renderToString`, from the answers the server gave their reads) and hydrated; whole
// documents (the docs' demos among them), rendered as the server platform answers a page and
// hydrated by start.js, under a base path too. Builds what it needs first: the app through rocx,
// the browser's copy of it (no <NoHydration>'s children), the host, and each app. Needs the
// toolchain (`just setup`) and the browsers (browser.mjs).
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { roc as findRoc, buildWasm, rocxBinary, webEngine } from "../../test/repo.mjs";
import { eachEngine, launchEngine } from "./browser.mjs";
import { serve as serveFiles } from "./serve.mjs";
import { Engine } from "../engine.js";

const here = dirname(fileURLToPath(import.meta.url));
const web = join(here, "..");
const root = join(web, "..");
const out = join(here, "build");
// The compiler `just setup` links (the fork rocx builds with), else $ROC: test/repo.mjs's.
const roc = (() => {
	try {
		return findRoc();
	} catch {
		return "";
	}
})();
const skip = (!roc || spawnSync(roc, ["version"]).status !== 0) && "no roc (run `just setup`, or set ROC)";

function run(command, args) {
	const result = spawnSync(command, args, { cwd: root, encoding: "utf8" });
	if (result.status !== 0) throw new Error(`${command} ${args.join(" ")}:\n${result.stdout}${result.stderr}`);
}

/** The app through rocx, and the browser's copy; the host; then each app, the profile from the dev
 * backend and optimized, the others as the server's half (dev backend) or the browser's (for size). */
if (!skip) {
	run(rocxBinary(), ["generate", join(here, "app"), "--client", join(out, "app-client")]);
	// A dev build of D-052's component (`rocx generate --dev`), for the warning of a read in a
	// component's body: a copy of it, the platform named from where the copy is.
	const devApp = join(out, "dev-app");
	rmSync(devApp, { recursive: true, force: true });
	mkdirSync(devApp, { recursive: true });
	cpSync(join(here, "app", "Untracked.rocx"), join(devApp, "Untracked.rocx"));
	writeFileSync(join(devApp, "main.roc"), readFileSync(join(here, "app", "untracked_app.roc"), "utf8").replace('"../../platform/main.roc"', '"../../../platform/main.roc"'));
	run(rocxBinary(), ["generate", devApp, "--dev"]);
	for (const [name, app, opt] of [
		["app-dev", join(here, "app", "main.roc"), "dev"],
		["app-release", join(here, "app", "main.roc"), "size"],
		["picks", join(here, "app", "picks_app.roc"), "size"],
		["nested", join(here, "app", "nested_app.roc"), "dev"],
		["scroller", join(here, "app", "scroller_app.roc"), "dev"],
		["places", join(here, "app", "places_app.roc"), "dev"],
		["varied", join(here, "app", "varied_app.roc"), "dev"],
		["timers", join(here, "app", "timers_app.roc"), "dev"],
		["frames", join(here, "app", "frames_app.roc"), "dev"],
		["props", join(here, "app", "props_app.roc"), "dev"],
		["untracked", join(here, "app", "untracked_app.roc"), "dev"],
		["untracked-dev", join(out, "dev-app", "main.roc"), "dev"],
		["render-effects", join(here, "app", "render_effects_app.roc"), "dev"],
		["control", join(here, "app", "control_app.roc"), "dev"],
		["parts", join(here, "app", "parts_app.roc"), "dev"],
		["rows", join(here, "app", "rows_app.roc"), "dev"],
		["shortcuts", join(here, "app", "shortcuts_app.roc"), "dev"],
		["glides", join(here, "app", "glides_app.roc"), "dev"],
		["drags", join(here, "app", "drags_app.roc"), "dev"],
		["fades", join(here, "app", "fades_app.roc"), "dev"],
		["flights", join(here, "app", "flights_app.roc"), "dev"],
		["echo-server", join(here, "app", "echo_app.roc"), "dev"],
		["echo", join(out, "app-client", "echo_app.roc"), "size"],
		["docs-server", join(here, "app", "docs_app.roc"), "dev"],
		["docs", join(out, "app-client", "docs_app.roc"), "size"],
		["alone", join(here, "app", "alone_app.roc"), "dev"],
		["raw", join(here, "app", "raw_app.roc"), "dev"],
		["names", join(here, "app", "names_app.roc"), "dev"],
		["fields", join(here, "app", "fields_app.roc"), "dev"],
		["document-server", join(here, "app", "document_app.roc"), "dev"],
		["document", join(out, "app-client", "document_app.roc"), "size"],
		["wrapped-server", join(here, "app", "wrapped_app.roc"), "dev"],
		["wrapped", join(out, "app-client", "wrapped_app.roc"), "dev"],
		["titles-server", join(here, "app", "titles_app.roc"), "dev"],
		["titles", join(out, "app-client", "titles_app.roc"), "size"],
		["effects-server", join(here, "app", "effects_app.roc"), "dev"],
		["effects", join(out, "app-client", "effects_app.roc"), "size"],
		["form-server", join(here, "app", "form_app.roc"), "dev"],
		["form", join(out, "app-client", "form_app.roc"), "size"],
		["reads-server", join(here, "app", "reads_app.roc"), "dev"],
		["reads", join(out, "app-client", "reads_app.roc"), "size"],
		["channels-server", join(here, "app", "channels_app.roc"), "dev"],
		["channels", join(out, "app-client", "channels_app.roc"), "size"],
		["pending-server", join(here, "app", "pending_app.roc"), "dev"],
		["pending", join(out, "app-client", "pending_app.roc"), "size"],
		["planner-server", join(here, "app", "planner_app.roc"), "dev"],
		["planner", join(out, "app-client", "planner_app.roc"), "size"],
		["actions-server", join(here, "app", "actions_app.roc"), "dev"],
		["actions", join(out, "app-client", "actions_app.roc"), "size"],
	]) {
		buildWasm(app, join(out, `${name}.wasm`), { opt });
	}
}

/** What each runs over, in Node and on a page: the engine with its server mode, so `renderToString` renders
 * as the server does, and the same runs in the browser. */
const engineWasm = skip ? "" : webEngine({ render: true });
const over = skip ? null : readFileSync(engineWasm);

/** A page's files served, the engine's wasm (/engine.wasm) among them. */
const serve = (dir, ...answers) => {
	cpSync(engineWasm, join(dir, "engine.wasm"));
	return serveFiles(dir, ...answers);
};

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/**
 * A test page's script, before its engine loads: each transition and glide the engine plays
 * (Element.animate) is noted as it starts (`window.played`: the element's class and the timing),
 * and while the test holds them (`hold`, then `window.held` is an array) each waits there, paused
 * where it starts, until `letGo` plays them. What is on the page while one plays (a row on its way
 * out, a card gliding) is then looked at however long a slower machine's clicks and round trips
 * take, and the page goes on from there as it would have.
 */
const HOLD_ANIMATIONS = `window.played = [];
window.held = null;
const animate = Element.prototype.animate;
Element.prototype.animate = function (...args) {
	const animation = animate.apply(this, args);
	window.played.push({ on: this.className, timing: animation.effect.getTiming() });
	if (window.held) {
		animation.pause();
		window.held.push(animation);
	}
	return animation;
};
window.letGo = () => {
	for (const animation of window.held ?? []) animation.play();
	window.held = null;
};`;
/** The hold and the let go of `HOLD_ANIMATIONS`, on `tab`. */
const transitionsOf = (tab) => ({ hold: () => tab.eval("window.held = []"), letGo: () => tab.eval("window.letGo()") });

/** The server: what it answers, how slowly, and which calls fail how many times. */
const server = { delay: 60, fail: {}, name: "Ada", calls: [], tallies: { count: 0, other: 0 } };
const json = (value) => ({ status: 200, body: JSON.stringify(value) });

/** The test app's endpoints that its pages read (`Endpoint.read!`): `GET /api/<name>/<arg>`, the
 * arg a path segment. The native server answers them as it renders a page, recording the answers
 * for the browser, and answers the browser's GETs. Here, scripted, as JS. */
const READS = { say: (word) => `Said: ${word}`, echo: (message) => `Echo: ${message}`, tally: (name) => server.tallies[name] ?? 0 };

/** A read's answer, as the server gives it: 200 and the answer as JSON, or 404. */
const readAnswer = (name, arg) => (READS[name] ? json(READS[name](arg)) : { status: 404, body: `nothing at /api/${name}` });

/** The GET a read is, as a page's answers script names it (`GET /api/say/hello`). */
const readKey = (name, arg) => `GET /api/${name}/${encodeURIComponent(arg)}`;

/** A read of `path` (`/api/say/hello`, under `base`, decoded), if it is one. */
const readOf = (path, base = "/") => {
	const found = new RegExp(`^${base}api/(\\w+)/(.*)$`).exec(path);
	return found ? { name: found[1], arg: found[2] } : null;
};

/** The answers the server gave the test app's reads as it rendered its pages (`[[name, input,
 * answer]]`, as a page's answers script has them, each answer `{"status":…,"body":…}`): what
 * `renderToString({ answers })` answers each GET from, as the server platform would have. */
const RENDERED = [
	["say", "hello"],
	["say", "quiet"],
	["echo", "the page, rendered on the server"],
	["tally", "count"],
	["tally", "other"],
].map(([name, arg]) => {
	const answered = readAnswer(name, arg);
	return [readKey(name, arg), "", JSON.stringify({ status: answered.status, body: answered.body })];
});

/** The profile's endpoints, scripted: `GET /api/<name>` (`/api/posts_of/<id>`) and
 * `POST /api/rename`. */
async function answer(method, path, body) {
	const [, name, arg] = /^\/api\/(\w+)(?:\/(.*))?$/.exec(path) ?? [];
	if (!name || READS[name]) return null;
	server.calls.push(name);
	await sleep(name === "rename" ? 20 : server.delay);
	if (server.fail[name] > 0) {
		server.fail[name]--;
		return { status: 500, body: "the database is down" };
	}
	if (name === "current_user") return json({ id: 7, name: server.name });
	if (name === "posts_of") return json(Number(arg) === 7 ? [{ title: "Roc" }, { title: "rocx" }] : []);
	if (name === "friends") return json(["Grace", "Katherine"]);
	if (name === "likes") return json(42);
	if (name === "notifications") return json(3);
	if (name === "rename" && method === "POST") {
		server.name = JSON.parse(body).trim() || server.name;
		return json(server.name);
	}
	return { status: 404, body: `nothing at ${path}` };
}

// ---- A whole document, rendered in Node as the server platform answers a page (no browser) ----

/** What the document looks like rendered for `/inner/page?x=1`: as the server platform answers it. */
const DOCUMENT_PAGE =
	'<!doctype html> <html lang="en"><head><meta charset="utf-8"> <title>A document</title> <style>.count { color: red }</style> <script>window.ran = (window.ran ?? 0) + 1</script> <script class="empty" type="application/json"></script><link data-rocx="preload" rel="preload" href="/rocx/app.wasm" as="fetch" crossorigin fetchpriority="low"></head> <body class="page"><h1>A document</h1> <p class="at"><!--x-->/inner/page<!--/x--> ? <!--x-->x=1<!--/x--></p> <button class="count">Clicked <!--x-->0<!--/x--> times</button> <!--loading--><output class="said"><!--x-->Said: hello<!--/x--></output><!--/loading--> <button class="again">Again</button> <svg class="dot" viewBox="0 0 10 10"><defs><linearGradient id="dot-ink"><stop offset="0" stop-color="red"></stop></linearGradient></defs><circle cx="5" cy="5" r="4" fill="url(#dot-ink)"></circle></svg> ' +
	// The region read an endpoint as the server rendered it ("Said: quiet"): its mark says so (D-120), as
	// the server writes it (D-158: the engine's server mode; runtime.js's renderer left it
	// out, signals.rs wrote it).
	'<!--nohydration:read--><section class="prose"><aside class="aside"><h2>Unhydrated</h2> <p>Words the browser never hydrates.</p></aside> <p class="once">Rendered once: 0, Said: quiet</p></section><!--/nohydration-->' +
	`${Engine.answersScript([RENDERED[0]])}<script type="module" data-rocx src="/rocx/start.js"></script></body></html>`;

test("a document: renderToString renders it whole, as the server platform answers a page", { skip }, async () => {
	const server = await Engine.load(readFileSync(join(out, "document-server.wasm")), { over });
	const { html, answers } = server.renderToString({ path: "/inner/page?x=1", answers: RENDERED });
	assert.equal(html, DOCUMENT_PAGE, "the doctype, <html>, holes' comments, the wasm preloaded at the end of <head> (D-228), and the answers and start.js before </body>; no <!--app-->; the <NoHydration> static, in its markers, with none inside");
	assert.deepEqual(answers, [RENDERED[0]], "what the <NoHydration> read isn't recorded: the browser never reads it");
	const start = '<script type="module" data-rocx src="/rocx/start.js"></script>';
	assert.equal(Engine.documentOf("<html><body><p>hi</p></body></html>", []), `<!doctype html><html><body><p>hi</p><script type="application/json" class="rocx-answers">[]</script>${start}</body></html>`, "a doctype when the markup has none");
	assert.equal(Engine.documentOf("<!DOCTYPE html><html>", []), `<!DOCTYPE html><html><script type="application/json" class="rocx-answers">[]</script>${start}`, "no </body>: at the end");
	// The server's version of the page's own files names start.js (D-148), as signals.rs's `start` writes it.
	const versioned = Engine.documentOf("<html><body></body></html>", [], "", null, [], [], "7f3a91c2", "0123456789abcdef");
	assert.equal(versioned, `<!doctype html><html><body><script type="application/json" class="rocx-answers">[]</script><script type="module" data-rocx data-build="7f3a91c2" src="/rocx/start.js?v=0123456789abcdef"></script></body></html>`);
	assert.deepEqual([Engine.versionOf(versioned), Engine.versionOf(DOCUMENT_PAGE)], ["0123456789abcdef", null], "read back from a page; none when it names none");
	// The plugins' scripts (D-050), a module each before start.js, the host's own (`data-rocx`).
	const scripts = ["/rocx/plugins/audio/audio.js", "/x.js?a=1&b=\"2\""];
	const tags = '<script type="module" data-rocx src="/rocx/plugins/audio/audio.js"></script><script type="module" data-rocx src="/x.js?a=1&amp;b=&quot;2&quot;"></script>';
	assert.equal(server.renderToString({ path: "/inner/page?x=1", answers: RENDERED, scripts }).html, DOCUMENT_PAGE.replace(start, `${tags}${start}`), "the plugins' scripts before start.js");
	const before = server.live();
	for (let i = 0; i < 20; i++) server.renderToString({ path: "/inner/page?x=1", answers: RENDERED });
	assert.equal(server.live(), before, "nothing left allocated");
});

eachEngine("the web platform in a browser", { skip }, (engine) => {
	let browser;
	before(async () => {
		browser = await launchEngine(engine);
	});
	after(async () => {
		await browser?.close();
	});

	for (const build of ["app-dev.wasm", "app-release.wasm"]) {
		const dir = mkdtempSync(join(tmpdir(), "rocx-signals-"));
		if (!skip) cpSync(join(out, build), join(dir, "app.wasm"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(
			join(dir, "index.html"),
			`<!doctype html><html><body><div id="app"></div><script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/app.wasm"), { over: fetch("/engine.wasm") });
window.runtime.mount(document.getElementById("app"));
</script></body></html>`,
		);
		let site;
		const open = async () => {
			if (!site) site = await serve(dir, () => null, answer);
			const page = await browser.page();
			await page.goto(`${site.url}/`);
			return page;
		};
		const text = (page, selector) => page.eval(`document.querySelector(${JSON.stringify(selector)})?.textContent ?? null`);
		const texts = (page, selector) => page.eval(`[...document.querySelectorAll(${JSON.stringify(selector)})].map((e) => e.textContent)`);
		const reset = () => Object.assign(server, { fail: {}, name: "Ada", calls: [] });

		test(`${build}: one spinner until all five answers are in, then all of it`, async () => {
			reset();
			const page = await open();
			await page.wait("document.querySelector('.spinner') || document.querySelector('h1')");
			assert.equal(await text(page, ".spinner"), "Loading…", "the fallback first");
			assert.equal(await text(page, "h1"), null, "nothing inside shows while it waits");
			await page.wait("document.querySelector('h1')", 3000);
			assert.equal(await text(page, ".spinner"), null);
			assert.equal(await text(page, "h1"), "Ada");
			assert.equal(await text(page, ".stats"), "42 likes · 3 new");
			assert.deepEqual(await texts(page, ".posts li"), ["Roc", "rocx"]);
			assert.deepEqual(await texts(page, ".friends li"), ["Grace", "Katherine"]);
			assert.deepEqual([...server.calls].sort(), ["current_user", "friends", "likes", "notifications", "posts_of"], "each asked once");
			assert.deepEqual(page.errors, []);
			assert.deepEqual(page.console, []);
		});

		test(`${build}: a click patches the one text that reads the count`, async () => {
			reset();
			const page = await open();
			await page.wait("document.querySelector('h1')", 3000);
			await page.eval("window.h1 = document.querySelector('h1'); window.patched = window.runtime.stats.patches");
			for (let i = 0; i < 3; i++) await page.click(".count");
			await page.wait("document.querySelector('.count').textContent === 'Clicked 3 times'");
			assert.equal(await page.eval("window.h1 === document.querySelector('h1')"), true, "the heading is the same node");
			assert.equal(await page.eval("window.runtime.stats.patches - window.patched"), 3, "one patch a click");
			const live = await page.eval("window.runtime.live()");
			for (let i = 0; i < 50; i++) await page.click(".count");
			await page.wait("document.querySelector('.count').textContent === 'Clicked 53 times'");
			assert.equal(await page.eval("window.runtime.live()"), live, "a click leaves no allocation behind");
		});

		test(`${build}: a region fails on its own, and tries again`, async () => {
			reset();
			server.fail.friends = 1;
			const page = await open();
			await page.wait("document.querySelector('h1')", 3000);
			await page.wait("document.querySelector('.friends .problem')");
			assert.equal(await text(page, ".friends .problem"), "No friends: GET /api/friends: 500: the database is down Again");
			assert.deepEqual(await texts(page, ".posts li"), ["Roc", "rocx"], "the rest renders");
			await page.click(".friends .problem button");
			await page.wait("document.querySelectorAll('.friends li').length === 2", 3000);
			assert.equal(await text(page, ".friends .problem"), null);
			assert.deepEqual(page.errors, []);
		});

		test(`${build}: a read that finds no server (one being restarted) is asked again, and answered once the server is back`, async () => {
			reset();
			server.fail.friends = 1;
			const page = await open();
			await page.wait("document.querySelector('.friends .problem')", 3000);
			const port = Number(new URL(site.url).port);
			await site.close();
			site = null;
			await page.click(".friends .problem button");
			// The first try is refused: nothing listens on the port for a while.
			await sleep(400);
			site = await serve(dir, () => null, answer, port);
			await page.wait("document.querySelectorAll('.friends li').length === 2", 5000);
			assert.equal(await text(page, ".friends .problem"), null);
			assert.deepEqual(page.errors, []);
		});

		test(`${build}: a failure outside the regions fails the page, which tries again`, async () => {
			reset();
			server.fail.likes = 1;
			const page = await open();
			await page.wait("document.querySelector('.page-problem')", 3000);
			assert.match(await text(page, ".page-problem"), /^The page failed: GET \/api\/likes: 500: the database is down/);
			assert.equal(await text(page, "h1"), null);
			await page.click(".page-problem button");
			await page.wait("document.querySelector('.stats')?.textContent === '42 likes · 3 new'", 3000);
			assert.equal(await text(page, "h1"), "Ada");
		});

		test(`${build}: a handler calls the server and waits for it; the page shows what the server says`, async () => {
			reset();
			const page = await open();
			await page.wait("document.querySelector('h1')", 3000);
			await page.type(".rename input", "  Grace Hopper ");
			await page.click(".rename button");
			await page.wait("document.querySelector('h1').textContent === 'Grace Hopper'", 3000);
			assert.equal(server.calls.filter((name) => name === "rename").length, 1, "the command is sent once, though its handler ran twice");
			assert.equal(server.calls.filter((name) => name === "current_user").length, 2, "and who you are is asked again");
			assert.deepEqual(page.errors, []);
		});

		test(`${build}: a .map keeps a row per key and moves it; .map_with_index keeps rows by position; an if switches`, async () => {
			reset();
			const page = await open();
			// The profile's answers first: what they render would count as allocations below.
			await page.wait("document.querySelector('h1') && document.querySelectorAll('.friends li').length === 2", 3000);
			await page.wait("document.querySelectorAll('.picks .keyed li').length === 3");
			const keyed = () => texts(page, ".picks .keyed li");
			const unkeyed = () => texts(page, ".picks .unkeyed li");
			assert.deepEqual(await keyed(), ["0: Roc", "1: Solid", "2: Elm"]);
			assert.deepEqual(await unkeyed(), ["0: Roc", "1: Solid", "2: Elm"]);
			assert.equal(await text(page, ".picks .few"), "Three or fewer");
			assert.equal(await text(page, ".picks .first"), "First: Roc");
			await page.eval("window.roc = [...document.querySelectorAll('.picks .keyed li')].find((li) => li.textContent.endsWith('Roc')); window.top0 = document.querySelector('.picks .unkeyed li'); window.few = document.querySelector('.picks .few')");
			await page.click(".picks .reverse");
			await page.wait("document.querySelector('.picks .first').textContent === 'First: Elm'");
			assert.deepEqual(await keyed(), ["0: Elm", "1: Solid", "2: Roc"], "rows moved, their indexes changed");
			assert.equal(await page.eval("window.roc === [...document.querySelectorAll('.picks .keyed li')][2]"), true, "Roc's row is the same element, moved");
			assert.deepEqual(await unkeyed(), ["0: Elm", "1: Solid", "2: Roc"]);
			assert.equal(await page.eval("window.top0 === document.querySelector('.picks .unkeyed li')"), true, "the first position's row stays, its pick changed");
			assert.equal(await page.eval("window.few === document.querySelector('.picks .few')"), true, "the if didn't switch: still three");
			// An edit keeps the ids: every keyed row stays, the same element, its name changed.
			await page.eval("window.keyedRows = [...document.querySelectorAll('.picks .keyed li')]");
			await page.click(".picks .shout");
			await page.wait("document.querySelector('.picks .first').textContent === 'First: ELM'");
			assert.deepEqual(await keyed(), ["0: ELM", "1: SOLID", "2: ROC"]);
			assert.equal(await page.eval("window.keyedRows.every((row, i) => row === document.querySelectorAll('.picks .keyed li')[i])"), true, "rows kept by their key, their text patched");
			assert.deepEqual(await unkeyed(), ["0: ELM", "1: SOLID", "2: ROC"]);
			await page.click(".picks .add");
			await page.wait("document.querySelectorAll('.picks .keyed li').length === 4");
			assert.equal(await text(page, ".picks .many"), "More than three");
			assert.equal(await text(page, ".picks .few"), null);
			assert.equal(await page.eval("window.roc === [...document.querySelectorAll('.picks .keyed li')][2]"), true, "rows stay when one is added");
			await page.click(".picks .clear");
			await page.wait("document.querySelector('.picks .keyed .none') !== null");
			assert.deepEqual(await keyed(), ["None"], "the fallback, with no rows");
			assert.deepEqual(await unkeyed(), []);
			assert.equal(await text(page, ".picks .first"), null, "nothing to narrow to");
			await page.click(".picks .add");
			await page.wait("document.querySelector('.picks .first')?.textContent === 'First: Gleam'");
			assert.deepEqual(await keyed(), ["0: Gleam"], "the fallback goes when a row comes");
			const live = await page.eval("window.runtime.live()");
			for (let i = 0; i < 20; i++) await page.click(i % 2 ? ".picks .add" : ".picks .clear");
			await page.wait("document.querySelectorAll('.picks .keyed li').length === 1 && document.querySelector('.picks .keyed .none') === null");
			assert.equal(await page.eval("window.runtime.live()"), live, "rows made and dropped leave nothing behind");
			// A key twice (D-232): the engine numbers the second, so each is a row; lists with a repeat,
			// made and dropped again and again, leave nothing behind either.
			await page.click(".picks .twin");
			await page.wait("document.querySelectorAll('.picks .keyed li').length === 2");
			assert.deepEqual(await keyed(), ["0: Gleam", "1: Gleam"], "a key twice: a row each");
			const twinned = await page.eval("window.runtime.live()");
			for (let i = 0; i < 10; i++) {
				await page.click(".picks .clear");
				await page.click(".picks .add");
				await page.click(".picks .twin");
			}
			await page.wait("document.querySelectorAll('.picks .keyed li').length === 2");
			assert.deepEqual(await keyed(), ["0: Gleam", "1: Gleam"]);
			assert.equal(await page.eval("window.runtime.live()"), twinned, "repeated keys leave nothing behind");
			// The host notes what each run allocates, in a log emptied when the outermost run is done, and
			// gives back the room a big run took. Counted, not timed: the same on every machine.
			const notes = JSON.parse(await page.eval("JSON.stringify(window.runtime.notes())"));
			assert.equal(notes.kept, 0, "nothing noted between runs");
			assert.ok(notes.room <= (1 << 14) + (1 << 12), `the room kept for notes is a small run's: ${JSON.stringify(notes)}`);
			assert.deepEqual(page.errors, []);
			assert.deepEqual(page.console, []);
		});

		after(async () => {
			await site?.close();
			rmSync(dir, { recursive: true, force: true });
		});
	}

	test("picks: .map rows and an if render on the server and hydrate: the server's rows, kept", async () => {
		const wasm = readFileSync(join(out, "picks.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html, answers } = server.renderToString({ path: "/" });
		assert.match(html, /<ol class="keyed"[^>]*><!--for--><!--row--><li><!--x-->0<!--\/x-->: <!--x-->Roc<!--\/x--><\/li><!--\/row-->/);
		assert.match(html, /<!--show--><p class="few">Three or fewer<\/p><!--\/show-->/);
		const dir = mkdtempSync(join(tmpdir(), "rocx-picks-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "picks.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}${Engine.answersScript(answers)}</div>
<script>window.rows = [...document.querySelectorAll(".keyed li")];</script>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/picks.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			assert.equal(await tab.eval("window.rows.every((row, i) => row === document.querySelectorAll('.keyed li')[i])"), true, "the server's rows, kept");
			await tab.click(".reverse");
			await tab.wait("document.querySelector('.first').textContent === 'First: Elm'");
			assert.deepEqual(await tab.eval("[...document.querySelectorAll('.keyed li')].map((li) => li.textContent)"), ["0: Elm", "1: Solid", "2: Roc"]);
			assert.equal(await tab.eval("window.rows[0] === document.querySelectorAll('.keyed li')[2]"), true, "a server row, moved");
			await tab.click(".clear");
			await tab.wait("document.querySelector('.keyed .none') !== null");
			await tab.click(".add");
			await tab.wait("document.querySelector('.keyed .none') === null && document.querySelectorAll('.keyed li').length === 1");
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("scroller: <Repeat> renders a range of rows on the server and hydrates them; on:viewport says what of the box shows once it is on the page, then as it scrolls and changes size; the rows still in the range are kept as it moves", async () => {
		const wasm = readFileSync(join(out, "scroller.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		assert.match(html, /<ol class="rows" style="transform: translateY\(0px\)"><!--for--><!--row--><li style="height: 20px">Row 0<\/li><!--\/row-->/, "the first rows, from the server's first view");
		assert.equal((html.match(/<li /g) ?? []).length, 12, "what 200 pixels show, and two more below");
		assert.doesNotMatch(html, /viewport/, "nothing of the handler on the page");
		const dir = mkdtempSync(join(tmpdir(), "rocx-scroller-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "scroller.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}</div>
<script>window.rows = [...document.querySelectorAll(".rows li")];</script>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/scroller.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		const rows = "[...document.querySelectorAll('.rows li')].map((li) => li.textContent)";
		const range = (from, to) => Array.from({ length: to - from }, (_, i) => `Row ${from + i}`);
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			await tab.wait("document.querySelector('.views').textContent === '1'");
			const width = await tab.eval("document.querySelector('.box').clientWidth");
			assert.equal(await textOf(tab, ".seen"), `0 ${width}x200`, "measured once it is on the page");
			assert.equal(await tab.eval("window.rows.every((row, i) => row === document.querySelectorAll('.rows li')[i])"), true, "the server's rows, kept");

			await tab.eval("document.querySelector('.box').scrollTop = 1000");
			await tab.wait("document.querySelector('.seen').textContent.startsWith('1000 ')");
			assert.deepEqual(await tab.eval(rows), range(48, 62), "the rows 1000 pixels down show, two more each side");
			assert.equal(await tab.eval("document.querySelector('.rows').style.transform"), "translateY(960px)");
			await tab.eval("window.kept = [...document.querySelectorAll('.rows li')]");

			await tab.eval("document.querySelector('.box').scrollTop = 1040");
			await tab.wait("document.querySelector('.seen').textContent.startsWith('1040 ')");
			assert.deepEqual(await tab.eval(rows), range(50, 64));
			assert.equal(await tab.eval("window.kept.slice(2).every((row, i) => row === document.querySelectorAll('.rows li')[i])"), true, "the rows still in the range, kept; only those that came in made");

			await tab.eval("document.querySelector('.box').style.height = '400px'");
			await tab.wait("document.querySelector('.seen').textContent.endsWith('x400')");
			assert.deepEqual(await tab.eval(rows), range(50, 74), "taller: more rows show");

			const views = Number(await textOf(tab, ".views"));
			await tab.eval("document.querySelector('.box').scrollTop = 1041; document.querySelector('.box').scrollTop = 1042; document.querySelector('.box').scrollTop = 1040");
			await sleep(100);
			assert.ok(Number(await textOf(tab, ".views")) <= views + 1, "several scrolls in a frame: one view at most, none when it ends where it was");

			await tab.eval("document.querySelector('.box').scrollTop = 0");
			await tab.wait("document.querySelector('.seen').textContent.startsWith('0 ')");
			assert.deepEqual(await tab.eval(rows), range(0, 22));
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("places: on:inview says whether an element is on the screen, a box's clipping counted, and on:passing how far it has gone through the screen, as the page and the box scroll (D-198)", async () => {
		const wasm = readFileSync(join(out, "places.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		assert.match(html, /<span class="shown"><!--x-->out<!--\/x--><\/span>/, "the server's first view: not seen");
		assert.doesNotMatch(html, /inview|passing/, "nothing of the handlers on the page");
		const dir = mkdtempSync(join(tmpdir(), "rocx-places-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "places.wasm"), wasm);
		const page = `<!doctype html><html><body style="margin: 0"><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/places.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		const reading = async () => {
			const [shown, through, within, passes, row] = (await textOf(tab, ".readings")).trim().split(/\s+/);
			return { shown, through: Number(through), within: Number(within), passes: Number(passes), row };
		};
		let tab;
		try {
			tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			await tab.wait("document.querySelector('.passes').textContent !== '0'");
			const screen = await tab.eval("window.innerHeight");
			const top = await tab.eval("document.querySelector('.target').getBoundingClientRect().top + window.scrollY");
			let now = await reading();
			assert.equal(now.shown, "out", "below the screen: not seen");
			assert.equal(now.row, "out", "below the box's fold: not seen");
			assert.equal(now.through, 0);

			// Its top at the screen's top: all of it shows, a third of its way through.
			await tab.eval(`window.scrollTo(0, ${top})`);
			await tab.wait("document.querySelector('.shown').textContent === 'in'");
			await tab.wait(`Math.abs(Number(document.querySelector('.through').textContent) - ${screen / (screen + 300)}) < 0.001`);
			now = await reading();
			assert.equal(now.within, 1, "a box shorter than the screen: within is 1 once its top reaches the top");

			// Half way into the screen from below: through and within between.
			await tab.eval(`window.scrollTo(0, ${top - screen + 150})`);
			await tab.wait(`Math.abs(Number(document.querySelector('.through').textContent) - ${150 / (screen + 300)}) < 0.001`);
			now = await reading();
			assert.equal(now.shown, "in");
			assert.equal(now.within, 0, "not all of it shows yet");

			// Gone above the screen.
			await tab.eval(`window.scrollTo(0, ${top + 400})`);
			await tab.wait("document.querySelector('.shown').textContent === 'out'");
			await tab.wait("Number(document.querySelector('.through').textContent) === 1");

			// Several scrolls in a frame: one reading at most.
			const passes = (await reading()).passes;
			await tab.eval(`window.scrollTo(0, ${top}); window.scrollTo(0, ${top + 1}); window.scrollTo(0, ${top + 400})`);
			await sleep(100);
			assert.ok((await reading()).passes <= passes + 1, "several scrolls in a frame: one reading at most, none when it ends where it was");

			// The box scrolled: its row comes into view (the page's scroll doesn't matter to it).
			await tab.eval("window.scrollTo(0, 0); document.querySelector('.box').scrollTop = 400");
			await tab.wait("document.querySelector('.row').textContent === 'in'");
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("varied: a component with variants renders its own view on the server; once the page is drawn, the bar lists it and switches it in place, each variant with its own style alone, and a reload keeps the pick (D-209)", async () => {
		const wasm = readFileSync(join(out, "varied.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		assert.match(html, /<p class="plain rx-[a-z0-9]+">Plain<\/p>/, "the server renders the default, in its own style");
		assert.doesNotMatch(html, /rocx-variants/, "and no bar: it comes once the page is drawn");
		const dir = mkdtempSync(join(tmpdir(), "rocx-varied-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "varied.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/varied.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			await tab.eval("localStorage.removeItem('rocx:variants')");
			await tab.wait("document.querySelector('.rocx-variants-toggle') !== null");
			assert.equal(await textOf(tab, ".rocx-variants-toggle"), "Variants · 1");
			await tab.click(".rocx-variants-toggle");
			await tab.wait("document.querySelector('.rocx-variants-panel') !== null");
			assert.equal(await textOf(tab, ".rocx-variants-title"), "Varied");
			assert.deepEqual(await tab.eval("[...document.querySelectorAll('.rocx-variants-pick')].map((b) => b.textContent + ':' + b.getAttribute('aria-pressed'))"), ["Default:true", "Loud:false", "Quiet one:false"]);
			const own = await tab.eval("[...document.querySelector('p.plain').classList].find((c) => c.startsWith('rx-'))");

			// Loud: switched in place, its own style's class alone.
			await tab.eval("document.querySelectorAll('.rocx-variants-pick')[1].click()");
			await tab.wait("document.querySelector('h2.loud') !== null && document.querySelector('p.plain') === null");
			const loud = await tab.eval("[...document.querySelector('h2.loud').classList]");
			assert.ok(loud.some((c) => c.startsWith("rx-") && c !== own), "Loud's own scope");
			assert.ok(!loud.includes(own), "and not the component's own style's");
			assert.deepEqual(JSON.parse(await tab.eval("localStorage.getItem('rocx:variants')")), [{ key: "Varied.Varied", at: 1 }], "the pick, kept in the browser");

			// Quiet one: no <style> of its own, and none of the default's.
			await tab.eval("document.querySelectorAll('.rocx-variants-pick')[2].click()");
			await tab.wait("document.querySelector('small.quiet') !== null");
			assert.deepEqual(await tab.eval("[...document.querySelector('small.quiet').classList]"), ["quiet"]);

			// A reload: the server's default, then the pick once the page is drawn.
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			await tab.wait("document.querySelector('small.quiet') !== null");
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("nested: a .map in a .map's row, and a .map in a match arm, render on the server, hydrate, and follow their signals", async () => {
		const wasm = readFileSync(join(out, "nested.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html, answers } = server.renderToString({ path: "/" });
		assert.match(html, /<h3><!--x-->Fruit<!--\/x--><\/h3> <ol><!--for--><!--row--><li>0: <!--x-->apple<!--\/x--><\/li><!--\/row--><!--row--><li>1: <!--x-->pear<!--\/x--><\/li><!--\/row--><!--\/for--><\/ol>/);
		assert.match(html, /<p class="first">First: <!--x-->Fruit<!--\/x--> <!--for--><!--row--><span class="item"><!--x-->apple<!--\/x--><\/span>/);
		const dir = mkdtempSync(join(tmpdir(), "rocx-nested-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "nested.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}${Engine.answersScript(answers)}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/nested.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		const tab = await browser.page();
		const items = (selector) => tab.eval(`[...document.querySelectorAll(${JSON.stringify(selector)})].map((node) => node.textContent)`);
		try {
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			await tab.click(".add");
			await tab.wait("document.querySelectorAll('.shelves > li:nth-child(2) li').length === 2");
			assert.deepEqual(await items(".shelves > li:nth-child(2) li"), ["0: rye", "1: spelt"], "the inner .map of a row follows its row's item");
			await tab.click(".swap");
			await tab.wait("document.querySelector('.first').textContent.startsWith('First: Bread')");
			assert.deepEqual(await items(".first .item"), ["rye", "spelt"], "the .map in the match arm follows its value");
			assert.deepEqual(await items(".shelves h3"), ["Bread", "Fruit"]);
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	// ---- Timers: the browser's, owned by what started them ----

	test("props: a value prop is a getter (D-039): the component is made once and keeps its signals, and only what reads the prop is patched, in a hole, outside one, in an if's part; read in the body, once; in a pure lambda, by its hole; in an effect and a handler, as they run; rows made once; what an if shows made as it shows; a style property from data, patched", async () => {
		const wasm = readFileSync(join(out, "props.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		const label = (text, clicks = 0) => `<button class="shows"><!--x-->${text}<!--/x--> <!--x-->${clicks}<!--/x--></button>`;
		assert.ok(html.includes(`<p class="hole">${label("one")}</p>`), "the hole reads nothing (Shows reads label): static, so no comments of its own (D-052)");
		assert.ok(html.includes(`<p class="once">${label("one")}</p>`));
		assert.ok(html.includes(`<span class="first">one</span> <span class="joined"><!--x-->a-one,b-one<!--/x--></span>`), "read in the body: static; in a pure lambda: its hole's");
		assert.ok(html.includes(`<li data-id="a">${label("Ada")} <span class="first">Ada</span></li>`));
		assert.ok(html.includes(`<p class="passed"><span class="passing">${label("one")}</span></p>`), "props passed on ({...rest}, D-052); a class given a constant, static");
		assert.match(html, /<p class="painted" style="color: rgb\(200, 0, 0\)">Painted<\/p>/, "a style property from data, its url() dropped");
		assert.ok(html.includes(`<p class="marked shut" style="font-weight: 700; --level: 0">Marked</p>`), "a computed class with a class:name beside it, a style with a style:name: one attribute each");
		assert.ok(html.includes(`<p class="toggled"><!--show-->${label("no one")}<!--/show--></p>`), "an if's other branch, made as it shows");
		assert.ok(html.includes(`<p class="listed"><!--for--><!--fallback--><!--/fallback--><!--/for--> <!--show-->${label("none, one")}<!--/show--></p>`), "a .map's empty state, an if beside its rows, made as it shows");
		const dir = mkdtempSync(join(tmpdir(), "rocx-props-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "props.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/props.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"), { strict: true });
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated strictly, asking for nothing");
			const shown = () => tab.eval(`["p.hole", "p.once", "p.getter", "p.shown", "li[data-id=a] button", "li[data-id=b] button", "p.passed"].map((p) => document.querySelector(p).textContent)`);
			const detail = () => tab.eval(`["span.first", "span.joined", "span.seen", "button.say"].map((p) => document.querySelector(".detail " + p).textContent)`);
			await tab.wait(`document.querySelector(".detail .seen").textContent === "one"`);
			assert.deepEqual(await shown(), ["one 0", "one 0", "one 0", "one 0", "Ada 0", "Bo 0", "one 0"]);
			// A computed class beside a class:name, a style beside a style:name: [class, weight, --level].
			const marks = () => tab.eval(`["p.marked", "p.built"].map((p) => { const e = document.querySelector(p); return e && [e.getAttribute("class"), getComputedStyle(e).fontWeight, e.style.getPropertyValue("--level").trim()]; })`);
			assert.deepEqual(await marks(), [["marked shut", "700", "0"], null]);
			const painted = () => tab.eval("getComputedStyle(document.querySelector('p.painted')).color");
			assert.equal(await painted(), "rgb(200, 0, 0)");
			for (const button of ["p.hole button", "p.once button", "p.getter button", "p.shown button", "li[data-id=a] button", "p.passed button"]) await tab.click(button);
			await tab.wait(`document.querySelector("p.passed button").textContent === "one 1"`);
			assert.deepEqual(await shown(), ["one 1", "one 1", "one 1", "one 1", "Ada 1", "Bo 0", "one 1"], "each its own clicks");
			// The elements, to see they are kept; and what is patched.
			await tab.eval(`window.kept = ["p.hole button", "p.once button", "p.shown button", "li[data-id=a]", ".detail"].map((p) => document.querySelector(p)); window.patched = []; window.runtime.observer = { patch: ({ node }) => window.patched.push((node.nodeType === 1 ? node : node.parentElement)?.className || node.parentElement?.localName || "detached") }`);
			await tab.click(".set");
			await tab.wait(`document.querySelector("p.once").textContent.startsWith("two")`);
			assert.deepEqual(await shown(), ["two 1", "two 1", "two 1", "two 1", "Ada 1", "Bo 0", "two 1"], "patched where the label is read, the component kept, its clicks with it (in a hole too; passed on with {...rest} too)");
			await tab.wait(`document.querySelector(".detail .seen").textContent === "two"`);
			assert.deepEqual(await detail(), ["one", "a-two,b-two", "two", ""], "the body's read is the first; the pure lambda's hole, and the effect, follow");
			assert.deepEqual(await tab.eval(`window.patched.sort()`), ["getter", "joined", "painted", "seen", "shows", "shows", "shows", "shows", "shows", "shows"], "only what reads the label: seven labels (one an accessor's, two in fallbacks, one passed on), the pure lambda's hole, what the effect set, and the style:color");
			assert.equal(await painted(), "rgb(0, 0, 200)", "style:color, patched as what it read changed");
			assert.equal(await tab.eval("document.querySelector('p.painted').style.backgroundImage"), "", "a url() is never set");
			assert.equal(await tab.eval(`window.kept.every((node, i) => node === document.querySelector(["p.hole button", "p.once button", "p.shown button", "li[data-id=a]", ".detail"][i]))`), true, "the same elements");
			await tab.eval("window.runtime.observer = null");
			await tab.click(".detail .say");
			await tab.wait(`document.querySelector(".detail .say").textContent === "two"`, 2000);
			await tab.click(".rename");
			await tab.wait(`document.querySelector("li[data-id=a] button").textContent === "Ana 1"`);
			assert.equal(await tab.eval(`document.querySelector("li[data-id=a] .first").textContent`), "Ada", "a row's own read, at its top, is once: the row is made once");
			assert.equal(await tab.eval(`window.kept[3] === document.querySelector("li[data-id=a]")`), true, "the row kept; its component patched, its clicks kept");
			// What an if shows is made when it shows; a value prop in it, a getter, is
			// patched while it shows.
			const part = (p) => tab.eval(`document.querySelector(${JSON.stringify(p)}).textContent.trim()`);
			assert.equal(await part("p.toggled"), "no two 0", "the fallback, its label patched where it is read");
			await tab.click(".toggle");
			await tab.wait(`document.querySelector("p.toggled").textContent.trim() === "two 0"`);
			assert.deepEqual(await marks(), [["marked open", "700", "1"], ["built open on", "700", "1"]], "patched, the class:name turned off kept off; made in the browser, its class:name kept beside the computed class, its style:name beside the style");
			await tab.click(".again");
			await tab.wait(`document.querySelector("p.toggled").textContent.trim() === "three 0"`);
			await tab.click(".toggle");
			await tab.wait(`document.querySelector("p.toggled").textContent.trim() === "no three 0"`);
			assert.deepEqual(await marks(), [["marked shut", "700", "0"], null], "the class:name on again, beside the computed class's new value");
			await tab.click(".toggle");
			await tab.wait(`document.querySelector("p.toggled").textContent.trim() === "three 0"`);
			await tab.click("p.toggled button");
			await tab.wait(`document.querySelector("p.toggled").textContent.trim() === "three 1"`);
			assert.equal(await part("p.listed"), "none, three 0");
			await tab.click(".fill");
			await tab.wait(`document.querySelector("p.listed .item")?.textContent === "an item"`);
			await tab.click(".fill");
			await tab.wait(`document.querySelector("p.listed").textContent.trim() === "none, three 0"`);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
		}
	});

	test("untrack! and static holes (D-052): a hole whose reads are untracked, and a component's holes and attributes given constants, are written without comments and adopted as text, strictly; untrack! in a memo and a body; a dev build warns of a read in a component's body, once a place, and untrack! silences it", async () => {
		const load = async (name) => {
			const wasm = readFileSync(join(out, `${name}.wasm`));
			return { wasm, html: (await Engine.load(wasm, { over })).renderToString({ path: "/" }).html };
		};
		const { wasm, html } = await load("untracked");
		assert.ok(html.includes(`<p class="tracked"><!--x-->1<!--/x--></p> <p class="untracked">1</p> <p class="sum"><!--x-->11<!--/x--></p>`), "a hole that reads only inside untrack! is static: no comments");
		assert.ok(html.includes(`<span class="badge" data-tone="calm">fixed<b>!</b></span>`), "given constants, a component's text and markup holes are static");
		assert.ok(html.includes(`<span class="badge" data-tone="loud"><!--x-->n1<!--/x--><!--show--><i>.</i><!--/show--></span>`), "given what changes, they are holes, and an if the part its branch makes (D-070)");
		assert.ok(html.includes(`<p class="start">1 <!--x-->1<!--/x--> <!--x-->1<!--/x--></p>`));
		const dev = await load("untracked-dev");
		assert.equal(dev.html, html, "a dev build renders the same");
		const dir = mkdtempSync(join(tmpdir(), "rocx-untracked-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "untracked.wasm"), wasm);
		writeFileSync(join(dir, "untracked-dev.wasm"), dev.wasm);
		const page = (name) => `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/${name}.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"), { strict: true });
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page("untracked") : path === "/dev" ? page("untracked-dev") : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated strictly, the static holes taken as text; no warning in a build that isn't a dev one");
			assert.equal(await tab.eval("window.runtime.stats.patches"), 0, "nothing patched");
			const shown = () => tab.eval(`["tracked", "untracked", "sum"].map((name) => document.querySelector("p." + name).textContent).concat([...document.querySelectorAll(".badge, .start")].map((node) => node.textContent))`);
			await tab.eval(`window.patched = []; window.runtime.observer = { patch: ({ node }) => window.patched.push((node.nodeType === 1 ? node : node.parentElement)?.className) }`);
			await tab.eval(`document.querySelector(".flag").kept = true`);
			await tab.click(".add");
			await tab.wait(`document.querySelector("p.tracked").textContent === "2"`);
			assert.deepEqual(await shown(), ["2", "1", "12", "fixed!", "n2!", "1 1 2", "1 1 2"], "untracked: once; the memo follows count, not base; the start read once in the body and through untrack!");
			assert.deepEqual(await tab.eval("window.patched.sort()"), ["badge", "badge", "start", "start", "sum", "tracked"], "only holes that read what changed; the static ones have nothing to run");
			assert.equal(await tab.eval(`document.querySelector(".flag").kept`), true, "a memo computed again to the same value tells no one (D-109): the view given it isn't made again");
			await tab.eval(`window.patched = []`);
			await tab.click(".same");
			await tab.wait(`document.querySelector("p.pressed").textContent === "1"`);
			assert.deepEqual(await tab.eval("window.patched"), ["pressed"], "a signal given the value it has tells no one (D-145, Solid's createSignal compares): only the other signal's hole runs");
			await tab.click(".rebase");
			await tab.click(".add");
			await tab.wait(`document.querySelector("p.tracked").textContent === "3"`);
			assert.deepEqual((await shown()).slice(0, 3), ["3", "1", "23"], "the memo read base untracked: it took the new base when count changed");
			assert.deepEqual(tab.errors, []);
			const devTab = await browser.page();
			await devTab.goto(`${site.url}/dev`);
			await devTab.wait("window.hydrated === true", 3000);
			await devTab.click(".add");
			await devTab.wait(`document.querySelector("p.tracked").textContent === "2"`);
			assert.equal(devTab.console.length, 1, `one warning, for two <Start>s: ${JSON.stringify(devTab.console)}`);
			assert.equal(devTab.console[0].type, "warning");
			assert.match(devTab.console[0].text, /web\/test\/build\/dev-app\/Untracked\.rocx:52:11 reads a value that changes \(a signal, a memo or a prop\) in a component's body/, "said where: `first = start`; `untrack!(|| start)` isn't");
			assert.deepEqual(devTab.errors, []);
		} finally {
			await site.close();
		}
	});

	test("render effects and an effect's error handler (D-052): a render effect's apply runs as soon as its compute has, before the effects' (made in a component, before its markup); an effect with an error handler is told why its compute failed, after the flush, and no <Errored> shows; when it answers again, its apply runs; one whose handler answers Err passes it on to the <Errored> around it; on the server none runs", async () => {
		const wasm = readFileSync(join(out, "render-effects.wasm"));
		const server = await Engine.load(wasm, { over });
		assert.ok(server.renderToString({ path: "/" }).html.includes(`<p class="log"><!--x--><!--/x--></p>`), "on the server, no effect runs: the log is empty");
		const dir = mkdtempSync(join(tmpdir(), "rocx-render-effects-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "render-effects.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app"></div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/render-effects.wasm"), { over: fetch("/engine.wasm") });
window.runtime.mount(document.getElementById("app"));
window.mounted = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.mounted === true", 3000);
			const log = () => tab.eval(`document.querySelector("p.log").textContent`);
			await tab.wait(`document.querySelector("p.log").textContent.includes("applied 0")`);
			assert.equal(await log(), "render 0 | effect 0 | applied 0", "the render effect's apply ran as it was made, before the component's markup; the effects', after the flush, oldest first");
			await tab.click(".more");
			await tab.wait(`document.querySelector("p.log").textContent.includes("applied 1")`);
			assert.equal(await log(), "render 0 | effect 0 | applied 0 | render 1 | effect 1 | applied 1", "in a flush, the render effect's apply comes before the effects', though it was made after one of them");
			await tab.click(".break");
			await tab.wait(`document.querySelector("p.log").textContent.includes("failed")`);
			assert.match(await log(), /\| failed: nothing above provides RenderEffects\.missing[^|]*$/, "the error handler is told why, once");
			await tab.click(".break");
			await tab.wait(`document.querySelector("p.log").textContent.endsWith("applied 1")`);
			assert.deepEqual(tab.console, [], "no <Errored> needed, nothing said on the console");
			// An error handler that answers Err passes it on: the <Errored> around the effect shows it.
			await tab.click(".pass");
			await tab.wait(`document.querySelector("p.passed") !== null`);
			assert.match(await tab.eval(`document.querySelector("p.passed").textContent`), /^passed on: nothing above provides RenderEffects\.missing/);
			assert.equal(await tab.eval(`document.querySelector(".pass")`), null, "the boundary's fallback in its place");
			assert.match(await log(), /applied 1$/, "the other effects as they were");
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
		}
	});

	test("a hole's if and match (D-070): the part its branch makes, made again only when another branch holds, not each time what the condition reads changes; a match arm stays while its value changes, its names following (getters); a part made anew for each value is a .map of one row keyed by it; each case rendered as the server would and hydrated strictly", async () => {
		const wasm = readFileSync(join(out, "control.wasm"));
		const render = async (target) => (await Engine.load(wasm, { over })).renderToString({ path: target }).html;
		const first = await render("/");
		assert.ok(first.includes(`<!--show--><p class="plain"><button>plain</button> <span><!--x-->0<!--/x--></span></p><!--/show-->`), "an if's part between its comments");
		assert.ok(first.includes(`<!--show--><p class="narrowed"><button><!--x-->Card 1<!--/x--></button> <span><!--x-->0<!--/x--></span></p><!--/show-->`), "a match arm's: its name read through its getter, a hole");
		assert.ok(first.includes(`<p class="keyed"><button><!--x-->Card 1<!--/x--></button> <span><!--x-->0<!--/x--></span></p>`), "the keyed row's");
		assert.ok(first.includes(`<!--show--><p class="zero"><button>zero</button> <span><!--x-->0<!--/x--></span></p><!--/show-->`), "a match is one part: the arm that holds");
		assert.ok((await render("/?card=0&mode=500")).includes(`<!--show--><p class="none">No card</p><!--/show-->`), "else");
		assert.ok((await render("/?card=0&mode=500")).includes(`<!--show--><p class="nothing">Nothing</p><!--/show-->`), "a match's last arm");
		assert.ok((await render("/?mode=3")).includes(`<!--show--><p class="small"><button><!--x-->small 3<!--/x--></button> <span><!--x-->0<!--/x--></span></p><!--/show-->`), "an arm's name, followed");
		assert.ok((await render("/?mode=12")).includes(`<!--show--><p class="big"><button><!--x-->12<!--/x--></button> <span><!--x-->0<!--/x--></span></p><!--/show-->`), "a number's arm");
		const dir = mkdtempSync(join(tmpdir(), "rocx-control-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "control.wasm"), wasm);
		const rendered = new Map();
		for (const target of ["/", "/?card=0&mode=500", "/?mode=3", "/?mode=12"]) rendered.set(target, await render(target));
		const page = (html) => `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/control.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"), { strict: true });
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path, request) => (path === "/" ? page(rendered.get(request.url) ?? "") : null));
		try {
			const tab = await browser.page();
			for (const target of ["/?card=0&mode=500", "/?mode=3", "/?mode=12", "/"]) {
				await tab.goto(`${site.url}${target}`);
				await tab.wait("window.hydrated === true", 3000);
				assert.deepEqual(tab.console, [], `${target}: hydrated strictly`);
				assert.deepEqual(tab.errors, []);
			}
			assert.equal(await tab.eval("window.runtime.stats.patches"), 0, "nothing patched");
			// Each part's count, clicked up once, then what each says after a change.
			const parts = ["plain", "narrowed", "keyed", "zero", "small", "big", "none", "nothing"];
			const shown = () => tab.eval(`Object.fromEntries(${JSON.stringify(parts)}.map((part) => [part, document.querySelector("p." + part)?.textContent ?? null]))`);
			// Each part that shows, its count clicked up by one.
			const bump = async () => {
				const before = await tab.eval(`[...document.querySelectorAll("p span")].map((span) => Number(span.textContent))`);
				for (const part of ["plain", "narrowed", "keyed", "zero", "small", "big"]) {
					if (await tab.eval(`!!document.querySelector("p.${part} button")`)) await tab.click(`p.${part} button`);
				}
				await tab.wait(`[...document.querySelectorAll("p span")].every((span, index) => Number(span.textContent) === ${JSON.stringify(before)}[index] + 1)`);
			};
			await bump();
			assert.deepEqual(await shown(), { plain: "plain 1", narrowed: "Card 1 1", keyed: "Card 1 1", zero: "zero 1", small: null, big: null, none: null, nothing: null });
			await tab.click(".same");
			await tab.click(".rename");
			await tab.wait(`document.querySelector("p.narrowed").textContent === "Card 1' 1"`);
			assert.deepEqual(await shown(), { plain: "plain 1", narrowed: "Card 1' 1", keyed: "Card 1' 0", zero: "zero 1", small: null, big: null, none: null, nothing: null }, "an equal value kept every part; a renamed card: the if's and the match's parts kept (the arm's name followed), the keyed row made anew");
			await bump();
			await tab.click(".same");
			await tab.click(".mode");
			await tab.wait(`document.querySelector("p.small")?.textContent === "small 1 0"`);
			assert.deepEqual(await shown(), { plain: "plain 2", narrowed: "Card 1' 2", keyed: "Card 1' 1", zero: null, small: "small 1 0", big: null, none: null, nothing: null }, "the card set to itself: nothing made anew; the match's next arm holding: made");
			await tab.click("p.small button");
			await tab.click(".mode");
			await tab.wait(`document.querySelector("p.small").textContent === "small 2 1"`);
			assert.equal(await tab.eval(`document.querySelector("p.small span").textContent`), "1", "an arm stays while its value changes; its name follows");
			await tab.click(".jump");
			await tab.wait(`document.querySelector("p.big")?.textContent === "10 0"`);
			await tab.click("p.big button");
			await tab.wait(`document.querySelector("p.big").textContent === "10 1"`);
			await tab.click(".mode");
			await tab.wait(`document.querySelector("p.big").textContent === "11 1"`);
			assert.equal(await tab.eval(`document.querySelectorAll("p.big").length`), 1, "the big arm kept as its number changes, the number followed");
			await tab.click(".jump");
			await tab.wait(`document.querySelector("p.nothing")?.textContent === "Nothing"`);
			await tab.click(".jump");
			await tab.wait(`document.querySelector("p.zero")?.textContent === "zero 0"`);
			await tab.click(".clear");
			await tab.wait(`document.querySelector("p.none")?.textContent === "No card"`);
			assert.deepEqual(await shown(), { plain: null, narrowed: null, keyed: null, zero: "zero 0", small: null, big: null, none: "No card", nothing: null }, "Err: else, and nothing of the parts");
			await tab.click(".next");
			await tab.wait(`document.querySelector("p.keyed")?.textContent === "Card 1 0"`);
			assert.equal(await shown().then((now) => now.plain), "plain 0", "made again as it shows again");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
		}
	});

	/** A page of `name.wasm` rendered as the server would, served with the runtime, hydrated strictly
	 * in a new tab: the tab, and the site to close. */
	async function hydrated(name) {
		const wasm = readFileSync(join(out, `${name}.wasm`));
		const html = (await Engine.load(wasm, { over })).renderToString({ path: "/" }).html;
		const dir = mkdtempSync(join(tmpdir(), `rocx-${name}-`));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, `${name}.wasm`), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/${name}.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"), { strict: true });
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		const tab = await browser.page();
		await tab.goto(`${site.url}/`);
		await tab.wait("window.hydrated === true", 5000);
		// What a click does: the runtime's counts before and after, the holes it patched, and how long
		// until the flush it started was done.
		await tab.eval(`window.step = async (selector) => {
		const r = window.runtime;
		const before = { ...r.stats, allocations: r.allocations(), live: r.live() };
		const patched = [];
		const rows = [];
		r.observer = { patch: ({ node }) => patched.push((node.nodeType === 1 ? node : node.parentElement)?.className || (node.nodeType === 1 ? node : node.parentElement)?.tagName.toLowerCase()), row: ({ what, key }) => rows.push(what + " " + key) };
		const started = performance.now();
		document.querySelector(selector).click();
		await new Promise((resolve) => setTimeout(resolve, 0));
		const ms = performance.now() - started;
		r.observer = null;
		return { ms, patched: patched.sort(), rows: rows.sort(), runs: r.stats.runs - before.runs, selections: r.stats.selections - before.selections, allocations: r.allocations() - before.allocations, live: r.live() - before.live };
	}`);
		return { tab, site, html };
	}

	test("a value read by parts (D-171, as D-053's stores were): each part a memo of one signal, read by its own hole, runs again only when that part changes, compared with ==; a write computes the value's memos once each, and no more as writes go on; an equal write tells no one; two update!s in one handler compose; a handler reads the newest; a signal's update!s compose (D-094); a memo over a memo; a .map's row patched alone; four hundred memos of one signal stay cheap; rendered as the server would and hydrated strictly", async () => {
		const { tab, site, html } = await hydrated("parts");
		try {
			assert.ok(html.includes(`<p class="filter"><!--x-->all<!--/x--></p> <p class="count"><!--x-->0<!--/x--></p> <p class="open"><!--x-->2<!--/x--></p>`), "the server reads each part once");
			assert.deepEqual(tab.console, [], "hydrated strictly");
			const shown = () => tab.eval(`["filter", "count", "open", "seen", "tens"].map((name) => document.querySelector("p." + name).textContent).concat([...document.querySelectorAll("li")].map((li) => li.className + ":" + li.textContent))`);
			// A value written equal to itself: the signal tells no one (D-145), so nothing runs.
			const same = await tab.eval(`window.step("button.same")`);
			assert.deepEqual([same.patched, same.runs, same.selections], [[], 0, 0], "an equal write: nothing runs");
			const filter = await tab.eval(`window.step("button.filter")`);
			assert.deepEqual(filter.patched, ["filter"], "only the filter's hole: every other part is what it was");
			const live = filter.selections;
			assert.deepEqual([live, filter.runs], [4, 5], "the four memos of the value (the filter, the count, the open ones, the items), and the one hole whose part changed");
			const count = await tab.eval(`window.step("button.count")`);
			assert.deepEqual(count.patched, ["count", "tens"], "the count's hole, and through the memos over it, the tens'");
			assert.deepEqual([count.selections, count.runs], [live + 2, live + 4], "the value's memos, and the two memos over the count, each with its hole");
			const both = await tab.eval(`window.step("button.both")`);
			assert.deepEqual(both.patched, ["count", "filter", "tens"]);
			assert.deepEqual((await shown()).slice(0, 5), ["both", "3", "2", "0", "3"], "two update!s in one handler: the second given what the first made");
			const toggle = await tab.eval(`window.step("button.toggle")`);
			// The engine's page side tells its observer once a batch is applied, so the row's <li> has its
			// class by then.
			assert.deepEqual(toggle.patched, ["done", "open"], "a .map's rows: the one row whose item changed, and the part that counts open ones");
			await tab.eval(`window.step("button.seen")`);
			assert.deepEqual((await shown()).slice(3, 4), ["3"], "a handler reads the value's newest");
			// A signal's updates (D-094): two in one handler compose, and a read after them there is the value before.
			await tab.eval(`window.step("button.updates")`);
			assert.deepEqual([await textOf(tab, "p.n"), await textOf(tab, "p.before")], ["2", "0"], "two update!s add two; the handler's read after them is the value before them");
			await tab.eval(`window.step("button.reads")`);
			assert.equal(await textOf(tab, "p.n"), "3", "two writes from the handler's read add one: each read is the value before");
			await tab.eval(`window.step("button.after")`);
			assert.equal(await textOf(tab, "p.n"), "15", "an update after a write starts from what it wrote");
			const again = await tab.eval(`window.step("button.filter")`);
			assert.equal(again.selections, live, "as many memos computed as before: none left behind");
			assert.equal(again.live, 0, "and nothing left allocated");
			const cells = [];
			for (let i = 0; i < 5; i++) cells.push(await tab.eval(`window.step("button.cell")`));
			for (const cell of cells) {
				assert.deepEqual([cell.selections, cell.runs, cell.patched], [400, 401, ["i"]], "a write to the grid's signal: its four hundred memos computed again, one hole runs again, one patch");
				assert.ok(cell.allocations < 4 * 400, `a memo's run allocates little: ${cell.allocations} for 400`);
			}
			assert.deepEqual(cells.slice(1).map((cell) => cell.live), [0, 0, 0, 0], "nothing left allocated, write after write");
			const ms = cells.map((cell) => cell.ms).sort((a, b) => a - b)[2];
			assert.ok(ms < 250, `four hundred memos of one signal, a dev build: ${ms.toFixed(1)} ms a write`);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
		}
	});

	test("a .map's rows (D-071), compared as D-053's <For compared> was: a list read again tells only the rows whose item isn't == the one they had, so one changed item of twenty runs one row's holes; with every item changed, every row's; a selector (create_selector!) runs only the rows a pick leaves and comes to", async () => {
		const { tab, site } = await hydrated("rows");
		try {
			assert.deepEqual(tab.console, [], "hydrated strictly");
			// The fifth of five clicks: what it ran and allocated, not how long it took (twenty rows
			// take no time worth reading; js-framework-benchmark times rows: `just js-bench`,
			// `just measure`).
			const fifth = async (selector) => {
				let step;
				for (let i = 0; i < 5; i++) step = await tab.eval(`window.step(${JSON.stringify(selector)})`);
				return step;
			};
			const one = await fifth("button.one");
			const all = await fifth("button.all");
			assert.equal(one.runs, 4, "the list, and the changed row's three holes");
			assert.equal(one.patched.length, 1);
			assert.equal(all.runs, 61, "every item changed: the list, and every row's three holes");
			assert.equal(all.patched.length, 20);
			assert.ok(one.allocations < all.allocations, `fewer allocations for one: ${one.allocations} against ${all.allocations}`);
			for (const step of [one, all]) assert.equal(step.live, 0);
			// Two rows swapped in twenty: those two move, and no row between them (the longest run
			// already in order stays, as Solid's reconcile keeps it). Counted, not timed.
			const titles = () => tab.eval("[...document.querySelectorAll('.rows li')].map((li) => li.textContent)");
			const before = await titles();
			const swap = await tab.eval("window.step('button.swap')");
			assert.deepEqual(swap.rows, ["moved 19", "moved 2"], "two rows moved");
			assert.equal(swap.runs, 1, "the list alone: the rows' items are the same, only their places changed");
			const after = await titles();
			assert.deepEqual([after[1], after[18]], [before[18], before[1]]);
			assert.deepEqual(after.filter((_, i) => i !== 1 && i !== 18), before.filter((_, i) => i !== 1 && i !== 18), "the others where they were");
			const back = await tab.eval("window.step('button.swap')");
			assert.deepEqual(back.rows, ["moved 19", "moved 2"]);
			assert.deepEqual(await titles(), before);
			assert.equal(back.live, 0);
			// A pick: the selector runs, and the class hole of the row it comes to; the next pick, that of
			// the row it leaves too. No other row's. Counted, not timed.
			const picked = () => tab.eval("[...document.querySelectorAll('.rows li.picked')].map((li) => li.textContent)");
			const first = await tab.eval("window.step('button.pick')");
			assert.deepEqual([first.runs, first.patched.length], [2, 1], "the selector, and row 1's hole");
			assert.deepEqual(await picked(), ["Row 1"]);
			for (let i = 0; i < 5; i++) {
				const next = await tab.eval("window.step('button.pick')");
				assert.deepEqual([next.runs, next.patched.length], [3, 2], "the selector, and the holes of the row left and the row picked");
				assert.equal(next.live, 0);
			}
			assert.deepEqual(await picked(), ["Row 6"]);
			// Rows made once the page is up are a template's (D-084): the first tells the runtime the row's
			// skeleton, and each is a copy of it with its parts put in. The same as `element` makes them:
			// the site refused, two more are made that way, and are the same but for their text.
			const more = await tab.eval("window.step('button.more')");
			assert.deepEqual(more.rows, ["made 21", "made 22"]);
			assert.equal(await tab.eval("window.runtime.templates.filter(Boolean).length"), 1, "one skeleton, the row's");
			await tab.eval("window.runtime.refuseTemplates()");
			const plain = await tab.eval("window.step('button.more')");
			assert.deepEqual(plain.rows, ["made 23", "made 24"]);
			const last = () => tab.eval("[...document.querySelectorAll('.rows li')].slice(-4).map((li) => li.outerHTML)");
			const [a, b, c, d] = await last();
			assert.deepEqual([a.replace("21", "23"), b.replace("22", "24")], [c, d], "a template's rows are what element makes");
			// Their holes are live: every row done.
			const done = await tab.eval("window.step('button.all')");
			assert.equal(done.runs, 73, "the list, and every row's three holes, the four new ones' too");
			assert.deepEqual((await last()).map((html) => html.includes('class="done"')), [true, true, true, true]);
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
		}
	});

	test("keys: a key's handler runs for that key with no modifier key held, a combination's with exactly its keys held (Mod is ⌘ on macOS, Ctrl elsewhere; a letter in its place when the layout types another), each preventing the default; .keys gives the key and the modifier keys held, and a click's .keys its modifier keys; Browser.focus! moves the focus once the handler is done, or as a part shows; <Document> hears keys anywhere while it is there, <Window> the window's events", async () => {
		const wasm = readFileSync(join(out, "shortcuts.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		assert.match(html, /<input class="field" id="field">/, "the server writes nothing for handlers");
		const dir = mkdtempSync(join(tmpdir(), "rocx-shortcuts-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "shortcuts.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/shortcuts.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			// A real key, through the browser's input pipeline, with modifier keys held (Mod: Meta on a
			// Mac, Control elsewhere).
			const mac = await tab.eval("/mac|iphone|ipad|ipod/i.test(navigator.userAgentData?.platform ?? navigator.platform ?? '')");
			const named = (held) => held.map((name) => (name === "Mod" ? (mac ? "Meta" : "Control") : name === "Ctrl" ? "Control" : name));
			const press = (key, held = []) => tab.press(key, { modifiers: named(held) });
			const said = () => tab.eval("document.querySelector('.said').textContent");
			await tab.eval("document.querySelector('.field').focus()");
			await press("Enter");
			await press("Enter", ["Shift"]);
			await press("Enter", ["Alt"]);
			await tab.wait("document.querySelector('.said').textContent.includes('Shift+Enter')");
			assert.equal(await said(), "Enter, Shift+Enter", "Shift+Enter isn't Enter, and Alt+Enter is neither");
			await press("k", ["Mod"]);
			await press("k", [mac ? "Ctrl" : "Meta"]);
			await press("K", ["Mod", "Shift"]);
			// Alt+K on macOS types ˚: the key in K's place is K. The DevTools protocol gives a key its
			// place; WebDriver's key actions take it from the key, so in Gecko the event is the page's own.
			if (engine === "chromium") await tab.press("˚", { modifiers: named(["Alt"]), code: "KeyK" });
			else await tab.eval(`document.activeElement.dispatchEvent(new KeyboardEvent("keydown", { key: "˚", code: "KeyK", altKey: true, bubbles: true, cancelable: true }))`);
			await press("Delete", ["Ctrl", "Alt"]);
			await press("Delete", ["Ctrl", "Alt", "Shift"]);
			await tab.wait("document.querySelector('.said').textContent.endsWith('Ctrl+Alt+Delete')");
			assert.equal(await said(), "Enter, Shift+Enter, Mod+K, Alt+K, Ctrl+Alt+Delete", "each with exactly its modifier keys");
			// What a combination's handler takes, the browser doesn't also do; another key it does.
			const dispatched = (init) => tab.eval(`document.querySelector('.field').dispatchEvent(new KeyboardEvent("keydown", { cancelable: true, bubbles: true, ...${JSON.stringify(init)} }))`);
			assert.equal(await dispatched({ key: "Enter", shiftKey: true }), false, "Shift+Enter's default prevented");
			assert.equal(await dispatched({ key: "Enter", ctrlKey: true }), true, "Ctrl+Enter's isn't: no handler takes it");
			// `.keys`: the key, and the modifier keys held, Mod among them.
			await press("K", ["Shift", "Mod"]);
			await tab.wait("document.querySelector('.last').textContent.startsWith('K ')");
			assert.equal(await tab.eval("document.querySelector('.last').textContent"), mac ? "K shift meta mod" : "K shift ctrl mod");
			await press("Escape");
			await tab.wait("document.querySelector('.last').textContent === 'Escape'");
			// A click's `.keys`: the modifier keys held, a real Shift-click through the browser's input,
			// then a plain one, and none held but Mod's own; no key.
			const pick = JSON.parse(await tab.eval("JSON.stringify(document.querySelector('.pick').getBoundingClientRect())"));
			const at = [pick.x + pick.width / 2, pick.y + pick.height / 2];
			await tab.clickAt(...at, { modifiers: ["Shift"] });
			await tab.wait("document.querySelector('.clicked').textContent === 'shift'");
			await tab.clickAt(...at);
			await tab.wait("document.querySelector('.clicked').textContent === ''");
			await tab.clickAt(...at, { modifiers: named(["Mod", "Alt"]) });
			await tab.wait(`document.querySelector('.clicked').textContent === ${JSON.stringify(mac ? "alt meta mod" : "ctrl alt mod")}`);
			// The focus, moved from Roc once the handler is done: to a field, to none, and by a part as
			// it shows.
			await tab.click(".focus");
			await tab.wait("document.activeElement?.id === 'field'");
			await tab.click(".nowhere");
			await sleep(50);
			assert.equal(await tab.eval("document.activeElement?.className"), "nowhere", "no element by that id: the focus stays");
			await tab.click(".open");
			await tab.wait("document.activeElement?.id === 'opened'");
			// <Document>: its handlers hear a key pressed anywhere (the field's too, as they bubble up),
			// while the if's part it is in shows.
			assert.match(html, /<button class="listen">Listen<\/button> <!--show--><!--\/show--> <p class="heard">/, "<Document> renders nothing");
			const heard = () => tab.eval("document.querySelector('.heard').textContent");
			let mark = (await heard()).length;
			// What was heard since `mark`, but the modifier keys' own keyups: a keyboard lets them go too,
			// as Gecko's key actions do, where Chromium's DevTools input sends the key alone.
			const since = async () => (await heard()).slice(mark).replace(/, up (Meta|Control|Shift|Alt)\b/g, "");
			await tab.eval("document.activeElement.blur()");
			await press("k", ["Mod"]);
			await press("Escape", ["Shift"]);
			await press("Escape");
			await tab.wait(`document.querySelector('.heard').textContent.length > ${mark} && document.querySelector('.heard').textContent.endsWith('Escape, up Escape')`);
			assert.equal(await since(), ", Mod+K, up k, up Escape, Escape, up Escape", "Mod+K and Escape, each with exactly its keys held, and every key let go");
			assert.equal(await tab.eval(`document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", cancelable: true }))`), false, "its combination's default prevented");
			await tab.click(".listen");
			mark = (await heard()).length;
			await tab.eval("document.activeElement.blur()");
			await press("Escape");
			await press("k", ["Mod"]);
			await sleep(50);
			assert.equal(await since(), "", "gone with its if's part: nothing heard");
			assert.equal(await tab.eval(`document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", cancelable: true }))`), true, "and nothing prevented");
			await tab.click(".listen");
			await tab.eval("document.activeElement.blur()");
			await press("k", ["Mod"]);
			await tab.wait(`document.querySelector('.heard').textContent.slice(${mark}).includes('up k')`);
			assert.equal(await since(), ", Mod+K, up k", "back with it, and heard once");
			// <Window>: the window's events.
			await tab.eval("window.dispatchEvent(new Event('resize'))");
			await tab.wait("document.querySelector('.resized').textContent === '1'");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("glides: one from a box that scrolls into another glides above the page, lifted out of both, a stand-in keeping its place, and is put back when it lands; one within a box glides in it, lifted out of nothing; one into a narrower box glides from its old size, in the top layer when a transform would hold it, and slides under its new box's edge", async () => {
		const wasm = readFileSync(join(out, "glides.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		const dir = mkdtempSync(join(tmpdir(), "rocx-glides-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "glides.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/glides.wasm"), { over: fetch("/engine.wasm") });
window.glides = [];
window.runtime.observer = { glide: ({ key, lifted }) => window.glides.push(key + (lifted ? " lifted" : "")) };
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			const item = (id) => `[...document.querySelectorAll('.item')].find((li) => li.textContent === ${JSON.stringify(id)})`;
			// Within a list: it glides in it, lifted out of nothing.
			await tab.click(".within");
			await tab.wait("window.glides.length >= 2");
			assert.deepEqual((await tab.eval("window.glides")).sort(), ["a1", "a3"], "the ends glide within list a, the middle stays");
			assert.equal(await tab.eval("document.querySelectorAll('[data-rocx-lifted]').length"), 0);
			await tab.wait(`${item("a3")}.getAnimations().length === 0`, 3000);
			// Across: it glides above the page, fixed where it lands, a stand-in in its place; then it is
			// put back, as it was.
			await tab.eval("window.glides = []");
			await tab.click(".across");
			await tab.wait("window.glides.includes('a1 lifted')");
			const during = await tab.eval(`(() => {
			const li = ${item("a1")};
			const holder = document.querySelector('[data-rocx-lifted]');
			return { position: getComputedStyle(li).position, holder: holder?.nextElementSibling === li, height: holder?.offsetHeight, list: li.closest('ul').className };
		})()`);
			assert.deepEqual(during, { position: "fixed", holder: true, height: 30, list: "list b" }, "lifted out of both lists, its place kept");
			// Held where it starts, in list a, it is what is seen there: list b, its box now, doesn't cut it off.
			const seen = await tab.eval(`(() => {
			const li = ${item("a1")};
			const [glide] = li.getAnimations();
			glide.pause();
			glide.currentTime = 0;
			const box = li.getBoundingClientRect();
			const at = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2);
			const list = document.querySelector('.list.a').getBoundingClientRect();
			return { seen: at === li, inA: box.left >= list.left && box.right <= list.right };
		})()`);
			assert.deepEqual(seen, { seen: true, inA: true }, "seen at its old place, over list a");
			assert.ok(!(await tab.eval("window.glides")).some((glide) => glide !== "a1 lifted" && glide.endsWith("lifted")), "nothing else is lifted: what moves up in list a stays in it");
			// Moved again while it is there (held over list a): it glides on from there, lifted still, as
			// list b would cut it off; what moves within a list stays in it.
			await tab.eval("window.glides = []");
			await tab.click(".within");
			await tab.wait("window.glides.length >= 4");
			assert.deepEqual((await tab.eval("window.glides")).sort(), ["a1 lifted", "a2", "a3", "b1"]);
			assert.deepEqual(
				await tab.eval(`(() => {
				const li = ${item("a1")};
				const [glide] = li.getAnimations();
				glide.pause();
				glide.currentTime = 0;
				const box = li.getBoundingClientRect();
				const at = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2);
				const out = { holders: document.querySelectorAll('[data-rocx-lifted]').length, position: getComputedStyle(li).position, seen: at === li, row: [...li.parentElement.children].filter((each) => !each.hasAttribute('data-rocx-lifted')).indexOf(li) };
				glide.play();
				return out;
			})()`),
				{ holders: 1, position: "fixed", seen: true, row: 0 },
				"one stand-in, the old one put back first; seen where it was held; first in list b now",
			);
			await tab.wait(`${item("a1")}.getAnimations().length === 0 && !document.querySelector('[data-rocx-lifted]')`, 3000);
			assert.deepEqual(await tab.eval(`(() => { const li = ${item("a1")}; return { position: getComputedStyle(li).position, style: li.getAttribute("style") }; })()`), { position: "static", style: "height: 30px;" }, "put back, its own style as it was");
			// Into a narrower list (D-055), inside a box that makes fixed elements its own (a transform),
			// scrolled so the top of its place there is out of sight: it glides from its old size to its
			// new one, in the top layer (no box holds it or clips it), and slides under the list's edge.
			await tab.eval("window.glides = []; document.querySelector('.list.c').scrollTop = 15");
			await tab.click(".narrow");
			await tab.wait("window.glides.includes('a2 lifted')");
			const narrowed = await tab.eval(`(() => {
			const li = ${item("a2")};
			const [glide] = li.getAnimations();
			glide.pause();
			glide.currentTime = 0;
			const start = li.getBoundingClientRect();
			const a = document.querySelector('.list.a').getBoundingClientRect();
			const frames = glide.effect.getKeyframes();
			glide.currentTime = glide.effect.getTiming().duration;
			const end = li.getBoundingClientRect();
			const c = document.querySelector('.list.c').getBoundingClientRect();
			glide.play();
			return {
				layered: li.matches(':popover-open'),
				position: getComputedStyle(li).position,
				start: { width: Math.round(start.width), left: Math.round(start.left - a.left) },
				end: { width: Math.round(end.width), left: Math.round(end.left - c.left), top: Math.round(end.top - c.top) },
				scale: frames[0].scale,
				clips: [frames[0].clipPath, frames[1].clipPath],
			};
		})()`);
			assert.deepEqual(
				narrowed,
				{ layered: true, position: "fixed", start: { width: 120, left: 0 }, end: { width: 80, left: 0, top: -15 }, scale: "1.5 1", clips: ["inset(0px)", "inset(15px 0px 0px)"] },
				"from its width in list a to its width in list c, in the top layer, its top 15 px under list c's edge as it lands",
			);
			await tab.wait(`${item("a2")}.getAnimations().length === 0 && !document.querySelector('[data-rocx-lifted]')`, 3000);
			assert.deepEqual(
				await tab.eval(`(() => { const li = ${item("a2")}; return { popover: li.hasAttribute('popover'), position: getComputedStyle(li).position, style: li.getAttribute("style"), list: li.closest('ul').className }; })()`),
				{ popover: false, position: "static", style: "height: 30px;", list: "list c" },
				"put back in list c, no longer a popover, its own style as it was",
			);
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	/** Drags.rocx (D-055), rendered as the server would and hydrated, in a page of `browser`'s. */
	async function openDrags(browser) {
		const wasm = readFileSync(join(out, "drags.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		const dir = mkdtempSync(join(tmpdir(), "rocx-drags-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "drags.wasm"), wasm);
		const page = `<!doctype html><html><head><meta name="viewport" content="width=device-width"></head><body style="margin: 0"><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/drags.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		const tab = await browser.page();
		await tab.goto(`${site.url}/`);
		await tab.wait("window.hydrated === true", 3000);
		return {
			tab,
			log: () => tab.eval("document.querySelector('.log').textContent"),
			clear: () => tab.eval("document.querySelector('.log').textContent"),
			async close() {
				await site.close();
				rmSync(dir, { recursive: true, force: true });
			},
		};
	}

	/** What both engines check of a drag by touch (D-055): held, it starts, carries its drag:data, shows
	 * its drag:image under the finger in the top layer, comes to and leaves what it crosses, drops on the
	 * list under the finger, and ends; the card selects no text and calls no callout while it drags, and
	 * is as it was after; a swipe starts none; a list near the end of a box that scrolls is reached, the
	 * box scrolling under a finger held at its edge. */
	async function touchDrags(tab, log, engine) {
		const style = await tab.eval("document.getElementById('card').style.cssText");
		await tab.touchDrag("#card", ".zone.b", { lift: false });
		await tab.wait("document.querySelector('[data-rocx-drag-image]')");
		const during = await tab.eval(`(() => {
		const ghost = document.querySelector('[data-rocx-drag-image]');
		const box = ghost.getBoundingClientRect();
		const b = document.querySelector('.zone.b').getBoundingClientRect();
		const card = document.getElementById('card');
		return {
			text: ghost.textContent,
			layered: ghost.matches(':popover-open'),
			under: box.left <= b.left + b.width / 2 && box.right >= b.left + b.width / 2 && box.top <= b.top + b.height / 2 && box.bottom >= b.top + b.height / 2,
			ids: ghost.hasAttribute('id') || ghost.hasAttribute('hidden'),
			selects: getComputedStyle(card).userSelect,
			scrolled: scrollY,
		};
	})()`);
		assert.deepEqual(during, { text: "Ghost of card one", layered: true, under: true, ids: false, selects: "none", scrolled: 0 }, `${engine}: the app's image under the finger, above the page; the card selects nothing; the page doesn't scroll`);
		await tab.lift();
		await tab.wait("document.querySelector('.log').textContent.endsWith('end')");
		const said = (await log()).split(", ");
		assert.equal(said[0], "start", `${engine}: ${said}`);
		assert.deepEqual(said.slice(-4), ["enter b", "drop b Card one", "leave b", "end"], `${engine}: ${said}`);
		assert.ok(!said.includes("click"), `${engine}: no click after a drag`);
		assert.deepEqual(await tab.eval("({ ghost: document.querySelectorAll('[data-rocx-drag-image]').length, style: document.getElementById('card').style.cssText })"), { ghost: 0, style }, `${engine}: the image gone, the card's style as it was`);
		// Into the list that reads what a drop carries: drag:data's.
		await tab.touchDrag("#card", ".zone.data");
		await tab.wait("document.querySelector('.zone.data').textContent.includes('text/plain')");
		assert.equal((await tab.eval("document.querySelector('.zone.data').textContent")).trim(), "text/uri-list=https://example.com/cards/1 | text/plain=Card one", engine);
		// A swipe (no hold) starts no drag.
		const before = await log();
		await tab.touchDrag("#card", ".zone.a", { hold: 0 });
		await new Promise((resolve) => setTimeout(resolve, 400));
		assert.equal(await log(), before, `${engine}: a swipe starts no drag`);
		// Held at the bottom of the box that scrolls, it scrolls; dropped on the list at its end.
		const edge = await tab.eval("(() => { const box = document.querySelector('.scroller').getBoundingClientRect(); return { x: box.left + box.width / 2, y: box.bottom - 6 }; })()");
		await tab.touchDrag("#card", edge, { lift: false });
		await tab.wait("(() => { const box = document.querySelector('.scroller'); return box.scrollTop + box.clientHeight >= box.scrollHeight - 1; })()", 8000);
		await tab.lift();
		await tab.wait("document.querySelector('.log').textContent.endsWith('end')");
		assert.ok((await log()).includes("drop deep"), `${engine}: the list at the end of the box that scrolled`);
	}

	test("drags by touch (D-055): held, a drag of the runtime's own in the events D-029 handles, its drag:data on it and its drag:image under the finger; a swipe scrolls and a tap clicks, the first after a drag too; a box that scrolls scrolls under a finger at its edge; drag:data and drag:image on a mouse's drag too; files dropped (.files), read by their blob: URLs while the list is there; .point and .visible", async () => {
		const { tab, log, close } = await openDrags(browser);
		try {
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			await touchDrags(tab, log, engine);
			// The first tap after a drag does what a tap does: a box ticks (the engine waits for a click
			// the lifted finger makes, which neither engine makes, and lets the next press end the wait).
			await tab.eval("document.querySelector('.scroller').scrollTop = 0; const box = document.createElement('input'); box.type = 'checkbox'; box.id = 'after'; box.style.cssText = 'position: fixed; top: 8px; right: 8px; width: 32px; height: 32px; margin: 0'; document.body.append(box)");
			const box = await tab.center("#after");
			await tab.tap(box.x, box.y);
			await tab.wait("document.getElementById('after').checked", 3000);
			// A tap clicks.
			const at = await tab.center("#card");
			await tab.tap(at.x, at.y);
			await tab.wait("document.querySelector('.log').textContent.endsWith('click')");
			// A mouse drags as the browser does: drag:data is what it carries (for other pages), drag:image
			// what it shows, held where the card was taken (its middle: the image's middle).
			await tab.eval("window.imaged = []; DataTransfer.prototype.setDragImage = function (node, x, y) { window.imaged.push([node.textContent, x, y, node.isConnected, getComputedStyle(node).display]); }");
			const { items } = await tab.drag("#card", ".zone.data");
			assert.deepEqual(
				items.filter((item) => item.mimeType !== "application/x-rocx").map(({ mimeType, data }) => [mimeType, data]),
				[["text/uri-list", "https://example.com/cards/1"], ["text/plain", "Card one"]],
			);
			assert.deepEqual(await tab.eval("window.imaged"), [["Ghost of card one", 50, 10, true, "block"]], "the ghost, shown, held at its middle");
			assert.equal(await tab.eval("document.querySelectorAll('[data-rocx-drag-image]').length"), 0, "and gone after");
			// Files dropped: each listed, read by its blob: URL, which the runtime keeps for an action.
			const dropped = await tab.eval(`(async () => {
			const transfer = new DataTransfer();
			transfer.items.add(new File(["hello"], "a.txt", { type: "text/plain" }));
			transfer.items.add(new File([new Uint8Array([1, 2, 3])], "b.bin"));
			const zone = document.querySelector('.zone.files');
			for (const type of ["dragenter", "dragover", "drop"]) zone.dispatchEvent(new DragEvent(type, { bubbles: true, cancelable: true, dataTransfer: transfer }));
			await new Promise((resolve) => setTimeout(resolve, 50));
			const files = [...document.querySelectorAll('.file')];
			const url = files[0]?.dataset.url ?? "";
			return { files: files.map((each) => each.textContent), blob: url.startsWith("blob:"), text: await (await fetch(url)).text(), kept: window.runtime.fileOf(url)?.name, other: window.runtime.fileOf("blob:nothing") };
		})()`);
			assert.deepEqual(dropped, { files: ["a.txt text/plain 5", "b.bin  3"], blob: true, text: "hello", kept: "a.txt", other: null });
			// Where the pointer is over the area, as shares of it: once a frame, the latest.
			const area = await tab.eval("(() => { const box = document.querySelector('.area').getBoundingClientRect(); return { x: box.left, y: box.top }; })()");
			for (const [x, y] of [[10, 10], [30, 70], [50, 50]]) await tab.moveTo(area.x + x, area.y + y);
			await tab.wait("document.querySelector('.area').textContent.trim() === '0.25,0.5'");
			// Gone before the frame a move waits for: the move isn't told after the leave.
			const left = await tab.eval(`(async () => {
				const area = document.querySelector('.area');
				const box = area.getBoundingClientRect();
				area.dispatchEvent(new PointerEvent('pointermove', { clientX: box.left + 100, clientY: box.top + 20, bubbles: true }));
				area.dispatchEvent(new PointerEvent('pointerleave'));
				await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
				return area.textContent.trim();
			})()`);
			assert.equal(left, "0.25,0.5");
			// Whether the page shows.
			const visibility = (state) => tab.eval(`Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => '${state}' }); document.dispatchEvent(new Event('visibilitychange')); document.querySelector('.visible').textContent`);
			assert.equal(await visibility("hidden"), "hidden");
			assert.equal(await visibility("visible"), "shown");
			assert.deepEqual(tab.errors, []);
		} finally {
			await close();
		}
	});

	test("asks: Browser.ask! asks the page's function at once and reads its answer, in a body and in a handler; one the page hasn't, or that returns nothing, is unanswered, as everything is on the server; an answer of another type is a bad one", async () => {
		const wasm = readFileSync(join(out, "timers.wasm"));
		const server = await Engine.load(wasm, { over, asks: { double: ({ n }) => ({ n: n * 2 }) } });
		const { html } = server.renderToString({ path: "/" });
		assert.match(html, /<p class="first">unanswered<\/p>/, "the server's render has no page to ask");
		const dir = mkdtempSync(join(tmpdir(), "rocx-asks-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "timers.wasm"), wasm);
		// `double` is given to the engine; `wrong` is on window.rocxAsks, and answers a text.
		const page = `<!doctype html><html><body><div id="app"></div>
<script type="module">
import { Engine } from "/engine.js";
window.asked = [];
window.rocxAsks = { wrong: () => "not a record", nobody: () => undefined };
const asks = { double: (arg, { under }) => (window.asked.push([arg, under("/x")]), { n: arg.n * 2 }) };
window.runtime = await Engine.load(fetch("/timers.wasm"), { over: fetch("/engine.wasm"), asks, base: "/site/" });
window.runtime.mount(document.getElementById("app"));
window.mounted = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.mounted === true", 3000);
			assert.equal(await tab.eval(`document.querySelector(".first").textContent`), "answered 2", "asked in the component's body, answered at once");
			await tab.click(".ask");
			await tab.wait(`document.querySelector(".answered").textContent === "answered 42"`);
			assert.deepEqual(await tab.eval("window.asked"), [[{ n: 1 }, "/site/x"], [{ n: 21 }, "/site/x"]], "given the argument and `{ under }`, once per ask");
			await tab.click(".ask-nobody");
			await tab.wait(`document.querySelector(".answered").textContent === "unanswered"`);
			await tab.click(".ask-wrong");
			await tab.wait(`document.querySelector(".answered").textContent === "a bad answer"`);
			await tab.eval("window.rocxAsks.nobody = () => { throw new Error('broken'); }");
			await tab.click(".ask");
			await tab.click(".ask-nobody");
			await tab.wait(`document.querySelector(".answered").textContent === "unanswered"`);
			assert.ok(tab.console.some((entry) => entry.type === "error" && entry.text.includes("nobody threw, so Browser.ask! is unanswered")), JSON.stringify(tab.console));
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("timers: the server starts none; in the browser they run as handlers, stop with their clear!, and go with what started them; a handler reads the clock and chance (D-249)", async () => {
		const wasm = readFileSync(join(out, "timers.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		assert.match(html, /<p class="ticker">ticking<\/p>/);
		assert.match(html, /<p class="settled"><!--x-->0<!--\/x--><\/p>/, "on_settled! never runs on the server");
		assert.equal(server.timers.size, 0, "rendering as the server would, no timer is started");
		const before = server.live();
		for (let i = 0; i < 20; i++) server.renderToString({ path: "/" });
		assert.equal(server.live(), before, "the timers' handlers, let go of while rendering");
		const dir = mkdtempSync(join(tmpdir(), "rocx-timers-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "timers.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
// The body's question (Browser.ask!) left unanswered, as the server's render left it: the page is
// what the server sent, and no console error says nothing answers it.
window.runtime = await Engine.load(fetch("/timers.wasm"), { over: fetch("/engine.wasm"), asks: { double: () => undefined } });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			// on_settled! ran once the timers were on the page, in the browser only, and once.
			await tab.wait("document.querySelector('.settled').textContent === '1'");
			const number = async (selector) => Number(await tab.eval(`document.querySelector(${JSON.stringify(selector)}).textContent`));
			const timers = () => tab.eval("window.runtime.timers.size");
			const kept = () => tab.eval("window.runtime.kept.size");

			// A component's interval runs once it is hydrated, and stops when the if hides it.
			await tab.wait("Number(document.querySelector('.ticks').textContent) >= 3");
			assert.equal(await timers(), 1);
			await tab.click(".toggle");
			await tab.wait("document.querySelector('.ticker') === null");
			assert.equal(await timers(), 0, "the ticker's interval, gone with it");
			const ticks = await number(".ticks");
			await sleep(100);
			assert.equal(await number(".ticks"), ticks, "no tick once the ticker is gone");
			const idle = await kept();

			// A handler's interval, stopped by its clear!.
			await tab.click(".start");
			await tab.wait("Number(document.querySelector('.counted').textContent) >= 3");
			assert.equal(await timers(), 1);
			await tab.click(".stop");
			await tab.wait("window.runtime.timers.size === 0");
			const counted = await number(".counted");
			await sleep(100);
			assert.equal(await number(".counted"), counted, "no tick once it is cleared");
			assert.equal(await kept(), idle, "its handler, let go of");

			// A timeout runs once, and its handler is let go of; one called off never runs.
			await tab.click(".ring");
			assert.equal(await timers(), 1);
			await tab.wait("document.querySelector('.rang').textContent === '1'");
			assert.equal(await timers(), 0);
			assert.equal(await kept(), idle, "a timeout's handler, let go of once it has run");
			// Both from the page, the second once the first is handled: two of the driver's clicks can take
			// longer than the 60 ms it rings after.
			await tab.eval(`(async () => { document.querySelector(".ring").click(); await new Promise((done) => setTimeout(done)); document.querySelector(".call-off").click(); })()`);
			assert.equal(await timers(), 0, "called off");
			await sleep(150);
			assert.equal(await number(".rang"), 1, "called off: it never rang");
			assert.equal(await kept(), idle);

			// An interval that clears itself, from its own handler.
			await tab.click(".three");
			await tab.wait("document.querySelector('.thrice').textContent === '3'");
			await sleep(100);
			assert.equal(await number(".thrice"), 3, "it stopped itself on its third tick");
			assert.equal(await timers(), 0);
			assert.equal(await kept(), idle);

			// An interval while something holds (started in an effect's apply): none until it does, one ticking
			// while it does, none again once it doesn't, and one again when it does again.
			await tab.click(".poll");
			await tab.wait("Number(document.querySelector('.polled').textContent) >= 3");
			assert.equal(await timers(), 1);
			await tab.click(".poll");
			await tab.wait("window.runtime.timers.size === 0");
			const polled = await number(".polled");
			await sleep(100);
			assert.equal(await number(".polled"), polled, "no tick once it doesn't hold");
			await tab.click(".poll");
			await tab.wait(`Number(document.querySelector('.polled').textContent) > ${polled}`);
			assert.equal(await timers(), 1, "one interval again, not two");
			await tab.click(".poll");
			await tab.wait("window.runtime.timers.size === 0");
			assert.equal(await kept(), idle, "its intervals' handlers, let go of");

			// Showing and hiding the ticker again and again leaves nothing behind.
			const live = await tab.eval("window.runtime.live()");
			for (let i = 0; i < 5; i++) {
				await tab.click(".toggle");
				await tab.wait("document.querySelector('.ticker') !== null");
				await sleep(30);
				await tab.click(".toggle");
				await tab.wait("document.querySelector('.ticker') === null");
			}
			assert.equal(await timers(), 0);
			assert.equal(await tab.eval("window.runtime.live()"), live, "every ticker's interval and signals, let go of");
			assert.equal(await number(".settled"), 1, "on_settled! ran once, whatever happened after");

			// The clock, read in a handler: the browser's, in milliseconds and in nanoseconds.
			assert.equal(await number(".stamp"), 0, "nothing read while rendering");
			const before = await tab.eval("Date.now()");
			await tab.click(".clock");
			await tab.wait("document.querySelector('.stamp').textContent !== '0'");
			const stamp = await number(".stamp");
			const after = await tab.eval("Date.now()");
			assert.ok(stamp >= before && stamp <= after, `Time.now_millis! is Date.now(): ${before} <= ${stamp} <= ${after}`);
			const nanos = BigInt(await tab.eval("document.querySelector('.nanos').textContent"));
			assert.ok(nanos > 0n && (nanos / 1000000n - BigInt(stamp)) ** 2n < 1000n ** 2n, `Time.now_nanos! is in nanoseconds, by the same clock: ${nanos}`);
			// Chance, read in the same handler: twelve bytes (a word and a half), another twelve each time.
			const chance = async () => (await tab.eval("document.querySelector('.chance').textContent")).split(",").map(Number);
			const first = await chance();
			assert.equal(first.length, 12, `Random.bytes!(12): ${first}`);
			assert.ok(first.every((byte) => Number.isInteger(byte) && byte >= 0 && byte < 256), `each a byte: ${first}`);
			await tab.click(".clock");
			await tab.wait(`document.querySelector('.chance').textContent !== ${JSON.stringify(first.join(","))}`);
			assert.equal((await chance()).length, 12);
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});


	test("frames (D-183): on_frame! runs a handler every animation frame for as long as its component lives, named by its first element; frames started in an effect while a signal says so; a handler can't start them; the server runs none", async () => {
		const wasm = readFileSync(join(out, "frames.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		assert.match(html, /<p class="spinner">spinning<\/p>/);
		assert.match(html, /<p class="spun"><!--x-->0<!--\/x--><\/p>/, "no frame while the server renders");
		const before = server.live();
		for (let i = 0; i < 20; i++) server.renderToString({ path: "/" });
		assert.equal(server.live(), before, "the frames' handlers, let go of while rendering");
		const dir = mkdtempSync(join(tmpdir(), "rocx-frames-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "frames.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/frames.wasm"), { over: fetch("/engine.wasm") });
window.named = [];
window.runtime.observer = { frame: ({ node }) => window.named.push(node?.className ?? null) };
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			const number = async (selector) => Number(await tab.eval(`document.querySelector(${JSON.stringify(selector)}).textContent`));
			const named = async () => {
				const all = await tab.eval("window.named");
				await tab.eval("window.named = []");
				return all;
			};

			// The spinner's frames run once it is hydrated, each given the time since the last (at
			// most 100 ms), and each named by the spinner's first element.
			await tab.wait("Number(document.querySelector('.spun').textContent) >= 5");
			const last = await number(".last");
			assert.ok(last > 0 && last <= 100, `a frame's milliseconds: ${last}`);
			const spinning = [...new Set(await named())];
			assert.deepEqual(spinning, ["spinner"], "named by the component's first element");
			assert.equal(await tab.eval("window.runtime.frameWanted"), true);

			// Hidden, the spinner goes and its frames with it: none asked for, none run.
			await tab.click(".toggle");
			await tab.wait("document.querySelector('.spinner') === null");
			await tab.wait("window.runtime.frameWanted === false");
			const spun = await number(".spun");
			await named();
			await sleep(150);
			assert.equal(await number(".spun"), spun, "no frame once the spinner is gone");
			assert.deepEqual(await named(), [], "no frame told");
			const idle = await tab.eval("window.runtime.kept.size");

			// Frames in an effect's apply: no frame until its signal says so, then frames, each run from 16.7 ms.
			assert.equal(await number(".ran"), 0);
			await tab.click(".run");
			await tab.wait("Number(document.querySelector('.ran').textContent) >= 5");
			assert.equal(await tab.eval("document.querySelector('.first').textContent").then(Number).then((ms) => Math.round(ms * 10) / 10), 16.7, "a run's first frame: 16.7 ms");
			assert.deepEqual([...new Set(await named())], ["frames"], "named by its own component's first element");
			await tab.click(".run");
			await tab.wait("window.runtime.frameWanted === false");
			const ran = await number(".ran");
			await sleep(150);
			assert.equal(await number(".ran"), ran, "its signal false: no frame");
			assert.equal(await tab.eval("window.runtime.kept.size"), idle, "its handler, let go of");

			// Started and stopped again and again, it leaves nothing behind; neither does the spinner.
			const live = await tab.eval("window.runtime.live()");
			for (let i = 0; i < 4; i++) {
				await tab.click(".run");
				await tab.click(".toggle");
				await sleep(40);
				await tab.click(".run");
				await tab.click(".toggle");
				await tab.wait("window.runtime.frameWanted === false");
			}
			assert.equal(await tab.eval("window.runtime.live()"), live, "every handler, let go of");

			// In an event handler, on_frame! fails: nothing would stop it.
			await tab.click(".in-handler");
			await tab.wait("window.runtime.frameWanted === false");
			assert.ok(
				tab.console.some(({ type, text }) => type === "error" && /on_frame! is called in a component's body, a computation or an effect/.test(text)),
				`said why: ${JSON.stringify(tab.console)}`,
			);
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("transitions: rows and parts play theirs as they come and go, stay until they have, and nothing plays on load", async () => {
		const wasm = readFileSync(join(out, "fades.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		assert.match(html, /<li><!--x-->a<!--\/x--><\/li>/);
		assert.match(html, /<div class="panel">/);
		assert.doesNotMatch(html, /transition|inert/, "the server writes nothing for them");
		const dir = mkdtempSync(join(tmpdir(), "rocx-fades-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "fades.wasm"), wasm);
		// Its transitions noted as they start (a quick one is over before the test's next look), and
		// held while the test looks at the page between their ends (HOLD_ANIMATIONS).
		const page = `<!doctype html><html><body><div id="app">${html}</div>
<script type="module">
import { Engine } from "/engine.js";
${HOLD_ANIMATIONS}
window.runtime = await Engine.load(fetch("/fades.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch");
			const texts = (selector) => tab.eval(`[...document.querySelectorAll(${JSON.stringify(selector)})].map((node) => node.textContent)`);
			const playing = (selector) => tab.eval(`[...document.querySelectorAll(${JSON.stringify(selector)})].map((node) => node.getAnimations().length)`);
			const { hold, letGo } = transitionsOf(tab);
			assert.equal(await tab.eval("document.getAnimations().length"), 0, "nothing plays as the page wakes up");

			// A row that comes plays its transition in; the list without any has its row at once.
			await hold();
			await tab.click(".add");
			assert.deepEqual(await texts(".faded li"), ["a", "b", "c", "n0"]);
			assert.deepEqual(await playing(".faded li"), [0, 0, 0, 1], "the new row fades in");
			assert.deepEqual(await playing(".plain li, .inner li"), [0, 0, 0, 0, 0, 0, 0, 0], "a row with no transition in plays none");

			// A row that goes stays, inert, until its transition is over; the plain one goes at once.
			await tab.click(".drop");
			assert.deepEqual(await texts(".plain li"), ["b", "c", "n0"]);
			assert.deepEqual(await texts(".faded li"), ["a", "b", "c", "n0"]);
			assert.deepEqual(await texts(".faded li[inert]"), ["a"]);
			assert.equal(await tab.eval("document.querySelector('.faded li[inert]').getAttribute('aria-hidden')"), "true");
			assert.deepEqual(await playing(".faded li[inert]"), [1]);
			// Meanwhile the list goes on: a row dropped and one added go where they go, around it.
			await tab.click(".drop");
			await tab.click(".add");
			assert.deepEqual(await texts(".faded li:not([inert])"), ["c", "n0", "n1"]);
			assert.deepEqual(await texts(".faded li"), ["a", "b", "c", "n0", "n1"], "the rows going stay where they were");
			await letGo();
			await tab.wait("document.querySelectorAll('.faded li').length === 3", 2000);
			assert.deepEqual(await texts(".faded li"), ["c", "n0", "n1"]);
			assert.deepEqual(await texts(".plain li"), ["c", "n0", "n1"]);

			// A part that goes stays until its transition is over, what is in it with it (its list's
			// rows don't play theirs: only the part's own play), while the fallback comes in.
			await tab.wait("document.querySelectorAll('.inner li').length === 3", 4000);
			await hold();
			await tab.click(".toggle");
			assert.equal(await tab.eval("document.querySelector('.panel').hasAttribute('inert')"), true);
			assert.deepEqual(await texts(".panel .inner li"), ["c", "n0", "n1"], "its rows stay with it");
			assert.deepEqual(await playing(".panel, .panel li"), [1, 0, 0, 0], "only the part's own transition plays");
			assert.deepEqual(await texts(".closed"), ["Closed"]);
			assert.deepEqual(await playing(".closed"), [1], "the fallback comes in");
			await letGo();
			await tab.wait("document.querySelector('.panel') === null", 1000);

			// It comes back, playing its transition in; the fallback, with none out, goes at once.
			await hold();
			await tab.click(".toggle");
			assert.equal(await tab.eval("document.querySelector('.closed')"), null);
			assert.deepEqual(await playing(".panel"), [1]);
			assert.deepEqual(await texts(".panel .inner li"), ["c", "n0", "n1"]);
			await letGo();

			// A computed transition: the one it says as the part goes is the one played.
			await tab.click(".quick");
			await tab.eval("window.played = []");
			await tab.click(".toggle");
			assert.deepEqual(await tab.eval("(({ duration, direction }) => ({ duration, direction }))(window.played.filter(({ on }) => on === 'panel').at(-1).timing)"), { duration: 30, direction: "reverse" });
			await tab.wait("document.querySelector('.panel') === null", 1000);
			await tab.click(".toggle");
			await tab.wait("document.querySelector('.panel') !== null");

			// With less motion asked for, none plays: what goes, goes at once.
			await tab.wait("document.getAnimations().length === 0", 2000);
			await tab.emulateMedia({ reducedMotion: "reduce" });
			await tab.click(".add");
			assert.equal(await tab.eval("document.getAnimations().length"), 0);
			await tab.click(".drop");
			assert.deepEqual(await texts(".faded li"), ["n0", "n1", "n2"]);
			assert.deepEqual(await texts(".inner li"), ["n0", "n1", "n2"]);
			await tab.emulateMedia({ reducedMotion: null });

			// Coming and going again and again leaves nothing behind.
			await tab.wait("window.runtime.leaving.size === 0", 4000);
			const live = await tab.eval("window.runtime.live()");
			for (let i = 0; i < 3; i++) {
				await tab.click(".add");
				await tab.click(".drop");
				await tab.click(".toggle");
				await tab.wait("document.querySelector('.panel') === null", 1000);
				await tab.click(".toggle");
				await tab.wait("document.querySelector('.panel') !== null");
			}
			await tab.wait("document.querySelectorAll('[inert]').length === 0", 4000);
			// A row that went inside a part that went is let go of when its own transition would be over.
			await tab.wait("window.runtime.leaving.size === 0", 5000);
			assert.equal(await tab.eval("window.runtime.live()"), live, "the rows and parts that went, let go of");
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("effects: a handler calls the page's own function once it is done, the page patched, given `{ under }` too; one the page hasn't is told, and one named as a plugin's says which plugin's script would have it", async () => {
		const wasm = readFileSync(join(out, "timers.wasm"));
		const dir = mkdtempSync(join(tmpdir(), "rocx-effects-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "timers.wasm"), wasm);
		// Each call notes what it was given, and what the page showed then.
		const page = `<!doctype html><html><body><div id="app"></div>
<script type="module">
import { Engine } from "/engine.js";
window.noted = [];
const effects = { noted: (arg) => window.noted.push([arg, document.querySelector(".notes").textContent]), resolve: (arg, { under }) => (window.resolved = under(arg.url)) };
window.runtime = await Engine.load(fetch("/timers.wasm"), { over: fetch("/engine.wasm"), effects, base: "/site/" });
window.runtime.mount(document.getElementById("app"));
window.mounted = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.mounted === true", 3000);
			await tab.click(".note");
			await tab.click(".note");
			await tab.wait("window.noted.length === 2");
			assert.deepEqual(await tab.eval("window.noted"), [[{ count: 1 }, "1"], [{ count: 2 }, "2"]], "given the argument, after the patch");
			await tab.click(".nowhere");
			await sleep(50);
			assert.ok(tab.console.some((entry) => entry.type === "error" && entry.text.includes("no effect is called nowhere")), "one the page hasn't, told on the console");
			// One the runtime wasn't given is looked for on window.rocxEffects.
			await tab.eval("window.rocxEffects = { nowhere: (arg) => (window.found = arg.why) }");
			await tab.click(".nowhere");
			await tab.wait("window.found === 'nothing has it'");
			// Every effect is given `{ under }` after its argument: a URL under the site's base.
			await tab.click(".resolve");
			await tab.wait("window.resolved !== undefined");
			assert.equal(await tab.eval("window.resolved"), "/site/beep.wav", "under the base the runtime was given");
			// One named as a plugin's (`<plugin>.<effect>`) that no script registered: which plugin's would.
			await tab.click(".unplugged");
			await sleep(50);
			assert.ok(tab.console.some((entry) => entry.type === "error" && entry.text.includes("no effect is called audio.play: the audio plugin's script registers it: is the audio plugin in the app's plugins?")), JSON.stringify(tab.console));
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	// ---- The echo: rendered on the server, hydrated in the browser ----

	test("echo: rendered as the server would, from the GET it answered, and hydrated without asking again; typing asks the server", async () => {
		const server = await Engine.load(readFileSync(join(out, "echo-server.wasm")), { over });
		const calls = [];
		const answerCall = async (method, path) => {
			const read = readOf(path);
			if (!read) return null;
			calls.push(read.name);
			await sleep(40);
			return readAnswer(read.name, read.arg);
		};
		assert.match(
			server.renderToString({ path: "/" }).html,
			/<!--errored:failed--><output class="echo-answer failed">599: GET \/api\/echo\/the%20page%2C%20rendered%20on%20the%20server wasn&#39;t answered as the server rendered the page /,
			"rendering as a server, a GET is answered only from the answers it is given: the runtime answers none itself",
		);
		const page = (mismatch = false) => {
			const { html, answers } = server.renderToString({ path: "/", answers: RENDERED });
			assert.deepEqual(answers, [RENDERED[2]], "recorded as the page has it");
			const markup = mismatch ? html.replace("<form", "<div></div><form") : html;
			return `<!doctype html><html><body><div id="app">${markup}${Engine.answersScript(answers)}</div>
<script>window.output = document.querySelector("output"); window.input = document.querySelector("input");</script>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/echo.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		};
		const dir = mkdtempSync(join(tmpdir(), "rocx-echo-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		cpSync(join(out, "echo.wasm"), join(dir, "echo.wasm"));
		const site = await serve(dir, (path) => (path === "/" ? page() : path === "/mismatch" ? page(true) : null), answerCall);
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.equal(await tab.eval("document.querySelector('output').textContent"), "Echo: the page, rendered on the server");
			assert.deepEqual(calls, [], "the answer came with the page: no request");
			assert.equal(await tab.eval("window.output === document.querySelector('output') && window.input === document.querySelector('input')"), true, "hydrated: the server's nodes, kept");
			assert.equal(await tab.eval("document.querySelector('script.rocx-answers')"), null, "the answers are read, and gone");
			await tab.eval("document.querySelector('input').select()");
			await tab.type("input", "hello & <b>you</b>");
			await tab.wait("document.querySelector('output').textContent === 'Echo: hello & <b>you</b>'", 3000);
			assert.ok(calls.length >= 1 && calls.every((name) => name === "echo"), "typing asks the server");
			assert.equal(await tab.eval("window.output === document.querySelector('output')"), true, "the answer patched the server's node");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			// A page that isn't what the app renders: rendered again, and said so.
			const other = await browser.page();
			await other.goto(`${site.url}/mismatch`);
			await other.wait("window.hydrated === true", 3000);
			assert.equal(await other.eval("document.querySelector('output').textContent"), "Echo: the page, rendered on the server");
			assert.match(other.console.map((entry) => entry.text).join("\n"), /isn't what the app renders/);
			assert.equal(await other.eval("window.output === document.querySelector('output')"), false, "where it isn't: the range's own children");
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	const textOf = (page, selector) => page.eval(`document.querySelector(${JSON.stringify(selector)})?.textContent ?? null`);

	// ---- Endpoint reads (D-023): a page's data from a GET endpoint, carried in the page ----

	/** What the server answered GET /api/reads?weeks=1 with as it rendered the reads page: noted under
	 * the URL, as the server platform notes an endpoint's GET (`[name, input, answer]`). */
	const READS_PAGE = [["GET /api/reads?weeks=1", "", JSON.stringify({ status: 200, body: JSON.stringify({ count: 1, weeks: "1" }) })]];

	test("endpoint reads: rendered as the server would, from the GET it answered; hydrated strictly without asking again; its events make it read the endpoint's URL again", async () => {
		const server = await Engine.load(readFileSync(join(out, "reads-server.wasm")), { over });
		assert.match(
			server.renderToString({ path: "/reads?weeks=1" }).html,
			/<p class="problem">599: GET \/api\/reads\?weeks=1 wasn&#39;t answered as the server rendered the page<\/p>/,
			"rendering as a server, a GET is answered only from the answers it is given",
		);
		const { html, answers } = server.renderToString({ path: "/reads?weeks=1", answers: READS_PAGE });
		assert.match(html, /<p class="data">count <!--x-->1<!--\/x-->, weeks <!--x-->1<!--\/x--><\/p>/, "the page's query in the GET");
		assert.deepEqual(answers, READS_PAGE, "noted once, as the page has it");
		let count = 1;
		const asked = [];
		const api = async (method, path, body, url, request) => {
			if (path === "/api/reads") {
				asked.push(`${method} ${url} ${request.headers.accept}`);
				await sleep(20);
				return json({ count, weeks: new URL(url, "http://x").searchParams.get("weeks") ?? "" });
			}
			if (path === "/api/changes") {
				asked.push(`${method} ${url}`);
				return {
					status: 200,
					headers: { "content-type": "text/event-stream" },
					stream: (response) => {
						count = 2;
						response.write('data: "changed"\n\n');
						setTimeout(() => response.end(), 50);
					},
				};
			}
			return null;
		};
		const page = (carried) => `<!doctype html><html><body><div id="app">${html}${Engine.answersScript(carried)}</div>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/reads.wasm"), { over: fetch("/engine.wasm") });
try {
	window.runtime.hydrate(document.getElementById("app"), { strict: true });
} catch (error) {
	window.problem = error.message;
}
window.hydrated = true;
</script></body></html>`;
		const dir = mkdtempSync(join(tmpdir(), "rocx-reads-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		cpSync(join(out, "reads.wasm"), join(dir, "reads.wasm"));
		const site = await serve(dir, (path) => (path === "/reads" ? page(READS_PAGE) : path === "/uncarried" ? page([]) : null), api);
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/reads?weeks=1`);
			await tab.wait("window.hydrated === true", 3000);
			assert.equal(await tab.eval("window.problem ?? null"), null, "strictly: nothing asked again");
			assert.equal(await textOf(tab, ".data"), "count 1, weeks 1");
			assert.deepEqual(asked, [], "the answer came with the page: no request");
			// Its events say it changed: refresh! reads the endpoint's own URL, for JSON.
			await tab.click("button");
			await tab.wait("document.querySelector('.data').textContent === 'count 2, weeks 1'", 3000);
			assert.deepEqual(asked, ["GET /api/changes", "GET /api/reads?weeks=1 application/json"]);
			assert.deepEqual(tab.errors, []);
			// A page that didn't carry the GET: hydrating asks again, and strict hydration says so.
			const other = await browser.page();
			await other.goto(`${site.url}/uncarried?weeks=1`);
			await other.wait("window.hydrated === true", 3000);
			assert.equal(await other.eval("window.problem ?? null"), "rocx: hydrating, the page asked the server again for GET /api/reads?weeks=1: the server didn't note it as it rendered the page");
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	// ---- is_pending!: Solid 2.0's isPending, a read revalidating with its old value shown ----

	/** A slow endpoint for the pending page: `GET /api/slow?page=N` answers `{ page, version }` after
	 * `delay` ms, `version` counting the answers; `fail` fails the next ones (500). Its <Upstream>'s,
	 * `GET /api/flaky`, answers `{ n }`, `n` counting its answers, and fails the next `flaky.fail`. */
	function slowApi() {
		const slow = { delay: 300, fail: 0, version: 0, asked: [], flaky: { fail: 0, n: 0, asked: 0 } };
		slow.api = async (method, path, body, url) => {
			if (path === "/api/flaky") {
				slow.flaky.asked++;
				await sleep(slow.delay);
				if (slow.flaky.fail > 0) {
					slow.flaky.fail--;
					return { status: 500, body: "the upstream is down" };
				}
				return json({ n: ++slow.flaky.n });
			}
			if (path !== "/api/slow") return null;
			slow.asked.push(`${method} ${url}`);
			await sleep(slow.delay);
			if (slow.fail > 0) {
				slow.fail--;
				return { status: 500, body: "the database is down" };
			}
			return json({ page: Number(new URL(url, "http://x").searchParams.get("page")), version: ++slow.version });
		};
		return slow;
	}

	/** The pending page's script: the runtime, its `pending` function noting each answer the effect's
	 * compute got (`window.seen`), mounted or hydrated (strictly). */
	const pendingScript = (how) => `<script type="module">
import { Engine } from "/engine.js";
window.seen = [];
window.runtime = await Engine.load(fetch("/pending.wasm"), { over: fetch("/engine.wasm"), effects: { pending: (answer) => window.seen.push(answer) } });
try {
	${how === "hydrate" ? 'window.runtime.hydrate(document.getElementById("app"), { strict: true });' : 'window.runtime.mount(document.getElementById("app"));'}
} catch (error) {
	window.problem = error.message;
}
window.started = true;
</script>`;

	/** Clicks a button and reads the page on the next microtask: after the flush the click started. */
	const clickThenRead = (selector, read) =>
		`(() => { document.querySelector(${JSON.stringify(selector)}).click(); return new Promise((resolve) => queueMicrotask(() => resolve(${read}))); })()`;

	test("is_pending!: false on the first load (<Loading> shows); a refresh or a new page keeps the old answer, pending from that flush until the new one; a memo that reads it is pending too; a failed read is not, and <Errored> shows; its reader runs only when the answer changes", async () => {
		const slow = slowApi();
		const dir = mkdtempSync(join(tmpdir(), "rocx-pending-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		cpSync(join(out, "pending.wasm"), join(dir, "pending.wasm"));
		writeFileSync(join(dir, "index.html"), `<!doctype html><html><body><div id="app"></div>${pendingScript("mount")}</body></html>`);
		const site = await serve(dir, () => null, slow.api);
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.started === true", 3000);
			const state = () =>
				tab.eval(`(() => {
				const q = (selector) => document.querySelector(selector);
				return { outside: q(".outside")?.textContent ?? null, loading: q(".loading")?.textContent ?? null, item: q(".item")?.textContent.trim() ?? null, stale: q(".item")?.classList.contains("stale") ?? null, label: q(".label")?.textContent ?? null, derived: q(".derived")?.textContent ?? null, problem: q(".problem")?.textContent.trim() ?? null };
			})()`);
			// 1. The first load: <Loading>'s fallback, and nothing pending (there is no value yet).
			assert.deepEqual(await state(), { outside: "settled", loading: "Loading…", item: null, stale: null, label: null, derived: null, problem: null });
			await tab.wait("document.querySelector('.item') !== null", 3000);
			assert.deepEqual(await state(), { outside: "settled", loading: null, item: "page 1, version 1", stale: false, label: "page 1, version 1", derived: "derived settled", problem: null });
			assert.deepEqual(await tab.eval("window.seen"), [false], "its value coming in changes no answer: the effect didn't run again");
			// 2. refresh!: pending from the flush the click started, the old answer still shown, and a
			// memo that reads it (4.) pending too.
			assert.equal(await tab.eval(clickThenRead(".refresh", "document.querySelector('.outside').textContent")), "pending", "in the click's flush");
			assert.deepEqual(await state(), { outside: "pending", loading: null, item: "page 1, version 1", stale: true, label: "page 1, version 1", derived: "derived pending", problem: null });
			await tab.wait("document.querySelector('.item').textContent.includes('version 2')", 3000);
			assert.deepEqual(await state(), { outside: "settled", loading: null, item: "page 1, version 2", stale: false, label: "page 1, version 2", derived: "derived settled", problem: null });
			assert.deepEqual(await tab.eval("window.seen"), [false, true, false]);
			// 3. A signal the read's URL depends on: the same, the old page shown until the new one is in.
			assert.equal(await tab.eval(clickThenRead(".next", "document.querySelector('.outside').textContent")), "pending");
			assert.deepEqual(await state(), { outside: "pending", loading: null, item: "page 1, version 2", stale: true, label: "page 1, version 2", derived: "derived pending", problem: null });
			await tab.wait("document.querySelector('.item').textContent.includes('page 2')", 3000);
			assert.deepEqual(await state(), { outside: "settled", loading: null, item: "page 2, version 3", stale: false, label: "page 2, version 3", derived: "derived settled", problem: null });
			// 6. The effect's compute ran once a change of answer, and only then.
			assert.deepEqual(await tab.eval("window.seen"), [false, true, false, true, false]);
			assert.deepEqual(slow.asked, ["GET /api/slow?page=1", "GET /api/slow?page=1", "GET /api/slow?page=2"]);
			// Refreshing again and again: the probes its readers keep go with the runs that made them.
			const kept = await tab.eval("window.runtime.kept.size");
			for (let i = 0; i < 3; i++) {
				await tab.click(".refresh");
				await tab.wait(`document.querySelector('.item').textContent.includes('version ${4 + i}')`, 3000);
				await tab.wait("document.querySelector('.outside').textContent === 'settled'", 3000);
			}
			assert.equal(await tab.eval("window.runtime.kept.size"), kept, "no probe kept beyond its run");
			// 5. A refresh that fails: pending until it does, then not, and <Errored> shows; trying again,
			// the old answer shows, pending, until the new one is in.
			slow.fail = 1;
			await tab.click(".refresh");
			await tab.wait("document.querySelector('.outside').textContent === 'pending'", 3000);
			await tab.wait("document.querySelector('.problem') !== null", 3000);
			assert.deepEqual(await state(), { outside: "settled", loading: null, item: null, stale: null, label: null, derived: null, problem: "GET /api/slow?page=2: 500: the database is down Again" });
			await tab.click(".again");
			await tab.wait("document.querySelector('.item') !== null", 3000);
			assert.deepEqual(await state(), { outside: "pending", loading: null, item: "page 2, version 6", stale: true, label: "page 2, version 6", derived: "derived pending", problem: null });
			await tab.wait("document.querySelector('.outside').textContent === 'settled'", 3000);
			assert.deepEqual(await state(), { outside: "settled", loading: null, item: "page 2, version 7", stale: false, label: "page 2, version 7", derived: "derived settled", problem: null });
			assert.deepEqual(await tab.eval("window.seen"), [false, ...Array(7).fill([true, false]).flat()], "a change of answer a run: two for each of the seven reads again");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("a run that waits lets go of what it made: refreshes, new pages and memos made again and again, each run aborted until its read is in (its query a list grown first, moved by Roc's realloc), leave no allocation behind", async () => {
		const slow = slowApi();
		slow.delay = 20;
		const dir = mkdtempSync(join(tmpdir(), "rocx-aborts-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		cpSync(join(out, "pending.wasm"), join(dir, "pending.wasm"));
		writeFileSync(join(dir, "index.html"), `<!doctype html><html><body><div id="app"></div>${pendingScript("mount")}</body></html>`);
		const site = await serve(dir, () => null, slow.api);
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.started === true", 3000);
			await tab.wait("document.querySelector('.item') !== null", 3000);
			const live = () => tab.eval("window.runtime.live()");
			const aborts = () => tab.eval("window.runtime.stats.aborts");
			const before = await live();
			const aborted = await aborts();
			// The memo's run builds the read's URL, and aborts at the read: 30 times.
			for (let i = 0; i < 30; i++) {
				const version = slow.version;
				await tab.click(i % 3 === 0 ? ".next" : ".refresh");
				await tab.wait(`document.querySelector('.item').textContent.includes('version ${version + 1}')`, 3000);
				await tab.wait("document.querySelector('.outside').textContent === 'settled'", 3000);
			}
			// Made again each time it shows, its memos wait for their first values: the read's, and the
			// memo that reads that one's (`js_memo_get` aborts it), and its hole's.
			for (let i = 0; i < 10; i++) {
				await tab.click(".upstream-toggle");
				await tab.wait("document.querySelector('.doubled') !== null", 3000);
				await tab.click(".upstream-toggle");
				await tab.wait("document.querySelector('.upstream') === null", 3000);
			}
			assert.ok((await aborts()) - aborted >= 60, `runs aborted: ${(await aborts()) - aborted}`);
			assert.equal(await live(), before, "what the aborted runs had made, let go of");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("Errored's retry reads again what failed upstream: a memo shown only through another fails with the read it reads, and trying again reads that too, then shows the memo", async () => {
		const slow = slowApi();
		slow.delay = 40;
		slow.flaky.fail = 1;
		const dir = mkdtempSync(join(tmpdir(), "rocx-upstream-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		cpSync(join(out, "pending.wasm"), join(dir, "pending.wasm"));
		writeFileSync(join(dir, "index.html"), `<!doctype html><html><body><div id="app"></div>${pendingScript("mount")}</body></html>`);
		const site = await serve(dir, () => null, slow.api);
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.started === true", 3000);
			// The page's own read in first: its answer moves the buttons down, and a click measured
			// before it landed on what took their place (in Gecko, whose clicks take longer to send).
			await tab.wait("document.querySelector('.derived')?.textContent === 'derived settled'", 3000);
			await tab.click(".upstream-toggle");
			await tab.wait("document.querySelector('.upstream-problem') !== null", 3000);
			assert.equal(await textOf(tab, ".upstream-problem"), "GET /api/flaky: 500: the upstream is down Again");
			assert.equal(slow.flaky.asked, 1);
			// The read is fixed; trying again reads it again (nothing inside reads it but `doubled!`).
			await tab.click(".upstream-again");
			await tab.wait("document.querySelector('.doubled') !== null", 3000);
			assert.equal(await textOf(tab, ".doubled"), "doubled 2");
			assert.equal(slow.flaky.asked, 2, "asked again once");
			assert.equal(await tab.eval("document.querySelector('.upstream-problem')"), null);
			const live = await tab.eval("window.runtime.live()");
			// Failing and trying again, again and again, leaves nothing behind.
			for (let i = 0; i < 5; i++) {
				await tab.click(".upstream-toggle");
				await tab.wait("document.querySelector('.upstream') === null", 3000);
				slow.flaky.fail = 1;
				await tab.click(".upstream-toggle");
				await tab.wait("document.querySelector('.upstream-problem') !== null", 3000);
				await tab.click(".upstream-again");
				await tab.wait(`document.querySelector('.doubled')?.textContent === 'doubled ${2 * (i + 2)}'`, 3000);
			}
			assert.equal(await tab.eval("window.runtime.live()"), live, "the failed runs and the memos made again, let go of");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("is_pending!: rendered as the server would, false; hydrated strictly, no mismatch and nothing asked; then a refresh is pending", async () => {
		const server = await Engine.load(readFileSync(join(out, "pending-server.wasm")), { over });
		const rendered = [["GET /api/slow?page=1", "", JSON.stringify({ status: 200, body: JSON.stringify({ page: 1, version: 1 }) })]];
		const { html, answers } = server.renderToString({ path: "/", answers: rendered });
		assert.match(html, /<p class="outside"><!--x-->settled<!--\/x--><\/p>/);
		assert.match(html, /<p class="item">\s*page <!--x-->1<!--\/x-->, version <!--x-->1<!--\/x-->\s*<\/p>/, "no stale class");
		assert.match(html, /<p class="derived"><!--x-->derived settled<!--\/x--><\/p>/);
		assert.deepEqual(answers, rendered);
		const slow = slowApi();
		const dir = mkdtempSync(join(tmpdir(), "rocx-pending-hydrate-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		cpSync(join(out, "pending.wasm"), join(dir, "pending.wasm"));
		const page = `<!doctype html><html><body><div id="app">${html}${Engine.answersScript(rendered)}</div>${pendingScript("hydrate")}</body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null), slow.api);
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.started === true", 3000);
			assert.equal(await tab.eval("window.problem ?? null"), null, "strictly: no mismatch, nothing asked");
			assert.deepEqual(slow.asked, [], "the answer came with the page");
			assert.equal(await textOf(tab, ".outside"), "settled");
			assert.deepEqual(await tab.eval("window.seen"), [false]);
			await tab.click(".refresh");
			await tab.wait("document.querySelector('.item').classList.contains('stale')", 3000);
			assert.equal(await textOf(tab, ".outside"), "pending");
			await tab.wait("document.querySelector('.outside').textContent === 'settled'", 3000);
			assert.match(await textOf(tab, ".item"), /page 1, version 1/, "the slow API's own count: its first answer");
			assert.deepEqual(await tab.eval("window.seen"), [false, true, false]);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("contexts: a context with no default, provided by nothing, fails, and <Errored> says why", async () => {
		const wasm = readFileSync(join(out, "alone.wasm"));
		const runtime = await Engine.load(wasm, { over });
		const { html } = runtime.renderToString({ path: "/" });
		assert.match(html, /<!--errored:failed--><p class="problem">nothing above provides Picks\.picks_context: render this under its provider<\/p>/, "on the server; `{problem}` reads nothing that changes: static, no <!--x-->");
		// In the browser, from the component's body, where the tally asks for its store.
		const dir = mkdtempSync(join(tmpdir(), "rocx-alone-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "alone.wasm"), wasm);
		const page = `<!doctype html><html><body><div id="app"></div><script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/alone.wasm"), { over: fetch("/engine.wasm") });
window.runtime.mount(document.getElementById("app"));
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("document.querySelector('.problem') !== null", 3000);
			assert.equal(await textOf(tab, ".problem"), "nothing above provides Picks.picks_context: render this under its provider");
			assert.equal(await tab.eval("document.querySelector('.tally')"), null, "and nothing of the tally");
			assert.deepEqual(tab.errors, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	// ---- A doctype and raw text: written as the file has them, adopted without comparing, built ----

	test("raw text and a doctype: the server writes them as written; hydrating takes them without comparing; the browser builds them", async () => {
		const wasm = readFileSync(join(out, "raw.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		assert.equal(
			html,
			'<!--app--><!doctype html> <section class="raw plain" title="static" data-some="static"><style>.raw p > b { color: red }</style> <script>window.ran = (window.ran ?? 0) + 1</script> <p>A static hole and a <b><!--x-->hidden<!--/x--></b> one</p> <button class="more">More</button> <!--show--><!--/show--></section><!--/app-->',
			"raw text unescaped; static holes and attributes with no markers; a false class and an empty optional left out",
		);
		const dir = mkdtempSync(join(tmpdir(), "rocx-raw-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "raw.wasm"), wasm);
		// The style's text tampered with: raw text isn't compared, so the server's stays.
		const hydrated = `<!doctype html><html><body><div id="app">${html.replace("color: red", "color: green")}</div>
<script>window.section = document.querySelector(".raw"); window.style = document.querySelector(".raw style").firstChild;</script>
<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/raw.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const mounted = `<!doctype html><html><body><div id="app"></div><script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/raw.wasm"), { over: fetch("/engine.wasm") });
window.runtime.mount(document.getElementById("app"));
window.mounted = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? hydrated : path === "/mount" ? mounted : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.deepEqual(tab.console, [], "hydrated without a mismatch: the doctype the parser dropped, and the style's text, not compared");
			assert.equal(await tab.eval("window.section === document.querySelector('.raw') && window.style === document.querySelector('.raw style').firstChild"), true, "the server's nodes, kept");
			assert.equal(await tab.eval("document.querySelector('.raw style').textContent"), ".raw p > b { color: green }");
			assert.equal(await tab.eval("window.ran"), 1, "the server's script ran once, as the page was read");
			await tab.click(".more");
			await tab.wait("document.querySelector('.raw b').textContent === 'computed'");
			assert.deepEqual(await tab.eval("[...document.querySelectorAll('.raw style')].map((style) => style.textContent)"), [".raw p > b { color: green }", ".later { color: blue }"], "raw text built");
			assert.equal(await tab.eval("document.querySelectorAll('.raw script')[1].textContent"), "window.later = 1");
			assert.equal(await tab.eval("window.later ?? null"), null, "a script the browser builds doesn't run, as in Solid");
			assert.deepEqual(tab.errors, []);
			// Built from nothing: the doctype is the document's (nothing here), the rest as the server's.
			const other = await browser.page();
			await other.goto(`${site.url}/mount`);
			await other.wait("window.mounted === true", 3000);
			assert.equal(
				await other.eval("document.getElementById('app').innerHTML"),
				'<!--app--> <section class="raw plain" title="static" data-some="static"><style>.raw p > b { color: red }</style> <script>window.ran = (window.ran ?? 0) + 1</script> <p>A static hole and a <b>hidden</b> one</p> <button class="more">More</button> <!--show--><!--/show--></section><!--/app-->',
				"the server's markup, but for the doctype and the text hole's comments",
			);
			assert.equal(await other.eval("window.ran ?? null"), null, "nor does one it mounts");
			assert.deepEqual(other.errors, []);
			assert.deepEqual(other.console, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	// ---- Names markup can't have (D-079): never written, by the server's walker or the browser's ----

	test("names markup can't have (D-079): a tag that isn't a plain name, an inline handler, an attribute name that would end the tag, a <script> of data are never written, rendered, hydrated or built; each said once on the console; what is around them works", async () => {
		const wasm = readFileSync(join(out, "names.wasm"));
		const server = await Engine.load(wasm, { over });
		const warned = [];
		const warn = console.warn;
		console.warn = (message) => warned.push(message);
		let html;
		try {
			html = server.renderToString({ path: "/" }).html;
		} finally {
			console.warn = warn;
		}
		const expected = '<!--app--><section class="names"><p class="kept" data-ok="1" data-said="alert(2)">plain</p><custom-el xml:lang="en">after</custom-el><button class="say">Say</button></section><!--/app-->';
		assert.equal(html, expected);
		const refused = ["onclick on <p>", "x onmouseover=alert(1) on <p>", "ONLOAD on <p>", "onfocus on <p>", 'a"b on <p>', "<img src=x onerror=alert(1)>", "<script>", "<SCRIPT>"];
		const said = (messages) => messages.map((message) => /^rocx: (.+) isn't written: a page can't have that name \(D-079\)/.exec(message)?.[1] ?? message);
		assert.deepEqual(said(warned), refused, "each said once, by name");
		const dir = mkdtempSync(join(tmpdir(), "rocx-names-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "names.wasm"), wasm);
		const hydrated = `<!doctype html><html><body><div id="app">${html}</div><script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/names.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"));
window.hydrated = true;
</script></body></html>`;
		const mounted = `<!doctype html><html><body><div id="app"></div><script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/names.wasm"), { over: fetch("/engine.wasm") });
window.runtime.mount(document.getElementById("app"));
window.mounted = true;
</script></body></html>`;
		const site = await serve(dir, (path) => (path === "/" ? hydrated : path === "/mount" ? mounted : null));
		try {
			for (const [path, ready] of [["/", "window.hydrated === true"], ["/mount", "window.mounted === true"]]) {
				const tab = await browser.page();
				await tab.goto(`${site.url}${path}`);
				await tab.wait(ready, 3000);
				assert.deepEqual(tab.errors, [], `${path}: nothing thrown (a DOM name with a space in it would be)`);
				assert.deepEqual(said(tab.console.map((entry) => entry.text)), refused, `${path}: no mismatch; each refused name said once`);
				assert.equal(await tab.eval("document.getElementById('app').innerHTML"), html, `${path}: the server's markup`);
				await tab.click(".kept");
				await tab.click(".say");
				await tab.wait("document.querySelector('.kept').dataset.said === 'window.said = 1'");
				assert.deepEqual(await tab.eval("[window.clicked ?? null, window.said ?? null, document.querySelector('.kept').getAttribute('onload'), document.querySelectorAll('script').length]"), [null, null, null, 1], `${path}: no handler, no script of data; the computed one refused stays out as its signal changes`);
			}
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("fields given their value: typing changes a static value's field and its handler is given what was typed, as Solid's; the root reads once in its body, as Solid's render, so typing doesn't make it again; a <textarea>'s value, static or computed, in a row too, is its text in the server's markup, and its field's value as it is hydrated or mounted, typed in, then set by the app", async () => {
		const wasm = readFileSync(join(out, "fields.wasm"));
		const { html } = (await Engine.load(wasm, { over })).renderToString({ path: "/" });
		assert.match(html, /<input class="fixed" value="fixed">/);
		assert.match(html, /<input class="first" value="first">/);
		// A <textarea>'s value is its text (the parser reads no `value` attribute on one), escaped, a
		// newline more where it starts with one (the parser drops the first).
		assert.match(html, /<textarea class="note">A &lt;note&gt; &amp; more<\/textarea>/);
		assert.match(html, /<textarea class="draft">\n\nA &lt;draft&gt; &amp; more<\/textarea>/);
		assert.match(html, /<textarea class="row-note">In a row<\/textarea><textarea class="row-draft">one<\/textarea>/);
		// A carriage return as `&#13;`, which the parser keeps (a form posts `\r\n`; written as it is,
		// the parser would read `\n`, and the first line break would go).
		assert.ok(html.includes('<textarea class="posted">&#13;\nPosted&#13;\nby a form</textarea>'), "a CRLF value");
		const dir = mkdtempSync(join(tmpdir(), "rocx-fields-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "fields.wasm"), wasm);
		const script = (how) => `<script type="module">
import { Engine } from "/engine.js";
window.runtime = await Engine.load(fetch("/fields.wasm"), { over: fetch("/engine.wasm") });
window.runtime.${how}(document.getElementById("app"), { strict: true });
window.ready = true;
</script>`;
		const pages = {
			"/": `<!doctype html><html><body><div id="app">${html}</div>${script("hydrate")}</body></html>`,
			"/mount": `<!doctype html><html><body><div id="app"></div>${script("mount")}</body></html>`,
			// The server's markup alone, as a browser shows it before the app runs.
			"/static": `<!doctype html><html><body><div id="app">${html}</div><script>window.ready = true;</script></body></html>`,
		};
		const site = await serve(dir, (path) => pages[path] ?? null);
		const areas = ".note, .draft, .row-note, .row-draft";
		try {
			const bare = await browser.page();
			await bare.goto(`${site.url}/static`);
			await bare.wait("window.ready === true", 3000);
			assert.deepEqual(await bare.eval(`[...document.querySelectorAll(${JSON.stringify(areas)})].map((area) => area.value)`), ["A <note> & more", "\nA <draft> & more", "In a row", "one"], "the server's markup shows each textarea's value");
			const posted = (tab) => tab.eval(`[document.querySelector(".posted").textContent, document.querySelector(".posted").value]`);
			assert.deepEqual(await posted(bare), ["\r\nPosted\r\nby a form", "\nPosted\nby a form"], "the CRLF value read back whole, its first line break too (the field's value has its line breaks as \\n)");
			for (const path of ["/", "/mount"]) {
				const tab = await browser.page();
				await tab.goto(`${site.url}${path}`);
				await tab.wait("window.ready === true", 3000);
				await tab.eval("window.main = document.querySelector('main')");
				const shown = () => tab.eval(`[...document.querySelectorAll(${JSON.stringify(areas)})].map((area) => area.value)`);
				// The page is the server's markup: a textarea's value its text, never an attribute.
				const markup = () => tab.eval(`[...document.querySelectorAll(${JSON.stringify(areas)})].map((area) => area.outerHTML)`);
				const written = ['<textarea class="note">A &lt;note&gt; &amp; more</textarea>', '<textarea class="draft">\nA &lt;draft&gt; &amp; more</textarea>', '<textarea class="row-note">In a row</textarea>', '<textarea class="row-draft">one</textarea>'];
				assert.deepEqual(await shown(), ["A <note> & more", "\nA <draft> & more", "In a row", "one"], `${path}: each textarea shows its value`);
				assert.deepEqual(await markup(), written, `${path}: each textarea as the server wrote it`);
				assert.deepEqual(await posted(tab), ["\r\nPosted\r\nby a form", "\nPosted\nby a form"], `${path}: the CRLF value, hydrated strictly as the server wrote it`);
				// Typed at the end of what the field shows.
				const typeAtEnd = async (selector, text) => {
					await tab.eval(`(() => { const field = document.querySelector(${JSON.stringify(selector)}); field.focus(); field.setSelectionRange(field.value.length, field.value.length); })()`);
					await tab.insertText(text);
				};
				await typeAtEnd(".fixed", "!");
				await tab.wait("document.querySelector('.fixed-said').textContent === 'fixed!'", 3000);
				await typeAtEnd(".first", "?");
				// The handler's text, or a root made again (the fields back at their first value).
				await tab.wait("document.querySelector('.first-said').textContent === 'first?' || window.main !== document.querySelector('main')", 3000);
				const fields = await tab.eval("[...document.querySelectorAll('input')].map((field) => [field.className, field.value])");
				assert.deepEqual(fields, [["fixed", "fixed!"], ["first", "first?"]], `${path}: each field shows what was typed`);
				assert.equal(await tab.eval("document.querySelector('.first-said').textContent"), "first?", `${path}: the handler was given it`);
				assert.equal(await tab.eval("document.querySelector('.fixed-said').textContent"), "fixed!", `${path}: the other field's signal kept`);
				assert.equal(await tab.eval("window.main === document.querySelector('main')"), true, `${path}: the root wasn't made again`);
				// A textarea typed in follows what the app sets after.
				await typeAtEnd(".draft", "!");
				await tab.wait("document.querySelector('.draft-said').textContent.endsWith('more!')", 3000);
				await tab.click("button.clear");
				await tab.wait("document.querySelector('.draft').value === ''", 3000);
				await tab.click("button.write");
				await tab.wait("document.querySelector('.draft').value === 'Written'", 3000);
				assert.deepEqual(await shown(), ["A <note> & more", "Written", "In a row", "one"], `${path}: the app's value, after typing`);
				assert.equal(await tab.eval("document.querySelector('.draft').outerHTML"), '<textarea class="draft">Written</textarea>', `${path}: its text the app's value, no attribute`);
				assert.deepEqual(tab.errors, []);
				assert.deepEqual(tab.console, [], `${path}: no mismatch`);
			}
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	// ---- A whole document: rendered as the server platform answers a page, hydrated by start.js ----

	test("a document: <NoHydration> is the server's alone: the browser's copy and wasm haven't what is inside, and render the same page from the server's answers and regions", async () => {
		const copy = readFileSync(join(out, "app-client", "Document.roc"), "utf8");
		assert.doesNotMatch(copy, /^import Aside$/m, "the import only the region used is gone");
		assert.doesNotMatch(copy, /Aside\.view|Rendered once/);
		assert.match(copy, /Html\.no_hydration\(\[\n(\t*\n)*\t*\]\)/, "a placeholder in its place");
		assert.equal(readFileSync(join(out, "document.wasm")).includes("Words the browser never hydrates"), false, "nor in the browser's wasm");
		assert.equal(readFileSync(join(out, "document-server.wasm")).includes("Words the browser never hydrates"), true, "the server's has it");
		const browser = await Engine.load(readFileSync(join(out, "document.wasm")), { over });
		const answers = [RENDERED[0]];
		const path = "/inner/page?x=1";
		assert.equal(browser.renderToString({ path, answers }).html, DOCUMENT_PAGE.replace(/<!--nohydration(?::read)?-->.*<!--\/nohydration-->/, "<!--nohydration--><!--/nohydration-->"), "the browser's build leaves the placeholder");
		const { html, answers: recorded } = browser.renderToString({ path, answers, regions: Engine.regionsOf(DOCUMENT_PAGE) });
		assert.equal(html, DOCUMENT_PAGE, "from the page's answers and regions, the page byte for byte");
		assert.deepEqual(recorded, answers, "each GET answered from the page's, recorded as it has it");
		assert.throws(() => browser.renderToString({ path, answers: [] }), /599: GET \/api\/say\/hello wasn't answered as the server rendered the page/, "a GET the server didn't make");
		assert.throws(() => browser.renderToString({ path, answers, regions: [] }), /the app renders more <NoHydration>s than the page has/);
		assert.throws(() => browser.renderToString({ path, answers, regions: ["a", "b"] }), /the page has 1 <NoHydration> more than the app renders/);
		assert.deepEqual(Engine.regionsOf('<p><!--nohydration--><b>x</b><!--/nohydration--></p><!--nohydration--><!--/nohydration-->'), ["<b>x</b>", ""]);
		const before = browser.live();
		for (let i = 0; i < 20; i++) browser.renderToString({ path, answers, regions: Engine.regionsOf(DOCUMENT_PAGE) });
		assert.equal(browser.live(), before, "nothing left allocated");
	});

	/** Before start.js (`[data-rocx]`, so hydrating passes over it): the server's nodes, noted, and
	 * `rocx:ready` heard. */
	const NOTE = `<script data-rocx>window.before = { h1: document.querySelector("h1"), at: document.querySelector(".at"), said: document.querySelector(".said"), title: document.querySelector("title"), style: document.querySelector("head style"), prose: document.querySelector(".prose"), once: document.querySelector(".once"), dot: document.querySelector("svg.dot") }; document.addEventListener("rocx:ready", (event) => { window.ready = event.detail; }); document.addEventListener("rocx:mismatch", (event) => { (window.mismatches ??= []).push([event.detail.message, event.detail.node?.localName ?? null]); });</script>`;

	/** The document, as the server renders it for `target`, with NOTE before start.js, `after` after it
	 * (where the dev reload script goes), and `tamper` applied. */
	const documentPage = (render, target, { after = "", tamper = (html) => html } = {}) =>
		tamper(render(target).replace('<script type="module" data-rocx', `${NOTE}<script type="module" data-rocx`).replace("</body>", `${after}</body>`));

	/**
	 * The document app (or `app`): its server half renders pages (`pages`: path to page), from the
	 * answers its reads got (`RENDERED`), and the browser's GETs are answered as the server answers
	 * them (`readAnswer`); start.js, the runtime and the browser's wasm are files at
	 * `${base}rocx/`, as an app's build would put them (start.js's URL in the page moved there, as the
	 * static build does). Every URL asked for is noted. `api` may answer a request first (an
	 * endpoint's), as serve's does.
	 */
	async function withDocument({ base = "/", pages, app = "document", api = () => null }, act) {
		const server = await Engine.load(readFileSync(join(out, `${app}-server.wasm`)), { over });
		const asked = [];
		const calls = [];
		const answerCall = async (method, path, body, url, request) => {
			asked.push(url);
			const answered = await api(method, path, body, url, request);
			if (answered) return answered;
			const read = readOf(path, base);
			if (!read) return null;
			calls.push(read.name);
			await sleep(30);
			return readAnswer(read.name, read.arg);
		};
		const dir = mkdtempSync(join(tmpdir(), "rocx-document-"));
		const files = join(dir, base, "rocx");
		mkdirSync(files, { recursive: true });
		cpSync(join(web, "start.js"), join(files, "start.js"));
		cpSync(join(web, "engine.js"), join(files, "engine.js"));
		cpSync(engineWasm, join(files, "engine.wasm"));
		cpSync(join(out, `${app}.wasm`), join(files, "app.wasm"));
		const render = (target, headers = []) => server.renderToString({ path: target, headers, answers: RENDERED, engineWasm: "engine.wasm" }).html.replace(/(src|href)="\/rocx\//g, (_, name) => `${name}="${base}rocx/`);
		const site = await serve(dir, (path, request) => pages[path]?.(render, request) ?? null, answerCall);
		try {
			await act({ site, asked, calls, server });
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	}

	/** A tab whose page sets `window.rocxStrict` before anything runs, as a strict test would. */
	async function strictTab() {
		const tab = await browser.page();
		await tab.beforeEachDocument("window.rocxStrict = true");
		return tab;
	}

	const warnings = (tab) => tab.console.filter((entry) => entry.type === "warning").map((entry) => entry.text);

	test("a document: start.js hydrates it without asking, the server's nodes kept, the host's [data-rocx] elements passed over", async () => {
		const reload = "<script data-rocx>window.reloads = true</script>";
		await withDocument(
			{
				pages: {
					"/inner/page": (render) => documentPage(render, "/inner/page?x=1", { after: reload }),
					"/unmarked": (render) => documentPage(render, "/unmarked", { after: "<script>window.reloads = true</script>" }),
				},
			},
			async ({ site, asked, calls }) => {
				for (const tab of [await browser.page(), await strictTab()]) {
					calls.length = 0;
					await tab.goto(`${site.url}/inner/page?x=1`);
					await tab.wait("window.ready", 3000);
					assert.deepEqual(tab.console, [], "hydrated without a mismatch, strictly too");
					assert.deepEqual(tab.errors, []);
					assert.deepEqual(calls, [], "the answer came with the page: no request");
					assert.equal(await tab.eval("Object.entries(window.before).every(([name, node]) => node.isConnected) && window.before.h1 === document.querySelector('h1') && window.before.said === document.querySelector('.said') && window.before.title === document.querySelector('title')"), true, "the server's nodes, kept");
					assert.equal(await tab.eval("document.querySelector('script.rocx-answers')"), null, "the answers are read, and gone");
					assert.equal(await tab.eval("window.ran"), 1, "<head>'s script ran once, as the page was read");
					assert.equal(await tab.eval("window.reloads && document.querySelectorAll('body > script[data-rocx]').length"), 3, "the host's scripts stay where they are");
					assert.equal(await tab.eval("typeof window.ready.ms === 'number' && window.ready.runtime.stats.patches"), 0, "rocx:ready carries the runtime; nothing needed patching");
					assert.equal(await tab.eval("window.before.prose === document.querySelector('.prose') && document.querySelector('.once').textContent"), "Rendered once: 0, Said: quiet", "the <NoHydration>: the server's nodes, as it sent them");
					await tab.click(".count");
					await tab.wait("document.querySelector('.count').textContent === 'Clicked 1 times'");
					assert.equal(await tab.eval("document.querySelector('.once').textContent"), "Rendered once: 0, Said: quiet", "never patched: the browser never ran it");
					await tab.click(".again");
					await tab.wait("document.querySelector('.said').textContent === 'Said: again'", 3000);
					assert.deepEqual(calls, ["say"], "a new word asks the server");
					assert.equal(await tab.eval("window.before.said === document.querySelector('.said')"), true, "the answer patched the server's node");
					assert.deepEqual(tab.errors, []);
				}
				// D-158: start.js imports engine.js here (rocx build makes them one file).
				assert.ok(asked.includes("/rocx/start.js") && asked.includes("/rocx/engine.js") && asked.includes("/rocx/app.wasm") && asked.includes("/rocx/engine.wasm"), asked.join(", "));
				// The app's wasm and the engine's asked for as the document came, by the <head>'s preloads
				// (D-228, D-279), and start.js's fetches handed those answers: one request each, made by the link.
				const preloaded = await browser.page();
				await preloaded.goto(`${site.url}/inner/page?x=1`);
				await preloaded.wait("window.ready", 3000);
				assert.deepEqual(
					await preloaded.eval("performance.getEntriesByType('resource').filter((entry) => new URL(entry.name).pathname.endsWith('.wasm')).map((entry) => `${new URL(entry.name).pathname} ${entry.initiatorType}`).sort()"),
					["/rocx/app.wasm link", "/rocx/engine.wasm link"],
					"each fetched once, by its preload",
				);
				assert.deepEqual(preloaded.console, [], "no preload left unused");
				// The same script, not marked as the host's: the app doesn't render it, but an element straight in
				// <body> may be an extension's (D-112), so it is passed over and stays; strictly, it is a mismatch.
				const other = await browser.page();
				await other.goto(`${site.url}/unmarked`);
				await other.wait("window.ready", 3000);
				assert.deepEqual(warnings(other), []);
				assert.equal(await other.eval("window.reloads === true && window.ready.runtime.stats.patches === 0 && window.before.h1 === document.querySelector('h1')"), true, "hydrated, the script kept");
				const strict = await strictTab();
				await strict.goto(`${site.url}/unmarked`);
				for (let i = 0; i < 100 && !strict.errors.length; i++) await sleep(30);
				assert.match(strict.errors[0] ?? "", /rocx: the page isn't what the app renders \(<body> has more than the server's markup says: <script> in body\.page\)/);
			},
		);
	});

	test("a document: text a script left in pieces before hydrating (an e-mail address put back by the proxy that hid it) is one text again, static or live (D-263), strictly too", async () => {
		// Each text of the app's in <body> split in three, as such a script leaves it.
		const pieces = `<script data-rocx>for (const element of document.querySelectorAll("h1, .at, .count, .said, .again")) for (const text of [...element.childNodes].filter((node) => node.nodeType === 3 && node.data.length > 2)) text.splitText(1).splitText(1); window.pieces = document.querySelector("h1").childNodes.length;</script>`;
		const tamper = (html) => html.replace('<script type="module" data-rocx', `${pieces}<script type="module" data-rocx`);
		await withDocument({ pages: { "/a/page": (render) => documentPage(render, "/a/page?x=12", { tamper }) } }, async ({ site, calls }) => {
			for (const tab of [await browser.page(), await strictTab()]) {
				await tab.goto(`${site.url}/a/page?x=12`);
				await tab.wait("window.ready", 3000);
				assert.equal(await tab.eval("window.pieces"), 3, "in pieces as it hydrated");
				assert.deepEqual(tab.console, [], "no mismatch");
				assert.deepEqual(tab.errors, []);
				assert.deepEqual(calls, []);
				assert.equal(await tab.eval("window.before.h1 === document.querySelector('h1') && window.before.at === document.querySelector('.at') && window.before.said === document.querySelector('.said') && window.ready.runtime.stats.patches"), 0, "the server's nodes, kept, nothing patched");
				assert.deepEqual(await tab.eval("['h1', '.at', '.count', '.said'].map((selector) => document.querySelector(selector).textContent)"), ["A document", "/a/page ? x=12", "Clicked 0 times", "Said: hello"]);
				assert.equal(await tab.eval("document.querySelector('h1').childNodes.length"), 1, "one text again");
				await tab.click(".count");
				await tab.wait("document.querySelector('.count').textContent === 'Clicked 1 times'", 3000);
			}
		});
	});

	test("a document: an extension's elements straight in <html>, <head> and <body> are passed over and stay (D-112); an element whose children aren't what the app renders has them rendered again, and nothing else is (D-263), with a warning naming the node and a rocx:mismatch event; strictly, it throws", async () => {
		const extension = (html) => html.replace("<h1>", '<div class="extension"></div><h1>').replace("</body>", "<protonpass-root-1f2e></protonpass-root-1f2e></body>");
		const inHead = (html) => html.replace("</head>", '<style class="extension"></style></head>').replace("<head>", '<head><style class="darkreader"></style>');
		const broken = (html) => extension(html).replace("<circle", "<rect");
		const more = (html) => html.replace(" times</button>", " times<i></i></button>");
		const inBody = (html) => html.replace("<h1>A document</h1>", "<h2>A document</h2>").replace("</body>", "<protonpass-root-1f2e></protonpass-root-1f2e></body>");
		const moved = (html) => html.replace('<p class="at">', '<p class="at"><div></div>');
		const titled = (html) => html.replace("<title>A document</title>", "<title>Another</title>");
		await withDocument(
			{
				pages: {
					"/": (render) => documentPage(render, "/"),
					"/extension": (render) => documentPage(render, "/extension", { tamper: extension }),
					"/head": (render) => documentPage(render, "/head", { tamper: inHead }),
					"/broken": (render) => documentPage(render, "/broken", { tamper: broken }),
					"/more": (render) => documentPage(render, "/more", { tamper: more }),
					"/body": (render) => documentPage(render, "/body", { tamper: inBody }),
					"/moved": (render) => documentPage(render, "/moved", { tamper: moved }),
					"/titled": (render) => documentPage(render, "/titled", { tamper: titled }),
				},
			},
			async ({ site, calls }) => {
				const clean = await browser.page();
				await clean.goto(`${site.url}/`);
				await clean.wait("window.ready", 3000);
				const live = await clean.eval("window.ready.runtime.live()");
				// An extension's elements in <body>, before the app's and after the host's: passed over, kept.
				const added = await browser.page();
				await added.goto(`${site.url}/extension`);
				await added.wait("window.ready", 3000);
				assert.deepEqual(added.console, [], "no mismatch");
				assert.deepEqual(added.errors, []);
				assert.equal(await added.eval("Boolean(document.querySelector('body > .extension') && document.querySelector('body > protonpass-root-1f2e')) && window.before.h1 === document.querySelector('h1') && window.ready.runtime.stats.patches"), 0, "hydrated: the server's nodes kept, nothing patched, the extension's elements where they were");
				assert.equal(await added.eval("window.mismatches ?? null"), null);
				await added.click(".count");
				await added.wait("document.querySelector('.count').textContent === 'Clicked 1 times'");
				// In <head>: the same.
				const head = await browser.page();
				await head.goto(`${site.url}/head`);
				await head.wait("window.ready", 3000);
				assert.deepEqual(head.console, []);
				assert.equal(await head.eval("Boolean(document.querySelector('head .extension') && document.querySelector('head style.darkreader')) && window.before.h1 === document.querySelector('h1') && window.before.title === document.querySelector('title') && window.ran"), 1, "hydrated, <head> as it was");
				await head.click(".count");
				await head.wait("document.querySelector('.count').textContent === 'Clicked 1 times'");
				assert.deepEqual(head.errors, []);
				// Inside one of the app's own elements: its children rendered again, said with the node that
				// isn't what the app renders, and told as rocx:mismatch. The rest is the server's, kept.
				const tab = await browser.page();
				await tab.goto(`${site.url}/broken`);
				await tab.wait("window.ready", 3000);
				const message = "expected <circle>, found <rect> in body.page > svg.dot";
				assert.deepEqual(warnings(tab), [`rocx: the page isn't what the app renders (${message}); rendering <svg.dot> again rect`], "the node, given to the console (Chromium describes it)");
				assert.deepEqual(await tab.eval("window.mismatches"), [[message, "rect"]], "rocx:mismatch, with the node");
				assert.deepEqual(tab.errors, []);
				assert.equal(await tab.eval("window.before.h1 === document.querySelector('h1') && window.before.at === document.querySelector('.at') && window.before.said === document.querySelector('.said') && window.before.once === document.querySelector('.once') && window.before.dot === document.querySelector('svg.dot')"), true, "the server's nodes, kept, the <svg> itself too");
				assert.equal(await tab.eval("document.querySelectorAll('body > .extension').length + document.querySelectorAll('body > protonpass-root-1f2e').length"), 2, "the extension's elements stay");
				assert.deepEqual(await tab.eval("[...document.querySelector('svg.dot').children].map((node) => [node.localName, node.namespaceURI])"), [["defs", "http://www.w3.org/2000/svg"], ["circle", "http://www.w3.org/2000/svg"]], "its children made anew, once, in its namespace");
				assert.equal(await tab.eval("document.querySelector('svg.dot defs > *')?.localName"), "linearGradient", "an SVG element named with capitals, made anew with its own name");
				assert.deepEqual(calls, [], "rendered again from the server's answers");
				assert.equal(await tab.eval("window.ready.runtime.live()"), live, "what the first try made is let go of");
				await tab.click(".count");
				await tab.wait("document.querySelector('.count').textContent === 'Clicked 1 times'");
				// More in an element than the app renders: the same.
				const more = await browser.page();
				await more.goto(`${site.url}/more`);
				await more.wait("window.ready", 3000);
				assert.deepEqual(await more.eval("window.mismatches"), [["<button> has more than the server's markup says: <i> in body.page > button.count", "i"]]);
				assert.equal(await more.eval("window.before.h1 === document.querySelector('h1') && document.querySelector('.count').innerHTML"), "Clicked <!--x-->0<!--/x--> times");
				await more.click(".count");
				await more.wait("document.querySelector('.count').textContent === 'Clicked 1 times'");
				// Straight in <body>: its children rendered again, but for what isn't the app's.
				const body = await browser.page();
				await body.goto(`${site.url}/body`);
				await body.wait("window.ready", 3000);
				assert.deepEqual(warnings(body), ["rocx: the page isn't what the app renders (expected <h1>, found <h2> in body.page); rendering <body.page> again h2"]);
				assert.deepEqual(await body.eval("window.mismatches"), [["expected <h1>, found <h2> in body.page", "h2"]]);
				assert.deepEqual(body.errors, []);
				assert.equal(await body.eval("document.querySelectorAll('h1').length === 1 && !document.querySelector('body > h2') && !window.before.said.isConnected"), true, "rendered anew");
				assert.equal(await body.eval("document.querySelectorAll('body > protonpass-root-1f2e').length"), 1, "the extension's element after the host's last stays");
				assert.equal(await body.eval("window.before.prose === document.querySelector('.prose') && window.before.once === document.querySelector('.once') && document.querySelector('.prose').previousSibling.data"), "nohydration:read", "but the <NoHydration> is the server's, its nodes kept, in their markers (marked as read, D-120, as the server writes it)");
				assert.equal(await body.eval("document.querySelectorAll('.prose').length + document.querySelectorAll('.aside').length"), 2, "once");
				assert.equal(await body.eval("window.before.title === document.querySelector('title') && window.before.style === document.querySelector('head style')"), true, "<head> is left alone");
				assert.equal(await body.eval("window.ran"), 1, "and its script didn't run again");
				assert.equal(await body.eval("document.querySelectorAll('body > script[data-rocx]').length"), 2, "the host's scripts stay");
				assert.equal(await body.eval("document.querySelector('.said').textContent"), "Said: hello");
				assert.equal(await body.eval("document.querySelector('.at').textContent"), "/body ? ");
				assert.deepEqual(calls, [], "rendered again from the server's answers");
				assert.equal(await body.eval("window.ready.runtime.live()"), live);
				await body.click(".count");
				await body.wait("document.querySelector('.count').textContent === 'Clicked 1 times'");
				// The parser moved a <div> out of a <p>: the <p>'s children rendered again, then, as what it
				// moved is straight in <body>, <body>'s.
				const moved = await browser.page();
				await moved.goto(`${site.url}/moved`);
				await moved.wait("window.ready", 3000);
				assert.deepEqual((await moved.eval("window.mismatches")).map(([said]) => said), ["expected <!--x-->, found nothing in body.page > p.at", 'expected " ", found <div> in body.page']);
				assert.deepEqual(await moved.eval("[...document.body.children].filter((node) => !node.matches('[data-rocx]')).map((node) => node.getAttribute('class') ?? node.localName)"), ["h1", "at", "count", "said", "again", "dot", "prose"], "each of the app's elements, once");
				assert.equal(await moved.eval("document.querySelector('.at').textContent"), "/moved ? ");
				await moved.click(".count");
				await moved.wait("document.querySelector('.count').textContent === 'Clicked 1 times'");
				// In <head>: it stays as the server sent it, and <body> hydrates.
				const titled = await browser.page();
				await titled.goto(`${site.url}/titled`);
				await titled.wait("window.ready", 3000);
				assert.deepEqual(warnings(titled), ['rocx: the page isn\'t what the app renders (<title> says "Another", not "A document"); <head> stays as the server sent it']);
				assert.equal((await titled.eval("window.mismatches")).length, 1);
				assert.equal(await titled.eval("window.before.title === document.querySelector('title') && window.before.style === document.querySelector('head style') && window.before.h1 === document.querySelector('h1') && window.before.said === document.querySelector('.said') && window.ran"), 1);
				await titled.click(".count");
				await titled.wait("document.querySelector('.count').textContent === 'Clicked 1 times'");
				// Strictly, an extension's element throws, and nothing is rendered again.
				for (const [path, error] of [
					["/extension", "expected <h1>, found <div.extension> in body.page"],
					["/head", "expected <meta>, found <style.darkreader> in head"],
				]) {
					const strict = await strictTab();
					await strict.goto(`${site.url}${path}`);
					for (let i = 0; i < 100 && !strict.errors.length; i++) await sleep(30);
					assert.equal(strict.errors.length, 1, path);
					assert.ok(strict.errors[0].includes(`rocx: the page isn't what the app renders (${error})`), strict.errors[0]);
					assert.deepEqual(warnings(strict), []);
					assert.equal(await strict.eval("window.before.h1 === document.querySelector('h1') && (window.ready ?? null)"), null, `${path}: nothing rendered again; not ready`);
				}
			},
		);
	});

	test("a document under a base path: start.js fetches nothing outside it, and Router.location! takes the base off", async () => {
		await withDocument({ base: "/rocx/", pages: { "/rocx/inner/page": (render) => documentPage(render, "/inner/page?x=1") } }, async ({ site, asked, calls }) => {
			const tab = await strictTab();
			await tab.goto(`${site.url}/rocx/inner/page?x=1`);
			await tab.wait("window.ready", 3000);
			assert.deepEqual(tab.console, []);
			assert.deepEqual(tab.errors, []);
			assert.equal(await tab.eval("document.querySelector('.at').textContent"), "/inner/page ? x=1", "where the page is, as the server saw it");
			assert.equal(await tab.eval("window.ready.runtime.stats.patches"), 0, "the browser agrees: nothing patched");
			const unbased = await tab.eval(`["/rocx/a/b/", "/rocx/", "/rocx", "/rocxy/z", "/rocx/inner/index.html"].map((path) => window.ready.runtime.unbased(path))`);
			assert.deepEqual(unbased, ["/a/b/", "/", "/", "/rocxy/z", "/inner/"], "a path the page is at, as engine.js tells the engine: the base taken off, and a static copy's index.html");
			await tab.click(".again");
			await tab.wait("document.querySelector('.said').textContent === 'Said: again'", 3000);
			assert.deepEqual(calls, ["say"]);
			// D-158: start.js imports the engine's page side (engine.js; one file once rocx build
			// joins them).
			assert.deepEqual([...asked].sort(), ["/rocx/api/say/again", "/rocx/inner/page?x=1", "/rocx/rocx/app.wasm", "/rocx/rocx/engine.js", "/rocx/rocx/engine.wasm", "/rocx/rocx/start.js"], "everything under /rocx/");
			assert.deepEqual(tab.errors, []);
		});
	});

	test("a document inside an <Errored>, as a generated root renders it: the host's doctype before the boundary's comment is passed over", async () => {
		await withDocument({ app: "wrapped", pages: { "/": (render) => documentPage(render, "/") } }, async ({ site, calls }) => {
			const server = await Engine.load(readFileSync(join(out, "wrapped-server.wasm")), { over });
			const { html } = server.renderToString({ path: "/", answers: RENDERED });
			assert.ok(html.startsWith('<!doctype html><!--errored--><!doctype html> <html lang="en">') && html.endsWith("</html><!--/errored-->"), html);
			const tab = await strictTab();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.ready", 3000);
			assert.deepEqual(tab.console, []);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(await tab.eval("[...document.childNodes].map((node) => node.nodeName)"), ["html", "#comment", "HTML", "#comment"], "the doctype, the boundary's comments around <html>");
			assert.equal(await tab.eval("window.before.h1 === document.querySelector('h1') && window.before.said === document.querySelector('.said')"), true, "the server's nodes, kept");
			await tab.click(".again");
			await tab.wait("document.querySelector('.said').textContent === 'Said: again'", 3000);
			assert.deepEqual(calls, ["say"]);
		});
	});

	// ---- The docs' demos: one document, its parts far apart, sharing a store through a context ----

	test("the docs' demos: one document, its parts far apart, hydrated strictly at once without asking; the picks and the tally share a store through a context; rendering it again and again leaves nothing allocated", async () => {
		// Before start.js runs (module scripts wait for the page): the server's nodes, noted.
		const note = '<script data-rocx>window.first = [...document.querySelectorAll(".keyed li")]; window.output = document.querySelector("output"); window.count = document.querySelector(".tally-count");</script>';
		await withDocument({ app: "docs", pages: { "/": (render) => documentPage(render, "/", { after: note }) } }, async ({ site, server, calls }) => {
			const { html, answers } = server.renderToString({ path: "/", answers: RENDERED });
			assert.match(html, /<section class="part-tally"><h2>tally<\/h2><p>Static text between the demos\.<\/p><aside class="tally"><p class="tally-count"><!--x-->3<!--\/x--> picks<\/p>/, "the tally, from the store the page made");
			assert.match(html, /<section class="part-picks">.*<!--x-->Roc<!--\/x-->/);
			assert.deepEqual(answers.map(([name]) => name), [readKey("echo", "the page, rendered on the server")], "one page's answers, for every part");
			const tab = await strictTab();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.ready", 3000);
			assert.deepEqual(tab.console, [], "every part hydrated without a mismatch, strictly");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(calls, [], "the echo's answer came with the page");
			assert.equal(await tab.eval("window.first.length === 3 && window.first.every((row, i) => row === document.querySelectorAll('.keyed li')[i]) && window.output === document.querySelector('output') && window.count === document.querySelector('.tally-count')"), true, "the server's nodes, kept, in every part");
			assert.equal(await tab.eval("document.querySelectorAll('.part-tally p').length"), 3, "the static text around a part is the page's");
			// The tally adds a pick: the picks, far away, show it, from the same store.
			await tab.click(".tally-add");
			await tab.wait("document.querySelectorAll('.keyed li').length === 4");
			assert.equal(await textOf(tab, ".keyed li:last-child"), "3: Zig");
			assert.equal(await textOf(tab, ".tally-count"), "4 picks");
			assert.equal(await textOf(tab, ".picks .many"), "More than three");
			// The picks clear: the tally says so.
			await tab.click(".clear");
			await tab.wait("document.querySelector('.tally-count').textContent === '0 picks'");
			assert.equal(await textOf(tab, ".tally-names"), "none yet");
			// And the echo, a third part, still asks its server.
			await tab.eval("document.querySelector('input').select()");
			await tab.type("input", "one app");
			await tab.wait("document.querySelector('output').textContent === 'Echo: one app'", 3000);
			assert.ok(calls.length > 0 && calls.every((name) => name === "echo"));
			assert.deepEqual(tab.errors, []);
			const before = server.live();
			for (let i = 0; i < 50; i++) server.renderToString({ path: "/", answers: RENDERED });
			assert.equal(server.live(), before, "every render's signals, contexts and computations, let go of");
		});
	});

	// ---- Effects, cleanups and timers ----

	/** Polls `check` until it holds, or fails after `ms`. */
	async function until(check, ms = 3000, what = String(check)) {
		for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) if (await check()) return;
		throw new Error(`timed out waiting for ${what}`);
	}

	test("titles: the last <Title> rendered that is still there is the title, put first in <head> by the server, kept by the browser from hydration on, strictly; with none, the layout's own", async () => {
		await withDocument({ app: "titles", pages: { "/": (render) => documentPage(render, "/") } }, async ({ site, server }) => {
			const { html } = server.renderToString({ path: "/" });
			assert.match(html, /<head><meta charset="utf-8"> <title data-rocx>Inner 1<\/title><title>The layout&#39;s<\/title><link data-rocx="preload" [^>]*><\/head>/, "the last one rendered, first in <head>, the layout's after it (then the wasm's preload, D-228)");
			assert.match(html, /<!--show--><!--x--><!--\/x--><!--\/show-->.*<p class="inner"><!--x--><!--\/x-->inner<\/p>/s, "where each is, a hole that renders nothing");
			const before = server.live();
			for (let i = 0; i < 10; i++) server.renderToString({ path: "/" });
			assert.equal(server.live(), before, "rendering them again leaves nothing allocated");
			const tab = await strictTab();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.ready", 3000);
			assert.deepEqual(tab.console, [], "hydrated strictly, the <head> as the server rendered it");
			assert.deepEqual(tab.errors, []);
			const title = () => tab.eval("[document.title, [...document.head.querySelectorAll('title')].map((t) => (t.hasAttribute('data-rocx') ? '*' : '') + t.textContent)]");
			await sleep(50);
			assert.deepEqual(await title(), ["Inner 1", ["*Inner 1", "The layout's"]]);
			assert.equal(await tab.eval("window.ready.runtime.stats.patches"), 0, "hydrating patched nothing");
			await tab.click(".more");
			await tab.wait("document.title === 'Inner 2'");
			await tab.click(".toggle-inner");
			await tab.wait("document.title === '2 & counting'");
			assert.deepEqual(await title(), ["2 & counting", ["*2 & counting", "The layout's"]], "the inner one gone, the one before it");
			await tab.click(".toggle-outer");
			await tab.wait("document.title === \"The layout's\"");
			assert.deepEqual(await title(), ["The layout's", ["The layout's"]], "none: the layout's own, the platform's <title> gone");
			await tab.click(".toggle-inner");
			await tab.wait("document.title === 'Inner 2'");
			await tab.click(".toggle-outer");
			await tab.click(".more");
			await tab.wait("document.title === '3 & counting'");
			assert.deepEqual(await title(), ["3 & counting", ["*3 & counting", "The layout's"]], "the outer one, shown again after the inner, is the last rendered");
			assert.deepEqual(tab.console, []);
		});
	});

	test("effects: one runs once the page is hydrated, and again on a change, after its cleanup; none runs on the server; a page's function its apply calls runs after the patch. A timer counts until its component goes; one an effect's apply starts stops on the effect's cleanup, and when its component goes; a listen started in an effect stops with it", async () => {
		const live = { open: 0, closed: 0 };
		// `/live`: an event every 25 ms, until the browser goes.
		const api = (method, path) =>
			path !== "/live"
				? null
				: {
						status: 200,
						headers: { "content-type": "text/event-stream", "cache-control": "no-cache" },
						stream: (response, request) => {
							live.open++;
							let sent = 0;
							const timer = setInterval(() => response.write(`data: ${sent++}\n\n`), 25);
							response.on("close", () => {
								clearInterval(timer);
								live.closed++;
							});
						},
					};
		// What is patched, noted in the page from `rocx:ready` on: how many patches hydrating made, read
		// as start.js tells the page it is done (the effect's first flush is a microtask later), then the
		// element of each patch after it (its class, or its tag). The ticker's interval patches `.mine`
		// and `.ticks` every 20 ms from hydrating on, and its listen `.heard` at each event of `/live`
		// (every 25 ms once its stream is open), and the tab is polled every 25 ms, so a count read
		// after polling would race them.
		const noting = `<script data-rocx>document.addEventListener("rocx:ready", ({ detail: { runtime } }) => { window.hydrating = runtime.stats.patches; window.patched = []; runtime.observer = { patch: ({ node }) => { const at = node.nodeType === 1 ? node : node.parentElement; window.patched.push(at?.className || at?.localName || node.nodeName); } }; });</script>`;
		await withDocument({ app: "effects", api, pages: { "/": (render) => documentPage(render, "/", { after: noting }) } }, async ({ site, server }) => {
			const { html } = server.renderToString({ path: "/" });
			assert.match(html, /<title>0 effects<\/title>/, "a hole in <title>, RCDATA, without comments, which would show");
			assert.match(html, /<p class="log"><!--x--><!--\/x--><\/p>/, "on the server, no effect runs");
			assert.match(html, /<p class="ticks"><!--x-->0<!--\/x--><\/p>.*<p class="mine"><!--x-->0<!--\/x--><\/p>/s, "and no timer starts");
			const before = server.live();
			for (let i = 0; i < 10; i++) server.renderToString({ path: "/" });
			assert.equal(server.live(), before, "what they would have run is let go of");
			const tab = await strictTab();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.ready", 3000);
			assert.deepEqual(tab.console, [], "hydrated strictly: the server's log, empty, is what the browser rendered too");
			assert.deepEqual(tab.errors, []);
			await tab.wait("document.querySelector('.log').textContent === 'ran 0'");
			assert.equal(await tab.eval("document.title"), "0 effects", "the title's hole bound to its text, strictly");
			// Read at once, so no tick comes between them.
			const { hydrating, patched, patches } = await tab.eval("({ hydrating: window.hydrating, patched: window.patched, patches: window.ready.runtime.stats.patches })");
			assert.equal(hydrating, 0, "nothing patched in hydrating (the title neither)");
			assert.equal(patched[0], "log", "the first patch is the effect's write to the log: its apply runs in the flush right after hydrating, before any timer can fire");
			assert.deepEqual(patched.filter((at) => !["mine", "ticks", "heard"].includes(at)), ["log"], "and the only one but the ticker's timer's and its listen's");
			assert.equal(patches, hydrating + patched.length, "every patch was noted");
			await tab.eval("window.ready.runtime.observer = null");
			// The page's `seen`, which the effect's apply calls (Browser.call!): it notes what the page shows then.
			await tab.eval("window.seen = []; window.rocxEffects = { seen: ({ count }) => window.seen.push([count, document.querySelector('.log').textContent, document.title]) }");
			await tab.click(".more");
			await tab.wait("document.querySelector('.log').textContent === 'ran 0, cleaned 0, ran 1'");
			assert.equal(await tab.eval("document.title"), "1 effects", "and patched");
			await tab.click(".more");
			await tab.wait("document.querySelector('.log').textContent === 'ran 0, cleaned 0, ran 1, cleaned 1, ran 2'");
			await tab.wait("window.seen.length === 2");
			assert.deepEqual(
				await tab.eval("window.seen"),
				[
					[1, "ran 0, cleaned 0, ran 1", "1 effects"],
					[2, "ran 0, cleaned 0, ran 1, cleaned 1, ran 2", "2 effects"],
				],
				"a Browser.call! in an effect's apply runs once, after the page is patched with what the apply wrote",
			);
			// The ticker's timer counts, in its own text and its parent's; its effect listens.
			await tab.wait("Number(document.querySelector('.mine').textContent) >= 3 && Number(document.querySelector('.ticks').textContent) >= 3", 3000);
			await tab.wait("Number(document.querySelector('.heard').textContent) >= 2", 3000);
			assert.equal(live.open, 1);
			assert.equal(await tab.eval("window.ready.runtime.timers.size"), 1);
			// Pacing: the ticker's effect starts an interval in its apply, never cleared by Roc.
			await tab.click(".pace");
			await tab.wait("Number(document.querySelector('.beats').textContent) >= 3", 3000);
			assert.equal(await tab.eval("window.ready.runtime.timers.size"), 2);
			// Not pacing: the effect runs again, and its last apply's cleanups stop that interval.
			await tab.click(".pace");
			await tab.wait("window.ready.runtime.timers.size === 1", 3000);
			const beaten = await textOf(tab, ".beats");
			await sleep(150);
			assert.equal(await textOf(tab, ".beats"), beaten, "the effect's interval runs no more");
			// Pacing again, then hidden: the ticker goes, its cleanup runs, both its timers stop (its
			// own, and its effect's), its listen stops.
			await tab.click(".pace");
			await tab.wait(`Number(document.querySelector('.beats').textContent) > ${Number(beaten) + 2}`, 3000);
			assert.equal(await tab.eval("window.ready.runtime.timers.size"), 2);
			await tab.click(".toggle");
			await tab.wait("document.querySelector('.mine') === null");
			assert.equal(await textOf(tab, ".log"), "ran 0, cleaned 0, ran 1, cleaned 1, ran 2, ticker gone");
			assert.equal(await tab.eval("window.ready.runtime.timers.size"), 0, "its timers are cleared");
			await until(() => live.closed === 1, 3000, "the stream's request to be aborted");
			const [ticks, heard, beats] = [await textOf(tab, ".ticks"), await textOf(tab, ".heard"), await textOf(tab, ".beats")];
			await sleep(150);
			assert.equal(await textOf(tab, ".ticks"), ticks, "its timer runs no more");
			assert.equal(await textOf(tab, ".beats"), beats, "nor does its effect's");
			assert.equal(await textOf(tab, ".heard"), heard, "nor does its listen's handler");
			// Shown again: a new ticker, new timers (pacing still), a new listen.
			await tab.click(".toggle");
			await tab.wait(`Number(document.querySelector('.ticks').textContent) > ${ticks} && Number(document.querySelector('.heard').textContent) > ${heard} && Number(document.querySelector('.beats').textContent) > ${beats}`, 3000);
			assert.equal(live.open, 2);
			assert.equal(await tab.eval("window.ready.runtime.timers.size"), 2);
			assert.equal(await textOf(tab, ".log"), "ran 0, cleaned 0, ran 1, cleaned 1, ran 2, ticker gone", "the effect above it didn't run again");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		});
	});

	// ---- Form actions ----

	test("forms: after a plain post, the flash is the submission: what was typed and the refusal, rendered on the server and hydrated as they are; with the runtime, the form is sent with fetch, pending until its refusal or its result, the page kept; a form bound by use_action! alone is the runtime's too, never a load, emptied once it succeeds, its refusal said on the console as nothing reads it (D-118, D-249); a redirect of the endpoint's own is followed", async () => {
		const posted = [];
		const noted = [];
		let release = null;
		const api = async (method, path, body, url, request) => {
			if (path === "/note") {
				noted.push({ body, type: request.headers["content-type"], submission: request.headers["x-rocx-submission"] ?? null });
				const note = request.headers["content-type"] === "application/json" ? JSON.parse(body).note : new URLSearchParams(body).get("note");
				if (note === "refuse") return { status: 409, body: "no more notes" };
				return { status: 200, headers: { "content-type": "application/json" }, body: JSON.stringify(note) };
			}
			if (path !== "/join") return null;
			posted.push({ method, body, headers: request.headers });
			const name = new URLSearchParams(body).get("name") ?? "";
			if (name === "Slow") await new Promise((resolve) => (release = resolve));
			if (name === "Go") return { status: 200, headers: { "x-rocx-redirect": "/next" }, body: "" };
			if (name === "Al") return { status: 409, body: "Al is taken" };
			return { status: 200, headers: { "content-type": "application/json" }, body: JSON.stringify(`Welcome, ${name}`) };
		};
		const flash = encodeURIComponent(JSON.stringify({ url: "/join", input: "name=Al", status: 409, body: "Al is taken" }));
		const pages = {
			"/": (render) => documentPage(render, "/"),
			"/flashed": (render) => documentPage((target) => render(target, [["cookie", `rocx-flash=${flash}`]]), "/flashed"),
			"/next": () => '<!doctype html><html><body><p class="next">Next</p></body></html>',
		};
		await withDocument({ app: "form", api, pages }, async ({ site }) => {
			// After a plain post: the page the endpoint sent the browser back to, its flash in the cookie.
			const tab = await strictTab();
			await tab.goto(`${site.url}/flashed`);
			await tab.wait("window.ready", 3000);
			assert.deepEqual(tab.console, [], "hydrated strictly: the browser renders the flash the server did");
			assert.deepEqual(tab.errors, []);
			assert.equal(await textOf(tab, ".problem"), "Al is taken");
			assert.equal(await textOf(tab, ".typed"), "typed Al");
			assert.equal(await tab.eval("document.querySelector('input').value"), "Al", "what was typed, back in its field");
			assert.equal(await tab.eval("document.querySelector('script.rocx-flash')"), null, "the flash is read, and gone");
			assert.equal(await tab.eval("window.ready.runtime.stats.patches"), 0);
			await tab.eval("window.stayed = true; document.querySelector('input').value = ''");
			// With the runtime: sent with fetch, and the page stays.
			await tab.type("input", "Ada");
			await tab.click("button[type=submit]");
			await tab.wait("document.querySelector('.welcome')?.textContent === 'Welcome, Ada'", 3000);
			assert.equal(await textOf(tab, ".problem"), null, "the flash's refusal gives way to the runtime's submission");
			assert.equal(await textOf(tab, ".typed"), "typed Ada");
			const sent = posted.at(-1);
			assert.equal(sent.body, "name=Ada");
			assert.equal(sent.headers["content-type"], "application/x-www-form-urlencoded");
			assert.equal(sent.headers.accept, "application/json");
			assert.equal(sent.headers["x-rocx-submission"], "1");
			assert.equal(await tab.eval("window.stayed"), true, "no page was loaded");
			// Pending, until the answer is in.
			await tab.eval("document.querySelector('input').value = ''");
			await tab.type("input", "Slow");
			await tab.click("button[type=submit]");
			await tab.wait("document.querySelector('button[type=submit]').textContent === 'Joining…'", 3000);
			assert.equal(await tab.eval("document.querySelector('button[type=submit]').disabled"), true);
			assert.equal(await textOf(tab, ".typed"), "typed Slow", "what is on its way");
			assert.equal(await textOf(tab, ".welcome"), null, "the last result is the last submission's, which is pending");
			await until(() => release !== null);
			release();
			await tab.wait("document.querySelector('.welcome')?.textContent === 'Welcome, Slow'", 3000);
			assert.equal(await tab.eval("document.querySelector('button[type=submit]').textContent + ' ' + document.querySelector('button[type=submit]').disabled"), "Join false");
			// A refusal, sent with fetch.
			await tab.eval("document.querySelector('input').value = ''");
			await tab.type("input", "Al");
			await tab.click("button[type=submit]");
			await tab.wait("document.querySelector('.problem')?.textContent === 'Al is taken'", 3000);
			assert.equal(await textOf(tab, ".welcome"), null);
			assert.equal(await tab.eval("window.stayed"), true);
			// Cleared (a handler): no submission, and no flash either.
			await tab.click(".clear");
			await tab.wait("document.querySelector('.problem') === null");
			assert.equal(await textOf(tab, ".typed"), "nothing typed");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			// A form bound to its endpoint by use_action! alone (D-118, D-249): the runtime sends it as
			// the endpoint's submission, though nothing reads it and the app has no route table (which
			// would leave it to the browser, a load), and empties it once it succeeds (D-122).
			assert.match(await (await fetch(`${site.url}/`)).text(), /<form class="note" id="note" method="post" action="\/note">/, "without the runtime, a plain form");
			await tab.type(".note input", "first");
			await tab.click(".note button[type=submit]");
			await until(() => noted.length === 1);
			// Its kind, a field after it that names it (`form="note"`), goes with it, as the browser's would.
			assert.deepEqual(noted[0], { body: "note=first&kind=task", type: "application/x-www-form-urlencoded", submission: "1" });
			await tab.wait("document.querySelector('.note input').value === ''", 3000);
			assert.equal(await tab.eval("window.stayed"), true, "no page was loaded");
			// Its action, from a handler, sends its arg as JSON.
			await tab.click(".jot");
			await until(() => noted.length === 2);
			assert.deepEqual(noted[1], { body: '{"note":"jotted"}', type: "application/json", submission: "1" });
			// Refused, with nothing on the page to show it: the console says so.
			await tab.type(".note input", "refuse");
			await tab.click(".note button[type=submit]");
			await until(() => tab.console.some((line) => line.text.includes("a submission to /note was refused (409: no more notes), and nothing on the page reads it")));
			assert.equal(await tab.eval("window.stayed"), true);
			assert.deepEqual(tab.errors, []);
			// A redirect of the endpoint's own (as `Endpoint.respond!` gives the runtime one) is followed.
			await tab.eval("document.querySelector('input').value = ''");
			await tab.type("input", "Go");
			await tab.click("button[type=submit]");
			await tab.wait("location.pathname === '/next' && document.querySelector('.next') !== null", 3000);
			// A page with no flash shows no submission; a form a handler takes isn't the runtime's.
			const fresh = await strictTab();
			await fresh.goto(`${site.url}/`);
			await fresh.wait("window.ready", 3000);
			assert.equal(await textOf(fresh, ".typed"), "nothing typed");
			assert.equal(await textOf(fresh, ".problem"), null);
			const count = posted.length;
			await fresh.eval("document.querySelector('form').addEventListener('submit', (event) => event.preventDefault())");
			await fresh.click("button[type=submit]");
			await sleep(100);
			assert.equal(posted.length, count, "a submit a handler prevented is left alone");
			assert.deepEqual(fresh.errors, []);
		});
	});

	// ---- Solid Router's actions, createOptimistic and @solidjs/meta's head elements (D-054) ----

	test("actions (D-054): <Meta>, <Link> and <Style> in <head>, rendered by the server, kept by hydration strictly, following their holes, a later <Meta> in an earlier's place, gone with their part; a result reads again only the reads its answer names, or none, a handler's revalidate! its own; a 204 taken as a result is, every read read again; a form's fields given ahead of time in its URL's query; retry!; an optimistic value shown at once, held until its action is done, then the server's with no frame of the old, back at once when refused or with nothing sent, two update!s of it in one handler composing, two handlers' writes to it one guess until both are done; a form with a file and an action given a file's URL go as multipart, to a checked endpoint too (its form's fields, D-249), and an arg its rules don't write as JSON, said once on the console", async () => {
		server.tallies = { count: 0, other: 0 };
		const posted = [];
		const uploads = [];
		let release = null;
		let flaky = 0;
		const api = async (method, path, body, url, request) => {
			if (path === "/api/add") {
				const type = request.headers["content-type"] ?? "";
				const query = new URL(url, "http://here").searchParams;
				const fields = type.includes("json") ? JSON.parse(body) : Object.fromEntries([...query, ...new URLSearchParams(body)]);
				posted.push({ fields, type, url });
				if (fields.note === "slow") await new Promise((resolve) => (release = resolve));
				if (fields.note === "refuse") return { status: 409, body: "too many" };
				if (fields.note === "flaky" && flaky++ === 0) return { status: 503, body: "try again" };
				if (fields.note === "empty") return { status: 204, body: "" };
				server.tallies.count += Number(fields.by);
				server.tallies.other += 1;
				const headers = { "content-type": "application/json" };
				if (fields.note === "count-only") headers["x-rocx-revalidate"] = JSON.stringify(["/api/tally/count"]);
				if (fields.note === "nothing") headers["x-rocx-revalidate"] = "[]";
				return { status: 200, headers, body: JSON.stringify(server.tallies.count) };
			}
			if (path === "/api/upload" || path === "/api/upload/checked") {
				uploads.push({ path, type: request.headers["content-type"] ?? "", body });
				const name = /filename="([^"]*)"/.exec(body)?.[1] ?? "";
				return { status: 200, headers: { "content-type": "application/json" }, body: JSON.stringify(`${name} (${body.includes("PNG!") ? "its bytes" : "no bytes"})`) };
			}
			return null;
		};
		await withDocument({ app: "actions", api, pages: { "/": (render) => documentPage(render, "/") } }, async ({ site, server: rendering, asked }) => {
			const { html } = rendering.renderToString({ path: "/", answers: RENDERED });
			const heads = '<meta data-rocx property="og:type" content="website"><meta data-rocx name="description" content="First"><link data-rocx rel="canonical" href="/actions"><style data-rocx>.count { color: rgb(1, 2, 3) }</style><link data-rocx="preload" rel="preload" href="/rocx/app.wasm" as="fetch" crossorigin fetchpriority="low"></head>';
			assert.ok(html.includes(heads), `before </head>, in the order they ran, the page's description in the place of the layout's: ${html.slice(0, 600)}`);
			assert.match(html, /<p class="count"><!--x-->0<!--\/x--><\/p>/);
			const before = rendering.live();
			for (let i = 0; i < 10; i++) rendering.renderToString({ path: "/", answers: RENDERED });
			assert.equal(rendering.live(), before, "rendering it again leaves nothing allocated");
			const tab = await strictTab();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.ready", 3000);
			assert.deepEqual(tab.console, [], "hydrated strictly, the head elements as the server rendered them");
			assert.deepEqual(tab.errors, []);
			const head = () => tab.eval("[...document.head.querySelectorAll('[data-rocx]:not(title):not([data-rocx=preload])')].map((node) => node.outerHTML).join('')");
			const preload = '<link data-rocx="preload" rel="preload" href="/rocx/engine.wasm" as="fetch" crossorigin="" fetchpriority="low"><link data-rocx="preload" rel="preload" href="/rocx/app.wasm" as="fetch" crossorigin="" fetchpriority="low">';
			const preloads = () => tab.eval("[...document.head.querySelectorAll('[data-rocx=preload]')].map((node) => node.outerHTML).join('')");
			assert.equal(await preloads(), preload, "the server's preload of the wasm (D-228), passed over");
			assert.equal(await head(), '<meta data-rocx="" property="og:type" content="website"><meta data-rocx="" name="description" content="First"><link data-rocx="" rel="canonical" href="/actions"><style data-rocx="">.count { color: rgb(1, 2, 3) }</style>');
			assert.equal(await tab.eval("getComputedStyle(document.querySelector('.count')).color"), "rgb(1, 2, 3)");
			assert.equal(await tab.eval("window.ready.runtime.stats.patches"), 0, "hydrating patched nothing");
			await tab.click(".describe");
			await tab.wait("document.querySelector('meta[name=description]').content === 'Second'");
			assert.equal(await tab.eval("document.head.querySelectorAll('meta[name=description]').length"), 1);
			await tab.click(".less");
			await tab.wait("document.head.querySelector('link[rel=canonical]') === null");
			assert.equal(await tab.eval("document.head.querySelector('style[data-rocx]')"), null, "gone with their if's part");
			await tab.click(".less");
			await tab.wait("document.head.querySelector('style[data-rocx]') !== null");
			assert.equal(await head(), '<meta data-rocx="" property="og:type" content="website"><meta data-rocx="" name="description" content="Second"><link data-rocx="" rel="canonical" href="/actions"><style data-rocx="">.count { color: rgb(1, 2, 3) }</style>');
			assert.equal(await preloads(), preload, "the head's own elements changed, added and gone around it: the preload left be");

			// Revalidation: the reads a result's answer names (`x-rocx-revalidate`), none, or all.
			const reads = (from) => asked.slice(from).filter((url) => url.startsWith("/api/tally/"));
			let mark = asked.length;
			await tab.click(".count-only");
			await tab.wait("document.querySelector('.adds').textContent.includes('1/count-only:done')", 3000);
			assert.deepEqual(reads(mark), ["/api/tally/count"], "only the count read again");
			assert.equal(await textOf(tab, ".count"), "1");
			mark = asked.length;
			await tab.click(".nothing");
			await tab.wait("document.querySelector('.adds').textContent.includes('1/nothing:done')", 3000);
			await sleep(100);
			assert.deepEqual(reads(mark), [], "[]: nothing read again");
			assert.equal(await textOf(tab, ".count"), "1", "the count, not read again, as it was");
			mark = asked.length;
			await tab.click(".read-other");
			await tab.wait(`document.querySelector('.other').textContent === '${server.tallies.other}'`, 3000);
			assert.deepEqual(reads(mark), ["/api/tally/other"], "a handler's revalidate!: its own");
			// A form whose `by` was given ahead of time, in its URL's query (a plain query URL, as
			// `with_query` writes it): read before its own fields, its submissions the endpoint's.
			mark = asked.length;
			await tab.click(".with button");
			await tab.wait("document.querySelector('.adds').textContent.includes('5/formed:done')", 3000);
			assert.deepEqual(posted.at(-1), { fields: { by: "5", note: "formed" }, type: "application/x-www-form-urlencoded", url: "/api/add?by=5" });
			assert.deepEqual(reads(mark).sort(), ["/api/tally/count", "/api/tally/other"], "no header: every read");
			assert.equal(await textOf(tab, ".count"), "7");
			// Tried again: the same submission, pending again, then done.
			await tab.click(".flaky");
			await tab.wait("document.querySelector('.adds').textContent.includes('2/flaky:refused')", 3000);
			await tab.click(".retry");
			await tab.wait("document.querySelector('.adds').textContent.includes('2/flaky:done')", 3000);
			assert.equal((await textOf(tab, ".adds")).match(/2\/flaky/g).length, 1, "the same submission, sent again");
			assert.equal(await textOf(tab, ".count"), "9");
			// Answered with nothing (a 204): taken, as any 2xx is, so every read is read again; no refusal.
			mark = asked.length;
			await tab.click(".empty");
			await tab.wait("document.querySelector('.adds').textContent.includes('3/empty:done')", 3000);
			assert.deepEqual(reads(mark).sort(), ["/api/tally/count", "/api/tally/other"], "a 204: every read, as a result's");

			// An optimistic value: at once, held while its action is on its way, then the server's.
			await tab.eval("window.counts = []; new MutationObserver(() => window.counts.push(document.querySelector('.count').textContent)).observe(document.querySelector('.count'), { subtree: true, characterData: true, childList: true })");
			await tab.click(".optimistic");
			await tab.wait("document.querySelector('.count').textContent === '19'", 1000);
			await until(() => release !== null);
			await sleep(150);
			assert.equal(await textOf(tab, ".count"), "19", "held while the action is on its way");
			assert.ok((await textOf(tab, ".adds")).includes("10/slow:pending"));
			release();
			await tab.wait("document.querySelector('.adds').textContent.includes('10/slow:done')", 3000);
			assert.equal(await textOf(tab, ".count"), "19", "the server's, which has it");
			assert.ok(!(await tab.eval("window.counts")).includes("9"), "never the old value in between");
			// Refused: back to the server's at once, the refusal its submission's.
			await tab.click(".refused");
			await tab.wait("document.querySelector('.adds').textContent.includes('100/refuse:refused')", 3000);
			assert.equal(await textOf(tab, ".count"), "19");
			assert.ok((await tab.eval("window.counts")).includes("119"), "shown while it was on its way");
			// A write with nothing sent: undone at once.
			await tab.eval("window.counts = []");
			await tab.click(".write-only");
			await sleep(100);
			assert.equal(await textOf(tab, ".count"), "19");
			// Two updates of it in one handler (D-094): the second given what the first wrote.
			await tab.click(".twice");
			await tab.wait("document.querySelector('.adds').textContent.includes('20/twice:done')", 3000);
			assert.equal(await textOf(tab, ".count"), "39");
			const twice = await tab.eval("window.counts");
			assert.ok(twice.includes("39") && !twice.includes("29"), `shown at once as both updates leave it: ${twice}`);
			// Two handlers' writes to it while the first's action is on its way, the second's refused: one
			// guess, as Solid 2.0 entangles writes to one value (its RULES-DERIVED's D-33). The refusal
			// doesn't put the first's write back alone; the latest shows until both are done, then the
			// server's.
			const times = (text) => (document.querySelector(".adds").textContent.match(new RegExp(text, "g")) ?? []).length;
			await tab.eval(`window.times = ${times.toString()}; window.counts = []`);
			release = null;
			await tab.click(".optimistic");
			await tab.wait("document.querySelector('.count').textContent === '49'", 1000);
			await until(() => release !== null);
			await tab.click(".refused");
			await tab.wait("window.times('100/refuse:refused') === 2", 3000);
			await sleep(100);
			assert.equal(await textOf(tab, ".count"), "149", "the refused one's write still shows while the other is on its way");
			release();
			await tab.wait("window.times('10/slow:done') === 2", 3000);
			assert.equal(await textOf(tab, ".count"), "49", "then the server's, which has the first");
			assert.deepEqual(await tab.eval("window.counts"), ["49", "149", "49"], "never the first's write alone, nor the old value");

			// A form with a file goes as the browser sends one; so does an action given a file's URL.
			await tab.eval("const files = new DataTransfer(); files.items.add(new File(['PNG!'], 'sea.png', { type: 'image/png' })); document.querySelector('.files input[type=file]').files = files.files");
			await tab.click(".files button");
			await tab.wait("document.querySelector('.uploaded').textContent === 'sea.png (its bytes)'", 3000);
			assert.match(uploads.at(-1).type, /^multipart\/form-data; boundary=/);
			assert.match(uploads.at(-1).body, /name="title"\r\n\r\nSea\r\n/);
			await tab.eval("const file = new File(['PNG!'], 'drop.png', { type: 'image/png' }); window.dropped = URL.createObjectURL(file); window.ready.runtime.files.set(window.dropped, file)");
			await tab.type(".file-url", await tab.eval("window.dropped"));
			await tab.click(".send-file");
			await tab.wait("document.querySelector('.uploaded').textContent === 'drop.png (its bytes)'", 3000);
			assert.match(uploads.at(-1).type, /^multipart\/form-data; boundary=/);
			assert.match(uploads.at(-1).body, /name="title"\r\n\r\nDropped\r\n/);
			// To a checked endpoint, whose arg goes as its form's fields (D-249): the file's URL as the file.
			await tab.click(".send-checked-file");
			await tab.wait("document.querySelector('.checked-uploaded').textContent === 'drop.png (its bytes)'", 3000);
			assert.equal(uploads.at(-1).path, "/api/upload/checked");
			assert.match(uploads.at(-1).type, /^multipart\/form-data; boundary=/);
			assert.match(uploads.at(-1).body, /name="title"\r\n\r\nChecked\r\n/);
			assert.match(uploads.at(-1).body, /name="photo"; filename="drop\.png"\r\ncontent-type: image\/png\r\n\r\nPNG!\r\n/);
			assert.deepEqual(tab.console, []);
			// One its rules don't write goes as JSON (its file with it, as an action's JSON does), which the
			// server reads by the same rules; the console says why, once for the endpoint.
			const unwritten = "rocx: POST /api/upload/checked's arg went as JSON, as its rules don't write it as their form's fields: Unwritten (D-249)";
			for (const time of [1, 2]) {
				const before = uploads.length;
				await tab.click(".send-unwritten-file");
				await until(() => uploads.length === before + 1);
				assert.equal(uploads.at(-1).path, "/api/upload/checked");
				assert.match(uploads.at(-1).type, /^multipart\/form-data; boundary=/, `sent ${time}`);
				assert.match(uploads.at(-1).body, /name="title"\r\n\r\n\r\n/);
				assert.match(uploads.at(-1).body, /filename="drop\.png"\r\ncontent-type: image\/png\r\n\r\nPNG!\r\n/);
			}
			await until(() => tab.console.length > 0);
			await sleep(100);
			assert.deepEqual(tab.console, [{ type: "warning", text: unwritten }]);
			assert.deepEqual(tab.errors, []);
		});
	});

	// ---- Drag and drop (D-029), actions and optimistic values (D-030), moves (D-031) ----

	test("a planner: a card dragged to another day (the browser's own drag in Chromium, the DOM's drag events in Gecko) moves at once, before the slow endpoint answers, and stays while it is on its way and while the board is read again (is_pending! then), then is the server's, never showing where it was; two on their way at once, each on its own, the refused one back where it was, its refusal readable; cards glide between days (none with less motion asked for); a list with no drop handler takes no drop; each move a guess of an optimistic store (D-181), so another's move of a card nobody guesses, read again while a guess is on its way, shows at once under it, a card added and refused goes at once while a move stays on its way, and a card added or removed shows at once; a link's click taken over; hydrated strictly, rendered by the browser's build byte for byte, nothing left allocated", async () => {
		const server = await Engine.load(readFileSync(join(out, "planner-server.wasm")), { over });
		/** The server's board: a day holds two cards at most. */
		let board = [
			{ id: "a", title: "Alpha", day: "mon" },
			{ id: "b", title: "Beta", day: "mon" },
			{ id: "c", title: "Gamma", day: "tue" },
			{ id: "d", title: "Delta", day: "wed" },
		];
		const answered = (cards) => [["GET /api/board", "", JSON.stringify(json(cards))]];
		const { html } = server.renderToString({ path: "/", answers: answered(board) });
		assert.match(html, /<li class="card" draggable="true"><!--x-->Alpha<!--\/x--><\/li>/, "the server writes nothing for a handler, a key or a move");
		const client = await Engine.load(readFileSync(join(out, "planner.wasm")), { over });
		assert.equal(client.renderToString({ path: "/", answers: answered(board) }).html, html, "the browser's build renders the page byte for byte: nothing optimistic on the server");
		// The scripted server: each move waits until the test lets it be answered (`release`), and is
		// refused if its day is full; a read of the board may be held too (`holding`).
		const posted = [];
		const reads = [];
		let holding = null;
		const api = async (method, path, body, url, request) => {
			if (path === "/api/board") {
				const read = { at: posted.length };
				reads.push(read);
				if (holding) await holding;
				return json(board);
			}
			if (!["/api/move", "/api/add", "/api/remove"].includes(path)) return null;
			const move = { path, body: JSON.parse(body), headers: request.headers, answered: false, refuse: false };
			posted.push(move);
			await new Promise((resolve) => (move.release = resolve));
			move.answered = true;
			// An add (refused when the test says so) or a remove.
			if (path === "/api/add") {
				if (move.refuse) return { status: 409, body: "no room" };
				board = [...board.filter((each) => each.id !== move.body.id), move.body];
				return json("added");
			}
			if (path === "/api/remove") {
				board = board.filter((each) => each.id !== move.body.card);
				return json("removed");
			}
			const { card, day } = move.body;
			if (board.filter((each) => each.day === day && each.id !== card).length >= 2) return { status: 409, body: `${day} is full` };
			board = board.map((each) => (each.id === card ? { ...each, day } : each));
			return json("moved");
		};
		const page = `<!doctype html><html><head><style>.days { display: flex; gap: 24px } .day { width: 160px; min-height: 120px; margin: 0; padding: 8px; list-style: none } .card { height: 24px; margin: 4px 0 } .tray { min-height: 40px }</style></head><body><div id="app">${html}${Engine.answersScript(answered(board))}</div>
<script type="module">
import { Engine } from "/engine.js";
// What each day shows, each time the page changes: an old value showing again would be in it.
window.seen = [];
const days = () => [...document.querySelectorAll(".day")].map((day) => day.dataset.day + ":" + [...day.querySelectorAll(".card:not([inert])")].map((card) => card.textContent).join(",")).join(" ");
new MutationObserver(() => { const now = days(); if (window.seen.at(-1) !== now) window.seen.push(now); }).observe(document.getElementById("app"), { subtree: true, childList: true, characterData: true });
// Where the drag is, as the page's own listener sees it after the runtime's: accepted or not.
document.addEventListener("dragover", (event) => { window.over = { day: event.target.closest(".day")?.dataset.day ?? event.target.closest("ul")?.className, prevented: event.defaultPrevented, effect: event.dataTransfer.dropEffect }; });
window.drops = 0;
document.addEventListener("drop", () => window.drops++);
// Its glides held while the test looks at the cards on their way (HOLD_ANIMATIONS).
${HOLD_ANIMATIONS}
window.runtime = await Engine.load(fetch("/planner.wasm"), { over: fetch("/engine.wasm") });
try {
	window.runtime.hydrate(document.getElementById("app"), { strict: true });
} catch (error) {
	window.problem = error.message;
}
window.hydrated = true;
</script></body></html>`;
		const dir = mkdtempSync(join(tmpdir(), "rocx-planner-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		cpSync(join(out, "planner.wasm"), join(dir, "planner.wasm"));
		const site = await serve(dir, (path) => (path === "/" ? page : null), api);
		try {
			const tab = await browser.page();
			await tab.setViewport({ width: 1000, height: 800 });
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			assert.equal(await tab.eval("window.problem ?? null"), null, "hydrated strictly: the board came with the page");
			assert.deepEqual(reads, [], "nothing asked");
			const day = (name) => tab.eval(`[...document.querySelectorAll('.day[data-day=${name}] .card:not([inert])')].map((card) => card.textContent)`);
			const card = (title) => `[...document.querySelectorAll('.card')].find((card) => card.textContent === ${JSON.stringify(title)} && !card.closest('[inert]'))`;
			const glidingNow = (title) => `((${card(title)})?.getAnimations().filter((animation) => animation.effect.getKeyframes()[0]?.translate).length ?? -1)`;
			const gliding = (title) => tab.eval(glidingNow(title));
			const centerOf = (title) => tab.eval(`(() => { const r = (${card(title)}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
			/** The `n`th request the scripted server was sent (from 1), once it is there: a card shows
			 * where it was dropped at once, and its request reaches the server a moment after. */
			const sent = async (n) => {
				await until(() => posted.length >= n, 3000, `request ${n} at the server (${posted.length} there)`);
				return posted[n - 1];
			};
			const { hold, letGo } = transitionsOf(tab);

			// A drag from Monday, over Tuesday's card (a child of Tuesday's list), and Tuesday itself.
			await tab.drag(".day[data-day=mon] .card", [".day[data-day=tue]", await centerOf("Gamma")], { drop: false });
			assert.equal(await tab.eval("document.querySelector('.over')?.dataset.day ?? null"), "tue", "over Tuesday, its card included: its dragenter ran once, and no dragleave");
			assert.deepEqual(await tab.eval("window.over"), { day: "tue", prevented: true, effect: "move" }, "a drop target: its dragover's default prevented, a move");
			assert.equal(await tab.eval(`(${card("Alpha")}).classList.contains('dragged')`), true, "dragstart ran");
			await hold();
			await tab.finish();
			// Moved at once, while the server hasn't answered.
			await tab.wait(`${card("Alpha")}?.closest('.day').dataset.day === 'tue'`, 2000);
			assert.deepEqual(await day("mon"), ["Beta"]);
			assert.deepEqual(await day("tue"), ["Alpha", "Gamma"], "in the board's order");
			await sent(1);
			assert.equal(posted.length, 1);
			assert.equal(posted[0].answered, false, "optimistic: the server hasn't answered");
			assert.deepEqual(posted[0].body, { card: "a", day: "tue" }, "the action's arg, as JSON");
			assert.equal(posted[0].headers["content-type"], "application/json");
			assert.equal(posted[0].headers.accept, "application/json");
			assert.equal(posted[0].headers["x-rocx-submission"], "1");
			assert.equal(await textOf(tab, ".pending"), "1 on their way");
			assert.equal(await tab.eval("document.querySelector('.days').classList.contains('stale')"), false, "the board isn't being read again yet: a move on its way is no refresh");
			assert.equal(await tab.eval("document.querySelector('.over')"), null, "the drop left Tuesday: dragleave ran");
			assert.equal(await tab.eval("document.querySelector('.dragged')"), null);
			assert.equal(await gliding("Alpha"), 1, "the card glides from Monday to Tuesday");
			assert.equal(await gliding("Beta"), 1, "Beta, below it on Monday, glides up into its place");
			assert.equal(await gliding("Gamma"), 1, "Gamma, below it on Tuesday now, glides down");
			await letGo();
			// Answered: still on its way while the board is read again (held), then the server's.
			let releaseRead;
			holding = new Promise((resolve) => (releaseRead = resolve));
			posted[0].release();
			await until(() => reads.length === 1, 2000, "the board read again");
			await sleep(50);
			assert.deepEqual(await day("tue"), ["Alpha", "Gamma"], "kept while the board is read again");
			assert.equal(await textOf(tab, ".pending"), "1 on their way", "on its way until the page's reads are in");
			assert.equal(await tab.eval("document.querySelector('.days').classList.contains('stale')"), true, "is_pending! of the board while it is read again");
			releaseRead();
			holding = null;
			await tab.wait("document.querySelector('.pending').textContent === '0 on their way'", 2000);
			assert.deepEqual(await day("tue"), ["Alpha", "Gamma"], "the server's board now");
			assert.equal(await tab.eval("document.querySelector('.days').classList.contains('stale')"), false, "and not pending any more");
			assert.deepEqual(await day("mon"), ["Beta"]);
			const seen = await tab.eval("window.seen");
			const moved = seen.findIndex((shown) => /tue:[^ ]*Alpha/.test(shown));
			assert.ok(moved >= 0, "Alpha showed on Tuesday");
			assert.deepEqual(seen.slice(moved).filter((shown) => /mon:[^ ]*Alpha/.test(shown)), [], "and never on Monday again: no flicker of the old board");

			// Two at once: Beta to Wednesday (room for it), then Gamma too (full by then): each its own.
			await tab.drag(`.day[data-day=mon] .card`, ".day[data-day=wed]");
			await tab.wait(`${card("Beta")}?.closest('.day').dataset.day === 'wed'`, 2000);
			await tab.drag(".day[data-day=tue] .card:last-child", ".day[data-day=wed]");
			await tab.wait(`${card("Gamma")}?.closest('.day').dataset.day === 'wed'`, 2000);
			assert.deepEqual(await day("wed"), ["Beta", "Gamma", "Delta"], "both shown at once");
			assert.equal(await textOf(tab, ".pending"), "2 on their way");
			await sent(3);
			assert.equal(posted.length, 3);
			posted[1].release();
			await tab.wait("document.querySelector('.pending').textContent === '1 on their way'", 2000);
			assert.deepEqual(await day("wed"), ["Beta", "Gamma", "Delta"], "Gamma, still on its way, still shown on the server's board");
			// Refused: Gamma glides back as the refusal shows (its glide held while it is looked at).
			await hold();
			posted[2].release();
			await tab.wait(`document.querySelector('.refused .why')?.textContent === 'wed is full' && ${glidingNow("Gamma")} === 1`, 2000).catch(async (error) => {
				throw new Error(`refused, Gamma glides back: ${await textOf(tab, ".refused")}, ${await gliding("Gamma")} glides (${error.message})`);
			});
			await letGo();
			assert.deepEqual(await day("wed"), ["Beta", "Delta"], "refused: back where the server has it");
			assert.deepEqual(await day("tue"), ["Alpha", "Gamma"]);
			assert.equal(await textOf(tab, ".pending"), "0 on their way");
			await tab.click(".dismiss");
			await tab.wait("document.querySelector('.refused') === null");

			// The tray has no drop handler: a drag over it isn't accepted, and its drop never comes.
			const before = posted.length;
			const drops = await tab.eval("window.drops");
			await tab.drag(".day[data-day=wed] .card:last-child", ".tray");
			assert.deepEqual(await tab.eval("({ day: window.over.day, prevented: window.over.prevented })"), { day: "tray", prevented: false }, "its dragover's default isn't prevented");
			assert.equal(await textOf(tab, ".note"), "over the tray", "its dragenter ran");
			await sleep(50);
			assert.equal(await tab.eval("window.drops"), drops, "no drop event: the browser saw no drop target");
			assert.equal(posted.length, before);
			assert.equal(await tab.eval("document.querySelector('.dragged')"), null, "dragend ran");

			// With less motion asked for, nothing glides.
			await tab.wait("document.getAnimations().length === 0", 3000);
			await tab.emulateMedia({ reducedMotion: "reduce" });
			const reduced = posted.length;
			await tab.drag(".day[data-day=wed] .card:last-child", ".day[data-day=mon]");
			await tab.wait(`${card("Delta")}?.closest('.day').dataset.day === 'mon'`, 2000);
			assert.equal(await tab.eval("document.getAnimations().length"), 0);
			(await sent(reduced + 1)).release();
			await tab.wait("document.querySelector('.pending').textContent === '0 on their way'", 2000);
			await tab.emulateMedia({ reducedMotion: null });

			// Moving a card there and back leaves nothing allocated behind.
			await tab.wait("document.getAnimations().length === 0", 3000);
			const settled = await tab.eval("window.runtime.live()");
			for (const [from, to] of [["mon", "wed"], ["wed", "mon"]]) {
				const moves = posted.length;
				await tab.drag(`.day[data-day=${from}] .card:last-child`, `.day[data-day=${to}]`);
				await tab.wait(`${card("Delta")}?.closest('.day').dataset.day === '${to}'`, 2000);
				(await sent(moves + 1)).release();
				await tab.wait("document.querySelector('.pending').textContent === '0 on their way'", 2000);
				// Landed before it is taken back: the drag reads where the card is a round trip of the
				// protocol before it presses it, and a card still gliding has gone on by then (on a slower
				// machine it had: the press missed it, still over Monday, and no drag started).
				await tab.wait("document.getAnimations().length === 0", 3000);
			}
			await tab.wait("document.getAnimations().length === 0", 3000);
			assert.equal(await tab.eval("window.runtime.live()"), settled, "the rows that moved, and the reads read again, let go of");

			// Another's change shows while a guess is on its way (D-181): Delta to Wednesday and Gamma to
			// Monday at once, and meanwhile someone else moves Beta on the server. Gamma's answer has the
			// board read again: Beta glides to where the server has it, Gamma is the server's, and Delta,
			// still on its way, stays where it was dropped. Then a card added and refused while Delta is
			// still on its way goes at once, and Delta stays.
			const markMoves = await tab.eval("window.seen.length");
			const moves = posted.length;
			await tab.drag(".day[data-day=mon] .card", ".day[data-day=wed]");
			await tab.wait(`${card("Delta")}?.closest('.day').dataset.day === 'wed'`, 2000);
			const toWednesday = await sent(moves + 1);
			await tab.drag(".day[data-day=tue] .card:last-child", ".day[data-day=mon]");
			await tab.wait(`${card("Gamma")}?.closest('.day').dataset.day === 'mon'`, 2000);
			assert.equal(await textOf(tab, ".pending"), "2 on their way");
			const toMonday = await sent(moves + 2);
			assert.deepEqual(toMonday.body, { card: "c", day: "mon" });
			await tab.wait("document.getAnimations().length === 0", 3000);
			board = board.map((each) => (each.id === "b" ? { ...each, day: "tue" } : each));
			await hold();
			toMonday.release();
			await tab.wait(`document.querySelector('.pending').textContent === '1 on their way' && ${card("Beta")}?.closest('.day').dataset.day === 'tue' && ${glidingNow("Beta")} === 1`, 2000).catch(async (error) => {
				throw new Error(`another's move shows, gliding: ${await textOf(tab, ".pending")}, ${JSON.stringify(await tab.eval("window.seen.slice(-3)"))}, ${await gliding("Beta")} glides (${error.message})`);
			});
			await letGo();
			assert.deepEqual(await day("tue"), ["Alpha", "Beta"], "someone else's move of a card nobody guesses, read again, shows at once");
			assert.deepEqual(await day("mon"), ["Gamma"], "Gamma's answer in: the server's");
			assert.deepEqual(await day("wed"), ["Delta"], "Delta, still on its way, where it was dropped");
			const refusedAdd = posted.length;
			await tab.click(".add");
			await tab.wait(`${card("Epsilon")}?.closest('.day').dataset.day === 'mon'`, 2000);
			const refused = await sent(refusedAdd + 1);
			assert.deepEqual(refused.body, { id: "e", title: "Epsilon", day: "mon" }, "added at once, the server not answering yet");
			refused.refuse = true;
			refused.release();
			await tab.wait(`${card("Epsilon")} === undefined`, 2000);
			assert.equal(await textOf(tab, ".add-refused"), "no room", "its refusal readable");
			assert.deepEqual(await day("mon"), ["Gamma"], "refused: gone at once");
			assert.deepEqual(await day("wed"), ["Delta"], "while Delta, on its way, stays");
			assert.equal(await textOf(tab, ".pending"), "1 on their way");
			toWednesday.release();
			await tab.wait("document.querySelector('.pending').textContent === '0 on their way'", 2000);
			assert.deepEqual(await day("wed"), ["Delta"], "the server's");
			const movesSeen = (await tab.eval("window.seen")).slice(markMoves);
			const droppedAt = movesSeen.findIndex((shown) => /wed:[^ ]*Delta/.test(shown));
			assert.ok(droppedAt >= 0, "Delta showed on Wednesday");
			assert.deepEqual(movesSeen.slice(droppedAt).filter((shown) => /mon:[^ ]*Delta/.test(shown)), [], "and never on Monday again, while Gamma's answer and the board came in");

			// A card added shows at once, after the board's, and stays once the server has it; removed,
			// it goes at once and stays gone (each a guess).
			await tab.wait("document.getAnimations().length === 0", 3000);
			const beforeAdds = await tab.eval("window.runtime.live()");
			const markAdd = await tab.eval("window.seen.length");
			let readsSoFar = reads.length;
			const adds = posted.length;
			await tab.click(".add");
			await tab.wait(`${card("Epsilon")}?.closest('.day').dataset.day === 'mon'`, 2000);
			assert.deepEqual(await day("mon"), ["Gamma", "Epsilon"], "added at once");
			const added = await sent(adds + 1);
			assert.equal(added.answered, false, "optimistic: the server hasn't answered");
			assert.deepEqual(added.body, { id: "e", title: "Epsilon", day: "mon" });
			added.release();
			await until(() => reads.length === readsSoFar + 1, 2000, "the board read again after the add");
			await sleep(100);
			assert.deepEqual(await day("mon"), ["Gamma", "Epsilon"], "the server's, with the card added");
			const markRemove = await tab.eval("window.seen.length");
			readsSoFar = reads.length;
			const removes = posted.length;
			await tab.click(".remove");
			await tab.wait(`${card("Epsilon")} === undefined`, 2000);
			assert.deepEqual(await day("mon"), ["Gamma"], "removed at once");
			const removed = await sent(removes + 1);
			assert.equal(removed.answered, false, "before the server answers");
			assert.deepEqual(removed.body, { card: "e" });
			removed.release();
			await until(() => reads.length === readsSoFar + 1, 2000, "the board read again after the remove");
			await sleep(100);
			assert.deepEqual(await day("mon"), ["Gamma"], "the server's, without it");
			const addsSeen = await tab.eval("window.seen");
			const mondays = (from, to) => addsSeen.slice(from, to).map((shown) => shown.split(" ")[0]);
			assert.deepEqual([...new Set(mondays(markAdd, markRemove))], ["mon:Gamma,Epsilon"], "the card added never went while the server took it");
			assert.deepEqual([...new Set(mondays(markRemove))], ["mon:Gamma"], "the card removed never came back");
			await tab.wait("document.getAnimations().length === 0", 3000);
			assert.equal(await tab.eval("window.runtime.live()"), beforeAdds, "the guesses let go of with their submissions");

			// `.prevent`: the link's click is the page's.
			await tab.click(".elsewhere");
			await tab.wait("document.querySelector('.note').textContent === \"the page's\"", 2000);
			assert.equal(await tab.eval("location.pathname"), "/");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("a card gliding is no place the browser keeps still: the page scrolled to the planner's days, a card that glides there, partway, and then a change of the page leave the page where it was (Gecko's scroll anchoring followed a gliding card's transform, so the page scrolled by however far its glide had gone, and the next change's glides started that far off)", async () => {
		const server = await Engine.load(readFileSync(join(out, "planner-server.wasm")), { over });
		let board = [
			{ id: "a", title: "Alpha", day: "mon" },
			{ id: "b", title: "Beta", day: "mon" },
			{ id: "c", title: "Gamma", day: "tue" },
			{ id: "d", title: "Delta", day: "wed" },
		];
		const answered = (cards) => [["GET /api/board", "", JSON.stringify(json(cards))]];
		const { html } = server.renderToString({ path: "/", answers: answered(board) });
		// The scripted server: a move or an add waits until the test lets it be answered.
		const posted = [];
		const api = async (method, path, body) => {
			if (path === "/api/board") return json(board);
			if (!["/api/move", "/api/add"].includes(path)) return null;
			const sent = { path, body: JSON.parse(body) };
			posted.push(sent);
			await new Promise((resolve) => (sent.release = resolve));
			if (path === "/api/add") board = [...board, sent.body];
			else board = board.map((each) => (each.id === sent.body.card ? { ...each, day: sent.body.day } : each));
			return json(path === "/api/add" ? "added" : "moved");
		};
		// The planner between two tall blocks, so the page scrolls to it, as the site's components page
		// does to its planner.
		const page = `<!doctype html><html><head><style>.days { display: flex; gap: 24px } .day { width: 160px; min-height: 120px; margin: 0; padding: 8px; list-style: none } .card { height: 24px; margin: 4px 0 } .tall { height: 1500px }</style></head><body><div class="tall"></div><div id="app">${html}${Engine.answersScript(answered(board))}</div><div class="tall"></div>
<script type="module">
import { Engine } from "/engine.js";
${HOLD_ANIMATIONS}
window.runtime = await Engine.load(fetch("/planner.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"), { strict: true });
window.hydrated = true;
</script></body></html>`;
		const dir = mkdtempSync(join(tmpdir(), "rocx-planner-anchor-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		cpSync(join(out, "planner.wasm"), join(dir, "planner.wasm"));
		const site = await serve(dir, (path) => (path === "/" ? page : null), api);
		try {
			const tab = await browser.page();
			await tab.setViewport({ width: 1000, height: 800 });
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			const { hold } = transitionsOf(tab);
			const frames = (n) => tab.eval(`new Promise((resolve) => { let left = ${n}; const next = () => (--left > 0 ? requestAnimationFrame(next) : resolve()); requestAnimationFrame(next); })`);
			// The page's top 2 px into the days: Monday's first card is the first thing wholly in sight,
			// what a browser's scroll anchoring would keep still as the page changes.
			const toDays = () => tab.eval("scrollTo(0, Math.round(document.querySelector('.days').getBoundingClientRect().top + scrollY + 2))");
			// Alpha to Wednesday, its glides held where they start: Beta, under it on Monday, glides up into
			// its place, and is Monday's first card now.
			await hold();
			await tab.drag(".day[data-day=mon] .card", ".day[data-day=wed]");
			await tab.wait("[...document.querySelectorAll('.day[data-day=wed] .card')].map((card) => card.textContent).join() === 'Alpha,Delta'", 2000);
			await until(() => posted.length === 1, 2000, "the move at the server");
			await toDays();
			await frames(2);
			const beta = "[...document.querySelectorAll('.card')].find((card) => card.textContent === 'Beta')";
			assert.equal(await tab.eval(`${beta}.getAnimations().length`), 1, "Beta glides");
			const scrolled = await tab.eval("scrollY");
			// Its glide partway (half its time), then a change of the page: a card added on Monday.
			await tab.eval("for (const animation of window.held) animation.currentTime = 300");
			await frames(2);
			// Clicked where it is, without scrolling to it as a pointer's click would.
			await tab.eval("document.querySelector('.add').click()");
			await tab.wait("[...document.querySelectorAll('.day[data-day=mon] .card')].map((card) => card.textContent).join() === 'Beta,Epsilon'", 2000);
			await frames(2);
			assert.equal(await tab.eval("scrollY"), scrolled, "the page where it was, Beta partway along its glide");
			assert.equal(await tab.eval(`${beta}.style.overflowAnchor`), "none", "while it glides");
			await until(() => posted.length === 2, 2000, "the add at the server");
			await tab.eval("window.letGo()");
			for (const sent of posted) sent.release();
			await tab.wait("document.querySelector('.pending').textContent === '0 on their way' && document.getAnimations().length === 0", 3000);
			// And anchors again once its glide is over: as the glide's `finished` settles, which may come a
			// frame after it has left document.getAnimations().
			await tab.wait(`${beta}.style.overflowAnchor === ''`, 2000);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	test("a row flying in or out is no place the browser keeps still either: the page scrolled to a row, the row dropped, its flight out partway, and then a change of the page below leave the page where it was, as do a row that comes, the page scrolled to it as it flies in, partway, and a change below; each anchors again, its own overflow-anchor back, once its flight is over, and one that flies in and glides at once only once both are (Gecko's scroll anchoring followed a flying row's transform, so the page scrolled by however far the row had flown)", async () => {
		const wasm = readFileSync(join(out, "flights.wasm"));
		const server = await Engine.load(wasm, { over });
		const { html } = server.renderToString({ path: "/" });
		// The rows between two tall blocks, so the page scrolls to them.
		const page = `<!doctype html><html><head><style>.tall { height: 1500px }</style></head><body><div class="tall"></div><div id="app">${html}</div><div class="tall"></div>
<script type="module">
import { Engine } from "/engine.js";
${HOLD_ANIMATIONS}
window.runtime = await Engine.load(fetch("/flights.wasm"), { over: fetch("/engine.wasm") });
window.runtime.hydrate(document.getElementById("app"), { strict: true });
window.hydrated = true;
</script></body></html>`;
		const dir = mkdtempSync(join(tmpdir(), "rocx-flights-"));
		cpSync(join(web, "engine.js"), join(dir, "engine.js"));
		writeFileSync(join(dir, "flights.wasm"), wasm);
		const site = await serve(dir, (path) => (path === "/" ? page : null));
		try {
			const tab = await browser.page();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.hydrated === true", 3000);
			const { hold, letGo } = transitionsOf(tab);
			const frames = (n) => tab.eval(`new Promise((resolve) => { let left = ${n}; const next = () => (--left > 0 ? requestAnimationFrame(next) : resolve()); requestAnimationFrame(next); })`);
			const row = (list, text) => `[...document.querySelectorAll('.${list} li')].find((row) => row.textContent === '${text}')`;
			// The page's top 2 px above a row, where it is or where it is seen, whichever is higher: the
			// row is the first thing wholly in sight (60 px of nothing above it), what a browser's scroll
			// anchoring would keep still as the page changes.
			const toRow = (text) => tab.eval(`(() => { const row = ${row("rows", text)}; scrollTo(0, Math.min(row.offsetTop, Math.round(row.getBoundingClientRect().top + scrollY)) - 2); })()`);
			// Clicked where it is, without scrolling to it as a pointer's click would; then 100 px more
			// below the rows.
			const click = (name) => tab.eval(`document.querySelector('.${name}').click()`);
			const growBelow = async () => {
				const height = await tab.eval("document.querySelector('.below').offsetHeight");
				await click("grow");
				await tab.wait(`document.querySelector('.below').offsetHeight === ${height + 100}`, 2000);
				await frames(2);
			};

			// The page at row a, then a dropped: it flies out, held where it starts, then partway.
			await toRow("a");
			await frames(2);
			const atA = await tab.eval("scrollY");
			await hold();
			await click("drop");
			await tab.wait(`${row("rows", "a")}.hasAttribute('inert')`, 2000);
			assert.equal(await tab.eval(`${row("rows", "a")}.getAnimations().length`), 1, "a flies out");
			await tab.eval("for (const animation of window.held) animation.currentTime = 500");
			await frames(2);
			await growBelow();
			assert.equal(await tab.eval("scrollY"), atA, "the page where it was, a halfway out");
			assert.equal(await tab.eval(`${row("rows", "a")}.style.overflowAnchor`), "none", "while it flies out");
			await letGo();
			await tab.wait(`${row("rows", "a")} === undefined && document.getAnimations().length === 0`, 3000);

			// A row that comes first, held where it starts (40 px below its place), the page scrolled to
			// it, then its flight in partway.
			await hold();
			await click("first");
			await tab.wait(`${row("rows", "n0")} !== undefined`, 2000);
			assert.equal(await tab.eval(`${row("rows", "n0")}.getAnimations().length`), 1, "n0 flies in");
			await toRow("n0");
			await frames(2);
			const atN0 = await tab.eval("scrollY");
			await tab.eval("for (const animation of window.held) animation.currentTime = 500");
			await frames(2);
			await growBelow();
			assert.equal(await tab.eval("scrollY"), atN0, "the page where it was, n0 halfway in");
			assert.equal(await tab.eval(`${row("rows", "n0")}.style.overflowAnchor`), "none", "while it flies in");
			// Its own overflow-anchor back once its flight is over: as the animation's `finished` settles,
			// which may come a frame after it has left document.getAnimations().
			await letGo();
			await tab.wait(`document.getAnimations().length === 0 && ${row("rows", "n0")}.style.overflowAnchor === 'auto'`, 3000);

			// A row that flies in and, pushed down by another that comes above it, glides too: no anchor
			// until both are over, whichever ends first.
			await hold();
			await click("both-first");
			await click("both-first");
			await tab.wait("document.querySelectorAll('.both li').length === 3", 2000);
			const m1 = row("both", "m1");
			assert.deepEqual(await tab.eval(`${m1}.getAnimations().map((animation) => animation.effect.getTiming().duration).sort()`), [1000, 250], "m1 flies in and glides");
			// Its glide over (and no longer held, or the let go would play it again from its start).
			await tab.eval(`(() => { const glide = ${m1}.getAnimations().find((animation) => animation.effect.getTiming().duration === 250); glide.finish(); window.held = window.held.filter((animation) => animation !== glide); })()`);
			await frames(2);
			assert.equal(await tab.eval(`${m1}.getAnimations().length`), 1, "its glide over");
			assert.equal(await tab.eval(`${m1}.style.overflowAnchor`), "none", "its flight still playing");
			// And it anchors again once both are over, its overflow-anchor its stylesheet's.
			await letGo();
			await tab.wait(`document.getAnimations().length === 0 && ${m1}.style.overflowAnchor === ''`, 3000);
			assert.equal(await tab.eval(`getComputedStyle(${m1}).overflowAnchor`), "auto");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		} finally {
			await site.close();
			rmSync(dir, { recursive: true, force: true });
		}
	});

	// ---- Channels (D-020): the hub, one stream for a tab's subscriptions ----

	/**
	 * A scripted `/rocx/live` (and `/rocx/live/send`), as the server answers them: each stream says its
	 * id (`hello`, unless `legacy`), then sends every channel it carries `resync` (or `refused`, for
	 * `/news/beta`), and `live.streams` keeps the open ones, to send them messages or cut them off;
	 * `dropping` cuts each new one off once it has resynced. A resync asked for is sent on the tab's
	 * open stream; a subscribe or an unsubscribe, on the stream it names (D-057), which `resync`s a
	 * channel subscribed to; one naming no open stream of the tab is refused (404). `missing`: no
	 * server answers (404).
	 */
	function liveServer() {
		const live = { connects: [], said: [], streams: [], dropping: false, missing: false, legacy: false };
		const frame = (event, url, said) => `event: ${event}\ndata: ${url}\n${said === undefined ? "" : `data: ${JSON.stringify(said)}\n`}\n`;
		const opened = (url) => (url === "/news/beta" ? frame("refused", url, { status: 403, why: "Forbidden" }) : frame("resync", url));
		live.send = (url, said) => {
			for (const stream of live.streams) if (stream.urls.includes(url)) stream.response.write(frame("message", url, said));
		};
		live.api = (method, path, body, url) => {
			const query = new URL(url, "http://x").searchParams;
			if (path === "/rocx/live/send") {
				live.said.push({ tab: query.get("tab"), stream: query.get("stream"), items: JSON.parse(body) });
				const refused = [];
				for (const [index, item] of JSON.parse(body).entries()) {
					if (item.subscribe || item.unsubscribe) {
						const stream = live.streams.find((each) => each.id === query.get("stream") && each.tab === query.get("tab"));
						if (!stream) refused.push({ index, status: 404, why: "no open stream of this tab has that id" });
						else if (item.subscribe) {
							stream.urls.push(item.channel);
							stream.response.write(opened(item.channel));
						} else stream.urls = stream.urls.filter((each) => each !== item.channel);
					}
					if (!item.resync) continue;
					for (const stream of live.streams) if (stream.tab === query.get("tab") && stream.urls.includes(item.channel)) stream.response.write(frame("resync", item.channel));
				}
				return refused.length ? { status: 200, headers: { "content-type": "application/json" }, body: JSON.stringify({ refused }) } : { status: 204, body: "" };
			}
			if (path !== "/rocx/live") return null;
			if (live.missing) {
				live.connects.push({ at: performance.now(), tab: query.get("tab"), urls: query.getAll("c") });
				return { status: 404, body: "not found" };
			}
			return {
				status: 200,
				headers: { "content-type": "text/event-stream", "cache-control": "no-store" },
				stream: (response) => {
					const stream = { id: `s${live.connects.length + 1}`, tab: query.get("tab"), urls: query.getAll("c"), response, closed: false };
					live.connects.push({ at: performance.now(), tab: stream.tab, urls: [...stream.urls] });
					if (!live.legacy) response.write(`event: hello\ndata: ${stream.id}\n\n`);
					for (const url of stream.urls) response.write(opened(url));
					if (live.dropping) return response.end();
					live.streams.push(stream);
					response.on("close", () => {
						stream.closed = true;
						const at = live.streams.indexOf(stream);
						if (at >= 0) live.streams.splice(at, 1);
					});
				},
			};
		};
		return live;
	}

	test("channels: two components on one channel share one stream with a third's; each hears resync, then what is published, in order; a refused channel is told so and the others go on; what a handler says goes in one post; a new subscriber to an open channel gets a resync without a reconnect; a change of channels is told the stream it is on, in one post naming it, without a reconnect (D-057); a drop, again, a little later each time, with a resync; replaced, a new tab id", async () => {
		const live = liveServer();
		await withDocument({ app: "channels", api: live.api, pages: { "/": (render) => documentPage(render, "/") } }, async ({ site, server }) => {
			const { html } = server.renderToString({ path: "/" });
			assert.match(html, /<p class="feed first"><!--x--><!--\/x--><\/p>/, "on the server, nothing is subscribed to");
			const before = server.live();
			for (let i = 0; i < 10; i++) server.renderToString({ path: "/" });
			assert.equal(server.live(), before, "and what would have subscribed is let go of");
			const tab = await strictTab();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.ready", 3000);
			assert.deepEqual(tab.console, [], "hydrated strictly");
			const feeds = () => tab.eval("[...document.querySelectorAll('.feed')].map((feed) => feed.className.slice(5) + ': ' + feed.textContent)");
			await tab.wait("document.querySelector('.feed.beta').textContent === 'refused 403' && document.querySelector('.feed.second').textContent === 'resync acme'", 3000);
			assert.deepEqual(await feeds(), ["first: resync acme", "second: resync acme", "beta: refused 403"]);
			assert.equal(live.connects.length, 1, "one stream for the page's three subscriptions");
			const [{ tab: id, urls }] = live.connects;
			assert.deepEqual(urls, ["/news/acme", "/news/beta"], "each channel once, whoever subscribes to it");
			assert.match(id, /^[0-9a-f]{24}$/, "the tab's id");
			assert.equal(await tab.eval("sessionStorage.getItem('rocx-tab')"), id, "kept for the tab");
			// Published: both subscribers hear it, in order; the refused channel hears nothing.
			for (let n = 1; n <= 3; n++) live.send("/news/acme", { title: "news", n });
			await tab.wait("document.querySelector('.feed.second').textContent.endsWith('news 3')", 3000);
			assert.deepEqual(await feeds(), ["first: resync acme, news 1, news 2, news 3", "second: resync acme, news 1, news 2, news 3", "beta: refused 403"]);
			// What a handler says: in one post, in order.
			await tab.click(".say");
			await until(() => live.said.length === 1);
			await sleep(100);
			assert.deepEqual(live.said, [{ tab: id, stream: "s1", items: [{ channel: "/news/acme", message: { Hello: "one" } }, { channel: "/news/acme", message: { Hello: "two" } }] }]);
			// The second goes: the first still subscribes, so the stream goes on as it is.
			await tab.click(".toggle");
			await tab.wait("document.querySelector('.feed.second') === null");
			await sleep(100);
			assert.equal(live.connects.length, 1, "the same set: no reconnect");
			// It comes back: a new subscriber to a channel the stream has open asks for its resync.
			await tab.click(".toggle");
			await tab.wait("document.querySelector('.feed.second')?.textContent === 'resync acme'", 3000);
			assert.equal(live.connects.length, 1, "still no reconnect");
			assert.deepEqual(live.said.at(-1).items, [{ channel: "/news/acme", resync: true }]);
			assert.equal(await tab.eval("document.querySelector('.feed.first').textContent"), "resync acme, news 1, news 2, news 3, resync acme", "everyone on the channel hears it");
			// A resync asked for (Endpoint.resync!).
			await tab.click(".resync");
			await tab.wait("document.querySelector('.feed.second').textContent === 'resync acme, resync acme'", 3000);
			// Switching the org: both feeds' effects run again, the set changes: the stream is told, in
			// one post naming it, what the page dropped and what it subscribes to now; no reconnect.
			await tab.click(".switch");
			await tab.wait("document.querySelector('.feed.second').textContent.endsWith('resync zeta')", 3000);
			await sleep(150);
			assert.equal(live.connects.length, 1, "no reconnect for the change");
			assert.deepEqual(live.said.at(-1), { tab: id, stream: "s1", items: [{ channel: "/news/acme", unsubscribe: true }, { channel: "/news/zeta", subscribe: true }] });
			assert.deepEqual(live.streams[0].urls, ["/news/beta", "/news/zeta"]);
			assert.equal(await tab.eval("document.querySelector('.feed.beta').textContent"), "refused 403", "beta, refused once: still on the same stream");
			// What is published on the dropped channel reaches no one now.
			live.send("/news/acme", { title: "news", n: 4 });
			await sleep(100);
			assert.doesNotMatch(await tab.eval("document.querySelector('.feed.first').textContent"), /news 4/);
			// Cut off: the hub opens it again, a little later each time it drops at once, and every
			// subscriber hears resync each time. Each gap is the wait and a reconnect's own cost; on a
			// slower machine (ROCX_TIME_SCALE) that cost is bigger (CI's runner: 44 to 255 ms), so the
			// first wait is as many times longer, for the doubling to show.
			const scale = Number(process.env.ROCX_TIME_SCALE) || 1;
			const first = 80 * scale;
			await tab.eval(`window.ready.runtime.hub.first = ${first}`);
			live.dropping = true;
			const cut = performance.now();
			live.streams[0].response.end();
			await until(() => live.connects.length >= 5, 5000 * scale, "four reconnects");
			live.dropping = false;
			await until(() => live.connects.length >= 6, 5000 * scale, "a stream that stays");
			const gaps = live.connects.slice(1, 6).map((connect, i) => connect.at - (i ? live.connects[i].at : cut));
			assert.ok(gaps[0] >= first - 5 && gaps[0] < 400 * scale, `the first after ~${first} ms: ${gaps.map(Math.round)}`);
			for (let i = 1; i < gaps.length; i++) assert.ok(gaps[i] > gaps[i - 1] * 1.4, `each wait about twice the last: ${gaps.map(Math.round)}`);
			assert.ok(live.connects.every((connect) => connect.tab === id), "one tab throughout");
			await tab.wait("document.querySelector('.feed.first').textContent.split('resync zeta').length === 7", 3000);
			assert.deepEqual(live.connects.at(-1).urls, ["/news/beta", "/news/zeta"], "each reconnect carries the set as it is");
			// Replaced: another tab has this one's id (a duplicated tab copies sessionStorage), and a
			// stream of its own; the server ends this one with `replaced`, and the page takes an id of its
			// own, keeps it, and connects again with it.
			const connects = live.connects.length;
			live.streams[0].response.end("event: replaced\ndata: \n\n");
			await until(() => live.connects.length > connects, 5000 * scale, "a reconnect");
			const fresh = live.connects.at(-1).tab;
			assert.match(fresh, /^[0-9a-f]{24}$/);
			assert.notEqual(fresh, id, "an id of its own");
			assert.equal(await tab.eval("sessionStorage.getItem('rocx-tab')"), fresh, "kept for the tab");
			await tab.wait("document.querySelector('.feed.first').textContent.split('resync zeta').length === 8", 3000);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		});
	});

	test("channels: with nothing left to subscribe to, the hub tells the stream what it dropped, then closes it; subscribing again opens one (D-057)", async () => {
		const live = liveServer();
		await withDocument({ app: "channels", api: live.api, pages: { "/": (render) => documentPage(render, "/") } }, async ({ site }) => {
			const tab = await strictTab();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.ready", 3000);
			await tab.wait("document.querySelector('.feed.second')?.textContent === 'resync acme'", 3000);
			const [{ tab: id }] = live.connects;
			await tab.click(".quiet");
			await until(() => live.streams.length === 0, 3000, "the stream closed");
			assert.deepEqual(live.said.at(-1), { tab: id, stream: "s1", items: [{ channel: "/news/acme", unsubscribe: true }, { channel: "/news/beta", unsubscribe: true }] }, "told first");
			await sleep(150);
			assert.equal(live.connects.length, 1, "and not opened again");
			await tab.click(".quiet");
			await tab.wait("document.querySelector('.feed.second')?.textContent === 'resync acme'", 3000);
			assert.equal(live.connects.length, 2);
			assert.deepEqual(live.connects[1].urls, ["/news/acme", "/news/beta"]);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		});
	});

	test("channels: an older server's stream, which says no hello, is opened again with the new set when it changes; a change named for a stream that has gone (404) opens a new one", async () => {
		const live = liveServer();
		live.legacy = true;
		await withDocument({ app: "channels", api: live.api, pages: { "/": (render) => documentPage(render, "/") } }, async ({ site }) => {
			const tab = await strictTab();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.ready", 3000);
			await tab.wait("document.querySelector('.feed.second')?.textContent === 'resync acme'", 3000);
			await tab.click(".switch");
			await tab.wait("document.querySelector('.feed.second').textContent.endsWith('resync zeta')", 3000);
			assert.equal(live.connects.length, 2, "opened again");
			assert.deepEqual(live.connects[1].urls, ["/news/beta", "/news/zeta"]);
			assert.equal(live.said.length, 0, "nothing posted");
			// A server that says hello, whose stream is forgotten (as after a restart behind a proxy that
			// kept the connection): the change it is told is refused, and the hub opens a new stream.
			live.legacy = false;
			live.streams[0].response.end();
			await until(() => live.connects.length === 3 && live.streams.length === 1, 5000, "a new stream, with an id");
			live.streams.length = 0;
			await tab.click(".switch");
			await until(() => live.connects.length === 4, 5000, "the refused change opens a new stream");
			assert.deepEqual(live.connects[3].urls, ["/news/acme", "/news/beta"]);
			await tab.wait("document.querySelector('.feed.second').textContent.endsWith('resync acme')", 3000);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		});
	});

	test("channels: where no server answers them (a static copy), every subscriber hears Refused(404) and the hub asks once", async () => {
		const live = liveServer();
		live.missing = true;
		await withDocument({ app: "channels", api: live.api, pages: { "/": (render) => documentPage(render, "/") } }, async ({ site }) => {
			const tab = await strictTab();
			await tab.goto(`${site.url}/`);
			await tab.wait("window.ready", 3000);
			await tab.wait("[...document.querySelectorAll('.feed')].every((feed) => feed.textContent === 'refused 404')", 3000);
			await tab.click(".switch");
			await tab.click(".say");
			await sleep(400);
			assert.equal(live.connects.length, 1, "asked once, and no more");
			assert.equal(live.said.length, 0, "nothing said where nobody hears");
			assert.equal(await tab.eval("document.querySelector('.feed.first').textContent"), "refused 404, refused 404", "a new subscription is told at once");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		});
	});
});
