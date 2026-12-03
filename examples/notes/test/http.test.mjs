// Notes over HTTP, the one thing the Roc tests (test/NotesOverHttp.roc, `rocx test examples/notes`)
// can't do: requests sent at the same time. A test there sends one request at a time, so ten appends
// to a note at once, each of which must land, none over another, stay here.
import { after, before, describe, test } from "node:test";
import assert from "node:assert/strict";
import { bearer, makeToken, noDatabase, signIn, started } from "./app.mjs";

describe("Notes over HTTP", { skip: noDatabase }, () => {
	let running, app, ada;
	before(async () => {
		running = await started();
		({ app } = running);
		ada = await signIn(app, "ada@example.com");
	});
	after(() => running?.stop());

	test("the JSON API, with a personal access token: ten appends at once each land, none over another", async () => {
		const api = bearer(app, await makeToken(ada, "Script"));
		const made = await api.json("/api/notes", { title: "From a script", body: "One", tags: [] });
		assert.equal(made.status, 200, made.text);
		const id = made.json().id;
		// Ten appends at once each land, none over another.
		await Promise.all(Array.from({ length: 10 }, (_, index) => api.json(`/api/notes/${id}/append`, { text: `line ${index}` })));
		const body = (await api.read(`/api/notes/${id}`)).body;
		for (let index = 0; index < 10; index++) assert.ok(body.includes(`line ${index}`), body);
	});
});
