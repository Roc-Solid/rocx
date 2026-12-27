## `rocx build --android` and `rocx build --ios` (D-265): an app's APK, and its bundle for the iOS
## simulator, each step said as it goes (`Term`), as the release, the image and the static copy are.
## Android.roc and Ios.roc build them. What is made in between is in `<dir>/build/apk` and
## `<dir>/build/ios`; the app goes to `<dir>/<name>.apk` or `<dir>/<Name>.app` (`--out` says where
## else), in one step at the end: a build that fails leaves the one before.
import pf.File
import pf.Stderr
import pf.Stdout
import Android
import Fs
import Hosts
import Ios
import Mobile
import Native
import Release
import Run
import Static
import Term
import Updates

Phone := [].{

	android_usage : Str
	android_usage = "usage: rocx build [dir] --android [--origin http://10.0.2.2:8080 | --no-server] [--out <name>.apk] [--id dev.acme.app] [--label name] [--google /auth/google] [--handoff /auth/app] [--updates /updates] [--shrink] [--aab] [--trust ca.pem] [--opt speed|size|dev] [--stories] [--host-only]\n       rocx build [dir] --android --update [--out static/updates] [--id dev.acme.app] [--opt speed|size|dev]"

	ios_usage : Str
	ios_usage = "usage: rocx build [dir] --ios [--origin http://127.0.0.1:8080 | --no-server] [--out <Name>.app] [--id dev.acme.app] [--label name] [--trust ca.pem] [--opt speed|size|dev] [--stories] [--host-only]"

	## Where a phone finds `rocx dev`'s server on this machine: Android's emulator reaches it at
	## 10.0.2.2, and the simulator shares the Mac's network.
	android_origin : Str
	android_origin = "http://10.0.2.2:8080"

	ios_origin : Str
	ios_origin = "http://127.0.0.1:8080"

	android! : Android.Asked, Str => Try({}, [Exit(I32)])
	android! = |asked, rocx|
		match asked.makes {
			App | Bundle => Phone.apk!(asked, rocx)
			Update => Phone.update!(asked, rocx)
		}

	apk! : Android.Asked, Str => Try({}, [Exit(I32)])
	apk! = |asked, rocx|
		match Mobile.read!(asked.dir) {
			Ok(settings) => Phone.apk_of!(asked, settings, rocx)
			Err(Failed(message)) => Phone.failed!(message)
		}

	apk_of! : Android.Asked, Mobile.Settings, Str => Try({}, [Exit(I32)])
	apk_of! = |asked, settings, rocx| {
		server = Mobile.server(asked.origin, settings, Phone.android_origin)
		folder = Fs.basename(Fs.real!(asked.dir))
		out = match asked.out {
			Given(path) => path
			Beside => Fs.join([asked.dir, "${folder}${if (asked.makes == Bundle) ".aab" else ".apk"}"])
		}
		made! = |styled| {
			found = Phone.app!(asked.dir, asked.trust, rocx)?
			if File.is_dir!(out) {
				return Err(Failed("${out} is a directory: --out names the ${if (asked.makes == Bundle) "bundle" else "APK"}"))
			}
			named = Android.named(asked, folder, settings, server.origin)?
			icon = Mobile.icon!(found.dir, settings)?
			address = Updates.address(asked.updates, settings.updates, server.origin)?
			if !address.is_empty() and !server.said {
				Term.warn!(styled, "the app takes updates, but nothing says its server: it asks rocx dev's at ${Phone.android_origin}, which only this machine's emulator reaches. Write origin=https://… in mobile.properties, or --origin (--no-server for none)")
			}
			updates =
				if address.is_empty() {
					""
				} else {
					tool = Updates.tool!({ rocx: found.root, dir: found.dir, styled })?
					Updates.setting!(tool, { address, host: Updates.host!({ rocx: found.root, roc: found.roc, dir: found.dir }) })?
				}
			built = Android.apk!({ ..asked, dir: found.dir }, { rocx: found.root, roc: found.roc, work: Phone.work!(found.dir, "apk"), out, named, icon, updates, styled })?
			Ok({ named, key: built.key, sha1: built.sha1 })
		}
		styled = Term.styled!()
		shown = Static.shown(Fs.cwd!(), out)
		Term.header!(styled, "rocx build --android${if (asked.makes == Bundle) " --aab" else ""}", ["${folder} → ${shown}", Phone.server_said(server.origin)])
		match made!(styled) {
			Ok({ named, key, sha1 }) => {
				Term.files!(styled, [{ path: shown, bytes: Release.bytes!(out) }])
				match asked.makes {
					Bundle => Phone.store_notes!(styled, key, named, sha1)
					App | Update => {
						Term.next!(styled, "Run", [Run.command(shown)])
						Phone.notes!(key, named, sha1)
					}
				}
				Ok({})
			}
			Err(Failed(message)) => Phone.failed!(message)
		}
	}

	## An update over the air of the app (D-268), into `static/updates`, which its server serves at
	## `/updates`, or the folder `--out` says.
	update! : Android.Asked, Str => Try({}, [Exit(I32)])
	update! = |asked, rocx| {
		folder = Fs.basename(Fs.real!(asked.dir))
		out = match asked.out {
			Given(path) => path
			Beside => Fs.join([asked.dir, "static", "updates"])
		}
		made! = |styled| {
			found = Phone.app!(asked.dir, None, rocx)?
			settings = Mobile.read!(found.dir)?
			id = Android.app_id(asked, folder, settings)?
			version = Mobile.version(settings)
			tool = Updates.tool!({ rocx: found.root, dir: found.dir, styled })?
			files = Android.update!({ ..asked, dir: found.dir }, { rocx: found.root, roc: found.roc, work: Phone.work!(found.dir, "apk"), styled })?
			host = Updates.host!({ rocx: found.root, roc: found.roc, dir: found.dir })
			moves = Updates.moves!({ out, host })
			bytes = Updates.write!(tool, { out, id, host, version, files })?
			Native.ignored!(styled, Native.newer_css!({ rocx: found.root, client: Fs.join([Phone.work!(found.dir, "apk"), "client"]), kept: Updates.css_kept({ out, host }) })?)
			if moves {
				Term.warn!(styled, "the apps installed so far can't take this update: what it needs of the phone's half changed (Roc, the platform, or the Kotlin in android/). They are told that a newer app is there (Updates.needs_install!): publish a new APK (rocx build --android), before this update")
			}
			Ok({ id, host, version, bytes })
		}
		styled = Term.styled!()
		shown = Static.shown(Fs.cwd!(), out)
		Term.header!(styled, "rocx build --android --update", ["${folder} → ${shown}"])
		match made!(styled) {
			Ok({ id, host, version, bytes }) => {
				Term.files!(styled, [{ path: shown, bytes }])
				for line in ["", "  version ${version}, for ${id} on ${host}: an app installed from a build with another platform or other Kotlin in android/ takes none", "  serve ${shown} where the app looks (rocx build --android --updates): with the app's server, or on a host of files"] {
					_ = Stderr.line!(line)
				}
				Ok({})
			}
			Err(Failed(message)) => Phone.failed!(message)
		}
	}

	## What the app's server and Google need to know of the APK.
	notes! : Android.KeyKind, Android.Named, Str => {}
	notes! = |key, named, sha1|
		Phone.say!(
			[
				"application id ${named.id}, version ${named.version}, signed by ${
					match key {
						Release => "the app's release key"
						Debug => Android.debug_key_path!()
					}
				} (SHA-1 ${sha1}): what a Google Android OAuth client names",
			].concat(Phone.told(named)),
		)

	## What is next for a bundle (D-278): Google Play, which signs what phones get with a key of its own.
	store_notes! : Bool, Android.KeyKind, Android.Named, Str => {}
	store_notes! = |styled, key, named, sha1| {
		if key == Debug {
			Term.warn!(styled, "signed with Android's debug key, which Google Play refuses: give the app a release key, ROCX_ANDROID_KEYSTORE and ROCX_ANDROID_KEYSTORE_PASSWORD in the environment or its .env")
		}
		Term.next!(styled, "Upload", ["https://play.google.com/console"])
		Phone.say!(
			[
				"application id ${named.id}, version ${named.version}, signed by its upload key (SHA-1 ${sha1})",
				"Google Play makes the phones' APKs of it and signs them with a key of its own: its SHA-1, in the Play Console, is what a Google Android OAuth client names",
			].concat(Phone.told(named)),
		)
	}

	say! : List(Str) => {}
	say! = |lines| {
		_ = Stderr.line!("")
		for line in lines {
			_ = Stderr.line!("  ${line}")
		}
		{}
	}

	## What the app's ways of signing in ask of its server.
	told : Android.Named -> List(Str)
	told = |named| {
		handoff = if (named.handoff.is_empty()) [] else ["signing in through a browser tab (D-144): the server lists ${named.id}:${named.handoff.drop_suffix("/")}/back in packages/auth's `apps` (AUTH_APPS)"]
		google = if (named.google.is_empty()) [] else ["${named.google} signs in with Google's own account sheet (D-150) on Android 14 and later: the server's provider has a keys_url and its client id (packages/auth)"]
		handoff.concat(google)
	}

	ios! : Ios.Asked, Str => Try({}, [Exit(I32)])
	ios! = |asked, rocx| {
		folder = Fs.basename(Fs.real!(asked.dir))
		said! = || {
			settings = Mobile.read!(asked.dir)?
			server = Mobile.server(asked.origin, settings, Phone.ios_origin)
			Ok({ origin: server.origin, named: Ios.named(folder, { id: asked.id, label: asked.label }, settings, server.origin)? })
		}
		match said!() {
			Ok({ origin, named }) => Phone.bundle!(asked, { folder, origin, named }, rocx)
			Err(Failed(message)) => Phone.failed!(message)
		}
	}

	bundle! : Ios.Asked, { folder : Str, origin : Mobile.Origin, named : Ios.Named }, Str => Try({}, [Exit(I32)])
	bundle! = |asked, { folder, origin, named }, rocx| {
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
		Term.header!(styled, "rocx build --ios", ["${folder} → ${shown}", Phone.server_said(origin), "the simulator"])
		match made!(styled) {
			Ok({}) => {
				Term.files!(styled, [{ path: shown, bytes: Release.bytes!(out) }])
				Term.next!(styled, "Run", [Run.command(shown)])
				Ok({})
			}
			Err(Failed(message)) => Phone.failed!(message)
		}
	}

	## Whether `rocx self-build`'s words ask for the phones' half of a release (`release!`).
	releases : List(Str) -> Bool
	releases = |words| ["android", "phone-tools"].contains(Phone.word(words, "--host"))

	word : List(Str), Str -> Str
	word = |words, name|
		match words.find_first_index(|each| each == name) {
			Ok(at) => words.get(at + 1) ?? ""
			Err(_) => ""
		}

	## The phones' half as an installed version has it (D-277), into `--output <dir>`, for
	## release/pack.sh: `rocx self-build --host android`, what every machine's archive carries
	## (`Android.release!`), and `--host phone-tools --target <target>`, the programs that run on one
	## (`Native.programs_for!`).
	release! : Str, List(Str) => Try({}, [Exit(I32)])
	release! = |rocx, words| {
		out = Phone.word(words, "--output")
		target = Hosts.target_of(Phone.word(words, "--target"))
		into = Fs.resolve(Fs.cwd!(), [out])
		made = match (Phone.word(words, "--host"), target) {
			_ if out.is_empty() => Err(Failed("rocx self-build --host android|phone-tools: and --output, the folder it goes to"))
			("android", _) => Android.release!(rocx, Term.styled!(), into)
			(_, Ok(found)) => Native.programs_for!(rocx, found, into)
			(_, Err(Unknown)) => Err(Failed("rocx self-build --host phone-tools: and --target, one of ${Str.join_with(Hosts.all_targets.map(Hosts.target_name), ", ")}"))
		}
		match made {
			Ok({}) => {
				_ = Stdout.line!(into)
				Ok({})
			}
			Err(Failed(message)) => {
				_ = Stderr.line!(message)
				Err(Exit(1))
			}
		}
	}

	server_said : Mobile.Origin -> Str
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
