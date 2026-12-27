// Rack as it is deployed to the web: `rocx build --static` (D-073), a folder of files under a base
// (/rack/) that any static host serves, with no server at all. The copy has every page and nothing
// only a server answers; served as plain files, it hydrates strictly, plays a game kept in
// localStorage through a reload, and goes to the games played in place (the page's file, from the
// copy); a path it hasn't gets its 404.html, which hydrates and settles there too, and whose way
// back to the game goes to the start in place. In each browser
// engine (Chromium, and Gecko: Zen or Firefox), side by side: the copy is files, and the game is in
// each browser's own localStorage. An engine whose browser isn't there is skipped.
//
//   node --test 'examples/rack/test/*.test.mjs'
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { eachEngine, launchBrowser, until, withBuildLock } from "../../../packages/testing/index.mjs";
import { roc, rocxBinary } from "../../../test/repo.mjs";
import { serve } from "../../../web/test/serve.mjs";
import { dir } from "./app.mjs";

let host;
let built;
let site;

before(async () => {
	host = mkdtempSync(join(tmpdir(), "rack-static-"));
	const { DATABASE_URL: _postgres, ...env } = process.env;
	// Under the build lock: the other test file's build writes the same Generated/.
	const ran = await withBuildLock(dir, async () => spawnSync(rocxBinary(), ["build", dir, "--static", "--out", join(host, "rack"), "--base", "/rack/"], { env: { ...env, ROC: roc() }, encoding: "utf8" }));
	built = { status: ran.status, out: ran.stdout, err: ran.stderr };
	// A host answers a path it hasn't with its site's 404.html, as GitHub Pages does: here Rack's.
	if (ran.status === 0) copyFileSync(join(host, "rack", "404.html"), join(host, "404.html"));
	site = await serve(host);
});

after(async () => {
	await site?.close();
	if (host) rmSync(host, { recursive: true, force: true });
});

test("the static copy: both pages and the plugins' scripts, and nothing only a server answers", () => {
	assert.equal(built.status, 0, built.err);
	for (const file of ["index.html", "new/index.html", "games/index.html", "404.html", "rocx/start.js", "rocx/app.wasm", "rocx/plugins/storage/storage.js", "rocx/plugins/updates/updates.js"]) {
		assert.ok(existsSync(join(host, "rack", file)), `${file} in the copy`);
	}
	assert.equal(readdirSync(join(host, "rack", "rocx")).filter((file) => /^engine-[0-9a-f]{16}\.wasm$/.test(file)).length, 1, "the engine's wasm in the copy");
	assert.doesNotMatch(`${built.out}${built.err}`, /only a server answers|guarded|no page of/, "nothing left out");
});

eachEngine("the static copy in a browser", { parallel: true }, (engine) => {
	let browser;
	before(async () => {
		browser = await launchBrowser({ engine });
	});
	after(async () => {
		await browser?.close();
	});

	test("served as plain files: a game kept through a reload, and the games played in place", async () => {
		const tab = await browser.open(`${site.url}/rack/`);
		try {
			await (await tab.findByRole("link", { name: /^New game/ })).click();
			for (const name of ["Ada", "Bo"]) {
				const field = await tab.findByLabelText("A new player's name");
				await field.fill(name);
				await field.press("Enter");
			}
			await (await tab.findByRole("button", { name: "Start the game" })).click();
			await (await tab.findByRole("button", { name: /^G8,/ })).click();
			const word = await tab.findByLabelText("The word from G8, across");
			await word.type("kot");
			await word.press("Enter");
			await tab.findByText("Bo's move");
			await tab.goto(`${site.url}/rack/`);
			await tab.findByText("Bo's move");
			await tab.findByText("+14");
			await (await tab.findByRole("link", { name: "Games played" })).click();
			await tab.findByText("None yet: a game shows here once it is finished.");
			assert.equal(await tab.page.eval("location.pathname"), "/rack/games");
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console.filter((entry) => entry.type === "error"), []);
		} finally {
			tab.close();
		}
	});

	test("a path the copy hasn't: its 404.html hydrates there, its words show once the language has settled, and its way back to the game goes to the start in place (D-253)", async () => {
		const tab = await browser.open(`${site.url}/rack/nowhere`);
		try {
			// No game kept (the test before left one): the start is its screen, not a board.
			await tab.page.eval("localStorage.clear()");
			await tab.findByText("Nothing here");
			const back = await tab.findByRole("link", { name: "To the game" });
			assert.equal(back.attr("href"), "/rack/");
			await tab.page.eval("window.mark = 'kept'");
			await back.click();
			await tab.findByRole("link", { name: /^New game/ });
			assert.equal(await tab.page.eval("location.pathname"), "/rack/");
			assert.equal(await tab.page.eval("window.mark"), "kept", "in place: the start's file, from the copy");
			assert.doesNotMatch(await tab.page.eval("document.body.innerText"), /new version|Rack \d/, "a browser has nothing to update");
			const apk = await tab.findByRole("link", { name: "Download the Android app (APK)" });
			assert.equal(apk.attr("href"), "https://roc-solid.github.io/rack/rack.apk");
			await tab.findByRole("img", { name: "Code of the Android app's address" });
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	// The plugin's script answers for a browser; here it answers as a phone's host does, before the start is drawn.
	test("on a phone with a newer version waiting: the start says so, and which one runs, and its button restarts the app (D-272)", async () => {
		const tab = await browser.open(`${site.url}/rack/nowhere`);
		try {
			await tab.page.eval("localStorage.clear()");
			await tab.findByText("Nothing here");
			await tab.page.eval(`window.rocxAsks["updates.state"] = () => "ready"; window.rocxAsks["updates.version"] = () => "1.2.0"; window.rocxEffects["updates.restart"] = () => { window.restarted = true; }; 0`);
			await (await tab.findByRole("link", { name: "To the game" })).click();
			await tab.findByText("A new version of Rack is ready.");
			await tab.findByText("Rack 1.2.0");
			assert.doesNotMatch(await tab.page.eval("document.body.innerText"), /APK/, "the app is here already");
			await (await tab.findByRole("button", { name: "Restart" })).click();
			assert.equal(await tab.page.eval("window.restarted"), true);
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	// As the phone's host says it, asked `updates.state`: it looks, finds one, and says so when asked next.
	test("on a phone, a newer version that must be installed: the start says so and where it is, having looked for one (D-275)", async () => {
		const tab = await browser.open(`${site.url}/rack/nowhere`);
		try {
			await tab.page.eval("localStorage.clear()");
			await tab.findByText("Nothing here");
			await tab.page.eval(`window.state = "waiting"; window.rocxAsks["updates.state"] = () => window.state; window.rocxAsks["updates.version"] = () => "1.2.0";
				window.checks = 0; window.rocxEffects["updates.check"] = () => { window.checks++; setTimeout(() => { window.state = "install"; }, 20); };
				window.every = []; const interval = window.setInterval; window.setInterval = (tick, ms, ...rest) => { window.every.push(ms); return interval(tick, ms === 5_000 ? 50 : ms, ...rest); }; 0`);
			await (await tab.findByRole("link", { name: "To the game" })).click();
			await tab.findByText("A new version of Rack is out. Install it over this one: your games stay.");
			assert.equal((await tab.findByRole("link", { name: "Download" })).attr("href"), "https://roc-solid.github.io/rack/rack.apk");
			assert.equal(await tab.page.eval("window.checks"), 1);
			assert.ok((await tab.page.eval("window.every")).includes(300_000), "and every five minutes");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("in a browser, which has no updates, the start asks about them as it wakes and not again (D-283)", async () => {
		const tab = await browser.open(`${site.url}/rack/nowhere`);
		try {
			await tab.page.eval("localStorage.clear()");
			await tab.findByText("Nothing here");
			await tab.page.eval(`window.asked = 0; const state = window.rocxAsks["updates.state"]; window.rocxAsks["updates.state"] = (arg) => { window.asked++; return state(arg); };
				window.every = []; const interval = window.setInterval; window.setInterval = (tick, ms, ...rest) => { window.every.push(ms); return interval(tick, ms, ...rest); }; 0`);
			await (await tab.findByRole("link", { name: "To the game" })).click();
			await until(() => tab.page.eval("window.every.includes(300_000)"), { what: "the start awake" });
			assert.ok((await tab.page.eval("window.asked")) > 0);
			assert.ok(!(await tab.page.eval("window.every")).includes(5_000));
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});
});
