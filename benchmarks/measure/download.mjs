#!/usr/bin/env node
// What a browser downloads for each app, on two trees: the page's own files (rocx/: the wasm, the
// runtime or the engine's applier, start.js, whatever the tree's build puts there), raw, gzipped and
// brotli'd, and the other JavaScript and wasm the app's static files have, listed apart. Each app
// built to deploy (common.mjs's `built`: `rocx build`, or the site's build).
//
//   node benchmarks/measure/download.mjs --branch ~/rocx-wt/<topic>     # against where it left master
//   node benchmarks/measure/download.mjs --base master --branch ~/rocx-wt/<topic>
//   node benchmarks/measure/download.mjs --base master --branch <topic> --apps hello,tasks
//   just measure download --base master --branch <tree> [--apps …] [--rebuild] [--out file.json]
//
// A first build in a tree builds its hosts (minutes); the builds are kept in $TMPDIR/rocx-measure.
// Prints a table (markdown) and writes the numbers as JSON (--out; build/download.json by default).
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { apps, built, filesUnder, forkPoint, here, kb, option, sizes, tree } from "./common.mjs";

const argv = process.argv.slice(2);
const trees = [["base", option(argv, "base", null) ?? forkPoint()], ["branch", option(argv, "branch", null)]].filter(([, spec]) => spec).map(([role, spec]) => ({ role, ...tree(spec) }));
const out = option(argv, "out", join(here, "build", "download.json"));
const rebuild = argv.includes("--rebuild");

const results = [];
for (const app of apps(argv)) {
	for (const each of trees) {
		process.stderr.write(`${app.name} in ${each.label}: `);
		try {
			const build = built(each, app, { rebuild });
			const page = filesUnder(join(build.static, "rocx"), [".wasm", ".js", ".mjs"]).map((file) => ({ file: `rocx/${file}`, ...sizes(readFileSync(join(build.static, "rocx", file))) }));
			const others = filesUnder(build.static, [".wasm", ".js", ".mjs"]).filter((file) => !file.startsWith("rocx/")).map((file) => ({ file, ...sizes(readFileSync(join(build.static, file))) }));
			const total = (list, kind) => list.reduce((sum, file) => sum + file[kind], 0);
			const sum = (list) => ({ bytes: total(list, "bytes"), gzip: total(list, "gzip"), brotli: total(list, "brotli") });
			const wasm = page.filter((file) => file.file.endsWith(".wasm"));
			const js = page.filter((file) => !file.file.endsWith(".wasm"));
			results.push({ app: app.name, tree: each.label, role: each.role, page, others, wasm: sum(wasm), js: sum(js), total: sum(page), othersTotal: sum(others) });
			process.stderr.write(`${kb(sum(page).brotli)} KB brotli (${build.kept ? "the build kept from before" : `${build.seconds} s to build`})\n`);
		} catch (error) {
			results.push({ app: app.name, tree: each.label, role: each.role, failed: error.message.slice(0, 2000) });
			process.stderr.write(`failed: ${error.message.split("\n")[0]}\n`);
		}
	}
}

mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, JSON.stringify({ when: new Date().toISOString(), trees: trees.map(({ role, label }) => ({ role, label })), results }, null, 1));

const lines = [];
lines.push(`Browser download per app (the page's own files under /rocx/), KB: raw / gzip / brotli. ${new Date().toISOString().slice(0, 16)}Z.`, "");
lines.push(`| App | Tree | wasm | JS | Together | Brotli against base | Other JS and wasm |`, "|---|---|---|---|---|---|---|");
const triple = (s) => `${kb(s.bytes)} / ${kb(s.gzip)} / ${kb(s.brotli)}`;
for (const result of results) {
	if (result.failed) {
		lines.push(`| ${result.app} | ${result.tree} | failed | | | | |`);
		continue;
	}
	const base = results.find((each) => each.app === result.app && each.role === "base" && !each.failed);
	const against = base && result.role !== "base" ? `${result.total.brotli >= base.total.brotli ? "+" : ""}${kb(result.total.brotli - base.total.brotli)} KB (${((result.total.brotli / base.total.brotli) * 100).toFixed(0)}%)` : "";
	lines.push(`| ${result.app} | ${result.tree} | ${triple(result.wasm)} | ${triple(result.js)} | ${triple(result.total)} | ${against} | ${result.others.length ? `${result.others.length} files, ${kb(result.othersTotal.brotli)} KB brotli` : "-"} |`);
}
lines.push("", "Files:", "");
for (const result of results.filter((each) => !each.failed)) lines.push(`- ${result.app} in ${result.tree}: ${result.page.map((file) => `${file.file} ${kb(file.bytes)} KB (${kb(file.brotli)} br)`).join(", ")}`);
console.log(lines.join("\n"));
writeFileSync(out.replace(/\.json$/, ".md"), lines.join("\n") + "\n");
