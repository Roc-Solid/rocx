## An app's updates over the air (D-268), as `rocx build --android` makes them: files a phone finds at
## the address its app was built with (`--updates`), written by `--update` and signed with the app's
## key. native/core's updates.rs says what they are and what the phone does with them; its
## `rocx-update` writes them.
import pf.Cmd
import pf.File
import pf.Time
import pf.Wasm
import Android
import Fs
import Hosts
import Mobile
import Native
import Term
import Text

Updates := [].{

	## What `rocx-update` is run with.
	Tool : { program : Str, key : Str }

	## Where the app's updates are, from what was asked (`--updates`), else its settings' `updates`
	## (mobile.properties, D-269); "" for an app that takes none. An `http(s)://` address, or a path of
	## the app's own server, which there must then be.
	address : [Given(Str), Setting], Str, Mobile.Origin -> Try(Str, [Failed(Str)])
	address = |asked, setting, origin| {
		said = match asked {
			Given(text) => text
			Setting => setting
		}
		at = if (said == "/") said else said.drop_suffix("/")
		if at.is_empty() {
			Ok("")
		} else if at.contains(" ") or !["http://", "https://", "/"].any(|start| at.starts_with(start)) {
			Err(Failed("\"${at}\" isn't where updates are: a path of the app's server (/updates), or an http:// or https:// address"))
		} else if at.starts_with("/") and origin == NoServer {
			Err(Failed("updates at ${at} are the app's server's, and it has none (--no-server): give the address of a host of files (https://…)"))
		} else {
			Ok(at)
		}
	}

	## The app's key, `ROCX_UPDATES_KEY` in the environment or its `.env`, with `rocx-update`.
	## Without one, a new one is said, to keep.
	tool! : { rocx : Str, dir : Str, styled : Bool } => Try(Tool, [Failed(Str)])
	tool! = |given| {
		program = Term.step!(given.styled, "updates", || Native.program!(given.rocx, Update))?
		key = Mobile.secret!(given.dir, "ROCX_UPDATES_KEY")
		if key.is_empty() {
			made = Text.trim(Hosts.run!(Cmd.new(program).args(["key"]), "rocx-update key")?)
			return Err(Failed("the app's updates are signed, and it has no key. Here is a new one: keep it in the app's .env (never committed), and somewhere safe, for an app takes only updates signed with the key it was built with:\n\nROCX_UPDATES_KEY=${made}"))
		}
		Ok({ program, key })
	}

	run! : Tool, List(Str) => Try(Str, [Failed(Str)])
	run! = |tool, args| Hosts.run!(Cmd.new(tool.program).args(args).env("ROCX_UPDATES_KEY", tool.key), "rocx-update").map_ok(Text.trim)

	## The manifest's `rocx.updates`: the address, the public key, the host and the build's number.
	setting! : Tool, { address : Str, host : Str } => Try(Str, [Failed(Str)])
	setting! = |tool, of| {
		public = Updates.run!(tool, ["public"])?
		Ok("${of.address} ${public} ${of.host} ${Updates.number!().to_str()}")
	}

	## A build's number: the later of two is the newer.
	number! : () => U64
	number! = || Time.now_ns!() // 1_000_000_000

	## The host an app's module needs: Android's, of this platform and engine, with what the shell
	## answers (`Calls.kt`: a module asking for more would go unanswered) and the app's own
	## Kotlin, which an update can't bring. The same for a build and its later updates until
	## one of those changes: then the app is installed again.
	##
	## Of the Roc compiler it takes what an app and its host share: how each value between them lies in
	## memory and is let go of, which the compiler says in the platform's glue (`roc_platform_abi.rs`,
	## what the host is built with; `just glue-check` keeps it the pin's). So a newer compiler that
	## says the same there reaches the installed apps (D-296).
	host! : { rocx : Str, dir : Str } => Try(Str, [Failed(Str)])
	host! = |of| {
		shared = [["web", "platform", "main.roc"], ["web", "platform", "Host.roc"], ["engine", "src", "roc_platform_abi.rs"], ["engine", "src", "hosted.rs"], ["native", "android", "app", "src", "dev", "rocx", "phone", "Calls.kt"]].map(|path| Fs.join([of.rocx].concat(path)))
		own = Android.kotlin_files!(Fs.join([of.dir, "android"]))
		# And where an app's wasm is in what runs it, which the phone's half was linked around.
		var $said = [Wasm.layout!()]
		for file in shared.concat(own) {
			# Left out without a word, one that is missing would let an app take an update it can't run.
			text = Fs.read!(file).map_err(|_| Failed("what an update needs of the app is read from ${file}, which can't be read"))?
			$said = $said.append(text)
		}
		Ok("android-${Text.cut(Crypto.SHA256.hash(Str.join_with($said, "\u(0)").to_utf8()).to_hex().to_utf8(), 0, 16)}")
	}

	## Whether the updates in `out` are all of other hosts, so that no app installed from an earlier build takes
	## one for `host` (D-275): those are told that a newer app is there.
	moves! : { out : Str, host : Str } => Bool
	moves! = |of| Updates.moved(Fs.entries!(of.out), of.host)

	moved : List(Str), Str -> Bool
	moved = |hosts, host| {
		others = hosts.keep_if(|name| name.starts_with("android-"))
		!others.is_empty() and !others.contains(host)
	}

	## What the first app of `host` read of CSS, kept beside its updates (`Native.newer_css!`).
	css_kept : { out : Str, host : Str } -> Str
	css_kept = |of| Fs.join([of.out, of.host, "css.txt"])

	## The update written into `out`: `files`, for `host`, as the app `id` at `version`. How many bytes a phone
	## fetches of it.
	write! : Tool, { out : Str, id : Str, host : Str, version : Str, files : List(Str) } => Try(U64, [Failed(Str)])
	write! = |tool, of| {
		if File.exists!(of.out) and !File.is_dir!(of.out) {
			return Err(Failed("${of.out} is a file: --out names the folder the updates are in"))
		}
		said = Updates.run!(tool, ["write", of.out, of.id, of.host, Updates.number!().to_str(), of.version].concat(of.files))?
		Ok(U64.from_str(said) ?? 0)
	}
}

expect Updates.moved(["android-1"], "android-2") and !["android-2"].map(|host| Updates.moved(["android", "android-1", "files", host], "android-2")).contains(Bool.True)
expect !Updates.moved([], "android-2") and !Updates.moved(["android", "files"], "android-2")
expect Updates.address(Setting, "/updates/", At("https://acme.example")) == Ok("/updates")
expect Updates.address(Given(""), "/updates", NoServer) == Ok("")
expect Updates.address(Setting, "", NoServer) == Ok("")
expect Updates.address(Given("https://files.acme.example/app/"), "", NoServer) == Ok("https://files.acme.example/app")
expect
	match (Updates.address(Given("/updates"), "", NoServer), Updates.address(Given("files.acme.example"), "", NoServer)) {
		(Err(Failed(own)), Err(Failed(bare))) => own.contains("it has none") and bare.contains("isn't where updates are")
		_ => Bool.False
	}
