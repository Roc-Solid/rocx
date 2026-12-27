// enhanced:src (D-125), end to end: test/images/app's page names photos the server makes smaller
// copies of. The first page shows each photo's src alone and queues it; once its copies are made,
// the page names them (srcset, sizes, the photo's size), and they are served as files the browser
// keeps for good. A photo in static/ and one a route answers a signed-out visitor get copies; one a
// route refuses, one that isn't there and one that isn't a photo never do. The images directory is
// read again as the server starts, a changed file's old copies aren't its, and a static build's
// server (--images-wait) has them on its first page. A keyed .map row's photo (D-201), its src read
// from the row or written in the file, gets its copies too, each row's parts in their places. In a
// browser, in each engine, another photo in an enhanced:src drops what the server wrote for the
// last, and a row the browser makes has its photo and its parts where its template says. How copies
// are made, kept and swept is server/host/src/images.rs's unit tests'; what rocx writes for
// enhanced:src is the transpiler's corpus's (test/transpile/attributes/enhanced*,
// test/transpile/rows/enhanced).
//
// Needs the toolchain (`just setup`: Roc, Rust for the server's host, Zig for the browser's), and
// the browsers (Chromium, and Gecko: Zen or Firefox) for the last test.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { cpSync, existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { hasRust, roc, root } from "./repo.mjs";
import { buildForTests, eachEngine, launchBrowser, startServer, until } from "../packages/testing/index.mjs";

let hasRoc = true;
try {
	roc();
} catch {
	hasRoc = false;
}
const skip = (!hasRoc && "no roc (run `just setup`, or set ROC)") || (!hasRust() && "no Rust (run `just setup`)");

const app = join(root, "test", "images", "app");

/** The page's `<img id="…">`'s attributes, by name. */
function img(html, id) {
	const tag = new RegExp(`<img id="${id}"([^>]*)>`).exec(html);
	assert.ok(tag, `the page has <img id="${id}">: ${html}`);
	return Object.fromEntries([...tag[1].matchAll(/([a-z-]+)="([^"]*)"/g)].map(([, name, value]) => [name, value]));
}

/** The rows of the page's `<ul id="…">`: each one's photo's attributes, by name, and the text of
 * the `<span>` after it (its hole's markers left out). */
function rows(html, id) {
	const list = new RegExp(`<ul id="${id}"[^>]*>([\\s\\S]*?)</ul>`).exec(html);
	assert.ok(list, `the page has <ul id="${id}">: ${html}`);
	return [...list[1].matchAll(/<img([^>]*)>(?:<!--[^>]*-->)*<span[^>]*>((?:[^<]|<!--[^>]*-->)*)<\/span>/g)].map(([, attributes, text]) => ({
		img: Object.fromEntries([...attributes.matchAll(/([a-z-]+)="([^"]*)"/g)].map(([, name, value]) => [name, value])),
		text: text.replace(/<!--[^>]*-->/g, ""),
	}));
}

/** Whether both lists' two rows have their photos' copies on the page. */
const rowsMade = (html) =>
	["read", "written"].every((id) => {
		const listed = rows(html, id);
		return listed.length === 2 && listed.every((row) => row.img.srcset);
	});

/** A `srcset`'s candidates: each URL and its width. */
function candidates(srcset) {
	return srcset.split(", ").map((candidate) => {
		const [url, width] = candidate.split(" ");
		return { url, width: Number(width.replace(/w$/, "")) };
	});
}

let server;
let built;
/** Where the servers run: `data/images` is under it. */
let cwd;
/** The app's static/, copied, so a test can change a photo. */
let statics;
const servers = [];

async function started(options = {}) {
	const started = await startServer(server, { cwd: options.cwd ?? cwd, statics: [options.statics ?? statics, ...built.statics], flags: options.flags ?? [] });
	servers.push(started);
	return started;
}

/** The page, once `ready(html)` holds (each photo is made in the background, a moment after). */
async function pageWhen(running, ready, what) {
	let html = "";
	await until(async () => {
		html = await (await fetch(`${running.url}/`)).text();
		return ready(html);
	}, { ms: 30_000, what });
	return html;
}

/** The photo of static/ as markup that writes its address names it. */
const HASHED = /^\/photo-[0-9a-f]{16}\.jpg$/;

before(async () => {
	if (skip) return;
	built = await buildForTests(app);
	server = built.server;
	cwd = mkdtempSync(join(tmpdir(), "rocx-images-"));
	statics = join(cwd, "static");
	cpSync(join(app, "static"), statics, { recursive: true });
});

after(async () => {
	for (const running of servers) await running.stop();
	if (cwd) rmSync(cwd, { recursive: true, force: true });
});

test("the first page shows each photo's src, and queues it; the next, once made, its copies", { skip }, async () => {
	const running = await started();
	const first = await (await fetch(`${running.url}/`)).text();
	const shown = img(first, "static");
	assert.match(shown.src, HASHED, "written in the file, so by its content's hash (D-281)");
	assert.equal(shown.srcset, undefined, "nothing made yet: the photo's src alone");
	assert.equal(shown.loading, "lazy");
	assert.equal(shown.decoding, "async");
	assert.equal(img(first, "plain").srcset, undefined);

	const html = await pageWhen(running, (page) => img(page, "static").srcset && img(page, "route").srcset, "both photos' copies");
	const photo = img(html, "static");
	assert.equal(photo.src, shown.src, "the src stays the photo's");
	assert.equal(photo.sizes, "100vw");
	assert.equal(photo.width, "1000");
	assert.equal(photo.height, "600");
	const copies = candidates(photo.srcset);
	assert.deepEqual(copies.map((copy) => copy.width), [160, 320, 640, 960, 1000]);
	for (const copy of copies) assert.match(copy.url, new RegExp(`^/rocx/images/[0-9a-f]{16}-${copy.width}\\.webp$`));

	// The route's photo (400 by 300, its width written as 200): its height in its shape, and the
	// width the page shows it at as its sizes.
	const routed = img(html, "route");
	assert.equal(routed.src, "/photos/one");
	assert.equal(routed.width, "200");
	assert.equal(routed.height, "150");
	assert.equal(routed.sizes, "(max-width: 200px) 100vw, 200px", "the window's width, at most the written width");
	assert.deepEqual(candidates(routed.srcset).map((copy) => copy.width), [160, 320, 400]);

	// A plain src is left as written.
	assert.equal(img(html, "plain").srcset, undefined);

	// A copy: WebP, its width, kept by the browser for good.
	const copy = await fetch(`${running.url}${copies[2].url}`);
	assert.equal(copy.status, 200);
	assert.equal(copy.headers.get("content-type"), "image/webp");
	assert.equal(copy.headers.get("cache-control"), "public, max-age=31536000, immutable");
	const bytes = Buffer.from(await copy.arrayBuffer());
	assert.equal(bytes.subarray(0, 4).toString("latin1"), "RIFF");
	assert.equal(bytes.subarray(8, 12).toString("latin1"), "WEBP");
	assert.ok(bytes.length < readFileSync(join(statics, "photo.jpg")).length, "a 640-pixel copy is smaller than the 1000-pixel JPEG");

	// A name the server has no copy by.
	assert.equal((await fetch(`${running.url}/rocx/images/0123456789abcdef-160.webp`)).status, 404);
});

test("a keyed row's photo, its src read from the row or written in the file, gets its copies, each row's parts in their places", { skip }, async () => {
	const running = await started();
	const html = await pageWhen(running, rowsMade, "the rows' photos' copies");
	const shown = (id) => rows(html, id).map((row) => [row.img.src, row.img.alt, row.text]);
	assert.deepEqual(shown("read"), [["/photo.jpg", "One", "One"], ["/photos/one", "Two", "Two"]]);
	const photo = img(html, "static").src;
	assert.match(photo, HASHED);
	assert.deepEqual(shown("written"), [[photo, "One", "One"], [photo, "Two", "Two"]]);
	for (const row of rows(html, "written")) {
		assert.equal(row.img.width, "1000");
		assert.equal(row.img.sizes, "100vw");
	}
	assert.equal(rows(html, "read")[1].img.width, "400", "the route's photo's own size");
});

test("a photo a route refuses a signed-out visitor, one that isn't there, and one that isn't a photo get no copies", { skip }, async () => {
	const running = await started();
	await pageWhen(running, (page) => img(page, "static").srcset && img(page, "route").srcset, "the made photos");
	// Asked again, and again: each was tried once, and is remembered.
	for (let n = 0; n < 3; n++) {
		const html = await (await fetch(`${running.url}/`)).text();
		for (const id of ["private", "missing", "text"]) {
			const shown = img(html, id);
			assert.equal(shown.srcset, undefined, `${id} has no copies`);
			assert.equal(shown.width, undefined);
		}
	}
	assert.ok(existsSync(join(cwd, "data", "images")));
});

test("the images directory is its own index: a server started again has the copies on its first page", { skip }, async () => {
	const kept = readdirSync(join(cwd, "data", "images"));
	assert.ok(kept.some((name) => name.endsWith(".txt")), `a photo's .txt: ${kept}`);
	const running = await started();
	const first = await (await fetch(`${running.url}/`)).text();
	assert.ok(img(first, "static").srcset, "the static photo's copies, read from the directory");
});

test("a changed photo's old copies aren't its: its src alone, then its own copies", { skip }, async () => {
	const running = await started();
	// The one whose address isn't written in the markup: it has its plain name, so its file may change.
	const before = img(await (await fetch(`${running.url}/`)).text(), "switched");
	assert.equal(before.src, "/photo.jpg");
	assert.ok(before.srcset);
	// Another photo at the same path: the route's PNG, 400 by 300.
	writeFileSync(join(statics, "photo.jpg"), readFileSync(join(app, "photos", "one.png")));
	const changed = img(await (await fetch(`${running.url}/`)).text(), "switched");
	assert.equal(changed.srcset, undefined, "the old photo's copies aren't the new one's");
	const html = await pageWhen(running, (page) => img(page, "switched").srcset, "the new photo's copies");
	const now = img(html, "switched");
	assert.equal(now.width, "400");
	assert.equal(now.height, "300");
	assert.notEqual(candidates(now.srcset)[0].url, candidates(before.srcset)[0].url);
	cpSync(join(app, "static", "photo.jpg"), join(statics, "photo.jpg"));
});

test("a static build's server (--images-wait) has every photo's copies on its first page", { skip }, async () => {
	const fresh = mkdtempSync(join(tmpdir(), "rocx-images-wait-"));
	try {
		const running = await started({ cwd: fresh, flags: ["--images-wait"] });
		const first = await (await fetch(`${running.url}/`)).text();
		assert.ok(img(first, "static").srcset, "made as the page rendered");
		assert.ok(img(first, "route").srcset);
		assert.equal(img(first, "private").srcset, undefined);
		await running.stop();
	} finally {
		rmSync(fresh, { recursive: true, force: true });
	}
});

eachEngine("in a browser", { skip }, (engine) => {
	test("another photo in an enhanced:src drops the copies and the size the server wrote for the last; a page reached in place has them from its document", async () => {
		const running = await started();
		await pageWhen(running, (page) => img(page, "switched").srcset && img(page, "route").srcset, "both photos' copies");
		const browser = await launchBrowser({ engine });
		try {
			const tab = await browser.open(`${running.url}/`);
			const attributes = async () => JSON.parse(await tab.page.eval(`JSON.stringify(Object.fromEntries([...document.getElementById("switched").attributes].map((a) => [a.name, a.value])))`));
			const hydrated = await attributes();
			assert.ok(hydrated.srcset, "the server's copies, kept as the page hydrates");
			assert.equal(hydrated.width, "1000");
			await (await tab.getByRole("button", { name: "Another photo" })).click();
			await tab.waitFor(async () => (await attributes()).src === "/photos/one");
			const now = await attributes();
			assert.deepEqual(
				Object.keys(now).sort(),
				["alt", "decoding", "id", "loading", "src"],
				"the last photo's srcset, sizes, width and height are gone; what the markup says stays",
			);
			assert.deepEqual(tab.errors, []);

			// In place (D-040): the photos' page made by the runtime, given what the server wrote from its
			// document.
			const away = await browser.open(`${running.url}/elsewhere`);
			await (await away.getByRole("link", { name: "The photos" })).click();
			await away.waitFor(async () => (await away.page.eval(`Boolean(document.getElementById("static"))`)));
			const arrived = JSON.parse(await away.page.eval(`JSON.stringify(Object.fromEntries(["static", "route", "switched", "missing"].map((id) => { const image = document.getElementById(id); return [id, { srcset: image.getAttribute("srcset"), sizes: image.getAttribute("sizes"), width: image.getAttribute("width"), height: image.getAttribute("height") }]; })))`));
			assert.ok(arrived.static.srcset, "the static photo's copies, from the document");
			assert.equal(arrived.static.sizes, "100vw");
			assert.equal(arrived.static.width, "1000");
			assert.equal(arrived.static.height, "600");
			assert.equal(arrived.route.sizes, "(max-width: 200px) 100vw, 200px");
			assert.equal(arrived.route.width, "200", "as the markup writes it");
			assert.equal(arrived.route.height, "150");
			assert.ok(arrived.switched.srcset);
			assert.equal(arrived.missing.srcset, null);
			assert.equal(await away.page.eval("location.pathname"), "/");
			assert.deepEqual(away.errors, []);
		} finally {
			await browser.close();
		}
	});

	test("a keyed row's photo: the server's rows keep their copies as the page hydrates, and a row the browser makes from the row's template has its photo and its parts in their places", async () => {
		const running = await started();
		await pageWhen(running, rowsMade, "the rows' photos' copies");
		const browser = await launchBrowser({ engine });
		try {
			const tab = await browser.open(`${running.url}/`);
			const listed = async (id) =>
				JSON.parse(
					await tab.page.eval(
						`JSON.stringify([...document.querySelectorAll("#${id} li")].map((row) => { const image = row.querySelector("img"); return { tags: [...row.children].map((child) => child.tagName.toLowerCase()), attributes: Object.fromEntries([...image.attributes].map((a) => [a.name, a.value])), text: row.querySelector("span").textContent }; }))`,
					),
				);
			for (const id of ["read", "written"]) {
				const hydrated = await listed(id);
				assert.equal(hydrated.length, 2);
				for (const row of hydrated) assert.ok(row.attributes.srcset, `${id}: the server's copies, kept as the page hydrates`);
			}
			await (await tab.getByRole("button", { name: "Another row" })).click();
			await tab.waitFor(async () => (await listed("read")).length === 3 && (await listed("written")).length === 3);
			const read = await listed("read");
			const written = await listed("written");
			const shown = (list) => list.map((row) => [row.attributes.src, row.attributes.alt, row.text]);
			assert.deepEqual(shown(read), [["/photo.jpg", "One", "One"], ["/photos/one", "Two", "Two"], ["/photos/one", "Three", "Three"]]);
			const photo = written[0].attributes.src;
			assert.match(photo, HASHED);
			assert.deepEqual(shown(written), [[photo, "One", "One"], [photo, "Two", "Two"], [photo, "Three", "Three"]]);
			for (const row of [...read, ...written]) assert.deepEqual(row.tags, ["img", "span"]);
			// The browser's row has no copies the server wrote: its src, and how it loads.
			for (const row of [read[2], written[2]]) assert.deepEqual(Object.keys(row.attributes).sort(), ["alt", "decoding", "loading", "src"]);
			assert.ok(read[0].attributes.srcset && written[1].attributes.srcset, "the server's rows keep their copies");
			assert.deepEqual(tab.errors, []);
		} finally {
			await browser.close();
		}
	});
});
