#!/usr/bin/env node
// Each compiler bug's repro (test/compiler-bugs/<bug>/repro.sh) run with two compilers, the fork rocx
// builds with (the pin: `.tools/roc-active`, or --pin) and another (--with: upstream's newest nightly,
// as `just compiler-bugs [tag]` gives it), and what each said compared, times, scratch paths and
// ports aside. Said the same as the pin: that compiler does what the fork does, so a bug the fork fixes
// is fixed there too (the fork's fix can go once the pin moves there), and an open one (the README's
// table says **open:**) is still there. Said otherwise: it still has the bug, or does something else
// (each difference's two outputs follow the table). The table goes to stdout and, in CI, the job's
// summary. It exits 0 whatever it finds: it reports, it doesn't check.
//
//   node test/compiler-bugs/compare.mjs --with <roc> [--pin <roc>] [--label <name>] [bug …]
//
// The server repros (`*-opt-speed`) build on server/platform, whose host must be built (`just
// server-host`); a compiler whose glue differs from the pin's may fail them for that alone.
import { spawnSync } from "node:child_process";
import { appendFileSync, existsSync, readdirSync, readFileSync, realpathSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..", "..");
const args = process.argv.slice(2);
const option = (name) => {
	const at = args.indexOf(`--${name}`);
	return at >= 0 ? args[at + 1] : undefined;
};
const named = args.filter((arg, i) => !arg.startsWith("--") && !args[i - 1]?.startsWith("--"));
const other = option("with");
if (!other) throw new Error("--with <roc>: the compiler to compare with the pin");
const pin = option("pin") ?? realpathSync(join(root, ".tools", "roc-active"));
const label = option("label") ?? other;

/** What README.md's table says of each bug: its line "in short", and whether it is open. */
const told = new Map();
for (const line of readFileSync(join(here, "README.md"), "utf8").split("\n")) {
	const row = /^\| \[([\w-]+)\]\([\w-]+\/\) \| (.*?) \|/.exec(line);
	if (row) told.set(row[1], { short: row[2], open: row[2].startsWith("**open:**") });
}

const bugs = readdirSync(here)
	.filter((name) => existsSync(join(here, name, "repro.sh")))
	.filter((name) => named.length === 0 || named.includes(name))
	.sort();

/** What a repro says, with what changes from run to run, or from compiler to compiler, taken out:
 * the compiler's version (a repro may print it first), times, scratch paths, ports, ids. */
const normal = (text) =>
	text
		.replace(/^Roc compiler version .*$/gm, "Roc compiler version <version>")
		.replace(/\b\d+(\.\d+)?\s?(ms|µs|ns|s|m)\b/g, "<time>")
		.replace(/<time>(\s<time>)+/g, "<time>")
		.replace(/(\/private)?\/(tmp|var\/folders)\/[^\s:'")]+/g, "<tmp>")
		.replace(/127\.0\.0\.1:\d+/g, "127.0.0.1:<port>")
		.replace(/\bpid \d+\b/gi, "pid <n>")
		.trimEnd();

/** One repro with one compiler: what it said (normalized), and how it ended. */
function run(bug, roc) {
	const ran = spawnSync(join(here, bug, "repro.sh"), [], { cwd: join(here, bug), env: { ...process.env, ROC: roc }, encoding: "utf8", timeout: 20 * 60_000, maxBuffer: 1 << 26 });
	const said = `${ran.stdout ?? ""}${ran.stderr ?? ""}`;
	return { said: normal(said), ended: ran.error ? `didn't end: ${ran.error.message}` : `exit ${ran.status ?? ran.signal}` };
}

/** A repro that shows its bug only with the compiler built as wasm (its repro.sh reads ROC_WASM): a
 * native compiler passes it either way, so two native compilers saying the same proves nothing. */
const wasmOnly = (bug) => readFileSync(join(here, bug, "repro.sh"), "utf8").includes("ROC_WASM");

const version = (roc) => spawnSync(roc, ["version"], { encoding: "utf8" }).stdout?.trim() ?? "?";
const rows = [];
const details = [];
for (const bug of bugs) {
	process.stderr.write(`${bug}…\n`);
	if (wasmOnly(bug)) {
		rows.push(`| ${bug} | ${told.get(bug)?.short ?? ""} | not compared: it shows only with each compiler built as wasm |`);
		continue;
	}
	const ours = run(bug, pin);
	const theirs = run(bug, other);
	const same = ours.said === theirs.said;
	const open = told.get(bug)?.open ?? false;
	const verdict = same ? (open ? "same as the pin: both still have it" : "**same as the pin: fixed there too**") : open ? "differs from the pin (the pin has it too: look)" : "differs: still needs the fork";
	rows.push(`| ${bug} | ${told.get(bug)?.short ?? ""} | ${verdict} |`);
	if (!same) details.push(`<details><summary>${bug}</summary>\n\nThe pin:\n\n\`\`\`\n${ours.said}\n\`\`\`\n\n${label}:\n\n\`\`\`\n${theirs.said}\n\`\`\`\n\n</details>\n`);
}
const fixed = rows.filter((row) => row.includes("fixed there too")).length;
const report = [
	`### Compiler bugs: ${label} against the pin`,
	"",
	`The pin: ${version(pin)}. The other: ${version(other)}. ${fixed} of ${bugs.length} said the same as the pin with a fix the fork has: those fixes are upstream.`,
	"",
	"| bug | in short | the other compiler |",
	"|---|---|---|",
	...rows,
	"",
	...details,
].join("\n");
console.log(report);
if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${report}\n`);
