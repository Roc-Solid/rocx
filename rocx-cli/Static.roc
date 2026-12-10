## `rocx build [dir] --static [--out dist] [--base /path/] [--route <path>]… [--built <build>] [--
## server options…]` (D-073, D-107): the app as static files, for a host with no server (GitHub
## Pages, a CDN, a benchmark's folder). rocx builds the app as for production (its code generated,
## the server from Roc's dev backend, the browser's wasm optimized for size), starts its server on a free port, and asks it
## for every page: `/`, each page whose path has no params, each `--route`, and every page those
## link to (`<a href>` on this site), each written as `<path>/index.html` with its URLs under
## `--base`; what a `--route` or a link answers that isn't a page (`/openapi.json`) is written at its
## path. A page carries the answers to the GETs it read while it rendered, so it shows them with no
## server. Then `404.html` (what a path nothing answers shows), the plugins' files, and the files
## pages load (`static/`, and `rocx/`: start.js, the wasm, the stylesheet). The copy is
## made beside `out` and put in its place at the end: a build that fails leaves the one before.
##
## `--built <build>` skips the build: `<build>/server` and `<build>/client/static` are the app's,
## built already (the docs site's build makes its own). What follows `--` goes to the server.
import pf.Child
import pf.Cmd
import pf.Events
import pf.File
import pf.Http
import pf.Stderr
import pf.Time
import pf.Wasm
import Build
import Dev
import Fs
import Hosts
import Remap
import Minify
import Problem
import Routes
import Shake
import Term
import Text
import Value

Static := [].{

	usage : Str
	usage = "usage: rocx build [dir] --static [--out dist] [--base /path/] [--route <path>]… [--built <build>] [-- server options…]"

	## What `rocx build … --static` was asked (`BuildArgs.read`): the app's directory, where the copy
	## goes, the base it is served under (`/` or `/docs/`), paths to ask for besides the pages, the
	## build to use (none: build one), and the server's own options. Paths are absolute.
	Asked : { dir : Str, out : Str, base : Str, routes : List(Str), built : [Some(Str), None], flags : List(Str) }

	## `rocx build [dir] --static …`, as `BuildArgs.read` read it, with the home of this rocx
	## (`rocx`; the app's root, `Hosts.root_of!`, builds it): exit 1 when the build or a page fails.
	run! : Asked, Str => Try({}, [Exit(I32)])
	run! = |asked, rocx| {
		cwd = Fs.cwd!()
		styled = Term.styled!()
		Term.header!(styled, "rocx build --static", ["${Fs.basename(Fs.real!(asked.dir))} → ${Static.shown(cwd, asked.out)}/", if (asked.base == "/") "" else "for ${asked.base}"])
		match Static.made!(asked, cwd, rocx) {
			Ok(made) => {
				_ = Stderr.line!("")
				_ = Stderr.line!("  ${Static.shown(cwd, asked.out)}/  ${Static.count(made.pages, "page")} and ${Static.count(made.files, "file")}")
				for note in made.notes {
					Term.warn!(styled, note)
				}
				Term.next!(styled, "Serve", ["${Static.shown(cwd, asked.out)}/ from any static host${if (asked.base == "/") "" else ", at ${asked.base}"}"])
				Ok({})
			}
			Err(Failed(message)) => {
				_ = Stderr.line!("")
				_ = Stderr.line!("rocx build --static: ${message}")
				Err(Exit(1))
			}
		}
	}

	## The copy made: how many pages and files, and what to note (what the copy lacks).
	made! : Asked, Str, Str => Try({ pages : U64, files : U64, notes : List(Str) }, [Failed(Str)])
	made! = |asked, cwd, rocx| {
		styled = Term.styled!()
		shown_dir = Static.shown(cwd, asked.dir)
		if !File.is_dir!(Fs.join([asked.dir, "routes"])) {
			return Err(Failed("${shown_dir} has no routes/: give the app's directory"))
		}
		dir = Fs.real!(asked.dir)
		if Static.holds(asked.out, [dir, cwd]) {
			return Err(Failed("${Static.shown(cwd, asked.out)} holds the app or this directory: the copy replaces what is there, so give a directory of its own (dist)"))
		}
		if File.is_dir!(asked.out) and !Fs.entries!(asked.out).is_empty() and !File.exists!(Fs.join([asked.out, "index.html"])) {
			return Err(Failed("${Static.shown(cwd, asked.out)} isn't empty and has no index.html: the copy replaces what is there, so give a directory of its own, or empty this one"))
		}
		routes = Fs.join([dir, "routes"])
		table = match Routes.route_table(Routes.find_route_files!(routes)) {
			Ok(found) => found
			Err(Problem(problem)) => return Err(Failed(Problem.said!(Problem.under(problem, dir), cwd)))
		}
		if table.pages.is_empty() {
			return Err(Failed("${shown_dir} has no pages (routes/+page.rocx): there is nothing to write as static files"))
		}
		built_at = match asked.built {
			Some(given) => given
			None => {
				at = Fs.join([dir, "build", "static"])
				Static.build!(dir, at, Hosts.root_of!(dir, rocx))?
				at
			}
		}
		server = Fs.join([built_at, "server"])
		client_static = Fs.join([built_at, "client", "static"])
		if !File.exists!(server) or !File.exists!(Fs.join([client_static, "rocx", "app.wasm"])) {
			return Err(Failed("${Static.shown(cwd, built_at)} has no server, or no client/static/rocx/app.wasm: a build has both"))
		}
		app_static = Fs.join([dir, "static"])
		# The order the server is given them: the first that has a file answers it.
		served = [client_static].concat(if (File.is_dir!(app_static)) [app_static] else [])
		var $sources = []
		for file in Routes.routed_files(table) {
			$sources = $sources.append({ file, defs: Routes.definitions(Fs.read_or_empty!(Fs.join([routes, file]))) })
		}
		guarded = Static.own_middleware(table, $sources)
		stage = "${asked.out}.building"
		Fs.delete_all!(stage)
		# enhanced:src's copies (D-125) are kept beside the build, from one static build to the next.
		images = Fs.join([dir, "build", "images"])
		job = { server, served, flags: asked.flags, log: Fs.join([built_at, "static-server.log"]), stage, base: asked.base, routes: asked.routes, pages: Static.plain_pages(table, guarded), guarded, images }
		copied = match Term.step!(styled, "pages rendered", || Static.prerender!(job)) {
			Ok(done) => done
			Err(Failed(why)) => {
				Fs.delete_all!(stage)
				return Err(Failed(why))
			}
		}
		# Files last, as the server answers a path with its file before its page; the first directory wins.
		for each in served.fold([], |reversed, each| reversed.prepend(each)) {
			match File.copy!(each, stage) {
				Ok({}) => {}
				Err(CantCopy(why)) => return Err(Failed(why))
			}
		}
		Fs.delete_all!(asked.out)
		match File.rename!(stage, asked.out) {
			Ok({}) => {}
			Err(CantRename(why)) => return Err(Failed(why))
		}
		Ok({ pages: copied.pages, files: copied.files, notes: copied.notes.concat(Static.notes(Routes.route_list(table, $sources), table, guarded, copied.written)) })
	}

	## A path as `cwd` names it: relative if it is under `cwd` (`.` for `cwd` itself), else whole.
	shown : Str, Str -> Str
	shown = |cwd, path| {
		way = Fs.relative(cwd, path)
		if (way.is_empty()) "." else if (way.starts_with("..")) path else way
	}

	## Whether `out` is one of `kept`, or a directory above one: replacing it would delete it.
	holds : Str, List(Str) -> Bool
	holds = |out, kept| {
		at = Fs.normalize(out).drop_suffix("/")
		at.is_empty() or kept.any(|each| Static.within(Fs.normalize(each).drop_suffix("/"), at))
	}

	## Whether `path` is `at` or under it.
	within : Str, Str -> Bool
	within = |path, at| path == at or path.starts_with("${at}/")

	## `3 pages`, `1 file`.
	count : U64, Str -> Str
	count = |n, what| "${n.to_str()} ${what}${if (n == 1) "" else "s"}"

	# ---- Building ----

	## The app at `dir` built into `build`, as for production: rocx build (the browser's copy in
	## `build/client`, no stories), the server's host when it changed, the server from Roc's dev
	## backend (it only renders the pages, here; its build takes a fraction of LLVM's), and the
	## browser's wasm optimized for size, lambda sets specialized (as the docs site's is). `rocx` is the
	## app's root (`Hosts.root_of!`).
	build! : Str, Str, Str => Try({}, [Failed(Str)])
	build! = |dir, into, rocx| {
		styled = Term.styled!()
		client = Fs.join([into, "client"])
		main = Fs.join([dir, "main.roc"])
		if !File.exists!(main) {
			Dev.write_main!(dir, main, rocx)
		}
		generated = Term.step!(
			styled,
			"app modules",
			||
				match Build.build!([dir], { client: Some(client), cwd: Fs.cwd!(), dev: Bool.False, release: Bool.True, rocx }) {
					Ok(built) if Build.ok(built) => Ok(Build.said!(built, Fs.cwd!()))
					Ok(built) => Err(Failed("${Str.join_with(Build.said!(built, Fs.cwd!()), "\n")}\nrocx build failed"))
					Err(Failed(message)) => Err(Failed("Error: ${message}\nrocx build failed"))
				},
		)?
		if !generated.is_empty() {
			_ = Stderr.line!(Str.join_with(generated, "\n"))
		}
		tools = Dev.tools!(rocx)?
		# An app with two or more pages is cut by page (D-226), which takes a linker: said now.
		Static.linker!(tools, client)?
		Term.step!(styled, "server host", || Hosts.server_host!(rocx, tools.target))?
		Term.step!(styled, "server · for rendering", || Static.roc_build!(tools, ["--target=${Hosts.target_name(tools.target)}", "--opt=dev", "--output=${Fs.join([into, "server"])}", main], "the server's build"))?
		client_main = Fs.join([client, "main.roc"])
		if !File.exists!(client_main) {
			return Err(Failed("rocx build wrote no browser's copy (${client_main}): the app has no pages"))
		}
		Term.step!(
			styled,
			"browser wasm · for size",
			|| Static.browser!(tools, dir, client, "size"),
		)
	}

	## The app's browser wasm for a release (`rocx build`, `--static`), at `level`: on a host with the
	## engine's features its code uses alone (`features!`, Hosts.roc's `web_host_for!`), its
	## start.js with only what that wasm reaches (`shake!`). An app with two or more pages (its
	## browser's program is the paged root's, D-226) is cut by page and by `<Lazy>` part (D-254,
	## `split!`): app.wasm is then main, with the chunks and the manifest beside it. A one-page app,
	## and one with nothing to move, come out as one file, as before (its parts' code is in it).
	browser! : Dev.Tools, Str, Str, Str => Try({}, [Failed(Str)])
	browser! = |tools, home, client, level| {
		features = Static.features!(home, client)
		shaken = Hosts.web_host_for!(tools.rocx, tools.zig, features)?
		own = Fs.join([tools.rocx, "web", "platform", "main.roc"])
		# Roc knows a dependency by its real path, whichever way the app reached it (a `.rocx` link).
		replaced = if (shaken == own) [] else ["--replace-dep", Fs.real!(own), shaken]
		program = Build.browser_program!(client)
		wasm = Fs.join([client, "static", "rocx", "app.wasm"])
		cut =
			if Fs.basename(program) == Build.browser_program_name {
				Static.split!(tools, { program, built_on: shaken, own, level, out: Fs.dirname(wasm), scratch: Fs.join([Fs.dirname(client), "split"]) })?
			} else {
				Whole
			}
		match cut {
			Cut => {}
			Whole => {
				Build.unsplit!(Fs.dirname(wasm))
				Static.browser_build!(tools, program, wasm, level, replaced)?
			}
		}
		Static.shake!(tools.rocx, client, features)
	}

	## What `linked!` and `split!` are asked: the browser's program, the platform it is built on
	## (the host with the app's features: its main.roc) and rocx's own, which it takes the place of,
	## the optimization level, where the split's files go, and a folder for what is made on the way.
	Cutting : { program : Str, built_on : Str, own : Str, level : Str, out : Str, scratch : Str }

	## The app's browser wasm cut by page (D-226) and by `<Lazy>` part (D-254), into `out`: main as
	## app.wasm, the chunks (`chunk-<hash>.wasm`) and the manifest (`pages.txt`), and a line of what
	## was made. `Whole` when it isn't cut, and the caller builds the one wasm: there is nothing to
	## move (every function is reached by every page, or by none).
	split! : Dev.Tools, Cutting => Try([Cut, Whole], [Failed(Str)])
	split! = |tools, asked| {
		linked = Static.linked!(tools, asked)?
		match Wasm.split!({ linked: linked.linked, host: linked.host, out: asked.out }) {
			Err(CantSplit(why)) => Err(Failed("the browser's wasm wasn't split: ${why}"))
			Ok(made) if made.chunks == 0 => Ok(Whole)
			Ok(made) => {
				parts = if (made.parts > 0) "${Static.count(made.parts, "<Lazy> part")}, " else ""
				Term.note!("  ${Term.green(Term.styled!(), "✓")} browser wasm · split · ${Static.count(made.pages, "page")}, ${parts}${Static.count(made.chunks, "chunk")}, main ${(made.main / 1024).to_str()} KB")
				Ok(Cut)
			}
		}
	}

	## The app's browser wasm as the linker makes it with its relocations kept (wasm-ld's
	## `--emit-relocs`), which the splitter reads, and the host's object it was linked with. This is
	## the one place that knows how such a module is had (D-226): the app's object from a copy of the
	## platform whose wasm32 output is an archive (`roc build` then writes the host's object and the
	## app's, unlinked), linked here by Zig's wasm-ld (`tools.zig`: a clone's, or the one a release
	## carries, bin/zig). A rocx with no linker (an older release's layout) fails, saying so.
	linked! : Dev.Tools, Cutting => Try({ linked : Str, host : Str }, [Failed(Str)])
	linked! = |tools, asked| {
		Static.linker!(tools, Fs.dirname(asked.program))?
		members = Fs.join([asked.scratch, "members"])
		Fs.delete_all!(asked.scratch)
		Fs.make_dirs!(members)
		archive = Static.archive_platform!(asked.built_on, Fs.join([asked.scratch, "platform"]))?
		library = Fs.join([asked.scratch, "app.a"])
		Static.roc_build!(tools, ["--target=wasm32", "--opt=${asked.level}", "--specialize=yes", "--output=${library}", asked.program, "--replace-dep", Fs.real!(asked.own), archive], "the browser's build")?
		_ = Hosts.run!(Cmd.new(tools.zig).args(["ar", "x", library]).cwd(members), "zig ar x ${library}")?
		host = Fs.join([members, "host.wasm"])
		object =
			match Fs.entries!(members).find_first(|name| name.ends_with(".o")) {
				Ok(name) => Fs.join([members, name])
				Err(_) => return Err(Failed("the browser's build wrote no object for the app into ${library}"))
			}
		linked = Fs.join([asked.scratch, "linked.wasm"])
		_ = Hosts.run!(Cmd.new(tools.zig).args(Static.link_args(Fs.read_or_empty!(archive), { out: linked, host, object })), "zig wasm-ld (the browser's wasm, its relocations kept)")?
		Ok({ linked, host })
	}

	## Whether this rocx can link the browser's wasm of the app whose browser's copy is `client`: an
	## app with two or more pages (its copy has a paged program, D-226) is cut by page, from a module
	## rocx links itself, with Zig (`tools.zig`). A rocx with none (an older release's layout: no
	## bin/zig) says so, before anything is built.
	linker! : Dev.Tools, Str => Try({}, [Failed(Str)])
	linker! = |tools, client| {
		if File.exists!(Fs.join([client, Build.browser_program_name])) and tools.zig != "zig" and !File.exists!(tools.zig) {
			Err(Failed("the app's browser wasm can't be linked: this rocx has no linker (${tools.zig} isn't there). A release of rocx has one beside its compiler, bin/zig: install this version again (the installer, or `rocx upgrade`); in a clone, `just setup`"))
		} else {
			Ok({})
		}
	}

	## The arguments rocx gives `zig wasm-ld` to link an app's browser wasm, its relocations kept
	## (`linked!`). They are the compiler's own for a wasm32 link, copied: the pinned fork's
	## `src/cli/linker.zig`, its `.freestanding` arm (no entry, unused sections dropped, undefined
	## functions imported, the stack first with memory capped below the addresses a wrapped stack
	## pointer lands at, `stackFirstMaximumMemory`; the stack's bounds and pointer exported,
	## `wasmStackExports`; the platform header's exports and stack size; the host's object whole,
	## then the app's), but for two: `--emit-relocs`, and `--strip-debug` where the compiler says
	## `--strip-all`, which would take the symbols the relocations name. When the pin moves, compare
	## the two (TODO.md's pin-bump line): test/link.test.mjs fails when a module linked so and the
	## compiler's own differ in what can be compared. `header`: the platform's main.roc, for its
	## wasm32 exports and stack size.
	link_args : Str, { out : Str, host : Str, object : Str } -> List(Str)
	link_args = |header, files| {
		stack = U64.from_str(Static.header_value(header, "initial_stack_size")) ?? 1048576
		usable = 4294967296 - stack
		["wasm-ld", "-o", files.out, "--strip-debug", "--no-demangle", "--emit-relocs", "--no-entry", "--gc-sections", "--import-undefined", "--stack-first", "--max-memory=${(usable - usable % 65536).to_str()}", "--export=__stack_pointer", "--export=__stack_low", "--export=__stack_high", "-z", "stack-size=${stack.to_str()}"]
			.concat(Static.header_list(header, "exports").map(|name| "--export=${name}"))
			.concat(["--whole-archive", files.host, "--no-whole-archive", files.object])
	}

	## A copy of the platform at `main` (its main.roc) whose wasm32 output is an archive, in `into`
	## (a build's own folder: an installed rocx's platform can't be written beside): its modules and
	## its host's object. Its main.roc.
	archive_platform! : Str, Str => Try(Str, [Failed(Str)])
	archive_platform! = |main, into| {
		source = Fs.dirname(main)
		for name in Fs.entries!(source) {
			if name.ends_with(".roc") and name != "main.roc" {
				Hosts.copy_if_changed!(Fs.join([source, name]), Fs.join([into, name]))?
			}
		}
		Hosts.copy_if_changed!(Fs.join([source, "targets", "wasm32", "host.wasm"]), Fs.join([into, "targets", "wasm32", "host.wasm"]))?
		shared = "inputs: [\"host.wasm\", app],\n\t\t\toutput: Shared,"
		header = Fs.read_or_empty!(main)
		if !header.contains(shared) {
			return Err(Failed("${main}: its wasm32 target isn't written as rocx expects (`${shared}`), so no copy of it builds an archive"))
		}
		to = Fs.join([into, "main.roc"])
		match File.write!(to, header.replace_first(shared, "inputs: [\"host.wasm\", app],\n\t\t\toutput: Archive,")) {
			Ok({}) => Ok(to)
			Err(CantWrite(why)) => Err(Failed(why))
		}
	}

	## The names in a platform header's list `name: ["a", "b"]`, on one line.
	header_list : Str, Str -> List(Str)
	header_list = |header, name|
		match Text.lines(header).find_first(|line| Text.trim(line).starts_with("${name}: [")) {
			Ok(line) => Text.trim(line).drop_prefix("${name}: [").split_on("]").first().map_ok(|inside| inside.split_on(",").map(|each| Text.trim(each).drop_prefix("\"").drop_suffix("\"")).keep_if(|each| !each.is_empty())) ?? []
			Err(_) => []
		}

	## The value of a platform header's `name: value,` line.
	header_value : Str, Str -> Str
	header_value = |header, name|
		match Text.lines(header).find_first(|line| Text.trim(line).starts_with("${name}: ")) {
			Ok(line) => Text.trim(line).drop_prefix("${name}: ").drop_suffix(",")
			Err(_) => ""
		}

	## The browser's wasm, at `level` (`size` for a release, D-111: `rocx build --opt` may say
	## another) with its lambda sets specialized (smaller with brotli), on the platform `replaced`
	## says (a host with fewer features, `browser!`).
	browser_build! : Dev.Tools, Str, Str, Str, List(Str) => Try({}, [Failed(Str)])
	browser_build! = |tools, client_main, wasm, level, replaced|
		Static.roc_build!(tools, ["--target=wasm32", "--opt=${level}", "--specialize=yes", "--output=${wasm}", client_main].concat(replaced), "the browser's build")

	## start.js with only what the app's wasm reaches (`Shake`, D-087): web/engine.js's members no
	## import the wasm has and no kept code names, and the lines of the features it doesn't use
	## (`//#<feature>`), then web/start.js, minified as rocx build writes it. The loader of a wasm
	## split by page (`//#split`, D-226) is kept where this build was split, and left out otherwise.
	shake! : Str, Str, List(Str) => Try({}, [Failed(Str)])
	shake! = |rocx, client, features| {
		dir = Fs.join([client, "static", "rocx"])
		engine =
			match File.read!(Fs.join([rocx, "web", "engine.js"])) {
				Ok(text) => text
				Err(CantRead(why)) => return Err(Failed(why))
			}
		wasm =
			match File.read_bytes!(Fs.join([dir, "app.wasm"])) {
				Ok(bytes) => bytes
				Err(CantRead(why)) => return Err(Failed(why))
			}
		# The loader of a wasm split by page (D-226), where this build's is: its manifest is beside it.
		used = if (File.exists!(Fs.join([dir, "pages.txt"]))) features.append(Shake.split) else features
		shaken =
			match Shake.runtime(engine, Shake.wasm_imports(wasm), used) {
				Ok(text) => text
				Err(Unshaped(why)) => {
					Term.note!("  rocx: the engine's page side ships whole, as it can't be read to leave out what the app doesn't use: ${why}")
					engine
				}
			}
		match File.write!(Fs.join([dir, "start.js"]), Minify.js(Build.start_js(shaken, Shake.bootstrap(Fs.read_or_empty!(Fs.join([rocx, "web", "start.js"])), used)))) {
			Ok({}) => Ok({})
			Err(CantWrite(why)) => Err(Failed(why))
		}
	}

	## The engine's features (web/host's cargo features, `Shake.features`) the app uses, read from the
	## browser's copy of its code (its components, its modules) and its packages' (each folder its
	## header names): navigating in place (D-040), when it has more than one page or navigates
	## (`navigate!`, `<Navigate>`, `use_before_leave!`, `is_routing!`); live updates (`listen!`,
	## `subscribe!`, `say!`, `resync!`); transitions (`Html.transition`); drags (their data and
	## image, `Html.on_data`, a `dragstart` or `drop` handler); a pointer's point and the wheel's turn (`Html.on_point`, `Html.on_turn`);
	## frames (`on_frame!`); forms (a `<form>`); files (`Html.on_files`, a `type="file"`
	## input, `multipart`); templates (`Html.template`, which `rocx generate` writes for a list's
	## rows); `<Lazy>` parts (`Html.lazy`, D-254: web/host's alone). A browser package names no packages of its own (`package […] {}`). A word is a word wherever it is (a comment, a string): what it keeps is kept for
	## nothing, never left out for something.
	features! : Str, Str => List(Str)
	features! = |home, client| {
		pages = Static.files_under!(Fs.join([home, "routes"])).keep_if(|path| Routes.route_kind(Fs.basename(path)) == Ok(Page)).len()
		main = Fs.join([client, "main.roc"])
		package_dirs =
			match Build.app_header(Fs.read_or_empty!(main), Bool.False) {
				Ok(header) => Build.named_paths(header, Bool.False).keep_if(|each| !each.is_platform and (each.path.starts_with("./") or each.path.starts_with("../"))).map(|each| Fs.dirname(Fs.resolve(client, [each.path])))
				Err(NotFound) => []
			}
		var $code = ""
		for dir in [client].concat(package_dirs) {
			for path in Static.files_under!(dir) {
				if path.ends_with(".roc") {
					$code = $code.concat(Fs.read_or_empty!(path)).concat("\n")
				}
			}
		}
		code = $code
		uses = |words| words.any(|word| code.contains(word))
		[
			("live", uses(["listen!", "subscribe!", "say!", "resync!"])),
			("nav", pages > 1 or uses(["navigate!", "Navigate.", "before_leave!", "is_routing!"])),
			("motion", uses(["Html.transition"])),
			("drag", uses(["Html.drag_", "Html.on_data", "\"dragstart\"", "\"drop\""])),
			("point", uses(["Html.on_point", "Html.on_turn"])),
			("frames", uses(["on_frame!"])),
			("forms", uses(["\"form\""])),
			("files", uses(["Html.on_files", "\"type\", \"file\"", "multipart"])),
			("templates", uses(["Html.template"])),
			("lazy", uses(["Html.lazy"])),
		].keep_if(|(_, on)| on).map(|(feature, _)| feature)
	}

	## Every file under `dir`, its directories' too (none if it isn't one).
	files_under! : Str => List(Str)
	files_under! = |dir| {
		var $out = []
		for name in Fs.entries!(dir) {
			path = Fs.join([dir, name])
			$out = if (Fs.is_dir!(path)) $out.concat(Static.files_under!(path)) else $out.append(path)
		}
		$out
	}

	## `roc build`, its reports pointed into the .rocx files; warnings alone are shown, not fatal.
	roc_build! : Dev.Tools, List(Str), Str => Try({}, [Failed(Str)])
	roc_build! = |tools, args, what| {
		ran = match Cmd.new(tools.roc).args(["build"].concat(args)).env("NO_COLOR", "1").output!() {
			Ok(done) => done
			Err(CantStart(why)) => return Err(Failed("${what}: ${why}"))
		}
		said = Remap.remap!(ran.stdout.concat(ran.stderr))
		if ran.code != 0 and ran.code != 2 {
			return Err(Failed("${Text.trim_end(said)}\n${what} failed"))
		}
		lines = Text.lines(said)
		if !lines.any(|line| line.starts_with("0 errors and 0 warnings found")) {
			rest = lines.keep_if(|line| !Text.trim(line).is_empty())
			if !rest.is_empty() {
				Term.note!(Str.join_with(rest, "\n"))
			}
		}
		Ok({})
	}

	# ---- Asking the server ----

	## The routes of the pages behind a directory's middleware (`/members`, under a
	## `+middleware.roc` other than `routes/`'s, D-103): it answers each request as it comes (who is
	## asking?), so the copy has none of them, and no link is followed to one.
	own_middleware : Routes.Table, List(Routes.Source) -> List(Str)
	own_middleware = |table, _sources| table.pages.keep_if(|page| Routes.page_guarded(table, page)).map(|page| page.path)

	## The paths of the pages whose route has no params (`/`, `/about`; not `/blog/[slug]`) and no
	## middleware of its own (`guarded`).
	plain_pages : Routes.Table, List(Str) -> List(Str)
	plain_pages = |table, guarded| table.pages.keep_if(|page| page.params.is_empty() and !guarded.contains(page.path)).map(|page| page.path)

	## The server, the directories it serves files from, its options and its log; where the copy
	## is made, its base, the `--route`s, the paths of the pages to ask for (`plain_pages`), and the
	## routes no link is followed to (`guarded`).
	Run : { server : Str, served : List(Str), flags : List(Str), log : Str, stage : Str, base : Str, routes : List(Str), pages : List(Str), guarded : List(Str), images : Str }

	Copied : { pages : U64, files : U64, written : List(Str), notes : List(Str) }

	## The server started on a free port, its output in its log, asked for everything (`copy!`),
	## and stopped, whatever the asking came to; when that is a failure, what the server said is
	## shown with it.
	prerender! : Run => Try(Copied, [Failed(Str)])
	prerender! = |job| {
		port = match Http.free_port!() {
			Ok(free) => free.to_str()
			Err(NoPort(why)) => return Err(Failed("no free port for the app's server: ${why}"))
		}
		statics = job.served.join_map(|each| ["--static", each])
		# --debug: the server lists the plugins' files (`/__rocx/plugin-files`), for the copy.
		# --images-wait: a page has its photos' copies (enhanced:src, D-125), made as it renders, since
		# no next request would bring them.
		child = match Cmd.new(job.server).args(["--port", port, "--debug", "--images-wait", "--images-dir", job.images].concat(statics).concat(job.flags)).env("ROCX_LOG", "pretty").log(job.log).spawn!() {
			Ok(started) => started
			Err(CantStart(why)) => return Err(Failed("the app's server: ${why}"))
		}
		url = "http://127.0.0.1:${port}"
		copied = match Static.listening!(child, url) {
			Ok({}) => {
				asked = Static.copy!(url, job)
				Static.stop!(child)
				asked
			}
			Err(Ended(why)) => Err(Failed(why))
			Err(Failed(why)) => {
				Static.stop!(child)
				Err(Failed(why))
			}
		}
		match copied {
			Ok(done) => Ok(done)
			Err(Failed(why)) => {
				said = Text.lines(Fs.read_or_empty!(job.log)).keep_if(|line| !Text.trim(line).is_empty())
				Err(Failed(if (said.is_empty()) why else "${why}\nThe app's server said (${job.log}):\n${Str.join_with(said.drop_first(if (said.len() > 40) said.len() - 40 else 0), "\n")}"))
			}
		}
	}

	## Waits until the server answers (up to a minute): `Ended` when it ended first.
	listening! : Child, Str => Try({}, [Ended(Str), Failed(Str)])
	listening! = |child, url| {
		started = Time.now_ms!()
		while Time.now_ms!() - started < 60_000 {
			match Http.get!("${url}/__rocx/plugin-files", []) {
				Ok(_) => return Ok({})
				Err(_) => {}
			}
			match Events.next!(50) {
				Exited(id, code) if id == child.id() => return Err(Ended("the app's server ended (exit ${code.to_str()}) before it listened"))
				Signal(_) => return Err(Failed("stopped"))
				_ => {}
			}
		}
		Err(Failed("the app's server didn't listen within a minute"))
	}

	## SIGTERM, then up to ten seconds for it to end, then SIGKILL.
	stop! : Child => {}
	stop! = |child| {
		Child.terminate!(child)
		started = Time.now_ms!()
		while Time.now_ms!() - started < 10_000 {
			match Events.next!(100) {
				Exited(id, _) if id == child.id() => return {}
				_ => {}
			}
		}
		Child.kill!(child)
	}

	## What a browser asks for when it follows a link: a page where a path has a page and an
	## endpoint both.
	accept : Str
	accept = "accept: text/html,*/*;q=0.8"

	## Everything the server is asked for, written into `job.stage`: the plugins' files, then the
	## pages (and what `--route`s and links answer), then `404.html`. A page, a `--route` or a
	## plugin's file that doesn't answer 2xx fails the copy; a link that doesn't is a note.
	copy! : Str, Run => Try(Copied, [Failed(Str)])
	copy! = |url, job| {
		var $files = 0
		listed = Static.get!(url, "/__rocx/plugin-files", [])?
		files = match Value.parse(Str.from_utf8_lossy(listed.body)) {
			Ok(value) => Value.items(value).map(|each| Value.str(Value.field(each, "url")))
			Err(BadJson(why)) => return Err(Failed("the server's list of plugin files isn't JSON: ${why}"))
		}
		for file in files {
			answer = Static.get!(url, file, [])?
			if answer.status < 200 or answer.status >= 300 {
				return Err(Failed("GET ${file} (a plugin's file) answered ${answer.status.to_str()}"))
			}
			Static.write_bytes!(Fs.join([job.stage, Static.file_path(file)]), answer.body)?
			$files = $files + 1
		}
		var $queue = []
		for path in ["/"].concat(job.pages).concat(job.routes) {
			if !$queue.any(|queued| queued.path == path) {
				$queue = $queue.append({ path, linked_from: "" })
			}
		}
		var $pages = 0
		var $written = []
		var $notes = []
		# The photos' copies the pages name (enhanced:src, D-125), each once.
		var $copies = []
		var $i = 0
		while $i < $queue.len() {
			queued = $queue.get($i) ?? { path: "/", linked_from: "" }
			path = queued.path
			$i = $i + 1
			answer = Static.get!(url, path, [Static.accept])?
			if answer.status < 200 or answer.status >= 300 {
				if queued.linked_from.is_empty() {
					return Err(Failed("GET ${path} answered ${answer.status.to_str()}${if (job.routes.contains(path)) " (a --route)" else ""}"))
				}
				$notes = $notes.append("a link on ${queued.linked_from} to ${path} answered ${answer.status.to_str()}: not in the copy")
			} else if answer.content_type.starts_with("text/html") {
				html = Str.from_utf8_lossy(answer.body)
				file = if (Static.names_a_file(path)) Static.file_path(path) else Static.page_file(path)
				Static.write!(Fs.join([job.stage, file]), Static.under_base(html, job.base))?
				$pages = $pages + 1
				$written = $written.append(path)
				for copy in Static.image_copies(html) {
					if !$copies.contains(copy) {
						$copies = $copies.append(copy)
					}
				}
				for link in Static.links(html) {
					if !$queue.any(|each| each.path == link) and !job.guarded.any(|route| Routes.matches(route, link)) {
						$queue = $queue.append({ path: link, linked_from: path })
					}
				}
			} else if !Static.names_a_file(path) and (path == "/" or path.ends_with("/")) {
				$notes = $notes.append("${path} answered ${answer.content_type}, not a page: a file needs a name, so it isn't in the copy")
			} else {
				Static.write_bytes!(Fs.join([job.stage, Static.file_path(path)]), answer.body)?
				$files = $files + 1
				$written = $written.append(path)
			}
		}
		for copy in $copies {
			answer = Static.get!(url, copy, [])?
			if answer.status < 200 or answer.status >= 300 {
				return Err(Failed("GET ${copy} (a photo's copy a page names) answered ${answer.status.to_str()}"))
			}
			Static.write_bytes!(Fs.join([job.stage, Static.file_path(copy)]), answer.body)?
			$files = $files + 1
		}
		# What a path nothing answers shows: static hosts serve 404.html there.
		missing = Static.get!(url, "/404", [Static.accept])?
		if missing.content_type.starts_with("text/html") {
			Static.write!(Fs.join([job.stage, "404.html"]), Static.under_base(Str.from_utf8_lossy(missing.body), job.base))?
		}
		Ok({ pages: $pages, files: $files, written: $written, notes: $notes })
	}

	get! : Str, Str, List(Str) => Try(Http.Answer, [Failed(Str)])
	get! = |url, path, headers|
		match Http.get!("${url}${path}", headers) {
			Ok(answer) => Ok(answer)
			Err(CantGet(why)) => Err(Failed(why))
		}

	write! : Str, Str => Try({}, [Failed(Str)])
	write! = |path, text|
		match File.write!(path, text) {
			Ok({}) => Ok({})
			Err(CantWrite(why)) => Err(Failed(why))
		}

	write_bytes! : Str, List(U8) => Try({}, [Failed(Str)])
	write_bytes! = |path, bytes|
		match File.write_bytes!(path, bytes) {
			Ok({}) => Ok({})
			Err(CantWrite(why)) => Err(Failed(why))
		}

	# ---- Pages as files ----

	## The file a page's path is written to: `/` is `index.html`, `/about` `about/index.html`.
	page_file : Str -> Str
	page_file = |path| {
		inner = Static.file_path(path).drop_suffix("/")
		if (inner.is_empty()) "index.html" else "${inner}/index.html"
	}

	## Whether a path names a file (its last part has a dot after its first character:
	## `/openapi.html`, `/sitemap.xml`), which the copy writes at its path, a page or not; a page at
	## any other path is its directory's index.html.
	names_a_file : Str -> Bool
	names_a_file = |path| {
		last = path.split_on("/").last() ?? ""
		last.to_utf8().drop_first(1).contains('.')
	}

	## A path as a file under the copy: without its leading `/`, `%XX` decoded (a static host
	## decodes the URL it is asked for before it looks for the file).
	file_path : Str -> Str
	file_path = |path| {
		bytes = path.drop_prefix("/").to_utf8()
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			byte = Text.at(bytes, $i)
			high = Static.hex_digit(Text.at(bytes, $i + 1)) ?? 16
			low = Static.hex_digit(Text.at(bytes, $i + 2)) ?? 16
			if byte == '%' and high < 16 and low < 16 {
				$out = $out.append(high * 16 + low)
				$i = $i + 3
			} else {
				$out = $out.append(byte)
				$i = $i + 1
			}
		}
		Str.from_utf8_lossy($out)
	}

	hex_digit : U8 -> Try(U8, [NotHex])
	hex_digit = |byte|
		if byte >= '0' and byte <= '9' {
			Ok(byte - '0')
		} else if byte >= 'a' and byte <= 'f' {
			Ok(byte - 'a' + 10)
		} else if byte >= 'A' and byte <= 'F' {
			Ok(byte - 'A' + 10)
		} else {
			Err(NotHex)
		}

	## The page with its URLs under `base`: an `href`, `src` or `action` attribute (in double
	## quotes, after a space) whose URL begins with one `/` begins with `base` instead. As the
	## browser's runtime writes the ones it makes (`written`), and its start.js finds the rest
	## beside itself.
	under_base : Str, Str -> Str
	under_base = |html, base| {
		if base == "/" {
			return html
		}
		bytes = html.to_utf8()
		with_base = base.to_utf8()
		names = ["href=\"/".to_utf8(), "src=\"/".to_utf8(), "action=\"/".to_utf8()]
		srcset = "srcset=\"".to_utf8()
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			byte = Text.at(bytes, $i)
			$out = $out.append(byte)
			$i = $i + 1
			if byte == ' ' or byte == '\n' or byte == '\t' or byte == '\r' {
				match names.find_first(|name| Text.starts_with_at(bytes, name, $i)) {
					Ok(name) if Text.at(bytes, $i + name.len()) != '/' => {
						# The name and its quote, then the base for the `/`.
						$out = $out.concat(Text.slice(bytes, $i, $i + name.len() - 1)).concat(with_base)
						$i = $i + name.len()
					}
					_ =>
						if Text.starts_with_at(bytes, srcset, $i) {
							# A `srcset` (enhanced:src's, D-125): each of its URLs that begins with one `/`.
							$out = $out.concat(srcset)
							$i = $i + srcset.len()
							# At a candidate's start: the attribute's, or after a `,` and any spaces.
							var $start = Bool.True
							while $i < bytes.len() and Text.at(bytes, $i) != '"' {
								at = Text.at(bytes, $i)
								if $start and at == '/' and Text.at(bytes, $i + 1) != '/' {
									$out = $out.concat(with_base)
									$start = Bool.False
								} else {
									$out = $out.append(at)
									$start = at == ',' or ($start and at == ' ')
								}
								$i = $i + 1
							}
						}
				}
			}
		}
		Str.from_utf8_lossy($out)
	}

	## The photos' copies a page names (enhanced:src's, D-125): each URL of a `srcset` attribute (after
	## a space, in double quotes) that is under `/rocx/images/`, once, in order. Text that names the
	## path (a page about it) isn't a copy.
	image_copies : Str -> List(Str)
	image_copies = |html| {
		bytes = html.to_utf8()
		attribute = "srcset=\"".to_utf8()
		prefix = "/rocx/images/".to_utf8()
		var $found = []
		var $i = 0
		while $i < bytes.len() {
			at = Text.at(bytes, $i)
			$i = $i + 1
			if (at == ' ' or at == '\n' or at == '\t' or at == '\r') and Text.starts_with_at(bytes, attribute, $i) {
				$i = $i + attribute.len()
				end = Text.run_end(bytes, $i, |b| b != '"')
				for candidate in Text.cut(bytes, $i, end).split_on(",") {
					url = Text.trim(candidate).split_on(" ").first() ?? ""
					if url.starts_with("/rocx/images/") and url.to_utf8().len() > prefix.len() and !$found.contains(url) {
						$found = $found.append(url)
					}
				}
				$i = end
			}
		}
		$found
	}

	## The paths a page's links (`<a href="/…">`) lead to on this site, each once, in order: no
	## other site's, no fragment or query (a static file is one page whatever the query), none under
	## `/rocx/` or `/__rocx/` (the runtime's and the server's own).
	links : Str -> List(Str)
	links = |html| {
		bytes = html.to_utf8()
		var $found = []
		var $i = 0
		while $i < bytes.len() {
			match Text.index_of(bytes, "<a".to_utf8(), $i) {
				Err(NotFound) => {
					$i = bytes.len()
				}
				Ok(at) => {
					end = match Text.index_of_byte(bytes, '>', at) {
						Ok(found) => found
						Err(NotFound) => bytes.len()
					}
					$i = end
					after = Text.at(bytes, at + 2)
					if after == ' ' or after == '\n' or after == '\t' or after == '\r' {
						tag = Text.slice(bytes, at, end)
						match Static.href(tag) {
							Ok(link) if !$found.contains(link) => {
								$found = $found.append(link)
							}
							_ => {}
						}
					}
				}
			}
		}
		$found
	}

	## An `<a …>` tag's `href`, if it is a path on this site (see `links`).
	href : List(U8) -> Try(Str, [NotOurs])
	href = |tag| {
		var $at = 0
		var $start = 0
		while $start == 0 and $at < tag.len() {
			match Text.index_of(tag, "href=\"".to_utf8(), $at) {
				Ok(found) if found > 0 and Text.is_space_at(tag, found - 1) => {
					$start = found + 6
				}
				Ok(found) => {
					$at = found + 1
				}
				Err(NotFound) => {
					$at = tag.len()
				}
			}
		}
		if $start == 0 {
			return Err(NotOurs)
		}
		stop = match Text.index_of_byte(tag, '"', $start) {
			Ok(found) => found
			Err(NotFound) => return Err(NotOurs)
		}
		value = Text.cut(tag, $start, stop).replace_each("&amp;", "&")
		path = (value.split_on("#").first() ?? "").split_on("?").first() ?? ""
		if !path.starts_with("/") or path.starts_with("//") or path.starts_with("/rocx/") or path.starts_with("/__rocx/") {
			Err(NotOurs)
		} else {
			Ok(path)
		}
	}

	# ---- What a static host can't do ----

	## Notes on what the copy doesn't have: what only a server answers (a method that writes, a
	## stream, a channel, a handler of every method), the pages behind middleware of their own,
	## and each page with params none of whose paths was reached.
	notes : List(Routes.Row), Routes.Table, List(Str), List(Str) -> List(Str)
	notes = |rows, table, guarded, written| {
		served = rows.keep_if(|row| row.method != Method(Get) and Routes.row_path_of(row.path) != None).map(|row| "${Routes.row_method(row.method)} ${Routes.row_path(row.path)}")
		server_note = if (served.is_empty()) [] else ["not in the copy, as only a server answers them: ${Str.join_with(served, ", ")}"]
		unreached = table.pages.keep_if(|page| !page.params.is_empty() and !guarded.contains(page.path) and !written.any(|path| Routes.matches(page.path, path))).map(
			|page| "no page of ${page.path} was written: link to one from a page, or name it (--route ${Static.example_path(page.path)})",
		)
		guarded_note = if (guarded.is_empty()) [] else ["not in the copy, as a directory's middleware answers each request as it comes: ${Str.join_with(guarded, ", ")}"]
		server_note.concat(guarded_note).concat(unreached)
	}

	## A route's path with each param as `<name>` (`/blog/<slug>`), for a note.
	example_path : Str -> Str
	example_path = |path| Str.join_with(path.split_on("/").map(|part| if (part.starts_with("[") and part.ends_with("]")) "<${part.drop_prefix("[").drop_suffix("]")}>" else part), "/")
}

expect Static.page_file("/") == "index.html"
expect Static.page_file("/about") == "about/index.html"
expect Static.page_file("/blog/hello/") == "blog/hello/index.html"
expect Static.page_file("/notes/a%20b") == "notes/a b/index.html"
expect Static.file_path("/openapi.json") == "openapi.json"
expect Static.file_path("/100%") == "100%"
expect Static.names_a_file("/openapi.html") and Static.names_a_file("/blog/feed.xml")
expect !Static.names_a_file("/") and !Static.names_a_file("/about") and !Static.names_a_file("/.well-known") and !Static.names_a_file("/v1.2/")

expect Static.under_base("<a href=\"/syntax\">x</a> <img\nsrc=\"/logo.svg\"> <a href=\"//cdn/x\"> <form action=\"/go\">", "/docs/") == "<a href=\"/docs/syntax\">x</a> <img\nsrc=\"/docs/logo.svg\"> <a href=\"//cdn/x\"> <form action=\"/docs/go\">"
expect Static.under_base("<a href=\"/\">home</a> data-href=\"/x\"", "/b/") == "<a href=\"/b/\">home</a> data-href=\"/x\""
expect Static.under_base("<img src=\"/a.jpg\" srcset=\"/rocx/images/0123456789abcdef-160.webp 160w, /rocx/images/0123456789abcdef-320.webp 320w\">", "/docs/") == "<img src=\"/docs/a.jpg\" srcset=\"/docs/rocx/images/0123456789abcdef-160.webp 160w, /docs/rocx/images/0123456789abcdef-320.webp 320w\">"
expect Static.under_base("<img srcset=\"//cdn/a.webp 1x,/b.webp 2x\">", "/d/") == "<img srcset=\"//cdn/a.webp 1x,/d/b.webp 2x\">"
expect Static.image_copies("<img srcset=\"/rocx/images/0123456789abcdef-160.webp 160w, /rocx/images/0123456789abcdef-320.webp 320w\"><img srcset=\"/rocx/images/0123456789abcdef-160.webp 160w\">") == ["/rocx/images/0123456789abcdef-160.webp", "/rocx/images/0123456789abcdef-320.webp"]
expect Static.image_copies("<p>served at <code>/rocx/images/…</code></p><img srcset=\"/a-2x.webp 2x\">") == []
expect Static.under_base("<a href=\"/x\">", "/") == "<a href=\"/x\">"

expect Static.links("<a href=\"/about\">A</a><a class=\"x\" href=\"/blog/one?x=1#top\">B</a><a href=\"https://roc-lang.org\">R</a><a href=\"/about\">again</a><abbr href=\"/no\"></abbr><a href=\"//cdn/x\"></a><a\nhref=\"/q?a=1&amp;b=2\"></a><a href=\"/rocx/app.wasm\"></a><a data-href=\"/no\"></a>") == ["/about", "/blog/one", "/q"]

expect Static.holds("/work/site", ["/work/site/app", "/home"])
expect Static.holds("/work/app", ["/work/app"])
expect !Static.holds("/work/app/dist", ["/work/app", "/work"])
expect Static.holds("/", ["/x"])

expect Static.example_path("/blog/[slug]/[page]") == "/blog/<slug>/<page>"
