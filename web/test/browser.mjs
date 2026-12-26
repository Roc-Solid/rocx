// A real browser for tests, with no dependencies: Chromium's headless shell, driven over the
// DevTools protocol with Node's own WebSocket, and Gecko (Zen, or Firefox), headless, over WebDriver
// BiDi. $CHROME and $GECKO name the binaries; otherwise the ones Playwright keeps in its cache are
// used (and Zen or Firefox where they are installed). Without one, the tests that need it skip, and
// the run says so once; where browsers are required (`browsersRequired`: in CI, or
// ROCX_BROWSERS=required), a missing one is an error instead, so a browser install that broke fails
// the run, not passes it.
//
// A test is written once and runs in both engines: `eachEngine(title, options, (engine) => …)`
// makes a suite of it for each, and `launchEngine(engine)` starts that engine's browser.
// `ROCX_ENGINES=chromium` (or `gecko`) runs one of them. Both engines' pages have the same methods
// (`goto`, `reload`, `eval`, `wait`, `click`, `clickAt`, `moveTo`, `mouseDrag`, `tap`, `type`,
// `press`, `drag`, `touchDrag`, `setViewport`, `emulateMedia`, `nextDialog`, `answerDialog`,
// `screenshot`, and those packages/testing uses); Chromium's has `send` too, the DevTools protocol
// itself, for what only it can do.
import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir, homedir } from "node:os";
import { join } from "node:path";
import { describe } from "node:test";

/** Where Playwright keeps the browsers it downloads. */
const playwrightCache = () => join(homedir(), process.platform === "darwin" ? "Library/Caches/ms-playwright" : ".cache/ms-playwright");

/**
 * Whether a missing browser is an error rather than a skip: with `ROCX_BROWSERS=required`, and in
 * CI (`CI` set, and not `false` or `0`: GitHub Actions sets it, as most CI services do), unless
 * `ROCX_BROWSERS=optional` lets the browser tests skip there. Any other `ROCX_BROWSERS` is an error.
 */
export function browsersRequired(env = process.env) {
	const asked = env.ROCX_BROWSERS ?? "";
	if (asked === "required") return true;
	if (asked === "optional") return false;
	if (asked !== "") throw new Error(`ROCX_BROWSERS is ${JSON.stringify(asked)}: "required" (a missing browser fails the tests) or "optional" (the tests that need it skip), or unset (required in CI)`);
	return Boolean(env.CI) && !["false", "0"].includes(env.CI.toLowerCase());
}

/** The browsers already said to be missing, so each is said once. */
const missed = new Set();

/**
 * What a finder answers when there is no `browser` (`get` says how to have one): an error where
 * browsers are required (`browsersRequired`); elsewhere null, for the tests that need it to skip,
 * and a line on the console the first time, so a run that skipped them says so.
 */
function missing(browser, get) {
	if (browsersRequired()) {
		const why = process.env.ROCX_BROWSERS === "required" ? "ROCX_BROWSERS=required" : `CI=${process.env.CI}`;
		throw new Error(`no ${browser}, and browser tests must run here (${why}): ${get}. ROCX_BROWSERS=optional lets them skip instead.`);
	}
	if (!missed.has(browser)) {
		missed.add(browser);
		console.warn(`rocx tests: no ${browser}, so the tests that need it skip (${get}). In CI, or with ROCX_BROWSERS=required, they fail instead.`);
	}
	return null;
}

/** The engines, by the names tests and `ROCX_ENGINES` give them: how each is found and started. */
const ENGINES = {
	chromium: { name: "Chromium", find: () => findChrome(), launch: (options) => launch(findChrome(), options) },
	gecko: { name: "Gecko", find: () => findGecko(), launch: (options) => launchGecko(findGecko(), options) },
};

/**
 * The engines the browser tests run in: `ROCX_ENGINES`, a comma-separated list of `chromium` and
 * `gecko`; both when it is unset (CI's runs, and a laptop's). Any other name is an error.
 */
export function engines(env = process.env) {
	const asked = (env.ROCX_ENGINES ?? "chromium,gecko")
		.split(",")
		.map((each) => each.trim())
		.filter(Boolean);
	for (const engine of asked) if (!ENGINES[engine]) throw new Error(`ROCX_ENGINES names ${JSON.stringify(engine)}: "chromium", "gecko", or both ("chromium,gecko", the default)`);
	if (!asked.length) throw new Error(`ROCX_ENGINES is empty: "chromium", "gecko", or both ("chromium,gecko", the default)`);
	return asked;
}

/** An engine's name as people say it: "Chromium", "Gecko". */
export const engineName = (engine) => ENGINES[engine]?.name ?? engine;

/** The browser of `engine` ("chromium" or "gecko"): `findChrome` or `findGecko`. */
export function findEngine(engine) {
	if (!ENGINES[engine]) throw new Error(`no browser engine ${JSON.stringify(engine)}: "chromium" or "gecko"`);
	return ENGINES[engine].find();
}

/**
 * The browser of `engine`, started: `launch`, or `launchGecko` with its `options` (`prefs`). Either
 * takes `acceptInsecureCerts`: a certificate no authority it knows signed is taken (a test's HTTPS).
 */
export function launchEngine(engine, options = {}) {
	if (!ENGINES[engine]) throw new Error(`no browser engine ${JSON.stringify(engine)}: "chromium" or "gecko"`);
	return ENGINES[engine].launch(options);
}

/**
 * A test written once, run in each engine: `suite(engine)` is called inside a suite of its own for
 * each (`in Chromium`, `in Gecko`), under one named `title`, and defines its tests and hooks there
 * (its own browser, `launchEngine(engine)`; its own server, when its tests change what one holds).
 * An engine that `ROCX_ENGINES` leaves out, or whose browser isn't there (outside CI: `missing`),
 * is a skipped suite that says why. `options` are node:test's for the suite (`skip`, `timeout`);
 * with `parallel`, the engines' suites run side by side (each one's tests still in order), which
 * only suites that share nothing may do. A tab shows one page at a time in either engine, so tests
 * of one engine never run side by side.
 */
export function eachEngine(title, options, suite) {
	if (typeof options === "function") [options, suite] = [{}, options];
	const { parallel = false, ...rest } = options;
	const chosen = engines();
	describe(title, { ...rest, concurrency: parallel ? chosen.length : 1 }, () => {
		for (const engine of Object.keys(ENGINES)) {
			const skip = !chosen.includes(engine) ? `ROCX_ENGINES=${chosen.join(",")}` : !rest.skip && !ENGINES[engine].find() && `no ${ENGINES[engine].name} browser`;
			describe(`in ${ENGINES[engine].name}`, { skip, concurrency: 1 }, () => suite(engine));
		}
	});
}

/** Chromium's headless shell: `$CHROME`, or Playwright's newest; else `missing` (null, or an error where browsers are required). */
export function findChrome() {
	if (process.env.CHROME) return process.env.CHROME;
	const cache = playwrightCache();
	for (const dir of existsSync(cache) ? readdirSync(cache).filter((name) => name.startsWith("chromium_headless_shell-")).sort().reverse() : []) {
		for (const platform of readdirSync(join(cache, dir))) {
			const binary = join(cache, dir, platform, "chrome-headless-shell");
			if (existsSync(binary)) return binary;
		}
	}
	return missing("Chromium headless shell", "set CHROME to one, or run `npx playwright install --only-shell chromium`");
}

/** Chromium, headless, with a profile of its own: its tabs share that profile's cookies, so a test
 * of two people (two sessions at once) launches it twice. Whatever the machine's settings, as a
 * laptop's: motion as a page gets it with nothing asked for (macOS's Reduce motion is on on GitHub's
 * runners, and on some people's; a test that wants less asks for it, `Emulation.setEmulatedMedia`),
 * and scrollbars that take no room (a Mac with a mouse, and the runners, show classic ones, 15 px
 * wide, which a box's width then loses). On Linux, without Chromium's sandbox, as Playwright runs
 * it: Ubuntu 24.04 keeps the namespaces it needs from users, and a container's root may not have it. */
export async function launch(binary = findChrome(), { acceptInsecureCerts = false } = {}) {
	const profile = mkdtempSync(join(tmpdir(), "rocx-chrome-"));
	const linux = process.platform === "linux" ? ["--no-sandbox"] : [];
	const insecure = acceptInsecureCerts ? ["--ignore-certificate-errors"] : [];
	const child = spawn(binary, ["--headless", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run", "--force-prefers-no-reduced-motion", "--hide-scrollbars", ...linux, ...insecure, "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
	const endpoint = await new Promise((resolve, reject) => {
		let seen = "";
		child.stderr.on("data", (chunk) => {
			seen += chunk;
			const match = /DevTools listening on (ws:\/\/\S+)/.exec(seen);
			if (match) resolve(match[1]);
		});
		child.on("exit", (code) => reject(new Error(`chrome exited (${code}): ${seen}`)));
	});
	const socket = new WebSocket(endpoint);
	await new Promise((resolve, reject) => {
		socket.onopen = resolve;
		socket.onerror = reject;
	});
	let next = 0;
	const waiting = new Map();
	const listeners = [];
	socket.onmessage = ({ data }) => {
		const message = JSON.parse(data);
		if (message.id !== undefined) {
			const { resolve, reject } = waiting.get(message.id);
			waiting.delete(message.id);
			if (message.error) reject(new Error(message.error.message));
			else resolve(message.result);
		} else for (const listener of listeners) listener(message);
	};
	const send = (method, params = {}, sessionId) =>
		new Promise((resolve, reject) => {
			const id = ++next;
			waiting.set(id, { resolve, reject });
			socket.send(JSON.stringify({ id, method, params, sessionId }));
		});
	return {
		engine: "chromium",
		async page() {
			const { targetId } = await send("Target.createTarget", { url: "about:blank" });
			const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
			return new Page(send, sessionId, listeners);
		},
		async close() {
			socket.close();
			child.kill();
			await new Promise((resolve) => child.on("exit", resolve));
			rmSync(profile, { recursive: true, force: true });
		},
	};
}

/** What a browser answers an evaluation whose document went while it ran (a navigation, a load): the
 * DevTools protocol's "Inspected target navigated or closed", and the context's own; WebDriver
 * BiDi's discarded browsing context. */
export const NAVIGATED_AWAY = /Inspected target navigated or closed|Execution context was destroyed|Cannot find context with specified id|DiscardedBrowsingContextError/;

/**
 * Where to press the element `selector` finds on `page` (`HOLD_STILL`: its first box's middle that
 * is the element), scrolled into view at once (`Page.center`), once it holds still: the point the
 * same in two frames running, half a second at most, as Playwright waits before a click. A scroll
 * already under way (Gecko scrolls a field typed in to its caret smoothly) or a glide would move it
 * after it was measured, and the click would land on what is there instead. A frame waits 100 ms at
 * most, for a tab that is drawn seldom.
 */
function centerOf(page, selector, { still = true } = {}) {
	return page.eval(`(async () => {
		const element = document.querySelector(${JSON.stringify(selector)});
		element.scrollIntoView({ block: "center", behavior: "instant" });
		${still ? HOLD_STILL : `${PRESS_POINT}
return point();`}
	})()`);
}

/** Script that defines `point()`, where a person would press `element` now: `HOLD_STILL`'s point. */
const PRESS_POINT = `const point = () => {
			for (const r of element.getClientRects()) {
				if (!r.width || !r.height) continue;
				const at = { x: r.x + r.width / 2, y: r.y + r.height / 2 };
				const hit = document.elementFromPoint(at.x, at.y);
				if (hit && (hit === element || element.contains(hit))) return at;
			}
			const r = element.getBoundingClientRect();
			return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
		};`;

/**
 * Script that waits, in an async function where `element` is the element, for it to hold still
 * (`centerOf`), and returns where a person would press it: packages/testing's clicks use it too.
 * That is the middle of its first box whose middle is the element (or what is inside it), as
 * Playwright picks a point: a link that wraps onto two lines has two boxes, and the middle of the
 * box around both may be another link's (the nav test's "Item 8, deep", 8 px text in a box 12em
 * wide, wraps in Gecko with Linux's fonts). If no box's middle is it (it is covered, or out of
 * view), the middle of its box. Still but out of view, it is scrolled into view again: Gecko goes on
 * with a smooth scroll to a field's caret after the caller's instant `scrollIntoView`, and leaves a
 * button below the form out of view (examples/uptime's tables admin, Save after typing).
 */
export const HOLD_STILL = `const frame = () => new Promise((resolve) => { requestAnimationFrame(resolve); setTimeout(resolve, 100); });
		${PRESS_POINT}
		const seen = (at) => at.x >= 0 && at.y >= 0 && at.x < innerWidth && at.y < innerHeight;
		const until = performance.now() + 500;
		let last = "";
		for (;;) {
			const at = point();
			const now = at.x + "," + at.y;
			if ((now === last && seen(at)) || performance.now() > until) return at;
			if (now === last) element.scrollIntoView({ block: "center", behavior: "instant" });
			last = now;
			await frame();
		}`;

class Page {
	constructor(send, sessionId, listeners) {
		this.send = (method, params) => send(method, params, sessionId);
		/** What the page logged and threw, for assertions. */
		this.console = [];
		this.errors = [];
		/** Who waits for an event of the protocol's, by its method (`once`). */
		this.waiting = [];
		listeners.push((message) => {
			if (message.sessionId !== sessionId) return;
			if (message.method === "Runtime.consoleAPICalled") this.console.push({ type: message.params.type, text: message.params.args.map((arg) => arg.value ?? arg.description).join(" ") });
			if (message.method === "Runtime.exceptionThrown") this.errors.push(message.params.exceptionDetails.exception?.description ?? message.params.exceptionDetails.text);
			for (const waiter of this.waiting.filter((each) => each.method === message.method)) {
				this.waiting.splice(this.waiting.indexOf(waiter), 1);
				waiter.resolve(message.params);
			}
		});
	}

	/** Runs `source` in every document this page loads, before the document's own scripts. */
	async beforeEachDocument(source) {
		await this.send("Page.enable");
		await this.send("Page.addScriptToEvaluateOnNewDocument", { source });
	}

	/** Forgets every cookie (the browser's: its pages share them). */
	async clearCookies() {
		await this.send("Network.enable");
		await this.send("Network.clearBrowserCookies");
	}

	/** Sets the cookie `name` for `url`'s site. */
	async setCookie(name, value, url) {
		await this.send("Network.setCookie", { name, value, url });
	}

	close() {
		return this.send("Page.close").catch(() => {});
	}

	/** The next event of the protocol's with this method (`Input.dragIntercepted`), its params. */
	once(method, timeout = 3000) {
		return new Promise((resolve, reject) => {
			const waiter = { method, resolve };
			this.waiting.push(waiter);
			setTimeout(() => {
				if (!this.waiting.includes(waiter)) return;
				this.waiting.splice(this.waiting.indexOf(waiter), 1);
				reject(new Error(`no ${method} in ${timeout} ms`));
			}, timeout);
		});
	}

	/** The middle of an element, scrolled into view (at once, even on a page that scrolls smoothly):
	 * where a real pointer would press it. */
	center(selector) {
		return centerOf(this, selector);
	}

	/**
	 * A drag, as a mouse does it, through the browser's own drag and drop: pressed on `from`, moved,
	 * so the browser starts a drag (dragstart, with the data it sets), then over each of `over` (an
	 * element's middle, or `{ x, y }`) and dropped on the last (dragenter, dragover, drop, then
	 * dragend), unless `drop` is false (the drag stays over the last, for `finish`). The drag's data,
	 * as the browser took it from dragstart: `{ items, dragOperationsMask }`. Each event is the
	 * browser's own (trusted): the mouse starts the drag, and the DevTools protocol, which holds the
	 * drag the browser started (`Input.setInterceptDrags`), moves and drops it. (Gecko's page drags
	 * with the DOM's events instead: `GeckoPage.drag`.)
	 */
	async drag(from, over, { drop = true } = {}) {
		await this.send("Input.setInterceptDrags", { enabled: true });
		const start = typeof from === "string" ? await centerOf(this, from, { still: false }) : from;
		const intercepted = this.once("Input.dragIntercepted");
		await this.send("Input.dispatchMouseEvent", { type: "mousePressed", x: start.x, y: start.y, button: "left", buttons: 1, clickCount: 1 });
		await this.send("Input.dispatchMouseEvent", { type: "mouseMoved", x: start.x + 12, y: start.y + 12, button: "left", buttons: 1 });
		const { data } = await intercepted.catch((error) => {
			throw new Error(`${error.message}: no drag started from ${typeof from === "string" ? from : "the point"} at ${Math.round(start.x)},${Math.round(start.y)}`);
		});
		let at = start;
		for (const target of [].concat(over)) {
			// Measured at once, as the source is: the drag's timing as it was before the clicks waited for
			// stillness, which changed what the planner's page did after (TODO.md).
			at = typeof target === "string" ? await centerOf(this, target, { still: false }) : target;
			await this.send("Input.dispatchDragEvent", { type: "dragEnter", x: at.x, y: at.y, data });
			await this.send("Input.dispatchDragEvent", { type: "dragOver", x: at.x, y: at.y, data });
		}
		this.dragging = { data, at };
		if (drop) await this.finish();
		return data;
	}

	/** The drag `drag` left over its last place, dropped there (or, `cancel`, called off). */
	async finish({ cancel = false } = {}) {
		const { data, at } = this.dragging;
		this.dragging = null;
		await this.send("Input.dispatchDragEvent", { type: cancel ? "dragCancel" : "drop", x: at.x, y: at.y, data });
		await this.send("Input.dispatchMouseEvent", { type: "mouseReleased", x: at.x, y: at.y, button: "left", buttons: 0, clickCount: 1 });
		await this.send("Input.setInterceptDrags", { enabled: false });
	}

	/**
	 * A finger, through the browser's input pipeline (`Input.dispatchTouchEvent`: touch events, and
	 * the pointer events the browser makes of them, `pointerType` "touch", each trusted): put down on
	 * `from` (an element's middle, or `{ x, y }`), held `hold` milliseconds, then moved to each of
	 * `over` in `steps` moves a frame apart, and lifted there, unless `lift` is false (it stays down
	 * on the last, for `lift`). `hold: 0` is a swipe.
	 */
	async touchDrag(from, over, { hold = 400, steps = 6, lift = true } = {}) {
		let at = typeof from === "string" ? await this.center(from) : from;
		await this.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: at.x, y: at.y, id: 1 }] });
		if (hold) await new Promise((resolve) => setTimeout(resolve, hold));
		for (const target of [].concat(over)) {
			// Measured at once, the finger down, as `drag`'s targets are.
			const to = typeof target === "string" ? await centerOf(this, target, { still: false }) : target;
			for (let step = 1; step <= steps; step++) {
				const point = { x: at.x + ((to.x - at.x) * step) / steps, y: at.y + ((to.y - at.y) * step) / steps, id: 1 };
				await this.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [point] });
				await new Promise((resolve) => setTimeout(resolve, 20));
			}
			at = to;
		}
		this.touching = at;
		if (lift) await this.lift();
	}

	/** The finger `touchDrag` left down, lifted (or, `cancel`, its touch called off, as the system
	 * does when it takes a touch over). */
	async lift({ cancel = false } = {}) {
		this.touching = null;
		await this.send("Input.dispatchTouchEvent", { type: cancel ? "touchCancel" : "touchEnd", touchPoints: [] });
	}

	async goto(url) {
		await this.send("Runtime.enable");
		await this.send("Page.enable");
		await this.send("Page.navigate", { url });
		await this.wait("document.readyState === 'complete'");
	}

	/** Loads the page again, as the browser's reload does, and waits for its load (or, with a
	 * beforeunload prompt that is answered "stay", waits until `timeout` and fails). */
	async reload({ timeout = 10_000 } = {}) {
		const loaded = this.once("Page.loadEventFired", timeout);
		await this.send("Page.reload");
		await loaded;
	}

	/** The viewport's size, in CSS pixels, as a window of that size has it. */
	async setViewport({ width, height }) {
		await this.send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: 1, mobile: false });
	}

	/**
	 * What the page's media queries see: `reducedMotion` ("reduce" or "no-preference") and
	 * `colorScheme` ("dark" or "light"); `null` puts back the browser's own (motion with nothing
	 * asked for, and light). Each is kept until it is changed again. Chromium's DevTools protocol
	 * emulates them for this tab alone.
	 */
	async emulateMedia(media) {
		this.media = { ...this.media, ...media };
		const features = Object.entries({ "prefers-reduced-motion": this.media.reducedMotion, "prefers-color-scheme": this.media.colorScheme })
			.filter(([, value]) => value)
			.map(([name, value]) => ({ name, value }));
		await this.send("Emulation.setEmulatedMedia", { features });
	}

	/** The next dialog the page opens (`alert`, `confirm`, `prompt`, `beforeunload`): `{ type,
	 * message }`. It stays open, holding the page, until `answerDialog`. */
	async nextDialog(timeout = 5000) {
		const { type, message } = await this.once("Page.javascriptDialogOpening", timeout);
		return { type, message };
	}

	/** Answers the dialog that is open: OK (`accept`, and for a prompt, `text`) or Cancel ("stay"
	 * for a beforeunload one). */
	async answerDialog({ accept, text } = {}) {
		await this.send("Page.handleJavaScriptDialog", { accept, promptText: text });
	}

	/** The value of `expression` (awaited when it is a promise). */
	async eval(expression) {
		const { result, exceptionDetails } = await this.send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
		if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
		return result.value;
	}

	/** Until `expression` is true, polled. A poll the page navigated under (a click that loads
	 * another document: the old one goes while it is evaluated) is not an answer: the next poll
	 * asks the new document. */
	async wait(expression, timeout = 5000) {
		const until = Date.now() + timeout;
		while (Date.now() < until) {
			try {
				if (await this.eval(`Boolean(${expression})`)) return;
			} catch (error) {
				if (!NAVIGATED_AWAY.test(error.message)) throw error;
			}
			await new Promise((resolve) => setTimeout(resolve, 25));
		}
		throw new Error(`timed out waiting for ${expression}`);
	}

	/** A real click, at the middle of the element, through the browser's input pipeline. */
	async click(selector) {
		const { x, y } = await this.center(selector);
		await this.clickAt(x, y);
	}

	/** A real click at a point of the page (CSS pixels from the viewport's top left), with
	 * `modifiers` held (`["Shift"]`: names from "Alt", "Control", "Meta" and "Shift"). */
	async clickAt(x, y, { modifiers = [] } = {}) {
		const held = modifierBits(modifiers);
		await this.send("Input.dispatchMouseEvent", { type: "mousePressed", x, y, button: "left", clickCount: 1, modifiers: held });
		// The release is the click: one that loads another document (a link the browser follows) may
		// be answered as the page that took it goes, and was a click all the same.
		await this.send("Input.dispatchMouseEvent", { type: "mouseReleased", x, y, button: "left", clickCount: 1, modifiers: held }).catch((error) => {
			if (!NAVIGATED_AWAY.test(error.message)) throw error;
		});
	}

	/** The mouse moved to a point of the page, and left resting there (a hover). */
	async moveTo(x, y) {
		await this.send("Input.dispatchMouseEvent", { type: "mouseMoved", x, y });
	}

	/** The mouse pressed at `from` (`{ x, y }`), moved to `to` in `steps` moves with its button held,
	 * and let go there: pointer and mouse events, as a hand drags a grip or a slider (not the HTML drag
	 * and drop `drag` makes). */
	async mouseDrag(from, to, { steps = 3 } = {}) {
		await this.send("Input.dispatchMouseEvent", { type: "mousePressed", x: from.x, y: from.y, button: "left", buttons: 1, clickCount: 1 });
		for (let step = 1; step <= steps; step++) await this.send("Input.dispatchMouseEvent", { type: "mouseMoved", x: from.x + ((to.x - from.x) * step) / steps, y: from.y + ((to.y - from.y) * step) / steps, button: "left", buttons: 1 });
		await this.send("Input.dispatchMouseEvent", { type: "mouseReleased", x: to.x, y: to.y, button: "left", buttons: 0, clickCount: 1 });
	}

	/** A finger put down at a point of the page and lifted at once: a tap (touch events, the pointer
	 * events the browser makes of them, then a click). */
	async tap(x, y) {
		await this.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x, y, id: 1 }] });
		await this.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
	}

	/** Typing, as a keyboard would: focus, then text inserted where the caret is. */
	async type(selector, text) {
		await this.eval(`document.querySelector(${JSON.stringify(selector)}).focus()`);
		await this.insertText(text);
	}

	/** Text inserted where the caret is, as typing it does (an `input` event). */
	insertText(text) {
		return this.send("Input.insertText", { text });
	}

	/** A PNG of the page at `width` (the whole page when `full`), in light or dark. */
	async screenshot({ width = 1280, height = 900, full = false, dark = false } = {}) {
		await this.emulateMedia({ colorScheme: dark ? "dark" : "light" });
		await this.send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: 1, mobile: false });
		const pageHeight = full ? await this.eval("document.documentElement.scrollHeight") : height;
		if (full) await this.send("Emulation.setDeviceMetricsOverride", { width, height: pageHeight, deviceScaleFactor: 1, mobile: false });
		const { data } = await this.send("Page.captureScreenshot", { format: "png" });
		return Buffer.from(data, "base64");
	}

	/**
	 * A key, pressed and released, by its `key` as the browser reports it (`" "` is the space bar,
	 * `"k"` a letter), with `modifiers` held (names from "Alt", "Control", "Meta" and "Shift"). A
	 * letter, a digit, Enter and Space carry their text, as a keyboard's do (so Enter submits forms),
	 * unless Alt, Control or Meta is held: then they type nothing, as a shortcut doesn't. `code` is
	 * the key's place when the layout puts another there (`press("˚", { modifiers: ["Alt"], code:
	 * "KeyK" })`, a Mac's Alt+K); Gecko's page can't be given one.
	 */
	async press(key, { modifiers = [], code: given } = {}) {
		const { code: own, keyCode, text } = keyOf(key);
		const code = given ?? own;
		const held = modifierBits(modifiers);
		const typed = held & 0b0111 ? undefined : text;
		await this.send("Input.dispatchKeyEvent", { type: typed ? "keyDown" : "rawKeyDown", key, code, windowsVirtualKeyCode: keyCode, text: typed, modifiers: held });
		await this.send("Input.dispatchKeyEvent", { type: "keyUp", key, code, windowsVirtualKeyCode: keyCode, modifiers: held });
	}
}

/** The modifier keys, as the DevTools protocol's bits and WebDriver's key values. */
const MODIFIERS = { Alt: [1, ""], Control: [2, ""], Meta: [4, ""], Shift: [8, ""] };

/** `modifiers` (names), checked, as the DevTools protocol's bits. */
function modifierBits(modifiers) {
	return modifiers.reduce((bits, name) => {
		if (!MODIFIERS[name]) throw new Error(`no modifier key ${JSON.stringify(name)}: "Alt", "Control", "Meta" or "Shift"`);
		return bits | MODIFIERS[name][0];
	}, 0);
}

/** A key, by its `key`, as a keyboard sends it: its `code`, its Windows key code, and its text. */
function keyOf(key) {
	const named = { Enter: [13, "Enter", "\r"], Escape: [27, "Escape"], Backspace: [8, "Backspace"], Tab: [9, "Tab"], " ": [32, "Space", " "], ArrowUp: [38, "ArrowUp"], ArrowDown: [40, "ArrowDown"], ArrowLeft: [37, "ArrowLeft"], ArrowRight: [39, "ArrowRight"], Delete: [46, "Delete"], Home: [36, "Home"], End: [35, "End"] };
	if (named[key]) {
		const [keyCode, code, text] = named[key];
		return { keyCode, code, text };
	}
	if (/^[a-z]$/i.test(key)) return { keyCode: key.toUpperCase().charCodeAt(0), code: `Key${key.toUpperCase()}`, text: key };
	if (/^[0-9]$/.test(key)) return { keyCode: key.charCodeAt(0), code: `Digit${key}`, text: key };
	return { keyCode: 0, code: key, text: undefined };
}

// ---- Gecko: Zen or Firefox, over WebDriver BiDi ----

/**
 * A Gecko browser: `$GECKO`, else Zen or Firefox where they are installed, else the Firefox
 * Playwright keeps in its cache; else `missing` (null, or an error where browsers are required).
 */
export function findGecko() {
	if (process.env.GECKO) return process.env.GECKO;
	const installed =
		process.platform === "darwin" ? ["/Applications/Zen.app/Contents/MacOS/zen", "/Applications/Firefox.app/Contents/MacOS/firefox"] : ["/usr/bin/zen", "/usr/bin/zen-browser", "/usr/bin/firefox"];
	const found = installed.find((binary) => existsSync(binary));
	if (found) return found;
	const cache = playwrightCache();
	for (const dir of existsSync(cache) ? readdirSync(cache).filter((name) => /^firefox-\d+$/.test(name)).sort().reverse() : []) {
		const binary = process.platform === "darwin" ? join(cache, dir, "firefox", "Nightly.app", "Contents", "MacOS", "firefox") : join(cache, dir, "firefox", "firefox");
		if (existsSync(binary)) return binary;
	}
	return missing("Gecko browser (Zen or Firefox)", "set GECKO to one, install Zen or Firefox, or run `npx playwright install firefox`");
}

/** The preferences each Gecko profile starts with: motion with nothing asked for, overlay
 * scrollbars, and pages in light, as Chromium's headless shell shows them, whatever the machine's
 * settings (`emulateMedia` changes the first and the last while the browser runs); and no
 * `/favicon.ico` asked for where a page names no icon, which the headless shell never asks for
 * either (an icon a page names, both fetch), so a page's requests are the same in both. */
const GECKO_PREFS = { "ui.prefersReducedMotion": 0, "ui.useOverlayScrollbars": 1, "layout.css.prefers-color-scheme.content-override": 1, "browser.chrome.guess_favicon": false };

/**
 * Gecko, headless, in a profile of its own, driven over WebDriver BiDi (Node's WebSocket, no
 * geckodriver). Its first page is the tab it opens with, the others new tabs, each 800 by 600 CSS
 * pixels as Chromium's headless shell makes them (`setViewport` changes it). `GECKO_PREFS`, and
 * `prefs`: more of the profile's preferences. Started with system access for its remote agent
 * (`MOZ_REMOTE_ALLOW_SYSTEM_ACCESS`), so the driver can change a preference while it runs
 * (`emulateMedia`), as Chromium's DevTools protocol emulates media; its port is the loopback's, and
 * the profile and the browser are the test's alone. (Not with `--remote-allow-system-access` too:
 * with that flag, Enter on a focused button no longer clicked it in Zen 1.24; Firefox 159 minded
 * neither way.) A beforeunload prompt stays open until
 * `answerDialog`, as Chromium's does under the DevTools protocol; other prompts are dismissed.
 */
export async function launchGecko(binary = findGecko(), { prefs = {}, acceptInsecureCerts = false } = {}) {
	const profile = mkdtempSync(join(tmpdir(), "rocx-gecko-"));
	const lines = Object.entries({ ...GECKO_PREFS, ...prefs }).map(([name, value]) => `user_pref(${JSON.stringify(name)}, ${JSON.stringify(value)});\n`);
	writeFileSync(join(profile, "user.js"), lines.join(""));
	const child = spawn(binary, ["--headless", "--no-remote", "--profile", profile, "--remote-debugging-port=0", "about:blank"], {
		stdio: ["ignore", "ignore", "pipe"],
		env: { ...process.env, MOZ_REMOTE_ALLOW_SYSTEM_ACCESS: "1" },
	});
	const endpoint = await new Promise((resolve, reject) => {
		let seen = "";
		child.stderr.on("data", (chunk) => {
			seen += chunk;
			const match = /WebDriver BiDi listening on (ws:\/\/\S+)/.exec(seen);
			if (match) resolve(match[1]);
		});
		child.on("exit", (code) => reject(new Error(`gecko exited (${code}): ${seen}`)));
	});
	const socket = new WebSocket(`${endpoint}/session`);
	await new Promise((resolve, reject) => {
		socket.onopen = resolve;
		socket.onerror = reject;
	});
	let next = 0;
	const waiting = new Map();
	const listeners = [];
	socket.onmessage = ({ data }) => {
		const message = JSON.parse(data);
		if (message.id !== undefined && waiting.has(message.id)) {
			const { resolve, reject } = waiting.get(message.id);
			waiting.delete(message.id);
			if (message.type === "error") reject(new Error(`${message.error}: ${message.message}`));
			else resolve(message.result);
		} else if (message.type === "event") for (const listener of listeners) listener(message);
	};
	// Gone (the browser quit, or crashed): what waits for an answer fails, rather than waiting for ever.
	let gone = null;
	socket.onclose = () => {
		gone = new Error(`gecko's connection closed${child.exitCode !== null ? ` (it exited, ${child.exitCode})` : ""}`);
		for (const { reject } of waiting.values()) reject(gone);
		waiting.clear();
	};
	const send = (method, params = {}) =>
		new Promise((resolve, reject) => {
			if (gone) return reject(gone);
			const id = ++next;
			waiting.set(id, { resolve, reject });
			socket.send(JSON.stringify({ id, method, params }));
		});
	await send("session.new", { capabilities: { alwaysMatch: { acceptInsecureCerts, unhandledPromptBehavior: { beforeUnload: "ignore", default: "dismiss" } } } });
	await send("session.subscribe", { events: ["log.entryAdded", "browsingContext.userPromptOpened"] });
	let first = (await send("browsingContext.getTree", { maxDepth: 0 })).contexts[0]?.context;
	/** The browser's own window, where a script may read and change preferences (system access). */
	let chrome = null;
	/** `expression` run in the browser's own window, what it did as WebDriver BiDi says it (`doing`
	 * names it in an error). */
	const inChrome = async (expression, doing) => {
		chrome ??= (await send("browsingContext.getTree", { maxDepth: 0, "moz:scope": "chrome" }).catch((error) => {
			throw new Error(`this Gecko can't ${doing} (${error.message}): it needs system access for the remote agent (Firefox 138 or newer)`);
		})).contexts[0].context;
		const result = await send("script.evaluate", { expression, target: { context: chrome }, awaitPromise: false });
		if (result.type === "exception") throw new Error(`${doing}: ${result.exceptionDetails.text}`);
		return result;
	};
	const browser = {
		/** Sets preferences while the browser runs, for every page of it; `{ name: value }`. */
		async setPrefs(values) {
			const set = Object.entries(values).map(([name, value]) => `Services.prefs.${typeof value === "boolean" ? "setBoolPref" : typeof value === "number" ? "setIntPref" : "setStringPref"}(${JSON.stringify(name)}, ${JSON.stringify(value)});`);
			await inChrome(set.join("\n"), `set ${Object.keys(values).join(", ")} as it runs`);
		},
		/**
		 * Makes `context` the shown tab, with focus in its page, as a person's browser has the tab
		 * they look at, and as Chromium's headless shell and Playwright's Firefox have every page.
		 * Activated alone, a tab of Zen's keeps focus where the browser put it for a blank tab, in its
		 * own window (the address bar), and a page loaded over WebDriver doesn't take it, as one a
		 * person typed in would; only going to another tab and back moved it. A document without
		 * focus fires no `focus` or `blur`, not even for `element.focus()` and `blur()`, so a test of
		 * a field left passed or failed by the tabs the tests before it had gone to.
		 */
		async focus(context) {
			await send("browsingContext.activate", { context });
			await inChrome(`Services.focus.activeWindow.gBrowser.selectedBrowser.focus()`, "focus a page");
		},
	};
	return {
		engine: "gecko",
		async page() {
			// Each page after the first in a window of its own (a profile's windows share its cookies as
			// its tabs do): on Linux, headless, a new tab never became active (asked for in front, it
			// never came; made behind, `goto`'s activate never answered), and a window's tab is. A tab
			// where windows can't be opened (Zen: "openWindow() not supported").
			const context =
				first ??
				(await send("browsingContext.create", { type: "window" }).catch(() => send("browsingContext.create", { type: "tab" }))).context;
			first = null;
			// The size Chromium's headless shell gives its pages, so a test sees one layout in both.
			await send("browsingContext.setViewport", { context, viewport: { width: 800, height: 600 } });
			return new GeckoPage(send, context, listeners, browser);
		},
		async close() {
			await send("session.end").catch(() => {});
			socket.close();
			child.kill();
			await new Promise((resolve) => (child.exitCode !== null ? resolve() : child.on("exit", resolve)));
			rmSync(profile, { recursive: true, force: true });
		},
	};
}

/** WebDriver's codes for the keys `press` knows by name. */
const GECKO_KEYS = { Enter: "\uE006", Escape: "\uE00C", Backspace: "\uE003", Tab: "\uE004", ArrowUp: "\uE013", ArrowDown: "\uE015", ArrowLeft: "\uE012", ArrowRight: "\uE014", Delete: "\uE017", Home: "\uE011", End: "\uE010" };

/** A value BiDi serialized, as `Runtime.evaluate`'s `returnByValue` gives it. */
function fromBidi(value) {
	switch (value?.type) {
		case "undefined":
			return undefined;
		case "null":
			return null;
		case "number":
			return typeof value.value === "number" ? value.value : Number(value.value);
		case "bigint":
			return BigInt(value.value);
		case "array":
		case "set":
			return (value.value ?? []).map(fromBidi);
		case "object":
		case "map":
			// No `value` for one already given, or past the depth asked for: empty, as Chromium's is.
			return Object.fromEntries((value.value ?? []).map(([key, each]) => [typeof key === "string" ? key : String(fromBidi(key)), fromBidi(each)]));
		case "node": {
			// An element as Chromium's console describes it: its name, its id, its classes.
			const { localName, nodeName, attributes = {} } = value.value ?? {};
			const classes = attributes.class?.trim().split(/\s+/).filter(Boolean) ?? [];
			return `${localName ?? nodeName?.toLowerCase() ?? "node"}${attributes.id ? `#${attributes.id}` : ""}${classes.map((each) => `.${each}`).join("")}`;
		}
		case "string":
		case "boolean":
		case "date":
			return value.value;
		default:
			return {};
	}
}

/**
 * A drag made of the DOM's own drag events, in the page, in the order a browser fires them, each
 * with its coordinates, all carrying one shared `DataTransfer` (as one drag's events do), so what
 * dragstart sets, drop reads. `start(from, over)`: each place a point (`{ x, y }`) or a selector,
 * whose element is scrolled into view and taken at its middle as the drag gets to it (as a person
 * scrolls to where a drag goes: measured all at once, scrolling to the last would move the first).
 * The element at `from`, or the nearest draggable one around it (`draggable="true"`, a link, an
 * image), gets dragstart (its `effectAllowed` "uninitialized" until a handler sets it), then drag
 * before each move. At each of `over`, the element there (hit-tested, as the browser finds it) gets
 * dragenter when the drag comes to it (and
 * the one it left, dragleave, after it: the browser's order), then dragover; their `dropEffect` is
 * the default for `effectAllowed` (copy, link, none, or else move) until a handler sets it, and a
 * dragover whose default is prevented accepts the drag with the `dropEffect` it left. `finish`:
 * drop on the last element, if it accepted the drag and `cancel` isn't asked, otherwise dragleave;
 * then dragend on the dragged element, its `dropEffect` the drop's ("none" if nothing took it).
 * Between them the drag is `window.__rocxDrag`.
 */
const DOM_DRAG = String.raw`({
	start(from, over) {
		const place = (each) => {
			if (typeof each !== "string") return each;
			const element = document.querySelector(each);
			element.scrollIntoView({ block: "center", behavior: "instant" });
			const r = element.getBoundingClientRect();
			return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
		};
		const at = place(from);
		const pressed = document.elementFromPoint(at.x, at.y);
		const source = pressed?.closest('[draggable="true"], a[href], img');
		if (!source) throw new Error("nothing draggable at (" + at.x + ", " + at.y + "): " + (pressed?.outerHTML.slice(0, 80) ?? "no element"));
		const transfer = new DataTransfer();
		transfer.effectAllowed = "uninitialized";
		const initial = () => (/^copy/.test(transfer.effectAllowed) ? "copy" : /^link/.test(transfer.effectAllowed) ? "link" : transfer.effectAllowed === "none" ? "none" : "move");
		const fire = (type, target, point, { effect = "none", related = null } = {}) => {
			transfer.dropEffect = type === "dragenter" || type === "dragover" ? initial() : effect;
			const event = new DragEvent(type, { bubbles: true, composed: true, cancelable: type !== "dragleave" && type !== "dragend", clientX: point.x, clientY: point.y, screenX: point.x, screenY: point.y, buttons: type === "drop" || type === "dragend" ? 0 : 1, relatedTarget: related, dataTransfer: transfer });
			return !target.dispatchEvent(event);
		};
		if (fire("dragstart", source, at)) return { started: false };
		const drag = (window.__rocxDrag = { source, transfer, fire, target: null, operation: "none", at });
		for (const point of over.map(place)) {
			fire("drag", source, drag.at);
			const target = document.elementFromPoint(point.x, point.y) ?? document.documentElement;
			if (target !== drag.target) {
				fire("dragenter", target, point, { related: drag.target });
				if (drag.target) fire("dragleave", drag.target, point, { related: target });
				drag.target = target;
			}
			drag.operation = fire("dragover", target, point) ? transfer.dropEffect : "none";
			drag.at = point;
		}
		return { started: true, items: transfer.types.map((type) => ({ mimeType: type, data: transfer.getData(type) })) };
	},
	finish(cancel) {
		const drag = window.__rocxDrag;
		window.__rocxDrag = null;
		if (!drag) return false;
		const dropped = !cancel && drag.operation !== "none";
		if (dropped) drag.fire("drop", drag.target, drag.at, { effect: drag.operation });
		else if (drag.target) drag.fire("dragleave", drag.target, drag.at);
		drag.fire("dragend", drag.source, drag.at, { effect: dropped ? drag.operation : "none" });
		return dropped;
	},
})`;

/** A tab of Gecko's: what `Page` has, over WebDriver BiDi. */
class GeckoPage {
	constructor(send, context, listeners, browser) {
		this.bidi = send;
		this.context = context;
		this.browser = browser;
		/** What the page logged and threw, for assertions: `{ type, text }` as Chromium's are. */
		this.console = [];
		this.errors = [];
		/** Who waits for the next dialog (`nextDialog`), and the one that opened with no one waiting. */
		this.dialogs = [];
		this.dialog = null;
		listeners.push((message) => {
			if (message.method === "browsingContext.userPromptOpened" && message.params.context === context) {
				const { type, message: text } = message.params;
				const waiter = this.dialogs.shift();
				if (waiter) waiter({ type, message: text });
				else this.dialog = { type, message: text };
				return;
			}
			if (message.method !== "log.entryAdded" || message.params.source?.context !== context) return;
			const entry = message.params;
			if (entry.type === "console") this.console.push({ type: entry.method === "warn" ? "warning" : entry.method, text: entry.args?.map((arg) => fromBidi(arg) ?? "").join(" ") ?? entry.text });
			else if (entry.type === "javascript" && entry.level === "error") this.errors.push(entry.text);
		});
	}

	async reload({ timeout = 10_000 } = {}) {
		await Promise.race([
			this.bidi("browsingContext.reload", { context: this.context, wait: "complete" }),
			new Promise((resolve, reject) => setTimeout(() => reject(new Error(`the reload didn't load in ${timeout} ms`)), timeout)),
		]);
	}

	async setViewport({ width, height }) {
		await this.bidi("browsingContext.setViewport", { context: this.context, viewport: { width, height } });
	}

	/**
	 * `Page.emulateMedia`, through Gecko's own preferences (WebDriver BiDi emulates no media
	 * features): `ui.prefersReducedMotion` and `layout.css.prefers-color-scheme.content-override`.
	 * They are the browser's, so every tab of it sees them, until they are changed again. Waits until
	 * this page's media queries see them (a preference reaches pages a moment after it is set).
	 */
	async emulateMedia(media) {
		const prefs = {};
		if ("reducedMotion" in media) prefs["ui.prefersReducedMotion"] = media.reducedMotion === "reduce" ? 1 : GECKO_PREFS["ui.prefersReducedMotion"];
		if ("colorScheme" in media) prefs["layout.css.prefers-color-scheme.content-override"] = media.colorScheme === "dark" ? 0 : media.colorScheme === "light" ? 1 : GECKO_PREFS["layout.css.prefers-color-scheme.content-override"];
		await this.browser.setPrefs(prefs);
		const checks = [];
		if ("reducedMotion" in media) checks.push(`matchMedia("(prefers-reduced-motion: reduce)").matches === ${media.reducedMotion === "reduce"}`);
		if ("colorScheme" in media) checks.push(`matchMedia("(prefers-color-scheme: dark)").matches === ${media.colorScheme === "dark"}`);
		if (checks.length) await this.wait(checks.join(" && "), 2000);
	}

	async nextDialog(timeout = 5000) {
		if (this.dialog) {
			const dialog = this.dialog;
			this.dialog = null;
			return dialog;
		}
		return new Promise((resolve, reject) => {
			const waiter = (dialog) => {
				clearTimeout(timer);
				resolve(dialog);
			};
			const timer = setTimeout(() => {
				this.dialogs.splice(this.dialogs.indexOf(waiter), 1);
				reject(new Error(`no dialog in ${timeout} ms`));
			}, timeout);
			this.dialogs.push(waiter);
		});
	}

	async answerDialog({ accept, text } = {}) {
		await this.bidi("browsingContext.handleUserPrompt", { context: this.context, accept, ...(text === undefined ? {} : { userText: text }) });
	}

	/** `Page.beforeEachDocument`, as a preload script. Not in the document with no address yet that
	 * Gecko makes on the way to another site's page (no secure context, so no `PushManager` there,
	 * say): the page's own document comes next, and gets it. */
	async beforeEachDocument(source) {
		await this.bidi("script.addPreloadScript", { functionDeclaration: `() => { if (location.href === "") return;\n${source}\n}`, contexts: [this.context] });
	}

	async clearCookies() {
		await this.bidi("storage.deleteCookies", {});
	}

	async setCookie(name, value, url) {
		await this.bidi("storage.setCookie", { cookie: { name, value: { type: "string", value }, domain: new URL(url).hostname, path: "/" } });
	}

	close() {
		return this.bidi("browsingContext.close", { context: this.context }).catch(() => {});
	}

	/**
	 * Goes to `url` and waits for it to load. The tab is made the shown one first, with focus in its
	 * page (`focus`): headless, Gecko's tabs are hidden (`document.visibilityState`) until one is,
	 * and a hidden one gets a frame about once a second, so its transitions and animations seem
	 * frozen; and a page without focus hears no `focus` or `blur`. (One tab of a browser shows, and
	 * has focus, at a time: the one last gone to.)
	 */
	async goto(url) {
		await this.browser.focus(this.context);
		await this.bidi("browsingContext.navigate", { context: this.context, url, wait: "complete" });
	}

	/** The value of `expression` (awaited when it is a promise). */
	async eval(expression) {
		const result = await this.bidi("script.evaluate", { expression, target: { context: this.context }, awaitPromise: true, serializationOptions: { maxObjectDepth: 32 } });
		if (result.type === "exception") throw new Error(result.exceptionDetails.text);
		return fromBidi(result.result);
	}

	async wait(expression, timeout = 5000) {
		const until = Date.now() + timeout;
		while (Date.now() < until) {
			try {
				if (await this.eval(`Boolean(${expression})`)) return;
			} catch (error) {
				if (!NAVIGATED_AWAY.test(error.message)) throw error;
			}
			await new Promise((resolve) => setTimeout(resolve, 25));
		}
		throw new Error(`timed out waiting for ${expression}`);
	}

	center(selector) {
		return centerOf(this, selector);
	}

	/** WebDriver's input actions, each source's in turn. */
	actions(actions) {
		return this.bidi("input.performActions", { context: this.context, actions });
	}

	async click(selector) {
		const { x, y } = await this.center(selector);
		await this.clickAt(x, y);
	}

	/** `Page.clickAt`: WebDriver's pointer actions, with its key actions holding `modifiers` around them. */
	async clickAt(x, y, { modifiers = [] } = {}) {
		modifierBits(modifiers);
		const at = { x: Math.round(x), y: Math.round(y) };
		const pointer = [{ type: "pointerMove", ...at }, { type: "pointerDown", button: 0 }, { type: "pointerUp", button: 0 }];
		const pause = { type: "pause" };
		if (!modifiers.length) return this.actions([{ type: "pointer", id: "mouse", parameters: { pointerType: "mouse" }, actions: pointer }]);
		// One tick at a time across the sources: the keys go down, the pointer clicks, the keys come up.
		const keys = modifiers.map((name) => MODIFIERS[name][1]);
		await this.actions([
			{ type: "key", id: "keyboard", actions: [...keys.map((value) => ({ type: "keyDown", value })), ...pointer.map(() => pause), ...keys.map((value) => ({ type: "keyUp", value }))] },
			{ type: "pointer", id: "mouse", parameters: { pointerType: "mouse" }, actions: [...keys.map(() => pause), ...pointer, ...keys.map(() => pause)] },
		]);
	}

	async moveTo(x, y) {
		await this.actions([{ type: "pointer", id: "mouse", parameters: { pointerType: "mouse" }, actions: [{ type: "pointerMove", x: Math.round(x), y: Math.round(y) }] }]);
	}

	/** `Page.mouseDrag`, with WebDriver's pointer actions. */
	async mouseDrag(from, to, { steps = 3 } = {}) {
		const moves = [];
		for (let step = 1; step <= steps; step++) moves.push({ type: "pointerMove", x: Math.round(from.x + ((to.x - from.x) * step) / steps), y: Math.round(from.y + ((to.y - from.y) * step) / steps), duration: 20 });
		await this.actions([{ type: "pointer", id: "mouse", parameters: { pointerType: "mouse" }, actions: [{ type: "pointerMove", x: Math.round(from.x), y: Math.round(from.y) }, { type: "pointerDown", button: 0 }, ...moves, { type: "pointerUp", button: 0 }] }]);
	}

	/** `Page.tap`, with WebDriver's touch actions. */
	async tap(x, y) {
		const at = { x: Math.round(x), y: Math.round(y) };
		await this.actions([{ type: "pointer", id: "finger", parameters: { pointerType: "touch" }, actions: [{ type: "pointerMove", ...at }, { type: "pointerDown", button: 0 }, { type: "pointerUp", button: 0 }] }]);
	}

	async type(selector, text) {
		await this.eval(`document.querySelector(${JSON.stringify(selector)}).focus()`);
		await this.insertText(text);
	}

	/** Text typed where the caret is, a key at a time (each `keydown`, `input` and `keyup` fires). */
	insertText(text) {
		return this.actions([{ type: "key", id: "keyboard", actions: [...text].flatMap((value) => [{ type: "keyDown", value }, { type: "keyUp", value }]) }]);
	}

	/** A key, pressed and released, by its `key` as the browser reports it (`" "` is the space bar),
	 * with `modifiers` held around it ("Alt", "Control", "Meta", "Shift"). */
	press(key, { modifiers = [], code } = {}) {
		modifierBits(modifiers);
		if (code !== undefined) throw new Error(`Gecko can't press ${JSON.stringify(key)} at ${code}: WebDriver's key actions take a key's code from the key (dispatch a KeyboardEvent in the page instead)`);
		const value = GECKO_KEYS[key] ?? key;
		const keys = modifiers.map((name) => MODIFIERS[name][1]);
		return this.actions([
			{
				type: "key",
				id: "keyboard",
				actions: [...keys.map((each) => ({ type: "keyDown", value: each })), { type: "keyDown", value }, { type: "keyUp", value }, ...keys.map((each) => ({ type: "keyUp", value: each }))],
			},
		]);
	}

	/**
	 * A drag: what `Page.drag` does, made of the DOM's own drag events (`DOM_DRAG`), as Gecko can't
	 * be made to: a drag started with WebDriver's pointer actions gets dragstart, dragenter and
	 * dragover, but never drop or dragend, and neither pointer-up nor Escape ends it, headless or
	 * not (Mozilla's bug 1515879: no pref changes it, nor pauses and moves between the actions). So
	 * no pointer or mouse events, either: a real press would start Gecko's own drag, which would
	 * then never end. The events aren't trusted (`isTrusted` is false). The drag's data, as
	 * dragstart left it: `{ items }`.
	 */
	async drag(from, over, { drop = true } = {}) {
		const made = await this.eval(`${DOM_DRAG}.start(${JSON.stringify(from)}, ${JSON.stringify([].concat(over))})`);
		if (!made.started) throw new Error("the drag didn't start: dragstart's default was prevented");
		if (drop) await this.finish();
		return { items: made.items };
	}

	async finish({ cancel = false } = {}) {
		await this.eval(`${DOM_DRAG}.finish(${cancel})`);
	}

	/** `Page.touchDrag`, with WebDriver's touch actions (a pointer whose `pointerType` is "touch":
	 * touch events, and the pointer events Gecko makes of them). Gecko's actions can't call a touch
	 * off: `lift({ cancel })` lifts it. Nor does a swipe scroll: the touches go to the page past the
	 * browser's own scrolling. */
	async touchDrag(from, over, { hold = 400, steps = 6, lift = true } = {}) {
		const start = typeof from === "string" ? await this.center(from) : from;
		const moves = [];
		let at = start;
		for (const target of [].concat(over)) {
			const to = typeof target === "string" ? await this.center(target) : target;
			for (let step = 1; step <= steps; step++) moves.push({ type: "pointerMove", x: Math.round(at.x + ((to.x - at.x) * step) / steps), y: Math.round(at.y + ((to.y - at.y) * step) / steps), duration: 20 });
			at = to;
		}
		const pressed = [{ type: "pointerMove", x: Math.round(start.x), y: Math.round(start.y) }, { type: "pointerDown", button: 0 }, ...(hold ? [{ type: "pause", duration: hold }] : []), ...moves];
		await this.actions([{ type: "pointer", id: "finger", parameters: { pointerType: "touch" }, actions: lift ? [...pressed, { type: "pointerUp", button: 0 }] : pressed }]);
		this.touching = lift ? null : at;
	}

	async lift() {
		this.touching = null;
		await this.actions([{ type: "pointer", id: "finger", parameters: { pointerType: "touch" }, actions: [{ type: "pointerUp", button: 0 }] }]);
	}

	/** A PNG of the page at `width` (the whole page when `full`), in light or dark. */
	async screenshot({ width = 1280, height = 900, full = false, dark = false } = {}) {
		await this.emulateMedia({ colorScheme: dark ? "dark" : "light" });
		await this.bidi("browsingContext.setViewport", { context: this.context, viewport: { width, height } });
		const { data } = await this.bidi("browsingContext.captureScreenshot", { context: this.context, origin: full ? "document" : "viewport" });
		return Buffer.from(data, "base64");
	}
}
