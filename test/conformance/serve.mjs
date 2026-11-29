// The scripted servers the conformance pages run against, one per page and target, each started
// fresh (so what one target did, a rename say, is not what the next one starts from), on the
// conformance workstream's ports (8740-8749).
//
// `appServer`: web/test/app's endpoints as web/test/platform.test.mjs scripts them (the profile's,
// the reads', the echo's), after a short delay, and `/` a page that mounts the app with runtime.js
// (target a), or whatever page the target serves (`page`). `navServer`: web/test/nav's documents,
// rendered per request by its server half (runtime.js's `renderToString`, as
// web/test/navigation.test.mjs does), with start.js, the runtime and the browser's wasm at /rocx/.
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { extname, join, normalize, sep } from "node:path";

const TYPES = { ".css": "text/css", ".js": "text/javascript", ".mjs": "text/javascript", ".svg": "image/svg+xml", ".wasm": "application/wasm", ".html": "text/html; charset=utf-8", ".txt": "text/plain; charset=utf-8", ".json": "application/json" };

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/**
 * A server on `port`: `answer(request, { method, path, url, body })` first (`{ status, headers?, body }`
 * or null), then the files in `dir`. Every request is noted in `asked`.
 */
export async function listen(port, dir, answer) {
	const asked = [];
	const server = createServer(async (request, response) => {
		const url = request.url;
		const path = decodeURIComponent(new URL(url, "http://localhost").pathname);
		const chunks = [];
		for await (const chunk of request) chunks.push(chunk);
		const body = Buffer.concat(chunks).toString("utf8");
		asked.push(`${request.method} ${url}`);
		try {
			const answered = await answer(request, { method: request.method, path, url, body });
			if (answered) {
				response.writeHead(answered.status, { "content-type": TYPES[".txt"], ...answered.headers });
				if (answered.stream) return answered.stream(response, request);
				return response.end(answered.body);
			}
		} catch (error) {
			response.writeHead(500, { "content-type": TYPES[".txt"] });
			return response.end(String(error?.stack ?? error));
		}
		if (dir) {
			for (const candidate of [path, join(path, "index.html")]) {
				const full = normalize(join(dir, candidate));
				if (!full.startsWith(dir + sep) && full !== dir) continue;
				try {
					const bytes = await readFile(full);
					response.writeHead(200, { "content-type": TYPES[extname(full)] ?? "application/octet-stream", "cache-control": "no-store" });
					return response.end(bytes);
				} catch {}
			}
		}
		response.writeHead(404, { "content-type": TYPES[".txt"] });
		response.end(`nothing at ${path}`);
	});
	await new Promise((resolve, reject) => {
		server.once("error", reject);
		server.listen(port, "127.0.0.1", resolve);
	});
	return {
		url: `http://127.0.0.1:${port}`,
		asked,
		close: () => new Promise((resolve) => (server.close(resolve), server.closeAllConnections())),
	};
}

const json = (value, headers = {}) => ({ status: 200, headers: { "content-type": "application/json", ...headers }, body: JSON.stringify(value) });

/** web/test/app's endpoints, scripted: what each read answers, after `delay` ms. A fresh state each time. */
export function appAnswers({ delay = 30 } = {}) {
	const state = { name: "Ada", tallies: { count: 0, other: 0 }, slow: 0 };
	return async (_request, { method, path, url, body }) => {
		// The form's endpoint (web/test/app/Form.rocx), as platform.test.mjs answers it.
		if (path === "/join" && method === "POST") {
			const who = new URLSearchParams(body).get("name") ?? "";
			await sleep(delay);
			if (who === "Al") return { status: 409, body: "Al is taken" };
			return json(`Welcome, ${who}`);
		}
		const [, name, arg] = /^\/api\/(\w+)(?:\/(.*))?$/.exec(path) ?? [];
		if (!name) return null;
		await sleep(name === "rename" ? 20 : delay);
		const query = new URL(url, "http://x").searchParams;
		switch (name) {
			case "current_user":
				return json({ id: 7, name: state.name });
			case "posts_of":
				return json(Number(arg) === 7 ? [{ title: "Roc" }, { title: "rocx" }] : []);
			case "friends":
				return json(["Grace", "Katherine"]);
			case "likes":
				return json(42);
			case "notifications":
				return json(3);
			case "rename":
				if (method !== "POST") break;
				state.name = JSON.parse(body).trim() || state.name;
				return json(state.name);
			case "say":
				return json(`Said: ${arg}`);
			case "echo":
				return json(`Echo: ${arg}`);
			case "tally":
				return json(state.tallies[arg] ?? 0);
			case "reads":
				return json({ count: 3, weeks: query.get("weeks") ?? "none" });
			case "slow":
				return json({ page: Number(query.get("page") ?? 0), version: ++state.slow });
			case "flaky":
				return json({ n: 1 });
		}
		return { status: 404, body: `nothing at ${path}` };
	};
}

/** What the nav app's server answers (web/test/navigation.test.mjs's `navSite`, the parts its pages
 * read): `render(target, request)` gives a page's document. */
export function navAnswers(render) {
	const said = (word) => json(`Said: ${word}`);
	return async (request, { method, path, url }) => {
		if (path.endsWith("/rocx/live")) {
			// The channel page A listens to: a stream that says hello and nothing more.
			return {
				status: 200,
				headers: { "content-type": "text/event-stream", "cache-control": "no-store" },
				stream: (response) => response.write(`event: hello\ndata: s1\n\n`),
			};
		}
		if (path.endsWith("/rocx/live/send")) return { status: 204, body: "" };
		const word = /^\/api\/say\/(.+)$/.exec(path)?.[1];
		if (word === "who") return said(`who is ${/(?:^|; )who=([^;]*)/.exec(request.headers.cookie ?? "")?.[1] ?? "nobody"}`);
		if (word) return said(decodeURIComponent(word));
		if (path === "/api/poke") return json("poked");
		if (path === "/api/leave") return json("left", { "x-rocx-redirect": "/items/3", "set-cookie": "who=Ada; Path=/" });
		if (path === "/api/wait") {
			await sleep(150);
			return json("now");
		}
		if (path.startsWith("/rocx/") || path.endsWith(".css") || method !== "GET") return null;
		const query = new URL(url, "http://x").search;
		const page = render(`${path}${query}`, request);
		return { status: page.status, headers: { "content-type": "text/html; charset=utf-8" }, body: page.html };
	};
}
