// The link rocx makes of an app's browser wasm, against the compiler's own (D-226).
//
// To cut a wasm by page, rocx needs the linked module with its relocations kept, which the
// compiler doesn't write: so rocx links the app's object itself (rocx-cli/Static.roc's `linked!`,
// with Zig's wasm-ld), with a copy of the arguments the compiler gives its own link (`link_args`;
// the fork's src/cli/linker.zig). A copy can drift when the pin moves. This builds one app both
// ways and compares what can be compared: what the module exports and imports, and its memory's
// and table's sizes. (The functions can't be counted against each other: the compiler runs Binaryen
// over its module, which inlines and removes some, and rocx's keeps them for the split; rocx's has
// no fewer.)
//
// Needs the toolchain (`just setup`) and the browser's host (`just web-host`).
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { roc as findRoc, root, rocxBinary } from "./repo.mjs";

const roc = (() => {
	try {
		return findRoc();
	} catch {
		return "";
	}
})();
const host = join(root, "web", "platform", "targets", "wasm32", "host.wasm");
const skip = (!roc && "no roc (run `just setup`, or set ROC)") || (!existsSync(host) && "the browser's host isn't built (just web-host)");

/** What of a module can be compared: its exports and imports (kind and name), its memory's and its
 * table's limits (in pages and in places), and how many functions it defines. */
function shape(bytes) {
	const module = new WebAssembly.Module(bytes);
	const made = {
		exports: WebAssembly.Module.exports(module).map((each) => `${each.kind} ${each.name}`).sort(),
		imports: WebAssembly.Module.imports(module).map((each) => `${each.kind} ${each.module}.${each.name}`).sort(),
	};
	let at = 8;
	const number = () => {
		let result = 0;
		let shift = 0;
		let byte;
		do {
			byte = bytes[at++];
			result |= (byte & 0x7f) << shift;
			shift += 7;
		} while (byte & 0x80);
		return result >>> 0;
	};
	const limits = () => {
		const flags = bytes[at++];
		return { min: number(), max: flags & 1 ? number() : null };
	};
	while (at < bytes.length) {
		const id = bytes[at++];
		const size = number();
		const start = at;
		if (id === 3) made.functions = number();
		if (id === 4 && number() === 1 && bytes[at++] === 0x70) made.table = limits();
		if (id === 5 && number() === 1) made.memory = limits();
		at = start + size;
	}
	return made;
}

test("rocx's link of a browser's wasm (its relocations kept) agrees with the compiler's own: the same exports and imports, the same memory and table", { skip }, () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-link-"));
	try {
		const client = join(dir, "client");
		const generated = spawnSync(rocxBinary(), ["generate", "examples/hello", "--client", client], { cwd: root, encoding: "utf8", env: { ...process.env, ROC: roc } });
		assert.equal(generated.status, 0, `${generated.stdout}${generated.stderr}`);
		const program = join(client, "main.roc");
		// The compiler's own: built, linked and optimized by `roc build`, as a one-page app ships.
		const theirs = join(dir, "theirs.wasm");
		const built = spawnSync(roc, ["build", "--target=wasm32", "--opt=size", "--specialize=yes", `--output=${theirs}`, program], { cwd: root, encoding: "utf8" });
		assert.ok(built.status === 0 || built.status === 2, `${built.stdout}${built.stderr}`);
		// rocx's: the same program's object, linked by rocx.
		const linked = spawnSync(rocxBinary(), ["internal"], { cwd: root, encoding: "utf8", env: { ...process.env, ROC: roc }, input: JSON.stringify({ fn: "linked", args: [{ program, on: join(root, "web", "platform", "main.roc"), scratch: join(dir, "scratch"), level: "size" }] }) });
		const answer = JSON.parse(linked.stdout || "{}");
		assert.ok(linked.status === 0 && typeof answer.ok === "string", `${linked.stdout}${linked.stderr}`);
		const [compilers, ours] = [shape(readFileSync(theirs)), shape(readFileSync(answer.ok))];
		const drifted = "rocx's link of a browser's wasm has drifted from the compiler's (rocx-cli/Static.roc's `link_args` is a copy of the fork's src/cli/linker.zig, its wasm32 arm: compare the two)";
		assert.deepEqual(ours.exports, compilers.exports, `${drifted}: the exports`);
		// An import Binaryen drops and rocx's link keeps: web/host's `Platform::part` (D-254), whose
		// one caller, `<Lazy>`'s `Host.part!`, an app without a part doesn't have. The linker keeps the
		// method for the `Platform` vtable, and so its import; Binaryen removes it, as no
		// `call_indirect` of its type is left. (A release builds a host without it: the `lazy`
		// feature is on where an app writes `<Lazy>`.)
		const vtableOnly = ["function env.js_part"];
		const kept = ours.imports.filter((each) => !vtableOnly.includes(each) || compilers.imports.includes(each));
		assert.deepEqual(kept, compilers.imports, `${drifted}: the imports`);
		assert.deepEqual(ours.memory, compilers.memory, `${drifted}: the memory's pages`);
		assert.deepEqual(ours.table, compilers.table, `${drifted}: the table's places`);
		assert.ok(compilers.functions > 0 && ours.functions >= compilers.functions, `rocx's module keeps every function the compiler's has after Binaryen: ${ours.functions} against ${compilers.functions}`);
		// And it has what the split reads: its relocations.
		const sections = WebAssembly.Module.customSections(new WebAssembly.Module(readFileSync(answer.ok)), "reloc.CODE");
		assert.equal(sections.length, 1, "linked with its relocations kept");
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
