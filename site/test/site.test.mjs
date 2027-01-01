// The docs site, built and served by its server (site/main.roc, native), in a real browser, in each
// engine (Chromium, and Gecko: Zen or Firefox), one after the other: every page comes rendered by
// the server as the browser's build renders it (byte for byte, outside its <NoHydration>s),
// hydrates strictly without being rendered again or asking for anything, and each demo works when
// used the way a reader would; the static build (site/dist) is every page as the server answers
// it, and works as files alone, under /rocx/ as GitHub Pages serves it, with no server to ask. The
// site is built once; what only asks the server over HTTP or renders in Node runs once, and each
// engine's browser tests have a server of their own. Needs the toolchain (`just setup`: Roc, Zig,
// Rust) and the browsers (see web/test/browser.mjs).
import { describe, test, before, after } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { cpus, loadavg, tmpdir } from "node:os";
import { basename, join } from "node:path";
import { spawnSync } from "node:child_process";
import { appWasm, build, clientStatic, engineWasm, nativePage, out, pageFile, prerender, roc, root, ROUTES, STATIC_GETS, startServer, underBase } from "../build.mjs";
import { browserProgram, buildPagedWasm, buildWasm, hasRust, webEngine } from "../../test/repo.mjs";
import { platformReference, referenceBlocks as blocks, undocumented } from "../../rocx-cli/rocx.mjs";
import { exampleNames, factsFile as exampleFacts } from "../example-apps.mjs";
// D-158: the engine's page side: renderToString renders in the
// engine's server mode in a build on the tests' platform (`renderWasm`).
import { Engine } from "../../web/engine.js";
import { eachEngine, launchEngine } from "../../web/test/browser.mjs";
import { serve } from "../../web/test/serve.mjs";

let hasRoc = true;
try {
	roc();
} catch {
	hasRoc = false;
}
const skip = (!hasRoc && "no roc (run `just setup`, or set ROC)") || (!hasRust() && "no Rust (run `just setup`)");

let dir;
/** The site's server, for the tests that ask it over HTTP; each engine's browser tests start one of their own. */
let site;
/** This build's wasm, as it was built: the dev build's tests write their own over it. */
let wasm;

before(async () => {
	if (skip) return;
	dir = mkdtempSync(join(tmpdir(), "rocx-site-"));
	await build({ log: () => {} });
	wasm = readFileSync(appWasm);
	[sheet] = readdirSync(join(clientStatic, "rocx")).filter((name) => /^styles-[0-9a-f]{16}\.css$/.test(name));
	hashed = readdirSync(clientStatic).filter((name) => /^(site|favicon)-[0-9a-f]{16}\.(css|js|svg)$/.test(name));
	assert.equal(hashed.length, 3, `the layout's stylesheet, script and icon: ${hashed}`);
	await prerender(dir);
	site = await startServer();
});

after(async () => {
	await site?.stop();
	if (dir) rmSync(dir, { recursive: true, force: true });
});

/** The app's stylesheet, as this build wrote it beside start.js: its file's name (`styles-<hash>.css`,
 * named by its content), which every page links. */
let sheet;

/** The files of the site's static/ its layout names, by their content's hashes (D-281): `site-<hash>.css`,
 * `site-<hash>.js`, `favicon-<hash>.svg`. */
let hashed;

/** Until the page is awake: hydrated, and site.js has its demos' inspectors watching. */
const AWAKE = "document.documentElement.hasAttribute('data-hydrated')";

/** What a page loads besides itself: its stylesheets (the site's, and the app's: every <style>),
 * its icon and site.js, the audio plugin's script (the player, D-051), and start.js, the runtime
 * and the wasm (under `base`); anything else would be the page asking the server. */
// D-158: start.js holds the engine's page side; no runtime.js.
const loads = (base = "/") => [...hashed, `rocx/${sheet}`, "rocx/plugins/audio/audio.js", "rocx/start.js", "rocx/app.wasm", `rocx/${basename(engineWasm())}`].map((file) => `${base}${file}`);

/** The chunks of the site's wasm a page's document names (its bootstrap's `data-chunks`, D-226: the
 * wasm is split by page), as the files it loads beside main, under `base`. */
const chunksNamed = async (page, base = "/") => (await page.eval("document.querySelector('script[data-rocx][data-chunks]')?.dataset.chunks ?? ''")).split(" ").filter(Boolean).map((name) => `${base}rocx/${name}.wasm`);

/** Whether a path is a chunk of the site's wasm (under `base`): a page loads its own, and the next
 * page's as it navigates there in place. */
const isChunk = (path, base = "/") => new RegExp(`^${base}rocx/chunk-[0-9a-f]{16}\\.wasm$`).test(path);

/** The app's stylesheet in a page's head (under `base`): a file the browser keeps, not inline (D-040). */
const sheetLink = (base = "/") => `<link rel="stylesheet" href="${base}rocx/${sheet}">`;

/** The plugins' scripts every page the site's server renders loads (`renderToString({ scripts })`). */
const SCRIPTS = ["/rocx/plugins/audio/audio.js"];

/** What the page's player was asked to play (the audio plugin's script makes an `Audio` and plays
 * it), noted instead of played: each file's path, volume and rate. */
const LISTEN = `window.played = []; HTMLMediaElement.prototype.play = function () { window.played.push([new URL(this.src).pathname, this.volume, this.playbackRate]); return Promise.resolve(); }`;
const asked = (page) => page.eval("performance.getEntriesByType('resource').map((entry) => new URL(entry.name).pathname)");

const text = (page, selector) => page.eval(`document.querySelector(${JSON.stringify(selector)}).textContent.trim()`);

/** The compiler the playground loads (rocx site prepare copies the pin's): a pin with none has no playground to test. */
const playgroundCompiler = join(root, "site", "static", "playground-files", "compiler.wasm");
/** Why the playground can't be tested, read once the suite has built the site (its prepare step copies the compiler). */
const noPlaygroundCompiler = () => !existsSync(playgroundCompiler) && "no compiler built as wasm for this pin (site/static/playground-files/compiler.wasm)";

/** The playground at `url` (its page, opened): App.rocx built in the browser and run in its frame;
 * clicked; edited and built again; refused by the transpiler at its line; refused by the compiler. */
async function usePlayground(page) {
	const shadow = "document.querySelector('roc-playground').shadowRoot";
	const inApp = (expression) => `${shadow}.querySelector('iframe')?.contentDocument?.${expression}`;
	await page.wait(`${shadow}?.querySelector('.status')?.textContent.startsWith('Built in')`, 120_000);
	// The download was counted to its end (the bar's last word), and the bar is gone.
	const downloaded = await page.eval("document.querySelector('roc-playground').downloaded");
	assert.ok(downloaded && downloaded.total > 20e6 && downloaded.loaded === downloaded.total, `the compiler's download counted to its end: ${JSON.stringify(downloaded)}`);
	assert.equal(await page.eval(`${shadow}.querySelector('.loading').hidden`), true, "and its bar hidden once it's in");
	await page.wait(`${inApp("querySelector('button')")}`, 10_000);
	await page.eval(`${inApp("querySelector('button').click()")}`);
	await page.wait(`${inApp("querySelector('button')?.textContent.includes('Clicked 1 times')")}`, 5000);
	const source = await page.eval("document.getElementById('playground-source').value");
	const type = (value) => page.eval(`(() => { const field = document.getElementById('playground-source'); field.value = ${JSON.stringify(value)}; field.dispatchEvent(new Event('input', { bubbles: true })); return true; })()`);
	await type(source.replace("Hello, Roc Solid", "Edited in the playground"));
	await page.wait(`${inApp("querySelector('h1')?.textContent")} === 'Edited in the playground'`, 60_000);
	await type(source.replace("</main>", ""));
	await page.wait("document.querySelector('.playground .problem')?.textContent.startsWith('App.rocx:')", 5000);
	await type(source.replace("count!() + 1", 'count!() + "one"'));
	await page.wait(`${shadow}.querySelector('pre').textContent.includes('type mismatch')`, 60_000);
	assert.deepEqual(page.errors, []);
}

/** Where the tree the site was built from is, as git says it, read here apart from rocx (D-187): the
 * release it is or comes after (`git describe` of the nearest release tag), how many commits after
 * it, and the decisions made since (DECISIONS.md's headings at HEAD that the release's hasn't);
 * `release` null when git can't say (no history, no tags). */
function treePlace() {
	const git = (...args) => spawnSync("git", args, { cwd: root, encoding: "utf8", maxBuffer: 1 << 26 });
	const described = git("describe", "--tags", "--long", "--match", "v[0-9]*", "HEAD");
	const found = described.status === 0 && /^v(.+)-(\d+)-g[0-9a-f]+$/.exec(described.stdout.trim());
	if (!found) return { release: null, after: 0, decisions: 0 };
	const headings = (ref) => new Set(git("show", `${ref}:DECISIONS.md`).stdout.match(/^## D-\d+ /gm));
	const before = headings(`v${found[1]}`);
	return { release: found[1], after: Number(found[2]), decisions: [...headings("HEAD")].filter((heading) => !before.has(heading)).length };
}

/** What the bar says of `place` (rocx-cli/Notes.roc's stamp). */
function stampOf({ release, after }) {
	if (release === null) return "version unknown";
	if (after === 0) return `rocx ${release}`;
	return `master, ${after} ${after === 1 ? "change" : "changes"} after ${release}`;
}

/** The stamp's link in a page's HTML, under `base`: its text, or null when there is none. */
const stampIn = (html, base = "/") => new RegExp(`<a class="version[ "][^>]*href="${base}changes"[^>]*>(?:<!--[^>]*-->)*([^<]*)<`).exec(html)?.[1] ?? null;

/**
 * In every document a tab loads, before the page's own scripts: strict, the runtime noted as it
 * wakes, and a snapshot of the page as each navigation in place (D-040) leaves it, taken as
 * `rocx:navigated` is dispatched (before site.js hears it): `<html>`, without the host's elements
 * (`[data-rocx]`: the bootstrap, the plugins' scripts, the runtime's title and announcer), the
 * answers and the flash a document carries, the comments of a text hole's server markup (`<!--x-->`,
 * which the browser doesn't make), the engine's own empty comments (`<!---->`: the range of a part
 * whose case reads nothing that changes, D-052 and D-070, which the server writes without one) and
 * site.js's `data-hydrated`; and its title. `snapshotOf` takes the same of a document the server
 * sent, parsed.
 */
const NAVIGATED = `
	window.rocxStrict = true;
	document.addEventListener("rocx:ready", (event) => { window.runtime = event.detail.runtime; });
	window.snapshotOf = (doc) => {
		const copy = doc.documentElement.cloneNode(true);
		for (const gone of copy.querySelectorAll("[data-rocx], script.rocx-answers, script.rocx-flash")) gone.remove();
		copy.removeAttribute("data-hydrated");
		const walker = doc.createTreeWalker(copy, NodeFilter.SHOW_COMMENT);
		const comments = [];
		for (let node = walker.nextNode(); node; node = walker.nextNode()) if (node.data === "x" || node.data === "/x" || node.data === "") comments.push(node);
		for (const node of comments) node.remove();
		copy.normalize();
		return { title: doc.title, html: copy.outerHTML };
	};
	document.addEventListener("rocx:navigated", () => { window.navigated = window.snapshotOf(document); });
`;

/**
 * How a suite's tests open tabs, in `browser()` (its browser, once its `before` has launched it),
 * on `server()`'s site unless they say another: `strictTab()`, a tab that hydrates strictly (a page
 * that isn't what the app renders throws, instead of being rendered again with a warning);
 * `open(path, url)`, a page, awake, strictly; and `navigatesLikeLoads(url, base)`, every page of the
 * site, reached by navigating in place (from the one before it, starting at the front page, at `url`
 * + `base`), is the page a load renders: the page as the navigation left it is the document it was
 * rendered from, byte for byte outside the host's elements, its title the document's; no load (the
 * window is the same), nothing asked again (strictly), nothing said. The layout is kept all along
 * (D-040's levels: it reads where it is where that is used), so what is compared is a kept layout,
 * patched, beside the page made anew.
 */
function tabs(browser, server) {
	async function strictTab() {
		const tab = await browser().page();
		// The runtime, as start.js hands it to the page: whether it wants frames (`frameWanted`).
		await tab.beforeEachDocument(`window.rocxStrict = true; document.addEventListener("rocx:ready", (event) => { window.runtime = event.detail.runtime; });`);
		return tab;
	}
	async function open(path, url = server().url) {
		const page = await strictTab();
		await page.goto(`${url}${path}`);
		await page.wait(AWAKE);
		return page;
	}
	async function navigatesLikeLoads(url, base = "") {
		const tab = await browser().page();
		await tab.beforeEachDocument(NAVIGATED);
		await tab.goto(`${url}${base}/`);
		await tab.wait(AWAKE);
		await tab.eval("window.mark = 'kept'; window.footer = document.querySelector('body > footer.footer')");
		for (const route of ROUTES) {
			const result = await tab.eval(`(async () => {
			window.navigated = null;
			await window.runtime.navigate(${JSON.stringify(route)});
			const { text } = await window.runtime.pages.get(location.href.split("#")[0]).promise;
			return { mark: window.mark, kept: window.footer === document.querySelector('body > footer.footer'), at: location.pathname, navigated: window.navigated, loaded: window.snapshotOf(new DOMParser().parseFromString(text, "text/html")) };
		})()`);
			assert.equal(result.mark, "kept", `${route}: in place, no load`);
			assert.equal(result.kept, true, `${route}: the layout kept (D-040's levels): its footer the same element`);
			assert.equal(result.at, `${base}${route}`, `${route}: its address`);
			assert.equal(result.navigated?.title, result.loaded.title, `${route}: its title`);
			assert.equal(result.navigated.html, result.loaded.html, `${route}: navigated to, the page a load renders`);
		}
		assert.deepEqual(tab.errors, []);
		assert.deepEqual(tab.console, []);
		await tab.close();
	}
	return { strictTab, open, navigatesLikeLoads };
}

/** The links written inside another link, which HTML doesn't allow: the browser closes the outer one
 * at the inner one, and what follows spills out of it (a card's text out of the card). */
function linksInLinks(html) {
	const found = [];
	let depth = 0;
	for (const tag of html.replace(/<!--[\s\S]*?-->/g, "").matchAll(/<(\/?)a\b([^>]*)>/gi)) {
		if (tag[1]) depth = Math.max(0, depth - 1);
		else {
			if (depth > 0) found.push(`<a${tag[2]}>`);
			depth++;
		}
	}
	return found;
}

// ---- In a browser, in each engine (Chromium, and Gecko), one after the other ----

eachEngine("the site in a browser", { skip, parallel: true }, (engine) => {
	/** This engine's browser, and a server of its own: the demos keep what they are given (the
	 * planner's week, the lobby, the presence room), so each engine starts from the site as it is
	 * published. */
	let browser;
	let site;
	const { strictTab, open, navigatesLikeLoads } = tabs(() => browser, () => site);
	before(async () => {
		browser = await launchEngine(engine);
		site = await startServer();
	});
	after(async () => {
		await browser?.close();
		await site?.stop();
	});

	test("every page renders, and hydrates strictly as the server left it, asking for nothing but app.wasm and what it loads", async () => {
		for (const route of ROUTES) {
			// As a browser asks (accepting HTML).
			const response = await fetch(`${site.url}${route}`, { headers: { accept: "text/html" } });
			assert.equal(response.status, 200, route);
			const html = await response.text();
			assert.match(html, /^<!doctype html> <html lang="en" data-rocx-transitions>/, route);
			const head = html.slice(0, html.indexOf("</head>"));
			assert.ok(head.includes(sheetLink()), `${route}: the app's stylesheet, linked in its head`);
			assert.doesNotMatch(html, /<style>\/\* /, `${route}: and not inline`);
			// A card that is a link (Feature, PageCards) can't hold one: the browser ends the card at it.
			assert.deepEqual(linksInLinks(html), [], `${route}: no link inside a link`);
			if (route === "/" || route === "/playground") {
				// Roc Solid's front page is in no part of the docs, and the playground is a part of one
				// page: neither has a sidebar.
				assert.doesNotMatch(html, /<nav class="sidebar[ "]/, `${route} has no sidebar`);
			} else {
				assert.match(html, new RegExp(`<a class="current[^"]*" href="${route}" aria-current="page">`), `${route} is the current page in the sidebar`);
				// Each part of the docs has its own sidebar: rocx's pages, the platform's, the ecosystem's or the examples', one part only.
				const sidebar = /<nav class="sidebar[ "][\s\S]*?<\/nav>/.exec(html)[0];
				const under = (home) => route === home || route.startsWith(`${home}/`);
				const inPlatform = under("/platform");
				const inEcosystem = under("/ecosystem");
				const inExamples = under("/examples");
				assert.equal(sidebar.includes('href="/platform/server"'), inPlatform, `${route}: the platform's pages in its sidebar only on the platform's`);
				assert.equal(sidebar.includes('href="/ecosystem/charts"'), inEcosystem, `${route}: the ecosystem's pages in its sidebar only on the ecosystem's`);
				assert.equal(sidebar.includes('href="/examples"'), inExamples, `${route}: the examples' page in its sidebar only on the examples'`);
				assert.equal(sidebar.includes('href="/syntax"'), !inPlatform && !inEcosystem && !inExamples, `${route}: rocx's pages in its sidebar only on rocx's`);
			}
			const page = await open(route);
			// Strictly: markup that wasn't what the app renders would have thrown.
			assert.deepEqual(page.console, [], `${route} logged nothing`);
			assert.deepEqual(page.errors, [], `${route} threw nothing`);
			const fetched = await asked(page);
			for (const file of ["app.wasm", basename(engineWasm())]) assert.equal(fetched.filter((path) => path === `/rocx/${file}`).length, 1, `${route}: every page fetches ${file}, once`);
			// The wasm is split by page (D-226): main, and the chunks the page's document names, each
			// once, three at most, and no other page's.
			const own = await chunksNamed(page);
			assert.ok(own.length <= 3, `${route}: main and at most three chunks: ${own}`);
			assert.deepEqual(fetched.filter((path) => isChunk(path)).sort(), [...own].sort(), `${route}: the chunks its document names, each once`);
			// The flock's birds are an image, and the example apps' pages have screenshots.
			// The playground loads its element, its frame and what its compiler builds with.
			assert.deepEqual(fetched.filter((path) => !loads().includes(path) && !own.includes(path) && path !== "/roc-bird.svg" && !path.startsWith("/shots/") && !path.startsWith("/playground-files/")), [], `${route}: and asks for nothing else`);
		}
		const missing = await fetch(`${site.url}/nowhere`, { headers: { accept: "text/html" } });
		assert.equal(missing.status, 404);
		const notFound = await missing.text();
		assert.equal((notFound.match(/<ul class="page-cards[ "]/g) ?? []).length, 1, "the 404 lists the pages");
		assert.match(notFound, /<ul class="page-cards[ "][\s\S]*href="\/syntax"[\s\S]*<\/ul>/, "rocx's, for a path outside the platform's docs");
		const platformMissing = await (await fetch(`${site.url}/platform/nowhere`, { headers: { accept: "text/html" } })).text();
		assert.match(platformMissing, /<ul class="page-cards[ "](?:(?!<\/ul>)[\s\S])*href="\/platform\/database"/, "the platform's, for a path in them");
		assert.doesNotMatch(platformMissing, /<ul class="page-cards[ "](?:(?!<\/ul>)[\s\S])*href="\/syntax"/);
		const ecosystemMissing = await (await fetch(`${site.url}/ecosystem/nowhere`, { headers: { accept: "text/html" } })).text();
		assert.match(ecosystemMissing, /<ul class="page-cards[ "](?:(?!<\/ul>)[\s\S])*href="\/ecosystem\/charts"/, "the ecosystem's, for a path in them");
		assert.doesNotMatch(notFound, /class="pager-(previous|next)"/, "and offers no next page, being none of them");
	});

	test("the counter counts, and resets", async () => {
		const page = await open("/");
		assert.equal(await text(page, ".counter output"), "3");
		await page.click('.counter [aria-label="One more"]');
		await page.click('.counter [aria-label="One more"]');
		assert.equal(await text(page, ".counter output"), "5");
		await page.click(".counter .reset");
		assert.equal(await text(page, ".counter output"), "0");
		assert.equal(await page.eval("document.querySelector('.counter .reset').disabled"), true);
		await page.click('.counter [aria-label="One less"]');
		// Its own class, then its <style>'s (scoped to it), then the one a signal turned on; and, for a
		// moment, the ring site.js puts on what was patched (the front page's counter has data-flash).
		assert.match(await page.eval("document.querySelector('.counter').className"), /^counter rx-[0-9a-z]{6} negative( signals-flash-patch)?$/);
		// The stepper above it: a click on the counter shows the last step, the runtime's log of the click.
		assert.equal(await text(page, ".journey .panel.current .file"), "What the runtime did");
		const logged = await text(page, '[data-inspect-signals="counter"] li');
		assert.match(logged, /^click “−”/);
		assert.match(logged, /patched text in <output>/);
		assert.equal(await page.eval("getComputedStyle(document.querySelector('.counter')).display"), "grid", "its <style> applies, from the page's head");
		assert.match(await text(page, '[data-stat="hydrated"]'), /^Awake \d+ ms/);
	});

	test("the to-do list adds, ticks, filters and removes, moving keyed rows", async () => {
		const page = await open("/components");
		const items = () => page.eval("[...document.querySelectorAll('.todos li')].map((li) => li.textContent.replace('×', '').trim())");
		assert.deepEqual(await items(), ["Write the docs", "Build islands", "Ship it"]);
		await page.type(".todos input[type=text]", "Try rocx");
		assert.equal(await page.eval("document.querySelector('.todos button[type=submit]').disabled"), false);
		await page.press("Enter");
		assert.deepEqual(await items(), ["Write the docs", "Build islands", "Ship it", "Try rocx"]);
		assert.equal(await page.eval("document.querySelector('.todos input[type=text]').value"), "", "the draft is cleared");
		await page.click(".todos li:first-child input[type=checkbox]");
		assert.equal(await text(page, ".todos .left"), "2 items left");
		// Removing the first row removes its element; the others keep theirs.
		await page.eval("window.ship = [...document.querySelectorAll('.todos li')][2]");
		await page.click(".todos li:first-child .remove");
		assert.deepEqual(await items(), ["Build islands", "Ship it", "Try rocx"]);
		assert.equal(await page.eval("window.ship === [...document.querySelectorAll('.todos li')][1]"), true, "Ship it's row moved, not rewritten");
		assert.equal(await text(page, '[data-inspect-signals="todos"] li'), "click “×”dropped a row", "the row goes; nothing else changed");
		await page.click(".todos .filters button:nth-child(2)");
		assert.deepEqual(await items(), ["Ship it", "Try rocx"]);
		await page.click(".todos .filters button:nth-child(1)");
		assert.deepEqual(await items(), ["Build islands", "Ship it", "Try rocx"]);
		await page.type(".todos input[type=text]", "scratch");
		await page.press("Escape");
		assert.equal(await page.eval("document.querySelector('.todos input[type=text]').value"), "", "Escape clears the draft");
	});

	test("the shelf comes with its stock, and the bag, another demo, shows what goes in", async () => {
		const html = await (await fetch(`${site.url}/components`)).text();
		assert.match(html, /<span class="shelf-name rx-\w+"><!--x-->rocx mug<!--\/x--><\/span>/, "the server renders the shelf with what GET /api/shelf answered");
		assert.match(html, /<p class="bag-title rx-\w+"><!--x-->Ada<!--\/x-->/, "and the bag with who is reading, GET /api/reader");
		assert.match(html, /class="rocx-answers">\[.*"GET \/api\/shelf"/, "the answers beside them, for the browser, under their URLs");
		assert.match(html, /class="rocx-answers">\[.*"GET \/api\/reader"/);
		const page = await open("/components");
		assert.equal(await page.eval("performance.getEntriesByType('resource').filter((entry) => entry.name.includes('/api/')).length"), 0, "the browser read the answers from the page");
		assert.equal(await page.eval("document.querySelectorAll('.shelf li').length"), 3);
		assert.equal(await text(page, ".bag-title"), "Ada's bag");
		assert.equal(await text(page, ".bag-total"), "0 things · 0 €");
		await page.click(".shelf li:nth-child(2) button");
		assert.deepEqual(await page.eval("[...document.querySelectorAll('.bag li')].map((li) => li.textContent)"), ["rocx mug"]);
		assert.equal(await text(page, ".bag-total"), "1 thing · 9 €");
		assert.equal(await text(page, ".shelf li:nth-child(2) button"), "In the bag");
		assert.equal(await page.eval("document.querySelector('.shelf li:nth-child(2) button').disabled"), true);
		await page.click(".shelf li:nth-child(1) button");
		assert.equal(await text(page, ".bag-total"), "2 things · 11 €");
		assert.match(await text(page, '[data-inspect-signals="bag"] li'), /^click “Put in the bag”, in the shelf/, "the shelf's click, as the bag saw it");
		await page.click(".bag button");
		assert.equal(await text(page, ".bag-empty"), "Nothing yet.");
		assert.equal(await page.eval("document.querySelectorAll('.shelf li.taken').length"), 0, "the shelf is shown the emptied bag");
		assert.deepEqual(page.errors, []);
	});

	test("the echo comes rendered with the server's answers, hydrates without asking, and a click asks nothing", async () => {
		const html = await (await fetch(`${site.url}/calls`, { headers: { accept: "text/html" } })).text();
		assert.match(html, /<output class="echo-answer"><!--x-->Echo: the page, rendered on the server<!--\/x--><\/output>/, "rendered with GET /api/echo/… read on the server");
		const answers = html.slice(html.indexOf('<script type="application/json" class="rocx-answers">'));
		for (const message of ["the page, rendered on the server", "hello", "this site, as files"]) {
			assert.ok(answers.includes(`Echo: ${message}`), `and its answer to "${message}" beside it`);
		}
		const page = await open("/calls");
		const echo = "form.echo";
		await page.eval(`window.output = document.querySelector('${echo} output')`);
		const echoCalls = () =>
			page.eval("performance.getEntriesByType('resource').filter((entry) => new URL(entry.name).pathname.startsWith('/api/echo/')).map((entry) => entry.responseStatus)");
		assert.deepEqual(await echoCalls(), [], "the browser read the server's answers: no request");
		assert.equal(await text(page, `${echo} output`), "Echo: the page, rendered on the server");
		const woke = await text(page, '[data-inspect-signals="echo"] li');
		assert.match(woke, /^hydrated with the page in .* ms/);
		assert.ok(woke.includes("read GET /api/echo/hello from the page: not asked"), woke);
		const fetched = await page.eval("performance.getEntriesByType('resource').map((entry) => new URL(entry.name).pathname).filter((path) => path.endsWith('.wasm'))");
		assert.deepEqual(fetched.sort(), ["/rocx/app.wasm", `/rocx/${basename(engineWasm())}`, ...(await chunksNamed(page))].sort(), "main, the engine it runs over (D-279), and the chunks this page's document names (D-226): no other wasm");
		await page.click(`${echo} > button:nth-of-type(2)`);
		await page.wait(`document.querySelector('${echo} output').textContent === 'Echo: hello'`, 3000);
		assert.deepEqual(await echoCalls(), [], "a click reads an answer the page came with");
		assert.equal(await page.eval(`window.output === document.querySelector('${echo} output')`), true, "the server's node, patched");
		assert.deepEqual(await page.eval(`[...document.querySelectorAll('${echo} > button')].map((button) => button.getAttribute('aria-pressed'))`), ["false", "true", "false"]);
		assert.deepEqual(page.console, []);
		assert.deepEqual(page.errors, []);
	});

	test("Show and For come rendered, hydrate, and say what a click moved and patched", async () => {
		const html = await (await fetch(`${site.url}/components`)).text();
		assert.match(html, /<div class="rx-\w+" data-demo="picks" data-flash="yes"><section class="picks rx-\w+">/, "rendered on the server, in its place");
		const page = await open("/components");
		const rows = (list) => page.eval(`[...document.querySelectorAll('.picks .${list} li')].map((li) => li.textContent)`);
		await page.eval("window.roc = document.querySelector('.picks .keyed li')");
		await page.eval("document.querySelector('.picks .reverse').click()");
		await page.wait("document.querySelector('.picks .first').textContent === 'First: Elm'");
		assert.deepEqual(await rows("keyed"), ["0: Elm", "1: Solid", "2: Roc"]);
		assert.deepEqual(await rows("unkeyed"), ["0: Elm", "1: Solid", "2: Roc"]);
		assert.equal(await page.eval("window.roc === document.querySelectorAll('.picks .keyed li')[2]"), true, "the server's row, moved");
		// Two keyed rows move; two indexes, two names by position and the first <Show>'s text change.
		assert.equal(await text(page, '[data-inspect-signals="picks"] li'), "click “Reverse”moved a row ×2patched text in <li> ×4patched text in <p>");
		assert.equal(await page.eval("document.querySelectorAll('.picks .signals-flash-moved').length"), 2, "the moved rows, outlined");
		assert.deepEqual(page.console, []);
		assert.deepEqual(page.errors, []);
	});

	test("the page is one app: the tally and the picks, far apart, share the store the page provides", async () => {
		const html = await (await fetch(`${site.url}/components`)).text();
		assert.match(html, /<div class="rx-\w+" data-demo="tally" data-flash="yes"><aside class="tally rx-\w+"><p class="tally-count rx-\w+"><!--x-->3<!--\/x--> picks<\/p>/, "rendered from the store the page provided");
		assert.equal((html.match(/class="rocx-answers"/g) ?? []).length, 1, "one page's answers");
		const page = await open("/components");
		await page.eval("document.querySelector('.tally-add').click()");
		await page.wait("document.querySelectorAll('.picks .keyed li').length === 4");
		assert.equal(await text(page, ".picks .keyed li:last-child"), "3: Zig", "added by the tally, shown by the picks");
		await page.eval("document.querySelector('.picks .clear').click()");
		await page.wait("document.querySelector('.tally-count').textContent === '0 picks'");
		assert.equal(await text(page, ".tally-names"), "none yet");
		assert.match(await text(page, '[data-inspect-signals="tally"] li'), /^click “Clear”, in the picks/, "the tally's inspector says what the picks' click did to it");
		assert.deepEqual(page.console, []);
		assert.deepEqual(page.errors, []);
	});

	test("joining, in a browser (D-095): the form is sent with fetch; a name of spaces is refused under it, what was typed kept, with no load; a name sets the cookie and goes on to the members' page in place; Leave comes back", async () => {
		const tab = await open("/members/join");
		await tab.eval("window.mark = 'kept'");
		await tab.type(".join input", "   ");
		await tab.click(".join button");
		await tab.wait("document.querySelector('.problem')?.textContent.includes('a member has a name')", 5000);
		assert.equal(await tab.eval("document.querySelector('.join input').value"), "   ", "what was typed, from the submission");
		assert.equal(await tab.eval("window.mark"), "kept", "no load");
		await tab.eval("document.querySelector('.join input').value = ''");
		await tab.type(".join input", "Ada L");
		await tab.click(".join button");
		await tab.wait("location.pathname === '/members' && document.querySelector('h1')?.textContent === 'Welcome, Ada L'", 5000);
		assert.equal(await tab.eval("window.mark"), "kept", "in place");
		// Sent as its button would send it, without a pointer the page's transition may be in front of.
		await tab.eval("document.querySelector('main form').requestSubmit()");
		// The joining page, which a member would be sent on from: the cookie is gone.
		await tab.wait("location.pathname === '/members/join' && document.querySelector('.join') !== null", 5000);
		assert.equal(await tab.eval("window.mark"), "kept");
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});

	test("channels: two tabs join the lobby, each greeted by its on_open!; a wave in one is heard in both, and a hand it doesn't take is refused", async () => {
		const [one, two] = [await open("/platform/live"), await open("/platform/live")];
		for (const page of [one, two]) {
			await page.click("[data-demo=lobby] .join");
			await page.wait("document.querySelector('[data-demo=lobby] .state')?.textContent.startsWith('In the lobby')", 5000);
			await page.wait("document.querySelector('[data-demo=lobby] .waves li')?.textContent.startsWith('👋 from the lobby, to tab ')", 5000);
		}
		await one.click("[data-demo=lobby] .wave:nth-child(2)");
		const tab = await one.eval("sessionStorage.getItem('rocx-tab').slice(0, 4)");
		for (const page of [one, two]) await page.wait(`[...document.querySelectorAll('[data-demo=lobby] .waves li')].some((li) => li.textContent === '🎉 from ${tab}')`, 5000);
		const refused = await fetch(`${site.url}/rocx/live/send?tab=t1`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify([{ channel: "/api/platform/live/lobby", message: { Wave: "🦆" } }]) });
		assert.deepEqual(await refused.json(), { refused: [{ index: 0, status: 400, why: "wave 👋, 🎉 or 🙌" }] });
		assert.equal((await fetch(`${site.url}/api/platform/live/lobby`)).status, 404, "a channel alone answers no HTTP");
		await two.click("[data-demo=lobby] .leave");
		await two.wait("document.querySelector('[data-demo=lobby] .join') !== null");
		assert.deepEqual([...one.errors, ...two.errors], []);
		assert.deepEqual([...one.console, ...two.console], []);
	});

	test("endpoints: a demo asks one through Api, and the page asked them as it rendered", async () => {
		const page = await open("/calls");
		assert.match(await page.eval("document.querySelector('table.http').textContent"), /GET \/api\/shout\/rocx.*200.*"shouted":"ROCX"/s, "the answers the page got, rendered");
		assert.match(await page.eval("document.querySelector('table.http').textContent"), /POST \/api\/shout\s*""\s*400\s*say something to shout/, "the refusal too");
		await page.click(".shout button:nth-of-type(2)");
		await page.wait("document.querySelector('.shout output').textContent === 'HELLO: 5 bytes'");
		await page.click(".shout button:nth-of-type(1)");
		await page.wait("document.querySelector('.shout output').textContent === 'ROCX: 4 bytes'");
		assert.deepEqual(page.errors, []);
	});

	test("the planner: a plan dragged to another day moves at once and goes in, the server's week read again taking its place (kept across a reload); one moved with its menu too; the dentist, and a full day, refuse, and the plan goes back saying why", async () => {
		const page = await open("/components");
		const plans = (day) => page.eval(`[...document.querySelectorAll('[data-demo=planner] .day[data-day=${day}] .plan:not([inert]) .title')].map((title) => title.textContent)`);
		const status = () => text(page, "[data-demo=planner] .status");
		assert.deepEqual(await plans("mon"), ["Team stand-up", "Release notes"]);
		assert.equal(await status(), "Every move is in.");
		// Dragged to Tuesday: there at once, while the endpoint takes its 800 ms; then in.
		await page.drag("[data-demo=planner] .day[data-day=mon] .plan:nth-child(2)", "[data-demo=planner] .day[data-day=tue]");
		await page.wait("document.querySelector('[data-demo=planner] .status').textContent === '1 move on its way…'", 2000);
		assert.deepEqual(await plans("tue"), ["Release notes", "Review the parser"]);
		assert.deepEqual(await plans("mon"), ["Team stand-up"]);
		await page.wait("document.querySelector('[data-demo=planner] .status').textContent === 'Every move is in.'", 5000);
		assert.deepEqual(await plans("tue"), ["Release notes", "Review the parser"], "the server's week, read again");
		// The week is the server's: a reload shows it, hydrated strictly.
		const again = await open("/components");
		assert.deepEqual(await again.eval("[...document.querySelectorAll('[data-demo=planner] .day[data-day=tue] .plan .title')].map((title) => title.textContent)"), ["Release notes", "Review the parser"]);
		assert.deepEqual(again.console, []);
		// Its menu moves one too (a keyboard's and a touch screen's way): Thursday is full then.
		await page.eval("(() => { const select = document.querySelector('[data-demo=planner] .day[data-day=mon] .plan select'); select.value = 'thu'; select.dispatchEvent(new Event('change', { bubbles: true })); })()");
		await page.wait("document.querySelector('[data-demo=planner] .status').textContent === 'Every move is in.'", 5000);
		assert.deepEqual(await plans("thu"), ["Team stand-up", "Demo day prep", "Groceries"]);
		await page.drag("[data-demo=planner] .day[data-day=tue] .plan:nth-child(1)", "[data-demo=planner] .day[data-day=thu]");
		await page.wait("document.querySelector('[data-demo=planner] .refused span')?.textContent === 'Thursday is full: three plans a day at most.'", 5000);
		assert.deepEqual(await plans("tue"), ["Release notes", "Review the parser"], "refused: back where it was");
		await page.click("[data-demo=planner] .refused button");
		await page.wait("document.querySelector('[data-demo=planner] .refused') === null");
		// The dentist doesn't move. (Where its drop lands, for the failure's message: a plan gliding over
		// Monday's middle takes it, as the dentist itself did while Gecko's scroll anchoring followed
		// the plans' glides.)
		await page.eval("document.addEventListener('drop', (event) => { window.droppedOn = `${event.target.localName}.${event.target.className} in ${event.target.closest('.day')?.dataset.day}`; }, { capture: true, once: true })");
		await page.drag("[data-demo=planner] .day[data-day=wed] .plan", "[data-demo=planner] .day[data-day=mon]");
		await page.wait("document.querySelector('[data-demo=planner] .refused span')?.textContent.startsWith('The dentist won')", 5000).catch(async (error) => {
			// What the page shows, where the drop landed, and the planner's requests that were answered
			// (path, start, ms).
			const refused = await page.eval("[...document.querySelectorAll('[data-demo=planner] .refused span')].map((span) => span.textContent)");
			const asked = await page.eval("performance.getEntriesByType('resource').filter((entry) => entry.name.includes('/api/planner')).map((entry) => [new URL(entry.name).pathname, Math.round(entry.startTime), Math.round(entry.duration)])");
			throw new Error(`${error.message}: refused ${JSON.stringify(refused)}, "${await status()}", Monday ${JSON.stringify(await plans("mon"))}, Wednesday ${JSON.stringify(await plans("wed"))}, dropped on ${await page.eval("window.droppedOn ?? 'nothing'")}, answered ${JSON.stringify(asked)} by ${Math.round(await page.eval("performance.now()"))}, ${JSON.stringify(page.console)} ${JSON.stringify(page.errors)}`);
		});
		assert.deepEqual(await plans("wed"), ["Dentist, 9:30"]);
		assert.deepEqual(page.errors, []);
		assert.deepEqual(page.console, []);
	});

	test("the cheat sheet filters as you type", async () => {
		const page = await open("/syntax");
		const rows = () => page.eval("document.querySelectorAll('.cheatsheet tbody tr').length");
		const all = await rows();
		assert.ok(all > 20);
		await page.type(".cheatsheet input", "class");
		assert.equal(await rows(), 1);
		await page.type(".cheatsheet input", "zzz");
		assert.equal(await rows(), 0);
		assert.match(await text(page, ".cheatsheet-count"), /nothing matches “classzzz”/);
		await page.eval("document.querySelector('.cheatsheet input').select()");
		await page.press("Backspace");
		assert.equal(await rows(), all);
	});

	test("the syntax tour: a small component adds and ticks books, its rows kept by key and its if switched", async () => {
		const page = await open("/syntax");
		const titles = () => page.eval("[...document.querySelectorAll('.tour li')].map((li) => li.textContent.trim())");
		assert.deepEqual(await titles(), ["Dune", "Emma"]);
		assert.equal(await text(page, ".tour p"), "2 to read");
		// Enter adds a book: a new row, the others kept; nothing typed, nothing added.
		await page.eval("window.dune = document.querySelector('.tour li')");
		await page.click(".tour > input");
		await page.press("Enter");
		await page.type(".tour > input", "Persuasion");
		await page.press("Enter");
		await page.wait("document.querySelectorAll('.tour li').length === 3");
		assert.deepEqual(await titles(), ["Dune", "Emma", "Persuasion"]);
		assert.equal(await page.eval("window.dune === document.querySelector('.tour li')"), true, "the first row kept");
		assert.equal(await page.eval("document.querySelector('.tour > input').value"), "", "the field emptied");
		assert.equal(await text(page, ".tour p"), "3 to read");
		// Ticked off: the memo, then the if's other branch.
		await page.click(".tour li:nth-child(2) input");
		await page.wait("document.querySelector('.tour li:nth-child(2)').classList.contains('done')");
		assert.equal(await text(page, ".tour p"), "2 to read");
		for (const row of [1, 3]) await page.click(`.tour li:nth-child(${row}) input`);
		await page.wait("document.querySelector('.tour p')?.textContent.trim() === 'All read.'");
	});

	test("an example's card: the .rocx, and its switch shows the Roc rocx wrote in its place, with nothing hydrated", async () => {
		const page = await open("/syntax");
		const shown = () => page.eval("[...document.querySelector('.example .sources').querySelectorAll('.rocx, .roc')].filter((part) => part.offsetParent !== null).map((part) => part.className.split(' ')[0])");
		assert.deepEqual(await shown(), ["rocx", "rocx"], "the file's name and its .rocx");
		assert.match(await text(page, ".example .sources > .rocx"), /view : \{ name : Str, link : Str \} -> Html[\s\S]*<p class="greeting">/);
		await page.click(".example .swap");
		assert.deepEqual(await shown(), ["roc", "roc"], "the Roc, under its title");
		assert.match(await text(page, ".example .sources > .roc"), /Html\.element\(/);
		await page.click(".example .swap");
		assert.deepEqual(await shown(), ["rocx", "rocx"], "and back");
		assert.equal(await page.eval("document.querySelectorAll('.example .swap input:checked').length"), 0, "the other examples' switches untouched");
	});

	test("the escape lab can't be broken", async () => {
		const page = await open("/safety");
		const presets = await page.eval("[...document.querySelectorAll('.lab-presets button')].map((b) => b.textContent)");
		for (const [index] of presets.entries()) {
			await page.click(`.lab-presets button:nth-child(${index + 1})`);
			assert.equal(await page.eval("document.querySelectorAll('.lab-live *').length"), 1, `${presets[index]}: one element, the link`);
			const href = await page.eval("document.querySelector('.lab-live a').getAttribute('href')");
			assert.ok(!/^\s*java/i.test(href.replace(/\s/g, "")), `${presets[index]}: href ${href}`);
		}
		// Presets really change the demo: the harmless one's URL goes through as it is.
		await page.click(".lab-presets button:nth-child(5)");
		assert.equal(await page.eval("document.querySelector('.lab-live a').getAttribute('href')"), "https://www.roc-lang.org/?a=1&b=2");
		await page.click(".lab-presets button:nth-child(3)");
		assert.equal(await page.eval("document.querySelector('.lab-live a').getAttribute('href')"), "about:invalid#rocx-unsafe-url");
		assert.equal(await page.eval("document.querySelectorAll('.lab-fields input')[1].value"), " java\tscript:alert(1)");
		await page.eval("document.querySelector('.lab-fields input').select()");
		await page.type(".lab-fields input", '<img src=x onerror="window.pwned = 1">');
		assert.equal(await page.eval("document.querySelectorAll('.lab-live img').length"), 0);
		assert.equal(await page.eval("window.pwned"), undefined);
		assert.match(await text(page, ".lab-markup"), /&lt;img src=x onerror=&quot;window.pwned = 1&quot;&gt;/);
	});

	test("the playground: App.rocx built in the browser and run in its frame, clicked, edited, and refused when it's wrong", async (t) => {
		if (noPlaygroundCompiler()) return t.skip(noPlaygroundCompiler());
		await usePlayground(await open("/playground"));
	});

	test("snake: a click starts it, arrows steer without scrolling, Tab leaves, Space pauses time", async () => {
		const page = await open("/showcase");
		assert.match(await text(page, ".board .board-title"), /Snake, in Roc/);
		assert.equal(await page.eval("Number(getComputedStyle(document.querySelector('.board-message')).zIndex) > Number(getComputedStyle(document.querySelector('.part.head')).zIndex)"), true, "the message is above the snake");
		assert.equal(await frames(page, "snake", 300), 0, "no frames while the game waits");
		await page.eval("window.head = document.querySelector('.part.head'); window.headX = window.head.style.getPropertyValue('--x')");
		await page.eval(`window.effects = []; document.addEventListener("rocx:effect", (e) => window.effects.push(e.detail))`);
		await page.eval(LISTEN);
		await page.click(".board");
		assert.equal(await page.eval("document.querySelector('.board-message')"), null, "playing: the message is gone");
		assert.equal(await page.eval("document.querySelector('.board').classList.contains('playing')"), true);
		assert.deepEqual(await page.eval("window.effects"), [{ demo: "snake", name: "audio.play", arg: { url: "/sounds/start.wav", volume: 1, rate: 1 } }], "starting plays its sound, once");
		await page.wait("window.played.length === 1");
		assert.deepEqual(await page.eval("window.played"), [["/sounds/start.wav", 1, 1]], "by the audio plugin's player");
		assert.equal(await page.eval("document.querySelector('sound-effect')"), null, "a sound is a call, not an element");
		const sound = await fetch(`${site.url}/sounds/start.wav`);
		assert.equal(sound.status, 200);
		assert.equal(sound.headers.get("content-type"), "audio/wav", "the native server serves sound files as sound");
		const running = await framesUntil(page, "snake", 6);
		assert.ok(running.ran <= running.drawn + 1, `frames while it runs, one a frame (${running.ran} in the page's ${running.drawn})`);
		// A step's worth of frames (150 ms at Medium) moves it on a cell.
		await page.wait("window.head.style.getPropertyValue('--x') !== window.headX", 5000).catch(() => assert.fail("it moved on"));
		assert.equal(await page.eval("window.head === document.querySelector('.part.head')"), true, "the head is the same element, moved: a row per place");
		const scrolled = await page.eval("scrollY");
		await page.press("ArrowDown");
		await page.wait("/\\bdown\\b/.test(document.querySelector('.part.head').className)", 5000).catch(() => assert.fail("the arrow steered it down, at its next step"));
		assert.equal(await page.eval("scrollY"), scrolled, "the arrow steered, and didn't scroll the page");
		await page.press(" ");
		assert.equal(await text(page, ".board .board-title"), "Paused");
		assert.equal(await frames(page, "snake", 300), 0, "paused: no frames");
		await page.press("Tab");
		assert.equal(await page.eval("document.activeElement.classList.contains('board')"), false, "Tab moved the focus on");
		// A level starts over, ready, at its speed: Easy, Medium and Hard keep one; Impossible speeds up.
		const level = async (name) => {
			await page.eval(`[...document.querySelectorAll('.snake-levels button')].find((b) => b.textContent.trim() === ${JSON.stringify(name)}).click()`);
			await page.wait(`document.querySelector('.snake-levels [aria-pressed="true"]')?.textContent.trim() === ${JSON.stringify(name)}`);
			return text(page, ".snake-stat:nth-child(4) b");
		};
		assert.equal(await level("Easy"), "5.0");
		assert.match(await text(page, ".board .board-title"), /Snake, in Roc/, "ready again");
		assert.equal(await level("Hard"), "10.0");
		assert.equal(await level("Impossible"), "10.0");
		assert.equal(await level("Medium"), "6.7");
	});

	test("timers: the stopwatch's interval stops with its clear!, the search waits for a pause, and the clock's goes with it", async () => {
		const page = await open("/showcase");
		const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
		const timer = (n) => `.timers .timer:nth-child(${n})`;
		const number = async (selector) => Number.parseFloat(await text(page, selector));
		// The clock's interval runs from when the page wakes up; hidden, it stops: no tick is heard.
		await page.wait("Number.parseInt(document.querySelector('.timers .timer:nth-child(3) .timer-note:last-child').textContent) >= 1", 3000);
		await page.click(`${timer(3)} input[type=checkbox]`);
		assert.equal(await page.eval("document.querySelector('.timers .clock')"), null);
		const heard = await text(page, `${timer(3)} .timer-note:last-child`);
		await sleep(1200);
		assert.equal(await text(page, `${timer(3)} .timer-note:last-child`), heard, "no tick once the clock is gone");
		// The stopwatch: Start runs it, Stop clears its interval.
		assert.equal(await text(page, `${timer(1)} .timer-face b`), "0.0");
		await page.click(`${timer(1)} .timer-actions button`);
		await page.wait("Number.parseFloat(document.querySelector('.timers .timer-face b').textContent) >= 0.3", 3000);
		await page.click(`${timer(1)} .timer-actions button`);
		const stopped = await number(`${timer(1)} .timer-face b`);
		await sleep(300);
		assert.equal(await number(`${timer(1)} .timer-face b`), stopped, "stopped: its interval, cleared");
		// The search: keys quicker than the pause clear the last one's timeout, so it runs once.
		await page.type(`${timer(2)} input`, "s");
		await page.type(`${timer(2)} input`, "w");
		assert.equal(await text(page, `${timer(2)} .timer-note`), "Waiting for a pause in the typing…");
		await page.wait("document.querySelector('.timers .timer:nth-child(2) .timer-note').textContent.includes('“sw”')", 3000);
		assert.equal(await text(page, `${timer(2)} .timer-note:nth-of-type(2)`), "2 keys, 1 search");
		assert.deepEqual(await page.eval("[...document.querySelectorAll('.timer-birds li')].map((li) => li.textContent)"), ["swallow", "swan", "swift"]);
		assert.deepEqual(page.errors, []);
	});

	test("the flock flies, grows and shrinks by its buttons or a number typed, and stops when the sky is empty", async () => {
		const page = await open("/showcase");
		const birds = () => page.eval("document.querySelectorAll('.bird').length");
		const field = () => page.eval("document.querySelector('.flock-count').value");
		assert.equal(await birds(), 4);
		assert.equal(await field(), "4");
		const before = await page.eval("[...document.querySelectorAll('.bird')].map((b) => b.getAttribute('style'))");
		// A frame at a time: frames come, one run each.
		const flying = await framesUntil(page, "birds", 6);
		assert.ok(flying.ran <= flying.drawn + 1, `one run a frame, not more (${flying.ran} in the page's ${flying.drawn})`);
		const after = await page.eval("[...document.querySelectorAll('.bird')].map((b) => b.getAttribute('style'))");
		assert.ok(before.every((style, i) => style !== after[i]), "every bird moved");
		await page.eval("window.first = document.querySelector('.bird')");
		await page.eval(`window.effects = []; document.addEventListener("rocx:effect", (e) => window.effects.push(e.detail))`);
		await page.click('[aria-label="One more bird"]');
		assert.equal(await birds(), 5);
		assert.equal(await page.eval("window.first === document.querySelector('.bird')"), true, "the others kept their elements");
		const pops = await page.eval("window.effects.filter((e) => e.arg.url === '/sounds/pop.wav')");
		assert.equal(pops.length, 1, "a bird more pops");
		assert.ok(Math.abs(pops[0].arg.rate - 520 / 440) < 1e-9, `at its pitch: 520 Hz, pop.wav played at ${pops[0].arg.rate}`);
		await page.click('[aria-label="Five more birds"]');
		assert.equal(await birds(), 10);
		assert.equal(await field(), "10");
		// Typed: each key resizes the flock; frames don't write over the field, even when it is empty.
		const typed = async (text) => {
			await page.eval("document.querySelector('.flock-count').value = ''");
			await page.type(".flock-count", text);
		};
		await typed("12");
		assert.equal(await birds(), 12);
		await typed("999");
		assert.equal(await birds(), 200, "at most 200");
		assert.equal(await field(), "200", "the field says so");
		await page.eval("document.querySelector('.flock-count').select()");
		await page.press("Backspace");
		await framesUntil(page, "birds", 3);
		assert.equal(await field(), "", "the birds fly on, and the field stays as you left it");
		assert.equal(await birds(), 200);
		await page.click('[aria-label="Five birds fewer"]');
		assert.equal(await birds(), 195);
		assert.equal(await field(), "195");
		await typed("1");
		await page.click('[aria-label="One bird fewer"]');
		assert.equal(await birds(), 0);
		assert.match(await text(page, ".arena"), /Empty sky/);
		assert.equal(await frames(page, "birds", 300), 0, "no birds, no frames");
		assert.equal(await page.eval("document.querySelector('[aria-label=\"One bird fewer\"]').disabled"), true);
		assert.equal(await page.eval("document.querySelector('[aria-label=\"Five birds fewer\"]').disabled"), true);
		assert.deepEqual(page.errors, []);
	});

	test("charts: the candle chart reads out its last session, goes by week, zooms by the wheel (its range let go of, its days said), and picks a mark", async () => {
		const page = await open("/ecosystem/charts");
		const demo = '[data-demo="chart-candles"]';
		const readout = `document.querySelector('${demo} .readout').textContent`;
		const range = `(() => { const menu = document.querySelector('${demo} select[aria-label="Range"]'); return menu.options[menu.selectedIndex].textContent; })()`;
		assert.match(await page.eval(readout), /^\d+ [A-Z][a-z]{2} \d{4}/, "the last session, read out");
		assert.equal(await page.eval(range), "1Y", "a year shown, as the menu says");
		await page.click(`${demo} .interval`);
		await page.wait(`${readout}.includes(" – ")`, 5000).catch(() => assert.fail("by week, a bar is a week"));
		assert.equal(await page.eval(`document.querySelector('${demo} .interval').textContent`), "W");
		// A notch of the wheel over the plot zooms in (D-227): the page stays where it is, and the menu
		// says the days shown.
		await page.eval(`document.querySelector('${demo} .hit').scrollIntoView({ block: "center" })`);
		const scrolled = await page.eval("scrollY");
		const kept = await page.eval(`(() => { const hit = document.querySelector('${demo} .hit'); const box = hit.getBoundingClientRect(); return !hit.dispatchEvent(new WheelEvent("wheel", { deltaY: -100, clientX: box.x + box.width / 2, clientY: box.y + box.height / 2, bubbles: true, cancelable: true })); })()`);
		assert.ok(kept, "the chart has the wheel: the page doesn't scroll");
		await page.wait(`/\\d{4} – \\d+ [A-Z][a-z]{2} \\d{4}/.test(${range})`, 5000).catch(() => assert.fail("zoomed, the menu says the days shown"));
		assert.equal(await page.eval("scrollY"), scrolled);
		await page.eval(`(() => { const menu = document.querySelector('${demo} select[aria-label="Range"]'); menu.value = String(menu.options.length - 2); menu.dispatchEvent(new Event("change", { bubbles: true })); })()`);
		await page.wait(`${range} === "All"`, 5000).catch(() => assert.fail("every session, as the menu says"));
		const foot = await page.eval(`(() => { const mark = document.querySelector('${demo} .mark.foot'); mark.scrollIntoView({ block: "center" }); const box = mark.getBoundingClientRect(); const hit = document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2); return { tip: mark.title, on: hit === mark, hit: hit?.className ?? "" }; })()`);
		assert.ok(foot.on, `the dividend's mark is on top where it is drawn (${foot.hit} is)`);
		await page.click(`${demo} .mark.foot`);
		await page.wait(`document.querySelector('${demo} .said').textContent.includes("dividend")`, 5000).catch(() => assert.fail("the mark clicked, picked"));
		assert.ok(await page.eval(`Boolean(document.querySelector('${demo} .mark.foot.picked'))`), "and ringed");
		assert.deepEqual(page.errors, []);
	});

	test("charts by touch: a finger held down takes the day along and says what changed since where it began, lifted it leaves it chosen, a tap keeps one and a second lets go of it, a scroll changes nothing; a candle chart held still is read along, dragged it moves", async () => {
		const page = await open("/ecosystem/charts");
		/** The box of `selector`, brought to the middle of the screen. */
		const box = async (selector) => {
			await page.eval(`document.querySelector(${JSON.stringify(selector)}).scrollIntoView({ block: "center" })`);
			return page.eval(`(() => { const box = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect(); return { x: box.left, y: box.top, width: box.width, height: box.height }; })()`);
		};
		const at = (plot, share, down = 0.5) => ({ x: plot.x + plot.width * share, y: plot.y + plot.height * down });
		// Auto off: with other data every few seconds, what is chosen would read otherwise.
		await page.eval(`document.querySelectorAll('.auto[aria-pressed="true"]').forEach((button) => button.click())`);
		await page.wait(`!document.querySelector('.auto[aria-pressed="true"]')`, 3000);
		const line = "[data-demo=chart-line]";
		const hour = `(document.querySelector("${line} .spot").classList.contains("shown") ? [...document.querySelectorAll("${line} .spot text")].at(-1).textContent : "none")`;
		const says = (expression, wanted, why) => page.wait(`${expression} === ${JSON.stringify(wanted)}`, 3000).catch(async () => assert.fail(`${why}: ${await page.eval(expression)}, not ${wanted}`));
		/** Still so once the frames and events after a touch have come. */
		const stays = async (expression, wanted, why) => {
			await new Promise((resolve) => setTimeout(resolve, 250));
			assert.equal(await page.eval(expression), wanted, why);
		};

		// The hours of a day, 0 to 23, across the plot.
		const plot = await box(`${line} .strips`);
		await page.touchDrag(at(plot, 4 / 23), [at(plot, 14 / 23)], { hold: 400, lift: false });
		await says(hour, "4:00 – 14:00", "held and moved: the stretch from where it began");
		const change = `document.querySelector("${line} .spot text").textContent`;
		const [, from, to, percent] = (await page.eval(change)).match(/^([\d.]+k?) → ([\d.]+k?) \(([+−][\d.]+)%\)$/) ?? assert.fail(await page.eval(change));
		const [began, ended] = [from, to].map((value) => parseFloat(value) * (value.endsWith("k") ? 1000 : 1));
		const signed = (percent) => Number(percent.replace("−", "-"));
		// The values as written are rounded (1.2k), and the percent is of the data's own.
		assert.ok(Math.abs(((ended - began) * 100) / began - signed(percent)) < Math.abs(signed(percent)) * 0.08 + 1, `${await page.eval(change)}: the change in percent`);
		await page.lift();
		await stays(hour, "4:00 – 14:00", "lifted, still chosen");
		assert.equal(await page.eval(`document.querySelector("${line} .span").classList.contains("shown")`), true, "and shaded");
		await page.tap(at(plot, 6 / 23).x, at(plot, 6 / 23).y);
		await says(hour, "6:00", "a tap lets go of the stretch");
		await stays(hour, "6:00", "after the tap");
		// Chromium alone: WebDriver's touches reach a page in Gecko without its scrolling, so a swipe
		// there is a drag to the page.
		if (engine === "chromium") {
			const scrolled = await page.eval("scrollY");
			await page.touchDrag(at(plot, 18 / 23, 0.8), [at(plot, 18 / 23, -0.4)], { hold: 0 });
			await page.wait(`scrollY > ${scrolled}`, 3000).catch(() => assert.fail("a swipe up scrolls the page"));
			await stays(hour, "6:00", "a scroll begun on the chart leaves what was chosen");
		}
		const again = await box(`${line} .strips`);
		await page.tap(at(again, 6 / 23).x, at(again, 6 / 23).y);
		await says(hour, "none", "tapped again, let go of");

		// Of amounts each day it adds them up, beside as many days before them: within the chart, or ahead
		// of its first day (the fortnight before). What each band says in the legend is its days' sum too.
		{
			const area = "[data-demo=chart-area]";
			const span = await box(`${area} .strips`);
			const wholes = async () => page.eval(`[...document.querySelectorAll("${area} .legend .amount")].map((amount) => Number(amount.textContent)).reduce((sum, value) => sum + value, 0)`);
			const over = `document.querySelector("${area} .over").textContent`;
			const wholeOf = async (day) => {
				await page.tap(at(span, Math.min(Math.max(day / 13, 0.01), 0.99)).x, at(span, 0.5).y);
				await page.wait(`document.querySelector("${area} .under").textContent === "Day ${day + 1}"`, 3000);
				return Number(await page.eval(over));
			};
			const each = [];
			for (const day of [2, 3, 4, 5]) each.push(await wholeOf(day));
			await page.touchDrag(at(span, 4 / 13), [at(span, 5 / 13)], { hold: 400 });
			await says(`document.querySelector("${area} .under").textContent`, "Day 5 – Day 6", "two days dragged over");
			const [sum, earlier] = [each[2] + each[3], each[0] + each[1]];
			const [, total, more, before] = (await page.eval(over)).match(/^(\d+) \((?:([+−]?[\d.]+)%, )?(\d+) before\)$/) ?? assert.fail(await page.eval(over));
			assert.deepEqual([Number(total), Number(before), await wholes()], [sum, earlier, sum], await page.eval(over));
			assert.ok(Math.abs(signed(more) - ((sum - earlier) * 100) / earlier) <= 0.5, await page.eval(over));
			await page.touchDrag(at(span, 0.01), [at(span, 2 / 13)], { hold: 400 });
			await page.wait(`/^\\d+ \\(.*\\d+ before\\)$/.test(${over}) && document.querySelector("${area} .under").textContent === "Day 1 – Day 3"`, 3000).catch(async () => assert.fail(`the first three days: ${await page.eval(over)}`));
			// Columns too: with none before the first to compare with, the sum alone.
			const parts = await box("[data-demo=chart-stacked] .hit");
			const columns = await page.eval(`document.querySelectorAll("[data-demo=chart-stacked] .column:not([inert])").length`);
			await page.touchDrag(at(parts, 0.5 / columns), [at(parts, 2.5 / columns)], { hold: 400 });
			await says(`document.querySelector("[data-demo=chart-stacked] .under").textContent`, "Jan – Mar", "three months dragged over");
			assert.match(await page.eval(`document.querySelector("[data-demo=chart-stacked] .over").textContent`), /^\d+$/);
			assert.equal(await page.eval(`document.querySelectorAll("[data-demo=chart-stacked] .part.active").length`), 9, "three sources' parts of three months");
		}

		// Bars and cells are found the same way.
		const bars = await box("[data-demo=chart-bar] .hit");
		const active = `[...document.querySelectorAll("[data-demo=chart-bar] .bar:not([inert])")].findIndex((bar) => bar.classList.contains("active"))`;
		const count = await page.eval(`document.querySelectorAll("[data-demo=chart-bar] .bar:not([inert])").length`);
		await page.touchDrag(at(bars, 0.5 / count), [at(bars, 2.5 / count)], { hold: 400 });
		await says(active, 2, "the third bar, dragged to");
		await stays(active, 2, "and left on");
		const cells = await box("[data-demo=chart-heatmap] .hit");
		const said = `document.querySelector("[data-demo=chart-heatmap] .said").textContent`;
		await page.tap(at(cells, 0.5, 0.1).x, at(cells, 0.5, 0.1).y);
		await page.wait(`${said} !== ""`, 3000).catch(() => assert.fail("a cell tapped is read out"));
		const cell = await page.eval(said);
		await stays(said, cell, "and stays so");

		// The candles: a tap keeps a day, a drag moves the chart, and a finger held still reads along it.
		const candles = "[data-demo=chart-candles]";
		const read = `document.querySelector("${candles} .readout").textContent.match(/^\\d+ \\w+ \\d{4}/)[0]`;
		const drawn = `[...document.querySelectorAll("${candles} svg path")].map((path) => path.getAttribute("d")).join("|")`;
		const last = await page.eval(read);
		const days = await box(`${candles} .hit`);
		await page.tap(at(days, 0.3).x, at(days, 0.3).y);
		await page.wait(`${read} !== ${JSON.stringify(last)}`, 3000).catch(() => assert.fail("a day tapped is read out"));
		const day = await page.eval(read);
		await stays(read, day, "and stays so");
		const before = await page.eval(drawn);
		assert.ok(before.length > 100, "sessions are drawn");
		await page.touchDrag(at(days, 0.3), [at(days, 0.6)], { hold: 600 });
		await page.wait(`${read} !== ${JSON.stringify(day)}`, 3000).catch(() => assert.fail("held still, then moved, another day is read"));
		assert.equal(await page.eval(drawn), before, "the chart is where it was");
		await page.touchDrag(at(days, 0.3), [at(days, 0.6)], { hold: 0 });
		await page.wait(`${drawn} !== ${JSON.stringify(before)}`, 3000).catch(() => assert.fail("dragged at once, the chart moves"));
		assert.deepEqual(page.errors, []);
	});

	test("charts: each glides to other data and stops, Auto gives it more until pressed, bars, slices and dots come and go, and three looks restyle them", async () => {
		const page = await open("/ecosystem/charts");
		const demos = ["chart-bar", "chart-stacked", "chart-line", "chart-area", "chart-lines", "chart-sparkline", "chart-donut", "chart-scatter", "chart-heatmap"];
		const all = (selector) => `[...document.querySelectorAll(${JSON.stringify(selector)})]`;
		/** Still: the runtime wants no frames (each glide over, however long its frames took), then
		 * none comes for 300 ms. */
		const settled = async (demo) => {
			await page.wait("window.runtime.frameWanted === false", 10_000).catch(() => assert.fail(`${demo}: its frames end`));
			assert.equal(await frames(page, demo, 300), 0, `${demo}: no frames once it is there`);
		};
		/** What a demo draws: every shape in its chart that isn't on its way out (`[inert]`), by its
		 * geometry, as one string. */
		const drawing = (demo) => `${all(`[data-demo="${demo}"] svg :is(path, rect, circle, line)`)}.filter((shape) => !shape.closest("[inert]")).map((shape) => ["d", "x", "y", "width", "height", "cx", "cy", "r", "x1", "x2", "y1", "y2"].map((name) => shape.getAttribute(name)).join(" ")).join("|")`;
		/**
		 * The demo's Randomize pressed, and its glide followed: what it draws (`drawing`) before the
		 * press, after each frame it runs (site.js's `rocx:frame`, told once the frame's patches are
		 * in), and once the runtime wants no more frames; and what `changes` (an expression, if given)
		 * is at each change of the demo, from the press on (a MutationObserver: before the next frame
		 * draws). It glides: two frames at least, one of them drawn between where it was and where it
		 * goes. That holds on any machine, its frames however long: a glide's first frame is 16.7 ms
		 * (on_frame!'s first), a fifth of the way (Ease.share), and only a later one of 80 ms or more
		 * goes the rest at once. Then it stops: where its last frame left it, still (`settled`).
		 */
		const roll = async (demo, { changes = "null" } = {}) => {
			await page.wait("window.runtime.frameWanted === false", 10_000).catch(() => assert.fail(`${demo}: still before it is pressed`));
			await page.eval(`(() => {
				window.rolled?.stop();
				const drawn = () => ${drawing(demo)};
				const rolled = { before: drawn(), frames: [], changes: [] };
				const heard = (event) => { if (event.detail.demo === ${JSON.stringify(demo)}) rolled.frames.push(drawn()); };
				const observer = new MutationObserver(() => rolled.changes.push(${changes}));
				document.addEventListener("rocx:frame", heard);
				observer.observe(document.querySelector('[data-demo="${demo}"]'), { subtree: true, childList: true, attributes: true, characterData: true });
				rolled.stop = () => { document.removeEventListener("rocx:frame", heard); observer.disconnect(); };
				window.rolled = rolled;
			})()`);
			await page.click(`[data-demo="${demo}"] .roll`);
			await page.wait("window.rolled.frames.length > 0 && window.runtime.frameWanted === false", 10_000).catch(async () => assert.fail(`${demo}: it glides, and its frames end (${await page.eval("window.rolled.frames.length")} frames)`));
			const rolled = await page.eval(`(() => { window.rolled.stop(); return { before: window.rolled.before, frames: window.rolled.frames, changes: window.rolled.changes, after: ${drawing(demo)} }; })()`);
			assert.notEqual(rolled.after, rolled.before, `${demo}: other data, drawn`);
			assert.ok(rolled.frames.length >= 2, `${demo}: it glides, a frame at a time (${rolled.frames.length} frames)`);
			assert.ok(
				rolled.frames.slice(0, -1).some((drawn) => drawn !== rolled.before && drawn !== rolled.after),
				`${demo}: a frame drawn between where it was and where it goes`,
			);
			assert.equal(rolled.frames.at(-1), rolled.after, `${demo}: it stops where its last frame left it`);
			await settled(demo);
			assert.equal(await page.eval(drawing(demo)), rolled.after, `${demo}: and stays there`);
			return rolled;
		};

		// Auto is on from the start; pressed, it stops, and the charts stay where they are.
		assert.deepEqual(await page.eval(`${all(".auto")}.map((button) => button.getAttribute("aria-pressed"))`), demos.map(() => "true"));
		for (const demo of demos) await page.click(`[data-demo="${demo}"] .auto`);
		assert.deepEqual(await page.eval(`${all(".auto")}.map((button) => button.getAttribute("aria-pressed"))`), demos.map(() => "false"));
		for (const demo of demos) await settled(demo);

		// Bars: from the server, the most first; another morning glides them, sorted still, each slid to
		// its place; a kind not seen shrinks into the axis, and is gone once it has.
		const heights = () => page.eval(`${all("[data-demo=chart-bar] .bar:not([inert]) rect")}.map((rect) => Number(rect.getAttribute("height")))`);
		const before = await heights();
		assert.ok(before.length >= 4, "a bar for each kind seen, from the server");
		assert.deepEqual(before, [...before].sort((a, b) => b - a), "the most first");
		// The bars going, at each change from the press on: how many transitions each one's rect plays.
		const goingNow = `${all("[data-demo=chart-bar] .bar[inert] rect")}.map((rect) => rect.getAnimations().length)`;
		let going = [];
		for (let i = 0; i < 6 && !going.length; i++) going = (await roll("chart-bar", { changes: goingNow })).changes.find((each) => each.length) ?? [];
		assert.ok(going.length > 0, "a kind not seen shrinks into the axis");
		assert.deepEqual(going, going.map(() => 1), "a bar going plays its transition out");
		await page.wait(`${all("[data-demo=chart-bar] .bar[inert]")}.length === 0`, 5000).catch(() => assert.fail("and then it is gone"));
		const sorted = await heights();
		assert.notDeepEqual(sorted, before, "other counts");
		assert.deepEqual(sorted, [...sorted].sort((a, b) => b - a), "the most first, still");
		const xs = await page.eval(`${all("[data-demo=chart-bar] .bar rect")}.map((rect) => Number(rect.getAttribute("x")))`);
		assert.deepEqual(xs, [...xs].sort((a, b) => a - b), "each bar slid to its place, left to right");
		assert.equal(await page.eval(`${all("[data-demo=chart-bar] .bar rect")}.every((rect) => rect instanceof SVGRectElement && rect.getBBox().height > 0)`), true, "a bar made in the browser is SVG, and drawn");

		// The line glides to another day's values, through the frames between: its shapes on the way.
		const shape = `document.querySelector("[data-demo=chart-line] path.line").getAttribute("d")`;
		const line = () => page.eval(shape);
		const day = await line();
		await roll("chart-line");
		assert.notEqual(await line(), day, "the line moves");
		// The hours along the bottom, one apart (LineChart.evenly), as the demo writes them; pointed at,
		// the hour nearest the pointer: its value over the plot, its hour on the axis, in the ticks' place.
		const across = `${all("[data-demo=chart-line] .ticks .across")}.map((tick) => tick.textContent)`;
		assert.deepEqual(await page.eval(across), ["0:00", "5:00", "10:00", "15:00", "20:00"]);
		await page.eval(`document.querySelector("[data-demo=chart-line] svg").scrollIntoView({ block: "center" })`);
		const plot = await page.eval(`(() => { const box = document.querySelector("[data-demo=chart-line] svg").getBoundingClientRect(); return { x: box.left, y: box.top, width: box.width, height: box.height }; })()`);
		await page.moveTo(plot.x + (plot.width * (48 + (572 * 14) / 23)) / 640, plot.y + plot.height / 2);
		await page.wait(`document.querySelector("[data-demo=chart-line] .spot").classList.contains("shown")`, 3000);
		assert.equal(await page.eval(`[...document.querySelectorAll("[data-demo=chart-line] .spot text")].at(-1).textContent`), "14:00");
		await page.wait(`getComputedStyle(document.querySelector("[data-demo=chart-line] .ticks .across")).opacity === "0"`, 3000);
		await page.moveTo(plot.x - 40, plot.y - 40);
		await page.wait(`!document.querySelector("[data-demo=chart-line] .spot").classList.contains("shown")`, 3000);

		// Slices: a slice keeps its colour; one whose language is gone shrinks to nothing, and goes.
		const slices = () => page.eval(`Object.fromEntries(${all("[data-demo=chart-donut] .slice")}.map((slice) => [slice.getAttribute("aria-label").split(":")[0], slice.dataset.slot]))`);
		const colours = await slices();
		assert.deepEqual(Object.keys(colours), ["Roc", "Zig", "Rust", "JavaScript", "CSS"], "a slice a language, from the server");
		// The legend's names and the slices drawn, at each change: when a name leaves the legend, its
		// slice is still drawn, to shrink from over the frames that follow (in one, on a machine whose
		// frames take 80 ms or more: Ease.share).
		const names = `${all("[data-demo=chart-donut] .legend li:not([inert]) .name")}.map((name) => name.textContent)`;
		const ring = `({ legend: ${names}, slices: ${all("[data-demo=chart-donut] .slice")}.length })`;
		let shrank = false;
		for (let i = 0; i < 8 && !shrank; i++) {
			const { changes: rings } = await roll("chart-donut", { changes: ring });
			const legend = await page.eval(names);
			if (!legend.includes("CSS")) {
				const left = rings.find((each) => !each.legend.includes("CSS"));
				assert.equal(left.slices, 5, "the slice going is still there as its name leaves the legend, to shrink");
				assert.equal(await page.eval(`${all("[data-demo=chart-donut] .slice")}.length`), 4, "and then it is gone");
				shrank = true;
			}
			for (const [language, slot] of Object.entries(await slices())) assert.equal(slot, colours[language], `${language} keeps its colour`);
		}
		assert.ok(shrank, "a project without CSS");
		assert.match(await text(page, "[data-demo=chart-donut] .big"), /^\d+(\.\d)?k?$/, "the total in the middle");

		// Dots: another catch moves them, a dot for each bird caught.
		const dots = () => page.eval(`${all("[data-demo=chart-scatter] .dot")}.map((dot) => dot.getAttribute("cx") + "," + dot.getAttribute("cy"))`);
		const caught = await dots();
		await roll("chart-scatter");
		assert.notDeepEqual(await dots(), caught, "the dots moved");
		assert.equal(await page.eval(`${all("[data-demo=chart-scatter] .dot")}.every((dot) => dot instanceof SVGCircleElement && dot.getBBox().width > 0)`), true, "a dot made in the browser is SVG, and drawn");

		// Stacked: a part for each source in each month, before and after another half-year.
		const parts = () => page.eval(`${all("[data-demo=chart-stacked] .part:not([inert])")}.length`);
		const months = () => page.eval(`${all("[data-demo=chart-stacked] .column:not([inert])")}.length`);
		assert.equal(await parts(), (await months()) * 3, "three parts a month, from the server");
		await roll("chart-stacked");
		assert.equal(await parts(), (await months()) * 3, "three parts a month, another half-year");

		// Stacked area: a band for each source, from the server, the legend saying the fortnight's in
		// shares that add up to 100; another fortnight glides the bands to it.
		const bands = () => page.eval(`${all("[data-demo=chart-area] path.band")}.map((band) => band.getAttribute("d"))`);
		assert.deepEqual(await page.eval(`${all("[data-demo=chart-area] .legend .name")}.map((name) => name.textContent)`), ["Search", "Social", "Email"]);
		assert.equal(await page.eval(`${all("[data-demo=chart-area] .legend .share")}.reduce((sum, share) => sum + parseInt(share.textContent), 0)`), 100, "the fortnight's shares add up to 100");
		const fortnight = await bands();
		assert.equal(fortnight.length, 3, "a band a source");
		await roll("chart-area");
		assert.notDeepEqual(await bands(), fortnight, "the bands moved");

		// Multi-line: a line for each shop, the newest stopping at its twelfth day; another month glides
		// them to it. Pointed past its end, it says nothing and has no dot.
		const lines = () => page.eval(`${all("[data-demo=chart-lines] path.line")}.map((line) => line.getAttribute("d"))`);
		assert.deepEqual(await page.eval(`${all("[data-demo=chart-lines] .legend .name")}.map((name) => name.textContent)`), ["High Street", "Station", "Riverside"]);
		const month = await lines();
		assert.equal(month.length, 3, "a line a shop");
		assert.deepEqual(
			month.map((d) => d.match(/[MLC]/g)?.length ?? 0),
			[31, 31, 13],
			"the newest shop's line stops at its last day",
		);
		await roll("chart-lines");
		assert.notDeepEqual(await lines(), month, "the lines moved");
		await page.eval(`document.querySelector("[data-demo=chart-lines] svg").scrollIntoView({ block: "center" })`);
		const lastDay = await page.eval(`(() => { const box = document.querySelector("[data-demo=chart-lines] .strips").getBoundingClientRect(); return { x: box.right - 2, y: box.top + box.height / 2 }; })()`);
		await page.moveTo(lastDay.x, lastDay.y);
		await page.wait(`document.querySelector("[data-demo=chart-lines] .spot").classList.contains("shown")`, 3000).catch(() => assert.fail("the last day, pointed at"));
		assert.deepEqual(
			await page.eval(`${all("[data-demo=chart-lines] .legend .amount")}.map((amount) => amount.textContent !== "")`),
			[true, true, false],
			"the newest shop says nothing of day 30",
		);
		assert.deepEqual(await page.eval(`${all("[data-demo=chart-lines] .spot .dot")}.map((dot) => dot.classList.contains("none"))`), [false, false, true], "nor has a dot there");
		await page.moveTo(1, 1);

		// Sparklines glide to another day.
		const sparks = () => page.eval(`${all("[data-demo=chart-sparkline] .sparkline .line")}.map((line) => line.getAttribute("d"))`);
		const spark = await sparks();
		assert.equal(spark.length, 3, "a line a tile");
		await roll("chart-sparkline");
		assert.notDeepEqual(await sparks(), spark, "the lines moved");

		// The heatmap's cells take another week's strengths, and the browser fades them: no frames.
		const strengths = () => page.eval(`${all("[data-demo=chart-heatmap] rect.cell")}.map((cell) => cell.style.getPropertyValue("--strength"))`);
		const week = await strengths();
		assert.equal(week.length, 7 * 24, "a cell an hour, a row a day");
		await page.click("[data-demo=chart-heatmap] .roll");
		assert.equal(await frames(page, "chart-heatmap", 300), 0, "no frames: a CSS transition");
		assert.notDeepEqual(await strengths(), week, "another week");

		// Looks: Blueprint outlines thin bars in monospace, Paper sets wide ones in a serif, and makes
		// the donut a pie, with no middle.
		const bar = () =>
			page.eval(`(() => {
			const rect = document.querySelector("[data-demo=chart-bar] .bar rect");
			return { width: Number(rect.getAttribute("width")), fill: getComputedStyle(rect).fillOpacity, font: getComputedStyle(rect.closest("svg")).fontFamily };
		})()`);
		const neon = await bar();
		await page.click("[data-demo=chart-bar] .looks button:nth-child(2)");
		assert.equal(await page.eval(`document.querySelector("[data-demo=chart-bar] .stage").dataset.look`), "blueprint");
		// The chart is kept (its padding is a prop, a getter: D-039), so its bars fade to the look's fill
		// (a CSS transition, 0.15 s) rather than being made anew in it.
		await page.wait(`getComputedStyle(document.querySelector("[data-demo=chart-bar] .bar rect")).fillOpacity === "0.2"`, 2000);
		const blueprint = await bar();
		assert.ok(blueprint.width < neon.width, "thinner bars");
		assert.equal(blueprint.fill, "0.2", "outlined, barely filled");
		assert.match(blueprint.font, /mono/i);
		await page.click("[data-demo=chart-bar] .looks button:nth-child(3)");
		const paper = await bar();
		assert.ok(paper.width > neon.width, "wider bars");
		assert.match(paper.font, /Georgia/);
		assert.equal(await page.eval(`getComputedStyle(document.querySelector("[data-demo=chart-donut] .middle")).display`), "inline", "a ring has a middle");
		await page.click("[data-demo=chart-donut] .looks button:nth-child(3)");
		assert.equal(await page.eval(`getComputedStyle(document.querySelector("[data-demo=chart-donut] .middle")).display`), "none", "a pie has none");

		// Auto again: a new day comes by itself, 3.3 seconds on.
		await page.click("[data-demo=chart-line] .auto");
		const now = await line();
		await page.wait(`${shape} !== ${JSON.stringify(now)}`, 10_000).catch(() => assert.fail("Auto gave the line another day"));
		await page.click("[data-demo=chart-line] .auto");
		assert.deepEqual(page.errors, []);
	});

	test("forms: the page shows what the schema says and the endpoint answers, and the demo checks as it is typed and on Send, asking nothing", async () => {
		const page = await open("/ecosystem/forms");
		// Rendered from the package as the site is built: the endpoint's refusal, read back, and each code's English.
		const cells = (table) => page.eval(`[...document.querySelectorAll("#${table} tbody tr")].map((row) => [...row.cells].map((cell) => cell.textContent.trim()))`);
		assert.deepEqual((await cells("forms-answer")).map(([field, code]) => `${field} ${code}`), ["name required", "email not_email", "age too_small", "password too_short", "confirm not_same", "terms unchecked"]);
		assert.deepEqual((await cells("forms-codes")).find(([code]) => code === "TooShort(8)"), ["TooShort(8)", "too_short (min: 8)", "Use at least 8 characters"]);
		assert.deepEqual((await cells("forms-regex")).at(-1).slice(2), ["no", "nowhere"], "the trap, a step per character");

		const issues = (name) => page.eval(`[...document.querySelectorAll("#field-${name}-issues li")].map((li) => li.textContent)`);
		const invalid = (name) => page.eval(`document.querySelector("#field-${name}").getAttribute("aria-invalid")`);
		const leave = (name) => page.eval(`document.querySelector("#field-${name}").blur()`);
		// The schema's attributes, on the inputs.
		assert.equal(await page.eval(`document.querySelector("#field-email").type`), "email");
		assert.equal(await page.eval(`document.querySelector("#field-password").type`), "password");
		assert.equal(await page.eval(`document.querySelector("#field-age").getAttribute("min")`), "18");
		// Typed, and not yet left: nothing said. Left: its issue, and the input says so. Typed on: gone.
		await page.type("#field-email", "ada@");
		assert.deepEqual(await issues("email"), []);
		await leave("email");
		await page.wait(`document.querySelector("#field-email").getAttribute("aria-invalid") === "true"`);
		assert.deepEqual(await issues("email"), ["Enter an email address, like name@example.com"]);
		assert.equal(await page.eval(`document.querySelector("#field-email").getAttribute("aria-describedby")`), "field-email-issues");
		await page.type("#field-email", "Example.com");
		await page.wait(`document.querySelector("#field-email").getAttribute("aria-invalid") === "false"`);
		assert.deepEqual(await issues("email"), []);
		// Send: every issue at its field, and in the summary; nothing read.
		await page.click('[data-demo="forms"] button[type="submit"]');
		await page.wait(`document.querySelector(".issue-summary") !== null`);
		assert.deepEqual(await issues("name"), ["Fill this in"]);
		assert.equal(await invalid("terms"), "true");
		assert.deepEqual(await page.eval(`[...document.querySelectorAll(".issue-summary a")].map((a) => a.getAttribute("href"))`), ["#field-name", "#field-age", "#field-password", "#field-confirm", "#field-terms"]);
		assert.equal(await text(page, ".issue-summary a"), "Name: Fill this in", "each link says which field it is about");
		assert.equal(await text(page, "[data-demo=forms] .read"), "");
		// The rest filled in, the passwords differing: the check across them, once both are there.
		await page.type("#field-name", "  Ada ");
		await page.type("#field-age", "36");
		await page.type("#field-password", "correct horse");
		await page.type("#field-confirm", "correct hose");
		await page.click("#field-terms");
		await page.wait(`document.querySelectorAll("#field-confirm-issues li").length === 1`);
		assert.deepEqual(await issues("confirm"), ["These don't match"]);
		await page.eval(`(() => { const input = document.querySelector("#field-confirm"); input.value = "correct horse"; input.dispatchEvent(new Event("input", { bubbles: true })); })()`);
		// Nothing wrong: the summary goes, and what the form reads shows, trimmed and lowercased.
		await page.wait(`document.querySelector(".issue-summary") === null`);
		assert.equal(await text(page, "[data-demo=forms] .read"), 'It reads: { name: "Ada", email: "ada@example.com", age: 36, terms: Bool.True, passwords: … }');
		assert.equal(await page.eval("location.pathname"), "/ecosystem/forms", "the page stays");
		assert.equal(await page.eval(`document.querySelector("#field-password").getAttribute("value") ?? ""`), "", "a password typed is never written into the page");
		// Start again (`reset!`): every field as it started (empty), nothing said, nothing read, and the
		// inputs the same ones, focus kept.
		await page.eval(`document.querySelector("#field-name").focus()`);
		await page.eval(`document.querySelector("#field-name").dataset.kept = "yes"`);
		await page.eval(`document.querySelector('[data-demo="forms"] .again').click()`);
		await page.wait(`document.querySelector("#field-name").value === ""`);
		assert.deepEqual(await page.eval(`["name", "email", "age", "password", "confirm"].map((name) => document.querySelector("#field-" + name).value)`), ["", "", "", "", ""]);
		assert.equal(await page.eval(`document.querySelector("#field-terms").checked`), false);
		assert.equal(await page.eval(`document.querySelectorAll('[data-demo="forms"] .issues li').length`), 0, "no issue shows");
		assert.equal(await invalid("name"), "false");
		assert.equal(await text(page, "[data-demo=forms] .read"), "");
		assert.equal(await page.eval(`document.querySelector("#field-name").dataset.kept ?? null`), "yes", "the same input");
		assert.deepEqual((await asked(page)).filter((path) => !loads().includes(path) && !isChunk(path)), [], "and asks for nothing");
		assert.deepEqual(page.errors, []);
	});

	test("guard: its tables are the package's answers, and its limit runs in the browser with a clock moved by hand", async () => {
		const page = await open("/ecosystem/guard");
		// Worked out by the package when the page was built.
		const prose = await page.eval("document.querySelector('main').innerText");
		assert.match(prose, /5\s+429, Retry-After: 7\s+429, Retry-After: 67/, "the sixth request at second 5, under each limit");
		assert.match(prose, /Hops\(1\)\s+198\.51\.100\.4/, "behind one proxy, the address it saw");
		assert.match(prose, /Hops\(2\)\s+6\.6\.6\.6/, "claiming two trusts what the client wrote");
		assert.match(prose, /content-security-policy: default-src 'self'; script-src 'self' 'wasm-unsafe-eval'/);

		// The live demo: 5 at once, then one every 12 seconds.
		const demo = "[data-demo=guard-limit]";
		const said = () => page.eval(`[...document.querySelectorAll("${demo} .answers li")].map((li) => (li.classList.contains("refused") ? "refused " : "") + li.textContent.replace(/\\s+/g, " ").trim())`);
		for (let i = 0; i < 6; i++) await page.click(`${demo} .send`);
		const sixth = await said();
		assert.equal(sixth[0], "refused Second 0 429 Too Many Requests, Retry-After: 12", "the sixth is refused");
		assert.equal(sixth[1], "Second 0 200 OK, RateLimit-Remaining: 0", "the fifth was the last");
		await page.click(`${demo} .actions button:nth-child(3)`);
		await page.click(`${demo} .send`);
		assert.equal((await said())[0], "Second 12 200 OK, RateLimit-Remaining: 0", "a token back after 12 seconds");
		// A sliding window starts again, and lets nothing more through until the five weigh less.
		await page.click(`${demo} .kinds button:nth-child(2)`);
		assert.deepEqual(await said(), [], "switching starts again");
		assert.equal(await text(page, `${demo} .clock`), "Second 0 · 5 a minute");
		for (let i = 0; i < 6; i++) await page.click(`${demo} .send`);
		assert.equal((await said())[0], "refused Second 0 429 Too Many Requests, Retry-After: 72");
		await page.click(`${demo} .actions button:nth-child(4)`);
		await page.click(`${demo} .send`);
		assert.equal((await said())[0], "refused Second 60 429 Too Many Requests, Retry-After: 12", "a minute on, last minute's five still weigh");
		assert.equal(await page.eval(`document.querySelectorAll("${demo} .answers li").length`), 6, "the last six answers, no more");
		assert.deepEqual(page.errors, []);
	});

	test("feature flags: who has a flag on, and <Flagged>, are the package's answers", async () => {
		const page = await open("/ecosystem/flags");
		// Worked out by the package when the page was built.
		const prose = await page.eval("document.querySelector('main').innerText");
		assert.match(prose, /jo\s+8\s+on\s+on/, "jo falls in the quarter");
		assert.match(prose, /cy\s+35\s+off\s+on/, "cy doesn't, but has it in development");
		assert.match(prose, /The new checkout, for ada[\s\S]*The old checkout, for cy/, "<Flagged>, rendered for each");
		assert.deepEqual(page.errors, []);
	});

	test("intl: the picker writes the demo again in the language picked (right to left in Arabic), and n changes every line", async () => {
		const page = await open("/ecosystem/intl");
		const demo = "[data-demo=intl]";
		const said = () => page.eval(`[...document.querySelectorAll("${demo} dd")].map((dd) => dd.textContent)`);
		const pick = async (tag) => {
			await page.eval(`(() => { const select = document.querySelector("${demo} select.language"); select.value = ${JSON.stringify(tag)}; select.dispatchEvent(new Event("input", { bubbles: true })); })()`);
			await page.wait(`document.querySelector("${demo} dd").lang === ${JSON.stringify(tag)}`);
		};
		const press = async (button, times, n) => {
			for (let i = 0; i < times; i++) await page.click(`${demo} .${button}`);
			await page.wait(`document.querySelector("${demo} .count").textContent === "n = ${n}"`);
		};

		assert.deepEqual(await said(), ["3,703.5", "€59.97", "3 days ago", "Saturday, November 21, 2026"], "rendered in English");
		await pick("pl");
		assert.deepEqual(await said(), ["3703,5", "59,97\u00a0€", "3 dni temu", "sobota, 21 listopada 2026"], "in Polish, at once");
		await press("more", 2, 5);
		assert.equal((await said())[0], "6172,5");
		await pick("ar");
		assert.equal(await page.eval(`document.querySelector("${demo} dd").dir`), "rtl", "Arabic, right to left");
		assert.equal((await said())[2], "قبل 5 أيام");
		await pick("en");
		await press("fewer", 5, 0);
		assert.deepEqual(await said(), ["0", "€0.00", "today", "Saturday, November 21, 2026"]);
		assert.equal(await page.eval(`document.querySelector("${demo} .fewer").disabled`), true, "no fewer than none");
		// The rest of the page is written by the package as the site is built: the demo's message among it.
		const files = await page.eval(`[...document.querySelectorAll("table.files tbody tr")].map((row) => [...row.cells].map((cell) => cell.textContent))`);
		assert.equal(files.length, 8, "the message at eight counts");
		assert.deepEqual(files.find((row) => row[0] === "22"), ["22", "22 files", "22 Dateien", "22 pliki", "22 ملفًا", "22 件のファイル"]);
		assert.equal(files.find((row) => row[0] === "2")[4], "ملفان", "Arabic's dual");
		assert.equal(await page.eval(`document.querySelectorAll("table.locales tbody tr").length`), 20, "ten locales, twice");
		assert.equal(await page.eval(`document.querySelectorAll(".problems li").length`), 4, "the catalog's four problems");
		assert.deepEqual(page.errors, []);
	});

	test("markdown: its examples are rendered when the site is built: headings with ids, a table, tasks, a table of contents, raw HTML as text, a javascript: link pointing nowhere, posts from their frontmatter", async () => {
		const html = await (await fetch(`${site.url}/ecosystem/markdown`, { headers: { accept: "text/html" } })).text();
		// The first example: a heading with its id, a table's alignment, a tight task list.
		assert.ok(html.includes('<h3 id="a-morning-by-the-river">A morning by the river</h3>'), "a heading, its id from its text");
		assert.ok(html.includes('<th align="right">Seen</th>'), "a table's column, aligned as its delimiter row says");
		assert.ok(html.includes('<li class="task"><input type="checkbox" checked disabled> Binoculars</li>'), "a done task, in a tight list");
		// The table of contents: each heading a link to its id, a reading time.
		for (const id of ["before-you-go", "what-to-bring", "on-the-path", "afterwards"]) {
			assert.ok(html.includes(`href="#${id}"`) && html.includes(`id="${id}"`), `the contents link to #${id}, and it is there`);
		}
		assert.match(html, /\d+ min read · \d+ words/);
		// The hooks: an anchor after a heading, a code block drawn by the site's <Code>, a link to another site in a new tab.
		assert.ok(html.includes('href="#counting-what-you-see" aria-label="Link to this section">#</a>'), "the heading hook's anchor");
		assert.match(html, /<figure class="code[^"]*">\s*<figcaption[^>]*>roc<\/figcaption>/, "the code hook's <Code>, titled with the block's language");
		assert.ok(html.includes('href="https://www.roc-lang.org" target="_blank" rel="noopener"'), "the link hook");
		// Safety: the script as text, never as a script; the javascript: link replaced.
		assert.ok(html.includes("&lt;script&gt;alert(&quot;hello&quot;)&lt;/script&gt;"), "raw HTML shown as text");
		assert.equal(html.includes('<script>alert("hello")'), false, "never as a script");
		assert.ok(html.includes('href="about:invalid#rocx-unsafe-url"'), "the javascript: link points nowhere");
		// The collection: each post's title and tags from its frontmatter; the draft says so.
		assert.ok(html.includes("The heron on the far bank"), "a post's title, from its frontmatter");
		assert.match(html, /2026-11-21 · 1 min · birds, garden · draft/, "a draft's date, reading time and tags");
		// Rendered on the server alone: the browser's copy of the page has none of it (it is all in
		// <NoHydration>), and the page hydrates strictly around what the server rendered.
		assert.doesNotMatch(readFileSync(join(out, "client", "Generated", "Route_EcosystemMarkdownPage.roc"), "utf8"), /Markdown(Demo|Toc|Hooks|Safety|Posts)/);
		const page = await open("/ecosystem/markdown");
		assert.equal(await page.eval("document.querySelectorAll('.markdown').length"), 5);
		assert.deepEqual(page.errors, []);
	});

	test("mcp: the page shows what its server answered as the site was built, in both eras, and nothing on it hydrates", async () => {
		const page = await open("/ecosystem/mcp");
		const exchanges = await page.eval(`[...document.querySelectorAll(".mcp-exchange")].map((exchange) => {
		const [request, answer] = [...exchange.querySelectorAll("figure.code pre")].map((pre) => [...pre.querySelectorAll(".line")].map((line) => line.textContent).join("\\n"));
		return { title: exchange.querySelector("summary").textContent.trim(), request, answer, open: exchange.open };
	})`);
		assert.equal(exchanges.length, 10);
		assert.deepEqual(exchanges.map((exchange) => exchange.open), [true, ...Array(9).fill(false)], "the first one open");
		const answer = (title) => exchanges.find((exchange) => exchange.title.startsWith(title))?.answer ?? "";
		assert.match(answer("An earlier client"), /^200\n[\s\S]*"protocolVersion": "2025-11-25"/);
		assert.match(answer("A current client"), /^200\n[\s\S]*"resultType": "complete"[\s\S]*"supportedVersions": \[\n\s*"2026-07-28"/);
		assert.match(answer("The tools"), /"name": "convert"[\s\S]*"readOnlyHint": true/);
		assert.match(answer("A tool, called"), /"structuredContent": \{\n\s*"fahrenheit": 98\.6/);
		assert.match(answer("A refusal"), /below absolute zero[\s\S]*"isError": true/);
		assert.match(answer("So do arguments"), /Invalid arguments for convert[\s\S]*"isError": true/);
		assert.match(answer("A resource a template"), /"text": "78\.4 °C"/);
		assert.match(answer("One no template has"), /"code": -32602,\n\s*"message": "Resource not found"/);
		assert.match(answer("A prompt"), /Explain the Kelvin scale/);
		assert.match(answer("Nothing is pushed"), /^405\n\nMCP is asked by POST here, not GET$/);
		assert.match(exchanges[3].request, /^POST \/mcp\n[\s\S]*mcp-method: tools\/call\nmcp-name: convert\n\n\{/, "a current request's headers repeat its method and its tool");
		assert.equal(await page.eval("document.querySelectorAll('[data-demo]').length"), 0, "no demo: the page is text, and the build's answers");
		assert.deepEqual(page.errors, []);
	});

	test("presence: the room in the browser joins, types and leaves at a press, Auto moves the cursors, and the samples come rendered", async () => {
		const page = await open("/ecosystem/presence");
		const demo = "[data-demo=presence]";
		const here = async () => Number((await text(page, `${demo} .here`)).split(" ")[0]);
		const typing = () => text(page, `${demo} .typing-indicator`);

		// The samples, rendered at build time: seven faces in four places, the last one "+4".
		assert.equal(await page.eval(`document.querySelectorAll(".sample .avatar-stack .avatar:not(.more)").length`), 3);
		assert.equal(await page.eval(`document.querySelector(".sample .avatar.more").getAttribute("aria-label")`), "and 4 more");
		assert.match(await text(page, ".sample .typing-indicator"), /^Ada Lovelace and Alan Turing are typing…$/);

		// Auto is on from the start; pressed, it stops, and the room changes only at a press.
		assert.equal(await page.eval(`document.querySelector("${demo} .auto").getAttribute("aria-pressed")`), "true");
		await page.click(`${demo} .auto`);
		assert.equal(await page.eval(`document.querySelector("${demo} .auto").getAttribute("aria-pressed")`), "false");
		while ((await here()) > 3) await page.click(`${demo} .leave`);
		while ((await here()) < 3) await page.click(`${demo} .join`);
		assert.equal(await here(), 3);
		const label = await page.eval(`document.querySelector("${demo} .avatar-stack").getAttribute("aria-label")`);
		await page.click(`${demo} .join`);
		assert.equal(await here(), 4, "someone joins");
		assert.notEqual(await page.eval(`document.querySelector("${demo} .avatar-stack").getAttribute("aria-label")`), label, "and the stack says so");

		// Someone types; the line runs out on its own, four seconds on.
		await page.click(`${demo} .type`);
		assert.match(await typing(), / typing…$/, "someone types");
		await page.wait(`document.querySelector("${demo} .typing-indicator").textContent.trim() === ""`, 6000);

		await page.click(`${demo} .leave`);
		assert.equal(await here(), 3, "someone leaves");
		while ((await here()) > 1) await page.click(`${demo} .leave`);
		assert.equal(await page.eval(`document.querySelector("${demo} .leave").disabled`), true, "you never leave");

		// Auto again, with three others here: a tick takes one away at most, and the others' cursors
		// wander over the note.
		for (let i = 0; i < 3; i++) await page.click(`${demo} .join`);
		assert.equal(await here(), 4);
		await page.click(`${demo} .auto`);
		await page.wait(`document.querySelectorAll("${demo} .cursor").length > 0`, 5000);
		await page.click(`${demo} .auto`);

		// Your own pointer over the note (D-055: on:pointermove.point, sent at most 20 times a second):
		// shown as the others see it, "You", where it stopped; gone when it leaves.
		const note = await page.eval(`(() => { const box = document.querySelector("${demo} .live-cursors").getBoundingClientRect(); return { x: box.left, y: box.top, width: box.width, height: box.height }; })()`);
		for (let step = 1; step <= 10; step++) await page.moveTo(note.x + (note.width * step) / 40, note.y + (note.height * step) / 40);
		const you = `[...document.querySelectorAll("${demo} .cursor")].find((cursor) => cursor.textContent.trim() === "You")`;
		// Where it stopped, a quarter of the way in, to the pixel: Gecko's pointer events are at whole
		// pixels, where Chromium's are at the fractions the pointer moved to.
		const near = (axis, size) => `Math.abs(parseFloat(${you}.style.getPropertyValue("--${axis}")) - 25) <= ${100 / size + 0.1}`;
		await page.wait(`${you} && ${near("x", note.width)}`, 3000);
		assert.equal(await page.eval(near("y", note.height)), true, await page.eval(`${you}.style.getPropertyValue("--y")`));
		// Off the note, above its left corner (in the viewport: WebDriver refuses a pointer outside it).
		await page.moveTo(Math.max(1, note.x - 10), Math.max(1, note.y - 10));
		await page.wait(`!${you}`, 3000);
		assert.deepEqual(page.errors, []);
	});

	test("QR codes: the demo's code follows what is typed and the level picked, says its version and size, and an empty code says the text is too long", async () => {
		const page = await open("/ecosystem/qr");
		const demo = "[data-demo=qr]";
		const said = () => page.eval(`document.querySelector("${demo} .qr-demo-said").textContent`);
		const svg = (attribute) => page.eval(`document.querySelector("${demo} svg.qr-code").getAttribute(${JSON.stringify(attribute)})`);
		const path = () => page.eval(`document.querySelector("${demo} path.qr-dark").getAttribute("d")`);
		const type = (text) => page.eval(`(() => { const input = document.querySelector("${demo} input"); input.value = ${JSON.stringify(text)}; input.dispatchEvent(new Event("input", { bubbles: true })); })()`);

		assert.equal(await said(), "Version 3: 29 × 29 modules, the text 40 of the 42 bytes it holds", "the page's address, at Medium");
		assert.equal(await svg("viewBox"), "0 0 37 37", "the code and its quiet zone");
		assert.equal(await svg("role"), "img");
		const first = await path();
		assert.match(first, /^M4 4h7v1h-7z/, "the top left finder's first row, after the quiet zone");
		await type("hi");
		await page.wait(`document.querySelector("${demo} svg.qr-code").getAttribute("viewBox") === "0 0 29 29"`);
		assert.equal(await said(), "Version 1: 21 × 21 modules, the text 2 of the 14 bytes it holds");
		assert.notEqual(await path(), first, "a new code");
		await page.click(`${demo} .high`);
		await page.wait(`document.querySelector("${demo} .qr-demo-said").textContent.includes("of the 7 bytes")`);
		assert.equal(await page.eval(`document.querySelector("${demo} .high").getAttribute("aria-pressed")`), "true");
		await type("x".repeat(1300));
		await page.wait(`document.querySelector("${demo} path.qr-dark").getAttribute("d") === ""`);
		assert.equal(await said(), "1300 bytes: more than a code holds at this level (1273)");
		assert.equal(await svg("aria-label"), "A QR code of the text: the text is too long for a QR code");
		await page.click(`${demo} .low`);
		await page.wait(`document.querySelector("${demo} .qr-demo-said").textContent.startsWith("Version 26")`);
		assert.equal(await svg("viewBox"), "0 0 129 129", "1,300 bytes at Low: version 26, 121 modules a side");
	});

	test("virtual lists: the demo renders only the rows that show, of a hundred thousand or a million, measured once it hydrates and again as it scrolls; the count's buttons change the list", async () => {
		const page = await open("/ecosystem/virtual");
		const demo = "[data-demo=virtual]";
		const shown = () => text(page, `${demo} .rows-demo-shown`);
		const rows = () => page.eval(`[...document.querySelectorAll("${demo} .rows-demo-row span:first-child")].map((span) => span.textContent)`);
		const scroll = (top) => page.eval(`document.querySelector("${demo} .rows-demo-list").scrollTop = ${top}`);

		// Measured: 358 pixels of 36-pixel rows show 10, and 4 more are rendered below.
		await page.wait(`document.querySelector("${demo} .rows-demo-shown").textContent.trim() === "Rows 1 to 14 of 100,000 are on the page"`);
		assert.deepEqual(await rows(), Array.from({ length: 14 }, (_, i) => String(i + 1)));

		// Half way down: those rows, and four more each side; none of the first.
		await scroll(36 * 50_000);
		await page.wait(`document.querySelector("${demo} .rows-demo-shown").textContent.trim().startsWith("Rows 49,997 to 50,014 ")`);
		const middle = await rows();
		assert.equal(middle[0], "49,997");
		assert.equal(middle.length, 18);
		assert.equal(await page.eval(`document.querySelector("${demo} .rows-demo-row span:last-child").textContent`), "2,499,700,009", "its square");

		// A million, scrolled to the end: the last row is a million, its square a trillion.
		await page.click(`${demo} .rows-demo-counts button:nth-child(3)`);
		assert.equal(await page.eval(`document.querySelector("${demo} .rows-demo-counts button:nth-child(3)").getAttribute("aria-pressed")`), "true");
		await scroll(36 * 1_000_000);
		await page.wait(`document.querySelector("${demo} .rows-demo-shown").textContent.trim().endsWith("to 1,000,000 of 1,000,000 are on the page")`);
		assert.deepEqual(await page.eval(`[...document.querySelectorAll("${demo} .rows-demo-row")].at(-1).textContent`), "1,000,0001,000,000,000,000");

		// A thousand: the list is shorter, and the box scrolls back within it.
		await page.click(`${demo} .rows-demo-counts button:nth-child(1)`);
		await page.wait(`document.querySelector("${demo} .rows-demo-shown").textContent.trim().endsWith("to 1,000 of 1,000 are on the page")`);
		assert.equal((await rows()).at(-1), "1,000");
		assert.ok((await rows()).length <= 18);
		assert.deepEqual(page.errors, []);
	});

	test("push: the button's states come from the package, and the notification demo shows what a server would send", async () => {
		const page = await open("/ecosystem/push");
		// The states table, rendered on the server by the package's PushState.
		const states = await page.eval(`[...document.querySelectorAll("table tbody tr")].filter((row) => row.cells[0].querySelector("code")?.textContent === "on").map((row) => row.cells[1].textContent)`);
		assert.equal(states.length, 1, "a row for on");
		assert.match(states[0], /^Turn notifications off\. Beside it: Notifications are on in this browser\.$/);
		// The demo: the JSON and its size, the headers, and what Push.notify! would say.
		const demo = (selector) => `[data-demo=push-compose] ${selector}`;
		const read = () => page.eval(`({ size: Number(document.querySelector("${demo(".size")}").textContent), json: document.querySelector("${demo(".json")}").textContent, headers: document.querySelector("${demo(".headers")}").textContent, refused: document.querySelector("${demo(".verdict")}").classList.contains("refused") })`);
		let now = await read();
		assert.equal(now.json, '{"title":"Your export is ready","body":"orders.csv, 3 MB","url":"/exports/17"}');
		assert.equal(now.size, Buffer.byteLength(now.json));
		assert.equal(now.headers, "TTL: 86400\nUrgency: normal");
		assert.equal(now.refused, false);
		await page.click(demo(".urgency button:nth-of-type(4)"));
		await page.click(demo(".ttl button:nth-of-type(1)"));
		await page.type(demo("label:nth-of-type(4) input"), "café");
		await page.type(demo("label:nth-of-type(5) input"), "order 17");
		now = await read();
		assert.equal(now.headers, "TTL: 0\nUrgency: high\nTopic: order 17");
		assert.equal(now.refused, true, "a topic with a space is refused");
		assert.ok(now.json.endsWith(',"tag":"café"}') && now.size === Buffer.byteLength(now.json), "the size is in bytes");
		await page.eval(`document.querySelector("${demo("label:nth-of-type(5) input")}").select()`);
		await page.type(demo("label:nth-of-type(5) input"), "order-17");
		assert.equal((await read()).refused, false);
		assert.equal(await page.eval(`document.querySelector("${demo(".urgency button:nth-of-type(4)")}").getAttribute("aria-pressed")`), "true");
		assert.deepEqual(page.errors, []);
	});

	test("navigation in place (D-040): every page reached from the one before, from the front page on, is the page a load renders, byte for byte outside the host's elements, its document fetched once and nothing asked again", async () => {
		await navigatesLikeLoads(site.url);
	});

	test("a demo used, then a navigation in place: the page's script says how long it took, and nothing throws (the runtime's own navigated notification reached a demo's watcher, ms.toFixed of an object)", async () => {
		const tab = await open("/");
		const before = await tab.eval(`document.querySelector('[data-demo="counter"] output').textContent`);
		await tab.click('[data-demo="counter"] button[aria-label="One more"]');
		await tab.wait(`document.querySelector('[data-demo="counter"] output').textContent !== ${JSON.stringify(before)}`);
		await tab.eval(`window.mark = "kept"`);
		await tab.click('main a[href="/syntax"]');
		await tab.wait(`location.pathname === "/syntax" && document.querySelector('[data-stat="ready"]')?.textContent.includes("in place")`);
		assert.equal(await tab.eval("window.mark"), "kept", "in place, no load");
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});

	test("page transitions: a navigation in place is a View Transition (<html data-rocx-transitions>, D-040), the bar and the sidebar held still (named) and the page fading out and in (site.css); on a narrow screen the sidebar, above the page, changes with it", async () => {
		const tab = await open("/components");
		// A laptop's width: the sidebar beside the page, sticky.
		await tab.setViewport({ width: 1280, height: 800 });
		const names = () => tab.eval("[document.querySelector('body > header.topbar'), document.querySelector('.frame > nav.sidebar')].map((element) => getComputedStyle(element).viewTransitionName)");
		assert.deepEqual(await names(), ["site-bar", "site-sidebar"]);
		// What each transition animates, once its pseudo-elements are there: each its element and its keyframes.
		await tab.eval(`window.transitions = []; const original = document.startViewTransition.bind(document); document.startViewTransition = (update) => { const transition = original(update); transition.ready.then(() => window.transitions.push(document.getAnimations().map((animation) => animation.effect.pseudoElement + " " + animation.animationName).sort())); return transition; }`);
		const next = await tab.eval("document.querySelector('.pager a.next').pathname");
		await tab.click(".pager a.next");
		await tab.wait(`location.pathname === ${JSON.stringify(next)} && window.transitions.length === 1`);
		const animated = await tab.eval("window.transitions[0]");
		for (const wanted of ["::view-transition-old(root) page-leave", "::view-transition-new(root) page-enter"]) assert.ok(animated.includes(wanted), `${wanted}: ${animated.join(", ")}`);
		for (const held of ["site-bar", "site-sidebar"]) assert.ok(animated.some((animation) => animation.startsWith(`::view-transition-group(${held})`)), `${held} held: ${animated.join(", ")}`);
		await tab.setViewport({ width: 600, height: 900 });
		assert.deepEqual(await names(), ["site-bar", "none"]);
		assert.deepEqual(tab.errors, []);
		assert.deepEqual(tab.console, []);
		await tab.close();
	});

	test("the bar says which rocx these docs describe (a release, or how many changes after one, D-187), and its link is the page of what changed since; a phone's bar has no room for it", async () => {
		const place = treePlace();
		const tab = await open("/");
		await tab.setViewport({ width: 1280, height: 800 });
		const stamp = () => tab.eval("(() => { const link = document.querySelector('body > header.topbar .version'); return { text: link.textContent.trim(), href: link.getAttribute('href'), shown: link.getClientRects().length > 0 }; })()");
		assert.deepEqual(await stamp(), { text: stampOf(place), href: "/changes", shown: true });
		await tab.click("body > header.topbar .version");
		await tab.wait(`location.pathname === "/changes" && document.title === "Changes · Roc Solid"`);
		if (place.release !== null && place.after > 0) {
			assert.equal(await text(tab, "main h1"), `What changed since rocx ${place.release}`);
			assert.equal(await tab.eval("document.querySelectorAll('main a[href*=\"/DECISIONS.md?plain=1#L\"]').length"), place.decisions, "each decision made since, linked to its line");
			// What an app may still have that rocx refuses now, each as rocx says it (its message cites
			// the decision); none right after a release, when nothing has gone since. A decision's own
			// line begins with its number.
			const gone = (await tab.eval("[...document.querySelectorAll('main ul.changes li')].map((li) => li.textContent.trim())")).filter((said) => !/^D-\d+\b/.test(said));
			assert.deepEqual(gone.filter((said) => !/\(D-\d+/.test(said)), [], "what to write instead, as rocx says it");
		}
		await tab.setViewport({ width: 600, height: 900 });
		assert.equal((await stamp()).shown, false);
		assert.deepEqual(tab.errors, []);
		assert.deepEqual(tab.console, []);
		await tab.close();
	});

	test("sqlite-vs-turso's results: a run count or the switch changes the table where the reader is, the page not taken back to the table's top (each input inside its label, in the bar that stays in sight)", async () => {
		const tab = await open("/examples/sqlite-vs-turso");
		await tab.setViewport({ width: 1280, height: 800 });
		// Down into the middle of the everyday table, its bar stuck below the site's.
		await tab.eval(`(() => { window.series = document.querySelector('input[name="everyday-runs"]').closest('.series'); const table = window.series.querySelector('.view.n10'); scrollTo(0, scrollY + table.getBoundingClientRect().top + table.offsetHeight / 2 - innerHeight / 2); })()`);
		const shown = () => tab.eval("[...window.series.querySelectorAll('.view')].filter((view) => getComputedStyle(view).display !== 'none').map((view) => [...view.classList].find((name) => /^n[0-9]+s?$/.test(name)))");
		const at = await tab.eval("scrollY");
		assert.ok(at > 500, `scrolled into the table: ${at}`);
		assert.deepEqual(await shown(), ["n10"], "ten runs, the first counted");
		// A click where the label is on the screen (tab.click would scroll it to the middle first).
		const press = async (selector) => {
			const { x, y } = await tab.eval(`(() => { const box = window.series.querySelector(${JSON.stringify(selector)}).getBoundingClientRect(); return { x: box.x + box.width / 2, y: box.y + box.height / 2 }; })()`);
			await tab.clickAt(x, y);
			await tab.eval("new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)))");
		};
		for (const [selector, view, focused] of [
			[".skip-label", "n10s", "skip"],
			[".buttons .l3", "n3s", "p3"],
			[".skip-label", "n3", "skip"],
			[".buttons .l1", "n1", "p1"],
			[".buttons .l10", "n10", "p10"],
		]) {
			await press(selector);
			assert.deepEqual(await shown(), [view], `${selector}: its table`);
			assert.equal(await tab.eval("scrollY"), at, `${selector}: the page where it was`);
			assert.equal(await tab.eval(`document.activeElement.classList.contains(${JSON.stringify(focused)})`), true, `${selector}: its input focused, for the keyboard`);
		}
		assert.deepEqual(tab.errors, []);
		assert.deepEqual(tab.console, []);
		await tab.close();
	});
});

// A part's sidebar is its pages in groups, each under its heading (site/Ui/Nav.roc): the platform's,
// the ecosystem's and the examples' in several, rocx's in one named after the part.
test("the sidebar's groups: each part's pages under its headings, every page of the part in one, the pager going on from one group to the next, and the ecosystem's overview carding its packages by the same groups", { skip }, async () => {
	const html = async (route) => (await fetch(`${site.url}${route}`, { headers: { accept: "text/html" } })).text();
	const groups = (page) => {
		const sidebar = /<nav class="sidebar[ "][\s\S]*?<\/nav>/.exec(page)[0];
		return [...sidebar.matchAll(/<div class="group[ "][\s\S]*?<\/ul>/g)].map(([group]) => ({
			name: /<p class="title[ "][^>]*>(?:<!--[^>]*-->)*([^<]*)</.exec(group)?.[1] ?? "",
			pages: [...group.matchAll(/href="([^"]+)"/g)].map(([, href]) => href),
		}));
	};
	const platform = groups(await html("/platform/actors"));
	assert.deepEqual(platform, [
		{ name: "Overview", pages: ["/platform", "/platform/server", "/platform/http", "/platform/live"] },
		{ name: "State", pages: ["/platform/database", "/platform/actors", "/platform/kv"] },
		{ name: "Other", pages: ["/platform/settings", "/platform/crypto", "/platform/browser", "/platform/reference"] },
	]);
	const ecosystem = groups(await html("/ecosystem/charts"));
	assert.deepEqual(ecosystem.map((group) => group.name), ["", "Pages", "Server", "Tools", "Monitoring"], "the overview under no heading, then the packages by where they work");
	assert.deepEqual(ecosystem[0].pages, ["/ecosystem"]);
	assert.deepEqual(groups(await html("/syntax")).map((group) => group.name), ["rocx"]);
	const examples = groups(await html("/examples"));
	assert.deepEqual(examples, [
		{ name: "Start", pages: ["/examples", "/examples/hello"] },
		{ name: "Apps", pages: ["/examples/tasks", "/examples/journal", "/examples/board", "/examples/quiz", "/examples/uptime", "/examples/notes", "/examples/pomodoro", "/examples/plate", "/examples/rack"] },
		{ name: "Benchmarks", pages: ["/examples/echo", "/examples/sqlite-vs-turso", "/examples/checkboxes", "/examples/js-framework-benchmark"] },
	]);
	// Each page of a part is in its sidebar once, and the sidebar names no page that isn't there.
	for (const [home, part] of [["/platform", platform], ["/ecosystem", ecosystem], ["/examples", examples]]) {
		const listed = part.flatMap((group) => group.pages);
		assert.deepEqual([...listed].sort(), ROUTES.filter((route) => route === home || route.startsWith(`${home}/`)).sort(), `${home}: every page in one group`);
	}
	// The pager goes through the groups in order: the last of one, then the first of the next.
	assert.match(await html("/platform/live"), /<a class="next[ "][^>]*href="\/platform\/database"/);
	assert.match(await html("/platform/kv"), /<a class="next[ "][^>]*href="\/platform\/settings"/);
	assert.match(await html("/ecosystem"), /<a class="next[ "][^>]*href="\/ecosystem\/charts"/);
	assert.match(await html("/examples/plate"), /<a class="next[ "][^>]*href="\/examples\/rack"/);
	assert.match(await html("/examples/rack"), /<a class="next[ "][^>]*href="\/examples\/echo"/);
	// The ecosystem's overview: a heading for each group of packages, its cards under it.
	const overview = await html("/ecosystem");
	assert.deepEqual([...overview.matchAll(/<h3[^>]*>([^<]*)<\/h3>\s*<ul class="page-cards[ "]/g)].map(([, name]) => name), ["Pages", "Server", "Tools", "Monitoring"]);
	// The page that was "Settings and crypto" is two now.
	assert.equal((await fetch(`${site.url}/platform/secrets`, { headers: { accept: "text/html" } })).status, 404);
});




test("endpoint reads: what the demos read as the pages render is an endpoint's GET, answered over HTTP too, as JSON in its types", { skip }, async () => {
	const json = async (path, headers = {}) => {
		const answered = await fetch(`${site.url}${path}`, { headers: { accept: "application/json", ...headers } });
		assert.equal(answered.status, 200, path);
		assert.equal(answered.headers.get("content-type"), "application/json", path);
		return answered.json();
	};
	assert.equal(await json("/api/echo/hi%20there"), "Echo: hi there", "a param, decoded");
	assert.deepEqual((await json("/api/shelf")).map((thing) => thing.name), ["Roc bird sticker", "rocx mug", "Lambda pin"]);
	assert.equal(await json("/api/reader"), "Ada");
	assert.deepEqual((await json("/api/planner")).map((plan) => `${plan.id}:${plan.day}`), ["standup:mon", "notes:mon", "review:tue", "dentist:wed", "demo:thu", "groceries:thu"], "the planner's week, with no cookie");
	assert.match(await json("/api/facts"), /^client_brotli=/m, "the layout's data, at a path of its own: the facts the default middleware hands on");
	const calls = await json("/api/calls");
	assert.deepEqual(calls.asked.map(({ method, status }) => `${method} ${status}`), ["GET 200", "POST 200", "POST 400", "POST 400"], "the calls page's data, at its path under /api");
	assert.equal(calls.shouted, "ROCX, 4 bytes");
	assert.equal((await fetch(`${site.url}/api/members`, { headers: { accept: "application/json" } })).status, 401, "the members' data, behind the page's middleware");
	assert.deepEqual(await json("/api/members", { cookie: "member=Ada%20L" }), { member: "Ada L" });
	const posted = await fetch(`${site.url}/api/echo/hi`, { method: "POST", body: "{}" });
	assert.equal(posted.status, 405);
	assert.equal(posted.headers.get("allow"), "GET");
	assert.equal((await fetch(`${site.url}/rocx/call/Demos/Echo.echo`, { method: "POST", body: '"hi"' })).status, 404, "no server functions are left");
});

test("the browser's app is built from a copy of the site in which an endpoint is its method and URL", { skip }, () => {
	const api = readFileSync(join(out, "client", "Generated", "Api.roc"), "utf8");
	assert.match(api, /^\tget_echo_message = \|params\| Endpoint\.remote\(Get, "\/api\/echo\/\$\{Server\.encode_segment\(params\.message\)\}"\)$/m);
	assert.doesNotMatch(api, /^import (Api|Calls|Members)\w*Server$/m, "what the handlers do is gone");
	assert.doesNotMatch(readFileSync(join(dir, "rocx", "app.wasm")).toString("latin1"), /Echo: \$/, "and isn't in the wasm");
});




test("endpoints: a route's +server.rocx answers its methods over HTTP, as JSON, a refusal as its status", { skip }, async () => {
	const ask = async (method, path, body, headers = {}) => {
		const response = await fetch(`${site.url}${path}`, { method, body, headers });
		return { status: response.status, type: response.headers.get("content-type"), allow: response.headers.get("allow"), body: await response.text() };
	};
	const got = await ask("GET", "/api/shout/rocx");
	assert.equal(got.status, 200);
	assert.equal(got.type, "application/json");
	assert.deepEqual(JSON.parse(got.body), { word: "rocx", shouted: "ROCX", bytes: 4 });
	assert.deepEqual(JSON.parse((await ask("GET", `/api/shout/${encodeURIComponent("zażółć")}`)).body).shouted, "ZAżółć", "the param, decoded");
	const json = { "content-type": "application/json" };
	assert.deepEqual(await ask("POST", "/api/shout", '"hi"', json), { status: 200, type: "application/json", allow: null, body: '"HI"' });
	assert.deepEqual(await ask("POST", "/api/shout", '""', json), { status: 400, type: "text/plain; charset=utf-8", allow: null, body: "say something to shout" }, "a refusal, as its status");
	assert.equal((await ask("POST", "/api/shout", "{", json)).status, 400, "a body that isn't JSON");
	assert.equal((await ask("POST", "/api/shout", '"hi"')).status, 415, "JSON that doesn't say so (fetch sends text/plain) isn't read");
	const wrong = await ask("DELETE", "/api/shout");
	assert.equal(wrong.status, 405);
	assert.equal(wrong.allow, "POST");
	assert.equal((await ask("POST", "/api/shout", '"hi"', { origin: "https://elsewhere.example" })).status, 403, "from another site's page");
	assert.equal((await ask("GET", "/api/nothing")).status, 404);
});

test("endpoints: GET /openapi.json is their OpenAPI document, each schema its type's, written down or inferred", { skip }, async () => {
	const response = await fetch(`${site.url}/openapi.json`);
	assert.equal(response.status, 200);
	assert.equal(response.headers.get("content-type"), "application/json");
	const doc = await response.json();
	assert.equal(doc.openapi, "3.2.0");
	assert.deepEqual(Object.keys(doc.paths).sort(), ["/api/calls", "/api/count/{to}", "/api/echo/{message}", "/api/facts", "/api/members", "/api/members/join", "/api/members/leave", "/api/planner", "/api/planner/move", "/api/reader", "/api/shelf", "/api/shout", "/api/shout/{word}"]);
	const answer = (operation) => operation.responses["200"].content["application/json"].schema;
	const word = { type: "object", properties: { bytes: { type: "integer", minimum: 0 }, shouted: { type: "string" }, word: { type: "string" } }, required: ["bytes", "shouted", "word"] };
	assert.deepEqual(answer(doc.paths["/api/shout/{word}"].get), word, "a handler with no annotation: its inferred type");
	assert.deepEqual(doc.paths["/api/shout"].post.requestBody.content["application/json"].schema, { type: "string" });
	assert.deepEqual(doc.paths["/api/members/join"].post.requestBody.content["application/json"].schema, { type: "object", properties: { name: { type: "string" } }, required: ["name"] });
	// A body a form has is listed as a form's too (D-054): URL-encoded and multipart, the same schema.
	const joined = doc.paths["/api/members/join"].post.requestBody.content;
	assert.deepEqual(Object.keys(joined), ["application/json", "application/x-www-form-urlencoded", "multipart/form-data"]);
	assert.deepEqual(joined["application/x-www-form-urlencoded"].schema, joined["application/json"].schema);
	assert.deepEqual(Object.keys(doc.paths["/api/shout"].post.requestBody.content), ["application/json"], "a string isn't a form's body");
	assert.deepEqual(doc.paths["/api/count/{to}"].parameters, [{ name: "to", in: "path", required: true, schema: { type: "integer", minimum: 0 } }], "its param's type, U64 (D-092)");
	assert.deepEqual(doc.paths["/api/shout/{word}"].parameters, [{ name: "word", in: "path", required: true, schema: { type: "string" } }]);
	const events = doc.paths["/api/count/{to}"].get.responses["200"].content["text/event-stream"].itemSchema.oneOf;
	assert.deepEqual(events[0].properties.data.contentSchema.required, ["count", "of", "square"], "each event's data");
	assert.deepEqual(events[1].properties.event, { const: "end" });
	assert.match(doc.paths["/api/shout"].post.description, /what it is sent, shouted/, "the handler's comment");
	assert.equal(doc.paths["/api/shout"].post.summary, "What it is sent, shouted.", "its first sentence, the summary Swagger UI and Scalar list it by");
	assert.equal((await fetch(`${site.url}/openapi.json`, { method: "DELETE" })).status, 405);
	// The site serves a page to read it in too (`Page(Swagger)`): Swagger UI, pinned and checked, the
	// document beside it, and no validator.
	const page = await fetch(`${site.url}/openapi.html`);
	assert.equal(page.status, 200);
	assert.equal(page.headers.get("content-type"), "text/html; charset=utf-8");
	const html = await page.text();
	assert.match(html, /<script src="https:\/\/cdn\.jsdelivr\.net\/npm\/swagger-ui-dist@[0-9.]+\/swagger-ui-bundle\.js" integrity="sha384-[A-Za-z0-9+\/=]+" crossorigin="anonymous"><\/script>/);
	assert.match(html, /SwaggerUIBundle\(\{ url: "openapi\.json", dom_id: "#swagger-ui", validatorUrl: null \}\)/);
});

test("middleware: the site's default around every answer; a route's own guards it and hands on who is asking", { skip }, async () => {
	const ask = async (method, path, { body, headers = {} } = {}) => {
		const response = await fetch(`${site.url}${path}`, { method, body, headers, redirect: "manual" });
		return { status: response.status, location: response.headers.get("location"), cookie: response.headers.get("set-cookie"), sniff: response.headers.get("x-content-type-options"), body: await response.text() };
	};
	const html = { accept: "text/html" };
	// Not a member: a browser is sent to join, a script refused.
	assert.deepEqual([(await ask("GET", "/members", { headers: html })).status, (await ask("GET", "/members", { headers: html })).location], [303, "/members/join"]);
	const refused = await ask("GET", "/api/members", { headers: { accept: "application/json" } });
	assert.equal(refused.status, 401);
	assert.match(refused.body, /members only/);
	assert.equal(refused.sniff, "nosniff", "the default middleware's headers, on a refusal too");
	assert.equal((await ask("GET", "/members/join", { headers: html })).status, 200);
	// Joining: the form's POST sets the cookie and sends you on; a name that is only spaces is refused.
	const form = { "content-type": "application/x-www-form-urlencoded", origin: site.url };
	const joined = await ask("POST", "/api/members/join", { body: "name=Ada+L", headers: form });
	assert.deepEqual([joined.status, joined.location], [303, "/members"]);
	assert.match(joined.cookie, /^member=Ada%20L; Path=\/; HttpOnly; SameSite=Lax/);
	assert.equal((await ask("POST", "/api/members/join", { body: "name=+", headers: form })).status, 400);
	assert.equal((await ask("POST", "/api/members/join", { body: "name=Eve", headers: { ...form, origin: "https://elsewhere.example" } })).status, 403, "the default middleware: another site's form");
	// A member: the page and the endpoint are given the name the middleware read.
	const member = { cookie: "member=Ada%20L" };
	const page = await ask("GET", "/members", { headers: { ...html, ...member } });
	assert.equal(page.status, 200);
	assert.match(page.body, /<h1[^>]*>Welcome, Ada L<\/h1>/);
	assert.deepEqual(JSON.parse((await ask("GET", "/api/members", { headers: member })).body), { member: "Ada L" });
	assert.equal((await ask("GET", "/members/join", { headers: { ...html, ...member } })).location, "/members", "a member isn't sent to join");
	const left = await ask("POST", "/api/members/leave", { headers: { ...form, ...member } });
	assert.deepEqual([left.status, left.location], [303, "/members/join"]);
	assert.match(left.cookie, /^member=; Path=\/; Max-Age=0; HttpOnly; SameSite=Lax/);
});


test("middleware, in the server built with --opt=speed as the site ships: every step of each chain runs, and every guarded route refuses", { skip }, async () => {
	// The site's chains: its default (same_origin, then headers) around every request, and a route's
	// own inside it. This checks each step ran, in the optimized server every test here uses (a
	// compiler before the pin's once dropped the last of three effectful closures composed with
	// `then` under --opt=speed).
	assert.equal(process.env.ROC_OPT ?? "speed", "speed", "the site's server is built with --opt=speed");
	const headersOf = (response) => ({ sniff: response.headers.get("x-content-type-options"), referrer: response.headers.get("referrer-policy") });
	const both = { sniff: "nosniff", referrer: "same-origin" };
	for (const path of ["/", "/api/shout/rocx", "/nowhere", "/openapi.json"]) assert.deepEqual(headersOf(await fetch(`${site.url}${path}`)), both, `${path}: the default's last step`);
	const elsewhere = await fetch(`${site.url}/api/shout`, { method: "POST", body: '"hi"', headers: { "content-type": "application/json", origin: "https://elsewhere.example" } });
	assert.equal(elsewhere.status, 403, "its first step: another site's page is refused, before the second");
	// An endpoint behind the default alone: given the context it hands on (the build's facts).
	const facts = await fetch(`${site.url}/api/facts`, { headers: { accept: "application/json" } });
	assert.equal(facts.status, 200);
	assert.match(await facts.json(), /^client_brotli=/m);
	assert.deepEqual(headersOf(facts), both);
	// The members' page and its endpoint: behind the route's middleware too.
	const refused = await fetch(`${site.url}/api/members`, { headers: { accept: "application/json" } });
	assert.equal(refused.status, 401, "GET /api/members, without the cookie");
	assert.deepEqual(headersOf(refused), both, "GET /api/members: the default's steps around the route's");
	const member = await fetch(`${site.url}/api/members`, { headers: { accept: "application/json", cookie: "member=Ada%20L" } });
	assert.equal(member.status, 200);
	assert.deepEqual(await member.json(), { member: "Ada L" }, "the name the route's middleware handed on");
	assert.deepEqual(headersOf(member), both);
	// The page reads it as it renders, with the page's cookie: the same name.
	const page = await (await fetch(`${site.url}/members`, { headers: { accept: "text/html", cookie: "member=Ada%20L" } })).text();
	assert.match(page, /Welcome, Ada L/);
	const sent = await fetch(`${site.url}/members/join`, { headers: { accept: "text/html", cookie: "member=Ada%20L" }, redirect: "manual" });
	assert.deepEqual([sent.status, sent.headers.get("location")], [303, "/members"], "the joining page's own: a member is sent on");
});

test("events: an endpoint streams them as it makes them, and lets go of a page that goes", { skip }, async () => {
	const listen = (path) => fetch(`${site.url}${path}`, { headers: { accept: "text/event-stream" } });
	const started = performance.now();
	const response = await listen("/api/count/3");
	assert.equal(response.status, 200);
	assert.equal(response.headers.get("content-type"), "text/event-stream");
	const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
	const first = await reader.read();
	assert.equal(first.value, 'data: {"count":1,"of":3,"square":1}\n\n', "the first event, sent before the rest is made");
	let rest = "";
	for (let read = await reader.read(); !read.done; read = await reader.read()) rest += read.value;
	assert.equal(rest, 'data: {"count":2,"of":3,"square":4}\n\ndata: {"count":3,"of":3,"square":9}\n\nevent: end\ndata: \n\n');
	assert.ok(performance.now() - started >= 850, "300 ms apart, the end after the last");
	const refused = await listen("/api/count/21");
	assert.equal(refused.status, 400);
	assert.equal(await refused.text(), "count to a number from 1 to 20");
	// Its param is a U64 (D-092): a part that isn't one is no route, a 404, and the handler never runs.
	const unread = await listen("/api/count/five");
	assert.equal(unread.status, 404);
	// A page that goes before the end: the server lets go of the stream, and keeps answering.
	const gone = new AbortController();
	const cut = await fetch(`${site.url}/api/count/20`, { headers: { accept: "text/event-stream" }, signal: gone.signal });
	await cut.body.getReader().read();
	gone.abort();
	assert.equal((await fetch(`${site.url}/api/shout/rocx`)).status, 200);
	// The count's component is code only: a copy of the site as files can't stream.
	assert.ok(!(await (await fetch(`${site.url}/calls`, { headers: { accept: "text/html" } })).text()).includes('class="count"'));
});








/** How many frames a demo ran in `ms` (the runtime's `frame`, as the page tells it: `rocx:frame`):
 * for a demo that should run none. One listener a page, counting the demo asked for last. */
async function frames(page, demo, ms) {
	await page.eval(`window.framed = 0; window.counted = ${JSON.stringify(demo)}; window.counting ??= (document.addEventListener("rocx:frame", (e) => { if (e.detail.demo === window.counted) window.framed++; }), true)`);
	await new Promise((resolve) => setTimeout(resolve, ms));
	return page.eval("window.framed");
}

/**
 * Until a demo has run `n` frames from now on (`rocx:frame`), however long the page's frames take
 * (a frame of Gecko's, drawn in software on a busy runner, can take 80 ms and more): `{ ran, drawn }`,
 * the frames it ran and the animation frames the page had meanwhile (a `requestAnimationFrame` of
 * the test's own, asked for again each frame, as the runtime's is), so a demo run more than once a
 * frame shows as `ran > drawn + 1`.
 */
async function framesUntil(page, demo, n) {
	await page.eval(`(() => {
		window.framing?.stop();
		const framing = { ran: 0, drawn: 0, on: true };
		const heard = (event) => { if (event.detail.demo === ${JSON.stringify(demo)}) framing.ran++; };
		const drawn = () => { if (framing.on) { framing.drawn++; requestAnimationFrame(drawn); } };
		document.addEventListener("rocx:frame", heard);
		requestAnimationFrame(drawn);
		framing.stop = () => { framing.on = false; document.removeEventListener("rocx:frame", heard); };
		window.framing = framing;
	})()`);
	try {
		await page.wait(`window.framing.ran >= ${n}`, 10_000);
	} catch (error) {
		throw new Error(`${demo}: ${await page.eval("window.framing.ran")} frames of ${n} (${error.message})`);
	}
	return page.eval("(() => { window.framing.stop(); return { ran: window.framing.ran, drawn: window.framing.drawn }; })()");
}





// The admin package (packages/admin): its page, /ecosystem/admin.
test("admin: its page shows the package's own pages, rendered with the page into sandboxed frames, and the statements a list runs", { skip }, async () => {
	const html = await (await fetch(`${site.url}/ecosystem/admin`)).text();
	assert.match(await (await fetch(`${site.url}/ecosystem`)).text(), /<ul class="page-cards[ "](?:(?!<\/ul>)[\s\S])*href="\/ecosystem\/admin"/, "a card on the ecosystem's overview");
	// All of it is the server's: nothing on the page hydrates, so it costs the wasm nothing.
	assert.deepEqual(html.split(/<!--nohydration(?::read)?-->[\s\S]*?<!--\/nohydration-->/).join("").match(/<iframe|<figure|<table/g), null, "every frame, listing and table is inside a <NoHydration>");
	const frames = [...html.matchAll(/<iframe\s[^>]*>/g)].map(([tag]) => tag);
	assert.equal(frames.length, 2, "the list of books, and a book's form");
	const decoded = (text) => text.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
	const [list, row] = frames.map((tag) => {
		assert.match(tag, /\ssandbox=""/, "sandboxed: no script runs, no form is sent, no link opens");
		return decoded(/\ssrcdoc="([^"]*)"/.exec(tag)[1]);
	});
	// The tree's own components (TablesList, RowPage), from the made-up catalog (site/Demos/AdminPreview.rocx), as a whole document.
	assert.match(list, /^<!doctype html>[\s\S]*<h1>Books\s*<\/h1>[\s\S]*1–6 of 6/);
	// A filter under each column's heading, one of them on; the check's values as a select.
	const filters = /<tr class="filter">([\s\S]*?)<\/tr>/.exec(list)?.[1] ?? "";
	assert.equal(filters.split("<td>").length - 1, 5, "id, title, author_id, state, price");
	assert.match(filters, /name="from.price" value="10"/, "a filter on");
	assert.match(filters, /<select name="f.state" aria-label="State"><option value="">any<\/option>\s*<option value="draft">draft<\/option><option value="published">published<\/option><option value="out of print">out of print<\/option><\/select>/, "the check's values, as a filter");
	assert.match(list, /<button class="btn" form="filters"><svg[^>]*>[\s\S]*?<\/svg>Filter<\/button>/);
	// In the consoles' look: the tables in its sidebar, this one marked; no panel of filters beside the rows.
	assert.match(list, /<aside class="side">[\s\S]*<a href="\/admin\/db\/books" aria-current="page">/);
	assert.doesNotMatch(list, /<aside>/, "no panel of filters beside the rows");
	assert.match(row, /<h1>A field guide to clouds<\/h1>/);
	assert.match(row, /Saved\./);
	assert.match(row, /<select[^>]*name="v.author_id"[\s\S]*Ines Hart/, "a foreign key, as a select of the rows it may name");
	// The statements Sql builds for a query, values only as parameters.
	assert.match(decoded(html), /"title" ilike \$1 or "blurb" ilike \$1\) and "state" = \$2 and "price" >= \$3::numeric[\s\S]*-- \$1 = '%cloud%', \$2 = 'published', \$3 = '10'/);
});










// The testing package's page (/ecosystem/testing), read with the package's own queries.
test("testing: the page shows its inbox, and what the package's queries answered as it rendered", { skip }, async () => {
	const { screen, within } = await import("../../packages/testing/dom.mjs");
	const response = await fetch(`${site.url}/ecosystem/testing`, { headers: { accept: "text/html" } });
	assert.equal(response.status, 200);
	const page = screen(await response.text());
	assert.equal(page.getByRole("heading", { level: 1 }).text, "Tests that read a page as a person does");
	const inbox = within(page.getByRole("region", { name: "Ada's inbox" }));
	assert.deepEqual(inbox.getAllByRole("link").map((link) => link.attr("href")), ["/mail/Lunch%3F", "/mail/Re%3A%20the%20plan"]);
	assert.equal(inbox.getByLabelText("To").attr("type"), "email");
	const answers = page.getAllByRole("table").find((table) => within(table).queryByRole("columnheader", { name: "Asked" }));
	assert.deepEqual(
		within(answers)
			.getAllByRole("row")
			.slice(1)
			.map((row) => within(row).getAllByRole("cell").map((cell) => cell.text)),
		[
			['page.get(Role("heading"))', `Ok the <h3>: "Ada's inbox"`],
			['page.get(Named("link", "Lunch?"))', 'Ok the <a>: "Lunch?"'],
			['page.get(Label("To"))', "Ok the <input>"],
			['page.get(TestId("unread"))', 'Ok the <p>: "2 unread"'],
			['page.get(Role("link"))', "TooMany 2 elements are a link"],
			['page.get(Named("button", "Send"))', 'NotFound nothing is a button named "Send"; the buttons here: "Write"'],
		],
	);
	assert.equal(page.getAllByText("site/Demos/TestingInbox.rocx").length, 2, "the component and its expects, each picked from the demo's file");
});




test("the static build is every page as the server answers it, and what the pages load", { skip }, async () => {
	for (const [route, file] of [...ROUTES.map((route) => [route, route === "/" ? "index.html" : `${route.slice(1)}/index.html`]), ["/404", "404.html"]]) {
		const answered = await (await fetch(`${site.url}${route}`, { headers: { accept: "text/html" } })).text();
		assert.equal(readFileSync(join(dir, file), "utf8"), answered, route);
	}
	for (const route of STATIC_GETS) {
		assert.equal(readFileSync(join(dir, route.slice(1)), "utf8"), await (await fetch(`${site.url}${route}`)).text(), route);
	}
	for (const asset of ["rocx/start.js", "rocx/app.wasm", `rocx/${basename(engineWasm())}`, "site.js"]) {
		assert.ok(readFileSync(join(dir, asset)).length > 0, asset);
	}
	// Which rocx the copy describes, in its pages as they were rendered (D-187), and the page it leads to.
	assert.equal(stampIn(readFileSync(join(dir, "index.html"), "utf8")), stampOf(treePlace()));
	assert.match(readFileSync(join(dir, "changes", "index.html"), "utf8"), /<h1[ >]/, "the page of changes, as a file");
	// The app's stylesheet, at the URL every page links: as the server answers it, which says the
	// browser may keep it for good (its name changes with it); start.js, named by nothing, is asked for again.
	const styles = await fetch(`${site.url}/rocx/${sheet}`);
	assert.deepEqual([styles.status, styles.headers.get("content-type"), styles.headers.get("cache-control")], [200, "text/css; charset=utf-8", "public, max-age=31536000, immutable"]);
	const css = await styles.text();
	assert.ok(css.length > 10_000, "every component's <style>");
	assert.equal(readFileSync(join(dir, "rocx", sheet), "utf8"), css, "copied into the static build");
	assert.deepEqual(readdirSync(join(dir, "rocx")).filter((name) => name.endsWith(".css")), [sheet], "and no other build's");
	assert.equal((await fetch(`${site.url}/rocx/start.js`)).headers.get("cache-control"), "no-cache");
	// With the version its pages name (D-148), start.js, the runtime and the wasm are kept a year.
	const version = /src="\/rocx\/start\.js\?v=([0-9a-f]{16})"/.exec(readFileSync(join(dir, "index.html"), "utf8"))?.[1];
	assert.ok(version, "the static copy's pages name the server's version");
	for (const file of ["start.js", "app.wasm"]) {
		assert.equal((await fetch(`${site.url}/rocx/${file}?v=${version}`)).headers.get("cache-control"), "public, max-age=31536000, immutable", file);
	}
	// The engine's too, by its name alone (D-279).
	assert.equal((await fetch(`${site.url}/rocx/${basename(engineWasm())}`)).headers.get("cache-control"), "public, max-age=31536000, immutable");
});

// The platform's reference (/platform/reference) is read from the platform's modules
// (rocx-cli/SiteReference.roc): every effect they expose is on it, and each has a doc comment to say there.

test("the platform reference: every effect the server platform exposes has a doc comment", () => {
	const missing = undocumented(platformReference());
	assert.deepEqual(missing, [], `effects with no \`##\` doc comment above them (write one, in the plain style of the others):\n${missing.join("\n")}`);
});

test("the platform reference: the page has every module the server platform exposes, and each effect's type and doc", { skip }, async () => {
	const html = await (await fetch(`${site.url}/platform/reference`, { headers: { accept: "text/html" } })).text();
	const entities = { amp: "&", lt: "<", gt: ">", quot: '"', "#39": "'", "#x27": "'" };
	const squeeze = (text) => text.replace(/\s+/g, " ").trim();
	// What HTML says, as text: its tags gone, its entities read.
	const plain = (part) => squeeze(part.replace(/<[^>]*>/g, "").replace(/&(amp|lt|gt|quot|#39|#x27);/g, (_, name) => entities[name]));
	// A doc's first block, as the page shows it: a paragraph's text, a list's first item, code.
	const opening = (doc) => {
		const [first] = blocks(doc);
		if (first.kind === "Sample") return first.code;
		return (first.kind === "Para" ? first.inlines : first.items[0]).map((piece) => piece.text).join("");
	};
	const missing = [];
	for (const module of platformReference()) {
		if (!html.includes(`id="${module.name}"`)) missing.push(`${module.name}: not on the page`);
		for (const effect of module.effects) {
			const name = `${module.name}.${effect.name}`;
			const at = html.indexOf(`id="${name}"`);
			if (at < 0) {
				missing.push(`${name}: not on the page`);
				continue;
			}
			const ends = ['<div class="effect', "<article", "</section"].map((tag) => html.indexOf(tag, at)).filter((end) => end > 0);
			const shown = plain(html.slice(at, Math.min(...ends)));
			if (!shown.includes(squeeze(`${name} : ${effect.type}`))) missing.push(`${name}: its type isn't shown`);
			if (!effect.doc || !shown.includes(squeeze(opening(effect.doc)).slice(0, 80))) missing.push(`${name}: its doc isn't shown`);
		}
	}
	assert.deepEqual(missing, [], `the reference page misses:\n${missing.join("\n")}`);
});

test("the examples' facts name every example app the repository has (`just example-apps` after adding one)", () => {
	const facts = JSON.parse(readFileSync(exampleFacts, "utf8"));
	assert.deepEqual(facts.examples.map((app) => app.name).sort(), exampleNames());
	for (const app of facts.examples) {
		if (app.wasm) assert.ok(app.wasm.brotli > 0 && app.wasm.brotli < app.wasm.gzip && app.wasm.gzip < app.wasm.bytes, `${app.name}'s sizes`);
	}
	// Echo's benchmark, on each of its endpoints: `just example-apps --bench`.
	assert.deepEqual(facts.bench?.variants?.map((variant) => variant.name), ["simple", "json"], "echo's benchmark, on both endpoints: `just example-apps --bench`");
	for (const variant of facts.bench.variants) assert.ok(variant.levels.length > 0 && variant.roc_us > 0, `echo (${variant.name})'s levels and Roc's time`);
});

test("the examples: an overview with a row for each app, and each app's page with its notes, numbers, screenshots, and echo's benchmark", { skip }, async () => {
	const page = async (path) => (await fetch(`${site.url}${path}`, { headers: { accept: "text/html" } })).text();
	const facts = JSON.parse(readFileSync(exampleFacts, "utf8"));
	const kb = (bytes) => `${(Math.round((bytes / 1024) * 10) / 10).toFixed(1)} KB`;
	// The screenshots site/AppNotes.roc names for each app (`shots: [{ file: "list", … }]`).
	const notes = readFileSync(join(root, "site", "AppNotes.roc"), "utf8");
	const named = (app) => {
		const block = notes.slice(notes.indexOf(`name: "${app}"`), notes.indexOf("\t\t},\n", notes.indexOf(`name: "${app}"`)));
		return [...block.matchAll(/file: "([^"]+)"/g)].map((match) => match[1]);
	};
	const overview = await page("/examples");
	assert.ok(!overview.includes("No notes yet"), "an app has no notes in site/AppNotes.roc");
	for (const app of facts.examples) {
		assert.match(overview, new RegExp(`<th[^>]*scope="row"><a[^>]* href="/examples/${app.name}">${app.title}</a></th>`), `${app.name}'s row`);
		const html = await page(`/examples/${app.name}`);
		assert.match(html, new RegExp(`<h1[^>]*>${app.title}</h1>`), `${app.name}'s page`);
		assert.ok(html.includes(`examples/${app.name}`), `${app.name}'s directory`);
		if (app.wasm) assert.ok(html.includes(kb(app.wasm.brotli)), `${app.name}'s wasm, ${kb(app.wasm.brotli)}`);
		// Every screenshot AppNotes names was taken (`just example-shots`), and is on the page.
		for (const file of named(app.name)) {
			assert.ok(existsSync(join(root, "site", "static", "shots", app.name, `${file}.webp`)), `${app.name}/${file}.webp: run \`just example-shots ${app.name}\``);
			assert.ok(html.includes(`src="/shots/${app.name}/${file}.webp"`), `${app.name}/${file} on its page`);
		}
	}
	const echo = await page("/examples/echo");
	for (const variant of facts.bench.variants) {
		assert.ok(echo.includes(`echo (${variant.name})`), `echo (${variant.name})'s part`);
		for (const level of variant.levels) assert.ok(echo.includes(level.rps.toLocaleString("en-US")), `echo (${variant.name}) at ${level.connections} connections`);
	}
	// What the benchmark sends: the string, and the order, laid out.
	assert.match(echo, /the body <code[^>]*>&quot;hello&quot;<\/code>/, "the string echo (simple) sends");
	assert.ok(echo.includes(JSON.parse(facts.bench.variants[1].body).id), "the order echo (json) sends");
	assert.ok(overview.includes(facts.measured), "when they were measured");
	// The sidebar lists them all, each page's own marked.
	const tasks = await page("/examples/tasks");
	for (const app of facts.examples) assert.ok(tasks.includes(`href="/examples/${app.name}"`), `the sidebar links ${app.name}`);
});


describe("the static build for GitHub Pages", { skip }, () => {
	// As example.github.io/rocx/ would serve it: the site's files under /rocx/, and nothing to answer a request.
	let host;
	let files;
	let pages;
	before(async () => {
		host = mkdtempSync(join(tmpdir(), "rocx-site-pages-"));
		files = join(host, "rocx");
		await prerender(files, { base: "/rocx/" });
		pages = await serve(host);
	});
	after(async () => {
		await pages?.close();
		if (host) rmSync(host, { recursive: true, force: true });
	});

	test("files alone, under /rocx/, each the page the browser's build renders, byte for byte outside its <NoHydration>s", async () => {
		const runtime = await Engine.load(renderWasm(), { over: renderEngine() });
		for (const route of [...ROUTES, "/404"]) {
			const html = readFileSync(join(files, route === "/404" ? "404.html" : pageFile(route)), "utf8");
			assert.deepEqual(html.match(/\s(?:href|src|action)="\/(?!rocx\/|\/)[^"]*"/g), null, `${route}: every URL under /rocx/`);
			assert.ok(html.slice(0, html.indexOf("</head>")).includes(sheetLink("/rocx/")), `${route}: the app's stylesheet under /rocx/ too`);
			// The file is what the browser's build renders (decision D), its URLs under the base too,
			// byte for byte outside its <NoHydration>s, from the answers and regions it has
			// (D-158: the build over the tests' engine, `renderWasm`).
			const answers = JSON.parse(/<script type="application\/json" class="rocx-answers">(.*?)<\/script>/.exec(html)[1]);
			const rendered = runtime.renderToString({ path: route, answers, regions: Engine.regionsOf(html), scripts: SCRIPTS, version: Engine.versionOf(html), page: Engine.pageOf(html), chunks: Engine.chunksOf(html), engineWasm: Engine.engineOf(html) }).html;
			assert.equal(outsideRegions(rendered, (part) => underBase(part, "/rocx/")), html, `${route}, as files`);
		}
		const styles = await fetch(`${pages.url}/rocx/rocx/${sheet}`);
		assert.deepEqual([styles.status, styles.headers.get("content-type")], [200, "text/css"], "the app's stylesheet, at the URL the pages link");
		assert.equal(stampIn(readFileSync(join(files, "index.html"), "utf8"), "/rocx/"), stampOf(treePlace()), "the bar's version, its link under the base");
		assert.equal(JSON.parse(readFileSync(join(files, "openapi.json"), "utf8")).openapi.slice(0, 2), "3.");
	});

	eachEngine("in a browser", { parallel: true }, (engine) => {
		let browser;
		const { open, navigatesLikeLoads } = tabs(() => browser, () => pages);
		before(async () => {
			browser = await launchEngine(engine);
		});
		after(async () => {
			await browser?.close();
		});

		test("every page hydrates strictly as files, and its demos work there: a sound, the lobby and the planner's move where no server answers, the calls; navigating in place", async () => {
			for (const route of ROUTES) {
				const page = await open(`/rocx${route}`, pages.url);
				assert.ok(await page.eval("getComputedStyle(document.body).fontFamily !== ''"), `${route}: its stylesheet`);
				if (route === "/") assert.equal(await page.eval("getComputedStyle(document.querySelector('.counter')).display"), "grid", "and the app's: the counter's <style>");
				assert.deepEqual(page.console, [], `${route} logged nothing`);
				assert.deepEqual(page.errors, [], `${route} threw nothing`);
				// (Its wasm's chunks, which its document names, are files of the copy, under the base.)
				const own = await chunksNamed(page, "/rocx/");
				assert.deepEqual((await asked(page)).filter((path) => isChunk(path, "/rocx/")).sort(), [...own].sort(), `${route}: the chunks its document names`);
				assert.deepEqual((await asked(page)).filter((path) => !loads("/rocx/").includes(path) && !own.includes(path) && path !== "/rocx/roc-bird.svg" && !path.startsWith("/rocx/shots/") && !path.startsWith("/rocx/playground-files/")), [], `${route}: asked for nothing else`);
			}
			// The playground, from the copy under /rocx/: its element, frame and compiler beside site.js.
			if (!noPlaygroundCompiler()) await usePlayground(await open("/rocx/playground", pages.url));
			// A sound, played from the copy under /rocx/: the player puts its URL under the base, and the
			// file is there.
			const snake = await open("/rocx/showcase", pages.url);
			await snake.eval(LISTEN);
			await snake.click(".board");
			await snake.wait("window.played.length === 1");
			assert.deepEqual(await snake.eval("window.played"), [["/rocx/sounds/start.wav", 1, 1]], "the sound under the base");
			assert.equal((await fetch(`${pages.url}/rocx/sounds/start.wav`)).status, 200, "and there, as a file");
			assert.equal((await fetch(`${pages.url}/rocx/rocx/plugins/audio/audio.js`)).status, 200, "the player, copied at its URL under the base");
			assert.deepEqual(snake.errors, []);
			// The lobby, asked once where no server answers channels: it says so.
			const live = await open("/rocx/platform/live", pages.url);
			await live.click("[data-demo=lobby] .join");
			await live.wait("document.querySelector('[data-demo=lobby] .state')?.textContent.startsWith('No lobby here')", 5000);
			await new Promise((resolve) => setTimeout(resolve, 300));
			assert.deepEqual((await asked(live)).filter((path) => path.startsWith("/rocx/rocx/live")).length, 1, "asked once");
			assert.ok(!(await asked(live)).some((path) => !path.startsWith("/rocx/")), "nothing outside /rocx/");
			assert.deepEqual(live.errors, []);
			// The planner's move, where no server answers it: shown at once, then back, saying why.
			const planner = await open("/rocx/components", pages.url);
			await planner.drag("[data-demo=planner] .day[data-day=mon] .plan:nth-child(2)", "[data-demo=planner] .day[data-day=tue]");
			await planner.wait("document.querySelector('[data-demo=planner] .refused span')?.textContent.startsWith('No server answers moves here')", 5000);
			assert.equal(await planner.eval("document.querySelectorAll('[data-demo=planner] .day[data-day=mon] .plan:not([inert])').length"), 2, "back on Monday");
			assert.deepEqual(planner.errors, []);
			const page = await open("/rocx/calls", pages.url);
			await page.click("form.echo > button:nth-of-type(3)");
			await page.wait("document.querySelector('form.echo output').textContent === 'Echo: this site, as files'");
			await page.click(".shout button:nth-of-type(3)");
			await page.wait("document.querySelector('.shout output').textContent === 'STATIC: 6 bytes'");
			const fetched = await asked(page);
			assert.ok(fetched.includes("/rocx/rocx/app.wasm") && fetched.includes("/rocx/api/shout/static"), fetched.join(" "));
			assert.ok(!fetched.some((path) => !path.startsWith("/rocx/")), "nothing outside /rocx/");
			assert.deepEqual(page.errors, []);
			// Navigating in place (D-040), as files under /rocx/: each page the file a load gets, the
			// URLs the runtime writes under the base as the file has them.
			await navigatesLikeLoads(pages.url, "/rocx");
		});
	});
});

/** `html` with `change` made to what is outside its `<NoHydration>`s (inside them, it is as it is). */
function outsideRegions(html, change) {
	return html
		.split(/(<!--nohydration(?::read)?-->[\s\S]*?<!--\/nohydration-->)/)
		.map((part, i) => (i % 2 ? part : change(part)))
		.join("");
}

/** The tests' engine, with its server mode, which the site's own leaves out: its bytes. */
let renderOver;
const renderEngine = () => (renderOver ??= readFileSync(webEngine({ render: true })));

/** The browser's half built again in one file, once: its bytes. */
let rendered;
const renderWasm = () => (rendered ??= readFileSync(buildWasm(browserProgram(join(out, "client")), join(dir, "render.wasm"))));

/** The browser's half cut by page (D-226), as `rocx build` cuts the site's own, once: main's bytes, a
 * chunk's by its name, and the manifest's lines. */
let cut;
function splitRenderWasm() {
	if (cut) return cut;
	const into = join(dir, "split");
	assert.ok(buildPagedWasm(browserProgram(join(out, "client")), into) > 0, "cut by page");
	cut = { main: readFileSync(join(into, "app.wasm")), bytes: (name) => readFileSync(join(into, `${name}.wasm`)), manifest: readFileSync(join(into, "pages.txt"), "utf8").split("\n").slice(0, -1) };
	return cut;
}

test("the render check (D-226): every page, rendered from main and its own chunks alone, is what the wasm in one file renders, byte for byte; a page loads main and at most three chunks", { skip }, async () => {
	// The same program built twice: in one file, and cut by page. Each page
	// is rendered by the cut one from main and the chunks the manifest gives its number, no other
	// instantiated: what it reaches that isn't there would trap, and what it writes is compared.
	const whole = await Engine.load(renderWasm(), { over: renderEngine() });
	const made = splitRenderWasm();
	const split = await Engine.load(made.main, { over: renderEngine(), chunks: { bytes: made.bytes } });
	const numbered = (readFileSync(join(root, "site", "Generated", "Root.roc"), "utf8").match(/^\t\t\tPage\w+(?:\(_\))? => \d+$/gm) ?? []).length;
	assert.equal(made.manifest.length, numbered, "a line of the manifest for each page the root numbers");
	// A chunk every page loads would be a second file for nothing: the planner puts it in main.
	const lines = made.manifest.map((line) => line.split(" ").filter(Boolean));
	assert.deepEqual(lines[0].filter((chunk) => lines.every((line) => line.includes(chunk))), [], "no chunk is on every page's line");
	const member = { cookie: "member=Ada%20L" };
	for (const [path, headers] of [...ROUTES.map((route) => [route, {}]), ["/nowhere", {}], ["/members", member]]) {
		const page = await nativePage(site.url, path, headers);
		const chunks = page.page === null ? null : made.manifest[page.page];
		assert.ok(chunks === null || chunks.split(" ").filter(Boolean).length <= 3, `${path}: ${chunks}`);
		const given = { path, headers: Object.entries(headers), answers: page.answers, regions: page.regions, scripts: SCRIPTS, version: page.version, page: page.page, chunks };
		assert.equal(split.renderToString(given).html, whole.renderToString(given).html, path);
		assert.equal(split.status, whole.status, `${path}: its status`);
	}
});

test("pages: the server renders each as the browser's build renders it, byte for byte outside its <NoHydration>s", { skip }, async () => {
	// The browser's build, rendering as a server would, from the answers the native page recorded,
	// with what the page has inside each <NoHydration> (decision D). A call the page didn't record
	// would be a failure: the two sides drifted. D-158: the browser's half built again on
	// the tests' engine, which has the server mode the one the site ships leaves out; both servers' writer is the engine's.
	const runtime = await Engine.load(renderWasm(), { over: renderEngine() });
	const member = { cookie: "member=Ada%20L" };
	for (const [path, headers] of [...ROUTES.map((route) => [route, {}]), ["/nowhere", {}], ["/members", member]]) {
		const page = await nativePage(site.url, path, headers);
		assert.deepEqual(page.scripts, SCRIPTS, `${path}: the audio plugin's script, before start.js`);
		const rendered = runtime.renderToString({ path, headers: Object.entries(headers), answers: page.answers, regions: page.regions, scripts: SCRIPTS, version: page.version, page: page.page, chunks: page.chunks, engineWasm: basename(engineWasm()) });
		assert.equal(rendered.html, page.html, path);
		assert.equal(runtime.status, page.status, `${path}: its status`);
	}
	// The prose is the server's alone: the docs' pages are mostly <NoHydration>.
	const showcase = await nativePage(site.url, "/showcase");
	assert.ok(showcase.regions.join("").length > showcase.html.length / 2, "the showcase's prose and listings, in its regions");
});

test("pages: rendering them again and again leaves nothing allocated", { skip }, async () => {
	const debugged = await startServer({}, ["--debug"]);
	try {
		const live = async () => Number(await (await fetch(`${debugged.url}/__rocx/allocations`)).text());
		await fetch(`${debugged.url}/components`);
		const settled = await live();
		for (let i = 0; i < 50; i++) await Promise.all(["/components", "/calls", "/showcase", "/"].map((path) => fetch(`${debugged.url}${path}`).then((answer) => answer.text())));
		assert.equal(await live(), settled);
	} finally {
		await debugged.stop();
	}
});

// The dev build's last: they build the site again, from Roc's dev backend, with the stories, over
// what the tests above use.

describe("the dev build (`just dev`)", { skip }, () => {
	/** The dev build's pages, as files, and where they are served. */
	let devDir;
	let devSite;
	after(async () => {
		await devSite?.close();
		if (devDir) rmSync(devDir, { recursive: true, force: true });
	});

	/** The rebuild, timed: how long it took, and how busy the machine was before and after it. */
	let rebuilt;
	before(async () => {
		const cores = cpus().length;
		const busy = () => loadavg()[0] / cores;
		const busyBefore = busy();
		const started = performance.now();
		const facts = await build({ dev: true, log: () => {} });
		rebuilt = { facts, took: performance.now() - started, busyBefore, busyAfter: busy(), cores };
		devDir = mkdtempSync(join(tmpdir(), "rocx-site-dev-"));
		await prerender(devDir);
		devSite = await serve(devDir);
	});

	test("rebuilds fast", (t) => {
		// Two seconds, on a machine with a core for each thing it runs. On a busier one (other builds,
		// other tests) each process gets a share of a core and the build takes longer by as much, and by
		// how much can't be read: the load average is a minute's, and lags a burst of builds (a run took
		// 3.6 s at loads of 13 to 23 on 10 cores, where its load allowed 3.1 s). So the rebuild is timed
		// only where the machine is quiet, a load under three quarters of a core each before and after
		// it, with half as much again for what load there is; on a busier one it is said, not checked.
		// (The build blocks this process, so the load can't be read while it runs.) A machine slower than
		// the ones this is measured on says so by ROCX_TIME_SCALE, which multiplies the limit: CI sets it
		// (.github/workflows/ci.yml; its runners' Roc caches start cold, in a VM: 4.4 s there). The
		// rebuild is the describe's `before`, so its pages are there for the browsers whatever it took.
		const { facts, took, busyBefore, busyAfter, cores } = rebuilt;
		const scale = Number(process.env.ROCX_TIME_SCALE) || 1;
		const limit = 2000 * scale * Math.max(1, 1.5 * busyBefore, 1.5 * busyAfter);
		const quiet = Math.max(busyBefore, busyAfter) < 0.75;
		t.diagnostic(`a dev rebuild took ${Math.round(took)} ms; load average ${(busyAfter * cores).toFixed(1)} on ${cores} cores; ${quiet ? `the limit ${Math.round(limit)} ms${scale === 1 ? "" : ` (ROCX_TIME_SCALE=${scale})`}` : "not checked: the machine is busy"}`);
		if (quiet) assert.ok(took < limit, `a rebuild while editing takes well under two seconds (${Math.round(limit)} ms on a machine this busy): it took ${Math.round(took)} ms`);
		assert.match(facts, /^dev=yes$/m);
	});

	eachEngine("in a browser", { parallel: true }, (engine) => {
		let browser;
		const { open } = tabs(() => browser, () => devSite);
		before(async () => {
			browser = await launchEngine(engine);
		});
		after(async () => {
			await browser?.close();
		});

		test("every page still wakes up and works", async () => {
			for (const route of ROUTES) {
				const page = await open(route, devSite.url);
				assert.deepEqual(page.console, [], `${route} logged nothing`);
				assert.deepEqual(page.errors, [], `${route} threw nothing`);
				assert.match(await page.eval("document.querySelector('.footer').textContent"), /A development build/);
			}
			const page = await open("/", devSite.url);
			await page.click('.counter [aria-label="One more"]');
			assert.equal(await text(page, ".counter output"), "4");
		});
	});
});

describe("stories: a dev build", { skip }, () => {
	/** The dev build's server. */
	let dev;
	after(async () => {
		await dev?.stop();
	});

	test("has the catalog, and each story in the site's frame; the site's own build has none", async () => {
		assert.equal((await fetch(`${site.url}/__rocx/stories`, { headers: { accept: "text/html" } })).status, 404, "the site as it is published has no stories");
		await build({ dev: true, log: () => {} });
		dev = await startServer({ dev: true });
		const catalog = await (await fetch(`${dev.url}/__rocx/stories`)).text();
		const stories = JSON.parse(/const STORIES = (\[.*\]);/.exec(catalog)[1]);
		const ids = stories.map((story) => story.id);
		for (const id of ["Ui/Callout/tip", "Ui/Code/roc", "Ui/Heading/section", "Demos/FormsDemo/empty", "Demos/FormsDemo/filled-in", "stories/Marks/together"]) {
			assert.ok(ids.includes(id), `the catalog has ${id}`);
		}
		for (const story of stories) {
			const answer = await fetch(`${dev.url}/__rocx/stories/${story.id}`, { headers: { accept: "text/html" } });
			assert.equal(answer.status, 200, story.id);
			const html = await answer.text();
			assert.match(html, /<div class="frame[^"]*\blanding\b/, `${story.id}: in the front page's frame`);
			// Before the page, nothing of the site's: the story is in <main>, and a story of the bar has one.
			assert.doesNotMatch(html.slice(0, html.indexOf('<main id="content"')), /class="topbar[ "]/, `${story.id}: and nothing around it`);
		}
		assert.equal((await fetch(`${dev.url}/__rocx/stories/Ui/Callout/nothing`)).status, 404);
		// The marks' sheet (stories/Marks.rocx), drawn by packages/admin's Look: the five marks' icons at
		// 96, 32 and 16 px and in two tab strips, and the three sidebars drawn with Look, light and dark.
		const marks = await (await fetch(`${dev.url}/__rocx/stories/stories/Marks/together`, { headers: { accept: "text/html" } })).text();
		assert.equal(marks.match(/<img [^>]*src="data:image\/svg\+xml,%3Csvg /g)?.length, 25, "the marks' icons");
		assert.equal(marks.match(/<iframe [^>]*srcdoc="/g)?.length, 6, "the sidebars, light and dark");
	});

	eachEngine("in a browser", { parallel: true }, (engine) => {
		let browser;
		const { strictTab } = tabs(() => browser, () => dev);
		before(async () => {
			browser = await launchEngine(engine);
		});
		after(async () => {
			await browser?.close();
		});

		test("a story's component wakes up and answers; side by side, every frame wakes up", async () => {
			// The forms demo's stories, empty and filled in: each wakes up, and Send shows the form's issues,
			// as on the forms page. One tab, as a person goes from one to the next: each page held open is
			// a stream (the dev server's reload) and one of the six connections a browser makes to a host.
			const tab = await strictTab();
			for (const id of ["Demos/FormsDemo/empty", "Demos/FormsDemo/filled-in"]) {
				await tab.goto(`${dev.url}/__rocx/stories/${id}`);
				await tab.wait(AWAKE);
				await tab.click('.forms-demo button[type="submit"]');
				await tab.wait(`document.querySelectorAll(".issue-summary a").length > 0`);
				assert.deepEqual(tab.errors, [], `${id} threw nothing`);
			}
			// Side by side, every frame loads and wakes up: only the catalog holds the dev server's stream.
			// The tokens' six stories and the catalog are seven pages at one host, past a browser's six
			// connections, had each frame held a stream of its own.
			const page = await browser.page();
			await page.goto(`${dev.url}/__rocx/stories#side/Ui/Tokens.rocx#Tokens`);
			await page.wait("document.querySelectorAll('.cell iframe').length === 6");
			await page.wait("[...document.querySelectorAll('.cell iframe')].every((frame) => frame.contentDocument?.documentElement.hasAttribute('data-hydrated'))", 15000);
			assert.deepEqual(await page.eval("[...document.querySelectorAll('.cell header a')].map((a) => a.textContent)"), ["Colours", "The gradient", "Glow", "Code colours", "Type", "Space and shape"]);
			assert.deepEqual(page.errors, [], "the catalog threw nothing");
		});
	});
});
