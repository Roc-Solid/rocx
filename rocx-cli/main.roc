app [main!] { headless: "../packages/headless/main.roc", pf: platform "../cli/platform/main.roc", qr: "../packages/qr/main.roc", time: "../packages/time/main.roc", tools: "../packages/tools/main.roc" }

import pf.Stdin
import pf.Stdout
import pf.Stderr
import pf.Env
import Value
import Fs
import Transpile
import Styles
import Format
import Routes
import Stories
import Remap
import Commands
import Build
import CheckSql
import Dev
import Lsp
import Agents
import Site
import Hosts
import SiteDev
import Static
import Release
import Image
import Versions
import New
import Help
import Render
import BuildArgs
import Term
import Retired
import Fix
import Notes
import Phone
import Run
import Problem

main! = |args| {
	words = args
	home = Hosts.home!()
	# An app's command runs on the version of rocx the app names (`.rocx-version`), through its
	# `.rocx` link: another version runs it in this one's place.
	if Versions.app_commands.contains(words.first() ?? "") {
		Versions.dispatch!(home, Fs.resolve(Fs.cwd!(), [Versions.app_dir(words.first() ?? "", words.drop_first(1))]), words)?
	}
	# `rocx <command> --help` (before any `--`, past which the words are another program's).
	asked_help = BuildArgs.until_dashes(words).any(|word| word == "--help" or word == "-h")
	match words.first() {
		Err(_) => {
			Help.show!("")
			Ok({})
		}
		Ok("help") | Ok("--help") | Ok("-h") => {
			Help.show!(words.get(1) ?? "")
			Ok({})
		}
		Ok(command) if asked_help => {
			Help.show!(command)
			Ok({})
		}
		Ok("internal") => internal!()
		Ok("--version") => {
			Stdout.line!(Versions.line!(home))?
			Stdout.line!(Versions.compiler_line!(Hosts.roc!(Hosts.root_of!(Fs.cwd!(), home))))?
			Ok({})
		}
		Ok("upgrade") => Versions.upgrade!(words.drop_first(1), home)
		Ok("new") => New.run!(words.drop_first(1), home)
		Ok("agents") => Agents.run!(words.drop_first(1), home)
		Ok("check") => check!(words.drop_first(1), home)
		Ok("test") => Dev.test_app!(words.drop_first(1), home)
		Ok("lint") => retired!("rocx lint", "rocx check <dir> refuses Html.source_text in hand-written Roc now, and every build refuses a page and an endpoint at one path")
		Ok("routes") => routes!(words.drop_first(1))
		Ok("build") => build_command!(words.drop_first(1), home)
		Ok("run") => Run.run!(words.drop_first(1), Fs.cwd!())
		Ok("generate") => build!(words.drop_first(1), home)
		Ok("dev") => Dev.app!(words.drop_first(1), home)
		Ok("lsp") => Lsp.run!(words.drop_first(1), home)
		Ok("site") if !Hosts.is_clone!(home) => clone_only!("rocx site", home)
		Ok("site") if words.get(1) == Ok("prepare") => site_prepare!(words.drop_first(2), home)
		Ok("site") if words.get(1) == Ok("dev") => SiteDev.run!(words.drop_first(2), home)
		Ok("self-build") if !Hosts.is_clone!(home) => clone_only!("rocx self-build", home)
		Ok("self-build") if Phone.releases(words) => Phone.release!(home, words)
		Ok("self-build") => Hosts.self_build!(home, words.drop_first(1))
		Ok("release-notes") if !Hosts.is_clone!(home) => clone_only!("rocx release-notes", home)
		Ok("release-notes") => Notes.run!(home, words.drop_first(1))
		Ok("qr") => retired!("rocx qr", "packages/qr's Qr.terminal(code) prints a code from Roc (rocx dev --android --lan still prints the server's)")
		Ok("render") => Render.run!(words.drop_first(1))
		Ok("fmt") if words.drop_first(1).any(|arg| arg != "--check") => fmt!(words.drop_first(1), home)
		Ok(command) => usage!(command)
	}
}

## A command it can't take (`command` the first word): what to read, on standard error; exit 2.
usage! = |command| {
	styled = Term.styled!()
	said = if (Help.knows(command)) "rocx ${command}: not with those words" else "rocx: no command `${command}`"
	Stderr.line!("${Term.red(styled, said)}. ${if (Help.knows(command)) "rocx help ${command}" else "rocx --help"} says what it takes.")?
	Err(Exit(2))
}

## `rocx check …` (the words after `check`): with `--sql` before any `--`, the app's SQL (`CheckSql`,
## what follows `--` going to its server); else `-- <command>` alone, the command's reports pointed
## into .rocx files; else `[dir]`, the app checked from its sources, after `Fix` has rewritten what
## it can of what is gone with `--fix` (D-190).
check! : List(Str), Str => Try({}, [Exit(I32)])
check! = |args, home| {
	before = BuildArgs.until_dashes(args)
	fix = before.contains("--fix")
	if fix and (before.contains("--sql") or before.len() < args.len()) {
		_ = Stderr.line!("rocx check --fix: not with --sql or a command after --; rocx check --fix [dir] rewrites the app's code, then checks it")
		Err(Exit(2))
	} else if fix {
		rest = args.drop_if(|word| word == "--fix")
		dir = rest.first() ?? "."
		if Fs.is_dir!(dir) and rest.len() <= 1 {
			match Fix.app!(dir) {
				Ok(count) => {
					_ = Stdout.line!(if (count == 0) "rocx check --fix: nothing to rewrite" else "rocx check --fix: ${count.to_str()} ${if (count == 1) "change" else "changes"}; rocx check says what is left")
				}
				Err(Failed(why)) => {
					_ = Stderr.line!("rocx check --fix: ${why}")
					return Err(Exit(1))
				}
			}
		}
		Dev.check_app!(rest, home)
	} else if before.contains("--sql") {
		CheckSql.run!(before.drop_if(|word| word == "--sql").concat(args.drop_first(before.len())), home)
	} else if before.len() < args.len() {
		if before.is_empty() {
			exit_with(Commands.check!(args.drop_first(1)))
		} else {
			_ = Stderr.line!("rocx check -- <command>: nothing before the --, which the command follows (rocx help check)")
			Err(Exit(2))
		}
	} else {
		Dev.check_app!(args, home)
	}
}

## `rocx build [dir] [--image|--static|--android|--ios] [--out PATH] …` (D-107, D-265): the release,
## the image, the static copy or a phone's app, as `BuildArgs.read` reads the words (the words from before D-107 refused, saying
## what to write).
build_command! : List(Str), Str => Try({}, [Exit(I32)])
build_command! = |args, home|
	match BuildArgs.read(args, Fs.cwd!()) {
		Ok(Release(asked)) => Release.run!(asked, home)
		Ok(Image(asked)) => Image.run!(asked, home)
		Ok(Static(asked)) => Static.run!(asked, home)
		Ok(Android(asked)) => Phone.android!(asked, home)
		Ok(Ios(asked)) => Phone.ios!(asked, home)
		Err(Usage(said)) => {
			_ = Stderr.line!(said)
			Err(Exit(2))
		}
	}

## A command rocx no longer has (`what`, `rocx lint`): what does its job now (`instead`), on standard
## error; exit 2.
retired! : Str, Str => Try({}, [Exit(I32)])
retired! = |what, instead| {
	styled = Term.styled!()
	_ = Stderr.line!("${Term.red(styled, "${what} is gone")}: ${instead}")
	Err(Exit(2))
}

## A command for working on rocx itself (`what`), which an installed version (`home`) doesn't have:
## it needs a clone of the repo.
clone_only! : Str, Str => Try({}, [Exit(I32)])
clone_only! = |what, home| {
	_ = Stderr.line!("${what} works on rocx itself, in a clone of its repo; this rocx is installed (${home})")
	Err(Exit(2))
}

## `rocx generate [dir]… [--client <out>] [--dev]` (what `rocx build <dir>…` was before D-107): the
## apps' Generated/ and browser's copies, with the root of the first app (`Hosts.root_of!`).
build! = |rest, home| {
	dev = rest.contains("--dev")
	client_at = rest.find_first_index(|arg| arg == "--client")
	client =
		match client_at {
			Ok(at) =>
				match rest.get(at + 1) {
					Ok(out) if !out.is_empty() => Given(out)
					_ => Missing
				}
			Err(_) => NotAsked
		}
	dirs = rest.map_with_index(|arg, i| { arg, i }).keep_if(
		|each|
			each.arg != "--dev"
				and (
					match client_at {
						Ok(at) => each.i != at and each.i != at + 1
						Err(_) => Bool.True
					}
				),
	).map(|each| each.arg)
	match client {
		Given(_) if dirs.len() > 1 => {
			Stderr.line!("rocx generate --client: one directory, the app's")?
			Err(Exit(2))
		}
		Missing => usage!("generate")
		_ if dirs.is_empty() => build!(rest.append("."), home)
		_ => {
			given = match client {
				Given(out) => Some(out)
				_ => None
			}
			cwd = Fs.cwd!()
			root = Hosts.root_of!(Fs.resolve(cwd, [dirs.first() ?? "."]), home)
			match Build.build!(dirs, { client: given, cwd, dev, release: Bool.False, rocx: root }) {
				Ok(built) => {
					for message in Build.said!(built, cwd).concat(Build.written_note(built)) {
						Stderr.line!(message)?
					}
					if (Build.ok(built)) Ok({}) else Err(Exit(1))
				}
				Err(Failed(message)) => {
					Stderr.line!("Error: ${message}")?
					Err(Exit(1))
				}
			}
		}
	}
}

## `rocx site prepare [--dev] [--no-lock]`: the docs site's generated modules and its rocx build, in
## the clone rocx is in (Site.roc), before its wasm and server are built; for `just dev`, and
## site/build.mjs (which holds site/build's lock already: `--no-lock`).
site_prepare! = |flags, home| {
	exe = Env.exe_path!()
	match Site.prepare!(home, if (exe.is_empty()) "rocx" else exe, flags) {
		Ok({}) => Ok({})
		Err(Problem(message)) => {
			Stderr.line!("rocx site: ${message}")?
			Err(Exit(1))
		}
	}
}

## `rocx fmt [--check] <path>…`: each .rocx file, and each .roc file but rocx's (generated, or
## under build/, dist/ or Generated/), under the directories or named, through `roc fmt`; a .rocx
## file's markup as written. Its `roc` is the compiler of the root of the app here
## (`Hosts.root_of!`, `Hosts.roc!`: an installed version's, a clone's, $ROC), else the `roc` on PATH.
fmt! = |args, home| {
	check = args.contains("--check")
	cwd = Fs.cwd!()
	roc = Hosts.roc!(Hosts.root_of!(cwd, home)) ?? "roc"
	skip = |path| {
		last = Fs.basename(path)
		last == "build" or last == "dist" or last == "Generated"
	}
	var $failed = Bool.False
	for given in args.keep_if(|arg| arg != "--check") {
		named = if (Fs.is_dir!(given)) Fs.files!(given, ".rocx", skip).concat(Fs.files!(given, ".roc", skip)) else [given]
		for path in named {
			generated = path.ends_with(".roc") and Build.is_generated!(path)
			if !generated {
				source = Fs.read_or_empty!(path)
				formatted =
					if path.ends_with(".rocx") {
						Format.format_rocx!(source, path, roc)
					} else {
						match Format.roc_fmt!(source, roc, path) {
							Ok(text) => Ok(text)
							Err(FormatError(message)) => Err(FormatError(message))
							Err(NoRoc(command)) => Err(NoRoc(command))
							Err(CantRun(message)) => Err(CantRun(message))
						}
					}
				match formatted {
					Ok(text) if text == source => {}
					Ok(text) =>
						if check {
							Stderr.line!(Problem.said!(Problem.error(Path(path), Whole, "not formatted (rocx fmt formats it)"), cwd))?
							$failed = Bool.True
						} else {
							_ = Fs.write!(path, text)
							Stdout.line!("formatted ${path}")?
						}
					Err(NoRoc(_)) => {
						Stderr.line!("✗ rocx fmt runs roc fmt, and there is no ${roc}: put roc on the PATH, or set ROC")?
						return Err(Exit(2))
					}
					Err(Rocx(problem)) => {
						Stderr.line!(Problem.said!(Problem.error(Path(problem.file), Spot({ line: problem.line, column: problem.column }), problem.reason), cwd))?
						$failed = Bool.True
					}
					Err(FormatError(message)) => {
						Stderr.line!("✗ ${message}")?
						$failed = Bool.True
					}
					Err(Lost(message)) | Err(Crash(message)) | Err(CantRun(message)) => {
						Stderr.line!("Error: ${message}")?
						return Err(Exit(1))
					}
				}
			}
		}
	}
	if ($failed) Err(Exit(1)) else Ok({})
}

## `rocx routes [dir] [--server] [--client]`: every route the app's routes/ has (the app here's,
## without `dir`): the methods each answers, and what runs around it. `--server`: only the
## endpoints; `--client`: only the pages (the error page too).
routes! = |args| {
	server = args.contains("--server")
	client = args.contains("--client")
	dirs = args.keep_if(|arg| arg != "--server" and arg != "--client")
	if dirs.len() > 1 or dirs.any(|arg| arg.starts_with("-")) {
		return usage!("routes")
	}
	shown = if (server == client) All else if (server) Server else Client
	cwd = Fs.cwd!()
	dir = Fs.resolve(cwd, [dirs.first() ?? "."])
	match Routes.routes_table!(dir, shown) {
		Ok(table) => {
			Stdout.line!(table)?
			Ok({})
		}
		Err(Problem(problem)) => {
			Stderr.line!(Problem.said!(Problem.under(problem, dir), cwd))?
			Err(Exit(1))
		}
	}
}

## Ends with `code`: 0 is success.
exit_with : I32 -> Try({}, [Exit(I32)])
exit_with = |code| if (code == 0) Ok({}) else Err(Exit(code))

## `rocx internal`: a call from the repo's JavaScript (rocx-cli/rocx.mjs), `{ "fn": …, "args": […] }` on
## stdin, answered on stdout with `{ "ok": … }` or `{ "error": { "kind", "message", … } }`.
internal! = || {
	input = Stdin.read_to_end!()
	answer =
		match Value.parse(input) {
			Ok(request) =>
				match call!(Value.str(Value.field(request, "fn")), Value.items(Value.field(request, "args"))) {
					Ok(value) => Object([{ key: "ok", value }])
					Err(Failed(error)) => Object([{ key: "error", value: error }])
					Err(Unknown(name)) => Object([{ key: "error", value: Object([{ key: "kind", value: Text("Error") }, { key: "message", value: Text("rocx internal: no function ${name}") }]) }])
				}
			Err(BadJson(why)) => Object([{ key: "error", value: Object([{ key: "kind", value: Text("Error") }, { key: "message", value: Text("rocx internal: ${why}") }]) }])
		}
	Stdout.write!(Value.encode(answer))?
	Ok({})
}

## A function of rocx's, by the name rocx-cli/rocx.mjs calls it.
call! : Str, List(Value) => Try(Value, [Failed(Value), Unknown(Str)])
call! = |name, args| {
	known = |result|
		match result {
			Err(Unknown(_)) => Bool.False
			_ => Bool.True
		}
	answers = [Transpile.rpc(name, args), Styles.rpc(name, args), Stories.rpc(name, args), Retired.rpc(name, args)]
	match answers.find_first(known) {
		Ok(answer) => return answer
		Err(_) => {}
	}
	routed = Routes.rpc!(name, args)
	if known(routed) {
		return routed
	}
	remapped = Remap.rpc!(name, args)
	if known(remapped) {
		return remapped
	}
	formatted = Format.rpc!(name, args)
	if known(formatted) {
		return formatted
	}
	site = Site.rpc!(Hosts.home!(), name, args)
	if known(site) {
		return site
	}
	# Many calls in one process (rocx-cli/rocx.mjs callMany): each `{ fn, args }`, their answers in order.
	if name == "batch" {
		var $answers = []
		for each in Value.items(args.get(0) ?? Null) {
			answer = call!(Value.str(Value.field(each, "fn")), Value.items(Value.field(each, "args")))?
			$answers = $answers.append(answer)
		}
		return Ok(Array($answers))
	}
	# An app's browser half as its release builds it (`Static.browser!`: the host with the engine's
	# features its code uses, start.js shaken to what its wasm reaches), into the browser's copy
	# `rocx generate --client` wrote: packages/testing's `buildForTests`, so an app's tests run what
	# it ships.
	if name == "browser" {
		arg = |i| args.get(i) ?? Null
		home = Value.str(arg(0))
		tools =
			match Dev.tools!(Hosts.root_of!(home, Hosts.home!())) {
				Ok(found) => found
				Err(Failed(why)) => return Err(Failed(Value.problem(why)))
			}
		return
			match Static.browser!(tools, home, Value.str(arg(1)), Value.str_or(arg(2), "size")) {
				Ok({}) => Ok(Null)
				Err(Failed(why)) => Err(Failed(Value.problem(why)))
			}
	}
	# A browser's program cut by page (`Static.split!`, D-226) as `browser` cuts an app's, on a
	# platform the caller names (the tests': the host with its `render` feature) and into a folder it
	# names: app.wasm (main), the chunks and pages.txt. Its answer says whether it was cut (`"cut"`)
	# or is to be built whole (`"whole"`: nothing to move, or no linker here).
	if name == "split" {
		asked = args.get(0) ?? Null
		field = |key| Value.str(Value.field(asked, key))
		rocx = Hosts.home!()
		tools =
			match Dev.tools!(rocx) {
				Ok(found) => found
				Err(Failed(why)) => return Err(Failed(Value.problem(why)))
			}
		return
			match Static.split!(tools, { program: field("program"), built_on: field("on"), own: Fs.join([rocx, "web", "platform", "main.roc"]), level: Value.str_or(Value.field(asked, "level"), "size"), out: field("out"), scratch: field("scratch") }) {
				Ok(Cut) => Ok(Text("cut"))
				Ok(Whole) => Ok(Text("whole"))
				Err(Failed(why)) => Err(Failed(Value.problem(why)))
			}
	}
	# A browser's program linked by rocx with its relocations kept (`Static.linked!`, D-226), as the
	# split reads it: the module's path. For the check that rocx's link and the compiler's own agree
	# (test/link.test.mjs).
	if name == "linked" {
		asked = args.get(0) ?? Null
		field = |key| Value.str(Value.field(asked, key))
		rocx = Hosts.home!()
		tools =
			match Dev.tools!(rocx) {
				Ok(found) => found
				Err(Failed(why)) => return Err(Failed(Value.problem(why)))
			}
		return
			match Static.linked!(tools, { program: field("program"), built_on: field("on"), own: Fs.join([rocx, "web", "platform", "main.roc"]), level: Value.str_or(Value.field(asked, "level"), "size"), out: "", scratch: field("scratch") }) {
				Ok(made) => Ok(Text(made.linked))
				Err(Failed(why)) => Err(Failed(Value.problem(why)))
			}
	}
	if name == "build" {
		arg = |i| args.get(i) ?? Null
		options = arg(1)
		dirs = Value.items(arg(0)).map(Value.str)
		cwd = Value.str_or(Value.field(options, "cwd"), Fs.cwd!())
		built = Build.build!(
			dirs,
			{
				client: Value.maybe_str(Value.field(options, "client")),
				cwd,
				dev: Value.bool_or(Value.field(options, "dev"), Bool.False),
				release: Value.bool_or(Value.field(options, "release"), Bool.False),
				rocx: Hosts.root_of!(Fs.resolve(cwd, [dirs.first() ?? "."]), Hosts.home!()),
			},
		)
		return
			match built {
				Ok(made) => Ok(Object([{ key: "ok", value: Boolean(Build.ok(made)) }, { key: "said", value: Value.strs(Build.said!(made, cwd).concat(Build.written_note(made))) }]))
				Err(Failed(message)) => Err(Failed(Value.problem(message)))
			}
	}
	Err(Unknown(name))
}
