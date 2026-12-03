// packages/flags' example app over HTTP: a flag's override outlives a restart in the app's database
// (the package's plugin, D-057). It stays here, not in test/Overrides.roc (`rocx test`), as it
// restarts the server, and needs the production environment, where the new checkout's code's rule
// isn't the dev one.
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
