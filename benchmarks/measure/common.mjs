// What the measuring scripts (benchmarks/measure, D-158's numbers) and the conformance suite share: the trees they compare (a worktree, or a git ref
// unpacked into a scratch directory), the apps (hello, tasks, board, journal, and the docs site's
// front page) and how each is built to deploy in a tree, and file sizes.
//
// A tree is a directory with the repository (a worktree: `~/rocx-wt/<topic>`), or a git ref
// (`master`, a branch, a commit): `git archive` of it unpacked into $TMPDIR/rocx-measure/<ref>-<sha>,
// given the main checkout's .tools (linked) and a bin/rocx: the running tree's, copied, or its own,
// built there, when its rocx-cli differs (`ownRocx`).
import { spawnSync } from "node:child_process";
import { copyFileSync, cpSync, existsSync, mkdirSync, readFileSync, readdirSync, realpathSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { brotliCompressSync, constants, gzipSync } from "node:zlib";

export const here = dirname(fileURLToPath(import.meta.url));
export const root = resolve(here, "../..");
// By its real path: macOS's $TMPDIR is under /var, a link to /private/var, and a script that asks
// whether it is the one node ran (site/build.mjs: process.argv[1] against import.meta.url, which is
// the real path) would answer no there, and do nothing.
export const scratch = process.env.ROCX_MEASURE_DIR ?? join(realpathSync(tmpdir()), "rocx-measure");

export function run(command, args, options = {}) {
	const result = spawnSync(command, args, { encoding: "utf8", maxBuffer: 1 << 28, ...options });
	if (result.status !== 0) throw new Error(`${command} ${args.join(" ")} (${result.status ?? result.signal}):\n${(result.stdout ?? "").slice(-4000)}${(result.stderr ?? "").slice(-4000)}`);
	return result.stdout;
}

/** The base a branch is measured against by default: where it left master (`git merge-base master
 * HEAD`, the branch's fork point), not master's head, which moves and is built again each time. */
export function forkPoint() {
	return run("git", ["merge-base", "master", "HEAD"], { cwd: root }).trim().slice(0, 10);
}

/** `--name value` or `--name=value` from the command line. */
export function option(argv, name, fallback = null) {
	const at = argv.findIndex((arg) => arg === `--${name}` || arg.startsWith(`--${name}=`));
	if (at < 0) return fallback;
	return argv[at].includes("=") ? argv[at].slice(argv[at].indexOf("=") + 1) : argv[at + 1];
}

/** A tree to build in: `{ label, dir }`. A directory as it is; a git ref unpacked (above). */
export function tree(spec) {
	const path = resolve(spec.replace(/^~(?=\/|$)/, process.env.HOME));
	if (existsSync(join(path, "Justfile"))) return { label: basename(path), dir: path };
	const sha = run("git", ["rev-parse", "--short=10", spec], { cwd: root }).trim();
	const dir = join(scratch, `${spec.replace(/[^\w.-]+/g, "-")}-${sha}`);
	if (!existsSync(join(dir, "Justfile"))) {
		mkdirSync(dir, { recursive: true });
		const archive = spawnSync("git", ["archive", "--format=tar", spec], { cwd: root, maxBuffer: 1 << 30 });
		if (archive.status !== 0) throw new Error(`git archive ${spec}: ${archive.stderr}`);
		run("tar", ["-x", "-C", dir], { input: archive.stdout });
	}
	const tools = join(dir, ".tools");
	if (!existsSync(tools)) symlinkSync(realTools(), tools);
	ownRocx(dir, sha);
	return { label: `${spec.replace(/[^\w.-]+/g, "-")}@${sha}`, dir };
}

/**
 * The unpacked tree's bin/rocx: the running tree's, copied, when the ref's CLI sources (rocx-cli/,
 * cli/, packages/qr) are this tree's; else built from its own (`bin/rocx self-build` there, run by
 * the copy: a minute or two). The copy can't be trusted to notice by itself: git archive gives every
 * file the commit's time, older than the copy, so rocx's freshness check would pass, and a branch
 * whose `rocx build` writes other files (the browser's, say) would be built by master's rocx.
 */
function ownRocx(dir, sha) {
	const binary = join(dir, "bin", "rocx");
	// bin/.rocx-opt is written once its bin/rocx is right (copied below, or by self-build when it has
	// built one); a binary without it may be the copy another process is building over.
	const opt = join(dir, "bin", ".rocx-opt");
	if (existsSync(binary) && existsSync(opt)) return;
	mkdirSync(join(dir, "bin"), { recursive: true });
	const differs = (paths) => spawnSync("git", ["diff", "--quiet", "HEAD", sha, "--", ...paths], { cwd: root }).status !== 0;
	if (!existsSync(binary)) copyFileSync(join(root, "bin", "rocx"), binary);
	if (!differs(["rocx-cli", "cli", "packages/qr"])) {
		writeFileSync(opt, existsSync(join(root, "bin", ".rocx-opt")) ? readFileSync(join(root, "bin", ".rocx-opt")) : "speed");
		return;
	}
	// The CLI's host library (gitignored, so not in the archive): this tree's, when cli/host is the same.
	const targets = join(root, "cli", "platform", "targets");
	if (!differs(["cli/host"]) && existsSync(targets) && !existsSync(join(dir, "cli", "platform", "targets"))) cpSync(targets, join(dir, "cli", "platform", "targets"), { recursive: true });
	console.log(`${basename(dir)}: its rocx-cli differs from this tree's; building its own bin/rocx`);
	// With no bin/.rocx-opt there, self-build doesn't take the copy for fresh; if another process is
	// building it, self-build waits on its lock (bin/.rocx-building) and finds it built.
	run(binary, ["self-build"], { cwd: dir, stdio: ["ignore", "pipe", "inherit"] });
}

/** The main checkout's .tools (every worktree links it). */
function realTools() {
	const here = join(root, ".tools");
	return existsSync(here) ? spawnSync("realpath", [here], { encoding: "utf8" }).stdout.trim() : here;
}

/** The apps measured, each with the pages its server's render is timed on. */
export const APPS = [
	{ name: "hello", dir: "examples/hello", paths: ["/"] },
	{ name: "tasks", dir: "examples/tasks", paths: ["/", "/me"] },
	{ name: "board", dir: "examples/board", paths: ["/join", "/"] },
	{ name: "journal", dir: "examples/journal", paths: ["/en", "/en/tags", "/en/search"] },
	{ name: "site", dir: "site", paths: ["/", "/components", "/routing"] },
];

export function apps(argv) {
	const names = option(argv, "apps", null)?.split(",");
	if (names) for (const name of names) if (!APPS.some((app) => app.name === name)) throw new Error(`no app ${name} (apps: ${APPS.map((app) => app.name).join(", ")})`);
	return APPS.filter((app) => !names || names.includes(app.name));
}

/**
 * The app built to deploy in `tree`, kept in the scratch directory (built again with `rebuild`):
 * `{ static, server, serverArgs }`: the files a browser downloads, and how to start its server. An
 * example: `rocx build` (its server for speed, its wasm for size, the runtime shaken and minified).
 * The site: `node site/build.mjs` in the tree (the static copy GitHub Pages serves, site/dist, and
 * its server as the build starts it).
 */
export function built(treeInfo, app, { rebuild = false } = {}) {
	const out = join(scratch, "builds", treeInfo.label, app.name);
	const marker = join(out, "built.json");
	if (!rebuild && existsSync(marker)) return { ...JSON.parse(readFileSync(marker, "utf8")), kept: true };
	mkdirSync(out, { recursive: true });
	const env = { ...process.env, ROC: join(treeInfo.dir, ".tools", "roc-active") };
	let result;
	const started = Date.now();
	if (app.name === "site") {
		run("node", [join(treeInfo.dir, "site", "build.mjs")], { cwd: treeInfo.dir, env });
		const site = join(treeInfo.dir, "site");
		result = {
			static: join(site, "dist"),
			server: join(site, "build", "server"),
			serverArgs: ["--static", join(site, "static"), "--static", join(site, "build", "client", "static"), "--context-file", join(site, "build", "context.txt")],
		};
	} else {
		const dist = join(out, "dist");
		run(join(treeInfo.dir, "bin", "rocx"), ["build", join(treeInfo.dir, app.dir), "--out", dist], { cwd: treeInfo.dir, env });
		result = { static: join(dist, "static"), server: join(dist, "server"), serverArgs: ["--static", join(dist, "static")] };
	}
	// A build that wrote nothing isn't kept as one (it would be measured as nothing, or its server not found).
	for (const path of [result.static, result.server]) if (!existsSync(path)) throw new Error(`building ${app.name} in ${treeInfo.label} left no ${path}`);
	result.tree = treeInfo;
	result.seconds = Math.round((Date.now() - started) / 1000);
	writeFileSync(marker, JSON.stringify(result, null, 1));
	return result;
}

/** A file's sizes: as it is, gzipped (level 9) and brotli'd (quality 11), as the site measures its own. */
export function sizes(bytes) {
	return {
		bytes: bytes.length,
		gzip: gzipSync(bytes, { level: 9 }).length,
		brotli: brotliCompressSync(bytes, { params: { [constants.BROTLI_PARAM_QUALITY]: 11 } }).length,
	};
}

/** Every file under `dir` whose name ends with one of `endings`, as paths from `dir`. */
export function filesUnder(dir, endings) {
	const found = [];
	const walk = (at) => {
		for (const entry of readdirSync(at, { withFileTypes: true })) {
			const path = join(at, entry.name);
			if (entry.isDirectory()) walk(path);
			else if (endings.some((ending) => entry.name.endsWith(ending)) && statSync(path).size > 0) found.push(relative(dir, path));
		}
	};
	if (existsSync(dir)) walk(dir);
	return found.sort();
}

export const kb = (bytes) => (bytes / 1024).toFixed(1);
