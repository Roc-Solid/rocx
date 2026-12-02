// Where a .rocx file's Roc is in the file rocx writes from it (the "lowered" Roc), so the Roc
// compiler's language server can say the type of what is under the pointer. Plain Node, no VS Code,
// so it is tested alone (test/lowered.test.mjs).
//
// rocx keeps lines: line N of the written file is line N of the .rocx. It doesn't keep columns on
// a line with markup (`<p>{x}</p>` becomes `Html.element("p", [], [Html.hole(x)])`), so a column is
// found by the word under it: the k-th time a name is on the .rocx line is the k-th time it is on
// the written line. Roc outside markup is copied as it is, so the count holds there exactly; inside
// markup it holds as long as the markup doesn't name the word in an attribute or tag (`<x>{x}</x>`).
//
// Where the written file is: a component's (`Ui/Card.rocx`) is beside it (`Ui/Card.roc`); a
// route's (`routes/+page.rocx`) is in the app's `Generated/`. Either ends with a line naming its
// .rocx, relative to itself.
const fs = require("fs");
const path = require("path");

const MARKER = /# rocx: generated from (\S+\.rocx):[^\n]*\n?$/;

// The .rocx a written file names, absolute, or null when it names none.
function sourceOf(file, text) {
	const found = MARKER.exec(text);
	return found ? path.resolve(path.dirname(file), found[1]) : null;
}

// The written file for a .rocx, or null when there is none yet (no build since it was made).
function loweredFor(rocx) {
	const beside = rocx.replace(/\.rocx$/, ".roc");
	if (names(beside, rocx)) return beside;
	for (let dir = path.dirname(rocx); ; dir = path.dirname(dir)) {
		const generated = path.join(dir, "Generated");
		if (fs.existsSync(generated)) {
			for (const name of fs.readdirSync(generated)) {
				const file = path.join(generated, name);
				if (name.endsWith(".roc") && names(file, rocx)) return file;
			}
		}
		if (path.dirname(dir) === dir) return null;
	}
}

function names(file, rocx) {
	try {
		return sourceOf(file, tail(file)) === rocx;
	} catch {
		return false;
	}
}

// A file's last 400 bytes: the marker is its last line.
function tail(file) {
	const fd = fs.openSync(file, "r");
	try {
		const size = fs.fstatSync(fd).size;
		const length = Math.min(400, size);
		const buffer = Buffer.alloc(length);
		fs.readSync(fd, buffer, 0, length, size - length);
		return buffer.toString("utf8");
	} finally {
		fs.closeSync(fd);
	}
}

const WORD = /[A-Za-z_][A-Za-z0-9_]*!?/g;

// Each word on a line, with where it starts and ends.
function words(line) {
	return [...line.matchAll(WORD)].map((m) => ({ text: m[0], start: m.index, end: m.index + m[0].length }));
}

// The column on the written line for a column on the .rocx line, or null when the word under it
// isn't on the written line as many times (a tag's or an attribute's name, say).
function columnIn(rocxLine, loweredLine, column) {
	const here = words(rocxLine);
	const at = here.find((w) => w.start <= column && column < w.end);
	if (!at || markupName(rocxLine, at)) return null;
	const k = here.filter((w) => w.text === at.text && w.start < at.start).length;
	const there = words(loweredLine).filter((w) => w.text === at.text);
	if (there.length !== here.filter((w) => w.text === at.text).length) return null;
	// Inside a string the word is text (markup's text, written as `Html.text("…")`), not a name.
	return inString(loweredLine, there[k].start) ? null : there[k].start + (column - at.start);
}

// Whether a column is in a string literal's text, outside its `${…}`s.
function inString(line, column) {
	const stack = [];
	for (let i = 0; i < column; i++) {
		const c = line[i];
		const top = stack[stack.length - 1];
		if (top === "str") {
			if (c === "\\") i++;
			else if (c === '"') stack.pop();
			else if (c === "$" && line[i + 1] === "{") stack.push("code"), i++;
		} else if (c === '"') stack.push("str");
		else if (c === "#") return false;
		else if (c === "{" && (top === "code" || top === "brace")) stack.push("brace");
		else if (c === "}" && top === "brace") stack.pop();
		else if (c === "}" && top === "code") stack.pop();
	}
	return stack[stack.length - 1] === "str";
}

// A tag's name (`<main>`, `</main>`) or an attribute's (`class=`, `on:click`, `checked?=`), which
// has no type: rocx writes it as a string. Roc's own `=` and `:` have a space before them.
function markupName(line, word) {
	const before = line.slice(0, word.start);
	const after = line.slice(word.end);
	return /<\/?$/.test(before) || /[A-Za-z]:$/.test(before) || /^(?:\??\?=|=(?!=)|:[A-Za-z-])/.test(after);
}

module.exports = { sourceOf, loweredFor, columnIn, words };
