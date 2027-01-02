// `rocx build --android`, `rocx build --ios` and `rocx dev --android` (D-265), with stand-ins for the Android SDK, the NDK,
// Java, Kotlin, Xcode and cargo (test/phones/): what each tool is asked, and what the APK and the
// bundle hold. The app's code is generated and its Roc compiled for the phones for real. It says
// nothing of the real tools taking what they are given: that is a build with them (native/README.md).
// Needs the toolchain (`just setup`), zip and unzip.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { copyFileSync, cpSync, existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { dirname, join } from "node:path";
import { makeRelease } from "./release.mjs";
import { buildHost, nativeTarget, roc, rocxBinary, root, webEngine } from "./repo.mjs";
import { stand } from "./phones/stand.mjs";

const has = (command, flag) => spawnSync(command, [flag], { stdio: "ignore" }).error === undefined;
let compiler = null;
try {
	compiler = roc();
} catch {}
const skip = (!compiler && "no roc (run `just setup`, or set ROC)") || (!(has("zip", "-v") && has("unzip", "-v")) && "no zip or unzip");
const mac = process.platform === "darwin" && process.arch === "arm64";

let s;
let rocx;
before(() => {
	if (skip) return;
	rocx = rocxBinary();
	s = stand();
});
after(() => s?.remove());

const build = (args, env) => s.run(rocx, ["build", s.app, ...args], env);

test("rocx build --android: an APK of the app, its Kotlin's parts made once", { skip, timeout: 10 * 60 * 1000 }, () => {
	const built = build(["--android", "--opt", "dev", "--label", "Tom & Jo"]);
	assert.equal(built.status, 0, built.said);
	const apk = join(s.app, "Acme App.apk");
	const files = s.unzip(apk);
	const styles = Object.keys(files).filter((name) => /^assets\/rocx\/(styles|theme)-\w+\.css\.rcss$/.test(name));
	assert.equal(styles.length, 2, Object.keys(files).join(" "));
	// The app's stylesheets, in the order its layout links them (D-281).
	assert.match(files["assets/rocx/sheets.txt"], /^\/rocx\/styles-[0-9a-f]{16}\.css\t\n\/theme-[0-9a-f]{16}\.css\t\n$/);
	assert.deepEqual(Object.keys(files).filter((name) => !styles.includes(name)).sort(), ["AndroidManifest.xml", "assets/rocx/app.wasm", "assets/rocx/sheets.txt", "classes.dex", "classes2.dex", "classes3.dex", "lib/arm64-v8a/librocx.so"]);
	assert.deepEqual([files["classes.dex"], files["classes2.dex"], files["classes3.dex"]], ["dex of shell.jar", "dex of verifier.jar", "dex of kotlin-stdlib.jar"]);
	// The app's Roc, a WebAssembly module (D-267), stored as it is.
	assert.match(files["assets/rocx/app.wasm"], /^\0asm/);
	const [linked] = built.named("aapt2").filter((each) => each.args[0] === "link");
	assert.equal(linked.args[linked.args.indexOf("-0") + 1], ".wasm");
	const manifest = files["AndroidManifest.xml"];
	assert.match(manifest, /package="dev\.rocx\.example\.acmeapp"/);
	assert.match(manifest, /android:label="Tom &amp; Jo"/);
	assert.match(manifest, /rocx\.origin" android:value="http:\/\/10\.0\.2\.2:8080"/);
	assert.match(manifest, /rocx\.handoff" android:value="\/auth\/app"/);
	assert.doesNotMatch(manifest.replace(/<!--[\s\S]*?-->/g, ""), /@[A-Z_]+@|rocx-dev|rocx\.dev"/);
	assert.match(built.stderr, /rocx run 'Acme App\/Acme App\.apk'/);
	assert.match(built.stderr, /SHA-1 AA:BB:CC/);
	assert.match(built.stderr, /! phone: routes\/\+page\.rocx: float: ignored/);
	if (mac) assert.match(built.stderr, /! phone: <canvas>: not on the phones yet: ignored/);
	const [host] = built.named("cargo").filter((each) => each.args.includes("rocx-android"));
	assert.equal(host.env.CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER, s.at("ndk/toolchains/llvm/prebuilt/this/bin/aarch64-linux-android29-clang"));
	// The newest build-tools, by their version, not by their text.
	assert.ok(built.named("java").every((each) => !each.args.join(" ").includes("build-tools/9.0.0")));
	assert.equal(existsSync(s.at("home/.android/debug.keystore")), true);

	const again = build(["--android", "--opt", "dev", "--host-only"]);
	assert.equal(again.status, 0, again.said);
	assert.deepEqual([again.named("kotlinc").length, again.named("java").length, again.named("keytool").length], [0, 1, 1], "only the APK is signed again");
	assert.doesNotMatch(again.stderr, /app modules/);
});

test("rocx build --android: the app's settings, its Kotlin, Google's sheet, --trust and --shrink", { skip, timeout: 10 * 60 * 1000 }, () => {
	s.put("Acme App/mobile.properties", "# Acme's\nid = dev.acme.app\nlabel = Acme\nversion = 1.2.0\norigin=https://app.acme.example/\ngoogle=/auth/google\n");
	s.put("Acme App/android/Upload.kt", 'package dev.acme.app\n\nobject Upload : ElementHalf("image-upload") {\n}\n');
	s.put("Acme App/android/pages/Confirm.kt", "package dev.acme.app.pages\n\nobject Confirm : PageHalf() {\n}\n");
	const out = s.at("out.apk");
	const built = build(["--android", "--opt", "dev", "--host-only", "--trust", s.at("ca.pem"), "--out", out]);
	assert.equal(built.status, 0, built.said);
	const files = s.unzip(out);
	assert.match(files["AndroidManifest.xml"], /package="dev\.acme\.app"[\s\S]*label="Acme"[\s\S]*https:\/\/app\.acme\.example[\s\S]*rocx\.google" android:value="\/auth\/google"/);
	// Its version, and a build's own number, which only grows (D-272).
	assert.match(files["AndroidManifest.xml"], /versionCode="\d{8}"\s+android:versionName="1\.2\.0"/);
	assert.match(files["assets/rocx/trust.pem"], /BEGIN CERTIFICATE/);
	assert.deepEqual(Object.keys(files).filter((name) => name.endsWith(".dex")).map((name) => files[name]).sort(), ["dex of apphalves.jar", "dex of google.jar", "dex of kotlin-stdlib.jar", "dex of shell.jar", "dex of verifier.jar"]);
	const list = readFileSync(join(s.app, "build/apk/halves-gen/AppHalves.kt"), "utf8");
	assert.match(list, /^package dev\.rocx\.apphalves\n/);
	assert.match(list, /elements: List<ElementHalf> = listOf\(dev\.acme\.app\.Upload\)/);
	assert.match(list, /pages: List<PageHalf> = listOf\(dev\.acme\.app\.pages\.Confirm\)/);
	assert.match(built.stderr, /the server lists dev\.acme\.app:\/auth\/app\/back/);

	// Signed with Android's debug key, until the app has a release key: then with that, which is gone
	// from the disk once it signed, or didn't.
	const signs = (ran) => ran.named("java").find((each) => each.args.includes("sign")).args;
	assert.ok(signs(built).includes(s.at("home/.android/debug.keystore")));
	const key = { ROCX_ANDROID_KEYSTORE: Buffer.from("a keystore").toString("base64"), ROCX_ANDROID_KEYSTORE_PASSWORD: "hush" };
	const kept = join(s.app, "build/apk/release.keystore");
	const released = build(["--android", "--opt", "dev", "--host-only", "--out", out], key);
	assert.equal(released.status, 0, released.said);
	assert.equal(signs(released)[signs(released).indexOf("--ks") + 1], kept);
	assert.match(released.stderr, /version 1\.2\.0, signed by the app's release key/);
	assert.doesNotMatch(released.said + JSON.stringify(released.tools.map((each) => each.args)), /hush/);
	assert.ok(!existsSync(kept));
	assert.equal(build(["--android", "--opt", "dev", "--host-only", "--out", out], { ...key, PHONES_FAIL: "java" }).status, 1);
	assert.ok(!existsSync(kept));
	const lost = build(["--android", "--opt", "dev", "--host-only", "--out", out], { ...key, ROCX_ANDROID_KEYSTORE_PASSWORD: "" });
	assert.match(lost.stderr, /ROCX_ANDROID_KEYSTORE has no password/);

	// Its icon (D-276): the picture and what cuts it to the launcher's shape, linked in; one
	// a store would refuse stops the build before anything is built.
	const png = (width, height) => {
		const bytes = Buffer.alloc(64);
		Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82]).copy(bytes);
		bytes.writeUInt32BE(width, 16);
		bytes.writeUInt32BE(height, 20);
		return bytes;
	};
	assert.doesNotMatch(files["AndroidManifest.xml"], /android:icon/);
	const settings = readFileSync(join(s.app, "mobile.properties"), "utf8");
	s.put("Acme App/mobile.properties", `${settings}icon=icon.png\n`);
	writeFileSync(join(s.app, "icon.png"), png(1024, 1024));
	const pictured = build(["--android", "--opt", "dev", "--host-only", "--out", out]);
	assert.equal(pictured.status, 0, pictured.said);
	assert.match(s.unzip(out)["AndroidManifest.xml"], /android:icon="@mipmap\/launcher"/);
	const res = join(s.app, "build/apk/res");
	assert.deepEqual(readFileSync(join(res, "mipmap-xxxhdpi/picture.png")), png(1024, 1024));
	assert.match(readFileSync(join(res, "mipmap-anydpi/launcher.xml"), "utf8"), /<adaptive-icon /);
	assert.ok(pictured.named("aapt2").find((each) => each.args[0] === "link").args.includes(`${res}.zip`));
	for (const [bytes, why] of [[png(1024, 512), /a square of 512 pixels at least .*not 1024×512/], [png(192, 192), /not 192×192/], ["<svg/>", /an icon is a PNG/], [null, /no such file/]]) {
		if (bytes === null) rmSync(join(s.app, "icon.png"));
		else writeFileSync(join(s.app, "icon.png"), bytes);
		const refused = build(["--android", "--opt", "dev", "--host-only", "--out", out]);
		assert.equal(refused.status, 1);
		assert.match(refused.stderr, why);
		assert.equal(refused.named("cargo").length, 0, "nothing is built first");
	}
	s.put("Acme App/mobile.properties", settings);

	const shrunk = build(["--android", "--opt", "dev", "--host-only", "--shrink", "--google", "", "--handoff", "", "--no-server", "--out", out]);
	assert.equal(shrunk.status, 0, shrunk.said);
	const less = s.unzip(out);
	assert.deepEqual(Object.keys(less).filter((name) => name.endsWith(".dex")).map((name) => less[name]), ["one dex"]);
	assert.match(less["AndroidManifest.xml"], /rocx\.origin" android:value="none"[\s\S]*rocx\.handoff" android:value=""[\s\S]*rocx\.google" android:value=""/);
	assert.ok(!("assets/rocx/trust.pem" in less));
	assert.doesNotMatch(shrunk.stderr, /signing in|signs in/);
});

test("rocx build --android --updates and --update: where the app finds its updates, and one of them", { skip, timeout: 10 * 60 * 1000 }, () => {
	const out = s.at("updated.apk");
	const apk = ["--android", "--opt", "dev", "--host-only", "--updates", "/updates/", "--out", out];
	const keyless = build(apk);
	assert.equal(keyless.status, 1);
	assert.match(keyless.stderr, /ROCX_UPDATES_KEY=a-new-key/);
	assert.ok(!existsSync(out));

	s.put("Acme App/.env", "ROCX_UPDATES_KEY=k1\n");
	const built = build(apk);
	assert.equal(built.status, 0, built.said);
	assert.doesNotMatch(built.stderr, /nothing says its server/);
	const said = s.unzip(out)["AndroidManifest.xml"].match(/rocx\.updates" android:value="([^"]*)"/)[1];
	assert.match(said, /^\/updates public-of-k1 android-[0-9a-f]{16} \d{10}$/);
	const host = said.split(" ")[2];

	// The update is for the host the APK has, as the app it is, in the app's static files.
	const update = build(["--android", "--update", "--opt", "dev", "--host-only"], { ANDROID_HOME: s.at("none"), KOTLINC: s.at("none") });
	assert.equal(update.status, 0, update.said);
	const [key, , into, id, on, number, version, ...files] = readFileSync(join(s.app, "static/updates", host, "latest.txt"), "utf8").trim().split("\n");
	assert.deepEqual([key, id, on, version], ["k1", "dev.acme.app", host, "1.2.0"]);
	assert.match(into, /static\/updates$/);
	assert.ok(Number(number) >= Number(said.split(" ")[3]));
	assert.match(files.map((file) => file.split("/").at(-1)).join(" "), /^app\.wasm sheets\.txt styles-\w+\.css\.rcss theme-\w+\.css\.rcss$/);

	// The first says nothing of the apps before it; a later one, what of its CSS they ignore (D-275).
	assert.doesNotMatch(update.stderr, /installed so far|newer than/);
	const later = build(["--android", "--update", "--opt", "dev", "--host-only"]);
	assert.equal(later.status, 0, later.said);
	assert.match(later.stderr, /phone: routes\/\+page\.rocx: newer than first/);
	assert.doesNotMatch(later.stderr, /installed so far/);

	// A newer compiler reaches the installed apps (D-296), until what an app shares with its host lies
	// in memory another way, which the platform's glue says. One that can't be read is said, not passed over.
	const hostWith = (name) => {
		const made = build(["--android", "--update", "--opt", "dev", "--host-only", "--out", s.at(name)]);
		assert.equal(made.status, 0, made.said);
		return readdirSync(s.at(name)).filter((each) => each.startsWith("android-"));
	};
	const active = s.at("rocx/.tools/roc-active");
	const real = realpathSync(active);
	rmSync(active);
	writeFileSync(active, `#!/bin/sh\n[ "$1" = version ] && echo "Roc compiler version newer" && exit\nexec "${real}" "$@"\n`, { mode: 0o755 });
	assert.deepEqual(hostWith("newer-compiler"), [host]);
	rmSync(active);
	symlinkSync(real, active);
	const engine = s.at("rocx/engine");
	const glue = join(engine, "src/roc_platform_abi.rs");
	rmSync(engine);
	cpSync(join(root, "engine"), engine, { recursive: true, filter: (from) => !/\/target$/.test(from) });
	const written = readFileSync(glue, "utf8");
	writeFileSync(glue, `${written}// Str: another layout\n`);
	const [laid] = hostWith("other-glue");
	assert.match(laid, /^android-[0-9a-f]{16}$/);
	assert.notEqual(laid, host);
	rmSync(glue);
	const unread = build(["--android", "--update", "--opt", "dev", "--host-only", "--out", s.at("no-glue")]);
	assert.equal(unread.status, 1, unread.said);
	assert.match(unread.stderr, /what an update needs of the app is read from .*roc_platform_abi\.rs, which can't be read/);
	rmSync(engine, { recursive: true });
	symlinkSync(join(root, "engine"), engine);

	// Other Kotlin in android/ is another host: an update can't bring it, which is said once.
	s.put("Acme App/android/Upload.kt", 'package dev.acme.app\n\nobject Upload : ElementHalf("image-upload") {\n\t// changed\n}\n');
	const other = build(["--android", "--update", "--opt", "dev", "--host-only", "--out", s.at("other")]);
	assert.equal(other.status, 0, other.said);
	assert.deepEqual(readdirSync(s.at("other")).filter((name) => name === host), []);
	const moved = () => build(["--android", "--update", "--opt", "dev", "--host-only"]);
	assert.match(moved().stderr, /apps installed so far can't take this update[\s\S]*publish a new APK/);
	assert.doesNotMatch(moved().stderr, /installed so far/);

	// With nothing that says its server, the app asks this machine's: said, for an app that takes updates.
	const settings = readFileSync(join(s.app, "mobile.properties"), "utf8");
	s.put("Acme App/mobile.properties", settings.replace(/origin=.*/, "updates=/updates"));
	const local = build(["--android", "--opt", "dev", "--host-only", "--out", out]);
	assert.equal(local.status, 0, local.said);
	assert.match(local.stderr, /nothing says its server: it asks rocx dev's at http:\/\/10\.0\.2\.2:8080/);
	s.put("Acme App/mobile.properties", settings.replace("origin", "orgin"));
	const misspelt = build(["--android", "--host-only"]);
	assert.equal(misspelt.status, 1);
	assert.match(misspelt.stderr, /mobile\.properties:5: no setting is called orgin/);
	s.put("Acme App/mobile.properties", settings);

	for (const [args, why] of [
		[["--updates", "/updates", "--no-server"], /the app's server's, and it has none/],
		[["--updates", "files.acme.example"], /isn't where updates are/],
	]) {
		const refused = build(["--android", "--host-only", ...args]);
		assert.equal(refused.status, 1);
		assert.match(refused.stderr, why);
	}
});

test("rocx build --android --aab: the APK's parts as an app bundle, for Google Play", { skip, timeout: 10 * 60 * 1000 }, () => {
	const key = { ROCX_ANDROID_KEYSTORE: Buffer.from("a keystore").toString("base64"), ROCX_ANDROID_KEYSTORE_PASSWORD: "hush" };
	const bundle = join(s.app, "Acme App.aab");
	const built = build(["--android", "--aab", "--opt", "dev", "--trust", s.at("ca.pem")], key);
	assert.equal(built.status, 0, built.said);
	const files = s.unzip(bundle);
	const names = Object.keys(files).sort();
	const styles = names.filter((name) => /^base\/assets\/rocx\/(styles|theme)-\w+\.css\.rcss$/.test(name));
	assert.equal(styles.length, 2, names.join(" "));
	assert.deepEqual(names.filter((name) => !styles.includes(name) && !/\/dex\/classes\d\.dex$/.test(name)), ["BundleConfig.pb", "base/assets.pb", "base/assets/rocx/app.wasm", "base/assets/rocx/sheets.txt", "base/assets/rocx/trust.pem", "base/dex/classes.dex", "base/lib/arm64-v8a/librocx.so", "base/manifest/AndroidManifest.xml", "base/native.pb"]);
	assert.equal(files["base/dex/classes.dex"], "dex of shell.jar");
	assert.match(files["base/manifest/AndroidManifest.xml"], /package="dev\.acme\.app"/);
	assert.match(files["BundleConfig.pb"], /1\.18\.3[\s\S]*assets\/rocx\/\*\.wasm/);
	assert.ok(built.named("aapt2").find((each) => each.args[0] === "link").args.includes("--proto-format"));
	assert.deepEqual([built.named("zipalign").length, built.named("java").filter((each) => each.args.includes("sign")).length], [0, 0], "Play aligns and signs the APKs");

	// Signed with the only key of the app's keystore, which is gone from the disk after; its password is said nowhere.
	const [signs] = built.named("jarsigner");
	assert.equal(signs.args.at(-1), "acme");
	assert.equal(signs.args[signs.args.indexOf("-keystore") + 1], join(s.app, "build/apk/release.keystore"));
	assert.ok(!existsSync(join(s.app, "build/apk/release.keystore")));
	assert.doesNotMatch(built.said + JSON.stringify(built.tools.map((each) => each.args)), /hush/);
	assert.match(built.stderr, /signed by its upload key \(SHA-1 AA:BB:CC\)/);
	assert.doesNotMatch(built.stderr, /debug key|rocx run/);

	const before = readFileSync(bundle);
	const several = build(["--android", "--aab", "--opt", "dev", "--host-only"], { ...key, PHONES_KEYS: "Alias name: acme\nAlias name: other" });
	assert.equal(several.status, 1);
	assert.match(several.stderr, /ROCX_ANDROID_KEYSTORE has 2 keys/);
	assert.deepEqual(readFileSync(bundle), before);
	const debug = build(["--android", "--aab", "--opt", "dev", "--host-only", "--out", s.at("debug.aab")]);
	assert.equal(debug.status, 0, debug.said);
	assert.match(debug.stderr, /debug key, which Google Play refuses/);
	assert.equal(debug.named("jarsigner")[0].args.at(-1), "androiddebugkey");

	const run = s.run(rocx, ["run", bundle]);
	assert.equal(run.status, 1);
	assert.match(run.stderr, /an app bundle, for Google Play/);
	rmSync(bundle);
});

test("the settings' old file is refused, by a build and by rocx check, saying where they are now", { skip, timeout: 60 * 1000 }, () => {
	s.put("Acme App/android/app.properties", "id=dev.acme.old\n");
	s.put("Acme App/main.roc", readFileSync(join(root, "examples/hello/main.roc"), "utf8"));
	for (const args of [["build", s.app, "--android"], ["build", s.app, "--ios"], ["check", s.app]]) {
		const ran = s.run(rocx, args);
		assert.equal(ran.status, 1, ran.said);
		assert.match(ran.said, /git mv android\/app\.properties mobile\.properties/);
	}
	for (const file of ["android/app.properties", "main.roc"]) rmSync(join(s.app, file));
});

test("rocx build --ios: a signed bundle for the simulator", { skip, timeout: 10 * 60 * 1000 }, () => {
	const built = build(["--ios", "--opt", "dev", "--no-server", "--trust", s.at("ca.pem")]);
	assert.equal(built.status, 0, built.said);
	const bundle = join(s.app, "Acme.app");
	assert.deepEqual(readdirSync(bundle).sort(), ["Acme", "Info.plist", "rocx"]);
	assert.equal(spawnSync(join(bundle, "Acme"), { encoding: "utf8" }).stdout, "ios\n", "the executable runs");
	const plist = readFileSync(join(bundle, "Info.plist"), "utf8");
	// mobile.properties' (D-269), as Android's; the server is --no-server's, over the file's.
	assert.match(plist, /<string>dev\.acme\.app<\/string>/);
	assert.match(plist, /<string>Acme<\/string>/);
	assert.match(plist, /ShortVersionString<\/key>\s*<string>1\.2\.0<[\s\S]*BundleVersion<\/key>\s*<string>\d{8}</);
	assert.match(plist, /<string>none<\/string>/);
	const inside = readdirSync(join(bundle, "rocx")).sort();
	assert.match(inside.join(" "), /^app\.wasm sheets\.txt styles-\w+\.css\.rcss theme-\w+\.css\.rcss trust\.pem$/);
	const [shell] = built.named("cargo").filter((each) => each.args.includes("rocx-ios"));
	assert.deepEqual(shell.args, ["build", "--target", "aarch64-apple-ios-sim", "-p", "rocx-ios"], "Rust's debug build at --opt dev");
	assert.deepEqual(shell.env, { IPHONEOS_DEPLOYMENT_TARGET: "17.0", SDKROOT: "/stand/iPhoneSimulator.sdk" });

	// Again over its own bundle, and never over a folder that isn't one.
	const again = build(["--ios", "--host-only"]);
	assert.equal(again.status, 0, again.said);
	assert.ok(again.named("cargo").some((each) => each.args.includes("rocx-ios") && each.args.includes("--release")));
	mkdirSync(s.at("mine"));
	writeFileSync(s.at("mine/notes.txt"), "keep");
	const refused = build(["--ios", "--host-only", "--out", s.at("mine")]);
	assert.equal(refused.status, 1);
	assert.match(refused.stderr, /isn't an app's bundle/);
	assert.equal(readFileSync(s.at("mine/notes.txt"), "utf8"), "keep");
});

test("a phone's build that can't be made says why, and leaves the last one", { skip, timeout: 10 * 60 * 1000 }, () => {
	const apk = join(s.app, "Acme App.apk");
	const before = readFileSync(apk);
	const failed = build(["--android", "--opt", "dev", "--host-only"], { PHONES_FAIL: "zipalign" });
	assert.equal(failed.status, 1);
	assert.match(failed.stderr, /✗ APK, signed[\s\S]*zipalign: refused by the test/);
	assert.deepEqual(readFileSync(apk), before);
	for (const [args, env, said] of [
		[["--android"], { ANDROID_HOME: s.at("none") }, /no Android build-tools in .*none/],
		[["--android"], { ANDROID_NDK: s.at("none"), ANDROID_HOME: s.at("sdk") }, /no Android NDK \(set ANDROID_NDK/],
		[["--android"], { JAVA_HOME: s.at("none") }, /no Java in .*none/],
		[["--android"], { KOTLINC: s.at("none") }, /no Kotlin compiler at .*none/],
		[["--android", "--id", "acme"], {}, /"acme" isn't an application id/],
		[["--android", "--trust", join(s.app, "routes/+page.rocx")], {}, /not a PEM file of certificates/],
		[["--ios"], { PHONES_FAIL: "xcrun" }, /needs a Mac with Xcode/],
	]) {
		const ran = build(args, env);
		assert.equal(ran.status, 1, `${args.join(" ")}: ${ran.said}`);
		assert.match(ran.stderr, said);
		assert.equal(ran.named("cargo").length, 0, "nothing is built first");
	}
});

test("rocx run: what was built, installed and opened on the device there is", { skip, timeout: 60 * 1000 }, () => {
	s.put("runs/app.apk", "an apk");
	s.put("runs/App.app/Info.plist", "a plist");
	const apk = s.at("runs/app.apk");
	const bundle = s.at("runs/App.app");
	const run = (args, env) => s.run(rocx, ["run", ...args], env);

	const android = run([apk, "--origin", "http://10.0.2.2:9000/", "--path", "/a?b=1&c=it's", "--", "--ez", "shown", "true"]);
	assert.equal(android.status, 0, android.said);
	const shell = ["-s", "emulator-5554", "shell"];
	assert.deepEqual(android.named("adb").map((each) => each.args), [
		["devices"],
		["-s", "emulator-5554", "install", "-r", apk],
		[...shell, "am", "force-stop", "dev.rocx.example.acmeapp"],
		// The phone's shell reads the words again: the path is quoted for it.
		[...shell, "am", "start", "-W", "-n", "dev.rocx.example.acmeapp/dev.rocx.phone.RocxActivity", "--es", "origin", "http://10.0.2.2:9000", "--es", "path", "'/a?b=1&c=it'\\''s'", "--ez", "shown", "true"],
	]);

	const ios = run([s.at("runs"), "--ios", "--device", "iPhone 17", "--path", "/login", "--", "--steps", "wait:1 dump"]);
	assert.equal(ios.status, 0, ios.said);
	assert.deepEqual(ios.named("xcrun").map((each) => each.args.slice(1)), [
		["list", "devices", "booted"],
		["terminate", "0A1B-2C", "dev.rocx.example.acmeapp"],
		["install", "0A1B-2C", bundle],
		["launch", "0A1B-2C", "dev.rocx.example.acmeapp", "--path", "/login", "--steps", "wait:1 dump"],
	]);

	const two = { PHONES_DEVICES: "List of devices attached\nemulator-5554\tdevice\nR5CT\tdevice" };
	assert.equal(run([apk], { ...two, ANDROID_SERIAL: "R5CT" }).named("adb")[1].args[1], "R5CT");
	for (const [args, env, said] of [
		[[s.at("runs")], {}, /which one\? rocx run \S*App\.app, or rocx run \S*app\.apk/],
		[[s.at("home")], {}, /no phone's app in home: rocx build --android or rocx build --ios makes one first/],
		[[s.at("none.apk")], {}, /there is no none\.apk/],
		[[apk], two, /say which with --device: emulator-5554, R5CT/],
		[[apk], { PHONES_DEVICES: "List of devices attached\nR5CT\tunauthorized" }, /no emulator or phone/],
		[[bundle], { PHONES_DEVICES: "" }, /no simulator is booted/],
		[[bundle], { PHONES_FAIL: "xcrun" }, /a Mac with Xcode/],
		[[apk], { ANDROID_HOME: s.at("none") }, /no adb at/],
		[[apk], { PHONES_INSTALL: "Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: x]" }, /signed with another key[\s\S]*uninstall dev\.rocx\.example\.acmeapp/],
		[[apk], { PHONES_START: "Error type 3\nError: Activity class does not exist." }, /am start failed:[\s\S]*does not exist/],
	]) {
		const ran = run(args, env);
		assert.equal(ran.status, 1, `${args.join(" ")}: ${ran.said}`);
		assert.match(ran.stderr, said);
		assert.ok(!ran.tools.some((each) => each.args.includes("uninstall")), "nothing is taken off the phone");
	}
});

/** `rocx dev --android` of the app in `dir`, until the dev client is open: what `check` finds then. */
async function devAndroid(program, dir, more, check) {
	const port = await new Promise((resolve) => {
		const probe = createServer().listen(0, "127.0.0.1", () => {
			const { port } = probe.address();
			probe.close(() => resolve(port));
		});
	});
	writeFileSync(s.env.PHONES_LOG, "");
	const { DATABASE_URL: _postgres, ...env } = { ...s.env, ...more };
	const dev = spawn(program, ["dev", dir, "--port", String(port), "--android"], { cwd: dir, env, stdio: ["ignore", "pipe", "pipe"], detached: true });
	let said = "";
	dev.stdout.on("data", (chunk) => (said += chunk));
	dev.stderr.on("data", (chunk) => (said += chunk));
	const ended = new Promise((resolve) => dev.on("exit", resolve));
	try {
		const deadline = Date.now() + 5 * 60 * 1000;
		while (!said.includes("the dev client is open at")) {
			assert.ok(Date.now() < deadline && dev.exitCode === null, said);
			await new Promise((resolve) => setTimeout(resolve, 50));
		}
		// The server starts beside the dev client: its first answer may come a moment later.
		let latest;
		while (!latest) {
			assert.ok(Date.now() < deadline && dev.exitCode === null, said);
			latest = await fetch(`http://127.0.0.1:${port}/rocx/android/latest.json`).then((answer) => (answer.ok ? answer.json() : undefined), () => undefined);
			if (!latest) await new Promise((resolve) => setTimeout(resolve, 50));
		}
		assert.match(latest.file, /^app-\d+\.wasm$/);
		await check({ port, latest, said });
	} finally {
		process.kill(-dev.pid, "SIGINT");
		await ended;
	}
}

test("rocx dev --android: the dev client built, installed and opened, with the app's Kotlin served beside the build", { skip, timeout: 15 * 60 * 1000 }, async () => {
	// The hosts, with the real cargo: rocx dev finds them built.
	buildHost();
	webEngine();
	s.put("Acme App/android/Upload.kt", 'package dev.acme.app\n\nobject Upload : ElementHalf("image-upload") {\n}\n');
	await devAndroid(rocx, s.app, {}, async ({ port, latest }) => {
		const client = s.unzip(s.at("rocx/native/android/build/dev-client/rocx-dev.apk"));
		assert.deepEqual(Object.keys(client).sort(), ["AndroidManifest.xml", "classes.dex", "classes2.dex", "classes3.dex", "lib/arm64-v8a/librocx.so"]);
		assert.match(client["AndroidManifest.xml"], /rocx\.dev" android:value="true"/);
		assert.match(client["AndroidManifest.xml"], /package="dev\.rocx\.devclient"[\s\S]*android:scheme="rocx-dev" android:host="connect"/);
		assert.ok(s.tools().some((each) => each.name === "adb" && each.args[0] === "install"));
		assert.match(latest.halves, /^halves-\w+\.dex$/);
		assert.equal(await (await fetch(`http://127.0.0.1:${port}/rocx/android/${latest.halves}`)).text(), "dex of devhalves.jar");
		assert.match(readFileSync(join(s.app, "build/android/halves-gen/DevHalves.kt"), "utf8"), /^package dev\.rocx\.devhalves\n[\s\S]*listOf\(dev\.acme\.app\.Upload\)/);
	});
});

// An installed version (D-277) has the phones' half built: as release/hosts.sh asks rocx for it and
// release/pack.sh lays it out. Nothing of a clone's is there to build it with.
test("an installed rocx: an APK, an update and the dev client with no Rust and no NDK, and kotlinc for the app's own Kotlin alone", { skip, timeout: 15 * 60 * 1000 }, async () => {
	buildHost();
	webEngine();
	const installed = makeRelease(s.at("installed"), "2026.12.27", {
		more(dir) {
			const own = s.at("rocx/bin/rocx");
			for (const args of [["--host", "android"], ["--host", "phone-tools", "--target", nativeTarget()]]) {
				const made = s.run(own, ["self-build", ...args, "--output", join(dir, "native")]);
				assert.equal(made.status, 0, made.said);
			}
			for (const file of ["native/android/app/AndroidManifest.xml", "native/android/app/rules.pro", "native/android/app/src/dev/rocx/phone/Calls.kt", "engine/src/hosted.rs", "engine/src/roc_platform_abi.rs"]) {
				mkdirSync(dirname(join(dir, file)), { recursive: true });
				copyFileSync(join(root, file), join(dir, file));
			}
		},
	});
	const program = join(installed, "bin/rocx");
	const shop = s.at("Shop");
	const page = readFileSync(join(s.app, "routes/+page.rocx"), "utf8");
	s.put("Shop/routes/+page.rocx", page);
	s.put("Shop/main.roc", readFileSync(join(root, "examples/hello/main.roc"), "utf8").replaceAll(/"[^"]*\/server\/platform\/main\.roc"/g, '"./.rocx/server/platform/main.roc"'));
	symlinkSync(installed, join(shop, ".rocx"));
	const none = { ANDROID_NDK: s.at("none"), KOTLINC: s.at("none") };
	const run = (args, more = none) => s.run(program, ["build", shop, "--android", "--opt", "dev", ...args], more);
	const built = (ran) => {
		assert.equal(ran.status, 0, ran.said);
		assert.deepEqual([...ran.named("cargo"), ...ran.named("rustup")], [], "nothing of rocx's is built");
		return ran;
	};

	const out = join(shop, "Shop.apk");
	const first = built(run(["--google", "/auth/google"]));
	const files = s.unzip(out);
	const dexes = (of) => Object.keys(of).filter((name) => name.endsWith(".dex")).sort().map((name) => of[name]);
	assert.deepEqual(dexes(files), ["dex of shell.jar", "dex of verifier.jar", "dex of google.jar", "dex of kotlin-stdlib.jar"]);
	assert.equal(files["lib/arm64-v8a/librocx.so"], "host");
	assert.match(files["assets/rocx/app.wasm"], /^\0asm/);
	assert.match(files["AndroidManifest.xml"], /package="dev\.rocx\.example\.shop"/);
	assert.match(first.stderr, /! phone: routes\/\+page\.rocx: float: ignored/);
	if (mac) assert.match(first.stderr, /! phone: <canvas>: not on the phones yet: ignored/);
	assert.equal(first.named("kotlinc").length, 0);

	// Its updates are for the host the same rocx's clone would name: the release has what tells one.
	s.put("Shop/.env", "ROCX_UPDATES_KEY=k1\n");
	const hostOf = (apk) => s.unzip(apk)["AndroidManifest.xml"].match(/rocx\.updates" android:value="([^"]*)"/)[1].split(" ")[2];
	built(run(["--host-only", "--updates", "/updates"]));
	const host = hostOf(out);
	built(run(["--host-only", "--update"]));
	assert.ok(existsSync(join(shop, "static/updates", host, "latest.txt")));
	const cloned = s.at("cloned.apk");
	rmSync(join(s.app, "android"), { recursive: true, force: true });
	const clone = s.run(s.at("rocx/bin/rocx"), ["build", s.app, "--android", "--opt", "dev", "--no-server", "--updates", "https://files.acme.example", "--out", cloned], { ROCX_UPDATES_KEY: "k1" });
	assert.equal(clone.status, 0, clone.said);
	assert.equal(hostOf(cloned), host);

	// The app's own Kotlin needs a compiler, which is said before anything is built, and is compiled
	// against the release's classes and Kotlin library, whatever library the compiler has beside it.
	s.put("Shop/android/Upload.kt", 'package dev.acme.app\n\nobject Upload : ElementHalf("image-upload") {\n}\n');
	const without = run([]);
	assert.equal(without.status, 1);
	assert.match(without.stderr, /no Kotlin compiler at .*none/);
	assert.doesNotMatch(without.stderr, /app modules/);
	const own = built(run(["--host-only"], { ...none, KOTLINC: s.at("kotlinc/bin/kotlinc") }));
	assert.ok(dexes(s.unzip(out)).includes("dex of apphalves.jar"));
	const [compiled] = own.named("kotlinc");
	assert.ok(compiled.args.includes("-no-stdlib"));
	const parts = join(installed, "native/android/parts");
	assert.deepEqual(compiled.args[compiled.args.indexOf("-classpath") + 1].split(":").slice(1), [join(parts, "shell/shell.jar"), join(parts, "kotlin/kotlin.jar")]);
	const shrunk = built(run(["--host-only", "--shrink"], { ...none, KOTLINC: s.at("kotlinc/bin/kotlinc") }));
	assert.deepEqual(dexes(s.unzip(out)), ["one dex"]);
	assert.ok(shrunk.named("java").some((each) => each.args.includes(join(parts, "verifier/verifier.jar"))));

	// iOS's shell is Rust linked by Xcode: a clone's.
	const ios = s.run(program, ["build", shop, "--ios"]);
	assert.equal(ios.status, 1);
	assert.match(ios.stderr, /iOS's shell is built from rocx's sources/);

	// The dev client is made in the app's build folder: the installed version is read-only.
	await devAndroid(program, shop, { ...none, KOTLINC: s.at("kotlinc/bin/kotlinc") }, async ({ latest }) => {
		assert.match(s.unzip(join(shop, "build/android/dev-client/rocx-dev.apk"))["AndroidManifest.xml"], /package="dev\.rocx\.devclient"/);
		assert.match(latest.halves, /^halves-\w+\.dex$/);
		assert.equal(s.tools().filter((each) => each.name === "cargo" || each.name === "rustup").length, 0);
	});
});
