// Other apps' server halves (`Wasm.migrate!`, `Wasm.respond!`, server/host's wasm.rs): an app
// (server/test/wasm) that hands every request to a module, a tiny one built here from
// server/test/wasm/module (the contract's exports and the host's imports, with no app), on a data
// directory of its own. Until its directory is migrated the module answers nothing (503, naming the
// migration); migrated once, it is compiled once and started once; precompiled (`--precompile`), it
// is loaded rather than compiled; it answers, reads and writes its database file under the host's
// locks (requests at once, answered in turn by the space's one instance, each count), writes and
// deletes its journal; a crash it guards is caught inside it; a loop with no end runs out of fuel
// and is a 502, and the module answers the next request; memory past its cap (64 MiB) is refused; a
// fetch reaches a URL it is allowed, by address, and is refused one it isn't, and a name that leads
// to a private address. With short limits (`WASM_*`): a request that waits too long for the busy
// instance is refused busy; an idle instance is let go of and the next request starts another; an
// unused module is unloaded and loaded again; a directory nothing holds is closed.
//
// Needs the toolchain (`just setup`: Roc, Rust with wasm32, Zig).
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createServer } from "node:http";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { buildApp, buildHost, hasRust, roc, root, start, syncShared, zig } from "../build.mjs";
import { until } from "../../packages/testing/server.mjs";

let hasRoc = true;
try {
	roc();
} catch {
	hasRoc = false;
}
const skip = (!hasRoc && "no roc (run `just setup`, or set ROC)") || (!hasRust() && "no Rust (run `just setup`)");

let dir;
let server;
let upstream;
let executable;
let module;

/** The test module, built for wasm32 (cargo's static library, linked by Zig's wasm-ld). */
function buildModule(out) {
	const crate = join(root, "server", "test", "wasm", "module");
	const target = join(dir, "module-target");
	const built = spawnSync("cargo", ["build", "--release", "--target", "wasm32-unknown-unknown", "--target-dir", target], { cwd: crate, encoding: "utf8" });
	assert.equal(built.status, 0, built.stderr);
	const exports = ["rocx_migrate", "rocx_start", "rocx_handle", "rocx_input", "rocx_output_ptr", "rocx_output_len", "rocx_call", "__stack_pointer"].map((name) => `--export=${name}`);
	const library = join(target, "wasm32-unknown-unknown", "release", "librocx_wasm_test_module.a");
	const linked = spawnSync(zig(), ["wasm-ld", "--no-entry", "--whole-archive", library, "--allow-undefined", ...exports, "-o", out], { encoding: "utf8" });
	assert.equal(linked.status, 0, linked.stderr);
}

before(async () => {
	if (skip) return;
	// The app here is SQLite's, which a Postgres URL in the environment (`just db`'s, CI's
	// test-server job's) would stop at its start: the servers this file starts inherit it.
	delete process.env.DATABASE_URL;
	dir = mkdtempSync(join(tmpdir(), "rocx-wasm-"));
	syncShared();
	buildHost();
	module = join(dir, "test.wasm");
	buildModule(module);
	executable = join(dir, "server");
	buildApp(join(root, "server", "test", "wasm", "main.roc"), executable);
	// What the module may fetch: this test's own server, by address, and by a name for it.
	upstream = createServer((request, response) => response.end(`upstream: ${request.url}`));
	await new Promise((resolve) => upstream.listen(0, "127.0.0.1", resolve));
	const port = upstream.address().port;
	const context = join(dir, "context");
	writeFileSync(context, [module, join(dir, "projects", "acme"), `http://127.0.0.1:${port}/allowed/`, `http://localhost:${port}/`].join("\n"));
	mkdirSync(join(dir, "run"));
	process.chdir(join(dir, "run"));
	server = await start(executable, ["--context-file", context]);
});

after(async () => {
	await server?.stop();
	upstream?.close();
	if (dir) rmSync(dir, { recursive: true, force: true });
});

const get = async (path) => {
	const response = await fetch(`${server.url}${path}`);
	return { status: response.status, text: await response.text() };
};

const migrate = async (url) => (await fetch(`${url}/__migrate`, { method: "POST" })).status;

test("wasm: a module answers once migrated, compiled and started once", { skip }, async () => {
	// Not migrated: no answer, and the migration it waits for named.
	assert.deepEqual(await get("/hello"), { status: 503, text: "not migrated: test/0001" });
	assert.equal(await migrate(server.url), 204);
	assert.equal(await migrate(server.url), 204);
	assert.deepEqual(await get("/hello?x=1"), { status: 200, text: "hello from the module: GET /hello?x=1" });
	assert.deepEqual(await get("/nope"), { status: 404, text: "no such path" });
	// Each once, on the log, whose lines may come a moment after the answers (a pipe and a thread of
	// its own): waited for, then counted.
	const said = (pattern) => server.said().match(pattern)?.length ?? 0;
	await until(() => said(/the test module migrated/g) && said(/wasm: compiled/g) && said(/the test module started/g), { what: "the migration, the compile and the start on the log" });
	assert.equal(said(/the test module migrated/g), 1);
	assert.equal(said(/wasm: compiled/g), 1);
	assert.equal(said(/the test module started/g), 1);
});

test("wasm: a module precompiled by the server (--precompile) is loaded, not compiled", { skip }, async () => {
	const precompiled = join(dir, "test.cwasm");
	const made = spawnSync(executable, ["--precompile", module, precompiled], { encoding: "utf8" });
	assert.equal(made.status, 0, made.stderr);
	const context = join(dir, "context-precompiled");
	writeFileSync(context, [precompiled, join(dir, "projects", "precompiled")].join("\n"));
	const other = await start(executable, ["--context-file", context]);
	try {
		assert.equal(await migrate(other.url), 204);
		const answered = await fetch(`${other.url}/hello`);
		assert.deepEqual({ status: answered.status, text: await answered.text() }, { status: 200, text: "hello from the module: GET /hello" });
		await until(() => /wasm: loaded/.test(other.said()), { what: "the load on the log" });
		assert.doesNotMatch(other.said(), /wasm: compiled/);
	} finally {
		await other.stop();
	}
	// What isn't a module isn't precompiled; and a .cwasm this server's wasmtime didn't make is
	// refused as it loads, not run.
	assert.notEqual(spawnSync(executable, ["--precompile", context, join(dir, "not.cwasm")], { encoding: "utf8" }).status, 0);
	const bogus = join(dir, "bogus.cwasm");
	writeFileSync(bogus, "not a module this wasmtime made");
	const bogusContext = join(dir, "context-bogus");
	writeFileSync(bogusContext, [bogus, join(dir, "projects", "bogus")].join("\n"));
	const third = await start(executable, ["--context-file", bogusContext]);
	try {
		const refused = await fetch(`${third.url}/hello`);
		assert.equal(refused.status, 502);
		assert.match(await refused.text(), /bogus\.cwasm/);
	} finally {
		await third.stop();
	}
});

test("wasm: its database file, under the host's locks; requests at once, answered in turn by one instance", { skip }, async () => {
	const first = Number((await get("/count")).text);
	await Promise.all(Array.from({ length: 40 }, () => get("/count")));
	assert.equal(Number((await get("/count")).text), first + 41);
	assert.deepEqual(await get("/journal"), { status: 200, text: "journal there: 1, gone after: 1" });
	// The space has one instance: 40 requests at once waited for it rather than starting more.
	assert.equal(server.said().match(/the test module started/g)?.length ?? 0, 1);
});

test("wasm: a crash it guards is caught inside it; a loop with no end runs out, and the next request is answered", { skip }, async () => {
	assert.deepEqual(await get("/crash"), { status: 500, text: "crashed, and caught: 1" });
	const spun = await get("/spin");
	assert.equal(spun.status, 502);
	assert.match(spun.text, /the app stopped: it ran out of (fuel|time)/);
	assert.equal((await get("/hello")).status, 200);
});

test("wasm: memory past the instance's cap (64 MiB) is refused", { skip }, async () => {
	assert.deepEqual(await get("/grow"), { status: 200, text: "grown: 4294967295" });
	// 1,100 pages of 64 KiB is past 64 MiB; 900 isn't.
	assert.deepEqual(await get("/grow?1100"), { status: 200, text: "grown: 4294967295" });
	assert.match((await get("/grow?900")).text, /^grown: \d+$/);
});

test("wasm: a fetch reaches what it is allowed, and nothing else", { skip }, async () => {
	const port = upstream.address().port;
	assert.deepEqual(await get(`/fetch?http://127.0.0.1:${port}/allowed/x`), { status: 200, text: "fetched: 200" });
	assert.deepEqual(await get(`/fetch?http://127.0.0.1:${port}/other`), { status: 200, text: "fetched: -1" });
	assert.deepEqual(await get("/fetch?http://example.com/"), { status: 200, text: "fetched: -1" });
	// Allowed by name, but the name leads to this machine.
	assert.deepEqual(await get(`/fetch?http://localhost:${port}/`), { status: 200, text: "fetched: -1" });
	// Said on the log, which may come a moment after the answer (a pipe and a thread of its own).
	await until(() => /localhost is a private address/.test(server.said()), { what: "the refusal on the log" });
});

test("wasm: with short limits, a busy instance refuses past the wait, and what's unused goes and comes back", { skip }, async () => {
	const context = join(dir, "context-short");
	writeFileSync(context, [module, join(dir, "projects", "short")].join("\n"));
	const limits = { WASM_WAIT_S: "0.3", WASM_IDLE_S: "0.6", WASM_MODULE_IDLE_S: "1.2" };
	Object.assign(process.env, limits);
	let short;
	try {
		short = await start(executable, ["--context-file", context]);
	} finally {
		for (const name of Object.keys(limits)) delete process.env[name];
	}
	const ask = async (path) => {
		const response = await fetch(`${short.url}${path}`);
		return { status: response.status, text: await response.text() };
	};
	const said = (pattern) => short.said().match(pattern)?.length ?? 0;
	try {
		assert.equal(await migrate(short.url), 204);
		assert.deepEqual(await ask("/hello"), { status: 200, text: "hello from the module: GET /hello" });
		// Busy: while one request holds the instance for a second, another waits 0.3 s, then is refused.
		const sleeping = ask("/sleep?1000");
		await new Promise((resolve) => setTimeout(resolve, 100));
		assert.deepEqual(await ask("/hello"), { status: 503, text: "busy" });
		assert.deepEqual(await sleeping, { status: 200, text: "slept" });
		// A request that waits less than the limit is answered once the instance is free.
		const held = ask("/sleep?150");
		await new Promise((resolve) => setTimeout(resolve, 30));
		assert.equal((await ask("/hello")).status, 200);
		await held;
		assert.equal(said(/the test module started/g), 1);
		// Idle past 0.6 s: the instance is let go of, and the next request starts another.
		await until(() => said(/wasm: an idle instance let go of/g) >= 1, { what: "an idle instance let go of", ms: 5000 });
		assert.equal((await ask("/hello")).status, 200);
		await until(() => said(/the test module started/g) === 2, { what: "a second start" });
		// Unused past 1.2 s, with no instance: the module is unloaded and its directory closed; the
		// next request loads (compiles) it again.
		await until(() => said(/wasm: a module unloaded/g) >= 1 && said(/wasm: a directory closed/g) >= 1, { what: "the module unloaded and the directory closed", ms: 8000 });
		assert.equal(said(/wasm: compiled/g), 1);
		assert.deepEqual(await ask("/hello"), { status: 200, text: "hello from the module: GET /hello" });
		await until(() => said(/wasm: compiled/g) === 2, { what: "the module compiled again" });
		assert.match(short.said(), /"memory_bytes":\d+/);
	} finally {
		await short?.stop();
	}
});
