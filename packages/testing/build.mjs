// Builds a Roc Solid app for its tests, the three steps a deploy takes: `rocx generate` (its
// Generated/, and the browser's copy of it), the browser's half (its wasm and start.js, as `rocx
// build` makes them), and the server, natively. The server platform's host must be built already
// (`just setup`, then `just test` once); the browser's is built as `rocx build` builds it.
//
//   const { server, statics } = await buildForTests("examples/notes");
//   const app = await startServer(server, { statics });
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

/** The Roc Solid repository: the one this package is in, or `ROCX_ROOT`. */
export const repo = process.env.ROCX_ROOT ?? join(dirname(fileURLToPath(import.meta.url)), "..", "..");

/** The server platform's build (server/build.mjs): its Roc compiler, its target, its app build. */
export const serverBuild = () => import(pathToFileURL(join(repo, "server", "build.mjs")).href);

function run(command, args, options = {}) {
	const done = spawnSync(command, args, { encoding: "utf8", maxBuffer: 1 << 28, ...options });
	if (done.status !== 0) throw new Error(`${[command, ...args].join(" ")} failed (${done.status ?? done.signal}):\n${done.stdout}${done.stderr}`);
	return done;
}

/** `roc build` with `args`, its reports pointed into the .rocx files (`rocx check`). An error throws
 * them (Roc exits 1, though it says it built: what it wrote crashes where the error is), and so do
 * warnings alone (2), which would hide the app's own (D-044). */
function rocBuild(rocx, compiler, args) {
	const done = spawnSync(rocx, ["check", "--", compiler, "build", ...args], { encoding: "utf8", maxBuffer: 1 << 28 });
	if (done.status !== 0) throw new Error(`roc build ${args.join(" ")} failed (${done.status ?? done.signal}):\n${done.stdout}${done.stderr}`);
}

/** The test run this process is a file of: `node --test`'s process (its id and when it started),
 * which runs each file in a process of its own; null for a file run on its own. */
const testRun = (() => {
	if (!process.env.NODE_TEST_CONTEXT) return null;
	const started = spawnSync("ps", ["-o", "lstart=", "-p", String(process.ppid)], { encoding: "utf8" }).stdout?.trim();
	return started ? `${process.ppid} ${started}` : null;
})();

/** The app folders whose build lock this process holds, and how many times over. */
const held = new Map();

/**
 * `fn()` run while this process holds the build lock of the app in `dir` (`<dir>/build/.building`, a
 * directory only one process can make): what it gives. `rocx generate` writes the app's Generated/
 * in its own folder, so two builds of one app at once would race. `buildForTests` holds it; a test
 * that builds the app some other way (`rocx build --static`) takes it too. A process holding it
 * takes it again at once; one left by a process that died is taken after ten minutes.
 */
export async function withBuildLock(dir, fn) {
	const key = resolve(dir);
	const lock = join(key, "build", ".building");
	if (!held.has(key)) {
		mkdirSync(dirname(lock), { recursive: true });
		for (;;) {
			try {
				mkdirSync(lock);
				break;
			} catch (error) {
				if (error.code !== "EEXIST") throw error;
				if (Date.now() - (statSync(lock, { throwIfNoEntry: false })?.mtimeMs ?? Date.now()) > 10 * 60_000) rmSync(lock, { recursive: true, force: true });
				await new Promise((done) => setTimeout(done, 200));
			}
		}
	}
	held.set(key, (held.get(key) ?? 0) + 1);
	try {
		return await fn();
	} finally {
		const left = held.get(key) - 1;
		if (left > 0) held.set(key, left);
		else {
			held.delete(key);
			rmSync(lock, { recursive: true, force: true });
		}
	}
}

/** This process's builds: a promise of each one's answer, by its folder and options. */
const builds = new Map();

/**
 * The app in `dir` built into `out` (`<dir>/build/test`): `server`, its executable, and `statics`, the
 * directories it serves (`startServer(server, { statics })`). Built once for all the files of one
 * test run: `node --test` runs a folder's files at once, each in a process of its own, and the first
 * to ask builds while the others wait (`withBuildLock`), then they use its build. None rebuilds the
 * files another's server is serving (a page whose start.js or wasm is gone for a moment never
 * hydrates). A file run on its own builds each time it runs. `client: false` skips the browser's
 * half (no wasm: pages aren't hydrated), as an app of endpoints alone has none; `dev: true` adds the stories (`rocx generate --dev`), each a page
 * at `storyPath(…)`; `opt` is the server's optimization (`dev`, quick to build, or `speed`, with boxy
 * lowering unless `specialize` or `ROCX_SPECIALIZE=yes` asks for lambda-set specialization, as
 * server/build.mjs builds an app: D-064), by default what `ROCX_TEST_OPT` says, else `dev`: with
 * `ROCX_TEST_OPT=speed` an app's tests run against the server a release has (`just
 * examples-release`), where some compiler bugs show that a dev build hides. A markup problem, a type
 * error or a warning throws, said at its line in the .rocx file.
 */
export function buildForTests(dir, { out = join(dir, "build", "test"), client = true, dev = false, opt = process.env.ROCX_TEST_OPT || "dev", specialize } = {}) {
	const options = { out: resolve(out), client, dev, opt, specialize: specialize ?? null };
	const key = JSON.stringify([resolve(dir), options]);
	if (!builds.has(key)) {
		const building = withBuildLock(dir, async () => {
			// What this run built already, in another of its files' processes.
			const stamp = join(out, ".built.json");
			const said = testRun && existsSync(stamp) ? JSON.parse(readFileSync(stamp, "utf8")) : null;
			if (said?.run === testRun && said?.key === key) return said.built;
			rmSync(stamp, { force: true });
			const built = await build(dir, options);
			if (testRun) writeFileSync(stamp, JSON.stringify({ run: testRun, key, built }));
			return built;
		});
		builds.set(key, building);
		// A build that failed is tried again by the next to ask.
		building.catch(() => builds.delete(key));
	}
	return builds.get(key);
}

/** `buildForTests`' build itself, every time. */
async function build(dir, { out, client, dev, opt, specialize }) {
	const { nativeTarget, roc, rocxBinary, specializeFlags } = await serverBuild();
	const compiler = roc();
	const rocx = rocxBinary();
	const clientDir = join(out, "client");
	run(rocx, ["generate", dir, ...(client ? ["--client", clientDir] : []), ...(dev ? ["--dev"] : [])], { env: { ...process.env, ROC: compiler } });
	// An app of endpoints alone has no browser's half: rocx generate wrote no main.roc for it.
	const browser = client && existsSync(join(clientDir, "main.roc"));
	// The browser's half as the app's release builds it (`rocx build`): its wasm on a host with the
	// engine's features its code uses, and start.js with only what that wasm reaches, so its tests
	// run what it ships (`rocx internal`'s `browser`: rocx-cli/Static.roc's `browser!`).
	if (browser) {
		const done = run(rocx, ["internal"], { input: JSON.stringify({ fn: "browser", args: [resolve(dir), clientDir, "size"] }), env: { ...process.env, ROC: compiler } });
		const answer = JSON.parse(done.stdout);
		if (answer.error) throw new Error(`the browser's half of ${dir} didn't build:\n${answer.error.message}`);
	}
	const host = join(repo, "server", "platform", "targets", nativeTarget(), "libhost.a");
	if (!existsSync(host)) throw new Error(`the server's host isn't built (${host}): \`node server/build.mjs\` or \`just test\` builds it`);
	mkdirSync(out, { recursive: true });
	rocBuild(rocx, compiler, [`--target=${nativeTarget()}`, `--opt=${opt}`, ...specializeFlags(opt, specialize ?? undefined), `--output=${join(out, "server")}`, join(dir, "main.roc")]);
	return { server: join(out, "server"), statics: browser ? [join(clientDir, "static")] : [] };
}
