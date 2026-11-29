#!/usr/bin/env node
// The server's render time per page, for two server builds of each app: both started (ports 8742
// and 8743, each in a scratch directory of its own, so each has its own SQLite file), each page
// asked for in turns (base, branch, base, …) over one kept-alive connection each, after a warm-up;
// the time from the request to the last byte of the answer, at the client (on 127.0.0.1: the
// server's work and a few tens of microseconds). Also whether the two answered the same HTML, byte
// for byte, but the build's own names (data-build, the files' ?v= version), which differ between
// builds of anything: the server's parity, page by page.
//
//   node benchmarks/measure/render.mjs --branch ~/rocx-wt/<topic>       # against where it left master
//   node benchmarks/measure/render.mjs --base master --branch ~/rocx-wt/<topic>
//   node benchmarks/measure/render.mjs --base master --branch <topic> --apps hello --rounds 200
//   just measure render --base master --branch <tree> [--apps …] [--rounds 100] [--warmup 20] [--out file.json]
//
// The builds are common.mjs's (`rocx build`, the site's build), kept in $TMPDIR/rocx-measure; with
// download.mjs run first, nothing is built again. Not a benchmark on a busy machine: compare the two
// columns of one run, not runs.
import { spawn, spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import http from "node:http";
import { tmpdir } from "node:os";
import { dirname, join, relative } from "node:path";
import { apps, built, forkPoint, here, option, root, tree } from "./common.mjs";

const argv = process.argv.slice(2);
const trees = [["base", option(argv, "base", null) ?? forkPoint()], ["branch", option(argv, "branch", null)]].filter(([, spec]) => spec).map(([role, spec]) => ({ role, ...tree(spec) }));
const rounds = Number(option(argv, "rounds", 100));
const warmup = Number(option(argv, "warmup", 20));
const out = option(argv, "out", join(here, "build", "render.json"));
const rebuild = argv.includes("--rebuild");
// ROCX_MEASURE_PORTS moves the range (8740 by default: these are 8742 and 8743).
const PORTS = [Number(process.env.ROCX_MEASURE_PORTS ?? 8740) + 2, Number(process.env.ROCX_MEASURE_PORTS ?? 8740) + 3];

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** A server build started on `port` in a scratch directory; resolves once it answers. */
async function start(build, port) {
	const cwd = mkdtempSync(join(tmpdir(), "rocx-measure-run-"));
	const log = [];
	const child = spawn(build.server, ["--port", String(port), ...build.serverArgs], { cwd, env: { ...process.env, PORT: String(port) }, stdio: ["ignore", "pipe", "pipe"] });
	child.stdout.on("data", (chunk) => log.push(String(chunk)));
	child.stderr.on("data", (chunk) => log.push(String(chunk)));
	let exited = null;
	child.on("exit", (code) => (exited = code));
	child.on("error", (error) => (exited = error.message));
	for (let tries = 0; tries < 300; tries++) {
		if (exited !== null) throw new Error(`the server exited (${exited}): ${log.join("").slice(-2000)}`);
		try {
			await get(`http://127.0.0.1:${port}/`, new http.Agent());
			break;
		} catch {
			await sleep(100);
		}
	}
	return {
		url: `http://127.0.0.1:${port}`,
		log,
		async stop() {
			child.kill();
			await new Promise((resolve) => (exited !== null ? resolve() : child.on("exit", resolve)));
			rmSync(cwd, { recursive: true, force: true });
		},
	};
}

/** A GET: its status, its body, and how long it took to the last byte (ms). */
function get(url, agent) {
	return new Promise((resolve, reject) => {
		const started = process.hrtime.bigint();
		const request = http.get(url, { agent, headers: { accept: "text/html" } }, (response) => {
			const chunks = [];
			response.on("data", (chunk) => chunks.push(chunk));
			response.on("end", () => resolve({ status: response.statusCode, body: Buffer.concat(chunks).toString("utf8"), ms: Number(process.hrtime.bigint() - started) / 1e6 }));
		});
		request.on("error", reject);
	});
}

const quantile = (values, q) => {
	const sorted = [...values].sort((a, b) => a - b);
	return sorted[Math.min(sorted.length - 1, Math.floor(q * sorted.length))];
};

/**
 * Where two pages differ: both written split after each `>` (a tag a line) under build/render-diff/,
 * and `diff`'s hunks counted, so a difference the build makes (a page that prints its own wasm's
 * size, say) can be told from the render's. Each hunk's first lines.
 */
function places(app, path, a, b) {
	const dir = join(dirname(out), "render-diff");
	mkdirSync(dir, { recursive: true });
	const stem = join(dir, `${app.name}${path.replace(/[^\w]+/g, "-")}`);
	writeFileSync(`${stem}.base.html`, a.replace(/>/g, ">\n"));
	writeFileSync(`${stem}.branch.html`, b.replace(/>/g, ">\n"));
	const said = spawnSync("diff", [`${stem}.base.html`, `${stem}.branch.html`], { encoding: "utf8", maxBuffer: 1 << 28 }).stdout;
	const hunks = said.split(/\n(?=\d)/).filter((hunk) => /^\d/.test(hunk));
	return { count: hunks.length, first: hunks.slice(0, 5).map((hunk) => hunk.split("\n").slice(0, 5).map((line) => line.slice(0, 200)).join("\n")), files: stem };
}

/** The page without what differs between any two builds: the build's id and the files' version. */
const comparable = (html) => html.replace(/ data-build="[0-9a-f]+"/g, "").replace(/\?v=[0-9a-f]+/g, "");

const results = [];
for (const app of apps(argv)) {
	let servers = [];
	try {
		const builds = trees.map((each) => built(each, app, { rebuild }));
		servers = await Promise.all(builds.map((build, at) => start(build, PORTS[at])));
		const agents = servers.map(() => new http.Agent({ keepAlive: true, maxSockets: 1 }));
		for (const path of app.paths) {
			const times = servers.map(() => []);
			const answers = [];
			for (let at = 0; at < servers.length; at++) {
				for (let k = 0; k < warmup; k++) await get(`${servers[at].url}${path}`, agents[at]);
				answers.push(await get(`${servers[at].url}${path}`, agents[at]));
			}
			for (let round = 0; round < rounds; round++) {
				for (let at = 0; at < servers.length; at++) {
					const answer = await get(`${servers[at].url}${path}`, agents[at]);
					times[at].push(answer.ms);
				}
			}
			const row = { app: app.name, path, by: trees.map((each, at) => ({ tree: each.label, role: each.role, status: answers[at].status, bytes: answers[at].body.length, median: quantile(times[at], 0.5), p90: quantile(times[at], 0.9), min: Math.min(...times[at]) })) };
			if (answers.length === 2) row.sameHtml = comparable(answers[0].body) === comparable(answers[1].body);
			if (answers.length === 2 && !row.sameHtml) {
				const [a, b] = answers.map((answer) => comparable(answer.body));
				let at = 0;
				while (at < a.length && a[at] === b[at]) at++;
				row.firstDifference = { at, base: a.slice(Math.max(0, at - 80), at + 120), branch: b.slice(Math.max(0, at - 80), at + 120) };
				row.places = places(app, path, a, b);
			}
			results.push(row);
			process.stderr.write(`${app.name} ${path}: ${row.by.map((each) => `${each.role} ${each.median.toFixed(2)} ms (p90 ${each.p90.toFixed(2)})`).join(", ")}${row.sameHtml === undefined ? "" : row.sameHtml ? ", the same HTML" : ", HTML differs"}\n`);
		}
		for (const agent of agents) agent.destroy();
	} catch (error) {
		results.push({ app: app.name, failed: error.message.slice(0, 2000) });
		process.stderr.write(`${app.name}: failed: ${error.message.split("\n")[0]}\n`);
	} finally {
		for (const server of servers) await server.stop();
	}
}

mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, JSON.stringify({ when: new Date().toISOString(), rounds, warmup, trees: trees.map(({ role, label }) => ({ role, label })), results }, null, 1));
const lines = [`Server render time per page (ms, at the client, median and p90 of ${rounds} after ${warmup} warm-up; base and branch in turns). ${new Date().toISOString().slice(0, 16)}Z.`, ""];
lines.push(`| App | Page | ${trees.map((each) => `${each.role} (${each.label})`).join(" | ")} | Branch / base | Same HTML |`, `|---|---|${trees.map(() => "---|").join("")}---|---|`);
for (const row of results) {
	if (row.failed) {
		lines.push(`| ${row.app} | failed: ${row.failed.split("\n")[0].slice(0, 120)} |`);
		continue;
	}
	const ratio = row.by.length === 2 ? `${(row.by[1].median / row.by[0].median).toFixed(2)}x` : "";
	lines.push(`| ${row.app} | ${row.path} | ${row.by.map((each) => `${each.status} ${each.median.toFixed(2)} (p90 ${each.p90.toFixed(2)})`).join(" | ")} | ${ratio} | ${row.sameHtml === undefined ? "" : row.sameHtml ? "yes" : "no"} |`);
}
for (const row of results.filter((each) => each.firstDifference)) {
	lines.push("", `${row.app} ${row.path}: the HTML differs in ${row.places.count} place(s) (a tag a line; both in ${relative(root, row.places.files)}.*.html), first at byte ${row.firstDifference.at}:`, "", "```", `base:   ${row.firstDifference.base}`, `branch: ${row.firstDifference.branch}`, "```");
	if (row.places.count > 1) lines.push("", "```diff", ...row.places.first, "```");
}
console.log(lines.join("\n"));
writeFileSync(out.replace(/\.json$/, ".md"), lines.join("\n") + "\n");
