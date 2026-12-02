// Serves spike/playground/www/ as a static site, as GitHub Pages would: no special headers.
//
//   node spike/playground/serve.mjs [port]
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { dirname, extname, join, normalize } from "node:path";

const root = join(dirname(new URL(import.meta.url).pathname), "www");
const port = Number(process.argv[2] ?? 18431);
const types = { ".html": "text/html", ".js": "text/javascript", ".json": "application/json", ".wasm": "application/wasm" };

createServer(async (request, response) => {
	const path = normalize(decodeURIComponent(new URL(request.url, "http://x").pathname)).replace(/^\/+/, "");
	try {
		const body = await readFile(join(root, path || "index.html"));
		response.writeHead(200, { "content-type": types[extname(path || ".html")] ?? "application/octet-stream" });
		response.end(body);
	} catch {
		response.writeHead(404).end("not found");
	}
}).listen(port, "127.0.0.1", () => console.log(`http://127.0.0.1:${port}/`));
