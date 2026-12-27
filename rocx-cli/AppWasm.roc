## An app's wasm and what it runs over (D-279). `app.wasm` is the app's Roc alone: its object, which `roc
## build` writes, linked by Zig's wasm-ld over a memory, a table and a stack another module gives it. In a
## browser that is the engine's wasm (web/host); on a phone, the wasm native/core has in it
## (native/module). The two give an app the same functions, so one `app.wasm` runs over either.
import pf.Cmd
import pf.File
import pf.Wasm
import Fs
import Hosts
import Shake

AppWasm := [].{

	## What is built: the program, at which `--opt`, whether its root is the paged one, whose code is cut
	## by page (D-226) and by `<Lazy>` part (D-254); the folder its files go to (`app.wasm`; the chunks and
	## `pages.txt` where it is cut), and one for what is made on the way.
	Asked : { program : Str, level : Str, paged : Bool, out : Str, scratch : Str }

	## The `--opt` an app's wasm is built at to ship, a browser's and a phone's alike (D-284), unless the
	## command says another: for size. A page's time is the engine's, which is built for speed (D-205).
	shipped : Str
	shipped = "size"

	## `asked` built: `roc build` run by `build!`, given its arguments (each command says its reports its
	## own way). Lambda sets are specialized but by the dev backend, which is asked for the shortest build.
	app! : { zig : Str, build! : List(Str) => Try({}, [Failed(Str)]) }, Asked => Try(Wasm.Made, [Failed(Str)])
	app! = |with, asked| {
		AppWasm.linker!(with.zig)?
		Fs.make_dirs!(asked.scratch)
		archive = Fs.join([asked.scratch, "app.a"])
		object = Fs.join([asked.scratch, "app.o"])
		linked = Fs.join([asked.scratch, "linked.wasm"])
		specialized = if (asked.level == "dev") [] else ["--specialize=yes"]
		build! = with.build!
		build!(["--target=wasm32", "--opt=${asked.level}"].concat(specialized).concat(["--output=${archive}", asked.program]))?
		Wasm.object!({ archive, object })?
		_ = Hosts.run!(Cmd.new(with.zig).args(AppWasm.link_args({ out: linked, object })), "zig wasm-ld (the app's wasm)")?
		Wasm.app!({ linked, out: asked.out, paged: asked.paged })
	}

	## Whether this rocx can link a wasm: Zig is its linker, a clone's (`.tools/`) or the one a release
	## carries (`bin/zig`). A rocx with none (an older release's layout) says so, before anything is built.
	linker! : Str => Try({}, [Failed(Str)])
	linker! = |zig|
		if zig != "zig" and !File.exists!(zig) {
			Err(Failed("the app's wasm can't be linked: this rocx has no linker (${zig} isn't there). A release of rocx has one beside its compiler, bin/zig: install this version again (the installer, or `rocx upgrade`); in a clone, `just setup`"))
		} else {
			Ok({})
		}

	## An app's object linked alone, its relocations kept for the splitter: at the places split/src/app.rs
	## gives it (`DATA_AT`, `SLOTS_AT`: `--global-base`, `--table-base`), over the memory and table of what
	## runs it, each function it doesn't have imported. The linker gives it a stack of its own, which the
	## splitter takes away again. (The dev backend's object says nothing of the features it uses, which the
	## linker would check: `--no-check-features`.)
	link_args : { out : Str, object : Str } -> List(Str)
	link_args = |files|
		["wasm-ld", "-o", files.out, "--strip-debug", "--no-demangle", "--emit-relocs", "--no-entry", "--gc-sections", "--import-undefined", "--import-memory", "--import-table", "--no-check-features", "--stack-first", "-z", "stack-size=65536", "--global-base=2097152", "--table-base=4096", "--export=__stack_pointer", "--export=roc_mount", "--export=roc_run", files.object]

	## The engine's wasm for the app at `app` (its `app.wasm`), linked from `host` (web/host's object, with
	## the features the app uses: `Hosts.web_host_for!`) with the functions the app asks for and what the page
	## calls, and nothing else, into `out`: its name there, `engine-<hash>`, the same until the app
	## uses something it didn't, or rocx changes.
	engine! : { zig : Str, host : Str, app : Str, out : Str, scratch : Str } => Try(Str, [Failed(Str)])
	engine! = |asked| {
		app =
			match File.read_bytes!(asked.app) {
				Ok(bytes) => bytes
				Err(CantRead(why)) => return Err(Failed(why))
			}
		linked = Fs.join([asked.scratch, "engine.wasm"])
		Hosts.link_over!(asked.zig, { host: asked.host, exports: AppWasm.imports(app).concat(Hosts.engine_exports), out: linked })?
		Wasm.engine!({ linked, out: asked.out })
	}

	## The names of the functions a wasm imports, in order.
	imports : List(U8) -> List(Str)
	imports = |wasm| Shake.wasm_imports(wasm)
}
