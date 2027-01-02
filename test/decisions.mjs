// DECISIONS.md's Status lines (D-178), and the index of the entries that hold, which ARCHITECTURE.md
// keeps between two markers ("Which decisions hold"). Each entry's first paragraph is its status:
// `Current (date)`, `Changed by D-x (date: what)…` or `Superseded by D-x (date: what)`. The index
// lists every entry that is Current or Changed, by part, and nothing else.
//
// `node test/decisions.mjs --write` (`just decisions-index`) writes the index; test/decisions.test.mjs
// (`just test-rocx`) fails while it is stale, or while a status is missing or malformed.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

export const root = join(dirname(fileURLToPath(import.meta.url)), "..");
export const begin = "<!-- decisions index: written by `just decisions-index` from DECISIONS.md -->";
export const end = "<!-- end of the decisions index -->";

/** The parts of the index, in its order, and the entries each holds. An entry that holds goes in one. */
export const parts = [
	["The engine and every front end", [74, 90, 91, 112, 148, 158, 159, 164, 196, 197, 201, 205, 206, 221, 226, 228, 232, 233, 253, 254, 263, 270, 271, 273, 279, 283, 284]],
	["Components and signals (Solid 2.0)", [17, 29, 31, 36, 39, 48, 52, 53, 55, 70, 71, 83, 84, 94, 109, 145, 169, 171, 180, 181, 183, 198, 203, 208, 209, 217, 227, 231, 244, 252, 295]],
	["Navigation and forms", [18, 30, 40, 54, 86, 95, 117, 118, 119, 120, 121, 122, 124, 236, 238, 249, 264, 266, 286]],
	["Routes, endpoints and middleware", [13, 23, 37, 38, 92, 93, 100, 101, 102, 103, 106, 116, 163, 215, 246]],
	["The server", [1, 2, 6, 7, 15, 20, 21, 22, 24, 26, 27, 28, 41, 56, 57, 65, 66, 67, 68, 79, 80, 98, 113, 123, 125, 143, 151, 170, 184, 185, 186, 199, 202, 207, 212, 214, 216, 223, 225, 229, 230, 237, 239, 245, 256, 259, 260, 280, 281, 285]],
	["Databases", [16, 45, 46, 49, 58, 76, 96, 105, 242, 250]],
	["Plugins", [25, 33, 50, 51, 167, 168, 177]],
	["The packages", [4, 8, 9, 10, 12, 34, 35, 43, 47, 72, 77, 81, 82, 85, 89, 97, 126, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 146, 147, 149, 152, 153, 175, 176, 182, 193, 195, 204, 210, 211, 213, 235, 243, 247, 251, 257, 261, 287, 290, 292, 293]],
	["rocx, the build, the tests and these docs", [42, 44, 62, 64, 69, 73, 75, 78, 99, 104, 107, 108, 111, 115, 157, 166, 172, 174, 178, 179, 187, 188, 189, 190, 194, 200, 218, 219, 220, 222, 224, 234, 240, 241, 248, 255, 258, 262, 265, 274, 288, 289, 291]],
	["Phones", [63, 137, 138, 139, 140, 141, 142, 144, 150, 154, 155, 156, 160, 161, 162, 165, 267, 268, 269, 272, 275, 276, 277, 278, 282, 296]],
];

const id = (n) => `D-${String(n).padStart(3, "0")}`;
const list = (xs) => (xs.length === 1 ? xs[0] : `${xs.slice(0, -1).join(", ")} and ${xs.at(-1)}`);

/**
 * Every entry of DECISIONS.md: its number, title, status (`Current`, `Changed`, `Superseded`, or
 * null when its first paragraph isn't one), the entries its status names, and its problems.
 */
export const entries = (text) =>
	text
		.split(/^(?=## D-\d+ )/m)
		.slice(1)
		.map((body) => {
			const [heading, ...rest] = body.split("\n");
			const [, number, title] = heading.match(/^## D-(\d+) (.*)$/);
			const paragraphs = rest.join("\n").trim().split(/\n\n+/);
			const first = paragraphs[0].replace(/\n/g, " ");
			const problems = [];
			const statuses = paragraphs.filter((p) => p.startsWith("**Status.**")).length;
			if (statuses !== 1) problems.push(`has ${statuses} Status lines, not one`);
			let status = null;
			let by = [];
			const shape = first.match(/^\*\*Status\.\*\* (?:(Current) \(\d{4}-\d\d-\d\d\)\.|(Changed|Superseded) by (D-\d{3} \(.*)\.)$/);
			if (!shape) problems.push("doesn't open with a Status line in one of its three shapes (DECISIONS.md's preamble)");
			else if (shape[1]) status = "Current";
			else {
				status = shape[2];
				by = [...shape[3].matchAll(/\bD-(\d{3}) \(\d{4}-\d\d-\d\d\b/g)].map((m) => Number(m[1]));
				if (by.length === 0) problems.push(`is ${status} by no D-x (date…)`);
				if (status === "Superseded" && by.length !== 1) problems.push("is superseded by more than one entry");
			}
			return { number: Number(number), title, status, by, problems };
		});

/** What is wrong with DECISIONS.md's statuses: each entry's own, and what they name. */
export const problems = (all) => {
	const found = all.flatMap((e) => e.problems.map((p) => `${id(e.number)} ${p}`));
	const byNumber = new Map(all.map((e) => [e.number, e]));
	for (const e of all) {
		for (const n of e.by) {
			const other = byNumber.get(n);
			if (!other) found.push(`${id(e.number)} names ${id(n)}, which isn't an entry`);
			else if (n === e.number) found.push(`${id(e.number)} names itself`);
			else if (e.status === "Superseded" && other.status === "Superseded")
				found.push(`${id(e.number)} is superseded by ${id(n)}, which is superseded too: name the entry that holds`);
		}
	}
	const placed = parts.flatMap(([, numbers]) => numbers);
	for (const e of all) {
		const times = placed.filter((n) => n === e.number).length;
		if (e.status !== "Superseded" && e.status !== null && times === 0)
			found.push(`${id(e.number)} holds but is in no part of the index: add it to one in test/decisions.mjs`);
		if (e.status === "Superseded" && times > 0) found.push(`${id(e.number)} is superseded: take it out of test/decisions.mjs's parts`);
		if (times > 1) found.push(`${id(e.number)} is in more than one part of the index`);
	}
	for (const n of placed) if (!byNumber.has(n)) found.push(`test/decisions.mjs's parts name ${id(n)}, which isn't an entry`);
	return found;
};

/** The index: a part a heading, an entry that holds a line, by number. */
export const index = (all) => {
	const byNumber = new Map(all.map((e) => [e.number, e]));
	return parts
		.map(([name, numbers]) => {
			const lines = numbers
				.map((n) => byNumber.get(n))
				.filter((e) => e && e.status !== "Superseded")
				.sort((a, b) => a.number - b.number)
				.map((e) => `- ${id(e.number)} ${e.title}${e.status === "Changed" ? ` (changed by ${list(e.by.map(id))})` : ""}`);
			return `### ${name}\n\n${lines.join("\n")}\n`;
		})
		.join("\n");
};

/** ARCHITECTURE.md with `generated` between its markers. */
export const withIndex = (architecture, generated) => {
	const start = architecture.indexOf(begin);
	const stop = architecture.indexOf(end);
	if (start < 0 || stop < start) throw new Error(`ARCHITECTURE.md has no "${begin}" … "${end}"`);
	return `${architecture.slice(0, start + begin.length)}\n\n${generated}\n${architecture.slice(stop)}`;
};

if (process.argv[1] === fileURLToPath(import.meta.url)) {
	const all = entries(readFileSync(join(root, "DECISIONS.md"), "utf8"));
	const wrong = problems(all);
	if (wrong.length > 0) {
		console.error(wrong.join("\n"));
		process.exit(1);
	}
	const path = join(root, "ARCHITECTURE.md");
	const before = readFileSync(path, "utf8");
	const after = withIndex(before, index(all));
	if (process.argv.includes("--write")) {
		if (after !== before) writeFileSync(path, after);
		console.log(after === before ? "ARCHITECTURE.md's index is current" : "ARCHITECTURE.md's index written");
	} else if (after !== before) {
		console.error("ARCHITECTURE.md's index is stale: just decisions-index");
		process.exit(1);
	}
}
