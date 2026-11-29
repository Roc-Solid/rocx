// The bootstrap the server puts before a page's `</body>`
// (`<script type="module" data-rocx src="/rocx/start.js">`): it loads the app's wasm (rocx-engine
// linked with the app: web/host) and the engine's page side (web/engine.js, which `rocx build` puts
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
// its content, so the browser keeps it a year, as it keeps the stylesheet.
//
// A page that sets `window.rocxStrict = true` before this runs (the tests do) hydrates strictly: a
// page that isn't what the app renders throws, instead of rendering `<body>` again with a warning,
// and an extension's elements aren't passed over (D-112). So does a browser whose localStorage says
// so: `localStorage.setItem("rocx:strict", "1")`.
import { Engine } from "./engine.js";

const version = new URL(import.meta.url).search;
const wasm = fetch(new URL(`app.wasm${version}`, import.meta.url));
const runtime = await Engine.load(wasm, { base: new URL("..", import.meta.url).pathname });
const started = performance.now();
let strict = globalThis.rocxStrict === true;
try {
	strict ||= localStorage.getItem("rocx:strict") === "1";
} catch {}
runtime.hydrateDocument(document, { strict });
document.dispatchEvent(new CustomEvent("rocx:ready", { detail: { runtime, ms: performance.now() - started } }));
