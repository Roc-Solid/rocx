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

test("rocx check <dir>: markup rocx refuses (a <Show>, D-070) fails with rocx's own problem, at its line", { skip }, () => {
	const dir = app(PAGE.replace("<button", "<Show when!={count!() > 3}><p>Many</p></Show>\n\t\t<button"));
	try {
		const ran = check(dir);
		assert.equal(ran.code, 1, ran.said);
		assert.match(ran.said, /routes\/\+page\.rocx:7:\d+: <Show> is gone \(D-070\)/);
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

// D-190: one use of every rule `rocx check --fix` has a rewrite for, as an app on rocx 2026.11.29 had
// it. `rocx check` names each; `--fix` rewrites them all, the header too; then the app checks clean,
// and a second `--fix` finds nothing.
const OLD_MAIN = (packages) => `app [program] { ai: "${packages}/ai/main.roc", audio: "${packages}/audio/main.roc", auth: "${packages}/auth/main.roc", crypto: "${packages}/crypto/main.roc", forms: "${packages}/forms/main.roc", guard: "${packages}/guard/main.roc", pf: platform "PLATFORM", storage: "${packages}/storage/main.roc", stripe: "${packages}/stripe/main.roc", tools: "${packages}/tools/main.roc" }

import Generated/App
import guard.FlagStore
import audio.AudioPlayer
import storage.Storage
import stripe.Stripe
import ai.Ai
import Acme

program = App.program({
	init!: |_started| {
		Acme.started!()
		_ = Storage.from_url("memory:")
		Ok({})
	},
	database: Sqlite("data/acme.db"),
	plugins: [FlagStore.plugin({}), AudioPlayer.plugin({}), Stripe.plugin({ webhook_at: "/stripe/webhook" }), Ai.plugin({ model: "claude-sonnet-5-5" })],
})
`;

const OLD_ACME = `import pf.Log
import pf.Server
import pf.Middleware
import pf.HttpResponse
import forms.Date
import guard.Guard
import guard.Flag
import guard.Flags
import auth.Auth

Acme := [].{
	started! : () => {}
	started! = || Log.line!(Acme.label("2026-12-01"))

	label : Str -> Str
	label = |text|
		match Date.from_str(text) {
			Ok(day) => Date.to_str(day)
			Err(_) => "not a day"
		}

	fine : HttpResponse -> Bool
	fine = |response| response.ok

	signed_out : Server.Response -> Server.Response
	signed_out = |answer| Server.without_cookie(answer, "acme_session")

	beta_flag : Flag
	beta_flag = Flag.define("beta", "The beta", Flags.off)

	beta : Middleware({}, {})
	beta = Guard.feature(Acme.beta_flag, |_| Flags.anyone)

	google = { ..Auth.google, client_id_env: "ACME_GOOGLE_ID" }
}
`;

const OLD_WIDGETS = `import pf.Html

Widgets := [].{
	checkbox : Bool -> Html
	checkbox = |on| Html.void("input", [Html.attr_literal("type", "checkbox"), Html.flag("checked", on), Html.flag_of("disabled", || !on)])
}
`;

const OLD_PAGE = `import pf.Html
import pf.Endpoint
import pf.Solid exposing [create_signal!, latest!]
import ../Widgets
import ../Generated/Api

view! = |_| {
	(count!, set_count!) = create_signal!(0.U64)
	<main>
		<button on:click={|| set_count!(count!() + 1)} disabled?={count!() > 9}>Clicked {latest!(count!)} times</button>
		<p>{=count!()}</p>
		<a href={Endpoint.url_of(Api.get_api_stats({}).with_query("days=7"))}>The week</a>
		<p draggable="true" drag:data={[("text/plain", "Seven days")]}>Seven</p>
		{Widgets.checkbox(Bool.True)}
		<ul>{...[count!()].map(|n| <li key??={n.to_str()}>{n.to_str()}</li>)}</ul>
	</main>
}
`;

const STATS = `import pf.Server
import pf.Endpoint

get! : { request : Server.Request, params : {}, context : c } => Try(Str, Endpoint.Refusal)
get! = |_| Ok("7 days")
`;

test("rocx check --fix <dir>: every rewritable rule rewritten, the header too; then the app checks clean, and again nothing changes (D-190)", { skip }, () => {
	const dir = app(OLD_PAGE, { "Acme.roc": OLD_ACME, "Widgets.roc": OLD_WIDGETS, "routes/api/stats/+server.roc": STATS });
	try {
		const platform = relative(dir, realpathSync(join(repo, "server", "platform", "main.roc")));
		const packages = relative(dir, realpathSync(join(repo, "packages")));
		writeFileSync(join(dir, "main.roc"), OLD_MAIN(packages).replace("PLATFORM", platform));
		// The build stops at the first markup it refuses; past it, Retired names the rest.
		const before = check(dir);
		assert.equal(before.code, 1, before.said);
		assert.match(before.said, /routes\/\+page\.rocx:10:\d+: disabled\?= is gone/);
		// Paths as rocx prints them, from the directory it runs in: here, from the app's.
		const here = (said) => said.replaceAll(new RegExp(`\\S*${basename(dir)}/`, "g"), "");
		const fixed = { ...check(dir, "--fix") };
		fixed.said = here(fixed.said);
		assert.equal(fixed.code, 0, fixed.said);
		for (const line of [
			/fixed Acme\.roc:13: Log\.line!\(…\) → Log\.info!\(…, \{\}\) \(D-170\)/,
			/fixed Acme\.roc:4: HttpResponse → Http\.Response \(D-170\)/,
			/fixed Acme\.roc:5: import forms\.Date → import time\.Date \(D-176\)/,
			/fixed Acme\.roc:17: Date\.from_str → Date\.from_iso_str \(D-176\)/,
			/fixed Acme\.roc:26: Server\.without_cookie\(…\) → Server\.clear_cookie/,
			/fixed Acme\.roc:32: Guard\.feature\(…\) → FeatureFlags\.required\(…\)/,
			/fixed Acme\.roc:34: client_id_env: … → client_id!: \|\| Env\.var!\(…\) \?\? "" \(D-177\)/,
			/fixed Widgets\.roc:5: Html\.flag\(…\) → Html\.attr\(…\) \(D-180\)/,
			/fixed routes\/\+page\.rocx:10: disabled\?=\{…\} → disabled=\{…\} \(D-180\)/,
			/fixed routes\/\+page\.rocx:10: latest!\(read!\) → read!\(\) \(D-171\)/,
			/fixed routes\/\+page\.rocx:11: \{=…\} → \{…\} \(D-169\)/,
			/fixed routes\/\+page\.rocx:12: with_query\(text\) → with_query\(\[\{ name, value \}\]\) \(D-171\)/,
			/fixed routes\/\+page\.rocx:12: Api\.get_api_stats → Api\.get_stats \(D-215\)/,
			/fixed routes\/\+page\.rocx:13: drag:data=\{\[\(type, value\)\]\} → drag:data=\{\[\{ type, value \}\]\} \(D-216\)/,
			/fixed routes\/\+page\.rocx:15: key\?\?=\{…\} → key=\{…\} \(D-248\)/,
			/fixed main\.roc:4: FlagStore → FeatureFlags, in packages\/flags/,
			/fixed main\.roc:5: import audio\.AudioPlayer → import device\.AudioPlayer \(D-177\)/,
			/fixed main\.roc:18: Stripe\.plugin's webhook_at goes \(D-177\)/,
			/fixed main\.roc:18: model: "claude-sonnet-5-5" → model: Sonnet \(D-193\)/,
			/fixed main\.roc:6: import storage\.Storage → import file_storage\.FileStorage \(D-270\)/,
			/fixed main\.roc:14: Storage → FileStorage \(D-270\)/,
			/fixed main\.roc:1: file_storage: "[^"]*\/packages\/file-storage\/main\.roc" in place of storage/,
			/fixed main\.roc:1: device: "[^"]*\/packages\/device\/main\.roc" in place of audio/,
			/fixed main\.roc:1: flags: "[^"]*\/packages\/flags\/main\.roc" added/,
			/fixed main\.roc:1: time: "[^"]*\/packages\/time\/main\.roc" added/,
		]) {
			assert.match(fixed.said, line);
		}
		const main = readFileSync(join(dir, "main.roc"), "utf8");
		assert.match(main.split("\n")[0], /^app \[program\] \{ ai: "[^"]+", auth: "[^"]+", crypto: "[^"]+", device: "[^"]+", file_storage: "[^"]+", flags: "[^"]+", forms: "[^"]+", guard: "[^"]+", pf: platform "[^"]+", stripe: "[^"]+", time: "[^"]+", tools: "[^"]+" \}$/);
		assert.match(main, /plugins: \[FeatureFlags\.plugin\(\), AudioPlayer\.plugin\(\), Stripe\.plugin\(\{\}\), Ai\.plugin\(\{ model: Sonnet \}\)\]/);
		const page = readFileSync(join(dir, "routes", "+page.rocx"), "utf8");
		assert.match(page, /import pf\.Solid exposing \[create_signal!\]\n/);
		assert.match(page, /disabled=\{count!\(\) > 9\}>Clicked \{count!\(\)\} times<\/button>\n\t\t<p>\{count!\(\)\}<\/p>/);
		assert.match(page, /Api\.get_stats\(\{\}\)\.with_query\(\[\{ name: "days", value: "7" \}\]\)/);
		assert.match(page, /drag:data=\{\[\{ type: "text\/plain", value: "Seven days" \}\]\}/);
		assert.match(page, /<li key=\{n\.to_str\(\)\}>/);
		const after = check(dir);
		assert.equal(after.code, 0, after.said);
		const files = ["main.roc", "Acme.roc", "Widgets.roc", "routes/+page.rocx"].map((file) => readFileSync(join(dir, file), "utf8"));
		const again = check(dir, "--fix");
		assert.equal(again.code, 0, again.said);
		assert.match(again.said, /rocx check --fix: nothing to rewrite/);
		assert.deepEqual(["main.roc", "Acme.roc", "Widgets.roc", "routes/+page.rocx"].map((file) => readFileSync(join(dir, file), "utf8")), files);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

// D-215: an old Api name is said as the call found and its name now, from the app's own endpoints
// (routes/api/space/ here, and nothing else), and --fix rewrites it.
test("rocx check <dir>: an Api name with its old api_ is named at its line with its name now, and --fix rewrites it (D-215)", { skip }, () => {
	const page = `import pf.Html
import ../Generated/Api

view! = |_| {
	space = Api.get_api_space({}).read!()
	<main>{space}</main>
}
`;
	const dir = app(page, { "routes/api/space/+server.roc": STATS });
	try {
		const before = check(dir);
		assert.equal(before.code, 1, before.said);
		assert.match(before.said, /routes\/\+page\.rocx:5: Api\.get_api_space is Api\.get_space now \(D-215\): an endpoint's name in Api leaves out a leading api\//);
		assert.doesNotMatch(before.said, /tasks/);
		const fixed = check(dir, "--fix");
		assert.equal(fixed.code, 0, fixed.said);
		assert.match(fixed.said, /routes\/\+page\.rocx:5: Api\.get_api_space → Api\.get_space \(D-215\)/);
		assert.match(readFileSync(join(dir, "routes", "+page.rocx"), "utf8"), /space = Api\.get_space\(\{\}\)\.read!\(\)/);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

// D-216: lists of pairs where records are taken now. Each is named at its line with what it is now;
// --fix moves each list whole, the lists in its values and what is appended to it too, and a value
// of more than one line as roc fmt writes it; an app's own Object tag is its own; a list with pairs
// a function makes is left whole, and named with why. Then the app checks clean.
const PAIRS_MAIN = (platform, packages) => `app [program] { pf: platform "${platform}", tools: "${packages}/tools/main.roc" }

import Generated/App
import Acme
import Own

program = App.program({
	init!: |_started| {
		Acme.traced!(Acme.event("a", Own.size(Own.sample)))
		Ok({})
	},
})
`;

const PAIRS_ACME = `import pf.Trace
import tools.JsonValue

Acme := [].{
	traced! : JsonValue => {}
	traced! = |json| {
		Trace.baggage!([("tenant", Text("acme"))])
		Trace.set!([
			("kind", match json {
				Null => Text("none")
				_ => Text("some")
			}),
		])
	}

	event : Str, U64 -> JsonValue
	event = |id, size| Object([("category", Object([("id", String(id))]))].append(("size", Number(size.to_str()))))
}
`;

const PAIRS_OWN = `Own := [Leaf(Str), Object(List((Str, Own)))].{
	sample : Own
	sample = Object([("a", Leaf("b"))])

	size : Own -> U64
	size = |own|
		match own {
			Leaf(text) => text.count_utf8_bytes()
			Object(pairs) => pairs.len()
		}
}
`;

const PAIRS_MADE = `import tools.JsonValue

Made := [].{
	all : List(Str) -> JsonValue
	all = |keys| Object([("all", Object(keys.map(|key| (key, String(key)))))])
}
`;

test("rocx check --fix <dir>: lists of pairs where records are taken now, named and moved whole, or left whole and named (D-216)", { skip }, () => {
	const dir = app(PAGE, { "Acme.roc": PAIRS_ACME, "Own.roc": PAIRS_OWN, "Made.roc": PAIRS_MADE });
	try {
		const platform = relative(dir, realpathSync(join(repo, "server", "platform", "main.roc")));
		const packages = relative(dir, realpathSync(join(repo, "packages")));
		writeFileSync(join(dir, "main.roc"), PAIRS_MAIN(platform, packages).replace("import Own\n", "import Own\nimport Made\n").replace("Ok({})", "_ = Made.all([])\n\t\tOk({})"));
		const before = check(dir);
		assert.equal(before.code, 1, before.said);
		assert.match(before.said, /Acme\.roc:7: \[\("tenant", Text\("acme"\)\)\] given to Trace\.baggage! is \[\{ name: "tenant", value: Text\("acme"\) \}\] now \(D-216\)/);
		assert.match(before.said, /Acme\.roc:8: .* given to Trace\.set! is \[\{ name: "kind", value: match json \{/);
		assert.match(before.said, /Acme\.roc:17: \[\("category", Object\(\[\("id", String\(id\)\)\]\)\)\]\.append\(\("size", Number\(s… given to Object is \[\{ name: "category", value: Object\(\[\{ name: "id", value: String\(id\) \}… now \(D-216\)/);
		assert.match(before.said, /Made\.roc:5: .* given to Object is a list of records now \(D-216\), never of pairs; rocx check --fix leaves it, as \(key, String\(key\)\) in it is a pair it can't move/);
		assert.doesNotMatch(before.said, /Own\.roc/);
		const fixed = check(dir, "--fix");
		assert.match(fixed.said, /fixed \S*Acme\.roc:7: \[\("…", …\)\] → \[\{ name: "…", value: … \}\] \(D-216\)/);
		const acme = readFileSync(join(dir, "Acme.roc"), "utf8");
		assert.match(acme, /Trace\.baggage!\(\[\{ name: "tenant", value: Text\("acme"\) \}\]\)/);
		assert.match(acme, /Trace\.set!\(\[\n\t\t\t\{\n\t\t\t\tname: "kind",\n\t\t\t\tvalue: match json \{\n\t\t\t\t\tNull => Text\("none"\)\n\t\t\t\t\t_ => Text\("some"\)\n\t\t\t\t\},\n\t\t\t\},\n\t\t\]\)/);
		assert.match(acme, /Object\(\[\{ name: "category", value: Object\(\[\{ name: "id", value: String\(id\) \}\]\) \}\]\.append\(\{ name: "size", value: Number\(size\.to_str\(\)\) \}\)\)/);
		assert.equal(readFileSync(join(dir, "Own.roc"), "utf8"), PAIRS_OWN);
		assert.equal(readFileSync(join(dir, "Made.roc"), "utf8"), PAIRS_MADE);
		// roc fmt has nothing to change in what --fix wrote.
		const formatted = spawnSync(compiler, ["fmt", "--check", join(dir, "Acme.roc")], { encoding: "utf8" });
		assert.equal(formatted.status, 0, `${formatted.stdout}${formatted.stderr}`);
		// What it left, written by hand as it says; then the app checks clean.
		writeFileSync(join(dir, "Made.roc"), PAIRS_MADE.replace('[("all", Object(keys.map(|key| (key, String(key)))))]', '[{ name: "all", value: Object(keys.map(|key| { name: key, value: String(key) })) }]'));
		const after = check(dir);
		assert.equal(after.code, 0, after.said);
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
	const old = "import pf.Log\n\nsaid! = || Log.line!(\"hi\")\n";
	const dir = app(PAGE, { "Kept.roc": old, "Ignored.roc": old, "Made.roc": `${old}\n# rocx: generated from Made.rocx: edit that file, not this one. Line N here is line N there.\n`, ".gitignore": "Ignored.roc\n" });
	try {
		spawnSync("git", ["init", "-q", dir]);
		const fixed = check(dir, "--fix");
		assert.match(fixed.said, /fixed \S*\/Kept\.roc:3: Log\.line!/);
		assert.doesNotMatch(fixed.said, /fixed \S*\/(Ignored|Made)\.roc/);
		assert.equal(readFileSync(join(dir, "Kept.roc"), "utf8"), "import pf.Log\n\nsaid! = || Log.info!(\"hi\", {})\n");
		assert.equal(readFileSync(join(dir, "Ignored.roc"), "utf8"), old);
		assert.ok(readFileSync(join(dir, "Made.roc"), "utf8").startsWith(old));
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
