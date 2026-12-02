// Types on hover: the Roc compiler's own language server (`roc experimental-lsp`, the compiler rocx
// runs) asked about the Roc that rocx writes from a .rocx file (lowered.js), at the same line and
// the column of the same word. What it says is as of the last build (a save, with rocx dev or check
// on save running), not the unsaved buffer. Plain Node, no VS Code, so it is tested alone
// (test/types.test.mjs, against the compiler when there is one).
const childProcess = require("child_process");
const fs = require("fs");
const { loweredFor, columnIn } = require("./lowered");

// The compiler rocx runs: the path at the end of `rocx --version`'s second line
// (`roc rocx-fork-965bbb31f7 (/…/bin/roc)`), or null.
function compilerOf(rocx, cwd) {
	try {
		const said = childProcess.execFileSync(rocx, ["--version"], { cwd, encoding: "utf8", timeout: 10000 });
		const found = /^roc .*\((\/.+)\)\s*$/m.exec(said);
		return found ? found[1] : null;
	} catch {
		return null;
	}
}

// A language server, over stdio: JSON-RPC with Content-Length headers.
class Server {
	constructor(roc) {
		this.child = childProcess.spawn(roc, ["experimental-lsp"], { stdio: ["pipe", "pipe", "ignore"] });
		this.buffer = Buffer.alloc(0);
		this.next = 0;
		this.waiting = new Map();
		// Each file's text as last sent, and its version.
		this.sent = new Map();
		this.dead = false;
		this.child.on("error", () => this.die());
		this.child.on("exit", () => this.die());
		this.child.stdin.on("error", () => this.die());
		this.child.stdout.on("data", (data) => this.read(data));
		this.ready = this.request("initialize", { processId: process.pid, rootUri: null, capabilities: {} }).then(() =>
			this.notify("initialized", {}),
		);
	}

	die() {
		this.dead = true;
		for (const settle of this.waiting.values()) settle(null);
		this.waiting.clear();
	}

	read(data) {
		this.buffer = Buffer.concat([this.buffer, data]);
		for (;;) {
			const end = this.buffer.indexOf("\r\n\r\n");
			if (end < 0) return;
			const length = /Content-Length: (\d+)/i.exec(this.buffer.subarray(0, end).toString("latin1"));
			if (!length) {
				this.buffer = this.buffer.subarray(end + 4);
				continue;
			}
			const size = Number(length[1]);
			if (this.buffer.length < end + 4 + size) return;
			const message = JSON.parse(this.buffer.subarray(end + 4, end + 4 + size).toString("utf8"));
			this.buffer = this.buffer.subarray(end + 4 + size);
			if (message.id != null && this.waiting.has(message.id)) {
				this.waiting.get(message.id)(message.error ? null : message.result);
				this.waiting.delete(message.id);
			}
		}
	}

	send(message) {
		if (this.dead) return;
		const body = JSON.stringify({ jsonrpc: "2.0", ...message });
		this.child.stdin.write(`Content-Length: ${Buffer.byteLength(body)}\r\n\r\n${body}`);
	}

	notify(method, params) {
		this.send({ method, params });
	}

	// The result, or null when the server failed or gave up; after `timeout` ms, null too.
	request(method, params, timeout = 30000) {
		if (this.dead) return Promise.resolve(null);
		const id = ++this.next;
		return new Promise((settle) => {
			const timer = setTimeout(() => {
				this.waiting.delete(id);
				settle(null);
			}, timeout);
			this.waiting.set(id, (result) => {
				clearTimeout(timer);
				settle(result);
			});
			this.send({ id, method, params });
		});
	}

	// The file as it is on disk now, sent when it changed since it was last.
	sync(file) {
		const text = fs.readFileSync(file, "utf8");
		const uri = "file://" + file;
		const last = this.sent.get(file);
		if (!last) {
			this.notify("textDocument/didOpen", { textDocument: { uri, languageId: "roc", version: 1, text } });
			this.sent.set(file, { text, version: 1 });
		} else if (last.text !== text) {
			const version = last.version + 1;
			this.notify("textDocument/didChange", { textDocument: { uri, version }, contentChanges: [{ text }] });
			this.sent.set(file, { text, version });
		}
		return { uri, text };
	}

	stop() {
		if (!this.dead) this.child.kill();
		this.die();
	}
}

// What the server says about a .rocx file at a line and column (0-based), as Markdown, or null.
async function hover(server, rocx, rocxLine, line, column) {
	const lowered = loweredFor(rocx);
	if (!lowered) return null;
	await server.ready;
	const { uri, text } = server.sync(lowered);
	const loweredLine = text.split("\n")[line];
	if (loweredLine === undefined) return null;
	const at = columnIn(rocxLine, loweredLine, column);
	if (at === null) return null;
	const result = await server.request("textDocument/hover", { textDocument: { uri }, position: { line, character: at } });
	const contents = result?.contents;
	if (!contents) return null;
	const said = typeof contents === "string" ? contents : (contents.value ?? "");
	return said.trim() === "" ? null : said;
}

module.exports = { compilerOf, Server, hover };
