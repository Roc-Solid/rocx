#!/usr/bin/env node
// The conformance suite (D-158): web/test/app's pages and web/test/nav's, each with scripted steps
// (pages.mjs), run on several engines, their documents compared after loading and after each step.
// Each difference is listed as page, step, expected (the first target: web/runtime.js in Chromium,
// the browser's runtime before D-158, from a commit that still has it) and actual.
//
//   node test/conformance/run.mjs                      # runtime against both engines, every page
//   node test/conformance/run.mjs --pages profile,nav  # those pages alone
//   node test/conformance/run.mjs --targets runtime,runtime-gecko,engine
//   node test/conformance/run.mjs --runtime-tree <ref> --web-tree <worktree or ref>
//   just conformance [args]
//
// The engine target's comparison leaves a <NoHydration>'s range out (a phone has no server render);
// every target's, a text hole's x comments and runtime.mount's app comment (normalize.mjs).
//
// Targets:
//   runtime         (a) web/runtime.js in Chromium (headless shell), from `--runtime-tree`: the
//                   reference
//   runtime-gecko   the same in Gecko (Zen or Firefox, headless)
//   engine          (b) rocx-engine through the Mac runner (native/mac, linked with each app's Roc for
//                   arm64mac): the phone's engine, rendering without drawing (`dom`, `fire:`, `--stdin`)
//   web-engine      (c) the browser on the engine: Chromium with a tree's web/ (`--web-tree`: this one
//                   by default, or a worktree or a git ref, unpacked: its start.js and engine.js,
//                   served as runtime.js for the mounted pages; the apps' wasm built with its rocx and
//                   host), and `--web-flag <js>` run before each document
//
// Options: --runtime-tree <tree or ref> (whose web/runtime.js is the reference and renders the nav
// app's documents: `REFERENCE` by default, master's last commit before D-158, unpacked under
// $TMPDIR/rocx-measure and built with its own rocx the first time), --out <file.md> (the report;
// build/report.md by default, with build/report.json), --settle <ms> (after each step, 400 by
// default), --no-build (the last build's apps), --keep (the engine's logs kept in
// build/<page>/engine.log), --comments=off (comments left out of the comparison).
//
// Needs the toolchain (`just setup`: Roc, cargo), macOS (the Mac runner) and Chromium
// (web/test/browser.mjs finds it). Ports 8740-8749 (ROCX_MEASURE_PORTS moves them).
import { spawn, spawnSync } from "node:child_process";
import { copyFileSync, cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createInterface } from "node:readline";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { roc as findRoc, buildWebHost } from "../../server/build.mjs";
import { launch, launchGecko, findChrome, findGecko } from "../../web/test/browser.mjs";
import { PAGES, describe } from "./pages.mjs";
import { diff, lines, normalize, select } from "./normalize.mjs";
import { appAnswers, listen, navAnswers } from "./serve.mjs";
import { tree } from "../../benchmarks/measure/common.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, "../..");
const out = join(here, "build");
// ROCX_MEASURE_PORTS moves the range.
const PORT = Number(process.env.ROCX_MEASURE_PORTS ?? 8740);

// ---- Options ----

const argv = process.argv.slice(2);
const option = (name, fallback = null) => {
	const at = argv.findIndex((arg) => arg === `--${name}` || arg.startsWith(`--${name}=`));
	if (at < 0) return fallback;
	const arg = argv[at];
	return arg.includes("=") ? arg.slice(arg.indexOf("=") + 1) : argv[at + 1];
};
const flag = (name) => argv.includes(`--${name}`);
const targetNames = option("targets", "runtime,engine,web-engine").split(",");
const pageNames = option("pages", null)?.split(",");
const settleMs = Number(option("settle", 400));
const report = option("out", join(out, "report.md"));
// The tree whose web/runtime.js is the reference, which also renders the nav app's documents in
// Node: a commit that still has runtime.js. master's last before D-158 (web/ there is as it was
// since the one engine's spike began, f3ed4e0).
const REFERENCE = "c3ac2a0";
const reference = tree(option("runtime-tree", REFERENCE)).dir;
// The browser on the engine: this tree, or a worktree, or a git ref unpacked into a scratch
// directory (benchmarks/measure/common.mjs's `tree`), so another worktree is never built in.
const webTree = option("web-tree", null) ? tree(option("web-tree")).dir : root;
const webFlag = option("web-flag", "");
const withComments = option("comments", "on") !== "off";
const pages = PAGES.filter((page) => !pageNames || pageNames.includes(page.name));
if (pageNames) for (const name of pageNames) if (!PAGES.some((page) => page.name === name)) throw new Error(`no page ${name} (pages: ${PAGES.map((page) => page.name).join(", ")})`);

const roc = findRoc();

function run(command, args, options = {}) {
	const result = spawnSync(command, args, { cwd: root, encoding: "utf8", maxBuffer: 1 << 28, ...options });
	if (result.status !== 0) throw new Error(`${command} ${args.join(" ")} (${result.status}):\n${result.stdout}${result.stderr}`);
	return result.stdout;
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// ---- Building ----

/** What a page runs, built: `{ wasm, server?, archive?, runner? }` (the browser's wasm, the nav app's
 * server half, the Mac runner linked with the app). `tree`: whose rocx, host and web/ build it. */
function build(page, { tree = root, mac = false, tag = "" } = {}) {
	const dir = join(out, `${page.name}${tag}`);
	mkdirSync(dir, { recursive: true });
	const rocx = join(tree, "bin", "rocx");
	const built = { dir, wasm: join(dir, "app.wasm") };
	if (page.mode === "document") {
		const appDir = join(tree, page.app);
		run(rocx, ["generate", appDir, "--client", join(dir, "client")], { cwd: tree });
		run(roc, ["build", "--target=wasm32", "--opt=dev", `--output=${built.wasm}`, join(dir, "client", "main.roc")], { cwd: tree });
		// The server half is always the reference tree's, rendered by its runtime.js (master's
		// renderToString): another tree's web/ may have no renderer in Node.
		if (tree !== reference) run(join(reference, "bin", "rocx"), ["generate", join(reference, page.app), "--client", join(dir, "client-reference")], { cwd: reference });
		run(roc, ["build", "--target=wasm32", "--opt=dev", `--output=${join(dir, "server.wasm")}`, join(reference, page.app, "nav_server.roc")], { cwd: reference });
		built.server = join(dir, "server.wasm");
		built.client = join(dir, "client", "main.roc");
	} else {
		run(roc, ["build", "--target=wasm32", "--opt=dev", `--output=${built.wasm}`, join(tree, page.app)], { cwd: tree });
		built.client = join(tree, page.app);
		// A hydrated page's server half: the same app, built in the reference tree for its runtime.js
		// to render (renderToString).
		if (page.mode === "hydrate") {
			built.server = built.wasm;
			if (tree !== reference) {
				built.server = join(dir, "server.wasm");
				run(roc, ["build", "--target=wasm32", "--opt=dev", `--output=${built.server}`, join(reference, page.app)], { cwd: reference });
			}
		}
	}
	if (mac) {
		built.archive = join(dir, "app-mac.a");
		// --opt=speed: the dev backend's arm64mac objects crash on some pages (picks, props, echo, …) in
		// roc_builtins_decref_data_ptr, writing a constant's refcount on a read-only page (notes/conformance.md).
		run(roc, ["build", "--target=arm64mac", "--opt=speed", `--output=${built.archive}`, built.client], { cwd: tree });
		run("cargo", ["build", "-q", "-p", "rocx-native-mac"], { cwd: join(tree, "native"), env: { ...process.env, ROCX_APP_ARCHIVE: built.archive } });
		built.runner = join(dir, "rocx-native-mac");
		copyFileSync(join(tree, "native", "target", "debug", "rocx-native-mac"), built.runner);
	}
	return built;
}

/** The test apps through rocx (their .rocx into .roc, Generated/), and the browser's host. */
function prepare(tree) {
	run(join(tree, "bin", "rocx"), ["generate", join(tree, "web", "test", "app"), "--client", join(out, "app-client", basename(tree))], { cwd: tree });
	if (tree === root) buildWebHost();
	else run("node", ["-e", 'import("./server/build.mjs").then((build) => build.buildWebHost())'], { cwd: tree });
}

// ---- The documents, taken ----

/** A browser's document as the engine's `dom` gives it (JSON nodes): `root`'s children. */
const SERIALIZE = (rootExpression) => `(() => {
	const walk = (node) => {
		if (node.nodeType === 3) return { text: node.data };
		if (node.nodeType === 8) return { comment: node.data };
		if (node.nodeType !== 1) return null;
		const out = { tag: node.localName, attrs: [...node.attributes].map((a) => [a.name, a.value]), kids: [] };
		if (node.localName === "input" || node.localName === "textarea") out.live = node.type === "checkbox" || node.type === "radio" ? node.checked : node.value;
		if (node === window.appFocused) out.focused = true;
		for (const kid of node.localName === "template" ? node.content.childNodes : node.childNodes) {
			const each = walk(kid);
			if (each) out.kids.push(each);
		}
		return out;
	};
	return [...(${rootExpression}).childNodes].map(walk).filter(Boolean);
})()`;

/** The pages' Browser.call! effects (the test apps' and the nav app's), answered by nothing, so the
 * runtime doesn't log that none has the name (on the engine, the Mac runner prints them). */
const NO_EFFECTS = `window.rocxStrict = false; window.rocxEffects = Object.fromEntries(["nav.tick", "nav.item", "nav.leave", "seen", "pending", "tick", "ring", "note"].map((name) => [name, () => {}]));`;

/**
 * What the page focused last (window.appFocused): its code's focus() (runtime.js's rocx:focus) and
 * what the browser focuses by itself after a click (a label's control, an invalid field on submit),
 * as the engine asks its platform to (Platform::focus). Not what the pointer's press focuses (a
 * clicked button, which the engine doesn't model), nor the harness's own focus() before typing.
 */
const FOCUS_SEEN = `{
	let pressed = false;
	addEventListener("pointerdown", () => (pressed = true), true);
	addEventListener("pointerup", () => (pressed = false), true);
	const seen = (element) => { if (!pressed && !window.harnessFocusing && element instanceof Element) window.appFocused = element; };
	addEventListener("focusin", (event) => seen(event.target), true);
	const focus = HTMLElement.prototype.focus;
	HTMLElement.prototype.focus = function (...args) { seen(this); return focus.apply(this, args); };
}`;

/** The host's own elements in a whole document: start.js, the answers, the announcer. */
const hostElement = (node) => {
	const attrs = new Map(node.attrs ?? []);
	return attrs.has("data-rocx") || (node.tag === "script" && /\brocx-(answers|flash)\b/.test(attrs.get("class") ?? ""));
};

// ---- Targets ----

/** In a browser: runtime.js (or another tree's web/), the page served on PORT. */
function browserTarget(name, { gecko = false, tree = reference, engine = false, beforeScript = "" } = {}) {
	let browser;
	// The engine's page side (the browser workstream's web/engine.js), or runtime.js.
	const engineJs = engine && existsSync(join(tree, "web", "engine.js"));
	return {
		name,
		available: () => (gecko ? findGecko() : findChrome()) && existsSync(join(tree, "web", engineJs ? "engine.js" : "runtime.js")),
		async start() {
			browser = gecko ? await launchGecko() : await launch();
		},
		async stop() {
			await browser?.close();
		},
		build: (page) => build(page, { tree, tag: `-${name}` }),
		async open(page, built) {
			const dir = join(built.dir, `site-${name}`);
			rmSync(dir, { recursive: true, force: true });
			mkdirSync(dir, { recursive: true });
			let server;
			let rootExpression;
			const tab = await browser.page();
			const heard = `${NO_EFFECTS} ${FOCUS_SEEN} document.addEventListener("rocx:ready", () => (window.ready = true)); ${beforeScript}`;
			if (tab.beforeEachDocument) await tab.beforeEachDocument(heard);
			if (page.mode === "document") {
				mkdirSync(join(dir, "rocx"), { recursive: true });
				cpSync(join(tree, "web", "start.js"), join(dir, "rocx", "start.js"));
				// The engine's page side (the browser workstream's web/engine.js, which start.js imports),
				// or runtime.js (master's).
				cpSync(join(tree, "web", engineJs ? "engine.js" : "runtime.js"), join(dir, "rocx", engineJs ? "engine.js" : "runtime.js"));
				cpSync(built.wasm, join(dir, "rocx", "app.wasm"));
				writeFileSync(join(dir, "nav.css"), "nav { font-size: 8px } .tall { height: 40px }");
				const rendered = await serverRender(reference, built.server);
				// The documents are the reference build's (its runtime.js renders them), and the browser's
				// engine renders in place only a document of its own build (D-040 §10.3, nav.rs's
				// app_document): it would load each navigation's document whole. Its bootstrap's build left
				// out, a document says no build, and is rendered in place.
				const render = engineJs ? (target, request) => {
					const out = rendered(target, request);
					return { ...out, html: out.html.replace(/ data-build="[^"]*"/, "") };
				} : rendered;
				server = await listen(PORT, dir, navAnswers(render));
				rootExpression = "document";
				await tab.goto(`${server.url}/`);
				await ready(tab, server);
			} else if (page.mode === "hydrate") {
				// A component app's render isn't a document (start.js's hydrateDocument wants <html>), so it
				// is hydrated in a container, as web/test/platform.test.mjs does (runtime.hydrate; engine.js
				// has the same, between the render's <!--app--> and <!--/app-->).
				cpSync(join(tree, "web", engineJs ? "engine.js" : "runtime.js"), join(dir, "runtime.js"));
				cpSync(built.wasm, join(dir, "app.wasm"));
				const { html, answers: rendered } = await serverRendered(built.server);
				const page_ = `<!doctype html><html><body><div id="app">${html}${rendered}</div><script type="module">
${NO_EFFECTS}
${beforeScript}
import { Runtime } from "/runtime.js";
window.runtime = await Runtime.load(fetch("/app.wasm"));
window.runtime.hydrate(document.getElementById("app"));
window.ready = true;
</script></body></html>`;
				const answers = appAnswers();
				server = await listen(PORT, dir, (request, asked) => (asked.path === "/" ? { status: 200, headers: { "content-type": "text/html; charset=utf-8" }, body: page_ } : answers(request, asked)));
				rootExpression = 'document.getElementById("app")';
				await tab.goto(`${server.url}/`);
				await ready(tab, server);
			} else {
				// engine.js exports its Engine as Runtime, with load and mount as runtime.js has them.
				cpSync(join(tree, "web", engineJs ? "engine.js" : "runtime.js"), join(dir, "runtime.js"));
				cpSync(built.wasm, join(dir, "app.wasm"));
				writeFileSync(
					join(dir, "index.html"),
					`<!doctype html><html><body><div id="app"></div><script type="module">
${NO_EFFECTS}
${beforeScript}
import { Runtime } from "/runtime.js";
window.runtime = await Runtime.load(fetch("/app.wasm"));
window.runtime.mount(document.getElementById("app"));
window.ready = true;
</script></body></html>`,
				);
				server = await listen(PORT, dir, appAnswers());
				rootExpression = 'document.getElementById("app")';
				await tab.goto(`${server.url}/`);
				await ready(tab, server);
			}
			/** The element `sel` (and `text`) finds, scrolled into view: its middle. */
			const centerOf = async (sel, text) => {
				const point = await tab.eval(`(() => {
					const all = [...(${rootExpression}).querySelectorAll(${JSON.stringify(sel)})].filter((e) => ${JSON.stringify(text ?? null)} === null || e.textContent.replace(/\\s+/g, " ").trim() === ${JSON.stringify(text ?? null)});
					const element = all[0];
					if (!element) return null;
					element.scrollIntoView({ block: "center", behavior: "instant" });
					const r = element.getBoundingClientRect();
					return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
				})()`);
				return point;
			};
			const errors = () => [...(tab.errors ?? []), ...(tab.console ?? []).filter((each) => each.type === "error" || each.type === "warning").map((each) => `${each.type}: ${each.text}`)];
			return {
				snapshot: () => tab.eval(SERIALIZE(rootExpression)),
				errors,
				async step(step) {
					if (step.click || step.check) {
						const point = await centerOf(step.click ?? step.check, step.text);
						if (!point) return `nothing at ${step.click ?? step.check}`;
						await tab.clickAt(point.x, point.y);
					} else if (step.type) {
						const done = await tab.eval(`(() => {
							const element = (${rootExpression}).querySelector(${JSON.stringify(step.type)});
							if (!element) return false;
							window.harnessFocusing = true;
							element.focus();
							window.harnessFocusing = false;
							element.value = ${JSON.stringify(step.text)};
							element.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertText", data: ${JSON.stringify(step.text)} }));
							return true;
						})()`);
						if (!done) return `nothing at ${step.type}`;
					} else if (step.enter) {
						await tab.eval(`window.harnessFocusing = true; (${rootExpression}).querySelector(${JSON.stringify(step.enter)})?.focus(); window.harnessFocusing = false`);
						await tab.press("Enter");
					} else if (step.back) {
						await tab.eval("history.back()");
					}
					return null;
				},
				async close() {
					await tab.close?.();
					await server.close();
				},
			};
		},
	};
}

/** Waits for the page to say it is ready; else fails with what it threw and logged (the server stopped). */
async function ready(tab, server) {
	try {
		await tab.wait("window.ready === true", 10000);
	} catch (error) {
		const said = [...(tab.errors ?? []), ...(tab.console ?? []).map((each) => `${each.type}: ${each.text}`)];
		await server.close();
		throw new Error(`${error.message}${said.length ? `; the page said: ${said.join(" | ").slice(0, 3000)}` : "; the page said nothing"}`);
	}
}

/** A component app rendered by the reference tree's runtime.js (renderToString): its markup and its
 * answers' script; `hydratedPage`, the same as a document, its answers and start.js after it, which
 * the engine asks for, takes the answers of and renders anew. */
async function serverRendered(wasm) {
	const { Runtime } = await import(join(reference, "web", "runtime.js"));
	const server = await Runtime.load(readFileSync(wasm));
	const { html, answers } = server.renderToString({ path: "/" });
	return { html, answers: Runtime.answersScript(answers) };
}
async function hydratedPage(wasm) {
	const { html, answers } = await serverRendered(wasm);
	return `<!doctype html><html><head><meta charset="utf-8"></head><body>${html}${answers}<script type="module" data-rocx src="/rocx/start.js"></script></body></html>`;
}

/** The nav app's server half in Node (runtime.js's renderToString, the tree's), as navigation.test.mjs renders its documents. */
async function serverRender(tree, wasm) {
	const { Runtime } = await import(join(tree, "web", "runtime.js"));
	const server = await Runtime.load(readFileSync(wasm));
	const said = (word) => JSON.stringify({ status: 200, body: JSON.stringify(`Said: ${word}`) });
	const words = ["home", "a", "notes", ...Array.from({ length: 10 }, (_, n) => String(n)), "books", "games", "color-none", "color-red", "color-blue"];
	return (target, request) => {
		const who = /(?:^|; )who=([^;]*)/.exec(request?.headers?.cookie ?? "")?.[1] ?? "nobody";
		const answers = [[`GET /api/say/who`, "", said(`who is ${who}`)], ...words.map((word) => [`GET /api/say/${word}`, "", said(word)])];
		const rendered = server.renderToString({ path: target, answers });
		return { status: server.status, html: rendered.html };
	};
}

/** rocx-engine through the Mac runner: one process per page, driven a step at a time (`--stdin`). */
function engineTarget() {
	return {
		name: "engine",
		available: () => process.platform === "darwin" && spawnSync("cargo", ["--version"]).status === 0,
		async start() {},
		async stop() {},
		build: (page) => build(page, { mac: true }),
		async open(page, built) {
			const dir = join(built.dir, "site-engine");
			rmSync(dir, { recursive: true, force: true });
			mkdirSync(dir, { recursive: true });
			let server;
			if (page.mode === "document") {
				writeFileSync(join(dir, "nav.css"), "nav { font-size: 8px } .tall { height: 40px }");
				const render = await serverRender(reference, built.server);
				server = await listen(PORT, dir, navAnswers(render));
			} else if (page.mode === "hydrate") {
				const page_ = await hydratedPage(built.server);
				const answers = appAnswers();
				server = await listen(PORT, dir, (request, asked) => (asked.path === "/" ? { status: 200, headers: { "content-type": "text/html; charset=utf-8" }, body: page_ } : answers(request, asked)));
			} else {
				writeFileSync(join(dir, "index.html"), `<!doctype html><html><body><div id="app"></div></body></html>`);
				server = await listen(PORT, dir, appAnswers());
			}
			const log = [];
			const child = spawn(built.runner, ["--origin", server.url, "--path", "/", "--stdin"], { cwd: dir, stdio: ["pipe", "pipe", "pipe"] });
			child.stderr.on("data", (chunk) => log.push(String(chunk)));
			const reader = createInterface({ input: child.stdout });
			const queue = [];
			let waiting = null;
			let output = [];
			let exited = null;
			child.on("exit", (code, signal) => {
				exited = `the runner exited (${code ?? signal})`;
				waiting?.reject(new Error(`${exited}: ${log.join("").slice(-2000)}`));
			});
			// What the engine asked the runner to focus last (`  focus #<view>`, the shell's focus; a
			// view's id is its element's node id and 1, rocx-native's views_up).
			let focused = null;
			reader.on("line", (line) => {
				const focus = /^\s*focus #(\d+)$/.exec(line);
				if (focus) focused = Number(focus[1]) - 1;
				// The runner's notes of what the engine asked of its platform (`  call …`, `  focus #…`).
				if (line.startsWith("  ")) log.push(`${line}\n`);
				if (line === "<<done>>") {
					const done = output;
					output = [];
					waiting?.resolve(done);
					waiting = null;
				} else output.push(line);
			});
			const send = (command) =>
				new Promise((resolve, reject) => {
					if (exited) return reject(new Error(`${exited}: ${log.join("").slice(-2000)}`));
					waiting = { resolve, reject };
					child.stdin.write(`${command}\n`);
				});
			const snapshot = async () => {
				const said = await send("dom");
				const line = said.find((each) => each.startsWith("<<dom "));
				if (!line) throw new Error(`no document: ${said.join("\n")}`);
				const document = JSON.parse(line.slice(6));
				const mark = (nodes) => {
					for (const node of nodes) {
						if (node.id === focused) node.focused = true;
						mark(node.kids ?? []);
					}
				};
				if (focused !== null) mark(document);
				return document;
			};
			const settle = (ms) => send(`wait:${ms}`);
			/** The node `sel` (and `text`) finds in the engine's document now. */
			const nodeOf = async (sel, text) => {
				const tree = normalize(await snapshot(), { comments: false, skip: hostElement });
				return select(tree, sel, text ?? null)[0]?.id ?? null;
			};
			return {
				snapshot,
				errors: () => log.join("").split("\n").filter((line) => /^\[(Warn|Error)\]/.test(line)),
				settle,
				async step(step) {
					const sel = step.click ?? step.check ?? step.type ?? step.enter;
					if (sel) {
						const id = await nodeOf(sel, step.type ? null : step.text);
						if (id === null || id === undefined) return `nothing at ${sel}`;
						const kind = step.click ? "click" : step.check ? "check" : step.type ? "input" : "enter";
						const said = await send(`fire:${kind}|${id}|${step.type ? step.text.replace(/\n/g, " ") : ""}`);
						const refused = said.find((line) => line.startsWith("fire ") && line.includes("no node"));
						if (refused) return refused;
					} else if (step.back) {
						await send("back");
					}
					return null;
				},
				async close() {
					if (!exited) {
						child.stdin.write("quit\n");
						await Promise.race([new Promise((resolve) => child.on("exit", resolve)), sleep(2000)]);
						if (!exited) child.kill();
					}
					await server.close();
					if (flag("keep")) writeFileSync(join(built.dir, "engine.log"), log.join(""));
				},
			};
		},
	};
}

const TARGETS = {
	runtime: () => browserTarget("runtime"),
	"runtime-gecko": () => browserTarget("runtime-gecko", { gecko: true }),
	engine: () => engineTarget(),
	"web-engine": () => {
		return browserTarget("web-engine", { tree: webTree, engine: true, beforeScript: webFlag });
	},
};

// ---- Running and comparing ----

/** What a target is known to do otherwise, by design, left out of its comparison: on the engine
 * (a phone), a <NoHydration>'s range (it has no server render, so it shows it empty, D-063). */
const known = (target) => (target === "engine" ? "drop" : "keep");

const targets = targetNames.map((name) => {
	if (!TARGETS[name]) throw new Error(`no target ${name} (targets: ${Object.keys(TARGETS).join(", ")})`);
	return TARGETS[name]();
});
for (const target of targets) if (!target.available()) throw new Error(`target ${target.name} can't run here (no browser, cargo, or tree)`);

mkdirSync(out, { recursive: true });
writeFileSync(join(out, ".gitignore"), "*\n");
if (!flag("no-build")) {
	console.log("building: the test apps through rocx, the host");
	prepare(root);
	if (reference !== root) prepare(reference);
	if (webTree && webTree !== root && webTree !== reference) prepare(webTree);
}

const results = [];
for (const target of targets) await target.start();
try {
	for (const page of pages) {
		const steps = [{ load: true }, ...page.steps];
		const documents = {};
		const problems = {};
		for (const target of targets) {
			const started = Date.now();
			process.stdout.write(`${page.name} on ${target.name}: `);
			let session;
			try {
				const builtFile = join(out, `${page.name}-${target.name}.built.json`);
				const built = flag("no-build") && existsSync(builtFile) ? JSON.parse(readFileSync(builtFile, "utf8")) : target.build(page);
				writeFileSync(builtFile, JSON.stringify(built));
				session = await target.open(page, built);
				documents[target.name] = [];
				problems[target.name] = [];
				for (const step of steps) {
					const said = step.load ? null : await session.step(step);
					if (said) problems[target.name].push(`${describe(step)}: ${said}`);
					const ms = step.wait ?? (step.load ? Math.max(800, page.settle ?? settleMs) : (page.settle ?? settleMs));
					if (session.settle) await session.settle(ms);
					else await sleep(ms);
					documents[target.name].push(await session.snapshot());
				}
				problems[target.name].push(...session.errors().map((line) => `logged: ${line}`));
				console.log(`${steps.length} documents in ${((Date.now() - started) / 1000).toFixed(1)} s`);
			} catch (error) {
				console.log(`failed: ${error.message.split("\n")[0]}`);
				problems[target.name] = [...(problems[target.name] ?? []), `failed: ${error.message.slice(0, 4000)}`];
			} finally {
				await session?.close().catch(() => {});
			}
		}
		// Each target's documents against the first's.
		const [first, ...others] = targets.map((target) => target.name);
		const differences = [];
		for (const other of others) {
			for (const [at, step] of steps.entries()) {
				const expectedDoc = documents[first]?.[at];
				const actualDoc = documents[other]?.[at];
				if (!expectedDoc || !actualDoc) continue;
				const form = (doc, comments) => lines(normalize(doc, { comments, skip: hostElement, mask: page.mask ?? [], noHydration: known(other) }));
				const hunks = diff(form(expectedDoc, withComments), form(actualDoc, withComments));
				if (hunks.length === 0) continue;
				const markersOnly = withComments && diff(form(expectedDoc, false), form(actualDoc, false)).length === 0;
				differences.push({ target: other, step: at, did: describe(step), markersOnly, hunks });
			}
		}
		const failed = targets.filter((target) => (documents[target.name]?.length ?? 0) < steps.length).map((target) => target.name);
		results.push({ page: page.name, steps: steps.map(describe), failed, problems, differences, documents: Object.fromEntries(Object.entries(documents).map(([name, docs]) => [name, docs.map((doc) => lines(normalize(doc, { skip: hostElement, mask: page.mask ?? [] })))])) });
		const count = differences.length;
		const said = count === 0 ? "the same after every step" : `${count} step(s) differ${differences.every((each) => each.markersOnly) ? " (comments alone)" : ""}`;
		console.log(`  ${failed.length ? `${failed.join(", ")} failed; ` : ""}${failed.length && count === 0 ? "nothing compared after that" : said}`);
	}
} finally {
	for (const target of targets) await target.stop().catch(() => {});
}

// ---- The report ----

writeFileSync(join(out, "report.json"), JSON.stringify({ when: new Date().toISOString(), targets: targetNames, results }, null, 1));
const md = [];
md.push(`# Conformance: ${targetNames.join(" against ")}`, "");
md.push(`Run ${new Date().toISOString()}, ${pages.length} pages; the reference is ${targetNames[0]}. A step's settle: ${settleMs} ms. Comments ${withComments ? "compared (their labels; never a text hole's x, nor runtime.mount's app)" : "left out"}.${targetNames.includes("engine") ? " On the engine, a <NoHydration>'s range is left out of both documents (a phone has no server render: it shows it empty, by design)." : ""} Masked (timers' counts): ${pages.filter((page) => page.mask).map((page) => `${page.name} ${page.mask.join(", ")}`).join("; ") || "nothing"}.`, "");
md.push("| Page | Steps | Differ | Comments alone | Failed | Problems |", "|---|---|---|---|---|---|");
for (const result of results) {
	const differ = new Set(result.differences.map((each) => `${each.target}:${each.step}`)).size;
	const markers = result.differences.filter((each) => each.markersOnly).length;
	const problems = Object.entries(result.problems).map(([name, list]) => (list.length ? `${name}: ${list.length}` : "")).filter(Boolean).join(", ");
	md.push(`| ${result.page} | ${result.steps.length} | ${differ} | ${markers} | ${result.failed.join(", ") || "-"} | ${problems || "-"} |`);
}
md.push("");
for (const result of results) {
	if (result.differences.length === 0 && Object.values(result.problems).every((list) => list.length === 0)) continue;
	md.push(`## ${result.page}`, "");
	for (const [name, list] of Object.entries(result.problems)) for (const problem of list) md.push(`- ${name}: ${problem.split("\n")[0].slice(0, 300)}`);
	if (Object.values(result.problems).some((list) => list.length)) md.push("");
	for (const difference of result.differences) {
		md.push(`### ${result.page}, step ${difference.step} (${difference.did}), ${difference.target}${difference.markersOnly ? ": comments alone" : ""}`, "");
		for (const hunk of difference.hunks.slice(0, 6)) {
			md.push(`At line ${hunk.at}${hunk.where ? `, in ${hunk.where}` : ""}:`, "", "```diff", "expected", ...hunk.expected, "actual", ...hunk.actual, "```", "");
		}
		if (difference.hunks.length > 6) md.push(`(${difference.hunks.length - 6} more places)`, "");
	}
}
writeFileSync(report, md.join("\n"));
const total = results.reduce((sum, result) => sum + result.differences.length, 0);
console.log(`\n${total} differing step(s) over ${results.length} page(s); the report: ${report}`);
// Whatever a failed page left open (a server, a socket) doesn't keep the run from ending.
process.exit(0);
