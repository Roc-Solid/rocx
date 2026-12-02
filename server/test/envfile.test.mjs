// Settings in a file (D-088, D-098): the server reads the file `--env-file` names, and no other (a
// `.env` beside it isn't read unless named), into its environment before anything else starts, so
// `Env.var!` sees it (server/test/envfile, an app that answers `GET /env/<NAME>`). A variable the
// environment has keeps its value; the log names what was set and kept, never a value; a line that
// isn't a setting, or a named file that isn't there, stops the server, saying which. The parser's
// own tests are `dotenv.rs`'s, which `just test-engine` runs (`cargo test` in server/host).
//
// ROCX_TEST_OPT=speed builds the app optimized (`--opt=speed`) instead.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { buildApp, buildHost, hasRust, roc, root } from "../../test/repo.mjs";
import { stopped } from "./servers.mjs";

let hasRoc = true;
try {
	roc();
} catch {
	hasRoc = false;
}
const skip = (!hasRoc && "no roc (run `just setup`, or set ROC)") || (!hasRust() && "no Rust (run `just setup`)");

let dir;
let app;

/** A directory of its own with `files` in it, to start the server in. */
function place(files) {
	const at = mkdtempSync(join(dir, "start-"));
	for (const [name, text] of Object.entries(files)) writeFileSync(join(at, name), text);
	mkdirSync(join(at, "data"), { recursive: true });
	return at;
}

/** Starts the app in `cwd` with `flags` and `env` (beside the test's own, without the names the
 * tests use); resolves when it listens, or with its exit code and log when it stops first. */
function start(cwd, { flags = [], env = {} } = {}) {
	const inherited = { ...process.env };
	// DATABASE_URL too: the app is SQLite's, which a Postgres URL (just test's, CI's) would stop.
	for (const name of ["ENVFILE_ONE", "ENVFILE_TWO", "ENVFILE_QUOTED", "ENVFILE_KEPT", "ENVFILE_NAMED", "ROCX_ENV_FILE", "DATABASE_URL"]) delete inherited[name];
	const child = spawn(app, ["--port", "0", ...flags], { cwd, stdio: ["ignore", "ignore", "pipe"], env: { ...inherited, ROCX_LOG: "json", ...env } });
	let logged = "";
	return new Promise((resolve) => {
		child.stderr.on("data", (chunk) => {
			logged += chunk;
			const match = /rocx server: (http:\/\/\S+) /.exec(logged);
			if (match)
				resolve({
					url: match[1],
					logged: () => logged,
					env: async (name) => (await fetch(`${match[1]}/env/${name}`)).text(),
					stop: () => stopped(child, () => logged),
				});
		});
		// `close`, not `exit`: its stderr read to its end, so what it said last is in `logged`.
		child.on("close", (code) => resolve({ exited: code, logged: () => logged }));
	});
}

/** The log's lines, parsed. */
const lines = (server) =>
	server
		.logged()
		.split("\n")
		.filter((line) => line.startsWith("{"))
		.map((line) => JSON.parse(line));

before(() => {
	if (skip) return;
	dir = mkdtempSync(join(tmpdir(), "rocx-envfile-"));
	app = join(dir, "app");
	buildHost();
	buildApp(join(root, "server", "test", "envfile", "main.roc"), app, { opt: process.env.ROCX_TEST_OPT ?? "dev" });
});

after(() => {
	if (dir) rmSync(dir, { recursive: true, force: true });
});

test("--env-file's file is in its environment; the environment's own value wins, but not an empty one (D-202); the log names what it set and kept", { skip }, async () => {
	const cwd = place({ ".env": "# the app's settings\nENVFILE_ONE=from the file\nexport ENVFILE_TWO = two # a comment\nENVFILE_QUOTED=\"a \\\"quoted\\\" value\"\nENVFILE_KEPT=from the file\nENVFILE_EMPTY=from the file\n" });
	const server = await start(cwd, { flags: ["--env-file", ".env"], env: { ENVFILE_KEPT: "from the environment", ENVFILE_EMPTY: "" } });
	try {
		assert.equal(server.exited, undefined, server.logged());
		assert.equal(await server.env("ENVFILE_ONE"), "from the file");
		assert.equal(await server.env("ENVFILE_TWO"), "two");
		assert.equal(await server.env("ENVFILE_QUOTED"), 'a "quoted" value');
		assert.equal(await server.env("ENVFILE_KEPT"), "from the environment");
		assert.equal(await server.env("ENVFILE_EMPTY"), "from the file", "a name set with nothing in it takes the file's value");
		assert.equal(await server.env("ENVFILE_NOWHERE"), "(none)");
		const read = lines(server).find((line) => line.msg === "rocx server: settings read");
		assert.deepEqual({ file: read.file, set: read.set, kept: read.kept }, { file: ".env", set: "ENVFILE_ONE, ENVFILE_TWO, ENVFILE_QUOTED, ENVFILE_EMPTY", kept: "ENVFILE_KEPT" });
		assert.ok(!server.logged().includes("from the file"), "never a value on the log");
	} finally {
		await server.stop();
	}
});

test("without --env-file nothing is read, a .env where it starts neither, and nothing is said", { skip }, async () => {
	const server = await start(place({ ".env": "ENVFILE_ONE=from .env\n" }));
	try {
		assert.equal(await server.env("ENVFILE_ONE"), "(none)", "a .env beside the server isn't read unless named");
		assert.ok(!lines(server).some((line) => line.msg === "rocx server: settings read"));
	} finally {
		await server.stop();
	}
});

test("Env.var! answers a value without the spaces around it, and NotFound for one that is empty or only spaces (D-207)", { skip }, async () => {
	const server = await start(place({}), { env: { ENVFILE_EMPTY: "", ENVFILE_BLANK: "  \t ", ENVFILE_PADDED: "  a key\r\n" } });
	try {
		assert.equal(await server.env("ENVFILE_EMPTY"), "(none)");
		assert.equal(await server.env("ENVFILE_BLANK"), "(none)");
		assert.equal(await server.env("ENVFILE_PADDED"), "a key");
	} finally {
		await server.stop();
	}
});

test("--env-file names any file, and only that one is read", { skip }, async () => {
	const cwd = place({ ".env": "ENVFILE_ONE=from .env\n", "production.env": "ENVFILE_NAMED=from the named file\n" });
	const server = await start(cwd, { flags: ["--env-file=production.env"] });
	try {
		assert.equal(await server.env("ENVFILE_NAMED"), "from the named file");
		assert.equal(await server.env("ENVFILE_ONE"), "(none)");
	} finally {
		await server.stop();
	}
});

test("ROCX_ENV_FILE names nothing: a variable would reach every server started under it, a test's too", { skip }, async () => {
	const cwd = place({ "staging.env": "ENVFILE_NAMED=from staging\n" });
	const server = await start(cwd, { env: { ROCX_ENV_FILE: "staging.env" } });
	try {
		assert.equal(await server.env("ENVFILE_NAMED"), "(none)");
	} finally {
		await server.stop();
	}
});

test("the settings line is in the app's log format, as it is logged once the server listens", { skip }, async () => {
	const server = await start(place({ ".env": "ENVFILE_ONE=1\n" }), { flags: ["--env-file", ".env"], env: { ROCX_LOG: "pretty" } });
	try {
		assert.match(server.logged(), /^\d\d:\d\d:\d\d info  rocx server: settings read/m, server.logged());
	} finally {
		await server.stop();
	}
});

test("a line that isn't a setting, or a named file that isn't there, stops the server, saying which", { skip }, async () => {
	const broken = await start(place({ ".env": "ENVFILE_ONE=1\nthis is not a setting\n" }), { flags: ["--env-file", ".env"] });
	assert.equal(broken.exited, 2);
	assert.match(broken.logged(), /can't start.*\.env: line 2 isn't NAME=value/);
	const missing = await start(place({}), { flags: ["--env-file", "nowhere.env"] });
	assert.equal(missing.exited, 2);
	assert.match(missing.logged(), /can't start.*nowhere\.env: can't be read/);
});
