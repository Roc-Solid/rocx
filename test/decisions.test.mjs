// Every DECISIONS.md entry opens with one Status line in one of its three shapes, and ARCHITECTURE.md's
// "Which decisions hold" is the index those lines make (D-178): `just decisions-index` writes it.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { entries, index, problems, root, withIndex } from "./decisions.mjs";

const decisions = readFileSync(join(root, "DECISIONS.md"), "utf8");
const architecture = readFileSync(join(root, "ARCHITECTURE.md"), "utf8");

test("every decision has one Status line, naming entries that exist, and is in the index's parts if it holds", () => {
	assert.deepEqual(problems(entries(decisions)), []);
});

test("ARCHITECTURE.md's index of the decisions that hold is DECISIONS.md's (just decisions-index writes it)", () => {
	assert.equal(architecture, withIndex(architecture, index(entries(decisions))));
});

test("the statuses' shapes are read as the preamble says", () => {
	const sample = [
		"# Decisions\n",
		"## D-001 One\n\n**Status.** Current (2026-11-21).\n\n**Context.** …\n",
		"## D-002 Two\n\n**Status.** Changed by D-003 (2026-11-22: a change) and D-001 (2026-11-21: another).\n",
		"## D-003 Three\n\n**Status.** Superseded by D-001 (2026-11-21: it holds).\n",
		"## D-004 Four\n\n**Context.** No status.\n",
		"## D-005 Five\n\n**Status.** Built (2026-11-21).\n",
	].join("\n");
	const read = entries(sample);
	assert.deepEqual(
		read.map(({ number, status, by }) => ({ number, status, by })),
		[
			{ number: 1, status: "Current", by: [] },
			{ number: 2, status: "Changed", by: [3, 1] },
			{ number: 3, status: "Superseded", by: [1] },
			{ number: 4, status: null, by: [] },
			{ number: 5, status: null, by: [] },
		],
	);
	const found = problems(read);
	assert.ok(found.some((p) => p.startsWith("D-004 has 0 Status lines")));
	assert.ok(found.some((p) => p.startsWith("D-005 doesn't open with a Status line")));
});
