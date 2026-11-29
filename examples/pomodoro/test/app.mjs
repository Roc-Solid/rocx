// What the pomodoro's tests share: the app built as a deploy builds it (rocx build, the browser's
// wasm, the native server), and its server started on a SQLite file of a test's own.
//
// node --test runs test files at once: packages/testing's buildForTests builds the app once for all
// of them.
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer, testSqlite } from "../../../packages/testing/index.mjs";

export const dir = join(dirname(fileURLToPath(import.meta.url)), "..");

/** The app, built: `{ server, statics }`, the app's own static files (its sound) among them. */
export async function built() {
	const { server, statics } = await buildForTests(dir);
	return { server, statics: [...statics, join(dir, "static")] };
}

/** The app's server on a SQLite file of its own: `{ app, db, stop() }`. */
export async function started() {
	const { server, statics } = await built();
	const db = testSqlite();
	const app = await startServer(server, { statics, database: db.url });
	return {
		app,
		db,
		async stop() {
			await app.stop();
			await db.drop();
		},
	};
}
