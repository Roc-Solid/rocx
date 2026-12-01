// `rocx release-notes` (rocx-cli/Notes.roc, D-187): a release's notes, made from what changed between
// two commits: what an app may still have that rocx refuses now, with what to write instead, the
// decisions made, and how to install it. The range is pinned at both ends, v2026.11.29 (the first
// release) and a later commit of master, so what it writes is fixed:
// test/release-notes/v2026.11.29..07dd335.md, which a change to the notes' shape writes again
// (ROCX_RECORD=1 node --test test/release-notes.test.mjs; read its diff). What is gone is read from
// rocx's own messages as each commit has them, so a test also holds today's Retired.roc to it: every
// message it has that the first release didn't is in the notes up to HEAD.
//
// Needs the repository's history and its tags: CI's checkout has them (fetch-depth: 0); a clone
// without them skips, saying so, but not in CI, where they must be there.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { root, rocxBinary } from "../server/build.mjs";

const FROM = "v2026.11.29";
const TO = "07dd335144a60e7c61d9f89c1b105066dfc3b7d5";
const expected = join(root, "test", "release-notes", "v2026.11.29..07dd335.md");

const has = (ref) => spawnSync("git", ["cat-file", "-e", `${ref}^{commit}`], { cwd: root }).status === 0;
const missing = [FROM, TO].filter((ref) => !has(ref));
const skip = missing.length > 0 && !process.env.CI && `this clone has no ${missing.join(" and no ")} (git fetch --tags, or a clone with its history)`;

/** Stands in for an interpolation in a message read from Retired.roc. */
const HOLE = "\u0000";

/** `line` with each `${…}` inside a string literal replaced by HOLE, its inner strings and braces
 * skipped, so the literals around it read as one string. */
function interpolationsOut(line) {
	let out = "";
	let inString = false;
	for (let i = 0; i < line.length; i++) {
		const c = line[i];
		if (inString && c === "\\") { out += c + (line[i + 1] ?? ""); i++; continue; }
		if (c === '"') { inString = !inString; out += c; continue; }
		if (inString && c === "$" && line[i + 1] === "{") {
			let depth = 0;
			let quoted = false;
			for (i += 1; i < line.length; i++) {
				const d = line[i];
				if (quoted) { if (d === "\\") i++; else if (d === '"') quoted = false; continue; }
				if (d === '"') quoted = true;
				else if (d === "{") depth++;
				else if (d === "}" && --depth === 0) break;
			}
			out += HOLE;
			continue;
		}
		out += c;
	}
	return out;
}

/** Whether `parts` are in `line`, in order. */
function inOrder(line, parts) {
	let at = 0;
	for (const part of parts) {
		const found = line.indexOf(part, at);
		if (found < 0) return false;
		at = found + part.length;
	}
	return true;
}

const notes = (...args) => spawnSync(rocxBinary(), ["release-notes", ...args], { cwd: root, encoding: "utf8" });

/** The sentence every release's notes start with, and all they said before D-187. */
const installing = (version) =>
	`Roc Solid's rocx ${version}. Install: \`curl -fsSL https://github.com/Roc-Solid/rocx/releases/latest/download/install.sh | sh\` (this version: \`| sh -s -- ${version}\`). The archives' SHA-256s are in SHA256SUMS and in install.sh.`;

/** A message as the notes' Markdown writes it: each character Markdown reads as markup escaped. */
const markdown = (text) => text.replace(/[\\`*_[\]<>&|~@#]/g, (c) => `\\${c}`);

test("a release's notes, from the range pinned at both ends: how to install it, what is gone with what to write instead, the decisions made", { skip }, () => {
	const ran = notes("--version", "2026.12.01", "--from", FROM, "--to", TO);
	assert.equal(ran.status, 0, ran.stderr);
	if (process.env.ROCX_RECORD) writeFileSync(expected, ran.stdout);
	assert.equal(ran.stdout, readFileSync(expected, "utf8"));
	const [first, , since] = ran.stdout.split("\n");
	assert.equal(first, installing("2026.12.01"));
	assert.match(since, /^What changed in the 114 commits after 2026\.11\.29 \(\[the commits\]\(https:\/\/github\.com\/Roc-Solid\/rocx\/compare\/v2026\.11\.29\.\.\.07dd335144a60e7c61d9f89c1b105066dfc3b7d5\)\)\./);
	// A message is the app's guide: Retired.roc's, the transpiler's and the commands that went.
	assert.ok(ran.stdout.includes("\n- Log.line! is gone (D-170): Log.info!(message, {})\n"));
	assert.ok(ran.stdout.includes("\n- ‹name›?= is gone: write ‹name›={…}, which is there while a Bool is true"), "the transpiler's, a name in it as its name");
	assert.ok(ran.stdout.includes("\n- rocx lint is gone: rocx check \\<dir\\> refuses Html.source\\_text"), "a command that went, its markup escaped");
	// The decisions made in the range, each at its line of DECISIONS.md at the newer commit.
	const decisions = [...ran.stdout.matchAll(/^- \[(D-\d+)\]\(https:\/\/github\.com\/Roc-Solid\/rocx\/blob\/07dd335144a60e7c61d9f89c1b105066dfc3b7d5\/DECISIONS\.md\?plain=1#L(\d+)\) /gm)];
	assert.deepEqual(decisions.map(([, id]) => id), ["D-166", "D-167", "D-168", "D-169", "D-170", "D-171", "D-172", "D-174", "D-175", "D-176", "D-177", "D-178", "D-179", "D-180", "D-181", "D-182", "D-183", "D-184", "D-185", "D-186"]);
	const file = spawnSync("git", ["show", `${TO}:DECISIONS.md`], { cwd: root, encoding: "utf8", maxBuffer: 1 << 26 }).stdout.split("\n");
	for (const [, id, line] of decisions) assert.ok(file[Number(line) - 1].startsWith(`## ${id} `), `${id}'s link is its heading's line`);
	// The same again: nothing in it depends on when, or where, it ran.
	assert.equal(notes("--version", "2026.12.01", "--from", FROM, "--to", TO).stdout, ran.stdout);
});

test("up to HEAD: every message today's Retired.roc has (a rule's, which cites a decision) that the first release didn't is in the notes", { skip }, () => {
	const ran = notes("--version", "2026.12.31", "--from", FROM, "--to", "HEAD");
	assert.equal(ran.status, 0, ran.stderr);
	const messages = readFileSync(join(root, "rocx-cli", "Retired.roc"), "utf8")
		.split("\n")
		.filter((line) => !/^\s*(expect|#)/.test(line))
		.map(interpolationsOut)
		.flatMap((line) => [...line.matchAll(/(?:(\w+)\s*:\s*)?"((?:[^"\\]|\\.)*)"/g)].map(([, label, text]) => ({ label, text: text.replace(/\\(.)/g, "$1") })))
		// Its rules' messages, not what its list of refusals raised elsewhere says of each (D-188).
		.filter(({ label, text }) => /\(D-\d/.test(text) && !["what", "refused", "file", "since"].includes(label))
		.map(({ text }) => text);
	assert.ok(messages.length > 0, "Retired.roc's messages, as this test reads them");
	const lines = ran.stdout.split("\n");
	for (const message of messages) {
		// A message made with interpolations is in the notes with each one written as a stand-in
		// (… or ‹name›): its text between them is, in order, on one line.
		const parts = message.split(HOLE).map(markdown);
		const found = parts.length === 1 ? lines.includes(`- ${parts[0]}`) : lines.some((line) => line.startsWith("- ") && inOrder(line, parts));
		assert.ok(found, `in the notes: ${message}`);
	}
});

test("with no release before it (an empty --from: the first), the sentence that says how to install it, alone", () => {
	const ran = notes("--version", "2026.12.05", "--from", "");
	assert.equal(ran.status, 0, ran.stderr);
	assert.equal(ran.stdout, `${installing("2026.12.05")}\n`);
});

test("--to a release's tag: the version is the tag's, and the links name the tag", { skip }, () => {
	const ran = notes("--from", `${FROM}~3`, "--to", FROM);
	assert.equal(ran.status, 0, ran.stderr);
	assert.equal(ran.stdout.split("\n")[0], installing("2026.11.29"));
	assert.match(ran.stdout, /^What changed in the 3 commits after [0-9a-f]{10} \(\[the commits\]\(https:\/\/github\.com\/Roc-Solid\/rocx\/compare\/[0-9a-f]{40}\.\.\.v2026\.11\.29\)\)\./m);
});

test("what it can't use, refused: no version, a commit that isn't there, words it doesn't take", () => {
	const unnamed = notes("--from", "HEAD~1");
	assert.equal(unnamed.status, 2);
	assert.match(unnamed.stderr, /which version\?/);
	const nowhere = notes("--version", "2026.12.05", "--from", "v1999.01.01");
	assert.equal(nowhere.status, 1);
	assert.match(nowhere.stderr, /no commit v1999\.01\.01/);
	const odd = notes("--since", "x");
	assert.equal(odd.status, 2);
	assert.match(odd.stderr, /usage: rocx release-notes/);
});
