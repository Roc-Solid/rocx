// The bootstrap the server puts before a page's `</body>`
// (`<script type="module" data-rocx src="/rocx/start.js">`): it loads the app's wasm (its Roc), the
// engine's it runs over (rocx-engine: web/host) and the engine's page side (web/engine.js, which `rocx build` puts
// in this file before these lines), hydrates the document the server rendered
// (`Engine.hydrateDocument`), and tells the page, dispatching `rocx:ready` on the document with
// `{ runtime, ms }` (`ms`: how long hydrating took).
//
// Everything is beside this file, so the site may be served under a path of its own: at
// example.github.io/rocx/ this is /rocx/rocx/start.js, the wasm /rocx/rocx/app.wasm, and the base,
// the directory above, /rocx/. The engine asks for the URLs Roc gives (endpoints, fetches, streams)
// under that base, and `Router.location!` takes it off the page's path.
//
// The page's bootstrap names this file with the server's version of the page's own files
// (`start.js?v=…`, D-148), and the wasm is asked for with the same query: a URL that changes with
// its content, so the browser keeps it a year, as it keeps the stylesheet. The engine's wasm is
// `engine.wasm` under `rocx dev`; `rocx build` writes its name here, by its bytes (`engine-<hash>.wasm`),
// so a browser keeps it across the app's deploys.
//
// A page that sets `window.rocxStrict = true` before this runs (the tests do) hydrates strictly: a
// page that isn't what the app renders throws, instead of rendering that part again with a warning,
// and an extension's elements aren't passed over (D-112). So does a browser whose localStorage says
// so: `localStorage.setItem("rocx:strict", "1")`.
import { Engine } from "./engine.js";

const version = new URL(import.meta.url).search;
const wasm = fetch(new URL(`app.wasm${version}`, import.meta.url));
const over = fetch(new URL(`engine.wasm${version}`, import.meta.url));
let chunks = null;
// An app whose wasm is split by page (D-226): app.wasm is main, and the server names the chunks //#split
// this page loads on this script's tag (`data-chunks`, with those of the <Lazy> parts it rendered, //#split
// D-254), on every page of such an app: none for one that loads main alone, as a path no page has //#split
// does (D-253). They are beside this file, each named by its bytes; asked for with main, and //#split
// instantiated over it before the page hydrates. The parts the page may show later, with their //#split
// chunks (`data-parts`), are loaded when one first renders. //#split
const tag = document.querySelector("script[data-rocx][data-chunks]"); //#split
if (tag) chunks = { names: tag.dataset.chunks.split(" ").filter(Boolean), parts: tag.dataset.parts ?? "", url: (name) => new URL(`${name}.wasm`, import.meta.url) }; //#split
let runtime;
try {
	runtime = await Engine.load(wasm, { over, base: new URL("..", import.meta.url).pathname, chunks });
} catch (error) {
	// The page was left while its wasm was on the way: the browser aborted the fetch (Gecko rejects
	// it with an AbortError; no fetch here has a signal of its own). Nothing went wrong, and there
	// is nothing left to start, so this script ends here, saying nothing.
	if (error?.name === "AbortError") await new Promise(() => {});
	// The app's wasm, or one of the page's chunks, couldn't be had: the page stays as the server
	// rendered it, and what went wrong is said (`rocx:error`, as the engine says an error).
	document.dispatchEvent(new CustomEvent("rocx:error", { detail: { kind: "error", message: `rocx: the app's wasm couldn't be loaded: ${error?.message ?? error}` } }));
	throw error;
}
const started = performance.now();
let strict = globalThis.rocxStrict === true;
try {
	strict ||= localStorage.getItem("rocx:strict") === "1";
} catch {}
runtime.hydrateDocument(document, { strict });
document.dispatchEvent(new CustomEvent("rocx:ready", { detail: { runtime, ms: performance.now() - started } }));
