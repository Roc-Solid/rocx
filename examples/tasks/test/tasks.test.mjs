// The app, tested as people use it in a real browser, in each engine (Chromium, and Gecko: Zen or
// Firefox), and the server's log as it answers. What HTTP alone shows (pages, plain forms, the
// runtime's posts, the endpoints as JSON, the database) is in Roc, test/TasksOverHttp.roc
// (`rocx test examples/tasks`). The app is built once (rocx generate, the browser's wasm, the
// server), and started against a SQLite file of the tests' own, which its migrations make and seed.
// Each test that changes things makes a list of its own first (a browser's named for its engine),
// so the tests don't lean on each other. No database server is needed.
//
//   node --test 'examples/tasks/test/*.test.mjs'
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { join } from "node:path";
import { buildForTests, eachEngine, startServer, testSqlite, launchBrowser, until, repo } from "../../../packages/testing/index.mjs";

let db;
let app;

before(async () => {
	const built = await buildForTests(join(repo, "examples", "tasks"));
	db = testSqlite();
	app = await startServer(built.server, { statics: built.statics, database: db.url });
});

after(async () => {
	await app?.stop();
	await db?.drop();
});

/** A list of the test's own, made with the front page's form, as a browser without JavaScript would: its id. */
async function newList(person, name) {
	await person.get("/");
	const made = await person.post("/api", { name });
	assert.equal(made.status, 303);
	const id = /^\/lists\/(\d+)$/.exec(made.location)?.[1];
	assert.ok(id, `a new list's page, not ${made.location}`);
	return id;
}

/**
 * Notes each add the list's form sends (`POST /api/lists/:id`): its body's type and the body. While
 * `window.__holdAdds` is set, holds them back, as a slow network might, until `window.__letAddsGo()`
 * sends them (it answers how many).
 */
const HOLD_ADDS = `(() => {
	const send = window.fetch;
	window.__sent = [];
	window.__held = [];
	window.fetch = async (input, init) => {
		const url = typeof input === "string" ? input : input.url;
		if ((init?.method ?? input.method) === "POST" && /\\/api\\/lists\\/\\d+$/.test(url)) {
			window.__sent.push({ type: new Headers(init?.headers).get("content-type"), body: String(init?.body) });
			if (window.__holdAdds) await new Promise((go) => window.__held.push(go));
		}
		return send(input, init);
	};
	window.__letAddsGo = () => {
		window.__holdAdds = false;
		const held = window.__held.splice(0);
		for (const go of held) go();
		return held.length;
	};
})();`;

/** A task added to the list `id` with its form, without JavaScript: its id, from the database. */
async function addTask(person, id, fields) {
	await person.get(`/lists/${id}`);
	const added = await person.post(`/api/lists/${id}`, { due: "", assignee: "", ...fields });
	assert.equal(added.status, 303);
	const [row] = await db.sql`select cast(id as text) as id from tasks where list_id = ${Number(id)} and title = ${fields.title}`;
	return row.id;
}

test("the middleware logs every answer, and refuses a change from another site", async () => {
	const stranger = app.client({ origin: "https://elsewhere.example" });
	const refused = await stranger.post("/api/tasks/toggle", { id: "1", done: "true" });
	assert.equal(refused.status, 403);
	await app.client().get("/lists/2");
	await until(() => app.logs().some((line) => line.msg === "answered" && line.path === "/lists/2" && line.status === 200));
	const line = app.logs().find((line) => line.msg === "answered" && line.path === "/lists/2");
	assert.equal(line.method, "GET");
	assert.equal(typeof line.ms, "number");
	assert.ok(app.logs().some((line) => line.msg === "answered" && line.path === "/api/tasks/toggle" && line.status === 403) === false, "the platform refuses it before the middleware runs");
});

// ---- In a browser ----

eachEngine("in a browser", (engine) => {
	let browser;
	before(async () => {
		browser = await launchBrowser({ engine });
	});
	after(async () => {
		await browser?.close();
	});

	/** A tab on the list `id`, hydrated strictly: a page that isn't what the browser's half renders throws. */
	function openList(id, query = "", options = {}) {
		return browser.open(`${app.url}/lists/${id}${query}`, options);
	}

	/**
	 * Waits until nothing on the page is moving: rows glide to their places when the list changes
	 * (`transition:move`), and a click aimed at a button that a row is gliding past lands on the row.
	 */
	function still(tab) {
		return until(async () => (await tab.page.eval("document.getAnimations().length")) === 0, { what: "the page to stop moving" });
	}

	test("ticking a task shows at once, saves, and the counts follow", async () => {
		const person = app.client();
		const id = await newList(person, `Browser chores (${engine})`);
		const task = await addTask(person, id, { title: "Feed the cat" });
		await addTask(person, id, { title: "Walk the dog" });
		const tab = await openList(id);
		await (await tab.getByRole("checkbox", { name: "Feed the cat" })).click();
		await tab.waitFor((dom) => dom.getByRole("checkbox", { name: "Feed the cat" }).attr("aria-checked") === "true");
		await tab.findByText("1 open");
		await until(async () => (await db.sql`select done from tasks where id = ${Number(task)}`)[0].done === 1, { what: "the task done in the database" });
		// Read again once it is in: the layout's count down the side too.
		await tab.findByRole("link", { name: `Browser chores (${engine}) 1 open` });
		assert.deepEqual(tab.errors, []);
		// It went with fetch: the page wasn't loaded again, only read.
		assert.ok((await tab.requested()).includes("/api/tasks/toggle"));
		await tab.close();
	});

	test("a filter's link changes the query alone: the page stays, the tasks shown follow, and no page is fetched", async () => {
		const person = app.client();
		const id = await newList(person, `Browser filters (${engine})`);
		const watered = await addTask(person, id, { title: "Water the plants" });
		await addTask(person, id, { title: "Sweep the porch" });
		await person.submit("/api/tasks/toggle", { id: watered, done: "true" });
		const tab = await openList(id);
		// Resting on the link first fetches nothing ahead either: the query alone changes, in place.
		const done = await tab.getByRole("link", { name: "Done 1" });
		await restOn(tab, done);
		await done.click();
		await until(async () => (await tab.page.eval("location.search")) === "?show=done", { what: "the address's filter" });
		await tab.waitFor((dom) => dom.queryAllByRole("checkbox").map((box) => box.name).join() === "Water the plants");
		assert.equal((await tab.getByRole("link", { name: "Done 1" })).attr("aria-current"), "page");
		assert.equal((await tab.getByRole("link", { name: "All 2" })).attr("aria-current"), null);
		assert.ok(!(await tab.requested()).includes(`/lists/${id}`), "no page fetched for the new address");
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});

	test("adding, moving and deleting tasks without leaving the page", async () => {
		const person = app.client();
		const id = await newList(person, `Browser errands (${engine})`);
		await addTask(person, id, { title: "Post the letter" });
		const tab = await openList(id, "", { script: HOLD_ADDS });
		// An empty title isn't sent: the form's handler checks it with its LiveForm first, and every
		// issue shows.
		await (await tab.getByRole("button", { name: "Add" })).click();
		await tab.findByText("Fill this in");
		assert.equal(await tab.page.eval("window.__sent.length"), 0, "nothing sent");
		await (await tab.getByLabelText("New task")).fill("Return the books");
		// Sent with Enter from the title field, its answer held back: the task shows at once, a guess
		// in the list's optimistic store, still saving (its title not yet a link), and the form starts
		// afresh where it is, the field empty, no issue shown, and focus still in it for the next.
		await tab.page.eval("window.__holdAdds = true");
		await (await tab.getByLabelText("New task")).press("Enter");
		await until(async () => await tab.page.eval(`[...document.querySelectorAll("li.task.saving")].some((li) => li.textContent.includes("Return the books"))`), { what: "the task guessed, still saving" });
		assert.ok(!(await tab.dom()).queryByRole("link", { name: "Return the books" }), "a guess, not yet the server's");
		await until(async () => (await (await tab.getByLabelText("New task")).value()) === "", { what: "the title field emptied" });
		assert.ok(!(await tab.dom()).queryByText("Fill this in"), "no issue shown");
		assert.equal((await tab.getByLabelText("New task")).attr("aria-invalid"), "false");
		assert.equal(await tab.page.eval("document.activeElement?.id ?? null"), "field-title", "the title field keeps focus");
		// The guessed row, marked to tell it from one made anew.
		assert.equal(await tab.page.eval(`(() => { const row = [...document.querySelectorAll("li.task")].find((li) => li.textContent.includes("Return the books")); if (row) row.__guessed = true; return !!row; })()`), true);
		// It went as the form's fields, written by the form the endpoint reads them with (D-249), with
		// the key the page gave the task: a UUID.
		const [sent] = await tab.page.eval("window.__sent");
		assert.equal(sent.type, "application/x-www-form-urlencoded");
		const key = /^title=Return%20the%20books&key=([0-9a-f-]{36})$/.exec(sent.body)?.[1];
		assert.ok(key, `the title and a key, not ${sent.body}`);
		// Once in, the server's row is the guessed one: the same element, now a link, not one fading in.
		assert.equal(await tab.page.eval("window.__letAddsGo()"), 1);
		await tab.findByRole("link", { name: "Return the books" });
		assert.equal(await tab.page.eval(`[...document.querySelectorAll("li.task")].find((li) => li.textContent.includes("Return the books"))?.__guessed ?? false`), true, "the guessed row is the server's");
		assert.equal((await db.sql`select key from tasks where list_id = ${Number(id)} and title = 'Return the books'`)[0]?.key, key);
		// What the live form says is typed is what the field shows: left empty now, it says so at once,
		// with nothing sent.
		await tab.page.eval("document.activeElement.blur()");
		await tab.findByText("Fill this in");
		assert.equal((await tab.getByLabelText("New task")).attr("aria-invalid"), "true");
		await until(async () => (await db.sql`select count(*) as n from tasks where list_id = ${Number(id)}`)[0].n === 2, { what: "the task in the database" });
		await still(tab);
		await (await tab.findByRole("button", { name: "Move up: Return the books" })).click();
		await until(async () => (await tab.dom()).getAllByRole("checkbox")[0]?.name === "Return the books", { what: "the task moved up on the page" });
		await until(async () => (await db.sql`select title from tasks where list_id = ${Number(id)} order by position`)[0]?.title === "Return the books", { what: "the task moved up in the database" });
		await still(tab);
		await (await tab.getByRole("button", { name: "Delete: Post the letter" })).click();
		await until(async () => !(await tab.dom()).queryByRole("link", { name: "Post the letter" }), { what: "the task gone from the page" });
		await until(async () => (await db.sql`select count(*) as n from tasks where list_id = ${Number(id)}`)[0].n === 1, { what: "the task gone from the database" });
		assert.deepEqual(tab.errors, []);
		assert.deepEqual(tab.console.filter((line) => line.type === "error"), []);
		await tab.close();
	});

	test("a change the server refuses is undone, says why, and Dismiss reads the list again", async () => {
		const person = app.client();
		const id = await newList(person, `Browser refusals (${engine})`);
		const task = await addTask(person, id, { title: "Someone else's task" });
		const tab = await openList(id);
		// Deleted in another tab, then ticked in this one: the server says there's no such task.
		assert.equal((await person.json("/api/tasks/delete", { id: Number(task) })).status, 200);
		await (await tab.getByRole("checkbox", { name: "Someone else's task" })).click();
		const alert = await tab.findByRole("alert");
		assert.match(alert.text, /that task isn't there any more/);
		assert.equal((await tab.getByRole("checkbox", { name: "Someone else's task" })).attr("aria-checked"), "false");
		await still(tab);
		await (await tab.getByRole("button", { name: "Dismiss" })).click();
		await until(async () => !(await tab.dom()).queryByRole("alert"), { what: "the alert gone" });
		await tab.findByText("Nothing on this list yet. Add the first task below.");
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});

	test("deleting a task another tab has deleted already leaves it gone: the list is read again", async () => {
		const person = app.client();
		const id = await newList(person, `Browser twice gone (${engine})`);
		const task = await addTask(person, id, { title: "Return the ladder" });
		await addTask(person, id, { title: "Oil the hinges" });
		const tab = await openList(id);
		assert.equal((await person.json("/api/tasks/delete", { id: Number(task) })).status, 200);
		await (await tab.getByRole("button", { name: "Delete: Return the ladder" })).click();
		// Gone at once, a guess; and still gone once the delete is answered, no more "Saving…".
		await until(async () => (await tab.requested()).includes("/api/tasks/delete"), { what: "the delete sent" });
		await until(async () => await tab.page.eval("document.querySelector('.status .saving').hidden"), { what: "the delete answered" });
		await still(tab);
		assert.ok(!(await tab.dom()).queryByRole("link", { name: "Return the ladder" }), "the task doesn't come back");
		await tab.findByText("1 open");
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});

	test("a task's page starts filled in with the task, checks it as it is typed, and saves", async () => {
		const person = app.client();
		const id = await newList(person, `Browser edits (${engine})`);
		const task = await addTask(person, id, { title: "Wrap the gifts", due: "2030-12-20", assignee: "jun" });
		const tab = await browser.open(`${app.url}/tasks/${task}`);
		// Hydrated strictly over the server's page: the form the browser makes starts with the task too
		// (LiveForm.filled!).
		assert.equal(await (await tab.getByLabelText("Title")).value(), "Wrap the gifts");
		assert.equal(await (await tab.getByLabelText("Due")).value(), "2030-12-20");
		// Emptied and left: the same check the endpoint makes shows under it, before anything is sent.
		await (await tab.getByLabelText("Title")).fill("");
		await (await tab.getByLabelText("Notes")).focus();
		await tab.findByText("Fill this in");
		await (await tab.getByLabelText("Title")).fill("Wrap the presents");
		await until(async () => !(await tab.dom()).queryByText("Fill this in"), { what: "the issue gone as it is typed" });
		await (await tab.getByRole("button", { name: "Save" })).click();
		await until(async () => new URL(await tab.page.eval("location.href")).pathname === `/lists/${id}`, { what: "back on the list" });
		const [row] = await db.sql`select title, due, assignee from tasks where id = ${Number(task)}`;
		assert.deepEqual(row, { title: "Wrap the presents", due: "2030-12-20", assignee: "jun" });
		assert.deepEqual(tab.errors, []);
		assert.deepEqual(tab.console.filter((line) => line.type === "error"), []);
		await tab.close();
	});

	test("a task's page says when a save fails for no field's sake: the task was deleted in another tab", async () => {
		const person = app.client();
		const id = await newList(person, `Browser too late (${engine})`);
		const task = await addTask(person, id, { title: "Call the plumber" });
		const tab = await browser.open(`${app.url}/tasks/${task}`);
		assert.equal((await person.json("/api/tasks/delete", { id: Number(task) })).status, 200);
		await (await tab.getByLabelText("Title")).fill("Call the electrician");
		await (await tab.getByRole("button", { name: "Save" })).click();
		// Said by the button (`LiveForm.problem!`), and what was typed is still there.
		await until(async () => (await tab.page.eval("document.querySelector('.edit .problem')?.textContent ?? ''")) !== "", { what: "why it didn't save" });
		assert.equal(await (await tab.getByLabelText("Title")).value(), "Call the electrician");
		assert.deepEqual(tab.errors, []);
		await tab.close();
	});

	test("leaving a task's page with changes not saved asks first (use_before_leave!): Cancel is stopped and the question shows, Keep editing stays, Leave without saving goes; a reload would be the browser's to ask", async () => {
		const person = app.client();
		const id = await newList(person, `Browser drafts (${engine})`);
		const task = await addTask(person, id, { title: "Bake the bread" });
		const tab = await browser.open(`${app.url}/tasks/${task}`);
		/** Whether a load now would ask (the browser's beforeunload prompt). */
		const loadAsks = () => tab.page.eval("!window.dispatchEvent(new Event('beforeunload', { cancelable: true }))");
		const here = async () => new URL(await tab.page.eval("location.href")).pathname;
		assert.equal(await loadAsks(), false, "nothing typed: a load wouldn't ask");
		await (await tab.getByLabelText("Title")).fill("Bake the sourdough");
		await until(loadAsks, { what: "a load asking, once the title differs" });
		await (await tab.getByRole("link", { name: "Cancel" })).click();
		const question = await tab.findByRole("alertdialog");
		assert.match(question.text, /changes that aren't saved/);
		assert.equal(await here(), `/tasks/${task}`, "still on the task");
		await (await tab.getByRole("button", { name: "Keep editing" })).click();
		await until(async () => !(await tab.dom()).queryByRole("alertdialog"), { what: "the question gone" });
		assert.equal(await (await tab.getByLabelText("Title")).value(), "Bake the sourdough", "what was typed, still there");
		// Typed back as it was: nothing to ask about.
		await (await tab.getByLabelText("Title")).fill("Bake the bread");
		await until(async () => !(await loadAsks()), { what: "a load not asking again" });
		await (await tab.getByLabelText("Title")).fill("Bake rolls");
		await (await tab.getByRole("link", { name: "Cancel" })).click();
		await (await tab.findByRole("button", { name: "Leave without saving" })).click();
		await until(async () => (await here()) === `/lists/${id}`, { what: "on the list" });
		assert.equal(await loadAsks(), false, "the task's page gone, and its question with it");
		const [row] = await db.sql`select title from tasks where id = ${Number(task)}`;
		assert.equal(row.title, "Bake the bread", "nothing saved");
		assert.deepEqual(tab.errors, []);
		assert.deepEqual(tab.console.filter((line) => line.type === "error"), []);
		await tab.close();
	});

	test("deleting from a task's page, the runtime sends the form (D-095), the task's page isn't read again, and the page goes on to the list, in place, asking nothing of a change typed", async () => {
		const person = app.client();
		const id = await newList(person, `Browser deletions (${engine})`);
		const task = await addTask(person, id, { title: "Sweep the yard" });
		await addTask(person, id, { title: "Rake the leaves" });
		const tab = await browser.open(`${app.url}/tasks/${task}`);
		// The error page (a 404 for the task's page read again) never shows on the way.
		await tab.page.eval("window.mark = 'kept'; window.erred = false; new MutationObserver(() => { if (document.querySelector('section.error')) window.erred = true; }).observe(document.documentElement, { childList: true, subtree: true })");
		// A change typed and not saved: a task that is gone asks nothing of it.
		await (await tab.getByLabelText("Title")).fill("Sweep the porch");
		await (await tab.getByRole("button", { name: "Delete this task" })).click();
		await until(async () => new URL(await tab.page.eval("location.href")).pathname === `/lists/${id}`, { what: "on the list" });
		assert.equal(await tab.page.eval("window.mark"), "kept", "in place: no load");
		await tab.findByRole("link", { name: "Rake the leaves" });
		assert.equal((await tab.dom()).queryByRole("link", { name: "Sweep the yard" }), null, "the task gone from the list");
		assert.equal((await db.sql`select count(*) as n from tasks where id = ${Number(task)}`)[0].n, 0, "and from the database");
		assert.equal(await tab.page.eval("window.erred"), false, "the task's page wasn't read again: no 404 on the way");
		assert.equal((await tab.dom()).queryByRole("alertdialog"), null, "no question about the change typed");
		assert.deepEqual(tab.errors, []);
		assert.deepEqual(tab.console.filter((line) => line.type === "error" || line.type === "warning"), []);
		await tab.close();
	});
});

/**
 * The pointer brought to rest on `link` (an element the tab found) for longer than the engine's rest
 * after which a link's page is fetched ahead (`Engine.REST`, 65 ms; web/README.md, "Prefetch"), as a
 * hand that hesitates does before it clicks.
 */
async function restOn(tab, link) {
	const href = link.attr("href");
	const at = await tab.page.eval(`(() => {
		const link = document.querySelector(${JSON.stringify(`a[href="${href}"]`)});
		link.scrollIntoView({ block: "center", behavior: "instant" });
		const box = link.getBoundingClientRect();
		return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
	})()`);
	await tab.page.moveTo(at.x, at.y);
	await new Promise((resolve) => setTimeout(resolve, 300));
}
