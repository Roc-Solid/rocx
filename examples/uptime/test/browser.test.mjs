// The app in a real browser, in each engine (Chromium, and Gecko: Zen or Firefox), each page
// hydrated strictly: the status page follows a monitor down and up again without a reload, through
// the live channel; the subscribe form answers in place; and packages/admin's jobs console, the
// tree mounted at /admin/jobs (D-167), opens a job's drawer and filters in place, follows the queue
// live and runs a schedule now; its tables admin, the tree at /admin/db (D-168), searches and sorts
// a list in place and saves, refuses, adds and deletes rows; each on a SQLite file of its own. Each engine has a server and a target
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

	test("packages/admin's jobs console, a tree mounted at /admin/jobs (D-167): its own document; a job's drawer, Escape and a filter in place; the counts following the queue without a reload; Run now; the link back to the app loading its page", async () => {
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
		assert.equal(await tab.page.eval("document.querySelector('.chip .state').className"), "state state-done", "the state asked for, a tag drawn by its name");
		const states = await tab.page.eval("[...document.querySelectorAll('table.jobs tbody .state')].map((each) => each.textContent).join(',')");
		assert.ok(states.length > 0 && states.split(",").every((each) => each === "done"), states);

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

eachEngine("the tables admin in a browser", (engine) => {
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

	test("packages/admin's tables admin, a tree mounted at /admin/db (D-168): a list searched and sorted in place; a row saved, refused with what was sent kept, added and deleted, each saying so, with no reload", async () => {
		const { app, db } = running;
		const id = await watch(db, target, { name: "Acme Ledger", path: "/ledger" });
		const person = await admin(app);
		const tab = await browser.open(`${app.url}/admin/db/monitors`, { cookies: person.cookies });
		await tab.findByRole("heading", { level: 1, name: /^Monitors/ });
		assert.equal(await tab.page.eval("document.body.className"), "rocx-admin", "the tree's own document, none of the app's layout");
		const loads = await tab.page.eval("performance.getEntriesByType('navigation').length");
		const at = () => tab.page.eval("location.pathname + location.search");
		const names = () => tab.page.eval(`[...document.querySelectorAll("tbody tr")].map((row) => row.cells[1]?.textContent.trim()).join("|")`);
		const notice = () => tab.page.eval(`document.querySelector(".notice")?.textContent.trim() ?? ""`);

		// The search, in place.
		await (await tab.getByRole("searchbox", { name: "Search" })).fill("ledger");
		await (await tab.getByRole("button", { name: "Search" })).click();
		await tab.waitFor(async () => (await at()) === "/admin/db/monitors?q=ledger" && (await names()) === "Acme Ledger", { ms: 8000 });

		// A heading sorts, and again the other way.
		await (await tab.getByRole("link", { name: "Clear" })).click();
		await tab.waitFor(async () => (await at()) === "/admin/db/monitors" && (await names()).includes("|"), { ms: 8000 });
		const arrow = () => tab.page.eval(`document.querySelector("thead a.on")?.textContent ?? ""`);
		await tab.page.click("thead th:nth-child(2) a");
		// The list read again, and its links with it, before the heading is clicked again.
		await tab.waitFor(async () => (await at()).includes("sort=name") && (await arrow()).includes("▲"), { ms: 8000 });
		await tab.page.click("thead th:nth-child(2) a");
		await tab.waitFor(async () => (await at()).includes("sort=-name"), { ms: 8000 });
		await tab.waitFor(async () => {
			const shown = (await names()).split("|");
			return shown.length > 1 && shown.join("|") === [...shown].sort().reverse().join("|");
		}, { ms: 8000 });

		// A row's form: saved, then refused by the table's check, what was typed kept.
		await (await tab.getByRole("link", { name: String(id) })).click();
		await tab.findByRole("heading", { level: 1, name: "Acme Ledger" });
		await (await tab.getByLabelText("Name")).fill("Acme Ledger EU");
		await (await tab.getByRole("button", { name: "Save" })).click();
		await tab.waitFor(async () => (await at()) === `/admin/db/monitors/row?k.id=${id}&done=saved` && (await notice()) === "Saved.", { ms: 8000 });
		assert.equal((await db.sql`select name from monitors where id = ${id}`)[0].name, "Acme Ledger EU");
		await (await tab.getByLabelText("Expected status")).fill("99");
		await (await tab.getByRole("button", { name: "Save" })).click();
		const refused = await tab.findByRole("alert", {}, { ms: 8000 });
		assert.match(refused.node.text, /Not saved/);
		assert.equal(await tab.page.eval(`document.querySelector("input[name='v.expected_status']").value`), "99", "what was sent, kept");

		// A subscriber added, then deleted.
		await (await tab.getByRole("link", { name: "Subscribers" })).click();
		await tab.findByRole("heading", { level: 1, name: /^Subscribers/ });
		await (await tab.getByRole("link", { name: "Add" })).click();
		await (await tab.findByLabelText("Email")).fill("grace@example.com");
		await (await tab.getByRole("button", { name: "Add" })).click();
		await tab.waitFor(async () => (await at()).includes("done=created") && (await notice()) === "Added.", { ms: 8000 });
		await (await tab.getByRole("link", { name: "Delete" })).click();
		await (await tab.findByRole("button", { name: "Delete" })).click();
		await tab.waitFor(async () => (await at()) === "/admin/db/subscribers?done=deleted" && (await notice()) === "Deleted.", { ms: 8000 });
		assert.equal((await db.sql`select count(*) as n from subscribers where email = ${"grace@example.com"}`)[0].n, 0);
		assert.equal(await tab.page.eval("performance.getEntriesByType('navigation').length"), loads, "no reload, all along");

		// The link back to the app's own admin: its document loaded.
		await (await tab.getByRole("link", { name: "Status admin" })).click();
		await tab.findByRole("heading", { level: 1, name: "Admin" });
		assert.notEqual(await tab.page.eval("document.body.className"), "rocx-admin", "the app's layout again");
		assert.deepEqual(tab.errors, []);
	});
});
