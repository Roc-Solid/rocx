// Pinwheel in a real browser, in each engine (Chromium, and Gecko: Zen or Firefox), hydrating
// strictly: someone joins a room by its code from the front page, waits in its lobby, and answers
// its first question with a tap, while the host runs the room over HTTP; then the host's big
// screen, as the host (its buttons work) and as anyone else (no buttons). Each engine has a server
// of its own; an engine whose browser isn't there is skipped.
//
//   node --test 'examples/quiz/test/*.test.mjs'
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { eachEngine, launchBrowser } from "../../../packages/testing/index.mjs";
import { follow, next, openRoom, pick, say, skip, stage, started } from "./app.mjs";

eachEngine("Pinwheel in a browser", { skip }, (engine) => {
	let run;
	let browser;
	before(async () => {
		browser = await launchBrowser({ engine });
		run = await started({ questionMs: 15000, revealMs: 5000 });
	});
	after(async () => {
		await browser?.close();
		await run?.stop();
	});

	test("joining by code from the front page, and answering a question with a tap", async () => {
		const { app, db } = run;
		const host = app.client();
		const code = await openRoom(host, "Words and Wonders");
		const screen = await follow(host, code, "host-tab");
		const [first] = await db.sql`select q.prompt, q.choices, q.answer from quiz_questions q join quiz_sets s on s.id = q.set_id where s.slug = ${"words-and-wonders"} and q.position = 0`;
		// node:sqlite reads a json column as its text.
		const right = JSON.parse(first.choices)[first.answer];

		// The front page: the code (typed in lower case, with a dash) and a name, then Join.
		const tab = await browser.open(`${app.url}/`);
		await (await tab.getByLabelText("Room code")).fill(`${code.slice(0, 2).toLowerCase()}-${code.slice(2).toLowerCase()}`);
		await (await tab.getByLabelText("Your name")).fill("Ada");
		await (await tab.getByRole("button", { name: "Join" })).click();

		// The room's page, as a player: the lobby, with Ada in it, here.
		await tab.findByRole("heading", { name: "You're in, Ada!" }, {}, { ms: 10000 });
		assert.equal(new URL(await tab.page.eval("location.href")).pathname, `/play/${code}`);
		await tab.findByText("1 player here", {}, { ms: 10000 });
		const lobby = await screen.next((view) => stage(view) === "Lobby" && view.players.some((each) => each.name === "Ada" && each.here));
		assert.equal(lobby.players.length, 1);

		// The host starts: the question comes to the phone, with its clock.
		assert.equal((await say(host, code, "host-tab", "Start")).status, 204);
		await tab.findByRole("heading", { name: first.prompt }, {}, { ms: 10000 });
		await tab.findByRole("timer");
		await tab.findByText("Tap your answer.");

		// A tap: the choice is posted. Ada is the only player, so her answer
		// closes the question, and the reveal says how she did.
		await (await tab.getByRole("button", { name: right })).click();
		await tab.findByRole("heading", { name: "Right!" }, {}, { ms: 10000 });
		await tab.findByText(/^You're 1st of 1, with \d+ points\.$/);
		const revealing = await screen.next((view) => stage(view) === "Revealing");
		const [gain] = revealing.stage.Revealing.gains;
		assert.equal(gain.choice, first.answer);
		assert.ok(gain.gained >= 500 && gain.gained <= 1000);
		assert.equal((await tab.getByLabelText(`Score: ${gain.gained}`)).text, String(gain.gained));

		assert.deepEqual(tab.errors, []);

		// The host's screen, in its own tab (as the host): the board after the reveal; the host's Next
		// moves on, and its "Close it now" (said on the channel from the page) closes the question.
		const big = await browser.open(`${app.url}/host/${code}`, { cookies: [...host.cookies] });
		await big.findByRole("heading", { name: "The board" });
		assert.match((await big.getByRole("list", { name: "Leaderboard" })).text, /Ada/);
		assert.equal((await say(host, code, "host-tab", next(revealing))).status, 204);
		const second = await screen.next((view) => stage(view) === "Asking" && view.stage.Asking.index === 1);
		await big.findByRole("heading", { name: second.stage.Asking.prompt });
		// Pressed twice, it closes the question once: the second, late (as one is when the clock or the
		// last answer closed the question first), leaves the answer showing.
		await big.findByRole("button", { name: "Close it now" });
		await big.page.eval(`(() => { const close = [...document.querySelectorAll("button")].find((each) => each.textContent.trim() === "Close it now"); close.click(); close.click(); })()`);
		await screen.next((view) => stage(view) === "Revealing" && view.stage.Revealing.index === 1);
		await new Promise((done) => setTimeout(done, 500));
		assert.equal(stage((await host.read(`/api/rooms/${code}`)).view), "Revealing", "the answer still showing");
		await big.findByRole("button", { name: "Go on now" });
		assert.deepEqual(big.errors, []);

		// Anyone else's: the same room, without the host's buttons.
		const watching = await browser.open(`${app.url}/host/${code}`);
		await watching.findByRole("heading", { name: "The board" });
		assert.equal(await watching.queryByRole("button", { name: "Go on now" }), null);

		// Bo joins late (anyone may, until the podium) and answers the next question right; the host
		// skips the rest (Next closes a question, and moves a reveal on). The podium, on the screen that
		// was open all along, has the scores as the room has them now, Bo's among them.
		const answers = (await db.sql`select q.answer from quiz_questions q join quiz_sets s on s.id = q.set_id where s.slug = ${"words-and-wonders"} order by q.position`).map((row) => row.answer);
		const bo = app.client();
		await bo.get("/");
		assert.equal((await bo.post("/api/join", { code, name: "Bo" })).status, 303);
		const boTab = await follow(bo, code, "bo-tab");
		// Each phase once: a view that only says someone came or answered is the same phase.
		const phase = (view) => `${stage(view)} ${view.stage.Asking?.index ?? view.stage.Revealing?.index ?? ""}`;
		let last = "Revealing 1";
		let finished;
		let answered = false;
		while (!finished) {
			const now = await screen.next((view) => phase(view) !== last);
			last = phase(now);
			if (stage(now) === "Finished") finished = now;
			else {
				if (stage(now) === "Asking" && !answered) {
					answered = true;
					const index = now.stage.Asking.index;
					assert.equal((await pick(bo, code, index, answers[index])).status, 200);
					await screen.next((view) => view.players.some((each) => each.name === "Bo" && each.answered));
				}
				assert.equal((await say(host, code, "host-tab", next(now))).status, 204);
			}
		}
		const scores = Object.fromEntries(finished.players.map((each) => [each.name, each.score]));
		assert.ok(scores.Ada >= 500 && scores.Bo >= 500, JSON.stringify(scores));
		await watching.findByRole("heading", { name: "That's the game!" });
		const podium = await watching.findByLabelText("Podium");
		assert.match(podium.text, new RegExp(`Ada ${scores.Ada}`));
		assert.match(podium.text, new RegExp(`Bo ${scores.Bo}`));
		boTab.close();
		assert.deepEqual(watching.errors, []);
		screen.close();
	});

	test("an answer that doesn't get there (the phone is offline) says so and comes undone, and tapped again it counts", async () => {
		const { app, db } = run;
		const host = app.client();
		const code = await openRoom(host, "Words and Wonders");
		const screen = await follow(host, code, "host-tab");
		const [first] = await db.sql`select q.choices, q.answer from quiz_questions q join quiz_sets s on s.id = q.set_id where s.slug = ${"words-and-wonders"} and q.position = 0`;
		const right = JSON.parse(first.choices)[first.answer];
		const eve = app.client();
		await eve.get("/");
		assert.equal((await eve.post("/api/join", { code, name: "Eve" })).status, 303);
		// Its posts fail while `__offline` is set, as they do on a phone with no signal.
		const tab = await browser.open(`${app.url}/play/${code}`, {
			cookies: [...eve.cookies],
			script: `(() => { const send = window.fetch; window.fetch = (input, init) => (window.__offline && (init?.method ?? input.method) === "POST" ? Promise.reject(new TypeError("offline")) : send(input, init)); })();`,
		});
		await tab.findByText("1 player here", {}, { ms: 10000 });
		assert.equal((await say(host, code, "host-tab", "Start")).status, 204);
		await tab.findByText("Tap your answer.", {}, { ms: 10000 });
		await tab.page.eval("window.__offline = true");
		await (await tab.getByRole("button", { name: right })).click();
		await tab.findByText("Your answer didn't get there. Tap it again.");
		assert.equal(await tab.page.eval(`document.querySelectorAll('.choice[aria-pressed="true"], .choice:disabled').length`), 0, "every choice may be tapped again");
		await tab.page.eval("window.__offline = false");
		await (await tab.getByRole("button", { name: right })).click();
		await tab.findByRole("heading", { name: "Right!" }, {}, { ms: 10000 });
		const { Revealing } = (await screen.next((view) => stage(view) === "Revealing")).stage;
		assert.equal(Revealing.gains.length, 1);
		assert.deepEqual(tab.errors, []);
		await tab.close();
		screen.close();
	});
});
