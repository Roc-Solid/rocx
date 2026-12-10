import { after, before, describe, test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { dirname, join, relative } from "node:path";
import { build } from "../rocx-cli/rocx.mjs";
import { rootModule, routesModule, routeTable } from "../rocx-cli/rocx.mjs";
import { appModule, catalogHtml, storyIds } from "../rocx-cli/rocx.mjs";
import { RocxError, transpileModule } from "../rocx-cli/rocx.mjs";
import { eachEngine, findChrome, launchEngine } from "../web/test/browser.mjs";
import { spawnSync } from "node:child_process";
import { rocxBinary, root as repo } from "./repo.mjs";

const CALLOUT = `import pf.Html
import pf.Router

Callout := [].{
	view : { kind : Str, children : List(Html) } -> Html
	view = |{ kind, children }| <aside class={kind}>{...children}</aside>

	<story name="Tip">
		<Callout kind="tip"><p>Short.</p></Callout>
	</story>

	<story name="Where it is">
		<Callout kind="note"><p>{Router.location!().path}</p></Callout>
	</story>
}
`;

test("stories: each is a definition in its place, its lines kept: an effect's name, given nothing, run where it is rendered", () => {
	const { code, stories } = transpileModule(CALLOUT, "Ui/Callout.rocx", { module: "Ui/Callout" });
	const lines = code.split("\n");
	assert.equal(lines[7], "\tstory_tip! = || Html.join([");
	assert.equal(lines[8], '\t\tCallout.view({ kind: "tip", children: [Html.element("p", [], [Html.text("Short."),]),], }),', "a pure component, called where it is written");
	assert.equal(lines[9], "\t])");
	assert.equal(lines[11], "\tstory_where_it_is! = || Html.join([");
	assert.match(lines[12], /Html\.hole_of\(\|\| Html\.hole\(Router\.location!\(\)\.path\)\)/, "what it needs, it asks for, as a component does");
	assert.equal(lines[14], "}");
	assert.deepEqual(stories, [
		{ component: "Callout", name: "Tip", def: "story_tip!", line: 8, tested: false },
		{ component: "Callout", name: "Where it is", def: "story_where_it_is!", line: 12, tested: false },
	]);
	const source = 'import pf.Html\n\nCounter := [].{\n\tview! : { start : I64 } => Html\n\tview! = |{ start }| <button>{start.to_str()}</button>\n\n\t<story name="At three">\n\t\t<Counter start={3} />\n\t</story>\n}\n';
	const counter = transpileModule(source, "Counter.rocx", { module: "Counter", views: { Counter: "view!" } });
	assert.equal(counter.code.split("\n")[7], "\t\tHtml.component(|| Counter.view!({ start: || 3, })),", "an effectful one, put off, given getters (D-039)");
	assert.deepEqual(counter.stories, [{ component: "Counter", name: "At three", def: "story_at_three!", line: 7, tested: false }]);
});

test("stories: one with a test is a record of what checks its page and its view, each on the lines it was written on (D-224)", () => {
	const source = [
		"import pf.Html",
		"",
		"Nav := [].{",
		"\tview : { email : Str } -> Html",
		"\tview = |{ email }| <nav>{email}</nav>",
		"",
		'\t<story name="Signed in" test={|page| {',
		'\t\texpect page.contains("ada@example.com")',
		'\t\texpect !page.contains("}>")',
		"\t}}>",
		'\t\t<Nav email="ada@example.com" />',
		"\t</story>",
		"",
		"\t<story",
		'\t\tname="Signed out"',
		'\t\ttest={|page| { expect page.contains("<nav>") }}',
		"\t>",
		'\t\t<Nav email="" />',
		"\t</story>",
		"",
		"\t<story",
		'\t\tname="Plain"',
		"\t>",
		'\t\t<Nav email="" />',
		"\t</story>",
		"}",
		"",
	].join("\n");
	const { code, stories } = transpileModule(source, "Nav.rocx", { module: "Nav", views: { Nav: "view" } });
	const lines = code.split("\n");
	assert.equal(lines[25], "}", "a line for a line: the block closes where it did");
	// The function as written, where it was written: a failed expect names the story's own line.
	assert.equal(lines[6], "\tstory_signed_in = { test: |page| {");
	assert.equal(lines[7], '\t\texpect page.contains("ada@example.com")');
	assert.equal(lines[8], '\t\texpect !page.contains("}>")', "a string's brackets aren't the tag's");
	assert.equal(lines[9], "\t}, view!: || Html.join([");
	assert.match(lines[10], /^\t\tNav\.view\(\{ email: "ada@example\.com", \}\),$/);
	assert.equal(lines[11], "\t]) }");
	// A tag over several lines keeps them.
	assert.deepEqual(lines.slice(13, 17), ["\tstory_signed_out = {", "", ' test: |page| { expect page.contains("<nav>") },', " view!: || Html.join(["]);
	assert.deepEqual(lines.slice(20, 23), ["\tstory_plain! =", "", " || Html.join(["]);
	assert.deepEqual(stories, [
		{ component: "Nav", name: "Signed in", def: "story_signed_in", line: 7, tested: true },
		{ component: "Nav", name: "Signed out", def: "story_signed_out", line: 14, tested: true },
		{ component: "Nav", name: "Plain", def: "story_plain!", line: 21, tested: false },
	]);
});

test("stories: a story is a component's, named, and only one by each name", () => {
	const refused = (source, options = {}) => {
		try {
			transpileModule(source, "T.rocx", options);
		} catch (error) {
			assert.ok(error instanceof RocxError, `expected a RocxError, got ${error}`);
			return `${error.line}:${error.column}: ${error.reason}`;
		}
		assert.fail("expected the source to be refused");
	};
	assert.match(refused('import pf.Html\n\n<story name="Tip"><p>x</p></story>\n'), /^3:1: a <story> goes in a component's block/);
	assert.match(refused("import pf.Html\n\nT := [].{\n\t<story><p>x</p></story>\n}\n"), /^4:2: a <story> is named/);
	assert.match(refused('import pf.Html\n\nT := [].{\n\t<story name="1st"><p>x</p></story>\n}\n'), /starts with a letter/);
	// What a story takes: its name, then a test or nothing (D-224).
	assert.match(refused('import pf.Html\n\nT := [].{\n\t<story name="Tip" class="x"><p>x</p></story>\n}\n'), /^4:2: a <story> is named, and may say what its page must have/);
	assert.match(refused('import pf.Html\n\nT := [].{\n\t<story test={|page| {}} name="Tip"><p>x</p></story>\n}\n'), /^4:2: a <story> is named/, "its name first");
	assert.match(refused('import pf.Html\n\nT := [].{\n\t<story name="Tip" test={|page| {><p>x</p></story>\n}\n'), /^4:25: this \{ is never closed/);
	assert.match(refused('import pf.Html\n\nT := [].{\n\t<story name="Tip" test={|_| {}}><p>x</p></story>\n\t<story name="tip"><p>y</p></story>\n}\n'), /^5:2: T has a story "Tip" already/, "with a test or without, one name");
	assert.match(refused('import pf.Html\n\nT := [].{\n\t<story name="Tip" test={ }><p>x</p></story>\n}\n'), /^4:25: a story's test is a function of its page/);
	assert.match(refused('import pf.Html\n\nT := [].{\n\t<story name="Tip"><p>x</p></story>\n\t<story name="tip!"><p>y</p></story>\n}\n'), /^5:2: T has a story "Tip" already/);
	// Deeper in a definition, `<story>` is an element like any other.
	const { stories } = transpileModule("import pf.Html\n\nT := [].{\n\tview : {} -> Html\n\tview = |_|\n\t\t<story><p>x</p></story>\n}\n", "T.rocx");
	assert.deepEqual(stories, []);
});

test("stories: each at an id under /__rocx/stories, the component's name left out when it is the module's", () => {
	const placed = storyIds([
		{ file: "Ui/Callout.rocx", module: "Ui/Callout", component: "Callout", name: "Tip", def: "story_tip", line: 6 },
		{ file: "stories/Landing.rocx", module: "stories/Landing", component: "Split", name: "Wide hero", def: "story_wide_hero", line: 9 },
	]);
	assert.deepEqual(placed.map(({ id, alias }) => ({ id, alias })), [
		{ id: "Ui/Callout/tip", alias: "StoryUiCallout" },
		{ id: "stories/Landing/Split/wide-hero", alias: "StoryStoriesLanding" },
	]);
	assert.throws(
		() => storyIds([
			{ file: "A.rocx", module: "A", component: "A", name: "Tip", def: "story_tip", line: 3 },
			{ file: "A.rocx", module: "A", component: "A", name: "Tip!", def: "story_tip_", line: 4 },
		]),
		/A.rocx:4: the story "Tip!" would be at \/__rocx\/stories\/A\/tip, as A.rocx:3's is/,
	);
});

test("stories: the catalog is a page of its own, with the stories it is given, drafts (stories/) first", () => {
	const html = catalogHtml(
		[
			{ id: "Ui/Callout/tip", file: "Ui/Callout.rocx", component: "Callout", name: "</script> tip", line: 6 },
			{ id: "stories/Landing/today", file: "stories/Landing.rocx", component: "Landing", name: "Today", line: 17 },
		],
		{ title: "site", root: "/app" },
	);
	assert.match(html, /^<!doctype html>/);
	assert.match(html, /<title>Stories · site<\/title>/);
	const list = JSON.parse(/const STORIES = (\[.*\]);/.exec(html)[1]);
	assert.deepEqual(list, [
		{ id: "stories/Landing/today", file: "stories/Landing.rocx", component: "Landing", name: "Today", line: 17, kind: "draft", path: "/app/stories/Landing.rocx" },
		{ id: "Ui/Callout/tip", file: "Ui/Callout.rocx", component: "Callout", name: "</script> tip", line: 6, kind: "component", path: "/app/Ui/Callout.rocx" },
	]);
	assert.equal(html.match(/<\/script>/g).length, 1, "a name can't end the script");
});

eachEngine("stories: the catalog in a browser", (engine) => {
	test("the catalog marks the stories this browser hasn't shown as new, folds the side's parts and widens it, and keeps all three", async () => {
		const html = catalogHtml(
			[
				{ id: "stories/Landing/today", file: "stories/Landing.rocx", component: "Landing", name: "Today", line: 5 },
				{ id: "Ui/Callout/tip", file: "Ui/Callout.rocx", component: "Callout", name: "Tip", line: 6 },
				{ id: "Ui/Callout/warning", file: "Ui/Callout.rocx", component: "Callout", name: "Warning", line: 10 },
				{ id: "Ui/Badge/label", file: "Ui/Badge.rocx", component: "Badge", name: "Label", line: 4 },
			],
			{ title: "site", root: "/app" },
		);
		const server = createServer((request, response) => {
			response.setHeader("content-type", "text/html; charset=utf-8");
			response.end(request.url === "/__rocx/stories" ? html : `<!doctype html><title>${request.url}</title><p>a story</p>`);
		});
		await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
		const url = `http://127.0.0.1:${server.address().port}/__rocx/stories`;
		const browser = await launchEngine(engine);
		try {
			const page = await browser.page();
			const dots = () => page.eval(`[...document.querySelectorAll("#list .stories .dot")].map((dot) => dot.closest("a").textContent)`);
			const news = () => page.eval(`document.getElementById("news").hidden ? null : document.getElementById("new-count").textContent`);
			await page.goto(url);
			// The first visit shows the first story, so it is seen; the rest are new, and so are the
			// parts and components that hold them.
			assert.deepEqual(await dots(), ["Tip", "Warning", "Label"]);
			assert.equal(await news(), "3 new");
			assert.deepEqual(await page.eval(`[...document.querySelectorAll(".part-head")].map((head) => head.querySelector(".dot")?.title ?? null)`), [null, "3 new"], "Components has three; Drafts none");
			assert.deepEqual(await page.eval(`[...document.querySelectorAll("#list .component")].filter((row) => row.querySelector(".dot")).map((row) => row.querySelector(".open .name").textContent)`), ["Callout", "Badge"]);
			// N opens the next new one; it is seen, and its bar says it is new to this visit.
			await page.press("n");
			await page.wait(`location.hash === "#Ui/Callout/tip" && document.querySelector("#list .stories a.on")?.textContent === "Tip"`);
			assert.deepEqual(await dots(), ["Warning", "Label"]);
			assert.equal(await page.eval(`document.querySelector(".bar .fresh")?.textContent`), "New");
			// Side by side, each of a component's stories is seen; the one seen first here says so.
			await page.goto(`${url}#side/Ui/Callout.rocx%23Callout`);
			await page.wait(`document.querySelectorAll(".cell").length === 2`);
			const cells = () => page.eval(`[...document.querySelectorAll(".cell")].map((cell) => [cell.querySelector("header a").textContent, Boolean(cell.querySelector(".fresh"))])`);
			assert.deepEqual(await cells(), [["Tip", true], ["Warning", true]], "both seen for the first time in this visit");
			assert.deepEqual(await dots(), ["Label"]);
			// A reload is a new visit: both were seen in the last, so neither is new.
			await page.eval("window.before = true");
			await page.reload();
			await page.wait(`!window.before && document.readyState === "complete" && document.querySelectorAll(".cell").length === 2`);
			assert.deepEqual(await cells(), [["Tip", false], ["Warning", false]]);
			assert.deepEqual(await dots(), ["Label"]);
			// Searching for "new" finds what hasn't been seen.
			await page.type("#find", "new");
			assert.deepEqual(await page.eval(`[...document.querySelectorAll("#list .stories a")].map((a) => a.textContent)`), ["Label"]);
			await page.eval(`(() => { const find = document.getElementById("find"); find.value = ""; find.dispatchEvent(new Event("input")); })()`);
			// Mark all seen: no dots, and a reload has none either.
			await page.click("#seen-all");
			assert.deepEqual([await dots(), await news()], [[], null]);
			await page.goto(url);
			assert.deepEqual([await dots(), await news()], [[], null], "what is seen is kept");

			// Folding: the Components part, then (unfolded) a component; each kept, and opening a story
			// in one unfolds it.
			const listed = () => page.eval(`[...document.querySelectorAll("#list .stories a, #list .component .open .name")].map((node) => node.textContent)`);
			assert.deepEqual(await listed(), ["Landing", "Today", "Callout", "Tip", "Warning", "Badge", "Label"]);
			await page.click('.part[data-kind="component"] .part-head');
			assert.deepEqual(await listed(), ["Landing", "Today"]);
			assert.equal(await page.eval(`document.querySelector('.part[data-kind="component"] .part-head').getAttribute("aria-expanded")`), "false");
			await page.goto(url);
			assert.deepEqual(await listed(), ["Landing", "Today"], "a folded part is kept");
			await page.type("#find", "warn");
			assert.deepEqual(await listed(), ["Callout", "Warning"], "a search shows every match, folded or not");
			await page.eval(`(() => { const find = document.getElementById("find"); find.value = ""; find.dispatchEvent(new Event("input")); })()`);
			await page.click('.part[data-kind="component"] .part-head');
			await page.click('#list [data-key="Ui/Callout.rocx#Callout"]');
			assert.deepEqual(await listed(), ["Landing", "Today", "Callout", "Badge", "Label"]);
			await page.goto(url);
			assert.deepEqual(await listed(), ["Landing", "Today", "Callout", "Badge", "Label"], "a folded component is kept");
			await page.goto(`${url}#Ui/Callout/warning`);
			await page.wait(`document.querySelector("#list .stories a.on")?.textContent === "Warning"`);
			assert.deepEqual(await listed(), ["Landing", "Today", "Callout", "Tip", "Warning", "Badge", "Label"], "a story opened is never folded away");

			// The side's edge drags it wider; the width is kept; a double click puts it back.
			const width = () => page.eval(`Math.round(document.getElementById("side").getBoundingClientRect().width)`);
			const before = await width();
			const grip = await page.center("#grip");
			await page.mouseDrag(grip, { x: grip.x + 120, y: grip.y }, { steps: 3 });
			assert.ok(Math.abs((await width()) - (before + 120)) <= 2, `dragged from ${before} to ${await width()}`);
			await page.goto(url);
			assert.ok(Math.abs((await width()) - (before + 120)) <= 2, "the width is kept");
			await page.eval(`document.getElementById("grip").dispatchEvent(new MouseEvent("dblclick", { bubbles: true }))`);
			assert.equal(await width(), before);
			assert.deepEqual(page.errors, [], "the catalog threw nothing");
		} finally {
			await browser.close();
			server.close();
		}
	});

	test("videos shown together play in step from one transport, which pauses, seeks and steps them; stories from anywhere are compared side by side", async () => {
		const html = catalogHtml(
			[
				{ id: "Intro/wide", file: "Intro.rocx", component: "Intro", name: "Wide", line: 5 },
				{ id: "Intro/tall", file: "Intro.rocx", component: "Intro", name: "Tall", line: 9 },
				{ id: "Ui/Badge/label", file: "Ui/Badge.rocx", component: "Badge", name: "Label", line: 4 },
			],
			{ title: "site", root: "/app", render: "/rocx/bin/rocx" },
		);
		assert.match(html, /const RENDER = "\/rocx\/bin\/rocx";/);
		// Its own icon, inline (every app's catalog has it, with nothing to serve): the bird on an open book.
		assert.match(html, /<link rel="icon" href="data:image\/svg\+xml,%3Csvg /);
		// A story with a player as packages/video renders one: live, its scrubber seeks it and pauses it,
		// and its element says where it is.
		const player = (frames, scaled = false) =>
			`<!doctype html><div class="video${scaled ? " video-scale" : ""}" data-rocx-video="" data-live="yes" data-fps="30" data-frames="${frames}" data-width="1920" data-frame="${frames - 1}" data-playing="yes"><input class="video-seek" type="range" hidden></div>` +
			`<script>const p = document.querySelector("[data-rocx-video]"); p.querySelector("input").addEventListener("input", (e) => { p.dataset.frame = e.target.value; p.dataset.playing = "no"; });</script>`;
		const pages = { "/__rocx/stories": html, "/__rocx/stories/Intro/wide": player(90, true), "/__rocx/stories/Intro/tall": player(60) };
		const server = createServer((request, response) => {
			response.setHeader("content-type", "text/html; charset=utf-8");
			response.end(pages[request.url] ?? `<!doctype html><title>${request.url}</title><p>a story</p>`);
		});
		await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
		const url = `http://127.0.0.1:${server.address().port}/__rocx/stories`;
		const browser = await launchEngine(engine);
		try {
			const page = await browser.page();
			const frames = () => page.eval(`[...document.querySelectorAll("#stage iframe")].map((frame) => Number(frame.contentDocument.querySelector("[data-rocx-video]")?.dataset.frame ?? -1))`);
			const seek = (ms) => page.eval(`(() => { const scrub = document.getElementById("scrub"); scrub.value = "${ms}"; scrub.dispatchEvent(new Event("input")); })()`);
			// Both of Intro's stories side by side: the transport shows, and plays them from the start in step.
			await page.goto(`${url}#side/Intro.rocx%23Intro`);
			// The transport plays as soon as one video is there: wait for the second frame's too.
			await page.wait(`!document.getElementById("transport").hidden && document.getElementById("play").getAttribute("aria-label") === "Pause" && document.getElementById("in-step").textContent !== ""`);
			assert.equal(await page.eval(`document.getElementById("in-step").textContent`), "2 videos in step");
			// The one laid out at 1920 pixels (fit={Scale}) gets a frame that wide, shrunk to its cell; the
			// other is its cell's width.
			await page.wait(`document.querySelector("#stage iframe").dataset.natural === "yes"`);
			assert.deepEqual(await page.eval(`[...document.querySelectorAll("#stage iframe")].map((frame) => [frame.style.width, frame.style.transform.startsWith("scale(0.")])`), [["1984px", true], ["", false]]);
			await page.wait(`(() => { const f = [...document.querySelectorAll("#stage iframe")].map((frame) => Number(frame.contentDocument.querySelector("[data-rocx-video]").dataset.frame)); return f[0] > 3 && f[0] < 50; })()`);
			await page.click("#play");
			const paused = await frames();
			assert.equal(paused[0], paused[1], `in step: ${paused}`);
			await new Promise((resolve) => setTimeout(resolve, 150));
			assert.deepEqual(await frames(), paused, "paused, they stay");
			// Seeking: a second in is frame 30 of each; a frame on with →, a second on with Shift+→.
			await seek(1000);
			await page.wait(`document.querySelector("#stage iframe").contentDocument.querySelector("[data-rocx-video]").dataset.frame === "30"`);
			assert.deepEqual(await frames(), [30, 30]);
			await page.press("ArrowRight");
			await page.wait(`document.querySelector("#stage iframe").contentDocument.querySelector("[data-rocx-video]").dataset.frame === "31"`);
			assert.deepEqual(await frames(), [31, 31]);
			// Past the shorter one's end, it keeps its last frame while the longer plays on.
			await seek(2500);
			await page.wait(`document.querySelector("#stage iframe").contentDocument.querySelector("[data-rocx-video]").dataset.frame === "75"`);
			assert.deepEqual(await frames(), [75, 59]);
			assert.match(await page.eval(`document.getElementById("clock").textContent`), /^0:02\.50 \/ 0:03\.00 · frame 75 of 90 at 30 fps$/);
			// The icon is SVG a browser reads: the mark's parts, the book's two pages in amber among them.
			assert.deepEqual(await page.eval(`(() => {
			const href = document.querySelector('link[rel="icon"]').href;
			const icon = new DOMParser().parseFromString(decodeURIComponent(href.slice(href.indexOf(",") + 1)), "image/svg+xml");
			return { broken: Boolean(icon.querySelector("parsererror")), parts: icon.querySelectorAll("polygon, rect").length, amber: [...icon.querySelectorAll("polygon")].filter((part) => ["#ffd447", "#e8a317"].includes(part.getAttribute("fill"))).length };
		})()`), { broken: false, parts: 11, amber: 2 });
			// The side's mark at its top left is the same, without the icon's tile: the bird on the open book,
			// in amber, with no slab.
			assert.deepEqual(await page.eval(`(() => {
			const mark = document.querySelector(".brand svg.logo");
			return { parts: mark.querySelectorAll("polygon, rect").length, pages: [...mark.querySelectorAll("polygon")].map((part) => getComputedStyle(part).fill).filter((fill) => fill === "rgb(255, 212, 71)" || fill === "rgb(232, 163, 23)").length, slab: mark.querySelectorAll('polygon[points="10,49 54,49 58,58 6,58"]').length };
		})()`), { parts: 10, pages: 2, slab: 0 });
			assert.equal(await page.eval(`document.getElementById("render").hidden`), false);
			assert.deepEqual(JSON.parse(await page.eval(`document.getElementById("render").dataset.stories`)), ["Intro/wide", "Intro/tall"]);

			// Comparing: a story from one component and one from another, picked in the side, then opened.
			await page.goto(`${url}#Ui/Badge/label`);
			await page.eval(`document.querySelector('#list .pin[aria-label="Compare Label"]').click()`);
			await page.eval(`document.querySelector('#list .pin[aria-label="Compare Wide"]').click()`);
			assert.equal(await page.eval(`document.getElementById("compare-open").textContent`), "Compare 2 side by side");
			await page.click("#compare-open");
			await page.wait(`document.querySelectorAll("#stage .cell").length === 2`);
			assert.deepEqual(await page.eval(`[...document.querySelectorAll("#stage .cell header a")].map((a) => a.textContent)`), ["Label", "Wide"]);
			assert.match(await page.eval(`document.getElementById("bar").textContent`), /Comparing 2 stories/);
			// One video among them: the transport drives it alone.
			await page.wait(`!document.getElementById("transport").hidden`);
			assert.equal(await page.eval(`document.getElementById("in-step").textContent`), "");
			// Kept for the app: a reload still has both picked; Clear takes them out.
			await page.goto(url);
			assert.equal(await page.eval(`document.getElementById("compare-line").hidden`), false);
			await page.click("#compare-clear");
			assert.equal(await page.eval(`document.getElementById("compare-line").hidden`), true);
			assert.deepEqual(page.errors, [], "the catalog threw nothing");
		} finally {
			await browser.close();
			server.close();
		}
	});
});

test("stories: a dev build's Routes answers them: the catalog, and each story, the app's page, which Root renders in the root layout; another build's has none", () => {
	const table = routeTable(["+layout.rocx", "+page.rocx"]);
	const sources = new Map([
		["+layout.rocx", { view: "view!", meta: false, methods: [], middleware: null }],
		["+page.rocx", { view: "view!", meta: true, methods: [], middleware: null }],
	]);
	const [story] = storyIds([{ file: "Counter.rocx", module: "Counter", component: "Counter", name: "At three", def: "story_at_three!", line: 6 }]);
	const routes = routesModule(table, { sources, stories: [story] });
	assert.match(routes, /^import Stories$/m);
	assert.match(routes, /if \(request\.path == "\/__rocx\/stories" or request\.path\.starts_with\("\/__rocx\/stories\/"\)\) \{/);
	assert.match(routes, /Server\.response\(\{ type: "text\/html; charset=utf-8", body: Text\(Stories\.catalog\) \}\)/);
	assert.match(routes, /\} else if \(id == "Counter\/at-three"\) \{\n\t\t\tRoutes\.page\(200\)/);
	assert.doesNotMatch(routes, /import \.\.\/Counter/, "Root imports it, not Routes");
	assert.match(routes, /story = \|id, request\|/);
	assert.doesNotMatch(routesModule(table, { sources }), /__rocx\/stories|Stories|story/);
	const root = rootModule(table, { sources, stories: [story] });
	assert.match(root, /^import \.\.\/Counter as StoryCounter$/m);
	assert.match(root, /\troute = \|path\| \{\n\t\tsegments = [^\n]*\n\t\tif \(path\.starts_with\("\/__rocx\/stories\/"\)\) \{\n\t\t\tStory\(path\.drop_prefix\("\/__rocx\/stories\/"\)\)\n/, "a story's route, matched before the pages'");
	assert.match(root, /\t\t\tStory\(id\) => "story \$\{id\}"\n/, "a level of its own, in the root layout");
	assert.match(root, /\t\t\tStory\(id\) => if \(id == "Counter\/at-three"\) Html\.story\(\[Html\.component\(\|\| StoryCounter\.story_at_three!\(\)\)\]\) else Root\.failed\(404, "no story at \/__rocx\/stories\/\$\{id\}"\)\n/, "between comments of its own (D-258)");
	assert.doesNotMatch(rootModule(table, { sources }), /__rocx/, "without stories, nothing");
	// A story with a test is a record (D-224): Root calls its view, and Generated/App lists every
	// story as a test, one with its own check given it.
	const told = storyIds([
		{ file: "Counter.rocx", module: "Counter", component: "Counter", name: "At three", def: "story_at_three!", line: 6, tested: false },
		{ file: "Counter.rocx", module: "Counter", component: "Counter", name: "At \"nine\"", def: "story_at_nine", line: 10, tested: true },
	]);
	assert.match(rootModule(table, { sources, stories: told }), /Html\.story\(\[Html\.component\(\|\| StoryCounter\.story_at_three!\(\)\)\]\) else if \(id == "Counter\/at-nine"\) Html\.story\(\[Html\.component\(\|\| \(StoryCounter\.story_at_nine\.view!\)\(\)\)\]\) else /);
	const app = appModule({ stories: true, storyTests: told });
	assert.match(app, /^import pf\.Test$/m);
	assert.equal(app.match(/^import \.\.\/Counter as StoryCounter$/gm)?.length, 1, "a module of two stories, imported once");
	assert.match(app, /^\ttests = \[Test\.story\("Counter's story At three \(Counter\.rocx:6\)", "\/__rocx\/stories\/Counter\/at-three", \|_\| \{\}\), Test\.story\("Counter's story At \\"nine\\" \(Counter\.rocx:10\)", "\/__rocx\/stories\/Counter\/at-nine", StoryCounter\.story_at_nine\.test\)\]$/m);
	assert.match(app, /\.append\(Plugin\.running\(Test\.plugin\(App\.tests\)\)\),/, "an app whose only tests are its stories has the tests' plugin");
	assert.doesNotMatch(appModule({}), /Test\./, "no tests, no stories: no plugin");
});

test("stories: rocx generate --dev writes the catalog, the routes and stories/; without --dev, none of them", () => {
	const dir = mkdtempSync(join(tmpdir(), "rocx-stories-"));
	try {
		const file = (path, content) => {
			mkdirSync(dirname(join(dir, path)), { recursive: true });
			writeFileSync(join(dir, path), content);
		};
		file("routes/+layout.rocx", "import pf.Html\n\nview! = |{ children, .. }|\n\t<main>{...children}</main>\n");
		file("routes/+page.rocx", "import pf.Html\n\nview! = |_|\n\t<p>Hi</p>\n");
		file("Ui/Callout.rocx", CALLOUT);
		file("stories/Ideas.rocx", 'import pf.Html\n\nIdeas := [].{\n\t<story name="Big">\n\t\t<Big />\n\t</story>\n}\n\nBig := [].{\n\tview : {} -> Html\n\tview = |{}| <p class="big">Big</p>\n\n\t<style>\n\t\t.big { font-size: 3rem }\n\t</style>\n}\n');
		const said = [];
		const log = (line) => said.push(line);
		assert.ok(build([dir], { log, dev: true }), said.join("\n"));
		const catalog = readFileSync(join(dir, "Generated", "Stories.roc"), "utf8");
		assert.match(catalog, /^Stories := \[\]\.\{$/m);
		assert.match(catalog, /Ui\/Callout\/where-it-is/);
		assert.match(readFileSync(join(dir, "Generated", "Routes.roc"), "utf8"), /id == "Ui\/Callout\/where-it-is"\) \{\n\t\t\tRoutes\.page\(200\)/);
		assert.match(readFileSync(join(dir, "Generated", "Root.roc"), "utf8"), /StoryUiCallout\.story_where_it_is!\(\)/);
		assert.match(readFileSync(join(dir, "Ui", "Callout.roc"), "utf8"), /story_tip! = \|\|/, "the stories are in every build's module");
		assert.match(readFileSync(join(dir, "Generated", "Root.roc"), "utf8"), /StoryStoriesIdeas\.story_big!\(\)/, "stories/ is a dev build's");
		assert.match(readFileSync(join(dir, "Generated", "Styles.roc"), "utf8"), /font-size: 3rem/);

		assert.ok(build([dir], { log }), said.join("\n"));
		assert.ok(!existsSync(join(dir, "Generated", "Stories.roc")), "another build has no catalog");
		assert.doesNotMatch(readFileSync(join(dir, "Generated", "Routes.roc"), "utf8"), /__rocx\/stories/);
		assert.doesNotMatch(readFileSync(join(dir, "Generated", "Root.roc"), "utf8"), /__rocx\/stories/);
		assert.match(readFileSync(join(dir, "Ui", "Callout.roc"), "utf8"), /story_tip! = \|\|/);
		assert.ok(!existsSync(join(dir, "stories", "Ideas.roc")), "another build skips stories/, and what a dev build wrote there goes");
		assert.doesNotMatch(readFileSync(join(dir, "Generated", "Styles.roc"), "utf8"), /font-size: 3rem/, "its styles too");

		// A story is shown as the app's page, which Root renders: an app with no pages has none.
		rmSync(join(dir, "routes"), { recursive: true });
		file("routes/api/+server.roc", 'import pf.Server\nimport pf.Endpoint\n\nget! : { request : Server.Request, params : {}, context : c } => Try(Str, Endpoint.Refusal)\nget! = |_| Ok("hi")\n');
		said.length = 0;
		assert.ok(!build([dir], { log, dev: true }));
		assert.match(said.join("\n"), /Ui\/Callout\.rocx:8: the story "Tip" is shown as the app's page, and the app has none: give it routes\/ with a \+page\.rocx/);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});

// An app of stories in a layout of its own: one that passes, one whose test has a false expect,
// one that crashes as the server renders it, one a script changes before the browser hydrates it,
// one that warns on the console; one whose read is refused with a 404, so the app's error page
// shows in its place; one that crashes once it is on a page, in a browser alone; and one whose
// script never ends, then one after it; and one whose test is on its line, after a name not in
// ASCII. Before them, a test of the app's (`Test.define`) with an expect false twice, in a loop.
const STORY_TESTS = {
	"main.roc": 'app [program] { pf: platform "../../../server/platform/main.roc" }\n\nimport Generated/App\n\nprogram = App.program({\n\tinit!: |_started| Ok({}),\n})\n',
	"routes/+page.rocx": "import pf.Html\n\nview! = |_| <main>Home</main>\n",
	"routes/+layout.rocx": 'import pf.Html\n\nview! = |{ children, .. }| {\n\t<>\n\t\t<!doctype html>\n\t\t<html lang="en">\n\t\t\t<head><title>Acme</title></head>\n\t\t\t<body>\n\t\t\t\t<header>Acme bar</header>\n\t\t\t\t{...children}\n\t\t\t</body>\n\t\t</html>\n\t</>\n}\n',
	"components/Badge.rocx": [
		"import pf.Html",
		"import pf.Router",
		"",
		"Badge := [].{",
		"\tview : { label : Str } -> Html",
		'\tview = |{ label }| <span class="badge">{label}</span>',
		"",
		'\t<story name="Plain">',
		'\t\t<Badge label="New" />',
		"\t</story>",
		"",
		'\t<story name="Checked" test={|page| {',
		'\t\texpect page.contains("New")',
		'\t\texpect page.contains("Old")',
		'\t\texpect !page.contains("Acme bar")',
		"\t}}>",
		'\t\t<Badge label="New" />',
		"\t</story>",
		"",
		'\t<story name="Crashes">',
		"\t\t<Fragile />",
		"\t</story>",
		"",
		'\t<story name="Changed by a script">',
		"\t\t<p>Gone</p>",
		"\t\t<script>document.currentScript.previousElementSibling.remove()</script>",
		"\t</story>",
		"",
		'\t<story name="Warns">',
		'\t\t<Badge label="Careful" />',
		'\t\t<script>console.warn("careful", 2)</script>',
		"\t</story>",
		"}",
		"",
		"## Crashes as it renders, wherever it is.",
		"Fragile := [].{",
		"\tview! : {} => Html",
		'\tview! = |{}| if (Router.location!().path.is_empty()) <p>nowhere</p> else { crash "no label" }',
		"}",
		"",
	].join("\n"),
	"test/Checks.roc": [
		"import pf.Test",
		"",
		"Checks := [].{",
		'\tfront = Test.define("the front page", || {',
		'\t\tpage = Test.fetch!("/", {})?',
		"\t\tfor status in [201, 202] {",
		"\t\t\texpect page.status == status",
		"\t\t}",
		"\t\tOk({})",
		"\t})",
		"}",
		"",
	].join("\n"),
	"routes/api/note/+server.roc": [
		"import pf.Server",
		"import pf.Endpoint",
		"",
		"## GET /api/note, for JSON: there never is one.",
		"get! : { request : Server.Request, params : {}, context : {} } => Try(Str, Endpoint.Refusal)",
		"get! = |_| Err(NotFound)",
		"",
	].join("\n"),
	"components/Late.rocx": [
		"import pf.Html",
		"import pf.Solid",
		"",
		"## Crashes once it is on a page, in a browser alone: the server never runs `on_settled!`.",
		"Late := [].{",
		"\tview! : {} => Html",
		"\tview! = |{}| {",
		'\t\tSolid.on_settled!(|| { crash "only in a browser" })',
		"\t\t<p>Shown</p>",
		"\t}",
		"",
		'\t<story name="Crashes in a browser">',
		"\t\t<Late />",
		"\t</story>",
		"}",
		"",
	].join("\n"),
	"components/Note.rocx": [
		"import pf.Html",
		"import ../Generated/Api",
		"",
		"## A note, read from its endpoint, which refuses it: the app's error page, 404, in its place.",
		"Note := [].{",
		"\tview! : {} => Html",
		'\tview! = |{}| <p class="note">{Api.get_note({}).read!()}</p>',
		"",
		'\t<story name="Not there">',
		"\t\t<Note />",
		"\t</story>",
		"}",
		"",
	].join("\n"),
	"components/Spin.rocx": [
		"import pf.Html",
		"",
		"Spin := [].{",
		"\tview : {} -> Html",
		"\tview = |{}| <p>Spins</p>",
		"",
		'\t<story name="Hangs">',
		"\t\t<Spin />",
		"\t\t<script>while (1);</script>",
		"\t</story>",
		"",
		'\t<story name="After it">',
		"\t\t<Spin />",
		"\t</story>",
		"}",
		"",
	].join("\n"),
	"components/Tag.rocx": [
		"import pf.Html",
		"",
		"Tag := [].{",
		"\tview : { label : Str } -> Html",
		'\tview = |{ label }| <span class="tag">{label}</span>',
		"",
		'\t<story name="Zażółć" test={|page| { expect page.contains("Old") }}>',
		'\t\t<Tag label="New" />',
		"\t</story>",
		"}",
		"",
	].join("\n"),
};

/** `text` matched as it is, in a regular expression. */
const escaped = (text) => text.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&");

describe("stories are tests (D-224)", () => {
	// In the repository (test/e2e/run-*, which git ignores): an app names its platform by a relative path.
	let dir;
	before(() => {
		dir = mkdtempSync(join(repo, "test", "e2e", "run-story-tests-"));
		for (const [path, content] of Object.entries(STORY_TESTS)) {
			mkdirSync(dirname(join(dir, path)), { recursive: true });
			writeFileSync(join(dir, path), content);
		}
	});
	after(() => rmSync(dir, { recursive: true, force: true }));

	test("rocx test asks its server for each story's page and gives its test the story's part alone (D-258); one that crashes fails, one whose part isn't on its page fails, and so does one whose test has a false expect, said at its line", () => {
		const ran = spawnSync(rocxBinary(), ["test", dir], { encoding: "utf8" });
		const said = ran.stdout + ran.stderr;
		assert.equal(ran.status, 1, said);
		assert.match(said, /^  ✓ Badge's story Plain \(components\/Badge\.rocx:8\) /m, said);
		// A false expect in a test the server runs is said as rocx check says a problem: the file from
		// here, the .rocx one a component's module was written from, its line, and a caret under it.
		// One false twice, in a loop, is said once, with how many times.
		const at = escaped(relative(process.cwd(), dir));
		assert.match(said, new RegExp(String.raw`^  ✗ the front page [^\n]*\n      ✗ ${at}\/test\/Checks\.roc:7:4: expect failed: page\.status == status \(×2\)\n {10}\t\t\texpect page\.status == status\n {10}\t\t\t\^$`, "m"), said);
		assert.match(said, new RegExp(String.raw`^  ✗ Badge's story Checked \(components\/Badge\.rocx:12\) [^\n]*\n      ✗ ${at}\/components\/Badge\.rocx:14:3: expect failed: page\.contains\("Old"\)\n {10}\t\texpect page\.contains\("Old"\)\n {10}\t\t\^\n  ✗ `, "m"), "the false one alone, at its line in the .rocx file: the layout's bar isn't in the story's part");
		// A test on its story's line: the column of its expect there (38, in UTF-16 units, as the
		// caret counts), not the generated module's (30), nor the .rocx line's byte column (42).
		assert.match(said, new RegExp(String.raw`^  ✗ Tag's story Zażółć \(components\/Tag\.rocx:7\) [^\n]*\n      ✗ ${at}\/components\/Tag\.rocx:7:38: expect failed: page\.contains\("Old"\)\n {10}\t<story name="Zażółć" test=\{\|page\| \{ expect page\.contains\("Old"\) \}\}>\n {10}\t {36}\^$`, "m"), said);
		assert.match(said, /^  ✗ Badge's story Crashes \(components\/Badge\.rocx:20\) [^\n]*\n      its page failed as the server rendered it \(500\): [^\n]*no label[^\n]*$/m, said);
		assert.match(said, /^  ✓ Badge's story Changed by a script \(components\/Badge\.rocx:24\) /m, "the server's render alone: no browser hydrates it");
		assert.match(said, /^  ✓ Badge's story Warns \(components\/Badge\.rocx:29\) /m, said);
		assert.match(said, /^  ✗ Note's story Not there \(components\/Note\.rocx:9\) [^\n]*\n      it isn't on its page \(404\): something in it failed, and a boundary around it shows in its place: [^\n]*$/m, "a read refused with a 404: the app's error page in its place");
		assert.match(said, /^  ✓ Late's story Crashes in a browser \(components\/Late\.rocx:12\) /m, "the server never runs on_settled!");
		assert.match(said, /^  ✓ Spin's story Hangs \(components\/Spin\.rocx:7\) /m, "the server runs no script");
		assert.match(said, /^  ✓ Spin's story After it \(components\/Spin\.rocx:12\) /m, said);
		assert.doesNotMatch(said, /Chromium/, "no browser without --browser");
		assert.match(said, /^6 passed, 5 failed$/m);
	});

	// packages/headless drives Chromium alone; where there is none, this skips (fails, in CI).
	const chrome = findChrome();
	test("with --browser, each story's page whose test passed is opened in Chromium too: it hydrates strictly, nothing comes to the console as an error or a warning, nothing reaches rocx:error, and a page that stops answering fails in 10 s, the next in a new tab", { skip: !chrome && "no Chromium" }, () => {
		const ran = spawnSync(rocxBinary(), ["test", dir, "--browser"], { encoding: "utf8", env: { ...process.env, CHROME: chrome } });
		const said = ran.stdout + ran.stderr;
		assert.equal(ran.status, 1, said);
		assert.match(said, /^Each story's page in Chromium too \(/m, said);
		assert.match(said, /^  ✓ Badge's story Plain \(components\/Badge\.rocx:8\) /m, said);
		const at = escaped(relative(process.cwd(), dir));
		assert.match(said, new RegExp(String.raw`^  ✗ Badge's story Checked \(components\/Badge\.rocx:12\) [^\n]*\n      ✗ ${at}\/components\/Badge\.rocx:14:3: expect failed: page\.contains\("Old"\)\n[^\n]*\n[^\n]*\n  ✗ `, "m"), "failed in the server: not opened");
		assert.match(said, /^  ✗ Badge's story Changed by a script \(components\/Badge\.rocx:24\) [^\n]*\n      in Chromium: threw Error: rocx: the page isn't what the app renders \([^\n]*\)\n  ✗ /m, said);
		assert.match(said, /^  ✗ Badge's story Warns \(components\/Badge\.rocx:29\) [^\n]*\n      in Chromium: logged a warning: careful 2$/m, said);
		assert.match(said, /^  ✗ Note's story Not there \(components\/Note\.rocx:9\) [^\n]*\n      it isn't on its page \(404\)/m, "failed in the server: not opened");
		assert.match(said, /^  ✗ Late's story Crashes in a browser \(components\/Late\.rocx:12\) [^\n]*(?:\n      [^\n]*)*\n      in Chromium: rocx:error \(crash\): [^\n]*only in a browser/m, "what the engine says of a crash reaches rocx:error");
		// A page whose script never ends fails in the time a page has, and the story after it is
		// opened in a new tab, which answers.
		const hung = /^  ✗ Spin's story Hangs \(components\/Spin\.rocx:7\) (\d+)\.\d s\n      in Chromium: the page stopped answering: nothing in 10 s$/m.exec(said);
		assert.ok(hung, said);
		assert.ok(Number(hung[1]) < 20, `the hung story took ${hung[1]} s`);
		const after = /^  ✓ Spin's story After it \(components\/Spin\.rocx:12\) (\d+)\.\d s$/m.exec(said);
		assert.ok(after, said);
		assert.ok(Number(after[1]) < 5, `the story after it took ${after[1]} s`);
		assert.match(said, /^2 passed, 9 failed$/m);
	});

	test("with --browser and no Chromium, rocx test says how to get one and runs nothing", () => {
		const home = mkdtempSync(join(tmpdir(), "rocx-no-chrome-"));
		try {
			const env = { ...process.env, HOME: home };
			delete env.CHROME;
			const ran = spawnSync(rocxBinary(), ["test", dir, "--browser"], { encoding: "utf8", env });
			assert.equal(ran.status, 2, ran.stdout + ran.stderr);
			assert.equal(ran.stdout, "", "nothing built, nothing run");
			assert.match(ran.stderr, /^rocx test --browser: no Chromium to open the stories in: set CHROME to Chromium's headless shell, or run `npx playwright install --only-shell chromium`$/m);
		} finally {
			rmSync(home, { recursive: true, force: true });
		}
	});
});
