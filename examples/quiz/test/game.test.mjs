// Pinwheel over HTTP, as its pages use it: forms posted, endpoints read, and the room's channel
// followed and spoken on (`/rocx/live`), on a SQLite file of the test's own. A whole game with a host
// and three players, checked question by question and at the end; the timers that run a room
// nobody answers; and presence (a player who drops, and comes back). These follow the channel's
// stream as it comes, with short timers (`QUIZ_QUESTION_MS`), so they stay here; the join forms,
// the editor's refusals, the pages and the seed are tested in Roc (test/*.roc, `rocx test
// examples/quiz`).
//
//   node --test 'examples/quiz/test/*.test.mjs'
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { follow, next, openRoom, pick, say, skip, stage, started } from "./app.mjs";

let run;
before(async () => {
	if (!skip) run = await started({ questionMs: 4000, revealMs: 300 });
});
after(async () => {
	await run?.stop();
});

/** A player: joined to room `code` as `name` with a client of their own, and following it. */
async function player(app, code, name) {
	const client = app.client();
	await client.get("/");
	const joined = await client.post("/api/join", { code, name });
	assert.equal(joined.status, 303, `${name} joins: ${joined.text}`);
	assert.equal(joined.location, `/play/${code}`);
	const seat = await client.read(`/api/rooms/${code}`);
	const stream = await follow(client, code, `${name}-tab`);
	return { name, client, id: seat.who.Player, tab: `${name}-tab`, stream };
}

test("a whole game: a host and three players, every question, and the final scores", { skip }, async () => {
	const { app, db } = run;
	const host = app.client();
	const code = await openRoom(host, "Words and Wonders");
	assert.match(code, /^[BCDFGHJKMNPQRSTVWXZ]{4}$/);
	const answers = (await db.sql`select q.answer from quiz_questions q join quiz_sets s on s.id = q.set_id where s.slug = ${"words-and-wonders"} order by q.position`).map((row) => row.answer);
	assert.equal(answers.length, 6);

	const screen = await follow(host, code, "host-tab");
	const players = [];
	for (const name of ["Ada", "Bo", "Cy"]) players.push(await player(app, code, name));
	const [ada, bo] = players;
	assert.deepEqual(
		players.map((each) => each.id),
		["p1", "p2", "p3"],
	);

	// The lobby: everyone here, as presence says.
	const lobby = await screen.next((view) => stage(view) === "Lobby" && view.players.length === 3 && view.players.every((each) => each.here));
	assert.deepEqual(
		lobby.players.map((each) => each.name),
		["Ada", "Bo", "Cy"],
	);

	// Only the host starts the game.
	const notHost = await say(ada.client, code, ada.tab, "Start");
	assert.equal(notHost.status, 200);
	assert.match(notHost.json().refused[0].why, /Only the host/);
	assert.equal((await say(host, code, "host-tab", "Start")).status, 204);

	// Ada is always right; Bo is right on every other question; Cy is always wrong. Everyone answers,
	// so each question closes as the last answer comes in, without waiting for the clock.
	const earned = { Ada: 0, Bo: 0, Cy: 0 };
	for (let index = 0; index < answers.length; index++) {
		const asking = (await screen.next((view) => stage(view) === "Asking" && view.stage.Asking.index === index)).stage.Asking;
		assert.ok(!("answer" in asking), "no answer is sent while the question is asked");
		assert.ok(asking.left_ms <= 4000 && asking.limit_ms === 4000);
		const right = answers[index];
		const wrong = (right + 1) % asking.choices.length;
		const picks = { Ada: right, Bo: index % 2 === 0 ? right : wrong, Cy: wrong };
		for (const each of players) {
			assert.equal((await pick(each.client, code, index, picks[each.name])).status, 200);
			// Sent again, as a phone does that never heard the first one's answer: counted once.
			if (each.name === "Ada") assert.equal((await pick(each.client, code, index, picks.Ada)).status, 200);
		}

		const revealing = (await screen.next((view) => stage(view) === "Revealing" && view.stage.Revealing.index === index)).stage.Revealing;
		assert.equal(revealing.answer, right);
		const tallies = asking.choices.map((_, at) => Object.values(picks).filter((choice) => choice === at).length);
		assert.deepEqual(revealing.tallies, tallies);
		assert.equal(revealing.last, index === answers.length - 1);
		for (const each of players) {
			const gain = revealing.gains.find((one) => one.id === each.id);
			assert.equal(gain.choice, picks[each.name]);
			if (picks[each.name] === right) assert.ok(gain.gained >= 500 && gain.gained <= 1000, `${each.name} earned ${gain.gained} for a right answer`);
			else assert.equal(gain.gained, 0, `${each.name} earned nothing for a wrong one`);
			earned[each.name] += gain.gained;
		}
	}

	// The podium: each score is what the reveals said it earned, and they are in the order the
	// answers deserve.
	const finished = await screen.next((view) => stage(view) === "Finished");
	const scores = Object.fromEntries(finished.players.map((each) => [each.name, each.score]));
	assert.deepEqual(scores, earned);
	assert.equal(scores.Cy, 0);
	assert.ok(scores.Ada >= 6 * 500 && scores.Ada <= 6 * 1000, `Ada: ${scores.Ada}`);
	assert.ok(scores.Bo >= 3 * 500 && scores.Bo <= 3 * 1000, `Bo: ${scores.Bo}`);
	assert.ok(scores.Ada > scores.Bo);

	// Each phone saw the same ending, and a player's page says so.
	const adaSaw = await ada.stream.next((view) => stage(view) === "Finished");
	assert.deepEqual(adaSaw.players, finished.players);
	const page = await ada.client.get(`/play/${code}`);
	assert.equal(page.status, 200);
	page.dom.getByRole("heading", { name: "You won!" });

	// A late answer is refused, and changes nothing.
	const late = await pick(bo.client, code, 0, answers[0]);
	assert.equal(late.status, 409);
	assert.match(late.text, /isn't open/);

	// Again: the same players, from nothing, back in the lobby.
	assert.equal((await say(host, code, "host-tab", "Again")).status, 204);
	const again = await screen.next((view) => stage(view) === "Lobby");
	assert.deepEqual(
		again.players.map((each) => [each.name, each.score]),
		[
			["Ada", 0],
			["Bo", 0],
			["Cy", 0],
		],
	);
	for (const each of [screen, ...players.map((one) => one.stream)]) each.close();
});

test("the room's own timers: a question nobody answers closes when its time is up, and the next one follows its reveal", { skip }, async () => {
	const { app } = run;
	const host = app.client();
	const code = await openRoom(host, "Science Snacks");
	const screen = await follow(host, code, "host-tab");
	const dee = await player(app, code, "Dee");
	await screen.next((view) => stage(view) === "Lobby" && view.players.some((each) => each.here));
	assert.equal((await say(host, code, "host-tab", "Start")).status, 204);
	const started = Date.now();
	await screen.next((view) => stage(view) === "Asking" && view.stage.Asking.index === 0);
	const revealing = (await screen.next((view) => stage(view) === "Revealing")).stage.Revealing;
	const took = Date.now() - started;
	assert.ok(took >= 3500, `the question stayed open its 4 s (it closed after ${took} ms)`);
	assert.deepEqual(revealing.gains, [], "nobody answered");
	const second = await screen.next((view) => stage(view) === "Asking" && view.stage.Asking.index === 1);

	// The host's Next closes a question at once.
	assert.equal((await say(host, code, "host-tab", next(second))).status, 204);
	await screen.next((view) => stage(view) === "Revealing" && view.stage.Revealing.index === 1, { ms: 2000 });
	screen.close();
	dee.stream.close();
});

test("presence: a player whose phone goes is shown as dropped, and is back when it is", { skip }, async () => {
	const { app } = run;
	const host = app.client();
	const code = await openRoom(host, "Around the Globe");
	const screen = await follow(host, code, "host-tab");
	const eve = await player(app, code, "Eve");
	const fay = await player(app, code, "Fay");
	await screen.next((view) => view.players.length === 2 && view.players.every((each) => each.here));

	// Eve's tab closes: after the grace (4 s), she has dropped.
	eve.stream.close();
	const dropped = await screen.next((view) => view.players.some((each) => each.name === "Eve" && !each.here), { ms: 10000 });
	assert.deepEqual(
		dropped.players.map((each) => [each.name, each.here]),
		[
			["Eve", false],
			["Fay", true],
		],
	);
	// Her page, opened again, finds her a player still; her tab follows the room again, and she is back.
	assert.deepEqual((await eve.client.read(`/api/rooms/${code}`)).who, { Player: eve.id });
	const back = await follow(eve.client, code, "Eve-tab-2");
	await screen.next((view) => view.players.every((each) => each.here));
	for (const each of [screen, back, fay.stream]) each.close();
});
