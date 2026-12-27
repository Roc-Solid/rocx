// The pomodoro in a real browser, in each engine (Chromium, and Gecko: Zen or Firefox), hydrating
// strictly: started, the title counting down, paused and kept, reset; then a whole focus session
// gone by (the page's clock moved on 25 minutes, as a tab the browser slowed down finds it): the
// chime and the buzz asked for, the session recorded and today's count read again, and the break
// set up, waiting; then one the server fails to record, said so and sent again. Each engine has a server of its own (today's count starts at nothing); an
// engine whose browser isn't there is skipped.
//
//   node --test 'examples/pomodoro/test/*.test.mjs'
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { eachEngine, launchBrowser, until } from "../../../packages/testing/index.mjs";
import { built, started } from "./app.mjs";

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

/** The page's clock made movable (`window.skew`), and what the sound and the buzz are asked for kept
 * (`window.asked`) instead of played. */
const rig = `(() => {
	const real = Date.now.bind(Date);
	window.skew = 0;
	Date.now = () => real() + window.skew;
	window.asked = [];
	window.Audio = function (url) { window.asked.push(["sound", url]); return { play: () => Promise.resolve() }; };
	Object.defineProperty(navigator, "vibrate", { configurable: true, value: (pattern) => (window.asked.push(["buzz", pattern]), true) });
	return true;
})()`;

const click = (tab, name) => tab.page.eval(`[...document.querySelectorAll("button")].find((each) => each.textContent.trim() === ${JSON.stringify(name)}).click()`);
const timer = (tab) => tab.page.eval(`document.querySelector('[role="timer"]').getAttribute("aria-label")`);

// The page offers a phone's app its updates (`Updates.ready!`), and a browser has none: the engine it
// downloads can't open a stream (D-283), some 20 KB it would never use.
test("the phone's updates bring a browser no streams", async () => {
	const { statics } = await built();
	const folder = statics.map((each) => join(each, "rocx")).find((each) => { try { return readdirSync(each).includes("app.wasm"); } catch { return false; } });
	const engine = readdirSync(folder).find((name) => /^engine-[0-9a-f]{16}\.wasm$/.test(name));
	const asked = WebAssembly.Module.imports(new WebAssembly.Module(readFileSync(join(folder, engine)))).map((each) => each.name);
	assert.ok(asked.includes("js_timer"), "the engine's own imports are read");
	assert.deepEqual(asked.filter((name) => /stream/.test(name)), []);
});

eachEngine("the pomodoro in a browser", (engine) => {
	let run;
	let browser;
	before(async () => {
		browser = await launchBrowser({ engine });
		run = await started();
	});
	after(async () => {
		await browser?.close();
		await run?.stop();
	});

	test("start, the title counting down; pause, the time kept; reset, a whole session again", async () => {
		const tab = await browser.open(`${run.app.url}/`);
		try {
			await tab.findByText("Start");
			await tab.page.eval(rig);
			await click(tab, "Start");
			await until(async () => /^24:5\d · Focus$/.test(await tab.page.eval("document.title")), { what: "the title counting down" });
			await click(tab, "Pause");
			const kept = await timer(tab);
			assert.match(kept, /^24:5\d left$/);
			await tab.findByText("Start");
			await sleep(1300);
			assert.equal(await timer(tab), kept, "paused, it doesn't move");
			assert.equal(await tab.page.eval("document.title"), "Pomodoro");
			await click(tab, "Reset");
			await until(async () => (await timer(tab)) === "25:00 left", { what: "a whole session again" });
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("a whole focus session gone by: the chime and the buzz, the session recorded, the break set up", async () => {
		const tab = await browser.open(`${run.app.url}/`);
		try {
			await tab.findByText("0 of 8 focus sessions today");
			await tab.page.eval(rig);
			await click(tab, "Start");
			await until(async () => /^24:5\d left$/.test(await timer(tab)), { what: "the timer running" });
			await tab.page.eval("window.skew = 25 * 60 * 1000");
			await tab.findByText("1 of 8 focus sessions today");
			assert.equal(await timer(tab), "05:00 left");
			assert.equal(await tab.page.eval(`document.querySelector('.modes [aria-pressed="true"]').textContent.trim()`), "Break");
			await tab.findByText("Start");
			const asked = await tab.page.eval("window.asked");
			assert.deepEqual(asked, [["sound", "/sounds/done.wav"], ["buzz", [300, 150, 300]]]);
			assert.equal(await tab.page.eval(`document.querySelector(".fill").style.width`), "12.5%");
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});

	test("a session the server can't record: said so, and tried again", async () => {
		// The first post is answered as a server that failed answers it.
		const failing = `(() => {
			const send = window.fetch;
			window.failing = true;
			window.fetch = (input, init) => {
				const url = typeof input === "string" ? input : input.url;
				if (window.failing && (init?.method ?? input.method) === "POST" && url.endsWith("/api/sessions")) return Promise.resolve(new Response("Internal server error", { status: 500 }));
				return send(input, init);
			};
		})();`;
		const tab = await browser.open(`${run.app.url}/`, { script: failing });
		try {
			const count = async () => Number(/(\d+) of 8 focus sessions today/.exec(await tab.page.eval("document.querySelector('.count').textContent"))[1]);
			const before = await count();
			await tab.page.eval(rig);
			await click(tab, "Start");
			await until(async () => /^24:5\d left$/.test(await timer(tab)), { what: "the timer running" });
			await tab.page.eval("window.skew = 25 * 60 * 1000");
			const alert = await tab.findByRole("alert");
			assert.match(alert.text, /^A session wasn't recorded: Internal server error/);
			assert.equal(await count(), before);
			await tab.page.eval("window.failing = false");
			await click(tab, "Try again");
			await until(async () => (await count()) === before + 1, { what: "the session recorded" });
			await until(async () => !(await tab.dom()).queryByRole("alert"), { what: "the alert gone" });
			assert.deepEqual(tab.errors, []);
		} finally {
			tab.close();
		}
	});
});
