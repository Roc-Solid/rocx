// What Rack's tests share: the app built one build at a time (rocx generate writes Generated/ in
// the app's own folder, so two test files building at once, a test build and the static copy's,
// would race; a lock directory takes turns: `locked`), and its server started on a free port. Rack has no endpoints and no database of its own: the server only
// renders its pages and serves the browser's half and the local plugin's script.
import { mkdirSync, rmSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer } from "../../../packages/testing/index.mjs";

/** Rack's folder. */
export const dir = join(dirname(fileURLToPath(import.meta.url)), "..");

/** `build()` run while this process holds the app's build lock: what it gives. */
export async function locked(build) {
	const lock = join(dir, "build", "building.lock");
	mkdirSync(join(dir, "build"), { recursive: true });
	for (;;) {
		try {
			mkdirSync(lock);
			break;
		} catch {
			// A lock left by a build that died is ten minutes old: take it.
			if (Date.now() - (statSync(lock, { throwIfNoEntry: false })?.mtimeMs ?? Date.now()) > 10 * 60 * 1000) rmSync(lock, { recursive: true, force: true });
			await new Promise((resolve) => setTimeout(resolve, 200));
		}
	}
	try {
		return await build();
	} finally {
		rmSync(lock, { recursive: true, force: true });
	}
}

/** Rack, built (`rocx generate`, the browser's wasm, the server): `{ server, statics }`. */
export function built() {
	return locked(() => buildForTests(dir));
}

/** Rack's server, on a free port: `{ url, stop() }`. */
export async function started() {
	const { server, statics } = await built();
	return startServer(server, { statics });
}
