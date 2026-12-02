// lowered.js: where a .rocx file's Roc is in the Roc rocx writes from it.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const require = createRequire(import.meta.url);
const { sourceOf, loweredFor, columnIn } = require("../lowered.js");

const marker = (rocx) => `\n# rocx: generated from ${rocx}: edit that file, not this one. Line N here is line N there.\n`;

test("the written file: a component's beside it, a route's in the app's Generated/", () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-lowered-"));
	const write = (file, text) => {
		fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
		fs.writeFileSync(path.join(dir, file), text);
	};
	write("Ui/Card.rocx", "");
	write("Ui/Card.roc", "Card := [].{}" + marker("Card.rocx"));
	write("routes/about/+page.rocx", "");
	write("Generated/Api.roc", "Api := [].{}\n");
	write("Generated/AboutPage.roc", "x = 1" + marker("../routes/about/+page.rocx"));
	write("routes/+page.rocx", "");
	write("Ui/Plain.rocx", "");
	write("Ui/Plain.roc", "Plain := [].{}\n");

	assert.equal(loweredFor(path.join(dir, "Ui/Card.rocx")), path.join(dir, "Ui/Card.roc"));
	assert.equal(loweredFor(path.join(dir, "routes/about/+page.rocx")), path.join(dir, "Generated/AboutPage.roc"));
	assert.equal(loweredFor(path.join(dir, "routes/+page.rocx")), null, "not built yet");
	assert.equal(loweredFor(path.join(dir, "Ui/Plain.rocx")), null, "a .roc of one's own beside it");
	assert.equal(sourceOf("/a/Generated/X.roc", "x" + marker("../routes/+page.rocx")), "/a/routes/+page.rocx");
	fs.rmSync(dir, { recursive: true });
});

test("a column: the same word, the same time on the line", () => {
	const rocx = "\t\t\tClicked {count!().to_str()} times, {count!()}";
	const lowered = '\t\t\tHtml.text("Clicked "), Html.hole_of(|| Html.hole(count!().to_str())), Html.text(" times, "), Html.hole(count!())';
	const second = rocx.lastIndexOf("count!") + 2;
	assert.equal(columnIn(rocx, lowered, second), lowered.lastIndexOf("count!") + 2);
	assert.equal(columnIn(rocx, lowered, rocx.indexOf("to_str")), lowered.indexOf("to_str"));
	// Text between tags is a string there: no type.
	assert.equal(columnIn(rocx, lowered, rocx.indexOf("Clicked")), null);
	// Not on a word.
	assert.equal(columnIn(rocx, lowered, rocx.indexOf("{")), null);
});

test("a tag's or an attribute's name has no type; Roc beside it does", () => {
	const rocx = '\t\t<button class:on={on} on:click={|| go!(on)} disabled?={on}>';
	const lowered = '\t\tHtml.element("button", [Html.class_if("on", on), Html.on("click", || go!(on)), Html.bool_attr("disabled", on)], [';
	assert.equal(columnIn(rocx, lowered, rocx.indexOf("button")), null);
	assert.equal(columnIn(rocx, lowered, rocx.indexOf("click")), null);
	assert.equal(columnIn(rocx, lowered, rocx.indexOf("disabled")), null);
	assert.equal(columnIn(rocx, lowered, rocx.indexOf("go!")), lowered.indexOf("go!"));
	// `on` five times on each line (once as a class's name, once in `Html.on`): the second is the
	// class's value.
	assert.equal(columnIn(rocx, lowered, rocx.indexOf("{on}") + 1), lowered.indexOf(", on)") + 2);
	// Named once more in the Roc than in the .rocx: no guess.
	assert.equal(columnIn("{x} y", "f(x, x) y", 1), null);
});

test("Roc in a string's ${…} is Roc; the rest of the string isn't", () => {
	const line = '\tlabel = |n| "${double(n).to_str()} cards"';
	assert.equal(columnIn(line, line, line.indexOf("double")), line.indexOf("double"));
	assert.equal(columnIn(line, line, line.indexOf("cards")), null);
	assert.equal(columnIn(line, line, line.indexOf("label")), line.indexOf("label"));
});
