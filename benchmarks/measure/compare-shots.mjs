#!/usr/bin/env node
// Two folders of screenshots compared picture by picture (the same file names): how many pixels
// differ, and where, as a third picture with the differences in red over a faded copy of the first.
// For shots.mjs's pictures: the same pages taken on two trees in the same browser (master's
// runtime.js against the engine in the browser), where any difference is one the page shows.
//
//   node benchmarks/measure/compare-shots.mjs <expected dir> <actual dir> [--out <dir>] [--only chromium-,gecko-] [--tolerance 16]
//   just measure compare-shots <expected dir> <actual dir>
//
// A pixel differs when any of its channels is more than --tolerance apart (16 of 255 by default, so
// text's antialiasing on another run doesn't count). Pictures of other sizes are listed as such.
// Prints a table and writes the difference pictures (--out; build/shots-diff by default), only for
// the pictures that differ. Done in headless Chromium's canvas: Node has no PNG decoder.
import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { launch } from "../../web/test/browser.mjs";
import { here, option } from "./common.mjs";

const argv = process.argv.slice(2);
const [expectedDir, actualDir] = argv.filter((arg, at) => !arg.startsWith("--") && !argv[at - 1]?.startsWith("--")).map((dir) => resolve(dir));
if (!expectedDir || !actualDir) throw new Error("usage: compare-shots.mjs <expected dir> <actual dir> [--out dir] [--only prefix,…] [--tolerance n]");
const out = option(argv, "out", join(here, "build", "shots-diff"));
const only = option(argv, "only", null)?.split(",");
const tolerance = Number(option(argv, "tolerance", 16));

const names = readdirSync(expectedDir)
	.filter((name) => name.endsWith(".png") && existsSync(join(actualDir, name)))
	.filter((name) => !only || only.some((prefix) => name.startsWith(prefix)))
	.sort();
if (names.length === 0) throw new Error(`no pictures by the same name in ${expectedDir} and ${actualDir}`);

const COMPARE = (a, b, tolerance) => `(async () => {
	const load = (src) => new Promise((resolve, reject) => { const image = new Image(); image.onload = () => resolve(image); image.onerror = reject; image.src = src; });
	const [a, b] = await Promise.all([load(${JSON.stringify(a)}), load(${JSON.stringify(b)})]);
	if (a.width !== b.width || a.height !== b.height) return { size: [a.width, a.height, b.width, b.height] };
	const pixels = (image) => { const canvas = new OffscreenCanvas(image.width, image.height); const context = canvas.getContext("2d"); context.drawImage(image, 0, 0); return context.getImageData(0, 0, image.width, image.height); };
	const pa = pixels(a), pb = pixels(b);
	const canvas = new OffscreenCanvas(a.width, a.height);
	const context = canvas.getContext("2d");
	const shown = context.createImageData(a.width, a.height);
	let differ = 0, top = a.height, bottom = -1;
	for (let i = 0; i < pa.data.length; i += 4) {
		const far = Math.abs(pa.data[i] - pb.data[i]) > ${tolerance} || Math.abs(pa.data[i + 1] - pb.data[i + 1]) > ${tolerance} || Math.abs(pa.data[i + 2] - pb.data[i + 2]) > ${tolerance};
		if (far) {
			differ++;
			const y = Math.floor(i / 4 / a.width);
			top = Math.min(top, y); bottom = Math.max(bottom, y);
			shown.data.set([255, 0, 0, 255], i);
		} else {
			const grey = (pa.data[i] + pa.data[i + 1] + pa.data[i + 2]) / 3;
			shown.data.set([255 - (255 - grey) / 4, 255 - (255 - grey) / 4, 255 - (255 - grey) / 4, 255], i);
		}
	}
	let picture = null;
	if (differ) {
		context.putImageData(shown, 0, 0);
		const blob = await canvas.convertToBlob({ type: "image/png" });
		const bytes = new Uint8Array(await blob.arrayBuffer());
		let text = "";
		for (let at = 0; at < bytes.length; at += 0x8000) text += String.fromCharCode(...bytes.subarray(at, at + 0x8000));
		picture = btoa(text);
	}
	return { differ, total: pa.data.length / 4, rows: differ ? [top, bottom] : null, picture };
})()`;

const dataUrl = (file) => `data:image/png;base64,${readFileSync(file).toString("base64")}`;
mkdirSync(out, { recursive: true });
const browser = await launch();
const rows = [];
try {
	const tab = await browser.page();
	await tab.goto("about:blank");
	for (const name of names) {
		const result = await tab.eval(COMPARE(dataUrl(join(expectedDir, name)), dataUrl(join(actualDir, name)), tolerance));
		if (result.size) {
			rows.push({ name, size: result.size });
			continue;
		}
		if (result.picture) writeFileSync(join(out, name), Buffer.from(result.picture, "base64"));
		rows.push({ name, differ: result.differ, total: result.total, rows: result.rows });
	}
} finally {
	await browser.close();
}

const lines = [`Screenshots compared: ${expectedDir} (expected) against ${actualDir}; a pixel differs past ${tolerance} of 255 in a channel.`, "", "| Picture | Pixels that differ | Rows (in pixels) |", "|---|---|---|"];
for (const row of rows) {
	if (row.size) lines.push(`| ${row.name} | another size: ${row.size[0]}x${row.size[1]} against ${row.size[2]}x${row.size[3]} | |`);
	else lines.push(`| ${row.name} | ${row.differ === 0 ? "none" : `${row.differ} (${((row.differ / row.total) * 100).toFixed(2)}%)`} | ${row.rows ? `${row.rows[0]} to ${row.rows[1]}` : ""} |`);
}
if (rows.some((row) => row.differ)) lines.push("", `The differences in red: ${out}`);
console.log(lines.join("\n"));
writeFileSync(join(out, "report.md"), `${lines.join("\n")}\n`);
