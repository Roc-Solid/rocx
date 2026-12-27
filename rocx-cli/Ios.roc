## An app built for the iOS simulator (`rocx build --ios`, D-158, D-265): native UIKit views, no
## JavaScript, no WebView, no Xcode project.
##
## 1. The app's browser copy (`rocx generate --client`), whose main.roc is the app on web/platform.
## 2. Its Roc: a WebAssembly module (D-267), as Android's.
## 3. The shell (native/ios: Rust with objc2, over native/core and engine/), which runs it, built by
##    cargo for aarch64-apple-ios-sim (Apple's clang links it). It has nothing of the app's.
## 4. The bundle: the executable, its Info.plist, the app's module (rocx/app.wasm), its stylesheet compiled (D-156) and `--trust`'s
##    certificates, signed ad hoc (`codesign -s -`, which the simulator takes).
##
## Its tools: Xcode (the simulator's SDK, clang, codesign), Rust (the target added when missing), Roc.
import pf.Cmd
import pf.File
import Fs
import Hosts
import Mobile
import Native
import Term
import Text

Ios := [].{

	## What `rocx build --ios` was asked (`BuildArgs.read`). Paths are absolute; `id` and `label` are "" and `out`
	## `Beside` (`<dir>/<Name>.app`) when not given. `opt` is Roc's; at `dev` the shell is Rust's debug
	## build too. `host_only` keeps the app's Roc as last built.
	Asked : { dir : Str, out : [Given(Str), Beside], origin : [Given(Mobile.Origin), Setting], id : Str, label : Str, opt : Str, trust : [Some(Str), None], stories : Bool, host_only : Bool }

	## What the bundle is known by and told: its label, its bundle id, its executable, and its server.
	Named : { label : Str, version : Str, id : Str, executable : Str, origin : Str }

	triple : Str
	triple = "aarch64-apple-ios-sim"

	## From what was asked, else the app's settings (mobile.properties, D-269), else its folder's name.
	named : Str, { id : Str, label : Str, .. }, Mobile.Settings, Mobile.Origin -> Try(Named, [Failed(Str)])
	named = |folder, asked, settings, origin| {
		label = Mobile.first(asked.label, settings.label, Ios.capitalized(folder))
		executable = Native.alnum(label)
		plain = Native.plain(folder)
		id = Mobile.first(asked.id, settings.id, "dev.rocx.example.${if (plain.is_empty()) "app" else plain}")
		if !Ios.is_id(id) {
			return Err(Failed("\"${id}\" isn't a bundle id (names of letters, digits and `-`, dots between: dev.acme.app): --id says it, or `id` in the app's mobile.properties"))
		}
		Ok({ label, version: Mobile.version(settings), id, executable: if (executable.is_empty()) "App" else executable, origin: Mobile.origin_said(origin) })
	}

	## Two or more names with dots between, each of letters, digits and `-`: Android's takes `_` where
	## Apple's takes `-`.
	is_id : Str -> Bool
	is_id = |id| {
		names = id.split_on(".")
		names.len() >= 2 and names.all(|name| !name.is_empty() and Text.all_of(name, |c| Text.is_alnum(c) or c == '-'))
	}

	## The name with its first letter, an ASCII one, a capital.
	capitalized : Str -> Str
	capitalized = |name| {
		bytes = name.to_utf8()
		if (Text.is_lower(Text.at(bytes, 0))) Text.upper(Text.cut(bytes, 0, 1)).concat(Text.rest(bytes, 1)) else name
	}

	## The bundle built at `out` for the app in `asked.dir`, with work files in `work`.
	bundle! : Asked, { rocx : Str, roc : Str, work : Str, out : Str, named : Named, styled : Bool } => Try({}, [Failed(Str)])
	bundle! = |asked, given| {
		native = Native.sources!(given.rocx)?
		sdk = match Cmd.new("xcrun").args(["--sdk", "iphonesimulator", "--show-sdk-path"]).output!() {
			Ok(ran) if ran.code == 0 => Text.trim(ran.stdout)
			_ => return Err(Failed("no iOS simulator SDK: rocx build --ios needs a Mac with Xcode (the Command Line Tools alone don't have it), chosen by xcode-select"))
		}
		rust = Native.rust!(given.rocx, Ios.triple)?
		client = Fs.join([given.work, "client"])
		wasm = Fs.join([given.work, "app.wasm"])
		if !(asked.host_only and File.exists!(wasm)) {
			Native.app!({ rocx: given.rocx, roc: given.roc, dir: asked.dir, client, stories: asked.stories, styled: given.styled })?
			Term.step!(given.styled, "app · --opt=${asked.opt}", || Native.module!({ rocx: given.rocx, roc: given.roc, opt: asked.opt, client, out: given.work }))?
		}
		_ = Hosts.half!(given.rocx, Hosts.zig!(given.rocx))?
		release = asked.opt != "dev"
		Term.step!(
			given.styled,
			"iOS shell",
			|| {
				cargo = Native.with_rust(Cmd.new("cargo").args(["build"].concat(if (release) ["--release"] else []).concat(["--target", Ios.triple, "-p", "rocx-ios"])).cwd(native), rust)
					.env("CARGO_ENCODED_RUSTFLAGS", Native.no_home!(native))
					.env("IPHONEOS_DEPLOYMENT_TARGET", "17.0")
					.env("SDKROOT", sdk)
				_ = Hosts.run!(cargo, "cargo build (rocx-ios)")?
				Ok({})
			},
		)?
		stage = Fs.join([given.work, "stage.app"])
		Fs.delete_all!(stage)
		Fs.make_dirs!(stage)
		Native.copy!(Fs.join([native, "target", Ios.triple, if (release) "release" else "debug", "rocx-ios"]), Fs.join([stage, given.named.executable]))?
		plist = Fs.join([stage, "Info.plist"])
		template = Fs.read_or_empty!(Fs.join([native, "ios", "Info.plist"]))
		Native.write!(
			plist,
			Native.filled(
				template,
				[
					{ name: "EXECUTABLE", value: given.named.executable },
					{ name: "BUNDLE_ID", value: given.named.id },
					{ name: "LABEL", value: given.named.label },
					{ name: "VERSION", value: given.named.version },
					{ name: "VERSION_CODE", value: Mobile.version_code!() },
					{ name: "ORIGIN", value: given.named.origin },
					{ name: "PLATFORM", value: "iPhoneSimulator" },
				],
			),
		)?
		_ = Hosts.run!(Cmd.new("plutil").args(["-lint", plist]), "plutil -lint")?
		ignored = match Native.styles!({ rocx: given.rocx, client, into: stage, styled: given.styled })? {
			Compiled(lines) => lines
			None => []
		}
		_ = Native.trust!(asked.trust, stage)?
		Fs.make_dirs!(Fs.join([stage, "rocx"]))
		Native.copy!(wasm, Fs.join([stage, "rocx", "app.wasm"]))?
		Term.step!(
			given.styled,
			"bundle, signed",
			|| {
				_ = Hosts.run!(Cmd.new("codesign").args(["--force", "--sign", "-", "--timestamp=none", stage]), "codesign")?
				Native.replace!(stage, given.out)
			},
		)?
		Native.ignored!(given.styled, ignored)
		Ok({})
	}
}

expect Ios.named("hello", { id: "", label: "" }, Mobile.none, NoServer) == Ok({ label: "Hello", version: "0.1", id: "dev.rocx.example.hello", executable: "Hello", origin: "none" })
expect Ios.named("phone-hello", { id: "", label: "Phone hello" }, { ..Mobile.none, id: "dev.acme.app", label: "Acme", version: "2.1" }, At("http://a.example")) == Ok({ label: "Phone hello", version: "2.1", id: "dev.acme.app", executable: "Phonehello", origin: "http://a.example" })
expect Ios.named("żółw", { id: "", label: "" }, Mobile.none, NoServer) == Ok({ label: "żółw", version: "0.1", id: "dev.rocx.example.w", executable: "w", origin: "none" })
expect Ios.is_id("dev.acme-inc.app2") and !Ios.is_id("dev.acme_app") and !Ios.is_id("acme") and !Ios.is_id("dev..x")
