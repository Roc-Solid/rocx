// How long each page takes two of an app's servers to answer: two hosts, the same app linked with
// each (test/conformance/compare-hosts.sh: an older tree's, signals.rs before D-158, and this one's),
// each in a fresh directory of its own, on `--port` and the one after it. Each page is asked of each
// server `--warm` times first, then `--rounds` times, the two taking turns (a busy machine slows both
// alike), one request at a time on a kept-alive connection; the median of each, in milliseconds, of
// the time its answer's `server-timing` says Roc took (the call into Roc on its thread: the route,
// the page's render and the reads it makes in the process, the document written), which differs
// between the two only by the render; and the median of the whole request, as the client saw it.
// Prints a line per page and the medians' sums; with `--out file`, JSON.
//
//   node benchmarks/measure/time.mjs --a master-server --b engine-server --paths paths.txt \
//     [--rounds 21] [--warm 5] [--out times.json] [--port 8724] [-- server flags…]
import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const args = process.argv.slice(2);
const dash = args.indexOf("--");
const own = dash === -1 ? args : args.slice(0, dash);
const flags = dash === -1 ? [] : args.slice(dash + 1);
const one = (name, otherwise) => {
	const at = own.indexOf(`--${name}`);
	return at === -1 ? otherwise : own[at + 1];
};
const servers = { a: one("a"), b: one("b") };
const paths = readFileSync(one("paths"), "utf8").split("\n").filter(Boolean);
const rounds = Number(one("rounds", "21"));
const warm = Number(one("warm", "5"));
const port = Number(one("port", "8724"));

async function start(executable, at) {
	const cwd = mkdtempSync(join(tmpdir(), "rocx-time-"));
	const child = spawn(executable, ["--port", String(at), ...flags], { cwd, stdio: ["ignore", "ignore", "pipe"], env: { ...process.env, ROCX_ENV_FILE: "" } });
	let said = "";
	const url = await new Promise((resolve, reject) => {
		child.stderr.on("data", (chunk) => {
			said += chunk;
			const match = /rocx server: (http:\/\/\S+) /.exec(said);
			if (match) resolve(match[1]);
		});
		child.on("exit", (code) => reject(new Error(`${executable} exited (${code}):\n${said}`)));
	});
	return {
		url,
		stop: async () => {
			await new Promise((resolve) => (child.exitCode !== null ? resolve() : (child.once("exit", resolve), child.kill("SIGTERM"))));
			rmSync(cwd, { recursive: true, force: true });
		},
	};
}

async function timed(server, path) {
	const started = performance.now();
	const response = await fetch(`${server.url}${path}`, { headers: { accept: "text/html" }, redirect: "manual" });
	await response.arrayBuffer();
	const wall = performance.now() - started;
	const roc = Number(/dur=([0-9.]+)/.exec(response.headers.get("server-timing") ?? "")?.[1] ?? NaN);
	return { wall, roc };
}

const median = (values) => [...values].sort((x, y) => x - y)[Math.floor(values.length / 2)];

const a = await start(servers.a, port);
const b = await start(servers.b, port + 1);
const rows = [];
try {
	for (const path of paths) {
		for (let i = 0; i < warm; i++) {
			await timed(a, path);
			await timed(b, path);
		}
		const times = { a: [], b: [] };
		for (let i = 0; i < rounds; i++) {
			// Taking turns, which goes first alternating.
			const order = i % 2 ? ["b", "a"] : ["a", "b"];
			for (const name of order) times[name].push(await timed(name === "a" ? a : b, path));
		}
		const row = {
			path,
			a: median(times.a.map((time) => time.roc)),
			b: median(times.b.map((time) => time.roc)),
			a_wall: median(times.a.map((time) => time.wall)),
			b_wall: median(times.b.map((time) => time.wall)),
		};
		rows.push(row);
		console.log(`${path}\troc ${row.a.toFixed(2)} / ${row.b.toFixed(2)} ms (${(row.b / row.a).toFixed(2)}x)\twall ${row.a_wall.toFixed(2)} / ${row.b_wall.toFixed(2)} ms`);
	}
} finally {
	await a.stop();
	await b.stop();
}
const sum = (name) => rows.reduce((total, row) => total + row[name], 0);
console.log(`sum of medians (Roc's time): a ${sum("a").toFixed(1)} ms, b ${sum("b").toFixed(1)} ms, b/a ${(sum("b") / sum("a")).toFixed(2)}x over ${rows.length} pages`);
console.log(`sum of medians (whole request): a ${sum("a_wall").toFixed(1)} ms, b ${sum("b_wall").toFixed(1)} ms, b/a ${(sum("b_wall") / sum("a_wall")).toFixed(2)}x`);
if (one("out")) writeFileSync(one("out"), JSON.stringify({ rounds, warm, rows, a: sum("a"), b: sum("b"), a_wall: sum("a_wall"), b_wall: sum("b_wall") }, null, 2));
