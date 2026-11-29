// Every page of an app as two of its servers answer it, compared byte for byte (D-158): an older
// tree's host (signals.rs, before D-158) and this one's (rocx-engine's server mode), the same app
// linked with each (compare-hosts.sh builds them). Each server runs in a fresh directory of its own
// (its SQLite database made anew there, as on a first start), on `--port` and the one after it,
// with the same flags. Pages are found by following the app's own links from `--seed`
// paths (GETs only, as a reader's browser would; `--post path=body` first, on both, for a page behind
// a form: the cookies each answer sets are kept per server). Prints each path with its status and
// whether the two documents are the same; with `--out dir`, both documents of each path that
// differs, and a summary as JSON. Exits 1 if any differs.
//
//   node test/conformance/compare-server.mjs --a master-server --b engine-server \
//     [--seed /] [--seed /me] [--seeds paths.txt] [--post /join=name=Ada] [--max 200] [--out dir] \
//     [--port 8720] [-- server flags…]
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const args = process.argv.slice(2);
const dash = args.indexOf("--");
const own = dash === -1 ? args : args.slice(0, dash);
const flags = dash === -1 ? [] : args.slice(dash + 1);
const all = (name) => own.flatMap((arg, at) => (arg === `--${name}` ? [own[at + 1]] : []));
const one = (name, otherwise) => all(name)[0] ?? otherwise;

const servers = { a: one("a"), b: one("b") };
if (!servers.a || !servers.b) {
	console.error("usage: compare.mjs --a <server> --b <server> [--seed path]… [--post path=body]… [--max n] [--out dir] [--port 8720] [-- flags]");
	process.exit(2);
}
// `--seeds file`: a path a line, besides the `--seed`s.
const seeds = [...all("seed"), ...all("seeds").flatMap((file) => readFileSync(file, "utf8").split("\n").filter(Boolean))];
if (seeds.length === 0) seeds.push("/");
const posts = all("post").map((each) => [each.slice(0, each.indexOf("=")), each.slice(each.indexOf("=") + 1)]);
const max = Number(one("max", "300"));
const out = one("out");
const port = Number(one("port", "8720"));

/** Starts `executable` on `at` in a directory of its own: its URL, and how to stop it. */
async function start(executable, at) {
	const cwd = mkdtempSync(join(tmpdir(), "rocx-compare-"));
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
		said: () => said,
		stop: async () => {
			await new Promise((resolve) => (child.exitCode !== null ? resolve() : (child.once("exit", resolve), child.kill("SIGTERM"))));
			rmSync(cwd, { recursive: true, force: true });
		},
	};
}

/** A cookie jar per server: what each answer set, sent with the next request. */
function jar() {
	const cookies = new Map();
	return {
		header: () => [...cookies].map(([name, value]) => `${name}=${value}`).join("; "),
		take(response) {
			for (const line of response.headers.getSetCookie?.() ?? []) {
				const [pair] = line.split(";");
				const at = pair.indexOf("=");
				cookies.set(pair.slice(0, at).trim(), pair.slice(at + 1).trim());
			}
		},
	};
}

async function get(server, cookies, path) {
	const response = await fetch(`${server.url}${path}`, { headers: { accept: "text/html", cookie: cookies.header() }, redirect: "manual" });
	cookies.take(response);
	return { status: response.status, location: response.headers.get("location") ?? "", body: await response.text() };
}

/** The app's own pages a document links to (`href="/…"`, not a file's). */
function links(html) {
	const found = new Set();
	for (const [, href] of html.matchAll(/\shref="(\/[^"#]*)/g)) {
		const path = href.replace(/&amp;/g, "&");
		if (path.startsWith("//") || /\.(css|js|wasm|png|jpe?g|svg|webp|ico|xml|txt|json|webmanifest|woff2?)(\?|$)/.test(path) || path.startsWith("/rocx/") || path.startsWith("/__")) continue;
		found.add(path);
	}
	return [...found];
}

const a = await start(servers.a, port);
const b = await start(servers.b, port + 1);
const jars = { a: jar(), b: jar() };
const results = [];
try {
	for (const [path, body] of posts) {
		for (const [name, server] of [["a", a], ["b", b]]) {
			const response = await fetch(`${server.url}${path}`, { method: "POST", headers: { "content-type": "application/x-www-form-urlencoded", origin: server.url, cookie: jars[name].header() }, body, redirect: "manual" });
			jars[name].take(response);
			await response.text();
		}
	}
	const queue = [...seeds];
	const seen = new Set(queue);
	while (queue.length && results.length < max) {
		const path = queue.shift();
		const [left, right] = [await get(a, jars.a, path), await get(b, jars.b, path)];
		// The origin differs by its port: a document naming its own server is the same with it masked.
		const same = left.status === right.status && left.location === right.location && left.body.replaceAll(a.url, "ORIGIN") === right.body.replaceAll(b.url, "ORIGIN");
		results.push({ path, status: left.status, other: right.status, same, bytes: left.body.length });
		console.log(`${same ? "same" : "DIFF"} ${left.status}${left.status === right.status ? "" : `/${right.status}`} ${path} (${left.body.length} bytes)`);
		if (!same && out) {
			const name = path.replace(/[^a-zA-Z0-9]+/g, "_") || "_";
			mkdirSync(out, { recursive: true });
			writeFileSync(join(out, `${name}.a.html`), `${left.status} ${left.location}\n${left.body}`);
			writeFileSync(join(out, `${name}.b.html`), `${right.status} ${right.location}\n${right.body}`);
		}
		for (const next of [...links(left.body), ...(left.location.startsWith("/") ? [left.location] : [])]) {
			if (!seen.has(next)) {
				seen.add(next);
				queue.push(next);
			}
		}
	}
} finally {
	await a.stop();
	await b.stop();
}
const differ = results.filter((result) => !result.same);
console.log(`${results.length} pages, ${results.length - differ.length} the same, ${differ.length} different`);
if (out) {
	mkdirSync(out, { recursive: true });
	writeFileSync(join(out, "summary.json"), JSON.stringify({ pages: results.length, same: results.length - differ.length, results }, null, 2));
}
process.exit(differ.length ? 1 : 0);
