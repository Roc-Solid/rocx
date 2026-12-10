// extension.js against a stand-in for VS Code's API (the parts it uses), with a fake rocx that
// prints what rocx dev printed, build after build, each when the test says so (a file appears).
import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { devFailed } from "./fixtures.mjs";

const require = createRequire(import.meta.url);
const Module = require("node:module");

// ---- The stand-in ----

class EventEmitter {
	constructor() {
		this.listeners = [];
		this.event = (listener) => {
			this.listeners.push(listener);
			return { dispose() {} };
		};
	}
	fire(value) {
		for (const listener of this.listeners) listener(value);
	}
}

class Collection {
	constructor(name) {
		this.name = name;
		this.files = new Map();
	}
	clear() {
		this.files.clear();
	}
	set(uri, diagnostics) {
		this.files.set(uri.fsPath, diagnostics);
	}
	get(uri) {
		return this.files.get(uri.fsPath);
	}
	dispose() {
		this.files.clear();
	}
}

const settings = { path: "", checkOnSave: true };
// The extension's other hooks: on open, save and close; files made, deleted and renamed (in the
// editor's explorer); formatting, hover; and the status bar's messages.
const hooks = { open: null, save: null, close: null, create: null, delete: null, rename: null, format: null, hover: null };
const statuses = [];
const collections = [];
let provider = null;
let workspace = null;

const vscode = {
	EventEmitter,
	Range: class {
		constructor(startLine, startColumn, endLine, endColumn) {
			Object.assign(this, { startLine, startColumn, endLine, endColumn });
		}
	},
	Diagnostic: class {
		constructor(range, message, severity) {
			Object.assign(this, { range, message, severity });
		}
	},
	DiagnosticSeverity: { Error: 0, Warning: 1 },
	TextEdit: { replace: (range, newText) => ({ range, newText }) },
	window: {
		setStatusBarMessage: (text) => {
			statuses.push(text);
			return { dispose() {} };
		},
	},
	Uri: { file: (fsPath) => ({ fsPath }), parse: (uri) => ({ fsPath: fileURLToPath(uri) }) },
	RelativePattern: class {
		constructor(base, pattern) {
			Object.assign(this, { base, pattern });
		}
	},
	Task: class {
		constructor(definition, scope, name, source, execution) {
			Object.assign(this, { definition, scope, name, source, execution });
		}
	},
	CustomExecution: class {
		constructor(callback) {
			this.callback = callback;
		}
	},
	TaskRevealKind: { Always: 1 },
	TaskPanelKind: { Dedicated: 2 },
	languages: {
		createDiagnosticCollection: (name) => {
			const collection = new Collection(name);
			collections.push(collection);
			return collection;
		},
		registerDocumentFormattingEditProvider: (language, given) => {
			assert.equal(language, "rocx");
			hooks.format = given;
			return { dispose() {} };
		},
		registerHoverProvider: (language, given) => {
			assert.equal(language, "rocx");
			hooks.hover = given;
			return { dispose() {} };
		},
		registerDefinitionProvider: () => ({ dispose() {} }),
		registerReferenceProvider: () => ({ dispose() {} }),
		registerDocumentHighlightProvider: () => ({ dispose() {} }),
		registerCompletionItemProvider: () => ({ dispose() {} }),
		registerRenameProvider: () => ({ dispose() {} }),
		registerInlayHintsProvider: () => ({ dispose() {} }),
		registerDocumentSemanticTokensProvider: () => ({ dispose() {} }),
	},
	workspace: {
		get workspaceFolders() {
			return [workspace];
		},
		isTrusted: true,
		getWorkspaceFolder: () => workspace,
		onDidSaveTextDocument: (listener) => {
			hooks.save = listener;
			return { dispose() {} };
		},
		onDidOpenTextDocument: (listener) => {
			hooks.open = listener;
			return { dispose() {} };
		},
		onDidChangeTextDocument: () => ({ dispose() {} }),
		onDidCloseTextDocument: (listener) => {
			hooks.close = listener;
			return { dispose() {} };
		},
		onDidCreateFiles: (listener) => {
			hooks.create = listener;
			return { dispose() {} };
		},
		onDidDeleteFiles: (listener) => {
			hooks.delete = listener;
			return { dispose() {} };
		},
		onDidRenameFiles: (listener) => {
			hooks.rename = listener;
			return { dispose() {} };
		},
		textDocuments: [],
		getConfiguration: () => ({ get: (key) => settings[key] }),
		// The route files under the folder, what the extension's pattern and exclusions find.
		findFiles: async (pattern, exclude) => {
			assert.match(pattern.pattern, /routes/);
			assert.match(exclude, /node_modules/);
			const found = [];
			const walk = (dir) => {
				for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
					const full = path.join(dir, entry.name);
					if (entry.isDirectory()) {
						if (!["node_modules", "Generated", "build", "dist", "target", ".git"].includes(entry.name)) walk(full);
					} else if (["+page.rocx", "+layout.rocx", "+server.roc"].includes(entry.name) && full.includes(`${path.sep}routes${path.sep}`)) {
						found.push({ fsPath: full });
					}
				}
			};
			walk(pattern.base.uri.fsPath);
			return found;
		},
	},
	tasks: {
		registerTaskProvider: (type, given) => {
			assert.equal(type, "rocx");
			provider = given;
			return { dispose() {} };
		},
	},
};

const resolve = Module._resolveFilename;
Module._resolveFilename = function (request, ...rest) {
	return request === "vscode" ? "vscode" : resolve.call(this, request, ...rest);
};
require.cache.vscode = { id: "vscode", filename: "vscode", loaded: true, exports: vscode };
const extension = require("../extension.js");
const disposables = [];
extension.activate({ subscriptions: disposables });

// ---- Helpers ----

const folderAt = (dir) => ({ uri: { fsPath: dir }, name: path.basename(dir), index: 0 });

const touch = (file, text = "") => {
	fs.mkdirSync(path.dirname(file), { recursive: true });
	fs.writeFileSync(file, text);
};

const until = async (what, done, ms = 20000) => {
	const started = Date.now();
	while (!done()) {
		if (Date.now() - started > ms) assert.fail(`timed out waiting for ${what}`);
		await new Promise((resolve) => setTimeout(resolve, 20));
	}
};

// Every terminal opened, closed after each test whatever happened, so no fake rocx outlives it.
const opened = [];
test.afterEach(() => {
	for (const run of opened.splice(0)) run.terminal.close();
});

// A task's terminal, opened, with what it wrote and whether it closed.
const start = async (task) => {
	const terminal = await task.execution.callback(task.definition);
	const run = { terminal, output: "", closed: null };
	terminal.onDidWrite((text) => (run.output += text));
	terminal.onDidClose((code) => {
		assert.equal(run.closed, null, "closed once");
		run.closed = code;
	});
	terminal.open();
	opened.push(run);
	return run;
};

// ---- Tests ----

test("a rocx dev task for each app in the folder: each directory with routes/ in it", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	touch(path.join(dir, "routes", "+server.roc"));
	touch(path.join(dir, "examples", "hello", "routes", "+page.rocx"));
	touch(path.join(dir, "examples", "hello", "routes", "about", "+page.rocx"));
	touch(path.join(dir, "site", "routes", "+layout.rocx"));
	touch(path.join(dir, "node_modules", "pkg", "routes", "+page.rocx"));
	touch(path.join(dir, "examples", "notes", "Generated", "routes", "+page.rocx"));
	workspace = folderAt(dir);
	const tasks = await provider.provideTasks();
	assert.deepEqual(
		tasks.map((task) => [task.name, task.definition.dir, task.isBackground]),
		[
			["dev .", ".", true],
			["check .", ".", false],
			["dev examples/hello", "examples/hello", true],
			["check examples/hello", "examples/hello", false],
			["dev site", "site", true],
			["check site", "site", false],
		],
	);
	// A task from tasks.json, a command of one's own.
	const own = provider.resolveTask(new vscode.Task({ type: "rocx", command: "just check" }, workspace, "check", "rocx"));
	assert.equal(own.name, "check");
	assert.equal(own.isBackground, false);
	assert.equal(provider.resolveTask(new vscode.Task({ type: "rocx" }, workspace, "nothing", "rocx")), undefined);
	fs.rmSync(dir, { recursive: true });
});

test("rocx dev's problems at their .rocx lines, the last build's kept while the next one builds", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	const fake = path.join(dir, "fake-rocx.mjs");
	const go = (name) => touch(path.join(dir, name));
	fs.writeFileSync(
		fake,
		`#!/usr/bin/env node
import fs from "node:fs";
const say = (text) => process.stderr.write(text.endsWith("\\n") ? text : text + "\\n");
const after = async (name) => { while (!fs.existsSync(${JSON.stringify(dir)} + "/" + name)) await new Promise((r) => setTimeout(r, 20)); };
say("args: " + process.argv.slice(2).join(" "));
say(${JSON.stringify(devFailed)});
await after("go1");
say("rocx dev: routes/+page.rocx changed");
say("rocx: 1 file written");
await after("go2");
say("✗ app/routes/+page.rocx:3:5: <br> has no children or closing tag: write <br />\\n    \\t\\t<br>\\n        ^");
say("rocx dev: rocx build failed; fix it and save again");
await after("go3");
say("rocx dev: routes/+page.rocx changed");
// Half a line, then the rest: output comes in pieces, one even inside a character (✗ is three
// bytes), and a line on stdout meanwhile.
const mark = Buffer.from("── ✗ type mismatch ──── app/routes/+page.rocx:9:1\\n\\nWhy.\\n");
process.stderr.write(mark.subarray(0, 4));
await new Promise((r) => setTimeout(r, 50));
process.stdout.write("listening on :8099\\n");
process.stderr.write(mark.subarray(4));
process.stderr.write("rocx dev: built ");
await new Promise((r) => setTimeout(r, 50));
say("app in 1.2 s");
setInterval(() => {}, 1000);
`,
	);
	fs.chmodSync(fake, 0o755);
	settings.path = fake;
	workspace = folderAt(dir);
	const page = path.join(dir, "app", "routes", "+page.rocx");
	const task = provider.resolveTask(new vscode.Task({ type: "rocx", dir: "app", args: ["--port", "8099"] }, workspace, "dev app", "rocx"));
	const run = await start(task);
	const problems = () => collections.find((collection) => collection.name === "rocx: dev app").files;

	await until("the first build's problems", () => problems().get(page)?.length === 2);
	assert.match(run.output, /args: dev app --port 8099/);
	assert.match(run.output, /\r\n/);
	const [warning, error] = problems().get(page);
	assert.deepEqual([warning.severity, { ...warning.range }], [1, { startLine: 6, startColumn: 1, endLine: 6, endColumn: 7 }]);
	assert.deepEqual([error.severity, { ...error.range }], [0, { startLine: 10, startColumn: 3, endLine: 10, endColumn: 5 }]);
	assert.match(error.message, /^type mismatch\n\nThe first argument/);
	assert.equal(error.source, "rocx");

	go("go1");
	await until("the next build to start", () => run.output.includes("rocx: 1 file written"));
	await new Promise((resolve) => setTimeout(resolve, 200));
	assert.equal(problems().get(page)?.length, 2, "the last build's problems stay while it builds");

	go("go2");
	await until("the markup problem", () => problems().get(page)?.length === 1);
	assert.deepEqual({ ...problems().get(page)[0].range }, { startLine: 2, startColumn: 4, endLine: 2, endColumn: 5 });
	assert.equal(problems().get(page)[0].message, "<br> has no children or closing tag: write <br />");

	go("go3");
	await until("the last build's problem", () => problems().get(page)?.[0]?.range.startLine === 8);
	assert.equal(problems().get(page).length, 1);
	assert.equal(problems().get(page)[0].message, "type mismatch\n\nWhy.");

	run.terminal.close();
	await until("the terminal to close", () => run.closed !== null);
	assert.match(run.output, /stopped \(SIGTERM\)/);
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

test("a command of one's own: problems as they come, kept after it ends", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	const report = path.join(dir, "report.txt");
	fs.writeFileSync(report, devFailed);
	workspace = folderAt(dir);
	const task = provider.resolveTask(new vscode.Task({ type: "rocx", command: `cat ${JSON.stringify(report)} >&2; exit 3` }, workspace, "check", "rocx"));
	const run = await start(task);
	await until("the command to end", () => run.closed !== null);
	assert.equal(run.closed, 3);
	const problems = collections.find((collection) => collection.name === "rocx: check").files;
	assert.equal(problems.get(path.join(dir, "app", "routes", "+page.rocx")).length, 2);
	fs.rmSync(dir, { recursive: true });
});

test("a check task: rocx check <dir> once, its problems kept after it ends", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	const fake = path.join(dir, "fake-rocx.mjs");
	fs.writeFileSync(fake, `#!/usr/bin/env node
process.stdout.write("args: " + process.argv.slice(2).join(" ") + "\\n");
process.stdout.write(${JSON.stringify(devFailed)});
process.exit(1);
`);
	fs.chmodSync(fake, 0o755);
	settings.path = fake;
	workspace = folderAt(dir);
	const task = provider.resolveTask(new vscode.Task({ type: "rocx", dir: "app", check: true }, workspace, "check app", "rocx"));
	assert.equal(task.isBackground, false);
	const run = await start(task);
	await until("the check to end", () => run.closed !== null);
	assert.equal(run.closed, 1);
	assert.match(run.output, /args: check app/);
	const problems = collections.find((collection) => collection.name === "rocx: check app").files;
	assert.equal(problems.get(path.join(dir, "app", "routes", "+page.rocx")).length, 2);
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

test("no rocx to run: said in the terminal, with what to do", async () => {
	settings.path = "/nonexistent/rocx";
	workspace = folderAt(os.tmpdir());
	const task = provider.resolveTask(new vscode.Task({ type: "rocx", dir: "app" }, workspace, "dev app", "rocx"));
	const run = await start(task);
	await until("the terminal to close", () => run.closed !== null);
	assert.match(run.output, /ENOENT[\s\S]*rocx\.path/);
	settings.path = "";
});

// A fake rocx that writes what it was asked into a file, and for `fmt` formats its file (tabs for
// four spaces) or, given `broken`, says where it doesn't parse. As `rocx lsp`, it writes each
// message's method and file (or files, for a change on disk) there too, says `lsp.problem` at each
// file opened when one is given, and ends when a file is closed (or after half a minute). Anything
// else prints `said`, as rocx check or rocx dev would, and fails.
const fakeRocx = (dir, { said = devFailed, problem = null } = {}) => {
	const fake = path.join(dir, "fake-rocx.mjs");
	fs.writeFileSync(
		fake,
		`#!/usr/bin/env node
import fs from "node:fs";
const args = process.argv.slice(2);
fs.appendFileSync(${JSON.stringify(path.join(dir, "asked.txt"))}, args.join(" ") + "\\n");
if (args[0] === "lsp") {
	setTimeout(() => process.exit(1), 30000);
	let buffer = Buffer.alloc(0);
	process.stdin.on("data", (data) => {
		buffer = Buffer.concat([buffer, data]);
		for (let end; (end = buffer.indexOf("\\r\\n\\r\\n")) >= 0; ) {
			const size = Number(/Content-Length: (\\d+)/.exec(buffer.subarray(0, end).toString())[1]);
			if (buffer.length < end + 4 + size) return;
			const message = JSON.parse(buffer.subarray(end + 4, end + 4 + size).toString());
			buffer = buffer.subarray(end + 4 + size);
			const files = message.params?.textDocument?.uri ?? (message.params?.changes ?? []).map((change) => change.type + ":" + change.uri).join(" ");
			fs.appendFileSync(${JSON.stringify(path.join(dir, "asked.txt"))}, message.method + " " + files + "\\n");
			const problem = ${JSON.stringify(problem)};
			if (message.method === "textDocument/didOpen" && problem) {
				const body = JSON.stringify({ jsonrpc: "2.0", method: "textDocument/publishDiagnostics", params: { uri: message.params.textDocument.uri, diagnostics: [{ range: { start: { line: 1, character: 4 }, end: { line: 1, character: 4 } }, severity: 1, source: "rocx", message: problem }] } });
				process.stdout.write("Content-Length: " + Buffer.byteLength(body) + "\\r\\n\\r\\n" + body);
			}
			if (message.method === "textDocument/didClose") process.exit(0);
		}
	});
} else if (args[0] === "fmt") {
	const text = fs.readFileSync(args[1], "utf8");
	if (text.includes("broken")) { process.stderr.write("✗ " + args[1] + ":1:1: expected_expr\\n"); process.exit(1); }
	fs.writeFileSync(args[1], text.replaceAll("    ", "\\t"));
} else {
	process.stdout.write(${JSON.stringify(said)});
	process.exit(1);
}
`,
	);
	fs.chmodSync(fake, 0o755);
	return fake;
};

const documentAt = (file, text = "", isDirty = false) => ({
	languageId: file.endsWith(".rocx") ? "rocx" : "other",
	isDirty,
	uri: { fsPath: file, scheme: "file", toString: () => "file://" + file },
	getText: () => text,
	lineCount: text.split("\n").length,
	lineAt: (line) => {
		const lines = text.split("\n");
		return { text: lines[line], range: { end: { line, character: lines[line].length } } };
	},
});

test("a save checks the app the file is in, with the check task's problems", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	settings.path = fakeRocx(dir);
	workspace = folderAt(dir);
	touch(path.join(dir, "app", "routes", "+page.rocx"));
	touch(path.join(dir, "app", "Ui", "Card.rocx"));
	touch(path.join(dir, "packages", "x", "Thing.roc"));
	const asked = () => (fs.existsSync(path.join(dir, "asked.txt")) ? fs.readFileSync(path.join(dir, "asked.txt"), "utf8") : "");

	hooks.save(documentAt(path.join(dir, "app", "Ui", "Card.rocx")));
	const problems = () => collections.findLast((collection) => collection.name === "rocx: check app")?.files;
	await until("the check's problems", () => problems()?.get(path.join(dir, "app", "routes", "+page.rocx"))?.length === 2);
	assert.equal(asked(), "check app\n");
	assert.ok(statuses.includes("$(sync~spin) rocx check app"));

	// A file in no app (and no app with a page open), one rocx wrote, and ones that aren't Roc, with
	// a name's dot or without one: nothing runs.
	hooks.save(documentAt(path.join(dir, "packages", "x", "Thing.roc")));
	hooks.save(documentAt(path.join(dir, "app", "Generated", "Route_RootPage.roc")));
	hooks.save(documentAt(path.join(dir, "app", "static", "app.css")));
	hooks.save(documentAt(path.join(dir, "app", ".env")));
	hooks.save(documentAt(path.join(dir, "app", "Justfile")));
	// Turned off.
	settings.checkOnSave = false;
	hooks.save(documentAt(path.join(dir, "app", "routes", "+page.rocx")));
	settings.checkOnSave = true;
	await new Promise((resolve) => setTimeout(resolve, 300));
	assert.equal(asked(), "check app\n");
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

test("a save of a .roc file is told to rocx lsp, as a .rocx file's is: a route's, or a package's, can change what an app's .rocx files lower with", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	settings.path = fakeRocx(dir);
	settings.checkOnSave = false;
	workspace = folderAt(dir);
	const page = path.join(dir, "app", "routes", "lists", "+page.rocx");
	const server = path.join(dir, "app", "routes", "api", "lists", "+server.roc");
	touch(page);
	touch(server);
	const asked = () => (fs.existsSync(path.join(dir, "asked.txt")) ? fs.readFileSync(path.join(dir, "asked.txt"), "utf8") : "");

	hooks.open(documentAt(page, "x"));
	// One rocx wrote, and one that isn't Roc: not told.
	hooks.save(documentAt(path.join(dir, "app", "Generated", "Route_ListsPage.roc")));
	hooks.save(documentAt(path.join(dir, "app", "static", "app.css")));
	const thing = path.join(dir, "packages", "x", "Thing.roc");
	hooks.save(documentAt(thing));
	hooks.save(documentAt(server));
	await until("the saves, told", () => asked().split("textDocument/didSave").length === 3);
	await new Promise((resolve) => setTimeout(resolve, 200));
	assert.deepEqual(
		asked()
			.trim()
			.split("\n")
			.filter((line) => !/^(initialize|initialized) /.test(line)),
		["lsp", `textDocument/didOpen file://${page}`, `textDocument/didSave file://${thing}`, `textDocument/didSave file://${server}`],
	);
	hooks.close(documentAt(page, "x"));
	settings.checkOnSave = true;
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

const uriAt = (fsPath) => ({ fsPath, scheme: "file", toString: () => "file://" + fsPath });

test("a file made, deleted or renamed in the explorer is told to rocx lsp, and checks the app, as a save does: a route file moved fixes a clash", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	settings.path = fakeRocx(dir);
	workspace = folderAt(dir);
	const page = path.join(dir, "app", "routes", "lists", "+page.rocx");
	const before = path.join(dir, "app", "routes", "lists", "+server.roc");
	const after = path.join(dir, "app", "routes", "api", "lists", "+server.roc");
	touch(page);
	touch(after);
	const asked = () => (fs.existsSync(path.join(dir, "asked.txt")) ? fs.readFileSync(path.join(dir, "asked.txt"), "utf8") : "");

	hooks.open(documentAt(page, "x"));
	// What rocx writes, and a file that isn't Roc: not told.
	hooks.create({ files: [uriAt(path.join(dir, "app", "Generated", "Route_ListsPage.roc")), uriAt(path.join(dir, "app", "static", "app.css"))] });
	// A package's file: told (what keeps an app from lowering may be in it), and no app to check.
	const thing = path.join(dir, "packages", "x", "Thing.roc");
	hooks.delete({ files: [uriAt(thing)] });
	hooks.rename({ files: [{ oldUri: uriAt(before), newUri: uriAt(after) }] });
	await until("the rename, told and checked", () => asked().split("workspace/didChangeWatchedFiles").length === 3 && asked().includes("check app"));
	await new Promise((resolve) => setTimeout(resolve, 200));
	assert.deepEqual(
		asked()
			.trim()
			.split("\n")
			.filter((line) => !/^(initialize|initialized) /.test(line))
			.sort(),
		["check app", "lsp", `textDocument/didOpen file://${page}`, `workspace/didChangeWatchedFiles 3:file://${thing}`, `workspace/didChangeWatchedFiles 3:file://${before} 1:file://${after}`].sort(),
	);
	hooks.close(documentAt(page, "x"));
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

test("a check on save leaves at a .rocx file open what rocx lsp shows there (the compiler's, and rocx's it has), and shows the rest", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	const said = [
		"── ✗ type mismatch ────────────── app/routes/+page.rocx:3:4",
		"",
		"The first argument being passed to this function has the wrong type.",
		"✗ app/routes/+page.rocx:2:5: <br> has no children or closing tag",
		"✗ app/routes/+page.rocx:3: Html.old is gone: write Html.new",
		"✗ app/routes/+layout.rocx: a layout is a component: define view!",
		"",
	].join("\n");
	settings.path = fakeRocx(dir, { said, problem: "<br> has no children or closing tag" });
	workspace = folderAt(dir);
	const page = path.join(dir, "app", "routes", "+page.rocx");
	touch(page);
	touch(path.join(dir, "app", "routes", "+layout.rocx"));
	const open = documentAt(page, "x");
	vscode.workspace.textDocuments.push(open);
	hooks.open(open);
	const lspSaid = () => collections.find((collection) => collection.name === "rocx lsp")?.files.get(page);
	await until("rocx lsp's problem", () => lspSaid()?.length === 1);

	hooks.save(open);
	const checked = () => collections.findLast((collection) => collection.name === "rocx: check app")?.files;
	await until("the check's problems", () => checked()?.get(path.join(dir, "app", "routes", "+layout.rocx"))?.length === 1);
	assert.deepEqual(
		checked()
			.get(page)
			?.map((d) => d.message),
		["Html.old is gone: write Html.new"],
		"a removed API's line is the check's to show; the type mismatch and the <br> are rocx lsp's",
	);
	vscode.workspace.textDocuments.splice(vscode.workspace.textDocuments.indexOf(open), 1);
	hooks.close(open);
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

test("a route folder with a dot in its name (routes/sitemap.xml/), renamed or deleted, is told to rocx lsp and checks the app", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	settings.path = fakeRocx(dir);
	workspace = folderAt(dir);
	const page = path.join(dir, "app", "routes", "+page.rocx");
	const before = path.join(dir, "app", "routes", "sitemap.xml");
	const after = path.join(dir, "app", "routes", "feed.xml");
	const gone = path.join(dir, "app", "routes", "openapi.json");
	touch(page);
	touch(path.join(after, "+server.roc"));
	const asked = () => (fs.existsSync(path.join(dir, "asked.txt")) ? fs.readFileSync(path.join(dir, "asked.txt"), "utf8") : "");

	hooks.open(documentAt(page, "x"));
	// The editor says so after it renamed or deleted them on disk.
	hooks.rename({ files: [{ oldUri: uriAt(before), newUri: uriAt(after) }] });
	hooks.delete({ files: [uriAt(gone)] });
	// A file made that isn't Roc, and a folder's name in one that is: not told.
	touch(path.join(dir, "app", "static", "logo.svg"));
	hooks.create({ files: [uriAt(path.join(dir, "app", "static", "logo.svg"))] });
	await until("the folders, told and checked", () => asked().split("workspace/didChangeWatchedFiles").length === 3 && asked().includes("check app"));
	await new Promise((resolve) => setTimeout(resolve, 200));
	assert.deepEqual(
		asked()
			.trim()
			.split("\n")
			.filter((line) => !/^(initialize|initialized|check) /.test(line))
			.sort(),
		["lsp", `textDocument/didOpen file://${page}`, `workspace/didChangeWatchedFiles 3:file://${before} 1:file://${after}`, `workspace/didChangeWatchedFiles 3:file://${gone}`].sort(),
	);
	hooks.close(documentAt(page, "x"));
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

test("a change in a package (a tree an app mounts, a component) checks the apps with a page open, not the tree as an app", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	settings.path = fakeRocx(dir);
	workspace = folderAt(dir);
	const page = path.join(dir, "app", "routes", "+page.rocx");
	const tree = path.join(dir, "packages", "admin", "Jobs", "routes", "+page.rocx");
	const component = path.join(dir, "packages", "admin", "components", "Badge.rocx");
	touch(page);
	touch(tree);
	touch(component);
	touch(path.join(dir, "packages", "admin", "main.roc"), "## The admin package.\npackage [Jobs] {}\n");
	const asked = () => (fs.existsSync(path.join(dir, "asked.txt")) ? fs.readFileSync(path.join(dir, "asked.txt"), "utf8") : "");
	const open = documentAt(page, "x");
	vscode.workspace.textDocuments.push(open);

	hooks.save(documentAt(tree));
	await until("a check", () => asked().includes("check "));
	hooks.save(documentAt(component));
	await until("a second check", () => asked().split("check ").length === 3);
	await new Promise((resolve) => setTimeout(resolve, 200));
	assert.deepEqual(
		asked()
			.trim()
			.split("\n")
			.filter((line) => line.startsWith("check ")),
		["check app", "check app"],
	);
	vscode.workspace.textDocuments.splice(vscode.workspace.textDocuments.indexOf(open), 1);
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

test("a check on save keeps its problems at an open .rocx file of no app (a package's component, a tree an app mounts), which rocx lsp doesn't lower as an app's", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	const said = [
		"── ✗ type mismatch ────────────── packages/charts/components/Chart.rocx:3:4",
		"",
		"The first argument being passed to this function has the wrong type.",
		"✗ packages/charts/components/Chart.rocx:2:5: <br> has no children or closing tag",
		"── ✗ type mismatch ────────────── packages/admin/Jobs/routes/+page.rocx:4:2",
		"",
		"The first argument being passed to this function has the wrong type.",
		"",
	].join("\n");
	settings.path = fakeRocx(dir, { said });
	workspace = folderAt(dir);
	const page = path.join(dir, "app", "routes", "+page.rocx");
	const chart = path.join(dir, "packages", "charts", "components", "Chart.rocx");
	const tree = path.join(dir, "packages", "admin", "Jobs", "routes", "+page.rocx");
	touch(page);
	touch(chart);
	touch(tree);
	touch(path.join(dir, "packages", "admin", "main.roc"), "package [Jobs] {}\n");
	const opened = [documentAt(page, "x"), documentAt(chart, "x"), documentAt(tree, "x")];
	for (const document of opened) {
		vscode.workspace.textDocuments.push(document);
		hooks.open(document);
	}

	hooks.save(opened[0]);
	const checked = () => collections.findLast((collection) => collection.name === "rocx: check app")?.files;
	await until("the check's problems", () => checked()?.get(chart)?.length > 0);
	await new Promise((resolve) => setTimeout(resolve, 200));
	assert.deepEqual(
		checked()
			.get(chart)
			.map((d) => d.message.split("\n")[0]),
		["type mismatch", "<br> has no children or closing tag"],
	);
	assert.deepEqual(
		checked()
			.get(tree)
			?.map((d) => d.message.split("\n")[0]),
		["type mismatch"],
		"a tree's page is lowered as part of the app that mounts it, not as one of its own",
	);
	for (const document of opened) vscode.workspace.textDocuments.splice(vscode.workspace.textDocuments.indexOf(document), 1);
	hooks.close(opened[0]);
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

test("a check on save leaves out its problems at a file with edits not saved, which it didn't read; the file's save checks again", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	const said = ["✗ app/routes/+page.rocx:2:5: <br> has no children or closing tag", "✗ app/routes/b/+page.rocx:2:5: <p> is closed by </main>", ""].join("\n");
	settings.path = fakeRocx(dir, { said });
	workspace = folderAt(dir);
	const a = path.join(dir, "app", "routes", "+page.rocx");
	const b = path.join(dir, "app", "routes", "b", "+page.rocx");
	touch(a);
	touch(b);
	// A's mistake typed away, not saved: rocx lsp has nothing there.
	const edited = documentAt(a, "fixed", true);
	vscode.workspace.textDocuments.push(edited);
	hooks.open(edited);

	hooks.save(documentAt(b, "x"));
	const checked = () => collections.findLast((collection) => collection.name === "rocx: check app")?.files;
	await until("the check's problems", () => checked()?.get(b)?.length === 1);
	assert.equal(checked().get(a), undefined, "A's buffer isn't what the check read");

	// Saved: checked again, and what the check says of A is of A.
	const saved = documentAt(a, "fixed", false);
	vscode.workspace.textDocuments.splice(vscode.workspace.textDocuments.indexOf(edited), 1, saved);
	hooks.save(saved);
	await until("the check's problem at A", () => checked()?.get(a)?.length === 1);
	vscode.workspace.textDocuments.splice(vscode.workspace.textDocuments.indexOf(saved), 1);
	hooks.close(saved);
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});

test("formatting: rocx fmt on a copy of the buffer; one that doesn't parse stays, with why", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-vscode-"));
	settings.path = fakeRocx(dir);
	workspace = folderAt(dir);
	const file = path.join(dir, "app", "Ui", "Card.rocx");
	const [edit] = await hooks.format.provideDocumentFormattingEdits(documentAt(file, "x =\n    1\n"));
	assert.equal(edit.newText, "x =\n\t1\n");
	assert.deepEqual({ ...edit.range }, { startLine: 0, startColumn: 0, endLine: 2, endColumn: 0 });
	assert.deepEqual(await hooks.format.provideDocumentFormattingEdits(documentAt(file, "x =\n\t1\n")), [], "already formatted");
	assert.deepEqual(await hooks.format.provideDocumentFormattingEdits(documentAt(file, "broken (")), []);
	assert.equal(statuses.at(-1), "$(warning) ✗ Card.rocx:1:1: expected_expr");
	assert.equal(fs.existsSync(file), false, "the file itself isn't touched");
	settings.path = "";
	fs.rmSync(dir, { recursive: true });
});
