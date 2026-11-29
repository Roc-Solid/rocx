// The app in a real browser, in each engine (Chromium, and Gecko: Zen or Firefox), each page
// hydrated strictly: the status page follows a monitor down and up again without a reload, through
// the live channel; the subscribe form answers in place; and packages/admin's jobs console, the
// tree mounted at /admin/jobs (D-167), opens a job's drawer and filters in place, follows the queue
// live and runs a schedule now, on a SQLite file of its own. Each engine has a server and a target
// of its own; an engine whose browser isn't there is skipped.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { eachEngine, launchBrowser } from "../../../packages/testing/index.mjs";
import { admin, build, check, fakeTarget, start, watch } from "./uptime.mjs";

eachEngine("the status page in a browser", (engine) => {
	let target;
	let running;
	let browser;
	before(async () => {
		browser = await launchBrowser({ engine });
		target = await fakeTarget();
		running = await start(await build(), target);
	});
	after(async () => {
		await browser?.close();
		await running?.stop();
		await target?.close();
	});

	test("the status page follows a monitor down and up again, live, without a reload", async () => {
		const { app, db } = running;
		const id = await watch(db, target, { name: "Acme Checkout", path: "/checkout", threshold: 1 });
		const tab = await browser.open(`${app.url}/`);
		await tab.findByText("Live");
		await tab.findByRole("heading", { level: 1, name: "All systems operational" });
		const loads = await tab.page.eval("performance.getEntriesByType('navigation').length");

		target.status = 500;
		await check(db, id);
		await tab.findByRole("heading", { level: 1, name: "Partial outage" });
		await tab.findByRole("heading", { level: 2, name: "Happening now" });
		await tab.findByRole("link", { name: "Acme Checkout is down" });
		await tab.findByText("Outage");

		target.status = 200;
		await check(db, id);
		await tab.findByRole("heading", { level: 1, name: "All systems operational" });
		await tab.waitFor((dom) => dom.queryByRole("heading", { level: 2, name: "Happening now" }) === null);
		assert.equal(await tab.page.eval("performance.getEntriesByType('navigation').length"), loads, "no reload");
		assert.equal(await tab.page.eval("document.querySelector('[aria-live]').textContent"), "Acme Checkout is back: its incident is resolved.");
		assert.deepEqual(tab.errors, []);
	});

	test("subscribing from the status page answers in place", async () => {
		const { app, db } = running;
		const tab = await browser.open(`${app.url}/`);
		await tab.findByText("Live");
		await (await tab.getByLabelText("Get an email when an incident opens or closes")).fill("linus@example.com");
		await (await tab.getByRole("button", { name: "Subscribe" })).click();
		await tab.findByText("Subscribed: linus@example.com hears about incidents as they open and close.");
		assert.equal(await tab.page.eval("location.pathname"), "/");
		const [{ count }] = await db.sql`select count(*) as count from subscribers where email = 'linus@example.com'`;
		assert.equal(count, 1);
		assert.deepEqual(tab.errors, []);
	});
});

eachEngine("the jobs console in a browser", (engine) => {
	let target;
	let running;
	let browser;
	before(async () => {
		browser = await launchBrowser({ engine });
		target = await fakeTarget();
		running = await start(await build(), target);
	});
	after(async () => {
		await browser?.close();
		await running?.stop();
		await target?.close();
	});

	// Skipped in Gecko until branch gecko-ci lands: there the engine answers a read the page refreshes
	// (`refresh!`, or its query changing back) from the answers the document came with, never asking
	// the server again, so the counts don't follow and the overview keeps another page's data. gecko-ci
	// fixes the engine and removes this skip (TODO.md, Tests and CI).
	const reason = engine === "gecko" && "Gecko: a refreshed read is answered from the document's seeded answers (the engine's bug, branch gecko-ci)";
	test("packages/admin's jobs console, a tree mounted at /admin/jobs (D-167): its own document; a job's drawer, Escape and a filter in place; the counts following the queue without a reload; Run now; the link back to the app loading its page", { skip: reason }, async () => {
		const { app, db } = running;
		const id = await watch(db, target, { name: "Acme Search", path: "/search" });
		await check(db, id);
		const person = await admin(app);
		const tab = await browser.open(`${app.url}/admin/jobs`, { cookies: person.cookies });
		await tab.findByRole("heading", { level: 1, name: "Jobs" });
		await tab.findByText("Live");
		assert.equal(await tab.page.eval("document.body.className"), "rocx-admin", "the tree's own document, none of the app's layout");
		const loads = await tab.page.eval("performance.getEntriesByType('navigation').length");
		const all = async () => Number(await tab.page.eval("document.querySelector('.metric strong').textContent"));

		// A job's drawer, in place, and Escape closes it.
		await (await tab.findAllByRole("link", { name: /^check ?#\d+$/ }))[0].click();
		const drawer = await tab.findByRole("dialog");
		assert.match(drawer.node.text, /Timeline/);
		assert.match(await tab.page.eval("location.search"), /^\?id=\d+$/);
		assert.match(await tab.page.eval("document.title"), /^Job #\d+ · Jobs$/);
		await drawer.press("Escape");
		await tab.waitFor((dom) => dom.queryByRole("dialog") === null);
		assert.equal(await tab.page.eval("location.search"), "");

		// A filter, in place.
		await tab.page.click(".side-nav a[href$='state=done']");
		await tab.findByRole("heading", { level: 1, name: "Done jobs" });
		assert.equal(await tab.page.eval("document.title"), "Done jobs");

		// The counts follow the queue, through the tree's stream, without a reload.
		const before = await all();
		await check(db, id);
		await tab.waitFor(async () => (await all()) > before, { ms: 8000 });

		// Run now: the schedule's job queued, the page where it was.
		await (await tab.getByRole("link", { name: "Overview" })).click();
		await tab.findByRole("heading", { level: 2, name: "Schedules" });
		const nightly = (await db.jobs({ kind: "nightly" })).length;
		await tab.page.click(".schedules li:last-child form button");
		await tab.waitFor(async () => (await db.jobs({ kind: "nightly" })).length > nightly, { ms: 8000 });
		assert.equal(await tab.page.eval("performance.getEntriesByType('navigation').length"), loads, "no reload, all along");

		// The link back to the app's own admin: another tree's page, its document loaded.
		await (await tab.getByRole("link", { name: "Status admin" })).click();
		await tab.findByRole("heading", { level: 1, name: "Admin" });
		assert.notEqual(await tab.page.eval("document.body.className"), "rocx-admin", "the app's layout again");
		assert.deepEqual(tab.errors, []);
	});
});
