// Puts what the playground spike's pages load into spike/playground/www/: the compiler as wasm,
// its two images, web/engine.js, and the sources (web/platform and the playground's app) with a
// manifest, sources.json, that names each file's path in the compiler's memory. And the
// transpiler's page: transpiler/main.roc with copies of the transpiler's modules (rocx-cli), built
// for wasm32 by the pinned compiler into www/transpiler.wasm.
//
// The two images the compiler links with (the support code's and web/platform's host's) take
// `wasm-ld -r` to make, so the pinned compiler makes them: it builds the app once with an empty
// cache, and the two records it files under prelinked_host are the images, as the cache keeps
// them. Or name a folder that has them (support.rbwu, host.rbwu).
//
//   node spike/playground/prepare.mjs <roc_build_wasm.wasm> [images dir]
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";

const [compiler, imagesArg] = process.argv.slice(2);
if (!compiler) {
	console.error("usage: node prepare.mjs <roc_build_wasm.wasm> [images dir]");
	process.exit(2);
}
const here = dirname(new URL(import.meta.url).pathname);
const repo = resolve(here, "../..");
const www = join(here, "www");
const roc = join(repo, ".tools/roc-active");
const images = imagesArg ?? makeImages();

/** The images the pinned compiler files as it builds the app with an empty cache, in a folder. */
function makeImages() {
	const scratch = mkdtempSync(join(tmpdir(), "rocx-playground-"));
	try {
		execFileSync(roc, ["build", "--target=wasm32", "--opt=dev", `--output=${join(scratch, "app.wasm")}`, join(here, "app/main.roc")], {
			env: { ...process.env, XDG_CACHE_HOME: join(scratch, "cache") },
			stdio: "inherit",
		});
		const found = walk(join(scratch, "cache"), (f) => f.includes("/prelinked_host/")).map((f) => readFileSync(f));
		const records = found.filter((bytes) => bytes.subarray(0, 4).toString("latin1") === "RBWU");
		// The host's image is the one with the engine's exports in it.
		const host = records.find((bytes) => bytes.includes("rocx_start"));
		const support = records.find((bytes) => !bytes.includes("rocx_start"));
		if (records.length !== 2 || !host || !support) throw new Error(`expected two images in the cache, found ${records.length}`);
		const out = join(here, "images");
		mkdirSync(out, { recursive: true });
		writeFileSync(join(out, "host.rbwu"), host);
		writeFileSync(join(out, "support.rbwu"), support);
		return out;
	} finally {
		rmSync(scratch, { recursive: true, force: true });
	}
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

rmSync(join(www, "src"), { recursive: true, force: true });
mkdirSync(join(www, "images"), { recursive: true });
copyFileSync(compiler, join(www, "compiler.wasm"));
copyFileSync(join(images, "support.rbwu"), join(www, "images/support.rbwu"));
copyFileSync(join(images, "host.rbwu"), join(www, "images/host.rbwu"));
copyFileSync(join(repo, "web/engine.js"), join(www, "engine.js"));

const files = [];
for (const file of [
	...walk(join(repo, "web/platform"), (f) => f.endsWith(".roc") || f.endsWith(".wasm")),
	...walk(join(here, "app"), (f) => f.endsWith(".roc")),
]) {
	const rel = relative(repo, file);
	const url = `src/${rel}`;
	mkdirSync(dirname(join(www, url)), { recursive: true });
	copyFileSync(file, join(www, url));
	files.push({ path: `/rocx/${rel}`, url });
}
writeFileSync(
	join(www, "sources.json"),
	JSON.stringify({ main: "/rocx/spike/playground/app/main.roc", page: "/rocx/spike/playground/app/Page.roc", files }, null, 1),
);

// The transpiler is Roc with no effects: these modules import nothing but each other.
for (const name of ["Transpile", "Flow", "Styles", "Getters", "RocLex", "Value", "Text"]) {
	copyFileSync(join(repo, "rocx-cli", `${name}.roc`), join(here, "transpiler", `${name}.roc`));
}
execFileSync(roc, ["build", "--target=wasm32", "--opt=dev", `--output=${join(www, "transpiler.wasm")}`, join(here, "transpiler/main.roc")], { stdio: "inherit" });
console.log(`${files.length} files and transpiler.wasm in ${www}`);
