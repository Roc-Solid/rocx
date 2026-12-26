## `rocx build --android` and `rocx build --ios` (D-265): an app's APK, and its bundle for the iOS
## simulator, each step said as it goes (`Term`), as the release, the image and the static copy are.
## Android.roc and Ios.roc build them. What is made in between is in `<dir>/build/apk` and
## `<dir>/build/ios`; the app goes to `<dir>/<name>.apk` or `<dir>/<Name>.app` (`--out` says where
## else), in one step at the end: a build that fails leaves the one before.
import pf.File
import pf.Stderr
import Android
import Fs
import Hosts
import Ios
import Native
import Release
import Run
import Static
import Term

Phone := [].{

	android_usage : Str
	android_usage = "usage: rocx build [dir] --android [--origin http://10.0.2.2:8080 | --no-server] [--out <name>.apk] [--id dev.acme.app] [--label name] [--google /auth/google] [--handoff /auth/app] [--shrink] [--trust ca.pem] [--opt speed|size|dev] [--stories] [--host-only]"

	ios_usage : Str
	ios_usage = "usage: rocx build [dir] --ios [--origin http://127.0.0.1:8080 | --no-server] [--out <Name>.app] [--label name] [--trust ca.pem] [--opt speed|size|dev] [--stories] [--host-only]"

	## Where a phone finds `rocx dev`'s server on this machine: Android's emulator reaches it at
	## 10.0.2.2, and the simulator shares the Mac's network.
	android_origin : Str
	android_origin = "http://10.0.2.2:8080"

	ios_origin : Str
	ios_origin = "http://127.0.0.1:8080"

	android! : Android.Asked, Str => Try({}, [Exit(I32)])
	android! = |asked, rocx| {
		folder = Fs.basename(Fs.real!(asked.dir))
		out = match asked.out {
			Given(path) => path
			Beside => Fs.join([asked.dir, "${folder}.apk"])
		}
		made! = |styled| {
			found = Phone.app!(asked.dir, asked.trust, rocx)?
			if File.is_dir!(out) {
				return Err(Failed("${out} is a directory: --out names the APK"))
			}
			named = Android.named(asked, folder, Fs.read_or_empty!(Fs.join([found.dir, "android", "app.properties"])))?
			built = Android.apk!({ ..asked, dir: found.dir }, { rocx: found.root, roc: found.roc, work: Phone.work!(found.dir, "apk"), out, named, styled })?
			Ok({ named, sha1: built.sha1 })
		}
		styled = Term.styled!()
		shown = Static.shown(Fs.cwd!(), out)
		Term.header!(styled, "rocx build --android", ["${folder} → ${shown}", Phone.server_said(asked.origin)])
		match made!(styled) {
			Ok({ named, sha1 }) => {
				Term.files!(styled, [{ path: shown, bytes: Release.bytes!(out) }])
				Term.next!(styled, "Run", [Run.command(shown)])
				Phone.notes!(Android.debug_key_path!(), named, sha1)
				Ok({})
			}
			Err(Failed(message)) => Phone.failed!(message)
		}
	}

	## What the app's server and Google need to know of the APK.
	notes! : Str, Android.Named, Str => {}
	notes! = |key, named, sha1| {
		handoff = if (named.handoff.is_empty()) [] else ["signing in through a browser tab (D-144): the server lists ${named.id}:${named.handoff.drop_suffix("/")}/back in packages/auth's `apps` (AUTH_APPS)"]
		google = if (named.google.is_empty()) [] else ["${named.google} signs in with Google's own account sheet (D-150) on Android 14 and later: the server's provider has a keys_url and its client id (packages/auth)"]
		_ = Stderr.line!("")
		for line in ["application id ${named.id}, signed by ${key} (SHA-1 ${sha1}): what a Google Android OAuth client names"].concat(handoff).concat(google) {
			_ = Stderr.line!("  ${line}")
		}
		{}
	}

	ios! : Ios.Asked, Str => Try({}, [Exit(I32)])
	ios! = |asked, rocx| {
		folder = Fs.basename(Fs.real!(asked.dir))
		named = Ios.named(folder, asked.label)
		out = match asked.out {
			Given(path) => path
			Beside => Fs.join([asked.dir, "${named.executable}.app"])
		}
		made! = |styled| {
			found = Phone.app!(asked.dir, asked.trust, rocx)?
			if Static.holds(out, [found.dir, Fs.cwd!()]) or (File.exists!(out) and !File.exists!(Fs.join([out, "Info.plist"]))) {
				return Err(Failed("${out} isn't an app's bundle: the build replaces what is there, so give a path of its own (${named.executable}.app)"))
			}
			Ios.bundle!({ ..asked, dir: found.dir }, { rocx: found.root, roc: found.roc, work: Phone.work!(found.dir, "ios"), out, named, styled })
		}
		styled = Term.styled!()
		shown = Static.shown(Fs.cwd!(), out)
		Term.header!(styled, "rocx build --ios", ["${folder} → ${shown}", Phone.server_said(asked.origin), "the simulator"])
		match made!(styled) {
			Ok({}) => {
				Term.files!(styled, [{ path: shown, bytes: Release.bytes!(out) }])
				Term.next!(styled, "Run", [Run.command(shown)])
				Ok({})
			}
			Err(Failed(message)) => Phone.failed!(message)
		}
	}

	server_said : Native.Origin -> Str
	server_said = |origin|
		match origin {
			At(address) => address
			NoServer => "no server"
		}

	failed! : Str => Try({}, [Exit(I32)])
	failed! = |message| {
		_ = Stderr.line!("")
		_ = Stderr.line!("rocx build: ${message}")
		Err(Exit(1))
	}

	## What both builds need, before anything is built: the app's directory, its root and Roc.
	app! : Str, [Some(Str), None], Str => Try({ dir : Str, root : Str, roc : Str }, [Failed(Str)])
	app! = |asked, trust, rocx| {
		if !File.is_dir!(Fs.join([asked, "routes"])) {
			return Err(Failed("${Static.shown(Fs.cwd!(), asked)} has no routes/: give the app's directory"))
		}
		Native.trusted!(trust)?
		dir = Fs.real!(asked)
		root = Fs.real!(Hosts.root_of!(dir, rocx))
		_ = Native.dir!(root)?
		Hosts.sync_shared!(root)
		Ok({ dir, root, roc: Hosts.roc!(root)? })
	}

	work! : Str, Str => Str
	work! = |dir, name| {
		work = Fs.join([dir, "build", name])
		Fs.make_dirs!(work)
		work
	}
}
