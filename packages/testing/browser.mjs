// A page in a real browser: Chromium's headless shell, or Gecko (Zen, or Firefox) headless,
// driven by the repository's own driver (web/test/browser.mjs, no dependencies: the DevTools
// protocol, and WebDriver BiDi for Gecko). A tab hydrates strictly (a page that isn't what the
// browser's half renders throws, instead of being rendered again), is found in by role and name as
// dom.mjs finds (it reads the live document), and is used with real clicks and keys, and drags (a
// mouse's, and a finger's). A test is written once and runs in both engines (`eachEngine`).
//
//   eachEngine("the counter", (engine) => {
//     let browser;
//     before(async () => (browser = await launchBrowser({ engine })));
//     after(() => browser?.close());
//     test("counts", async () => {
//       const tab = await browser.open(`${app.url}/`);   // hydrated
//       await (await tab.getByRole("button", { name: "Add one" })).click();
//       assert.equal((await tab.findByText("2")).tag, "output");
//       await tab.drag(await tab.getByText("Card"), await tab.getByRole("list", { name: "Done" }));
//       await tab.touchDrag(await tab.getByText("Card"), await tab.getByRole("list", { name: "Done" }));   // by touch
//       assert.deepEqual(tab.errors, []);
//     });
//   });
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { repo } from "./build.mjs";
import { QueryError, parse, within } from "./dom.mjs";

/** The driver: web/test/browser.mjs (`findChrome`, `launch`, `findGecko`, `launchGecko`, `eachEngine`). */
const driver = await import(pathToFileURL(join(repo, "web", "test", "browser.mjs")).href);

/** Chromium's headless shell: `$CHROME`, or Playwright's cached one; when there is none, null (said
 * once on the console), or an error where browsers are required (`browsersRequired`). */
export async function findChrome() {
	return driver.findChrome();
}

/** A Gecko browser (`$GECKO`, Zen, Firefox, or Playwright's Firefox); when there is none, as `findChrome`. */
export async function findGecko() {
	return driver.findGecko();
}

/**
 * Whether a missing browser fails the tests rather than skipping them: with
 * `ROCX_BROWSERS=required`, and in CI (`CI` set, as GitHub Actions sets it) unless
 * `ROCX_BROWSERS=optional`.
 */
export async function browsersRequired() {
	return driver.browsersRequired();
}

/**
 * The engines the browser tests run in (`"chromium"`, `"gecko"`): `ROCX_ENGINES`, comma-separated,
 * both when it is unset.
 */
export function engines() {
	return driver.engines();
}

/**
 * A test written once, run in each engine: `suite(engine)` is called in a suite of its own for each
 * (`in Chromium`, `in Gecko`), under one named `title`, to define its tests and hooks: its browser,
 * `launchBrowser({ engine })`, and its own server when its tests change what a server holds. An
 * engine `ROCX_ENGINES` leaves out, or whose browser isn't there (outside CI), is a skipped suite
 * that says why. `options` are node:test's (`skip`, `timeout`); `parallel` runs the engines' suites
 * side by side (each one's tests still in order), for suites that share nothing.
 */
export function eachEngine(title, options, suite) {
	return driver.eachEngine(title, options, suite);
}

/**
 * A browser, started (`close()` when done): Chromium, or with `engine: "gecko"` Zen or Firefox.
 * When there is none, null, for a test to skip (the run says so once, on the console); where
 * browsers are required (in CI, or with `ROCX_BROWSERS=required`: `browsersRequired`) an error
 * instead, so a broken browser install fails the run rather than skipping its browser tests. Its
 * tabs share their cookies, as one person's browser does: for two people at once, launch twice.
 */
export async function launchBrowser({ engine = "chromium" } = {}) {
	if (engine !== "chromium" && engine !== "gecko") throw new Error(`no browser engine ${JSON.stringify(engine)}: "chromium" or "gecko"`);
	return driver.findEngine(engine) ? new Browser(await driver.launchEngine(engine), engine) : null;
}

/** What every tab runs before the page does: strict hydration (when asked), and `rocx:ready` noted. */
const BEFORE = (strict) => `${strict ? "window.rocxStrict = true;" : ""} document.addEventListener("rocx:ready", (event) => { window.__rocxReady = { ms: event.detail?.ms ?? 0 }; });`;

/** A started browser: `engine` is "chromium" or "gecko". */
export class Browser {
	constructor(driven, engine = "chromium") {
		this.driven = driven;
		this.engine = engine;
	}

	/**
	 * A tab at `url`, loaded, and hydrated if the page loads the runtime (`/rocx/start.js`). `strict`
	 * (the default) makes a page that isn't what the browser's half renders throw. `cookies` (a
	 * client's, `[name, value]` pairs or a Map) are set first; the tabs of one browser share cookies,
	 * so each `open` clears them before. `script` (JavaScript) runs in each document the tab loads,
	 * before the page's own scripts. `viewport` (`{ width, height }`, CSS pixels) is the tab's size,
	 * 800 by 600 unless it says otherwise, in both engines.
	 */
	async open(url, { strict = true, cookies = [], script = "", timeout = 10_000, viewport = null } = {}) {
		const page = await this.driven.page();
		if (viewport) await page.setViewport(viewport);
		await page.clearCookies();
		await page.beforeEachDocument(`${BEFORE(strict)}\n${script}`);
		for (const [name, value] of cookies) await page.setCookie(name, value, url);
		const tab = new Tab(page);
		await tab.goto(url, { timeout });
		return tab;
	}

	close() {
		return this.driven.close();
	}
}

/**
 * The queries a tab has, each as dom.mjs has it, async: getBy…, queryBy…, getAllBy…, queryAllBy…,
 * and findBy… and findAllBy…, which look again until they find (`(query, options, { ms })`).
 */
const KINDS = ["Role", "Text", "LabelText", "TestId"];

/** The document as it is now: its HTML, and its elements' numbers, a tree of its shape (an element's
 * number, then each of its children's). The page keeps which element has which number, weakly, so
 * one found is that one wherever it moves; each document has a name of its own, as the next one
 * counts from the start again. */
const READ = `(() => {
	const known = (window.__rocxTesting ??= { document: Math.random().toString(36).slice(2), numbers: new WeakMap(), elements: new Map(), last: 0 });
	const place = (node) => {
		let number = known.numbers.get(node);
		if (number === undefined) {
			number = ++known.last;
			known.numbers.set(node, number);
			known.elements.set(number, new WeakRef(node));
		}
		return [number, ...Array.from(node.children, place)];
	};
	const html = document.documentElement;
	return JSON.stringify({ html: html?.outerHTML ?? "<html></html>", places: { document: known.document, top: html ? [0, place(html)] : [0] } });
})()`;

/** Each document read (its parsed root), and its elements' numbers. */
const read = new WeakMap();

/** Which element of the page `node` was, in the document it was read from: `{ document, number }`. */
function identity(node) {
	let root = node;
	while (root.parent) root = root.parent;
	const { document, top } = read.get(root);
	let at = top;
	for (const index of node.path) at = at?.[index + 1];
	return { document, number: at?.[0] ?? 0 };
}

/** A tab: its document as it is now, its elements found as a person finds them, and used. */
export class Tab {
	constructor(page) {
		/** The driver's page (web/test/browser.mjs): `eval`, `wait`, `screenshot`; Chromium's `send`. */
		this.page = page;
		for (const kind of KINDS) {
			for (const form of [`getBy${kind}`, `queryBy${kind}`, `getAllBy${kind}`, `queryAllBy${kind}`]) {
				this[form] = async (...args) => {
					const found = (await this.dom())[form](...args);
					return Array.isArray(found) ? found.map((node) => new Element(this, node)) : found && new Element(this, found);
				};
			}
			this[`findBy${kind}`] = (query, options, wait) => this.waitFor(async (dom) => new Element(this, dom[`getBy${kind}`](query, options)), wait);
			this[`findAllBy${kind}`] = (query, options, wait) => this.waitFor(async (dom) => dom[`getAllBy${kind}`](query, options).map((node) => new Element(this, node)), wait);
		}
	}

	/** What the page logged (`{ type, text }`) and threw: a test checks they are empty. */
	get console() {
		return this.page.console;
	}

	get errors() {
		return this.page.errors;
	}

	/** Goes to `url`, and waits for it to load and, if it loads the runtime, to hydrate. */
	async goto(url, { timeout = 10_000 } = {}) {
		await this.page.goto(url);
		const hydrates = await this.page.eval(`Boolean(document.querySelector('script[data-rocx][src*="rocx/start.js"]'))`);
		if (!hydrates) return;
		try {
			await this.page.wait("window.__rocxReady", timeout);
		} catch {
			throw new Error(`${url} didn't hydrate in ${timeout} ms; it threw ${JSON.stringify(this.errors)}, and logged ${JSON.stringify(this.console)}`);
		}
	}

	/** The document as it is now, parsed, with dom.mjs's queries bound to it. Between two documents
	 * (a click that goes to another page) there is none for a moment: an empty one then, which
	 * finds nothing, so `waitFor` looks again. */
	async dom() {
		const { html, places } = JSON.parse(await this.page.eval(READ));
		const root = parse(html);
		read.set(root, places);
		return within(root);
	}

	/** What a reader reads on the page now. */
	async text() {
		return (await this.dom()).scope.text;
	}

	/**
	 * Waits until `check(dom)` (the document now, queried as `dom()` is) gives something truthy
	 * without throwing, looking again every 25 ms for `ms` at most: that value. Its last error, if it
	 * never does. A look the page navigated under (it loads again, say) is no answer: it looks again.
	 */
	async waitFor(check, { ms = 5000 } = {}) {
		const end = Date.now() + ms;
		let last = null;
		for (;;) {
			try {
				const value = await check(await this.dom());
				if (value) return value;
				last = null;
			} catch (error) {
				if (!(error instanceof QueryError) && !driver.NAVIGATED_AWAY.test(error.message)) throw error;
				last = error;
			}
			if (Date.now() > end) throw last ?? new Error(`timed out after ${ms} ms waiting for the page`);
			await new Promise((resolve) => setTimeout(resolve, 25));
		}
	}

	/** The paths the page fetched since it loaded (its scripts, its wasm, what it asked the server). */
	requested() {
		return this.page.eval('performance.getEntriesByType("resource").map((entry) => new URL(entry.name).pathname)');
	}

	/** A PNG of the page (web/test/browser.mjs's options: `width`, `height`, `full`, `dark`). */
	screenshot(options) {
		return this.page.screenshot(options);
	}

	/**
	 * A drag of `source` onto `target` (each an element this tab found, or a CSS selector), as a
	 * person does it with a mouse, pressed at the middle of one and dropped at the middle of the
	 * other: dragstart, drag, dragenter, dragover, drop (if `target` accepts it: its dragover's
	 * default prevented), dragend, each with its coordinates. Unless `drop` is false: the drag stays
	 * over `target`, for `finish`. In Chromium, real pointer input through the browser's own drag and
	 * drop (every event trusted); in Gecko, which never ends a drag WebDriver starts, the DOM's own
	 * drag events, all carrying one `DataTransfer`, and no pointer or mouse events
	 * (web/test/browser.mjs, `GeckoPage.drag`, says exactly what fires). What the drag carried, as
	 * dragstart set it: `{ items: [{ mimeType, data }] }` (Chromium's has more).
	 */
	async drag(source, target, { drop = true } = {}) {
		const at = async (each) => (typeof each === "string" ? each : await each.selector());
		return this.page.drag(await at(source), [await at(target)], { drop });
	}

	/**
	 * The drag `drag(…, { drop: false })` left over its target, dropped (or, `cancel`, called off:
	 * in Gecko, dragleave on the target and dragend, as the HTML standard has it; in Chromium, whose
	 * DevTools protocol calls a drag off its own way, dragend alone).
	 */
	finish({ cancel = false } = {}) {
		return this.page.finish({ cancel });
	}

	/**
	 * A drag of `source` onto `target` by touch, as a person does it on a phone (D-055): a finger put
	 * down on the middle of one, held `hold` milliseconds (the runtime starts a drag of its own after
	 * a quarter second held still), moved to the middle of the other a frame at a time, and lifted,
	 * unless `lift` is false (it stays down there, for `lift`). `hold: 0` is a swipe, which scrolls
	 * instead. Real touch input in both engines (touch events, and the pointer events the browser
	 * makes of them): the DevTools protocol's in Chromium, WebDriver's touch actions in Gecko, which
	 * reach the page alone: a swipe scrolls nothing there.
	 */
	async touchDrag(source, target, { hold = 400, lift = true } = {}) {
		const at = async (each) => (typeof each === "string" || (typeof each === "object" && "x" in each) ? each : await each.selector());
		return this.page.touchDrag(await at(source), [await at(target)], { hold, lift });
	}

	/** The finger `touchDrag(…, { lift: false })` left down, lifted. */
	lift() {
		return this.page.lift();
	}

	close() {
		return this.page.close();
	}
}

/**
 * An element of the page as it was when it was found (`tag`, `text`, `attr`, `role`, `name`, `node`),
 * and what a person does to it, through the browser's input: `click`, `fill`, `type`, `press`. It is
 * that element when used, wherever it has moved in the document since; one that has gone refuses,
 * whatever is where it was.
 */
export class Element {
	constructor(tab, node) {
		this.tab = tab;
		/** The node dom.mjs parsed. */
		this.node = node;
		this.tag = node.tag;
		this.text = node.text;
		this.role = node.role;
		this.name = node.name;
		this.identity = identity(node);
	}

	attr(name) {
		return this.node.attr(name);
	}

	/** A CSS selector of it, by its place in the document now (it refuses if it has gone). */
	selector() {
		return this.#in(`
			let path = "";
			for (let at = element; at.parentElement; at = at.parentElement) path = " > :nth-child(" + (Array.from(at.parentElement.children).indexOf(at) + 1) + ")" + path;
			return ":root" + path;`);
	}

	/** Runs `body` (JavaScript, with `element` the live element; it may `await`) in the page: its value. */
	async #in(body) {
		const value = await this.tab.page.eval(`(async () => {
			const known = window.__rocxTesting;
			const element = known?.document === ${JSON.stringify(this.identity.document)} ? known.elements.get(${this.identity.number})?.deref() : null;
			if (!element?.isConnected) return { gone: true };
			return { value: await (async () => { ${body} })() };
		})()`);
		if (value.gone) throw new Error(`the <${this.tag}> ${JSON.stringify(this.text)} isn't on the page any more`);
		return value.value;
	}

	/**
	 * A real click, at its middle (its first box's, if it wraps onto two lines: the driver's
	 * `HOLD_STILL`), through the browser's input (after scrolling it into view). The
	 * scroll is instant whatever the page's CSS says: with `scroll-behavior: smooth` the element
	 * would still be on its way when it is measured, and the click would land where it was. And it
	 * waits for the element to hold still, its box the same in two frames running (half a second at
	 * most), as Playwright does: a scroll already under way (Gecko scrolls a field typed in to its
	 * caret smoothly) or a row gliding would move it after it was measured.
	 */
	async click() {
		const box = await this.#in(`element.scrollIntoView({ block: "center", behavior: "instant" }); ${driver.HOLD_STILL}`);
		await this.tab.page.clickAt(box.x, box.y);
	}

	focus() {
		return this.#in("element.focus(); return true;");
	}

	/** Types `text` where the caret is, as a keyboard does (each `input` event fires). */
	async type(text) {
		await this.focus();
		await this.tab.page.insertText(text);
	}

	/** Replaces what is in a field with `text`, as selecting it all and typing does. */
	async fill(text) {
		await this.#in("element.focus(); element.select?.(); return true;");
		if (text) await this.tab.page.insertText(text);
		else await this.tab.page.press("Backspace");
	}

	/** A key, pressed and released, with it focused (`"Enter"`, `"Escape"`, `"ArrowUp"`, `" "`, `"k"`),
	 * with `modifiers` held (`["Shift"]`: names from "Alt", "Control", "Meta" and "Shift"). */
	async press(key, { modifiers = [] } = {}) {
		await this.focus();
		await this.tab.page.press(key, { modifiers });
	}

	/** Its value now (a field's, as typed), not as it was found. */
	value() {
		return this.#in("return element.value ?? null;");
	}

	/** Whether it is ticked now (a checkbox, a radio). */
	checked() {
		return this.#in("return Boolean(element.checked);");
	}
}
