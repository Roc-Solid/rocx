// What the journal's tests share: the app, built once for all of a run's files (packages/testing's
// buildForTests), and its server started with the journal's own files (`static/`) beside the built wasm.
// What the journal answers over HTTP is tested in Roc, in test/*.roc (`rocx test examples/journal`).
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer } from "../../../packages/testing/index.mjs";

/** The journal's folder. */
export const dir = join(dirname(fileURLToPath(import.meta.url)), "..");

/** The journal, built (`rocx generate`, the browser's wasm, the server): `{ server, statics }`. */
export function build() {
	return buildForTests(dir);
}

/**
 * The built journal's server, on a free port, serving the wasm and `static/` (styles, images), in a
 * folder of its own: naming no database, the journal opens SQLite's `data/app.db` where it starts,
 * and two test files' servers starting in one folder at once found it locked.
 */
export async function start(built, options = {}) {
	return startServer(built.server, { statics: [...built.statics, join(dir, "static")], cwd: mkdtempSync(join(tmpdir(), "journal-test-")), ...options });
}
