// `rocx dev`, as the front page's Getting started uses it: on a copy of examples/hello without its
// main.roc, it writes one, builds the app, serves the page and the endpoint (the page hydrated in
// each browser engine: Chromium, and Gecko), builds again and restarts on a save, says where a mistake is in the .rocx file and
// keeps serving the build before, serves a build with warnings alone (saying them), says nothing of
// its SQL (it has none: test/check-sql.test.mjs tests the check rocx dev runs), and stops its
// server when it is stopped. It runs in the app's folder, whose `.env` it gives the server (D-098:
// the server reads none it isn't given). Needs the toolchain (`just setup`) and a browser
// (web/test/browser.mjs).
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { hasRust, roc, rocxBinary, zig } from "./repo.mjs";
import { engineName, engines, findEngine, launchEngine } from "../web/test/browser.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const hasRoc = (() => {
	try {
		return spawnSync(roc(), ["version"]).status === 0;
	} catch {
		return false;
	}
})();
const skip =
	(!hasRoc && "no Roc (run `just setup`, or set ROC)") ||
	(spawnSync(zig(), ["version"]).status !== 0 && "no Zig (run `just setup`)") ||
	(!hasRust() && "no Rust (run `just setup`)") ||
	(!engines().some((engine) => findEngine(engine)) && "no browser (set CHROME or GECKO)");

/** A port nothing listens on now. */
const freePort = () =>
	new Promise((resolve) => {
		const probe = createServer().listen(0, "127.0.0.1", () => {
			const { port } = probe.address();
			probe.close(() => resolve(port));
		});
	});

/** Until `check` is true, or `seconds` have gone (a first build may build the server's host). */
async function until(check, seconds, what) {
	const deadline = Date.now() + seconds * 1000;
	for (;;) {
		if (await check()) return;
		if (Date.now() > deadline) throw new Error(`waited ${seconds} s for ${what}`);
		await new Promise((done) => setTimeout(done, 100));
	}
}

test("rocx dev: writes main.roc, gives the server the .env where it runs, serves the page and the endpoint, rebuilds on a save, says where a mistake is, serves a build with warnings, and stops its server", { skip, timeout: 15 * 60 * 1000 }, async () => {
	const dir = realpathSync(mkdtempSync(join(tmpdir(), "rocx-dev-")));
	cpSync(join(root, "examples", "hello"), dir, { recursive: true, filter: (path) => !/\/(Generated|build)$/.test(path) });
	rmSync(join(dir, "main.roc"));
	writeFileSync(join(dir, ".env"), "ROCX_DEV_SETTING=from .env\n");
	mkdirSync(join(dir, "static"));
	writeFileSync(join(dir, "static", "note.txt"), "one\n");
	const port = await freePort();
	const url = `http://127.0.0.1:${port}`;
	// In a process group of its own, as a terminal runs it, so Ctrl-C (SIGINT to the group) reaches
	// bin/rocx, the Node beneath it and the server at once.
	// Run where the app is, as Getting started does: the .env there, not this checkout's.
	// The app rocx dev writes a main.roc for names no database: a SQLite one (D-105), which a Postgres
	// DATABASE_URL in the environment would stop.
	const { DATABASE_URL: _postgres, ...env } = process.env;
	const dev = spawn(rocxBinary(), ["dev", dir, "--port", String(port)], { cwd: dir, env, stdio: ["ignore", "pipe", "pipe"], detached: true });
	let said = "";
	dev.stdout.on("data", (chunk) => (said += chunk));
	dev.stderr.on("data", (chunk) => (said += chunk));
	const builds = () => said.match(/^rocx dev: built /gm)?.length ?? 0;
	const page = async () => {
		try {
			return await (await fetch(url, { headers: { accept: "text/html" } })).text();
		} catch {
			return "";
		}
	};
	const browsers = [];
	const tabs = [];
	try {
		await until(async () => (await page()).includes("<h1>"), 10 * 60, `the first build:\n${said}`);

		// The program it wrote, on the clone's server platform; the page, server-rendered; the endpoint.
		const main = readFileSync(join(dir, "main.roc"), "utf8");
		assert.match(said, /rocx dev: wrote .*main\.roc, the app's program/);
		// The server's log comes through rocx dev's pipe, written by a thread of the server's own: its
		// line may come a moment after the page.
		const settings = /rocx server: settings read.*"file":"\.env".*"set":"ROCX_DEV_SETTING"/;
		await until(() => settings.test(said), 10, `the server's settings line:\n${said}`);
		assert.match(said, settings, "the .env where rocx dev runs, given to the server");
		assert.match(main, /^app \[program\] \{ pf: platform "[^"]*server\/platform\/main\.roc" \}$/m);
		assert.match(await page(), /<h1>Hello, Roc Solid<\/h1> <button>Clicked <!--x-->0<!--\/x--> times<\/button>/);
		assert.match(await page(), /<script src="\/__reload\.js" data-rocx><\/script><\/body>/, "under --dev: the page reloads when the server is back");
		assert.match(await (await fetch(`${url}/__reload.js`)).text(), /new EventSource\("\/__reload"\)/);
		assert.equal(await (await fetch(`${url}/hello`)).json(), "Hello from the server");
		assert.doesNotMatch(said, /rocx check --sql/, "an app with no SQL: its check (D-058) says nothing");

		// One rocx dev an app (D-240): a second is refused at once, naming the first, before any port.
		const second = spawnSync(rocxBinary(), ["dev", dir, "--port", String(await freePort())], { cwd: dir, env, encoding: "utf8", timeout: 30_000 });
		assert.equal(second.status, 2, second.stderr);
		assert.match(second.stderr, new RegExp(`another rocx dev serves .*\\(process ${dev.pid}, at http://localhost:${port}\\)`));

		// The browser's half, in each engine there is (one that isn't is said on the console; in CI, an
		// error): the button counts, once the page is hydrated (`rocx:ready`; a click before then lands
		// on the server's markup alone, as it did on CI's first, colder run).
		for (const engine of engines().filter((each) => findEngine(each))) {
			const browser = await launchEngine(engine);
			browsers.push(browser);
			const tab = await browser.page();
			await tab.beforeEachDocument(`document.addEventListener("rocx:ready", () => { window.__rocxReady = true; });`);
			await tab.goto(url);
			await tab.wait("window.__rocxReady", 30_000);
			await tab.wait("document.querySelector('button')?.textContent === 'Clicked 0 times'");
			await tab.click("button");
			await tab.wait("document.querySelector('button').textContent === 'Clicked 1 times'").catch((error) => {
				throw new Error(`in ${engineName(engine)}: ${error.message}`);
			});
			tabs.push({ engine, tab });
		}
		/** In each engine's tab, until `check` holds there. */
		const inEachTab = async (check, what) => {
			for (const { engine, tab } of tabs) {
				await tab.wait(check, 60_000).catch(async (error) => {
					const state = await tab.eval("JSON.stringify([location.href, document.querySelector('h1')?.textContent, Boolean(document.querySelector('rocx-dev-overlay')), performance.getEntriesByType('navigation')[0]?.type, window.__before ?? null])").catch((failed) => `unreadable: ${failed.message}`);
					throw new Error(`in ${engineName(engine)}, ${what}: ${error.message}; the tab: ${state}\nrocx dev said:\n${said.slice(-2500)}`);
				});
			}
		};
		const overlay = "(document.querySelector('rocx-dev-overlay')?.shadowRoot.querySelector('pre')?.textContent ?? '')";

		// A save: built again, the server restarted with it.
		const page_file = join(dir, "routes", "+page.rocx");
		const hello = readFileSync(page_file, "utf8");
		writeFileSync(page_file, hello.replace("Hello, Roc Solid", "Hello again"));
		await until(async () => (await page()).includes("<h1>Hello again</h1>"), 60, `the rebuild:\n${said}`);

		// A mistake: said at its line in the .rocx file; the build before still served.
		const before = builds();
		writeFileSync(page_file, hello.replace("<h1>Hello, Roc Solid</h1>", "<h1>{nobody}</h1>"));
		await until(() => /the server's build failed/.test(said), 60, `the failed build:\n${said}`);
		assert.match(said, /routes\/\+page\.rocx:8:8/, "the report points into the .rocx file");
		assert.equal(builds(), before);
		assert.match(await page(), /<h1>Hello again<\/h1>/);
		// Over each open page, the reports at their .rocx line, without the terminal's colours (D-240).
		await inEachTab(`${overlay}.includes('routes/+page.rocx:8:8') && !${overlay}.includes('\\u001b')`, "the failed build's overlay");
		await inEachTab("document.querySelector('h1').textContent === 'Hello again'", "the last build's page under it");
		await tabs[0].tab.press("Escape");
		await tabs[0].tab.wait("!document.querySelector('rocx-dev-overlay')");

		// Fixed: served again.
		writeFileSync(page_file, hello);
		await until(async () => (await page()).includes("<h1>Hello, Roc Solid</h1>"), 60, `the build after the fix:\n${said}`);
		await inEachTab("document.querySelector('h1')?.textContent === 'Hello, Roc Solid' && !document.querySelector('rocx-dev-overlay')", "reloaded with the fix, no overlay");

		// A file under static/: the pages load again, with no build (D-240).
		for (const { tab } of tabs) await tab.eval("window.__before = true");
		const builtBefore = builds();
		writeFileSync(join(dir, "static", "note.txt"), "two\n");
		await inEachTab("!window.__before", "reloaded for static/");
		await until(() => /static\/note\.txt changed; pages reloaded/.test(said), 10, `static/'s change said:\n${said}`);
		assert.equal(builds(), builtBefore, "no build for a static file");
		assert.equal(await (await fetch(`${url}/note.txt`)).text(), "two\n");

		// The .env saved: the server started again with it, no build (D-240).
		const reads = () => said.match(/rocx server: settings read/g)?.length ?? 0;
		const readBefore = reads();
		writeFileSync(join(dir, ".env"), "ROCX_DEV_SETTING=from .env, again\n");
		await until(() => reads() > readBefore, 30, `the server started again with the .env:\n${said}`);
		assert.match(said, /\.env changed; the server started again with it/);
		assert.equal(builds(), builtBefore, "no build for the .env");

		// A warning alone (a name nothing uses): built and served, the warning said at its .rocx line.
		writeFileSync(page_file, hello.replace("<h1>Hello, Roc Solid</h1>", "<h1>Hello, warned</h1>").replace("\t(count!, set_count!)", "\tunused = 1\n\t(count!, set_count!)"));
		await until(async () => (await page()).includes("<h1>Hello, warned</h1>"), 60, `the build with a warning:\n${said}`);
		assert.match(said, /unused variable/);
		assert.match(said, /routes\/\+page\.rocx:6:2/, "the warning points into the .rocx file");
	} finally {
		for (const browser of browsers) await browser.close();
		const gone = new Promise((done) => (dev.exitCode !== null ? done() : dev.once("exit", done)));
		process.kill(-dev.pid, "SIGINT");
		await gone;
		rmSync(dir, { recursive: true, force: true });
	}
	// Its server went with it: the port is free again.
	await until(async () => (await page()) === "", 10, "the server to stop");
});
