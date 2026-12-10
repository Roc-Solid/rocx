// What rocx check adds to the compiler's reports (rocx-cli/Remap.roc): a hint where a report is
// about code rocx wrote or a form an app may still write. What the transpiler writes for each input
// is test/transpile/'s corpus (test/corpus.mjs).
import { test } from "node:test";
import assert from "node:assert/strict";
import { remap, transpileModule } from "../rocx-cli/rocx.mjs";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

test("rocx check: a report at a component given a record's fields gets a hint, what rocx wrote and what to do (D-052)", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-spread-"));
	try {
		// The compiler's report at the line (1-based) of the generated Button.roc, which quotes it.
		const report = (lines, line) => {
			const source = lines.join("\n");
			writeFileSync(join(dir, "Button.rocx"), source);
			const generated = transpileModule(source, "Button.rocx", { module: "Button" }).code;
			writeFileSync(join(dir, "Button.roc"), generated);
			const quoted = generated.split("\n")[line - 1].trim();
			return remap([`── ✗ type mismatch ──── ${join(dir, "Button.roc")}:${line}:30`, "", "This expression is used in an unexpected way.", "", quoted, "^^^^", "", "Hint: This record is missing the field: size", "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
		};
		const update = report(["import Base", "Button := [].{", "\tview : { kind : Str, label : Str } -> Html", "\tview = |{ kind, ..rest }| <Base {...rest} size={3} />", "}"], 4);
		const hint = update.findIndex((line) => line.startsWith("Hint: rocx passes {...record} on as Roc's record update"));
		assert.ok(hint > 0 && hint < update.indexOf("── 1 errors and 0 warnings ──"), update.join("\n"));
		assert.ok(update.some((line) => line.trim() === "view = |{ kind, ..rest }| <Base {...rest} size={3} />"), "the .rocx line quoted");
		const written = report(["import Base", "Button := [].{", "\tview! : { kind : Str, label : Str } => Html", "\tview! = |{ kind, ..rest }| <Base {...rest} />", "}"], 4);
		assert.ok(written.some((line) => line.startsWith("Hint: rocx passes {...record} on field by field")), written.join("\n"));
		const plain = report(["import Base", "Button := [].{", "\tview! : { kind : Str } => Html", "\tview! = |{ kind }| <Base size={3} />", "}"], 4);
		assert.ok(!plain.some((line) => line.startsWith("Hint: rocx passes")), "no spread, no hint");
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx check: a report that a signal's value doesn't compare gets a hint, create_signal_with! (D-145)", () => {
	const equality = (title, quoted, body) => remap([`── ✗ ${title} ──── Timer.roc:3:10`, "", body, "", quoted, "^^^^", "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
	const hinted = (lines) => lines.findIndex((line) => line.startsWith("Hint: create_signal!'s setter compares"));
	const timer = equality("type does not support equality", "(timer!, set_timer!) = create_signal!(idle)", "A where clause requires equality here, but the type being used doesn't support equality.");
	assert.ok(hinted(timer) > 0 && hinted(timer) < timer.indexOf("── 1 errors and 0 warnings ──"), timer.join("\n"));
	const own = equality("missing method", "(typing!, set_typing!) = create_signal!(Typing.new(ttl))", "A where clause requires the is_eq method here, but the type being used doesn't have that method.");
	assert.ok(hinted(own) > 0, "a type of one's own without is_eq");
	assert.equal(hinted(equality("type does not support equality", "same = a == b", "A where clause requires equality here.")), -1, "no signal, no hint");
	assert.equal(hinted(equality("type mismatch", "(n!, set_n!) = create_signal!(0)", "This expression is used in an unexpected way.")), -1, "another report about a signal, no hint");
});

test("rocx check: a type mismatch between pairs and { name, value } records gets a hint (D-216)", () => {
	const report = (given, needed) =>
		remap(["── ✗ type mismatch ──── Page.roc:6:12", "", "The first argument being passed to this function has the wrong type.", "", 'x = search.set!([("a", "b")])', "               ^^^^^^^^^^^^", "", "This argument has the type:", "", `    ${given}`, "", "But search.set! needs the first argument to be:", "", `    ${needed}`, "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
	const hinted = (lines) => lines.findIndex((line) => line.startsWith("Hint: a list of names and values is a list of records now"));
	const pairs = report("List((c, d))", "List({ name: Str, value: Str })");
	assert.ok(hinted(pairs) > 0 && hinted(pairs) < pairs.indexOf("── 1 errors and 0 warnings ──"), pairs.join("\n"));
	assert.ok(hinted(report("List({ name: Str, value: Str })", "List((Str, Str))")) > 0, "records where an app's own helper takes pairs");
	assert.equal(hinted(report("List(Str)", "List({ name: Str, value: Str })")), -1, "no pair, no hint");
});

test("rocx check: a report that an aria-* attribute was given a Bool gets a hint, the state spelled out (D-180)", () => {
	const report = (needed) =>
		remap(["── ✗ type mismatch ──── Menu.roc:3:10", "", "The encode_bool method on Html.Hole has an incompatible type.", "", "x = 1", "^^^^", "", "The method encode_bool has the type:", "", "    Html.Hole, Bool -> Try(Html.Flagged, [])", "", "But I need it to have the type:", "", `    ${needed}`, "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
	const hinted = (lines) => lines.findIndex((line) => line.startsWith("Hint: an aria-* attribute"));
	const aria = report("Html.Hole, Bool -> Try(Html.Valued, [])");
	assert.ok(hinted(aria) > 0 && hinted(aria) < aria.indexOf("── 1 errors and 0 warnings ──"), aria.join("\n"));
	assert.equal(hinted(report("Html.Hole, Bool -> Try(Html.Other, [])")), -1, "another mismatch, no hint");
	const hole = (type) => remap(["── ✗ missing method ──── Done.roc:3:10", "", "A where clause requires the in_hole method here, but the type being used", "doesn't have that method.", "", "x = 1", "^^^^", "", "The value's type, which does not have a method named in_hole, is:", "", `    ${type}`, "", "── 1 errors and 0 warnings ──"].join("\n")).split("\n");
	const shown = (lines) => lines.findIndex((line) => line.startsWith("Hint: a hole shows text, a number or markup; a Bool"));
	assert.ok(shown(hole("Html.Flagged")) > 0, "a Bool in a hole");
	assert.equal(shown(hole("Html.Other")), -1, "another type, no hint");
});
