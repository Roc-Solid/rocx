// Every function Roc can call in the host says first that the host's code runs (D-057): its first
// line is `let _host = preempt::host();`, or, when it may end the call, `roc::hosted(|| {`, or
// `enter_host();` when it only ends it (a crash), neither with a guard for the jump to skip. The interrupt that cuts off a call past its time limit
// (`server/host/src/preempt.rs`) redirects a thread only while this flag says it runs Roc, so a
// function that forgot the line would let it land in the host's code, holding a lock. Read from the
// sources, so it needs no build: the functions the glue says the host defines for Roc (its runtime
// and hosted symbols, `roc_platform_abi.rs`), every function the host exports, and the `RocHost`
// callbacks the host hands Roc (`roc.rs`'s `host_*`) and the interrupt's own landing (`preempted`).
// The one engine's hosted functions (engine/src/hosted.rs, the server's symbols for web/platform's
// part of Host.roc since D-158) begin with `let _host = roc::entered();` (or `roc::hosted(|| {`), which sets
// the same flag through the server's hooks (`render::HOOKS`); those left out of the server's build
// (`#[cfg(not(feature = "server"))]`) are the server's own here. And server/platform/Host.roc's
// signals section, a copy of web/platform/Host.roc's declarations that nothing else checks, is
// compared with them: a type that drifted would break the C ABI hosted.rs implements unseen.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const src = join(dirname(fileURLToPath(import.meta.url)), "..", "host", "src");
const engine = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "engine", "src");
const glue = readFileSync(join(src, "roc_platform_abi.rs"), "utf8");
const sources = readdirSync(src)
	.filter((name) => name.endsWith(".rs") && name !== "roc_platform_abi.rs")
	.map((name) => ({ name, text: readFileSync(join(src, name), "utf8") }))
	.concat([{ name: "engine/src/hosted.rs", text: readFileSync(join(engine, "hosted.rs"), "utf8") }]);

/** The first line a guarded function's body begins with (`host()` alone in preempt.rs itself; the
 * engine's `roc::entered()`; `roc::hosted`'s body, in either; `enter_host()` where the call ends). */
const GUARD = /^(let _host = ((crate::)?(preempt::)?host\(\)|roc::entered\(\));|roc::hosted\(\|\||(preempt::)?enter_host\(\);)/;

/** Each `extern "C" fn` a source defines (not a declaration, nor a type): its name, whether it is
 * exported (`#[unsafe(no_mangle)]`), and what its body begins with. */
function definitions({ name: file, text }) {
	const found = [];
	for (const match of text.matchAll(/(#\[unsafe\(no_mangle\)\]\s*)?(?:pub )?(?:unsafe )?extern "C" fn (\w+)\(/g)) {
		let at = match.index + match[0].length;
		for (let depth = 1; depth > 0; at++) {
			if (text[at] === "(") depth++;
			else if (text[at] === ")") depth--;
		}
		const brace = text.indexOf("{", at);
		const semicolon = text.indexOf(";", at);
		if (semicolon !== -1 && semicolon < brace) continue;
		// Left out of the server's build of the engine: the server's own is in its sources.
		if (/#\[cfg\(not\(feature = "server"\)\)\]\s*$/.test(text.slice(0, match.index))) continue;
		found.push({ file, name: match[2], exported: Boolean(match[1]), body: text.slice(brace + 1).trimStart() });
	}
	return found;
}

/** The names a section of the glue declares, in its `unsafe extern "C" { … }` block. */
function declared(section) {
	const start = glue.indexOf(`// ${section}`);
	assert.ok(start >= 0, `the glue has a "${section}" section`);
	const open = glue.indexOf('unsafe extern "C" {', start);
	const close = glue.indexOf("\n}", open);
	return [...glue.slice(open, close).matchAll(/pub fn (\w+)\(/g)].map((match) => match[1]);
}

const defined = sources.flatMap(definitions);
const byName = new Map(defined.map((each) => [each.name, each]));

test("every function the glue says the host defines for Roc (its runtime and hosted symbols) is defined, and its first line says the host's code runs", () => {
	const wanted = [...declared("Runtime Symbols"), ...declared("Hosted Symbols")];
	assert.ok(wanted.length > 100, `the glue's runtime and hosted symbols: ${wanted.length}`);
	const missing = wanted.filter((name) => !byName.has(name));
	assert.deepEqual(missing, [], "declared by the glue, defined nowhere in the host's sources");
	const unguarded = wanted.filter((name) => !GUARD.test(byName.get(name).body));
	assert.deepEqual(unguarded, [], "Roc calls these: each must begin with `let _host = preempt::host();` or `roc::hosted(|| …)`");
});

test("every function the host exports, the RocHost callbacks it hands Roc, and the interrupt's landing begin with the same line", () => {
	const exported = defined.filter((each) => each.exported && each.name !== "main");
	assert.ok(exported.length > 100, `exported: ${exported.length}`);
	const callbacks = ["host_alloc", "host_dealloc", "host_realloc", "host_dbg", "host_expect_failed", "host_crashed", "preempted"].map((name) => byName.get(name));
	assert.ok(callbacks.every(Boolean), "roc.rs's RocHost callbacks and preempt.rs's landing are where this test looks");
	const unguarded = [...exported, ...callbacks].filter((each) => !GUARD.test(each.body)).map((each) => `${each.file}: ${each.name}`);
	assert.deepEqual(unguarded, [], "each must begin with `let _host = preempt::host();` or `roc::hosted(|| …)`");
});

test("the guard's trampoline says Roc runs only once its jump target is set, and the guard puts the flag back however its call ended", () => {
	const roc = sources.find((each) => each.name === "roc.rs").text;
	assert.match(roc, /extern "C" fn run<F: FnOnce\(\) -> R, R>\(data: \*mut c_void\) \{[\s\S]*?let was = preempt::enter_roc\(\);\s*slot\.out = Some\(call\(\)\);\s*preempt::restore\(was\);/);
	assert.match(roc, /let in_roc = preempt::in_roc\(\);[\s\S]*?rocx_guarded\(run::<F, R>[\s\S]*?preempt::restore\(in_roc\);/);
});

test("a host function that ends its call jumps from roc::hosted alone, whose body has let go of what it held", () => {
	const roc = sources.find((each) => each.name === "roc.rs").text;
	assert.match(roc, /pub fn hosted<T>\(body: impl FnOnce\(\) -> Result<T, Ended>\) -> T \{\s*let was = preempt::enter_host\(\);\s*match body\(\) \{/);
	const ends = sources.flatMap(({ name, text }) => [...text.matchAll(/^.*\broc::end\(.*$/gm)].map((match) => `${name}: ${match[0].trim()}`));
	assert.deepEqual(ends.sort(), ["hosted.rs: roc::end(cut_off())", "render.rs: roc::end(Ended::Crashed(why))", "render.rs: roc::end(Ended::Failed(why))"], "the interrupt's landing and the engine's hooks, which hold nothing");
});

/** A Host.roc's hosted functions, by name (`keep!`), each with its type, whitespace made single
 * (a type that goes on over more deeply indented lines joined to it). */
function hostedOf(file) {
	const found = new Map();
	const lines = readFileSync(file, "utf8").split("\n");
	for (let at = 0; at < lines.length; at++) {
		const match = /^\t([a-z_0-9]+!) : (.+)$/.exec(lines[at]);
		if (!match) continue;
		let type = match[2];
		while (at + 1 < lines.length && /^\t\t\S/.test(lines[at + 1]) && !/^\t\t#/.test(lines[at + 1])) type += ` ${lines[++at].trim()}`;
		found.set(match[1], type.replace(/\s+/g, " ").trim());
	}
	return found;
}

test("server/platform/Host.roc declares each of web/platform/Host.roc's hosted functions, with the same type: the engine defines them once (engine/src/hosted.rs) for both, and the modules the server copies from web/platform call them", () => {
	const platforms = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
	const web = hostedOf(join(platforms, "web", "platform", "Host.roc"));
	const server = hostedOf(join(platforms, "server", "platform", "Host.roc"));
	assert.ok(web.size > 60, `web/platform/Host.roc's hosted functions: ${web.size}`);
	const differ = [...web].filter(([name, type]) => server.get(name) !== type).map(([name, type]) => `${name} : ${type} (the server's: ${server.get(name) ?? "none"})`);
	assert.deepEqual(differ, [], "copy web/platform/Host.roc's declaration into server/platform/Host.roc's signals section");
});
