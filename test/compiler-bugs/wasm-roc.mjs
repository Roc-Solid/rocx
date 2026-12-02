// `roc check` with the Roc compiler built as wasm (the fork's `zig build build-wasm-compiler`:
// src/build_wasm), for the repros of bugs that show only on a 32-bit compiler host, which that
// build is. The file's folder is given to the compiler in memory, every .roc file in it.
//
//   node test/compiler-bugs/wasm-roc.mjs <roc_build_wasm.wasm> check <file.roc>
//
// It prints the compiler's log and exits as `roc check` does (0, or 1 for errors); a compiler that
// stops on a trap prints the log, then `trap: <message>`, and exits 3.
import { readFileSync, readdirSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";

const [wasmPath, command, file] = process.argv.slice(2);
if (!wasmPath || command !== "check" || !file) {
	console.error("usage: node wasm-roc.mjs <roc_build_wasm.wasm> check <file.roc>");
	process.exit(2);
}
const { instance } = await WebAssembly.instantiate(readFileSync(wasmPath), {
	env: new Proxy({}, { get: (_, name) => () => { throw new Error(`the compiler called the missing import ${String(name)}`); } }),
});
const x = instance.exports;
const put = (bytes) => {
	const ptr = x.rocb_alloc(bytes.length);
	new Uint8Array(x.memory.buffer, ptr, bytes.length).set(bytes);
	return ptr;
};
const text = (s) => new TextEncoder().encode(s);
const dir = dirname(resolve(file));
for (const name of readdirSync(dir).filter((n) => n.endsWith(".roc"))) {
	const path = text(`/repro/${name}`);
	const data = readFileSync(join(dir, name));
	if (x.rocb_add_file(put(path), path.length, put(data), data.length) !== 0) throw new Error(`rocb_add_file ${name}`);
}
const main = text(`/repro/${basename(file)}`);
const log = () => new TextDecoder().decode(new Uint8Array(x.memory.buffer, x.rocb_log_ptr(), x.rocb_log_len()));
let status;
try {
	status = x.rocb_check(put(main), main.length);
} catch (error) {
	process.stdout.write(log());
	console.log(`trap: ${error.message}`);
	process.exit(3);
}
process.stdout.write(log());
if (status === 0) console.log(`No errors found for ${basename(file)}`);
process.exit(status === 0 ? 0 : 1);
