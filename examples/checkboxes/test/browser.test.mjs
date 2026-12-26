// Million in a real browser, in each engine (Chromium, and Gecko: Zen or Firefox), hydrating
// strictly: two tabs on the boxes, a box checked in one showing in the other, live, and both
// counting it; then half a million boxes down, the rows there rendered as the grid scrolls, and a
// box checked there found checked by the other tab when it scrolls there too. The page never holds
// more than the rows that show. Each engine has a server of its own (the boxes start unchecked);
// an engine whose browser isn't there is skipped.
//
//   node --test 'examples/checkboxes/test/*.test.mjs'
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { eachEngine, launchBrowser } from "../../../packages/testing/index.mjs";
import { build, start } from "./million.mjs";

/** The tab's grid scrolled to the row box `index` is in. */
const scrollTo = (tab, index) => tab.page.eval(`(() => {
	const grid = document.querySelector(".grid");
	const columns = grid.querySelector(".row").querySelectorAll("input").length;
	grid.scrollTop = Math.floor(${index} / columns) * 28;
	return columns;
})()`);

/** Loses what the page says on its channels while `window.__offline` is set, as a network that went
 * does, counting each, and notes the tab's id. */
const OFFLINE = `(() => {
	const send = window.fetch;
	window.__lost = 0;
	window.fetch = (input, init) => {
		const url = String(input.url ?? input);
		if (window.__offline && url.includes("/rocx/live/send")) {
			window.__tab = new URL(url, location.href).searchParams.get("tab");
			window.__lost++;
			return Promise.reject(new TypeError("offline"));
		}
		return send(input, init);
	};
})();`;

const count = (tab) => tab.page.eval("document.querySelector('.checked').textContent");

eachEngine("Million in a browser", (engine) => {
	let app;
	let browser;
	before(async () => {
		browser = await launchBrowser({ engine });
		app = await start(await build());
	});
	after(async () => {
		await browser?.close();
		await app?.stop();
	});

	test("a box checked in one tab shows in the other, live, and both count it; half a million boxes down, the rows there are rendered as the grid scrolls", async () => {
		const a = await browser.open(`${app.url}/`);
		const b = await browser.open(`${app.url}/`);
		for (const tab of [a, b]) await tab.findByText("Live");
		assert.equal(await count(a), "0");
		assert.equal(await b.page.eval("document.querySelector('.online').textContent"), "2", "both tabs are online");

		// Box 5, checked in a: at once there, and soon in b.
		await (await a.getByLabelText("Box 5")).click();
		assert.equal(await (await a.getByLabelText("Box 5")).checked(), true);
		await a.page.wait("document.querySelector('.checked').textContent === '1'");
		await b.page.wait(`document.querySelector('[aria-label="Box 5"]').checked === true`);
		await b.page.wait("document.querySelector('.checked').textContent === '1'");

		// Half a million down in a: its rows are made as the grid gets there, and only those.
		const columns = await scrollTo(a, 500_000);
		assert.ok(columns >= 8 && columns <= 64, `${columns} boxes a row`);
		const far = await a.findByLabelText("Box 500,001");
		assert.equal(await far.checked(), false);
		await far.click();
		await b.page.wait("document.querySelector('.checked').textContent === '2'");
		assert.ok((await a.page.eval("document.querySelectorAll('.grid input').length")) < 64 * 60, "only the rows that show, and a few more");
		assert.equal(await a.page.eval(`document.querySelector('[aria-label="Box 1"]')`), null, "the first rows have gone");

		// b scrolls there too: the box is checked, from what b heard while it was elsewhere.
		await scrollTo(b, 500_000);
		await b.findByLabelText("Box 500,001");
		assert.equal(await (await b.getByLabelText("Box 500,001")).checked(), true);

		// Unchecked in b: a's count follows.
		await (await b.getByLabelText("Box 500,001")).click();
		await a.page.wait("document.querySelector('.checked').textContent === '1'");

		for (const tab of [a, b]) {
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console, []);
		}
	});

	test("a box checked while the server can't hear it (offline) shows checked, and is unchecked again once the page reads the boxes again", async () => {
		const tab = await browser.open(`${app.url}/`, { script: OFFLINE });
		await tab.findByText("Live");
		const before = await count(tab);
		await tab.page.eval("window.__offline = true");
		await (await tab.getByLabelText("Box 9")).click();
		assert.equal(await (await tab.getByLabelText("Box 9")).checked(), true);
		await tab.page.wait("window.__lost === 1");
		// Back: the stream says to read the boxes again (a resync), as it does when it opens again.
		await tab.page.eval("window.__offline = false");
		const id = await tab.page.eval("window.__tab");
		const asked = await app.client().request(`/rocx/live/send?tab=${id}`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify([{ channel: "/boxes", resync: true }]) });
		assert.ok(asked.status < 300, `${asked.status} ${asked.text}`);
		await tab.page.wait(`document.querySelector('[aria-label="Box 9"]').checked === false`);
		assert.equal(await count(tab), before);
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});
});
