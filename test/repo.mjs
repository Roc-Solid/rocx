// The repository's builds, for its JavaScript (the tests, site/build.mjs, the scripts): its Roc
// compiler, rocx itself (bin/rocx), the platforms' hosts, an app on the server platform as one native
// executable, and a built server started for a test. rocx builds itself and the hosts (`rocx
// self-build`, rocx-cli/Hosts.roc: the one implementation, which `rocx dev` and `rocx build` use
// too); the functions here run it. To build an app by hand, `rocx build` does it (`--opt dev`,
// `--target arm64musl`).
//
// `buildApp`'s `--opt=speed` builds with boxy lowering (`--specialize=no`) unless `specialize` or
// `ROCX_SPECIALIZE=yes` asks for lambda-set specialization (D-064: specialized, a large app's
// render can outgrow its stack).
//
// Roc links the app against the server's host (server/platform/targets/<target>/libhost.a), built
// first. A musl target is a static Linux executable; the C runtime it links (rcrt1.o, libc.a, and
// libunwind.a, which Rust's std needs) comes from Rust's own musl target, which rustup adds, and Zig
// compiles the host's C for it.
import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, realpathSync, renameSync, rmSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const root = join(dirname(fileURLToPath(import.meta.url)), "..");

/** The Roc target of the machine this runs on. */
export function nativeTarget() {
	const arch = process.arch === "arm64" ? "arm64" : "x64";
	return process.platform === "darwin" ? `${arch}mac` : `${arch}musl`;
}

/** The Roc compiler: the one `just setup` links in .tools (the fork rocx builds with), else $ROC. */
export function roc() {
	// The fork rocx builds with, which `just setup` builds and links (the Justfile says why), as the
	// file it links to: a new pin is a new path. Else $ROC; never the `roc` on PATH, which may lack
	// the fork's fixes.
	const active = join(root, ".tools", "roc-active");
	if (existsSync(active)) return realpathSync(active);
	if (process.env.ROC) return process.env.ROC;
	throw new Error("no Roc compiler: run `just setup` (or set ROC)");
}

let rocxFound;

/**
 * rocx itself (bin/rocx): what the repo's scripts and tests run. Asked once a process, it runs
 * `bin/rocx self-build`, which builds rocx again first when its Roc, the CLI platform or its host
 * changed (saying so on stderr: a minute or so), and brings the server platform's copies of
 * web/platform's modules up to date (rocx-cli/Hosts.roc's `rocx_binary!` and `sync_shared!`; builds
 * in several processes at once wait for one another there). `just setup` makes the first bin/rocx.
 */
export function rocxBinary() {
	if (rocxFound) return rocxFound;
	const out = join(root, "bin", "rocx");
	if (!existsSync(out)) throw new Error("no bin/rocx: run `just setup` (or `just rocx-bootstrap`)");
	const ran = spawnSync(out, ["self-build"], { encoding: "utf8", stdio: ["ignore", "pipe", "inherit"] });
	if (ran.status !== 0) throw new Error(`bin/rocx self-build failed (${ran.status ?? ran.signal}): what it said is above`);
	rocxFound = ran.stdout.trim() || out;
	return rocxFound;
}

/** `rocx self-build` with `args` (rocx-cli/Hosts.roc's `self_build!`, the one implementation of
 * the hosts' builds): the path it printed, of what it built. */
function selfBuild(args) {
	const ran = spawnSync(rocxBinary(), ["self-build", ...args], { encoding: "utf8", maxBuffer: 1 << 26 });
	if (ran.status !== 0) throw new Error(`rocx self-build ${args.join(" ")} failed:\n${ran.stdout}${ran.stderr}`);
	return ran.stdout.trim();
}

let zigFound;

/** Zig, which the hosts' builds use (rocx-cli/Hosts.roc's `zig!` finds it the same way), for a test
 * to check it is there: the system's (`zig` on PATH, e.g. from Nix) when it is the Justfile's
 * `zig_version`, else the one `just setup` put in .tools. */
export function zig() {
	if (zigFound) return zigFound;
	const pinned = /^zig_version := "(.*)"$/m.exec(readFileSync(join(root, "Justfile"), "utf8"))?.[1];
	const system = spawnSync("zig", ["version"], { encoding: "utf8" });
	zigFound = system.status === 0 && system.stdout.trim() === pinned ? "zig" : join(root, ".tools", "zig", "zig");
	return zigFound;
}

/** Whether there is a Rust toolchain to build the host with: the system's, or the one `just setup`
 * puts in .tools. */
export function hasRust() {
	return run("cargo", ["--version"], { env: rustEnv(), check: false }).status === 0;
}

const onPath = (command) => spawnSync(command, ["--version"], { stdio: "ignore" }).status === 0;

/** cargo's environment: the system's toolchain (the cargo on PATH) if there is one, else the one in
 * .tools/rust. */
export function rustEnv() {
	const tools = join(root, ".tools", "rust");
	if (onPath("cargo") || !existsSync(join(tools, "cargo", "bin", "cargo"))) return { ...process.env };
	return {
		...process.env,
		RUSTUP_HOME: join(tools, "rustup"),
		CARGO_HOME: join(tools, "cargo"),
		PATH: `${join(tools, "cargo", "bin")}:${process.env.PATH}`,
	};
}

function run(command, args, { check = true, accept = [0], ...options } = {}) {
	const result = spawnSync(command, args, { stdio: ["ignore", "pipe", "pipe"], encoding: "utf8", ...options });
	if (check && !accept.includes(result.status)) throw new Error(`${command} ${args.join(" ")} failed:\n${result.stdout}${result.stderr}`);
	return result;
}

/** Brings the server platform's copies of web/platform's modules (rocx-cli/Hosts.roc's
 * `shared_modules`) up to date, as every build does: `rocx self-build`. */
export function syncShared() {
	selfBuild([]);
}

/** The server's host for `target`, built when its Rust (or the engine's) changed, and put where Roc
 * links it (server/platform/targets/<target>/libhost.a): `rocx self-build --host server`. */
export function buildHost({ target = nativeTarget() } = {}) {
	return selfBuild(["--host", "server", "--target", target]);
}

/** The CLI platform's host (cli/host), which rocx itself is built on, for `target`: `rocx
 * self-build --host cli`. */
export function buildCliHost({ target = nativeTarget() } = {}) {
	return selfBuild(["--host", "cli", "--target", target]);
}

/** The engine's wasm (web/host: rocx-engine, for a browser), which an app's own runs over (D-279), with
 * every feature, as `rocx dev` has it: `rocx self-build --host web`, built when its Rust changed. Its path
 * (beside the object it is linked from, web/platform/targets/wasm32/host.wasm). With `render`, the tests'
 * (`--render`): built with the host's `render` feature, the engine's server mode, so engine.js's
 * `renderToString` renders a page as the server does (web/test/build/render-engine.wasm). */
export function webEngine({ render = false } = {}) {
	return selfBuild(["--host", "web", ...(render ? ["--render"] : [])]);
}

/** A phone's module (native/module), which an app's wasm runs over there (native/core has it in it),
 * built when its Rust changed: `rocx self-build --host phone`. Its path. */
export function phoneModule() {
	return selfBuild(["--host", "phone"]);
}

/** `program` (a .roc file on the browser's platform) built into the wasm `output` as `rocx build` makes an
 * app's: its Roc alone, which runs over the engine (`webEngine`) and over a phone's module. */
export function buildWasm(program, output, { opt = "speed" } = {}) {
	const dir = `${output}.build`;
	appWasm({ program, level: opt, paged: false, out: dir, scratch: dir });
	mkdirSync(dirname(output), { recursive: true });
	renameSync(join(dir, "app.wasm"), output);
	rmSync(dir, { recursive: true, force: true });
	return output;
}

/** `program` (an app's paged root: `browserProgram`) built and cut by page (D-226), into the folder
 * `out`: app.wasm (main), the chunks and pages.txt. The number of chunks. */
export function buildPagedWasm(program, out, { opt = "speed" } = {}) {
	rmSync(out, { recursive: true, force: true });
	const scratch = `${out}-scratch`;
	const chunks = appWasm({ program, level: opt, paged: true, out, scratch });
	rmSync(scratch, { recursive: true, force: true });
	return chunks;
}

/** `rocx internal`'s `app` (rocx-cli/AppWasm.roc, which every rocx command builds a wasm by). */
function appWasm(asked) {
	const ran = spawnSync(rocxBinary(), ["internal"], { cwd: root, encoding: "utf8", maxBuffer: 1 << 28, env: { ...process.env, ROC: roc() }, input: JSON.stringify({ fn: "app", args: [{ ...asked, program: resolve(asked.program), out: resolve(asked.out), scratch: resolve(asked.scratch) }] }) });
	const answer = ran.status === 0 ? JSON.parse(ran.stdout) : null;
	if (!answer || answer.error) throw new Error(`${asked.program}'s wasm didn't build (${ran.status}):\n${answer?.error?.message ?? `${ran.stdout}${ran.stderr}`}`);
	return Number(answer.ok);
}

/** The program the browser's wasm is built from, in the browser's copy of an app (`client`, what
 * `rocx generate --client` wrote): `paged.roc`, the app from its paged root, where the app has two
 * or more pages (D-226); else `main.roc`, which a phone builds either way. */
export function browserProgram(client) {
	const paged = join(client, "paged.roc");
	return existsSync(paged) ? paged : join(client, "main.roc");
}

/** Starts a server built on the platform, with `flags`; resolves when it listens: its URL, what it
 * has logged, and how to stop it (SIGTERM; resolves to its exit code). It has this process's
 * environment but its DATABASE_URL, which is the Postgres the tests make their databases in
 * (`just db`'s, CI's test-server job's), not an app's: a SQLite app given it would refuse to start,
 * and a Postgres one would use it as its own. Its database is the one its flags name
 * (`--database-url`), as with packages/testing's `startServer`; without one, a SQLite app opens its
 * program's file, and a Postgres one has none. */
export async function start(executable, flags = []) {
	const { DATABASE_URL: _tests, ...env } = process.env;
	const child = spawn(executable, ["--port", "0", ...flags], { stdio: ["ignore", "ignore", "pipe"], env });
	let said = "";
	const url = await new Promise((resolve, reject) => {
		child.stderr.on("data", (chunk) => {
			said += chunk;
			// The whole line: the address may arrive in pieces.
			const match = /rocx server: (http:\/\/\S+) /.exec(said);
			if (match) resolve(match[1]);
		});
		// `close`, not `exit`: its stderr read to its end, so what it said last is in the error.
		child.on("close", (code) => reject(new Error(`${executable} exited (${code}):\n${said}`)));
	});
	return {
		url,
		child,
		said: () => said,
		stop: () => new Promise((resolve) => (child.exitCode !== null ? resolve(child.exitCode) : (child.once("exit", resolve), child.kill("SIGTERM")))),
	};
}

/** Whether an optimized build asks for lambda-set specialization (D-064): not unless asked for, with
 * `specialize` true or `ROCX_SPECIALIZE=yes`. The flags `roc build` is given for it at `opt`: none
 * for the dev backend, `--specialize=no` (boxy lowering: a closure called through a pointer) or
 * `--specialize=yes` (each closure of a lambda set inlined where it is called) for `speed` and
 * `size`. Specialized, `--opt=speed` puts every page of an app into one function whose stack frame
 * grows with the app, past the 8 MiB a render has on the docs site
 * (test/compiler-bugs/huge-frame-opt-speed); boxy renders as fast and builds in a fraction of the
 * time. */
export function specializeFlags(opt, specialize = process.env.ROCX_SPECIALIZE === "yes") {
	if (opt !== "speed" && opt !== "size") return [];
	return [`--specialize=${specialize ? "yes" : "no"}`];
}

/** `app` on the server platform, built into the executable `output`, with boxy lowering when
 * optimized unless `specialize` (or `ROCX_SPECIALIZE=yes`) asks otherwise (`specializeFlags`). A
 * warning fails it, as in `rocx check`, unless `warnings` lets them be: an app's that uses a package
 * from elsewhere, whose warnings aren't ours to fix (roc ends with 2 for warnings alone, and has
 * written the program). */
export function buildApp(app, output, { target = nativeTarget(), opt = "dev", specialize, warnings = false } = {}) {
	mkdirSync(dirname(output), { recursive: true });
	run(roc(), ["build", `--target=${target}`, `--opt=${opt}`, ...specializeFlags(opt, specialize), `--output=${output}`, app], { accept: warnings ? [0, 2] : [0] });
}
