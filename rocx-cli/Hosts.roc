## What rocx builds apps with, from the clone it is in (`rocx`, the repo's root): the Roc compiler,
## Zig, this machine's target, and the platforms' hosts (Rust), built and put where Roc links them;
## and rocx itself. The one implementation of these builds: `rocx dev` and `rocx build` use it, and
## the repo's Justfile and JavaScript (test/repo.mjs) through `rocx self-build`.
import pf.Cmd
import pf.Env
import pf.File
import pf.Stderr
import pf.Stdout
import pf.Time
import Fs
import Text

Hosts := [].{

	## The modules both platforms have: the browser's platform's (web/platform), copied into the
	## server platform, so the same code compiles on both. The copies aren't in git: every build
	## writes them (`sync_shared!`), and server/platform/.gitignore, which it writes too, lists them.
	shared_modules : List(Str)
	shared_modules = ["Html", "Solid", "Repeat", "Loading", "Errored", "Server", "Context", "Endpoint", "FormBody", "Middleware", "Events", "Router", "HttpStatusCode", "Transition", "Browser", "Action", "Submitted", "Title", "Channel", "Search", "Leave", "Variants"]

	## Where rocx is: the folder above the one its binary is in (`bin/rocx`), its links followed. A
	## clone of the repo, or an installed version (`~/.rocx/versions/<v>`, with `VERSION` in it).
	home! : () => Str
	home! = || {
		path = Env.exe_path!()
		if (path.is_empty()) Fs.cwd!() else Fs.dirname(Fs.dirname(Fs.real!(path)))
	}

	## The server's `--env-file .env` under `rocx dev` (D-098), for its server and its check: the
	## `.env` in the folder it runs in, when there is one and the flags the server is given (`flags`,
	## what follows `--`) name no file of their own. The server reads none unless one is named, so
	## only development asks for it; a test's server, CI's and production's never read one.
	env_file! : List(Str) => List(Str)
	env_file! = |flags| Hosts.env_file(flags, Fs.is_file!(".env"))

	## `env_file!`'s flags, `here` saying whether there is a `.env`.
	env_file : List(Str), Bool -> List(Str)
	env_file = |flags, here| if (here and !flags.any(|flag| flag == "--env-file" or flag.starts_with("--env-file="))) ["--env-file", ".env"] else []

	## The file the server's flags name with `--env-file` (`--env-file=` too), if they name one: the
	## one `env_file!` adds, or the author's own.
	env_file_named : List(Str) -> [None, Some(Str)]
	env_file_named = |flags| {
		var $named = None
		var $i = 0
		while $i < flags.len() {
			flag = flags.get($i) ?? ""
			if flag == "--env-file" {
				$named = match flags.get($i + 1) {
					Ok(path) => Some(path)
					Err(_) => None
				}
				$i = flags.len()
			} else if flag.starts_with("--env-file=") {
				$named = Some(flag.drop_prefix("--env-file="))
				$i = flags.len()
			} else {
				$i = $i + 1
			}
		}
		$named
	}

	## The settings of an env file's text, each name and value, in order, read as the server reads
	## the file (`dotenv.rs`): `NAME=value` and `export NAME=value`, blank lines and `# comments`
	## passed over; an unquoted value trimmed, a ` #` and what follows it a comment; a single-quoted
	## one as it is; a double-quoted one with `\n`, `\r`, `\t`, `\"` and `\\` its escapes. A quoted
	## value that runs over lines is passed over, lines and all: `rocx dev` reads its own few
	## settings here (the port, and where the app says it is), none of which does.
	env_settings : Str -> List({ name : Str, value : Str })
	env_settings = |text| {
		var $open = None
		var $out = []
		for raw in Text.lines(text) {
			line = Text.trim(raw)
			match $open {
				Some(quote) => {
					if closed(line, quote) != None {
						$open = None
					}
				}
				None =>
					if !(line.is_empty() or line.starts_with("#")) {
						body = if (line.starts_with("export ")) Text.trim(line.drop_prefix("export ")) else line
						parts = body.split_on("=")
						name = Text.trim(parts.first() ?? "")
						rest = Text.trim(Str.join_with(parts.drop_first(1), "="))
						if parts.len() > 1 and !name.is_empty() {
							if rest.starts_with("\"") or rest.starts_with("'") {
								quote = if (rest.starts_with("\"")) "\"" else "'"
								match closed(rest.drop_prefix(quote), quote) {
									Some(value) => {
										$out = $out.append({ name, value })
									}
									None => {
										$open = Some(quote)
									}
								}
							} else {
								$out = $out.append({ name, value: Text.trim(rest.split_on(" #").first() ?? "") })
							}
						}
					}
			}
		}
		$out
	}

	## A setting's value: the environment's (`environment`, "" when unset), unless it is empty, then
	## the file's last (`settings`), as the server takes them (D-202); "" when neither has one.
	setting : Str, List({ name : Str, value : Str }), Str -> Str
	setting = |environment, settings, name|
		if !environment.is_empty() {
			environment
		} else {
			match settings.find_last(|one| one.name == name) {
				Ok(found) => found.value
				Err(_) => ""
			}
		}

	## The port `rocx dev` serves on: `--port`'s, else PORT as the server would read it (the
	## environment's, else the env file's it is given), else 8080. One file for the port and the
	## server's settings, so the app's own address (ORIGIN, PUBLIC_URL) and the port agree.
	dev_port : [None, Some(Str)], Str -> Str
	dev_port = |flag, port|
		match flag {
			Some(given) => given
			None => if (port.is_empty()) "8080" else port
		}

	## What `rocx dev` says when a setting giving the app's own address (`name`: ORIGIN,
	## PUBLIC_URL) is this machine at another port than the one it serves on: the app's links,
	## redirects and sign-ins would lead where nothing listens. "" when it agrees, is unset, or is
	## another host (a tunnel's, say).
	port_mismatch : Str, Str, Str -> Str
	port_mismatch = |name, value, port| {
		scheme = if (value.starts_with("https://")) "https" else if (value.starts_with("http://")) "http" else ""
		authority = value.drop_prefix("${scheme}://").split_on("/").first() ?? ""
		(host, given) =
			if authority.starts_with("[") {
				inside = authority.split_on("]")
				(Str.concat(inside.first() ?? "", "]"), (inside.get(1) ?? "").drop_prefix(":"))
			} else {
				halves = authority.split_on(":")
				(halves.first() ?? "", halves.get(1) ?? "")
			}
		local = ["localhost", "127.0.0.1", "[::1]", "0.0.0.0"].contains(host)
		at = if (!given.is_empty()) given else if (scheme == "https") "443" else "80"
		if scheme.is_empty() or !local or at == port {
			""
		} else {
			"${name} is ${value}, but rocx dev serves on port ${port}: the app's links and sign-ins lead to port ${at}. Serve there (rocx dev --port ${at}, or PORT=${at} in the env file), or change ${name}."
		}
	}

	## What `rocx dev` says when a setting giving the app's own address on this machine (`name`: ORIGIN,
	## PUBLIC_URL) names the other scheme than the one it serves (`http`, `https`: D-241), "" when they
	## agree: the browser's `Origin` won't be the app's, so its forms are refused as another site's.
	scheme_mismatch : Str, Str, Str -> Str
	scheme_mismatch = |name, value, scheme| {
		given = if (value.starts_with("https://")) "https" else if (value.starts_with("http://")) "http" else ""
		authority = value.drop_prefix("${given}://").split_on("/").first() ?? ""
		host = if (authority.starts_with("[")) Str.concat(authority.split_on("]").first() ?? "", "]") else authority.split_on(":").first() ?? ""
		local = ["localhost", "127.0.0.1", "[::1]", "0.0.0.0"].contains(host)
		if given.is_empty() or !local or given == scheme {
			""
		} else {
			"${name} is ${value}, but rocx dev serves ${scheme}://: a browser's forms come from the other address and are refused. Change ${name} to ${scheme}://${authority}."
		}
	}

	## The root an app at `dir` is built with: its `.rocx` (a link to an installed version, or to a
	## clone), when it has one; else `rocx`, the home of the rocx running (so an app inside the repo,
	## whose headers reach the platform by `../`, needs none). Not resolved: its paths go through the
	## link, as the app's headers do (`./.rocx/server/platform/main.roc`), so the compiler sees one
	## platform where the app and its packages name it.
	root_of! : Str, Str => Str
	root_of! = |dir, rocx| {
		linked = Fs.join([dir, ".rocx"])
		if (File.is_dir!(linked)) linked else rocx
	}

	## Whether `rocx` (a home) is a clone of the repo, which rocx can build itself in and has the
	## site in: its own sources are there. An installed version has its builds alone.
	is_clone! : Str => Bool
	is_clone! = |rocx| File.exists!(Fs.join([rocx, "rocx-cli", "main.roc"]))

	## The Roc compiler, as the file it links to: the root's own (`bin/roc`, in an installed
	## version), else the one `just setup` links in .tools (the fork rocx builds with; the root's, then
	## the clone's this rocx was built in), else $ROC; never the `roc` on PATH, which may lack the
	## fork's fixes.
	roc! : Str => Try(Str, [Failed(Str)])
	roc! = |root| {
		home = Hosts.home!()
		for found in [Fs.join([root, "bin", "roc"]), Fs.join([root, ".tools", "roc-active"]), Fs.join([home, ".tools", "roc-active"])] {
			if File.exists!(found) {
				return Ok(Fs.real!(found))
			}
		}
		match Env.var!("ROC") {
			Ok(given) => Ok(given)
			Err(NotFound) => Err(Failed("no Roc compiler: none in ${root}/bin, and no .tools/roc-active: run `just setup` in a clone (or set ROC)"))
		}
	}

	## One of Roc's targets a server or rocx is built for: a Mac's, or Linux's (musl, a static
	## executable).
	Target : [Arm64Mac, X64Mac, Arm64Musl, X64Musl]

	## The targets, in the order a message lists them.
	all_targets : List(Target)
	all_targets = [Arm64Mac, X64Mac, Arm64Musl, X64Musl]

	## A target as Roc names it (`arm64mac`): `roc build --target`'s, a platform's `targets/<name>/`.
	target_name : Target -> Str
	target_name = |target|
		match target {
			Arm64Mac => "arm64mac"
			X64Mac => "x64mac"
			Arm64Musl => "arm64musl"
			X64Musl => "x64musl"
		}

	## A target from the command line (`--target arm64musl`), or `Unknown`.
	target_of : Str -> Try(Target, [Unknown])
	target_of = |named|
		match Hosts.all_targets.find_first(|target| Hosts.target_name(target) == named) {
			Ok(target) => Ok(target)
			Err(_) => Err(Unknown)
		}

	## Whether a target is Linux's, whose executables are static (musl), with a C runtime beside the
	## host.
	is_musl : Target -> Bool
	is_musl = |target|
		match target {
			Arm64Musl | X64Musl => Bool.True
			Arm64Mac | X64Mac => Bool.False
		}

	## The target `uname -sm` says this machine is (`Darwin arm64`, `Linux x86_64`): a Mac or Linux,
	## arm64 or x86_64 (a Linux with glibc too: a musl executable is static). Any other system or
	## processor, or no answer, is `Unsupported`, with what it said.
	target_of_uname : Str -> Try(Target, [Unsupported(Str)])
	target_of_uname = |said| {
		trimmed = said.trim()
		pair =
			match trimmed.split_first(" ") {
				Ok(parts) => (parts.before, parts.after.trim())
				Err(_) => (trimmed, "")
			}
		match pair {
			("Darwin", "arm64") => Ok(Arm64Mac)
			("Darwin", "x86_64") => Ok(X64Mac)
			("Linux", "aarch64") | ("Linux", "arm64") => Ok(Arm64Musl)
			("Linux", "x86_64") => Ok(X64Musl)
			_ => Err(Unsupported(trimmed))
		}
	}

	## This machine's target (`target_of_uname`), or why rocx can't build here.
	native_target! : () => Try(Target, [Failed(Str)])
	native_target! = || {
		said =
			match Cmd.new("uname").args(["-sm"]).output!() {
				Ok(ran) => ran.stdout
				Err(_) => ""
			}
		match Hosts.target_of_uname(said) {
			Ok(target) => Ok(target)
			Err(Unsupported(machine)) => Err(Failed("rocx builds on a Mac or on Linux, arm64 or x86_64; this machine is ${if (machine.is_empty()) "one uname -sm says nothing of" else machine}"))
		}
	}

	## The Linux target for a machine's processor: where an image's server runs (a Mac's arm64 is
	## Linux's too).
	linux_of : Target -> Target
	linux_of = |target|
		match target {
			Arm64Mac | Arm64Musl => Arm64Musl
			X64Mac | X64Musl => X64Musl
		}

	## Rust's name for one of Roc's targets.
	rust_target : Target -> Str
	rust_target = |target|
		match target {
			Arm64Mac => "aarch64-apple-darwin"
			X64Mac => "x86_64-apple-darwin"
			Arm64Musl => "aarch64-unknown-linux-musl"
			X64Musl => "x86_64-unknown-linux-musl"
		}

	## Zig: an installed version's own (`bin/zig`, the linker a release carries for an app's browser
	## wasm, D-226); in a clone, the system's (`zig` on PATH, e.g. from Nix) when it is the
	## Justfile's `zig_version`, else the one `just setup` put in .tools.
	zig! : Str => Str
	zig! = |rocx| {
		if !Hosts.is_clone!(rocx) {
			return Fs.join([rocx, "bin", "zig"])
		}
		pinned =
			Text.lines(Fs.read_or_empty!(Fs.join([rocx, "Justfile"])))
				.keep_if(|line| line.starts_with("zig_version := \""))
				.first()
				?? ""
		system =
			match Cmd.new("zig").args(["version"]).output!() {
				Ok(ran) if ran.code == 0 => Text.trim(ran.stdout)
				_ => ""
			}
		if (!system.is_empty() and pinned == "zig_version := \"${system}\"") "zig" else Fs.join([rocx, ".tools", "zig", "zig"])
	}

	## Copies the shared modules into the server platform where they differ, in a clone (an installed
	## version's are copied already, and read-only), with the .gitignore that keeps them out of git.
	sync_shared! : Str => {}
	sync_shared! = |rocx| {
		if !Hosts.is_clone!(rocx) {
			return {}
		}
		for name in Hosts.shared_modules {
			text = Fs.read_or_empty!(Fs.join([rocx, "web", "platform", "${name}.roc"]))
			to = Fs.join([rocx, "server", "platform", "${name}.roc"])
			if !Fs.exists!(to) or Fs.read_or_empty!(to) != text {
				Hosts.write_whole!(to, text)
			}
		}
		ignore = Fs.join([rocx, "server", "platform", ".gitignore"])
		if Fs.read_or_empty!(ignore) != Hosts.shared_ignore {
			Hosts.write_whole!(ignore, Hosts.shared_ignore)
		}
	}

	## `text` written to `path` whole or not at all, through a file beside it renamed into place: a
	## compiler in another process may be reading it (the tests run at once).
	write_whole! : Str, Str => {}
	write_whole! = |path, text| {
		partial = "${path}.${Env.pid!().to_str()}.tmp"
		match Fs.write!(partial, text) {
			Ok({}) => {
				_ = File.rename!(partial, path)
				{}
			}
			Err(_) => {}
		}
	}

	## server/platform/.gitignore: the copies `sync_shared!` writes, and itself.
	shared_ignore : Str
	shared_ignore = {
		names = Hosts.shared_modules.map(|name| "/${name}.roc")
		header = "# Written by rocx (rocx-cli/Hosts.roc's sync_shared!): copies of web/platform's modules,\n# which every build writes again. Edit web/platform's.\n/.gitignore\n"
		"${header}${Str.join_with(names, "\n")}\n"
	}

	## Whether `program` runs (`program --version`).
	on_path! : Str => Bool
	on_path! = |program|
		match Cmd.new(program).arg("--version").output!() {
			Ok(ran) => ran.code == 0
			Err(_) => Bool.False
		}

	## `command` with cargo's environment: the system's toolchain (the cargo on PATH) if there is one,
	## else the one in .tools/rust. A musl target takes the system's only with rustup on PATH too, to
	## add the target.
	rust_env! : Cmd, Str, Bool => Cmd
	rust_env! = |command, rocx, musl| {
		tools = Fs.join([rocx, ".tools", "rust"])
		system = Hosts.on_path!("cargo") and (!musl or Hosts.on_path!("rustup"))
		if system or !File.exists!(Fs.join([tools, "cargo", "bin", "cargo"])) {
			command
		} else {
			path = Env.var!("PATH") ?? ""
			command
				.env("RUSTUP_HOME", Fs.join([tools, "rustup"]))
				.env("CARGO_HOME", Fs.join([tools, "cargo"]))
				.env("PATH", "${Fs.join([tools, "cargo", "bin"])}:${path}")
		}
	}

	## A command that must succeed: its output, or why it failed (test/repo.mjs's `run`).
	run! : Cmd, Str => Try(Str, [Failed(Str)])
	run! = |command, shown| {
		match command.output!() {
			Ok(ran) if ran.code == 0 => Ok(ran.stdout)
			Ok(ran) => Err(Failed("${shown} failed:\n${ran.stdout}${ran.stderr}"))
			Err(CantStart(why)) => Err(Failed("${shown} failed: ${why}"))
		}
	}

	## Copies `from` to `to` unless `to` is as new already, whole or not at all (another build may be
	## linking against it right now): through a file beside it, renamed into place.
	copy_if_changed! : Str, Str => Try({}, [Failed(Str)])
	copy_if_changed! = |from, to| {
		if File.exists!(to) and File.modified!(from) <= File.modified!(to) {
			return Ok({})
		}
		Fs.make_dirs!(Fs.dirname(to))
		partial = "${to}.${Env.pid!().to_str()}.tmp"
		match File.copy!(from, partial) {
			Ok({}) => {}
			Err(CantCopy(why)) => return Err(Failed(why))
		}
		match File.rename!(partial, to) {
			Ok({}) => Ok({})
			Err(CantRename(why)) => Err(Failed(why))
		}
	}

	## The server platform's host for `target`, built (cargo does nothing when nothing changed) and
	## put where Roc links it (server/platform/targets/<target>/libhost.a); a musl target's C
	## runtime beside it, from Rust's own musl target, its C compiled by Zig.
	##
	## An installed version has no host's Rust (`server/host`), only the libraries built for it: those
	## are linked as they are, and a target it has none for is an error.
	server_host! : Str, Target => Try({}, [Failed(Str)])
	server_host! = |rocx, target| {
		host_dir = Fs.join([rocx, "server", "host"])
		if !File.is_dir!(host_dir) {
			library = Fs.join([rocx, "server", "platform", "targets", Hosts.target_name(target), "libhost.a"])
			if File.exists!(library) {
				return Ok({})
			}
			built = Fs.entries!(Fs.join([rocx, "server", "platform", "targets"]))
			return Err(Failed("no server host for ${Hosts.target_name(target)} in ${rocx}: this version of rocx has ${if (built.is_empty()) "none" else Str.join_with(built, ", ")}"))
		}
		Hosts.sync_shared!(rocx)
		triple = Hosts.rust_target(target)
		musl = Hosts.is_musl(target)
		dir = Fs.join([rocx, "server", "platform", "targets", Hosts.target_name(target)])
		# Nothing under server/host, or the engine it renders with (engine/, D-158), newer
		# than the library Roc links: cargo would do nothing, and takes a tenth of a second to say so,
		# on every build.
		library_time = File.modified!(Fs.join([dir, "libhost.a"]))
		if !musl and Hosts.not_newer!(host_dir, library_time) and Hosts.not_newer!(Fs.join([rocx, "engine"]), library_time) {
			return Ok({})
		}
		# Holding the host's lock: builds in several processes at once (the tests', in a fresh clone)
		# would each run cargo and copy the library while another's cargo wrote it.
		Hosts.holding!(
			Fs.join([rocx, "server", "platform", "targets", ".building"]),
			|| {
				Hosts.cargo_host!(rocx, host_dir, target, [])?
				Hosts.copy_if_changed!(Fs.join([host_dir, "target", triple, "release", "librocx_server_host.a"]), Fs.join([dir, "libhost.a"]))?
				if musl {
					Hosts.musl_runtime!(rocx, triple, dir)?
				}
				Ok({})
			},
		)
	}

	## `build!()` holding `lock`: a file with this process's id in it, which one process at a time
	## makes. Another waits for it; one left by a process that is gone is taken at once, one with no
	## id in it after ten minutes.
	holding! : Str, (() => Try({}, [Failed(Str)])) => Try({}, [Failed(Str)])
	holding! = |lock, build!| {
		Fs.make_dirs!(Fs.dirname(lock))
		var $waiting = Bool.True
		while $waiting {
			match File.create_new!(lock, Env.pid!().to_str()) {
				Ok({}) => {
					$waiting = Bool.False
				}
				Err(CantWrite(why)) => return Err(Failed("rocx: can't take ${lock}: ${why}"))
				Err(Exists) => {
					holder = U32.from_str(Text.trim(Fs.read_or_empty!(lock))) ?? 0
					if holder > 0 and !Env.alive!(holder) {
						_ = File.delete!(lock)
					} else if File.modified!(lock) > 0 and Time.now_ns!() - File.modified!(lock) > 10 * 60 * 1_000_000_000 {
						_ = File.delete!(lock)
					} else {
						Time.sleep!(200)
					}
				}
			}
		}
		built = build!()
		_ = File.delete!(lock)
		built
	}

	## `cargo build --release --target <target's triple>` in a host's crate (`host_dir`: server/host,
	## cli/host), with `args` after it; for a musl target, its C compiled by Zig and Rust's target
	## added first.
	cargo_host! : Str, Str, Target, List(Str) => Try({}, [Failed(Str)])
	cargo_host! = |rocx, host_dir, target, args| {
		triple = Hosts.rust_target(target)
		musl = Hosts.is_musl(target)
		var $cargo = Hosts.rust_env!(Cmd.new("cargo").args(["build", "--release", "--target", triple].concat(args)).cwd(host_dir), rocx, musl)
		if musl {
			zig = Hosts.zig_tools!(rocx, triple)?
			under = Str.join_with(triple.split_on("-"), "_")
			$cargo =
				$cargo
					.env("CC_${under}", zig.cc)
					.env("AR_${under}", zig.ar)
					.env("CRATE_CC_NO_DEFAULTS", "1")
					.env("CFLAGS_${under}", "-O2 -fPIC -fno-sanitize=all")
					# A musl host is linked into what is deployed (`--release`, `--image`), never run
					# under `rocx dev`: no debug info of its own crates (the symbols stay, for a
					# backtrace's names). It was 140 MB of a 180 MB server. Rust's std brings its own,
					# which `strip_debug!` takes out of the server (D-104).
					.env("CARGO_PROFILE_RELEASE_DEBUG", "0")
			_ = Hosts.run!(Hosts.rust_env!(Cmd.new("rustup").args(["target", "add", triple]), rocx, musl), "rustup target add ${triple}")?
		}
		shown = Str.join_with(["cargo build --release --target ${triple}"].concat(args), " ")
		_ = Hosts.run!($cargo, "${shown} (${Fs.basename(Fs.dirname(host_dir))}/${Fs.basename(host_dir)})")?
		Ok({})
	}

	## Zig's C compiler and archiver for `triple`, as cargo's C builds (the cc crate) take them: each a
	## script of its own in server/host/target/zig/, named by its path alone. The cc crate splits a
	## `CC` that isn't one file at its spaces, so `<zig> cc -target …` broke wherever Zig's path has a
	## space (an app's `.rocx` in a folder named "Shop App": the tool `…/Shop`).
	zig_tools! : Str, Str => Try({ cc : Str, ar : Str }, [Failed(Str)])
	zig_tools! = |rocx, triple| {
		Fs.make_dirs!(Fs.join([rocx, "server", "host", "target", "zig"]))
		# Its whole path: cargo runs a build script in its crate's folder.
		dir = Fs.real!(Fs.join([rocx, "server", "host", "target", "zig"]))
		found = Hosts.zig!(rocx)
		# Its whole path too (or the system's `zig`), in the shell's quotes: a ' in it closed, written
		# escaped, and opened again.
		zig = "'${(if (found == "zig") found else Fs.real!(found)).replace_each("'", "'\\''")}'"
		cc = Fs.join([dir, "${triple}-cc"])
		ar = Fs.join([dir, "${triple}-ar"])
		Hosts.script!(cc, "exec ${zig} cc -target ${triple.replace_each("-unknown-", "-")} \"$@\"")?
		Hosts.script!(ar, "exec ${zig} ar \"$@\"")?
		Ok({ cc: cc, ar: ar })
	}

	## A shell script at `path` that runs `line`, executable; left as it is when it says that already
	## (another build may be running it).
	script! : Str, Str => Try({}, [Failed(Str)])
	script! = |path, line| {
		text = "#!/bin/sh\n${line}\n"
		if Fs.read_or_empty!(path) == text {
			return Ok({})
		}
		partial = "${path}.${Env.pid!().to_str()}.tmp"
		match File.write!(partial, text) {
			Ok({}) => {}
			Err(CantWrite(why)) => return Err(Failed(why))
		}
		_ = Hosts.run!(Cmd.new("chmod").args(["755", partial]), "chmod 755 ${partial}")?
		match File.rename!(partial, path) {
			Ok({}) => Ok({})
			Err(CantRename(why)) => Err(Failed(why))
		}
	}

	## A musl target's C runtime, from Rust's own musl target (`triple`), into `dir` beside its host.
	musl_runtime! : Str, Str, Str => Try({}, [Failed(Str)])
	musl_runtime! = |rocx, triple, dir| {
		sysroot = Text.trim(Hosts.run!(Hosts.rust_env!(Cmd.new("rustc").args(["--print", "sysroot"]), rocx, Bool.True), "rustc --print sysroot")?)
		crt = Fs.join([sysroot, "lib", "rustlib", triple, "lib", "self-contained"])
		for file in ["rcrt1.o", "libunwind.a", "libc.a"] {
			Hosts.copy_if_changed!(Fs.join([crt, file]), Fs.join([dir, file]))?
		}
		Ok({})
	}

	## cargo's flags for a host only a release links (`engines_host!`): the whole host optimized as
	## one unit at link time (D-222), so what the app's server never reaches is left out of it and
	## calls across crates are inlined. A build of it takes longer, which a host built after each edit
	## (`rocx dev`'s, the tests') shouldn't.
	release_profile : List(Str)
	release_profile = ["--config", "profile.release.lto=\"fat\"", "--config", "profile.release.codegen-units=1"]

	## What a server's host can have beyond what every host has, server/host's cargo features: the
	## database engines besides SQLite (D-104), what makes photos' copies (`Images`, D-125) and what
	## runs other apps' server halves (`Wasm`, D-184).
	Feature : [Postgres, Turso, Images, Wasm]

	## A feature as cargo names it (`postgres`), and a host's variant's directory.
	feature_name : Feature -> Str
	feature_name = |feature|
		match feature {
			Postgres => "postgres"
			Turso => "turso"
			Images => "images"
			Wasm => "wasm"
		}

	## A feature from the command line (`--engines postgres,turso`), or `Unknown`.
	feature_of : Str -> Try(Feature, [Unknown])
	feature_of = |named|
		match Hosts.all_features.find_first(|feature| Hosts.feature_name(feature) == named) {
			Ok(feature) => Ok(feature)
			Err(_) => Err(Unknown)
		}

	## Every feature a host can be built with.
	all_features : List(Feature)
	all_features = [Postgres, Turso, Images, Wasm]

	## What `self-build --engines` says of a word it doesn't take (`named`): `sqlite` stands alone.
	engines_refused : Str -> Str
	engines_refused = |named| {
		listed = Str.join_with(Hosts.all_features.map(Hosts.feature_name), ", ")
		if named == "sqlite" {
			"rocx self-build --engines: sqlite stands alone (every host has it), or a list of some of ${listed}"
		} else {
			"rocx self-build --engines: sqlite, or a list of some of ${listed}; not ${named}"
		}
	}

	## The features `--engines` names (`postgres,turso`; `sqlite`, none), or the first it doesn't know.
	features_of : Str -> Try(List(Feature), [Unknown(Str)])
	features_of = |given| {
		if given == "sqlite" {
			return Ok([])
		}
		var $found = []
		for named in given.split_on(",") {
			match Hosts.feature_of(named) {
				Ok(feature) => {
					$found = $found.append(feature)
				}
				Err(Unknown) => return Err(Unknown(named))
			}
		}
		Ok($found)
	}

	## The database engines a server's host can have besides SQLite, which every host has (D-104).
	## `rocx dev`'s host, the tests' and an installed version's have both.
	all_engines : List(Feature)
	all_engines = [Postgres, Turso]

	## The name of a host with `features` alone (`postgres-wasm`; `sqlite`, none): its target
	## directory's, and its directory in an installed version's bundle.
	variant_of : List(Feature) -> Str
	variant_of = |features| if (features.is_empty()) "sqlite" else Str.join_with(features.map(Hosts.feature_name), "-")

	## Whether a release whose host needs `features` links the full host, which has them all: when it
	## needs every engine and wasm; `Images` comes with it either way.
	full_host : List(Feature) -> Bool
	full_host = |features| Hosts.all_engines.all(|engine| features.contains(engine)) and features.contains(Wasm)

	## The engines a release of the app whose main.roc is `text` needs (D-104): none for
	## `database: Sqlite(…)` or an `App.program({ … })` that names none (its default, D-105; SQLite is
	## in every host), Turso's for `database: Turso(…)`, Postgres's for `database: Postgres`; all of
	## them when the program names its database some other way (a value, a call), names two, or is
	## given its record from elsewhere (`App.program(config)`). Comment lines don't count.
	engines_of : Str -> List(Feature)
	engines_of = |text| {
		var $named = []
		for line in Text.lines(text) {
			trimmed = Text.trim(line)
			pieces = trimmed.split_on("database:")
			var $i = 1
			while !trimmed.starts_with("#") and $i < pieces.len() {
				before = (pieces.get($i - 1) ?? "").to_utf8()
				# `sql_database:` and the like are other fields.
				if before.is_empty() or !Text.is_word(Text.at(before, before.len() - 1)) {
					value = Text.trim(pieces.get($i) ?? "")
					engines =
						if value.starts_with("Sqlite(") {
							[]
						} else if value.starts_with("Turso(") {
							[Turso]
						} else if value == "Postgres" or value == "Postgres," or value.starts_with("Postgres ") or value.starts_with("Postgres,") {
							[Postgres]
						} else {
							Hosts.all_engines
						}
					$named = $named.append(engines)
				}
				$i = $i + 1
			}
		}
		match $named.first() {
			Err(_) => if (text.contains("App.program({")) [] else Hosts.all_engines
			Ok(first) => if ($named.all(|each| each == first)) first else Hosts.all_engines
		}
	}

	## The server platform's `main.roc` a release for `target` links with, and the engines its host
	## has (D-104): the platform's own, its host built with every feature (`server_host!`: every
	## engine, `images` and `wasm`), when `engines` names every engine and `wasm` (an app that runs
	## other apps' server halves, D-184), or this is an installed version whose bundle has no host for them;
	## else a copy of the platform's modules in `stage`, with a host of `engines` alone in its
	## `targets/<target>/` (a clone's built by cargo with those features, in a target directory of its
	## own beside the full host's; an installed version's from its bundle,
	## server/platform/engines/<variant>/<target>/), for `roc build --replace-dep` to put in the
	## platform's place. The platform's own targets/ stay as they are, so a `rocx dev` or a test
	## linking against them meanwhile is unaffected. `stage` is `stage_for`'s.
	release_platform! : Str, Target, List(Feature), Str => Try({ main : Str, engines : List(Feature) }, [Failed(Str)])
	release_platform! = |rocx, target, engines, stage| {
		modules = Fs.join([rocx, "server", "platform"])
		host_dir = Fs.join([rocx, "server", "host"])
		full = { main: Fs.join([modules, "main.roc"]), engines: Hosts.all_engines }
		# `engines` may name `Images` (D-125: an app that writes enhanced:src) and `Wasm` (D-184: an app
		# that imports Wasm), which the full host has; one that names every engine but not wasm gets a
		# host of its own, without wasmtime.
		if Hosts.full_host(engines) {
			Hosts.server_host!(rocx, target)?
			return Ok(full)
		}
		triple = Hosts.rust_target(target)
		variant = Hosts.variant_of(engines)
		inputs = Fs.join([stage, "targets", Hosts.target_name(target)])
		if !File.is_dir!(host_dir) {
			# An installed version: the host its bundle carries for these engines (release/pack.sh, a
			# Linux target's SQLite alone or with Postgres), else its full one (a Turso app's: Turso's
			# alone is barely smaller).
			prebuilt = Fs.join([modules, "engines", variant, Hosts.target_name(target), "libhost.a"])
			if !File.exists!(prebuilt) {
				Hosts.server_host!(rocx, target)?
				return Ok(full)
			}
			Hosts.staged!(modules, stage, inputs, prebuilt)?
			for file in ["rcrt1.o", "libunwind.a", "libc.a"] {
				Hosts.copy_if_changed!(Fs.join([modules, "targets", Hosts.target_name(target), file]), Fs.join([inputs, file]))?
			}
			return Ok({ main: Fs.join([stage, "main.roc"]), engines })
		}
		Hosts.sync_shared!(rocx)
		Hosts.staged!(modules, stage, inputs, Hosts.engines_host!(rocx, target, engines)?)?
		if Hosts.is_musl(target) {
			Hosts.musl_runtime!(rocx, triple, inputs)?
		}
		Ok({ main: Fs.join([stage, "main.roc"]), engines })
	}

	## The server's host for `target` with `engines` alone of the database engines beside SQLite
	## (server/host's cargo features, D-104: [] for SQLite alone), built by cargo in a target
	## directory of its own for each set, beside the full host's: the library's path. A release of an
	## app that names one engine links it (`release_platform!`), and a release of rocx carries
	## SQLite's and Postgres's for each Linux target (release/hosts.sh). Only releases link it, so it
	## is built with link-time optimization (`release_profile`), which `rocx dev`'s host and the
	## tests' (`server_host!`) go without.
	engines_host! : Str, Target, List(Feature) => Try(Str, [Failed(Str)])
	engines_host! = |rocx, target, engines| {
		host_dir = Fs.join([rocx, "server", "host"])
		target_dir = Fs.join([host_dir, "target", "engines-${Hosts.variant_of(engines)}"])
		features = if (engines.is_empty()) [] else ["--features", Str.join_with(engines.map(Hosts.feature_name), ",")]
		Hosts.cargo_host!(rocx, host_dir, target, ["--no-default-features", "--target-dir", target_dir].concat(Hosts.release_profile).concat(features))?
		Ok(Fs.join([target_dir, Hosts.rust_target(target), "release", "librocx_server_host.a"]))
	}

	## The platform's modules copied into `stage`, afresh, and `library` as the host in `inputs`
	## (its `targets/<target>/`).
	staged! : Str, Str, Str, Str => Try({}, [Failed(Str)])
	staged! = |modules, stage, inputs, library| {
		Fs.delete_all!(stage)
		Fs.make_dirs!(inputs)
		for name in Fs.entries!(modules) {
			if name.ends_with(".roc") {
				match File.copy!(Fs.join([modules, name]), Fs.join([stage, name])) {
					Ok({}) => {}
					Err(CantCopy(why)) => return Err(Failed(why))
				}
			}
		}
		Hosts.copy_if_changed!(library, Fs.join([inputs, "libhost.a"]))
	}

	## Where a release of the app in `dir` for `target` copies the platform (D-104): in the system's
	## temporary directory (`tmp`, $TMPDIR's), outside the app, whose files rocx's checks and editors
	## read, and outside rocx, which an installed version keeps read-only; one for each app and
	## target, deleted once the server is linked.
	stage_for : Str, Str, Target -> Str
	stage_for = |tmp, dir, target| {
		key = Text.cut(Crypto.SHA256.hash(dir.to_utf8()).to_hex().to_utf8(), 0, 12)
		Fs.join([tmp, "rocx-release-platforms", "${Fs.basename(dir)}-${key}-${Hosts.target_name(target)}"])
	}

	## Takes the debug info out of `server`, a release's executable for a musl target, with LLVM's
	## `llvm-strip --strip-debug` (D-104): Rust's std brings its own into the host (12 MB of it), which
	## nothing in a container reads; the symbols stay, for a backtrace's names. A Mac's executable has
	## none (it stays in the objects it was linked from), and an installed version's hosts are
	## stripped already (release/hosts.sh). Its llvm-strip is rustup's (`llvm-tools`, added when
	## missing), else $LLVM_STRIP or one on PATH; with none, what to say instead.
	strip_debug! : Str, Target, Str => Try(List(Str), [Failed(Str)])
	strip_debug! = |rocx, target, server| {
		if !Hosts.is_musl(target) or !File.is_dir!(Fs.join([rocx, "server", "host"])) {
			return Ok([])
		}
		strip = match Hosts.llvm_strip!(rocx) {
			Ok(found) => found
			Err(NotFound) => return Ok(["rocx build: the server keeps its debug info, as there is no llvm-strip: `rustup component add llvm-tools`, or set LLVM_STRIP"])
		}
		_ = Hosts.run!(Cmd.new(strip).args(["--strip-debug", server]), "llvm-strip --strip-debug")?
		Ok([])
	}

	## LLVM's llvm-strip: $LLVM_STRIP; else rustup's (the `llvm-tools` component, added if it can be:
	## its LLVM is the one the hosts were compiled with); else one on PATH.
	llvm_strip! : Str => Try(Str, [NotFound])
	llvm_strip! = |rocx| {
		match Env.var!("LLVM_STRIP") {
			Ok(given) if !given.is_empty() => return Ok(given)
			_ => {}
		}
		match Hosts.rustup_llvm_strip!(rocx) {
			Ok(found) => return Ok(found)
			Err(NotFound) => {}
		}
		_ = Hosts.run!(Hosts.rust_env!(Cmd.new("rustup").args(["component", "add", "llvm-tools"]), rocx, Bool.True), "rustup component add llvm-tools") ?? ""
		match Hosts.rustup_llvm_strip!(rocx) {
			Ok(found) => Ok(found)
			Err(NotFound) => if (Hosts.on_path!("llvm-strip")) Ok("llvm-strip") else Err(NotFound)
		}
	}

	## rustup's llvm-strip (`llvm-tools`), in the sysroot of the Rust a musl host is built with.
	rustup_llvm_strip! : Str => Try(Str, [NotFound])
	rustup_llvm_strip! = |rocx| {
		sysroot = Text.trim(Hosts.run!(Hosts.rust_env!(Cmd.new("rustc").args(["--print", "sysroot"]), rocx, Bool.True), "rustc --print sysroot") ?? "")
		rustlib = Fs.join([sysroot, "lib", "rustlib"])
		for host in Fs.entries!(rustlib) {
			found = Fs.join([rustlib, host, "bin", "llvm-strip"])
			if File.exists!(found) {
				return Ok(found)
			}
		}
		Err(NotFound)
	}

	## The browser's host (web/host, Rust with no std), built when its Rust is newer than its object
	## (web/platform/targets/wasm32/host.wasm): cargo's static library for wasm32, made one by `zig wasm-ld
	## -r`, every object in it kept. Its default features: every one of the engine's, and a panic's
	## message. Beside it, linked from it, the engine's wasm with all it can do, `engine.wasm`: what `rocx
	## dev` and the tests run an app over, whose path is the answer. An installed version has no
	## host's Rust, only the two.
	web_engine! : Str, Str => Try(Str, [Failed(Str)])
	web_engine! = |rocx, zig| {
		host_dir = Fs.join([rocx, "web", "host"])
		dir = Fs.join([rocx, "web", "platform", "targets", "wasm32"])
		object = Fs.join([dir, "host.wasm"])
		engine = Fs.join([dir, "engine.wasm"])
		if !File.is_dir!(host_dir) {
			if File.exists!(object) and File.exists!(engine) {
				return Ok(engine)
			}
			return Err(Failed("no browser host in ${rocx}: no web/host, and no web/platform/targets/wasm32/host.wasm and engine.wasm"))
		}
		Hosts.web_host_object!(rocx, zig, [], Fs.join([host_dir, "target"]), object)?
		Hosts.whole_engine!(rocx, zig, object, engine)?
		Ok(engine)
	}

	## `engine` linked from `object` when that is newer, with every function an app may ask for.
	whole_engine! : Str, Str, Str, Str => Try({}, [Failed(Str)])
	whole_engine! = |rocx, zig, object, engine|
		if File.modified!(engine) >= File.modified!(object) and File.modified!(engine) >= File.modified!(Fs.join([rocx, "web", "platform", "main.roc"])) {
			Ok({})
		} else {
			Hosts.link_over!(zig, { host: object, exports: Hosts.hosted!(rocx).concat(Hosts.engine_exports), out: engine })
		}

	## What an app runs over, linked: `host` (an object `wasm_object!` made) into a wasm of its own, which
	## gives the app its memory, its table, its stack and the functions `exports` names; what nothing of
	## these reaches is left out. Its stack is first, 1 MiB, so a call too deep goes below the memory and
	## traps, for which the memory stops short of the addresses a wrapped stack pointer has.
	link_over! : Str, { host : Str, exports : List(Str), out : Str } => Try({}, [Failed(Str)])
	link_over! = |zig, asked| {
		Fs.make_dirs!(Fs.dirname(asked.out))
		# Whole or not at all: another build may be copying it.
		partial = "${asked.out}.${Env.pid!().to_str()}.tmp"
		args = ["wasm-ld", "-o", partial, "--strip-all", "--no-entry", "--gc-sections", "--stack-first", "-z", "stack-size=1048576", "--max-memory=4293918720", "--export-table", "--growable-table", "--export=__stack_pointer"].concat(asked.exports.map(|name| "--export=${name}")).concat(["--whole-archive", asked.host])
		_ = Hosts.run!(Cmd.new(zig).args(args), "zig wasm-ld (${Fs.basename(asked.out)})")?
		match File.rename!(partial, asked.out) {
			Ok({}) => Ok({})
			Err(CantRename(why)) => Err(Failed(why))
		}
	}

	## What the page calls on the engine's wasm (web/engine.js; web/host's `rocx_…`).
	engine_exports : List(Str)
	engine_exports = ["rocx_entries", "rocx_start", "rocx_hydrated", "rocx_describe", "rocx_event", "rocx_listens", "rocx_drag_of", "rocx_value", "rocx_submit", "rocx_link", "rocx_popped", "rocx_hashed", "rocx_unknown_entry", "rocx_visitor", "rocx_navigate", "rocx_would_stop", "rocx_document_request", "rocx_answered", "rocx_failed", "rocx_heard", "rocx_fired", "rocx_frame", "rocx_left", "rocx_scratch", "rocx_result", "rocx_result_room", "rocx_call", "rocx_live", "rocx_allocations", "rocx_counts", "rocx_row_key", "rocx_enhanced", "rocx_live_wait", "rocx_pending", "rocx_notes_kept", "rocx_notes_room"]

	## What an app may ask of what it runs over: Roc's own functions, and the platform's hosted ones as
	## web/platform/main.roc names them.
	hosted! : Str => List(Str)
	hosted! = |rocx| {
		named = Text.lines(Fs.read_or_empty!(Fs.join([rocx, "web", "platform", "main.roc"]))).map(Text.trim).keep_if(|line| line.starts_with("\"roc_") and line.contains("\": Host."))
		["roc_alloc", "roc_dealloc", "roc_realloc", "roc_dbg", "roc_expect_failed", "roc_crashed"].concat(named.map(|line| line.drop_prefix("\"").split_on("\"").first() ?? ""))
	}

	## The tests' browser host (`rocx self-build --host web --render`, test/repo.mjs's
	## renderPlatform): web/host with its `render` feature too (the engine's server mode in the app's
	## wasm, so a test renders a page in Node as the server does), in a cargo target directory of its
	## own, linked into web/test/build/render-engine.wasm; never the platform's engine.wasm.
	render_host! : Str, Str => Try(Str, [Failed(Str)])
	render_host! = |rocx, zig| {
		object = Fs.join([rocx, "web", "test", "build", "render-host.wasm"])
		engine = Fs.join([rocx, "web", "test", "build", "render-engine.wasm"])
		Hosts.web_host_object!(rocx, zig, ["--features", "render"], Fs.join([rocx, "web", "host", "target-render"]), object)?
		if File.modified!(engine) < File.modified!(object) or File.modified!(engine) < File.modified!(Fs.join([rocx, "web", "platform", "main.roc"])) {
			Hosts.link_over!(zig, { host: object, exports: Hosts.hosted!(rocx).concat(Hosts.engine_exports).append("rocx_render"), out: engine })?
		}
		Ok(engine)
	}

	## The browser's host for an app's release build: the engine's `features` alone (web/host's cargo
	## features, those the app's code uses: Static.roc's `features!`), no panic's message. Built once
	## for each set of features, into web/host/target/features/<set>/: its object, which the app's engine
	## is linked from (`AppWasm.engine!`). An installed version (no web/host) has the one with every feature.
	web_host_for! : Str, Str, List(Str) => Try(Str, [Failed(Str)])
	web_host_for! = |rocx, zig, features| {
		host_dir = Fs.join([rocx, "web", "host"])
		if !File.is_dir!(host_dir) {
			_ = Hosts.web_engine!(rocx, zig)?
			return Ok(Fs.join([rocx, "web", "platform", "targets", "wasm32", "host.wasm"]))
		}
		set = if (features.is_empty()) "none" else Str.join_with(Text.sorted(features), "-")
		dir = Fs.join([host_dir, "target", "features", set])
		object = Fs.join([dir, "host.wasm"])
		Hosts.web_host_object!(rocx, zig, if (features.is_empty()) ["--no-default-features"] else ["--no-default-features", "--features", Str.join_with(features, ",")], Fs.join([dir, "cargo"]), object)?
		Ok(object)
	}

	## The host the playground's compiler links an app with, in the page, into one wasm (web/host's
	## `whole`), with every feature: its object.
	linked_host! : Str, Str => Try(Str, [Failed(Str)])
	linked_host! = |rocx, zig| {
		dir = Fs.join([rocx, "web", "host", "target", "whole"])
		object = Fs.join([dir, "host.wasm"])
		Hosts.web_host_object!(rocx, zig, ["--features", "whole"], Fs.join([dir, "cargo"]), object)?
		Ok(object)
	}

	## web/host built with `flags` (its features) in `target`, made the relocatable object `object`
	## (`zig wasm-ld -r`), when its Rust, rocx-memory's (web/memory) or rocx-engine's (engine/: the
	## browser's host is the engine for wasm32, D-158) is newer than the object. Its
	## source paths are written from the repository (`rocx/…`) and the home directory (`~/…`), so a
	## panic's place in the wasm names neither the builder's home nor where the repository is.
	web_host_object! : Str, Str, List(Str), Str, Str => Try({}, [Failed(Str)])
	web_host_object! = |rocx, zig, flags, target, object| Hosts.wasm_object!(rocx, zig, { crate: ["web", "host"], library: "librocx_web_host.a", sources: [["web", "memory"], ["engine"]], flags, target, object })

	## What an app runs over on a phone (D-267): native/module, linked into a wasm of its own,
	## native/module/target/half.wasm, which native/core's build takes in (its build.rs). An installed
	## version's phones' hosts have it in them.
	half! : Str, Str => Try(Str, [Failed(Str)])
	half! = |rocx, zig| {
		target = Fs.join([rocx, "native", "module", "target"])
		object = Fs.join([target, "host.wasm"])
		half = Fs.join([target, "half.wasm"])
		Hosts.wasm_object!(rocx, zig, { crate: ["native", "module"], library: "librocx_module.a", sources: [["native", "bridge"], ["web", "memory"], ["engine"]], flags: [], target, object })?
		if File.modified!(half) < File.modified!(object) or File.modified!(half) < File.modified!(Fs.join([rocx, "web", "platform", "main.roc"])) {
			Hosts.link_over!(zig, { host: object, exports: Hosts.hosted!(rocx).concat(Hosts.half_exports), out: half })?
		}
		Ok(half)
	}

	## native/module's ways in, for the linker to keep.
	half_exports : List(Str)
	half_exports = ["rocx_entries", "rocx_mount", "rocx_run", "rocx_release", "rocx_unwound", "rocx_reclaim"]

	## A host for wasm32, made one relocatable object (`zig wasm-ld -r`), when its crate or
	## one of `sources` (folders, as their names from the repository) is newer than the object.
	wasm_object! : Str, Str, { crate : List(Str), library : Str, sources : List(List(Str)), flags : List(Str), target : Str, object : Str } => Try({}, [Failed(Str)])
	wasm_object! = |rocx, zig, asked| {
		named = Str.join_with(asked.crate, "/")
		host_dir = Fs.join([rocx].concat(asked.crate))
		{ flags, target, object, .. } = asked
		built = File.modified!(object)
		var $fresh = Hosts.not_newer!(host_dir, built)
		for source in asked.sources {
			$fresh = $fresh and Hosts.not_newer!(Fs.join([rocx].concat(source)), built)
		}
		if $fresh {
			return Ok({})
		}
		triple = "wasm32-unknown-unknown"
		sysroot = Text.trim(Hosts.run!(Hosts.rust_env!(Cmd.new("rustc").args(["--print", "sysroot"]), rocx, Bool.False), "rustc --print sysroot")?)
		if !File.is_dir!(Fs.join([sysroot, "lib", "rustlib", triple])) {
			_ = Hosts.run!(Hosts.rust_env!(Cmd.new("rustup").args(["target", "add", triple]), rocx, Bool.False), "rustup target add ${triple}")?
		}
		home = Env.var!("HOME") ?? ""
		remapped = (if (home.is_empty()) [] else ["--remap-path-prefix=${home}=~"]).append("--remap-path-prefix=${Fs.real!(rocx)}=rocx")
		cargo = Hosts.rust_env!(Cmd.new("cargo").args(["build", "--release", "--target", triple, "--target-dir", target].concat(flags)).cwd(host_dir), rocx, Bool.False).env("CARGO_ENCODED_RUSTFLAGS", Str.join_with(remapped, "\u(1f)"))
		_ = Hosts.run!(cargo, "cargo build --release --target ${triple} ${Str.join_with(flags, " ")} (${named})")?
		Fs.make_dirs!(Fs.dirname(object))
		# Whole or not at all: another build may be linking against it right now.
		partial = "${object}.${Env.pid!().to_str()}.tmp"
		library = Fs.join([target, triple, "release", asked.library])
		_ = Hosts.run!(Cmd.new(zig).args(["wasm-ld", "-r", "--whole-archive", library, "-o", partial]), "zig wasm-ld -r (${named})")?
		match File.rename!(partial, object) {
			Ok({}) => Ok({})
			Err(CantRename(why)) => Err(Failed(why))
		}
	}

	## Whether nothing under `dir` (but its builds, `target/` and `target-render/`) changed after
	## `time` (nanoseconds since the epoch; 0, never built, is always older).
	not_newer! : Str, U64 => Bool
	not_newer! = |dir, time| {
		if time == 0 {
			return Bool.False
		}
		for name in Fs.entries!(dir) {
			path = Fs.join([dir, name])
			if name != "target" and name != "target-render" and !name.starts_with(".") {
				if File.is_dir!(path) {
					if !Hosts.not_newer!(path, time) {
						return Bool.False
					}
				} else if File.modified!(path) > time {
					return Bool.False
				}
			}
		}
		Bool.True
	}

	## The CLI platform's host (cli/host), which rocx itself is built on, built and put where Roc links
	## it when its Rust is newer than the library; a musl target's C runtime beside it, as the
	## server's has (a release's rocx for Linux, release/hosts.sh).
	cli_host! : Str, Target => Try({}, [Failed(Str)])
	cli_host! = |rocx, target| {
		if Hosts.cli_host_fresh!(rocx, target) {
			return Ok({})
		}
		host_dir = Fs.join([rocx, "cli", "host"])
		dir = Fs.join([rocx, "cli", "platform", "targets", Hosts.target_name(target)])
		library = Fs.join([dir, "libhost.a"])
		triple = Hosts.rust_target(target)
		Hosts.cargo_host!(rocx, host_dir, target, [])?
		Fs.make_dirs!(dir)
		partial = "${library}.${Env.pid!().to_str()}.tmp"
		match File.copy!(Fs.join([host_dir, "target", triple, "release", "librocx_cli_host.a"]), partial) {
			Ok({}) => {}
			Err(CantCopy(why)) => return Err(Failed(why))
		}
		# Its time now, whatever cargo's copy says: the library's time says when its sources were
		# last built, even when cargo had nothing to do (a copy may keep the time it had).
		_ = Hosts.run!(Cmd.new("touch").arg(partial), "touch ${partial}")?
		match File.rename!(partial, library) {
			Ok({}) => {}
			Err(CantRename(why)) => return Err(Failed(why))
		}
		if Hosts.is_musl(target) {
			Hosts.musl_runtime!(rocx, triple, dir)?
		}
		Ok({})
	}

	## Whether the CLI platform's host for `target` is there and newer than its Rust, the splitter's
	## too (with a musl target's C runtime beside it).
	cli_host_fresh! : Str, Target => Bool
	cli_host_fresh! = |rocx, target| {
		dir = Fs.join([rocx, "cli", "platform", "targets", Hosts.target_name(target)])
		runtime = !Hosts.is_musl(target) or File.exists!(Fs.join([dir, "rcrt1.o"]))
		built = File.modified!(Fs.join([dir, "libhost.a"]))
		# The splitter (split/, D-226) is a crate the host is built with.
		runtime and Hosts.not_newer!(Fs.join([rocx, "cli", "host"]), built) and Hosts.not_newer!(Fs.join([rocx, "split"]), built)
	}

	## `rocx self-build` (`args`, the words after it), for the repo's Justfile and JavaScript
	## (test/repo.mjs), in a clone (`rocx`): what it is asked for, built when its sources changed,
	## and its path on stdout.
	##
	## - Nothing: rocx itself (bin/rocx, `rocx_binary!`; the rocx running this is the one before),
	##   and the server platform's copies of web/platform's modules (`sync_shared!`).
	## - `--target <target> --output <file>`: rocx for another target (a release's, release/hosts.sh).
	## - `--host server [--target <target>] [--engines sqlite|<engine>,…]`: the server's host
	##   (`server_host!`), or the one with those database engines alone (`engines_host!`).
	## - `--host web [--render]`: the engine's wasm (`web_engine!`), or the tests' (`render_host!`).
	## - `--host phone`: what an app runs over on a phone (`half!`).
	## - `--host cli [--target <target>]`: the CLI platform's host (`cli_host!`).
	## - `--host android --output <dir>` and `--host phone-tools --target <target> --output <dir>`: the
	##   phones' half an installed version has (Phone.roc's `release!`).
	self_build! : Str, List(Str) => Try({}, [Exit(I32)])
	self_build! = |rocx, args| {
		valued = ["--host", "--target", "--engines", "--output"]
		var $i = 0
		while $i < args.len() {
			word = args.get($i) ?? ""
			if valued.contains(word) and $i + 1 < args.len() {
				$i = $i + 2
			} else if word == "--render" {
				$i = $i + 1
			} else {
				_ = Stderr.line!("rocx self-build: not `${word}`: it takes --host server|web|phone|cli|android|phone-tools, --target, --engines, --output and --render")
				return Err(Exit(2))
			}
		}
		given = |name|
			match args.find_first_index(|word| word == name) {
				Ok(at) => args.get(at + 1) ?? ""
				Err(_) => ""
			}
		native =
			match Hosts.native_target!() {
				Ok(found) => found
				Err(Failed(message)) => {
					_ = Stderr.line!(message)
					return Err(Exit(1))
				}
			}
		target =
			match given("--target") {
				"" => native
				named =>
					match Hosts.target_of(named) {
						Ok(found) => found
						Err(Unknown) => {
							_ = Stderr.line!("rocx self-build --target: one of ${Str.join_with(Hosts.all_targets.map(Hosts.target_name), ", ")}, not ${named}")
							return Err(Exit(2))
						}
					}
			}
		engines =
			match given("--engines") {
				"" => None
				named =>
					match Hosts.features_of(named) {
						Ok(features) => Some(features)
						Err(Unknown(word)) => {
							_ = Stderr.line!(Hosts.engines_refused(word))
							return Err(Exit(2))
						}
					}
			}
		output = given("--output")
		built =
			match given("--host") {
				"" if !output.is_empty() => Hosts.rocx_for!(rocx, target, Fs.resolve(Fs.cwd!(), [output]))
				"" if target != native => Err(Failed("rocx self-build --target ${Hosts.target_name(target)}: and --output, where rocx for it goes"))
				"" =>
					match Hosts.rocx_binary!(rocx, native) {
						Ok(_) => {
							Hosts.sync_shared!(rocx)
							Ok(Fs.join([rocx, "bin", "rocx"]))
						}
						Err(failed) => Err(failed)
					}
				"server" =>
					match engines {
						Some(features) => Hosts.engines_host!(rocx, target, features)
						None =>
							match Hosts.server_host!(rocx, target) {
								Ok({}) => Ok(Fs.join([rocx, "server", "platform", "targets", Hosts.target_name(target), "libhost.a"]))
								Err(failed) => Err(failed)
							}
					}
				"web" if args.contains("--render") => Hosts.render_host!(rocx, Hosts.zig!(rocx))
				"web" => Hosts.web_engine!(rocx, Hosts.zig!(rocx))
				"phone" => Hosts.half!(rocx, Hosts.zig!(rocx))
				"cli" =>
					match Hosts.cli_host!(rocx, target) {
						Ok({}) => Ok(Fs.join([rocx, "cli", "platform", "targets", Hosts.target_name(target), "libhost.a"]))
						Err(failed) => Err(failed)
					}
				other => Err(Failed("rocx self-build --host ${other}: server, web, phone, cli, android or phone-tools"))
			}
		match built {
			Ok(path) => {
				_ = Stdout.line!(path)
				Ok({})
			}
			Err(Failed(message)) => {
				_ = Stderr.line!(message)
				Err(Exit(1))
			}
		}
	}

	## rocx for `target` (a release's: release/hosts.sh, for each target it carries), on the CLI
	## platform's host for it, into `out`: its path.
	rocx_for! : Str, Target, Str => Try(Str, [Failed(Str)])
	rocx_for! = |rocx, target, out| {
		Hosts.cli_host!(rocx, target)?
		Hosts.build_rocx!(rocx, target, out)?
		Ok(out)
	}

	## rocx itself (bin/rocx), built again from its Roc, optimized, when it is older than rocx-cli/
	## (but its JavaScript), the CLI platform's modules or its host, or the packages it imports
	## (`rocx_fresh!`), holding a lock
	## (bin/.rocx-building), since the tests build it in several processes at once; the host too is
	## built holding it, or each would run cargo and copy its library while another's cargo was
	## writing it: whether it was built. It says on stderr that it builds (a minute or so) or waits,
	## since `just dev` and every recipe wait on it before anything else.
	rocx_binary! : Str, Target => Try(Bool, [Failed(Str)])
	rocx_binary! = |rocx, target| {
		out = Fs.join([rocx, "bin", "rocx"])
		if Hosts.rocx_fresh!(rocx, target) {
			return Ok(Bool.False)
		}
		lock = Fs.join([rocx, "bin", ".rocx-building"])
		var $waiting = Bool.True
		var $told = Bool.False
		while $waiting {
			match File.create_new!(lock, "${Env.pid!().to_str()}") {
				Ok({}) => {
					$waiting = Bool.False
				}
				Err(CantWrite(why)) => return Err(Failed("rocx: can't take bin/.rocx-building: ${why}"))
				Err(Exists) => {
					# Another process is building it: wait for it. A lock whose process is gone (a build
					# stopped with ^C) is taken at once; one with no pid in it after ten minutes.
					holder = U32.from_str(Text.trim(Fs.read_or_empty!(lock))) ?? 0
					if holder > 0 and !Env.alive!(holder) {
						_ = File.delete!(lock)
					} else if File.modified!(lock) > 0 and Time.now_ns!() - File.modified!(lock) > 10 * 60 * 1_000_000_000 {
						_ = File.delete!(lock)
					} else {
						if !$told {
							who = if (holder > 0) "process ${holder.to_str()}" else "another process"
							_ = Stderr.line!("rocx: ${who} is building bin/rocx; waiting for it")
							$told = Bool.True
						}
						Time.sleep!(200)
					}
					if Hosts.rocx_fresh!(rocx, target) {
						return Ok(Bool.False)
					}
				}
			}
		}
		started = Time.now_ms!()
		_ = Stderr.line!("rocx: building bin/rocx again, as its sources changed (a minute or so)")
		built = Hosts.build_locked!(rocx, target, out)
		_ = File.delete!(lock)
		match built {
			Ok(Bool.True) => {
				_ = Stderr.line!("rocx: built bin/rocx in ${((Time.now_ms!() - started) // 1000).to_str()} s")
			}
			_ => {}
		}
		built
	}

	## Holding bin/.rocx-building: the CLI platform's host, then rocx, unless another process built
	## it meanwhile.
	build_locked! : Str, Target, Str => Try(Bool, [Failed(Str)])
	build_locked! = |rocx, target, out| {
		Hosts.cli_host!(rocx, target)?
		if Hosts.rocx_fresh!(rocx, target) {
			return Ok(Bool.False)
		}
		Hosts.build_rocx!(rocx, target, out)?
		Ok(Bool.True)
	}

	## rocx (rocx-cli/main.roc) for `target`, optimized, into `out`: through a file beside it, renamed
	## into place, so a rocx running from `out` meanwhile goes on. Its CLI host must be built.
	build_rocx! : Str, Target, Str => Try({}, [Failed(Str)])
	build_rocx! = |rocx, target, out| {
		roc = Hosts.roc!(rocx)?
		building = "${out}.building-${Env.pid!().to_str()}"
		Fs.make_dirs!(Fs.dirname(out))
		ran =
			match Cmd.new(roc).args(["build", "--opt=speed", "--target=${Hosts.target_name(target)}", "--output=${building}", Fs.join([rocx, "rocx-cli", "main.roc"])]).output!() {
				Ok(done) => done
				Err(CantStart(why)) => return Err(Failed("building rocx (rocx-cli/main.roc) failed: ${why}"))
			}
		# 1: errors (the binary would crash where they are); 2: warnings only.
		if ran.code == 1 or !File.exists!(building) {
			return Err(Failed("building rocx (rocx-cli/main.roc) failed:\n${ran.stdout}${ran.stderr}"))
		}
		if ran.code == 2 {
			_ = Stderr.line!("rocx (rocx-cli/main.roc) built with warnings:\n${ran.stdout}${ran.stderr}")
		}
		match File.rename!(building, out) {
			Ok({}) => Ok({})
			Err(CantRename(why)) => Err(Failed(why))
		}
	}

	## Whether bin/rocx is newer than everything it is built from.
	rocx_fresh! : Str, Target => Bool
	rocx_fresh! = |rocx, target| {
		built = File.modified!(Fs.join([rocx, "bin", "rocx"]))
		sources = Fs.entries!(Fs.join([rocx, "rocx-cli"])).keep_if(|name| !name.ends_with(".mjs")).map(|name| Fs.join([rocx, "rocx-cli", name]))
		modules = Fs.entries!(Fs.join([rocx, "cli", "platform"])).keep_if(|name| name.ends_with(".roc")).map(|name| Fs.join([rocx, "cli", "platform", name]))
		# The packages rocx imports (rocx-cli/main.roc's header): headless (`rocx render`), qr (rocx dev
		# --android --lan's code), time (an image's date), tools, and crypto, which headless and tools
		# import; and the script Render.roc takes from packages/video. CI caches bin/rocx keyed on the
		# same files (.github/actions/setup/action.yml).
		var $packaged = [Fs.join([rocx, "packages", "video", "clock.js"])]
		for folder in ["crypto", "headless", "qr", "time", "tools"] {
			$packaged = $packaged.concat(Fs.entries!(Fs.join([rocx, "packages", folder])).keep_if(|name| name.ends_with(".roc")).map(|name| Fs.join([rocx, "packages", folder, name])))
		}
		library = Fs.join([rocx, "cli", "platform", "targets", Hosts.target_name(target), "libhost.a"])
		built > 0
			and Hosts.cli_host_fresh!(rocx, target)
			and Hosts.all_older!(sources.concat(modules).concat($packaged).append(library), built)
	}

	all_older! : List(Str), U64 => Bool
	all_older! = |files, time| {
		for file in files {
			if File.modified!(file) > time {
				return Bool.False
			}
		}
		Bool.True
	}
}

expect Hosts.env_file([], Bool.True) == ["--env-file", ".env"]
expect Hosts.env_file(["--debug"], Bool.False) == []
expect Hosts.env_file(["--env-file", "staging.env"], Bool.True) == []
expect Hosts.env_file(["--env-file=staging.env"], Bool.True) == []
expect Hosts.env_file_named(["--debug", "--env-file", ".env"]) == Some(".env")
expect Hosts.env_file_named(["--env-file=staging.env"]) == Some("staging.env")
expect Hosts.env_file_named(["--debug"]) == None
# An env file read as the server reads it: comments, export, quotes; a value running over lines
# passed over, lines and all.
expect {
	text = "# dev\nPORT=5173\nexport ORIGIN = http://localhost:5173 # the app\nKEY='a=b'\nCERT=\"line\nPORT=1\"\nPUBLIC_URL=\"http://x\\\"y\"\nnot a setting\n"
	Hosts.env_settings(text) == [{ name: "PORT", value: "5173" }, { name: "ORIGIN", value: "http://localhost:5173" }, { name: "KEY", value: "a=b" }, { name: "PUBLIC_URL", value: "http://x\"y" }]
}
# The environment's value wins, unless it is empty; the file's last one otherwise.
expect Hosts.setting("9000", [{ name: "PORT", value: "5173" }], "PORT") == "9000"
expect Hosts.setting("", [{ name: "PORT", value: "1" }, { name: "PORT", value: "5173" }], "PORT") == "5173"
expect Hosts.setting("", [], "PORT") == ""
# --port, else PORT (the environment's or the file's), else 8080.
expect Hosts.dev_port(Some("3000"), "5173") == "3000"
expect Hosts.dev_port(None, "5173") == "5173"
expect Hosts.dev_port(None, "") == "8080"
# Said when the app's address is this machine at another port; not for a tunnel's, nor when it agrees.
expect Hosts.port_mismatch("ORIGIN", "http://localhost:5173", "8080").starts_with("ORIGIN is http://localhost:5173, but rocx dev serves on port 8080: the app's links and sign-ins lead to port 5173.")
expect Hosts.port_mismatch("ORIGIN", "http://localhost:8080/", "8080") == ""
expect Hosts.port_mismatch("PUBLIC_URL", "http://127.0.0.1:8080", "8080") == ""
expect Hosts.port_mismatch("PUBLIC_URL", "https://abc.ngrok.app", "8080") == ""
expect Hosts.port_mismatch("ORIGIN", "", "8080") == ""
expect Hosts.port_mismatch("ORIGIN", "http://localhost", "8080").contains("lead to port 80.")
expect Hosts.port_mismatch("ORIGIN", "http://[::1]:3000", "8080").contains("lead to port 3000.")
expect Hosts.scheme_mismatch("ORIGIN", "http://localhost:5173", "https").starts_with("ORIGIN is http://localhost:5173, but rocx dev serves https://")
expect Hosts.scheme_mismatch("ORIGIN", "https://localhost:5173", "https") == ""
expect Hosts.scheme_mismatch("PUBLIC_URL", "http://app.example", "https") == ""
expect Hosts.scheme_mismatch("ORIGIN", "https://[::1]:3000/", "http").ends_with("Change ORIGIN to http://[::1]:3000.")
expect Hosts.scheme_mismatch("ORIGIN", "", "https") == ""
expect Hosts.engines_of("app [program] { pf: platform \"x\" }\n\nprogram = App.program({\n\tinit!: |_| Ok({}),\n\tdatabase: Sqlite(\"data/app.db\"),\n})\n") == []
expect Hosts.engines_of("program = App.program({\n\tdatabase: Turso(\"data/app.db\"),\n})\n") == [Turso]
expect Hosts.engines_of("program = App.program({\n\tdatabase: Postgres,\n})\n") == [Postgres]
expect Hosts.engines_of("program = App.program({ init!: |_| Ok({}), database: Postgres })\n") == [Postgres]
expect Hosts.features_of("sqlite") == Ok([]) and Hosts.features_of("postgres,wasm") == Ok([Postgres, Wasm]) and Hosts.features_of("postgres,mysql") == Err(Unknown("mysql"))
expect Hosts.all_features.all(|feature| Hosts.feature_of(Hosts.feature_name(feature)) == Ok(feature))
expect Hosts.features_of("sqlite,postgres") == Err(Unknown("sqlite")) and Hosts.engines_refused("sqlite") == "rocx self-build --engines: sqlite stands alone (every host has it), or a list of some of postgres, turso, images, wasm"
expect Hosts.engines_refused("mysql") == "rocx self-build --engines: sqlite, or a list of some of postgres, turso, images, wasm; not mysql"
expect Hosts.variant_of([]) == "sqlite" and Hosts.variant_of([Postgres, Turso]) == "postgres-turso"
expect Hosts.all_targets.all(|target| Hosts.target_of(Hosts.target_name(target)) == Ok(target)) and Hosts.target_of("windows") == Err(Unknown)
# What `uname -sm` says: a Mac or Linux, arm64 or x86_64; anything else, or nothing, unsupported.
expect Hosts.target_of_uname("Darwin arm64\n") == Ok(Arm64Mac)
expect Hosts.target_of_uname("Darwin x86_64\n") == Ok(X64Mac)
expect Hosts.target_of_uname("Linux aarch64\n") == Ok(Arm64Musl) and Hosts.target_of_uname("Linux arm64") == Ok(Arm64Musl)
expect Hosts.target_of_uname("Linux x86_64\n") == Ok(X64Musl)
expect Hosts.target_of_uname("Linux riscv64\n") == Err(Unsupported("Linux riscv64"))
expect Hosts.target_of_uname("FreeBSD amd64\n") == Err(Unsupported("FreeBSD amd64"))
expect Hosts.target_of_uname("MINGW64_NT-10.0 x86_64\n") == Err(Unsupported("MINGW64_NT-10.0 x86_64"))
expect Hosts.target_of_uname("") == Err(Unsupported(""))
expect Hosts.all_targets.map(Hosts.linux_of) == [Arm64Musl, X64Musl, Arm64Musl, X64Musl]
expect Hosts.engines_of("## App.program also takes `plugins`, `openapi`, `database` and `cross_site`.\nprogram = App.program({ init!: |_| Ok({}) })\n") == []
expect Hosts.engines_of("# database: Turso(\"x\") on a comment's line\nprogram = App.program({ database: Sqlite(\"a.db\") })\n") == []
expect Hosts.engines_of("program = App.program({ database: chosen, sql_database: Turso(\"x\") })\n") == Hosts.all_engines
expect Hosts.engines_of("a = { database: Sqlite(\"a\") }\nb = { database: Turso(\"b\") }\n") == Hosts.all_engines
expect Hosts.engines_of("import Config\n\nprogram = App.program(Config.app)\n") == Hosts.all_engines
expect Hosts.full_host([Postgres, Turso, Images, Wasm])
expect Hosts.full_host([Postgres, Turso, Wasm])
expect !Hosts.full_host([Postgres, Turso])
expect !Hosts.full_host([Postgres, Turso, Images])
expect !Hosts.full_host([Wasm])

## The value in `text` (what follows an opening `quote`) up to its closing quote, unescaped in
## double quotes; `None` when the line doesn't close it.
closed : Str, Str -> [None, Some(Str)]
closed = |text, quote| {
	if quote == "'" {
		parts = text.split_on("'")
		if (parts.len() > 1) Some(parts.first() ?? "") else None
	} else {
		bytes = text.to_utf8()
		var $value = []
		var $i = 0
		var $found = None
		while $i < bytes.len() and $found == None {
			byte = bytes.get($i) ?? 0
			if byte == '\\' and $i + 1 < bytes.len() {
				next = bytes.get($i + 1) ?? 0
				$value = $value.append(if (next == 'n') '\n' else if (next == 'r') '\r' else if (next == 't') '\t' else next)
				$i = $i + 2
			} else if byte == '"' {
				$found = Some(Str.from_utf8_lossy($value))
			} else {
				$value = $value.append(byte)
				$i = $i + 1
			}
		}
		$found
	}
}
