## What the docs' playground (site/routes/playground) needs, written by `rocx site prepare` before
## rocx build copies the site for the browser:
##
## 1. site/Generated/Syntax/: copies of the transpiler's modules (Transpile and the seven it imports,
##    Roc with no effects), which the page imports: it transpiles `.rocx` in the browser, in the
##    site's own wasm. They import each other by name, and the site's imports are relative to the
##    importing file, so the copies sit side by side unchanged.
## 2. site/static/playground-files/, beside the element's scripts there: the Roc compiler built as
##    wasm (the pin's `roc_build_wasm.wasm`, which `just setup` puts beside its `roc`), the two
##    images it links a program with (the support code's and web/platform's host's, which take
##    `wasm-ld -r` to make, so the pin's `roc build --wasm-images` makes them, after the host is
##    built if it isn't yet), web/platform's
##    sources (each module as a .txt file, which the site's checks of its Roc pass by),
##    web/engine.js, and sources.json, which names each source's path in the compiler's memory and
##    says the compiler's size (for the element's progress bar). A pin with no compiler built as wasm leaves this out, and the element says so.
##
## A file is copied or made only when its source is newer, or the pin another, so a watcher doesn't
## build again.
import pf.Cmd
import pf.File
import Fs
import Hosts
import Value

Playground := [].{

	## The transpiler's modules, in rocx-cli.
	syntax_modules : List(Str)
	syntax_modules = ["Transpile", "Flow", "Styles", "Getters", "RocLex", "Value", "Text", "Address"]

	## Where the playground's files go, under site/static (served at /playground-files/).
	files_dir : Str -> Str
	files_dir = |root| Fs.join([root, "site", "static", "playground-files"])

	## Both steps; `roc` is the pin's compiler (the file .tools/roc-active links to).
	prepare! : Str, Str => Try({}, [Problem(Str)])
	prepare! = |root, roc| {
		Playground.syntax!(root)
		Playground.files!(root, roc)
	}

	## Step 1: the transpiler's modules, copied into site/Generated/Syntax.
	syntax! : Str => {}
	syntax! = |root| {
		into = Fs.join([root, "site", "Generated", "Syntax"])
		Fs.make_dirs!(into)
		for name in Playground.syntax_modules {
			text = Fs.read_or_empty!(Fs.join([root, "rocx-cli", "${name}.roc"]))
			path = Fs.join([into, "${name}.roc"])
			if Fs.read_or_empty!(path) != text {
				_ = Fs.write!(path, text)
			}
		}
	}

	## Step 2: what the playground element loads.
	files! : Str, Str => Try({}, [Problem(Str)])
	files! = |root, roc| {
		dir = Playground.files_dir(root)
		compiler = Fs.join([Fs.dirname(roc), "roc_build_wasm.wasm"])
		if !Fs.exists!(compiler) {
			# A pin with no compiler built as wasm (or a $ROC from elsewhere): no playground files,
			# and none from another pin left behind.
			for name in ["compiler.wasm", "sources.json"] {
				Fs.delete!(Fs.join([dir, name]))
			}
			return Ok({})
		}
		Fs.make_dirs!(dir)
		# What another pin's compiler left goes, whatever the times say: a prebuilt compiler's is when it
		# was built, which can be before the images here were made with the last one, and a program linked
		# with those doesn't run.
		made_by = Fs.join([root, "site", "build", "playground-images", "made-by"])
		if Fs.read_or_empty!(made_by) != roc {
			Fs.delete!(Fs.join([dir, "compiler.wasm"]))
			Fs.delete_all!(Fs.join([dir, "images"]))
		}
		Playground.copy_newer!(compiler, Fs.join([dir, "compiler.wasm"]))?
		Playground.copy_newer!(Fs.join([root, "web", "engine.js"]), Fs.join([dir, "engine.js"]))?
		web_platform = Playground.platform!(root)?
		Playground.images!(root, roc, Fs.join([web_platform, "targets", "wasm32", "host.wasm"]), Fs.join([dir, "images"]))?
		_ = Fs.write!(made_by, roc)
		# The platform's modules and its host, at /rocx/web/platform in the compiler's memory: the
		# playground's app is /rocx/playground/main.roc, beside them.
		sources =
			Fs.files!(web_platform, ".roc", |_| Bool.False)
				.map(|path| Fs.relative(web_platform, path))
				.append("targets/wasm32/host.wasm")
		var $entries = []
		for relative in sources {
			# A module's copy is a .txt file: the site's checks of its Roc (`Html.source_text`, the
			# formatter) are for the site's own, and the compiler names it by its path, not its URL.
			url = if (relative.ends_with(".roc")) "src/web/platform/${relative}.txt" else "src/web/platform/${relative}"
			Playground.copy_newer!(Fs.join([web_platform, relative]), Fs.join([dir, url]))?
			$entries = $entries.append("{\"path\":\"/rocx/web/platform/${relative}\",\"url\":\"${url}\"}")
		}
		# The compiler's size, for the element's progress bar: a response sent compressed says its
		# compressed length, and the worker counts the bytes as they come uncompressed.
		compiler_bytes =
			match File.read_bytes!(compiler) {
				Ok(bytes) => bytes.len()
				Err(_) => 0
			}
		manifest = "{\"main\":\"/rocx/playground/main.roc\",\"app\":\"/rocx/playground/App.roc\",\"compiler_bytes\":${compiler_bytes.to_str()},\"main_text\":${Value.json_string(Playground.main_text)},\"files\":[${Str.join_with($entries, ",")}]}\n"
		path = Fs.join([dir, "sources.json"])
		if Fs.read_or_empty!(path) != manifest {
			_ = Fs.write!(path, manifest)
		}
		Ok({})
	}

	## The playground's platform, in site/build/playground-platform: web/platform with the engine in it
	## (`Hosts.linked_host!`), so that the compiler, which links in the page, makes one wasm of an app and
	## what it runs over (elsewhere rocx links them apart, D-279). Each file is written when it changed.
	platform! : Str => Try(Str, [Problem(Str)])
	platform! = |root| {
		host =
			match Hosts.linked_host!(root, Hosts.zig!(root)) {
				Ok(path) => path
				Err(Failed(why)) => return Err(Problem("the playground's host: ${why}"))
			}
		source = Fs.join([root, "web", "platform"])
		into = Fs.join([root, "site", "build", "playground-platform"])
		Playground.copy_newer!(host, Fs.join([into, "targets", "wasm32", "host.wasm"]))?
		for path in Fs.files!(source, ".roc", |_| Bool.False) {
			name = Fs.relative(source, path)
			text = Fs.read_or_empty!(path)
			written = if (name == "main.roc") Playground.linked_header(text)? else text
			to = Fs.join([into, name])
			if Fs.read_or_empty!(to) != written {
				_ = Fs.write!(to, written)
			}
		}
		Ok(into)
	}

	## web/platform's header with a host linked in, and what the page calls exported.
	linked_header : Str -> Try(Str, [Problem(Str)])
	linked_header = |header|
		match header.split_on("inputs: [app],\n\t\t\toutput: Archive,\n") {
			[before, after] => {
				exports = Hosts.engine_exports.keep_if(|name| name != "rocx_entries").map(|name| "\"${name}\"")
				Ok("${before}inputs: [\"host.wasm\", app],\n\t\t\toutput: Shared,\n\t\t\texports: [${Str.join_with(exports, ", ")}],\n\t\t\tinitial_stack_size: 1048576,\n${after}")
			}
			_ => Err(Problem("web/platform/main.roc: its wasm32 target isn't written as rocx expects (`inputs: [app]`, `output: Archive`)"))
		}

	## The playground's app: the component in App.rocx (transpiled to App.roc), on the web platform,
	## with no router and no document around it, so the engine mounts it into the preview.
	main_text : Str
	main_text = "app [main!] { pf: platform \"../web/platform/main.roc\" }\n\nimport pf.Html\nimport App\n\nmain! : () => Html\nmain! = || App.view!({})\n"

	## The support code's image and the host's, made by the pin's compiler as it builds a scratch
	## app on web/platform (`--wasm-images`), when either is missing or older than the host or the
	## compiler.
	images! : Str, Str, Str, Str => Try({}, [Problem(Str)])
	images! = |root, roc, host, into| {
		support = Fs.join([into, "support.rbwu"])
		host_image = Fs.join([into, "host.rbwu"])
		newest = File.modified!(host).max(File.modified!(roc))
		if Fs.exists!(support) and Fs.exists!(host_image) and File.modified!(host_image) >= newest {
			return Ok({})
		}
		# The scratch app names its platform by a path relative to it, as an app must.
		scratch = Fs.join([root, "site", "build", "playground-images"])
		Fs.make_dirs!(scratch)
		_ = Fs.write!(Fs.join([scratch, "main.roc"]), "app [main!] { pf: platform \"../playground-platform/main.roc\" }\n\nimport pf.Html\n\nmain! : () => Html\nmain! = || Html.text(\"\")\n")
		args = ["build", "--target=wasm32", "--opt=dev", "--wasm-images=${into}", "--output=${Fs.join([scratch, "app.wasm"])}", Fs.join([scratch, "main.roc"])]
		match Cmd.new(roc).args(args).env("NO_COLOR", "1").output!() {
			Ok(done) if done.code == 0 and Fs.exists!(support) and Fs.exists!(host_image) => Ok({})
			Ok(done) => Err(Problem("the playground's images (roc build --wasm-images) failed:\n${done.stdout}${done.stderr}"))
			Err(CantStart(why)) => Err(Problem("the playground's images: ${roc} didn't start: ${why}"))
		}
	}

	## Copies `from` to `to` when `to` is missing or older.
	copy_newer! : Str, Str => Try({}, [Problem(Str)])
	copy_newer! = |from, to| {
		if Fs.exists!(to) and File.modified!(to) >= File.modified!(from) {
			return Ok({})
		}
		Fs.make_dirs!(Fs.dirname(to))
		match File.copy!(from, to) {
			Ok({}) => Ok({})
			Err(CantCopy(why)) => Err(Problem("copying ${from} to ${to}: ${why}"))
		}
	}
}

expect Playground.linked_header("x").is_err()
expect (Playground.linked_header("\t\t\tinputs: [app],\n\t\t\toutput: Archive,\n\t\t}") ?? "").contains("inputs: [\"host.wasm\", app],\n\t\t\toutput: Shared,\n\t\t\texports: [\"rocx_start\", ")
