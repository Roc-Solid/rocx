// packages/guard's example app over HTTP: the package's middleware, imported (`guard.Guard`), its
// state in the server's memory (`Kv`, D-043). A limit counts each client by its address and
// refuses the sixth try in a minute (a plain form back to its page, with a flash).
// Run it with `node --test 'packages/guard/example/test/*.test.mjs'`.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer } from "../../../testing/index.mjs";

const dir = join(dirname(fileURLToPath(import.meta.url)), "..");
let built;
let app;
before(async () => {
	built = await buildForTests(dir, { client: false });
	app = await startServer(built.server);
});
after(() => app?.stop());

test("a limit counts each client by its address: the sixth try in a minute is refused, with when to try again", async () => {
	const statuses = [];
	for (let i = 0; i < 6; i++) statuses.push((await app.client().json("/login", {})).status);
	assert.deepEqual(statuses, [200, 200, 200, 200, 200, 429]);
	const refused = await app.client().json("/login", {});
	assert.equal(refused.status, 429);
	assert.ok(Number(refused.headers.get("retry-after")) > 0);
	assert.equal(refused.headers.get("ratelimit-policy"), "5;w=60");
	// A browser's form posted without the runtime goes back to its page, as any refusal does: a 303
	// and a flash of the 429 and when to try again, not a page of text.
	const browser = app.client();
	await browser.get("/");
	const plain = await browser.post("/login");
	assert.equal(plain.status, 303);
	assert.equal(plain.headers.get("location"), "/");
	assert.equal(plain.headers.get("retry-after"), null);
	assert.equal(browser.flash.url, "/login");
	assert.equal(browser.flash.status, 429);
	assert.match(browser.flash.body, /^Too many requests: try again in \d+ s\.$/);
});

test("a client whose address can't be told (an X-Forwarded-For that isn't one, with no proxy in front) isn't let off: every such client shares one count", async () => {
	const statuses = [];
	for (let i = 0; i < 6; i++) statuses.push((await app.client({ headers: { "x-forwarded-for": `not-an-address-${i}` } }).json("/login", {})).status);
	assert.deepEqual(statuses, [200, 200, 200, 200, 200, 429]);
});
