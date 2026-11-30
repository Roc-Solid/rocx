// The repository's builds, for its JavaScript (the tests, site/build.mjs, the scripts): rocx itself
// (bin/rocx), the platforms' hosts, and an app on the server platform as one native executable.
// rocx builds itself and the hosts (`rocx self-build`, rocx-cli/Hosts.roc: the one implementation,
// which `rocx dev` and `rocx build` use too); the functions here run it.
//
//   node server/build.mjs <app.roc> <output> [--opt=dev|speed] [--target=arm64mac|x64mac|arm64musl|x64musl]
//                                             [--specialize=yes]
//
// `--opt=speed` builds with boxy lowering (`--specialize=no`) unless `--specialize=yes` or
// `ROCX_SPECIALIZE=yes` asks for lambda-set specialization (D-064: specialized, a large app's
// render can outgrow its stack).
//
// Roc links the app against the server's host (server/platform/targets/<target>/libhost.a), built
// first. A musl target is a static Linux executable; the C runtime it links (rcrt1.o, libc.a, and
// libunwind.a, which Rust's std needs) comes from Rust's own musl target, which rustup adds, and Zig
// compiles the host's C for it.
import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, statSync, writeFileSync } from "node:fs";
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
 * .tools/rust. */
function rustEnv() {
	const tools = join(root, ".tools", "rust");
	if (onPath("cargo") || !existsSync(join(tools, "cargo", "bin", "cargo"))) return { ...process.env };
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

/**
 * The server's host for `target` with `engines` alone of the database engines beside SQLite
 * (server/host's cargo features, D-104: [] for SQLite alone, ["turso"], ["postgres"]), in a cargo
 * target directory of its own, as rocx-cli's Hosts.release_platform! builds it in a clone: the
 * library's path (`rocx self-build --host server --engines …`).
 */
export function buildHostEngines({ target, engines }) {
	return selfBuild(["--host", "server", "--target", target, "--engines", engines.length === 0 ? "sqlite" : engines.join(",")]);
}

/** The browser's host (web/host, with rocx-engine and web/memory): the object Roc links each app's
 * wasm with (web/platform/targets/wasm32/host.wasm), built when its Rust changed: `rocx self-build
 * --host web`. With `render`, the tests' (`--render`): built with the host's `render` feature into
 * web/test/build/render-host.wasm, never the platform's host.wasm, which rocx build ships. Its path. */
export function buildWebHost({ render = false } = {}) {
	return selfBuild(["--host", "web", ...(render ? ["--render"] : [])]);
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
export function hostUnitTests(module, out, host = join(root, "server", "host")) {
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
