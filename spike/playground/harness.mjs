// Runs the Roc compiler built as a wasm module (the fork's src/build_wasm, `zig build
// build-wasm-compiler`) in Node: hands it a Roc Solid app's browser copy and web/platform from
// memory, builds the app's wasm, and says how long that took and how much memory it used.
//
//   node spike/playground/harness.mjs <roc_build_wasm.wasm> <images dir> <app dir> [out.wasm] [runs]
//
// <images dir> holds support.rbwu and host.rbwu, the images a native `roc build` of the same
// platform filed in its cache (prelinked_host). <app dir> is a browser copy (`rocx generate
// --client`), whose main.roc names web/platform four folders up, as rocx writes it.
import { readFileSync, readdirSync, statSync, writeFileSync } from "node:fs";
import { join, relative, resolve } from "node:path";

const [compilerPath, imagesDir, appDir, outPath, runsArg] = process.argv.slice(2);
if (!compilerPath || !imagesDir || !appDir) {
	console.error("usage: node harness.mjs <roc_build_wasm.wasm> <images dir> <app dir> [out.wasm] [runs]");
	process.exit(2);
}
const runs = Number(runsArg ?? 3);
const repo = resolve(new URL("../..", import.meta.url).pathname);

const t0 = performance.now();
const bytes = readFileSync(compilerPath);
const module = await WebAssembly.compile(bytes);
const t1 = performance.now();
const instance = await WebAssembly.instantiate(module, {
	env: new Proxy({}, {
		get: (_, name) => (...args) => {
			throw new Error(`the compiler called the missing import ${String(name)}(${args.join(", ")})`);
		},
	}),
});
const t2 = performance.now();
const x = instance.exports;
const memory = x.memory;
const encoder = new TextEncoder();
const decoder = new TextDecoder();

function put(data) {
	const ptr = x.rocb_alloc(data.length);
	if (!ptr) throw new Error("rocb_alloc failed");
	new Uint8Array(memory.buffer, ptr, data.length).set(data);
	return ptr;
}
function addFile(path, data) {
	const p = encoder.encode(path);
	const pp = put(p);
	const dp = put(data);
	if (x.rocb_add_file(pp, p.length, dp, data.length) !== 0) throw new Error(`rocb_add_file ${path}`);
	x.rocb_free(pp, p.length);
	x.rocb_free(dp, data.length);
}
function walk(dir, keep) {
	const out = [];
	for (const name of readdirSync(dir)) {
		const full = join(dir, name);
		if (statSync(full).isDirectory()) out.push(...walk(full, keep));
		else if (keep(full)) out.push(full);
	}
	return out;
}

// The sources, at the same paths under /rocx as in this repository, so the app's
// "../../../../web/platform/main.roc" names the platform.
let fileCount = 0;
let sourceBytes = 0;
const sources = [
	...walk(join(repo, "web/platform"), (f) => f.endsWith(".roc") || f.endsWith(".wasm")),
	...walk(resolve(appDir), (f) => f.endsWith(".roc")),
];
for (const file of sources) {
	const data = readFileSync(file);
	addFile("/rocx/" + relative(repo, file), data);
	fileCount += 1;
	sourceBytes += data.length;
}
for (const [kind, name] of [[0, "support.rbwu"], [1, "host.rbwu"]]) {
	const data = readFileSync(join(imagesDir, name));
	const ptr = put(data);
	if (x.rocb_set_image(kind, ptr, data.length) !== 0) throw new Error(`rocb_set_image ${name}`);
	x.rocb_free(ptr, data.length);
}
const t3 = performance.now();

// ROCB_TRACE=1 writes each filesystem call the compiler makes to its log.
if (process.env.ROCB_TRACE) x.rocb_trace(1);
const main = encoder.encode("/rocx/" + relative(repo, join(resolve(appDir), "main.roc")));
const mp = put(main);
const times = [];
let output = null;
for (let i = 0; i < runs; i++) {
	const s = performance.now();
	let status;
	try {
		status = x.rocb_build(mp, main.length);
	} catch (error) {
		console.error(decoder.decode(new Uint8Array(memory.buffer, x.rocb_log_ptr(), x.rocb_log_len())).slice(-6000));
		throw error;
	}
	times.push(performance.now() - s);
	const log = decoder.decode(new Uint8Array(memory.buffer, x.rocb_log_ptr(), x.rocb_log_len()));
	if (status !== 0) {
		console.error(log);
		console.error(`build ${i + 1} failed`);
		process.exit(1);
	}
	if (i === 0 && log.trim()) console.log(log.trim());
	output = new Uint8Array(memory.buffer, x.rocb_output_ptr(), x.rocb_output_len()).slice();
}
if (outPath) writeFileSync(outPath, output);

const mb = (n) => (n / 1024 / 1024).toFixed(1) + " MB";
console.log(JSON.stringify({
	compiler: { bytes: bytes.length, compile_ms: Math.round(t1 - t0), instantiate_ms: Math.round(t2 - t1) },
	inputs: { files: fileCount, bytes: sourceBytes, load_ms: Math.round(t3 - t2) },
	builds_ms: times.map(Math.round),
	output_bytes: output.length,
	wasm_memory: mb(memory.buffer.byteLength),
}, null, 1));
