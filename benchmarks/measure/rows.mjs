// js-framework-benchmark's operations, timed on this machine without its runner: for each
// operation, the median of `n` clicks (from the click to the page changed and laid out, after five
// warm cycles), each site in turn, `rounds` times over; then the memory each page holds after the
// memory benchmarks' steps (performance.measureUserAgentSpecificMemory, after a GC, as the runner
// measures it), and the wasm's own memory. For the clear workstream (notes/clear.md): a quick look
// between full runs of `just js-bench`, and the only look when the machine is too busy for one.
//
//   node benchmarks/measure/rows.mjs today=<dir> engine=<dir> [--n 15] [--rounds 2]
//        [--ops create,replace,update,select,swap,remove,create10k,append,clear] [--throttle]
//        [--memory] [--no-time]
//
// Each <dir> is a keyed entry built by `rocx build benchmarks/jsframework/keyed --static
// <dir>/frameworks/keyed/roc-solid/ --base /frameworks/keyed/roc-solid/` (runtime.js's by master's
// rocx, the engine's by this tree's). The pages are served cross-origin isolated (COOP and COEP), as
// the benchmark's server serves them, so the memory measure works and the clock is precise.
// `--throttle` slows the CPU as the runner does for the operations it slows (update, select and
// swap 4x, remove 2x, clear 4x). Ports: one free one per site, on 127.0.0.1. The browser is
// CHROME, else the Chrome for Testing `just js-bench` uses (~/jsfb/browsers; the tests' headless
// shell has no measureUserAgentSpecificMemory), else the tests' Chromium.
import { existsSync, readdirSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { homedir } from "node:os";
import { extname, join, normalize, resolve, sep } from "node:path";
import { findChrome, launch } from "../../web/test/browser.mjs";

const argv = process.argv.slice(2);
const flag = (name) => argv.includes(`--${name}`);
const value = (name, fallback) => {
	const at = argv.indexOf(`--${name}`);
	return at >= 0 ? argv[at + 1] : fallback;
};
const sites = argv.filter((arg) => /^[\w-]+=/.test(arg)).map((arg) => ({ name: arg.split("=")[0], dir: resolve(arg.slice(arg.indexOf("=") + 1)) }));
if (!sites.length) {
	console.error("usage: rows.mjs <name>=<dir> … [--n 15] [--rounds 2] [--ops …] [--throttle] [--memory] [--no-time]");
	process.exit(2);
}
const n = Number(value("n", "15"));
const rounds = Number(value("rounds", "2"));

/** Each operation: what is clicked to set it up (before each measured click), what is measured, and
 * the CPU slowdown the runner measures it with. */
const OPS = {
	create: { label: "create 1,000", setup: ["#clear"], op: "#run" },
	replace: { label: "replace 1,000", setup: ["#run"], op: "#run" },
	update: { label: "update every 10th", setup: ["#run"], op: "#update", slow: 4 },
	select: { label: "select row", setup: ["#run"], op: "tbody tr:nth-child(2) a.lbl", slow: 4 },
	swap: { label: "swap rows", setup: ["#run"], op: "#swaprows", slow: 4 },
	remove: { label: "remove row", setup: ["#run"], op: "tbody tr:nth-child(4) a.remove", slow: 2 },
	create10k: { label: "create 10,000", setup: ["#clear"], op: "#runlots" },
	append: { label: "append 1,000", setup: ["#run"], op: "#add" },
	clear: { label: "clear 1,000", setup: ["#run"], op: "#clear", slow: 4 },
};
const ops = value("ops", Object.keys(OPS).join(",")).split(",");
const TYPES = { ".css": "text/css", ".js": "text/javascript", ".wasm": "application/wasm", ".html": "text/html; charset=utf-8" };

async function serve(dir) {
	const server = createServer(async (request, response) => {
		const path = decodeURIComponent(new URL(request.url, "http://localhost").pathname);
		const headers = { "cross-origin-opener-policy": "same-origin", "cross-origin-embedder-policy": "require-corp" };
		for (const candidate of [path, join(path, "index.html")]) {
			const full = normalize(join(dir, candidate));
			if (!full.startsWith(dir + sep)) continue;
			try {
				const body = await readFile(full);
				response.writeHead(200, { ...headers, "content-type": TYPES[extname(full)] ?? "application/octet-stream" });
				return response.end(body);
			} catch {}
		}
		response.writeHead(404, headers);
		response.end("not found");
	});
	await new Promise((done) => server.listen(0, "127.0.0.1", done));
	return { url: `http://127.0.0.1:${server.address().port}`, close: () => new Promise((done) => (server.close(done), server.closeAllConnections())) };
}

/** The benchmark's own Chrome for Testing, when it is installed (benchmarks/jsframework/README.md). */
function benchmarkChrome() {
	const dir = join(homedir(), "jsfb", "browsers", "chrome");
	if (!existsSync(dir)) return null;
	for (const version of readdirSync(dir).sort().reverse()) {
		const binary = join(dir, version, "chrome-mac-arm64", "Google Chrome for Testing.app", "Contents", "MacOS", "Google Chrome for Testing");
		if (existsSync(binary)) return binary;
	}
	return null;
}

const browser = await launch(process.env.CHROME ?? benchmarkChrome() ?? findChrome());
for (const site of sites) site.server = await serve(site.dir);

async function open(site) {
	const page = await browser.page();
	// Ready: the engine's page and runtime.js's both say `rocx:ready` once hydrated.
	await page.beforeEachDocument("document.addEventListener('rocx:ready', (event) => { window.hydrated = true; window.rocxRuntime = event.detail.runtime; });");
	await page.goto(`${site.server.url}/frameworks/keyed/roc-solid/`);
	await page.wait("window.hydrated === true", 15000);
	return page;
}

const click = (page, selector) =>
	page.eval(`(async () => { const t = performance.now(); document.querySelector(${JSON.stringify(selector)}).click(); await new Promise((r) => setTimeout(r, 0)); document.body.offsetHeight; return performance.now() - t; })()`);

async function time(site, { setup, op, slow }) {
	const page = await open(site);
	for (let i = 0; i < 5; i++) {
		await click(page, "#run");
		await click(page, "#clear");
	}
	const throttle = flag("throttle") && slow;
	const times = [];
	for (let i = 0; i < n; i++) {
		for (const step of setup) await click(page, step);
		// The page idle before the click measured, as the runner's checks between steps leave it (what
		// the engine leaves for an idle moment, and the GC, done by then).
		await page.eval("new Promise((done) => requestIdleCallback(() => setTimeout(done, 0), { timeout: 500 }))");
		if (throttle) await page.send("Emulation.setCPUThrottlingRate", { rate: slow });
		times.push(await click(page, op));
		if (throttle) await page.send("Emulation.setCPUThrottlingRate", { rate: 1 });
	}
	await page.close();
	times.sort((a, b) => a - b);
	return times[times.length >> 1];
}

if (!flag("no-time")) {
	const results = {};
	for (let round = 0; round < rounds; round++) {
		const order = round % 2 ? [...sites].reverse() : sites;
		for (const key of ops) for (const site of order) ((results[key] ??= {})[site.name] ??= []).push(await time(site, OPS[key]));
	}
	const first = sites[0].name;
	console.log(`median ms of ${n} clicks, ${rounds} round(s)${flag("throttle") ? ", the runner's CPU slowdowns" : ""}; ratios against ${first}`);
	console.log(["operation".padEnd(20), ...sites.map((site) => site.name.padStart(18))].join(""));
	for (const key of ops) {
		const pooled = Object.fromEntries(sites.map((site) => [site.name, results[key][site.name].reduce((a, b) => a + b, 0) / rounds]));
		const cells = sites.map((site) => `${pooled[site.name].toFixed(2)}${site.name === first ? "" : ` (${(pooled[site.name] / pooled[first]).toFixed(2)}x)`}`.padStart(18));
		console.log([OPS[key].label.padEnd(20), ...cells].join(""));
	}
}

if (flag("memory")) {
	// The runner's memory benchmarks: ready; 1,000 rows made; five cycles of making and clearing them.
	const steps = { ready: [], "1,000 rows": ["#run"], "5 create/clear cycles": Array.from({ length: 5 }, () => ["#run", "#clear"]).flat() };
	console.log("memory (MB): measureUserAgentSpecificMemory after a GC; the wasm's memory beside it");
	for (const [label, clicks] of Object.entries(steps)) {
		const cells = [];
		for (const site of sites) {
			const page = await open(site);
			for (const step of clicks) await click(page, step);
			await page.send("HeapProfiler.collectGarbage");
			await new Promise((done) => setTimeout(done, 40));
			const measured = JSON.parse(await page.eval(`(async () => JSON.stringify({ bytes: (await performance.measureUserAgentSpecificMemory()).bytes, wasm: window.rocxRuntime?.ex?.memory?.buffer.byteLength ?? 0 }))()`));
			cells.push(`${site.name} ${(measured.bytes / 1048576).toFixed(2)}${measured.wasm ? ` (wasm ${(measured.wasm / 1048576).toFixed(1)})` : ""}`);
			await page.close();
		}
		console.log(`${label.padEnd(24)}${cells.join("   ")}`);
	}
}

await browser.close();
for (const site of sites) await site.server.close();
