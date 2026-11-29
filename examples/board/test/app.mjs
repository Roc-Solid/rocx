// What the board's test files share: the app, built once for all of a run's files (packages/testing's
// buildForTests), and a server of a test file's own,
// on a SQLite file of its own, with people to be. No database server is needed.
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer, testSqlite } from "../../../packages/testing/index.mjs";

export const dir = join(dirname(fileURLToPath(import.meta.url)), "..");

/** Why the tests that need the database are skipped, or false: never, as it is a SQLite file of their own. */
export const noDatabase = false;

/** The app, built: `{ server, statics }`. One test file builds it while the others wait. */
export function built() {
	return buildForTests(dir);
}

/** The app's server, on a SQLite file of its own, migrated and seeded as it starts. */
export async function started({ env = {} } = {}) {
	const { server, statics } = await built();
	const db = testSqlite();
	const app = await startServer(server, { statics, database: db.url, env });
	return {
		app,
		db,
		async stop() {
			await app.stop();
			await db.drop();
		},
	};
}

/**
 * A client who is someone: joined as them (`POST /api/join`, their name and the colour they have, so
 * nothing about them changes), which starts their session (packages/auth) and sets its cookie,
 * `board_session`.
 */
export async function as(app, db, name) {
	const [person] = await db.sql`select color from people where name = ${name}`;
	const client = app.client();
	const joined = await client.post("/api/join", { name, color: person.color, then: "/" });
	if (joined.status !== 303 || !client.cookies.has("board_session")) throw new Error(`${name} couldn't join: ${joined.status}`);
	return client;
}

/** The ids of the seeded board's cards and columns, by title and name. */
export async function ids(db) {
	const cards = Object.fromEntries((await db.sql`select title, cast(id as text) as id from cards`).map((row) => [row.title, row.id]));
	const columns = Object.fromEntries((await db.sql`select name, cast(id as text) as id from columns`).map((row) => [row.name, row.id]));
	return { cards, columns };
}

/** A column's card titles, top to bottom, as the board shows them. */
export function titles(board, column) {
	return board.cards
		.filter((card) => card.column === column && !card.archived)
		.sort((a, b) => (a.rank < b.rank ? -1 : a.rank > b.rank ? 1 : Number(a.id) - Number(b.id)))
		.map((card) => card.title);
}
