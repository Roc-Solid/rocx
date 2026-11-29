// The conformance suite's reference: each page's documents, after loading and after each step, as
// recorded (test/conformance/reference/<page>.txt), in the common form (normalize.mjs's `lines`:
// comments kept, a <NoHydration>'s range kept, the page's masks applied). The suite compares every
// target with it (run.mjs's `recorded` target) instead of running the reference itself.
//
// The pages that web/runtime.js still rendered (from master's last commit before D-158, c3ac2a0)
// were recorded from it, so the engine is held to what the browser did before it. A page changed
// since, or a difference decided to be the engine's way, is recorded again from a target that runs
// today (`--record --pages <page> --targets web-engine`), and its diff reviewed as the change it is.
// A target that differs from the others by design (the phone's engine, on a page the browser renders
// from the server's document) has a reference of its own, `<page>@<target>.txt` (`--record-own`),
// which says why in its first line.
//
// A file: a first line saying where it came from, then a `## <step>` line before each document.
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const dir = join(dirname(fileURLToPath(import.meta.url)), "reference");

const fileOf = (page, target) => join(dir, target ? `${page}@${target}.txt` : `${page}.txt`);

/** `page`'s reference (`target`'s own, if named), `{ from, steps: [{ did, lines }] }`, or null when
 * none was recorded. */
export function readReference(page, target = null) {
	const file = fileOf(page, target);
	if (!existsSync(file)) return null;
	const [first, ...rest] = readFileSync(file, "utf8").split("\n");
	const steps = [];
	for (const line of rest) {
		if (line.startsWith("## ")) steps.push({ did: line.slice(3), lines: [] });
		else if (line !== "" || steps.at(-1)?.lines.length) steps.at(-1)?.lines.push(line);
	}
	for (const step of steps) while (step.lines.at(-1) === "") step.lines.pop();
	return { from: first.replace(/^# Recorded from /, ""), steps };
}

/** Writes `page`'s reference (`target`'s own, if named): `{ from, steps: [{ did, lines }] }`. */
export function writeReference(page, { from, steps }, target = null) {
	mkdirSync(dir, { recursive: true });
	const text = [`# Recorded from ${from}`, ...steps.flatMap(({ did, lines }) => [`## ${did}`, ...lines])].join("\n");
	writeFileSync(fileOf(page, target), `${text}\n`);
}

const depth = (line) => line.length - line.trimStart().length;
const isComment = (line) => /^\s*<!--.*-->$/.test(line);
const isText = (line) => /^\s*"/.test(line);

/**
 * Recorded lines in the form a comparison takes (normalize.mjs's options, on lines): `comments:
 * false` leaves the comments out, `noHydration: "drop"` a <NoHydration>'s range (its markers and
 * what is in it), and the texts either side of what went are joined, as `normalize` joins them.
 */
export function reduce(lines, { comments = true, noHydration = "keep" } = {}) {
	const out = [];
	let hidden = null;
	for (const line of lines) {
		const at = depth(line);
		if (hidden !== null) {
			if (at === hidden && line.trim() === "<!--/nohydration-->") hidden = null;
			continue;
		}
		if (noHydration === "drop" && /^<!--nohydration(:[^>]*)?-->$/.test(line.trim())) {
			hidden = at;
			continue;
		}
		if (!comments && isComment(line)) continue;
		const last = out.at(-1);
		if (last !== undefined && isText(line) && isText(last) && depth(last) === at) {
			out[out.length - 1] = `${" ".repeat(at)}${JSON.stringify(JSON.parse(last.trim()) + JSON.parse(line.trim()))}`;
			continue;
		}
		out.push(line);
	}
	return out;
}
