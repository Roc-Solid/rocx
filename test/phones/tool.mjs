#!/usr/bin/env node
// A stand-in for each tool a phone's build runs (test/phones.test.mjs links it under each one's
// name): it writes the files the real one would, and a line of JSON to $PHONES_LOG with what it was
// asked (its name, its arguments, the variables that matter to it).
import { spawnSync } from "node:child_process";
import { appendFileSync, chmodSync, copyFileSync, existsSync, mkdirSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";

const name = basename(process.argv[1]);
const args = process.argv.slice(2);
const stand = process.env.PHONES_STAND;
const env = Object.fromEntries(Object.entries(process.env).filter(([key]) => /^(SDKROOT|IPHONEOS_|CC_|AR_|CARGO_TARGET_)/.test(key)));
const after = (flag) => args[args.indexOf(flag) + 1];
const put = (path, text) => {
	mkdirSync(dirname(path), { recursive: true });
	writeFileSync(path, text);
};
const script = (path, text) => {
	put(path, `#!/bin/sh\n${text}\n`);
	chmodSync(path, 0o755);
};
const zip = (cwd, ...rest) => {
	const ran = spawnSync("zip", ["-q", "-r", ...rest], { cwd });
	if (ran.status !== 0) throw new Error(`zip: ${ran.stderr}`);
};

// What isn't a phone's is the real tool's, with the real home (rustup's toolchains are there): on Linux
// each build of an app asks cargo and rustup for the server's host, which is built already.
if (name === "rustup" || (name === "cargo" && args[0] === "build" && !args.includes("-p"))) {
	const ran = spawnSync(name, args, { stdio: "inherit", env: { ...process.env, ...JSON.parse(process.env.PHONES_REAL) } });
	process.exit(ran.status ?? 1);
}

const quiet = args[0] === "--version" || (name === "rustc" && args[0] === "--print") || args[0] === "-version";
if (!quiet) appendFileSync(process.env.PHONES_LOG, `${JSON.stringify({ name, args, env })}\n`);
if (process.env.PHONES_FAIL === name) {
	console.error(`${name}: refused by the test`);
	process.exit(1);
}

if (args[0] === "--version") console.log(`${name} 1.100.0`);
else if (name === "rustc") console.log(join(stand, "sysroot"));
else if (name === "cargo" && args[0] === "metadata") console.log(JSON.stringify({ packages: [{ manifest_path: "/none/other-1.0.0/Cargo.toml" }, { manifest_path: join(stand, "registry", "rustls-platform-verifier-android-0.2.0", "Cargo.toml") }] }));
else if (name === "cargo") {
	const target = args.includes("--target") ? after("--target") : "";
	const dir = join(process.cwd(), "target", target, args.includes("--release") ? "release" : "debug");
	const crate = after("-p");
	if (crate === "rocx-android") put(join(dir, "librocx.so"), "host");
	else if (crate === "rocx-ios") script(join(dir, "rocx-ios"), "echo ios");
	else if (crate === "rocx-native-mac") script(join(dir, "rocx-native-mac"), `echo '[Info] mounted'; echo '[Warn] <canvas>: not on the phones yet: ignored'`);
	else if (crate === "rocx-native" && after("--bin") === "rocx-update")
		script(join(dir, "rocx-update"), `case "$1" in
key) echo a-new-key ;;
public) echo "public-of-$ROCX_UPDATES_KEY" ;;
write) mkdir -p "$2/$4" && printf '%s\\n' "$ROCX_UPDATES_KEY" "$@" > "$2/$4/latest.txt" && echo 5 ;;
esac`);
	else if (crate === "rocx-native") script(join(dir, "rocx-css"), `if [ "$1" = newer ]; then
	if [ -e "$2" ]; then echo "routes/+page.rocx: newer than $(cat "$2")"; else echo first > "$2"; fi
else echo compiled > "$2"; echo 'routes/+page.rocx: float: ignored'; fi`);
	else throw new Error(`cargo: no stand-in for ${args.join(" ")}`);
} else if (name === "aarch64-linux-android29-clang") put(after("-o"), "library");
else if (name === "kotlinc") put(after("-d"), args.filter((arg) => arg.endsWith(".kt")).map((file) => basename(file)).join("\n"));
else if (name === "java" && args.includes("com.android.tools.r8.D8")) put(join(after("--output"), "classes.dex"), `dex of ${basename(args[args.indexOf("--output") + 2])}`);
else if (name === "java" && args.includes("com.android.tools.r8.R8")) put(join(after("--output"), "classes.dex"), "one dex");
else if (name === "java") {
	copyFileSync(args.at(-1), after("--out"));
	put(`${after("--out")}.idsig`, "");
} else if (name === "keytool" && args[0] === "-genkeypair") put(after("-keystore"), "key");
else if (name === "jarsigner") copyFileSync(args.at(-2), after("-signedjar"));
else if (name === "keytool") console.log(`${process.env.PHONES_KEYS ?? "Alias name: acme"}\nCertificate fingerprints:\n\t SHA1: AA:BB:CC\n\t SHA256: DD`);
else if (name === "adb") {
	if (args[0] === "devices") console.log(process.env.PHONES_DEVICES ?? "List of devices attached\nemulator-5554\tdevice");
	else if (args.includes("install") && process.env.PHONES_INSTALL) {
		console.error(process.env.PHONES_INSTALL);
		process.exit(1);
	} else if (args.includes("start") && process.env.PHONES_START) console.log(process.env.PHONES_START);
} else if (name === "aapt2" && args[0] === "dump") console.log("dev.rocx.example.acmeapp");
else if (name === "plutil" && args[0] === "-extract") console.log("dev.rocx.example.acmeapp");
else if (name === "aapt2" && args[0] === "compile") zip(after("--dir"), after("-o"), ".");
else if (name === "aapt2") {
	zip(dirname(after("--manifest")), after("-o"), "AndroidManifest.xml");
	if (args.includes("-A")) zip(dirname(after("-A")), after("-o"), basename(after("-A")));
} else if (name === "zipalign") copyFileSync(args.at(-2), args.at(-1));
else if (name === "xcrun" && args[0] === "simctl") {
	if (args[1] === "list") console.log(process.env.PHONES_DEVICES ?? "== Devices ==\n-- iOS 26.0 --\n    iPhone 17 (0A1B-2C) (Booted) ");
	// As simctl's when the app isn't running.
	if (args[1] === "terminate") process.exit(3);
} else if (name === "xcrun") console.log("/stand/iPhoneSimulator.sdk");
else if (name === "codesign" && !existsSync(join(args.at(-1), "Info.plist"))) throw new Error("codesign: no Info.plist");
