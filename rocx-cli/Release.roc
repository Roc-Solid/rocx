## `rocx build [dir] [--out dist] [--target arm64mac|x64mac|arm64musl|x64musl] [--opt L]` (D-078,
## D-107): the app built to deploy, with no Node and no `roc` of the app's own. rocx builds the app
## (its code generated, with the browser's copy in build/release/client), the server's host when it changed (an installed
## version has it built) with the database engine the app's program names alone (D-104:
## `Hosts.release_platform!`), the server optimized for speed with boxy lowering (`--specialize=no`,
## D-064; `ROCX_SPECIALIZE=yes` asks for specialization) for the target (this machine's by
## default; a musl target is a static Linux executable), and the browser's wasm optimized for size,
## its lambda sets specialized (as `rocx build --static` builds it). Then `<out>` holds what is
## deployed:
##
## - `server`, the app's executable (its migrations and its plugins' files are in it; a musl one's
##   debug info taken out, D-104);
## - `static/`, what it serves as files: the app's `static/`, and the browser's copy's (`rocx/`:
##   start.js, the wasm, the stylesheet), which wins where both have a file, as the
##   server's first `--static` does under `rocx dev`.
##   Beside each of them that compresses, a brotli copy (`<name>.br`, D-229) and a gzip copy
##   (`<name>.gz`, D-225): the server sends a browser the brotli one when it takes brotli, else the
##   gzip one when it takes gzip. None of them is compressed as it is served (a page and a JSON
##   answer are: D-245).
##
## It is run as `<out>/server --static <out>/static` (with PORT, DATABASE_URL, PUBLIC_URL…). The copy
## is made beside `out` and put in its place at the end: a build that fails leaves the one before.
import pf.Cmd
import pf.Env
import pf.File
import pf.Stderr
import pf.Time
import Build
import Dev
import Fs
import Hosts
import Static
import Term
import Text

Release := [].{

	usage : Str
	usage = "usage: rocx build [dir] [--out dist] [--target arm64mac|x64mac|arm64musl|x64musl] [--opt speed|size|dev]"

	## How hard the compiler works, as `--opt` says it (D-111): `speed`, `size` or `dev`, for both
	## programs; "" when it doesn't, each its own (the server for speed, the browser's wasm for size).
	levels : List(Str)
	levels = ["speed", "size", "dev"]

	## The level a program is built at: `asked`'s, or `own` when it says none.
	level : Str, Str -> Str
	level = |asked, own| if (asked.is_empty()) own else asked

	## What `rocx build` was asked (`BuildArgs.read`): the app's directory, where the build goes, the
	## target (`None`: this machine's) and the level (`""`: each program's own). Paths are absolute.
	Asked : { dir : Str, out : Str, target : [Some(Hosts.Target), None], opt : Str }

	## `rocx build [dir] …`, as `BuildArgs.read` read it, with the home of this rocx (`rocx`; the
	## app's root, `Hosts.root_of!`, builds it): exit 1 when the build fails.
	run! : Asked, Str => Try({}, [Exit(I32)])
	run! = |asked, rocx| {
		cwd = Fs.cwd!()
		styled = Term.styled!()
		target =
			match asked.target {
				Some(given) => given
				None =>
					match Hosts.native_target!() {
						Ok(found) => found
						Err(Failed(message)) => {
							_ = Stderr.line!("rocx build: ${message}")
							return Err(Exit(1))
						}
					}
			}
		Term.header!(styled, "rocx build", ["${Fs.basename(Fs.real!(asked.dir))} → ${Static.shown(cwd, asked.out)}/", Hosts.target_name(target)])
		match Release.made!(asked, cwd, rocx) {
			Ok(made) => {
				server = Static.shown(cwd, made.server)
				served = if (made.static.is_empty()) [] else [{ path: "${Static.shown(cwd, made.static)}/", bytes: Release.bytes!(made.static) }]
				Term.files!(styled, [{ path: server, bytes: Release.bytes!(made.server) }].concat(served))
				statics = if (made.static.is_empty()) "" else " --static ${Static.shown(cwd, made.static)}"
				Term.next!(styled, "Run", ["${server}${statics}", Term.dim(styled, "behind a proxy that speaks TLS; set PORT, DATABASE_URL, PUBLIC_URL…")])
				Ok({})
			}
			Err(Failed(message)) => {
				_ = Stderr.line!("")
				_ = Stderr.line!("rocx build: ${message}")
				Err(Exit(1))
			}
		}
	}

	## What a release made: the server and the directory it serves (when it serves files), where
	## they are, for whom (`target`) and with which engines (D-104), and how long it took.
	Made : { server : Str, static : Str, target : Hosts.Target, engines : List(Hosts.Feature), ms : U64 }

	## The build made, each step said as it goes (`Term`): the app's modules, the server's host, the
	## server, the browser's wasm.
	made! : Asked, Str, Str => Try(Made, [Failed(Str)])
	made! = |asked, cwd, rocx| {
		shown_dir = Static.shown(cwd, asked.dir)
		if !File.is_dir!(Fs.join([asked.dir, "routes"])) {
			return Err(Failed("${shown_dir} has no routes/: give the app's directory"))
		}
		dir = Fs.real!(asked.dir)
		shown_out = Static.shown(cwd, asked.out)
		if Static.holds(asked.out, [dir, cwd]) {
			return Err(Failed("${shown_out} holds the app or this directory: the build replaces what is there, so give a directory of its own (dist)"))
		}
		if File.is_dir!(asked.out) and !Fs.entries!(asked.out).is_empty() and !File.exists!(Fs.join([asked.out, "server"])) {
			return Err(Failed("${shown_out} isn't empty and has no server: the build replaces what is there, so give a directory of its own, or empty this one"))
		}
		styled = Term.styled!()
		started = Time.now_ms!()
		root = Hosts.root_of!(dir, rocx)
		tools = Dev.tools!(root)?
		target =
			match asked.target {
				Some(given) => given
				None => tools.target
			}
		main = Fs.join([dir, "main.roc"])
		if !File.exists!(main) {
			Dev.write_main!(dir, main, root)
		}
		work = Fs.join([dir, "build", "release"])
		client = Fs.join([work, "client"])
		# Each step is said as it goes: the compiler's output is read, not shown, and the server's
		# build takes minutes.
		generated = Term.step!(
			styled,
			"app modules",
			||
				match Build.build!([dir], { client: Some(client), cwd, dev: Bool.False, release: Bool.True, rocx: root }) {
					Ok(built) if Build.ok(built) => Ok(Build.said!(built, cwd))
					Ok(built) => Err(Failed("${Str.join_with(Build.said!(built, cwd), "\n")}\nrocx build failed"))
					Err(Failed(message)) => Err(Failed("Error: ${message}\nrocx build failed"))
				},
		)?
		if !generated.is_empty() {
			_ = Stderr.line!(Str.join_with(generated, "\n"))
		}
		# An app with two or more pages is cut by page (D-226), which takes a linker: said now, before
		# anything is built.
		Static.linker!(tools, client)?
		# The host has the database engine the app's program names alone (D-104): its own platform
		# copy, put in the platform's place for this build, when that leaves an engine out.
		engines = Hosts.engines_of(Fs.read_or_empty!(main))
		# And what makes photos' copies, when the app's markup writes an enhanced:src (D-125).
		photos = Release.enhances!(dir)
		# And what runs other apps' server halves, when the app's code imports Wasm.
		wasm = Release.runs_wasm!(dir)
		features = engines.concat(if (photos) [Images] else []).concat(if (wasm) [Wasm] else [])
		own = Fs.join([root, "server", "platform", "main.roc"])
		# The step is named for the engines linked, which an installed version's bundle may not have
		# alone (its full host, then).
		host_step = Term.begin!(styled, "server host")
		tmp = Env.var!("TMPDIR") ?? "/tmp"
		linked =
			match Hosts.release_platform!(root, target, features, Hosts.stage_for(if (tmp.is_empty()) "/tmp" else tmp, dir, target)) {
				Ok(found) => found
				Err(failed) => {
					Term.failed!(host_step)
					return Err(failed)
				}
			}
		Term.done_named!(host_step, "server host · ${Release.engines_said(linked.engines)}${if (photos) " · photos' copies" else ""}${if (wasm) " · wasm" else ""}")
		# Roc knows a dependency by its real path, whichever way the app reached it (a `.rocx` link).
		replaced = if (linked.main == own) [] else ["--replace-dep", Fs.real!(own), linked.main]
		server = Fs.join([work, "server"])
		specialize = if (Env.var!("ROCX_SPECIALIZE") == Ok("yes")) "yes" else "no"
		unstripped = Term.step!(
			styled,
			"server · --opt=${Release.level(asked.opt, "speed")}",
			|| {
				built = Static.roc_build!(tools, ["--target=${Hosts.target_name(target)}", "--opt=${Release.level(asked.opt, "speed")}", "--specialize=${specialize}", "--output=${server}", main].concat(replaced), "the server's build")
				# The platform's copy is linked in now: gone, so an app built once (a test's) leaves none.
				if linked.main != own {
					Fs.delete_all!(Fs.dirname(linked.main))
				}
				match built {
					Ok({}) => Hosts.strip_debug!(root, target, server)
					Err(failed) => Err(failed)
				}
			},
		)?
		for line in unstripped {
			Term.warn!(styled, line)
		}
		client_main = Fs.join([client, "main.roc"])
		pages = File.exists!(client_main)
		if pages {
			Term.step!(
				styled,
				"browser wasm · --opt=${Release.level(asked.opt, "size")}",
				|| Static.browser!(tools, dir, client, Release.level(asked.opt, "size")),
			)?
		}
		stage = "${asked.out}.building"
		Fs.delete_all!(stage)
		Fs.make_dirs!(stage)
		app_static = Fs.join([dir, "static"])
		# The app's files first, then the browser's copy's over them: the server under `rocx dev` is
		# given the copy's first, and the first that has a file answers.
		served = (if (File.is_dir!(app_static)) [app_static] else []).concat(if (pages) [Fs.join([client, "static"])] else [])
		copies = [{ from: server, to: Fs.join([stage, "server"]) }].concat(served.map(|each| { from: each, to: Fs.join([stage, "static"]) }))
		for copy in copies {
			match File.copy!(copy.from, copy.to) {
				Ok({}) => {}
				Err(CantCopy(why)) => {
					Fs.delete_all!(stage)
					return Err(Failed(why))
				}
			}
		}
		# A gzip copy beside each file that compresses (D-225). Without a gzip to run, the build is
		# made all the same, and the server sends the files as they are.
		if !served.is_empty() {
			zip_step = Term.begin!(styled, "static · gzip copies")
			match Release.zip!(Fs.join([stage, "static"])) {
				Ok(zipped) => Term.done_named!(zip_step, "static · gzip · ${Term.size(zipped.from)} → ${Term.size(zipped.to)}")
				Err(NoGzip(why)) => {
					Term.failed!(zip_step)
					Term.warn!(styled, "no gzip copies of the files (${why}): the server sends them as they are")
				}
			}
		}
		# A brotli copy beside each file that compresses (D-229), by rocx's own encoder: about a fifth
		# smaller than gzip's, for a browser that takes brotli (every one does over HTTPS).
		if !served.is_empty() {
			brotli_step = Term.begin!(styled, "static · brotli copies")
			match Release.brotli!(Fs.join([stage, "static"])) {
				Ok(made) => Term.done_named!(brotli_step, "static · brotli · ${Term.size(made.from)} → ${Term.size(made.to)}")
				Err(CantCompress(why)) => {
					Term.failed!(brotli_step)
					Term.warn!(styled, "no brotli copies of the files (${why}): the server sends the gzip ones")
				}
			}
		}
		Fs.delete_all!(asked.out)
		match File.rename!(stage, asked.out) {
			Ok({}) => {}
			Err(CantRename(why)) => return Err(Failed(why))
		}
		Ok({ server: Fs.join([asked.out, "server"]), static: if (served.is_empty()) "" else Fs.join([asked.out, "static"]), target, engines: linked.engines, ms: Time.now_ms!() - started })
	}

	## Whether a file compresses, by its name: text, and wasm. A photo, a `woff2` font, a sound and a
	## video are compressed already.
	compresses : Str -> Bool
	compresses = |path| {
		name = Text.lower(Fs.basename(path))
		[".wasm", ".js", ".mjs", ".css", ".html", ".svg", ".json", ".txt", ".xml", ".map", ".webmanifest", ".csv", ".ttf", ".otf"].any(|ending| name.ends_with(ending))
	}

	## A gzip copy (`<name>.gz`) beside each file under `dir` that compresses (`compresses`) and is
	## smaller for it (D-225), by the system's `gzip` at its best, without the file's name and time
	## in it (`-n`: the same file zips the same): the bytes of the files that have a copy, and of
	## their copies.
	zip! : Str => Try({ from : U64, to : U64 }, [NoGzip(Str)])
	zip! = |dir| {
		var $from = 0
		var $to = 0
		for file in Static.files_under!(dir).keep_if(Release.compresses) {
			copy = "${file}.gz"
			match Cmd.new("gzip").args(["-n", "-9", "-k", "-f", file]).output!() {
				Ok(ran) if ran.code == 0 => {}
				Ok(ran) => return Err(NoGzip("gzip failed: ${ran.stderr.trim()}"))
				Err(CantStart(why)) => return Err(NoGzip("can't run gzip: ${why}"))
			}
			size = Release.bytes!(file)
			zipped = Release.bytes!(copy)
			if zipped < size {
				$from = $from + size
				$to = $to + zipped
			} else {
				Fs.delete!(copy)
			}
		}
		Ok({ from: $from, to: $to })
	}

	## A brotli copy (`<name>.br`) beside each file under `dir` that compresses (`compresses`) and is
	## smaller for it (D-229), by rocx's own encoder at brotli's best (`File.brotli!`): the bytes of
	## the files that have a copy, and of their copies.
	brotli! : Str => Try({ from : U64, to : U64 }, [CantCompress(Str)])
	brotli! = |dir| {
		var $from = 0
		var $to = 0
		for file in Static.files_under!(dir).keep_if(Release.compresses) {
			copy = "${file}.br"
			File.brotli!(file, copy)?
			size = Release.bytes!(file)
			made = Release.bytes!(copy)
			if made < size {
				$from = $from + size
				$to = $to + made
			} else {
				Fs.delete!(copy)
			}
		}
		Ok({ from: $from, to: $to })
	}

	## The bytes of a file, or of every file under a directory.
	bytes! : Str => U64
	bytes! = |path| {
		if Fs.is_dir!(path) {
			var $total = 0
			for file in Static.files_under!(path) {
				$total = $total + Release.bytes!(file)
			}
			$total
		} else {
			match File.read_bytes!(path) {
				Ok(bytes) => bytes.len()
				Err(_) => 0
			}
		}
	}

	## Whether the app's markup writes an `enhanced:src` (D-125), so its release's host makes photos'
	## copies: its .rocx files (a package's components among them, in Generated/), not its build's,
	## its data's or a hidden directory's.
	enhances! : Str => Bool
	enhances! = |dir| {
		for name in Fs.entries!(dir) {
			path = Fs.join([dir, name])
			if Fs.is_dir!(path) {
				if !(name.starts_with(".") or ["build", "dist", "node_modules", "data"].contains(name)) and Release.enhances!(path) {
					return Bool.True
				}
			} else if name.ends_with(".rocx") and Fs.read_or_empty!(path).contains("enhanced:src") {
				return Bool.True
			}
		}
		Bool.False
	}

	## Whether the app's own code imports `pf.Wasm` (other apps' server halves), so its release's host
	## runs wasm modules: its .roc and .rocx files, not its build's, its data's or a hidden
	## directory's (a package of rocx's own uses none).
	runs_wasm! : Str => Bool
	runs_wasm! = |dir| {
		for name in Fs.entries!(dir) {
			path = Fs.join([dir, name])
			if Fs.is_dir!(path) {
				if !(name.starts_with(".") or ["build", "dist", "node_modules", "data", "Generated"].contains(name)) and Release.runs_wasm!(path) {
					return Bool.True
				}
			} else if (name.ends_with(".roc") or name.ends_with(".rocx")) and Release.imports_wasm(Fs.read_or_empty!(path)) {
				return Bool.True
			}
		}
		Bool.False
	}

	## Whether a module's text imports `pf.Wasm` (on a line of its own, not in a comment).
	imports_wasm : Str -> Bool
	imports_wasm = |text| text.split_on("\n").any(
		|line| {
			import_line = Text.trim(line)
			import_line == "import pf.Wasm" or import_line.starts_with("import pf.Wasm ")
		},
	)

	## The database engines among a release's host's features (D-104), as its message says them
	## (`SQLite and Postgres`); its other features (photos' copies, wasm) it says apart.
	engines_said : List(Hosts.Feature) -> Str
	engines_said = |features| {
		names = features.join_map(
			|feature|
				match feature {
					Turso => ["Turso"]
					Postgres => ["Postgres"]
					Images | Wasm => []
				},
		)
		if (Hosts.all_engines.all(|engine| features.contains(engine))) "every database engine" else Str.join_with(["SQLite"].concat(names), " and ")
	}
}

expect Release.imports_wasm("import pf.Server\nimport pf.Wasm\n")
expect Release.engines_said([]) == "SQLite" and Release.engines_said([Postgres, Images, Wasm]) == "SQLite and Postgres"
expect Release.engines_said([Turso, Postgres, Wasm]) == "every database engine" and Release.engines_said([Images]) == "SQLite"
expect Release.imports_wasm("\timport pf.Wasm exposing [App]\n")
expect !Release.imports_wasm("## import pf.Wasm, as a sample says\nimport pf.Server\n")
expect !Release.imports_wasm("import pf.WasmLike\n")
expect Release.compresses("/dist/static/rocx/app.wasm")
expect Release.compresses("/dist/static/rocx/styles-0123456789abcdef.css")
expect Release.compresses("/dist/static/Logo.SVG")
expect !Release.compresses("/dist/static/photo.webp")
expect !Release.compresses("/dist/static/fonts/text.woff2")
expect !Release.compresses("/dist/static/rocx/app.wasm.gz")
expect !Release.compresses("/dist/static/js")
