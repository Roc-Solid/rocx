## What the phones' builds share (Android.roc, Ios.roc; D-265): the app's Roc as a WebAssembly module (D-267), Rust for a
## phone's target, the stylesheet compiled for the phone (D-156), the certificate authorities an app
## trusts (`--trust`, D-165), and text put in a manifest. They build with `native/` (rocx-native and
## its shells): its sources in a clone of the repository, and in an installed version what its release
## built of them (D-277, `release/pack.sh`), so an app's build needs neither Rust nor the NDK there.
import pf.Cmd
import pf.Env
import pf.File
import Address
import AppWasm
import Build
import Fs
import Hashed
import Hosts
import Remap
import Term
import Text

Native := [].{

	## `native/` in `rocx`, or why there is none.
	dir! : Str => Try(Str, [Failed(Str)])
	dir! = |rocx| {
		dir = Fs.join([rocx, "native"])
		if (File.is_dir!(dir)) Ok(dir) else Err(Failed("the rocx in ${rocx} is without the phones' half (native/): one made before rocx had it, or a part of one. `rocx upgrade` gets a whole one"))
	}

	## `native/`'s sources, for what a release has no build of (iOS's shell).
	sources! : Str => Try(Str, [Failed(Str)])
	sources! = |rocx|
		if Hosts.is_clone!(rocx) {
			Native.dir!(rocx)
		} else {
			Err(Failed("iOS's shell is built from rocx's sources, which an installed version doesn't have: build with a clone of its repository, its bin/rocx and the app's .rocx linked to it"))
		}

	## The programs of the phones' half that run on this machine: an app's stylesheet compiled for a
	## phone (D-156), its updates over the air (D-268), and an app mounted on this Mac (native/mac).
	Program : [Css, Update, Runner]

	program_name : Program -> Str
	program_name = |program|
		match program {
			Css => "rocx-css"
			Update => "rocx-update"
			Runner => "rocx-native-mac"
		}

	## Its crate in `native/`.
	program_crate : Program -> Str
	program_crate = |program|
		match program {
			Css | Update => "rocx-native"
			Runner => "rocx-native-mac"
		}

	## Its executable: built in a clone (cargo does nothing when nothing changed), an installed
	## version's as its release has it.
	program! : Str, Program => Try(Str, [Failed(Str)])
	program! = |rocx, program| {
		native = Native.dir!(rocx)?
		name = Native.program_name(program)
		if !Hosts.is_clone!(rocx) {
			return Ok(Fs.join([native, "bin", name]))
		}
		Native.with_half!(rocx, program)?
		_ = Hosts.run!(Hosts.rust_env!(Cmd.new("cargo").args(["build", "-q", "--release", "-p", Native.program_crate(program), "--bin", name]).cwd(native), rocx, Bool.False), "cargo build (${name})")?
		Ok(Fs.join([native, "target", "release", name]))
	}

	## The runner runs apps, over what a phone has for them (`Hosts.half!`), which its build takes in.
	with_half! : Str, Program => Try({}, [Failed(Str)])
	with_half! = |rocx, program|
		match program {
			Runner => {
				_ = Hosts.half!(rocx, Hosts.zig!(rocx))?
				Ok({})
			}
			Css | Update => Ok({})
		}

	## What a release carries of them for `target`, into `<out>/bin/` (`rocx self-build --host
	## phone-tools`): the Mac's runner on an Apple silicon Mac alone.
	programs_for! : Str, Hosts.Target, Str => Try({}, [Failed(Str)])
	programs_for! = |rocx, target, out| {
		native = Native.sources!(rocx)?
		programs = if (target == Arm64Mac) [Css, Update, Runner] else [Css, Update]
		for program in programs {
			Native.with_half!(rocx, program)?
			name = Native.program_name(program)
			# A Linux one is linked by Rust's own linker, whatever this machine is: the hosts are libraries,
			# which Roc links, so nothing else here links one.
			linker = if (Hosts.is_musl(target)) ["linker=\"rust-lld\""] else []
			flags = "rustflags=[${Str.join_with(Native.no_home!(native).split_on("\u(1f)").map(|flag| "\"${flag}\""), ", ")}]"
			settings = linker.append(flags).join_map(|setting| ["--config", "target.${Hosts.rust_target(target)}.${setting}"])
			Hosts.cargo_host!(rocx, native, target, ["-p", Native.program_crate(program), "--bin", name].concat(settings))?
			Fs.make_dirs!(Fs.join([out, "bin"]))
			Native.copy!(Fs.join([native, "target", Hosts.rust_target(target), "release", name]), Fs.join([out, "bin", name]))?
		}
		Ok({})
	}

	# ---- The app ----

	## The app's Roc for `target` as an archive (the app alone, no host), at `archive`: the browser's
	## copy written into `client` first (`rocx generate --client`; with the components' stories for
	## `stories`, as a server built by `rocx generate --dev` names its stylesheet).
	app! : { rocx : Str, roc : Str, dir : Str, client : Str, stories : Bool, styled : Bool } => Try({}, [Failed(Str)])
	app! = |asked| {
		cwd = Fs.cwd!()
		generated = Term.step!(
			asked.styled,
			"app modules",
			||
				match Build.build!([asked.dir], { client: Some(asked.client), cwd, dev: asked.stories, release: Bool.False, rocx: asked.rocx }) {
					Ok(built) if Build.ok(built) => Ok(Build.said!(built, cwd))
					Ok(built) => Err(Failed(Str.join_with(Build.said!(built, cwd), "\n")))
					Err(Failed(message)) => Err(Failed(message))
				},
		)?
		if !generated.is_empty() {
			Term.note!(Str.join_with(generated, "\n"))
		}
		if (File.exists!(Fs.join([asked.client, "main.roc"]))) Ok({}) else Err(Failed("the app has no pages (routes/+page.rocx): there is nothing for a phone to show"))
	}

	## `client`'s program built for a phone (D-267), at `--opt=<opt>`: `app.wasm` in `out`, the app's Roc
	## alone, as a browser has it, but whole: every page is in it. An app of one page has the browser's file
	## (D-284). Its reports at their .rocx lines;
	## warnings alone are shown.
	module! : { rocx : Str, roc : Str, opt : Str, client : Str, out : Str } => Try({}, [Failed(Str)])
	module! = |asked| {
		build! = |args| {
			ran = match Cmd.new(asked.roc).args(["build"].concat(args)).env("NO_COLOR", "1").output!() {
				Ok(done) => done
				Err(CantStart(why)) => return Err(Failed("the app's Roc: ${why}"))
			}
			said = Remap.remap!(ran.stdout.concat(ran.stderr))
			# 2: warnings alone.
			if ran.code != 0 and ran.code != 2 {
				return Err(Failed("${Text.trim_end(said)}\nthe app's Roc didn't build"))
			}
			if ran.code == 2 {
				Term.note!(Text.trim_end(said))
			}
			Ok({})
		}
		_ = AppWasm.app!({ zig: Hosts.zig!(asked.rocx), build! }, { program: Fs.join([asked.client, "main.roc"]), level: asked.opt, paged: Bool.False, out: asked.out, scratch: Fs.join([asked.out, "module"]) })?
		Ok({})
	}

	# ---- Rust ----

	## cargo's environment for a target: `[]` for the system's toolchain, else .tools/rust's.
	Rust : List({ name : Str, value : Str })

	with_rust : Cmd, Rust -> Cmd
	with_rust = |command, rust| rust.fold(command, |given, each| given.env(each.name, each.value))

	## rustc's flags (CARGO_ENCODED_RUSTFLAGS) for a host that leaves this machine: a panic names its
	## source file, and without them a phone's app holds the home directory of whoever built it. rustc
	## takes the last that matches.
	no_home! : Str => Str
	no_home! = |native| {
		home = Env.var!("HOME") ?? ""
		person = if (home.is_empty()) [] else ["--remap-path-prefix=${home}=~"]
		Str.join_with(person.append("--remap-path-prefix=${Fs.dirname(native)}=rocx"), "\u(1f)")
	}

	## The Rust that builds for `triple`: the system's when it has the target, else the one `just
	## setup` keeps in .tools (else the system's), the target added by rustup when it is missing.
	rust! : Str, Str => Try(Rust, [Failed(Str)])
	rust! = |rocx, triple| {
		if Native.has_target!([], triple) {
			return Ok([])
		}
		tools = Fs.join([rocx, ".tools", "rust"])
		rust =
			if File.exists!(Fs.join([tools, "cargo", "bin", "cargo"])) {
				[
					{ name: "RUSTUP_HOME", value: Fs.join([tools, "rustup"]) },
					{ name: "CARGO_HOME", value: Fs.join([tools, "cargo"]) },
					{ name: "PATH", value: "${Fs.join([tools, "cargo", "bin"])}:${Env.var!("PATH") ?? ""}" },
				]
			} else {
				[]
			}
		if !Native.has_target!(rust, triple) {
			_ = Hosts.run!(Native.with_rust(Cmd.new("rustup").args(["target", "add", triple]), rust), "rustup target add ${triple}")?
		}
		Ok(rust)
	}

	## Whether that Rust has the standard library for `triple`.
	has_target! : Rust, Str => Bool
	has_target! = |rust, triple|
		match Native.with_rust(Cmd.new("rustc").args(["--print", "sysroot"]), rust).output!() {
			Ok(ran) if ran.code == 0 => File.is_dir!(Fs.join([Text.trim(ran.stdout), "lib", "rustlib", triple]))
			_ => Bool.False
		}

	# ---- The stylesheet and the certificates ----

	## The app's stylesheets compiled for the phone (D-156, D-281) into `<into>/rocx/`: the browser's
	## copy's own (`Native.sheets!`), each as the table the phone reads in place of fetching and parsing
	## it, and the order its pages apply them in (`Build.order_file`). What a phone ignores of them, by
	## the .rocx file each rule is in; `None` for an app with no stylesheet.
	styles! : { rocx : Str, client : Str, into : Str, styled : Bool } => Try([Compiled(List(Str)), None], [Failed(Str)])
	styles! = |asked| {
		sheets = Native.sheets!(asked.client)
		if sheets.is_empty() {
			return Ok(None)
		}
		ignored = Term.step!(
			asked.styled,
			"stylesheet",
			|| {
				css = Native.program!(asked.rocx, Css)?
				into = Fs.join([asked.into, "rocx"])
				Fs.make_dirs!(into)
				var $said = []
				for path in sheets {
					name = Address.encoded(Fs.basename(path))
					said = Hosts.run!(Cmd.new(css).args([path, Fs.join([into, "${name}.rcss"])]), "rocx-css ${name}")?
					$said = $said.concat(Text.lines(said).keep_if(|line| !Text.is_blank(line)))
				}
				order = Fs.join([asked.client, Build.order_file])
				if Fs.exists!(order) {
					Native.copy!(order, Fs.join([into, Build.order_file]))?
				}
				Ok($said)
			},
		)?
		Ok(Compiled(ignored))
	}

	## The stylesheets of the browser's copy (`client`) that are named by their content: the one its
	## components' `<style>`s make, and those of the app's static/ its pages link.
	sheets! : Str => List(Str)
	sheets! = |client|
		Text.lines(Fs.read_or_empty!(Fs.join([client, "static", Hashed.list_file])))
			.keep_if(|line| line.ends_with(".css"))
			.map(|line| Fs.join([client, "static", line.drop_prefix("/")]))

	## What the installed apps an update is for ignore of its stylesheets, that a phone of this rocx reads (D-275):
	## `kept` is what the first of them read, written when there is none.
	newer_css! : { rocx : Str, client : Str, kept : Str } => Try(List(Str), [Failed(Str)])
	newer_css! = |asked| {
		sheets = Native.sheets!(asked.client)
		if sheets.is_empty() {
			return Ok([])
		}
		said = Hosts.run!(Cmd.new(Native.program!(asked.rocx, Css)?).args(["newer", asked.kept].concat(sheets)), "rocx-css newer")?
		Ok(Text.lines(said).keep_if(|line| !Text.is_blank(line)))
	}

	## `--trust`'s file refused when it isn't one of certificates, before anything is built.
	trusted! : [Some(Str), None] => Try({}, [Failed(Str)])
	trusted! = |trust|
		match trust {
			Some(file) if !Fs.read_or_empty!(file).contains("-----BEGIN CERTIFICATE-----") => Err(Failed("--trust ${file}: not a PEM file of certificates (-----BEGIN CERTIFICATE-----)"))
			_ => Ok({})
		}

	## The certificate authorities the app trusts beside the phone's (D-165), which the shell reads
	## at start: `<into>/rocx/trust.pem`. Whether there are any.
	trust! : [Some(Str), None], Str => Try(Bool, [Failed(Str)])
	trust! = |trust, into|
		match trust {
			Some(file) => {
				Fs.make_dirs!(Fs.join([into, "rocx"]))
				Native.copy!(file, Fs.join([into, "rocx", "trust.pem"]))?
				Ok(Bool.True)
			}
			None => Ok(Bool.False)
		}

	# ---- Files and text ----

	copy! : Str, Str => Try({}, [Failed(Str)])
	copy! = |from, to|
		match File.copy!(from, to) {
			Ok({}) => Ok({})
			Err(CantCopy(why)) => Err(Failed(why))
		}

	write! : Str, Str => Try({}, [Failed(Str)])
	write! = |path, text|
		match Fs.write!(path, text) {
			Ok({}) => Ok({})
			Err(CantWrite(why)) => Err(Failed("can't write ${why}"))
		}

	## `from` put at `to`, in place of what was there.
	replace! : Str, Str => Try({}, [Failed(Str)])
	replace! = |from, to| {
		Fs.delete_all!(to)
		match File.rename!(from, to) {
			Ok({}) => Ok({})
			Err(CantRename(why)) => Err(Failed(why))
		}
	}

	## A template with each `@NAME@` its value, written as XML's text.
	filled : Str, List({ name : Str, value : Str }) -> Str
	filled = |template, values| values.fold(template, |text, each| text.replace_each("@${each.name}@", Native.xml(each.value)))

	## Text as XML writes it, in an element or a quoted attribute.
	xml : Str -> Str
	xml = |text| text.replace_each("&", "&amp;").replace_each("<", "&lt;").replace_each(">", "&gt;").replace_each("\"", "&quot;")

	## A name's ASCII letters and digits, lowercase: an app's part of its default id.
	plain : Str -> Str
	plain = |name| Text.lower(Native.alnum(name))

	alnum : Str -> Str
	alnum = |name| Str.from_utf8_lossy(name.to_utf8().keep_if(Text.is_alnum))

	## What a phone ignores, a warning each.
	ignored! : Bool, List(Str) => {}
	ignored! = |styled, lines| {
		for line in lines {
			Term.warn!(styled, "phone: ${line}")
		}
		{}
	}
}

expect Native.filled("<a b=\"@LABEL@\" c=\"@ID@\"/>", [{ name: "LABEL", value: "Tom & \"Jo\"" }, { name: "ID", value: "dev.acme" }]) == "<a b=\"Tom &amp; &quot;Jo&quot;\" c=\"dev.acme\"/>"
expect Native.plain("Phone-Hello 2") == "phonehello2"
