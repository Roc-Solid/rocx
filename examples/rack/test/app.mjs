// What Rack's tests share: the app, built once for all of a run's files (packages/testing's
// buildForTests, under the app's build lock, which the static copy's build takes too:
// `withBuildLock`), and its server started on a free port. Rack has no endpoints and no database of
// its own: the server only renders its pages and serves the browser's half and the storage plugin's
// script.
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildForTests, startServer } from "../../../packages/testing/index.mjs";

/** Rack's folder. */
export const dir = join(dirname(fileURLToPath(import.meta.url)), "..");

/** Rack, built (`rocx generate`, the browser's wasm, the server): `{ server, statics }`. */
export function built() {
	return buildForTests(dir);
}

/** Rack's server, on a free port: `{ url, stop() }`. */
export async function started() {
	const { server, statics } = await built();
	return startServer(server, { statics });
}
