// The browser's side of rocx-engine (D-158): the engine runs in the app's wasm (web/host
// is rocx-engine for wasm32, linked with the app), keeps the reactive graph and its own document,
// and after each flush sends what changed as one batch of ops (engine/src/dom.rs's `ops`), which
// this applies to the page's DOM. This is what only a browser can do, and nothing that decides:
//
// - **Hydrating is a claim mode.** The engine renders the app as if anew; its first batch isn't
//   applied. Its document is read whole (`rocx_describe`) and walked beside the server's DOM, each
//   node claimed for the engine's id (a text the HTML parser joined to its neighbour split off; the
//   engine's own comments, which the server never writes, made). A page that isn't what the app
//   renders throws when hydrating strictly; otherwise the element whose children aren't has them
//   made anew from the engine's document (D-263), keeping the server's `<NoHydration>` regions, the
//   host's elements and an extension's (D-112); `<head>` stays as the server sent it.
// - **Events** are listened for on the document, by name (the engine says which its handlers take),
//   and sent to the engine's node they happened on; the engine bubbles them through its document and
//   answers at once whether a handler took what the browser would do (`preventDefault`). A link's
//   click and a form's submit are asked of the engine after the page's own handlers (`rocx_link`,
//   `rocx_submit`): one of the app's pages is navigated to in place, an endpoint's form sent by it.
// - **Requests, streams, timers, the clock, history, focus, scroll** are the engine's platform's
//   (engine/src/platform.rs), answered here: fetch, server-sent events read from a fetch,
//   setTimeout, performance.now, pushState and popstate.
// - **Transitions in and out, glides and View Transitions** are played here, as the engine decides
//   them: what enters, what leaves (taken away once its animations end: `rocx_left`), what moved.
//
// A call into Roc is guarded here (`js_guarded`): a crash or a read that waits throws through the
// wasm frames (`js_escape`), and the shadow stack is put back.

const decoder = new TextDecoder();
const encoder = new TextEncoder();
const ESCAPE = Symbol("rocx escape");
const LAST = 0xffffffff;
const SVG = "http://www.w3.org/2000/svg";
const HTML = "http://www.w3.org/1999/xhtml";

/** An element the host put in the page, not the app (the bootstrap, the dev reload script, the title
 * and head elements the runtime keeps). */
const hosts = (node) => node.nodeType === 1 && node.hasAttribute("data-rocx");
/** Text that is only HTML's whitespace, which the parser drops or moves around `<html>`. */
const blank = (text) => /^[\t\n\f\r ]*$/.test(text);
const isRegionStart = (data) => data === "nohydration" || data === "nohydration:read";
/** Elements whose content is text alone (RCDATA): the engine's nodes in them (its own empty comments
 * among them) are kept in a shadow, and the element given their text (`rcdataOf`, `syncText`), or
 * a `<textarea>` its `value` (`textareaValues`, `rcdataText`). */
const RCDATA = new Set(["title", "textarea"]);
const VOID = new Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]);
const RANGES = new Set(["app", "html", "list", "loading", "errored", "x", "show", "for", "row", "fallback", "nohydration", "story"]);
/** Events that don't bubble: sent to the element alone (its own handlers). */
const ALONE = new Set(["focus", "blur", "mouseenter", "mouseleave", "pointerenter", "pointerleave", "load", "error", "scroll", "toggle", "play", "pause", "ended", "loadedmetadata", "timeupdate", "volumechange", "invalid", "cancel", "close", "beforetoggle"]);
/** The drag events: any of them named by a handler, all are listened for (a drop target takes
 * dragover too, which no handler names). */
const DRAGS = ["dragstart", "dragenter", "dragover", "dragleave", "drop", "dragend"];
/** Events only the window has: listened for there. */
const WINDOW = new Set(["resize", "hashchange", "online", "offline", "storage", "message", "pageshow", "pagehide", "orientationchange", "beforeprint", "afterprint"]);
/** What a popover's own style changes, put back to the element's on a drag's copy of it. */
const POPOVER_LOOK = ["color", "background-color", "overflow-x", "overflow-y", "padding-top", "padding-right", "padding-bottom", "padding-left", ...["top", "right", "bottom", "left"].flatMap((side) => [`border-${side}-width`, `border-${side}-style`, `border-${side}-color`])];
/** A drag by touch or a pen: held this long before it starts; a move
 * farther than `slop` before then is a scroll. */
const POINTER_DRAG = { hold: 250, slop: 8, edge: 48, speed: 16 };
const MAC = typeof navigator !== "undefined" && /mac|iphone|ipad|ipod/i.test(navigator.userAgentData?.platform ?? navigator.platform ?? "");

/** The modifier keys an event says were held, as the engine reads them (`KeyPress`, `Html.keys_of`):
 * Shift, Ctrl, Alt, Meta and Mod (Meta on a Mac, else Ctrl), `1` or `0` each. */
const modifierFlags = (event) => [event.shiftKey, event.ctrlKey, event.altKey, event.metaKey, MAC ? event.metaKey : event.ctrlKey].map((on) => (on ? "1" : "0")).join("");
const camel = (property) => property.replace(/-([a-z])/g, (_, letter) => letter.toUpperCase());
/** What a drag or a paste carries but its files, as a `.data` handler is given it. */
const itemsOf = (transfer) => JSON.stringify([...(transfer?.types ?? [])].filter((type) => type !== "Files" && type !== "application/x-rocx").map((type) => ({ type, value: transfer.getData(type) })));
/** How many files the page keeps by their `blob:` URLs (`files`), the oldest let go of first. */
const FILES_KEPT = 256;
/** A history entry's key: random, kept in its state. */
const entryKey = () => Math.random().toString(36).slice(2, 10);
/** Where the entry with `key` was scrolled to when the page went (a reload's), if it was. */
const scrollOf = (key) => {
	try {
		const kept = JSON.parse(sessionStorage.getItem(`rocx:scroll:${key}`) ?? "null");
		return Array.isArray(kept) ? kept : null;
	} catch {
		return null;
	}
};
const reducedMotion = () => typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches;
/** A transition's hidden style that moves its element as a transform does (`unanchor`): `translate`,
 * `scale`, `rotate`, `transform`, a motion path's `offset-*`, or a custom property, which may set
 * any of them. */
const MOVES = /^(--|translate$|scale$|rotate$|transform$|offset-)/;

/** What hydration found that the server's DOM doesn't match. */
class Mismatch extends Error {
	constructor(message, found = null) {
		super(message);
		this.found = found;
	}
}

/** A node as a mismatch names it: `<div#id.class>`, `<!--show-->`, `text`, or `nothing`. */
function named(node) {
	if (!node) return "nothing";
	if (node.nodeType === 1) {
		const id = node.id ? `#${node.id}` : "";
		const classes = (node.getAttribute("class") ?? "")
			.split(/\s+/)
			.filter((name) => name && !name.startsWith("rx-"))
			.slice(0, 3);
		return `<${node.localName}${id}${classes.map((name) => `.${name}`).join("")}>`;
	}
	if (node.nodeType === 3) return "text";
	if (node.nodeType === 8) return `<!--${node.data.slice(0, 40)}-->`;
	if (node.nodeType === 10) return "<!doctype>";
	return node.nodeName;
}

/** Where `element` is in the page, ` in body > main > ul.rows`, or nothing. */
function placed(element) {
	const path = [];
	for (let at = element; at?.nodeType === 1 && at.localName !== "html" && path.length < 6; at = at.parentNode) path.unshift(named(at).slice(1, -1));
	return path.length ? ` in ${path.join(" > ")}` : "";
}

/** A <script> that won't run: one built again mustn't run twice (a script the HTML parser makes for
 * `innerHTML` is marked as started). */
function inertScript() {
	const template = document.createElement("template");
	template.innerHTML = "<script></script>";
	return document.importNode(template.content.firstChild, true);
}

/** Elements hydrating passed over (D-112): an extension's, straight in `<html>`, `<head>` or `<body>`. */
const foreignNodes = new WeakSet();

/**
 * Walks the server's DOM, a node at a time, the children of `parent`, passing over the host's own
 * elements (`[data-rocx]`), and, where `foreign` allows (straight in `<html>`, `<head>` or `<body>`,
 * not hydrating strictly), an extension's elements (D-112).
 */
class Cursor {
	constructor(node, parent, foreignKept) {
		this.parent = parent;
		this.foreignKept = foreignKept;
		this.node = node;
	}
	get node() {
		return this.at;
	}
	set node(node) {
		while (node && hosts(node)) node = node.nextSibling;
		this.at = node;
	}
	get top() {
		return this.parent?.nodeType === 9 || (this.parent !== null && this.parent === this.parent.ownerDocument?.documentElement);
	}
	get foreign() {
		const parent = this.parent;
		const doc = parent?.ownerDocument;
		return this.foreignKept && !!doc && (parent === doc.body || parent === doc.head || parent === doc.documentElement);
	}
	passForeign(check) {
		if (!this.foreign) return;
		let at = this.node;
		while (at && at.nodeType === 1 && !check(at)) at = at.nextSibling;
		if (!at || !check(at)) return;
		for (let node = this.node; node !== at; node = node.nextSibling) foreignNodes.add(node);
		this.node = at;
	}
	left(blankToo) {
		const foreign = this.foreign;
		for (let node = this.node; node; node = node.nextSibling) {
			if (hosts(node) || ((blankToo || foreign) && node.nodeType === 3 && blank(node.data))) continue;
			if (foreign && node.nodeType === 1) {
				foreignNodes.add(node);
				continue;
			}
			return node;
		}
		return null;
	}
	take(check, what) {
		// The document's doctype, which the engine's document has no node for.
		if (this.parent?.nodeType === 9 && this.node?.nodeType === 10 && !check(this.node)) this.node = this.node.nextSibling;
		if (this.node && !check(this.node)) this.passForeign(check);
		const node = this.node;
		if (!node || !check(node)) throw new Mismatch(`expected ${what}, found ${named(node)}${placed(this.parent)}`, node);
		this.node = node.nextSibling;
		return node;
	}
	comment(label) {
		return this.take((node) => node.nodeType === 8 && node.data === label, `<!--${label}-->`);
	}
	/** The text here made one with those right after it (D-263): the parser leaves none side by side,
	 * but a script that changed the page before it hydrated may, as the one that puts back an e-mail
	 * address a proxy hid. */
	joinText() {
		const text = this.node;
		if (text?.nodeType !== 3) return;
		while (text.nextSibling?.nodeType === 3) {
			text.data += text.nextSibling.data;
			text.nextSibling.remove();
		}
	}
	/** The comment that ends the range starting before here (`<!--/label-->`), ranges inside skipped. */
	closing(label) {
		let depth = 0;
		for (let node = this.node; node; node = node.nextSibling) {
			if (node.nodeType !== 8) continue;
			if (!node.data.startsWith("/") && RANGES.has(node.data.split(":")[0])) depth++;
			else if (node.data.startsWith("/")) {
				if (depth === 0) {
					if (node.data !== `/${label}`) break;
					return node;
				}
				depth--;
			}
		}
		throw new Mismatch(`no <!--/${label}-->${placed(this.parent)}`);
	}
}

/** The `<NoHydration>` regions under `root`, in order, each its comments and what is between them. */
function regionsOf(root) {
	const regions = [];
	const walker = (root.ownerDocument ?? root).createTreeWalker(root, 128 /* NodeFilter.SHOW_COMMENT */);
	for (let node = walker.nextNode(); node; node = walker.nextNode()) {
		if (!isRegionStart(node.data)) continue;
		let end = node.nextSibling;
		while (end && !(end.nodeType === 8 && end.data === "/nohydration")) end = end.nextSibling;
		if (end) regions.push({ start: node, end });
	}
	return regions;
}

/**
 * How far a box has gone through a screen `screen` pixels high, as `on:passing` tells it
 * (Html.Passing): `through`, from its top at the screen's bottom (0) to its bottom at the screen's
 * top (1); `within`, while it covers the screen, from its top at the top to its bottom at the
 * bottom, or for a box shorter than the screen, while all of it shows, from its bottom at the
 * bottom to its top at the top. Each in ten-thousandths, `through,within`.
 */
export function passingOf(top, height, screen) {
	const share = (part, whole) => (whole > 0 ? Math.round(Math.min(Math.max(part / whole, 0), 1) * 10000) : part >= 0 ? 10000 : 0);
	const through = share(screen - top, screen + height);
	const within = height > screen ? share(-top, height - screen) : height < screen ? share(screen - top - height, screen - height) : share(-top, 0);
	return `${through},${within}`;
}

/** SVG"s elements whose names have capitals, by the name HTML"s parser gives them outside `<svg>`
 * (a template"s, lowered): `toSvg` makes them with their own. */
const SVG_CASE = new Map([["altglyph", "altGlyph"], ["altglyphdef", "altGlyphDef"], ["altglyphitem", "altGlyphItem"], ["animatecolor", "animateColor"], ["animatemotion", "animateMotion"], ["animatetransform", "animateTransform"], ["clippath", "clipPath"], ["feblend", "feBlend"], ["fecolormatrix", "feColorMatrix"], ["fecomponenttransfer", "feComponentTransfer"], ["fecomposite", "feComposite"], ["feconvolvematrix", "feConvolveMatrix"], ["fediffuselighting", "feDiffuseLighting"], ["fedisplacementmap", "feDisplacementMap"], ["fedistantlight", "feDistantLight"], ["fedropshadow", "feDropShadow"], ["feflood", "feFlood"], ["fefunca", "feFuncA"], ["fefuncb", "feFuncB"], ["fefuncg", "feFuncG"], ["fefuncr", "feFuncR"], ["fegaussianblur", "feGaussianBlur"], ["feimage", "feImage"], ["femerge", "feMerge"], ["femergenode", "feMergeNode"], ["femorphology", "feMorphology"], ["feoffset", "feOffset"], ["fepointlight", "fePointLight"], ["fespecularlighting", "feSpecularLighting"], ["fespotlight", "feSpotLight"], ["fetile", "feTile"], ["feturbulence", "feTurbulence"], ["foreignobject", "foreignObject"], ["glyphref", "glyphRef"], ["lineargradient", "linearGradient"], ["radialgradient", "radialGradient"], ["textpath", "textPath"]]);

export class Engine {
	/** How long a page's document fetched is used again (ms), how many are kept, and the rest before
	 * a link the pointer rests on is fetched ahead. */
	static FRESH = 10_000;
	static CACHE = 8;
	static REST = 65;
	/** The waits (ms) before a read or a page's document that failed is tried again: 3 s in all. */
	static RETRY = [250, 500, 1000, 1250];

	/**
	 * An app, started: `source` is its wasm (a `Response`, its promise, or bytes), its Roc alone, and
	 * `over` the engine's, which it runs over (`beside`), with the page as the engine's platform.
	 * (Without `over`, `source` is the two linked into one: the playground's.) `base`: the site's path (`/rocx/` for a copy served there; `/` by default): the
	 * engine's addresses are the app's own, made the site's here. `effects`: page functions for
	 * `Browser.call!`, beside a plugin's on `window.rocxEffects`.
	 */
	static async load(source, { over = null, base = "/", effects = {}, asks = {}, chunks = null } = {}) {
		const engine = new Engine({ base, effects, asks });
		// A wasm split by page (D-226): the chunks this page loads are asked for at once, beside main.
		let asked = [];
		if (chunks) asked = engine.chunksAsked(chunks); //#split
		const [app, module] = await Promise.all([Engine.compiled(source), over && Engine.compiled(over)]);
		engine.module = module ?? app;
		engine.ex = (await WebAssembly.instantiate(engine.module, { env: engine.imports() })).exports;
		engine.main = engine.ex;
		if (module) {
			engine.app = app;
			engine.beside((await WebAssembly.instantiate(app, engine.room(app))).exports);
		}
		await Promise.all(asked.map((name) => engine.chunk(name))); //#split
		return engine;
	}

	/** A wasm's module: of a `Response`, compiled as it arrives where it says what it is, or bytes. */
	static async compiled(source) {
		const given = await source;
		if (!(given instanceof Response)) return WebAssembly.compile(given);
		if (!given.ok) throw new Error(`${given.url} was answered ${given.status}`);
		return given.headers.get("content-type")?.startsWith("application/wasm") ? WebAssembly.compileStreaming(given) : WebAssembly.compile(await given.arrayBuffer());
	}

	/**
	 * What an app's wasm is instantiated with (D-279): the engine's memory, table, stack and functions,
	 * the first two grown to what the app says it needs (its section `rocx.app`: the memory's pages, the
	 * table's places, the places of its two entries, each a LEB128 number). Before anything of the
	 * engine's runs, whose allocator takes the memory after what is there.
	 */
	room(app) {
		const said = WebAssembly.Module.customSections(app, "rocx.app")[0];
		if (!said) throw new Error("rocx: the app's wasm isn't one this engine runs: another version of rocx built it");
		const bytes = new Uint8Array(said);
		const numbers = [0];
		let shift = 0;
		for (const byte of bytes) {
			numbers[numbers.length - 1] += (byte & 127) * 2 ** shift;
			shift += 7;
			if (byte & 128) continue;
			numbers.push(0);
			shift = 0;
		}
		const [pages, places, mount, run] = numbers;
		const { memory, __indirect_function_table: table } = this.ex;
		memory.grow(Math.max(0, pages - memory.buffer.byteLength / 65536));
		table.grow(Math.max(0, places - table.length));
		this.entries = [mount, run];
		return { env: this.ex };
	}

	/** The app is in, over the engine: its functions are in the table, and its chunks take what they need
	 * of its exports. */
	beside(exports) {
		this.main = exports;
		this.ex.rocx_entries(...this.entries);
	}

	/**
	 * An app whose wasm is split by page (D-226): app.wasm is main, and beside it are chunks, each
	 * the code and data only some pages reach. A page's document names the ones it loads (its
	 * bootstrap's `data-chunks`, which the server wrote from the split's manifest). `names`: this
	 * page's; `url`: a chunk's address by its name (beside start.js; a chunk is named by its bytes,
	 * so a browser keeps it); or, in Node, `bytes`: a chunk's bytes by its name. Each is compiled as
	 * it arrives (`chunkModule`) and instantiated over main's exports once main is there (`chunk`):
	 * it writes its functions into main's table and its data into main's memory, where they were
	 * before the split. No page runs before its chunks are in: this one hydrates after them, and a
	 * navigation's document is given to the engine after its own (`pageFor`). `parts`: the `<Lazy>`
	 * parts the page may show, with their chunks (its bootstrap's `data-parts`, D-254), loaded when
	 * one first renders (`partIn`); those the server rendered are among `names`.
	 */
	chunksAsked({ names = [], parts = "", url = null, bytes = null }) {
		this.chunkSource = { url, bytes };
		this.chunks = new Map();
		this.chunkModules = new Map();
		this.chunksIn = new Set();
		this.parts = new Map();
		this.partsAre(parts);
		for (const name of names) this.chunkModule(name).catch(() => {});
		return names;
	}

	/** The `<Lazy>` parts a page may show, each with its chunks, as its bootstrap names them
	 * (`data-parts`: `3fa2b91c:chunk-…,chunk-… …`, D-254), known from now on: a part's chunks are
	 * the same on every page of a build. */
	partsAre(text) {
		for (const part of text.split(" ")) {
			const [name, chunks] = part.split(":");
			if (name && chunks !== undefined) this.parts.set(name, chunks.split(",").filter(Boolean));
		}
	}

	/** The parts a page's document names (its bootstrap's `data-parts`). */
	partsOf(text) {
		return /<script type="module" data-rocx[^>]*\sdata-parts="([^"]*)"/.exec(text)?.[1] ?? "";
	}

	/**
	 * A `<Lazy>` part's code (D-254, `js_part`): in where the page names no chunks for it (its code
	 * is in main, or in the page's own chunks) or they are all in. If not, they are asked for now,
	 * and the engine is told as a request's answer (`id`'s): `rocx_answered` when they are in,
	 * `rocx_failed` with why when one can't be had (fetched twice, as a page's are: `chunkModule`),
	 * so the part fails into the nearest `<Errored>`, whose retry asks again. A part no document has
	 * named (`data-parts`, where every document names the parts it may show) is a mistake of the
	 * server's: its code may be in no chunk that is in, so it fails the same way, rather than call
	 * into a place of the table that is empty.
	 */
	partIn(id, name) {
		const names = this.parts.get(name);
		if (names?.every((chunk) => this.chunksIn.has(chunk))) return true;
		const loading = names ? Promise.all(names.map((chunk) => this.chunk(chunk))) : Promise.reject(new Error("no document of this build named it (data-parts), so where its code is isn't known"));
		loading.then(
			() => {
				this.put("", "", "");
				this.ex.rocx_answered(id, 200, 0);
			},
			(error) => {
				this.put(`rocx: the code of the <Lazy> part ${name} couldn't be loaded: ${error?.message ?? error}`);
				this.ex.rocx_failed(id);
			},
		);
		return false;
	}

	/** A chunk's module, compiled: fetched once, and once more if that fails (a fetch that failed, or
	 * an answer that isn't the file); one that still can't be had isn't kept, so it is asked for
	 * again when a page next needs it. */
	chunkModule(name) {
		let compiling = this.chunkModules.get(name);
		if (compiling) return compiling;
		const once = async () => {
			if (this.chunkSource.bytes) return WebAssembly.compile(this.chunkSource.bytes(name));
			return Engine.compiled(fetch(this.chunkSource.url(name)));
		};
		compiling = once().catch(() => once());
		this.chunkModules.set(name, compiling);
		compiling.catch(() => this.chunkModules.delete(name));
		return compiling;
	}

	/** A chunk in, once: its module instantiated over main's exports (`{ main }`). */
	chunk(name) {
		let loading = this.chunks.get(name);
		if (loading) return loading;
		loading = this.chunkModule(name)
			.then((module) => WebAssembly.instantiate(module, { main: this.main }))
			.then(() => {
				this.chunksIn.add(name);
			});
		this.chunks.set(name, loading);
		loading.catch(() => this.chunks.delete(name));
		return loading;
	}

	/**
	 * A call into Roc that trapped where the app's wasm is split by page (D-226): what a call into a
	 * chunk that isn't loaded comes to, its place in main's table empty and its data's memory still
	 * zero (an empty table entry, or an address out of bounds). A page's chunks are all in before
	 * the page runs, so this is a bug in rocx, or a document that named the wrong chunks. Nothing
	 * waits for a chunk: the call ends as a crash ends one, which the engine says as it says a
	 * crash (`rocx:error`, D-221), and a strict page (the tests') throws.
	 */
	lateCall(error) {
		if (!this.chunks || !(error instanceof WebAssembly.RuntimeError)) return false;
		const message = `rocx: the app's wasm trapped (${error.message}). It is split by page, and a call into a part of it that isn't loaded ends so: the page's document named no chunk that has it`;
		if (this.strict) throw new Error(message);
		console.error(message);
		return true;
	}

	/** The chunks a page's document names (its bootstrap's `data-chunks`). */
	chunksOf(text) {
		return (/<script type="module" data-rocx[^>]*\sdata-chunks="([^"]*)"/.exec(text)?.[1] ?? "").split(" ").filter(Boolean);
	}

	constructor({ base, effects, asks = {} }) {
		this.base = base.endsWith("/") ? base : `${base}/`;
		this.effects = effects;
		/** The page's functions `Browser.ask!` asks (D-159), by name: `asks`, then `window.rocxAsks`. */
		this.asks = asks;
		this.nodes = [];
		// Each node's id in the engine's document (elements, the document, rows' comments), kept on the
		// node itself under a key of this engine's: a WeakMap's table grows with every node it ever held
		// and stays that big once they are gone (2 MB after 25 lists of a thousand rows made and cleared).
		const key = Symbol("rocx id");
		this.ids = {
			get: (node) => node?.[key],
			set: (node, id) => {
				node[key] = id;
			},
			has: (node) => node?.[key] !== undefined,
		};
		this.templates = [];
		this.templateRcdata = [];
		this.events = new Set();
		this.streams = new Map();
		this.timers = new Map();
		this.calling = [];
		this.historyIndex = 0;
		this.title = undefined;
		this.stats = { patches: 0 };
		// What the engine counts and holds (the tests read them): runs, runs that waited, a store's
		// selections' runs; boxes kept, parts leaving.
		const counted = (at) => () => this.counts()[at];
		Object.defineProperties(this.stats, { runs: { get: counted(0), enumerable: true }, aborts: { get: counted(1), enumerable: true }, selections: { get: counted(2), enumerable: true } });
		this.kept = { get size() { return counted(3)(); } };
		this.leaving = { get size() { return counted(5)(); } };
		this.leaveListeners = { get size() { return counted(6)(); } };
		this.claiming = false;
		this.batches = [];
		this.transitioning = false;
		this.listeners = [];
		this.frameWanted = false;
		this.page = typeof document === "undefined" ? null : document;
		/** Each drag zone's count of enters less leaves, by element. */
		this.depths = new Map();
		/** The elements that glide by a key, by their id (`keyed`). */
		this.keyed = new Map();
		/** Each element's glide playing, and how to put back one lifted for its glide. */
		this.glides = new Map();
		this.liftedOnes = new Map();
		/** Each element an animation moves (a glide, a transition that translates, scales or rotates it):
		 * its own `overflow-anchor` (value and priority), put back once the last of them is over, and the
		 * animations moving it (`unanchor`). */
		this.anchors = new Map();
		/** The channels' stream as the tests look at it: its channels, how often it opened. */
		const engine = this;
		// The tests' look at the channels' stream: its stream, its connects, and its
		// first wait after a drop (`first`, the engine's).
		this.hub = {
			stream: null,
			stats: { connects: 0 },
			set first(ms) {
				engine.ex?.rocx_live_wait?.(ms);
			},
		};
		/** Told of what the engine plays (`glide`), for the tests. */
		this.observer = null;
		/** The engine's info and debug lines, the last 200 (`verbose`: on the console too). */
		this.logs = [];
		/** Each page's document by its address: `{ at, promise }`, the promise
		 * `{ response, text }`; one complete at most `FRESH` ms ago is used again, the last `CACHE` kept,
		 * and the server's data changing (a submission's answer) empties it (`pageFor`). */
		this.pages = new Map();
		/** The rest before a link the pointer rests on is fetched ahead. */
		this.REST = Engine.REST;
		/** The files handlers were given, by their `blob:` URLs: what a form or
		 * an action posting one sends in its place. */
		this.files = new Map();
		/** Each RCDATA element's shadow (`rcdataOf`): the engine's nodes in it, whose text it shows. */
		this.shadows = new Map();
		/** Each `<textarea>`'s `value` (`setAttribute`), kept here and not as its attribute, which a
		 * textarea doesn't read and the server doesn't write: its text and its property are the value
		 * (`rcdataText`, `attribute`), so the page is the server's markup (D-244). */
		this.textareaValues = new WeakMap();
		/** The effects rocx itself has (`Browser.call!("rocx:focus", id)`). */
		this.builtins = {
			"rocx:focus": (id) => this.page?.getElementById?.(id)?.focus(),
			// The dev bar's picks (D-209), kept for the next load.
			"rocx:variants.set": (picks) => {
				try {
					globalThis.localStorage?.setItem("rocx:variants", JSON.stringify(picks));
				} catch {}
			},
		};
		/** The questions rocx itself answers (`Browser.languages!`, D-164: the browser's languages). */
		this.builtinAsks = {
			"rocx:languages": () => (typeof navigator === "undefined" ? [] : [...(navigator.languages ?? [navigator.language].filter(Boolean))]),
			// The variants the dev bar picked (D-209), kept in the browser: `[{ key, at }]`.
			"rocx:variants.get": () => {
				try {
					return JSON.parse(globalThis.localStorage?.getItem("rocx:variants") ?? "[]");
				} catch {
					return [];
				}
			},
		};
	}

	// ---- The wasm ----

	text(ptr, len) {
		return decoder.decode(new Uint8Array(this.ex.memory.buffer, ptr, len));
	}

	/** Fields (`Out`'s): each its byte length (u32) then its UTF-8. */
	fieldsAt(ptr, len) {
		const bytes = new Uint8Array(this.ex.memory.buffer, ptr, len);
		const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
		const out = [];
		let at = 0;
		while (at + 4 <= len) {
			const size = view.getUint32(at, true);
			at += 4;
			out.push(decoder.decode(bytes.subarray(at, at + size)));
			at += size;
		}
		return out;
	}

	/** `length` bytes of the wasm's memory, in the room `room(length)` makes there (the scratch, the
	 * result buffer). The room first: making it may grow the memory, which detaches the buffer read
	 * before. */
	roomFor(room, length) {
		const at = room(length);
		return new Uint8Array(this.ex.memory.buffer, at, length);
	}

	/** `values` as fields (`fieldsAt`'s) in the room `room` makes (`roomFor`); their length. */
	writeFields(room, values) {
		const encoded = values.map((value) => encoder.encode(String(value ?? "")));
		const total = encoded.reduce((sum, bytes) => sum + 4 + bytes.length, 0);
		const into = this.roomFor(room, total);
		const view = new DataView(into.buffer, into.byteOffset, total);
		let at = 0;
		for (const bytes of encoded) {
			view.setUint32(at, bytes.length, true);
			into.set(bytes, at + 4);
			at += 4 + bytes.length;
		}
		return total;
	}

	/** Writes `values` in the scratch, as fields, for the call that reads them next. */
	put(...values) {
		this.writeFields(this.ex.rocx_scratch, values);
	}

	/** The page's answer to a question the engine asked it (`js_files`, `js_file`): fields, as `put`
	 * writes them, in the result buffer; their length + 1 (0: none). */
	answer(...values) {
		return this.writeFields(this.ex.rocx_result_room, values) + 1;
	}

	/** A file kept by its `blob:` URL (`files`), as a handler and a form's body name it. */
	keepFile(file) {
		const url = typeof URL.createObjectURL === "function" ? URL.createObjectURL(file) : "";
		if (!url) return "";
		this.files.set(url, file);
		for (const [old] of this.files) {
			if (this.files.size <= FILES_KEPT) break;
			this.files.delete(old);
			URL.revokeObjectURL(old);
		}
		return url;
	}

	/** The files a drop, a paste or a file input carries, as JSON for `Html.File`s: each
	 * kept by a `blob:` URL. */
	filesOf(event) {
		const list = event.dataTransfer?.files ?? event.clipboardData?.files ?? event.target?.files ?? [];
		return JSON.stringify([...list].map((file) => ({ name: file.name ?? "", type: file.type ?? "", size: file.size ?? 0, url: this.keepFile(file) })));
	}

	imports() {
		return {
			// What the engine says: warnings and errors on the console; its info and debug lines (a
			// navigation's time, a stream opened) kept in `logs` for whoever looks.
			js_log: (level, ptr, len) => {
				const text = this.text(ptr, len);
				if (level >= 2 || this.verbose) console[["debug", "info", "warn", "error"][level] ?? "log"](text);
				else {
					this.logs.push(text);
					if (this.logs.length > 200) this.logs.shift();
				}
			},
			// What went wrong that the app didn't handle (a Roc crash, or an error nothing took): said on
			// the console already, and here as `rocx:error` ({ kind: "crash" | "error", message }) for
			// an app's error reporting (packages/posthog's script). After the call, so a listener may
			// call into the engine.
			js_fault: (kind, ptr, len) => {
				const detail = { kind: kind === 0 ? "crash" : "error", message: this.text(ptr, len) };
				queueMicrotask(() => globalThis.document?.dispatchEvent(new CustomEvent("rocx:error", { detail })));
			},
			js_apply: (ptr, len) => this.batch(new Uint8Array(this.ex.memory.buffer, ptr, len).slice()),
			js_guarded: (call, data) => {
				const sp = this.ex.__stack_pointer.value;
				try {
					this.ex.rocx_call(call, data);
					return 0;
				} catch (error) {
					let late = false;
					late = this.lateCall(error); //#split
					if (error !== ESCAPE && !late) throw error;
					this.ex.__stack_pointer.value = sp;
					return 1;
				}
			},
			js_escape: () => {
				throw ESCAPE;
			},
			js_request: (id, ptr, len) => (this.headless ? this.queued?.push(id) : this.request(id, this.fieldsAt(ptr, len))),
			js_stream: (id, ptr, len) => !this.headless && this.stream(id, this.fieldsAt(ptr, len)),
			js_stop_stream: (id) => {
				this.streams.get(id)?.abort();
				this.streams.delete(id);
			},
			js_timer: (id, ms, repeat) => {
				if (this.headless) return;
				const fire = () => {
					if (!repeat) this.timers.delete(id);
					this.ex.rocx_fired(id);
				};
				this.timers.set(id, repeat ? setInterval(fire, ms) : setTimeout(fire, ms));
			},
			js_clear_timer: (id) => {
				clearTimeout(this.timers.get(id));
				clearInterval(this.timers.get(id));
				this.timers.delete(id);
			},
			// What the engine leaves for later (a list of many rows cleared: engine.rs's `sweep_later`),
			// once the page is idle after its next paint (Safari has no requestIdleCallback: a frame,
			// then a task).
			js_idle: (id) => {
				if (this.headless) return;
				const fire = () => this.ex.rocx_fired(id);
				if (typeof requestIdleCallback === "function") requestIdleCallback(fire, { timeout: 250 });
				else if (typeof requestAnimationFrame === "function") requestAnimationFrame(() => setTimeout(fire, 0));
				else setTimeout(fire, 0);
			},
			js_now: () => performance.now(),
			js_epoch: () => Date.now(),
			js_epoch_precise: () => performance.timeOrigin + performance.now(),
			js_random: () => crypto.getRandomValues(new BigUint64Array(1))[0],
			js_call: (ptr, len) => {
				const [name, arg] = this.fieldsAt(ptr, len);
				const effect = name.startsWith("rocx:") ? this.builtins[name] : (this.effects[name] ?? globalThis.rocxEffects?.[name]);
				if (typeof effect !== "function") {
					const plugin = /^([a-z0-9-]+)\.[^.]/.exec(name)?.[1];
					console.error(`rocx: no effect is called ${name}: ${plugin ? `the ${plugin} plugin's script registers it: is the ${plugin} plugin in the app's plugins?` : `give the engine one (Engine.load(wasm, { effects: { ${name}(arg) {…} } }))`}`);
					return 1;
				}
				// Called once the page is patched.
				this.calling.push({ name, effect, arg });
				return 1;
			},
			// `Browser.ask!` (D-159): the page's function, asked at once, its answer written back as
			// JSON. Nothing by that name, a function that returned nothing (undefined), or one that
			// threw: unanswered (0), the last two said in the console.
			js_ask: (ptr, len) => {
				const [name, arg] = this.fieldsAt(ptr, len);
				const ask = name.startsWith("rocx:") ? this.builtinAsks[name] : (this.asks[name] ?? globalThis.rocxAsks?.[name]);
				if (typeof ask !== "function") {
					// Told once a name, as a missing effect is (`js_call`): an app asks again and again.
					this.unasked ??= new Set();
					if (!this.unasked.has(name)) {
						this.unasked.add(name);
						const plugin = /^([a-z0-9-]+)\.[^.]/.exec(name)?.[1];
						console.error(`rocx: nothing answers ${name}: ${plugin ? `the ${plugin} plugin's script answers it: is the ${plugin} plugin in the app's plugins?` : `give the engine one (Engine.load(wasm, { asks: { ${name}(arg) {…} } }))`}`);
					}
					return 0;
				}
				let answer;
				try {
					answer = ask(JSON.parse(arg), { under: (url) => this.based(url) });
				} catch (error) {
					console.error(`rocx: ${name} threw, so Browser.ask! is unanswered:`, error);
					return 0;
				}
				if (answer === undefined) return 0;
				const bytes = encoder.encode(JSON.stringify(answer));
				this.roomFor(this.ex.rocx_result_room, bytes.length).set(bytes);
				return bytes.length + 1;
			},
			js_open: (ptr, len) => {
				this.loadAsked = performance.now();
				location.assign(this.based(this.text(ptr, len)));
				return 1;
			},
			// A `<Lazy>` part's code (D-254): in (1) where the app's wasm is one file; where it is
			// split, once the chunks the page names for the part are in, else asked for now (0), and
			// answered as request `id` (`partIn`).
			js_part: (id, ptr, len) => {
				if (this.chunks) return this.partIn(id, this.text(ptr, len)) ? 1 : 0; //#split
				return 1;
			},
			js_history: (kind, index, ptr, len) => {
				const href = this.text(ptr, len);
				this.historyIndex = index;
				// The entry's place in the engine's history (`rocx.index`).
				if (kind === 0) history.pushState({ rocx: { index, key: entryKey() } }, "", this.based(href));
				else if (kind === 1) history.replaceState({ rocx: { index, key: history.state?.rocx?.key ?? entryKey() } }, "", this.based(href));
				else {
					// Back or forward to the engine's entry `index`: the browser is there already (its
					// popstate), unless the engine went on its own (a stopped back retried, forced): then
					// the browser follows, its popstate passed over.
					const at = history.state?.rocx?.index;
					if (typeof at === "number" && at !== index) {
						this.restoring = true;
						history.go(index - at);
					}
				}
			},
			// A navigation's document is being committed (before its batch): a View Transition, if
			// the app wants them, and its head and regions taken once its batch is applied.
			js_page_transition: () => {
				this.viewTransition = this.transitionsWanted();
				this.committing = this.answering;
			},
			// A navigation is over: told here unless its batch's `arrive` tells it. That batch came
			// already (`arrivedNow`), or is still to come (`committing`: a View Transition pictures the
			// page first); with neither, a submission's answer brought back the page it is on (D-119),
			// kept with its focus and scroll, and only the telling is left.
			js_navigated: () => {
				if (this.committing) this.arriveTells = true;
				else if (this.arrivedNow) this.arrivedNow = false;
				else this.tellNavigated();
			},
			js_scroll: (into) => {
				const floats = new Float32Array(this.ex.memory.buffer, into, 2);
				floats[0] = scrollX;
				floats[1] = scrollY;
			},
			js_focus: (node) => {
				const element = this.nodes[node];
				if (!element?.focus) return 0;
				element.focus();
				return 1;
			},
			js_reset: (node) => this.nodes[node]?.reset?.(),
			// A file input's files, each kept by its `blob:` URL (a form's body names them so):
			// name, type, size, URL for each.
			js_files: (node) => {
				const files = [...(this.nodes[node]?.files ?? [])];
				return files.length ? this.answer(...files.flatMap((file) => [file.name ?? "", file.type ?? "", file.size ?? 0, this.keepFile(file)])) : 0;
			},
			// The file a handler was given by its URL (an action's field holding it), while kept.
			js_file: (ptr, len) => {
				const url = this.text(ptr, len);
				const file = this.files.get(url);
				return file ? this.answer(file.name ?? "", file.type ?? "", file.size ?? 0, url) : 0;
			},
			js_stored: (ptr, len) => {
				let value = null;
				try {
					value = sessionStorage.getItem(this.text(ptr, len));
				} catch {}
				if (value === null) return 0;
				const bytes = encoder.encode(value);
				this.roomFor(this.ex.rocx_result_room, bytes.length).set(bytes);
				return bytes.length + 1;
			},
			js_store: (ptr, len, remove) => {
				const [key, value] = this.fieldsAt(ptr, len);
				try {
					if (remove) sessionStorage.removeItem(key);
					else sessionStorage.setItem(key, value);
				} catch {}
			},
			js_reveal: (node) => {
				const element = this.nodes[node];
				if (!element?.scrollIntoView) return 0;
				element.scrollIntoView({ block: "nearest" });
				return 1;
			},
			js_measure: (node, into) => {
				const element = this.nodes[node];
				if (!element?.getBoundingClientRect || !element.isConnected) return 0;
				const box = element.getBoundingClientRect();
				new Float32Array(this.ex.memory.buffer, into, 4).set([box.x, box.y, box.width, box.height]);
				return 1;
			},
		};
	}

	/** A path the engine names (`/api/x`, `http://host/api/x`), as the site has it: under its base
	 * (`under`), the site's own URL too. */
	based(url) {
		if (this.base !== "/" && url.startsWith(`${location.origin}/`)) return location.origin + this.under(url.slice(location.origin.length));
		return this.under(url);
	}

	/** `url` under the site's base, if it begins with `/` (and isn't `//host/…`), which plugins'
	 * scripts call (`runtime.under`, push.js). Always under it: the engine's paths are the app's (the
	 * platform's own `/rocx/live` under a base `/rocx/` is `/rocx/rocx/live`). */
	under(url) {
		return url.startsWith("/") && !url.startsWith("//") ? `${this.base}${url.slice(1)}` : url;
	}

	/** A URL the engine writes into the page (an `href`, `src` or `action`), under the site's base, as
	 * the static copy has the server's (site/build.mjs's `underBase`): under `/rocx/`, `/syntax` is
	 * `/rocx/syntax`. Anything else as it is. */
	written(name, value) {
		return this.base !== "/" && (name === "href" || name === "src" || name === "action") && typeof value === "string" ? this.under(value) : value;
	}

	/** The site's path as the app has it: its base taken off. A static copy's page is its directory's
	 * index.html (`rocx build --static`, D-073), and a host may show it by that name:
	 * `/syntax/index.html` is `/syntax/`, `/index.html` is `/`. */
	unbased(path) {
		const under = this.base === "/" ? path : path.startsWith(this.base) ? `/${path.slice(this.base.length)}` : `${path}/` === this.base ? "/" : path;
		return under.endsWith("/index.html") ? under.slice(0, -"index.html".length) : under;
	}

	// ---- Starting ----

	/** The answers and the flash the server put in the page for the browser, read and taken out. */
	seeds(page) {
		const answers = page.querySelector("script.rocx-answers");
		const flash = page.querySelector("script.rocx-flash");
		const out = [answers?.textContent ?? "[]", flash?.textContent ?? ""];
		answers?.remove();
		flash?.remove();
		return out;
	}

	/** Starts the engine at the page's path: `claim` (hydrating), its first batch's nodes the server's. */
	start(page, claim) {
		const url = new URL(location.href);
		// After the seeds, which of the app's pages the document is, where its bootstrap says (D-226).
		this.put(location.origin, this.unbased(url.pathname) + url.search, ...this.seeds(page), page.querySelector("script[data-rocx][data-page]")?.dataset.page ?? "");
		history.scrollRestoration = "manual";
		// Each entry has a key: where a reload of it was scrolled to, kept by it
		// in sessionStorage at `pagehide`, is put back once the page is the engine's.
		const key = history.state?.rocx?.key ?? entryKey();
		this.keptScroll = scrollOf(key);
		history.replaceState({ ...(history.state ?? {}), rocx: { index: 0, key } }, "");
		if (!this.scrollKeeper && typeof window !== "undefined") {
			this.scrollKeeper = () => {
				const at = history.state?.rocx?.key;
				try {
					if (at) sessionStorage.setItem(`rocx:scroll:${at}`, JSON.stringify([scrollX, scrollY]));
				} catch {}
			};
			window.addEventListener("pagehide", this.scrollKeeper);
		}
		this.claiming = claim;
		this.asked = [];
		try {
			this.ex.rocx_start(claim ? 1 : 0);
		} finally {
			this.claiming = false;
		}
		this.listen();
		this.watchSight(); //#nav
	}

	/**
	 * Hydrates the document the server rendered (start.js calls it): the engine renders the app, and
	 * its document claims the server's nodes. Where the page isn't what the app renders, it says so and
	 * makes that element's children anew from the engine's document (`claimElement`), `<head>` left as
	 * the server sent it; `<body>`'s, where it is `<html>`'s own children that aren't.
	 * `strict` (the tests') throws instead; and throws if hydrating asked the server for anything the
	 * page didn't carry.
	 */
	hydrateDocument(doc = document, { strict = false } = {}) {
		this.page = doc;
		this.strict = strict;
		this.start(doc, true);
		// A read the page didn't carry is asked as the engine starts: said before what the page lacks
		// for want of it.
		if (strict && this.asked.length) throw new Error(`rocx: hydrating, the page asked the server again for ${this.asked.join(", ")}: the server didn't note it as it rendered the page`);
		const trees = this.describe();
		const root = trees[0];
		this.bind(root.id, doc);
		try {
			this.claimChildren(root.children, doc);
		} catch (error) {
			if (!(error instanceof Mismatch)) throw error;
			if (strict) throw new Error(`rocx: the page isn't what the app renders (${error.message})`);
			this.mismatched(error, "rendering <body> again");
			this.remakeDocument(root, doc);
		}
		for (const tree of trees.slice(1)) this.build(tree, false);
		if (strict && this.asked.length) throw new Error(`rocx: hydrating, the page asked the server again for ${this.asked.join(", ")}: the server didn't note it as it rendered the page`);
		this.asked = null;
		this.afterBatch(this.firstExtras ?? {});
		this.firstExtras = null;
		// The effects held while hydrating run in the flush after it (a microtask: after `rocx:ready`,
		// before any timer), as Solid's do.
		queueMicrotask(() => this.ex.rocx_hydrated?.());
		if (this.keptScroll) {
			scrollTo(this.keptScroll[0], this.keptScroll[1]);
			this.keptScroll = null;
		}
	}

	/**
	 * Hydrates the app the server rendered in `container`, between its `<!--app-->` and
	 * `<!--/app-->` (the tests' pages): the answers it carries read, and the engine's document
	 * claiming its nodes; an element whose children aren't what the app renders has them rendered
	 * again, or what is straight between the two comments, all of it (strict: throws).
	 */
	hydrate(container, { strict = false } = {}) {
		this.page = container.ownerDocument;
		this.container = container;
		this.strict = strict;
		this.start(container, true);
		if (strict && this.asked.length) throw new Error(`rocx: hydrating, the page asked the server again for ${this.asked.join(", ")}: the server didn't note it as it rendered the page`);
		const trees = this.describe();
		const root = trees[0];
		this.bind(root.id, container);
		const start = [...container.childNodes].find((node) => node.nodeType === 8 && node.data === "app");
		const end = [...container.childNodes].find((node) => node.nodeType === 8 && node.data === "/app");
		let vs = root.children;
		const first = vs[0]?.kind === 3 && vs[0].data === "" ? vs[0] : null;
		const last = vs.length > 1 && vs.at(-1).kind === 3 && vs.at(-1).data === "" ? vs.at(-1) : null;
		vs = vs.slice(first ? 1 : 0, last ? -1 : undefined);
		try {
			if (!start || !end) throw new Mismatch("no <!--app--> in the page");
			if (first) this.bind(first.id, start);
			if (last) this.bind(last.id, end);
			const cursor = new Cursor(start.nextSibling, container, false);
			this.claimChildren(vs, container, cursor);
			if (cursor.node !== end) throw new Mismatch(`the page has more than the app renders: ${named(cursor.node)}`, cursor.node);
		} catch (error) {
			if (!(error instanceof Mismatch)) throw error;
			if (strict) throw new Error(`rocx: the page isn't what the app renders (${error.message})`);
			this.mismatched(error, "rendering it again");
			const regions = start ? regionsOf(container).map(({ start: from, end: to }) => {
				const kept = [];
				for (let node = from.nextSibling; node && node !== to; node = node.nextSibling) kept.push(node);
				return { start: from, kept };
			}) : [];
			if (start && end) while (start.nextSibling && start.nextSibling !== end) start.nextSibling.remove();
			const fragment = document.createDocumentFragment();
			for (const v of vs) fragment.appendChild(this.build(v, false));
			this.fillRegions(fragment, regions);
			if (end) container.insertBefore(fragment, end);
			else container.replaceChildren(fragment);
		}
		for (const tree of trees.slice(1)) this.build(tree, false);
		if (strict && this.asked.length) throw new Error(`rocx: hydrating, the page asked the server again for ${this.asked.join(", ")}: the server didn't note it as it rendered the page`);
		this.asked = null;
		this.afterBatch(this.firstExtras ?? {});
		this.firstExtras = null;
		// The effects held while hydrating run in the flush after it (a microtask: after `rocx:ready`,
		// before any timer), as Solid's do.
		queueMicrotask(() => this.ex.rocx_hydrated?.());
		if (this.keptScroll) {
			scrollTo(this.keptScroll[0], this.keptScroll[1]);
			this.keptScroll = null;
		}
	}

	/**
	 * The app at `path` rendered to HTML by its wasm, as the server renders it (the tests', in Node):
	 * a fresh instance, no DOM, the reads answered from `answers` (a page's answers script's `[[name,
	 * input, answer]]`; any other read fails, as the server platform answers what it has no route
	 * for), the request `request!` gives made of `path` and `headers`. A wasm built with the host's
	 * `render` feature (the tests' builds) renders in the engine's server mode, writing what the
	 * server's writer writes (`rocx_render`: engine/src/server.rs); the page's status is `status`, and
	 * a redirect is thrown. Given `regions` (the browser's copy of an app, whose `<NoHydration>`s are
	 * empty, filled with the page's markup), or a wasm without it, the engine renders as a browser
	 * does, headless, and its document is written here (`html`): effects run, and nothing is refused.
	 * An app that isn't a document is between `<!--app-->` and `<!--/app-->`. `page`: which of the
	 * app's pages the path is, by its number, for a root that has no route table and asks (D-226: a
	 * browser's paged root; `pageOf` a page the server rendered). `chunks`: the chunks of a split wasm
	 * the page loads, as its document says them (`chunksOf` it; null: the wasm is one file), or its
	 * line of the split's manifest, which names the `<Lazy>` parts it may show with theirs too
	 * (D-254): they are instantiated over this render's main, and no other, so the page is rendered
	 * from what a browser would have (or a server's render may come to), and written on the
	 * bootstrap again. `manifest`: a server's half (a root with the table) rendering as the server
	 * does where the wasm is split, the split's manifest (its lines, `rocx/pages.txt`): the bootstrap
	 * names the chunks of the page the root said, as the server's. One or the other: given both, it
	 * throws. `engineWasm`: the name of the engine's wasm the document asks for early, as the server
	 * found it (`engineOf` a page it rendered).
	 */
	renderToString({ path = "/", headers = [], answers = null, regions = null, scripts = [], version = null, page = null, chunks = null, manifest = null, engineWasm = null } = {}) {
		if (chunks !== null && manifest !== null) throw new Error("rocx: renderToString takes a page's chunks (a browser's build, as its document names them) or the split's manifest (a server's half), not both");
		const engine = new Engine({ base: "/", effects: {} });
		engine.headless = true;
		engine.queued = [];
		engine.ex = new WebAssembly.Instance(this.module, { env: engine.imports() }).exports;
		engine.main = engine.ex;
		if (this.app) engine.beside(new WebAssembly.Instance(this.app, engine.room(this.app)).exports);
		// (A wasm that is one file, built for the tests beside a split one, is given the names to write, and has nothing to load.)
		if (this.chunkSource) for (const name of Engine.namedOn(chunks ?? "")) new WebAssembly.Instance(this.chunkNow(name), { main: engine.main });
		if (engine.ex.rocx_render) {
			const tags = scripts.map((url) => `<script type="module" data-rocx src="${url.replace(/&/g, "&amp;").replace(/"/g, "&quot;")}"></script>`).join("");
			const request = [`GET ${path}`, ...headers.map(([name, value]) => `${name}: ${value}`)].join("\n") + "\n\n";
			engine.put(path, request, JSON.stringify(answers ?? []), tags, version ?? "", page === null ? "" : String(page), chunks ?? "-", manifest === null ? "-" : manifest.join("\n"), engineWasm ?? "");
			const length = engine.ex.rocx_render();
			const [outcome, html, recorded, status, refused] = engine.fieldsAt(engine.ex.rocx_result() + 4, length);
			// What markup may not name (D-079), never written: said (the server logs it).
			this.refused = refused ? refused.split("\n") : [];
			for (const what of this.refused) console.warn(`rocx: ${what} isn't written: a page can't have that name (D-079). Markup built by hand (Html.element, Html.attr) names only plain elements and attributes, never an inline handler (on…) or a <script> of data`);
			if (outcome === "failed") throw new Error(html);
			if (outcome === "redirect") {
				const error = new Error(`rocx: the page answers with a redirect (${status}): ${html}`);
				Object.assign(error, { status: Number(status), headers: html });
				throw error;
			}
			this.status = status ? Number(status) : 200;
			return { html: regions === null ? html : Engine.filled(html, [...regions]), answers: JSON.parse(recorded), status: this.status };
		}
		engine.put("http://localhost", path, JSON.stringify(answers ?? []), "", page === null ? "" : String(page));
		// As the server would: <NoHydration>'s children built (the server's half of an app has them).
		engine.ex.rocx_start(2);
		for (let round = 0; round < 50 && engine.queued.length; round++) {
			const queued = engine.queued;
			engine.queued = [];
			for (const id of queued) {
				engine.put("", "", "");
				engine.ex.rocx_answered(id, 599, 0);
			}
		}
		const root = engine.describe()[0];
		// The regions' markup the page had, written in their place; none given, what the app renders
		// in them.
		const kept = regions ? [...regions] : null;
		const document = root.children.some((v) => v.kind === 1 && v.tag === "html");
		const html = Engine.html(root.children, kept);
		if (kept?.length) throw new Error(`rocx: the page has ${kept.length} <NoHydration> more than the app renders`);
		this.status = 200;
		return { html: document ? Engine.documentOf(html, answers ?? [], "", engine.title ?? null, scripts, engine.heads ?? [], null, version, page) : `<!--app-->${html}<!--/app-->`, answers: answers ?? [], status: 200 };
	}

	/** Every chunk a page's line of the split's manifest names, each once: the page's, then those of
	 * each `<Lazy>` part it may show (`chunk-a | 3fa2b91c:chunk-b,chunk-c`, D-254). A document's
	 * `data-chunks` is such a line with no parts. */
	static namedOn(line) {
		const [own, parts = ""] = line.split("|");
		const named = [...own.split(" "), ...parts.split(" ").flatMap((part) => (part.split(":")[1] ?? "").split(","))];
		return [...new Set(named.filter(Boolean))];
	}

	/** A chunk's module, compiled now (Node, for `renderToString`): from the bytes `load` was given
	 * a way to (`chunks: { bytes }`), once. */
	chunkNow(name) {
		this.chunksNow ??= new Map();
		if (!this.chunksNow.has(name)) this.chunksNow.set(name, new WebAssembly.Module(this.chunkSource.bytes(name)));
		return this.chunksNow.get(name);
	}

	/** A page the browser's copy of an app rendered (its `<NoHydration>`s empty, as it has none of
	 * what is inside them) with the page's own markup in each, in order (`regions`, given to
	 * `renderToString({ regions })`: `regionsOf` a page the server rendered). */
	static filled(html, regions) {
		const out = html.replace(/<!--nohydration(?::read)?--><!--\/nohydration-->/g, () => {
			if (!regions.length) throw new Error("rocx: the app renders more <NoHydration>s than the page has");
			const region = regions.shift();
			return typeof region === "string" ? `<!--nohydration-->${region}<!--/nohydration-->` : `<!--nohydration${region.read ? ":read" : ""}-->${region.html}<!--/nohydration-->`;
		});
		if (regions.length) throw new Error(`rocx: the page has ${regions.length} <NoHydration> more than the app renders`);
		return out;
	}

	/** A whole document as the server answers it: a
	 * `<Title>`'s title first in `<head>`, the head tags before `</head>`, and before `</body>` the
	 * answers, the plugins' scripts and start.js (with D-148's version, and the page's number where
	 * it has one: D-226). */
	static documentOf(markup, answers, flash = "", title = null, scripts = [], heads = [], build = null, version = null, page = null) {
		const end = markup.indexOf("</head>");
		if (title !== null && end >= 0) {
			const own = markup.slice(0, end).search(/<title[\s>]/);
			const at = own >= 0 ? own : end;
			markup = `${markup.slice(0, at)}<title data-rocx>${title.replace(/&/g, "&amp;").replace(/</g, "&lt;")}</title>${markup.slice(at)}`;
		}
		const close = markup.indexOf("</head>");
		if (heads.length && close >= 0) markup = `${markup.slice(0, close)}${heads.map(([, tag]) => tag).join("")}${markup.slice(close)}`;
		const doctype = /^<!doctype/i.test(markup.trimStart()) ? "" : "<!doctype html>";
		const tags = scripts.map((url) => `<script type="module" data-rocx src="${url.replace(/&/g, "&amp;").replace(/"/g, "&quot;")}"></script>`).join("");
		const built = build ? ` data-build="${build.replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;")}"` : "";
		const numbered = page === null ? "" : ` data-page="${Number(page)}"`;
		const start = `<script type="module" data-rocx${built}${numbered} src="/rocx/start.js${version === null ? "" : `?v=${version}`}"></script>`;
		const before = `${flash ? Engine.flashScript(flash) : ""}${Engine.answersScript(answers)}${tags}${start}`;
		const at = markup.lastIndexOf("</body>");
		return at < 0 ? `${doctype}${markup}${before}` : `${doctype}${markup.slice(0, at)}${before}${markup.slice(at)}`;
	}

	/** The engine's nodes (`describe`'s) as HTML, as the server writes them: escaped (a carriage
	 * return as `&#13;`), void elements unclosed, a `<script>`'s and `<style>`'s text as it is, a
	 * `<textarea>`'s `value` as its text (D-244), the engine's own comments left out. */
	static html(vs, regions, raw = false) {
		const escape = (text) => String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;").replace(/\r/g, "&#13;");
		let out = "";
		for (let i = 0; i < vs.length; i++) {
			const v = vs[i];
			if (v.kind === 1) {
				const value = v.tag === "textarea" ? v.attrs.findLast(([name, , bare]) => name === "value" && !bare) : undefined;
				out += `<${v.tag}`;
				for (const [name, value, bare] of v.attrs) if (!(v.tag === "textarea" && name === "value")) out += bare ? ` ${name}` : ` ${name}="${escape(value)}"`;
				out += ">";
				if (VOID.has(v.tag)) continue;
				const content = value ? escape(value[1]) : Engine.html(v.children, regions, v.tag === "script" || v.tag === "style");
				// The parser drops a newline just after `<textarea>`: one more.
				out += v.tag === "textarea" && content.startsWith("\n") ? `\n${content}` : content;
				out += `</${v.tag}>`;
			} else if (v.kind === 2) out += raw ? v.data : escape(v.data);
			else if (v.kind === 3) {
				if (v.data === "") continue;
				if (v.data.startsWith("nohydration") && regions) {
					if (!regions.length) throw new Error("rocx: the app renders more <NoHydration>s than the page has");
					const region = regions.shift();
					const [mark, inside] = typeof region === "string" ? ["", region] : [region.read ? ":read" : "", region.html];
					out += `<!--nohydration${mark}-->${inside}`;
					// What the app built inside it is the page's markup's place: passed over.
					while (i + 1 < vs.length && !(vs[i + 1].kind === 3 && vs[i + 1].data === "/nohydration")) i++;
				} else out += `<!--${v.data}-->`;
			} else out += Engine.html(v.children, regions, raw);
		}
		return out;
	}

	/** Helpers for pages the tests write: the answers script, the regions and version of
	 * a page the server rendered. */
	static answersScript(answers) {
		return `<script type="application/json" class="rocx-answers">${JSON.stringify(answers).replace(/</g, "\\u003c")}</script>`;
	}

	static flashScript(flash) {
		return `<script type="application/json" class="rocx-flash">${JSON.stringify(flash).replace(/</g, "\\u003c")}</script>`;
	}

	static regionsOf(html) {
		return [...html.matchAll(/<!--nohydration(:read)?-->([\s\S]*?)<!--\/nohydration-->/g)].map((match) => (match[1] ? { read: true, html: match[2] } : match[2]));
	}

	static versionOf(html) {
		return /<script type="module" data-rocx(?: data-build="[^"]*")?(?: data-page="\d+")?(?: data-chunks="[^"]*")?(?: data-parts="[^"]*")? src="[^"]*rocx\/start\.js\?v=([0-9a-f]{16})"><\/script>/.exec(html)?.[1] ?? null;
	}

	/** The chunks of the app's wasm a document the server rendered says its page loads (its
	 * bootstrap's `data-chunks`, D-226), as written ("" for main alone, as for a path no page has,
	 * D-253); null where it says none: the wasm is one file. */
	static chunksOf(html) {
		return /<script type="module" data-rocx[^>]*\sdata-chunks="([^"]*)"/.exec(html)?.[1] ?? null;
	}

	/** Which of the app's pages a document the server rendered is, by its number (its bootstrap's
	 * `data-page`, D-226); null where it names none. */
	static pageOf(html) {
		const named = /<script type="module" data-rocx(?: data-build="[^"]*")? data-page="(\d+)"/.exec(html)?.[1];
		return named === undefined ? null : Number(named);
	}

	/** The engine's wasm a document the server rendered asks for early (its `<link>`s in the head, D-279), by
	 * its file's name (`engine-….wasm`, or `engine.wasm`); null where it asks for none. */
	static engineOf(html) {
		return /<link data-rocx="preload" rel="preload" href="[^"]*rocx\/(engine[^"?]*\.wasm)/.exec(html)?.[1] ?? null;
	}

	/** Renders the app afresh into `container` (the tests' pages: no server render). */
	mount(container) {
		this.page = container.ownerDocument;
		this.container = container;
		this.start(container.ownerDocument, false);
		this.asked = null;
		// The app's range, between `<!--app-->` and `<!--/app-->` as a mount marks it and a page
		// `hydrate` takes has it (the engine's root range has no label of its own).
		const [first, last] = [container.firstChild, container.lastChild];
		if (first?.nodeType === 8 && last?.nodeType === 8 && first !== last && first.data === "" && last.data === "") {
			first.data = "app";
			last.data = "/app";
		}
	}

	/** Says that the page isn't what the app renders (D-112): on the console, and as `rocx:mismatch`. */
	mismatched(error, then) {
		console.warn(`rocx: the page isn't what the app renders (${error.message}); ${then}`, ...(error.found ? [error.found] : []));
		globalThis.document?.dispatchEvent(new CustomEvent("rocx:mismatch", { bubbles: true, detail: { message: error.message, node: error.found } }));
	}

	// ---- The engine's document, described ----

	/** The engine's document (`rocx_describe`): its trees, each node `{ kind, id, tag, attrs, children,
	 * data }` (kind 1 element, 2 text, 3 comment, 4 fragment; a comment's label is its data). */
	describe() {
		const length = this.ex.rocx_describe();
		const ptr = this.ex.rocx_result();
		const bytes = new Uint8Array(this.ex.memory.buffer, ptr + 4, length).slice();
		const view = new DataView(bytes.buffer);
		const itemsEnd = 4 + view.getUint32(0, true);
		const texts = decoder.decode(bytes.subarray(itemsEnd));
		let at = 4;
		let read = 0;
		const u32 = () => {
			const value = view.getUint32(at, true);
			at += 4;
			return value;
		};
		const str = () => {
			const units = u32();
			return texts.slice(read, (read += units));
		};
		const node = () => {
			const kind = bytes[at++];
			const id = u32();
			if (kind === 1) {
				const tag = str();
				const attrs = [];
				for (let n = u32(); n > 0; n--) {
					const name = str();
					const bare = bytes[at++] === 1;
					attrs.push([name, bare ? "" : str(), bare]);
					if (bare) str();
				}
				const children = [];
				for (let n = u32(); n > 0; n--) children.push(node());
				return { kind, id, tag, attrs, children };
			}
			if (kind === 4) {
				const children = [];
				for (let n = u32(); n > 0; n--) children.push(node());
				return { kind, id, children };
			}
			return { kind, id, data: str() };
		};
		const trees = [];
		for (let n = u32(); n > 0; n--) trees.push(node());
		return trees;
	}

	/** The shadow of an RCDATA element (`<title>`, `<textarea>`): where the engine's nodes in it go, so
	 * the element holds their text alone, as the server writes it. Its children so far go there. */
	rcdataOf(element) {
		let shadow = this.shadows.get(element);
		if (!shadow) {
			shadow = document.createDocumentFragment();
			while (element.firstChild) shadow.appendChild(element.firstChild);
			this.shadows.set(element, shadow);
		}
		return shadow;
	}

	/** Each RCDATA element given its text (`rcdataText`), where it differs; one the engine let go of forgotten. */
	syncText() {
		for (const [element, shadow] of this.shadows) {
			const id = this.ids.get(element);
			if (id !== undefined && this.nodes[id] !== element && !element.isConnected) {
				this.shadows.delete(element);
				continue;
			}
			const text = this.rcdataText(element, shadow);
			if (element.textContent !== text) element.textContent = text;
		}
	}

	/** What an RCDATA element's text is, its engine's nodes in `shadow`: theirs; a `<textarea>` given
	 * a `value` (`textareaValues`; its property, which `attribute` sets), that value, as the server
	 * writes it (server.rs's `textarea_text`), so what it shows before anyone types, and after a
	 * form's reset, is the app's. */
	rcdataText(element, shadow) {
		return (element.localName === "textarea" ? this.textareaValues.get(element) : undefined) ?? shadow.textContent;
	}

	bind(id, node) {
		this.nodes[id] = node;
		if (node.nodeType === 1 || node.nodeType === 9 || (node.nodeType === 8 && node.data === "row")) this.ids.set(node, id);
	}

	/** A node of the engine's document made on the page (`build`): `svg`, inside an `<svg>`. */
	build(v, svg) {
		let node;
		if (v.kind === 1) {
			node = this.element(v.tag, svg);
			for (const [name, value] of v.attrs) this.setAttribute(node, name, value);
			const inner = svg || v.tag === "svg";
			const into = RCDATA.has(v.tag) && !svg ? this.rcdataOf(node) : node;
			for (const child of v.children) into.appendChild(this.build(child, inner && v.tag !== "foreignObject"));
			if (into !== node) node.textContent = this.rcdataText(node, into);
		} else if (v.kind === 2) node = document.createTextNode(v.data);
		else if (v.kind === 3) node = document.createComment(v.data);
		else {
			node = document.createDocumentFragment();
			for (const child of v.children) node.appendChild(this.build(child, svg));
		}
		this.bind(v.id, node);
		return node;
	}

	element(tag, svg) {
		if (tag === "script") return inertScript();
		return svg || tag === "svg" ? document.createElementNS(SVG, tag) : document.createElement(tag);
	}

	setAttribute(element, name, value) {
		value = this.written(name, value);
		if (name === "value" && element.localName === "textarea" && element.namespaceURI === HTML) {
			this.textareaValues.set(element, value);
			return;
		}
		try {
			if (element.namespaceURI === SVG) element.setAttributeNS(null, name, value);
			else element.setAttribute(name, value);
		} catch (error) {
			console.warn(`rocx: <${element.localName} ${name}> can't be set: ${error.message}`);
		}
	}

	// ---- Hydrating: claiming the server's nodes ----

	/** Claims, for `vs` (the engine's nodes), the server's children of `parent`. */
	claimChildren(vs, parent, cursor = new Cursor(parent.firstChild, parent, !this.strict)) {
		const svg = parent.namespaceURI === SVG && parent.localName !== "foreignObject";
		for (let i = 0; i < vs.length; i++) {
			const v = vs[i];
			if (v.kind === 1) this.claimElement(v, cursor);
			else if (v.kind === 2) this.claimText(v, cursor, vs[i - 1]);
			else if (v.kind === 3) {
				const label = v.data;
				if (label === "") {
					// The engine's own marker: the server never writes it. One there already is an earlier
					// claim's (`<head>` claimed again as `<body>` is rendered anew).
					if (cursor.node?.nodeType === 8 && cursor.node.data === "") this.bind(v.id, cursor.take(() => true, "<!---->"));
					else this.insertMade(v, cursor, svg);
				} else if (label.startsWith("nohydration")) {
					const start = cursor.take((node) => node.nodeType === 8 && isRegionStart(node.data), "<!--nohydration-->");
					this.bind(v.id, start);
					cursor.node = cursor.closing("nohydration");
				} else if (label.startsWith("errored") && cursor.node?.nodeType === 8 && cursor.node.data.startsWith("errored") && cursor.node.data !== label) {
					// Failed on the server and not here, or the other way: the engine's part, made.
					const start = cursor.take(() => true, "<!--errored-->");
					start.data = label;
					this.bind(v.id, start);
					const end = cursor.closing("errored");
					while (start.nextSibling && start.nextSibling !== end) start.nextSibling.remove();
					let depth = 0;
					let j = i + 1;
					for (; j < vs.length; j++) {
						const w = vs[j];
						if (w.kind !== 3 || w.data === "") continue;
						if (!w.data.startsWith("/")) depth++;
						else if (depth === 0) break;
						else depth--;
					}
					for (let k = i + 1; k < j; k++) end.parentNode.insertBefore(this.build(vs[k], svg), end);
					cursor.node = end;
					i = j - 1;
				} else this.bind(v.id, cursor.comment(label));
			} else {
				this.bind(v.id, document.createDocumentFragment());
				this.claimChildren(v.children, parent, cursor);
			}
		}
		return cursor;
	}

	/** The engine's node `v`, made and put where the cursor is (it stays there). */
	insertMade(v, cursor, svg) {
		const made = this.build(v, svg);
		// The document holds no text: whitespace around <html> stays the engine's alone, and so do its
		// own empty comments there (its root range's: the server writes none, and nothing is put
		// beside <html> later).
		if (cursor.parent.nodeType === 9 && (made.nodeType !== 8 || v.data === "")) return;
		cursor.parent.insertBefore(made, cursor.node ?? null);
	}

	claimText(v, cursor, before) {
		const svg = cursor.parent.namespaceURI === SVG;
		// Empty text the server can't write: made, or, where it is there already, an earlier claim's
		// (`<head>` claimed again as `<body>` is rendered anew: an empty `<script src>`'s text).
		if (v.data === "") {
			if (cursor.node?.nodeType === 3 && cursor.node.data === "") return this.bind(v.id, cursor.take(() => true, "text"));
			return this.insertMade(v, cursor, svg);
		}
		cursor.joinText();
		// A live text hole's (`<!--x-->text<!--/x-->`): its text, patched if it says otherwise now.
		if (before?.kind === 3 && before.data === "x") {
			if (cursor.node?.nodeType !== 3) return this.insertMade(v, cursor, svg);
			const text = cursor.take(() => true, "text");
			this.bind(v.id, text);
			if (text.data !== v.data) {
				text.data = v.data;
				this.stats.patches++;
			}
			return;
		}
		// At the top, the parser drops whitespace (and moves what follows `</body>`).
		if (cursor.top && blank(v.data) && !(cursor.node?.nodeType === 3 && cursor.node.data.startsWith(v.data))) return this.insertMade(v, cursor, svg);
		// A <script>'s or <style>'s text is taken as it is.
		const raw = cursor.parent.localName === "script" || cursor.parent.localName === "style";
		const text = cursor.take((found) => found.nodeType === 3 && (raw || found.data.startsWith(v.data)), JSON.stringify(v.data.slice(0, 40)));
		// The parser joins neighbouring text: what belongs to the next node, split off.
		if (!raw && text.data.length > v.data.length) cursor.node = text.splitText(v.data.length);
		this.bind(v.id, text);
	}

	/**
	 * Claims the server's element for `v`, and its children. Where these aren't what the app renders,
	 * they are made anew, and the rest of the page stays the server's (D-263); strictly, it throws.
	 */
	claimElement(v, cursor) {
		const tag = v.tag;
		// The parser makes the `<head>` a document leaves out: an empty one is passed over.
		if (tag === "body" && cursor.top && cursor.node?.localName === "head" && !cursor.node.firstChild) cursor.node = cursor.node.nextSibling;
		const lower = tag.toLowerCase();
		const element = cursor.take((found) => found.nodeType === 1 && (found.localName === tag || found.localName === lower), `<${tag}>`);
		this.bind(v.id, element);
		for (const [name, value] of v.attrs) {
			// A <textarea>'s value is no attribute (`textareaValues`): the server wrote it as its text,
			// compared below.
			if (tag === "textarea" && name === "value") this.setAttribute(element, name, value);
			else if (element.getAttribute(name) !== this.written(name, value)) {
				this.setAttribute(element, name, value);
				this.stats.patches++;
			}
		}
		if (tag === "title" || tag === "textarea") {
			// RCDATA: the server's text kept, the engine's nodes (its own comments among them, which the
			// server never writes) in its shadow, compared by their text (a <textarea>'s value's, where
			// it has one). Its field shows the server's text, or what was typed before it hydrated.
			const server = element.textContent;
			const shadow = document.createDocumentFragment();
			for (const child of v.children) shadow.appendChild(this.build(child, false));
			this.shadows.set(element, shadow);
			const text = this.rcdataText(element, shadow);
			if (text !== server) throw new Mismatch(`<${tag}> says ${JSON.stringify(server)}, not ${JSON.stringify(text)}`);
			return;
		}
		if (tag === "head" && !this.strict) return this.keepHead(v, element);
		try {
			const inside = this.claimChildren(v.children, element);
			const left = inside.node ? inside.left(tag === "body" && cursor.top) : null;
			if (left) throw new Mismatch(`<${tag}> has more than the server's markup says: ${named(left)}${placed(element)}`, left);
		} catch (error) {
			// `<html>`'s are the document's to make again (`remakeDocument`); what is in `<head>` stays.
			if (!(error instanceof Mismatch) || this.strict || tag === "html" || element.closest("head")) throw error;
			this.mismatched(error, `rendering ${named(element)} again`);
			this.renderInside(v, element);
		}
	}

	/**
	 * `<head>` stays as the server sent it: rendered again, its scripts would run again and its styles
	 * flash. Its nodes are bound to it if it is what the app renders; if not, to a copy nobody sees.
	 */
	keepHead(v, head) {
		try {
			const inside = this.claimChildren(v.children, head);
			const left = inside.node ? inside.left(false) : null;
			if (left) throw new Mismatch(`<head> has more than the server's markup says: ${named(left)}`, left);
		} catch (error) {
			if (!(error instanceof Mismatch)) throw error;
			this.mismatched(error, "<head> stays as the server sent it");
			const copy = document.createDocumentFragment();
			for (const child of v.children) copy.appendChild(this.build(child, false));
		}
	}

	/**
	 * What is straight in the document or in `<html>` isn't what the app renders: `<html>` and `<body>`
	 * claimed, `<head>` kept, `<body>`'s children made anew from the engine's document.
	 */
	remakeDocument(root, doc) {
		const html = root.children.find((v) => v.kind === 1 && v.tag === "html");
		for (const v of root.children) if (v !== html) this.build(v, false);
		if (!html) throw new Error("rocx: the app's markup has no <html>");
		this.bind(html.id, doc.documentElement);
		for (const v of html.children) {
			if (v.kind === 1 && v.tag === "head") {
				this.bind(v.id, doc.head);
				this.keepHead(v, doc.head);
			} else if (v.kind === 1 && v.tag === "body") {
				this.bind(v.id, doc.body);
				for (const [name, value] of v.attrs) if (doc.body.getAttribute(name) !== value) this.setAttribute(doc.body, name, value);
				this.renderInside(v, doc.body);
			} else this.build(v, false);
		}
	}

	/**
	 * The children of `element` (the engine's `v`) made anew from the engine's document. What isn't
	 * the app's stays: the host's elements, the server's `<NoHydration>` regions (each put in the
	 * engine's in order), and, in `<body>`, an extension's (one hydrating passed over, and any after
	 * the host's last element).
	 */
	renderInside(v, element) {
		const svg = element.namespaceURI === SVG && element.localName !== "foreignObject";
		const regions = regionsOf(element).map(({ start, end }) => {
			const kept = [];
			for (let node = start.nextSibling; node && node !== end; node = node.nextSibling) kept.push(node);
			return { start, kept };
		});
		const fragment = document.createDocumentFragment();
		for (const child of v.children) fragment.appendChild(this.build(child, svg));
		this.fillRegions(fragment, regions);
		const children = [...element.childNodes];
		const last = element.localName === "body" ? children.findLastIndex(hosts) : -1;
		element.replaceChildren(fragment, ...children.filter((child, at) => hosts(child) || foreignNodes.has(child) || (last >= 0 && at > last && child.nodeType === 1)));
	}

	/** Each empty `<NoHydration>` region under `root`, given the next of `regions`' contents. */
	fillRegions(root, regions) {
		for (const { start, end } of regionsOf(root)) {
			if (start.nextSibling !== end) continue;
			const region = regions.shift();
			if (!region) {
				console.warn("rocx: a <NoHydration> the server didn't render here is empty: what is inside is the server's, and the browser has no copy of it");
				continue;
			}
			if (region.start && region.start.data !== start.data) start.data = region.start.data;
			for (const node of region.kept) end.parentNode.insertBefore(node, end);
		}
	}

	// ---- A batch: the document's ops, then the rest ----

	/** A flush's batch (web/host's `send`): the ops, their strings, then what else to do (JSON). */
	batch(bytes) {
		if (this.headless) {
			// Rendering in Node: no page to apply ops to; the title and head tags kept for the document.
			const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
			const extrasText = decoder.decode(bytes.subarray(8 + view.getUint32(0, true) + view.getUint32(4, true)));
			const extras = extrasText ? JSON.parse(extrasText) : {};
			if (extras.title !== undefined) this.title = extras.title;
			if (extras.heads) this.heads = extras.heads;
			return;
		}
		const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
		const opsEnd = 8 + view.getUint32(0, true);
		const textsEnd = opsEnd + view.getUint32(4, true);
		const extrasText = decoder.decode(bytes.subarray(textsEnd));
		const extras = extrasText ? JSON.parse(extrasText) : {};
		// The navigation's document this batch commits, if it does.
		if (this.committing) {
			extras.arriving = this.committing;
			this.committing = null;
		}
		if (this.claiming) {
			// Hydrating: only the templates (the rest is the server's, claimed: `hydrateDocument`).
			this.apply(bytes, view, opsEnd, textsEnd, true);
			this.firstExtras = extras;
			if (extras.events) this.listenFor(extras.events);
			return;
		}
		// A View Transition's change of page: applied once the page left is pictured, with the batches
		// that come before.
		if (this.viewTransition || this.transitioning) {
			this.batches.push([bytes, extras]);
			if (!this.transitioning) {
				this.viewTransition = false;
				this.transitioning = true;
				const transition = document.startViewTransition(() => this.drain());
				// A navigation that comes before this one's animation is ready skips it, rejecting
				// `ready` (and `finished`) with an AbortError: the page is the next one's, and nothing
				// is wrong.
				transition.ready.catch(() => {});
				transition.updateCallbackDone.catch(() => {});
				transition.finished.catch(() => {}).finally(() => {
					this.transitioning = false;
					this.drain();
				});
			}
			return;
		}
		this.applyBatch(bytes, extras);
	}

	drain() {
		const batches = this.batches;
		this.batches = [];
		this.transitioning = false;
		for (const [bytes, extras] of batches) this.applyBatch(bytes, extras);
	}

	applyBatch(bytes, extras) {
		const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
		const opsEnd = 8 + view.getUint32(0, true);
		const textsEnd = opsEnd + view.getUint32(4, true);
		// What glides: measured before the batch, and after (D-031's FLIP).
		const before = this.glidesBefore(extras); //#motion
		this.apply(bytes, view, opsEnd, textsEnd, false);
		if (before) this.glideAfter(before, extras); //#motion
		this.afterBatch(extras);
	}

	/** Where each element that glides is before a batch (`extras.glide`), and each that glides by a
	 * key, by its key: one that leaves a list for another is found by the key the one that comes
	 * there has. Where each is seen (a glide playing included: it glides on from there), and what it
	 * is in: one lifted is in nothing that clips it. Nothing when nothing glides. */
	glidesBefore(extras) {
		if (!extras.glide || reducedMotion()) return null;
		const before = { elements: new Map(), keys: new Map(), parents: new Map(), keyParents: new Map() };
		const inside = (element) => (this.liftedOnes.has(element) ? null : element.parentElement);
		for (const [id] of extras.glide) {
			const element = this.nodes[id];
			if (!element?.isConnected) continue;
			before.elements.set(element, element.getBoundingClientRect());
			before.parents.set(element, inside(element));
		}
		for (const [id, key] of this.keyed) {
			const element = this.nodes[id];
			if (!element?.isConnected) continue;
			const box = before.elements.get(element) ?? element.getBoundingClientRect();
			before.elements.set(element, box);
			before.keys.set(key, box);
			before.keyParents.set(key, inside(element));
		}
		return before;
	}

	/** After the batch: every box read at once (one layout), then each glides; one carried by
	 * another that moves glides with it. */
	glideAfter(before, extras) {
		const moves = [];
		for (const [id, spec, key] of extras.glide) {
			const element = this.nodes[id];
			if (!element?.isConnected) continue;
			const own = before.elements.get(element);
			const from = own ?? (key !== null ? before.keys.get(key) : undefined);
			if (from) moves.push({ element, spec, from, key, was: own ? before.parents.get(element) : before.keyParents.get(key) });
		}
		// Glides playing stop (one lifted put back), then every box is read at once: one layout.
		for (const { element } of moves) {
			this.glides.get(element)?.cancel();
			this.liftedOnes.get(element)?.();
		}
		const boxes = moves.map(({ element }) => element.getBoundingClientRect());
		const moving = new Set(moves.filter(({ from }, i) => Math.abs(from.left - boxes[i].left) >= 0.5 || Math.abs(from.top - boxes[i].top) >= 0.5 || Math.abs(from.width - boxes[i].width) >= 0.5 || Math.abs(from.height - boxes[i].height) >= 0.5).map(({ element }) => element));
		const clips = new Map();
		moves.forEach((move, i) => {
			if (!moving.has(move.element)) return;
			for (let parent = move.element.parentElement; parent; parent = parent.parentElement) if (moving.has(parent)) return;
			this.glide(move, boxes[i], clips);
		});
	}

	/** What a batch says besides its ops: events to listen for, the title, the head, scroll, transitions,
	 * frames; then the effects its handlers called, and a navigation's document's work. */
	afterBatch(extras) {
		if (extras.events) this.listenFor(extras.events);
		if (extras.keyed) this.keyed = new Map(extras.keyed); //#motion
		if (extras.title !== undefined && extras.title !== this.title) this.showTitle((this.title = extras.title));
		if (extras.heads) this.showHead(extras.heads);
		if (extras.guard !== undefined) this.guardUnload(extras.guard); //#nav
		// Levels made anew for having read the location once (D-040 §4.3): told.
		for (const level of extras.remade ?? []) this.notify("remade", { level });
		if (extras.arriving) this.arrive(extras.arriving); //#nav
		if (extras.views) for (const [id, watch] of extras.views) this.watch(id, watch);
		if (extras.points) for (const [id, name] of extras.points) this.pointAt(id, name); //#point
		if (extras.scroll) this.scrolled(extras.scroll); //#nav
		if (extras.enter && !reducedMotion()) for (const [id, spec] of extras.enter) this.play(this.nodes[id], spec, "in"); //#motion
		if (extras.leave) for (const [token, outs] of extras.leave) this.leave(token, outs); //#motion
		this.wantFrames(extras.frames); //#frames
		const calls = this.calling;
		this.calling = [];
		for (const { name, effect, arg } of calls) {
			this.notify("effect", { name, arg });
			try {
				effect(JSON.parse(arg), { under: (url) => this.based(url) });
			} catch (error) {
				console.error(`rocx: the effect ${name} failed:`, error);
			}
		}
	}

	/** A navigation's document committed in place (its batch applied): as after a load, the focus at
	 * <body>'s start (or the autofocus, or the hash's target), and the new page said to a screen
	 * reader; then told. */
	arrive(arriving) {
		this.arrived(arriving);
		this.focused(new URL(location.href));
		this.announce(new URL(location.href));
		// Before `js_navigated` (its batch came at once), which then has nothing to tell; or after it.
		if (this.arriveTells) this.arriveTells = false;
		else this.arrivedNow = true;
		this.tellNavigated();
	}

	/** A navigation over, said: `rocx:navigated`, and what waited for it. */
	tellNavigated() {
		const ms = performance.now() - (this.navigating ?? performance.now());
		this.navigating = null;
		this.notify("navigated", { url: location.href, ms });
		this.page.dispatchEvent(new CustomEvent("rocx:navigated", { detail: { url: location.href, ms } }));
		const done = this.navigated;
		this.navigated = null;
		done?.();
	}

	/** Where a navigation leaves the page scrolled: a new entry at the top, or at its hash's element;
	 * back or forward, where the entry was. */
	scrolled([x, y]) {
		this.hashWait?.();
		let id = null;
		if (x === 0 && y === 0 && location.hash.length > 1)
			try {
				id = decodeURIComponent(location.hash.slice(1));
			} catch {}
		const target = id === null ? null : this.page.getElementById(id);
		if (target) target.scrollIntoView();
		else {
			scrollTo(x, y);
			if (id !== null) this.waitForHash(id);
		}
	}

	/** A hash whose element isn't on the page yet (a read brings it later): scrolled to as it comes,
	 * as a browser keeps looking for it while a page loads (D-238). Not once the visitor scrolls or
	 * acts, the address's hash changes, another navigation scrolls, or after ten seconds. */
	waitForHash(id) {
		const hash = location.hash;
		const stops = ["wheel", "touchstart", "keydown", "pointerdown"];
		const observer = new MutationObserver(() => {
			if (location.hash !== hash) return done();
			const target = this.page.getElementById(id);
			if (!target) return;
			done();
			target.scrollIntoView();
		});
		const timer = setTimeout(() => done(), 10000);
		const done = () => {
			observer.disconnect();
			clearTimeout(timer);
			for (const type of stops) removeEventListener(type, done, true);
			if (this.hashWait === done) this.hashWait = null;
		};
		observer.observe(this.page, { childList: true, subtree: true });
		for (const type of stops) addEventListener(type, done, { capture: true, passive: true });
		this.hashWait = done;
	}

	/** `on_frame!`'s handlers (D-183): a frame asked for while the batch says some are left. */
	wantFrames(wanted) {
		if (wanted && !this.frameWanted) {
			this.frameWanted = true;
			requestAnimationFrame((now) => this.frame(now));
		} else if (!wanted) this.frameWanted = false;
	}

	frame(now) {
		if (!this.frameWanted) return;
		this.frameWanted = false;
		const started = performance.now();
		const patches = this.stats.patches;
		const count = this.ex.rocx_frame(now);
		if (!this.observer || !count) return;
		const ids = new Uint32Array(this.ex.memory.buffer.slice(this.ex.rocx_result() + 4, this.ex.rocx_result() + 4 + count * 4));
		const ms = performance.now() - started;
		for (const id of ids) this.notify("frame", { node: this.nodes[id], ms, patches: this.stats.patches - patches });
	}

	/** Tells the observer (the site's inspectors, the tests). */
	notify(kind, detail) {
		if (this.observer) this.observer[kind]?.(detail);
	}

	/** `Router.navigate!` from the page (the tests'): a promise of the navigation's page being in. */
	navigate(to, { replace = false, scroll = true } = {}) {
		// A path beginning with `/` is the app's (put under the site's base); a
		// URL is the browser's, its base taken off.
		const app = to.startsWith("/") && !to.startsWith("//");
		const url = new URL(app ? this.based(to) : to, location.href);
		const path = app ? to : this.unbased(url.pathname) + url.search + url.hash;
		// Its document is asked for by its address under the site's base (`request`).
		const kept = new URL(this.based(path), location.href).href.split("#")[0];
		this.put(path);
		return new Promise((resolve) => {
			this.navigated = resolve;
			this.documentAsked = null;
			this.ex.rocx_navigate(replace ? 1 : 0, scroll ? 1 : 0);
			// One made in place, or not one of the app's pages: no document comes.
			setTimeout(() => this.documentAsked === kept || (this.navigated === resolve && ((this.navigated = null), resolve())), 0);
		});
	}

	/** `on:<event>.point`: the element's handler (`pt:<event>`, on it alone)
	 * given where the pointer is over it, `x,y` in thousandths of its box; a move at most once a frame. */
	pointAt(id, name) {
		const element = this.nodes[id];
		if (!element || element.nodeType !== 1) return;
		if (name === "turn") return this.turnAt(id, element);
		let last = null;
		let asked = 0;
		const say = () => {
			asked = 0;
			if (!last || !element.isConnected || this.ids.get(element) !== id) return;
			const rect = element.getBoundingClientRect();
			const share = (at, start, size) => (size > 0 ? Math.round(Math.min(Math.max((at - start) / size, 0), 1) * 1000) : 0);
			const point = `${share(last.x, rect.left, rect.width)},${share(last.y, rect.top, rect.height)}`;
			last = null;
			this.send(id, `pt:${name}`, point, false);
		};
		element.addEventListener(
			name,
			(event) => {
				const touch = event.touches?.[0] ?? event.changedTouches?.[0];
				last = { x: touch?.clientX ?? event.clientX ?? 0, y: touch?.clientY ?? event.clientY ?? 0 };
				if (!/move|rawupdate/.test(name)) say();
				else asked ||= requestAnimationFrame(say);
			},
			{ passive: true },
		);
		// Off the element, a move still waiting for its frame is old news: told after the leave, it
		// would put the pointer back over it.
		element.addEventListener("pointerleave", () => (last = null), { passive: true });
	}

	/** `on:wheel.turn` (D-227): the element's handler (`pt:turn`, on it alone) given how far the
	 * wheel turned over it since the last frame and where the pointer is, `x,y,dx,dy`: the place in
	 * thousandths of its box, the turn in whole CSS pixels (a line is 16, a page the element's
	 * height). The handler has the wheel, so the page doesn't scroll under it. */
	turnAt(id, element) {
		let at = null;
		let dx = 0;
		let dy = 0;
		let asked = 0;
		const say = () => {
			asked = 0;
			if (!at || !element.isConnected || this.ids.get(element) !== id) return;
			const rect = element.getBoundingClientRect();
			const share = (place, start, size) => (size > 0 ? Math.round(Math.min(Math.max((place - start) / size, 0), 1) * 1000) : 0);
			const turned = [Math.trunc(dx), Math.trunc(dy)];
			// What is left of a pixel waits for the next turn: a slow swipe still adds up.
			dx -= turned[0];
			dy -= turned[1];
			if (turned[0] || turned[1]) this.send(id, "pt:turn", `${share(at.x, rect.left, rect.width)},${share(at.y, rect.top, rect.height)},${turned[0]},${turned[1]}`, false);
		};
		element.addEventListener(
			"wheel",
			(event) => {
				event.preventDefault();
				const unit = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? element.clientHeight || 800 : 1;
				dx += event.deltaX * unit;
				dy += event.deltaY * unit;
				at = { x: event.clientX, y: event.clientY };
				asked ||= requestAnimationFrame(say);
			},
			{ passive: false },
		);
	}

	/** An element whose handler the page tells something of where it is (D-048, D-198). */
	watch(id, watch) {
		if (watch === "viewport") this.watchView(id);
		else if (watch === "inview") this.watchInView(id);
		else if (watch === "passing") this.watchPassing(id);
	}

	/**
	 * `on:viewport` (D-048): the element's handler given what of its content
	 * shows, `top,left,width,height` in whole pixels, once it is on the page, then each time it
	 * scrolls or changes size, at most once a frame, and only when one of the four changed.
	 */
	watchView(id) {
		const element = this.nodes[id];
		if (!element || element.nodeType !== 1) return;
		let last = null;
		let asked = false;
		const say = () => {
			asked = false;
			if (!element.isConnected || this.ids.get(element) !== id) return;
			const now = [element.scrollTop, element.scrollLeft, element.clientWidth, element.clientHeight].map(Math.round).join(",");
			if (now === last) return;
			last = now;
			this.send(id, "viewport", now, false);
		};
		const ask = () => {
			if (asked) return;
			asked = true;
			requestAnimationFrame(say);
		};
		element.addEventListener("scroll", ask, { passive: true });
		if (typeof ResizeObserver === "function") new ResizeObserver(ask).observe(element);
		ask();
	}


	/**
	 * `on:inview` (D-198): the element's handler told whether any of it is on the screen, `true` or
	 * `false`, once it is on the page, then each time that changes. One IntersectionObserver watches
	 * every such element; one that left the page is let go. Without IntersectionObserver, it shows.
	 */
	watchInView(id) {
		const element = this.nodes[id];
		if (!element || element.nodeType !== 1) return;
		const View = this.page.defaultView?.IntersectionObserver ?? globalThis.IntersectionObserver;
		if (typeof View !== "function") return this.send(id, "inview", "true", false);
		this.inViewShown ??= new WeakMap();
		this.inView ??= new View((entries) => {
			for (const entry of entries) {
				const element = entry.target;
				const at = this.ids.get(element);
				if (!element.isConnected || at === undefined) {
					this.inView.unobserve(element);
					continue;
				}
				const now = entry.isIntersecting ? "true" : "false";
				if (this.inViewShown.get(element) === now) continue;
				this.inViewShown.set(element, now);
				this.send(at, "inview", now, false);
			}
		});
		this.inView.observe(element);
	}

	/**
	 * `on:passing` (D-198): the element's handler told how far it has gone through the screen,
	 * `through,within` in ten-thousandths (Html.Passing), once it is on the page, then as anything
	 * scrolls (the page or a box the element is in) or the element or the window changes size: one
	 * pass a frame over every such element, each told only when a share changed.
	 */
	watchPassing(id) {
		const element = this.nodes[id];
		if (!element || element.nodeType !== 1) return;
		const win = this.page.defaultView ?? globalThis;
		if (!this.passing) {
			this.passing = new Map();
			let asked = 0;
			const say = () => {
				asked = 0;
				const screen = win.innerHeight;
				for (const [element, seen] of this.passing) {
					if (!element.isConnected || this.ids.get(element) !== seen.id) {
						this.passing.delete(element);
						this.passingSizes?.unobserve(element);
						continue;
					}
					const box = element.getBoundingClientRect();
					const now = passingOf(box.top, box.height, screen);
					if (now === seen.last) continue;
					seen.last = now;
					this.send(seen.id, "passing", now, false);
				}
			};
			this.askPassing = () => {
				asked ||= win.requestAnimationFrame(say);
			};
			win.addEventListener("scroll", this.askPassing, { capture: true, passive: true });
			win.addEventListener("resize", this.askPassing, { passive: true });
			this.listeners.push(() => {
				win.removeEventListener("scroll", this.askPassing, { capture: true });
				win.removeEventListener("resize", this.askPassing);
			});
			if (typeof win.ResizeObserver === "function") this.passingSizes = new win.ResizeObserver(this.askPassing);
		}
		this.passing.set(element, { id, last: null });
		this.passingSizes?.observe(element);
		this.askPassing();
	}

	/** The ops (dom.rs's `ops`): `templatesOnly`, hydrating's first batch, makes the templates alone. */
	apply(bytes, view, opsEnd, textsEnd, templatesOnly) {
		const texts = decoder.decode(bytes.subarray(opsEnd, textsEnd));
		const nodes = this.nodes;
		// What the observer is told of this batch once it is applied: patches, rows made, moved, dropped.
		const told = this.observer && !templatesOnly ? { patches: [], rows: new Map() } : null;
		let at = 8;
		let read = 0;
		const u32 = () => {
			const value = view.getUint32(at, true);
			at += 4;
			return value;
		};
		const str = () => {
			const units = u32();
			return texts.slice(read, (read += units));
		};
		while (at < opsEnd) {
			const op = bytes[at++];
			if (templatesOnly && op !== 12) {
				this.skip(op, u32, str);
				continue;
			}
			switch (op) {
				case 1: {
					const id = u32();
					const tag = str();
					this.made(id, tag);
					break;
				}
				case 2: {
					const id = u32();
					nodes[id] = document.createTextNode(str());
					break;
				}
				case 3: {
					const id = u32();
					const label = str();
					nodes[id] = document.createComment(label);
					// A row's opening comment, by its node: an observer's row events say its key.
					if (label === "row") this.ids.set(nodes[id], id);
					break;
				}
				case 4:
					nodes[u32()] = document.createDocumentFragment();
					break;
				case 5: {
					const parent = nodes[u32()];
					const id = u32();
					const before = u32();
					const node = nodes[id];
					if (told && node?.nodeType === 8 && node.data === "row" && !told.rows.has(node)) told.rows.set(node, node.isConnected ? "moved" : "made");
					this.insert(parent, id, before === LAST ? null : nodes[before]);
					break;
				}
				case 6: {
					const node = nodes[u32()];
					if (told && node?.nodeType === 8 && node.data === "row" && node.isConnected) told.rows.set(node, "dropped");
					// A <NoHydration> region's markup is the server's, not the engine's nodes: it goes with
					// its opening comment.
					if (node?.nodeType === 8 && isRegionStart(node.data))
						while (node.nextSibling && !(node.nextSibling.nodeType === 8 && node.nextSibling.data === "/nohydration")) node.nextSibling.remove();
					if (node && !this.singleton(node)) node.remove?.();
					break;
				}
				case 7: {
					const node = nodes[u32()];
					const data = str();
					if (node && node.data !== data) node.data = data;
					if (told && node?.nodeType === 3) told.patches.push({ kind: "text", name: null, node });
					this.stats.patches++;
					break;
				}
				case 8: {
					const node = nodes[u32()];
					const name = str();
					const value = str();
					if (node) this.attribute(node, name, value);
					if (told && node) told.patches.push({ kind: "attr", name, node });
					break;
				}
				case 9: {
					const node = nodes[u32()];
					const name = str();
					if (!node) break;
					node.removeAttribute(name);
					if (name === "value" && node.localName === "textarea") this.textareaValues.delete(node);
					else if (name === "checked" && node.localName === "input") node.checked = false;
					else if (name === "selected" && node.localName === "option") node.selected = false;
					if (told) told.patches.push({ kind: "attr", name, node });
					this.stats.patches++;
					break;
				}
				case 10: {
					const node = nodes[u32()];
					const name = str();
					const value = str();
					if (node?.style) value ? node.style.setProperty(name, value) : node.style.removeProperty(name);
					if (told && node) told.patches.push({ kind: "style", name, node });
					this.stats.patches++;
					break;
				}
				case 11: {
					// The nodes the batch let go of, as runs of ids (dom.rs's `flush_frees`), last: forgotten.
					for (let runs = u32(); runs > 0; runs--) {
						const start = u32();
						nodes.fill(undefined, start, start + u32());
					}
					// The list's end, when nothing is left there: it shrinks (the engine uses the least ids first).
					let end = nodes.length;
					while (end > 0 && nodes[end - 1] === undefined) end--;
					if (end < nodes.length) nodes.length = end;
					break;
				}
				case 12: {
					const id = u32();
					const template = document.createElement("template");
					template.innerHTML = str();
					const root = template.content.firstChild;
					this.templates[id] = root;
					// Whether it holds a <title> or a <textarea> (their text is read as text: `rcdataOf`),
					// asked once here, not of each copy (a table's every row).
					this.templateRcdata[id] = root.nodeType === 1 && (RCDATA.has(root.localName) || root.querySelector("title, textarea") !== null);
					break;
				}
				case 13: {
					const template = u32();
					const root = this.templates[template].cloneNode(true);
					const count = u32();
					let node = root;
					for (let i = 0; i < count; i++) {
						const id = u32();
						nodes[id] = node;
						if (node.nodeType === 1) this.ids.set(node, id);
						if (node.firstChild) node = node.firstChild;
						else {
							while (node !== root && !node.nextSibling) node = node.parentNode;
							node = node === root ? null : node.nextSibling;
						}
					}
					if (this.templateRcdata[template]) for (const element of [root, ...root.querySelectorAll("title, textarea")]) if (RCDATA.has(element.localName) && element.namespaceURI === HTML) this.rcdataOf(element);
					break;
				}
				case 14: {
					const old = nodes[u32()];
					let node = nodes[u32()];
					if (old?.parentNode) {
						const parent = old.parentNode;
						if (parent.namespaceURI === SVG && parent.localName !== "foreignObject") node = this.toSvg(node);
						old.replaceWith(node);
					}
					break;
				}
				case 15: {
					// Everything between a list's comments, gone at once.
					const start = nodes[u32()];
					const end = nodes[u32()];
					const parent = start.parentNode;
					// Its rows, dropped, to an observer (as each row's op 6 says one).
					if (told) for (let node = start.nextSibling; node && node !== end; node = node.nextSibling) if (node.nodeType === 8 && node.data === "row") told.rows.set(node, "dropped");
					if (parent && parent.firstChild === start && parent.lastChild === end) {
						parent.textContent = "";
						parent.append(start, end);
					} else {
						const range = document.createRange();
						range.setStartAfter(start);
						range.setEndBefore(end);
						range.deleteContents();
					}
					break;
				}
				case 16: {
					// A markup hole's range shows what was made anew: a patch of its parent, to the
					// observer.
					const start = nodes[u32()];
					if (told && start?.parentNode) told.patches.push({ kind: "html", name: null, node: start.parentNode });
					this.stats.patches++;
					break;
				}
				case 17: {
					// A range in a fragment of its own (dom.rs's `make_range`): the fragment, and its two
					// comments in it, as ops 4, 3, 3, 5 and 5 would make them.
					const fragment = document.createDocumentFragment();
					nodes[u32()] = fragment;
					const id = u32();
					const end = u32();
					const label = str();
					const start = document.createComment(label);
					nodes[id] = start;
					nodes[end] = document.createComment(str());
					fragment.append(start, nodes[end]);
					// A row's opening comment, by its node: an observer's row events say its key.
					if (label === "row") {
						this.ids.set(start, id);
						if (told) told.rows.set(start, "made");
					}
					break;
				}
				default:
					throw new Error(`rocx: op ${op} at ${at - 1}`);
			}
		}
		if (this.shadows.size) this.syncText();
		if (told) {
			// What a row made in this batch holds isn't a patch: it was made.
			const made = [];
			for (const [start, what] of told.rows) {
				const inside = [];
				for (let node = start.nextSibling; node && what !== "dropped" && !(node.nodeType === 8 && node.data === "/row"); node = node.nextSibling) if (node.nodeType === 1) inside.push(node);
				if (what === "made") made.push(...inside);
				this.notify("row", { what, key: this.rowKey(start), nodes: inside });
			}
			for (const patch of told.patches) {
				if (!patch.node.isConnected || made.some((element) => element.contains(patch.node))) continue;
				this.notify("patch", patch);
			}
		}
	}

	/** An op read past (hydrating's first batch: only its templates are made). */
	skip(op, u32, str) {
		switch (op) {
			case 1:
			case 2:
			case 3:
				u32();
				str();
				return;
			case 4:
			case 6:
			case 16:
				u32();
				return;
			case 11:
				for (let runs = u32(); runs > 0; runs--) {
					u32();
					u32();
				}
				return;
			case 5:
				u32();
				u32();
				u32();
				return;
			case 7:
			case 9:
				u32();
				str();
				return;
			case 8:
			case 10:
				u32();
				str();
				str();
				return;
			case 13: {
				u32();
				for (let n = u32(); n > 0; n--) u32();
				return;
			}
			case 14:
			case 15:
				u32();
				u32();
				return;
			case 17:
				u32();
				u32();
				u32();
				str();
				str();
				return;
			default:
				throw new Error(`rocx: op ${op}`);
		}
	}

	/** Whether `node` is one of the page's own (`<html>`, `<head>`, `<body>`, the document, the
	 * container a test mounted in): never moved or taken away by an op. */
	singleton(node) {
		// Only an element or a document can be one: the text, comments and fragments most ops move
		// are answered without asking the page for its `<html>`, `<head>` and `<body>`.
		if (node === this.container) return true;
		const type = node.nodeType;
		if (type !== 1 && type !== 9) return false;
		const doc = this.page;
		return node === doc || node === doc?.documentElement || node === doc?.head || node === doc?.body;
	}

	/** An element the engine made (op 1): the page's own `<html>`, `<head>` and `<body>` where the app
	 * renders the document (its root again: `<body>` emptied but for what isn't the app's, `<head>`
	 * kept as it is, its nodes on a copy nobody sees); the root, the container or the document. */
	made(id, tag) {
		const doc = this.page;
		if (tag === "rocx-root") {
			this.bind(id, this.container ?? doc);
			return;
		}
		const documentApp = !this.container && doc;
		if (documentApp && tag === "html") return this.bind(id, doc.documentElement);
		if (documentApp && tag === "body") {
			const body = doc.body;
			if (this.ids.has(body)) {
				// The root made anew: what isn't the app's stays; its regions go in the new ones.
				this.keptRegions = regionsOf(body).map(({ start, end }) => {
					const kept = [];
					for (let node = start.nextSibling; node && node !== end; node = node.nextSibling) kept.push(node);
					return { start, kept };
				});
				for (const child of [...body.childNodes]) if (!hosts(child) && !foreignNodes.has(child)) child.remove();
			}
			return this.bind(id, body);
		}
		if (documentApp && tag === "head" && this.ids.has(doc.head)) {
			// Rendering the root again: `<head>` stays as it is.
			this.nodes[id] = document.createElement("head");
			return;
		}
		if (documentApp && tag === "head") return this.bind(id, doc.head);
		const element = this.element(tag, false);
		this.nodes[id] = element;
		this.ids.set(element, id);
		if (RCDATA.has(tag)) this.rcdataOf(element);
	}

	insert(parent, id, before) {
		let node = this.nodes[id];
		if (!parent || !node) return;
		const shadow = this.shadows.get(parent);
		if (shadow) {
			shadow.insertBefore(node, before?.parentNode === shadow ? before : null);
			return;
		}
		if (this.singleton(node) && node.isConnected) return;
		if (parent.nodeType === 9 && node.nodeType !== 8) return;
		// SVG's elements are made in its namespace: one made before it was put inside an <svg>, made again.
		// (toSvg answers the element made in SVG's namespace, its children moved into it.)
		if (parent.namespaceURI === SVG && parent.localName !== "foreignObject") node = this.toSvg(node);
		parent.insertBefore(node, before ?? null);
		if (this.keptRegions && parent === this.page?.body) {
			this.fillRegions(this.page.body, this.keptRegions);
			if (!this.keptRegions.length) this.keptRegions = null;
		}
	}

	/** An element made in HTML's namespace, and those in it, made again in SVG's (its id kept). */
	toSvg(node) {
		if (node.nodeType === 11) {
			for (const child of [...node.childNodes]) this.toSvg(child);
			return node;
		}
		if (node.nodeType !== 1 || node.namespaceURI === SVG) return node;
		const made = document.createElementNS(SVG, SVG_CASE.get(node.localName) ?? node.localName);
		for (const { name, value } of node.attributes) made.setAttributeNS(null, name, value);
		for (const child of [...node.childNodes]) made.appendChild(child.nodeType === 1 ? this.toSvg(child) : child);
		const id = this.ids.get(node);
		if (id !== undefined) this.bind(id, made);
		node.parentNode?.replaceChild(made, node);
		return made;
	}

	/** An attribute (op 8), and what the element shows for it now: a field's `value`, `checked`. */
	attribute(node, name, value) {
		this.setAttribute(node, name, value);
		if (name === "value" && "value" in node && node.localName !== "button" && node.localName !== "li") {
			if (node.value !== value) node.value = value;
		} else if (name === "checked" && node.localName === "input") node.checked = true;
		else if (name === "selected" && node.localName === "option") node.selected = true;
		this.stats.patches++;
	}

	// ---- The title and the head (D-054) ----

	/** The document's title: the last `<Title>`'s, in a `<title data-rocx>` first in `<head>`; with
	 * none, that element goes and the layout's own stands. */
	showTitle(title) {
		const doc = this.page;
		if (!doc?.head) return;
		let element = doc.head.querySelector("title[data-rocx]");
		if (title === null) return element?.remove();
		if (!element) {
			element = doc.createElement("title");
			element.setAttribute("data-rocx", "");
			doc.head.insertBefore(element, doc.head.querySelector("title"));
		}
		if (element.textContent !== title) element.textContent = title;
	}

	/** The head's host elements as the `<Meta>`s, `<Link>`s and `<Style>`s say:
	 * one equal to what is there kept, one that differs replaced, one more added, one fewer gone.
	 * The server's preloads of the wasm (`data-rocx="preload"`, D-228) aren't the page's: left be. */
	showHead(wanted) {
		const doc = this.page;
		if (!doc?.head) return;
		const have = [...doc.head.children].filter((node) => node.hasAttribute("data-rocx") && node.localName !== "title" && node.localName !== "script" && node.getAttribute("data-rocx") !== "preload");
		const template = doc.createElement("template");
		wanted.forEach(([, markup], at) => {
			template.innerHTML = markup;
			const made = template.content.firstElementChild;
			if (!made) return;
			const old = have[at];
			if (old?.isEqualNode(made)) return;
			if (old) old.replaceWith(made);
			else doc.head.append(made);
		});
		for (const extra of have.slice(wanted.length)) extra.remove();
	}

	/** The browser's prompt before a load (`beforeunload`): listened for while a leave listener is
	 * there, which is asked then whether it would stop one (`rocx_would_stop`); not for a load the
	 * engine starts once the listeners let a navigation go. */
	guardUnload(wanted) {
		if (wanted === Boolean(this.unloadGuard) || typeof window === "undefined") return;
		if (wanted) {
			this.unloadGuard = (event) => {
				if (performance.now() - (this.loadAsked ?? -Infinity) < 1000) return;
				if (!this.ex.rocx_would_stop()) return;
				event.preventDefault();
				event.returnValue = "";
			};
			window.addEventListener("beforeunload", this.unloadGuard);
		} else {
			window.removeEventListener("beforeunload", this.unloadGuard);
			this.unloadGuard = null;
		}
	}

	// ---- Events ----

	/** Listens on the document for what the engine's handlers take, and for what the browser does
	 * that the engine has a say in (a link's click, a form's submit, back and forward). */
	listen() {
		if (this.listening || !this.page) return;
		this.listening = true;
		const doc = this.page;
		// A field's value is the engine's to send with a form: every input, and every change.
		this.listenFor(["input", "change"]);
		const on = (target, type, listener, options) => {
			target.addEventListener(type, listener, options);
			this.listeners.push(() => target.removeEventListener(type, listener, options));
		};
		// After the page's own handlers (the bubble phase on the document): a link's click.
		// A line marked `//#<feature>` goes from start.js with the feature (rocx-cli/Shake.roc), and so
		// does what only it reached.
		on(doc, "click", (event) => this.clicked(event)); //#nav
		on(doc, "submit", (event) => this.submitted(event)); //#forms
		on(window, "popstate", (event) => this.popped(event)); //#nav
		on(window, "hashchange", () => this.hashed()); //#nav
		// The visitor acting: what the app navigates to after it is theirs, not a loop's (D-238).
		const acted = (event) => event.isTrusted && this.ex.rocx_visitor(); //#nav
		on(doc, "pointerdown", acted, { capture: true, passive: true }); //#nav
		on(doc, "keydown", acted, { capture: true, passive: true }); //#nav
		on(doc, "pointerover", (event) => this.hovered(event)); //#nav
		// A link the keyboard focuses: fetched ahead at once, not after a rest.
		on(doc, "focusin", (event) => this.focusedLink(event)); //#nav
		on(doc, "touchstart", (event) => this.hovered(event), { passive: true }); //#nav
		// Drags by touch or a pen (D-055): the engine's own, as the browser's drag is a mouse's.
		on(doc, "pointerdown", (event) => this.pointerDown(event), true); //#drag
		on(doc, "pointermove", (event) => this.pointerMoved(event), true); //#drag
		on(doc, "pointerup", (event) => this.pointerDrag && event.pointerId === this.pointerDrag.pointer && this.pointerDragEnd(false), true); //#drag
		on(doc, "pointercancel", (event) => this.pointerDrag && event.pointerId === this.pointerDrag.pointer && this.pointerDragEnd(true), true); //#drag
		on(doc, "touchmove", (event) => this.pointerDrag?.state === "dragging" && event.cancelable && event.preventDefault(), { passive: false }); //#drag
	}

	listenFor(names) {
		for (const name of names) {
			if (name === "dragover") this.events.add("dragover:handled");
			if (DRAGS.includes(name) && !this.dragging) {
				this.dragging = true;
				this.listenFor(DRAGS);
			}
			if (this.events.has(name) || name === "submit" || name === "viewport" || name === "inview" || name === "passing" || name.startsWith("pt:")) continue;
			this.events.add(name);
			const listener = (event) => this.heard(event);
			const target = WINDOW.has(name) ? this.page.defaultView : this.page;
			target.addEventListener(name, listener, true);
			this.listeners.push(() => target.removeEventListener(name, listener, true));
		}
	}

	/** The engine's node an event happened on: the nearest up from its target. */
	idOf(event) {
		for (const node of event.composedPath()) {
			// The document's and the window's: the root's (its <Document> and <Window> handlers), the
			// container's for an app in one (the tests' pages).
			if (node === this.page?.defaultView) return this.ids.get(this.page) ?? (this.container ? this.ids.get(this.container) : undefined);
			const id = this.ids.get(node);
			if (id !== undefined) return id;
		}
		return undefined;
	}

	/** An event the engine's handlers take (capturing, on the document): sent to the engine's node it
	 * happened on, with what it carries; a handler that took what the browser would do prevents it. */
	heard(event) {
		if (DRAGS.includes(event.type)) return this.dragged(event); //#drag
		const id = this.idOf(event);
		if (id === undefined) return;
		const type = event.type;
		const target = event.target === this.page?.defaultView ? this.page : event.target;
		const alone = (ALONE.has(type) || !event.bubbles) && target !== this.page;
		if (alone && this.ids.get(target) !== id) return;
		this.send(id, type, this.valueOf(event), !alone, event);
	}

	/** An event for the engine's node `id`: from it up (`bubbles`), or for it alone; prevented when a
	 * handler took what the browser would do. */
	send(id, type, value, bubbles, event) {
		// What a `.files` or a `.data` handler is given, read off the event while it exists.
		const transfer = event?.dataTransfer ?? event?.clipboardData;
		const files = transfer?.files?.length || event?.target?.files?.length;
		// A click's (or any pointer's) modifier keys, for a `.keys` handler: the flags a key's event
		// gives, and no key (`on:click.keys`, a Shift-click adding to a choice).
		const pointer = typeof event?.shiftKey === "boolean" && !(event.type === "keydown" || event.type === "keyup" || event.type === "keypress");
		this.put(type, value, ...(files ? [".files", this.filesOf(event)] : []), ...(transfer ? [".data", itemsOf(transfer)] : []), ...(pointer ? [".keys", modifierFlags(event)] : []));
		if (this.ex.rocx_event(id, bubbles ? 1 : 0) && event?.cancelable) event.preventDefault();
	}

	/** The key of the row `start` (its opening comment) opens, if the engine knows it. */
	rowKey(start) {
		const id = this.ids.get(start);
		const length = id === undefined ? 0 : (this.ex.rocx_row_key?.(id) ?? 0);
		return length ? this.fieldsAt(this.ex.rocx_result() + 4, length)[0] : undefined;
	}

	/** The engine's submissions by their endpoint's URL, each `{ list: [{ state }] }`, and
	 * whether a navigation is on its way (`navigation`: null when none). */
	pending() {
		const length = this.ex?.rocx_pending?.() ?? 0;
		const [navigating = "0", ...rest] = length ? this.fieldsAt(this.ex.rocx_result() + 4, length) : [];
		const submissions = new Map();
		for (let at = 0; at + 1 < rest.length; at += 2) submissions.set(rest[at], { list: rest[at + 1] ? rest[at + 1].split(",").map((state) => ({ state })) : [] });
		return { navigating: navigating === "1", submissions };
	}

	get submissions() {
		return this.pending().submissions;
	}

	get navigation() {
		return this.pending().navigating ? {} : null;
	}

	/** The file a `blob:` URL the page made reads, or null. */
	fileOf(url) {
		return this.files.get(url) ?? null;
	}

	/** The engine's counts (`rocx_counts`): runs, aborts, selections, kept, timers, leaving. */
	counts() {
		const length = this.ex?.rocx_counts?.() ?? 0;
		return length ? this.fieldsAt(this.ex.rocx_result() + 4, length).map(Number) : [0, 0, 0, 0, 0, 0, 0];
	}

	/** Whether the engine's node `id` has a handler for `name`. */
	listens(id, name) {
		this.put(name);
		return this.ex.rocx_listens(id) === 1;
	}

	// ---- Drag and drop (D-029; by touch or a pen, D-055) ----

	/** An element's part in a drag, as its handlers say: a drop target (`drop`), one whose dragenter
	 * and dragleave are its own (`enter`, `leave`); null for neither. Asked once a drag. */
	zoneOf(element) {
		if (this.zones.has(element)) return this.zones.get(element);
		const id = this.ids.get(element);
		let zone = null;
		if (id !== undefined && element !== this.page) {
			const drop = this.listens(id, "drop");
			const enter = this.listens(id, "dragenter");
			const leave = this.listens(id, "dragleave");
			if (drop || enter || leave) zone = { id, drop, enter, leave };
		}
		this.zones.set(element, zone);
		return zone;
	}

	/** The zones a drag over `target` is in, innermost first. */
	zonesAt(target) {
		this.zones ??= new Map();
		const zones = [];
		for (let at = target; at && at !== this.page; at = at.parentNode) {
			if (at.nodeType !== 1) continue;
			const zone = this.zoneOf(at);
			if (zone) zones.push([at, zone]);
		}
		return zones;
	}

	/** A drag's event (the browser's own drag, by a mouse): a drop target accepts it (its dragenter's,
	 * dragover's and drop's default prevented, a dropEffect set); its dragenter and dragleave handlers
	 * run as it comes over it from outside and leaves it for outside, not as it crosses a child (a
	 * count of enters and leaves); a dragstart has data, which Firefox needs to start one. */
	dragged(event) {
		const type = event.type;
		const transfer = event.dataTransfer;
		if (type === "dragstart") {
			this.zones = new Map();
			if (this.pointerDrag && !this.pointerDrag.firing) {
				event.preventDefault();
				return;
			}
			// What the app's drag carries for other pages and programs (`drag:data`) and shows
			// (`drag:image`), from the element that starts it.
			const source = this.dragSource(event.target);
			const own = source ? this.dragOf(source.id) : null;
			if (transfer) for (const [kind, data] of own?.data ?? []) transfer.setData(kind, data);
			if (transfer && !transfer.types.length) transfer.setData("application/x-rocx", "rocx");
			if (own?.image && transfer && typeof transfer.setDragImage === "function") {
				const image = this.dragImage(source.element, own.image, event);
				if (image) {
					transfer.setDragImage(image.node, image.x, image.y);
					setTimeout(() => image.node.remove(), 0);
				}
			}
			const id = this.idOf(event);
			if (id !== undefined) this.send(id, type, "", true, event);
			return;
		}
		const zones = this.zonesAt(event.target);
		const dropping = zones.some(([, zone]) => zone.drop);
		if (type === "dragenter") {
			if (dropping) event.preventDefault();
			for (const [element, zone] of zones) {
				const depth = this.depths.get(element) ?? 0;
				this.depths.set(element, depth + 1);
				if (depth === 0 && zone.enter) this.send(zone.id, "dragenter", "", false);
			}
		} else if (type === "dragleave") {
			for (const [element, zone] of zones) {
				const depth = (this.depths.get(element) ?? 0) - 1;
				if (depth > 0) this.depths.set(element, depth);
				else if (this.depths.delete(element) && zone.leave) this.send(zone.id, "dragleave", "", false);
			}
		} else if (type === "dragover") {
			if (dropping) {
				event.preventDefault();
				if (transfer) {
					const allowed = transfer.effectAllowed;
					transfer.dropEffect = allowed === "copy" || allowed === "link" ? allowed : allowed === "copyLink" ? "copy" : "move";
				}
			}
			const id = this.idOf(event);
			if (id !== undefined && this.events.has("dragover:handled")) this.send(id, type, "", true, event);
		} else if (type === "drop") {
			if (dropping) event.preventDefault();
			const id = this.idOf(event);
			if (id !== undefined) this.send(id, "drop", transfer?.getData("text/plain") ?? "", true, event);
			this.allLeft();
		} else if (type === "dragend") {
			const id = this.idOf(event);
			if (id !== undefined) this.send(id, "dragend", "", true, event);
			this.allLeft();
			this.zones = null;
		}
	}

	/** The element a drag from `target` is of: the nearest of the engine's that starts drags (a
	 * dragstart handler, `drag:data` or `drag:image`), and its node. */
	dragSource(target) {
		for (let at = target; at && at !== this.page; at = at.parentNode) {
			const id = at.nodeType === 1 ? this.ids.get(at) : undefined;
			if (id !== undefined && this.listens(id, "dragstart")) return { element: at, id };
		}
		return null;
	}

	/** What a drag of the engine's node `id` carries (`data`: `[[type, value], …]`) and shows
	 * (`image`: an element's id), or null (`rocx_drag_of`). */
	dragOf(id) {
		const length = this.ex.rocx_drag_of?.(id) ?? 0;
		if (!length) return null;
		const [data, image] = this.fieldsAt(this.ex.rocx_result() + 4, length);
		let pairs = [];
		try {
			pairs = data ? JSON.parse(data) : [];
		} catch {}
		return { data: Array.isArray(pairs) ? pairs : [], image };
	}

	/**
	 * A copy of the element whose id is `id` (`drag:image`), as a drag of `element` shows it: put just
	 * after it (so what styles it there styles the copy too), fixed, out of sight, shown even if it is
	 * `hidden`, without ids, taking no pointer events, marked `data-rocx-drag-image` for the app's CSS;
	 * held where the drag took the element (`event`), at the same share of the copy's width and
	 * height. None when no element has the id.
	 */
	dragImage(element, id, event) {
		const source = id ? this.page.getElementById(id) : element;
		if (!source) return null;
		const node = source.cloneNode(true);
		node.removeAttribute("id");
		node.removeAttribute("hidden");
		for (const inside of node.querySelectorAll("[id]")) inside.removeAttribute("id");
		node.setAttribute("aria-hidden", "true");
		node.setAttribute("data-rocx-drag-image", "");
		const own = source.getBoundingClientRect();
		const fixed = { position: "fixed", left: "-100000px", top: "0px", right: "auto", bottom: "auto", margin: "0px", "pointer-events": "none", "z-index": "2147483647", "box-sizing": "border-box" };
		// A copy of the element itself keeps its size, wherever it is drawn.
		if (!id) Object.assign(fixed, { width: `${own.width}px`, height: `${own.height}px` });
		for (const [name, value] of Object.entries(fixed)) node.style.setProperty(name, value, "important");
		source.after(node);
		const box = node.getBoundingClientRect();
		const from = element.getBoundingClientRect();
		const share = (at, start, size) => (size > 0 ? Math.min(Math.max((at - start) / size, 0), 1) : 0.5);
		return { node, x: Math.round(share(event.clientX, from.left, from.width) * box.width), y: Math.round(share(event.clientY, from.top, from.height) * box.height), width: box.width, height: box.height };
	}

	/** A drag dropped or ended: every zone it was over left (its dragleave handlers). */
	allLeft() {
		const depths = [...this.depths.keys()];
		this.depths.clear();
		for (const element of depths) {
			const zone = this.zones?.get(element);
			if (zone?.leave) this.send(zone.id, "dragleave", "", false);
		}
	}

	/** A press by touch or a pen on an element that starts drags: a drag
	 * of the engine's own once it is held (`POINTER_DRAG.hold`) without moving away; a move before
	 * then is the page's scroll. */
	pointerDown(event) {
		if (event.pointerType === "mouse" || event.button !== 0 || this.pointerDrag) return;
		this.zones = new Map();
		let source = null;
		for (let at = event.target; at && at !== this.page; at = at.parentNode) {
			const id = at.nodeType === 1 ? this.ids.get(at) : undefined;
			if (id !== undefined && this.listens(id, "dragstart")) {
				source = { element: at, id };
				break;
			}
		}
		if (!source) return;
		// A field's own press (typing, selecting in it) isn't a drag.
		if (event.target?.closest?.("input, textarea, select, [contenteditable]:not([contenteditable=false])") && source.element.contains(event.target)) return;
		const drag = { ...source, pointer: event.pointerId, x: event.clientX, y: event.clientY, startX: event.clientX, startY: event.clientY, state: "held", over: [], firing: false, frame: 0, styles: [] };
		// While it is held and drags, the element has no long-press callout and selects no text: each
		// style as it was first, put back at the end.
		const quiet = ["-webkit-touch-callout", "-webkit-user-select", "user-select"];
		for (const name of quiet) drag.styles.push([name, source.element.style.getPropertyValue(name), source.element.style.getPropertyPriority(name)]);
		for (const name of quiet) source.element.style.setProperty(name, "none");
		drag.timer = setTimeout(() => this.pointerDragStart(drag), POINTER_DRAG.hold);
		this.pointerDrag = drag;
	}

	pointerMoved(event) {
		const drag = this.pointerDrag;
		if (!drag || event.pointerId !== drag.pointer) return;
		drag.x = event.clientX;
		drag.y = event.clientY;
		if (drag.state === "held") {
			if (Math.hypot(event.clientX - drag.startX, event.clientY - drag.startY) > POINTER_DRAG.slop) this.pointerDragEnd(true);
			return;
		}
		if (drag.state !== "dragging") return;
		event.preventDefault();
		this.placeGhost(drag);
		this.pointerDragOver(drag);
		drag.frame ||= requestAnimationFrame(() => this.pointerDragFrame(drag));
	}

	/** Once an animation frame while it drags near the edge of a box that scrolls (or the page's):
	 * that box scrolls, and the next frame comes even if the finger is still. */
	pointerDragFrame(drag) {
		drag.frame = 0;
		if (this.pointerDrag !== drag || drag.state !== "dragging") return;
		if (this.scrollNear(drag.under ?? this.page.elementFromPoint(drag.x, drag.y), { x: drag.x, y: drag.y })) {
			this.pointerDragOver(drag);
			drag.frame = requestAnimationFrame(() => this.pointerDragFrame(drag));
		}
	}

	/** Scrolls the innermost box around `node` (or the page) that `at` is near the edge of and can
	 * scroll that way, faster nearer the edge. Whether something scrolled. */
	scrollNear(node, at) {
		const { edge, speed } = POINTER_DRAG;
		const step = (near) => (near < edge ? Math.ceil(speed * (1 - Math.max(near, 0) / edge)) : 0);
		const page = this.page.scrollingElement ?? this.page.documentElement;
		for (let box = node?.nodeType === 1 ? node : node?.parentElement; box; box = box.parentElement) {
			const whole = box === page || box === this.page.body;
			const style = whole ? null : getComputedStyle(box);
			const scrolls = (overflow) => whole || overflow === "auto" || overflow === "scroll";
			const rect = whole ? { left: 0, top: 0, right: innerWidth, bottom: innerHeight } : box.getBoundingClientRect();
			const target = whole ? page : box;
			let dx = 0;
			let dy = 0;
			if (scrolls(style?.overflowX) && target.scrollWidth > target.clientWidth) {
				if (target.scrollLeft > 0) dx -= step(at.x - rect.left);
				if (target.scrollLeft + target.clientWidth < target.scrollWidth - 1) dx += step(rect.right - at.x);
			}
			if (scrolls(style?.overflowY) && target.scrollHeight > target.clientHeight) {
				if (target.scrollTop > 0) dy -= step(at.y - rect.top);
				if (target.scrollTop + target.clientHeight < target.scrollHeight - 1) dy += step(rect.bottom - at.y);
			}
			if (dx || dy) {
				target.scrollBy(dx, dy);
				return true;
			}
			if (whole) break;
		}
		return false;
	}

	pointerDragStart(drag) {
		if (this.pointerDrag !== drag || drag.state !== "held") return;
		drag.state = "dragging";
		drag.firing = true;
		this.send(drag.id, "dragstart", "", true);
		drag.firing = false;
		// What is under the finger: the app's drag image (`drag:image`), held as the element was
		// taken, above everything (the top layer) with its own look kept.
		const image = this.dragOf(drag.id)?.image;
		const shown = image ? this.dragImage(drag.element, image, { clientX: drag.startX, clientY: drag.startY }) : null;
		if (shown) {
			if (typeof shown.node.showPopover === "function") {
				const look = getComputedStyle(shown.node);
				for (const name of POPOVER_LOOK) shown.node.style.setProperty(name, look.getPropertyValue(name), "important");
				shown.node.setAttribute("popover", "manual");
				try {
					shown.node.showPopover();
				} catch {}
			}
			shown.node.style.setProperty("left", "0px", "important");
			drag.offset = { x: shown.x, y: shown.y };
			drag.ghost = shown.node;
			this.placeGhost(drag);
			this.pointerDragOver(drag);
			return;
		}
		// Else a copy of the element as it was taken, following it.
		const box = drag.element.getBoundingClientRect();
		const ghost = drag.element.cloneNode(true);
		ghost.removeAttribute("id");
		ghost.setAttribute("aria-hidden", "true");
		ghost.setAttribute("data-rocx-drag-image", "");
		// Above the page (the top layer, as a popover), looking as the element does there: a popover's
		// own look (its border, padding, colours) put back to the element's.
		const look = getComputedStyle(drag.element);
		const kept = {};
		for (const name of POPOVER_LOOK) kept[name] = look.getPropertyValue(name);
		for (const [name, value] of Object.entries({ ...kept, position: "fixed", inset: "auto", left: "0px", top: "0px", margin: "0px", width: `${box.width}px`, height: `${box.height}px`, "pointer-events": "none", "z-index": "2147483647", opacity: "0.9", "box-sizing": "border-box" })) ghost.style.setProperty(name, value, "important");
		ghost.setAttribute("popover", "manual");
		drag.offset = { x: drag.x - box.left, y: drag.y - box.top };
		drag.ghost = ghost;
		drag.element.after(ghost);
		try {
			ghost.showPopover();
		} catch {}
		this.placeGhost(drag);
		this.pointerDragOver(drag);
	}

	placeGhost(drag) {
		if (drag.ghost) drag.ghost.style.setProperty("transform", `translate(${drag.x - drag.offset.x}px, ${drag.y - drag.offset.y}px)`, "important");
	}

	/** The zones under the finger now: those it came into told dragenter, those it left dragleave. */
	pointerDragOver(drag) {
		const under = this.page.elementFromPoint(drag.x, drag.y);
		const zones = under ? this.zonesAt(under) : [];
		const now = new Set(zones.map(([element]) => element));
		for (const [element, zone] of drag.over) if (!now.has(element) && zone.leave) this.send(zone.id, "dragleave", "", false);
		const was = new Set(drag.over.map(([element]) => element));
		for (const [element, zone] of [...zones].reverse()) if (!was.has(element) && zone.enter) this.send(zone.id, "dragenter", "", false);
		drag.over = zones;
		drag.under = under;
	}

	/** The finger lifted (a drop on the zone under it), or the touch called off. */
	pointerDragEnd(cancel = false) {
		const drag = this.pointerDrag;
		if (!drag) return;
		clearTimeout(drag.timer);
		if (drag.frame) cancelAnimationFrame(drag.frame);
		this.pointerDrag = null;
		for (const [name, value, priority] of drag.styles ?? []) value ? drag.element.style.setProperty(name, value, priority) : drag.element.style.removeProperty(name);
		if (drag.state !== "dragging") return;
		drag.ghost?.remove();
		const dropping = !cancel && drag.over.some(([, zone]) => zone.drop);
		if (dropping) {
			const id = drag.under ? this.idAt(drag.under) : undefined;
			// What the drag carries (`drag:data`), as a mouse's drop has it (`.data` handlers).
			const pairs = this.dragOf(drag.id)?.data ?? [];
			const transfer = { types: pairs.map(([kind]) => kind), getData: (kind) => pairs.find(([named]) => named === kind)?.[1] ?? "", files: [] };
			if (id !== undefined) this.send(id, "drop", transfer.getData("text/plain"), true, { dataTransfer: transfer });
		}
		for (const [, zone] of drag.over) if (zone.leave) this.send(zone.id, "dragleave", "", false);
		this.send(drag.id, "dragend", "", true);
		this.zones = null;
		// A click the lifted finger makes isn't a tap. Neither engine makes one after a drag, so the
		// wait ends at the next press (a finger's, or a key's): it never takes a later tap's click.
		const prevent = (event) => {
			done();
			event.preventDefault();
		};
		const done = () => {
			this.page.removeEventListener("click", prevent, true);
			this.page.removeEventListener("pointerdown", done, true);
			this.page.removeEventListener("keydown", done, true);
		};
		this.page.addEventListener("click", prevent, true);
		this.page.addEventListener("pointerdown", done, true);
		this.page.addEventListener("keydown", done, true);
	}

	/** The engine's node nearest up from `node`. */
	idAt(node) {
		for (let at = node; at; at = at.parentNode) {
			const id = this.ids.get(at);
			if (id !== undefined) return id;
		}
		return undefined;
	}

	/** What an event gives a handler: a key's flags, key and code; a drop's
	 * text; whether the page shows; a checkbox's checked; else its target's value. */
	valueOf(event) {
		const target = event.target;
		if (event.type === "keydown" || event.type === "keyup" || event.type === "keypress") return `${modifierFlags(event)}${event.key ?? ""}\t${event.code ?? ""}`;
		if (event.type === "drop") return event.dataTransfer?.getData("text/plain") ?? "";
		if (event.type === "visibilitychange") return String(this.page?.visibilityState !== "hidden");
		if (target?.type === "checkbox" || target?.type === "radio") return String(target.checked);
		return String(target?.value ?? "");
	}

	/** A link's click the page left alone: one of the app's pages
	 * navigated to in place, by the engine. */
	clicked(event) {
		// Where the page was as the click came, before a link to a hash on it moves it (`hashed`).
		this.clickedAt = [scrollX, scrollY, performance.now()];
		if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
		const anchor = this.anchorOf(event.target);
		if (!anchor) return;
		this.put(this.unbasedHref(anchor));
		// Followed now: the rest's prefetch, if it hasn't come, is moot.
		clearTimeout(this.hoverTimer);
		if (this.ex.rocx_link(anchor.hasAttribute("replace") ? 1 : 0, anchor.hasAttribute("noscroll") ? 1 : 0)) event.preventDefault();
	}

	/** A link the keyboard focuses: its page's document fetched ahead at once. */
	focusedLink(event) {
		if (!event.target?.matches?.(":focus-visible")) return;
		const anchor = this.anchorOf(event.target);
		if (anchor && (anchor.closest("[data-rocx-preload]")?.getAttribute("data-rocx-preload") || "hover") !== "off") this.prefetch(this.unbasedHref(anchor));
	}

	/** The link `node` is in, if the engine may navigate to it in place. */
	anchorOf(node) {
		const anchor = node?.closest?.("a");
		if (!anchor) return null;
		const href = anchor.getAttribute("href") ?? anchor.getAttribute("xlink:href");
		if (href === null || anchor.hasAttribute("download")) return null;
		if (/(^|\s)external(\s|$)/i.test(anchor.getAttribute("rel") ?? "")) return null;
		const target = anchor.getAttribute("target");
		if (target && target !== "_self") return null;
		const mode = this.page.documentElement.getAttribute("data-rocx-navigation");
		if (mode === "off" || (mode === "explicit" && !anchor.hasAttribute("data-rocx-link"))) return null;
		const marked = anchor.closest("[data-rocx-reload]");
		if (marked && marked.getAttribute("data-rocx-reload") !== "off") return null;
		const url = new URL(href, this.page.baseURI);
		// A place on this page: the browser's.
		if (url.href.includes("#") && url.origin === location.origin && url.pathname === location.pathname && url.search === location.search) return null;
		if (url.origin !== location.origin) return null;
		// A path learned to be no page of the app's (`loadsOf`, D-226): the browser's, with no question.
		if (this.loadsOf().has(url.pathname)) return null;
		return anchor;
	}

	/**
	 * The paths at this origin that the engine learned are no page of the app's (D-226). With no
	 * table of the app's pages (a paged root's), the engine asks the server whether a link's path is
	 * one as it fetches its document (`x-rocx-page: ask`, engine/src/nav.rs's `document_headers`); a
	 * path that is none (`pageFor`) is noted here, so a link to it is the browser's from then on: not
	 * asked again when the pointer rests on it again, and followed by the browser alone. Kept for
	 * the tab (sessionStorage), for this build of the app: another may have a page there.
	 */
	loadsOf() {
		if (this.loads) return this.loads;
		this.loadsBuild = this.page.querySelector?.("script[data-rocx][data-build]")?.dataset.build ?? "";
		let kept = [];
		try {
			const stored = JSON.parse(sessionStorage.getItem("rocx:loads") ?? "null");
			if (stored?.build === this.loadsBuild && Array.isArray(stored.paths)) kept = stored.paths;
		} catch {}
		this.loads = new Set(kept);
		return this.loads;
	}

	/** Notes that `url`'s path is no page of the app's (`loadsOf`): the last 200 are kept. */
	noteLoad(url) {
		const loads = this.loadsOf();
		const path = new URL(this.based(url), location.href).pathname;
		if (loads.has(path)) return;
		loads.add(path);
		while (loads.size > 200) loads.delete(loads.values().next().value);
		try {
			sessionStorage.setItem("rocx:loads", JSON.stringify({ build: this.loadsBuild, paths: [...loads] }));
		} catch {}
	}

	/** A link's address as the app has it: its path and query under the site's base, unbased. */
	unbasedHref(anchor) {
		const url = new URL(anchor.getAttribute("href") ?? anchor.getAttribute("xlink:href"), this.page.baseURI);
		return this.unbased(url.pathname) + url.search + url.hash;
	}

	/** A form's submit the page left alone: each field's value told to the engine, which sends it (an
	 * endpoint's form, a GET in place) or leaves it to the browser (a document's post, files). */
	submitted(event) {
		if (event.defaultPrevented) return;
		const form = event.target;
		const id = this.ids.get(form);
		if (id === undefined) return;
		// Into another tab or frame, or as text/plain: the browser's (fetch has nowhere to show the
		// answer), its handlers run.
		const of = (name, attribute) => (event.submitter?.hasAttribute(attribute) ? event.submitter.getAttribute(attribute) : form.getAttribute(name)) ?? "";
		const target = of("target", "formtarget").toLowerCase();
		if ((target && target !== "_self") || of("enctype", "formenctype").toLowerCase() === "text/plain") return this.send(id, "submit", "", true, event);
		for (const field of form.elements) {
			const fieldId = this.ids.get(field);
			if (fieldId === undefined || !("value" in field)) continue;
			this.put(field.type === "checkbox" || field.type === "radio" ? String(field.checked) : field.value);
			this.ex.rocx_value(fieldId);
		}
		const submitter = event.submitter ? (this.ids.get(event.submitter) ?? -1) + 1 : 0;
		if (this.ex.rocx_submit(id, submitter)) event.preventDefault();
	}

	/** Back or forward: the engine's entry navigated to in place; one its leave listeners stopped has
	 * the browser go back the other way. A hash's change alone is the browser's. */
	popped(event) {
		const index = event.state?.rocx?.index;
		if (typeof index !== "number") {
			// An entry the engine has no index for: the browser's for a hash on this page as it is
			// made (`hashed` indexes it next), or one made before that; the page at its address.
			this.put(this.unbased(location.pathname + location.search + location.hash));
			this.ex.rocx_unknown_entry();
			return;
		}
		if (this.restoring) {
			this.restoring = false;
			return;
		}
		const from = this.historyIndex;
		if (this.ex.rocx_popped(index)) this.historyIndex = index;
		else {
			this.restoring = true;
			history.go(from - index);
		}
	}

	/** The browser made an entry for a place on this page (a link to `#x`, `location.hash`), which
	 * carries no index: the engine's history gets it too, and the entry its index, so back and
	 * forward through it know where they are. Back or forward to an entry with one is `popped`'s. */
	hashed() {
		if (typeof history.state?.rocx?.index === "number") return;
		const [x, y, at] = this.clickedAt ?? [0, 0, -Infinity];
		const from = performance.now() - at < 1000 ? [x, y] : [0, 0];
		this.put(location.hash.slice(1));
		const index = this.ex.rocx_hashed(Math.round(from[0]), Math.round(from[1]));
		history.replaceState({ ...(history.state ?? {}), rocx: { index, key: entryKey() } }, "");
		this.historyIndex = index;
	}

	/** A link the pointer rests on (or focus, or a touch): its page's document fetched ahead
	 * (D-040 §11), unless it says not to be (`data-rocx-preload="off"`). */
	hovered(event) {
		const anchor = this.anchorOf(event.target);
		// A touch fetches at once, even where the pointer it makes came first.
		if (this.hovering === anchor && event.type !== "touchstart") return;
		// The pointer went on before the rest was over: the link it passed isn't fetched.
		clearTimeout(this.hoverTimer);
		this.hovering = anchor;
		if (!anchor) return;
		const preload = anchor.closest("[data-rocx-preload]")?.getAttribute("data-rocx-preload") || "hover";
		if (preload === "off") return;
		this.hoverTimer = setTimeout(() => this.prefetch(this.unbasedHref(anchor)), event.type === "touchstart" ? 0 : this.REST);
	}

	prefetch(href) {
		this.put(href);
		const length = this.ex.rocx_document_request();
		if (!length) return;
		const [url, ...headers] = this.fieldsAt(this.ex.rocx_result() + 4, length);
		if (url === location.href.split("#")[0]) return;
		const init = { headers: {}, credentials: "same-origin", priority: "low" };
		for (let i = 0; i < headers.length; i += 2) init.headers[headers[i]] = headers[i + 1];
		init.headers["x-rocx-navigate"] = "preload";
		const key = this.documentKey(url);
		this.pageFor(url, init).then(
			// One that isn't an app document of this build (a load's) isn't kept.
			({ text }) => {
				if (!/<script type="module" data-rocx/.test(text)) this.pages.delete(key);
			},
			() => {},
		);
	}

	/** A document's address, as the cache keeps it: under the site's base, whole, without its hash. */
	documentKey(url) {
		const key = this.based(url).split("#")[0];
		return key.startsWith("/") ? location.origin + key : key;
	}

	/**
	 * A page's document: one entry of the cache by its address, with one age.
	 * One complete at most `FRESH` ms ago is used again (back and forward in a hurry, a click on a
	 * link prefetched, ask nothing), and one on its way is waited for; the last `CACHE` are kept. A
	 * failure isn't kept. What answers may be no page (D-226: with no table of the app's pages, the
	 * engine asks as it fetches): the server says so with nothing else (`x-rocx-page: none`), and
	 * where there is no server to ask (a static copy), a file that isn't HTML is none too, its body
	 * left unread. Either is noted (`noteLoad`), and the engine, given an answer that is no document
	 * of the app's, has the browser load it.
	 */
	pageFor(url, init) {
		const key = this.documentKey(url);
		const cached = this.pages.get(key);
		if (cached && (cached.at === null || performance.now() - cached.at <= Engine.FRESH)) return cached.promise;
		const entry = { at: null, promise: null };
		entry.promise = (async () => {
			try {
				const response = await fetch(this.based(url), init);
				const none = response.headers.get("x-rocx-page") === "none" || (response.ok && !/html/i.test(response.headers.get("content-type") ?? "html"));
				if (none) {
					this.noteLoad(url);
					response.body?.cancel().catch(() => {});
				}
				const fetched = { response, text: none ? "" : await response.text() };
				// The chunks of the app's wasm its document names (D-226), in before the engine is given
				// it: no page is committed before its code and data are there. One that can't be had
				// fails the document, which the engine has the browser load then. So does a document
				// that names chunks where the page loaded named none (its bootstrap had no
				// `data-chunks`, D-253): this engine has no loader, and the page would call into what
				// isn't there. A mistake of the server's, which trying again won't change (`lasting`).
				const named = this.chunksOf(fetched.text); //#split
				if (named.length && !this.chunks) throw Object.assign(new Error(`rocx: the document of ${this.based(url)} names chunks of the app's wasm (${named.join(" ")}), but the page loaded first named none (its bootstrap had no data-chunks), so nothing here loads them: the browser loads the page instead`), { lasting: true }); //#split
				if (named.length) await Promise.all(named.map((name) => this.chunk(name))); //#split
				if (this.chunks) this.partsAre(this.partsOf(fetched.text)); //#split
				entry.at = performance.now();
				return fetched;
			} catch (error) {
				if (this.pages.get(key) === entry) this.pages.delete(key);
				throw error;
			}
		})();
		this.pages.delete(key);
		this.pages.set(key, entry);
		while (this.pages.size > Engine.CACHE) this.pages.delete(this.pages.keys().next().value);
		return entry.promise;
	}

	// ---- Requests and streams ----

	/** A request the engine asks for: fetched, its answer given back (`rocx_answered`), or why it
	 * couldn't be (`rocx_failed`). A navigation's document is noted, for its head and regions. */
	request(id, [method, url, body, retry, ...headers]) {
		const init = { method, headers: {}, credentials: "same-origin", redirect: "follow" };
		for (let i = 0; i < headers.length; i += 2) init.headers[headers[i]] = headers[i + 1];
		if (body || (method !== "GET" && method !== "HEAD")) init.body = body;
		// A body with files (forms.rs's multipart): each file's URL between two NULs, its bytes put
		// in its place.
		if (body?.includes("\0")) init.body = new Blob(body.split("\0").map((part, i) => (i % 2 ? (this.files.get(part) ?? "") : part)));
		const document = init.headers["x-rocx-navigate"] !== undefined;
		// The channels' changes over the stream they share, for the tests' look at it (`hub`).
		if (this.hub.stream && /\/rocx\/live\/send(\?|$)/.test(url))
			try {
				for (const item of JSON.parse(body)) {
					if (item.subscribe) this.hub.stream.urls.add(item.channel);
					else if (item.unsubscribe) this.hub.stream.urls.delete(item.channel);
				}
			} catch {}
		// Noted as the app names it (its path), as the server notes a read.
		if (this.asked && method === "GET" && !document) {
			const at = new URL(url, location.href);
			this.asked.push(`GET ${at.origin === location.origin ? this.unbased(at.pathname) + at.search : url}`);
		}
		if (document && method === "GET") {
			this.navigating ??= performance.now();
			// The address the browser shows (under the site's base).
			this.page.dispatchEvent(new CustomEvent("rocx:navigate", { detail: { url: new URL(this.based(url), location.href).href } }));
		}
		const shown = url.startsWith(location.origin) ? url.slice(location.origin.length) : url;
		const asked = performance.now();
		if (!document) this.notify("fetch", { method, url: shown, body: body ?? "" });
		// A page's document from the cache, fetched if it isn't there or is too old (`pageFor`); it
		// isn't called off with the navigation, as another may want it.
		if (document) this.documentAsked = this.documentKey(url);
		// Each try is a request of its own (a failed fetch's promise stays failed): a page's document
		// asked of `pageFor` again, which keeps no failure.
		const fetching = () =>
			document && method === "GET"
				? this.pageFor(url, init)
				: fetch(this.based(url), init).then(async (response) => {
						const text = await response.text();
						// The server's data may have changed (a submission's answer: the engine's, or a form
						// posted in place): a page fetched or prefetched before isn't the page now.
						if (init.headers["x-rocx-submission"] !== undefined || init.headers["x-rocx-in-place"] !== undefined) this.pages.clear();
						return { response, text };
					});
		// A read and a document are tried again for 3 s (`RETRY`), as a server being restarted is back
		// within that; a submission isn't: the browser can't tell a refused connection from one lost
		// after its body went out.
		const again = retry && (method === "GET" || method === "HEAD");
		const attempt = (tries) =>
			fetching().then(
				({ response, text }) => {
					const lines = [];
					response.headers.forEach((value, name) => lines.push(`${name}: ${value}`));
					const ended = response.url ? new URL(response.url) : null;
					const at = ended ? (ended.origin === location.origin ? location.origin + this.unbased(ended.pathname) + ended.search : ended.href) : url;
					if (!document) this.notify("fetched", { method, url: shown, status: response.status, body: text, ms: performance.now() - asked });
					this.put(at, lines.join("\n"), text);
					this.answering = document ? text : null;
					try {
						this.ex.rocx_answered(id, response.status, response.redirected ? 1 : 0);
					} finally {
						this.answering = null;
					}
					// A submission that succeeded: the server's regions that read its data, as the page's
					// document has them now (D-120).
					if (init.headers["x-rocx-submission"] !== undefined && response.ok && !response.redirected && !response.headers.has("x-rocx-redirect")) this.refreshRegionsFromServer();
				},
				(error) => {
					// One that trying again won't change is said, and not tried again (`pageFor`'s).
					if (error?.lasting) console.error(error.message); //#split
					if (again && !error?.lasting && tries < Engine.RETRY.length) return new Promise((resolve) => setTimeout(resolve, Engine.RETRY[tries])).then(() => attempt(tries + 1));
					this.put(String(error?.message ?? error));
					this.ex.rocx_failed(id);
				},
			);
		attempt(0);
	}

	/** A stream the engine asks for (`listen!`, the channels' `/rocx/live`): its answer read as it comes,
	 * server-sent events parsed, each told (`rocx_heard`). */
	stream(id, [url, ...headers]) {
		if (/\/rocx\/live(\?|$)/.test(url)) {
			const asked = new URL(url, location.href);
			this.hub.stream = { id, urls: new Set(asked.searchParams.getAll("c")) };
			this.hub.stats.connects++;
		}
		const controller = new AbortController();
		this.streams.set(id, controller);
		// Never through the HTTP cache: Gecko writes an answer it may keep into its cache entry as it
		// comes, and a GET of the same URL waits until that entry is written, which a stream never is.
		// A page whose read and events share their URL (`Api.get_api` and `Api.events_api`) then had
		// its read again wait for good in Firefox, the old answer left on screen.
		const init = { headers: {}, credentials: "same-origin", signal: controller.signal, cache: "no-store" };
		for (let i = 0; i < headers.length; i += 2) init.headers[headers[i]] = headers[i + 1];
		const heard = (kind, status, events, ...fields) => {
			if (!this.streams.has(id)) return;
			this.put(...fields);
			this.ex.rocx_heard(id, kind, status, events ? 1 : 0);
		};
		(async () => {
			let response;
			try {
				response = await fetch(this.based(url), init);
			} catch (error) {
				if (error?.name !== "AbortError") heard(2, 0, false, String(error?.message ?? error));
				return;
			}
			const events = (response.headers.get("content-type") ?? "").startsWith("text/event-stream");
			if (!events) {
				const body = await response.text().catch(() => "");
				heard(0, response.status, false, body);
				heard(2, 0, false, "");
				return;
			}
			heard(0, response.status, true, "");
			const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
			let buffer = "";
			let name = "";
			let data = [];
			try {
				for (;;) {
					const { value, done } = await reader.read();
					if (done) break;
					buffer += value;
					let end;
					while ((end = buffer.search(/\r\n|\r|\n/)) >= 0) {
						const line = buffer.slice(0, end);
						buffer = buffer.slice(end + (buffer.startsWith("\r\n", end) ? 2 : 1));
						if (line === "") {
							if (data.length || name) heard(1, 0, true, name || "message", data.join("\n"));
							name = "";
							data = [];
						} else if (line.startsWith(":")) continue;
						else {
							const colon = line.indexOf(":");
							const field = colon < 0 ? line : line.slice(0, colon);
							const said = colon < 0 ? "" : line.slice(colon + 1).replace(/^ /, "");
							if (field === "event") name = said;
							else if (field === "data") data.push(said);
						}
					}
				}
				heard(2, 0, false, "");
			} catch (error) {
				if (error?.name !== "AbortError") heard(2, 0, false, String(error?.message ?? error));
			}
		})();
	}

	// ---- A navigation's document ----

	/** The focus after a navigation: an `[autofocus]`, the hash's target if
	 * it takes focus, else `<body>`'s start, so the next Tab begins at the top. */
	focused(url) {
		const doc = this.page;
		const auto = doc.body?.querySelector("[autofocus]");
		if (auto) return auto.focus();
		const hash = url.hash ? decodeURIComponent(url.hash.slice(1)) : "";
		const target = hash ? doc.getElementById(hash) : null;
		if (target && target.tabIndex >= 0) return target.focus({ preventScroll: true });
		const body = doc.body;
		if (!body) return;
		const tabindex = body.getAttribute("tabindex");
		body.tabIndex = -1;
		body.focus({ preventScroll: true });
		if (tabindex === null) body.removeAttribute("tabindex");
		else body.setAttribute("tabindex", tabindex);
		const selection = getSelection();
		if (selection && selection.type !== "Range") selection.removeAllRanges();
	}

	/** Says the new page to a screen reader: its title (or its path) in a
	 * live region of the host's at the end of `<body>`, hidden by its style. */
	announce(url) {
		const doc = this.page;
		let announcer = this.announcer;
		if (!announcer?.isConnected) {
			announcer = this.announcer = doc.createElement("div");
			announcer.setAttribute("data-rocx", "");
			announcer.setAttribute("aria-live", "assertive");
			announcer.setAttribute("aria-atomic", "true");
			Object.assign(announcer.style, { position: "absolute", width: "1px", height: "1px", margin: "-1px", padding: "0", border: "0", overflow: "hidden", clip: "rect(0 0 0 0)", clipPath: "inset(50%)", whiteSpace: "nowrap" });
			doc.body.append(announcer);
		}
		announcer.textContent = doc.title || this.unbased(url.pathname);
	}

	/** Whether a navigation's change of page is a View Transition (`<html data-rocx-transitions>`). */
	transitionsWanted() {
		return typeof document.startViewTransition === "function" && document.documentElement.hasAttribute("data-rocx-transitions") && !reducedMotion();
	}

	/** A navigation's document was committed (its answer's batch applied): its `<head>` reconciled,
	 * and its `<NoHydration>` regions put in the page's empty ones. */
	arrived(text) {
		this.stats.arrived = (this.stats.arrived ?? 0) + 1;
		const doc = new DOMParser().parseFromString(text, "text/html");
		this.enhancedFrom(doc);
		if (doc.head && this.page.head) this.reconcileHead(this.page.head, doc.head);
		this.refreshRegions(doc);
		this.watchSight();
	}

	/**
	 * The page's `<img enhanced:src>`s, given what the server wrote for each in the document (D-125):
	 * one a level made in this navigation has its `src` alone. The page
	 * and the document render the same markup, and a photo's copies are made, or not, for every
	 * `<img>` that shows it, so the page's of one `src` and the document's of that `src` with a
	 * `srcset` match one for one, in order. Each gets what its markup doesn't write (the engine's
	 * `rocx_enhanced`: `srcset`, `sizes`, `width`, `height`, as bits).
	 */
	enhancedFrom(doc) {
		const made = new Map();
		for (const image of doc.querySelectorAll("img[srcset]")) {
			const src = image.getAttribute("src");
			if (!made.has(src)) made.set(src, []);
			made.get(src).push(image);
		}
		if (!made.size || !this.ex.rocx_enhanced) return;
		const counted = new Map();
		for (const image of this.page.querySelectorAll("img")) {
			const id = this.ids.get(image);
			const mask = id === undefined ? 0 : this.ex.rocx_enhanced(id);
			if (!mask) continue;
			const src = image.getAttribute("src");
			const at = counted.get(src) ?? 0;
			counted.set(src, at + 1);
			const from = made.get(src)?.[at];
			if (!from) continue;
			["srcset", "sizes", "width", "height"].forEach((name, bit) => {
				const value = from.getAttribute(name);
				if (mask & (1 << bit) && value !== null && image.getAttribute(name) !== value) image.setAttribute(name, value);
			});
		}
	}

	/**
	 * Links that prefetch as they come into sight (`data-rocx-preload="viewport"` on them or above
	 * them), watched: as the app starts and after each navigation, and
	 * those a page adds later. With none on the page, nothing watches.
	 */
	watchSight() {
		this.sight?.disconnect();
		this.added?.disconnect();
		if (typeof IntersectionObserver === "undefined" || typeof document === "undefined" || !document.querySelector('[data-rocx-preload="viewport"]')) return;
		this.sight ??= new IntersectionObserver((entries) => {
			for (const entry of entries) {
				if (!entry.isIntersecting) continue;
				this.sight.unobserve(entry.target);
				const anchor = this.anchorOf(entry.target);
				if (anchor && (anchor.closest("[data-rocx-preload]")?.getAttribute("data-rocx-preload") || "hover") !== "off") this.prefetch(this.unbasedHref(anchor));
			}
		});
		const watch = (root) => {
			const anchors = root.localName === "a" ? [root] : [...(root.querySelectorAll?.("a[href]") ?? [])];
			for (const anchor of anchors) if (anchor.closest("[data-rocx-preload]")?.getAttribute("data-rocx-preload") === "viewport") this.sight.observe(anchor);
		};
		watch(document.documentElement);
		this.added ??= new MutationObserver((records) => {
			for (const record of records) for (const node of record.addedNodes) if (node.nodeType === 1) watch(node);
		});
		this.added.observe(document.body, { childList: true, subtree: true });
	}

	/** The server's `<NoHydration>` regions as the page's document has them now (D-120): after
	 * a result, when one of them read an endpoint as the server
	 * rendered it (`<!--nohydration:read-->`: the browser has no copy of what is inside, so no read
	 * of its runs again). Quietly: one that fails leaves them as they were. */
	async refreshRegionsFromServer() {
		if (!regionsOf(this.page.documentElement).some((range) => range.start.data === "nohydration:read")) return;
		try {
			const { response, text } = await this.pageFor(this.unbased(location.pathname) + location.search, { headers: { accept: "text/html", "x-rocx-navigate": "1" }, credentials: "same-origin" });
			if (!response.ok || !/<script type="module" data-rocx/.test(text)) return;
			this.refreshRegions(new DOMParser().parseFromString(text, "text/html"));
		} catch {}
	}

	/** Each region as `doc` has it: by their order, one that differs
	 * given the document's markup (its scripts inert), its mark (`:read`) the document's. */
	refreshRegions(doc) {
		const live = regionsOf(this.page.documentElement);
		const fetched = regionsOf(doc.documentElement ?? doc);
		if (live.length !== fetched.length) {
			console.warn(`rocx: the page has ${live.length} <NoHydration> regions and its document ${fetched.length}: they are left as they are`);
			return;
		}
		live.forEach((range, at) => {
			const from = fetched[at];
			if (range.start.data !== from.start.data) range.start.data = from.start.data;
			const between = (region) => {
				const nodes = [];
				for (let node = region.start.nextSibling; node && node !== region.end; node = node.nextSibling) nodes.push(node);
				return nodes;
			};
			const now = between(range);
			const then = between(from);
			if (now.length === then.length && now.every((node, i) => node.isEqualNode(then[i]))) return;
			for (const node of now) node.remove();
			for (const node of then) {
				let made;
				if (node.nodeType === 1 && node.localName === "script") {
					made = inertScript();
					for (const { name, value } of node.attributes) made.setAttribute(name, value);
					made.textContent = node.textContent;
				} else {
					made = document.importNode(node, true);
					if (made.nodeType === 1)
						for (const inner of made.querySelectorAll("script")) {
							const inert = inertScript();
							for (const { name, value } of inner.attributes) inert.setAttribute(name, value);
							inert.textContent = inner.textContent;
							inner.replaceWith(inert);
						}
				}
				range.end.parentNode.insertBefore(made, range.end);
			}
		});
	}

	reconcileHead(head, from) {
		// The engine's own nodes (claimed or made, and not let go of) are in it too: patched by the
		// batch already, each matches the document's by its tag, attributes and text (a <title>'s
		// own empty comments aside), and stays the engine's; one that matches none is the engine's
		// to take away.
		const owned = (node) => this.ids.has(node) && this.nodes[this.ids.get(node)] === node;
		const same = (node, other) => node.isEqualNode(other) || (owned(node) && node.nodeName === other.nodeName && node.textContent === other.textContent && node.attributes?.length === other.attributes?.length && [...(node.attributes ?? [])].every(({ name, value }) => other.getAttribute(name) === value));
		const live = [...head.childNodes].filter((node) => !hosts(node));
		const wanted = [...from.childNodes].filter((node) => !hosts(node));
		const kept = new Set();
		const plan = [];
		let at = 0;
		for (const node of wanted) {
			let found = null;
			for (let i = at; i < live.length; i++) {
				if (same(live[i], node)) {
					found = live[i];
					at = i + 1;
					break;
				}
			}
			if (found) kept.add(found);
			plan.push(found ?? node);
		}
		const sheet = (node) => node.nodeType === 1 && node.localName === "link" && /(^|\s)stylesheet(\s|$)/i.test(node.getAttribute("rel") ?? "");
		const going = live.filter((node) => !kept.has(node));
		const coming = [];
		let next = null;
		for (let i = plan.length - 1; i >= 0; i--) {
			const node = plan[i];
			if (kept.has(node)) {
				next = node;
				continue;
			}
			let made;
			if (node.nodeType === 1 && node.localName === "script") {
				made = inertScript();
				for (const { name, value } of node.attributes) made.setAttribute(name, value);
				made.textContent = node.textContent;
			} else made = document.importNode(node, true);
			if (sheet(made)) coming.push(made);
			head.insertBefore(made, next && next.parentNode === head ? next : null);
			next = made;
		}
		const sheets = going.filter(sheet);
		for (const node of going) if (!sheets.includes(node) && !owned(node)) node.remove();
		if (sheets.length) {
			if (!coming.length) for (const node of sheets) node.remove();
			else {
				let left = coming.length;
				const done = () => {
					if (--left === 0) for (const node of sheets) node.remove();
				};
				for (const made of coming) {
					made.addEventListener("load", done, { once: true });
					made.addEventListener("error", done, { once: true });
				}
			}
		}
	}

	// ---- Transitions (D-142) and glides (D-031) ----

	/** An element's transition in (`way` "in": from its hidden style) or out (to it), as
	 * `element.animate` plays it; its animation. */
	play(element, spec, way) {
		// None for someone who asked for less motion, or without `element.animate`;
		// going is coming played backwards (`reverse`), ending hidden.
		if (typeof element?.animate !== "function" || !element.isConnected || reducedMotion()) return null;
		const fixed = {};
		if (spec.origin) fixed.transformOrigin = spec.origin;
		// Inside an <svg>, an origin is the element's own box's, as it is outside one.
		if (element.namespaceURI === SVG) fixed.transformBox = "fill-box";
		const hidden = { ...fixed };
		for (const [name, value] of spec.h) hidden[name.startsWith("--") ? name : camel(name)] = value;
		let animation;
		try {
			animation = element.animate([{ ...hidden, offset: 0 }, { ...fixed, offset: 1 }], {
				duration: spec.ms,
				delay: spec.delay,
				easing: spec.easing || "ease-out",
				direction: way === "out" ? "reverse" : "normal",
				fill: way === "out" ? "forwards" : "backwards",
			});
		} catch {
			// An easing the browser doesn't know: no animation, rather than an error.
			return null;
		}
		// One that flies or scales is no scroll anchor while it plays; one that only fades stays one.
		if (spec.h.some(([name]) => MOVES.test(name))) this.unanchor(element, animation);
		return animation;
	}

	/** A part on its way out: each element's transition out played, the part taken away once all are
	 * over (`rocx_left`). */
	leave(token, outs) {
		const animations = reducedMotion() ? [] : outs.map(([id, spec]) => this.play(this.nodes[id], spec, "out")).filter(Boolean);
		const done = () => this.ex.rocx_left(token);
		if (!animations.length) return queueMicrotask(done);
		Promise.all(animations.map((animation) => animation.finished.catch(() => {}))).then(done);
	}

	/** An element that moved (D-031's FLIP): from where it was to where it is now, as its glide says. */
	/**
	 * A glide (D-031's FLIP): from where the element was (`from`, in `was`, its parent
	 * then) to where it is (`to`), by `translate` (and `scale` from its old size when that changed).
	 * One whose glide would be cut off by the box it lands in, which isn't the one it was in, is lifted
	 * out of what clips it for the glide (`lift`) and clipped as the boxes it leaves and lands in clip
	 * it.
	 */
	glide({ element, spec, from, key, was }, to, clips) {
		if (typeof element.animate !== "function") return;
		const resized = Math.abs(from.width - to.width) >= 0.5 || Math.abs(from.height - to.height) >= 0.5;
		const lifted = this.crosses(element, from, was, clips) ? this.lift(element, to) : null;
		try {
			const animation = element.animate(this.glideFrames(element, from, to, resized, lifted ? { was, clips } : null), { duration: spec.ms ?? 250, delay: spec.delay ?? 0, easing: spec.easing || "ease-out", fill: "backwards" });
			this.glides.set(element, animation);
			this.unanchor(element, animation);
			// Over, or stopped and not followed by another (a batch that stops it to glide it on from where
			// it is sets the next first): no longer gliding.
			const over = () => {
				lifted?.();
				if (this.glides.get(element) === animation) this.glides.delete(element);
			};
			animation.finished.then(over, over);
			this.notify("glide", { node: element, dx: from.left - to.left, dy: from.top - to.top, width: from.width / (to.width || 1), height: from.height / (to.height || 1), key, lifted: Boolean(lifted) });
		} catch {
			// An easing the browser doesn't know: no glide, rather than an error.
			lifted?.();
		}
	}

	/**
	 * An element `animation` moves (a glide, or a transition in or out that translates, scales or
	 * rotates it: `play`'s `MOVES`) is no scroll anchor while it plays (`overflow-anchor: none`): the
	 * browser keeps something that stands still in place as the page changes. Its own
	 * `overflow-anchor` (an inline value, with its priority; a stylesheet's is never touched) is put
	 * back once the last animation moving it is over or stopped, so one that glides as it flies in
	 * anchors again only when both are; a batch that stops a glide to glide on from where the element
	 * is sets the next one first. Gecko measures its anchor with its transform, so a page anchored on
	 * one scrolled, at its next change of layout, by however far the animation had moved it meanwhile:
	 * the site's planner (a refusal dismissed right after it came moved the page and set every card
	 * gliding from up to 240 px off), or a row flying in or out (as far as it had flown). Chromium
	 * leaves transforms out of it.
	 */
	unanchor(element, animation) {
		if (!element.style) return;
		let moving = this.anchors.get(element);
		if (!moving) {
			moving = { own: [element.style.getPropertyValue("overflow-anchor"), element.style.getPropertyPriority("overflow-anchor")], by: new Set() };
			this.anchors.set(element, moving);
			element.style.setProperty("overflow-anchor", "none");
		}
		moving.by.add(animation);
		const over = () => {
			moving.by.delete(animation);
			if (moving.by.size) return;
			this.anchors.delete(element);
			const [value, priority] = moving.own;
			if (value) element.style.setProperty("overflow-anchor", value, priority);
			else element.style.removeProperty("overflow-anchor");
		};
		animation.finished.then(over, over);
	}

	/** A glide's two frames: `translate`, `scale` about the element's
	 * own origin when its size changed, and for one lifted a `clip-path` from what showed of it where
	 * it was to what will show where it lands. */
	glideFrames(element, from, to, resized, lifted) {
		let sx = 1;
		let sy = 1;
		let ox = 0;
		let oy = 0;
		if (resized && to.width > 0 && to.height > 0) {
			sx = from.width / to.width;
			sy = from.height / to.height;
			[ox, oy] = getComputedStyle(element).transformOrigin.split(" ").map((each) => parseFloat(each) || 0);
		}
		const first = { translate: `${from.left - to.left - ox * (1 - sx)}px ${from.top - to.top - oy * (1 - sy)}px` };
		const last = { translate: "0px 0px" };
		if (sx !== 1 || sy !== 1) {
			first.scale = `${sx} ${sy}`;
			last.scale = "1 1";
		}
		if (lifted) {
			const shown = (box, clip, sx, sy) => (clip ? [Math.max(0, clip.top - box.top) / sy, Math.max(0, box.right - clip.right) / sx, Math.max(0, box.bottom - clip.bottom) / sy, Math.max(0, clip.left - box.left) / sx] : [0, 0, 0, 0]);
			const before = shown(from, lifted.was?.isConnected ? this.clipping(lifted.was, lifted.clips)?.rect : null, sx, sy);
			const after = shown(to, this.clipping(element.parentElement, lifted.clips)?.rect, 1, 1);
			if ([...before, ...after].some((inset) => inset > 0)) {
				first.clipPath = `inset(${before.map((inset) => `${inset}px`).join(" ")})`;
				last.clipPath = `inset(${after.map((inset) => `${inset}px`).join(" ")})`;
			}
		}
		return [first, last];
	}

	/** What clips what is in `node`: the boxes that scroll or clip, their
	 * boxes intersected (`rect`), the nearest (`box`); none when nothing does. */
	clipping(node, clips) {
		if (!node || node.nodeType !== 1 || node === this.page.documentElement || node === this.page.body) return null;
		if (clips.has(node)) return clips.get(node);
		const outer = this.clipping(node.parentElement, clips);
		const style = getComputedStyle(node);
		let found = outer;
		if (style.overflowX !== "visible" || style.overflowY !== "visible" || /paint|strict|content/.test(style.contain)) {
			const own = node.getBoundingClientRect();
			const rect = outer ? { left: Math.max(own.left, outer.rect.left), top: Math.max(own.top, outer.rect.top), right: Math.min(own.right, outer.rect.right), bottom: Math.min(own.bottom, outer.rect.bottom) } : own;
			found = { box: node, rect };
		}
		clips.set(node, found);
		return found;
	}

	/** Whether a glide from `from` (in `was`) to where `element` is now would be cut off by a box other
	 * than the one it was in. */
	crosses(element, from, was, clips) {
		if (!(element instanceof HTMLElement)) return false;
		const now = this.clipping(element.parentElement, clips);
		if (!now) return false;
		const { rect } = now;
		if (from.left >= rect.left - 0.5 && from.top >= rect.top - 0.5 && from.right <= rect.right + 0.5 && from.bottom <= rect.bottom + 0.5) return false;
		return !was?.isConnected || this.clipping(was, clips)?.box !== now.box;
	}

	/** Lifts an element out of what clips it for its glide: fixed where it now
	 * is, above the page, a stand-in of its size in its place; in the top layer (a manual popover, its
	 * look kept) where a box around it would hold a fixed element. Answers how to put it back. */
	lift(element, to) {
		const style = getComputedStyle(element);
		const width = element.offsetWidth;
		const height = element.offsetHeight;
		const holder = this.page.createElement(element.localName);
		holder.setAttribute("aria-hidden", "true");
		holder.setAttribute("data-rocx-lifted", "");
		const display = style.display === "inline" ? "inline-block" : style.display;
		holder.style.cssText = `display: ${display}; box-sizing: border-box; width: ${width}px; height: ${height}px; margin: ${style.marginTop} ${style.marginRight} ${style.marginBottom} ${style.marginLeft}; padding: 0; border: 0; flex: none; grid-area: ${style.gridArea}; visibility: hidden; list-style: none`;
		element.before(holder);
		const fixed = { position: "fixed", left: `${to.left}px`, top: `${to.top}px`, right: "auto", bottom: "auto", width: `${width}px`, height: `${height}px`, margin: "0px", "max-width": "none", "max-height": "none", "box-sizing": "border-box", "z-index": "2147483647" };
		const layered = this.holdsFixed(element) && typeof element.showPopover === "function" && !element.hasAttribute("popover");
		if (layered) for (const name of POPOVER_LOOK) fixed[name] = style.getPropertyValue(name);
		const own = Object.keys(fixed).map((name) => [name, element.style.getPropertyValue(name), element.style.getPropertyPriority(name)]);
		for (const [name, value] of Object.entries(fixed)) element.style.setProperty(name, value, "important");
		if (layered) {
			element.setAttribute("popover", "manual");
			element.showPopover();
		} else {
			const seen = element.getBoundingClientRect();
			if (Math.abs(seen.left - to.left) >= 0.5 || Math.abs(seen.top - to.top) >= 0.5) {
				element.style.setProperty("left", `${2 * to.left - seen.left}px`, "important");
				element.style.setProperty("top", `${2 * to.top - seen.top}px`, "important");
			}
		}
		let back = false;
		const putBack = () => {
			if (back) return;
			back = true;
			if (this.liftedOnes.get(element) === putBack) this.liftedOnes.delete(element);
			holder.remove();
			if (layered) {
				if (element.matches(":popover-open")) element.hidePopover();
				element.removeAttribute("popover");
			}
			for (const [name, value, priority] of own) {
				if (value) element.style.setProperty(name, value, priority);
				else element.style.removeProperty(name);
			}
		};
		this.liftedOnes.set(element, putBack);
		return putBack;
	}

	/** Whether a box around `element` makes fixed elements its own. */
	holdsFixed(element) {
		for (let node = element.parentElement; node && node !== this.page.documentElement; node = node.parentElement) {
			const style = getComputedStyle(node);
			if (style.transform !== "none" || (style.translate && style.translate !== "none") || (style.scale && style.scale !== "none") || (style.rotate && style.rotate !== "none") || style.perspective !== "none") return true;
			if (style.filter !== "none" || (style.backdropFilter && style.backdropFilter !== "none")) return true;
			if (/layout|paint|strict|content/.test(style.contain) || (style.containerType && style.containerType !== "normal")) return true;
			if (/transform|perspective|filter|translate|scale|rotate/.test(style.willChange)) return true;
		}
		return false;
	}

	// ---- In Node: the engine's render timed (site/build.mjs) ----

	/**
	 * How long the engine takes to render the app at `path` as a page starting afresh, in µs, with
	 * no DOM (Node: its batches read, not applied), the reads answered by `answers` (a page's answers
	 * script's `[[name, input, answer]]`): each render a fresh instance of `app` over one of `over`
	 * (the app's wasm and the engine's, compiled).
	 * The median of `times` renders. `page`: which of the app's pages the path is, by its number, for
	 * a root that asks (D-226; `pageOf` a page the server rendered), and `chunks`, the compiled
	 * chunks of a split wasm the page loads, instantiated over each instance.
	 */
	static async renderTime(app, { over, path = "/", answers = [], times = 50, page = null, chunks = [] } = {}) {
		const runs = [];
		for (let i = 0; i < times; i++) {
			const engine = new Engine({ base: "/", effects: {} });
			engine.headless = true;
			const imports = { env: engine.imports() };
			engine.ex = (await WebAssembly.instantiate(over, imports)).exports;
			engine.beside((await WebAssembly.instantiate(app, engine.room(app))).exports);
			for (const chunk of chunks) await WebAssembly.instantiate(chunk, { main: engine.main });
			engine.put("http://localhost", path, JSON.stringify(answers), "", page === null ? "" : String(page));
			const started = performance.now();
			engine.ex.rocx_start(0);
			runs.push((performance.now() - started) * 1000);
		}
		return runs.sort((a, b) => a - b)[Math.floor(runs.length / 2)];
	}

	// ---- For the tests ----

	live() {
		return this.ex.rocx_live();
	}

	allocations() {
		return this.ex.rocx_allocations();
	}

	notes() {
		return { kept: this.ex.rocx_notes_kept(), room: this.ex.rocx_notes_room() };
	}

	/** Rows built node by node from now on, as an element is, not copied from a template: the
	 * tests compare the two (D-084). */
	refuseTemplates() {
		this.ex.rocx_refuse_templates?.();
	}
}
