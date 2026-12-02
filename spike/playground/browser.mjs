// Drives the playground spike's page in Chromium and Gecko: the compiler builds the page in the
// browser, the engine mounts it, a click counts; then an edited page builds again, and a broken
// one shows the compiler's error. Prints each engine's timings.
//
//   node spike/playground/serve.mjs 18431 &   # then:
//   node spike/playground/browser.mjs http://127.0.0.1:18431/index.html
import assert from "node:assert/strict";
import { launchBrowser } from "../../packages/testing/index.mjs";

const url = process.argv[2] ?? "http://127.0.0.1:18431/index.html";
const engines = (process.env.ROCX_ENGINES ?? "chromium,gecko").split(",");
const report = {};

for (const engine of engines) {
	const browser = await launchBrowser({ engine });
	if (!browser) {
		report[engine] = "no browser";
		continue;
	}
	try {
		const tab = await browser.open(url, { strict: false });
		const results = async (n) => {
			await tab.page.wait(`window.__playground && window.__playground.length >= ${n}`, 120_000);
			return tab.page.eval("window.__playground");
		};
		const first = (await results(1))[0];
		assert.equal(first.ok, true, JSON.stringify(first));

		const button = await tab.findByRole("button", { name: /Clicked/ }, { ms: 5000 });
		await button.click();
		await button.click();
		await tab.findByText("Clicked 2 times", undefined, { ms: 5000 });

		// An edit: a different heading, built again (only the page is sent).
		const source = await tab.getByRole("textbox");
		const text = await tab.page.eval(`document.getElementById("source").value`);
		await source.fill(text.replace("Hello, Roc Solid", "Edited in the browser"));
		await (await tab.getByRole("button", { name: "Build" })).click();
		const second = (await results(2))[1];
		assert.equal(second.ok, true, JSON.stringify(second));
		await tab.findByText("Edited in the browser", undefined, { ms: 5000 });

		// A mistake: the compiler's error, and no crash.
		await source.fill(text.replace("count!() + 1", "count!() + \"one\""));
		await (await tab.getByRole("button", { name: "Build" })).click();
		const third = (await results(3))[2];
		assert.equal(third.ok, false);
		const log = await tab.page.eval(`document.getElementById("log").textContent`);

		// The page again, as the edit was: a fourth build, warm.
		await source.fill(text);
		await (await tab.getByRole("button", { name: "Build" })).click();
		const fourth = (await results(4))[3];
		assert.equal(fourth.ok, true, JSON.stringify(fourth));

		report[engine] = { first, second: second.build_ms, fourth: fourth.build_ms, error_log_starts: log.slice(0, 600), errors: tab.errors };
	} catch (error) {
		report[engine] = { failed: String(error?.stack ?? error) };
	} finally {
		await browser.close();
	}
}
console.log(JSON.stringify(report, null, 1));
