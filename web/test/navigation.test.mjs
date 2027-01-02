// Navigation in place (D-040, phase 1), in each browser engine (Chromium, and Gecko: Zen or
// Firefox): web/test/nav, a small app of routes (a layout
// and pages: home, A, an item, a guarded page), its server half rendering each page's document as
// the server platform answers a load (`renderToString`, from the answers its reads got), and a
// scripted server that serves them, slowly when told to, or refuses, redirects, crashes. A click on
// a link to one of the app's pages, a handler's `navigate!`, back and forward render the next page
// from its document, without a load; each opt-out is the browser's; whatever isn't an app document
// of this build is loaded. Run on each of the app's two roots (D-226): the paged root, what a browser
// gets (no table of the app's pages: its document names the page), and the root with the table, a
// phone's. Builds what it needs first (rocx, the host, the server half and the two wasms). Needs the
// toolchain (`just setup`) and the browsers (browser.mjs).
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { roc as findRoc, browserProgram, buildPagedWasm, buildWasm, rocxBinary, webEngine } from "../../test/repo.mjs";
import { HOLD_STILL, eachEngine, launchEngine } from "./browser.mjs";
import { serve } from "./serve.mjs";
import { Engine } from "../engine.js";

const here = dirname(fileURLToPath(import.meta.url));
const web = join(here, "..");
const root = join(web, "..");
const out = join(here, "build");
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

/** The app through rocx (and its browser's copy), the host, the server half (with what is inside
 * each <NoHydration>) and the browser's wasm. */
if (!skip) {
	run(rocxBinary(), ["generate", join(here, "nav"), "--client", join(out, "nav-client")]);
	buildWasm(join(here, "nav", "nav_server.roc"), join(out, "nav-server.wasm"), { opt: "dev" });
	// The browser's wasm, from its paged root (D-226: nav-client/paged.roc), which has no table of the
	// app's pages: each document's bootstrap names its page, as the server half's root said it.
	const program = browserProgram(join(out, "nav-client"));
	buildWasm(program, join(out, "nav.wasm"));
	// And the app from the root with the table (nav-client/main.roc, Generated/Root), which a phone
	// builds and navigates by with the same engine: here in a browser's.
	buildWasm(join(out, "nav-client", "main.roc"), join(out, "nav-tabled.wasm"));
	// And the paged root's wasm cut by page (D-226), as rocx build cuts an app's: main (app.wasm), the
	// chunks and the manifest, in nav-split/.
	if (buildPagedWasm(program, join(out, "nav-split")) === 0) throw new Error("the nav app's wasm wasn't cut by page");
}

/** What each runs over, in Node and on a page (rocx/engine.wasm): the engine with its server mode, so the
 * server half renders each document as the server does (`renderToString`). */
const engineWasm = skip ? "" : webEngine({ render: true });
const over = skip ? null : readFileSync(engineWasm);

/** The app's two roots, each a wasm the suite runs on (D-226). `paged`: what a browser gets, the
 * root with no table of the app's pages, started by the number its document names. `tabled`: the
 * root with the table, a phone's, which says that number on the server (the server half's is this
 * one) and must navigate as it did. They differ in one thing, which one test says: what a link to
 * a path no page has, or to a file, does. */
const ROOTS = [
	{ name: "the paged root", wasm: "nav.wasm", paged: true },
	{ name: "the root with the table", wasm: "nav-tabled.wasm", paged: false },
	// The paged root again, its wasm cut by page: each document names its page's chunks, as a server
	// writes them from the manifest, and the page side has them in before the page runs.
	{ name: "the paged root, its wasm split by page", split: "nav-split", paged: true },
];

/** The split's manifest (nav-split/pages.txt): line N the chunks page N loads beside main, then
 * the `<Lazy>` parts it may show with theirs (D-254: `chunk-a | 42fa97ea:chunk-b,chunk-c`). */
const MANIFEST = skip ? [] : readFileSync(join(out, "nav-split", "pages.txt"), "utf8").split("\n");

/** A page's own chunks, on its line of the manifest. */
const ownChunks = (line) => line.split("|")[0].split(" ").filter(Boolean);

/** The chunks of a `<Lazy>` part a page may show, on the page's line of the manifest: none where
 * its code is the page's or main's. */
const partChunks = (line, part) => (line.split("|")[1] ?? "").split(" ").find((each) => each.startsWith(`${part}:`))?.slice(part.length + 1).split(",").filter(Boolean) ?? [];

/** A document's line where it names no page (a path no page has), as the server writes it: no
 * chunks, then every part of the build, each once (D-254: the root layout and the error page are
 * main's code, which may show any). */
const PAGELESS = (() => {
	const parts = [...new Set(MANIFEST.flatMap((line) => (line.split("|")[1] ?? "").split(" ").filter(Boolean)))];
	return parts.length ? `| ${parts.join(" ")}` : "";
})();

/** The bootstrap's split attributes for a page's line, as the server writes them (D-226, D-254):
 * the page's chunks, then those of the parts it rendered (`rendered`, by name), each once; and the
 * parts it may show, with theirs, where it may show any. */
const bootstrapOf = (line, rendered) => {
	const chunks = [...new Set([...ownChunks(line), ...rendered.flatMap((part) => partChunks(line, part))])];
	const parts = (line.split("|")[1] ?? "").trim();
	return ` data-chunks="${chunks.join(" ")}"${parts ? ` data-parts="${parts}"` : ""}`;
};

/** The `<Lazy>` parts (D-254) a route file of the nav app has, by their names, as rocx wrote them in
 * its generated code (`Generated/Route_PartsPage.roc`). */
const partsIn = (file) => [...readFileSync(join(here, "nav", "Generated", file), "utf8").matchAll(/Html\.lazy\("([0-9a-f]{8})"/g)].map((match) => match[1]);

/** The parts page's: the tally, which the server renders, and the sheet, shown on a click. */
const [TALLY, SHEET] = skip ? [] : partsIn("Route_PartsPage.roc");

/** The root layout's glossary, main's code: shown on a click, or as the page renders where the
 * query is `glossary`, on every page and on the error page. */
const [GLOSSARY] = skip ? [] : partsIn("Route_RootLayout.roc");

/** The number of a page of the nav app, by its route's tag in Generated/Root (`PageA`): what its
 * document's bootstrap says (`data-page`), and its line of the manifest. */
const numberOf = (tag) => Number(new RegExp(`^\\t\\t\\t${tag}(?:\\(_\\))? => (\\d+)$`, "m").exec(readFileSync(join(here, "nav", "Generated", "Root.roc"), "utf8"))[1]);

/** A machine slower than the ones these are measured on says so by ROCX_TIME_SCALE (CI sets 3):
 * the waits here, and the runtime's rest before a hover prefetches (`Engine.REST`, 65 ms, in
 * HEARD), grow by as much, so the DevTools protocol's round trips (a pointer moved, then moved on;
 * moved, then pressed) still fit inside a rest, and a prefetch's request inside a wait. */
const SCALE = Number(process.env.ROCX_TIME_SCALE) || 1;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms * SCALE));

/** The build's id, as rocx build wrote it in Root: every document's bootstrap says it. */
const BUILD = skip ? "" : /^\tbuild = "([0-9a-f]{8})"$/m.exec(readFileSync(join(here, "nav", "Generated", "Root.roc"), "utf8"))[1];

/** Polls `check` until it holds, or fails after `ms`. */
async function until(check, ms = 3000 * SCALE, what = String(check)) {
	for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) if (await check()) return;
	throw new Error(`timed out waiting for ${what}`);
}

/** What the server says of a word (`GET /api/say/<word>`), as JSON. */
const said = (word) => ({ status: 200, body: JSON.stringify(`Said: ${word}`) });

/** The answers the server's reads got as it rendered the pages: `renderToString` answers each GET
 * from them, and records those a page asked for in its document. A shop that is shut (`broken`) is
 * refused, so its page fails as it renders, the error page in its place (<Errored>). */
const ANSWERS = [
	...["who", "home", "a", "notes", ...Array.from({ length: 10 }, (_, n) => String(n)), "books", "games", "color-none", "color-red", "color-blue"].map((word) => [`GET /api/say/${word}`, "", JSON.stringify(said(word))]),
	["GET /api/say/broken", "", JSON.stringify({ status: 503, body: "the shop is shut" })],
];

/** A page's markup with its URLs under `base`, as the static build writes it (site/build.mjs's `underBase`). */
const underBase = (html, base) => (base === "/" ? html : html.replace(/(\s(?:href|src|action)=")\/(?!\/)/g, `$1${base}`));

/** A scripted `/rocx/live`, as the server answers it: each stream says its id, then `resync` for each
 * channel it carries; a subscribe or an unsubscribe is told the stream it names. `connects` notes each
 * stream opened, `streams` the open ones. */
function liveServer() {
	const live = { connects: [], streams: [] };
	live.api = (method, path, body, url) => {
		const query = new URL(url, "http://x").searchParams;
		if (path.endsWith("/rocx/live/send")) {
			for (const item of JSON.parse(body)) {
				const stream = live.streams.find((each) => each.id === query.get("stream"));
				if (!stream) continue;
				if (item.subscribe) {
					stream.urls.push(item.channel);
					stream.response.write(`event: resync\ndata: ${item.channel}\n\n`);
				} else if (item.unsubscribe) stream.urls = stream.urls.filter((each) => each !== item.channel);
				else if (item.resync) for (const each of live.streams) if (each.urls.includes(item.channel)) each.response.write(`event: resync\ndata: ${item.channel}\n\n`);
			}
			return { status: 204, body: "" };
		}
		if (!path.endsWith("/rocx/live")) return null;
		return {
			status: 200,
			headers: { "content-type": "text/event-stream", "cache-control": "no-store" },
			stream: (response) => {
				const stream = { id: `s${live.connects.length + 1}`, urls: query.getAll("c"), response };
				live.connects.push([...stream.urls]);
				response.write(`event: hello\ndata: ${stream.id}\n\n`);
				for (const each of stream.urls) response.write(`event: resync\ndata: ${each}\n\n`);
				live.streams.push(stream);
				response.on("close", () => live.streams.splice(live.streams.indexOf(stream), 1));
			},
		};
	};
	return live;
}

/**
 * The app, served: its pages' documents rendered per request by its server half, under `base`;
 * start.js, the runtime and the wasm at `${base}rocx/`; the reads it makes answered. Every request
 * is noted (`asked`: its path and query, and its `x-rocx-navigate`). `rules[path]` (the path without
 * the base) answers a page's request instead (`(request) => answer | null`), and `held[path]`, a
 * promise, holds its answer until it settles. A POST to the notes' or an item's endpoint (D-095) is
 * noted in `posted` (its path and query, its body, and its `x-rocx-submission`), and answered by
 * its note: `away` with a redirect to A (`x-rocx-redirect`), `refuse` with a 409, any other with
 * itself; one to `/nowhere`, a path no endpoint has, with a 303 to A, as a browser's post gets.
 */
async function siteOf({ base = "/", wasm = "nav.wasm", split = null } = {}) {
	const server = await Engine.load(readFileSync(join(out, "nav-server.wasm")), { over });
	const dir = mkdtempSync(join(tmpdir(), "rocx-nav-"));
	const files = join(dir, base, "rocx");
	mkdirSync(files, { recursive: true });
	cpSync(join(web, "start.js"), join(files, "start.js"));
	cpSync(join(web, "engine.js"), join(files, "engine.js"));
	cpSync(engineWasm, join(files, "engine.wasm"));
	// One wasm; or main and the chunks beside it, the manifest left out (a server reads it, no page).
	if (split) for (const name of readdirSync(join(out, split))) if (name.endsWith(".wasm")) cpSync(join(out, split, name), join(files, name));
	if (!split) cpSync(join(out, wasm), join(files, "app.wasm"));
	// The links stay where they are as the page scrolls, so a click on one doesn't scroll it.
	writeFileSync(join(dir, base, "nav.css"), "nav { position: fixed; top: 0; right: 0; width: 12em; font-size: 8px } .tall { height: 3000px } .progress.on { height: 2px; background: blue }");
	const site = { asked: [], posted: [], rules: {}, files: {}, held: {}, live: liveServer(), base, dir: join(dir, base), regionsRead: false, renders: 0 };
	// Who is here, as the server says it to a request: the `who` cookie a submission's redirect sets
	// (D-117), "nobody" without one. A page's document carries it as the layout's answer.
	const whoOf = (request) => /(?:^|; )who=([^;]*)/.exec(request?.headers?.cookie ?? "")?.[1] ?? "nobody";
	site.render = (target, request = null) => {
		const answers = ANSWERS.map((each) => (each[0] === "GET /api/say/who" ? [each[0], each[1], JSON.stringify(said(`who is ${whoOf(request)}`))] : each));
		// Where the wasm is split, its chunks named on the bootstrap from the split's manifest, as the
		// server writes them: by the number the root said, and none where it said none (D-253); with
		// those of the `<Lazy>` parts it rendered, and the parts it may show (D-254).
		let rendered = server.renderToString({ path: target, answers, manifest: split ? MANIFEST : null, engineWasm: "engine.wasm" }).html;
		// The layout's region as one that read the server's data (D-120: `<!--nohydration:read-->`), what
		// it says changing with each render.
		if (site.regionsRead) rendered = rendered.replace("<!--nohydration-->", "<!--nohydration:read-->").replace('<p class="note">', `<p class="note">(${++site.renders}) `);
		return { status: server.status, html: underBase(rendered, base) };
	};
	const unbased = (path) => (base === "/" ? path : path === base.slice(0, -1) ? "/" : path.startsWith(base) ? `/${path.slice(base.length)}` : null);
	const api = async (method, path, body, url, request) => {
		site.asked.push({ url, navigate: request.headers["x-rocx-navigate"] ?? null });
		const live = site.live.api(method, path, body, url);
		if (live) return live;
		const at = unbased(path);
		if (at === null) return null;
		const word = /^\/api\/say\/(.+)$/.exec(at)?.[1];
		// Who is here: the layout's read, the `who` cookie a submission's redirect sets (D-117).
		if (word === "who") return { status: 200, headers: { "content-type": "application/json" }, body: JSON.stringify(`Said: who is ${whoOf(request)}`) };
		if (word) return { status: 200, headers: { "content-type": "application/json" }, body: JSON.stringify(`Said: ${decodeURIComponent(word)}`) };
		if (at === "/api/poke") return { status: 200, headers: { "content-type": "application/json" }, body: JSON.stringify("poked") };
		if (at === "/api/leave") {
			await site.held[at];
			return { status: 200, headers: { "content-type": "application/json", "x-rocx-redirect": "/items/3", "set-cookie": "who=Ada; Path=/" }, body: JSON.stringify("left") };
		}
		if (at === "/api/wait") {
			await sleep(150);
			return { status: 200, headers: { "content-type": "application/json" }, body: JSON.stringify("now") };
		}
		if (method === "POST" && (at === "/api/notes" || at.startsWith("/api/items/") || at === "/nowhere" || at.startsWith("/api/drafts"))) {
			const inPlace = request.headers["x-rocx-in-place"] ?? null;
			site.posted.push({ url: `${at}${new URL(url, "http://x").search}`, body, submission: request.headers["x-rocx-submission"] ?? null, inPlace });
			if (at === "/nowhere") return { status: 303, headers: { location: `${base}a` }, body: "" };
			const note = new URLSearchParams(body).get("note");
			// A form nothing reads, posted as the browser would (D-118): answered as the server answers a
			// plain form, back to the page it came from with a flash (its result or refusal), or the
			// endpoint's own redirect; given back to the runtime as `x-rocx-redirect` (`Endpoint.for_runtime`).
			if (inPlace) {
				// A crash: the server's 500, no flash, nowhere to go (D-121).
				if (note === "crash") return { status: 500, headers: { "content-type": "text/plain" }, body: "the notes broke" };
				const back = new URL(request.headers.referer ?? `http://x${base}`);
				return { status: 200, headers: { "x-rocx-redirect": note === "away" ? "/a" : `${back.pathname}${back.search}` }, body: "" };
			}
			if (note === "refuse") return { status: 409, headers: { "content-type": "text/plain" }, body: "no more notes" };
			const headers = { "content-type": "application/json", ...(note === "away" ? { "x-rocx-redirect": "/a" } : {}) };
			return { status: 200, headers, body: JSON.stringify(note) };
		}
		// A file of the app's answered otherwise (`files[path]`: a chunk refused), else as it is.
		const instead = site.files[at]?.(request);
		if (instead) return instead;
		if (at.startsWith("/rocx/") || at.endsWith(".css")) return null;
		await site.held[at];
		const ruled = site.rules[at]?.(request);
		if (ruled) return ruled;
		const query = new URL(url, "http://x").search;
		const page = site.render(`${at}${query}`, request);
		return { status: page.status, headers: { "content-type": "text/html; charset=utf-8" }, body: page.html };
	};
	const served = await serve(dir, () => null, api);
	site.url = `${served.url}${base.slice(0, -1)}`;
	site.close = async () => {
		for (const stream of site.live.streams) stream.response.end();
		await served.close();
		rmSync(dir, { recursive: true, force: true });
	};
	/** The documents asked for (not files or reads), as a navigation (`x-rocx-navigate: 1`), a
	 * prefetch (`preload`) or a load. */
	// D-158: start.js loads engine.js beside it here (rocx build joins them into one file).
	site.documents = () => site.asked.filter(({ url }) => !/\/rocx\/(start\.js|engine\.js|(app|engine)\.wasm|chunk-[0-9a-f]{16}\.wasm|live)|\/api\/|\.css$/.test(url)).map(({ url, navigate }) => `${navigate === "preload" ? "preload" : navigate ? "navigate" : "load"} ${url}`);
	return site;
}

test("the render check (D-226): every page of the nav app, rendered from main and its own chunks alone, is what the wasm in one file renders, byte for byte; a page loads main and at most three chunks", { skip }, async () => {
	// The paged root built twice on the tests' platform: in one file (nav.wasm), and cut by page
	// (nav-split/). Each page is rendered by the cut one from main and the chunks the manifest gives
	// its number, no other instantiated.
	const whole = await Engine.load(readFileSync(join(out, "nav.wasm")), { over });
	const split = await Engine.load(readFileSync(join(out, "nav-split", "app.wasm")), { over, chunks: { bytes: (name) => readFileSync(join(out, "nav-split", `${name}.wasm`)) } });
	const rendered = (engine, given) => {
		try {
			const made = engine.renderToString(given);
			return { html: made.html, status: made.status };
		} catch (error) {
			// A page that sends the visitor elsewhere as it renders (<Navigate>): its redirect.
			if (error.status === undefined) throw error;
			return { redirect: error.status, headers: error.headers };
		}
	};
	const pages = [["PageA", "/a"], ["PageAway", "/away"], ["PageDrafts", "/drafts"], ["PageEditor", "/editor"], ["PageGuarded", "/guarded"], ["PageMoves", "/moves"], ["PageMovesDays", "/moves/days"], ["PageNotes", "/notes"], ["PageParts", "/parts"], ["PageRoot", "/"], ["PageItemsId", "/items/7"], ["PageOnceN", "/once/1"], ["PageShopCat", "/shop/books"], ["PageShopCatItem", "/shop/books/2?color=red"]];
	assert.equal(MANIFEST.filter((line, at) => at < MANIFEST.length - 1 || line !== "").length, pages.length, "a line of the manifest for each page");
	// A chunk every page loads would be a second file for nothing: the planner puts it in main.
	const lines = MANIFEST.slice(0, pages.length).map(ownChunks);
	assert.deepEqual(lines[0].filter((chunk) => lines.every((line) => line.includes(chunk))), [], "no chunk is on every page's line");
	// The parts page's line names its two parts (D-254), and the sheet's code is a chunk the page
	// doesn't load: what the browser's tests of the split root load as it shows.
	const parts = MANIFEST[numberOf("PageParts")];
	assert.ok(partChunks(parts, SHEET).some((chunk) => !ownChunks(parts).includes(chunk) && !partChunks(parts, TALLY).includes(chunk)), `the sheet has a chunk of its own: ${parts}`);
	// The root layout's glossary, main's code: every page may show it, and its code is a chunk a page
	// doesn't load (but the parts page, whose own chunk it shares, both being small).
	const home = MANIFEST[numberOf("PageRoot")];
	assert.ok(partChunks(home, GLOSSARY).some((chunk) => !ownChunks(home).includes(chunk)), `the glossary's code is apart from the page's: ${home}`);
	for (const [tag, path] of pages) {
		const page = numberOf(tag);
		const chunks = MANIFEST[page];
		assert.ok(ownChunks(chunks).length <= 3, `${path}: ${chunks}`);
		assert.ok(chunks.includes(` ${GLOSSARY}:`), `${path}: may show the layout's glossary: ${chunks}`);
		for (const part of [TALLY, SHEET, GLOSSARY]) assert.ok(partChunks(chunks, part).length <= 3, `${path}: ${chunks}`);
		const given = { path, answers: ANSWERS, page, chunks };
		const expected = rendered(whole, given);
		// A page's bootstrap names its chunks, those of the tally the parts page renders, and the parts
		// it may show.
		const bootstrap = bootstrapOf(chunks, tag === "PageParts" ? [TALLY] : []);
		assert.ok(expected.redirect !== undefined || expected.html.includes(`data-page="${page}"${bootstrap} `), `${path}: its bootstrap names the page and its chunks: ${expected.html?.match(/<script type="module" data-rocx[^>]*>/)?.[0]}`);
		assert.deepEqual(rendered(split, given), expected, path);
	}
	// A path no page has: the error page, from main alone; its document names every part (D-254).
	const nowhere = { path: "/nowhere", answers: ANSWERS, page: null, chunks: PAGELESS };
	assert.deepEqual(rendered(split, nowhere), rendered(whole, nowhere));
	assert.equal(rendered(split, nowhere).status, 404);
	assert.ok(rendered(whole, nowhere).html.includes(`${bootstrapOf(PAGELESS, [])} `), "a 404 names no chunks, and every part");
	// The layout's glossary open as the page renders: its chunks named with the document's, on a page
	// and where no page is, rendered from those alone.
	for (const [path, page] of [["/?glossary", numberOf("PageRoot")], ["/nowhere?glossary", null]]) {
		const line = page === null ? PAGELESS : MANIFEST[page];
		const given = { path, answers: ANSWERS, page, chunks: line };
		const expected = rendered(whole, given);
		assert.ok(expected.html.includes(`${bootstrapOf(line, [GLOSSARY])} `), `${path}: the glossary's chunks named`);
		assert.deepEqual(rendered(split, given), expected, path);
	}
});

for (const root of ROOTS) eachEngine(`navigation in place, ${root.name}`, { skip, parallel: true }, (engine) => {
	/** The app served, its browser's wasm this root's. */
	const navSite = (options = {}) => siteOf({ ...options, wasm: root.wasm, split: root.split ?? null });
	let browser;
	before(async () => {
		browser = await launchEngine(engine);
	});
	after(async () => {
		await browser?.close();
	});

	/** What the page heard: `rocx:navigate` and `rocx:navigated`, and its effects' calls (`nav.tick`,
	 * `nav.item`, and the editor's leave listeners', `nav.leave`); set before anything runs, in every
	 * document, with the page strict. */
	const HEARD = `
	window.rocxStrict = true;
	window.heard = [];
	window.rocxEffects = {
		"nav.tick": ({ n }) => (window.ticks = n),
		"nav.item": ({ id }) => window.heard.push("item " + id),
		"nav.leave": ({ who, to, from, delta, before }) => window.heard.push("leave " + who + " " + to + " from " + from + (delta ? " " + delta : "") + (before ? " after one stopped it" : "")),
	};
	document.addEventListener("rocx:ready", (event) => {
		window.ready = event.detail;
		// The runtime's own rest (it took Engine.REST as it was made).
		event.detail.runtime.REST *= ${SCALE};
	});
	document.addEventListener("rocx:navigate", (event) => { window.left = window.scrollY; window.heard.push("navigate " + new URL(event.detail.url).pathname + new URL(event.detail.url).search); });
	document.addEventListener("rocx:navigated", (event) => window.heard.push("navigated " + new URL(event.detail.url).pathname + new URL(event.detail.url).search));
`;

	/** A tab on `path`, awake, with a mark on its window that a load would take away. */
	async function open(site, path) {
		const tab = await browser.page();
		await tab.beforeEachDocument(HEARD);
		await tab.goto(`${site.url}${path}`);
		await tab.wait("window.ready", 5000);
		await tab.eval("window.mark = 'kept'");
		return tab;
	}

	/** Whether the page was navigated in place: its mark is still there. */
	const kept = (tab) => tab.eval("window.mark === 'kept'");

	/** The page as it stands, the way a load and a navigation are compared: `<html>`, without the host's
	 * elements (`[data-rocx]`: the bootstrap, the runtime's title and announcer) and the comments a text
	 * hole's server markup has (`<!--x-->`), which the browser doesn't make. */
	const SNAPSHOT = `(() => {
	const copy = document.documentElement.cloneNode(true);
	for (const host of copy.querySelectorAll("[data-rocx]")) host.remove();
	// Page A's timer (every 30 ms) counts while it runs: its count says when this was taken, not
	// what was rendered (a slower machine's navigated page had ticked once more than its load).
	for (const ticks of copy.querySelectorAll(".ticks")) ticks.textContent = "";
	const walker = document.createTreeWalker(copy, NodeFilter.SHOW_COMMENT);
	const gone = [];
	for (let node = walker.nextNode(); node; node = walker.nextNode()) if (node.data === "x" || node.data === "/x") gone.push(node);
	for (const node of gone) node.remove();
	copy.normalize();
	return copy.outerHTML;
})()`;

	test("a click on a link to one of the app's pages renders it in place: no load, its document fetched once as a navigation and nothing else asked (strictly), the address pushed; its title, <Title>, head, regions and attributes the document's, the stylesheet kept; announced, the focus at <body>'s start; the page as a load renders it", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			await tab.eval("window.sheet = document.querySelector('link[rel=stylesheet]'); window.entries = history.length");
			await tab.click(".count");
			await tab.wait("document.querySelector('.count').textContent === 'Clicked 1'");
			site.asked.length = 0;
			// The link has the focus as it is clicked (a click focuses a link in some browsers, not in
			// others), and it stays on the page (the layout's): the focus at <body>'s start after it is the
			// navigation's doing, not what a click leaves.
			await tab.eval("document.querySelector('.to-a').focus()");
			assert.equal(await tab.eval("document.activeElement.className"), "to-a");
			await tab.click(".to-a");
			await tab.wait("location.pathname === '/a' && document.querySelector('.a h1')?.textContent === 'A'");
			assert.equal(await kept(tab), true, "no load: the window is the same");
			assert.deepEqual(site.documents(), ["navigate /a"], "its document, fetched once, as a navigation");
			// (Where the wasm is split by page, A's own chunks too, the ones the home page hadn't.)
			const own = root.split ? ownChunks(MANIFEST[numberOf("PageA")]).filter((name) => !ownChunks(MANIFEST[numberOf("PageRoot")]).includes(name)).map((name) => `/rocx/${name}.wasm`) : [];
			assert.deepEqual(site.asked.map(({ url }) => url).filter((url) => !url.includes("/rocx/live")), ["/a", ...own], "and nothing else: its read came with it (A's channel aside)");
			assert.equal(await tab.eval("history.length - window.entries"), 1, "an entry pushed");
			await tab.wait("window.heard.includes('navigated /a')");
			assert.deepEqual(await tab.eval("window.heard"), ["navigate /a", "navigated /a"]);
			assert.deepEqual(
				await tab.eval("[document.title, [...document.head.querySelectorAll('title')].map((title) => title.textContent).join(' | '), document.querySelector('meta[name=description]').content, document.documentElement.className, document.body.className]"),
				["Page A", "Page A | A · Nav", "A", "a", "a"],
				"the page's <Title>, before the layout's own title, its <meta> and <html>'s and <body>'s classes, as the document has them",
			);
			assert.equal(await tab.eval("window.sheet === document.querySelector('link[rel=stylesheet]') && document.querySelectorAll('link[rel=stylesheet]').length"), 1, "the stylesheet, kept: not loaded again");
			assert.deepEqual(await tab.eval("[document.querySelector('.note').textContent, document.querySelector('.a .said').textContent, document.querySelector('footer.at').textContent]"), ["The layout's note, for A", "Said: a", "/a"], "the layout's <NoHydration>, the document's; the read, from it; where it is");
			assert.equal(await tab.eval("document.querySelector('body > [aria-live]').textContent"), "Page A", "announced");
			assert.equal(await tab.eval("document.activeElement === document.body && !document.body.hasAttribute('tabindex')"), true, "the focus at <body>'s start, as after a load");
			await tab.press("Tab");
			assert.equal(await tab.eval("document.activeElement.className"), "skip", "the next Tab reaches the skip link");
			// Each snapshot once page A has heard its channel's first word (`resync`, as it subscribes):
			// one taken before would differ by when, as a slower machine's load did.
			const settled = "document.querySelector('.a .heard')?.textContent === 'resync'";
			await tab.wait(settled);
			const navigated = await tab.eval(SNAPSHOT);
			// The same page, loaded.
			const loaded = await browser.page();
			await loaded.beforeEachDocument(HEARD);
			await loaded.goto(`${site.url}/a`);
			await loaded.wait("window.ready", 5000);
			await loaded.wait(settled);
			assert.equal(navigated, await loaded.eval(SNAPSHOT), "the page a load renders, byte for byte outside the host's elements");
			// And on: an item, then home, each its own.
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 7'");
			assert.deepEqual(await tab.eval("[document.title, document.querySelector('.item .prose').textContent, document.querySelector('footer.at').textContent]"), ["An item · Nav", "Item 7's prose", "/items/7"], "no <Title>: the layout's own title");
			await tab.click(".to-home");
			await tab.wait("document.querySelector('.home h1') && document.querySelector('.count').textContent === 'Clicked 0'");
			assert.equal(await kept(tab), true);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await loaded.close();
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("<head> reconciled: a stylesheet link that is the same is kept, one that differs is swapped, the new one in before the old one goes", async () => {
		const site = await navSite();
		try {
			writeFileSync(join(site.dir, "nav-2.css"), "body { outline: 1px solid red }");
			site.rules["/a"] = () => ({ status: 200, headers: { "content-type": "text/html; charset=utf-8" }, body: site.render("/a").html.replace('href="/nav.css"', 'href="/nav-2.css"') });
			const tab = await open(site, "/");
			await tab.eval("window.sheet = document.querySelector('link[rel=stylesheet]')");
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1')");
			assert.equal(await tab.eval("window.sheet === document.querySelector('link[rel=stylesheet]')"), true, "the same: kept");
			await tab.click(".to-a");
			await tab.wait("document.querySelector('.a h1')");
			await tab.wait("document.querySelectorAll('link[rel=stylesheet]').length === 1");
			assert.equal(await tab.eval("document.querySelector('link[rel=stylesheet]').getAttribute('href') + ' ' + getComputedStyle(document.body).outlineStyle + ' ' + window.sheet.isConnected"), "/nav-2.css solid false", "another: the new one, loaded, and the old one gone");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("what isn't a navigation in place stays the browser's: modifier keys, a target, download, rel=external, another origin, a place on this page, and <html data-rocx-navigation=\"off\">; a path no page has and a file too by the table; with no table (D-226), the path is asked for as a page and its 404 rendered in place, and a file asked for so is then the browser's to load", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			// After the runtime has decided (on the document), the click is stopped, so the browser does nothing.
			await tab.eval("window.decided = []; window.addEventListener('click', (event) => { window.decided.push(event.defaultPrevented); event.preventDefault(); })");
			// Whether the runtime took the click (it prevented the browser's default); null with no click
			// event at all (Control and a click is the context menu on macOS).
			const decide = async (selector, { modifiers = [] } = {}) => {
				const { x, y } = await tab.eval(`(() => { const r = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
				await tab.clickAt(x, y, { modifiers });
				await sleep(60);
				const taken = await tab.eval("window.decided.length ? window.decided.pop() : null");
				await tab.press("Escape");
				return taken;
			};
			assert.equal(await decide(".to-a"), true, "a plain link to a page: taken");
			await tab.wait("location.pathname === '/a'");
			await tab.eval("history.back()");
			await tab.wait("location.pathname === '/' && document.querySelector('.home h1')");
			for (const [selector, how] of [
				[".to-a", { modifiers: ["Control"] }],
				[".to-a", { modifiers: ["Meta"] }],
				[".to-a", { modifiers: ["Shift"] }],
				[".to-a", { modifiers: ["Alt"] }],
				[".to-blank", {}],
				[".to-download", {}],
				[".to-external", {}],
				[".to-elsewhere", {}],
				// By the table, neither is a page of the app's; with none (D-226), both are asked for (below).
				...(root.paged ? [] : [[".to-nowhere", {}], [".to-file", {}]]),
				[".to-below", {}],
				[".to-top", {}],
			]) {
				assert.notEqual(await decide(selector, how), true, `${selector} ${JSON.stringify(how)}: the browser's`);
			}
			await tab.eval("document.documentElement.setAttribute('data-rocx-navigation', 'off')");
			assert.equal(await decide(".to-a"), false, "navigation in place turned off");
			await tab.eval("document.documentElement.setAttribute('data-rocx-navigation', 'explicit')");
			assert.equal(await decide(".to-a"), false, "explicit: only a link that says so");
			// A place on this page (in a tab whose clicks aren't stopped): the browser scrolls there.
			const plain = await browser.page();
			await plain.beforeEachDocument(HEARD);
			await plain.goto(`${site.url}/`);
			await plain.wait("window.ready", 5000);
			await plain.eval("window.mark = 'kept'");
			site.asked.length = 0;
			await plain.click(".to-below");
			await plain.wait("location.hash === '#below' && window.scrollY > 0");
			assert.equal(await kept(plain), true);
			assert.deepEqual(site.documents().filter((each) => !each.startsWith("preload")), [], "nothing fetched (the link it scrolled into sight is prefetched)");
			assert.deepEqual(await plain.eval("window.heard"), [], "not a navigation of the runtime's");
			await plain.eval("history.back()");
			await plain.wait("location.hash === ''");
			assert.equal(await kept(plain), true, "back from it: the browser's too");
			assert.deepEqual(site.documents().filter((each) => !each.startsWith("preload")), []);
			if (!root.paged) {
				// A path no page has, by the table: loaded, the app's 404 page.
				await plain.click(".to-nowhere");
				await plain.wait("location.pathname === '/nowhere' && window.mark === undefined && window.ready", 5000);
				assert.equal(await plain.eval("document.querySelector('.error h1').textContent"), "404");
				assert.deepEqual(site.documents().filter((each) => !each.startsWith("preload")), ["load /nowhere"]);
				assert.deepEqual(plain.errors, []);
				await plain.close();
				await tab.close();
				return;
			}
			// A path no page has (D-226): the browser's root has no table of the app's pages, so a link at
			// the app's origin is asked for as a page is. The server's 404 is the app's document, naming no
			// page: the error page, rendered in place, with one request and no load.
			site.asked.length = 0;
			await plain.eval("window.heard = []");
			await plain.click(".to-nowhere");
			await plain.wait("location.pathname === '/nowhere' && document.querySelector('.error h1') && window.heard.includes('navigated /nowhere')", 5000);
			assert.equal(await kept(plain), true, "no load");
			assert.equal(await plain.eval("document.querySelector('.error h1').textContent"), "404");
			assert.deepEqual(site.documents().filter((each) => !each.startsWith("preload")), ["navigate /nowhere"]);
			assert.deepEqual(await plain.eval("window.heard"), ["navigate /nowhere", "navigated /nowhere"]);
			// The root layout stayed, and where the app is follows; back is in place too, the home page again.
			assert.equal(await plain.eval("document.querySelector('footer.at').textContent"), "/nowhere");
			await plain.eval("history.back()");
			await plain.wait("location.pathname === '/' && document.querySelector('.home h1') && !document.querySelector('.error')");
			assert.equal(await kept(plain), true, "back from it, in place");
			// The same path loaded is the same page.
			const loaded = await browser.page();
			await loaded.beforeEachDocument(HEARD);
			await loaded.goto(`${site.url}/nowhere`);
			await loaded.wait("window.ready", 5000);
			assert.equal(await loaded.eval("document.querySelector('.error h1').textContent"), "404");
			assert.equal(await loaded.eval("document.querySelector('script[data-rocx][data-page]')"), null, "a path no page has: its document names no page");
			assert.deepEqual(loaded.errors, []);
			await loaded.close();
			// A file where no server answers the question (D-226: this one is a script, as a static copy's
			// host is files): fetched ahead once as the pointer rests on its link, seen not to be HTML (its
			// body left unread), and known from then on: not fetched again, and the browser's to follow.
			site.asked.length = 0;
			const file = () => site.asked.filter(({ url }) => url === "/nav.css").map(({ navigate }) => navigate ?? "load");
			const over = async (selector) => {
				const { x, y } = await plain.eval(`(() => { const r = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
				await plain.moveTo(2, 300);
				await sleep(30);
				await plain.moveTo(x, y);
			};
			await over(".to-file");
			await until(() => file().length === 1, 3000, "the file's link fetched ahead");
			await over(".to-file");
			await sleep(300);
			assert.deepEqual(file(), ["preload"], "asked once, though rested on twice");
			assert.equal(await plain.eval("sessionStorage.getItem('rocx:loads')"), JSON.stringify({ build: BUILD, paths: ["/nav.css"] }), "kept for the tab, for this build");
			await plain.click(".to-file");
			await plain.wait("location.pathname === '/nav.css' && window.mark === undefined", 5000);
			assert.deepEqual(file(), ["preload", "load"], "followed by the browser alone");
			assert.deepEqual(plain.errors, []);
			await plain.close();
			// Followed before anything is known (no pointer came to rest): the engine asks, sees what it
			// is, and has the browser load it.
			const unknown = await browser.page();
			await unknown.beforeEachDocument(HEARD);
			await unknown.goto(`${site.url}/`);
			await unknown.wait("window.ready", 5000);
			site.asked.length = 0;
			await unknown.eval("document.querySelector('.to-file').click()");
			await unknown.wait("location.pathname === '/nav.css'", 5000);
			assert.deepEqual(file(), ["1", "load"], "asked as a navigation, then loaded");
			await unknown.close();
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("navigate! from a handler that waits for the server and runs again navigates once, after its writes; navigate_with!'s replace takes the entry's place", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			await tab.eval("window.entries = history.length");
			site.asked.length = 0;
			await tab.click(".go");
			await tab.wait("location.pathname === '/a' && document.querySelector('.a h1')", 5000);
			assert.equal(await tab.eval("location.search"), "?after=now", "the handler's second run's, with the server's answer");
			assert.equal(await kept(tab), true);
			assert.deepEqual(site.documents(), ["navigate /a?after=now"], "once");
			assert.deepEqual(await tab.eval("window.heard"), ["navigate /a?after=now", "navigated /a?after=now"]);
			assert.equal(await tab.eval("history.length - window.entries"), 1);
			await tab.click(".home-replacing");
			await tab.wait("document.querySelector('.home h1')");
			assert.equal(await tab.eval("history.length - window.entries"), 1, "replaced, not pushed");
			await tab.eval("history.back()");
			await tab.wait("location.pathname === '/' && location.search === '' && document.querySelector('.home h1') && window.heard.filter((each) => each.startsWith('navigated')).at(-1) === 'navigated /'");
			assert.equal(await kept(tab), true, "back: the entry before, home, in place");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a submission's redirect (x-rocx-redirect) is followed in place, the layout it keeps reading again what the new page's document says (D-117, D-119: asking no one), unless the visitor went to another page while it was on its way", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			assert.equal(await tab.eval("document.querySelector('.who').textContent"), "Said: who is nobody", "the layout's read, as the server rendered it");
			await tab.eval("window.layout = document.querySelector('nav')");
			site.asked.length = 0;
			await tab.click(".leave");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 3'");
			assert.equal(await tab.eval("location.pathname"), "/items/3");
			assert.equal(await kept(tab), true, "in place");
			// The answer set a cookie: the layout, kept (the same element), reads again, and says so.
			await tab.wait("document.querySelector('.who').textContent === 'Said: who is Ada'");
			assert.equal(await tab.eval("window.layout === document.querySelector('nav')"), true, "the layout kept, not made anew");
			assert.equal(site.asked.filter(({ url }) => url === "/api/say/who").length, 0, "from the document: not asked");
			// And the submission is done (no result: a redirect), not pending for ever.
			await tab.wait("[...window.ready.runtime.submissions.values()].every((source) => source.list.every((entry) => entry.state !== 'Pending'))");
			await tab.click(".to-home");
			await tab.wait("document.querySelector('.home h1')");
			let release;
			site.held["/api/leave"] = new Promise((resolve) => (release = resolve));
			await tab.click(".leave");
			await sleep(50);
			await tab.click(".to-a");
			await tab.wait("document.querySelector('.a h1')");
			release();
			await sleep(200);
			assert.equal(await tab.eval("location.pathname"), "/a", "the redirect of a submission sent from the page before isn't followed");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("back and forward render the entry's page in place, its scroll restored, its document used again within 10 s and fetched again after; a new entry starts at the top, or at its hash, and noscroll keeps the scroll", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1')");
			await tab.eval("window.scrollTo(0, 600)");
			await tab.click(".to-a");
			await tab.wait("document.querySelector('.a h1')");
			const left = await tab.eval("window.left");
			assert.ok(left >= 590, `scrolled down as it left: ${left}`);
			assert.equal(await tab.eval("window.scrollY"), 0, "a new entry, at the top");
			site.asked.length = 0;
			await tab.eval("history.back()");
			await tab.wait("document.querySelector('.item h1') && window.heard.filter((each) => each.startsWith('navigated')).at(-1) === 'navigated /items/7'");
			assert.equal(await kept(tab), true);
			assert.equal(await tab.eval("window.scrollY"), left, "back: where it was");
			assert.deepEqual(site.documents(), [], "its document, used again: fetched under 10 s ago");
			await tab.eval("history.forward()");
			await tab.wait("document.querySelector('.a h1') && window.heard.filter((each) => each.startsWith('navigated')).at(-1) === 'navigated /a'");
			assert.equal(await tab.eval("window.scrollY"), 0, "forward: where it was");
			assert.deepEqual(site.documents(), []);
			// Older than the cache keeps them for (shortened here): fetched again.
			await tab.eval("window.ready.runtime.constructor.FRESH = 100");
			await sleep(150);
			await tab.eval("history.back()");
			await tab.wait("document.querySelector('.item h1') && window.heard.filter((each) => each.startsWith('navigated')).at(-1) === 'navigated /items/7'");
			assert.deepEqual(site.documents(), ["navigate /items/7"]);
			assert.equal(await tab.eval("window.scrollY"), left);
			// A hash: its element at the top; noscroll: the scroll where it is.
			await tab.click(".to-item-hash");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 8'");
			assert.equal(await tab.eval("location.hash"), "#deep");
			assert.equal(await tab.eval("(() => { const box = document.getElementById('deep').getBoundingClientRect(); return window.scrollY > 2000 && box.top >= 0 && box.bottom <= innerHeight; })()"), true, "at its hash's element (the page's last: as far down as the page goes)");
			await tab.eval("window.scrollTo(0, 300)");
			await tab.click(".to-a-noscroll");
			await tab.wait("document.querySelector('.a h1')");
			assert.equal(await tab.eval("window.scrollY > 0"), true, "noscroll: kept");
			// A reload puts back the scroll of the entry it is on (an item's: nothing comes in above it later).
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 7'");
			await tab.eval("window.scrollTo(0, 250)");
			await tab.reload();
			await tab.wait("window.ready", 5000);
			await tab.wait("window.scrollY === 250");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("is_routing! is true from the click while a slow document is on its way, the old page staying, and false once the page is on screen; a newer navigation overtakes one on its way, which never shows", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			let release;
			site.held["/items/7"] = new Promise((resolve) => (release = resolve));
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.progress').classList.contains('on')");
			assert.equal(await tab.eval("Boolean(document.querySelector('.home h1')) && location.pathname"), "/", "the old page stays, and the address");
			release();
			await tab.wait("document.querySelector('.item h1')");
			assert.equal(await tab.eval("document.querySelector('.progress').classList.contains('on')"), false);
			// Overtaken: the item's document held, A's after it; A's comes first and wins; the item's never shows.
			let releaseItem;
			let releaseA;
			site.held["/items/7"] = new Promise((resolve) => (releaseItem = resolve));
			site.held["/a"] = new Promise((resolve) => (releaseA = resolve));
			await tab.click(".to-home");
			await tab.wait("document.querySelector('.home h1')");
			site.held["/"] = null;
			await tab.eval("window.ready.runtime.constructor.FRESH = 0");
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.progress').classList.contains('on')");
			await tab.click(".to-a");
			await sleep(50);
			releaseItem();
			await sleep(100);
			assert.equal(await tab.eval("Boolean(document.querySelector('.home h1')) && document.querySelector('.progress').classList.contains('on')"), true, "the overtaken one never shows, and one is still on its way");
			releaseA();
			await tab.wait("document.querySelector('.a h1')");
			assert.equal(await tab.eval("location.pathname + ' ' + document.querySelector('.progress').classList.contains('on')"), "/a false");
			await sleep(100);
			assert.equal(await tab.eval("location.pathname"), "/a");
			assert.equal(await kept(tab), true);
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a link to the page on screen does nothing (D-236, as Solid Router): no document asked, the page kept, its scroll and the history as they were; clicked while another page is on its way, that one is let go and the app stays", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/a");
			// Once page A has heard its channel's first word, which adds a line above the fold (a scroll
			// anchoring browser would move the scroll for it).
			await tab.wait("document.querySelector('.a .heard')?.textContent === 'resync'");
			await tab.eval("window.section = document.querySelector('.a'); window.entries = history.length; window.scrollTo(0, 400)");
			await tab.eval("window.heard.length = 0");
			site.asked.length = 0;
			// Clicked from script: a pointer's click would scroll the link into view first.
			for (const link of [".to-a", ".to-a-replace", ".to-a-noscroll"]) await tab.eval(`document.querySelector('${link}').click()`);
			await sleep(200);
			assert.deepEqual(site.documents(), [], "nothing asked");
			assert.deepEqual(await tab.eval("[location.pathname, window.section === document.querySelector('.a'), window.scrollY, history.length - window.entries, window.heard]"), ["/a", true, 400, 0, []], "the page, its scroll and the history as they were; no navigation");
			assert.equal(await kept(tab), true, "no load");
			// Another page on its way, then this one's link: that one let go, never shown.
			let release;
			site.held["/items/7"] = new Promise((resolve) => (release = resolve));
			await tab.eval("window.ready.runtime.constructor.FRESH = 0");
			await tab.eval("document.querySelector('.to-item').click()");
			await tab.wait("document.querySelector('.progress').classList.contains('on')");
			await tab.eval("document.querySelector('.to-a').click()");
			await tab.wait("!document.querySelector('.progress').classList.contains('on')");
			release();
			await sleep(150);
			assert.deepEqual(await tab.eval("[location.pathname, window.section === document.querySelector('.a'), Boolean(document.querySelector('.item'))]"), ["/a", true, false], "stayed: the item's page never shows");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a link to the page on screen with a trailing slash (/a/ on /a) does nothing too (D-236)", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/a");
			await tab.eval("window.section = document.querySelector('.a'); window.entries = history.length; window.heard.length = 0");
			site.asked.length = 0;
			await tab.eval("const link = document.createElement('a'); link.href = '/a/'; link.className = 'slashed'; document.body.append(link); link.click()");
			await sleep(200);
			assert.deepEqual(site.documents(), [], "nothing asked");
			assert.deepEqual(await tab.eval("[location.pathname, window.section === document.querySelector('.a'), history.length - window.entries, window.heard]"), ["/a", true, 0, []]);
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("an entry the browser makes for a hash on the page is in the app's history (D-238): back from another page onto it shows its page at its hash, and back on the same page fetches nothing and keeps the page", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			await tab.eval("window.section = document.querySelector('.home')");
			await tab.click(".to-below");
			await tab.wait("location.hash === '#below'");
			await tab.wait("typeof history.state?.rocx?.index === 'number'");
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 7'");
			site.asked.length = 0;
			await tab.eval("window.ready.runtime.constructor.FRESH = 0");
			await tab.eval("history.back()");
			await tab.wait("location.hash === '#below' && document.querySelector('.home h1') && !document.querySelector('.item')", 5000);
			assert.equal(await kept(tab), true, "in place");
			// At its hash, the page has its link to item 5 in sight (`data-rocx-preload="viewport"`):
			// prefetched once the observer sees it, a frame or more after the page arrived. Until it is,
			// the back below would be asked it.
			await until(() => site.documents().includes("preload /items/5"), 3000 * SCALE, "the link in sight at #below, prefetched");
			await tab.eval("window.section = document.querySelector('.home')");
			site.asked.length = 0;
			await tab.eval("history.back()");
			await tab.wait("location.pathname === '/' && location.hash === ''");
			await sleep(200);
			assert.deepEqual(site.documents(), [], "the same page: nothing asked");
			assert.equal(await tab.eval("window.section === document.querySelector('.home')"), true, "the page kept");
			await tab.eval("history.forward()");
			await tab.wait("location.hash === '#below'");
			await tab.eval("history.forward()");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 7'", 5000);
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a navigation to a hash whose element isn't on the page yet scrolls to it as it comes (D-238)", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			await tab.eval("const link = document.createElement('a'); link.href = '/a#later'; document.body.append(link); link.click()");
			await tab.wait("document.querySelector('.a h1') && location.hash === '#later'");
			assert.equal(await tab.eval("window.scrollY"), 0, "no element: at the top");
			await tab.eval("const later = document.createElement('p'); later.id = 'later'; later.textContent = 'Later'; document.querySelector('.a').append(later)");
			await tab.wait("(() => { const box = document.getElementById('later').getBoundingClientRect(); return window.scrollY > 0 && box.top >= 0 && box.bottom <= innerHeight; })()", 2000);
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("navigations the app's code starts on its own, each soon after the page before arrived, stop at the 20th in a row (D-238), said; a page's script navigating, the visitor's pointer and a link start the count again", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			const arrived = await tab.eval(`(async () => {
				let count = 0;
				for (let i = 0; i < 24; i++) {
					const went = new Promise((resolve) => {
						const done = () => { document.removeEventListener("rocx:navigated", done); resolve(true); };
						document.addEventListener("rocx:navigated", done);
						setTimeout(() => { document.removeEventListener("rocx:navigated", done); resolve(false); }, 1500);
					});
					// The app's own navigate! (its handlers', clicked from script: no visitor's pointer).
					(document.querySelector(".go") ?? document.querySelector(".home-replacing")).click();
					if (!(await went)) break;
					count++;
				}
				return count;
			})()`);
			assert.equal(arrived, 20, "the 21st stopped");
			assert.ok(tab.console.some(({ type, text }) => type === "error" && text.includes("20 navigations in a row")), `said: ${JSON.stringify(tab.console)}`);
			// A page's script navigating is its own: never counted, however many.
			const scripted = await tab.eval(`(async () => {
				let count = 0;
				for (let i = 0; i < 24; i++) {
					const went = new Promise((resolve) => document.addEventListener("rocx:navigated", () => resolve(true), { once: true }));
					window.ready.runtime.navigate(i % 2 ? "/" : "/items/7");
					await went;
					count++;
				}
				return count;
			})()`);
			assert.equal(scripted, 24);
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 7'", 5000);
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a middleware's redirect lands on its page, with its address; one to another site, and whatever isn't an app document of this build (a text 401, a crash, a refused fetch, another build), the browser loads", async () => {
		const site = await navSite();
		try {
			// The driver's click rests the pointer on the link first, and a link rested on is prefetched
			// (D-228) when the click comes late enough, which a busy machine decides. This test is of
			// what a click asks, so its pages prefetch nothing.
			const noPrefetch = "document.documentElement.setAttribute('data-rocx-preload', 'off')";
			const tab = await open(site, "/");
			await tab.eval(noPrefetch);
			await tab.eval("window.entries = history.length");
			site.rules["/guarded"] = () => ({ status: 303, headers: { location: "/items/9" }, body: "" });
			site.asked.length = 0;
			await tab.click(".to-guarded");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 9'");
			assert.equal(await tab.eval("location.pathname"), "/items/9", "the address is where it ended");
			assert.equal(await tab.eval("history.length - window.entries"), 1);
			assert.equal(await kept(tab), true);
			assert.deepEqual(site.documents(), ["navigate /guarded", "navigate /items/9"]);
			const loads = async (rule, check) => {
				site.rules["/guarded"] = rule;
				const page = await open(site, "/");
				await page.eval(noPrefetch);
				site.asked.length = 0;
				await page.click(".to-guarded");
				await page.wait(`location.pathname === '/guarded' && window.mark === undefined && document.readyState === 'complete' && ${check}`, 5000);
				// A request with no answer the browser may send again: once each, in order.
				const documents = site.documents().filter((each, at, all) => each !== all[at - 1]);
				await page.close();
				return documents;
			};
			const text = (status, body) => () => ({ status, headers: { "content-type": "text/plain; charset=utf-8" }, body });
			assert.deepEqual(await loads(text(401, "members only"), "document.body.textContent === 'members only'"), ["navigate /guarded", "load /guarded"], "a text 401: loaded, and shown as the server said it");
			assert.deepEqual(await loads(text(500, "roc crashed"), "document.body.textContent === 'roc crashed'"), ["navigate /guarded", "load /guarded"], "a crash");
			const navigating = (answer) => (request) => (request.headers["x-rocx-navigate"] ? answer(request) : null);
			assert.deepEqual(
				await loads(
					navigating((request) => {
						request.socket.destroy();
						return new Promise(() => {});
					}),
					"document.querySelector('.guarded h1') && window.ready",
				),
				["navigate /guarded", "load /guarded"],
				"a fetch refused (no answer): loaded",
			);
			assert.deepEqual(await loads(navigating(() => ({ status: 200, headers: { "content-type": "text/html; charset=utf-8" }, body: site.render("/guarded").html.replace(`data-build="${BUILD}"`, 'data-build="0badbeef"') })), "document.querySelector('.guarded h1') && window.ready"), ["navigate /guarded", "load /guarded"], "another build's: loaded, which brings its wasm");
			assert.deepEqual(await loads(navigating(() => ({ status: 303, headers: { location: "http://localhost:9/sign-in" }, body: "" })), "document.querySelector('.guarded h1') && window.ready"), ["navigate /guarded", "load /guarded"], "a redirect to another site: the link's URL, loaded");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("the old page's effects, timers and channel stop with it and the new page's start; a navigation that keeps the set of channels opens no stream again", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/a");
			await tab.wait("window.ticks > 2 && document.querySelector('.heard').textContent === 'resync'");
			assert.deepEqual(site.live.connects, [["/news/nav"]]);
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1') && window.heard.includes('item 7')");
			const ticks = await tab.eval("window.ticks");
			await sleep(150);
			assert.equal(await tab.eval("window.ticks"), ticks, "A's timer, and its effect, stopped");
			await sleep(50);
			assert.equal(site.live.streams.length, 0, "nothing left to hear: the stream closed");
			await tab.click(".to-a");
			await tab.wait("document.querySelector('.a .heard')?.textContent === 'resync' && window.ticks < " + ticks);
			assert.equal(site.live.connects.length, 2, "A again: one stream opened");
			await tab.eval("window.ready.runtime.navigate('/a?again=1')");
			await tab.wait("location.search === '?again=1' && document.querySelector('.a .heard')?.textContent === 'resync'");
			await sleep(100);
			assert.equal(site.live.connects.length, 2, "A to A: the same channels, no stream opened again");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("200 navigations leave no allocation behind", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			// Chrome ignores more than 200 changes of the history in 10 s: the entries stay as they are.
			await tab.eval("history.pushState = history.replaceState = () => {}");
			// By links, as a visitor goes: 200 navigations the app started on its own, one right after
			// another, would be a loop (D-238).
			const round = (n) => tab.eval(`(async () => { const runtime = window.ready.runtime; for (let i = 0; i < ${n}; i++) { const went = new Promise((resolve) => document.addEventListener("rocx:navigated", resolve, { once: true })); document.querySelector(i % 2 ? ".to-home" : ".to-item").click(); await went; } return [runtime.live(), window.heard.filter((each) => each.startsWith("navigated")).length]; })()`);
			await round(2);
			const [before, was] = await round(2);
			const [after, now] = await round(200);
			assert.equal(now - was, 200, "200 navigations, each to its page");
			assert.equal(await tab.eval("document.querySelector('footer.at').textContent + ' ' + Boolean(document.querySelector('.home h1'))"), "/ true");
			assert.equal(after, before, "as many allocations live as before");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("under a base (/rocx/, as GitHub Pages serves a project): a link navigates in place, the address under the base, where it is without it, the URLs the runtime writes under it; the page a load renders", async () => {
		const site = await navSite({ base: "/rocx/" });
		try {
			const tab = await open(site, "/");
			site.asked.length = 0;
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 7'");
			assert.equal(await kept(tab), true);
			assert.deepEqual([await tab.eval("location.pathname"), await tab.eval("document.querySelector('footer.at').textContent")], ["/rocx/items/7", "/items/7"]);
			assert.deepEqual(site.documents(), ["navigate /rocx/items/7"]);
			assert.equal(await tab.eval("document.querySelector('.to-a').getAttribute('href')"), "/rocx/a", "the runtime writes a link under the base");
			const navigated = await tab.eval(SNAPSHOT);
			const loaded = await browser.page();
			await loaded.beforeEachDocument(HEARD);
			await loaded.goto(`${site.url}/items/7`);
			await loaded.wait("window.ready", 5000);
			assert.equal(navigated, await loaded.eval(SNAPSHOT));
			await tab.click(".to-home");
			await tab.wait("document.querySelector('.home h1') && location.pathname === '/rocx/'");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await loaded.close();
			await tab.close();
		} finally {
			await site.close();
		}
	});

	// ---- Phase 3: prefetch and View Transitions ----

	/** Where the pointer goes on the element `selector` finds: its first box's middle that is it, once
	 * it holds still (browser.mjs's `HOLD_STILL`; a link that wraps has two boxes, and the middle of
	 * the box around both may be another link's). */
	const middle = (tab, selector) => tab.eval(`(async () => { const element = document.querySelector(${JSON.stringify(selector)}); ${HOLD_STILL} })()`);

	/** The pointer moved over the element `selector` finds, and left resting there. */
	async function hover(tab, selector) {
		const { x, y } = await middle(tab, selector);
		await tab.moveTo(x, y);
	}

	test("prefetch: a link the pointer rests on, one the keyboard focuses and one touched are fetched ahead (x-rocx-navigate: preload), and a click then asks nothing more; one the pointer only passes isn't", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			site.asked.length = 0;
			// Passed over: both places measured first, so the pointer is on the link for a round trip
			// of the protocol, not a measuring's frames too.
			const item = await middle(tab, ".to-item");
			const skip = await middle(tab, ".skip");
			await tab.moveTo(item.x, item.y);
			await tab.moveTo(skip.x, skip.y);
			await sleep(150);
			assert.deepEqual(site.documents(), [], "passed over, under 65 ms: nothing");
			await hover(tab, ".to-a");
			await until(() => site.documents().length > 0, 3000 * SCALE, "the rest, then a prefetch");
			assert.deepEqual(site.documents(), ["preload /a"], "rested on: its page, prefetched");
			await tab.click(".to-a");
			await tab.wait("document.querySelector('.a h1')");
			assert.equal(await kept(tab), true);
			assert.deepEqual(site.documents(), ["preload /a"], "the click: one request, the prefetch's");
			await tab.eval("document.activeElement?.blur()");
			site.asked.length = 0;
			for (let presses = 0; presses < 12 && (await tab.eval("document.activeElement?.className")) !== "to-item"; presses++) await tab.press("Tab");
			await until(() => site.documents().includes("preload /items/7"), 3000 * SCALE).catch(() => assert.fail(`focused by the keyboard: prefetched (${site.documents()})`));
			// A finger put down on it, then swiped off, so the touch is no tap and nothing is clicked.
			const { x, y } = await middle(tab, ".to-item-hash");
			await tab.touchDrag({ x, y }, { x, y: y + 80 }, { hold: 0 });
			await until(() => site.documents().includes("preload /items/8"), 3000 * SCALE).catch(() => assert.fail(`touched: prefetched (${site.documents()})`));
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("prefetch: one older than 10 s (shortened here) is fetched again; a submission's result empties the cache", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			await tab.eval("window.ready.runtime.constructor.FRESH = 300");
			site.asked.length = 0;
			await hover(tab, ".to-a");
			await sleep(400);
			await tab.click(".to-a");
			await tab.wait("document.querySelector('.a h1')");
			assert.deepEqual(site.documents(), ["preload /a", "navigate /a"], "too old: asked again");
			await tab.eval("window.ready.runtime.constructor.FRESH = 10000");
			await tab.click(".to-home");
			await tab.wait("document.querySelector('.home h1')");
			site.asked.length = 0;
			await hover(tab, ".to-item");
			await until(() => site.documents().length > 0, 3000 * SCALE, "the rest, then a prefetch");
			assert.deepEqual(site.documents(), ["preload /items/7"]);
			await tab.click(".poke");
			await tab.wait("window.ready.runtime.pages.size === 0");
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1')");
			assert.deepEqual(site.documents(), ["preload /items/7", "navigate /items/7"], "the data changed: its page asked again");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a submission's redirect empties the cache too: a page fetched before it is asked again", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			await tab.eval("window.ready.runtime.constructor.FRESH = 10000");
			site.asked.length = 0;
			await hover(tab, ".to-item");
			await until(() => site.documents().length > 0, 3000 * SCALE, "the rest, then a prefetch");
			assert.deepEqual(site.documents(), ["preload /items/7"]);
			await tab.click(".leave");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 3'");
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.item h1')?.textContent === 'Item 7'");
			assert.deepEqual(site.documents(), ["preload /items/7", "navigate /items/3", "navigate /items/7"], "the data changed: the page prefetched before asked again");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("prefetch: data-rocx-preload=\"off\" on a link, or on <html> for the app, never; \"viewport\" as the link comes into sight, once", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			await sleep(100);
			assert.deepEqual(site.documents(), ["load /"], "the link below the fold, not in sight: not yet");
			site.asked.length = 0;
			await hover(tab, ".to-a-off");
			await sleep(150);
			assert.deepEqual(site.documents(), [], "off: not on hover");
			await tab.eval("document.documentElement.setAttribute('data-rocx-preload', 'off')");
			await hover(tab, ".to-item");
			await sleep(150);
			assert.deepEqual(site.documents(), [], "off for the app");
			// The pointer off the links, where scrolling brings none under it: back at the top, a link
			// it still rested on would be hovered again, and prefetched now that it may be.
			await hover(tab, ".home h1");
			await tab.eval("document.documentElement.removeAttribute('data-rocx-preload')");
			await tab.eval("document.querySelector('.to-seen').scrollIntoView()");
			await tab.wait("window.ready.runtime.pages.has(location.origin + '/items/5')");
			await tab.eval("window.scrollTo(0, 0)");
			await tab.eval("document.querySelector('.to-seen').scrollIntoView()");
			await sleep(100);
			assert.deepEqual(site.documents(), ["preload /items/5"], "seen: prefetched, once");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("View Transitions: a navigation is one only when the app asks (<html data-rocx-transitions>) and the browser has them, never with less motion asked for", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/");
			await tab.eval("window.transitions = 0; window.playing = 0; const original = document.startViewTransition.bind(document); document.startViewTransition = (update) => { window.transitions++; window.playing++; const transition = original(update); const done = () => window.playing--; transition.finished.then(done, done); return transition; }");
			// A transition playing covers the page: the next click once it is over (its `finished`; its
			// animations start only after the new page is in, so none playing yet isn't enough: on a
			// slower machine a click went to the transition's overlay).
			const go = async (selector, check) => {
				await tab.wait("window.playing === 0 && document.getAnimations().length === 0");
				await tab.click(selector);
				await tab.wait(check);
				return tab.eval("window.transitions");
			};
			assert.equal(await go(".to-a", "document.querySelector('.a h1')"), 0, "not asked for");
			await tab.eval("document.documentElement.setAttribute('data-rocx-transitions', '')");
			assert.equal(await go(".to-item", "document.querySelector('.item h1')"), 1, "asked for: one");
			assert.equal(await tab.eval("document.title + ' ' + (window.mark === 'kept')"), "An item · Nav true");
			await tab.emulateMedia({ reducedMotion: "reduce" });
			assert.equal(await go(".to-home", "document.querySelector('.home h1')"), 1, "less motion asked for: none");
			await tab.emulateMedia({ reducedMotion: null });
			await tab.eval("window.kept = document.startViewTransition; document.startViewTransition = undefined");
			assert.equal(await go(".to-a", "document.querySelector('.a h1')"), 1, "a browser without them: none, and the page all the same");
			await tab.eval("document.startViewTransition = window.kept");
			assert.equal(await go(".to-home", "document.querySelector('.home h1')"), 2);
			// One navigation after another, the next starting before the last's animation is ready (both
			// documents kept, so nothing waits for the server): the last is skipped, its `ready` rejected
			// with an AbortError the runtime hears, and nothing is said.
			await tab.eval(`(async () => { const runtime = window.ready.runtime; await runtime.navigate("/a"); await runtime.navigate("/"); })()`);
			await tab.wait("document.querySelector('.home h1') && document.getAnimations().length === 0");
			assert.equal(await tab.eval("window.transitions"), 4);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("transition:move: what glides to its place within a page is there at once on the next, though both pages name it alike (D-295)", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/moves");
			await tab.eval("window.glides = []; window.ready.runtime.observer = { glide: ({ key }) => window.glides.push(key) }");
			/** A click, and what it had glide once `check` holds and two frames more have passed. */
			const after = async (selector, check) => {
				await tab.wait("document.getAnimations().length === 0");
				await tab.eval("window.glides = []");
				await tab.click(selector);
				await tab.wait(check);
				await tab.eval("new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))");
				return { glides: (await tab.eval("window.glides")).sort(), playing: await tab.eval("document.getAnimations().length") };
			};
			const none = { glides: [], playing: 0 };
			assert.deepEqual(await after(".turn", "document.querySelector('.thing').textContent === '3'"), { glides: ["1", "3"], playing: 2 }, "in its page, each to its new place");
			assert.deepEqual(await after(".to-days", "document.querySelector('.days h1')"), none, "another page's are new");
			assert.deepEqual(await after(".put-off", "document.querySelectorAll('.later .thing').length === 2"), { glides: ["1", "2", "3"], playing: 3 }, "from one list to another of the page");
			assert.deepEqual(await after(".to-moves", "document.querySelector('.moves h1')"), none);
			assert.deepEqual(await after(".to-days", "document.querySelector('.days h1')"), none);
			// Back, from where the browser keeps the page's document.
			await tab.eval("history.back()");
			await tab.wait("document.querySelector('.moves h1')");
			await tab.eval("new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))");
			assert.deepEqual(await tab.eval("[window.glides, document.getAnimations().length]"), [[], 0]);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	// ---- Phase 2: kept levels, the query in place, <A>, <Navigate>, GET forms ----

	/** What the page is made of, by identity: the shop's layout and the item page's article, as they
	 * are now (a level kept is the same element; one made anew is another). */
	const MARK = "window.levels = { shop: document.querySelector('.shop'), item: document.querySelector('.item-page') }";

	test("kept levels (D-040, phase 2): a layout below the root is kept while its key (its file, its own params) is the same, its signal, a field's text and its region with it, and made anew when it changes; a page is made anew when its params change; links' aria-current follows (D-086); the page as a load renders it", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/shop/books/1");
			await tab.click(".shop-count");
			await tab.click(".item-count");
			await tab.wait("document.querySelector('.shop-count').textContent === 'Shop clicks 1' && document.querySelector('.item-count').textContent === 'Item clicks 1'");
			await tab.eval(`document.querySelector('.shop-input').value = 'kept text'; ${MARK}`);
			const active = "[...document.querySelectorAll('.shop-nav a')].map((a) => [a.className.replace(/rx-\\w+/, '').trim(), a.getAttribute('aria-current')])";
			assert.deepEqual(await tab.eval(active), [["shop-all", "true"], ["shop-one", "page"], ["shop-two", null], ["shop-games", null]], "a link where the page is: aria-current page; one to a path the page is under: true");
			site.asked.length = 0;
			await tab.click(".shop-two");
			await tab.wait("location.pathname === '/shop/books/2' && document.querySelector('.item-page h1')?.textContent === 'Item 2 of books'");
			assert.equal(await kept(tab), true);
			assert.deepEqual(site.documents(), ["navigate /shop/books/2"]);
			assert.deepEqual(
				await tab.eval("[window.levels.shop === document.querySelector('.shop'), window.levels.item === document.querySelector('.item-page'), document.querySelector('.shop-count').textContent, document.querySelector('.shop-input').value, document.querySelector('.item-count').textContent]"),
				[true, false, "Shop clicks 1", "kept text", "Item clicks 0"],
				"the shop's layout kept, its signal and the field's text with it; the page, with new params, made anew",
			);
			assert.deepEqual(await tab.eval(active), [["shop-all", "true"], ["shop-one", null], ["shop-two", "page"], ["shop-games", null]], "the marks follow the navigation (the kept layout's links marked again)");
			assert.deepEqual(await tab.eval("[document.querySelector('.shop-note').textContent, document.querySelector('.note').textContent, document.title]"), ["The shop's note, for books", "The layout's note, for An item in a shop", "An item in a shop · Nav"], "a kept level's regions are the document's; the root layout's title follows the page's meta");
			const navigated = await tab.eval(SNAPSHOT);
			const loaded = await browser.page();
			await loaded.beforeEachDocument(HEARD);
			await loaded.goto(`${site.url}/shop/books/2`);
			await loaded.wait("window.ready", 5000);
			// The layout's counter is its own, kept (1), where a load starts it at 0.
			const fresh = (html) => html.replace("Shop clicks 1", "Shop clicks 0");
			assert.equal(fresh(navigated), await loaded.eval(SNAPSHOT), "with its layouts kept, the page a load renders, byte for byte outside the host's elements (but for the kept layout's own state)");
			await loaded.close();
			// Another shop: the layout's own param changes, so it is made anew, its region the new one's.
			await tab.eval(MARK);
			await tab.click(".shop-games");
			await tab.wait("location.pathname === '/shop/games/1' && document.querySelector('.shop').dataset.cat === 'games'");
			assert.deepEqual(
				await tab.eval("[window.levels.shop === document.querySelector('.shop'), document.querySelector('.shop-count').textContent, document.querySelector('.shop-input').value, document.querySelector('.shop-note').textContent]"),
				[false, "Shop clicks 0", "", "The shop's note, for games"],
			);
			// The page's meta, which the shop's layout takes: a layout below the root layout is given a
			// getter that follows the page, so one that is kept shows the next page's.
			assert.equal(await tab.eval("document.querySelector('.shop-title').textContent"), "An item in a shop");
			await tab.eval(MARK);
			await tab.click(".shop-all");
			await tab.wait("location.pathname === '/shop/games' && document.querySelector('.front h1')?.textContent === 'All of games'");
			assert.deepEqual(await tab.eval("[window.levels.shop === document.querySelector('.shop'), document.querySelector('.shop-title').textContent]"), [true, "A shop"], "the layout kept, the meta the next page's");
			assert.deepEqual(await tab.eval(active), [["shop-all", "page"], ["shop-one", null], ["shop-two", null], ["shop-games", null]], "at the link's own path: page");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console.filter((entry) => entry.type === "warning" || entry.type === "error"), []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("the query in place (§7): set! merges into it and \"\" takes a name out, an entry pushed (set_with!'s replace replaces it); no document fetched, the page and its layouts kept, only what read the query reads again; back and forward between such entries in place too", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/shop/books/1?size=s");
			await tab.click(".item-count");
			await tab.wait("document.querySelector('.item-count').textContent === 'Item clicks 1'");
			await tab.eval(`window.entries = history.length; ${MARK}`);
			const page = "[location.search, document.querySelector('.color').textContent, document.querySelector('.query').textContent, document.querySelector('.color-said').textContent, document.querySelector('.item-count').textContent, window.levels.item === document.querySelector('.item-page'), window.levels.shop === document.querySelector('.shop')]";
			const reads = () => site.asked.map(({ url }) => url).filter((url) => !url.includes("/rocx/live"));
			site.asked.length = 0;
			await tab.click(".to-red");
			await tab.wait("document.querySelector('.color-said').textContent === 'Said: color-red'");
			assert.deepEqual(await tab.eval(page), ["?size=s&color=red", "red", "size=s&color=red", "Said: color-red", "Item clicks 1", true, true], "merged, the page kept");
			assert.deepEqual(reads(), ["/api/say/color-red"], "no document: only the read whose URL changed");
			assert.equal(await tab.eval("history.length - window.entries"), 1, "an entry pushed");
			await tab.click(".to-size");
			await tab.wait("location.search === '?size=m&color=red'");
			assert.equal(await tab.eval("history.length - window.entries"), 1, "set_with!'s replace: the entry replaced");
			await tab.click(".to-plain");
			await tab.wait("document.querySelector('.color').textContent === 'none' && document.querySelector('.color-said').textContent === 'Said: color-none'");
			assert.deepEqual(await tab.eval(page), ["?size=m", "none", "size=m", "Said: color-none", "Item clicks 1", true, true], "\"\" takes the name out");
			await tab.eval("history.back()");
			await tab.wait("location.search === '?size=m&color=red' && document.querySelector('.color').textContent === 'red'");
			assert.deepEqual((await tab.eval(page)).slice(4), ["Item clicks 1", true, true], "back: in place too");
			assert.deepEqual(site.documents(), [], "no document asked all along");
			assert.equal(await kept(tab), true);
			// A link to another query of the page, likewise (a plain <a href="?…">).
			await tab.eval("const link = document.createElement('a'); link.className = 'to-green'; link.textContent = 'Green'; link.href = '?color=green'; document.querySelector('.item-page').append(link)");
			await tab.click(".to-green");
			await tab.wait("location.search === '?color=green' && document.querySelector('.color').textContent === 'green'");
			assert.deepEqual(site.documents(), []);
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a layout that read where it is once, in its body, is made anew by each navigation (§4.3), and the runtime says which; a query change under it fetches the document", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/once/1");
			await tab.click(".once-count");
			await tab.wait("document.querySelector('.once-count').textContent === 'Once clicks 1'");
			await tab.eval("window.remade = []; window.ready.runtime.observer = { remade: ({ level }) => window.remade.push(level) }");
			site.asked.length = 0;
			await tab.click(".once-next");
			await tab.wait("location.pathname === '/once/2' && document.querySelector('.once-n').textContent === 'Once 2'");
			assert.equal(await kept(tab), true);
			assert.deepEqual(await tab.eval("[document.querySelector('.once-path').textContent, document.querySelector('.once-count').textContent, window.remade]"), ["/once/2", "Once clicks 0", ["routes/once/+layout.rocx"]], "made anew, so what it shows is where it is now");
			assert.deepEqual(site.documents(), ["navigate /once/2"]);
			site.asked.length = 0;
			await tab.eval("window.ready.runtime.navigate('?x=1')");
			await tab.wait("location.search === '?x=1' && window.remade.length === 2");
			assert.deepEqual(site.documents(), ["navigate /once/2?x=1"], "a level to make anew: the page's document fetched for it");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("<Navigate> sends the visitor elsewhere as the page renders: in the browser, a navigation that replaces its entry; a GET form navigates in place to its URL with its fields as the query", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/a");
			await tab.eval("window.entries = history.length");
			site.asked.length = 0;
			await tab.eval("window.ready.runtime.navigate('/away')");
			await tab.wait("location.pathname === '/a' && window.heard.includes('navigated /away') && window.heard.filter((each) => each === 'navigated /a').length === 1", 5000);
			assert.equal(await kept(tab), true);
			assert.deepEqual(site.documents(), ["navigate /away", "navigate /a"]);
			assert.equal(await tab.eval("history.length - window.entries"), 1, "/away's entry replaced by A's");
			await tab.eval("history.back()");
			await tab.wait("location.pathname === '/' || location.pathname === '/a'");
			// A GET form.
			const form = await open(site, "/shop/books/1");
			site.asked.length = 0;
			await form.click(".find-go");
			await form.wait("location.pathname === '/shop/books/2' && location.search === '?color=blue' && document.querySelector('.color').textContent === 'blue'");
			assert.equal(await kept(form), true, "in place");
			assert.deepEqual(site.documents(), ["navigate /shop/books/2?color=blue"]);
			assert.deepEqual(form.errors, []);
			await form.close();
			await tab.close();
		} finally {
			await site.close();
		}
	});

	// Which forms the runtime sends (D-095): runtime.js's `formKey` unit test, on the engine's now (its
	// nav decides in Rust): engine/src/engine/submissions.rs's `which_forms_the_engine_sends`, the same
	// cases (D-158).

	test("a form to one of the app's endpoints that nothing on the page reads is posted as the browser would, answered as a plain form, and followed in place (D-095, D-118): its result and its refusal back to the page it came from, kept, reading the server's document (D-119), its redirect to where it goes; a path with a param and fields in its query too; a form into a frame, and one to a path no endpoint has, are the browser's", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/notes");
			await tab.eval("window.section = document.querySelector('.notes'); window.scrollTo(0, 40)");
			const back = () => site.documents().filter((each) => each === "navigate /notes").length;
			// A result: posted as the browser would, back to the page, whose document is fetched: the page
			// kept (its elements, its scroll), reading what the document says (a flash among it).
			let before = back();
			await tab.click(".fine button");
			await until(() => site.posted.length === 1);
			await until(() => back() > before);
			assert.deepEqual(site.posted[0], { url: "/api/notes", body: "note=fine", submission: null, inPlace: "1" });
			assert.equal(await kept(tab), true, "no load");
			await tab.wait("window.ready.runtime.navigation === null");
			assert.equal(await tab.eval("window.section === document.querySelector('.notes')"), true, "the page kept, not made anew");
			assert.equal(await tab.eval("location.pathname"), "/notes");
			// A param in the endpoint's path, and fields in the form's URL's query.
			before = back();
			await tab.click(".item button");
			await until(() => site.posted.length === 2);
			await until(() => back() > before);
			assert.deepEqual(site.posted[1], { url: "/api/items/3?star=yes", body: "note=starred", submission: null, inPlace: "1" });
			assert.equal(await kept(tab), true);
			// A refusal nothing reads: back to the page as a plain post's is, where its flash shows it;
			// nothing for the console to say.
			before = back();
			await tab.click(".refused button");
			await until(() => site.posted.length === 3);
			await until(() => back() > before);
			assert.deepEqual(tab.console, []);
			assert.equal(await kept(tab), true);
			// Into a frame: the browser's, with no x-rocx-submission.
			await tab.click(".framed button");
			await until(() => site.posted.length === 4);
			assert.deepEqual(site.posted[3], { url: "/api/notes", body: "note=framed", submission: null, inPlace: null });
			assert.equal(await kept(tab), true, "the page stays: the frame took the answer");
			// A redirect of the endpoint's own: followed in place.
			await tab.click(".away button");
			await tab.wait("document.querySelector('.a h1') !== null", 5000);
			assert.equal(await tab.eval("location.pathname"), "/a");
			assert.equal(await kept(tab), true, "in place");
			assert.equal(site.posted[4].inPlace, "1");
			// A path no endpoint has: the browser posts it, and loads where it is sent.
			const other = await open(site, "/notes");
			await other.click(".elsewhere button");
			await other.wait("location.pathname === '/a' && window.ready !== undefined", 5000);
			assert.equal(await kept(other), false, "a load");
			assert.deepEqual(site.posted.at(-1), { url: "/nowhere", body: "note=nowhere", submission: null, inPlace: null });
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(other.errors, []);
			await other.close();
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("rocx:navigated ends every navigation a form's answer makes, the page it came from brought back unchanged (D-119) as well as another page, and what waited for it goes on", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/notes");
			// Back to the page it came from, which the document leaves as it was: no batch, still told.
			await tab.click(".fine button");
			await tab.wait("window.heard.includes('navigated /notes')", 5000);
			assert.deepEqual(await tab.eval("window.heard"), ["navigate /notes", "navigated /notes"]);
			await tab.wait("window.ready.runtime.navigation === null");
			// Again: told once each time.
			await tab.click(".fine button");
			await tab.wait("window.heard.filter((each) => each === 'navigated /notes').length === 2", 5000);
			// The endpoint's own redirect, to another page.
			await tab.click(".away button");
			await tab.wait("document.querySelector('.a h1') !== null && window.heard.includes('navigated /a')", 5000);
			assert.deepEqual(await tab.eval("window.heard"), ["navigate /notes", "navigated /notes", "navigate /notes", "navigated /notes", "navigate /a", "navigated /a"]);
			assert.equal(await kept(tab), true, "all in place");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a form the server fails on shows it where the form is, in the page's <Errored> (D-121); a form or a link marked data-rocx-reload is the browser's (D-124); a form that succeeded is emptied, but one marked data-rocx-keep (D-122)", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/notes");
			// Succeeded: what was typed gives way to the form's own values again.
			await tab.eval("document.querySelector('.fine input').value = 'typed'");
			await tab.click(".fine button");
			await until(() => site.posted.length === 1);
			await tab.wait("document.querySelector('.fine input').value === 'fine'");
			// data-rocx-keep: what was typed stays.
			await tab.eval("document.querySelector('.keep input').value = 'still typed'");
			await tab.click(".keep button");
			await until(() => site.posted.length === 2);
			await tab.wait("window.ready.runtime.navigation === null && [...window.ready.runtime.submissions.values()].every((source) => source.list.every((entry) => entry.state !== 'Pending'))");
			assert.equal(await tab.eval("document.querySelector('.keep input').value"), "still typed");
			// The server fails: its 500 shown where the form is, as the browser would show it.
			await tab.click(".crash button");
			await until(() => site.posted.length === 3);
			await tab.wait("document.querySelector('.error .problem')?.textContent.includes('the notes broke')");
			assert.match(await tab.eval("document.querySelector('.error .problem').textContent"), /^POST \/api\/notes: 500: the notes broke$/);
			assert.equal(await kept(tab), true, "no load");
			// data-rocx-reload: the browser posts it, and loads what it answers.
			const other = await open(site, "/notes");
			await other.click(".reloaded button");
			await until(() => site.posted.some((each) => each.body === "note=reloaded"));
			assert.deepEqual(site.posted.find((each) => each.body === "note=reloaded"), { url: "/api/notes", body: "note=reloaded", submission: null, inPlace: null });
			// And a link so marked: loaded.
			const linked = await open(site, "/");
			site.asked.length = 0;
			await linked.click(".to-a-reload");
			await linked.wait("location.pathname === '/a' && document.querySelector('.a h1') !== null", 5000);
			assert.equal(await kept(linked), false, "a load");
			assert.deepEqual(site.documents(), ["load /a"]);
			assert.deepEqual(tab.errors, []);
			await other.close();
			await linked.close();
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a form whose submission the page reads: emptied once it succeeds, which emptied!() says, its input bound to field!() empty; one marked data-rocx-keep keeps what was typed, field!() too (D-122)", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/drafts");
			// Typed as a person types: the engine hears the input.
			const type = (form, text) => tab.eval(`(() => { const input = document.querySelector(".${form} input"); input.value = ${JSON.stringify(text)}; input.dispatchEvent(new Event("input", { bubbles: true })); })()`);
			const state = (form) => tab.eval(`document.querySelector(".${form} .state").textContent`);
			const value = (form) => tab.eval(`document.querySelector(".${form} input").value`);
			assert.deepEqual([await state("emptying"), await state("keeping")], ["as typed", "as typed"]);
			await type("emptying", "typed");
			await tab.click(".emptying button");
			await tab.wait(`document.querySelector(".emptying .state").textContent === "emptied"`);
			assert.equal(await value("emptying"), "");
			assert.deepEqual(site.posted.map((each) => [each.url, each.body, each.submission]), [["/api/drafts", "note=typed", "1"]], "sent by the runtime, for the page that reads it");
			// Kept: what was typed stays in the input, and field!() gives it, so the hole bound to it doesn't take it away.
			await type("keeping", "still typed");
			await tab.click(".keeping button");
			await until(() => site.posted.length === 2);
			await tab.wait("[...window.ready.runtime.submissions.values()].every((source) => source.list.every((entry) => entry.state !== 'Pending'))");
			await sleep(50);
			assert.deepEqual([await state("keeping"), await value("keeping")], ["as typed", "still typed"]);
			assert.deepEqual([await state("emptying"), await value("emptying")], ["emptied", ""]);
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a result refreshes the page's <NoHydration> regions that read the server's data (<!--nohydration:read-->, D-120) from its document; one that read nothing isn't asked for", async () => {
		const site = await navSite();
		try {
			site.regionsRead = true;
			const tab = await open(site, "/");
			assert.match(await tab.eval("document.querySelector('.note').textContent"), /^\(\d+\) The layout's note, for Home$/);
			const before = await tab.eval("document.querySelector('.note').textContent");
			site.asked.length = 0;
			await tab.click(".poke");
			await tab.wait(`document.querySelector('.note').textContent !== ${JSON.stringify(before)}`);
			assert.deepEqual(site.documents(), ["navigate /"], "the page's document, for its regions");
			assert.equal(await kept(tab), true, "in place");
			// A region of static markup: nothing asked.
			site.regionsRead = false;
			const plain = await open(site, "/");
			site.asked.length = 0;
			await plain.click(".poke");
			await until(() => site.asked.some(({ url }) => url === "/api/poke"));
			await sleep(300);
			assert.deepEqual(site.documents(), [], "no document for a region that read nothing");
			assert.deepEqual(tab.errors, []);
			await plain.close();
			await tab.close();
		} finally {
			await site.close();
		}
	});

	/** How many `beforeunload` listeners the page has (the runtime's guard, `guardUnload`): every
	 * document's `addEventListener` and `removeEventListener` counted. */
	const UNLOAD_GUARDS = `
	window.unloadGuards = 0;
	const added = window.addEventListener, removed = window.removeEventListener;
	window.addEventListener = function (type, ...rest) { if (type === "beforeunload") window.unloadGuards++; return added.call(this, type, ...rest); };
	window.removeEventListener = function (type, ...rest) { if (type === "beforeunload") window.unloadGuards--; return removed.call(this, type, ...rest); };
`;

	/** The editor's leaves heard (`nav.leave`), and its navigations. */
	const leaves = (tab) => tab.eval("window.heard.filter((each) => each.startsWith('leave ') || each.startsWith('navigate '))");

	test("use_before_leave!: a link and navigate! stopped while the draft is unsaved (the page and its address stay, nothing fetched), each listener told where it goes and whether one before stopped it; retry! later from the dialog, forced past a second listener, or asking again", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/editor");
			await tab.click(".draft");
			await tab.type(".draft", "Hello");
			await tab.wait("document.querySelector('.state').textContent === 'unsaved'");
			await tab.eval("window.entries = history.length");
			site.asked.length = 0;
			// A link: stopped, and the dialog has the leave.
			await tab.click(".to-a");
			await tab.wait("document.querySelector('.leaving')?.textContent === 'Leave for /a?'");
			assert.deepEqual(await leaves(tab), ["leave editor /a from /editor"], "the listener asked, before anything else");
			assert.deepEqual(await tab.eval("[location.pathname, history.length - window.entries, document.querySelector('.draft').value, document.querySelector('.progress').classList.contains('on')]"), ["/editor", 0, "Hello", false], "the page, its address and its history as they were, no navigation on its way");
			assert.deepEqual(site.documents().filter((each) => each.startsWith("navigate")), [], "no document fetched");
			// Discard: forced, the listener isn't asked again.
			await tab.click(".discard");
			await tab.wait("location.pathname === '/a' && document.querySelector('.a h1')");
			assert.equal(await kept(tab), true, "in place");
			assert.deepEqual(await leaves(tab), ["leave editor /a from /editor", "navigate /a"]);
			assert.equal(await tab.eval("history.length - window.entries"), 1, "its entry pushed, as the link's would have been");
			// The editor again (made anew: its draft empty), navigate! stopped.
			await tab.click(".to-editor");
			await tab.wait("document.querySelector('.editor h1') && document.querySelector('.state').textContent === 'saved'");
			await tab.eval("window.heard.length = 0");
			await tab.type(".draft", "Again");
			await tab.click(".go");
			await tab.wait("document.querySelector('.leaving')?.textContent === 'Leave for /a?'");
			assert.deepEqual(await leaves(tab), ["leave editor /a from /editor"]);
			// A second listener (the strict guard): asked after the editor's, told the editor stopped it.
			await tab.click(".strict");
			await tab.wait("document.querySelector('.strict-on')");
			await tab.click(".to-item");
			await tab.wait("document.querySelector('.leaving')?.textContent === 'Leave for /items/7?'");
			assert.deepEqual(await leaves(tab), ["leave editor /a from /editor", "leave editor /items/7 from /editor", "leave strict /items/7 from /editor after one stopped it"]);
			// Saved, then asked again: the editor lets it go, the strict guard doesn't.
			await tab.click(".save");
			await tab.wait("document.querySelector('.state').textContent === 'saved'");
			await tab.click(".again");
			await tab.wait("window.heard.length === 5");
			assert.deepEqual((await leaves(tab)).slice(3), ["leave editor /items/7 from /editor", "leave strict /items/7 from /editor"]);
			assert.equal(await tab.eval("location.pathname"), "/editor", "still stopped, by the strict guard");
			// Forced: past the strict guard, neither asked.
			await tab.click(".discard");
			await tab.wait("location.pathname === '/items/7' && document.querySelector('.item h1')");
			assert.deepEqual((await leaves(tab)).slice(5), ["navigate /items/7"]);
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("use_before_leave!: back stopped has the address go back where it was (the page never changed); retry! goes back again, forced; forward from a page with no listener isn't asked; forward stopped, and staying", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/a");
			await tab.click(".to-editor");
			await tab.wait("document.querySelector('.editor h1')");
			await tab.eval("window.entries = history.length; window.index = history.state.rocx.index; window.heard.length = 0");
			await tab.type(".draft", "Unsaved");
			await tab.wait("document.querySelector('.state').textContent === 'unsaved'");
			site.asked.length = 0;
			await tab.eval("history.back()");
			await tab.wait("document.querySelector('.leaving')?.textContent === 'Leave for /a?'");
			await tab.wait("location.pathname === '/editor'");
			await sleep(100);
			assert.deepEqual(await leaves(tab), ["leave editor /a from /editor -1"], "asked with how far it went");
			assert.deepEqual(await tab.eval("[location.pathname, history.length - window.entries, history.state.rocx.index - window.index, document.querySelector('.draft').value]"), ["/editor", 0, 0, "Unsaved"], "the address back on the editor's entry, the page as it was");
			assert.deepEqual(site.documents().filter((each) => each.startsWith("navigate")), [], "no document fetched");
			// Discard: back again, the listener not asked.
			await tab.click(".discard");
			await tab.wait("location.pathname === '/a' && document.querySelector('.a h1')");
			assert.equal(await kept(tab), true);
			assert.equal(await tab.eval("history.state.rocx.index - window.index"), -1, "on the entry before");
			assert.deepEqual(await leaves(tab), ["leave editor /a from /editor -1", "navigate /a"]);
			// Forward, to the editor: A has no listener.
			await tab.eval("history.forward()");
			await tab.wait("location.pathname === '/editor' && document.querySelector('.editor h1')");
			assert.deepEqual((await leaves(tab)).slice(2), ["navigate /editor"]);
			// Forward stopped too: from the editor (left saved, to an item), back to it, unsaved.
			await tab.click(".to-item");
			await tab.wait("location.pathname === '/items/7' && document.querySelector('.item h1')");
			await tab.eval("history.back()");
			await tab.wait("location.pathname === '/editor' && document.querySelector('.editor h1')");
			await tab.type(".draft", "More");
			await tab.wait("document.querySelector('.state').textContent === 'unsaved'");
			await tab.eval("window.heard.length = 0");
			await tab.eval("history.forward()");
			await tab.wait("document.querySelector('.leaving')?.textContent === 'Leave for /items/7?'");
			await tab.click(".stay");
			await tab.wait("!document.querySelector('.leaving')");
			await sleep(100);
			assert.deepEqual([await tab.eval("location.pathname"), await tab.eval("document.querySelector('.draft').value"), await leaves(tab)], ["/editor", "More", ["leave editor /items/7 from /editor 1"]], "stayed: the dialog closed, the address back where it was");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("use_before_leave!: a listener goes with its owner (a component shown, then not; the page navigated from)", async () => {
		const site = await navSite();
		try {
			const tab = await open(site, "/editor");
			await tab.click(".strict");
			await tab.wait("document.querySelector('.strict-on')");
			await tab.click(".to-a");
			await tab.wait("window.heard.length === 2");
			await sleep(100);
			assert.deepEqual(await leaves(tab), ["leave editor /a from /editor", "leave strict /a from /editor"], "the draft saved: only the strict guard stops it");
			assert.equal(await tab.eval("location.pathname"), "/editor");
			// The strict guard gone: its listener with it.
			await tab.click(".strict");
			await tab.wait("!document.querySelector('.strict-on')");
			await tab.click(".to-a");
			await tab.wait("location.pathname === '/a' && document.querySelector('.a h1')");
			// (The listener's Browser.call! runs after the flush, so after the navigation's start.)
			assert.deepEqual((await leaves(tab)).slice(2).sort(), ["leave editor /a from /editor", "navigate /a"], "the editor's asked, the strict guard's not");
			// The editor's page gone: its listener with it.
			await tab.click(".to-item");
			await tab.wait("location.pathname === '/items/7' && document.querySelector('.item h1')");
			assert.deepEqual((await leaves(tab)).slice(4), ["navigate /items/7"]);
			assert.equal(await tab.eval("window.ready.runtime.leaveListeners.size"), 0, "none left");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("use_before_leave!: the browser's beforeunload prompt is listened for only while a listener would stop a load (asked ahead, its writes dropped, again as what it read changes); a reload then asks the visitor", async () => {
		const site = await navSite();
		try {
			const tab = await browser.page();
			await tab.beforeEachDocument(UNLOAD_GUARDS);
			await tab.beforeEachDocument(HEARD);
			await tab.goto(`${site.url}/editor`);
			await tab.wait("window.ready", 5000);
			await tab.eval("window.mark = 'kept'");
			/** Whether a beforeunload event now is stopped (the browser would ask). */
			const stops = () => tab.eval("!window.dispatchEvent(new Event('beforeunload', { cancelable: true }))");
			await sleep(50);
			assert.deepEqual([await tab.eval("window.unloadGuards"), await stops()], [0, false], "saved: no listener");
			await tab.click(".draft");
			await tab.type(".draft", "Hello");
			await tab.wait("window.unloadGuards === 1");
			assert.equal(await stops(), true, "unsaved: the prompt armed");
			assert.deepEqual(await leaves(tab), [], "asked ahead with its writes dropped: nothing told, no dialog");
			assert.equal(await tab.eval("document.querySelector('.leaving')"), null);
			// A reload: the browser asks (its own dialog), and staying keeps the page.
			const asked = tab.nextDialog(5000);
			tab.reload().catch(() => {});
			const dialog = await asked;
			assert.equal(dialog.type, "beforeunload");
			await tab.answerDialog({ accept: false });
			await sleep(100);
			assert.deepEqual([await kept(tab), await tab.eval("document.querySelector('.draft').value")], [true, "Hello"], "stayed");
			// Saved: no listener again; typing arms it again.
			await tab.click(".save");
			await tab.wait("window.unloadGuards === 0");
			assert.equal(await stops(), false);
			await tab.type(".draft", "!");
			await tab.wait("window.unloadGuards === 1");
			// Left in place (discarded): the listener goes, and the prompt with it.
			await tab.click(".to-a");
			await tab.wait("document.querySelector('.leaving')");
			await tab.click(".discard");
			await tab.wait("location.pathname === '/a' && document.querySelector('.a h1')");
			await tab.wait("window.unloadGuards === 0");
			assert.equal(await stops(), false);
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	// ---- <Lazy> parts (D-254) ----

	/** The chunks of the parts page's sheet that neither the page nor its tally loads: what showing it
	 * asks for, where the wasm is split. */
	const sheetChunks = () => {
		const line = MANIFEST[numberOf("PageParts")];
		return partChunks(line, SHEET).filter((chunk) => !ownChunks(line).includes(chunk) && !partChunks(line, TALLY).includes(chunk));
	};
	const askedFor = (site, chunk) => site.asked.filter(({ url }) => url.endsWith(`/rocx/${chunk}.wasm`)).length;

	test("<Lazy> (D-254): a part the server rendered is in the page as it arrives, hydrates with it and works; one shown on a click shows the nearest <Loading>'s fallback until its code is in (where the wasm is split: the chunks only it loads, asked for then, once), then shows and works", async () => {
		const site = await navSite();
		try {
			const own = root.split ? sheetChunks() : [];
			if (root.split) assert.ok(own.length > 0, "the sheet has a chunk of its own");
			let release;
			const held = new Promise((resolve) => (release = resolve));
			for (const chunk of own) site.files[`/rocx/${chunk}.wasm`] = () => held.then(() => null);
			const tab = await open(site, "/parts");
			if (root.split) {
				const line = MANIFEST[numberOf("PageParts")];
				const tag = await tab.eval("(() => { const tag = document.querySelector('script[data-rocx][data-chunks]'); return { chunks: tag.dataset.chunks, parts: tag.dataset.parts }; })()");
				assert.deepEqual(tag, { chunks: [...new Set([...ownChunks(line), ...partChunks(line, TALLY)])].join(" "), parts: line.split("|")[1].trim() }, "the document names the page's chunks and the tally's, and the parts it may show");
				for (const chunk of partChunks(line, TALLY)) assert.equal(askedFor(site, chunk), 1, `${chunk}: the tally's, asked for with the page's`);
				for (const chunk of own) assert.equal(askedFor(site, chunk), 0, `${chunk}: the sheet's, not asked for yet`);
			}
			// The tally, as the server rendered it, hydrated: it counts.
			assert.equal(await tab.eval("document.querySelector('button.tally').textContent"), "Tallied 0");
			await tab.click("button.tally");
			await tab.wait("document.querySelector('button.tally').textContent === 'Tallied 1'");
			await tab.click("button.show");
			if (root.split) {
				await tab.wait("document.querySelector('p.loading')");
				assert.equal(await tab.eval("document.querySelector('table') === null"), true, "the sheet waits for its code");
				for (const chunk of own) assert.equal(askedFor(site, chunk), 1, `${chunk}: asked for as the sheet shows`);
				release();
			}
			await tab.wait("document.querySelector('caption.marked') && !document.querySelector('p.loading')");
			await tab.click("button.mark-3");
			await tab.wait("document.querySelector('caption.marked').textContent === 'Marked 3' && document.querySelector('tr.marked button').textContent === '3'");
			for (const chunk of own) assert.equal(askedFor(site, chunk), 1, `${chunk}: asked for once`);
			assert.equal(await tab.eval("document.querySelector('button.tally').textContent"), "Tallied 1", "the tally kept its count");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("<Lazy> (D-254), split: a part whose code can't be had (each chunk tried twice) fails into the nearest <Errored>, which says why; its retry asks for the code again, and the part shows and works", { skip: !root.split }, async () => {
		const site = await navSite();
		try {
			const own = sheetChunks();
			let refusing = true;
			for (const chunk of own) site.files[`/rocx/${chunk}.wasm`] = () => (refusing ? { status: 503, body: "not now" } : null);
			const tab = await open(site, "/parts");
			await tab.click("button.show");
			await tab.wait("document.querySelector('p.failed')", 8000);
			assert.match(await tab.eval("document.querySelector('p.failed').textContent"), new RegExp(`the code of the <Lazy> part ${SHEET} couldn't be loaded`));
			assert.equal(askedFor(site, own[0]), 2, "tried, and tried again");
			refusing = false;
			await tab.click("button.again");
			await tab.wait("document.querySelector('caption.marked') && !document.querySelector('p.failed')");
			await tab.click("button.mark-2");
			await tab.wait("document.querySelector('caption.marked').textContent === 'Marked 2'");
			assert.equal(askedFor(site, own[0]), 3, "asked for again by the retry");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("<Lazy> (D-254), split: a navigation in place reads the parts the next page may show from its document: the chunks of the part it rendered are in before it is, and a part shown later asks for its own", { skip: !root.split }, async () => {
		const site = await navSite();
		try {
			const line = MANIFEST[numberOf("PageParts")];
			const tab = await open(site, "/");
			// A link to the parts page (the layout has none), which the runtime follows in place as any.
			await tab.eval(`document.querySelector("nav").insertAdjacentHTML("beforeend", '<a class="to-parts" href="/parts">Parts</a>')`);
			await tab.click(".to-parts");
			await tab.wait("location.pathname === '/parts' && document.querySelector('button.tally')");
			assert.equal(await kept(tab), true, "in place");
			for (const chunk of partChunks(line, TALLY)) assert.equal(askedFor(site, chunk), 1, `${chunk}: the tally's, asked for once`);
			await tab.click("button.tally");
			await tab.wait("document.querySelector('button.tally').textContent === 'Tallied 1'");
			assert.equal(sheetChunks().some((chunk) => askedFor(site, chunk) > 0), false, "the sheet's code isn't asked for until it shows");
			await tab.click("button.show");
			await tab.wait("document.querySelector('caption.marked')");
			for (const chunk of sheetChunks()) assert.equal(askedFor(site, chunk), 1, `${chunk}: asked for as the sheet shows`);
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("<Lazy> (D-254): a part of main's code (the root layout's glossary) on a document that names no page, a 404 loaded first: opened on a click, its code asked for then; open as the page renders, its code loaded with the document's before the page hydrates; either works", async () => {
		const site = await navSite();
		try {
			const glossary = root.split ? partChunks(PAGELESS, GLOSSARY) : [];
			if (root.split) assert.ok(glossary.length > 0, "the glossary has a chunk of its own");
			const bootstrap = (tab) => tab.eval(`(() => { const tag = document.querySelector("script[data-rocx][src*='rocx/start.js']"); return { chunks: tag.dataset.chunks ?? null, parts: tag.dataset.parts ?? null }; })()`);
			const tab = await open(site, "/nowhere");
			assert.equal(await tab.eval("document.querySelector('.error h1').textContent"), "404");
			if (root.split) {
				assert.deepEqual(await bootstrap(tab), { chunks: "", parts: PAGELESS.slice(2) }, "no chunks of its own, and every part of the build");
				for (const chunk of glossary) assert.equal(askedFor(site, chunk), 0, `${chunk}: not asked for until the glossary shows`);
			}
			await tab.click("button.glossary");
			await tab.wait("document.querySelector('p.glossary-picked') || document.querySelector('p.glossary-failed')");
			assert.equal(await tab.eval("document.querySelector('p.glossary-failed')?.textContent ?? null"), null);
			for (const chunk of glossary) assert.equal(askedFor(site, chunk), 1, `${chunk}: asked for as the glossary shows`);
			await tab.click("button.glossary-next");
			await tab.wait("document.querySelector('p.glossary-picked').textContent === 'Picked 1'");
			assert.deepEqual(tab.errors, []);
			await tab.close();
			// Open as the 404 renders: the server rendered the glossary, so its chunks are the document's.
			site.asked.length = 0;
			const first = await open(site, "/nowhere?glossary");
			assert.equal(await first.eval("document.querySelector('.error h1').textContent"), "404");
			if (root.split) {
				assert.deepEqual(await bootstrap(first), { chunks: glossary.join(" "), parts: PAGELESS.slice(2) }, "the glossary's chunks, with the document's");
				for (const chunk of glossary) assert.equal(askedFor(site, chunk), 1, `${chunk}: asked for with main`);
			}
			assert.equal(await first.eval("document.querySelector('p.glossary-picked').textContent"), "Picked 0");
			await first.click("button.glossary-next");
			await first.wait("document.querySelector('p.glossary-picked').textContent === 'Picked 1'");
			assert.equal(await first.eval("document.querySelector('p.glossary-loading')"), null, "no fallback: it hydrated as it was");
			assert.deepEqual(first.errors, []);
			await first.close();
		} finally {
			await site.close();
		}
	});

	test("<Lazy> (D-254), split: a part no document named (a server's mistake) fails into the nearest <Errored>, which says so, rather than call into code that isn't there", { skip: !root.split }, async () => {
		const site = await navSite();
		try {
			// The 404's document with its parts left out, as a server that didn't know them would write it.
			site.rules["/nowhere"] = (request) => {
				const lost = site.render("/nowhere", request);
				return { status: lost.status, headers: { "content-type": "text/html; charset=utf-8" }, body: lost.html.replace(/ data-parts="[^"]*"/, "") };
			};
			const tab = await open(site, "/nowhere");
			await tab.click("button.glossary");
			await tab.wait("document.querySelector('p.glossary-failed')", 5000);
			assert.match(await tab.eval("document.querySelector('p.glossary-failed').textContent"), new RegExp(`the code of the <Lazy> part ${GLOSSARY} couldn't be loaded: no document of this build named it`));
			assert.deepEqual(tab.errors, [], "no trap");
			await tab.close();
		} finally {
			await site.close();
		}
	});

	// ---- A wasm split by page (D-226): what only the split root does ----

	/** A page whose own chunk the home page doesn't load: its link in the layout, its path, and the
	 * chunk. (A page all of whose code is the home page's too has none: it tests nothing here.) */
	const apart = () => {
		const home = new Set(ownChunks(MANIFEST[numberOf("PageRoot")]));
		for (const [tag, link, path, shown] of [["PageA", ".to-a", "/a", ".a h1"], ["PageGuarded", ".to-guarded", "/guarded", ".guarded h1"], ["PageEditor", ".to-editor", "/editor", ".editor"], ["PageItemsId", ".to-item", "/items/7", ".item h1"]]) {
			const own = ownChunks(MANIFEST[numberOf(tag)]).filter((name) => !home.has(name));
			if (own.length) return { link, path, shown, chunk: own[0], all: MANIFEST[numberOf(tag)] };
		}
		throw new Error(`no page linked from the layout has a chunk of its own: ${MANIFEST.join(" | ")}`);
	};
	const chunkRequests = (site, chunk) => site.asked.filter(({ url }) => url.endsWith(`/rocx/${chunk}.wasm`)).length;

	test("out of the error page (D-253): loaded at a path no page has, its document names no page, and where the wasm is split says so, with no chunks; a link to a page then renders it in place, its chunks in first; back to the error page and forward again in place; and the same out of a page that failed as it rendered (<Errored>), under a layout of its own", async () => {
		const site = await navSite();
		try {
			const bootstrap = (tab, what) => tab.eval(`document.querySelector("script[data-rocx][src*='rocx/start.js']").dataset.${what} ?? null`);
			// A page linked from the root layout that has a chunk of its own, where the wasm is split: the
			// error page, which is main's, loaded none of it.
			const page = root.split ? apart() : { link: ".to-a", path: "/a", shown: ".a h1" };
			const tab = await open(site, "/nowhere");
			assert.equal(await tab.eval("document.querySelector('.error h1').textContent"), "404");
			assert.equal(await bootstrap(tab, "page"), null, "a path no page has: its document names no page");
			assert.equal(await bootstrap(tab, "chunks"), root.split ? "" : null, root.split ? "the wasm is split: main alone" : "one file");
			site.asked.length = 0;
			await tab.click(page.link);
			await tab.wait(`location.pathname === ${JSON.stringify(page.path)} && document.querySelector(${JSON.stringify(page.shown)}) && !document.querySelector('.error')`, 5000);
			assert.equal(await kept(tab), true, "in place");
			assert.deepEqual(site.documents().filter((each) => !each.startsWith("preload")), [`navigate ${page.path}`]);
			if (root.split) assert.equal(chunkRequests(site, page.chunk), 1, "its chunk, asked for once");
			// Back to the error page and forward again: in place where the root has no table (a path no
			// page has is the browser's to load by the table).
			if (root.paged) {
				await tab.eval("history.back()");
				await tab.wait("location.pathname === '/nowhere' && document.querySelector('.error h1')?.textContent === '404'");
				await tab.eval("history.forward()");
				await tab.wait(`location.pathname === ${JSON.stringify(page.path)} && document.querySelector(${JSON.stringify(page.shown)}) && !document.querySelector('.error')`);
				assert.equal(await kept(tab), true, "back and forward, in place");
			}
			assert.deepEqual(tab.errors, []);
			await tab.close();
			// A page under a layout of its own whose read is refused as it renders: the error page in its
			// place, from that page's document, which names the page and its chunks.
			const failed = await open(site, "/shop/broken");
			assert.equal(await failed.eval("document.querySelector('.error h1').textContent"), "500");
			assert.equal(await failed.eval("document.querySelector('.error .problem').textContent"), "GET /api/say/broken: 503: the shop is shut");
			assert.equal(await failed.eval("document.querySelector('.shop')"), null, "the error page in the layout's place");
			assert.equal(await bootstrap(failed, "page"), String(numberOf("PageShopCat")));
			assert.equal(await bootstrap(failed, "chunks"), root.split ? ownChunks(MANIFEST[numberOf("PageShopCat")]).join(" ") : null);
			await failed.click(page.link);
			await failed.wait(`location.pathname === ${JSON.stringify(page.path)} && document.querySelector(${JSON.stringify(page.shown)}) && !document.querySelector('.error')`, 5000);
			assert.equal(await kept(failed), true, "in place");
			assert.deepEqual(failed.errors, []);
			await failed.close();
		} finally {
			await site.close();
		}
	});

	test("split: a document that names chunks, where the page loaded first named none (its bootstrap without data-chunks, as a server before D-253 wrote a 404's), has the browser load it, said once on the console and not tried again: no call into what isn't there", { skip: !root.split }, async () => {
		const site = await navSite();
		try {
			const page = apart();
			// The 404's document as it was written before D-253: no data-chunks, so no loader.
			site.rules["/nowhere"] = (request) => {
				const lost = site.render("/nowhere", request);
				return { status: lost.status, headers: { "content-type": "text/html; charset=utf-8" }, body: lost.html.replace(' data-chunks=""', "") };
			};
			const tab = await open(site, "/nowhere");
			assert.equal(await tab.eval("document.querySelector('script[data-rocx][data-chunks]')"), null, "no data-chunks");
			site.asked.length = 0;
			await tab.click(page.link);
			await tab.wait(`location.pathname === ${JSON.stringify(page.path)} && window.mark === undefined && window.ready && document.querySelector(${JSON.stringify(page.shown)})`, 8000 * SCALE);
			assert.deepEqual(site.documents().filter((each) => !each.startsWith("preload")), [`navigate ${page.path}`, `load ${page.path}`], "asked for once in place, then loaded");
			const said = tab.console.filter((entry) => entry.type === "error" && /names chunks of the app's wasm .* but the page loaded first named none .*: the browser loads the page instead/.test(entry.text));
			assert.equal(said.length, 1, `said once: ${JSON.stringify(tab.console.slice(-4))}`);
			assert.deepEqual(tab.errors, [], "no trap");
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("split: a page hydrates from main and the chunks its document names, asked for together; a navigation's chunks are in before its page is, a prefetch's ahead, each asked for once", { skip: !root.split }, async () => {
		const site = await navSite();
		try {
			const page = apart();
			const tab = await open(site, "/");
			const home = ownChunks(MANIFEST[numberOf("PageRoot")]);
			assert.equal(await tab.eval("document.querySelector('script[data-rocx][data-chunks]').dataset.chunks"), home.join(" "), "the document names its page's chunks");
			for (const name of home) assert.equal(chunkRequests(site, name), 1, `${name}: asked for once, with main`);
			assert.equal(chunkRequests(site, page.chunk), 0, "another page's chunk isn't asked for");
			// A link the pointer rests on: its document fetched ahead, and its chunks with it.
			const { x, y } = await tab.eval(`(() => { const r = document.querySelector(${JSON.stringify(page.link)}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
			await tab.moveTo(x, y);
			await until(() => chunkRequests(site, page.chunk) === 1, 3000, "the page's chunk fetched ahead");
			await tab.click(page.link);
			await tab.wait(`location.pathname === ${JSON.stringify(page.path)} && document.querySelector(${JSON.stringify(page.shown)})`);
			assert.equal(await kept(tab), true, "in place");
			assert.equal(chunkRequests(site, page.chunk), 1, "asked for once: the click found it there");
			assert.deepEqual(tab.errors, []);
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("a page left while its wasm is on the way says nothing: the fetch the browser aborts is no failure", async () => {
		const site = await navSite();
		try {
			// As a browser does when the page is left mid-load (Gecko: an AbortError): the wasm's
			// fetch is aborted, here by the page's own stand-in, so the page stays to be asked.
			const leaving = `${HEARD}
				document.addEventListener("rocx:error", (event) => { window.failed = event.detail; });
				const fetched = window.fetch;
				window.fetch = (input, init) => (String(input?.url ?? input).includes("/rocx/app.wasm") ? ((window.aborted = true), Promise.reject(new DOMException("The operation was aborted.", "AbortError"))) : fetched(input, init));`;
			const tab = await browser.page();
			await tab.beforeEachDocument(leaving);
			await tab.goto(`${site.url}/`);
			await tab.wait("window.aborted", 8000);
			// Long enough for a failure to have been said, had it been one.
			await new Promise((resolve) => setTimeout(resolve, 600));
			assert.equal(await tab.eval("window.failed === undefined && window.ready === undefined"), true, "no failure said, and nothing started");
			assert.deepEqual(tab.errors, [], "nor an error of the page's");
			assert.equal(await tab.eval("document.querySelector('footer.at').textContent"), "/", "the page as the server rendered it");
			await tab.close();
		} finally {
			await site.close();
		}
	});

	test("split: a chunk that can't be fetched is tried again; at a navigation the browser then loads the page; at a first load the page stays as the server rendered it, and the failure is said (rocx:error)", { skip: !root.split }, async () => {
		const site = await navSite();
		try {
			const page = apart();
			// Refused while the engine asks (each try of the document tries the chunk, and once more),
			// and there once the browser loads the page.
			let refusing = true;
			site.files[`/rocx/${page.chunk}.wasm`] = () => (refusing ? { status: 503, body: "not now" } : null);
			site.rules[page.path] = (request) => {
				if (!request.headers["x-rocx-navigate"]) refusing = false;
				return null;
			};
			const tab = await open(site, "/");
			await tab.click(page.link);
			// The document came, its chunk didn't: the browser loads the page, which finds the chunk.
			await tab.wait(`location.pathname === ${JSON.stringify(page.path)} && window.mark === undefined && window.ready && document.querySelector(${JSON.stringify(page.shown)})`, 15000 * SCALE);
			assert.ok(chunkRequests(site, page.chunk) >= 3, `tried, tried again, then asked for by the load: ${chunkRequests(site, page.chunk)}`);
			assert.deepEqual(site.documents().filter((each) => each.startsWith("load")).slice(-1), [`load ${page.path}`], "the browser loaded the page");
			await tab.close();
			delete site.rules[page.path];
			// A first load whose chunk can't be had at all: nothing hydrates, the server's page stays,
			// and the failure is said.
			site.files[`/rocx/${page.chunk}.wasm`] = () => ({ status: 503, body: "not at all" });
			const first = await browser.page();
			await first.beforeEachDocument(`${HEARD}\ndocument.addEventListener("rocx:error", (event) => { window.failed = event.detail; });`);
			await first.goto(`${site.url}${page.path}`);
			await first.wait("window.failed", 8000);
			assert.equal(await first.eval("window.failed.kind"), "error");
			assert.match(await first.eval("window.failed.message"), /the app's wasm couldn't be loaded/);
			assert.equal(await first.eval("window.ready === undefined && document.querySelector('footer.at').textContent"), page.path, "the page as the server rendered it, not hydrated");
			await first.close();
		} finally {
			await site.close();
		}
	});

	test("split: a call into a function whose place in the table is empty (its chunk not in) traps: said as a crash is (rocx:error), a strict page throwing, and nothing waits for a chunk or asks for one", { skip: !root.split }, async () => {
		const site = await navSite();
		try {
			const page = apart();
			// The places in main's table a page's chunks fill, found by going there and back from the
			// error page, which is main's: from the home page, which may load a chunk the page's code is
			// in, that code's places would be filled already, and left so. Then emptied, as they are
			// before the chunks are in. (A document that named too few chunks would leave them so, and
			// the chunks' data unwritten too, which reads as zeros: that no page runs before its chunks
			// are in is what the loader and the split's proof are for.)
			const emptied = async (tab) => {
				await tab.eval(`(() => { const table = window.ready.runtime.ex.__indirect_function_table; window.filled = Array.from({ length: table.length }, (_, slot) => table.get(slot) !== null); })()`);
				await tab.click(page.link);
				await tab.wait(`location.pathname === ${JSON.stringify(page.path)} && document.querySelector(${JSON.stringify(page.shown)})`);
				await tab.eval("history.back()");
				await tab.wait("location.pathname === '/nowhere' && document.querySelector('.error h1')");
				return tab.eval(`(() => { const table = window.ready.runtime.ex.__indirect_function_table; let count = 0; for (let slot = 0; slot < table.length; slot++) if (table.get(slot) !== null && !window.filled[slot]) { table.set(slot, null); count++; } return count; })()`);
			};
			const loose = await browser.page();
			await loose.beforeEachDocument(`${HEARD.replace("window.rocxStrict = true;", "")}\ndocument.addEventListener("rocx:error", (event) => { (window.faults ??= []).push(event.detail); });`);
			await loose.goto(`${site.url}/nowhere`);
			await loose.wait("window.ready", 5000);
			assert.ok((await emptied(loose)) > 0, "the page's chunks filled places in the table");
			const asked = chunkRequests(site, page.chunk);
			await loose.click(page.link);
			await loose.wait("(window.faults ?? []).some((fault) => fault.kind === 'crash')", 8000);
			assert.ok(loose.console.some((entry) => entry.type === "error" && /the app's wasm trapped .*a call into a part of it that isn't loaded ends so/.test(entry.text)), `said on the console: ${JSON.stringify(loose.console.slice(-4))}`);
			await sleep(300);
			assert.equal(chunkRequests(site, page.chunk), asked, "no chunk is asked for: nothing waits for one");
			await loose.close();
			// A strict page (the tests'): the call throws.
			const strict = await open(site, "/nowhere");
			await emptied(strict);
			await strict.click(page.link);
			await until(async () => strict.errors.some((error) => /the app's wasm trapped .*a call into a part of it that isn't loaded ends so/.test(error)), 8000, "the strict page's error");
			await strict.close();
		} finally {
			await site.close();
		}
	});
});
