// The documents' common form: what each target's document (as JSON: an element
// `{ id?, tag, attrs: [[name, value | null]], live?, kids }`, a text `{ text }`, a comment
// `{ comment }`) becomes before two are compared, a selector matcher over it, and a line diff.
//
// What counts as the same document (what a person or a script would see): elements, their
// attributes as a set (sorted by name; a class's names as a set, a style's declarations by
// property, an empty class or style the same as none, a flag's value ""), text (adjacent texts
// joined, empty ones dropped), what a field holds now (`:value` for an input or a textarea, from
// what was typed or else its attribute, a textarea's text where it has none, its line breaks `\n`;
// `:checked` for a checkbox or a radio), and the comments that mark ranges (their labels; `""`, the
// engine's own, never). A textarea's `value` attribute isn't compared, only its `:value`: the
// engine's document has one, a browser's page never does (engine.js keeps it as the field's value
// and text, D-244). `comments: false` leaves the comments out too, to tell a difference in the
// elements from one in the markers alone.
//
// Never compared: a text hole's `x` comments (the server writes them, and so does the engine's
// document, but a browser rendering on its own never makes them: a page it hydrated has them, one
// it mounted or navigated to doesn't), and runtime.mount's `<!--app-->` before what it mounts.

/** The comments never compared (above). */
const UNCOMPARED = new Set(["", "x", "/x", "app", "/app"]);

/** The tags whose children are not part of what is compared (the host's own and the page's code). */
const SKIPPED = new Set(["script", "noscript"]);

function normalizeStyle(text) {
	return text
		.split(";")
		.map((part) => part.trim())
		.filter(Boolean)
		.map((part) => {
			const at = part.indexOf(":");
			return at < 0 ? part : `${part.slice(0, at).trim().toLowerCase()}: ${part.slice(at + 1).trim().replace(/\s+/g, " ")}`;
		})
		.sort()
		.join("; ");
}

/** An element's attributes as compared: `[[name, value]]`, sorted, with its live state. */
function attributesOf(node) {
	const out = new Map();
	for (const [rawName, rawValue] of node.attrs ?? []) {
		const name = rawName.toLowerCase();
		let value = rawValue ?? "";
		if (name === "class") value = [...new Set(value.split(/\s+/).filter(Boolean))].sort().join(" ");
		if (name === "style") value = normalizeStyle(value);
		if ((name === "class" || name === "style") && value === "") continue;
		out.set(name, value);
	}
	const tag = node.tag.toLowerCase();
	const type = (out.get("type") ?? "").toLowerCase();
	if (tag === "input" && (type === "checkbox" || type === "radio")) {
		const checked = node.live === undefined ? out.has("checked") : node.live === true || node.live === "true";
		out.set(":checked", String(checked));
	} else if (tag === "input" && !["button", "submit", "reset", "image", "file", "hidden"].includes(type)) {
		out.set(":value", node.live === undefined ? (out.get("value") ?? "") : String(node.live));
	} else if (tag === "textarea") {
		const text = (node.kids ?? []).map((kid) => kid.text ?? "").join("");
		// As a textarea's API gives it: its line breaks `\n` (a browser's; the engine's keeps `\r\n`).
		out.set(":value", (node.live === undefined ? (out.get("value") ?? text) : String(node.live)).replace(/\r\n?/g, "\n"));
		out.delete("value");
	}
	// What the page's code focused last (runtime.js's rocx:focus, the engine's Platform::focus), not
	// what a click focuses on its way.
	if (node.focused) out.set(":focused", "");
	return [...out.entries()].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
}

/**
 * The document in its common form: a tree of `{ tag, attrs, kids, id }` and `{ text }` and
 * `{ comment }`, `id` kept (the target's own, for events). `skip(node)` leaves an element out (the
 * host's own elements in a whole document).
 */
export function normalize(nodes, { comments = true, skip = () => false, noHydration = "keep", mask = [] } = {}) {
	let tree = normalizeList(nodes, { comments, skip, noHydration });
	// Beside a whole document's <html>, text that is space alone isn't part of what is compared: a
	// browser's parser drops it from a document it loads, a container an app is mounted in keeps it,
	// and the engine's document has the space the markup has between the doctype and <html>.
	if (tree.some((node) => node.tag === "html")) tree = tree.filter((node) => !("text" in node && node.text.trim() === ""));
	for (const selector of mask) for (const node of select(tree, selector)) node.kids = [{ text: "(masked)" }];
	return tree;
}

function normalizeList(nodes, { comments, skip, noHydration }) {
	const out = [];
	let hidden = 0;
	for (const node of nodes) {
		// `noHydration: "drop"`: a <NoHydration>'s range left out, its markers and what is in it (a
		// phone has no server render: the engine shows it empty, D-063).
		if (noHydration === "drop" && "comment" in node && /^nohydration(:|$)/.test(node.comment)) {
			hidden++;
			continue;
		}
		if (noHydration === "drop" && "comment" in node && node.comment === "/nohydration") {
			hidden = Math.max(0, hidden - 1);
			continue;
		}
		if (hidden) continue;
		if ("comment" in node) {
			if (comments && !UNCOMPARED.has(node.comment)) out.push({ comment: node.comment });
			continue;
		}
		if ("text" in node) {
			if (node.text === "") continue;
			const last = out.at(-1);
			if (last && "text" in last) last.text += node.text;
			else out.push({ text: node.text });
			continue;
		}
		if (skip(node)) continue;
		const tag = node.tag.toLowerCase();
		const kids = SKIPPED.has(tag) || tag === "textarea" ? [] : normalizeList(node.kids ?? [], { comments, skip, noHydration });
		out.push({ tag, attrs: attributesOf(node), kids, id: node.id });
	}
	// Texts joined across a comment that was left out.
	const joined = [];
	for (const node of out) {
		const last = joined.at(-1);
		if (last && "text" in last && "text" in node) last.text += node.text;
		else joined.push(node);
	}
	return joined;
}

const quote = (text) => JSON.stringify(text);

/** The common form as lines, one node each, indented by depth: what is diffed and shown. */
export function lines(nodes, depth = 0, out = []) {
	const pad = "  ".repeat(depth);
	for (const node of nodes) {
		if ("comment" in node) out.push(`${pad}<!--${node.comment}-->`);
		else if ("text" in node) out.push(`${pad}${quote(node.text)}`);
		else {
			const attrs = node.attrs.map(([name, value]) => (value === "" && !name.startsWith(":") ? ` ${name}` : ` ${name}=${quote(value)}`)).join("");
			out.push(`${pad}<${node.tag}${attrs}>`);
			lines(node.kids, depth + 1, out);
		}
	}
	return out;
}

// ---- Selectors: a small matcher over the common form ----

/** `tag.class#id[attr][attr=value]` parts, joined by ` ` (inside) or `>` (a child of). */
function parseSelector(selector) {
	const steps = [];
	let combinator = " ";
	for (const token of selector.trim().replace(/\s*>\s*/g, " > ").split(/\s+/)) {
		if (token === ">") {
			combinator = ">";
			continue;
		}
		const compound = { combinator, tag: null, classes: [], id: null, attrs: [], nth: null };
		const re = /([a-zA-Z][\w-]*)|\.([\w-]+)|#([\w-]+)|\[([\w:-]+)(?:=(?:"([^"]*)"|'([^']*)'|([^\]]*)))?\]|:nth-of-type\((\d+)\)/g;
		let match;
		while ((match = re.exec(token))) {
			if (match[1]) compound.tag = match[1].toLowerCase();
			else if (match[2]) compound.classes.push(match[2]);
			else if (match[3]) compound.id = match[3];
			else if (match[4]) compound.attrs.push([match[4].toLowerCase(), match[5] ?? match[6] ?? match[7] ?? null]);
			else if (match[8]) compound.nth = Number(match[8]);
		}
		steps.push(compound);
		combinator = " ";
	}
	return steps;
}

function matchesCompound(node, compound, parent) {
	if (!node.tag) return false;
	if (compound.tag && node.tag !== compound.tag) return false;
	const attrs = new Map(node.attrs);
	if (compound.id && attrs.get("id") !== compound.id) return false;
	const classes = (attrs.get("class") ?? "").split(" ");
	if (!compound.classes.every((name) => classes.includes(name))) return false;
	for (const [name, value] of compound.attrs) {
		if (!attrs.has(name)) return false;
		if (value !== null && attrs.get(name) !== value) return false;
	}
	if (compound.nth !== null) {
		const same = (parent?.kids ?? []).filter((kid) => kid.tag === node.tag);
		if (same.indexOf(node) + 1 !== compound.nth) return false;
	}
	return true;
}

/** The text a node shows, its children's too, spaces collapsed. */
export function textOf(node) {
	const parts = [];
	const walk = (each) => {
		if ("text" in each) parts.push(each.text);
		for (const kid of each.kids ?? []) walk(kid);
	};
	walk(node);
	return parts.join("").replace(/\s+/g, " ").trim();
}

/** Every element `selector` finds in `nodes` (the common form, with comments or without), in
 * document order; `text`: only those whose text is that. */
export function select(nodes, selector, text = null) {
	const steps = parseSelector(selector);
	const found = [];
	const walk = (list, ancestors) => {
		for (const node of list) {
			if (!node.tag) continue;
			const chain = [...ancestors, node];
			if (matchesChain(chain, steps)) found.push(node);
			walk(node.kids, chain);
		}
	};
	walk(nodes, []);
	return text === null ? found : found.filter((node) => textOf(node) === text);
}

/** Whether the last of `chain` (root first) is matched by `steps`, its ancestors by the steps before. */
function matchesChain(chain, steps) {
	const match = (at, step) => {
		if (step < 0) return true;
		const compound = steps[step];
		const node = chain[at];
		if (!matchesCompound(node, compound, chain[at - 1])) return false;
		if (step === 0) return true;
		const next = steps[step].combinator;
		if (next === ">") return at > 0 && match(at - 1, step - 1);
		for (let up = at - 1; up >= 0; up--) if (match(up, step - 1)) return true;
		return false;
	};
	return match(chain.length - 1, steps.length - 1);
}

// ---- The diff ----

/** The lines of `a` and `b` that differ, as hunks with `context` lines around: `[{ at, expected,
 * actual }]`, `at` the first line's number in `a` and the element it is in. */
export function diff(a, b, context = 2) {
	const n = a.length;
	const m = b.length;
	// Common prefix and suffix first: most documents differ in one place.
	let start = 0;
	while (start < n && start < m && a[start] === b[start]) start++;
	let endA = n;
	let endB = m;
	while (endA > start && endB > start && a[endA - 1] === b[endB - 1]) endA--, endB--;
	if (start === endA && start === endB) return [];
	const x = a.slice(start, endA);
	const y = b.slice(start, endB);
	// An LCS table over what is left (small: one difference's lines).
	const ops = [];
	if (x.length * y.length > 4_000_000) {
		ops.push(...x.map((line) => ["-", line]), ...y.map((line) => ["+", line]));
	} else {
		const table = Array.from({ length: x.length + 1 }, () => new Uint32Array(y.length + 1));
		for (let i = x.length - 1; i >= 0; i--) for (let j = y.length - 1; j >= 0; j--) table[i][j] = x[i] === y[j] ? table[i + 1][j + 1] + 1 : Math.max(table[i + 1][j], table[i][j + 1]);
		let i = 0;
		let j = 0;
		while (i < x.length && j < y.length) {
			if (x[i] === y[j]) ops.push(["=", x[i]]), i++, j++;
			else if (table[i + 1][j] >= table[i][j + 1]) ops.push(["-", x[i++]]);
			else ops.push(["+", y[j++]]);
		}
		while (i < x.length) ops.push(["-", x[i++]]);
		while (j < y.length) ops.push(["+", y[j++]]);
	}
	// Hunks: runs of changes, with `context` equal lines around each (joined when they touch).
	const hunks = [];
	let lineA = start;
	let current = null;
	let equalRun = 0;
	for (const [op, line] of ops) {
		if (op === "=") {
			if (current) {
				equalRun++;
				if (equalRun > context * 2) {
					hunks.push(current);
					current = null;
				} else {
					current.expected.push(`  ${line}`);
					current.actual.push(`  ${line}`);
				}
			}
			lineA++;
			continue;
		}
		if (!current) {
			const before = a.slice(Math.max(0, lineA - context), lineA).map((each) => `  ${each}`);
			current = { at: lineA + 1, where: whereIn(a, lineA), expected: [...before], actual: [...before] };
		}
		equalRun = 0;
		if (op === "-") current.expected.push(`- ${line}`), lineA++;
		else current.actual.push(`+ ${line}`);
	}
	if (current) hunks.push(current);
	// The context after a hunk: trimmed to `context` lines.
	for (const hunk of hunks) {
		for (const side of [hunk.expected, hunk.actual]) {
			let trailing = 0;
			for (let k = side.length - 1; k >= 0 && side[k].startsWith("  "); k--) trailing++;
			if (trailing > context) side.splice(side.length - (trailing - context));
		}
	}
	return hunks;
}

/** The elements around line `at` of `lines` (its ancestors' opening lines, outermost first), short. */
function whereIn(all, at) {
	const line = all[at] ?? all[at - 1] ?? "";
	let depth = line.length - line.trimStart().length;
	const chain = [];
	for (let k = Math.min(at, all.length) - 1; k >= 0 && depth > 0; k--) {
		const each = all[k];
		const d = each.length - each.trimStart().length;
		if (d < depth && each.trimStart().startsWith("<") && !each.trimStart().startsWith("<!--")) {
			chain.unshift(each.trim().replace(/^<([\w-]+)(.*)>$/, (_, tag, rest) => tag + (/class="([^"]*)"/.exec(rest)?.[1] ? "." + /class="([^"]*)"/.exec(rest)[1].split(" ").join(".") : "")));
			depth = d;
		}
	}
	return chain.join(" > ");
}
