// Board over HTTP, as the page's runtime asks it: what test/Launch.roc (`rocx test`) can't do. Moves
// sent at once, the edit lease running out (3 s here, set by the server's environment), and the
// board's channel and presence, streams read as they come.
import { after, before, describe, test } from "node:test";
import assert from "node:assert/strict";
import { until } from "../../../packages/testing/index.mjs";
import { as, ids, noDatabase, started, titles } from "./app.mjs";

describe("Board over HTTP", { skip: noDatabase }, () => {
	let running, app, db, seeded;
	before(async () => {
		// A lease runs out after 3 s here, rather than 30, so a test can wait for it.
		running = await started({ env: { BOARD_LEASE_TTL_MS: "3000" } });
		({ app, db } = running);
		seeded = await ids(db);
	});
	after(() => running?.stop());

	test("ten cards dropped into one gap at once each get a rank of their own, in that gap", async () => {
		const bo = await as(app, db, "Bo");
		const { columns } = seeded;
		// A column of its own: two cards, and ten more to drop between them.
		await bo.json("/api/b/launch/columns", { name: "Race" });
		const race = (await bo.read("/api/b/launch")).columns.find((column) => column.name === "Race").id;
		for (const title of ["Top", "Bottom", ...Array.from({ length: 10 }, (_, index) => `Racer ${index}`)]) {
			assert.equal((await bo.json("/api/b/launch/cards", { column: title.startsWith("Racer") ? columns.Ideas : race, title })).status, 200);
		}
		const board = await bo.read("/api/b/launch");
		const id = (title) => board.cards.find((card) => card.title === title).id;
		const answers = await Promise.all(Array.from({ length: 10 }, (_, index) => bo.json("/api/b/launch/move", { card: id(`Racer ${index}`), column: race, before: id("Bottom") })));
		assert.deepEqual(answers.map((answer) => answer.status), Array(10).fill(200));
		const shown = titles(await bo.read("/api/b/launch"), race);
		assert.equal(shown.length, 12);
		assert.equal(shown[0], "Top");
		assert.equal(shown.at(-1), "Bottom");
		const ranks = await db.sql`select rank from cards where column_id = ${race}`;
		assert.equal(new Set(ranks.map((row) => row.rank)).size, 12);
	});

	test("the edit lease: one person edits a card at a time, and it ends when they close it or vanish", async () => {
		const [ada, bo] = [await as(app, db, "Ada"), await as(app, db, "Bo")];
		const card = seeded.cards["Telemetry dashboard"];
		const lease = `/api/b/launch/cards/${card}/lease`;
		const fields = { title: "Telemetry dashboard", description: "Every second.", assignee: "", due: "" };
		// Each opening of the card takes the lease, and lets it go, with a token of its own.
		const [adas, bos] = [{ token: "ada-1" }, { token: "bo-1" }];

		assert.deepEqual([(await ada.json(lease, adas)).status, (await ada.json(lease, adas)).status], [200, 200]);
		const refused = await bo.json(lease, bos);
		assert.deepEqual([refused.status, refused.text], [409, "Ada is editing this card."]);
		assert.deepEqual((await bo.read("/api/b/launch")).leases, [{ card, person: (await ada.read("/api/b/launch")).me.id, name: "Ada" }]);

		// While Ada edits it, Bo can't change it; Ada can.
		assert.equal((await bo.json(`/api/b/launch/cards/${card}`, fields)).status, 409);
		assert.equal((await bo.json(`/api/b/launch/cards/${card}/labels`, { label: "bug", on: true })).status, 409);
		assert.equal((await ada.json(`/api/b/launch/cards/${card}`, fields)).status, 200);
		// Moving it isn't editing it.
		assert.equal((await bo.json("/api/b/launch/move", { card, column: seeded.columns.Doing, before: "" })).status, 200);

		// Bo can't let Ada's lease go; Ada can, and then Bo has it.
		assert.equal((await bo.json(`${lease}/release`, bos)).text, '"not yours"');
		assert.equal((await ada.json(`${lease}/release`, adas)).text, '"released"');
		assert.equal((await bo.json(lease, bos)).status, 200);
		assert.equal((await ada.json(lease, { token: "ada-2" })).text, "Bo is editing this card.");

		// Bo's tab vanishes: no renewals, and the lease runs out on its own (3 s here).
		await until(async () => (await ada.json(lease, { token: "ada-2" })).status === 200, { ms: 5000, what: "Bo's lease to run out" });
		assert.equal((await bo.json(`/api/b/launch/cards/${card}`, fields)).status, 409);
	});

	test("everyone on a board hears each change on its channel, and only members may listen", async () => {
		const [ada, bo] = [await as(app, db, "Ada"), await as(app, db, "Bo")];
		const live = await bo.events("/rocx/live?tab=bo-1&c=/api/b/launch");
		assert.equal((await live.next()).event, "hello", "the stream's id first (D-057)");
		assert.deepEqual(await live.next(), { event: "resync", data: "/api/b/launch", id: null });
		await ada.json("/api/b/launch/move", { card: seeded.cards["Order the fuel"], column: seeded.columns.Done, before: seeded.cards["Paint the rocket"] });
		const heard = await live.next();
		assert.equal(heard.event, "message");
		assert.deepEqual(JSON.parse(heard.data.split("\n")[1]), { by: "Ada", did: "moved “Order the fuel” to Done" });
		live.close();

		const visitor = await app.client().events("/rocx/live?tab=visitor-1&c=/api/b/launch");
		assert.equal((await visitor.next()).event, "hello");
		const turned = await visitor.next();
		assert.equal(turned.event, "refused");
		assert.equal(JSON.parse(turned.data.split("\n")[1]).status, 401);
		visitor.close();
		const nowhere = await ada.events("/rocx/live?tab=ada-1&c=/api/b/nowhere");
		assert.equal((await nowhere.next()).event, "hello");
		assert.equal(JSON.parse((await nowhere.next()).data.split("\n")[1]).status, 404);
		nowhere.close();
	});

	test("presence: the card a page has open is its typed data, its status one of four, and what isn't is refused", async () => {
		const [ada, bo] = [await as(app, db, "Ada"), await as(app, db, "Bo")];
		const room = "/api/b/launch/presence";
		// What Ada's page says on the room's channel, as `Endpoint.say!` sends it: 204, or 200 and why not.
		const say = async (message) => {
			const answer = await ada.request("/rocx/live/send?tab=ada-presence", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify([{ channel: room, message }]) });
			return answer.status === 204 ? 204 : answer.json().refused[0].status;
		};
		// Each message a stream hears: the room's events (`Wire.Event`).
		async function* messages(live) {
			for (;;) {
				const heard = await live.next();
				if (heard.event === "message") yield JSON.parse(heard.data.split("\n")[1]);
			}
		}
		const bos = await bo.events(`/rocx/live?tab=bo-presence&c=${room}`);
		const toBo = messages(bos);
		const adas = await ada.events(`/rocx/live?tab=ada-presence&c=${room}`);
		let key = "";
		for await (const message of messages(adas)) {
			if (message.Welcome) key = message.Welcome.key;
			if (message.Presence) break;
		}
		// What Bo's page hears next of Ada: her metadata, as she comes or it changes.
		// (`toBo.next()`, not `for await`, which would end the generator as it returns.)
		const next = async () => {
			for (;;) {
				const change = (await toBo.next()).value.Presence?.Delta?.change ?? {};
				const here = change.Joined ?? change.Changed;
				if (here?.key === key) return here.meta;
			}
		};
		const joined = await next();
		assert.deepEqual([joined.name, joined.status, joined.data], ["Ada", "Online", { card: "" }]);
		// The card she opens is her data; her status stays hers, and a status keeps her data.
		assert.equal(await say({ Update: { card: "12" } }), 204);
		assert.deepEqual(await next(), { ...joined, data: { card: "12" } });
		assert.equal(await say({ Here: { status: "Busy" } }), 204);
		assert.deepEqual(await next(), { ...joined, status: "Busy", data: { card: "12" } });
		// A status that isn't one of the four isn't read, and data past a kibibyte of JSON isn't kept.
		assert.equal(await say({ Here: { status: "card-12" } }), 400);
		assert.equal(await say({ Update: { card: "x".repeat(1100) } }), 413);
		assert.equal(await say({ Update: { card: "" } }), 204);
		assert.deepEqual(await next(), { ...joined, status: "Busy" });
		bos.close();
		adas.close();
	});
});
