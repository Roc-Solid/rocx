## `rocx run [dir | <name>.apk | <Name>.app]` (D-265): an app `rocx build --android` or `--ios` made,
## installed and opened: an APK on an emulator or a phone on USB, by adb; a bundle on a booted
## simulator, by simctl. It builds nothing, and starts neither an emulator nor the app's server.
## The app's id is read from what was built, so it is right whatever the build was told.
import pf.Cmd
import pf.Env
import pf.File
import pf.Stderr
import Android
import Fs
import Static
import Term
import Text

Run := [].{

	Kind : [Apk, Bundle]

	## What `rocx run` was asked: where the app is, which phone's when `at` is a directory, the
	## device ("" for the only one there), the server and the page in place of the build's ("" for
	## those), and the words after `--`, for the app's own start.
	Asked : { at : Str, only : [Any, Only(Kind)], device : Str, origin : Str, path : Str, extra : List(Str) }

	Device : { id : Str, name : Str }

	usage : Str
	usage = "usage: rocx run [dir | <name>.apk | <Name>.app] [--android | --ios] [--device ID] [--origin URL] [--path /page] [-- …]"

	run! : List(Str), Str => Try({}, [Exit(I32)])
	run! = |args, cwd|
		match Run.read(args, cwd) {
			Err(Usage(said)) => {
				_ = Stderr.line!(said)
				Err(Exit(2))
			}
			Ok(asked) => {
				styled = Term.styled!()
				match Run.open!(asked, styled) {
					Ok({}) => Ok({})
					Err(Failed(why)) => {
						_ = Stderr.line!("rocx run: ${why}")
						Err(Exit(1))
					}
				}
			}
		}

	## The words after `rocx run`, read, with paths from `cwd`.
	read : List(Str), Str -> Try(Asked, [Usage(Str)])
	read = |args, cwd| {
		wrong = |said| Err(Usage("rocx run: ${said}\n${Run.usage}"))
		before = match args.find_first_index(|word| word == "--") {
			Ok(at) => args.take_first(at)
			Err(_) => args
		}
		extra = args.drop_first(before.len() + 1)
		var $at = []
		var $only = Any
		var $device = ""
		var $origin = ""
		var $path = ""
		var $i = 0
		while $i < before.len() {
			word = before.get($i) ?? ""
			value = before.get($i + 1) ?? ""
			if word == "--android" or word == "--ios" {
				if $only != Any {
					return wrong("one of --android and --ios")
				}
				$only = Only(if (word == "--android") Apk else Bundle)
				$i = $i + 1
			} else if ["--device", "--origin", "--path"].contains(word) {
				if value.is_empty() or value.starts_with("-") {
					return wrong("${word}: give it a value")
				}
				if word == "--device" {
					$device = value
				} else if word == "--origin" {
					if !value.starts_with("http://") and !value.starts_with("https://") {
						return wrong("--origin: the app's server, http:// or https://, not ${value}")
					}
					$origin = value.drop_suffix("/")
				} else {
					if !value.starts_with("/") {
						return wrong("--path: a page of the app, from its root (/login), not ${value}")
					}
					$path = value
				}
				$i = $i + 2
			} else if word.starts_with("-") {
				return wrong("not with ${word}")
			} else {
				$at = $at.append(word)
				$i = $i + 1
			}
		}
		if $at.len() > 1 {
			return wrong("one app at a time")
		}
		at = Fs.resolve(cwd, [$at.first() ?? "."])
		match (Run.kind_of(at), $only) {
			(Ok(kind), Only(other)) if kind != other => return wrong("${Fs.basename(at)} is ${if (kind == Apk) "an Android app, not --ios" else "an iOS app, not --android"}")
			_ => {}
		}
		Ok({ at, only: $only, device: $device, origin: $origin, path: $path, extra })
	}

	## Which phone's app a file's name says it is.
	kind_of : Str -> Try(Kind, [NotAnApp])
	kind_of = |path| if (path.ends_with(".apk")) Ok(Apk) else if (path.ends_with(".app")) Ok(Bundle) else Err(NotAnApp)

	open! : Asked, Bool => Try({}, [Failed(Str)])
	open! = |asked, styled| {
		found = Run.built!(asked)?
		match found.kind {
			Apk => Run.android!(found.path, asked, styled)
			Bundle => Run.ios!(found.path, asked, styled)
		}
	}

	## The app to run: the file named, or the only one in the directory.
	built! : Asked => Try({ path : Str, kind : Kind }, [Failed(Str)])
	built! = |asked| {
		cwd = Fs.cwd!()
		shown = |path| Static.shown(cwd, path)
		match Run.kind_of(asked.at) {
			Ok(kind) => return if (Fs.exists!(asked.at)) Ok({ path: asked.at, kind }) else Err(Failed("there is no ${shown(asked.at)}: rocx build ${Run.flag(kind)} makes one"))
			Err(NotAnApp) => {}
		}
		if asked.at.ends_with(".aab") {
			return Err(Failed("${shown(asked.at)} is an app bundle, for Google Play, which makes the phones' APKs of it: rocx build --android makes an APK to run"))
		}
		if !Fs.is_dir!(asked.at) {
			return Err(Failed("${shown(asked.at)} is neither an app's directory, an .apk nor an .app"))
		}
		var $apps = []
		for name in Fs.entries!(asked.at) {
			match Run.kind_of(name) {
				Ok(kind) if asked.only == Any or asked.only == Only(kind) => {
					$apps = $apps.append({ path: Fs.join([asked.at, name]), kind })
				}
				_ => {}
			}
		}
		match $apps {
			[one] => Ok(one)
			[] => {
				which = match asked.only {
					Only(kind) => "rocx build ${Run.flag(kind)}"
					Any => "rocx build --android or rocx build --ios"
				}
				Err(Failed("no phone's app in ${shown(asked.at)}: ${which} makes one first (rocx dev serves the app to a browser)"))
			}
			several => Err(Failed("which one? ${Str.join_with(several.map(|each| Run.command(shown(each.path))), ", or ")}"))
		}
	}

	## The command that runs what is at `shown`, to paste in a shell.
	command : Str -> Str
	command = |shown| "rocx run ${Run.quoted(shown)}"

	flag : Kind -> Str
	flag = |kind| if (kind == Apk) "--android" else "--ios"

	# ---- Android ----

	android! : Str, Asked, Bool => Try({}, [Failed(Str)])
	android! = |apk, asked, styled| {
		adb = Fs.join([Android.sdk!(), "platform-tools", "adb"])
		if !File.exists!(adb) {
			return Err(Failed("no adb at ${adb}: set ANDROID_HOME, or install the Android SDK's platform-tools"))
		}
		aapt2 = Fs.join([Android.build_tools!()?, "aapt2"])
		listed = Run.answer!(Cmd.new(adb).args(["devices"]), "adb devices")?
		wanted = if (asked.device.is_empty()) Env.var!("ANDROID_SERIAL") ?? "" else asked.device
		device = Run.chosen(Run.adb_devices(listed), wanted, "no emulator or phone (adb devices): start an emulator, or plug a phone in with USB debugging allowed")?
		on = |words| Cmd.new(adb).args(["-s", device.id].concat(words))
		id = Text.trim(Run.answer!(Cmd.new(aapt2).args(["dump", "packagename", apk]), "aapt2 dump packagename")?)
		Term.step!(
			styled,
			"installed on ${device.name}",
			||
				match Run.answer!(on(["install", "-r", apk]), "adb install") {
					# Said, not done: uninstalling deletes what the app stored.
					Err(Failed(why)) if why.contains("INSTALL_FAILED_UPDATE_INCOMPATIBLE") => Err(Failed("the ${id} on ${device.name} was signed with another key, and Android won't replace it. Uninstall it first, which deletes its data: adb -s ${device.id} uninstall ${id}"))
					Err(Failed(why)) => Err(Failed(why))
					Ok(_) => Ok({})
				},
		)?
		Term.step!(
			styled,
			"opened ${id}",
			|| {
				_ = Run.answer!(on(["shell", "am", "force-stop", id]), "adb shell am force-stop")?
				said = Run.answer!(on(["shell"].concat(Run.start(id, asked).map(Run.quoted))), "adb shell am start")?
				# `am` can say it failed and exit 0.
				if (said.contains("Error")) Err(Failed("adb shell am start failed:\n${said}")) else Ok({})
			},
		)?
		Term.next!(styled, "Its log", ["adb -s ${device.id} logcat -s rocx"])
		Ok({})
	}

	## The activity manager's words that open the app, as RocxActivity.kt reads them.
	start : Str, Asked -> List(Str)
	start = |id, asked| {
		extra = |name, value| if (value.is_empty()) [] else ["--es", name, value]
		["am", "start", "-W", "-n", "${id}/dev.rocx.phone.RocxActivity"].concat(extra("origin", asked.origin)).concat(extra("path", asked.path)).concat(asked.extra)
	}

	## A word for a shell (the phone's reads adb's whole line again: `/a?b=1&c` would end at the `&`).
	quoted : Str -> Str
	quoted = |word| if (Text.all_of(word, |b| Text.is_alnum(b) or "-_./:".to_utf8().contains(b)) and !word.is_empty()) word else "'${Str.join_with(word.split_on("'"), "'\\''")}'"

	## `adb devices`'s, those ready: a phone that hasn't allowed this computer is `unauthorized`.
	adb_devices : Str -> List(Device)
	adb_devices = |listed|
		Text.lines(listed).keep_if(|line| Text.trim_end(line).ends_with("\tdevice")).map(
			|line| {
				id = line.split_on("\t").first() ?? ""
				{ id, name: id }
			},
		)

	# ---- iOS ----

	ios! : Str, Asked, Bool => Try({}, [Failed(Str)])
	ios! = |bundle, asked, styled| {
		simctl = |words| Cmd.new("xcrun").args(["simctl"].concat(words))
		listed = match simctl(["list", "devices", "booted"]).output!() {
			Ok(ran) if ran.code == 0 => ran.stdout
			_ => return Err(Failed("no simctl: an iOS app runs on the simulator, on a Mac with Xcode (the Command Line Tools alone don't have it), chosen by xcode-select"))
		}
		device = Run.chosen(Run.simulators(listed), asked.device, "no simulator is booted: open Simulator, or xcrun simctl boot <a device of xcrun simctl list devices>")?
		id = Text.trim(Run.answer!(Cmd.new("plutil").args(["-extract", "CFBundleIdentifier", "raw", "-o", "-", Fs.join([bundle, "Info.plist"])]), "plutil -extract CFBundleIdentifier")?)
		Term.step!(
			styled,
			"installed on ${device.name}",
			|| {
				# One that runs is ended first; when none does, simctl fails, which is no matter.
				_ = simctl(["terminate", device.id, id]).output!()
				_ = Run.answer!(simctl(["install", device.id, bundle]), "xcrun simctl install")?
				Ok({})
			},
		)?
		Term.step!(
			styled,
			"opened ${id}",
			|| {
				_ = Run.answer!(simctl(["launch", device.id, id].concat(Run.launch(asked))), "xcrun simctl launch")?
				Ok({})
			},
		)?
		Term.next!(styled, "Its log", ["cat \"$(xcrun simctl get_app_container ${device.id} ${id} data)/tmp/rocx.log\""])
		Ok({})
	}

	## The app's own arguments, as native/ios/src/shell.rs reads them.
	launch : Asked -> List(Str)
	launch = |asked| {
		given = |name, value| if (value.is_empty()) [] else [name, value]
		given("--origin", asked.origin).concat(given("--path", asked.path)).concat(asked.extra)
	}

	## `simctl list devices booted`'s: `    iPad Pro (M4) (<udid>) (Booted)`.
	simulators : Str -> List(Device)
	simulators = |listed|
		Text.lines(listed).keep_if(|line| Text.trim_end(line).ends_with(") (Booted)")).map(
			|line| {
				parts = Text.trim(line).split_on(" (")
				{ id: (parts.get(parts.len() - 2) ?? "").drop_suffix(")"), name: Str.join_with(parts.take_first(parts.len() - 2), " (") }
			},
		)

	# ---- Both ----

	## The device asked for, by its id or its name, else the only one; `none` says how to have one.
	chosen : List(Device), Str, Str -> Try(Device, [Failed(Str)])
	chosen = |devices, wanted, none| {
		list = Str.join_with(devices.map(|each| if (each.id == each.name) each.id else "${each.id} (${each.name})"), ", ")
		match devices.keep_if(|each| wanted.is_empty() or each.id == wanted or each.name == wanted) {
			[one] => Ok(one)
			_ if devices.is_empty() => Err(Failed(none))
			[] => Err(Failed("no ${wanted} among the devices running: ${list}"))
			_ => Err(Failed("several devices are running; say which with --device: ${list}"))
		}
	}

	## What a command that must succeed wrote on standard output; else what it said.
	answer! : Cmd, Str => Try(Str, [Failed(Str)])
	answer! = |asked, shown|
		match asked.output!() {
			Ok(ran) if ran.code == 0 => Ok(ran.stdout)
			Ok(ran) => Err(Failed("${shown} failed:\n${Text.trim("${ran.stdout}${ran.stderr}")}"))
			Err(CantStart(why)) => Err(Failed("${shown} couldn't start: ${why}"))
		}
}

expect Run.read([], "/w") == Ok({ at: "/w", only: Any, device: "", origin: "", path: "", extra: [] })
expect Run.read(["app", "--ios", "--device", "iPhone 17", "--origin", "http://127.0.0.1:9000/", "--path", "/login", "--", "--steps", "wait:1"], "/w") == Ok({ at: "/w/app", only: Only(Bundle), device: "iPhone 17", origin: "http://127.0.0.1:9000", path: "/login", extra: ["--steps", "wait:1"] })
expect {
	refused = |args|
		match Run.read(args, "/w") {
			Err(Usage(said)) => said
			Ok(_) => ""
		}
	refused(["--android", "--ios"]).contains("one of --android and --ios")
		and refused(["a", "b"]).contains("one app at a time")
		and refused(["a.apk", "--ios"]).contains("a.apk is an Android app")
		and refused(["--path", "login"]).contains("from its root")
		and refused(["--origin", "acme.example"]).contains("http:// or https://")
		and refused(["--device"]).contains("--device: give it a value")
		and refused(["--port", "1"]).contains("not with --port")
}
expect Run.adb_devices("List of devices attached\nemulator-5554\tdevice\nR5CT\tunauthorized\n") == [{ id: "emulator-5554", name: "emulator-5554" }]
expect Run.simulators("== Devices ==\n-- iOS 26.0 --\n    iPad Pro 13-inch (M4) (0A1B-2C) (Booted) \n") == [{ id: "0A1B-2C", name: "iPad Pro 13-inch (M4)" }]
expect Run.quoted("/a?b=1&c='d'") == "'/a?b=1&c='\\''d'\\'''"
expect Run.quoted("dev.acme.app/dev.rocx.phone.RocxActivity") == "dev.acme.app/dev.rocx.phone.RocxActivity"
expect {
	two = [{ id: "a", name: "A" }, { id: "b", name: "B" }]
	Run.chosen(two, "B", "") == Ok({ id: "b", name: "B" })
		and Run.chosen(two, "", "") == Err(Failed("several devices are running; say which with --device: a (A), b (B)"))
		and Run.chosen(two, "c", "") == Err(Failed("no c among the devices running: a (A), b (B)"))
		and Run.chosen([], "c", "none") == Err(Failed("none"))
}
