// The docs' playground's compiler (element.js starts it): the Roc compiler built as wasm (the fork's
// src/build_wasm, `compiler.wasm` here), given web/platform's sources and the playground's main.roc
// once (sources.json names each one's path in the compiler's memory), then App.roc for each build.
// It builds `--target=wasm32 --opt=dev` as `rocx dev` does, and links with the two images beside it.
//
// In: { type: "build", id, roc }. Out: { type: "built", id, wasm, ms }, { type: "failed", id, log,
// trapped }, or { type: "missing", id } when this copy of the docs has no compiler; and, while the
// compiler downloads, { type: "progress", loaded, total } (bytes, as they arrive uncompressed:
// `total` is the size sources.json says, as a compressed response's length is its compressed one).
let compiler = null;
let loading = null;
let manifest = null;

const encoder = new TextEncoder();

async function load() {
	const answer = await fetch("sources.json");
	if (!answer.ok) return false;
	manifest = await answer.json();
	const [module, support, host, ...files] = await Promise.all([
		compileCounting(fetch("compiler.wasm"), manifest.compiler_bytes),
		fetch("images/support.rbwu").then((r) => r.arrayBuffer()),
		fetch("images/host.rbwu").then((r) => r.arrayBuffer()),
		...manifest.files.map((file) => fetch(file.url).then((r) => r.arrayBuffer())),
	]);
	compiler = (await WebAssembly.instantiate(module, {})).exports;
	image(0, new Uint8Array(support));
	image(1, new Uint8Array(host));
	manifest.files.forEach((file, index) => add(file.path, new Uint8Array(files[index])));
	add(manifest.main, encoder.encode(manifest.main_text));
	return true;
}

/** The compiler, compiled as it downloads (`compileStreaming`), its bytes counted on their way. */
async function compileCounting(fetching, total) {
	const response = await fetching;
	let loaded = 0;
	let told = 0;
	const tell = () => {
		told = performance.now();
		postMessage({ type: "progress", loaded, total: Math.max(total, loaded) });
	};
	const counted = response.body.pipeThrough(
		new TransformStream({
			transform(chunk, controller) {
				loaded += chunk.byteLength;
				if (performance.now() - told > 50) tell();
				controller.enqueue(chunk);
			},
			flush: tell,
		}),
	);
	return WebAssembly.compileStreaming(new Response(counted, { headers: { "content-type": "application/wasm" } }));
}

/** `bytes` in a buffer the compiler allocates; the caller frees it. */
function put(bytes) {
	const ptr = compiler.rocb_alloc(bytes.length);
	if (!ptr) throw new Error("the compiler is out of memory");
	new Uint8Array(compiler.memory.buffer, ptr, bytes.length).set(bytes);
	return ptr;
}

function image(kind, bytes) {
	const ptr = put(bytes);
	compiler.rocb_set_image(kind, ptr, bytes.length);
	compiler.rocb_free(ptr, bytes.length);
}

function add(path, bytes) {
	const p = encoder.encode(path);
	const pp = put(p);
	const dp = put(bytes);
	compiler.rocb_add_file(pp, p.length, dp, bytes.length);
	compiler.rocb_free(pp, p.length);
	compiler.rocb_free(dp, bytes.length);
}

const log = () => new TextDecoder().decode(new Uint8Array(compiler.memory.buffer, compiler.rocb_log_ptr(), compiler.rocb_log_len()));

onmessage = async ({ data }) => {
	if (data.type !== "build") return;
	loading ??= load();
	if (!(await loading)) {
		postMessage({ type: "missing", id: data.id });
		return;
	}
	add(manifest.app, encoder.encode(data.roc));
	const main = encoder.encode(manifest.main);
	const mp = put(main);
	const started = performance.now();
	let status;
	try {
		status = compiler.rocb_build(mp, main.length);
	} catch (error) {
		// A trap leaves the compiler's memory as it was mid-build: start again from nothing.
		postMessage({ type: "failed", id: data.id, log: `${log()}\n${error.message}`, trapped: true });
		compiler = null;
		loading = null;
		return;
	}
	const ms = performance.now() - started;
	compiler.rocb_free(mp, main.length);
	if (status !== 0) {
		postMessage({ type: "failed", id: data.id, log: log(), trapped: false });
		return;
	}
	const wasm = new Uint8Array(compiler.memory.buffer, compiler.rocb_output_ptr(), compiler.rocb_output_len()).slice();
	postMessage({ type: "built", id: data.id, wasm, ms }, [wasm.buffer]);
};
