#!/usr/bin/env node
// What each app's browser downloads, as a release ships it: its wasm (app.wasm: main, where it is cut by
// page), the engine's it runs over (kept across the app's deploys, D-279) and start.js, raw, gzipped and
// brotli'd (quality 11), in KB. An example's as its tests built it (`just examples`: packages/testing's
// buildForTests builds the browser's half as `rocx build` does, --opt=speed over an engine with the
// features its code uses), the docs site's as `just site` copies it (site/dist/rocx/). Only what is
// built is measured.
//
//   node test/sizes.mjs                           what is built, as a table
//   node test/sizes.mjs --out sizes.json          and the numbers as JSON
//   node test/sizes.mjs --baseline before.json    each against an earlier run's
//
// CI (.github/workflows/ci.yml) runs it after `just examples` and after `just site`, each job's table
// in its summary, against the last master run's numbers (its artifact). Information, never a failure:
// features come before size.
import { appendFileSync, existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { join } from "node:path";
import { brotliCompressSync, constants, gzipSync } from "node:zlib";
import { exampleNames, root } from "../site/example-apps.mjs";

const args = process.argv.slice(2);
const option = (name) => {
	const at = args.indexOf(`--${name}`);
	return at >= 0 ? args[at + 1] : undefined;
};

/** Each app built here: its name and the folder its browser's files are in. */
const apps = [
	...exampleNames().map((name) => ({ name, dir: join(root, "examples", name, "build", "test", "client", "static", "rocx") })),
	{ name: "site", dir: join(root, "site", "dist", "rocx") },
].filter((app) => existsSync(join(app.dir, "app.wasm")));

const kb = (bytes) => Math.round(bytes / 102.4) / 10;
const measure = (file) => {
	if (!existsSync(file)) return null;
	const bytes = readFileSync(file);
	return { raw: kb(bytes.length), gzip: kb(gzipSync(bytes, { level: 9 }).length), brotli: kb(brotliCompressSync(bytes, { params: { [constants.BROTLI_PARAM_QUALITY]: 11 } }).length) };
};
const results = Object.fromEntries(apps.map((app) => [app.name, { wasm: measure(join(app.dir, "app.wasm")), engine: measure(join(app.dir, readdirSync(app.dir).find((file) => /^engine-[0-9a-f]{16}\.wasm$/.test(file)) ?? "engine.wasm")), start: measure(join(app.dir, "start.js")) }]));

const baselineFile = option("baseline");
const baseline = baselineFile && existsSync(baselineFile) ? JSON.parse(readFileSync(baselineFile, "utf8")) : null;
const commit = process.env.GITHUB_SHA ?? spawnSync("git", ["rev-parse", "HEAD"], { cwd: root, encoding: "utf8" }).stdout.trim();

/** A number of KB, and how far it moved from the baseline's. */
const cell = (name, file, key) => {
	const now = results[name][file]?.[key];
	if (now === undefined) return "";
	const before = baseline?.results?.[name]?.[file]?.[key];
	if (before === undefined || before === now) return `${now}`;
	const change = Math.round((now - before) * 10) / 10;
	return `${now} (${change > 0 ? "+" : ""}${change})`;
};
const lines = [
	"### Browser download sizes (KB)",
	"",
	`${baseline ? `Against master's ${baseline.commit} (${baseline.date.slice(0, 10)}).` : "No earlier run to compare with."} Information, not a check: features come before size.`,
	"",
	"| app | wasm | wasm, gzip | wasm, brotli | engine | engine, brotli | start.js | start.js, brotli |",
	"|---|--:|--:|--:|--:|--:|--:|--:|",
	...apps.map(({ name }) => `| ${name} | ${cell(name, "wasm", "raw")} | ${cell(name, "wasm", "gzip")} | ${cell(name, "wasm", "brotli")} | ${cell(name, "engine", "raw")} | ${cell(name, "engine", "brotli")} | ${cell(name, "start", "raw")} | ${cell(name, "start", "brotli")} |`),
];
if (apps.length === 0) lines.push("", "Nothing is built: `just examples` or `just site` first.");
const table = lines.join("\n");
console.log(table);
if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${table}\n`);

const out = option("out");
if (out) writeFileSync(out, `${JSON.stringify({ commit: commit.slice(0, 10), date: new Date().toISOString(), results }, null, "\t")}\n`);
