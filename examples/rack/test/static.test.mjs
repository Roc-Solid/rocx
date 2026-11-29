// Rack as it is deployed to the web: `rocx build --static` (D-073), a folder of files under a base
// (/rack/) that any static host serves, with no server at all. The copy has every page and nothing
// only a server answers; served as plain files, it hydrates strictly, plays a game kept in
// localStorage through a reload, and goes to the games played in place (the page's file, from the
// copy). Gecko when there is one, else Chromium; skipped with neither.
//
//   node --test 'examples/rack/test/*.test.mjs'
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { findGecko, launchBrowser, withBuildLock } from "../../../packages/testing/index.mjs";
import { roc, rocxBinary } from "../../../server/build.mjs";
import { serve } from "../../../web/test/serve.mjs";
import { dir } from "./app.mjs";

let host;
let built;
let site;
let browser;

before(async () => {
	browser = await launchBrowser({ engine: (await findGecko()) ? "gecko" : "chromium" });
	if (!browser) return;
	host = mkdtempSync(join(tmpdir(), "rack-static-"));
	const { DATABASE_URL: _postgres, ...env } = process.env;
	// Under the build lock: the other test file's build writes the same Generated/.
	const ran = await withBuildLock(dir, async () => spawnSync(rocxBinary(), ["build", dir, "--static", join(host, "rack"), "--base", "/rack/"], { env: { ...env, ROC: roc() }, encoding: "utf8" }));
	built = { status: ran.status, out: ran.stdout, err: ran.stderr };
	site = await serve(host);
});

after(async () => {
	await browser?.close();
	await site?.close();
	if (host) rmSync(host, { recursive: true, force: true });
});

test("the static copy: both pages and the local plugin's script, and nothing only a server answers", (t) => {
	if (!browser) return t.skip("no browser");
	assert.equal(built.status, 0, built.err);
	for (const file of ["index.html", "games/index.html", "404.html", "rocx/start.js", "rocx/app.wasm", "rocx/plugins/local/local.js"]) {
		assert.ok(existsSync(join(host, "rack", file)), `${file} in the copy`);
	}
	assert.doesNotMatch(`${built.out}${built.err}`, /only a server answers|guarded|no page of/, "nothing left out");
});

test("served as plain files: a game kept through a reload, and the games played in place", async (t) => {
	if (!browser) return t.skip("no browser");
	const tab = await browser.open(`${site.url}/rack/`);
	try {
		await tab.findByText("New game");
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
