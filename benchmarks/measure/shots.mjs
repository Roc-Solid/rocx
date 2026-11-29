#!/usr/bin/env node
// The same pages of hello, tasks, board and journal on each front end, as
// build/shots/<target>-<app>-<page>.png (or `--out`): in the browser (Chromium and Gecko, headless, a
// phone's viewport: 412 by 915 at twice the pixels, light), on Android (the emulator) and on iOS (the
// simulator). Each app built to deploy (common.mjs's `built`, in `--tree`: this one by default), its
// server started on port 8744 (ROCX_MEASURE_PORTS + 4) with a fresh SQLite file, and every target shown the same pages of it,
// in the order given here, nobody signed in (a phone's cookie jar starts empty too).
//
//   node benchmarks/measure/shots.mjs                               Chromium and Gecko, every app
//   node benchmarks/measure/shots.mjs --targets android --android-serial emulator-5560
//   node benchmarks/measure/shots.mjs --targets ios --ios-device <udid> --apps hello
//   node benchmarks/measure/shots.mjs --tree master --targets chromium,gecko,android,ios
//   just measure shots [args]
//
// Android: an emulator already running (`emulator -avd Medium_Phone_API_37.0 -read-only -port 5560`;
// one another session started isn't to be used or stopped: name yours with --android-serial). Each
// app's APK is built by the tree's native/android/build.sh with the server's origin as the emulator
// sees the Mac (http://10.0.2.2:8744), installed, opened at each page (the activity's `path` extra),
// taken by `adb exec-out screencap`, and uninstalled at the end.
//
// iOS: a booted simulator (--ios-device; the first booted one otherwise), and the tree's native/ios
// (the iOS workstream's): build.sh <app> --origin http://127.0.0.1:8744 makes
// native/ios/build/<app>/<Name>.app, and run.sh installs it, opens it at each page (`--path`) and
// takes the simulator's screenshot at its `pause:<page>` step.
//
// What a page needs settles before it is taken: in a browser, start.js's `rocx:ready` and a moment;
// on a phone, `--phone-wait` ms (5000) after it opens.
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { spawn } from "node:child_process";
import http from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { launch, launchGecko } from "../../web/test/browser.mjs";
import { built, option, root, run, tree } from "./common.mjs";

const argv = process.argv.slice(2);
const targets = option(argv, "targets", "chromium,gecko").split(",");
const source = tree(option(argv, "tree", root));
const shotsDir = option(argv, "out", join(here, "build", "shots"));
const phoneWait = Number(option(argv, "phone-wait", 5000));
// ROCX_MEASURE_PORTS moves the range (8740 by default: this is 8744).
const PORT = Number(process.env.ROCX_MEASURE_PORTS ?? 8740) + 4;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** The pages taken of each app: [name, path]. */
const SHOTS = {
	hello: [["home", "/"]],
	tasks: [
		["lists", "/"],
		["list", "/lists/1"],
	],
	board: [["join", "/join"]],
	journal: [
		["home", "/en"],
		["post", "/en/posts/night-trains"],
	],
};
const names = option(argv, "apps", Object.keys(SHOTS).join(",")).split(",");
const APPS = { hello: "examples/hello", tasks: "examples/tasks", board: "examples/board", journal: "examples/journal" };

/** The app's server, started from its deploy build on PORT in a scratch directory (its own SQLite file). */
async function startServer(build, app) {
	const cwd = mkdtempSync(join(tmpdir(), "rocx-shots-"));
	// An app's own static files beside the build's (the journal's images and styles).
	const own = join(source.dir, APPS[app], "static");
	const args = ["--port", String(PORT), ...build.serverArgs, ...(existsSync(own) ? ["--static", own] : [])];
	const log = [];
	const child = spawn(build.server, args, { cwd, stdio: ["ignore", "pipe", "pipe"] });
	child.stdout.on("data", (chunk) => log.push(String(chunk)));
	child.stderr.on("data", (chunk) => log.push(String(chunk)));
	let exited = null;
	child.on("exit", (code) => (exited = code));
	child.on("error", (error) => (exited = error.message));
	for (let tries = 0; ; tries++) {
		if (exited !== null || tries > 300) throw new Error(`${app}'s server didn't start (${exited}): ${log.join("").slice(-2000)}`);
		const up = await new Promise((resolve) => http.get(`http://127.0.0.1:${PORT}/`, (response) => (response.resume(), resolve(true))).on("error", () => resolve(false)));
		if (up) break;
		await sleep(100);
	}
	return {
		async stop() {
			child.kill();
			await new Promise((resolve) => (exited !== null ? resolve() : child.on("exit", resolve)));
			rmSync(cwd, { recursive: true, force: true });
		},
	};
}

const file = (target, app, page) => join(shotsDir, `${target}-${app}-${page}.png`);

/** In a browser: each page opened in a tab of a phone's size, taken once start.js says it is ready. */
async function browserShots(target, app) {
	// Light in both (Gecko headless follows the machine's dark mode; Chromium's shell is light).
	const browser = target === "gecko" ? await launchGecko(undefined, { prefs: { "layout.css.prefers-color-scheme.content-override": 1 } }) : await launch();
	try {
		for (const [page, path] of SHOTS[app]) {
			const tab = await browser.page();
			await tab.beforeEachDocument?.(`document.addEventListener("rocx:ready", () => (window.ready = true));`);
			if (target === "gecko") await tab.bidi("browsingContext.setViewport", { context: tab.context, viewport: { width: 412, height: 915 }, devicePixelRatio: 2 });
			else await tab.send("Emulation.setDeviceMetricsOverride", { width: 412, height: 915, deviceScaleFactor: 2, mobile: true });
			await tab.goto(`http://127.0.0.1:${PORT}${path}`);
			await tab.wait("window.ready === true", 15000).catch(() => console.log(`  ${target} ${app} ${page}: no rocx:ready in 15 s (taken as it is)`));
			await sleep(800);
			const png = target === "gecko" ? Buffer.from((await tab.bidi("browsingContext.captureScreenshot", { context: tab.context, origin: "viewport" })).data, "base64") : Buffer.from((await tab.send("Page.captureScreenshot", { format: "png" })).data, "base64");
			writeFileSync(file(target, app, page), png);
			console.log(`  ${file(target, app, page)}${tab.errors?.length ? ` (the page threw: ${tab.errors.join(" | ").slice(0, 300)})` : ""}`);
			await tab.close?.();
		}
	} finally {
		await browser.close();
	}
}

const adb = () => join(process.env.ANDROID_HOME ?? join(process.env.HOME, "Library", "Android", "sdk"), "platform-tools", "adb");

/** On Android's emulator: the app's APK built with the server's origin, opened at each page, taken. */
async function androidShots(app) {
	const devices = run(adb(), ["devices"]).split("\n").slice(1).filter((line) => /\tdevice$/.test(line)).map((line) => line.split("\t")[0]);
	const serial = option(argv, "android-serial", devices.length === 1 ? devices[0] : null);
	if (!serial || !devices.includes(serial)) throw new Error(`no emulator to use (attached: ${devices.join(", ") || "none"}): start one with -read-only and name it with --android-serial`);
	const said = run(join(source.dir, "native", "android", "build.sh"), [join(source.dir, APPS[app]), "--origin", `http://10.0.2.2:${PORT}`], { cwd: source.dir });
	const apk = said.trim().split("\n").at(-1).trim();
	const pkg = `dev.rocx.example.${app.replace(/[^a-zA-Z0-9]/g, "").toLowerCase()}`;
	const a = (...args) => run(adb(), ["-s", serial, ...args]);
	a("install", "-r", apk);
	try {
		for (const [page, path] of SHOTS[app]) {
			a("shell", "am", "force-stop", pkg);
			a("shell", "am", "start", "-W", "-n", `${pkg}/dev.rocx.phone.RocxActivity`, "--es", "origin", `http://10.0.2.2:${PORT}`, "--es", "path", path);
			await sleep(phoneWait);
			const png = spawnSync(adb(), ["-s", serial, "exec-out", "screencap", "-p"], { maxBuffer: 1 << 28 }).stdout;
			writeFileSync(file("android", app, page), png);
			console.log(`  ${file("android", app, page)}`);
		}
	} finally {
		spawnSync(adb(), ["-s", serial, "shell", "am", "force-stop", pkg]);
		spawnSync(adb(), ["-s", serial, "uninstall", pkg]);
	}
}

/** On iOS's simulator: the iOS workstream's native/ios build.sh and run.sh. */
async function iosShots(app) {
	const ios = join(source.dir, "native", "ios");
	if (!existsSync(join(ios, "run.sh"))) throw new Error(`no native/ios/run.sh in ${source.dir} (the iOS workstream's; run with --tree on a tree that has it)`);
	const booted = run("xcrun", ["simctl", "list", "devices", "booted"]).match(/\(([0-9A-F-]{36})\) \(Booted\)/g)?.map((each) => each.slice(1, 37)) ?? [];
	const udid = option(argv, "ios-device", booted[0] ?? null);
	if (!udid) throw new Error("no booted simulator (boot one of your own: xcrun simctl boot <udid>)");
	const origin = `http://127.0.0.1:${PORT}`;
	run(join(ios, "build.sh"), [join(source.dir, APPS[app]), "--origin", origin], { cwd: source.dir });
	const bundleDir = join(ios, "build", app);
	const bundle = readdirSync(bundleDir).find((name) => name.endsWith(".app"));
	if (!bundle) throw new Error(`no .app in ${bundleDir}`);
	for (const [page, path] of SHOTS[app]) {
		run(join(ios, "run.sh"), [udid, join(bundleDir, bundle), origin, shotsDir, `ios-${app}`, `wait:${phoneWait} pause:${page}`, "--path", path], { cwd: source.dir });
		console.log(`  ${file("ios", app, page)}`);
	}
}

mkdirSync(shotsDir, { recursive: true });
const failures = [];
for (const app of names) {
	if (!SHOTS[app]) throw new Error(`no app ${app} (apps: ${Object.keys(SHOTS).join(", ")})`);
	console.log(`${app}: building in ${source.label}`);
	const build = built(source, { name: app, dir: APPS[app] });
	const server = await startServer(build, app);
	try {
		for (const target of targets) {
			try {
				if (target === "chromium" || target === "gecko") await browserShots(target, app);
				else if (target === "android") await androidShots(app);
				else if (target === "ios") await iosShots(app);
				else throw new Error(`no target ${target} (chromium, gecko, android, ios)`);
			} catch (error) {
				failures.push(`${target} ${app}: ${error.message.split("\n")[0]}`);
				console.log(`  ${target} ${app} failed: ${error.message.split("\n").slice(0, 3).join(" ")}`);
			}
		}
	} finally {
		await server.stop();
	}
}
if (failures.length) console.log(`\nnot taken:\n${failures.map((each) => `- ${each}`).join("\n")}`);
process.exit(failures.length ? 1 : 0);
