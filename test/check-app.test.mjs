// `rocx check [dir]`: an app checked from its sources (rocx build, then the compiler on its server's
// program and its browser's), every problem said at its .rocx line, never what an older build left.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { roc, rocxBinary } from "./repo.mjs";

const repo = join(dirname(fileURLToPath(import.meta.url)), "..");
const compiler = (() => {
	try {
		return roc();
	} catch {
		return null;
	}
})();
const skip = !compiler && "no roc (run `just setup`, or set ROC)";

const PAGE = `import pf.Html
import pf.Solid exposing [create_signal!]

view! = |_| {
	(count!, set_count!) = create_signal!(0.U64)
	<main>
		<button on:click={|| set_count!(count!() + 1)}>Clicked {count!()} times</button>
	</main>
}
`;

/** An app in a directory of its own: the page given (and `more` files), and the smallest program. */
function app(page, more = {}) {
	const dir = realpathSync(mkdtempSync(join(tmpdir(), "rocx-check-app-")));
	const platform = relative(dir, realpathSync(join(repo, "server", "platform", "main.roc")));
	const files = {
		"main.roc": `app [program] { pf: platform "${platform}" }

import Generated/App

program = App.program({
	init!: |_started| Ok({}),
})
`,
		"routes/+page.rocx": page,
		...more,
	};
	for (const [path, content] of Object.entries(files)) {
		mkdirSync(dirname(join(dir, path)), { recursive: true });
		writeFileSync(join(dir, path), content);
	}
	return dir;
}

const check = (dir, ...flags) => {
	const ran = spawnSync(rocxBinary(), ["check", ...flags, dir], { encoding: "utf8", env: { ...process.env, ROC: compiler, NO_COLOR: "1" } });
	// A signal or a failed spawn leaves no status: say which, so a failure says why.
	const why = ran.status === null ? `\n(rocx ${ran.signal ? `stopped by ${ran.signal}` : `didn't run: ${ran.error?.message}`})` : "";
	return { code: ran.status, said: `${ran.stdout ?? ""}${ran.stderr ?? ""}${why}` };
};

test("rocx check <dir>: a clean app passes (a number in a hole is text, D-070)", { skip }, () => {
	const dir = app(PAGE);
	try {
		const ran = check(dir);
		assert.equal(ran.code, 0, ran.said);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx check <dir>: from the sources, not an older build: a page broken after a clean build fails at its .rocx line", { skip }, () => {
	const dir = app(PAGE);
	try {
		assert.equal(check(dir).code, 0, "built and checked clean");
		// Broken since: a Bool, which a hole can't show. Nothing builds it again but the check.
		writeFileSync(join(dir, "routes", "+page.rocx"), PAGE.replace("Clicked {count!()} times", "Clicked {count!() > 2} times"));
		const ran = check(dir);
		assert.equal(ran.code, 1, ran.said);
		assert.match(ran.said, /routes\/\+page\.rocx:7:\d+/, "at the .rocx line");
		assert.match(ran.said, /Clicked \{count!\(\) > 2\} times/, "the .rocx line, quoted");
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx check <dir>: markup rocx refuses (a <Many> that is no component, D-169) fails with rocx's own problem, at its line", { skip }, () => {
	const dir = app(PAGE.replace("<button", "<Many count={3} />\n\t\t<button"));
	try {
		const ran = check(dir);
		assert.equal(ran.code, 1, ran.said);
		assert.match(ran.said, /routes\/\+page\.rocx:7:\d+: <Many> isn't a component here/);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx check <dir>: warnings alone exit 2; a directory with no routes/ is no app", { skip }, () => {
	const dir = app(PAGE.replace("\t(count!, set_count!)", "\tunused = 1\n\t(count!, set_count!)"));
	try {
		const ran = check(dir);
		assert.equal(ran.code, 2, ran.said);
		assert.match(ran.said, /unused variable[\s\S]*routes\/\+page\.rocx:5:2|routes\/\+page\.rocx:5:2[\s\S]*unused/);
		const none = check(join(dir, "routes"));
		assert.equal(none.code, 2);
		assert.match(none.said, /has no routes\//);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

// D-255: every problem of rocx's own is one line, `✗ file:line:column: reason` (the line quoted and a
// caret under the column), `✗ file:line: reason`, or `✗ file: reason` for a whole file or folder; ⚠
// for a warning. The file is the cwd's path to it.
const checkHere = (dir) => {
	const ran = spawnSync(rocxBinary(), ["check", "."], { cwd: dir, encoding: "utf8", env: { ...process.env, ROC: compiler, NO_COLOR: "1" } });
	return { code: ran.status, said: `${ran.stdout ?? ""}${ran.stderr ?? ""}` };
};

test("rocx check <dir>: rocx's own problems, each at its file and, where it has one, line and column, in one form (D-255)", { skip }, () => {
	const kinds = [
		{
			files: { "routes/+page.rocx": "import pf.Html\n\nview! = |_| <main><p>Hi</main>\n" },
			said: "✗ routes/+page.rocx:3:24: <p> is closed by </main>\n    view! = |_| <main><p>Hi</main>\n                           ^\n",
		},
		{
			files: { "routes/notes/+server.roc": 'get! = |_| Ok("a note")\n' },
			said: "✗ routes/notes/+server.roc:1: get! has no type annotation, and rocx build copies its types into Generated/Api, the app's contract (D-037): annotate it, as get! : { request : Server.Request, params : {}, context : c } => Try(…, Endpoint.Refusal)\n",
		},
		{
			files: { "routes/(admin)/+middleware.rocx": "middleware = 1\n" },
			said: "✗ routes/(admin)/+middleware.rocx: a directory's middleware is plain Roc: call it +middleware.roc\n",
		},
		{
			files: { "content/Posts/one.md": "---\ntitle: One\n---\nHi\n" },
			said: "✗ content/Posts: a collection's folder is named in lower case (`posts`, `blog-posts`): its module is named after it\n",
		},
	];
	for (const { files, said } of kinds) {
		const dir = app(PAGE, files);
		try {
			const ran = checkHere(dir);
			assert.equal(ran.code, 1, ran.said);
			assert.equal(ran.said, `${said}rocx check: .: rocx build failed\n`);
		} finally {
			rmSync(dir, { recursive: true, force: true });
		}
	}
	// A warning: the build goes on, and so does the check; it exits 2.
	const dir = app(PAGE, { "routes/old/+middleware.roc": "import pf.Middleware\n\nmiddleware = Middleware.same_origin()\n" });
	try {
		const ran = checkHere(dir);
		assert.equal(ran.code, 2, ran.said);
		assert.match(ran.said, /^⚠ routes\/old\/\+middleware\.roc: guards nothing: no page, endpoint or channel is in its directory or below it/m);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

// D-070: a match arm stays while its value changes. A component given the arm's value whose body
// reads it once never shows the new one (before D-070 the arm was made anew for each).
const PANEL = `import pf.Html
import pf.Solid exposing [untrack!]

Panel := [].{
	view! : { item : Str } => Html
	view! = |{ item }| {
		shown = item
		<p>{shown}</p>
	}
}
`;

const PICKING = `import pf.Html
import pf.Solid exposing [create_signal!]
import ../Panel

view! = |_| {
	(picked!, set_picked!) = create_signal!(Picked("one"))
	<main>
		{match picked!() {
			Picked(item) => <Panel item={item} />
			Nothing => <p>Nothing</p>
		}}
		<button on:click={|| set_picked!(Picked("two"))}>Two</button>
		<button on:click={|| set_picked!(Nothing)}>None</button>
	</main>
}
`;

test("rocx check <dir>: a match arm's value given to a component that reads it once is a warning at the call (exit 2); untrack! says one read is meant", { skip }, () => {
	const dir = app(PICKING, { "Panel.rocx": PANEL });
	try {
		const ran = check(dir);
		assert.equal(ran.code, 2, ran.said);
		assert.match(ran.said, /⚠ [^\n]*routes\/\+page\.rocx:9:\d+: item changes while the part showing it stays \(a match arm's value, or a \.map row's item\), and Panel reads item once, as it runs \([^)]*Panel\.rocx:7:\d+\)/);
		writeFileSync(join(dir, "Panel.rocx"), PANEL.replace("shown = item", "shown = untrack!(|| item)"));
		const meant = check(dir);
		assert.equal(meant.code, 0, meant.said);
		// Read where it is used: it follows.
		writeFileSync(join(dir, "Panel.rocx"), PANEL.replace("import pf.Solid exposing [untrack!]\n", "").replace("\t\tshown = item\n\t\t<p>{shown}</p>", "\t\t<p>{item}</p>"));
		const follows = check(dir);
		assert.equal(follows.code, 0, follows.said);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

// D-190: one use of every rule `rocx check --fix` has a rewrite for, as an app on rocx 2026.12.06 had
// it. `rocx check` names each; `--fix` rewrites them all, the header too; then the app checks clean,
// and a second `--fix` finds nothing.
const OLD_MAIN = (platform, packages) => `app [program] { device: "${packages}/device/main.roc", pf: platform "${platform}", storage: "${packages}/storage/main.roc" }

import Generated/App
import device.LocalStore
import storage.Storage
import Acme

program = App.program({
	init!: |_started| {
		_ = Acme.link!(Storage.from_url("memory:"))
		Ok({})
	},
	plugins: [LocalStore.plugin()],
})
`;

const OLD_ACME = `import pf.Endpoint
import storage.Storage as Files
import Generated/ApiNotesServer

Acme := [].{
	saved! = ApiNotesServer.post!

	link! : Try(Files.Bucket, [StorageErr(Str)]) => Str
	link! = |made|
		match made {
			Ok(bucket) => Files.signed_url!(bucket, "notes/7", { method: "PUT", expires_s: 60 }) ?? ""
			Err(_) => ""
		}

	weather : Endpoint({}, {}, Str)
	weather = Endpoint.remote("GET", "https://example.com/weather")
}
`;

const OLD_BADGE = `import pf.Html

Badge := [].{
	view : { label : Str } -> Html
	view = |{ label }| <b>{label}</b>
}
`;

const OLD_PAGE = `import pf.Html
import pf.Router exposing [use_submission!]
import device.Local
import ../Badge
import ../Generated/Api

view! = |_| {
	(size!, set_size!) = Local.signal!("acme.size", "small")
	saving = use_submission!(Api.post_notes({}))
	<main title="use_submission!(x)">
		<form action={saving.url()}><input name="title" /><button type="submit">Save</button></form>
		<button on:click={|| set_size!("large")}>{size!()}</button>
		<ul>{...["a", "b"].map(|name| <li key??={name}><Badge label??={name} /></li>)}</ul>
	</main>
}
`;

const NOTES = `import pf.Server
import pf.Endpoint

post! : { request : Server.Request, params : {}, context : c, body : { title : Str } } => Try(Server.Response, Endpoint.Refusal)
post! = |_| Ok(Server.redirect("/"))
`;

test("rocx check --fix <dir>: every rewritable rule rewritten, the header too; then the app checks clean, and again nothing changes (D-190)", { skip }, () => {
	const dir = app(OLD_PAGE, { "Acme.roc": OLD_ACME, "Badge.rocx": OLD_BADGE, "routes/api/notes/+server.roc": NOTES });
	try {
		const platform = relative(dir, realpathSync(join(repo, "server", "platform", "main.roc")));
		const packages = relative(dir, realpathSync(join(repo, "packages")));
		writeFileSync(join(dir, "main.roc"), OLD_MAIN(platform, packages));
		// The build stops at the first markup it refuses; past it, Retired names the rest.
		const before = check(dir);
		assert.equal(before.code, 1, before.said);
		assert.match(before.said, /routes\/\+page\.rocx:13:\d+: key is never left out: write key=\{…\}/);
		// Paths as rocx prints them, from the directory it runs in: here, from the app's.
		const here = (said) => said.replaceAll(new RegExp(`\\S*${basename(dir)}/`, "g"), "");
		const fixed = { ...check(dir, "--fix") };
		fixed.said = here(fixed.said);
		assert.equal(fixed.code, 0, fixed.said);
		for (const line of [
			/fixed Acme\.roc:2: import storage\.Storage → import file_storage\.FileStorage \(D-270\)/,
			/fixed Acme\.roc:3: \S*ApiNotesServer → \S*Route_ApiNotesServer/,
			/fixed Acme\.roc:11: "PUT" → Put/,
			/fixed Acme\.roc:16: "GET" → Get/,
			/fixed routes\/\+page\.rocx:13: key\?\?=\{…\} → key=\{…\} \(D-248\)/,
			/fixed routes\/\+page\.rocx:13: label\?\?=\{…\} → label=\{…\} \(D-248\)/,
			/fixed routes\/\+page\.rocx:2: use_submission! → use_action! \(D-264\)/,
			/fixed routes\/\+page\.rocx:9: use_submission! → use_action! \(D-264\)/,
			/fixed routes\/\+page\.rocx:3: import device\.Local → import device\.Storage \(D-270\)/,
			/fixed routes\/\+page\.rocx:8: Local → Storage \(D-270\)/,
			/fixed main\.roc:4: import device\.LocalStore → import device\.BrowserStorage \(D-270\)/,
			/fixed main\.roc:5: import storage\.Storage → import file_storage\.FileStorage \(D-270\)/,
			/fixed main\.roc:10: Storage → FileStorage \(D-270\)/,
			/fixed main\.roc:13: LocalStore → BrowserStorage \(D-270\)/,
			/fixed main\.roc:1: file_storage: "[^"]*\/packages\/file-storage\/main\.roc" in place of storage/,
		]) {
			assert.match(fixed.said, line);
		}
		const main = readFileSync(join(dir, "main.roc"), "utf8");
		assert.match(main.split("\n")[0], /^app \[program\] \{ device: "[^"]+", file_storage: "[^"]+", pf: platform "[^"]+" \}$/);
		assert.match(main, /plugins: \[BrowserStorage\.plugin\(\)\]/);
		const page = readFileSync(join(dir, "routes", "+page.rocx"), "utf8");
		assert.match(page, /import pf\.Router exposing \[use_action!\]\n/);
		assert.match(page, /saving = use_action!\(Api\.post_notes\(\{\}\)\)\n\t<main title="use_submission!\(x\)">/);
		assert.match(page, /<li key=\{name\}><Badge label=\{name\} \/><\/li>/);
		assert.match(readFileSync(join(dir, "Acme.roc"), "utf8"), /saved! = Route_ApiNotesServer\.post!\n/);
		const after = check(dir);
		assert.equal(after.code, 0, after.said);
		const written = () => ["main.roc", "Acme.roc", "Badge.rocx", "routes/+page.rocx"].map((file) => readFileSync(join(dir, file), "utf8"));
		const files = written();
		const again = check(dir, "--fix");
		assert.equal(again.code, 0, again.said);
		assert.match(again.said, /rocx check --fix: nothing to rewrite/);
		assert.deepEqual(written(), files);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx check --fix outside a git repository: git check-ignore ends at once, and rocx, writing it the app's paths, goes on (no SIGPIPE)", { skip }, () => {
	// More paths than a pipe holds (64 KiB), so writing them to git, which ends at once outside a
	// repository without reading them, meets a closed pipe every time, not only when git is quick.
	const long = "a".repeat(200);
	const many = Object.fromEntries(Array.from({ length: 400 }, (_, i) => [`notes/${long}/${long}${i}.roc`, "# A note.\n"]));
	const dir = app(PAGE, many);
	try {
		const fixed = check(dir, "--fix");
		assert.equal(fixed.code, 0, fixed.said);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

test("rocx check --fix: not with --sql or a command; a generated file and one git ignores are left as they are (D-190)", { skip }, () => {
	const both = spawnSync(rocxBinary(), ["check", "--fix", "--sql", "."], { encoding: "utf8" });
	assert.equal(both.status, 2);
	assert.match(both.stderr, /rocx check --fix: not with --sql/);
	const old = "import pf.Endpoint\n\nweather = Endpoint.remote(\"GET\", \"https://example.com/weather\")\n";
	const dir = app(PAGE, { "Kept.roc": old, "Ignored.roc": old, "Made.roc": `${old}\n# rocx: generated from Made.rocx: edit that file, not this one. Line N here is line N there.\n`, ".gitignore": "Ignored.roc\n" });
	try {
		spawnSync("git", ["init", "-q", dir]);
		const fixed = check(dir, "--fix");
		assert.match(fixed.said, /fixed \S*\/Kept\.roc:3: "GET" → Get/);
		assert.doesNotMatch(fixed.said, /fixed \S*\/(Ignored|Made)\.roc/);
		assert.equal(readFileSync(join(dir, "Kept.roc"), "utf8"), old.replace('"GET"', "Get"));
		assert.equal(readFileSync(join(dir, "Ignored.roc"), "utf8"), old);
		assert.ok(readFileSync(join(dir, "Made.roc"), "utf8").startsWith(old));
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
