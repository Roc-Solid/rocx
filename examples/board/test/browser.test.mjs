// Two people on one board, each in a browser of their own (the tabs of one launch share their
// cookies, so they would be one person), in a suite for each engine: Ada in that engine, Bo in the
// other (Chromium, and Gecko: Zen or Firefox), so each one's part runs in both, and the two suites,
// each on a board of its own, side by side. Ada drags a card to another column; it shows there at
// once on her page, and moves on Bo's, gliding, without a reload; each drags one by touch too, as
// on a phone (D-055). Each sees the other here; Bo sees which card Ada has open, and that she is
// editing it, and it opens for him to edit once she closes it. A change the server refuses says why
// where it was made.
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { eachEngine, engines, launchBrowser } from "../../../packages/testing/index.mjs";
import { as, ids, started } from "./app.mjs";

/** Notes every glide (D-031) the page's runtime plays, by the key of the element that moved, and
 * those lifted above the page (out of a column's scrolling list into another's). */
const GLIDES = `document.addEventListener("rocx:ready", (event) => {
	window.__glides = [];
	window.__lifted = [];
	window.__runtime = event.detail.runtime;
	event.detail.runtime.observer = {
		glide: (detail) => {
			window.__glides.push(detail.key ?? "");
			if (detail.lifted) window.__lifted.push(detail.key ?? "");
		},
	};
});`;

/** Holds back the lease takes an open card sends (`POST …/lease`) while `window.__holdTakes` is set,
 * as a slow network might, until `window.__letTakesGo()` sends them (it answers how many); notes the
 * status each was answered with. While `window.__refuseSaves` is set, a card's save (`POST
 * …/cards/<card>`) is answered with a 409, as when someone else has its lease. */
const HOLD = `(() => {
	const send = window.fetch;
	window.__held = [];
	window.__answered = [];
	window.fetch = async (input, init) => {
		const url = typeof input === "string" ? input : input.url;
		if (window.__refuseSaves && (init?.method ?? input.method) === "POST" && /\\/cards\\/\\d+$/.test(url)) return new Response("Cyd is editing this card.", { status: 409 });
		if (window.__holdTakes && (init?.method ?? input.method) === "POST" && url.endsWith("/lease")) {
			await new Promise((go) => window.__held.push(go));
			const answer = await send(input, init);
			window.__answered.push(answer.status);
			return answer;
		}
		return send(input, init);
	};
	window.__letTakesGo = () => {
		window.__holdTakes = false;
		const held = window.__held.splice(0);
		for (const go of held) go();
		return held.length;
	};
})();`;

eachEngine("Board in two browsers", { parallel: true }, (engine) => {
	let running, seeded, browsers, sessions, open, ada, bo;
	before(async () => {
		running = await started();
		seeded = await ids(running.db);
		// Each person's session, started as joining starts it: the token their browser's cookie holds.
		sessions = {};
		for (const name of ["Ada", "Bo", "Cyd"]) sessions[name] = (await as(running.app, running.db, name)).cookies.get("board_session");
		// Ada in this suite's engine, Bo in the other (or in this one, when the other doesn't run here).
		const other = engines().find((each) => each !== engine);
		browsers = [await launchBrowser({ engine })];
		browsers.push((other && (await launchBrowser({ engine: other }))) || (await launchBrowser({ engine })));
		open = async (browser, session) => {
			// A desktop's window: on a narrow one an open card's panel covers the board.
			const tab = await browser.open(`${running.app.url}/b/launch`, { cookies: [["board_session", session]], script: GLIDES + HOLD, viewport: { width: 1280, height: 900 } });
			// Live: subscribed to the board's channel, and in its presence room.
			await tab.page.wait("document.querySelector('.live.on')", 5000);
			return tab;
		};
		[ada, bo] = [await open(browsers[0], sessions.Ada), await open(browsers[1], sessions.Bo)];
	});
	after(async () => {
		for (const browser of browsers ?? []) await browser?.close();
		await running?.stop();
	});

	/** The name of the column the card called `title` is in, on a tab's page now. */
	const columnOf = (tab, title) =>
		tab.page.eval(`(() => {
			const link = [...document.querySelectorAll(".tile .open")].find((each) => each.textContent.trim() === ${JSON.stringify(title)});
			return link ? link.closest("[data-column]").querySelector("h2").textContent : null;
		})()`);

	test("each sees the other on the board, the board's channel and its presence room on one stream", async () => {
		await ada.findByRole("group", { name: "Bo is here" });
		await bo.findByRole("group", { name: "Ada is here" });
		for (const tab of [ada, bo]) {
			assert.equal(await tab.page.eval("[...(window.__runtime.hub.stream?.urls ?? [])].sort().join('\\n') || null"), "/api/b/launch\n/api/b/launch/presence", "one stream (/rocx/live) for both channels");
			assert.equal(await tab.page.eval("window.__runtime.hub.stats.connects"), 1, "opened once");
			assert.ok(!(await tab.requested()).some((path) => path.startsWith("/api/b/launch/presence")), "presence asks nothing of its own");
		}
	});

	test("a card Ada drags to another column moves there on her page at once, and on Bo's as it is saved", async () => {
		const card = seeded.cards["Press kit"];
		assert.equal(await columnOf(ada, "Press kit"), "To do");
		assert.equal(await columnOf(bo, "Press kit"), "To do");
		await bo.page.eval("window.__stayed = true");

		// A drag, as a mouse makes it: pressed on the tile, and dropped on the Doing column's first
		// card (packages/testing's drag: Chromium's own drag and drop, or in Gecko, which never ends
		// a drag WebDriver starts, the DOM's drag events).
		await ada.drag(`[data-card="${card}"]`, `[data-card="${seeded.cards["Telemetry dashboard"]}"]`);
		assert.equal(await columnOf(ada, "Press kit"), "Doing");

		await bo.page.wait(`[...document.querySelectorAll('[data-column="${seeded.columns.Doing}"] .tile .open')].map((each) => each.textContent).join("|") === "Press kit|Telemetry dashboard|Rehearse the countdown"`, 5000);
		assert.equal(await bo.page.eval("window.__stayed"), true, "Bo's page wasn't loaded again");
		// It glided there, on both pages: the tile that left To do and the one that came into Doing
		// share the card's key.
		assert.ok((await bo.page.eval("window.__glides")).includes(card));
		assert.ok((await ada.page.eval("window.__glides")).includes(card));
		// Out of To do's list, which scrolls, into Doing's: above the page, so neither cuts it off; the
		// cards that made room for it stayed in their lists.
		for (const [who, tab] of [["Bo", bo], ["Ada", ada]]) {
			const lifted = await tab.page.eval("window.__lifted");
			assert.ok(lifted.includes(card) && lifted.every((key) => key === card), `lifted on ${who}'s page, and nothing else: ${lifted}`);
		}
		assert.equal(await ada.page.eval(`getComputedStyle(document.querySelector('[data-column="${seeded.columns.Doing}"] .cards')).overflowY`), "auto", "a column's cards scroll on their own");
		// Bo is told who moved what.
		await bo.findByText("Ada moved “Press kit” to Doing");

		const [row] = await running.db.sql`select c.name from cards join columns c on c.id = cards.column_id where cards.id = ${card}`;
		assert.equal(row.name, "Doing");
		// The board read again, and the glides over, each tile where it lands, no stand-in left: To do's
		// list, scrolled to show the card as it was dragged, is shorter now, and its cards glide down
		// from where they were seen.
		for (const tab of [ada, bo]) await tab.page.wait("!document.querySelector('.board.stale') && ![...document.querySelectorAll('.tile')].some((tile) => tile.getAnimations().length) && !document.querySelector('[data-rocx-lifted]')", 5000);
	});

	test("Ada opens a card: Bo sees her there and that she is editing it, and it opens for him once she closes it", async () => {
		const title = "Book the launch pad";
		const card = seeded.cards[title];
		await (await ada.getByRole("link", { name: title })).click();
		await ada.findByRole("heading", { level: 2, name: title });
		assert.equal(await ada.page.eval("document.querySelector('.panel fieldset').disabled"), false);

		// The card takes the keyboard's focus, at its title; Alt+↓ moves it down its column.
		await ada.page.wait("document.activeElement?.id === 'card-title'", 5000);
		const order = `[...document.querySelectorAll('[data-column="${seeded.columns["To do"]}"] .tile .open')].map((each) => each.textContent.trim()).join("|")`;
		assert.equal(await ada.page.eval(order), "Book the launch pad|Weather go/no-go checklist|Fix the fuel gauge rounding");
		await ada.page.press("ArrowDown", { modifiers: ["Alt"] });
		await ada.page.wait(`${order} === "Weather go/no-go checklist|Book the launch pad|Fix the fuel gauge rounding"`, 5000);
		// Bo's board follows, the tile gliding down: it lands before he clicks it.
		await bo.page.wait(`${order} === "Weather go/no-go checklist|Book the launch pad|Fix the fuel gauge rounding" && ![...document.querySelectorAll('.tile')].some((tile) => tile.getAnimations().length) && !document.querySelector('[data-rocx-lifted]')`, 5000);

		// On Bo's board, the tile shows Ada has it open, and is editing it.
		await bo.findByRole("group", { name: "Ada has this card open" });
		await bo.page.wait(`document.querySelector('[data-card="${card}"] .editing')?.textContent.includes("Ada is editing")`, 5000);

		// Bo opens it too: he can read it, not change it.
		await (await bo.getByRole("link", { name: title })).click();
		await bo.findByText("Ada is editing this card. You can read it; it opens for you once they close it.", undefined, { ms: 5000 });
		assert.equal(await bo.page.eval("document.querySelector('.panel fieldset').disabled"), true);

		// Ada closes it: the lease goes, and Bo's card opens for him, without his doing anything.
		await (await ada.getByRole("button", { name: "Done" })).click();
		await bo.page.wait("document.querySelector('.panel fieldset')?.disabled === false", 5000);
		await ada.page.wait(`document.querySelector('[data-card="${card}"] .editing')?.textContent.includes("Bo is editing")`, 5000);

		// Bo renames it; Ada's board shows the new title.
		await (await bo.getByLabelText("Title")).fill("Book the launch pad for Tuesday");
		await (await bo.getByRole("button", { name: "Save" })).click();
		await ada.findByRole("link", { name: "Book the launch pad for Tuesday" }, { ms: 5000 });
		// Bo closes it with Escape, pressed with the focus anywhere on the page (`<Document>`).
		await bo.page.eval("document.activeElement?.blur()");
		await bo.page.press("Escape");
		await bo.page.wait("!document.querySelector('.panel')", 5000);
		await ada.page.wait(`!document.querySelector('[data-card="${card}"] .editing')`, 5000);
	});

	test("a card saved and closed at once is free for everyone else, though the renewal it sent was still on its way", async () => {
		// Bo, in one engine, then Ada, in the other, saves a card and closes it at once. The
		// board, read again after the save, makes the open card renew its lease, and that take is held
		// back (a slow network) until the card has let the lease go: it reaches the server last, and
		// finds the lease let go by the opening that sent it, so it takes nothing.
		const cyd = await as(running.app, running.db, "Cyd");
		for (const [who, tab, other, title] of [
			["Bo", bo, ada, "Live countdown on the website"],
			["Ada", ada, bo, "Confetti cannon at lift-off"],
		]) {
			const card = seeded.cards[title];
			const editing = `document.querySelector('[data-card="${card}"] .editing')`;
			await (await tab.getByRole("link", { name: title })).click();
			await tab.findByRole("heading", { level: 2, name: title });
			await other.page.wait(`${editing}?.textContent.includes("${who} is editing")`, 5000);

			await tab.page.eval("window.__holdTakes = true");
			await (await tab.getByLabelText("Title")).fill(`${title}, again`);
			await (await tab.getByRole("button", { name: "Save" })).click();
			await tab.page.wait("window.__held.length > 0", 5000);
			await tab.page.eval("document.activeElement?.blur()");
			await tab.page.press("Escape");
			await tab.page.wait("!document.querySelector('.panel')", 5000);
			await other.page.wait(`!${editing}`, 5000);

			const late = await tab.page.eval("window.__letTakesGo()");
			await tab.page.wait(`window.__answered.length === ${late}`, 5000);
			assert.deepEqual(await tab.page.eval("window.__answered.splice(0)"), Array(late).fill(409), `${who}'s late renewals are refused`);
			assert.deepEqual((await cyd.read("/api/b/launch")).leases, [], `no one holds a lease once ${who} has closed the card`);
			assert.equal(await other.page.eval(`${editing} === null`), true);
			const [row] = await running.db.sql`select title from cards where id = ${card}`;
			assert.equal(row.title, `${title}, again`, `${who}'s save is in`);
		}
	});

	test("Ada opens a card, then another from the board: the panel is the second's, its lease and its save too (D-070: a panel for each card opened)", async () => {
		const [first, second] = ["Weather go/no-go checklist", "Fix the fuel gauge rounding"];
		const editing = (title) => `document.querySelector('[data-card="${seeded.cards[title]}"] .editing')`;
		await (await ada.getByRole("link", { name: first })).click();
		await ada.findByRole("heading", { level: 2, name: first });
		await bo.page.wait(`${editing(first)}?.textContent.includes("Ada is editing")`, 5000);

		// The second, straight from the board, the first still open.
		await (await ada.getByRole("link", { name: second })).click();
		await ada.findByRole("heading", { level: 2, name: second }, { ms: 5000 });
		assert.equal(await ada.page.eval("document.getElementById('card-title').value"), second);
		await bo.page.wait(`${editing(second)}?.textContent.includes("Ada is editing") && !${editing(first)}`, 5000);

		// What she saves is the second's.
		await (await ada.getByLabelText("Description")).fill("Round to the nearest tenth.");
		await (await ada.getByRole("button", { name: "Save" })).click();
		const description = async (title) => (await running.db.sql`select description from cards where id = ${seeded.cards[title]}`)[0].description;
		for (let tries = 0; tries < 50 && (await description(second)) !== "Round to the nearest tenth."; tries++) await new Promise((done) => setTimeout(done, 100));
		assert.equal(await description(second), "Round to the nearest tenth.");
		assert.notEqual(await description(first), "Round to the nearest tenth.");

		await (await ada.getByRole("button", { name: "Done" })).click();
		await ada.page.wait("!document.querySelector('.panel')", 5000);
		await bo.page.wait(`!${editing(second)}`, 5000);
	});

	test("Cyd opens the card Ada has open: on Bo's board the tile's stack is kept, its label patched (D-039)", async () => {
		const title = "Telemetry dashboard";
		const card = seeded.cards[title];
		const stack = `document.querySelector('[data-card="${card}"] .avatar-stack')`;
		await (await ada.getByRole("link", { name: title })).click();
		await ada.findByRole("heading", { level: 2, name: title });
		await bo.findByRole("group", { name: "Ada has this card open" });
		await bo.page.eval(`window.__stack = ${stack}`);

		// Cyd, in a browser of their own, opens it too: Bo's tile now says both, the same stack.
		browsers.push(await launchBrowser({ engine }));
		const cyd = await open(browsers[2], sessions.Cyd);
		await (await cyd.getByRole("link", { name: title })).click();
		await cyd.findByRole("heading", { level: 2, name: title });
		await bo.findByRole("group", { name: "Ada and Cyd have this card open" }, { ms: 5000 });
		assert.equal(await bo.page.eval(`window.__stack === ${stack}`), true, "the stack kept: its label patched where the prop is read, as Solid's props are");
		assert.equal(await bo.page.eval(`${stack}.querySelectorAll(".avatar").length`), 2, "the newcomer's avatar came into the kept stack");

		await (await ada.getByRole("button", { name: "Done" })).click();
		await bo.findByRole("group", { name: "Cyd has this card open" }, { ms: 5000 });
		assert.equal(await bo.page.eval(`window.__stack === ${stack}`), true);
		assert.deepEqual(cyd.errors, []);
		// Cyd's browser closes: their tab's subscription ends, and once the room's grace (5 s) is up,
		// the next change anyone makes (Ada opening a card) sweeps them out of everyone's stack.
		await bo.findByRole("group", { name: "Ada and Cyd are here" });
		await browsers.pop().close();
		await new Promise((resolve) => setTimeout(resolve, 5500));
		await (await ada.getByRole("link", { name: title })).click();
		await bo.findByRole("group", { name: "Ada is here" }, { ms: 5000 });
		await (await ada.getByRole("button", { name: "Done" })).click();
	});

	test("by touch, as on a phone (D-055): Bo drags a card to another column with his finger, and Ada with hers; each moves at once, and on the other's page", async () => {
		const confetti = seeded.cards["Confetti cannon at lift-off"];
		const countdown = seeded.cards["Live countdown on the website"];
		// Bo's finger, held on the tile until the drag starts, then down over To do's first
		// card: the tile he holds is faded (the board's dragstart handler ran), a copy of it under his
		// finger, above the page; the page doesn't scroll.
		await bo.touchDrag(`[data-card="${confetti}"]`, `[data-card="${seeded.cards["Weather go/no-go checklist"]}"]`, { lift: false });
		await bo.page.wait(`document.querySelector('[data-card="${confetti}"]')?.classList.contains("dragged") && document.querySelector('[data-rocx-drag-image]')`, 5000);
		assert.deepEqual(
			await bo.page.eval(`(() => { const image = document.querySelector('[data-rocx-drag-image]'); const tile = document.querySelector('[data-card="${confetti}"]'); return { copy: image.querySelector('.open').textContent === tile.querySelector('.open').textContent, layered: image.matches(':popover-open'), scrolled: scrollY }; })()`),
			{ copy: true, layered: true, scrolled: 0 },
		);
		await bo.lift();
		await bo.page.wait(`!document.querySelector('[data-rocx-drag-image]')`, 5000);
		await bo.page.wait(`document.querySelector('[data-card="${confetti}"]')?.closest('[data-column]')?.dataset.column === "${seeded.columns["To do"]}"`, 5000);
		await ada.page.wait(`document.querySelector('[data-card="${confetti}"]')?.closest('[data-column]')?.dataset.column === "${seeded.columns["To do"]}"`, 5000);
		// Ada's finger, in the other engine, once her board is still (Bo's card glided out of
		// Ideas): another card from Ideas to To do.
		const still = "!document.querySelector('.board.stale') && ![...document.querySelectorAll('.tile')].some((tile) => tile.getAnimations().length) && !document.querySelector('[data-rocx-lifted]')";
		await ada.page.wait(still, 5000);
		await ada.touchDrag(`[data-card="${countdown}"]`, `[data-card="${seeded.cards["Fix the fuel gauge rounding"]}"]`);
		await ada.page.wait(`document.querySelector('[data-card="${countdown}"]')?.closest('[data-column]')?.dataset.column === "${seeded.columns["To do"]}"`, 5000);
		await bo.page.wait(`document.querySelector('[data-card="${countdown}"]')?.closest('[data-column]')?.dataset.column === "${seeded.columns["To do"]}"`, 5000);
		const rows = await running.db.sql`select c.name from cards join columns c on c.id = cards.column_id where cards.id in (${confetti}, ${countdown})`;
		assert.deepEqual(rows.map((row) => row.name), ["To do", "To do"]);
		for (const tab of [ada, bo]) await tab.page.wait(still, 5000);
	});

	test("a change the server refuses says why where it was made, until it is dismissed: Ada deletes a card Cyd is editing", async () => {
		// After Ada's touch drag: her next clicks are clicks (web/engine.js, `pointerDragEnd`).
		const title = "Order the fuel";
		const card = seeded.cards[title];
		// Cyd, over HTTP, archives the card and opens it: its edit lease is hers.
		const cyd = await as(running.app, running.db, "Cyd");
		assert.equal((await cyd.json(`/api/b/launch/cards/${card}/archive`, { archived: true })).status, 200);
		assert.equal((await cyd.json(`/api/b/launch/cards/${card}/lease`, { token: "cyd-1" })).status, 200);
		await ada.page.wait("document.querySelector('details.archive:not(.empty)')", 5000);
		await ada.page.eval("document.querySelector('details.archive').open = true");
		await (await ada.getByRole("button", { name: `Delete “${title}” for good` })).click();
		// Refused (409): the row says why, and the card stays in the archive.
		await ada.findByText("Cyd is editing this card.", undefined, { ms: 5000 });
		assert.equal((await ada.getByRole("alert")).text.includes("Cyd is editing this card."), true);
		await (await ada.getByRole("button", { name: "Dismiss" })).click();
		await ada.page.wait("!document.querySelector('[role=alert]')", 5000);
		const [row] = await running.db.sql`select archived from cards where id = ${card}`;
		assert.ok(row, "the card is still there");
		await cyd.json(`/api/b/launch/cards/${card}/lease/release`, { token: "cyd-1" });
	});

	test("a save the server refuses keeps what was typed, to send again; a label and a move button, plain forms, show at once", async () => {
		const title = "Rehearse the countdown";
		const card = seeded.cards[title];
		await (await ada.getByRole("link", { name: title })).click();
		await ada.findByRole("heading", { level: 2, name: title });
		await ada.page.eval("window.__refuseSaves = true");
		await (await ada.getByLabelText("Description")).fill("From T minus ten.");
		await (await ada.getByRole("button", { name: "Save" })).click();
		await ada.findByText("Cyd is editing this card.", undefined, { ms: 5000 });
		assert.equal(await ada.page.eval("document.getElementById('card-description').value"), "From T minus ten.");
		await ada.page.eval("window.__refuseSaves = false");
		await (await ada.getByRole("button", { name: "Save" })).click();
		const saved = async () => (await running.db.sql`select description, labels from cards where id = ${card}`)[0];
		for (let tries = 0; tries < 50 && (await saved()).description !== "From T minus ten."; tries++) await new Promise((done) => setTimeout(done, 100));
		assert.equal((await saved()).description, "From T minus ten.");
		await (await ada.getByRole("button", { name: "Dismiss" })).click();

		// On, and off again: each click sends what the form's fields say then.
		const pressed = "document.querySelector('.label-toggle[data-label=bug]').getAttribute('aria-pressed')";
		await (await ada.getByRole("button", { name: "Bug" })).click();
		await ada.page.wait(`${pressed} === "true"`, 5000);
		await bo.page.wait(`document.querySelector('[data-card="${card}"] [data-label=bug]')`, 5000);
		await (await ada.getByRole("button", { name: "Bug" })).click();
		await ada.page.wait(`${pressed} === "false"`, 5000);
		await bo.page.wait(`!document.querySelector('[data-card="${card}"] [data-label=bug]')`, 5000);

		const place = (tab) => tab.page.eval(`[...document.querySelectorAll('[data-column="${seeded.columns.Doing}"] .tile')].findIndex((tile) => tile.dataset.card === "${card}")`);
		const from = await place(ada);
		await (await ada.getByRole("button", { name: from === 0 ? "↓ Down" : "↑ Up" })).click();
		const to = from === 0 ? 1 : from - 1;
		await bo.page.wait(`[...document.querySelectorAll('[data-column="${seeded.columns.Doing}"] .tile')].findIndex((tile) => tile.dataset.card === "${card}") === ${to}`, 5000);
		assert.equal(await place(ada), to);
		await (await ada.getByRole("button", { name: "Done" })).click();
		await ada.page.wait("!document.querySelector('.panel')", 5000);
	});

	test("Bo's tab hidden (D-055: <Document on:visibilitychange.visible>), Ada sees him away; shown again, he is back", async () => {
		const visibility = (state) => `Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "${state}" }); document.dispatchEvent(new Event("visibilitychange"))`;
		await ada.findByRole("group", { name: "Bo is here" });
		await bo.page.eval(visibility("hidden"));
		await ada.page.wait(`document.querySelector('.people .avatar[aria-label="Bo (away)"].status-away')`, 5000);
		await bo.page.eval(visibility("visible"));
		await ada.page.wait(`document.querySelector('.people .avatar[aria-label="Bo"]')`, 5000);
	});

	test("neither page threw or warned", () => {
		for (const tab of [ada, bo]) {
			assert.deepEqual(tab.errors, []);
			assert.deepEqual(tab.console.filter((line) => line.type === "error" || line.type === "warning"), []);
		}
	});
});
