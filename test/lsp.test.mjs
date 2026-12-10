// `rocx lsp` on examples/hello, as an editor talks to it: the page opened, then edited without a
// save. The type under the pointer comes from the Roc compiler's language server, given the Roc
// rocx writes from the buffer; its problems, where a name is used, and completion come back at the
// .rocx's lines and columns; a markup mistake is rocx's own problem. It writes nothing:
// Generated/ is what `rocx generate` wrote first, as any build does.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { roc, root, rocxBinary, buildHost } from "./repo.mjs";

let compiler = null;
try {
	compiler = roc();
} catch {}
const skip = !compiler && "no roc (run `just setup`, or set ROC)";

/** rocx lsp, with `request` (answered by id) and the problems it published, by URI. */
function server(cwd) {
	const child = spawn(rocxBinary(), ["lsp"], { cwd, stdio: ["pipe", "pipe", "pipe"] });
	let buffer = Buffer.alloc(0);
	let next = 0;
	const waiting = new Map();
	const problems = new Map();
	let stderr = "";
	child.stderr.on("data", (chunk) => (stderr += chunk));
	child.stdout.on("data", (data) => {
		buffer = Buffer.concat([buffer, data]);
		for (;;) {
			const end = buffer.indexOf("\r\n\r\n");
			if (end < 0) return;
			const size = Number(/Content-Length: (\d+)/i.exec(buffer.subarray(0, end).toString())[1]);
			if (buffer.length < end + 4 + size) return;
			const message = JSON.parse(buffer.subarray(end + 4, end + 4 + size).toString());
			buffer = buffer.subarray(end + 4 + size);
			if (message.method === "textDocument/publishDiagnostics") problems.set(message.params.uri, message.params.diagnostics);
			else if (waiting.has(message.id)) waiting.get(message.id)(message.result);
		}
	});
	const send = (message) => {
		const body = JSON.stringify({ jsonrpc: "2.0", ...message });
		child.stdin.write(`Content-Length: ${Buffer.byteLength(body)}\r\n\r\n${body}`);
	};
	const request = (method, params) =>
		new Promise((resolve) => {
			const id = ++next;
			waiting.set(id, resolve);
			send({ id, method, params });
		});
	const ended = new Promise((resolve) => child.on("exit", resolve));
	return { child, send, request, problems, ended, said: () => stderr };
}

/** Until `check` is true, or `seconds` have gone. */
async function until(check, seconds, what) {
	const deadline = Date.now() + seconds * 1000;
	while (!check()) {
		if (Date.now() > deadline) throw new Error(`waited ${seconds} s for ${what}`);
		await new Promise((done) => setTimeout(done, 50));
	}
}

test("rocx lsp: types, references, completion and problems of an unsaved .rocx buffer, at its own lines and columns", { skip, timeout: 10 * 60 * 1000 }, async () => {
	const app = join(root, "examples", "hello");
	// Roc's language server needs the server platform's host built (it stops without one) and the
	// app's Generated/ written.
	buildHost();
	const generated = spawnSync(rocxBinary(), ["generate", app], { encoding: "utf8" });
	assert.equal(generated.status, 0, generated.stderr);
	const file = join(app, "routes", "+page.rocx");
	const uri = pathToFileURL(file).href;
	let text = readFileSync(file, "utf8");
	const lines = () => text.split("\n");
	// The position of the `nth` `word` on a line, one character into it.
	const at = (line, word, nth = 0) => {
		let i = -1;
		for (let k = 0; k <= nth; k++) i = lines()[line].indexOf(word, i + 1);
		return { line, character: i + 1 };
	};
	const lsp = server(app);
	try {
		const init = await lsp.request("initialize", { processId: null, rootUri: null, capabilities: {} });
		assert.equal(init.capabilities.hoverProvider, true);
		lsp.send({ method: "initialized", params: {} });
		lsp.send({ method: "textDocument/didOpen", params: { textDocument: { uri, languageId: "rocx", version: 1, text } } });
		const counter = lines().findIndex((l) => l.includes("Clicked {count!()"));
		const hover = (position) => lsp.request("textDocument/hover", { textDocument: { uri }, position });

		assert.match((await hover(at(counter, "count!"))).contents.value, /\(\) => I64/);
		// A tag's name has no type.
		assert.equal(await hover(at(lines().findIndex((l) => l.includes("<main>")), "main")), null);

		const used = await lsp.request("textDocument/references", { textDocument: { uri }, position: at(counter, "count!"), context: { includeDeclaration: true } });
		const places = used.map((l) => [l.uri, l.range.start.line, lines()[l.range.start.line].slice(l.range.start.character, l.range.end.character)]);
		assert.ok(places.length >= 3, JSON.stringify(places));
		for (const [where, , named] of places) {
			assert.equal(where, uri);
			assert.equal(named, "count!");
		}

		// Rename: every use of the name, each where the .rocx has it; a tag's name can't be.
		const declared = lines().findIndex((l) => l.includes("= create_signal!("));
		const prepared = await lsp.request("textDocument/prepareRename", { textDocument: { uri }, position: at(declared, "count!") });
		assert.equal(prepared.placeholder, "count!");
		const renamed = await lsp.request("textDocument/rename", { textDocument: { uri }, position: at(declared, "count!"), newName: "clicks!" });
		const edits = renamed.changes[uri];
		assert.ok(edits.length >= 3, JSON.stringify(renamed));
		for (const edit of edits) {
			assert.equal(lines()[edit.range.start.line].slice(edit.range.start.character, edit.range.end.character), "count!");
			assert.equal(edit.newText, "clicks!");
		}
		assert.deepEqual(Object.keys(renamed.changes), [uri], "nothing in a file rocx writes");

		// Inlay hints: a definition's type, after its name.
		const hints = await lsp.request("textDocument/inlayHint", { textDocument: { uri }, range: { start: { line: 0, character: 0 }, end: { line: lines().length, character: 0 } } });
		const countHint = hints.find((h) => h.label === ": () => I64");
		assert.ok(countHint, JSON.stringify(hints));
		assert.equal(lines()[countHint.position.line].slice(0, countHint.position.character).endsWith("count!"), true);

		// Semantic tokens: each at text the .rocx has; `count!` in the hole among them.
		const legend = init.capabilities.semanticTokensProvider.legend;
		const data = (await lsp.request("textDocument/semanticTokens/full", { textDocument: { uri } })).data;
		const tokens = [];
		for (let i = 0, line = 0, start = 0; i < data.length; i += 5) {
			start = data[i] === 0 ? start + data[i + 1] : data[i + 1];
			line += data[i];
			tokens.push({ line, text: lines()[line].slice(start, start + data[i + 2]), type: legend.tokenTypes[data[i + 3]] });
		}
		assert.ok(tokens.some((t) => t.line === counter && t.text === "count!"), JSON.stringify(tokens.filter((t) => t.line === counter)));
		// On a line of markup, nothing of what rocx adds there (`Html.text`, `Html.hole`).
		assert.ok(!tokens.some((t) => t.line === counter && ["Html", "text", "hole", "hole_of"].includes(t.text)), JSON.stringify(tokens.filter((t) => t.line === counter)));

		// An edit not saved: a type mistake in a hole, at the string that is wrong.
		text = text.replace("count!().to_str()", 'count!() + "x"');
		lsp.send({ method: "textDocument/didChange", params: { textDocument: { uri, version: 2 }, contentChanges: [{ text }] } });
		await until(() => (lsp.problems.get(uri) ?? []).some((p) => p.source === "roc"), 60, "the Roc compiler's problem");
		const [mistake] = lsp.problems.get(uri);
		assert.equal(mistake.range.start.line, counter);
		assert.equal(lines()[counter].slice(mistake.range.start.character, mistake.range.end.character), '"x"');
		assert.doesNotMatch(mistake.message, /Html\./, "the Roc rocx wrote isn't quoted");

		// A markup mistake: rocx's own.
		text = text.replace("</button>", "</butto>");
		lsp.send({ method: "textDocument/didChange", params: { textDocument: { uri, version: 3 }, contentChanges: [{ text }] } });
		await until(() => (lsp.problems.get(uri) ?? []).some((p) => p.source === "rocx"), 30, "rocx's problem");
		const [refused] = lsp.problems.get(uri);
		assert.match(refused.message, /<\/butto>/);
		// At its line and column, as `rocx check` says it (D-255).
		const closed = lines().findIndex((l) => l.includes("</butto>"));
		assert.deepEqual(refused.range.start, { line: closed, character: lines()[closed].indexOf("</butto>") });
		assert.equal(refused.severity, 1);

		// Completion after a dot: what an I64 has.
		text = readFileSync(file, "utf8").replace("count!().to_str()", "count!().");
		lsp.send({ method: "textDocument/didChange", params: { textDocument: { uri, version: 4 }, contentChanges: [{ text }] } });
		const dot = lines()[counter].indexOf("count!().") + "count!().".length;
		const completion = await lsp.request("textDocument/completion", { textDocument: { uri }, position: { line: counter, character: dot } });
		assert.ok(completion.items.some((item) => item.label === "to_str"), JSON.stringify(completion.items.slice(0, 5)));

		await lsp.request("shutdown", null);
		lsp.send({ method: "exit" });
		assert.equal(await lsp.ended, 0, lsp.said());
	} finally {
		lsp.child.kill();
	}
});

test("rocx lsp: what keeps an app's files from lowering (a route file rocx refuses) is said at that file, not at the page open (D-255)", { skip, timeout: 5 * 60 * 1000 }, async () => {
	buildHost();
	const app = realpathSync(mkdtempSync(join(tmpdir(), "rocx-lsp-")));
	const platform = relative(app, join(root, "server", "platform", "main.roc"));
	const files = {
		"main.roc": `app [program] { pf: platform "${platform}" }\n\nimport Generated/App\n\nprogram = App.program({\n\tinit!: |_started| Ok({}),\n})\n`,
		"routes/+page.rocx": "import pf.Html\n\nview! = |_| <main><p>Hi</p></main>\n",
		"routes/(admin)/+middleware.rocx": "middleware = 1\n",
	};
	for (const [path, content] of Object.entries(files)) {
		mkdirSync(dirname(join(app, path)), { recursive: true });
		writeFileSync(join(app, path), content);
	}
	const page = pathToFileURL(join(app, "routes", "+page.rocx")).href;
	const refused = join(app, "routes", "(admin)", "+middleware.rocx");
	const lsp = server(app);
	try {
		await lsp.request("initialize", { processId: null, rootUri: null, capabilities: {} });
		lsp.send({ method: "initialized", params: {} });
		lsp.send({ method: "textDocument/didOpen", params: { textDocument: { uri: page, languageId: "rocx", version: 1, text: files["routes/+page.rocx"] } } });
		// By its path: rocx lsp writes `(` and `+` escaped, as a URI may.
		const at = (path) => [...lsp.problems].find(([uri]) => fileURLToPath(uri) === path)?.[1];
		await until(() => at(refused), 30, "the problem at the route file");
		assert.deepEqual(lsp.problems.get(page), [], "nothing at the page open");
		assert.deepEqual(at(refused), [
			{
				range: { start: { line: 0, character: 0 }, end: { line: 0, character: 0 } },
				severity: 1,
				source: "rocx",
				message: "a directory's middleware is plain Roc: call it +middleware.roc",
			},
		]);
		await lsp.request("shutdown", null);
		lsp.send({ method: "exit" });
		assert.equal(await lsp.ended, 0, lsp.said());
	} finally {
		lsp.child.kill();
		rmSync(app, { recursive: true, force: true });
	}
});
