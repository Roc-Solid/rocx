// types.js against the Roc compiler's language server: the one `just setup` links in .tools, or
// $ROC. Skipped when there is neither.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const require = createRequire(import.meta.url);
const { Server, hover } = require("../types.js");

const linked = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../../.tools/roc-active");
const roc = fs.existsSync(linked) ? linked : process.env.ROC;

test("a .rocx file's types, from the Roc rocx wrote from it", { skip: !roc && "no Roc compiler" }, async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rocx-types-"));
	const source = 'Card := [].{\n\tdouble = |x| x * 2.I64\n\n\tlabel = |n| "${double(n).to_str()} cards"\n}\n';
	fs.writeFileSync(path.join(dir, "Card.rocx"), source);
	fs.writeFileSync(path.join(dir, "Card.roc"), `${source}\n# rocx: generated from Card.rocx: edit that file, not this one. Line N here is line N there.\n`);
	const lines = source.split("\n");
	const server = new Server(roc);
	try {
		const rocx = path.join(dir, "Card.rocx");
		assert.match(await hover(server, rocx, lines[1], 1, 1), /I64 -> I64/);
		assert.match(await hover(server, rocx, lines[3], 3, lines[3].indexOf("double") + 2), /I64 -> I64/);
		assert.equal(await hover(server, rocx, lines[3], 3, lines[3].indexOf("cards")), null);
		// Written again (a build): what is sent is the new text.
		fs.writeFileSync(path.join(dir, "Card.roc"), fs.readFileSync(path.join(dir, "Card.roc"), "utf8").replace("2.I64", "2.U8"));
		assert.match(await hover(server, rocx, lines[1], 1, 1), /U8 -> U8/);
	} finally {
		server.stop();
		fs.rmSync(dir, { recursive: true });
	}
});
