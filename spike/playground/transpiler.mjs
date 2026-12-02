// Drives www/transpiler.html in Chromium and Gecko: the .rocx transpiler, in the page's own wasm,
// turns the textarea's markup into Roc, and again as it is typed into.
//
//   node spike/playground/transpiler.mjs http://127.0.0.1:18431/transpiler.html
import assert from "node:assert/strict";
import { launchBrowser } from "../../packages/testing/index.mjs";

const url = process.argv[2] ?? "http://127.0.0.1:18431/transpiler.html";
const report = {};
for (const engine of (process.env.ROCX_ENGINES ?? "chromium,gecko").split(",")) {
	const browser = await launchBrowser({ engine });
	if (!browser) {
		report[engine] = "no browser";
		continue;
	}
	try {
		const tab = await browser.open(url, { strict: false });
		await tab.page.wait("window.__transpiler", 30_000);
		const loaded = await tab.page.eval("window.__transpiler");
		const roc = () => tab.page.eval(`document.getElementById("roc").textContent`);
		assert.match(await roc(), /Html\.element\("main"/);
		// Typed as a paste would: the value set and one `input` event (the driver's `fill` left this
		// textarea as it was).
		const fill = (value) =>
			tab.page.eval(`(() => { const f = document.getElementById("rocx"); f.value = ${JSON.stringify(value)}; f.dispatchEvent(new Event("input", { bubbles: true })); return true; })()`);
		const text = await tab.page.eval(`document.getElementById("rocx").value`);
		const started = Date.now();
		await fill(text.replace("<h1>Hello, Roc Solid</h1>", "<h2 class=\"big\">Typed</h2>"));
		await tab.waitFor(async () => (await roc()).includes(`Html.element("h2", [Html.attr_literal("class", "big"),], [Html.text("Typed"),])`) || null);
		const typed_ms = Date.now() - started;
		await fill(text.replace("</main>", ""));
		const broken = await tab.waitFor(async () => ((await roc()).startsWith("Page.rocx:") ? await roc() : null));
		report[engine] = { load_ms: loaded.ms, typed_ms, broken: broken.slice(0, 200), errors: tab.errors };
	} catch (error) {
		report[engine] = { failed: String(error?.stack ?? error) };
	} finally {
		await browser.close();
	}
}
console.log(JSON.stringify(report, null, 1));
