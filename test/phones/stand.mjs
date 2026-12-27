// The stand-in Android SDK, NDK, Java, Kotlin, Xcode and Rust for test/phones.test.mjs: a folder of
// links to tool.mjs, an app, and a root of rocx's own for it (`.rocx`), whose native/ is a copy, so
// nothing is written into this tree's builds. The app's Roc is compiled by the real compiler, and
// what isn't a phone's is built by the real Rust. Nothing else of the machine's shows through: a
// phone's tool it has isn't found, and one it lacks isn't missed.
import { spawnSync } from "node:child_process";
import { chmodSync, copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { root, rustEnv } from "../repo.mjs";

const tool = join(dirname(fileURLToPath(import.meta.url)), "tool.mjs");

export function stand() {
	const dir = realpathSync(mkdtempSync(join(tmpdir(), "rocx-phones-")));
	const at = (...parts) => join(dir, ...parts);
	const put = (path, text) => {
		mkdirSync(dirname(at(path)), { recursive: true });
		writeFileSync(at(path), text);
	};
	const link = (path) => {
		mkdirSync(dirname(at(path)), { recursive: true });
		symlinkSync(tool, at(path));
	};
	for (const name of ["cargo", "rustc", "rustup", "xcrun", "plutil", "codesign"]) link(join("path", name));
	for (const name of ["aapt2", "zipalign"]) link(join("sdk/build-tools/36.0.0", name));
	link("sdk/platform-tools/adb");
	mkdirSync(at("sdk/build-tools/9.0.0"), { recursive: true });
	put("sdk/platforms/android-36/android.jar", "android");
	for (const name of ["aarch64-linux-android29-clang", "llvm-ar"]) link(join("ndk/toolchains/llvm/prebuilt/this/bin", name));
	for (const name of ["java", "keytool", "jarsigner"]) link(join("java/bin", name));
	link("kotlinc/bin/kotlinc");
	put("kotlinc/lib/kotlin-stdlib.jar", "stdlib");
	// The real Rust, for what isn't a phone's (tool.mjs): the system's, else the one in .tools, as
	// rocx's own builds choose. The stand-in rustc's sysroot has its targets beside the phones', so
	// rocx asks rustup for one (wasm32) only where that Rust lacks it: Nix's has it, and no rustup.
	const rust = rustEnv();
	const targets = join(spawnSync("rustc", ["--print", "sysroot"], { encoding: "utf8", env: rust }).stdout?.trim() ?? "", "lib/rustlib");
	const phones = ["aarch64-linux-android", "aarch64-apple-ios-sim"];
	for (const triple of phones) mkdirSync(at("sysroot/lib/rustlib", triple), { recursive: true });
	if (existsSync(targets)) for (const triple of readdirSync(targets)) if (!phones.includes(triple)) symlinkSync(join(targets, triple), at("sysroot/lib/rustlib", triple));
	const aar = "registry/rustls-platform-verifier-android-0.2.0/maven/rustls/rustls-platform-verifier/0.2.0";
	put(join(aar, "classes.jar"), "verifier classes");
	spawnSync("zip", ["-q", "rustls-platform-verifier-0.2.0.aar", "classes.jar"], { cwd: at(aar) });

	mkdirSync(at("rocx"));
	for (const name of readdirSync(root)) if (!["native", ".git", ".tools", "bin"].includes(name)) symlinkSync(join(root, name), at("rocx", name));
	// Its .tools without the real NDK, which rocx looks for there (native/README.md, Setting up).
	const tools = join(root, ".tools");
	mkdirSync(at("rocx/.tools"));
	if (existsSync(tools)) for (const name of readdirSync(tools)) if (name !== "android-ndk") symlinkSync(join(tools, name), at("rocx/.tools", name));
	// A copy, whose home is this root: `rocx self-build` run by it builds in this native/.
	mkdirSync(at("rocx/bin"));
	copyFileSync(join(root, "bin/rocx"), at("rocx/bin/rocx"));
	chmodSync(at("rocx/bin/rocx"), 0o755);
	cpSync(join(root, "native"), at("rocx/native"), { recursive: true, filter: (from) => !/\/(target|build|evidence)$/.test(from) });

	// A stylesheet of its own, linked after the components' (D-281).
	put("Acme App/routes/+layout.rocx", `import pf.Html\nimport ../Generated/Styles\n\nview! = |{ children, .. }|\n\t<>\n\t\t<!doctype html>\n\t\t<html lang="en">\n\t\t\t<head>\n\t\t\t\t<NoHydration>{Styles.style}</NoHydration>\n\t\t\t\t<link rel="stylesheet" href="/theme.css" />\n\t\t\t</head>\n\t\t\t<body>{...children}</body>\n\t\t</html>\n\t</>\n`);
	put("Acme App/static/theme.css", ".hello { color: teal; }\n");
	put("Acme App/routes/+page.rocx", `import pf.Html\n\nview! = |_| <main class="hello"><h1>Hello from the phone</h1></main>\n\n<style>\n\t.hello { color: red; }\n</style>\n`);
	symlinkSync(at("rocx"), at("Acme App/.rocx"));
	put("ca.pem", "-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n");
	const log = at("log.jsonl");
	const env = { ...process.env, NO_COLOR: "1", HOME: at("home"), PATH: `${at("path")}:${process.env.PATH}`, PHONES_STAND: dir, PHONES_LOG: log, PHONES_REAL: JSON.stringify({ PATH: rust.PATH, HOME: rust.HOME, RUSTUP_HOME: rust.RUSTUP_HOME, CARGO_HOME: rust.CARGO_HOME }), ANDROID_HOME: at("sdk"), ANDROID_NDK: at("ndk"), JAVA_HOME: at("java"), KOTLINC: at("kotlinc/bin/kotlinc") };
	return {
		dir,
		at,
		put,
		app: at("Acme App"),
		env,
		tools: () => readFileSync(log, "utf8").split("\n").filter(Boolean).map((line) => JSON.parse(line)),
		/** Runs `command`: how it ended, and each tool it ran. */
		run(command, args, more = {}) {
			writeFileSync(log, "");
			const ran = spawnSync(command, args, { encoding: "utf8", cwd: dir, env: { ...env, ...more } });
			const tools = this.tools();
			return { ...ran, said: ran.stdout + ran.stderr, tools, named: (name) => tools.filter((each) => each.name === name) };
		},
		/** A zip's files, by their names. */
		unzip(file) {
			const names = spawnSync("unzip", ["-Z1", file], { encoding: "utf8" }).stdout.split("\n").filter((name) => name && !name.endsWith("/"));
			return Object.fromEntries(names.map((name) => [name, spawnSync("unzip", ["-p", file, name], { encoding: "utf8" }).stdout]));
		},
		remove() {
			// An installed version in it is read-only.
			spawnSync("chmod", ["-R", "u+w", dir]);
			if (existsSync(dir)) rmSync(dir, { recursive: true, force: true });
		},
	};
}
