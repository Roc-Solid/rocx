// A client of `rocx lsp`, the language server for .rocx files (rocx-cli/Lsp.roc): JSON-RPC over
// its stdin and stdout, each message after a Content-Length header. Plain Node, no VS Code: the
// extension turns what it answers into VS Code's types (extension.js), and test/lsp.test.mjs drives
// it against a stand-in server.
const childProcess = require("child_process");

class Client {
	// `onNotice(method, params)` is given what the server says unasked (its problems).
	constructor(rocx, cwd, onNotice) {
		this.child = childProcess.spawn(rocx, ["lsp"], { cwd, stdio: ["pipe", "pipe", "pipe"] });
		this.buffer = Buffer.alloc(0);
		this.next = 0;
		this.waiting = new Map();
		this.onNotice = onNotice;
		this.dead = false;
		// What it said on stderr: why it ended, if it did.
		this.said = "";
		this.child.on("error", (error) => this.die(error.message));
		this.child.on("exit", (code) => this.die(`rocx lsp ended (exit ${code})`));
		this.child.stdin.on("error", () => {});
		this.child.stderr.setEncoding("utf8");
		this.child.stderr.on("data", (text) => (this.said = (this.said + text).slice(-2000)));
		this.child.stdout.on("data", (data) => this.read(data));
		this.ready = this.request("initialize", { processId: process.pid, rootUri: null, capabilities: {} }).then((result) => {
			this.notify("initialized", {});
			return result;
		});
	}

	die(why) {
		if (this.dead) return;
		this.dead = true;
		this.why = this.said.trim() || why;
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
			if (message.method) {
				this.onNotice(message.method, message.params);
			} else if (this.waiting.has(message.id)) {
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

	// The result, or null when the server failed, ended, or took longer than `timeout` ms.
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

	stop() {
		if (this.dead) return;
		this.request("shutdown", null, 1000).then(() => {
			this.notify("exit", null);
			setTimeout(() => this.child.kill(), 500);
		});
	}
}

module.exports = { Client };
