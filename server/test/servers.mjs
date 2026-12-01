// The servers a test file here starts (server.test.mjs, sqlite.test.mjs, context.test.mjs,
// envfile.test.mjs): one that doesn't say it listens in time, or doesn't stop in time, is killed and
// fails its test, saying what it logged; one that has ended already is stopped at once (its exit has
// gone by: waiting for it would wait for good); and none is left running once the file's tests have
// ended, whatever they did. A server still running keeps the file's process alive, and with it the
// whole run (`just test-server` on CI, until the job's limit).
import { after } from "node:test";

/** The tests' time limits scale with this (CI's runners are slower: ci.yml). */
const SCALE = Number(process.env.ROCX_TIME_SCALE) || 1;

/** How long a server may take to say it listens: its build is done, its start is migrations. */
const LISTENS_WITHIN = 30_000 * SCALE;

/** How long a server may take to stop: past its own grace (ten seconds for the requests it is
 * answering, then ten for its loops and stop hooks). */
const STOPS_WITHIN = 30_000 * SCALE;

/** The servers running now. */
const alive = new Set();

after(() => {
	for (const child of alive) child.kill("SIGKILL");
});

/**
 * `child` (a server just spawned, its stderr a pipe) once it says it listens: the URL it said, and a
 * function giving what it has logged so far. It rejects, with what it logged (and its exit code as
 * `code`), when it exits first, or doesn't listen within `LISTENS_WITHIN` (it is killed then).
 */
export function listening(child) {
	alive.add(child);
	child.once("exit", () => alive.delete(child));
	let logged = "";
	return new Promise((resolve, reject) => {
		const late = setTimeout(() => {
			child.kill("SIGKILL");
			reject(Object.assign(new Error(`the server didn't say it listens within ${LISTENS_WITHIN} ms (killed now):\n${logged}`), { logged }));
		}, LISTENS_WITHIN);
		child.stderr.on("data", (chunk) => {
			logged += chunk;
			const match = /rocx server: (http:\/\/\S+)/.exec(logged);
			if (match) {
				clearTimeout(late);
				resolve({ url: match[1], logged: () => logged });
			}
		});
		// `close`, not `exit`: its stderr read to its end, so what it said last is in `logged`.
		child.on("close", (code, signal) => {
			clearTimeout(late);
			reject(Object.assign(new Error(`the server exited (${code ?? signal}):\n${logged}`), { code, logged }));
		});
	});
}

/**
 * Stops `child` as a deploy does (SIGTERM, then waits for it): how it ended, its exit code (0 for a
 * stop) or the signal that ended it (`"SIGTERM"`: killed before it heard the signal as a stop). One
 * that has ended already isn't signalled. One still running `STOPS_WITHIN` on is killed, and the
 * stop rejects, with the end of `logged()`.
 */
export async function stopped(child, logged) {
	if (child.exitCode === null && child.signalCode === null) {
		const exit = new Promise((resolve) => child.once("exit", resolve));
		child.kill("SIGTERM");
		let late;
		const timedOut = await Promise.race([exit.then(() => false), new Promise((resolve) => (late = setTimeout(resolve, STOPS_WITHIN, true)))]);
		clearTimeout(late);
		if (timedOut) {
			child.kill("SIGKILL");
			throw new Error(`the server didn't stop within ${STOPS_WITHIN} ms of SIGTERM (killed now):\n${logged().slice(-3000)}`);
		}
	}
	return child.exitCode ?? child.signalCode;
}
