// node fetch-updates.mjs <https://host/updates> <folder>: the newest update of the Android app that a
// deployed Plate serves, copied into <folder> before `just plate-release` adds the next one beside it.
// `rocx build --android --update` reads there what its warnings need (an app that has to be installed
// again), and a phone half way through taking the older update still finds its files. A server with no
// update yet is a first release, not a failure; an answer that isn't what it says it is, is one.
import { createHash } from "node:crypto";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";

const [base, folder] = process.argv.slice(2);
if (!/^https?:\/\//.test(base ?? "") || !folder) {
	console.error("usage: fetch-updates.mjs <https://host/updates> <folder>");
	process.exit(2);
}

/** A file's bytes, or null when it isn't there (a redirect is a server's way to its sign-in page). */
async function get(name) {
	const answer = await fetch(`${base}/${name}`, { redirect: "manual", signal: AbortSignal.timeout(30_000) }).catch((error) => {
		throw new Error(`${base}/${name} didn't answer (${error.cause?.code ?? error.message})`);
	});
	if (answer.status === 200) return Buffer.from(await answer.arrayBuffer());
	if (answer.status === 404 || (answer.status >= 300 && answer.status < 400)) return null;
	throw new Error(`${base}/${name} answered ${answer.status}`);
}

function keep(name, bytes) {
	const file = path.join(folder, name);
	mkdirSync(path.dirname(file), { recursive: true });
	writeFileSync(file, bytes);
}

const newest = await get("android/latest.txt");
if (newest === null) {
	console.error(`No update of the Android app at ${base} yet: this is the first.`);
	process.exit(0);
}
const said = newest.toString("utf8");
const host = said.match(/\bandroid-[0-9a-f]{16}\b/)?.[0];
if (!host) throw new Error(`${base}/android/latest.txt names no host: it isn't rocx's`);
keep("android/latest.txt", newest);
for (const name of [`${host}/latest.txt`, `${host}/css.txt`]) {
	const bytes = await get(name);
	if (bytes !== null) keep(name, bytes);
}
// Each file is named by its hash. The manifest's other long numbers (its signature) name none.
const named = [...new Set(said.match(/\b[0-9a-f]{64}\b/g) ?? [])];
const files = (await Promise.all(named.map(async (hash) => ({ hash, bytes: await get(`files/${hash}`) })))).filter(({ bytes }) => bytes !== null);
for (const { hash, bytes } of files) {
	if (createHash("sha256").update(bytes).digest("hex") !== hash) throw new Error(`${base}/files/${hash} isn't what its name says`);
	keep(`files/${hash}`, bytes);
}
if (files.length === 0) throw new Error(`${base}: the newest update's files aren't there`);
console.error(`The Android app's newest update: ${host}, ${files.length} files.`);
