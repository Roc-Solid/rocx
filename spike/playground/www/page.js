// The playground spike's page: sends the source to the compiler in the worker, then runs the
// wasm it makes with rocx's engine (web/engine.js), mounted into the preview from nothing.
//
// window.__playground holds each build's outcome, for spike/playground/browser.mjs.
import { Engine } from "./engine.js";

const $ = (id) => document.getElementById(id);
const manifest = await (await fetch("sources.json")).json();
const worker = new Worker("worker.js");
const results = [];
window.__playground = results;

const files = [];
for (const file of manifest.files) {
	const response = await fetch(file.url);
	files.push({ path: file.path, bytes: new Uint8Array(await response.arrayBuffer()) });
}
$("source").value = new TextDecoder().decode(files.find((file) => file.path === manifest.page).bytes);
let sent = false;

function build() {
	$("status").textContent = "Building…";
	$("build").disabled = true;
	const started = performance.now();
	const page = { path: manifest.page, bytes: new TextEncoder().encode($("source").value) };
	// The first build sends every file; later ones only the page.
	worker.postMessage({ type: "build", main: manifest.main, files: sent ? [page] : [...files.filter((f) => f.path !== manifest.page), page] });
	sent = true;
	worker.onmessage = async ({ data }) => {
		$("build").disabled = false;
		$("log").textContent = data.log ?? "";
		if (data.type === "failed") {
			$("status").textContent = "Failed";
			results.push({ ok: false, log: data.log });
			return;
		}
		const runtime = await Engine.load(data.wasm, { base: "/" });
		$("preview").replaceChildren();
		runtime.mount($("preview"));
		const total = performance.now() - started;
		$("status").textContent = `Built in ${Math.round(data.ms)} ms`;
		const result = { ok: true, build_ms: Math.round(data.ms), total_ms: Math.round(total), wasm_bytes: data.wasm.byteLength, memory_bytes: data.memory, loaded: data.loaded };
		results.push(result);
		$("timings").textContent = JSON.stringify(results, null, 1);
	};
}

$("build").addEventListener("click", build);
build();
