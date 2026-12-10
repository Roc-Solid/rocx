#!/usr/bin/env node
// The transpiler's corpus, and what `rocx generate` writes for two apps: recorded beside their
// sources, and checked against what this tree's rocx writes now, as test/conformance does for pages.
// `just test-rocx` checks both. A change to what rocx writes records them again (`--record`), and
// the diff of the recorded files is the change, reviewed.
//
// test/transpile/: each case a .rocx file, transpiled as rocx build transpiles one: its module path
// is its path here without .rocx (`holes/if`), and its file, as problems name it, that path with
// .rocx. Beside it, what rocx makes of it:
//   <case>.roc           the server's copy, what the transpiler writes for it
//   <case>.error         or the problem it refuses the file with: file:line:column: reason
//   <case>.client.roc    the browser's copy (a <NoHydration>'s children gone), where it differs
//   <case>.module.json   what else the transpiler says of the file (Transpile.Module: its
//                        <NoHydration>s, its <style>s scoped, its stories, its warnings, the props
//                        a body reads once, the match arms' names given to props), where it says
//                        anything
//   <case>.retired       what rocx check says the file still uses that is gone (Retired.roc), at
//                        its lines, where it says anything
// A case's options (Transpile.Options: `dev`, `release`, `views`, `contexts`) are its
// <case>.options.json, which is written by hand. Of every case's copies this also checks what holds
// of every file rocx writes: it has no more lines than the case (line N of the copy is line N of
// the case), and no part's mark (D-201) is left in it.
//
// test/generate/<app>/: what `rocx generate <app> --client client` writes in Generated/ (Root,
// Routes, Api, the route modules, a mounted tree's), and in the browser's copy's Generated/ where a
// file differs from the server's (client/Generated/), for test/e2e/app (`e2e`) and for
// templates/app as `rocx new --db sqlite` makes it (`template`). Left out: the copies of packages'
// components (Generated/<package>/), which are the transpiler's on the package's own files, so that
// a package's change isn't one of these apps'. The build's id (D-040), which hashes the platform's
// and the packages' files, is recorded as "<build>".
//
//   node test/corpus.mjs [--check]                # every case and app: the differences, exit 1 on one
//   node test/corpus.mjs --record                 # what rocx writes now is recorded: review the diff
//   node test/corpus.mjs --record holes/ e2e      # those alone: a case, a folder of cases, an app
//   just corpus [args]
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { RocxError, retiredProblems, transpileModule } from "../rocx-cli/rocx.mjs";
import { rocxBinary } from "./repo.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const casesDir = join(root, "test", "transpile");
const appsDir = join(root, "test", "generate");

/** What rocx writes for a case, by the suffix of the file it is recorded in. */
const OUTPUTS = [".roc", ".error", ".client.roc", ".module.json", ".retired"];
const OPTIONS = ".options.json";

/** The apps whose Generated/ is recorded, each made in `scratch` as its tests make it: the folder made. */
const APPS = {
	// A copy beside the app, so that its header's paths (../../../packages/…) still hold.
	e2e: () => {
		const dir = mkdtempSync(join(root, "test", "e2e", "run-"));
		cpSync(join(root, "test", "e2e", "app"), dir, { recursive: true });
		return { dir, scratch: dir };
	},
	template: () => {
		const scratch = mkdtempSync(join(tmpdir(), "rocx-corpus-"));
		const dir = join(scratch, "acme");
		rocx("new", dir, "--db", "sqlite");
		return { dir, scratch };
	},
};

// ---- Options ----

const argv = process.argv.slice(2);
const unknown = argv.filter((arg) => arg.startsWith("--") && arg !== "--record" && arg !== "--check");
if (unknown.length > 0) fail(`node test/corpus.mjs: no option ${unknown.join(", ")} (--check, --record)`);
const record = argv.includes("--record");
if (record && argv.includes("--check")) fail("node test/corpus.mjs: --check or --record, not both");
const asked = argv.filter((arg) => !arg.startsWith("--"));

const allCases = casesIn(casesDir);
const chosen = (name) => asked.length === 0 || asked.some((each) => name === each || (each.endsWith("/") && name.startsWith(each)));
const cases = allCases.filter(chosen);
const apps = Object.keys(APPS).filter((name) => asked.length === 0 || asked.includes(name));
const matched = asked.filter((each) => !allCases.some((name) => name === each || (each.endsWith("/") && name.startsWith(each))) && !(each in APPS));
if (matched.length > 0) fail(`node test/corpus.mjs: no case or app ${matched.join(", ")} (the apps: ${Object.keys(APPS).join(", ")})`);

// ---- Cases ----

/** Every case under `dir`: its path there without .rocx, in order. */
function casesIn(dir, prefix = "") {
	return readdirSync(dir, { withFileTypes: true })
		.sort((a, b) => (a.name < b.name ? -1 : 1))
		.flatMap((entry) => (entry.isDirectory() ? casesIn(join(dir, entry.name), `${prefix}${entry.name}/`) : entry.name.endsWith(".rocx") ? [`${prefix}${entry.name.slice(0, -".rocx".length)}`] : []));
}

/** The files in `dir` (in its folders too) that aren't a case or a case's: each one whose case is gone. */
function strays(dir, prefix = "") {
	return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
		if (entry.isDirectory()) return strays(join(dir, entry.name), `${prefix}${entry.name}/`);
		const name = `${prefix}${entry.name}`;
		if (name.endsWith(".rocx")) return [];
		// The longest suffix first: a case's .client.roc ends with .roc too.
		const suffix = [...OUTPUTS, OPTIONS].sort((a, b) => b.length - a.length).find((each) => name.endsWith(each));
		return suffix && allCases.includes(name.slice(0, -suffix.length)) ? [] : [name];
	});
}

/** A case's code with its closing note (`# rocx: generated from …`) left out, and no line break at its end. */
const body = (code) => code.replace(/\n\n# rocx: generated from[^\n]*\n$/, "");
const lineCount = (text) => text.replace(/\n+$/, "").split("\n").length;

/** What doesn't hold of a copy rocx wrote (`which`) of `source`, that holds of every file it writes:
 * its lines are the case's (fewer where the case's last lines are a stylesheet, which rocx blanks,
 * and the blank lines at a file's end go). */
function broken(which, source, code) {
	const problems = [];
	if (lineCount(body(code)) > lineCount(source)) problems.push(`${which} has ${lineCount(body(code))} lines before its closing note, more than the case's ${lineCount(source)}: line N there is no longer line N here`);
	if (/[\u0001-\u0004]/.test(code)) problems.push(`${which} has a part's mark (D-201) left in it`);
	return problems;
}

/** What the transpiler says of a file besides its code (each field of `Transpile.Module` but `code`,
 * in the order `rocx internal` gives them) where it says anything: the JSON recorded. Every field is
 * taken, so a fact added to the module is recorded, and shows up in the corpus, with no change here. */
function factsOf(made) {
	const telling = (value) => value !== 0 && value !== false && value !== null && value !== "" && !(Array.isArray(value) && value.length === 0);
	const facts = Object.fromEntries(Object.entries(made).filter(([key, value]) => key !== "code" && telling(value)));
	return Object.keys(facts).length > 0 ? `${JSON.stringify(facts, null, "\t")}\n` : null;
}

/** What rocx writes now for case `name`: each output's text by its suffix (null where it writes
 * none), and what doesn't hold of it that should. */
function transpiled(name) {
	const source = readFileSync(join(casesDir, `${name}.rocx`), "utf8");
	const optionsFile = join(casesDir, `${name}${OPTIONS}`);
	const options = { ...(existsSync(optionsFile) ? JSON.parse(readFileSync(optionsFile, "utf8")) : {}), module: name };
	const file = `${name}.rocx`;
	const out = Object.fromEntries(OUTPUTS.map((suffix) => [suffix, null]));
	const problems = [];
	try {
		const server = transpileModule(source, file, options);
		out[".roc"] = server.code;
		problems.push(...broken("the server's copy", source, server.code));
		const client = transpileModule(source, file, { ...options, client: true });
		if (client.code !== server.code) {
			out[".client.roc"] = client.code;
			problems.push(...broken("the browser's copy", source, client.code));
		}
		out[".module.json"] = factsOf(server);
	} catch (error) {
		// Anything but a problem in the file (a crash) is rocx's bug: never recorded.
		if (!(error instanceof RocxError)) problems.push(`rocx failed on it: ${error.message}`);
		else out[".error"] = `${error.file}:${error.line}:${error.column}: ${error.reason}\n`;
	}
	const retired = retiredProblems(source, true);
	if (retired.length > 0) out[".retired"] = retired.map((each) => `${file}:${each.line}: ${each.said}\n`).join("");
	return { out, problems };
}

/** What is recorded for case `name`, by suffix, as `transpiled` answers. */
function recordedCase(name) {
	return Object.fromEntries(OUTPUTS.map((suffix) => [suffix, readOr(join(casesDir, `${name}${suffix}`))]));
}

// ---- Apps ----

/** rocx with `args`; what it said, after checking that it exited 0. */
function rocx(...args) {
	const ran = spawnSync(rocxBinary(), args, { encoding: "utf8", maxBuffer: 1 << 28 });
	if (ran.status !== 0) throw new Error(`rocx ${args.join(" ")} failed (${ran.status ?? ran.signal}):\n${ran.stdout}${ran.stderr}`);
	return ran.stdout;
}

/** The files under `dir` (its folders' too), by their paths there: their text. */
function filesUnder(dir, prefix = "") {
	if (!existsSync(dir)) return new Map();
	return new Map(
		readdirSync(dir, { withFileTypes: true })
			.sort((a, b) => (a.name < b.name ? -1 : 1))
			.flatMap((entry) => (entry.isDirectory() ? [...filesUnder(join(dir, entry.name), `${prefix}${entry.name}/`)] : [[`${prefix}${entry.name}`, readFileSync(join(dir, entry.name), "utf8")]])),
	);
}

/** Generated/'s text as recorded: the build's id, which hashes the platform's files, masked. */
const masked = (text) => text.replace(/^(\tbuild = )"[0-9a-f]{8}"$/gm, '$1"<build>"');

/** Generated/'s files under `dir` but the packages' components' copies (Generated/<package>/: a
 * package's name is lower case, a mounted tree's folder capitalised). */
const ownGenerated = (dir) => new Map([...filesUnder(dir)].filter(([path]) => !/^[a-z]/.test(path) || !path.includes("/")));

/** What `rocx generate --client client` writes now for app `name`: Generated/'s files, and the
 * browser's copy's that differ, by their paths in the record. */
function generated(name) {
	const { dir, scratch } = APPS[name]();
	try {
		rocx("generate", dir, "--client", join(dir, "client"));
		const server = ownGenerated(join(dir, "Generated"));
		const out = new Map([...server].map(([path, text]) => [`Generated/${path}`, masked(text)]));
		for (const [path, text] of ownGenerated(join(dir, "client", "Generated"))) {
			if (server.get(path) !== text) out.set(`client/Generated/${path}`, masked(text));
		}
		return out;
	} finally {
		rmSync(scratch, { recursive: true, force: true });
	}
}

// ---- Comparing, recording ----

function readOr(path) {
	return existsSync(path) ? readFileSync(path, "utf8") : null;
}

/** How `now` differs from `recorded` (either null for no file), as lines to print; [] for no difference. */
function difference(what, recorded, now) {
	if (recorded === now) return [];
	if (recorded === null) return [`${what}: not recorded; rocx writes it now`];
	if (now === null) return [`${what}: recorded, but rocx no longer writes it`];
	const [a, b] = [recorded.split("\n"), now.split("\n")];
	let start = 0;
	while (start < a.length && start < b.length && a[start] === b[start]) start++;
	let end = 0;
	while (end < a.length - start && end < b.length - start && a[a.length - 1 - end] === b[b.length - 1 - end]) end++;
	const shown = (lines, sign) => [...lines.slice(0, 12).map((line) => `  ${sign} ${line}`), ...(lines.length > 12 ? [`    (${lines.length - 12} lines more)`] : [])];
	return [`${what}: differs at line ${start + 1}`, ...shown(a.slice(start, a.length - end), "-"), ...shown(b.slice(start, b.length - end), "+")];
}

function write(path, text) {
	if (text === null) {
		rmSync(path, { force: true });
		return;
	}
	mkdirSync(dirname(path), { recursive: true });
	writeFileSync(path, text);
}

function fail(message) {
	console.error(message);
	process.exit(2);
}

const said = [];
let differing = 0;
let refused = 0;

for (const name of cases) {
	const { out, problems } = transpiled(name);
	if (problems.length > 0) {
		// What should hold of every file doesn't: never recorded, whatever the record says.
		said.push(...problems.map((problem) => `test/transpile/${name}.rocx: ${problem}`));
		refused++;
		continue;
	}
	const recorded = recordedCase(name);
	const lines = OUTPUTS.flatMap((suffix) => difference(`test/transpile/${name}${suffix}`, recorded[suffix], out[suffix]));
	if (lines.length === 0) continue;
	differing++;
	if (record) {
		for (const suffix of OUTPUTS) write(join(casesDir, `${name}${suffix}`), out[suffix]);
		said.push(`recorded test/transpile/${name}`);
	} else {
		said.push(...lines);
	}
}

// A recorded file whose case is gone: removed when everything is recorded, else a difference.
for (const stray of asked.length === 0 ? strays(casesDir) : []) {
	differing++;
	if (record) {
		rmSync(join(casesDir, stray));
		said.push(`removed test/transpile/${stray}: its case is gone`);
	} else {
		said.push(`test/transpile/${stray}: no case (test/transpile/<case>.rocx) is its`);
	}
}

for (const name of apps) {
	const now = generated(name);
	const dir = join(appsDir, name);
	const recorded = filesUnder(dir);
	const paths = [...new Set([...recorded.keys(), ...now.keys()])].sort();
	const lines = paths.flatMap((path) => difference(`test/generate/${name}/${path}`, recorded.get(path) ?? null, now.get(path) ?? null));
	if (lines.length === 0) continue;
	differing++;
	if (record) {
		rmSync(dir, { recursive: true, force: true });
		for (const [path, text] of now) write(join(dir, path), text);
		said.push(`recorded test/generate/${name}`);
	} else {
		said.push(...lines);
	}
}

for (const line of said) console.log(line);
const checked = `${cases.length} ${cases.length === 1 ? "case" : "cases"} and ${apps.length} ${apps.length === 1 ? "app" : "apps"}`;
if (record) {
	console.log(`${checked}: ${differing} recorded again${refused > 0 ? `, ${refused} not (above: what doesn't hold of them)` : ""}; review the diff`);
} else {
	const total = differing + refused;
	console.log(total === 0 ? `${checked}: as recorded` : `${checked}: ${total} not as recorded (above); \`just corpus --record <case or app>\` records what rocx writes now, then review its diff`);
}
process.exit(refused > 0 || (!record && differing > 0) ? 1 : 0);
