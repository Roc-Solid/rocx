// The conformance suite's pages: web/test/app's components and web/test/nav's routes, each with
// scripted steps. After loading and after each step, every target's document is taken and compared
// with the page's recorded reference (reference/<page>.txt: runtime.js's documents from before
// D-158, or the engine's for a page changed since). A page's steps changed: its reference is
// recorded again (`--record`), as it was recorded for the old ones.
//
// A page: `name`; `app`, the Roc app (from the repository's root) the browser and the engine run;
// `mode`: "mount" (a page that mounts the app into `<div id="app">`, as engine.js's mount does, its
// reads answered by `appAnswers`; the engine asks for `/` and mounts it, a document that isn't an
// app's), "hydrate" (the app rendered by its server half, the engine's server mode in Node
// (engine.js's renderToString), hydrated in `<div id="app">` by engine.js's hydrate in a browser,
// as platform.test.mjs does; the engine is sent it as a document, takes its answers and renders
// anew) or "document" (the nav app: each page a whole document its server half renders, hydrated by
// start.js in a browser; the engine asks for it, takes its answers and mounts the app);
// `settle`: how long after a step the documents are taken (ms; 400 by default, 800 after loading);
// `mask`: selectors whose text isn't compared (a timer's count, which says when the document was
// taken rather than what was rendered).
//
// Steps (each target does the same thing its own way; `sel` is a CSS selector, tag, .class, #id,
// [attr] and [attr=value], joined by spaces or `>`, and `text` the element's text, spaces
// collapsed, to tell apart elements the selector finds alike):
//   { click: sel, text? }   a click (a real one in a browser, the view's tap on the engine)
//   { type: sel, text }     the field's value made `text`, and its input event
//   { check: sel }          a checkbox's or radio's tap
//   { enter: sel }          the Enter key in a field
//   { back: true }          the history's back (the browser's, Android's)
//   { wait: ms }            nothing done, time passing (answers, timers)

const buttons = (...classes) => classes.map((name) => ({ click: `button.${name}` }));

export const PAGES = [
	{
		name: "profile",
		app: "web/test/app/main.roc",
		mode: "mount",
		steps: [
			{ click: "button.count" },
			{ click: "button.count" },
			{ type: "form.rename input", text: "Grace" },
			{ click: "form.rename button", text: "Rename" },
			{ wait: 300 },
			...buttons("reverse", "add", "shout", "clear", "add"),
		],
	},
	{ name: "picks", app: "web/test/app/picks_app.roc", mode: "mount", steps: buttons("reverse", "add", "shout", "clear", "add", "add", "twin") },
	{ name: "nested", app: "web/test/app/nested_app.roc", mode: "mount", steps: buttons("add", "swap", "add") },
	{ name: "props", app: "web/test/app/props_app.roc", mode: "mount", steps: buttons("set", "rename", "again", "toggle", "fill", "shows", "getter", "say", "toggle", "fill") },
	{ name: "control", app: "web/test/app/control_app.roc", mode: "mount", steps: buttons("next", "rename", "same", "clear", "mode", "jump", "next", "mode") },
	{ name: "parts", app: "web/test/app/parts_app.roc", mode: "mount", steps: buttons("filter", "count", "both", "toggle", "add", "same", "seen", "cell", "updates", "reads", "after", "filter") },
	{ name: "rows", app: "web/test/app/rows_app.roc", mode: "mount", steps: buttons("one", "all", "swap", "pick", "more", "swap") },
	{ name: "untracked", app: "web/test/app/untracked_app.roc", mode: "mount", steps: buttons("add", "rebase", "add") },
	{ name: "render-effects", app: "web/test/app/render_effects_app.roc", mode: "mount", steps: buttons("more", "break", "more", "break") },
	{ name: "alone", app: "web/test/app/alone_app.roc", mode: "mount", steps: [] },
	{ name: "raw", app: "web/test/app/raw_app.roc", mode: "mount", steps: buttons("more", "more") },
	{ name: "names", app: "web/test/app/names_app.roc", mode: "mount", steps: [] },
	{ name: "wrapped", app: "web/test/app/wrapped_app.roc", mode: "mount", steps: [] },
	{
		name: "echo",
		app: "web/test/app/echo_app.roc",
		mode: "mount",
		steps: [{ type: "form.echo input", text: "hello there" }, { wait: 300 }, { type: "form.echo input", text: "" }],
	},
	{ name: "reads", app: "web/test/app/reads_app.roc", mode: "mount", steps: [] },
	{ name: "effects", app: "web/test/app/effects_app.roc", mode: "mount", mask: [".ticks", ".mine"], steps: buttons("more", "toggle", "more", "toggle") },
	{
		name: "timers",
		app: "web/test/app/timers_app.roc",
		mode: "mount",
		mask: [".ticks", ".counted", ".stamp", ".nanos", ".chance"],
		steps: [...buttons("toggle", "three"), { wait: 300 }, ...buttons("ring"), { wait: 200 }, ...buttons("ring", "call-off"), { wait: 200 }, ...buttons("start", "stop", "note", "clock", "toggle")],
	},
	{
		name: "form",
		app: "web/test/app/form_app.roc",
		mode: "mount",
		steps: [
			{ type: "form.join input", text: "Ada" },
			{ click: "form.join button[type=submit]" },
			{ wait: 300 },
			{ type: "form.join input", text: "Al" },
			{ click: "form.join button[type=submit]" },
			{ wait: 300 },
			{ click: "button.clear" },
		],
	},
	{ name: "shortcuts", app: "web/test/app/shortcuts_app.roc", mode: "mount", steps: buttons("open", "focus", "nowhere", "listen", "open") },
	{ name: "pending", app: "web/test/app/pending_app.roc", mode: "mount", steps: buttons("next", "refresh", "upstream-toggle", "next") },
	// Fields given their value: the root reads once (typing doesn't make it again), and a textarea's
	// value is what it shows, typed in, then set by the app.
	{ name: "fields", app: "web/test/app/fields_app.roc", mode: "mount", steps: [{ type: "input.first", text: "typed" }, { type: "textarea.draft", text: "a new draft" }, ...buttons("clear", "write")] },
	// Hydrated: the server's render of the page (engine.js's renderToString), which the browser
	// hydrates and the engine renders anew from its answers.
	{ name: "picks-hydrated", app: "web/test/app/picks_app.roc", mode: "hydrate", steps: buttons("reverse", "add", "shout", "clear", "add", "twin") },
	{ name: "nested-hydrated", app: "web/test/app/nested_app.roc", mode: "hydrate", steps: buttons("add", "swap") },
	{ name: "props-hydrated", app: "web/test/app/props_app.roc", mode: "hydrate", steps: buttons("set", "rename", "toggle", "fill") },
	{ name: "rows-hydrated", app: "web/test/app/rows_app.roc", mode: "hydrate", steps: buttons("one", "swap", "more") },
	{ name: "control-hydrated", app: "web/test/app/control_app.roc", mode: "hydrate", steps: buttons("next", "clear", "mode") },
	{ name: "fields-hydrated", app: "web/test/app/fields_app.roc", mode: "hydrate", steps: [{ type: "textarea.draft", text: "a new draft" }, ...buttons("clear", "write")] },
	{
		name: "nav",
		app: "web/test/nav",
		mode: "document",
		settle: 500,
		mask: [".ticks"],
		steps: [
			{ click: "button.count" },
			{ click: "a.to-a" },
			{ click: "a.to-item" },
			{ back: true },
			{ click: "button.home-replacing" },
			{ click: "a.to-item-hash" },
			{ click: "a.to-home" },
			{ click: "button.poke" },
			{ click: "button.leave" },
			{ wait: 300 },
		],
	},
];

/** A step as words, for the report. */
export function describe(step) {
	if (step.load) return "load";
	if (step.click) return `click ${step.click}${step.text ? ` "${step.text}"` : ""}`;
	if (step.type) return `type "${step.text}" into ${step.type}`;
	if (step.check) return `check ${step.check}`;
	if (step.enter) return `Enter in ${step.enter}`;
	if (step.back) return "back";
	if (step.wait) return `wait ${step.wait} ms`;
	return JSON.stringify(step);
}
