// `rocx build <dir> --static --out <out>` (D-073), end to end: test/static/app built and asked for its
// pages by rocx, written as files under a base (/base/), then served as plain files (nothing answers
// a request) and opened in each browser engine (Chromium, and Gecko), at a directory and at its
// index.html. rocx's own helpers (`page_file`, `under_base`, `links`, the arguments) are tested by
// its expects (rocx-cli/Static.roc), the HTTP client the CLI platform has for it by its unit tests
// (cli/host/src/http.rs), which `just test-engine` runs.
//
// Needs the toolchain (`just setup`: Roc, Rust for the server's host, Zig for the browser's) and
// the browsers (web/test/browser.mjs).
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, relative } from "node:path";
import { hasRust, roc, root, rocxBinary } from "./repo.mjs";
import { eachEngine, launchEngine } from "../web/test/browser.mjs";
import { serve } from "../web/test/serve.mjs";

let hasRoc = true;
try {
	roc();
} catch {
	hasRoc = false;
}
const skip = (!hasRoc && "no roc (run `just setup`, or set ROC)") || (!hasRust() && "no Rust (run `just setup`)");

const app = join(root, "test", "static", "app");

/** `rocx build` with `args`, from the repo: its exit code, stdout and stderr. The app is a SQLite one
 * (it names no database, D-105), so a Postgres DATABASE_URL in the environment isn't passed on. */
function rocx(...args) {
	const { DATABASE_URL: _postgres, ...env } = process.env;
	const ran = spawnSync(rocxBinary(), ["build", ...args], { cwd: root, env: { ...env, ROC: roc() }, encoding: "utf8" });
	return { status: ran.status, out: ran.stdout, err: ran.stderr };
}

/** Every file under `dir`, by its path there, sorted. */
function files(dir, at = "") {
	return readdirSync(join(dir, at), { withFileTypes: true })
		.flatMap((entry) => (entry.isDirectory() ? files(dir, join(at, entry.name)) : [join(at, entry.name)]))
		.sort();
}

let host;
let copy;
let built;
let site;

before(async () => {
	if (skip) return;
	host = mkdtempSync(join(tmpdir(), "rocx-static-"));
	copy = join(host, "base");
	// What the last copy had and this one doesn't is gone: the copy replaces the directory.
	mkdirSync(copy);
	writeFileSync(join(copy, "index.html"), "an older copy");
	writeFileSync(join(copy, "stale.txt"), "from an older copy");
	built = rocx("test/static/app", "--static", "--out", relative(root, copy), "--base", "/base/", "--route", "/tags/roc");
	site = await serve(host);
});

after(async () => {
	await site?.close();
	if (host) rmSync(host, { recursive: true, force: true });
});

test("rocx build --static: every page as a file under the base, what a link or a --route answers that isn't a page, 404.html, the app's static/ and rocx/; what the copy lacks said", { skip }, () => {
	assert.equal(built.status, 0, built.err);
	const said = built.err.trimEnd().split("\n");
	assert.match(said[0], /^  rocx build --static · app → \S+\/ · for \/base\/$/);
	assert.ok(said.some((line) => /^  ✓ pages rendered\s+\d+\.\d s$/.test(line)), built.err);
	assert.ok(said.some((line) => /^  \S+\/  4 pages and 6 files$/.test(line)), built.err);
	assert.deepEqual(
		said.filter((line) => line.startsWith("  ! ")),
		[
			"  ! a link on / to /gone answered 404: not in the copy",
			"  ! not in the copy, as only a server answers them: POST /api/notes",
			"  ! not in the copy, as a directory's middleware answers each request as it comes: /account",
			"  ! no page of /drafts/[id] was written: link to one from a page, or name it (--route /drafts/<id>)",
		],
	);
	const copies = files(copy).filter((file) => file.startsWith("rocx/images/"));
	// The app's wasm, cut by page (D-226: the app has several): main (rocx/app.wasm), the chunks,
	// each named by its bytes, and the manifest; each page's bootstrap names its page and the chunks
	// it loads, which are files of the copy.
	const chunks = files(copy).filter((file) => /^rocx\/chunk-[0-9a-f]{16}\.wasm$/.test(file));
	assert.ok(chunks.length > 0, "the wasm is split: a chunk at least");
	// The engine's wasm it runs over, named by its bytes too (D-279), which each page's <head> asks for.
	const engines = files(copy).filter((file) => /^rocx\/engine-[0-9a-f]{16}\.wasm$/.test(file));
	assert.equal(engines.length, 1, "one engine");
	assert.ok(readFileSync(join(copy, "index.html"), "utf8").includes(`<link data-rocx="preload" rel="preload" href="/base/${engines[0]}" as="fetch"`), "asked for by the page's <head>, with no version: its name is one");
	// The about page's photo, by its content's hash, which its markup writes the address of (D-281).
	const [photo] = files(copy).filter((file) => /^harbour-[0-9a-f]{16}\.jpg$/.test(file));
	assert.ok(photo, files(copy).join(" "));
	assert.deepEqual(files(copy).filter((file) => !copies.includes(file) && !chunks.includes(file)), ["404.html", "about/index.html", "api/hello", "blog/first-post/index.html", photo, "harbour.jpg", "index.html", "robots.txt", "rocx/app.wasm", ...engines, "rocx/files.txt", "rocx/pages.txt", "rocx/start.js", "tags/roc/index.html"]);
	const manifest = readFileSync(join(copy, "rocx/pages.txt"), "utf8").split("\n").slice(0, -1);
	for (const page of ["index.html", "about/index.html", "blog/first-post/index.html", "tags/roc/index.html"]) {
		const tag = /<script type="module" data-rocx[^>]* data-page="(\d+)" data-chunks="([^"]*)"(?: data-parts="([^"]*)")? src="\/base\/rocx\/start\.js/.exec(readFileSync(join(copy, page), "utf8"));
		assert.ok(tag, `${page}: its bootstrap names its page and its chunks`);
		// The manifest's line for its number: its chunks, then the <Lazy> parts it may show (D-254).
		const [own, parts = ""] = manifest[Number(tag[1])].split("|").map((each) => each.trim());
		assert.equal(tag[2], own, `${page}: the manifest's chunks for its number`);
		assert.equal(tag[3] ?? "", parts, `${page}: the manifest's parts for its number`);
		for (const name of [...own.split(" "), ...parts.split(" ").flatMap((part) => (part.split(":")[1] ?? "").split(","))].filter(Boolean)) assert.ok(chunks.includes(`rocx/${name}.wasm`), `${page}: ${name} is in the copy`);
	}
	// The about page's logbook, a <Lazy> part (D-254), has a chunk of its own, which the page names.
	assert.match(manifest.join("\n"), /\| [0-9a-f]{8}:chunk-[0-9a-f]{16}/, "a part and its chunk on a line");
	// A path no page has: its document names no page, and says the wasm is split, its page (the error
	// page, main's) loading no chunk (D-253), so the page side loads the next page's as it navigates.
	const lost = /<script type="module" data-rocx[^>]*src="\/base\/rocx\/start\.js/.exec(readFileSync(join(copy, "404.html"), "utf8"))?.[0] ?? "";
	assert.doesNotMatch(lost, /data-page/, "404.html names no page");
	assert.match(lost, / data-chunks="" /, "404.html says the wasm is split, with no chunks");
	// And it names every <Lazy> part of the build (D-254), as main's code (a layout, the error page)
	// may show any: each once, as the manifest names it.
	const everyPart = [...new Set(manifest.flatMap((line) => (line.split("|")[1] ?? "").trim().split(" ").filter(Boolean)))];
	assert.equal(/ data-parts="([^"]*)"/.exec(lost)?.[1], everyPart.join(" "), "404.html names every part");
	// The about page's photo (enhanced:src, D-125): its copies, made as the page rendered, under the base.
	assert.deepEqual(copies.map((file) => Number(/-(\d+)\.webp$/.exec(file)[1])).sort((a, b) => a - b), [160, 320, 640, 960, 1000]);
	const about = readFileSync(join(copy, "about/index.html"), "utf8");
	assert.match(about, /<img src="\/base\/harbour-[0-9a-f]{16}\.jpg" alt="A harbour" loading="lazy" decoding="async" srcset="\/base\/rocx\/images\/[0-9a-f]{16}-160\.webp 160w, \/base\/rocx\/images\/[0-9a-f]{16}-320\.webp 320w, [^"]*" sizes="100vw" width="1000" height="600">/);
	assert.equal(readFileSync(join(copy, "api/hello"), "utf8"), '"hello"', "the endpoint's answer, as it is");
	assert.match(readFileSync(join(copy, "tags/roc/index.html"), "utf8"), /<h1>Tag roc<\/h1>/);
	assert.match(readFileSync(join(copy, "404.html"), "utf8"), /404/);
	assert.ok(!existsSync(`${copy}.building`), "the copy made beside it is in its place");
	for (const page of files(copy).filter((file) => file.endsWith(".html"))) {
		const html = readFileSync(join(copy, page), "utf8");
		assert.deepEqual(html.match(/\s(?:href|src|action)="\/(?!base\/|\/)[^"]*"/g), null, `${page}: every URL under /base/`);
	}
	// The engine's page side as pages load it (start.js: web/engine.js, then web/start.js): with only
	// what the app's wasm reaches (D-087, rocx-cli/Shake.roc: this app drags nothing, so the touch
	// drags' code is gone), minified (D-075), the same tokens without comments and indentation
	// (rocx-cli/Minify.roc's expects test the tokenizer; the pages below run it).
	const shipped = readFileSync(join(copy, "rocx", "start.js"), "utf8");
	const source = readFileSync(join(root, "web", "engine.js"), "utf8");
	assert.ok(shipped.length < source.length * 0.7, `minified: ${shipped.length} bytes of ${source.length}`);
	assert.ok(!shipped.includes("/**") && !/^\s/m.test(shipped), "no comments, no indentation");
	assert.ok(shipped.includes("hydrateDocument(") && !shipped.includes("pointerDragStart("), "shaken: hydrating kept, touch drags gone");
	assert.match(readFileSync(join(copy, "index.html"), "utf8"), /<a href="\/base\/about">About<\/a>/);
	assert.match(readFileSync(join(copy, "index.html"), "utf8"), /<a href="https:\/\/www\.roc-lang\.org">Roc<\/a>/, "another site's link as it is");
});

/** A tab of `browser` that hydrates strictly (a page that isn't what the app renders throws) and
 * notes when it has (`rocx:ready`). */
async function tab(browser, path) {
	const page = await browser.page();
	await page.beforeEachDocument("window.rocxStrict = true; document.addEventListener('rocx:ready', () => { window.hydrated = true; });");
	await page.goto(`${site.url}${path}`);
	await page.wait("window.hydrated === true");
	return page;
}

eachEngine("rocx build --static: the copy in a browser", { skip, parallel: true }, (engine) => {
	let browser;
	before(async () => {
		browser = await launchEngine(engine);
	});
	after(async () => {
		await browser?.close();
	});

	test("as plain files under /base/, it hydrates at a directory and at its index.html; its counter counts, and its links go where the copy has their pages", async () => {
		for (const path of ["/base/", "/base/index.html", "/base/about/", "/base/about/index.html", "/base/blog/first-post/", "/base/tags/roc/index.html"]) {
			const page = await tab(browser, path);
			assert.deepEqual(page.errors, [], `${path} threw nothing`);
			assert.deepEqual(page.console, [], `${path} logged nothing`);
			await page.close();
		}
		const page = await tab(browser, "/base/index.html");
		await page.click("button");
		await page.wait("document.querySelector('button').textContent.includes('Clicked 1 times')");
		// In place (D-040): the next page's file, from the copy.
		await page.click('a[href="/base/about"]');
		await page.wait("document.querySelector('h1')?.textContent === 'About'");
		assert.equal(await page.eval("location.pathname"), "/base/about");
		await page.click('a[href="/base/"]');
		await page.wait("document.querySelector('h1')?.textContent === 'Static'");
		assert.deepEqual(page.errors, []);
		await page.close();
	});

	test("a <Lazy> part (D-254) shown on a click loads its chunk from the copy, as from a server, and shows", async () => {
		const page = await tab(browser, "/base/about/");
		const chunks = () => page.eval("performance.getEntriesByType('resource').map((entry) => entry.name).filter((name) => /chunk-[0-9a-f]{16}\\.wasm$/.test(name)).length");
		const before = await chunks();
		await page.click("button.logbook");
		await page.wait("document.querySelector('section.entries h2')?.textContent === 'Logbook'");
		assert.equal(await chunks(), before + 1, "its chunk, asked for as it showed");
		assert.deepEqual(page.errors, []);
		assert.deepEqual(page.console, []);
		await page.close();
	});
});

test("rocx build --static refuses: arguments it can't take (exit 2); a copy where the app is, or over a directory that isn't a copy (exit 1)", { skip }, () => {
	assert.equal(rocx("test/static/app", "--static", "--out").status, 2);
	assert.equal(rocx("test/static/app", "test/e2e/app", "--static", "--out", "dist").status, 2);
	assert.equal(rocx("test/static/app", "--static", "--out", "dist", "--base", "base").status, 2);
	assert.equal(rocx("test/static/app", "--static", "--out", "dist", "--route", "tags/roc").status, 2);
	assert.equal(rocx("test/static/app", "--static", "--out", "dist", "--dev").status, 2);
	// The words before D-107 are refused, saying what to write (D-172).
	const old = rocx("test/static/app", "--static", "dist");
	assert.equal(old.status, 2);
	assert.match(old.err, /rocx build test\/static\/app --static --out dist/);
	const inside = rocx("test/static/app", "--static", "--out", "test/static");
	assert.equal(inside.status, 1);
	assert.match(inside.err, /holds the app or this directory/);
	const other = mkdtempSync(join(tmpdir(), "rocx-static-other-"));
	try {
		writeFileSync(join(other, "notes.txt"), "mine");
		const over = rocx("test/static/app", "--static", "--out", other);
		assert.equal(over.status, 1);
		assert.match(over.err, /isn't empty and has no index\.html/);
		assert.equal(readFileSync(join(other, "notes.txt"), "utf8"), "mine", "left as it was");
	} finally {
		rmSync(other, { recursive: true, force: true });
	}
});

test("rocx build --static: a server that won't start fails the copy, saying what it said, and leaves the copy before", { skip }, () => {
	const failed = rocx("test/static/app", "--static", "--out", relative(root, copy), "--base", "/base/", "--built", "test/static/app/build/static", "--", "--no-such-option");
	assert.equal(failed.status, 1);
	assert.match(failed.err, /the app's server ended \(exit 2\) before it listened/);
	assert.match(failed.err, /unknown argument --no-such-option/);
	assert.ok(existsSync(join(copy, "about", "index.html")), "the copy before is still there");
	assert.ok(!existsSync(`${copy}.building`));
});

test("rocx generate --client --dev: the engine's page side as it is written, to read and debug; without --dev, minified", { skip }, () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-client-"));
	const generate = (...args) => spawnSync(rocxBinary(), ["generate", ...args], { cwd: root, encoding: "utf8" });
	try {
		assert.equal(generate("test/static/app", "--client", join(dir, "dev"), "--dev").status, 0);
		assert.ok(readFileSync(join(dir, "dev", "static", "rocx", "start.js"), "utf8").startsWith(readFileSync(join(root, "web", "engine.js"), "utf8")));
		assert.equal(generate("test/static/app", "--client", join(dir, "shipped")).status, 0);
		assert.ok(readFileSync(join(dir, "shipped", "static", "rocx", "start.js")).length < readFileSync(join(root, "web", "engine.js")).length * 0.7);
		// Both are one module, the engine's page side and the bootstrap after it: a name the bootstrap
		// declares that the engine has too would be no module at all (and no page would hydrate).
		for (const kind of ["dev", "shipped"]) {
			const module = join(dir, `${kind}.mjs`);
			writeFileSync(module, readFileSync(join(dir, kind, "static", "rocx", "start.js")));
			const checked = spawnSync(process.execPath, ["--check", module], { encoding: "utf8" });
			assert.equal(checked.status, 0, `${kind}: start.js parses: ${checked.stderr}`);
		}
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
