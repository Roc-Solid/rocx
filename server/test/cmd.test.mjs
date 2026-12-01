// Programs and files on the server (`Cmd`, `File`, D-185): an app (server/test/cmd) that runs one
// case a path. A command runs with its arguments, its directory and an added variable, its exit
// code and its two outputs apart, or merged in order, or its code alone; it is given its input; its
// time limit kills it and what it started (a command that leaves something running behind it
// doesn't hold its answer up); its output is cut at its cap, the cut said; a program that isn't
// there is `CantStart`; and a command running doesn't hold the server's other requests up. Every
// `File` function, each once.
//
// Needs the toolchain (`just setup`: Roc, Rust).
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { buildApp, buildHost, hasRust, roc, root, start, syncShared } from "../build.mjs";

let hasRoc = true;
try {
	roc();
} catch {
	hasRoc = false;
}
const skip = (!hasRoc && "no roc (run `just setup`, or set ROC)") || (!hasRust() && "no Rust (run `just setup`)");

let dir;
let work;
let server;

before(async () => {
	if (skip) return;
	// The app here is SQLite's, which a Postgres URL in the environment (`just db`'s, CI's
	// test-server job's) would stop at its start: the server this file starts inherits it.
	delete process.env.DATABASE_URL;
	dir = mkdtempSync(join(tmpdir(), "rocx-cmd-"));
	mkdirSync(join(dir, "work"));
	work = realpathSync(join(dir, "work"));
	syncShared();
	buildHost();
	const executable = join(dir, "server");
	buildApp(join(root, "server", "test", "cmd", "main.roc"), executable);
	const context = join(dir, "context");
	writeFileSync(context, work);
	mkdirSync(join(dir, "run"));
	process.chdir(join(dir, "run"));
	server = await start(executable, ["--context-file", context]);
});

after(async () => {
	await server?.stop();
	if (dir) rmSync(dir, { recursive: true, force: true });
});

const get = async (path) => (await fetch(`${server.url}${path}`)).text();

test("cmd: a command's arguments, directory, variable, code and outputs", { skip }, async () => {
	assert.equal(await get("/output"), `code: 3\nstdout: hi there\n${work}\n\nstderr: oops\n`);
});

test("cmd: merged output in order, a code alone, an input", { skip }, async () => {
	assert.equal(await get("/merged"), "code: 0\noutput: one\ntwo\nthree\n");
	assert.equal(await get("/status"), "code: 7");
	assert.equal(await get("/stdin"), "code: 0\nstdout: fed to it\nstderr: ");
});

test("cmd: clear_env starts it with only what is given after", { skip }, async () => {
	// The server's environment (HOME, PATH, any secret) doesn't reach it, nor a variable given
	// before the clear; the program is still found.
	assert.equal(await get("/clear"), "code: 0\nstdout: ONLY=kept\n\nstderr: ");
});

test("cmd: the time limit kills it and what it started", { skip }, async () => {
	const began = Date.now();
	const said = await get("/timeout");
	const took = Date.now() - began;
	assert.match(said, /^code: 137\nstdout: started\n\nstderr: sh: killed after 300 ms, its time limit$/);
	assert.ok(took < 3000, `answered after ${took} ms`);
});

test("cmd: output past the cap is cut, and says so", { skip }, async () => {
	const said = await get("/cap");
	const stdout = said.split("\nstderr:")[0].replace("code: 0\nstdout: ", "");
	// 1000 bytes of "y\n" end in a line break, so the note follows them at once.
	assert.equal(stdout, `${"y\n".repeat(500)}… cut at 1000 bytes of 100000`);
});

test("cmd: a program that isn't there can't start", { skip }, async () => {
	assert.match(await get("/missing"), /^cant start: no-such-program-anywhere: /);
});

test("cmd: a command running doesn't hold other requests up", { skip }, async () => {
	const sleeping = get("/sleep");
	await new Promise((resolve) => setTimeout(resolve, 100));
	const began = Date.now();
	assert.equal(await get("/ping"), "pong");
	assert.ok(Date.now() - began < 500, "the ping waited for the sleep");
	assert.match(await sleeping, /^code: 0/);
});

test("file: each function once", { skip }, async () => {
	assert.equal(
		await get("/files"),
		[
			"make_dirs: ok",
			"write: ok",
			"read: hello",
			"write_bytes: ok",
			"read_bytes: 3",
			"list: b,y.bin",
			"exists: True",
			"is_dir: True",
			"modified: True",
			"copy: ok",
			"copied: hello",
			"rename: ok",
			"create_new: made",
			"create_new again: exists",
			"symlink: ok",
			"through link: hello",
			"real_path ends: True",
			"delete: ok",
			"exists after delete: False",
			"delete nothing: ok",
			"read missing: names the path",
		].join("\n"),
	);
});
