// An installed rocx for the tests that need one (install.test.mjs, phones.test.mjs): a release's
// folder made of this clone, whose hosts are built (`hosts`).
import { spawnSync } from "node:child_process";
import { copyFileSync, mkdirSync, readdirSync, readFileSync, realpathSync, symlinkSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import { nativeTarget, roc, root, rocxBinary, zig } from "./repo.mjs";

export const hosts = [join(root, "server", "platform", "targets", nativeTarget(), "libhost.a"), join(root, "web", "platform", "targets", "wasm32", "host.wasm"), join(root, "web", "platform", "targets", "wasm32", "engine.wasm")];

/** A release folder of rocx `version` at `dir`, from this clone, as a release lays it out; the big
 * files (the compiler, the server's host) linked, not copied. `more` puts in what else the test needs
 * of one. Read-only, as an install is. */
export function makeRelease(dir, version, { linker = true, more } = {}) {
	mkdirSync(join(dir, "bin"), { recursive: true });
	copyFileSync(rocxBinary(), join(dir, "bin", "rocx"));
	spawnSync("chmod", ["+x", join(dir, "bin", "rocx")]);
	symlinkSync(roc(), join(dir, "bin", "roc"));
	// The linker a release carries (D-226): Zig's binary, which rocx links an app's browser wasm with.
	if (linker) symlinkSync(zig() === "zig" ? realpathSync(spawnSync("which", ["zig"], { encoding: "utf8" }).stdout.trim()) : zig(), join(dir, "bin", "zig"));
	const files = spawnSync("git", ["ls-files", "web/start.js", "web/engine.js", "web/platform", "server/platform", "packages", "templates/app"], { cwd: root, encoding: "utf8" }).stdout.split("\n");
	for (const file of files.filter((file) => file && !/\/(example|test)\/|\.mjs$/.test(file))) {
		mkdirSync(dirname(join(dir, file)), { recursive: true });
		copyFileSync(join(root, file), join(dir, file));
	}
	// The server platform's copies of web/platform's modules, which git ignores (D-174), as a release
	// packs them: web/platform's, by the names server/platform/.gitignore gives (rocxBinary() wrote it).
	const shared = readFileSync(join(root, "server", "platform", ".gitignore"), "utf8").split("\n").flatMap((line) => /^\/(.+)\.roc$/.exec(line)?.[1] ?? []);
	for (const name of shared) copyFileSync(join(root, "web", "platform", `${name}.roc`), join(dir, "server", "platform", `${name}.roc`));
	mkdirSync(join(dir, "web", "platform", "targets", "wasm32"), { recursive: true });
	for (const file of hosts.slice(1)) copyFileSync(file, join(dir, "web", "platform", "targets", "wasm32", basename(file)));
	// The server's host and, for a musl target, the C runtime beside it.
	const built = dirname(hosts[0]);
	const targets = join(dir, "server", "platform", "targets", nativeTarget());
	mkdirSync(targets, { recursive: true });
	for (const file of readdirSync(built).filter((name) => !name.endsWith(".tmp"))) symlinkSync(join(built, file), join(targets, file));
	more?.(dir);
	// Last: a file newer than it was written into the install after.
	writeFileSync(join(dir, "VERSION"), `${version} test rocx-fork-test\n`);
	spawnSync("chmod", ["-R", "a-w", dir]);
	return dir;
}
