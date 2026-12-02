// packages/flags' example app over HTTP: the package's flags while the server runs
// (`flags.FeatureFlags`), their overrides in the server's memory (`Kv`, D-043). A flag's override,
// set by an admin, turns maintenance on and off, and outlives a restart in the app's database (the
// package's plugin, D-057); a feature's route is there only for those who have it.
// Run it with `node --test 'packages/flags/example/test/*.test.mjs'`.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer, testSqlite } from "../../../testing/index.mjs";

const dir = join(dirname(fileURLToPath(import.meta.url)), "..");
let built;
let app;
/** The app's database: a SQLite file of the tests' own. */
const db = testSqlite({ prefix: "rocx-flags-" });
before(async () => {
	built = await buildForTests(dir, { client: false });
	app = await startServer(built.server, { database: db.url });
});
after(() => app?.stop());

test("a flag's override: an admin turns maintenance on (every page 503, but /admin) and resets it", async () => {
	const admin = app.client({ headers: { cookie: "user=ada" } });
	const visitor = app.client();
	assert.equal((await visitor.request("/beta")).status, 404, "the new checkout isn't the visitor's");
	assert.equal((await admin.request("/beta")).status, 200, "ada has it: the code's rule names her");
	assert.equal((await visitor.json("/admin/flags", { name: "maintenance", state: "on" })).status, 403, "for admins only");
	assert.equal((await admin.json("/admin/flags", { name: "maintenance", state: "on" })).status, 200);
	const down = await visitor.request("/flags", { headers: { accept: "application/json" } });
	assert.equal(down.status, 503);
	assert.ok(Number(down.headers.get("retry-after")) > 0);
	assert.equal((await admin.json("/admin/flags", { name: "maintenance", state: "reset" })).status, 200, "/admin is spared");
	assert.equal((await visitor.request("/flags", { headers: { accept: "application/json" } })).status, 200, "the code's rule again");
	// The new checkout on for everyone, then the code's rule again.
	assert.equal((await admin.json("/admin/flags", { name: "new_checkout", state: "on" })).status, 200);
	assert.equal((await visitor.request("/beta")).status, 200);
	assert.equal((await admin.json("/admin/flags", { name: "new_checkout", state: "reset" })).status, 200);
	assert.equal((await visitor.request("/beta")).status, 404);
	// A state that isn't one, or a flag the app doesn't have, is refused and changes nothing.
	assert.equal((await admin.json("/admin/flags", { name: "new_checkout", state: "of" })).status, 400, "not on, off or reset");
	assert.equal((await admin.json("/admin/flags", { name: "old_checkout", state: "on" })).status, 400, "no such flag");
	assert.equal((await visitor.request("/beta")).status, 404, "nothing changed");
});

test("a flag's override outlives a restart (D-057): kept in the app's database by the package's plugin, read back at start; a reset one stays reset", async () => {
	const admin = () => app.client({ headers: { cookie: "user=ada" } });
	const visitor = () => app.client();
	assert.equal((await admin().json("/admin/flags", { name: "new_checkout", state: "on" })).status, 200);
	assert.equal((await admin().json("/admin/flags", { name: "maintenance", state: "on" })).status, 200);
	assert.equal((await admin().json("/admin/flags", { name: "maintenance", state: "reset" })).status, 200);
	assert.equal((await visitor().request("/beta")).status, 200);
	assert.deepEqual(
		(await db.query("select name, rule <> '' as kept from flags_overrides order by name")).map((row) => ({ ...row })),
		[
			{ name: "maintenance", kept: 0 },
			{ name: "new_checkout", kept: 1 },
		],
		"a row a flag: a reset one's rule is empty",
	);
	await app.stop();
	app = await startServer(built.server, { database: db.url });
	assert.equal((await visitor().request("/beta")).status, 200, "the override on the new checkout, as it was");
	assert.equal((await visitor().request("/flags", { headers: { accept: "application/json" } })).status, 200, "maintenance reset, as it was");
	assert.equal((await admin().json("/admin/flags", { name: "new_checkout", state: "reset" })).status, 200);
	await app.stop();
	app = await startServer(built.server, { database: db.url });
	assert.equal((await visitor().request("/beta")).status, 404, "reset: the code's rule, after a restart too");
});
