## What the phones' builds share (Android.roc, Ios.roc; D-265): the app's Roc as a WebAssembly module (D-267), Rust for a
## phone's target, the stylesheet compiled for the phone (D-156), the certificate authorities an app
## trusts (`--trust`, D-165), and text put in a manifest. They build with `native/` (rocx-native and
## its shells), which a clone of the repository has and an installed version doesn't yet.
import pf.Cmd
import pf.Env
import pf.File
import Build
import Fs
import Hosts
import Remap
import Term
import Text

Native := [].{

	## `native/` in `rocx`, or why there is none.
	dir! : Str => Try(Str, [Failed(Str)])
	dir! = |rocx| {
		dir = Fs.join([rocx, "native"])
		if (File.is_dir!(dir)) Ok(dir) else Err(Failed("the phones' hosts (native/) are in a clone of rocx's repository, not in an installed version yet: build with a clone's bin/rocx, the app's .rocx linked to it"))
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

	## `client`'s program built for a phone at `out` (D-267), at `--opt=<opt>`: a WebAssembly module of
	## the app's Roc alone. Its reports at their .rocx lines; warnings alone are shown.
	module! : { rocx : Str, roc : Str, opt : Str, client : Str, out : Str } => Try({}, [Failed(Str)])
	module! = |asked| {
		base = Hosts.phone_platform!(asked.rocx, Hosts.zig!(asked.rocx))?
		command = Cmd.new(asked.roc).args(["build"].concat(Hosts.phone_args!({ rocx: asked.rocx, base, main: Fs.join([asked.client, "main.roc"]), opt: asked.opt, out: asked.out }))).env("NO_COLOR", "1")
		ran = match command.output!() {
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

	## The app's stylesheet compiled for the phone (D-156) into `<into>/rocx/`: the browser's file
	## `rocx generate` wrote (`static/rocx/styles-<hash>.css`) as the table the phone reads in place of
	## fetching and parsing it. What a phone ignores of it, by the .rocx file each rule is in; `None`
	## for an app with no stylesheet.
	styles! : { rocx : Str, client : Str, into : Str, styled : Bool } => Try([Compiled(List(Str)), None], [Failed(Str)])
	styles! = |asked| {
		from = Fs.join([asked.client, "static", "rocx"])
		sheets = Fs.entries!(from).keep_if(|name| name.starts_with("styles-") and name.ends_with(".css"))
		if sheets.is_empty() {
			return Ok(None)
		}
		native = Native.dir!(asked.rocx)?
		ignored = Term.step!(
			asked.styled,
			"stylesheet",
			|| {
				_ = Hosts.run!(Hosts.rust_env!(Cmd.new("cargo").args(["build", "-q", "--release", "-p", "rocx-native", "--bin", "rocx-css"]).cwd(native), asked.rocx, Bool.False), "cargo build (rocx-css)")?
				into = Fs.join([asked.into, "rocx"])
				Fs.make_dirs!(into)
				var $said = []
				for name in sheets {
					said = Hosts.run!(Cmd.new(Fs.join([native, "target", "release", "rocx-css"])).args([Fs.join([from, name]), Fs.join([into, "${name}.rcss"])]), "rocx-css ${name}")?
					$said = $said.concat(Text.lines(said).keep_if(|line| !Text.is_blank(line)))
				}
				Ok($said)
			},
		)?
		Ok(Compiled(ignored))
	}

	## What the installed apps an update is for ignore of its stylesheet, that a phone of this rocx reads (D-275):
	## `kept` is what the first of them read, written when there is none. After `styles!`, which builds
	## `rocx-css`.
	newer_css! : { rocx : Str, client : Str, kept : Str } => Try(List(Str), [Failed(Str)])
	newer_css! = |asked| {
		native = Native.dir!(asked.rocx)?
		from = Fs.join([asked.client, "static", "rocx"])
		sheets = Fs.entries!(from).keep_if(|name| name.starts_with("styles-") and name.ends_with(".css")).map(|name| Fs.join([from, name]))
		if sheets.is_empty() {
			return Ok([])
		}
		said = Hosts.run!(Cmd.new(Fs.join([native, "target", "release", "rocx-css"])).args(["newer", asked.kept].concat(sheets)), "rocx-css newer")?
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
