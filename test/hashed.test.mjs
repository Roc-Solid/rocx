// The hashes in the names of an app's static files (D-281), end to end: test/hashed/app, whose files
// in static/ its markup names and which name each other, built as a release and served; built again
// after an edit; written as files under a base; and opened in each browser engine (Chromium, and
// Gecko), hydrating strictly. What an address is, and what a file's names of others are, is tested by
// rocx's expects (rocx-cli/Address.roc, Hashed.roc); the server's part by its unit tests (http.rs).
//
// Needs the toolchain (`just setup`) and the browsers (web/test/browser.mjs).
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join, relative } from "node:path";
import { hasRust, roc, root, rocxBinary, start } from "./repo.mjs";
import { eachEngine, launchEngine } from "../web/test/browser.mjs";
import { serve } from "../web/test/serve.mjs";

let hasRoc = true;
try {
	roc();
} catch {
	hasRoc = false;
}
const skip = (!hasRoc && "no roc (run `just setup`, or set ROC)") || (!hasRust() && "no Rust (run `just setup`)");

/** What `rocx` with `args` said, once it ended well. The app is a SQLite one, so a Postgres
 * DATABASE_URL in the environment isn't passed on. */
function rocx(...args) {
	const { DATABASE_URL: _postgres, ...env } = process.env;
	const ran = spawnSync(rocxBinary(), args, { cwd: root, env: { ...env, ROC: roc() }, encoding: "utf8" });
	assert.equal(ran.status, 0, ran.stdout + ran.stderr);
	return ran.stderr;
}

/** A page's addresses of its files: what each `name` of the app's static/ is called there. */
function named(html, name) {
	const [stem, extension] = [name.slice(0, name.lastIndexOf(".")), name.slice(name.lastIndexOf("."))];
	const found = new RegExp(`="(/${stem}-[0-9a-f]{16}\\${extension})"`).exec(html);
	assert.ok(found, `${name} named by its hash: ${html}`);
	return found[1];
}

const HELD = "public, max-age=31536000, immutable";
/** An answer's status, `cache-control`, `etag` and text. */
async function get(url) {
	const answer = await fetch(url);
	return { status: answer.status, held: answer.headers.get("cache-control"), tag: answer.headers.get("etag"), text: await answer.text() };
}

let work;
let app;
let first;
let second;
/** The files the first release's page names. */
let before1;
let page1;
let copy;
const releases = [];

before(async () => {
	if (skip) return;
	work = mkdtempSync(join(root, "test", "hashed", "run-"));
	app = join(work, "app");
	cpSync(join(root, "test", "hashed", "app"), app, { recursive: true, filter: (path) => !/\/(build|Generated)$/.test(path) });
	// The platform's path from one directory further down.
	const main = join(app, "main.roc");
	writeFileSync(main, readFileSync(main, "utf8").replace("../../../server", "../../../../server"));
	rocx("build", app, "--out", join(work, "first"));
	first = await start(join(work, "first", "server"), ["--static", join(work, "first", "static")]);
	releases.push(first);
	page1 = (await get(first.url)).text;
	before1 = Object.fromEntries(["theme.css", "print.css", "menu.js", "img/paper.svg"].map((name) => [name, named(page1, name)]));
	copy = join(work, "copy", "base");
	rocx("build", app, "--static", "--out", relative(root, copy), "--base", "/base/", "--built", join(app, "build", "release"));
});

after(async () => {
	for (const each of releases) await each.stop();
	if (work) rmSync(work, { recursive: true, force: true });
});

test("a release names a static file its markup names by its content: that name is kept for good, the plain one asked for again", { skip }, async () => {
	for (const [name, address] of Object.entries(before1)) {
		const hashed = await get(first.url + address);
		assert.deepEqual([hashed.status, hashed.held], [200, HELD], address);
		const plain = await get(`${first.url}/${name}`);
		assert.deepEqual([plain.status, plain.held], [200, "no-cache"], name);
		assert.ok(plain.tag, `${name} has an ETag`);
	}
	// The components' stylesheet and the engine keep their own names' promise.
	assert.equal((await get(first.url + /\/rocx\/styles-[0-9a-f]{16}\.css/.exec(page1)[0])).held, HELD);
	// A link to a file is to its plain name, and so is an address there is no file for.
	assert.match(page1, /<a [^>]*href="\/notes\.txt">/);
	assert.match(page1, /src="\/img\/none\.svg"/);
	assert.match(page1, new RegExp(`class="picked[^"]*" src="${before1["img/paper.svg"]}"`), "Generated/Files says the same address");
	// A name of the author's that looks like one with a hash is no promise.
	const own = await get(`${first.url}/photo-0123456789abcdef.txt`);
	assert.deepEqual([own.status, own.held, own.text], [200, "no-cache", "An author named it so.\n"]);
});

test("what a stylesheet and a script name in static/ is named by its hash there too", { skip }, async () => {
	const theme = (await get(first.url + before1["theme.css"])).text;
	const base = /@import "(\.\/css\/base-[0-9a-f]{16}\.css)"/.exec(theme)?.[1];
	assert.ok(base, theme);
	const paper = /url\("?([^")]+)"?\)/.exec(theme)[1];
	assert.equal(new URL(paper, first.url + before1["theme.css"]).pathname, before1["img/paper.svg"]);
	const inner = await get(new URL(base, first.url + before1["theme.css"]));
	assert.deepEqual([inner.status, inner.held], [200, HELD]);
	const sheet = new URL(/url\("?([^")]+)"?\)/.exec(inner.text)[1], new URL(base, first.url + before1["theme.css"]));
	assert.match(sheet.pathname, /^\/img\/sheet-[0-9a-f]{16}\.svg$/);
	assert.equal((await get(sheet)).held, HELD);
	const menu = (await get(first.url + before1["menu.js"])).text;
	assert.match(menu, /from "\.\/part-[0-9a-f]{16}\.js"/);
	// The plain file is the author's.
	assert.equal((await get(`${first.url}/theme.css`)).text, readFileSync(join(app, "static", "theme.css"), "utf8"));
});

test("after a deploy the page names the changed files anew, those that name them too; an old name gets today's file, kept by nobody", { skip }, async () => {
	// As many bytes: only what they say differs.
	writeFileSync(join(app, "static", "css", "base.css"), readFileSync(join(app, "static", "css", "base.css"), "utf8").replace("black", "white"));
	const plain = await get(`${first.url}/css/base.css`);
	rocx("build", app, "--out", join(work, "second"));
	second = await start(join(work, "second", "server"), ["--static", join(work, "second", "static")]);
	releases.push(second);
	const page = (await get(second.url)).text;
	assert.notEqual(named(page, "theme.css"), before1["theme.css"], "it names base.css");
	for (const same of ["print.css", "menu.js", "img/paper.svg"]) assert.equal(named(page, same), before1[same], `${same} is as it was`);
	const old = await get(second.url + before1["theme.css"]);
	const now = await get(second.url + named(page, "theme.css"));
	assert.deepEqual([old.status, old.held], [200, "no-store"]);
	assert.equal(old.text, now.text, "today's file, which names today's others");
	assert.equal(now.held, HELD);
	const again = await get(`${second.url}/css/base.css`);
	assert.notEqual(again.tag, plain.tag, "the plain file's ETag is its content's");
	// A hash of no file's is the app's to answer, and nothing keeps that.
	const none = await get(`${second.url}/none-0123456789abcdef.css`);
	assert.deepEqual([none.status, none.held], [404, "no-store"]);
});

test("under rocx dev the names are plain", { skip }, () => {
	const client = join(work, "dev-client");
	rocx("generate", app, "--client", client, "--dev");
	assert.match(readFileSync(join(client, "Generated", "Files.roc"), "utf8"), /img_paper_svg = "\/img\/paper\.svg"/);
	assert.ok(!existsSync(join(client, "static", "theme.css")), "static/ is served from where it is");
	assert.match(readFileSync(join(client, "sheets.txt"), "utf8"), /^\/rocx\/styles-[0-9a-f]{16}\.css\t\n$/);
});

eachEngine("static files by their hashes, in a browser", { skip, parallel: true }, (engine) => {
	let browser;
	let site;
	before(async () => {
		browser = await launchEngine(engine);
		site = await serve(join(work, "copy"));
	});
	after(async () => {
		await browser?.close();
		await site?.close();
	});

	/** The page at `url` hydrates strictly (outside any <NoHydration>), its files applied and its picture swapped. */
	async function works(url, under) {
		const page = await browser.page();
		await page.beforeEachDocument("window.rocxStrict = true; document.addEventListener('rocx:ready', () => { window.hydrated = true; });");
		await page.goto(url);
		await page.wait("window.hydrated === true && document.documentElement.dataset.menu === 'one'");
		assert.equal(await page.eval("getComputedStyle(document.querySelector('h1')).color"), "rgb(4, 5, 6)", "the components' stylesheet, linked after the app's");
		assert.match(await page.eval("getComputedStyle(document.querySelector('main')).backgroundImage"), new RegExp(`${under}/img/sheet-[0-9a-f]{16}\\.svg`), "an address relative to an imported stylesheet");
		await page.click("button");
		await page.wait(`/^${under.replaceAll("/", "\\/")}\\/img\\/sheet-[0-9a-f]{16}\\.svg$/.test(new URL(document.querySelector('.picked').src).pathname)`);
		await page.wait("document.querySelector('.picked').complete && document.querySelector('.picked').naturalWidth > 0");
		const asked = await page.eval("performance.getEntriesByType('resource').map((entry) => new URL(entry.name).pathname)");
		assert.deepEqual(asked.filter((path) => /\.(css|js|svg)$/.test(path) && !/-[0-9a-f]{16}\.\w+$/.test(path) && !/\/rocx\/start\.js$|\/none\.svg$/.test(path)), [], "nothing by its plain name");
		assert.deepEqual(page.errors, []);
		await page.close();
	}

	test("a release's page hydrates, its files by their hashes", () => works(first.url, ""));
	test("a static copy's does under its base", () => works(`${site.url}/base/`, "/base"));
});
