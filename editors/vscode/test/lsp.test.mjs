// lsp.js against a stand-in for rocx lsp: a Node script that reads framed messages and answers.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const require = createRequire(import.meta.url);
const { Client } = require("../lsp.js");

test("requests answered by id, what the server says unasked given to its listener, and its end", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-lsp-"));
	const fake = path.join(dir, "fake-rocx.mjs");
	fs.writeFileSync(
		fake,
		`#!/usr/bin/env node
let buffer = Buffer.alloc(0);
const say = (message) => { const body = JSON.stringify({ jsonrpc: "2.0", ...message }); process.stdout.write("Content-Length: " + Buffer.byteLength(body) + "\\r\\n\\r\\n" + body); };
process.stdin.on("data", (data) => {
	buffer = Buffer.concat([buffer, data]);
	for (;;) {
		const end = buffer.indexOf("\\r\\n\\r\\n");
		if (end < 0) return;
		const size = Number(/Content-Length: (\\d+)/.exec(buffer.subarray(0, end).toString())[1]);
		if (buffer.length < end + 4 + size) return;
		const message = JSON.parse(buffer.subarray(end + 4, end + 4 + size).toString());
		buffer = buffer.subarray(end + 4 + size);
		if (message.method === "initialize") say({ id: message.id, result: { capabilities: { hoverProvider: true } } });
		if (message.method === "textDocument/didOpen") say({ method: "textDocument/publishDiagnostics", params: { uri: message.params.textDocument.uri, diagnostics: [{ message: "é" }] } });
		// Answered out of turn: the second hover first.
		if (message.method === "textDocument/hover" && message.params.position.line === 1) setTimeout(() => say({ id: message.id, result: { contents: "first" } }), 50);
		if (message.method === "textDocument/hover" && message.params.position.line === 2) say({ id: message.id, result: { contents: "second" } });
		if (message.method === "exit") process.exit(0);
		if (message.method === "crash") { process.stderr.write("rocx lsp: it broke\\n"); process.exit(3); }
	}
});
`,
	);
	fs.chmodSync(fake, 0o755);
	const notices = [];
	const client = new Client(fake, dir, (method, params) => notices.push([method, params]));
	assert.deepEqual(await client.ready, { capabilities: { hoverProvider: true } });
	client.notify("textDocument/didOpen", { textDocument: { uri: "file:///a.rocx", text: "" } });
	const hover = (line) => client.request("textDocument/hover", { position: { line, character: 0 } });
	assert.deepEqual(await Promise.all([hover(1), hover(2)]), [{ contents: "first" }, { contents: "second" }]);
	assert.deepEqual(notices, [["textDocument/publishDiagnostics", { uri: "file:///a.rocx", diagnostics: [{ message: "é" }] }]]);
	// Its end: what waits gets nothing, and why is kept.
	const waiting = hover(9);
	client.notify("crash", {});
	assert.equal(await waiting, null);
	assert.equal(client.dead, true);
	assert.equal(client.why, "rocx lsp: it broke");
	assert.equal(await hover(1), null);
	fs.rmSync(dir, { recursive: true });
});
