// Builds for the server platform: its host (server/host, Rust) into the platform's targets, and an
// app on it, as one native executable.
//
//   node server/build.mjs <app.roc> <output> [--opt=dev|speed] [--target=arm64mac|x64mac|arm64musl|x64musl]
//                                             [--specialize=yes]
//
// `--opt=speed` builds with boxy lowering (`--specialize=no`) unless `--specialize=yes` or
// `ROCX_SPECIALIZE=yes` asks for lambda-set specialization (D-064: specialized, a large app's
// render can outgrow its stack).
//
// The host is built with the cargo on PATH (the system's, e.g. from Nix), or else the one `just
// setup` put in .tools/rust; Roc links the app against it (server/platform/targets/<target>/
// libhost.a). A musl target is a static Linux executable; the C runtime it links (rcrt1.o, libc.a,
// and libunwind.a, which Rust's std needs) comes from Rust's own musl target, which rustup adds,
// and Zig compiles the host's C for it.
import { spawn, spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, renameSync, rmSync, statSync, utimesSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const hostDir = join(root, "server", "host");
const targetsDir = join(root, "server", "platform", "targets");
const cliHostDir = join(root, "cli", "host");
const cliTargetsDir = join(root, "cli", "platform", "targets");

/** Rust's name for each of Roc's targets. */
const RUST_TARGETS = {
	arm64mac: "aarch64-apple-darwin",
	x64mac: "x86_64-apple-darwin",
	arm64musl: "aarch64-unknown-linux-musl",
	x64musl: "x86_64-unknown-linux-musl",
};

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

/**
 * rocx itself (bin/rocx), built from its Roc (rocx-cli/*.roc, on the CLI platform, cli/) when it is
 * missing or older than one of them, a file they embed (anything in rocx-cli/ but the JavaScript),
 * the platform's modules or its host (built first, when its Rust changed): what the repo's scripts
 * and tests run. `ROCX_OPT` picks the optimization
 * (`speed` unless it says `dev`). Builds wait for one another (bin/.rocx-building), the CLI
 * platform's host's too, since the tests run in several processes at once: in a fresh clone each
 * would run cargo and copy its library while another's cargo was writing it.
 */
export function rocxBinary() {
	const out = join(root, "bin", "rocx");
	const sources = join(root, "rocx-cli");
	const platform = join(root, "cli", "platform");
	const library = join(cliTargetsDir, nativeTarget(), "libhost.a");
	const newest = () =>
		Math.max(
			...readdirSync(sources).filter((name) => !name.endsWith(".mjs")).map((name) => statSync(join(sources, name)).mtimeMs),
			...readdirSync(platform).filter((name) => name.endsWith(".roc")).map((name) => statSync(join(platform, name)).mtimeMs),
			statSync(library).mtimeMs,
		);
	// What it was built with (`dev` or `speed`), beside it: a dev build doesn't stand in for an optimized one.
	const opt = process.env.ROCX_OPT === "dev" ? "dev" : "speed";
	const stamp = join(root, "bin", ".rocx-opt");
	const fresh = () => !cliHostStale() && existsSync(out) && statSync(out).mtimeMs >= newest() && existsSync(stamp) && readFileSync(stamp, "utf8") === opt;
	if (fresh()) return out;
	const lock = join(root, "bin", ".rocx-building");
	mkdirSync(dirname(lock), { recursive: true });
	for (;;) {
		try {
			mkdirSync(lock);
			break;
		} catch {
			// Another process is building it: wait for it, and take a lock left by one that died: at
			// once when rocx's (a file holding its pid) names a process that is gone, else after ten minutes.
			if (Date.now() - statSync(lock, { throwIfNoEntry: false })?.mtimeMs > 10 * 60 * 1000 || deadHolder(lock)) rmSync(lock, { recursive: true, force: true });
			Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 200);
			if (fresh()) return out;
		}
	}
	try {
		buildCliHost();
		if (fresh()) return out;
		const building = `${out}.building-${process.pid}`;
		// Said as it starts: a minute or so with nothing else on the screen.
		process.stderr.write(`rocx: building the rocx command (bin/rocx, --opt=${opt}): its Roc changed; about a minute…\n`);
		const result = spawnSync(roc(), ["build", `--opt=${opt}`, `--output=${building}`, join(sources, "main.roc")], { encoding: "utf8" });
		// 1: errors (the binary would crash where they are); 2: warnings only.
		if (result.status === 1 || !existsSync(building)) throw new Error(`building rocx (rocx-cli/main.roc) failed:\n${result.stdout}${result.stderr}`);
		if (result.status === 2) process.stderr.write(`rocx (rocx-cli/main.roc) built with warnings:\n${result.stdout}${result.stderr}`);
		renameSync(building, out);
		writeFileSync(stamp, opt);
		return out;
	} finally {
		rmSync(lock, { recursive: true, force: true });
	}
}

/** Whether bin/.rocx-building is rocx's (a file with its pid) and that process is gone. */
function deadHolder(lock) {
	let pid;
	try {
		pid = Number.parseInt(readFileSync(lock, "utf8").trim(), 10);
	} catch {
		return false;
	}
	if (!(pid > 0)) return false;
	try {
		process.kill(pid, 0);
		return false;
	} catch (error) {
		return error.code === "ESRCH";
	}
}

let zigFound;

/** Zig, for the browser's host and the C in a musl host: the system's (`zig` on PATH, e.g. from
 * Nix) when it is the Justfile's `zig_version`, else the one `just setup` put in .tools. */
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
 * .tools/rust. A musl target takes the system's only with rustup on PATH too, to add the target. */
function rustEnv({ musl = false } = {}) {
	const tools = join(root, ".tools", "rust");
	if ((onPath("cargo") && (!musl || onPath("rustup"))) || !existsSync(join(tools, "cargo", "bin", "cargo"))) return { ...process.env };
	return {
		...process.env,
		RUSTUP_HOME: join(tools, "rustup"),
		CARGO_HOME: join(tools, "cargo"),
		PATH: `${join(tools, "cargo", "bin")}:${process.env.PATH}`,
	};
}

function run(command, args, { check = true, ...options } = {}) {
	const result = spawnSync(command, args, { stdio: ["ignore", "pipe", "pipe"], encoding: "utf8", ...options });
	if (check && result.status !== 0) throw new Error(`${command} ${args.join(" ")} failed:\n${result.stdout}${result.stderr}`);
	return result;
}

function copyIfChanged(from, to) {
	if (existsSync(to)) {
		const [a, b] = [statSync(from), statSync(to)];
		if (a.size === b.size && a.mtimeMs <= b.mtimeMs) return false;
	}
	mkdirSync(dirname(to), { recursive: true });
	// Whole or not at all: another build may be linking against it right now.
	const partial = `${to}.${process.pid}.tmp`;
	copyFileSync(from, partial);
	renameSync(partial, to);
	return true;
}

/** The modules both platforms have: the browser's platform's (web/platform), copied into the server
 * platform, so the same code compiles on both. The ones components are written with (`Router`,
 * `Submission`, `Title` and `HttpStatusCode` among them), and HTTP's (`Server`, `Endpoint`, `FormBody`,
 * `Channel`, `Middleware`, `Events`, `OpenApi`). */
export const SHARED_MODULES = ["Html", "Solid", "Store", "Repeat", "Loading", "Errored", "Call", "Server", "Context", "Endpoint", "FormBody", "Middleware", "Events", "OpenApi", "Router", "HttpStatusCode", "Transition", "Browser", "Submission", "Submissions", "Title", "Channel", "Search", "Leave"];

/** Copies the shared modules into the server platform where they differ. */
export function syncShared() {
	for (const name of SHARED_MODULES) {
		const from = join(root, "web", "platform", `${name}.roc`);
		const to = join(root, "server", "platform", `${name}.roc`);
		const text = readFileSync(from, "utf8");
		if (!existsSync(to) || readFileSync(to, "utf8") !== text) writeFileSync(to, text);
	}
}

/** The host for `target`, built (cargo does nothing when nothing changed) and put where Roc looks. */
export function buildHost({ target = nativeTarget() } = {}) {
	syncShared();
	// Holding the host's lock, as rocx's `server_host!` does: tests in several processes at once (a
	// fresh clone's, or after a change to server/host) would each run cargo and copy the library while
	// another's cargo was writing it.
	holding(join(targetsDir, ".building"), () => buildRustHost(hostDir, targetsDir, "librocx_server_host.a", target));
}

/** `fn()` holding `lock`: a file with this process's id in it, which one process at a time makes
 * (rocx-cli/Hosts.roc's `holding!` takes the same). Another waits for it; one left by a process that
 * is gone is taken at once, one with no id in it after ten minutes. */
function holding(lock, fn) {
	mkdirSync(dirname(lock), { recursive: true });
	for (;;) {
		try {
			writeFileSync(lock, String(process.pid), { flag: "wx" });
			break;
		} catch (error) {
			if (error.code !== "EEXIST") throw error;
			if (Date.now() - (statSync(lock, { throwIfNoEntry: false })?.mtimeMs ?? Date.now()) > 10 * 60 * 1000 || deadHolder(lock)) rmSync(lock, { recursive: true, force: true });
			Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 200);
		}
	}
	try {
		return fn();
	} finally {
		rmSync(lock, { force: true });
	}
}

/** The CLI platform's host (cli/host), which rocx itself is built on, for `target`: built when its
 * Rust is newer than the library Roc links (cargo would do nothing, but takes a moment to say so,
 * and rocxBinary() is asked for often). */
export function buildCliHost({ target = nativeTarget() } = {}) {
	if (!cliHostStale({ target })) return;
	const library = join(cliTargetsDir, target, "libhost.a");
	buildRustHost(cliHostDir, cliTargetsDir, "librocx_cli_host.a", target);
	// The library's time says when its sources were last built, even when cargo had nothing to do.
	const now = new Date();
	utimesSync(library, now, now);
}

/** Whether the CLI platform's host for `target` is missing or older than its Rust. */
function cliHostStale({ target = nativeTarget() } = {}) {
	const library = join(cliTargetsDir, target, "libhost.a");
	const sources = [join(cliHostDir, "Cargo.toml"), join(cliHostDir, "Cargo.lock"), ...readdirSync(join(cliHostDir, "src")).map((name) => join(cliHostDir, "src", name))];
	return !existsSync(library) || sources.some((source) => statSync(source).mtimeMs > statSync(library).mtimeMs);
}

/** A Rust host (`hostDir`, a staticlib named `library`) for `target`, built and copied into
 * `targetsDir`/<target>/libhost.a, with a musl target's C runtime beside it. */
function buildRustHost(hostDir, targetsDir, library, target) {
	const triple = RUST_TARGETS[target];
	if (!triple) throw new Error(`no host for the target ${target}: one of ${Object.keys(RUST_TARGETS).join(", ")}`);
	const env = hostEnv(target, triple);
	run("cargo", ["build", "--release", "--target", triple], { cwd: hostDir, env });
	const built = join(hostDir, "target", triple, "release", library);
	const dir = join(targetsDir, target);
	copyIfChanged(built, join(dir, "libhost.a"));
	if (target.endsWith("musl")) {
		const sysroot = run("rustc", ["--print", "sysroot"], { env }).stdout.trim();
		const crt = join(sysroot, "lib", "rustlib", triple, "lib", "self-contained");
		for (const file of ["rcrt1.o", "libunwind.a", "libc.a"]) copyIfChanged(join(crt, file), join(dir, file));
	}
}

/**
 * The server's host for `target` with `engines` alone of the database engines beside SQLite
 * (server/host's cargo features, D-104: [] for SQLite alone, ["turso"], ["postgres"]), in a cargo
 * target directory of its own, as rocx-cli's Hosts.release_platform! builds it in a clone: the
 * library's path. A release's bundles carry these (release/hosts.sh), so an installed rocx's
 * release has the app's engine alone too.
 */
export function buildHostEngines({ target, engines }) {
	const triple = RUST_TARGETS[target];
	if (!triple) throw new Error(`no host for the target ${target}: one of ${Object.keys(RUST_TARGETS).join(", ")}`);
	const variant = engines.length === 0 ? "sqlite" : engines.join("-");
	const targetDir = join(hostDir, "target", `engines-${variant}`);
	const features = engines.length === 0 ? [] : ["--features", engines.join(",")];
	run("cargo", ["build", "--release", "--target", triple, "--no-default-features", "--target-dir", targetDir, ...features], { cwd: hostDir, env: hostEnv(target, triple) });
	return join(targetDir, triple, "release", "librocx_server_host.a");
}

/** A script in server/host/target/zig/ that runs Zig with `args` and its own arguments: its path. */
function zigScript(name, args) {
	const dir = join(hostDir, "target", "zig");
	mkdirSync(dir, { recursive: true });
	const path = join(dir, name);
	const text = `#!/bin/sh\nexec '${zig().replaceAll("'", "'\\''")}' ${args} "$@"\n`;
	if (!existsSync(path) || readFileSync(path, "utf8") !== text) {
		// Whole or not at all: another build may be running it.
		const partial = `${path}.${process.pid}.tmp`;
		writeFileSync(partial, text, { mode: 0o755 });
		renameSync(partial, path);
	}
	return path;
}

/** Cargo's environment for a host built for `target` (`triple`): a musl one's C compiled by Zig. */
function hostEnv(target, triple) {
	const env = rustEnv({ musl: target.endsWith("musl") });
	if (target.endsWith("musl")) {
		// A C compiler for the guard (src/guard.c) and for crates with C in them: Zig's, for any
		// target, as scripts named by their paths alone (rocx-cli/Hosts.roc's zig_tools!: the cc crate
		// splits a CC with arguments at its spaces, which a Zig whose path has one doesn't survive).
		env[`CC_${triple.replaceAll("-", "_")}`] = zigScript(`${triple}-cc`, `cc -target ${triple.replace("-unknown-", "-")}`);
		env[`AR_${triple.replaceAll("-", "_")}`] = zigScript(`${triple}-ar`, "ar");
		// cc-rs would add clang's `--target=…`, which Zig spells `-target`, given above; without its
		// defaults, the flags are these (Zig's own default would sanitize, needing a runtime).
		env.CRATE_CC_NO_DEFAULTS = "1";
		env[`CFLAGS_${triple.replaceAll("-", "_")}`] = "-O2 -fPIC -fno-sanitize=all";
		// Deployed, never run under `rocx dev`: no debug info (the symbols stay), as rocx-cli's
		// Hosts.server_host! builds it and a release's hosts are stripped.
		env.CARGO_PROFILE_RELEASE_DEBUG = "0";
		run("rustup", ["target", "add", triple], { env });
	}
	return env;
}

const webHostDir = join(root, "web", "host");

/** The browser's host (web/host, Rust with no std, and web/memory, which it shares with the phone's
 * host): cargo's static library for wasm32, made the relocatable object Roc links each app's wasm
 * with (web/platform/targets/wasm32/host.wasm) by `zig wasm-ld -r`, every object in it kept (Roc's
 * link takes what the app uses). Built when their Rust is newer than the object; rocx's own builds
 * do the same (rocx-cli/Hosts.roc's web_host!). */
export function buildWebHost({ render = false } = {}) {
	// The tests' (`render`): built with the host's `render` feature, in its own target directory, into
	// web/test/build/render-host.wasm; never the platform's host.wasm, which rocx build ships.
	const object = render ? join(root, "web", "test", "build", "render-host.wasm") : join(root, "web", "platform", "targets", "wasm32", "host.wasm");
	// Its Rust, rocx-memory's (web/memory) and rocx-engine's (engine/: the browser's host is the
	// engine for wasm32, D-158), which it shares with the phone's host.
	const memoryDir = join(root, "web", "memory");
	const engineDir = join(root, "engine");
	const sources = [
		...["Cargo.toml", ...readdirSync(join(webHostDir, "src")).map((name) => join("src", name))].map((name) => join(webHostDir, name)),
		...["Cargo.toml", ...readdirSync(join(memoryDir, "src")).map((name) => join("src", name))].map((name) => join(memoryDir, name)),
		...["Cargo.toml", "build.rs", ...readdirSync(join(engineDir, "src")).map((name) => join("src", name))].map((name) => join(engineDir, name)),
	];
	if (existsSync(object) && sources.every((source) => statSync(source).mtimeMs <= statSync(object).mtimeMs)) return object;
	// Its source paths written from the repository and the home directory, so a panic's place in the
	// wasm names neither (rocx-cli/Hosts.roc's web_host_object! passes the same, and they share
	// web/host/target).
	const env = { ...rustEnv(), CARGO_ENCODED_RUSTFLAGS: [...(process.env.HOME ? [`--remap-path-prefix=${process.env.HOME}=~`] : []), `--remap-path-prefix=${realpathSync(root)}=rocx`].join("\x1f") };
	const triple = "wasm32-unknown-unknown";
	const sysroot = run("rustc", ["--print", "sysroot"], { env }).stdout.trim();
	if (!existsSync(join(sysroot, "lib", "rustlib", triple))) run("rustup", ["target", "add", triple], { env });
	const target = join(webHostDir, render ? "target-render" : "target");
	run("cargo", ["build", "--release", "--target", triple, "--target-dir", target, ...(render ? ["--features", "render"] : [])], { cwd: webHostDir, env });
	mkdirSync(dirname(object), { recursive: true });
	// Whole or not at all: another build may be linking against it right now.
	const partial = `${object}.${process.pid}.tmp`;
	run(zig(), ["wasm-ld", "-r", "--whole-archive", join(target, triple, "release", "librocx_web_host.a"), "-o", partial]);
	renameSync(partial, object);
	return object;
}

/** The browser's platform as the tests build their apps on it: web/platform's modules beside the
 * host built with its `render` feature (`buildWebHost({ render: true })`: the engine's server mode
 * in the app's wasm, so `renderToString` renders a page as the server does), in
 * web/test/build/render-platform/. Its main.roc, which `roc build --replace-dep` puts in place of
 * the platform an app names (`renderBuildFlags`). */
export function renderPlatform() {
	const host = buildWebHost({ render: true });
	const dir = join(root, "web", "test", "build", "render-platform");
	const platform = join(root, "web", "platform");
	mkdirSync(join(dir, "targets", "wasm32"), { recursive: true });
	for (const name of readdirSync(platform).filter((name) => name.endsWith(".roc"))) {
		// Its main.roc exports the render (`rocx_render`) too, which only this host has.
		const text = readFileSync(join(platform, name), "utf8");
		const wanted = name === "main.roc" ? text.replace('exports: ["rocx_start",', 'exports: ["rocx_render", "rocx_start",') : text;
		if (name === "main.roc" && wanted === text) throw new Error("web/platform/main.roc: no exports list to add rocx_render to");
		const to = join(dir, name);
		if (!existsSync(to) || readFileSync(to, "utf8") !== wanted) writeFileSync(to, wanted);
	}
	const object = join(dir, "targets", "wasm32", "host.wasm");
	if (!existsSync(object) || statSync(object).mtimeMs < statSync(host).mtimeMs) writeFileSync(object, readFileSync(host));
	return join(dir, "main.roc");
}

/** The flags that build `app` (a .roc file) on the tests' platform (`renderPlatform`): the platform
 * its header names replaced. */
export function renderBuildFlags(app, main = renderPlatform()) {
	// The platform as the header names it, resolved from the app's folder (roc resolves OLD from the
	// current directory, and compares where it leads).
	const named = /platform\s+"([^"]+)"/.exec(readFileSync(app, "utf8"))?.[1];
	return named ? ["--replace-dep", resolve(dirname(app), named), main] : [];
}

/** The unit tests of a host module that uses only Rust's standard library (`kv.rs`), compiled on
 * their own (`rustc --test` into `out`) and run: the host's crate defines `main` for Roc, so `cargo
 * test` can't run them. The server's host's, or another's (`host`: cli/host). Its status and what it
 * printed. */
export function hostUnitTests(module, out, host = hostDir) {
	const edition = /^edition = "(\d+)"/m.exec(readFileSync(join(host, "Cargo.toml"), "utf8"))?.[1] ?? "2024";
	run("rustc", ["--edition", edition, "--test", join(host, "src", module), "-o", out], { env: rustEnv() });
	return spawnSync(out, [], { encoding: "utf8" });
}

/** Starts a server built on the platform, with `flags`; resolves when it listens: its URL, what it
 * has logged, and how to stop it (SIGTERM; resolves to its exit code). */
export async function start(executable, flags = []) {
	const child = spawn(executable, ["--port", "0", ...flags], { stdio: ["ignore", "ignore", "pipe"] });
	let said = "";
	const url = await new Promise((resolve, reject) => {
		child.stderr.on("data", (chunk) => {
			said += chunk;
			// The whole line: the address may arrive in pieces.
			const match = /rocx server: (http:\/\/\S+) /.exec(said);
			if (match) resolve(match[1]);
		});
		child.on("exit", (code) => reject(new Error(`${executable} exited (${code}):\n${said}`)));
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
 * optimized unless `specialize` (or `ROCX_SPECIALIZE=yes`) asks otherwise (`specializeFlags`). */
export function buildApp(app, output, { target = nativeTarget(), opt = "dev", specialize } = {}) {
	mkdirSync(dirname(output), { recursive: true });
	run(roc(), ["build", `--target=${target}`, `--opt=${opt}`, ...specializeFlags(opt, specialize), `--output=${output}`, app]);
}

// Run as a script, by its path or through a link to it (an app's `.rocx`: `node .rocx/server/build.mjs`),
// whose path isn't the module's own.
if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
	const args = process.argv.slice(2);
	const option = (name, otherwise) => args.find((arg) => arg.startsWith(`--${name}=`))?.split("=")[1] ?? otherwise;
	const [app, output] = args.filter((arg) => !arg.startsWith("--"));
	if (!app || !output) {
		console.error(readFileSync(fileURLToPath(import.meta.url), "utf8").split("\n").slice(0, 8).join("\n"));
		process.exit(2);
	}
	const target = option("target", nativeTarget());
	buildHost({ target });
	const specialize = option("specialize");
	buildApp(app, output, { target, opt: option("opt", "dev"), specialize: specialize === undefined ? undefined : specialize === "yes" });
	console.error(`built ${output} (${target})`);
}
