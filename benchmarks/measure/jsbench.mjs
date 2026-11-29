// krausest's js-framework-benchmark runner on builds of the keyed entry side by side (the clear
// workstream's: runtime.js from master against the engine), without `just js-bench`'s entries,
// report or docs JSON: each build put in the benchmark's clone as an entry of its own, the runner run
// on each benchmark with every entry in turn (the second round in reverse order), the means pooled,
// then the entries taken out again.
//
//   node benchmarks/measure/jsbench.mjs master=<dir> engine=<dir> [--rounds 1] [--count 10]
//        [--benchmarks 01_,02_,…] [--out <file.md>]
//
// Each <dir> is a keyed entry built as rows.mjs's are (`rocx build benchmarks/jsframework/keyed
// --static <dir>/frameworks/keyed/roc-solid/ --base /frameworks/keyed/roc-solid/`); it is copied to
// frameworks/keyed/rocx-<name>/ in the clone (JS_FRAMEWORK_BENCHMARK_DIR, ~/jsfb/js-framework-benchmark,
// set up as benchmarks/jsframework/README.md says, its runner patched), whose server is started on
// JSFB_PORT (8725 by default; never 8080). Run it on a quiet machine (load under 8): the runner's
// timings are the browser's own and move with the load. The benchmarks' CPU slowdowns are the
// runner's (update, select, swap and clear 4x, remove 2x).
import { spawn, spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { homedir, loadavg } from "node:os";
import { join, resolve } from "node:path";

const argv = process.argv.slice(2);
const value = (name, fallback) => {
	const at = argv.indexOf(`--${name}`);
	return at >= 0 ? argv[at + 1] : fallback;
};
const builds = argv.filter((arg) => /^[\w-]+=/.test(arg)).map((arg) => ({ name: arg.split("=")[0], dir: resolve(arg.slice(arg.indexOf("=") + 1)) }));
if (!builds.length) {
	console.error("usage: jsbench.mjs <name>=<dir> … [--rounds 1] [--count 10] [--benchmarks 01_,…] [--out file.md]");
	process.exit(2);
}
const clone = process.env.JS_FRAMEWORK_BENCHMARK_DIR ?? join(homedir(), "jsfb", "js-framework-benchmark");
const port = process.env.JSFB_PORT ?? "8725";
if (port === "8080") throw new Error("8080 is the user's dev server's");
const rounds = Number(value("rounds", "1"));
const count = value("count", "10");
const LABELS = {
	"01_run1k": "create 1,000",
	"02_replace1k": "replace 1,000",
	"03_update10th1k_x16": "partial update",
	"04_select1k": "select row",
	"05_swap1k": "swap rows",
	"06_remove-one-1k": "remove row",
	"07_create10k": "create 10,000",
	"08_create1k-after1k_x2": "append 1,000",
	"09_clear1k_x8": "clear 1,000",
	"21_ready-memory": "ready memory (MB)",
	"22_run-memory": "memory, 1,000 rows (MB)",
	"25_run-clear-memory": "memory, 5 create/clear cycles (MB)",
};
const benchmarks = value("benchmarks", "01_,02_,03_,04_,05_,06_,07_,08_,09_,21_,22_,25_").split(",");

function chrome() {
	if (process.env.CHROME) return process.env.CHROME;
	const dir = join(homedir(), "jsfb", "browsers", "chrome");
	for (const version of existsSync(dir) ? readdirSync(dir).sort().reverse() : []) {
		const binary = join(dir, version, "chrome-mac-arm64", "Google Chrome for Testing.app", "Contents", "MacOS", "Google Chrome for Testing");
		if (existsSync(binary)) return binary;
	}
	throw new Error("no Chrome for Testing under ~/jsfb/browsers: set CHROME");
}

// The entries, each a copy of its build with the package files the benchmark's server lists it by.
const entries = builds.map(({ name, dir }) => {
	const directory = `rocx-${name}`;
	const into = join(clone, "frameworks", "keyed", directory);
	rmSync(into, { recursive: true, force: true });
	cpSync(join(dir, "frameworks", "keyed", "roc-solid"), into, { recursive: true });
	// Built for /frameworks/keyed/roc-solid/: its pages name start.js there, and the engine takes its
	// base from where start.js is (a page under another base is a page of no route).
	for (const page of ["index.html", "404.html"].filter((file) => existsSync(join(into, file)))) {
		writeFileSync(join(into, page), readFileSync(join(into, page), "utf8").replaceAll("/frameworks/keyed/roc-solid/", `/frameworks/keyed/${directory}/`));
	}
	writeFileSync(join(into, "package.json"), `${JSON.stringify({ name: `js-framework-benchmark-keyed-${directory}`, version: "1.0.0", "js-framework-benchmark": { frameworkVersion: name, frameworkHomeURL: "", language: "Roc", issues: [] }, scripts: { "build-prod": "echo built elsewhere" } }, null, 2)}\n`);
	writeFileSync(join(into, "package-lock.json"), `${JSON.stringify({ name: `js-framework-benchmark-keyed-${directory}`, version: "1.0.0", lockfileVersion: 3, requires: true, packages: {} }, null, 2)}\n`);
	return { name, directory, framework: `keyed/${directory}`, into };
});

const server = spawn("npm", ["start"], { cwd: clone, env: { ...process.env, PORT: port }, stdio: "ignore", detached: true });
const stop = () => {
	try {
		process.kill(-server.pid);
	} catch {}
	for (const entry of entries) rmSync(entry.into, { recursive: true, force: true });
};
process.on("SIGINT", () => (stop(), process.exit(130)));
process.on("SIGTERM", () => (stop(), process.exit(143)));
for (let i = 0; i < 100; i++) {
	if (await fetch(`http://localhost:${port}/ls`).then((response) => response.ok, () => false)) break;
	await new Promise((done) => setTimeout(done, 200));
}

const binary = chrome();
const results = join(clone, "webdriver-ts", "results");
const pooled = {};
const load = { before: loadavg()[0] };
try {
	for (let round = 1; round <= rounds; round++) {
		const order = round % 2 ? entries : [...entries].reverse();
		rmSync(results, { recursive: true, force: true });
		mkdirSync(results, { recursive: true });
		for (const benchmark of benchmarks) {
			console.error(`round ${round}/${rounds}, ${benchmark} (load ${loadavg()[0].toFixed(1)})`);
			const ran = spawnSync("npm", ["run", "bench", "--", "--headless", "--chromeBinary", binary, "--count", count, "--benchmark", benchmark, "--framework", ...order.map((entry) => entry.framework)], { cwd: join(clone, "webdriver-ts"), env: { ...process.env, PORT: port }, encoding: "utf8", maxBuffer: 1 << 28 });
			if (ran.status !== 0) console.error(`  the runner exited ${ran.status}:\n${ran.stdout.slice(-2000)}\n${ran.stderr.slice(-2000)}`);
		}
		for (const file of readdirSync(results)) {
			const result = JSON.parse(readFileSync(join(results, file), "utf8"));
			const entry = entries.find((each) => result.framework.startsWith(`${each.directory}-v`));
			if (!entry) continue;
			const values = result.values.total?.values ?? result.values.DEFAULT?.values ?? [];
			((pooled[result.benchmark] ??= {})[entry.name] ??= []).push(...values);
		}
	}
} finally {
	stop();
}
load.after = loadavg()[0];

const mean = (list) => list.reduce((a, b) => a + b, 0) / list.length;
const first = entries[0].name;
const lines = [`js-framework-benchmark (keyed), ${rounds} round(s) of ${count} iterations, Chrome for Testing, load ${load.before.toFixed(1)} → ${load.after.toFixed(1)}; means, ratios against ${first}`, "", `| | ${entries.map((entry) => entry.name).join(" | ")} |`, `|---|${entries.map(() => "---").join("|")}|`];
const geo = Object.fromEntries(entries.map((entry) => [entry.name, []]));
for (const benchmark of Object.keys(LABELS)) {
	const row = pooled[benchmark];
	if (!row) continue;
	const cells = entries.map((entry) => {
		const list = row[entry.name];
		if (!list?.length) return "—";
		const m = mean(list);
		if (benchmark < "10") geo[entry.name].push(m);
		return entry.name === first || !row[first]?.length ? m.toFixed(1) : `${m.toFixed(1)} (${(m / mean(row[first])).toFixed(2)}x)`;
	});
	lines.push(`| ${LABELS[benchmark]} | ${cells.join(" | ")} |`);
}
const geomeans = entries.map((entry) => (geo[entry.name].length ? Math.exp(mean(geo[entry.name].map(Math.log))) : NaN));
lines.push(`| CPU geomean | ${geomeans.map((g, i) => (i === 0 ? g.toFixed(1) : `${g.toFixed(1)} (${(g / geomeans[0]).toFixed(2)}x)`)).join(" | ")} |`);
const table = lines.join("\n");
console.log(table);
if (value("out")) writeFileSync(value("out"), `${table}\n`);
