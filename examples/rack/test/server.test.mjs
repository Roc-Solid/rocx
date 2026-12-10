// Rack's server with no browser, given static files of another build: its wasm's manifest
// (rocx/pages.txt, D-226) has no line for any page's number. Each page's document still says the
// wasm is split, with no chunks (`data-chunks=""`, D-253), and the server says once on its log why
// the page's own code won't be there.
//
//   node --test 'examples/rack/test/*.test.mjs'
import { test } from "node:test";
import assert from "node:assert/strict";
import { cpSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { startServer } from "../../../packages/testing/index.mjs";
import { built } from "./app.mjs";

test("static files of another build: a page whose number the manifest has no line for names no chunks, and the server says so once", async () => {
	const { server, statics } = await built();
	const dir = mkdtempSync(join(tmpdir(), "rack-manifest-"));
	try {
		cpSync(statics[0], dir, { recursive: true });
		writeFileSync(join(dir, "rocx", "pages.txt"), "");
		const app = await startServer(server, { statics: [dir] });
		try {
			for (const path of ["/", "/games", "/"]) {
				const html = await (await fetch(`${app.url}${path}`)).text();
				assert.match(html, /<script type="module" data-rocx[^>]* data-page="\d+" data-chunks="" src=/, path);
			}
			const said = () => app.logs().filter((line) => /manifest \(rocx\/pages\.txt\) has no line for this page's number/.test(line.msg ?? ""));
			for (const end = Date.now() + 2000; said().length === 0 && Date.now() < end; ) await new Promise((resolve) => setTimeout(resolve, 20));
			assert.equal(said().length, 1, app.said());
			assert.equal(said()[0].path, "/");
		} finally {
			await app.stop();
		}
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
