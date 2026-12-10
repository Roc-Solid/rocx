// `rocx check --sql` (D-058), end to end: test/sql-check, a SQLite app whose statements and rows
// (`Db.all!`'s, `Db.one!`'s and `Db.maybe!`'s, D-096, D-242; typed inline, or by an alias of the
// module's, Aliases.roc) are right or wrong on purpose, built and checked, on SQLite
// and on Turso; the server's Postgres test app, whose wrong statements are its tests of what
// fails; an app with no SQL needs no server. rocx's own scan, row types and report are tested by its expects (rocx-cli/Sql.roc),
// packages/dbcheck's rules by its own, the server's `--describe-sql` by server/test.
//
// Needs the toolchain (`just setup`: Roc, and Rust for the host); Postgres (DATABASE_URL) for one.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, relative } from "node:path";
import { hasRust, roc, root, rocxBinary } from "./repo.mjs";

let hasRoc = true;
try {
	roc();
} catch {
	hasRoc = false;
}
const skip = (!hasRoc && "no roc (run `just setup`, or set ROC)") || (!hasRust() && "no Rust (run `just setup`)");
const skipDb = skip || (!process.env.DATABASE_URL && "no DATABASE_URL (`just db` starts a Postgres)");

/** `rocx check --sql` with `args`, from the repo, DATABASE_URL unset unless `environment` sets it:
 * its exit code, stdout and stderr. */
function check(args, environment = {}) {
	const env = { ...process.env, ROC: roc() };
	delete env.DATABASE_URL;
	Object.assign(env, environment);
	const ran = spawnSync(rocxBinary(), ["check", "--sql", ...args], { cwd: root, env, encoding: "utf8" });
	return { status: ran.status, out: ran.stdout, err: ran.stderr };
}

/** A problem at a call as rocx says it (D-255), given as `file:line:column: reason`: that, marked
 * ✗, then the file's line (`lines`, or the file's, read from the repo) and a caret under the
 * column, after the line's own indent. */
function spotted(at, lines = null) {
	const [, file, line, column, reason] = /^(.+?):(\d+):(\d+): ([\s\S]*)$/.exec(at);
	const text = (lines ?? readFileSync(join(root, file), "utf8").split("\n"))[line - 1];
	const indent = /^[ \t]*/.exec(text)[0].slice(0, column - 1);
	return [`✗ ${file}:${line}:${column}: ${reason}`, `    ${text}`, `    ${indent}${" ".repeat(column - 1 - indent.length)}^`];
}

test("rocx check --sql: each statement the engine refuses, each call whose parameters don't match it, and each row that doesn't fit its columns (a field the statement lacks, a type its values can't decode into, a nullable column read as a plain value), at its line, its type inline or an alias (of the module's own, or one it keeps to itself, written out; of the row, or of what the rows come in), read from a binding or the function's result (its body on the line after too); rows not read counted beside those checked, SQL not checked as calls, each listed with --verbose with why; exit 1", { skip }, () => {
	const { status, out } = check([join("test", "sql-check"), "--verbose"]);
	assert.equal(status, 1, out);
	assert.deepEqual(out.trimEnd().split("\n"), [
		...[
			"test/sql-check/Aliases.roc:31:19: `id` isn't a column the statement returns (it returns idd, body)",
			"test/sql-check/Aliases.roc:38:9: `body` isn't a column the statement returns (it returns id, text)",
			"test/sql-check/Aliases.roc:58:3: `body` isn't a column the statement returns (it returns id, text)",
			"test/sql-check/Aliases.roc:68:9: `id` isn't a column the statement returns (it returns idd, body)",
			"test/sql-check/Store.roc:33:13: SQLite refuses it: no such column: bodyy in select bodyy as body from notes at offset 7",
			"test/sql-check/Store.roc:37:16: parameter $2 is given, and the statement doesn't use it",
			"test/sql-check/Store.roc:54:10: `body` is read as an integer, and notes.body is a TEXT (text)",
			"test/sql-check/Store.roc:62:10: `note` is read as a plain value, and notes.note may be null (it has no `not null`): read it as Db.Nullable(…)",
			"test/sql-check/Store.roc:70:10: `title` isn't a column the statement returns (it returns id)",
			"test/sql-check/Store.roc:86:9: `note` is read as a plain value, and notes.note may be null (it has no `not null`): read it as Db.Nullable(…)",
			"test/sql-check/Store.roc:98:9: `note` is read as a plain value, and notes.note may be null (it has no `not null`): read it as Db.Nullable(…)",
		].flatMap((at) => spotted(at)),
		"test/sql-check/Aliases.roc:44:15: rows not read: the call isn't a binding's whole value (`rows : List(T)`) nor a function's body, and the check doesn't follow its rows' type through the code around it (`Ok(…)` or a helper around it, `.map_ok(…)` after it, a match's arm)",
		"test/sql-check/Aliases.roc:52:15: rows not read: their type names Pair, which Aliases.roc keeps to itself and which takes parameters: rocx writes out only a plain alias",
		"test/sql-check/Store.roc:41:14: not checked: Db.unchecked",
		"test/sql-check/Store.roc:76:22: not checked: its SQL is interpolated",
		"rocx check --sql: 18 statements checked on SQLite (the rows of 14 against their records, 2 not read): 11 problems, 2 calls not checked (--verbose lists them, and the rows not read)",
	]);
});

test("rocx check --sql --engine turso: a SQLite app's statements on Turso, which says it its own way", { skip }, () => {
	const { status, out } = check([join("test", "sql-check"), "--engine", "turso"]);
	assert.equal(status, 1, out);
	const lines = out.trimEnd().split("\n");
	assert.match(lines.find((line) => line.includes("bodyy")), /^✗ test\/sql-check\/Store\.roc:33:13: Turso refuses it: .*bodyy/);
	assert.equal(lines.at(-1), "rocx check --sql: 18 statements checked on Turso (the rows of 14 against their records, 2 not read): 11 problems, 2 calls not checked (--verbose lists them, and the rows not read)");
});

/** Where rocx reports each call in `file` (from the repo) whose text starts with `call`:
 * `file:line:column`, the column the call's, a tab one column. Found by its text, so the file's
 * lines can move; `offset` puts them in the file's order, the report's. */
function callsAt(file, call) {
	const text = readFileSync(join(root, file), "utf8");
	const found = [];
	for (let offset = text.indexOf(call); offset !== -1; offset = text.indexOf(call, offset + 1)) {
		const before = text.slice(0, offset);
		found.push({ offset, at: `${file}:${before.split("\n").length}:${offset - before.lastIndexOf("\n")}` });
	}
	assert.ok(found.length > 0, `no ${call} in ${file}`);
	return found;
}

test("rocx check --sql on Postgres: the server's test app, on a scratch database made beside DATABASE_URL, finds exactly the statements its tests make fail on purpose; its other rows fit", { skip: skipDb }, () => {
	const { status, out, err } = check([join("server", "test", "app")], { DATABASE_URL: process.env.DATABASE_URL, FIXTURE_KEY: "set" });
	assert.equal(status, 1, out + err);
	const app = "server/test/app/main.roc";
	const wrong = (call, said) => callsAt(app, call).map(({ offset, at }) => ({ offset, line: `${at}: ${said}` }));
	const problems = [
		...wrong('Db.all!("select x from unnest($1) as x"', "Postgres refuses it: 42725: function unnest(unknown) is not unique"),
		...wrong('Db.all!("select null::text as \\"maybe?\\""', "`maybe` isn't a column the statement returns (it returns maybe?)"),
		...wrong('Db.run!("insert into nowhere values (1)"', 'Postgres refuses it: 42P01: relation "nowhere" does not exist'),
	]
		.sort((a, b) => a.offset - b.offset)
		.map(({ line }) => line);
	// The statements and the rows checked counted, not written in: the server's test app gains
	// statements as its tests do. What is wrong is exact.
	const said = out.trimEnd().split("\n");
	assert.deepEqual(said.slice(0, -1), problems.flatMap((at) => spotted(at)));
	assert.match(said.at(-1), new RegExp(`^rocx check --sql: \\d+ statements checked on Postgres \\(the rows of \\d+ against their records\\): ${problems.length} problems$`));
});

test("rocx dev's check (rocx check --sql --server --quiet): the server it built, none built again; what is wrong said the same; an app with no SQL says nothing", { skip }, () => {
	const run = (args) => spawnSync(rocxBinary(), ["check", "--sql", ...args], { cwd: root, env: { ...process.env, ROC: roc(), DATABASE_URL: "" }, encoding: "utf8" });
	// The first test built test/sql-check's server.
	const built = join(root, "test", "sql-check", "build", "sql", "server");
	const checked = run([join("test", "sql-check"), "--server", built, "--quiet"]);
	assert.equal(checked.status, 1, checked.stderr);
	assert.equal(checked.stdout.trimEnd().split("\n").at(-1), "rocx check --sql: 18 statements checked on SQLite (the rows of 14 against their records, 2 not read): 11 problems, 2 calls not checked (--verbose lists them, and the rows not read)");
	assert.doesNotMatch(checked.stdout + checked.stderr, /building/);
	const quiet = run([join("examples", "hello"), "--quiet"]);
	assert.equal(quiet.status, 0, quiet.stderr);
	assert.equal(quiet.stdout + quiet.stderr, "");
});

test("rocx check --sql --engine takes sqlite or turso, and says so of another word: nothing built", { skip }, () => {
	const ran = spawnSync(rocxBinary(), ["check", "--sql", join("examples", "hello"), "--engine", "postgres"], { cwd: root, env: { ...process.env, ROC: roc() }, encoding: "utf8" });
	assert.equal(ran.status, 2, ran.stderr);
	assert.match(ran.stderr, /^rocx check --sql --engine: sqlite or turso \(.*\), not postgres; without it, the app's own database is asked\n$/);
	assert.equal(ran.stdout, "");
});

/** A SQLite app outside the repo (one the working directory doesn't hold), its Store module's
 * `definitions` (lines) after a row of its own type read right, checked with test/sql-check's server (the first
 * test built it), as rocx dev checks with the server it built: its directory as the check names it,
 * the lines of its Store.roc, and what the check did. */
function outside(definitions) {
	const app = realpathSync(mkdtempSync(join(tmpdir(), "rocx-sql-check-")));
	const platform = relative(app, join(root, "server", "platform", "main.roc"));
	writeFileSync(join(app, "main.roc"), `app [program] { pf: platform ${JSON.stringify(platform)} }\n\nimport pf.Server\nimport Store\n\nprogram = {\n\tinit!: |_started| Ok({}),\n\trespond!: |_, _| Server.response({ body: Text(if (Store.ids!().is_ok()) "ok" else "failed") }),\n\tdatabase: Sqlite("data/check.db"),\n\tmigrations: [],\n\tactors: [],\n\tplugins: [],\n\troutes: [],\n}\n`);
	const store = [
		"import pf.Db",
		"",
		"Store := [].{",
		"\t## A row of the module's own type: the check app imports the module, and compiles it.",
		"\tRow : { id : I64 }",
		"",
		"\t## Right.",
		"\tids! : () => Try(List(Row), [DbErr(Str), BadRow(Str)])",
		'\tids! = || Db.all!("select id from notes", [])',
		...definitions,
		"}",
		"",
	];
	writeFileSync(join(app, "Store.roc"), store.join("\n"));
	const built = join(root, "test", "sql-check", "build", "sql", "server");
	try {
		return { shown: relative(root, app), store, ...check([app, "--server", built]) };
	} finally {
		rmSync(app, { recursive: true, force: true });
	}
}

test("rocx check --sql: an app the working directory doesn't hold has its rows checked too (packages/dbcheck named from where both are)", { skip }, () => {
	const titles = '\ttitles! = || Db.all!("select id from notes", [])';
	const { shown, store, status, out, err } = outside(["", "\t## Wrong: a field the statement doesn't return.", "\ttitles! : () => Try(List({ title : Str }), [DbErr(Str), BadRow(Str)])", titles]);
	assert.equal(status, 1, out + err);
	assert.deepEqual(out.trimEnd().split("\n"), [
		...spotted(`${shown}/Store.roc:${store.indexOf(titles) + 1}:${titles.indexOf("Db.") + 1}: \`title\` isn't a column the statement returns (it returns id)`, store),
		"rocx check --sql: 2 statements checked on SQLite (the rows of 2 against their records): 1 problem",
	]);
});

test("rocx check --sql: a check app that doesn't compile fails the check, though every statement is right, saying where and what the compiler said; not every row was checked", { skip }, () => {
	const { shown, store, status, out, err } = outside(["", "\t## Broken on purpose: the check app's copy of this module doesn't compile.", "\tbroken : Str", "\tbroken = 1"]);
	assert.equal(status, 1, out + err);
	const lines = out.trimEnd().split("\n");
	// Where the compiler says it is: the number, in the check app's copy of Store.roc.
	const line = store.indexOf("\tbroken = 1") + 1;
	assert.equal(lines[0], `rocx check --sql: the check app didn't compile, so not every row was checked: type mismatch at ${shown}/build/sql/check/Store.roc:${line}:${"\tbroken = ".length + 1}`);
	assert.ok(lines.includes("  broken = 1"), out);
	assert.equal(lines.at(-1), "rocx check --sql: 1 statement checked on SQLite (not every row checked: the check app didn't compile): no problems");
});

test("rocx check --sql: an app with no SQL is fine, and builds nothing", { skip }, () => {
	const { status, out, err } = check([join("examples", "hello")]);
	assert.equal(status, 0, out + err);
	assert.equal(out.trimEnd(), "rocx check --sql: no statements to check");
	assert.doesNotMatch(err, /building/);
});

test("rocx check --sql: a directory with no main.roc is refused, saying what to give", { skip }, () => {
	const { status, err } = check(["test"]);
	assert.equal(status, 2);
	assert.match(err, /test has no main\.roc: give the app's directory/);
});
