// The compiler, in a worker so the page stays live while it builds: the Roc compiler as a wasm
// module (the fork's src/build_wasm), given web/platform and the app from memory.
//
// Messages in: { type: "build", main, files: [{ path, bytes }] }. The first one also loads the
// compiler and its two images. Out: { type: "built", wasm, ms, log } or { type: "failed", log }.
let compiler = null;
let loaded = null;

async function load() {
	const started = performance.now();
	const [module, support, host] = await Promise.all([
		WebAssembly.compileStreaming(fetch("compiler.wasm")),
		fetch("images/support.rbwu").then((r) => r.arrayBuffer()),
		fetch("images/host.rbwu").then((r) => r.arrayBuffer()),
	]);
	const compiled = performance.now();
	const instance = await WebAssembly.instantiate(module, {
		env: new Proxy({}, { get: (_, name) => () => { throw new Error(`the compiler called the missing import ${String(name)}`); } }),
	});
	compiler = instance.exports;
	setImage(0, new Uint8Array(support));
	setImage(1, new Uint8Array(host));
	return { download_and_compile_ms: Math.round(compiled - started), instantiate_ms: Math.round(performance.now() - compiled) };
}

function put(bytes) {
	const ptr = compiler.rocb_alloc(bytes.length);
	if (!ptr) throw new Error("the compiler is out of memory");
	new Uint8Array(compiler.memory.buffer, ptr, bytes.length).set(bytes);
	return ptr;
}

function setImage(kind, bytes) {
	const ptr = put(bytes);
	if (compiler.rocb_set_image(kind, ptr, bytes.length) !== 0) throw new Error(`rocb_set_image(${kind})`);
	compiler.rocb_free(ptr, bytes.length);
}

function addFile(path, bytes) {
	const p = new TextEncoder().encode(path);
	const pp = put(p);
	const dp = put(bytes);
	if (compiler.rocb_add_file(pp, p.length, dp, bytes.length) !== 0) throw new Error(`rocb_add_file(${path})`);
	compiler.rocb_free(pp, p.length);
	compiler.rocb_free(dp, bytes.length);
}

onmessage = async ({ data }) => {
	if (data.type !== "build") return;
	try {
		loaded ??= await load();
		for (const file of data.files) addFile(file.path, file.bytes);
		const main = new TextEncoder().encode(data.main);
		const mp = put(main);
		const started = performance.now();
		const status = compiler.rocb_build(mp, main.length);
		const ms = performance.now() - started;
		compiler.rocb_free(mp, main.length);
		const log = new TextDecoder().decode(new Uint8Array(compiler.memory.buffer, compiler.rocb_log_ptr(), compiler.rocb_log_len()));
		if (status !== 0) {
			postMessage({ type: "failed", log, ms });
			return;
		}
		const wasm = new Uint8Array(compiler.memory.buffer, compiler.rocb_output_ptr(), compiler.rocb_output_len()).slice();
		postMessage({ type: "built", wasm, ms, log, loaded, memory: compiler.memory.buffer.byteLength }, [wasm.buffer]);
	} catch (error) {
		postMessage({ type: "failed", log: String(error?.stack ?? error) });
	}
};
