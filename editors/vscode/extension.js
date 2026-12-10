// Roc Solid's VS Code extension. Highlighting and the file icon are all package.json's (the grammar
// in syntaxes/, the icons in icons/); this is the rest:
//
// - the `rocx` task type: `rocx dev <app>` and `rocx check <app>` for each app in the workspace (a
//   directory with routes/ in it), or any command line (`just dev`), run in a terminal of its own
//   whose output is read (reports.js) into problems at their .rocx lines, again on each build;
// - `rocx check <app>` on each save of a .rocx or .roc file, each one or a folder made or moved in
//   the editor, and anything deleted there: on the app it is in, or for a package's file the apps
//   with a file open (`appsToCheck`); unless that app's `rocx dev` task is running (which builds on
//   save anyway): the same problems, without a terminal;
// - formatting a .rocx file, by `rocx fmt` on a copy of the buffer;
// - a client of `rocx lsp` (lsp.js) for each open .rocx file: problems as you type, the type under
//   the pointer, where a name is defined and used, and completion. rocx lsp gives the Roc rocx writes
//   from the buffer to the Roc compiler's language server, and points what it says at the .rocx. It
//   is told of the same saves and files made, deleted or moved, which can unblock an app's files.
const vscode = require("vscode");
const childProcess = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { Reports } = require("./reports");
const { Client } = require("./lsp");

const TYPE = "rocx";
const IGNORED = "**/{node_modules,Generated,build,dist,target,.git}/**";

// One collection of problems per task, kept after its run ends (a `just check` that finished still
// shows what it found) and emptied when it runs again.
const collections = new Map();
// The runs going on, stopped with the extension: their commands run in process groups of their own.
const running = new Set();
// The check on save going on for each app, by its collection's key: a save stops it and starts again.
const checks = new Map();
// A `rocx lsp` for each workspace folder, by its path, started when a .rocx file in it opens.
const clients = new Map();
// The language server's problems, by file.
let lspProblems = null;
// Whether the user has been told that their rocx has no `rocx lsp` (an older rocx), once.
let toldNoLsp = false;

let extensionContext = null;

function activate(context) {
	extensionContext = context;
	context.subscriptions.push(
		vscode.tasks.registerTaskProvider(TYPE, {
			provideTasks: () => provideTasks(),
			resolveTask: (task) => resolveTask(task),
		}),
		vscode.workspace.onDidSaveTextDocument((document) => {
			if (/\.rocx?$/.test(document.uri.fsPath)) checkOnSave(document.uri);
			saved(document);
		}),
		vscode.workspace.onDidCreateFiles((event) => filesChanged(event.files.map((uri) => ({ uri, type: CREATED })))),
		vscode.workspace.onDidDeleteFiles((event) => filesChanged(event.files.map((uri) => ({ uri, type: DELETED })))),
		vscode.workspace.onDidRenameFiles((event) =>
			filesChanged(
				event.files.flatMap(({ oldUri, newUri }) => [
					{ uri: oldUri, type: DELETED },
					{ uri: newUri, type: CREATED },
				]),
			),
		),
		vscode.workspace.onDidOpenTextDocument((document) => opened(document)),
		vscode.workspace.onDidChangeTextDocument((event) =>
			tell(event.document, "textDocument/didChange", {
				textDocument: { uri: event.document.uri.toString(), version: event.document.version },
				contentChanges: [{ text: event.document.getText() }],
			}),
		),
		vscode.workspace.onDidCloseTextDocument((document) => tell(document, "textDocument/didClose", { textDocument: { uri: document.uri.toString() } })),
		vscode.languages.registerDocumentFormattingEditProvider("rocx", { provideDocumentFormattingEdits: (document) => format(document) }),
		vscode.languages.registerHoverProvider("rocx", {
			provideHover: async (document, position) => {
				const result = await ask(document, "textDocument/hover", position);
				const contents = result?.contents;
				if (!contents) return null;
				const text = typeof contents === "string" ? contents : (contents.value ?? "");
				return text.trim() ? new vscode.Hover(new vscode.MarkdownString(text)) : null;
			},
		}),
		vscode.languages.registerDefinitionProvider("rocx", {
			provideDefinition: async (document, position) => {
				const result = await ask(document, "textDocument/definition", position);
				return result ? [result].flat().map(location) : null;
			},
		}),
		vscode.languages.registerReferenceProvider("rocx", {
			provideReferences: async (document, position, context) => {
				const result = await ask(document, "textDocument/references", position, { context: { includeDeclaration: context.includeDeclaration } });
				return result ? result.map(location) : null;
			},
		}),
		vscode.languages.registerDocumentHighlightProvider("rocx", {
			provideDocumentHighlights: async (document, position) => {
				const result = await ask(document, "textDocument/documentHighlight", position);
				return result ? result.map((h) => new vscode.DocumentHighlight(range(h.range), h.kind ? h.kind - 1 : undefined)) : null;
			},
		}),
		vscode.languages.registerRenameProvider("rocx", {
			prepareRename: async (document, position) => {
				const result = await ask(document, "textDocument/prepareRename", position);
				if (!result) throw new Error("rocx lsp can't rename this");
				return { range: range(result.range ?? result), placeholder: result.placeholder ?? document.getText(range(result.range ?? result)) };
			},
			provideRenameEdits: async (document, position, newName) => {
				const result = await ask(document, "textDocument/rename", position, { newName });
				if (!result) return null;
				const edit = new vscode.WorkspaceEdit();
				for (const [uri, edits] of Object.entries(result.changes ?? {})) {
					for (const e of edits) edit.replace(vscode.Uri.parse(uri), range(e.range), e.newText);
				}
				return edit;
			},
		}),
		vscode.languages.registerInlayHintsProvider("rocx", {
			provideInlayHints: async (document, visible) => {
				const client = clientFor(document);
				if (!client) return [];
				await client.ready;
				const result = await client.request("textDocument/inlayHint", {
					textDocument: { uri: document.uri.toString() },
					range: { start: { line: visible.start.line, character: 0 }, end: { line: visible.end.line, character: 0 } },
				});
				return (result ?? []).map((h) => {
					const hint = new vscode.InlayHint(new vscode.Position(h.position.line, h.position.character), typeof h.label === "string" ? h.label : h.label.map((part) => part.value).join(""), h.kind);
					hint.paddingLeft = h.paddingLeft;
					hint.paddingRight = h.paddingRight;
					return hint;
				});
			},
		}),
		vscode.languages.registerCompletionItemProvider(
			"rocx",
			{
				provideCompletionItems: async (document, position) => {
					const result = await ask(document, "textDocument/completion", position);
					const items = Array.isArray(result) ? result : (result?.items ?? []);
					return items.map((item) => {
						const made = new vscode.CompletionItem(item.label, item.kind ? item.kind - 1 : undefined);
						made.detail = item.detail;
						if (item.documentation) made.documentation = new vscode.MarkdownString(typeof item.documentation === "string" ? item.documentation : item.documentation.value);
						if (item.insertText) made.insertText = item.insertText;
						if (item.sortText) made.sortText = item.sortText;
						if (item.filterText) made.filterText = item.filterText;
						return made;
					});
				},
			},
			".",
		),
		{
			dispose: () => {
				running.forEach((run) => run.stop());
				collections.forEach((collection) => collection.dispose());
				clients.forEach((client) => client.stop());
				lspProblems?.dispose();
			},
		},
	);
	for (const document of vscode.workspace.textDocuments ?? []) opened(document);
}

function deactivate() {}

// `rocx dev <dir>` and `rocx check <dir>` for each app in each workspace folder.
async function provideTasks() {
	const tasks = [];
	for (const folder of vscode.workspace.workspaceFolders ?? []) {
		const pattern = new vscode.RelativePattern(folder, "**/routes/**/{+page.rocx,+layout.rocx,+server.roc}");
		const files = await vscode.workspace.findFiles(pattern, IGNORED, 2000);
		const apps = new Set();
		for (const file of files) {
			const relative = path.relative(folder.uri.fsPath, file.fsPath).split(path.sep).join("/");
			const at = ("/" + relative).indexOf("/routes/");
			if (at >= 0) apps.add(at === 0 ? "." : relative.slice(0, at - 1));
		}
		for (const dir of [...apps].sort()) tasks.push(taskFor(folder, { type: TYPE, dir }), taskFor(folder, { type: TYPE, dir, check: true }));
	}
	return tasks;
}

// A task from tasks.json: { "type": "rocx", "dir": "…" } or { "type": "rocx", "command": "…" }.
function resolveTask(task) {
	const folder = typeof task.scope === "object" ? task.scope : vscode.workspace.workspaceFolders?.[0];
	if (!folder || (!task.definition.dir && !task.definition.command)) return undefined;
	return taskFor(folder, task.definition, task.name);
}

function taskFor(folder, definition, name) {
	const label = name ?? (definition.command ? definition.command : `${definition.check ? "check" : "dev"} ${definition.dir}`);
	const task = new vscode.Task(
		definition,
		folder,
		label,
		TYPE,
		new vscode.CustomExecution(async (resolved) => new Run(folder, resolved, label)),
	);
	task.isBackground = !definition.command && !definition.check;
	task.presentationOptions = { reveal: vscode.TaskRevealKind.Always, panel: vscode.TaskPanelKind.Dedicated, clear: true };
	return task;
}

// The rocx to run: the setting, else the workspace's bin/rocx (the rocx repository's own), else PATH's.
function rocxPath(folder) {
	const configured = vscode.workspace.getConfiguration("rocx", folder.uri).get("path");
	if (configured) return configured.replace(/^~(?=$|\/)/, os.homedir());
	const local = path.join(folder.uri.fsPath, "bin", "rocx");
	return fs.existsSync(local) ? local : "rocx";
}

// Whether a path is in the workspace folder and not under what rocx writes (or node_modules).
function ours(folder, file) {
	const relative = path.relative(folder.uri.fsPath, file);
	return !relative.startsWith("..") && !/(^|[\\/])(Generated|build|dist|node_modules)[\\/]/.test(relative);
}

// The app a file is in: the nearest directory above it with routes/ in it, inside its workspace
// folder; null for a file in no app (a package's), or one rocx wrote. A tree a package has for apps
// to mount (D-167) has routes/ too: `isTree` tells it apart.
function appOf(folder, file) {
	const root = folder.uri.fsPath;
	if (!ours(folder, file)) return null;
	for (let dir = path.dirname(file); ; dir = path.dirname(dir)) {
		if (fs.existsSync(path.join(dir, "routes"))) return path.relative(root, dir).split(path.sep).join("/") || ".";
		if (dir === root || path.dirname(dir) === dir) return null;
	}
}

// Whether the directory `dir` (from the folder), with routes/ in it, is a package's tree, which an
// app mounts (D-167), not an app: its parent is a package's (a main.roc whose header is `package`).
function isTree(folder, dir) {
	try {
		const header = fs.readFileSync(path.join(folder.uri.fsPath, dir, "..", "main.roc"), "utf8");
		return /^(?:\s*#.*\n)*\s*package\b/.test(header);
	} catch {
		return false;
	}
}

// What a file event tells of: a .roc or .rocx file, a folder (moved or made with what is in it), or
// anything deleted (gone, so not known to have been a file), in the workspace folder and not under
// what rocx writes. A route's folder may have a dot in its name (routes/sitemap.xml/).
function watched(folder, change) {
	const file = change.uri.fsPath;
	if (!ours(folder, file)) return false;
	if (change.type === DELETED || /\.rocx?$/.test(file)) return true;
	try {
		return fs.statSync(file).isDirectory();
	} catch {
		return false;
	}
}

// The apps `rocx check` runs on for a change at `file`: the app it is in; else (a package's file,
// a tree an app mounts) every app with a file open in the editor, or the folder when it is an app.
function appsToCheck(folder, file) {
	const dir = appOf(folder, file);
	if (dir !== null && !isTree(folder, dir)) return [dir];
	const apps = new Set();
	for (const document of vscode.workspace.textDocuments ?? []) {
		if (!/\.rocx?$/.test(document.uri.fsPath) || vscode.workspace.getWorkspaceFolder(document.uri)?.uri.fsPath !== folder.uri.fsPath) continue;
		const app = appOf(folder, document.uri.fsPath);
		if (app !== null && !isTree(folder, app)) apps.add(app);
	}
	if (apps.size === 0 && fs.existsSync(path.join(folder.uri.fsPath, "routes"))) apps.add(".");
	return [...apps];
}

// `rocx check <app>` for a change at `uri` (a file saved, made, deleted or moved), for each app
// `appsToCheck` names.
function checkOnSave(uri) {
	if (!vscode.workspace.isTrusted) return;
	const folder = vscode.workspace.getWorkspaceFolder(uri);
	if (!folder || vscode.workspace.getConfiguration("rocx", folder.uri).get("checkOnSave") === false) return;
	for (const dir of appsToCheck(folder, uri.fsPath)) check(folder, dir);
}

function check(folder, dir) {
	const dev = [...running].some(
		(run) => run.folder.uri.fsPath === folder.uri.fsPath && !run.definition.command && !run.definition.check && path.normalize(run.definition.dir) === path.normalize(dir),
	);
	if (dev) return;
	const label = `check ${dir}`;
	const key = `${folder.uri.fsPath}\0${label}`;
	checks.get(key)?.stop();
	const run = new Run(folder, { type: TYPE, dir, check: true }, label);
	run.onSave = true;
	checks.set(key, run);
	const ended = new Promise((resolve) => run.onDidClose(resolve));
	ended.then(() => checks.get(key) === run && checks.delete(key));
	vscode.window.setStatusBarMessage(`$(sync~spin) rocx ${label}`, ended);
	run.open();
}

// The whole buffer, formatted by `rocx fmt` on a copy of it in a directory of its own (the file
// may be unsaved, and rocx fmt formats files). A buffer that doesn't parse stays as it is, and the
// status bar says why.
async function format(document) {
	const folder = vscode.workspace.getWorkspaceFolder(document.uri) ?? vscode.workspace.workspaceFolders?.[0];
	if (!folder || !vscode.workspace.isTrusted) return [];
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-fmt-"));
	const copy = path.join(dir, path.basename(document.uri.fsPath));
	const text = document.getText();
	try {
		fs.writeFileSync(copy, text);
		const said = await new Promise((resolve) =>
			childProcess.execFile(rocxPath(folder), ["fmt", copy], { cwd: folder.uri.fsPath, env: { ...process.env, NO_COLOR: "1" }, timeout: 30000 }, (error, stdout, stderr) =>
				resolve({ failed: Boolean(error), output: `${stdout}${stderr}` }),
			),
		);
		if (said.failed) {
			const why = said.output.split("\n").find((line) => line.trim() !== "") ?? "rocx fmt failed";
			vscode.window.setStatusBarMessage(`$(warning) ${why.replace(copy, path.basename(copy))}`, 8000);
			return [];
		}
		const formatted = fs.readFileSync(copy, "utf8");
		if (formatted === text) return [];
		const end = document.lineAt(document.lineCount - 1).range.end;
		return [vscode.TextEdit.replace(new vscode.Range(0, 0, end.line, end.character), formatted)];
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
}

// ---- rocx lsp ----

// The folder's `rocx lsp`, started the first time: null in a workspace not trusted, or once it
// ended (it is started again with the next file opened).
function clientFor(document) {
	if (document.languageId !== "rocx" || document.uri.scheme !== "file" || !vscode.workspace.isTrusted) return null;
	const folder = vscode.workspace.getWorkspaceFolder(document.uri);
	if (!folder) return null;
	const key = folder.uri.fsPath;
	const existing = clients.get(key);
	if (existing && !existing.dead) return existing;
	if (!lspProblems) lspProblems = vscode.languages.createDiagnosticCollection("rocx lsp");
	const client = new Client(rocxPath(folder), key, (method, params) => {
		if (method === "textDocument/publishDiagnostics") lspProblems.set(vscode.Uri.parse(params.uri), params.diagnostics.map(diagnostic));
	});
	client.child.on("exit", () => {
		if (/no command `lsp`/.test(client.said) && !toldNoLsp) {
			toldNoLsp = true;
			vscode.window.showWarningMessage("This rocx has no `rocx lsp` (it is older): the extension shows problems on save only. Set rocx.path to a newer rocx.");
		}
	});
	clients.set(key, client);
	client.ready.then((result) => semanticTokens(result?.capabilities?.semanticTokensProvider?.legend));
	// What is open in the folder already, as rocx lsp has to be told.
	for (const other of vscode.workspace.textDocuments ?? []) {
		if (other !== document && other.languageId === "rocx" && vscode.workspace.getWorkspaceFolder(other.uri)?.uri.fsPath === key) {
			client.notify("textDocument/didOpen", { textDocument: { uri: other.uri.toString(), languageId: "rocx", version: other.version, text: other.getText() } });
		}
	}
	return client;
}

// Semantic tokens, once: their legend is what rocx lsp says (the Roc compiler's server's).
let tokensRegistered = false;
function semanticTokens(legend) {
	if (tokensRegistered || !legend) return;
	tokensRegistered = true;
	extensionContext.subscriptions.push(
		vscode.languages.registerDocumentSemanticTokensProvider(
			"rocx",
			{
				provideDocumentSemanticTokens: async (document) => {
					const client = clientFor(document);
					if (!client) return null;
					await client.ready;
					const result = await client.request("textDocument/semanticTokens/full", { textDocument: { uri: document.uri.toString() } });
					return result ? new vscode.SemanticTokens(new Uint32Array(result.data)) : null;
				},
			},
			new vscode.SemanticTokensLegend(legend.tokenTypes, legend.tokenModifiers),
		),
	);
}

function opened(document) {
	const client = clientFor(document);
	client?.notify("textDocument/didOpen", { textDocument: { uri: document.uri.toString(), languageId: "rocx", version: document.version, text: document.getText() } });
}

function tell(document, method, params) {
	if (document.languageId !== "rocx") return;
	const client = clients.get(vscode.workspace.getWorkspaceFolder(document.uri)?.uri.fsPath);
	if (client && !client.dead) client.notify(method, params);
}

// A save, told to the folder's rocx lsp: a .rocx file's, and a .roc file's (a route's, a module's, a
// package's), which can change what an app's .rocx files lower with, or what keeps them from it.
function saved(document) {
	const folder = vscode.workspace.getWorkspaceFolder(document.uri);
	const roc = folder && document.uri.fsPath.endsWith(".roc") && ours(folder, document.uri.fsPath);
	if (document.languageId !== "rocx" && !roc) return;
	const client = clients.get(folder?.uri.fsPath);
	if (client && !client.dead) client.notify("textDocument/didSave", { textDocument: { uri: document.uri.toString() } });
}

// The Language Server Protocol's kinds of change to a file.
const CREATED = 1;
const DELETED = 3;

// Files made, deleted or renamed in the editor (a route file moved where a problem says): told to
// the folder's rocx lsp as files changed on disk, and checked as on a save (`checkOnSave`).
function filesChanged(changes) {
	const byFolder = new Map();
	for (const change of changes) {
		const folder = vscode.workspace.getWorkspaceFolder(change.uri);
		if (!folder || !watched(folder, change)) continue;
		if (!byFolder.has(folder.uri.fsPath)) byFolder.set(folder.uri.fsPath, { folder, changes: [] });
		byFolder.get(folder.uri.fsPath).changes.push(change);
	}
	for (const [key, { folder, changes: told }] of byFolder) {
		const client = clients.get(key);
		if (client && !client.dead) client.notify("workspace/didChangeWatchedFiles", { changes: told.map(({ uri, type }) => ({ uri: uri.toString(), type })) });
		if (!vscode.workspace.isTrusted || vscode.workspace.getConfiguration("rocx", folder.uri).get("checkOnSave") === false) continue;
		// Each app once, a rename's two paths in one app checked together.
		const apps = new Set(told.flatMap(({ uri }) => appsToCheck(folder, uri.fsPath)));
		for (const dir of apps) check(folder, dir);
	}
}

async function ask(document, method, position, more = {}) {
	const client = clientFor(document);
	if (!client) return null;
	await client.ready;
	return client.request(method, { textDocument: { uri: document.uri.toString() }, position: { line: position.line, character: position.character }, ...more });
}

const range = (r) => new vscode.Range(r.start.line, r.start.character, r.end.line, r.end.character);

const location = (l) => new vscode.Location(vscode.Uri.parse(l.uri ?? l.targetUri), range(l.range ?? l.targetSelectionRange ?? l.targetRange));

function diagnostic(d) {
	const made = new vscode.Diagnostic(range(d.range), d.message, d.severity === 2 ? vscode.DiagnosticSeverity.Warning : d.severity === 1 || !d.severity ? vscode.DiagnosticSeverity.Error : vscode.DiagnosticSeverity.Information);
	made.source = d.source ?? "rocx";
	return made;
}

// A task's terminal: runs the command, shows what it prints, and reads it into problems.
class Run {
	constructor(folder, definition, label) {
		this.folder = folder;
		this.definition = definition;
		this.label = label;
		this.written = new vscode.EventEmitter();
		this.closed = new vscode.EventEmitter();
		this.onDidWrite = this.written.event;
		this.onDidClose = this.closed.event;
		this.child = null;
		// Each stream's line so far: output comes in pieces, and the two streams' don't mix.
		this.pending = { stdout: "", stderr: "" };
		this.publishing = null;
		this.done = false;
	}

	open() {
		const cwd = this.folder.uri.fsPath;
		const key = `${cwd}\0${this.label}`;
		if (!collections.has(key)) collections.set(key, vscode.languages.createDiagnosticCollection(`rocx: ${this.label}`));
		this.problems = collections.get(key);
		this.problems.clear();
		this.reports = new Reports();
		// While rocx dev builds, the problems shown are the last build's, replaced when it ends; a
		// command's (`just check`, `rocx check`) show as they come.
		this.building = !this.definition.command && !this.definition.check;
		running.add(this);

		const env = { ...process.env, NO_COLOR: "1" };
		let shown;
		if (this.definition.command) {
			shown = this.definition.command;
			this.child = childProcess.spawn(this.definition.command, { cwd, env, shell: true, detached: true, stdio: ["ignore", "pipe", "pipe"] });
		} else {
			const rocx = rocxPath(this.folder);
			const args = [this.definition.check ? "check" : "dev", this.definition.dir, ...(this.definition.args ?? [])];
			shown = [rocx, ...args].join(" ");
			this.child = childProcess.spawn(rocx, args, { cwd, env, detached: true, stdio: ["ignore", "pipe", "pipe"] });
		}
		this.write(`> ${shown}\n\n`);
		for (const stream of ["stdout", "stderr"]) {
			// Decoded as a whole: a piece may end inside a character (`✗`, `─`).
			this.child[stream].setEncoding("utf8");
			this.child[stream].on("data", (text) => this.output(stream, text));
		}
		this.child.on("error", (error) => {
			const hint = error.code === "ENOENT" ? " (set rocx.path, or put rocx on PATH: the rocx repository's bin/)" : "";
			this.write(`\n${error.message}${hint}\n`);
			this.finish(1);
		});
		this.child.on("close", (code, signal) => {
			for (const stream of ["stdout", "stderr"]) {
				if (this.pending[stream] !== "") this.line(this.pending[stream]);
				this.pending[stream] = "";
			}
			this.reports.end();
			this.flush();
			this.write(`\n${signal ? `stopped (${signal})` : `exited with code ${code}`}\n`);
			this.finish(code ?? 0);
		});
	}

	finish(code) {
		if (this.done) return;
		this.done = true;
		running.delete(this);
		this.closed.fire(code);
	}

	close() {
		this.stop();
	}

	handleInput(data) {
		if (data === "\x03") this.stop();
	}

	stop() {
		if (!this.child || this.child.exitCode !== null || this.child.signalCode !== null) return;
		try {
			// The whole group: rocx dev's server, a shell's commands.
			process.kill(-this.child.pid, "SIGTERM");
		} catch {
			this.child.kill("SIGTERM");
		}
	}

	write(text) {
		this.written.fire(text.replace(/\r?\n/g, "\r\n"));
	}

	output(stream, text) {
		this.write(text);
		const lines = (this.pending[stream] + text).split("\n");
		this.pending[stream] = lines.pop();
		for (const line of lines) this.line(line);
	}

	line(line) {
		const { started, ended, changed } = this.reports.push(line);
		if (started) {
			this.building = true;
		} else if (ended) {
			this.building = false;
			this.flush();
		} else if (changed) {
			this.publish();
		}
	}

	// At most every 100 ms: a build's reports come in a burst.
	publish() {
		if (this.building || this.publishing) return;
		this.publishing = setTimeout(() => this.flush(), 100);
	}

	flush() {
		if (this.publishing) clearTimeout(this.publishing);
		this.publishing = null;
		const cwd = this.folder.uri.fsPath;
		const byFile = new Map();
		// A check on save reads the files on disk: at a file open with edits not saved, what it says
		// is of another text, so it is left out (the file's save checks again). At an app's .rocx file
		// open in the editor, it leaves to rocx lsp what that shows there, from the buffer as it is
		// typed: the compiler's reports (rocx lsp lowers the server's copy; a report only the browser's
		// copy has is left out too), and rocx's own problems it has (the same message). The rest, what
		// rocx check finds across the app's files (its routes, a removed API, what only the server
		// has), the check shows there too, and all it says at a file rocx lsp doesn't lower as an
		// app's (a package's component, a tree's file an app mounts, one rocx wrote).
		const lsp = clients.get(cwd);
		const documents = this.onSave ? (vscode.workspace.textDocuments ?? []).filter((d) => vscode.workspace.getWorkspaceFolder(d.uri)?.uri.fsPath === cwd) : [];
		const unsaved = new Set(documents.filter((d) => d.isDirty).map((d) => d.uri.fsPath));
		const ofApp = (file) => {
			const app = appOf(this.folder, file);
			return app !== null && !isTree(this.folder, app);
		};
		const live = lsp && !lsp.dead ? new Set(documents.filter((d) => d.languageId === "rocx" && ofApp(d.uri.fsPath)).map((d) => d.uri.fsPath)) : new Set();
		const shownByLsp = (file, message) => (lspProblems?.get(vscode.Uri.file(file)) ?? []).some((d) => d.message === message);
		for (const problem of this.reports.list()) {
			const file = path.resolve(cwd, problem.file);
			if (unsaved.has(file)) continue;
			if (live.has(file) && (problem.from === "roc" || shownByLsp(file, problem.message))) continue;
			const line = Math.max(0, problem.line - 1);
			const column = Math.max(0, problem.column - 1);
			const diagnostic = new vscode.Diagnostic(
				new vscode.Range(line, column, line, column + problem.width),
				problem.message,
				problem.severity === "error" ? vscode.DiagnosticSeverity.Error : vscode.DiagnosticSeverity.Warning,
			);
			diagnostic.source = "rocx";
			if (!byFile.has(file)) byFile.set(file, []);
			byFile.get(file).push(diagnostic);
		}
		this.problems.clear();
		for (const [file, diagnostics] of byFile) this.problems.set(vscode.Uri.file(file), diagnostics);
	}
}

module.exports = { activate, deactivate };
