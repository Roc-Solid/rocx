// When what refuses a removed API goes (D-188): every entry of rocx-cli/Retired.roc's two tables
// (its rules, and the refusals the transpiler, the routes and the command raise where they are)
// names the day it was added, `since`, written as a release is (2026.11.30). It first ships in the
// first release dated after that day, and goes once two releases newer than that one exist. Nobody
// edits an entry at a release: the releases are the repository's tags (v2026.11.29) and
// nix/release.json's version, so a release makes this test name the entries due, and their removal
// is a commit like any other.
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { call } from "../rocx-cli/rocx.mjs";

const repo = join(dirname(fileURLToPath(import.meta.url)), "..");

/** A version's numbers (2026.11.29.2 → [2026, 11, 29, 2]), compared one by one. */
const numbers = (version) => version.split(".").map(Number);
const compare = (a, b) => {
	const [x, y] = [numbers(a), numbers(b)];
	for (let i = 0; i < Math.max(x.length, y.length); i++) {
		const d = (x[i] ?? -1) - (y[i] ?? -1);
		if (d !== 0) return d;
	}
	return 0;
};
/** The day of a version (2026.11.29.2 → 2026.11.29). */
const day = (version) => version.split(".").slice(0, 3).join(".");

/** The release an entry added on `since` first shipped in (the first dated after that day), and the
 * releases newer than that one; `shipped` is null while none is. */
export function standing(since, releases) {
	const sorted = [...releases].sort(compare);
	const at = sorted.findIndex((release) => compare(day(release), since) > 0);
	return at < 0 ? { shipped: null, newer: [] } : { shipped: sorted[at], newer: sorted.slice(at + 1) };
}

/** Every release of rocx: the tags of this clone (v2026.11.29), or origin's when it has none of its
 * own (CI's checkout fetches no tags), and the one nix/release.json names; `from` says where they came
 * from. */
function releases() {
	const git = (...args) => execFileSync("git", ["-C", repo, ...args], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
	const latest = JSON.parse(readFileSync(join(repo, "nix", "release.json"), "utf8")).version;
	const tagged = (text) => [...text.matchAll(/(?:^|\/)v(\d{4}\.\d{2}\.\d{2}(?:\.\d+)?)$/gm)].map((match) => match[1]);
	let found = [];
	let from = "tags";
	try {
		found = tagged(git("tag", "--list", "v*"));
	} catch {}
	if (found.length === 0) {
		try {
			found = tagged(git("ls-remote", "--tags", "--refs", "origin", "v*"));
			from = "origin's tags";
		} catch {
			from = "nix/release.json alone (no tags here, and origin didn't answer)";
		}
	}
	return { releases: [...new Set([...found, latest])].sort(compare), from };
}

const today = new Date().toISOString().slice(0, 10).replaceAll("-", ".");
const entries = call("retired");

test("each entry says the day it was added, a day that has come", () => {
	assert.ok(entries.length > 0);
	for (const entry of entries) {
		assert.match(entry.since, /^\d{4}\.\d{2}\.\d{2}$/, `${entry.what}: since is a day, written as a release is`);
		assert.ok(compare(entry.since, today) <= 0, `${entry.what}: since ${entry.since} is after today`);
	}
});

test("no entry is due: none has two releases newer than the one it first shipped in", (t) => {
	const { releases: known, from } = releases();
	t.diagnostic(`releases (${from}): ${known.join(", ")}`);
	const due = entries
		.map((entry) => ({ entry, ...standing(entry.since, known) }))
		.filter(({ newer }) => newer.length >= 2)
		.map(({ entry, shipped, newer }) => `${entry.where}: ${entry.what} (since ${entry.since}; first in ${shipped}, and ${newer.join(" and ")} are newer)`);
	assert.deepEqual(due, [], `Due for removal: delete each entry and what raises it (and its rewrite, if it has one) in a commit of its own:\n${due.join("\n")}`);
});

test("the rule: an entry ships in the first release after its day, and is due once two are newer", () => {
	const known = ["2026.11.29", "2026.12.05", "2026.12.05.2", "2026.12.12"];
	assert.deepEqual(standing("2026.11.24", known), { shipped: "2026.11.29", newer: ["2026.12.05", "2026.12.05.2", "2026.12.12"] });
	// A release cut on the day an entry was added may be from before it: the next one is its first.
	assert.deepEqual(standing("2026.11.29", known), { shipped: "2026.12.05", newer: ["2026.12.05.2", "2026.12.12"] });
	assert.deepEqual(standing("2026.12.05", known), { shipped: "2026.12.12", newer: [] });
	assert.deepEqual(standing("2026.12.13", known), { shipped: null, newer: [] });
});

test("every refusal in the table is raised where it says, and every one rocx raises of a form that is gone is in the table", () => {
	const refusals = entries.filter((entry) => entry.refused !== undefined);
	assert.ok(refusals.length > 0);
	for (const entry of refusals) {
		const text = readFileSync(join(repo, "rocx-cli", entry.where), "utf8");
		assert.ok(text.includes(entry.refused), `${entry.where} raises no ${JSON.stringify(entry.refused)}`);
	}
	// A message that says a form is gone and which decision took it, anywhere but Retired.roc's
	// rules, is one of the table's; an `expect`'s strings are samples (rocx-cli/Notes.roc's).
	const unlisted = [];
	for (const file of readdirSync(join(repo, "rocx-cli")).filter((name) => name.endsWith(".roc") && name !== "Retired.roc")) {
		readFileSync(join(repo, "rocx-cli", file), "utf8")
			.split("\n")
			.forEach((line, i) => {
				const message = /"[^"]*is gone[^"]*\(D-\d+/.test(line) && !line.trim().startsWith("#") && !line.trim().startsWith("expect");
				if (message && !refusals.some((entry) => entry.where === file && line.includes(entry.refused))) unlisted.push(`${file}:${i + 1}: ${line.trim().slice(0, 100)}`);
			});
	}
	assert.deepEqual(unlisted, [], "a refusal of a form that is gone with no entry in Retired.roc's table (give it one, with since)");
});
