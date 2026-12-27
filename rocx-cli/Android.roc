## An app built for Android (`rocx build --android`, D-063, D-265), and the dev client and the app's
## phone halves for `rocx dev --android`: native views, no JavaScript, no WebView, no Gradle.
##
## 1. The app's browser copy (`rocx generate --client`), whose main.roc is the app on web/platform.
## 2. Its Roc for the phone (D-267): a WebAssembly module (`Native.module!`), assets/rocx/app.wasm.
## 3. The host for Android (native/android with native/core), which runs it: lib/arm64-v8a/librocx.so,
##    linked by the NDK's clang. It has nothing of the app's: one library serves every app.
## 4. The Kotlin, as dex parts (D-150): the shell (native/android/app), Kotlin's library, the
##    certificate check's Kotlin half (rustls-platform-verifier's, D-165), Google's account sheet
##    (native/android/google, for an app that asks for it), and the app's phone halves of its custom
##    elements and page scripts (the Kotlin in its android/ folder, D-139, D-141). All but the app's
##    are made once (kotlinc, d8) and kept in native/android/build/parts/ by a hash of what they are
##    made of; the app's are compiled alone, against the shell's classes, when they changed. Each part
##    is a dex of the APK's. `--shrink` makes one of them all (R8), for an APK to ship.
##    An installed version has 3 and these, but the app's, as its release built them (D-277, `half!`).
## 5. The app's stylesheet compiled (D-156), and `--trust`'s certificates (D-165): assets/rocx/.
## 6. The APK: aapt2, the dexes and the library, zipalign, apksigner with the app's release key
##    (`with_key!`, D-272), else Android's debug key
##    (~/.android/debug.keystore, made as Android Studio makes it if there is none), so the signing
##    certificate is the same on every build and in every checkout (what a Google Android OAuth
##    client names, with the package).
## `--aab` puts the same parts in an app bundle, for Google Play (`bundle!`, D-278).
## `--update` makes an update over the air of it instead (Updates.roc, D-268): 1, 2 and 5 alone.
## 7. On an Apple silicon Mac, the app mounted once by native/mac, which says what a phone ignores.
##
## Its tools: the Android SDK ($ANDROID_HOME, else where Android Studio puts it: build-tools,
## platforms/android-36) and Java ($JAVA_HOME, else Android Studio's, else the one on PATH). For an app
## with Kotlin of its own, kotlinc too ($KOTLINC, else Android Studio's, else the one on PATH). A clone
## builds the phones' half itself, so it needs kotlinc for every app, the NDK ($ANDROID_NDK, else the
## clone's .tools/android-ndk from Nix, else the SDK's ndk/), and Rust (its Android target added when
## missing).
import pf.Cmd
import pf.Env
import pf.File
import Fs
import Hosts
import Mobile
import Native
import Term
import Text

Android := [].{

	## What `rocx build --android` was asked (`BuildArgs.read`), over the app's own settings
	## (`settings`). Paths are absolute; `id` and `label` are "" and `out` `Beside` (`<dir>/<name>.apk`, `.aab` for a bundle)
	## when not given; `google` and `handoff` are paths of the server's, "" for none. `host_only`
	## keeps the app's Roc as last built.
	Asked : { dir : Str, out : [Given(Str), Beside], origin : [Given(Mobile.Origin), Setting], id : Str, label : Str, google : [Given(Str), Setting], handoff : Str, opt : Str, shrink : Bool, trust : [Some(Str), None], stories : Bool, host_only : Bool, updates : [Given(Str), Setting], makes : [App, Bundle, Update] }

	## What an APK is known by and told: its application id, its label, its server, and the server's
	## paths for signing in through a browser tab (D-144) and with Google (D-150).
	Named : { id : Str, label : Str, version : Str, origin : Str, handoff : Str, google : Str }

	triple : Str
	triple = "aarch64-linux-android"

	# ---- The app's settings ----

	## The app's names, from what was asked, else its settings (mobile.properties, D-269), else its
	## folder's name; `origin` its server.
	named : Asked, Str, Mobile.Settings, Mobile.Origin -> Try(Named, [Failed(Str)])
	named = |asked, folder, settings, origin| {
		id = Android.app_id(asked, folder, settings)?
		google = match asked.google {
			Given(path) => path
			Setting => settings.google
		}
		Ok({ id, label: Mobile.first(asked.label, settings.label, folder), version: Mobile.version(settings), origin: Mobile.origin_said(origin), handoff: asked.handoff, google })
	}

	## Its application id.
	app_id : Asked, Str, Mobile.Settings -> Try(Str, [Failed(Str)])
	app_id = |asked, folder, settings| {
		said = Mobile.first(asked.id, settings.id, "dev.rocx.example.${Native.plain(folder)}")
		if (Android.is_id(said)) Ok(said) else Err(Failed("\"${said}\" isn't an application id (two or more names, dots between: dev.acme.app): --id says it, or `id` in the app's mobile.properties"))
	}

	## Two or more names with dots between, each a letter, then letters, digits and `_`.
	is_id : Str -> Bool
	is_id = |id| {
		names = id.split_on(".")
		names.len() >= 2 and names.all(|name| Text.is_letter(Text.at(name.to_utf8(), 0)) and Text.all_of(name, Text.is_word))
	}

	# ---- Tools ----

	## The Android SDK's folder: $ANDROID_HOME, else where Android Studio puts it.
	sdk! : () => Str
	sdk! = ||
		match Env.var!("ANDROID_HOME") {
			Ok(given) => given
			Err(NotFound) => {
				home = Env.var!("HOME") ?? ""
				linux = Fs.join([home, "Android", "Sdk"])
				if (File.is_dir!(linux)) linux else Fs.join([home, "Library", "Android", "sdk"])
			}
		}

	## What Android Studio brings, by where it is installed: its Java and its Kotlin compiler.
	studios! : () => List({ java : Str, kotlinc : Str })
	studios! = || {
		mac = Fs.join(["/Applications", "Android Studio.app", "Contents"])
		linux = [Fs.join([Env.var!("HOME") ?? "", "android-studio"]), "/opt/android-studio"]
		kotlinc = |studio| Fs.join([studio, "plugins", "Kotlin", "kotlinc", "bin", "kotlinc"])
		[{ java: Fs.join([mac, "jbr", "Contents", "Home"]), kotlinc: kotlinc(mac) }].concat(linux.map(|studio| { java: Fs.join([studio, "jbr"]), kotlinc: kotlinc(studio) }))
	}

	## A program of PATH's, as the file it links to; "" when it isn't there.
	on_path! : Str => Str
	on_path! = |name| {
		for dir in (Env.var!("PATH") ?? "").split_on(":") {
			found = Fs.join([dir, name])
			if !dir.is_empty() and File.exists!(found) {
				return Fs.real!(found)
			}
		}
		""
	}

	## Java's home. A Mac's own /usr/bin/java is a stub that only says to install one: not taken.
	java_home! : () => Try(Str, [Failed(Str)])
	java_home! = || {
		has! = |home| File.exists!(Fs.join([home, "bin", "java"]))
		match Env.var!("JAVA_HOME") {
			Ok(given) => return if (has!(given)) Ok(given) else Err(Failed("no Java in ${given} (JAVA_HOME)"))
			Err(NotFound) => {}
		}
		on_path = Fs.dirname(Fs.dirname(Android.on_path!("java")))
		for home in Android.studios!().map(|studio| studio.java).concat(if (["", ".", "/", "/usr"].contains(on_path)) [] else [on_path]) {
			if has!(home) {
				return Ok(home)
			}
		}
		Err(Failed("no Java: install Android Studio or a JDK (17 or later), or say where one is with JAVA_HOME"))
	}

	## The Kotlin compiler.
	kotlinc! : () => Try(Str, [Failed(Str)])
	kotlinc! = || {
		match Env.var!("KOTLINC") {
			Ok(given) => return if (File.exists!(given)) Ok(given) else Err(Failed("no Kotlin compiler at ${given} (KOTLINC)"))
			Err(NotFound) => {}
		}
		on_path = Android.on_path!("kotlinc")
		for found in Android.studios!().map(|studio| studio.kotlinc).concat(if (on_path.is_empty()) [] else [on_path]) {
			if File.exists!(found) {
				return Ok(found)
			}
		}
		Err(Failed("no Kotlin compiler: install Android Studio or kotlinc (https://kotlinlang.org/docs/command-line.html), or say where one is with KOTLINC"))
	}

	## The NDK's tools (its clang and llvm-ar's folder).
	ndk! : Str => Try(Str, [Failed(Str)])
	ndk! = |rocx| {
		bases = [Fs.join([rocx, ".tools", "android-ndk", "libexec", "android-sdk", "ndk"]), Fs.join([Android.sdk!(), "ndk"])]
		var $ndks = match Env.var!("ANDROID_NDK") {
			Ok(given) => [given]
			Err(NotFound) => []
		}
		for base in bases {
			for version in Android.newest_first(Fs.entries!(base)) {
				$ndks = $ndks.append(Fs.join([base, version]))
			}
		}
		for ndk in $ndks {
			prebuilt = Fs.join([ndk, "toolchains", "llvm", "prebuilt"])
			for host in Fs.entries!(prebuilt) {
				bin = Fs.join([prebuilt, host, "bin"])
				if File.exists!(Android.clang(bin)) {
					return Ok(bin)
				}
			}
		}
		Err(Failed("no Android NDK (set ANDROID_NDK, or see native/README.md, Setting up)"))
	}

	clang : Str -> Str
	clang = |bin| Fs.join([bin, "aarch64-linux-android29-clang"])

	## Version folders' names, the highest first (36.1.0 before 9.0.0).
	newest_first : List(Str) -> List(Str)
	newest_first = |names| {
		key = |name| Str.join_with(name.split_on(".").map(|part| Text.pad_start(part, 12, "0")), ".")
		Text.sorted(names.map(|name| "${key(name)} ${name}")).fold([], |out, keyed| out.prepend(Str.join_with(keyed.split_on(" ").drop_first(1), " ")))
	}

	## The SDK's newest build-tools.
	build_tools! : () => Try(Str, [Failed(Str)])
	build_tools! = || {
		sdk = Android.sdk!()
		tools = Fs.join([sdk, "build-tools"])
		match Android.newest_first(Fs.entries!(tools)).first() {
			Ok(version) => Ok(Fs.join([tools, version]))
			Err(_) => Err(Failed("no Android build-tools in ${sdk}: ${Android.get_sdk}"))
		}
	}

	## How to get the SDK's parts a build needs.
	get_sdk : Str
	get_sdk = "Android Studio's SDK Manager installs them, and so does `sdkmanager \"build-tools;36.0.0\" \"platforms;android-36\" platform-tools`; ANDROID_HOME says where the SDK is"

	## What the Kotlin and the APK are made with. `half` is where the phones' half is from: built
	## here, in a clone (with the NDK's tools in `bin`, and `rust`), or an installed version's release (D-277).
	## `kotlinc` is "" when nothing here is Kotlin to compile.
	Kit : { rocx : Str, native : Str, half : [Built({ bin : Str, rust : Native.Rust }), Released], build_tools : Str, android_jar : Str, java_home : Str, kotlinc : Str, kotlin_stdlib : Str, styled : Bool }

	## The tools to build the app in `dir` ("" for the dev client, which has none), or what is missing,
	## before anything is built.
	kit! : { rocx : Str, dir : Str, styled : Bool } => Try(Kit, [Failed(Str)])
	kit! = |of| {
		native = Native.dir!(of.rocx)?
		clone = Hosts.is_clone!(of.rocx)
		sdk = Android.sdk!()
		build_tools = Android.build_tools!()?
		android_jar = Fs.join([sdk, "platforms", "android-36", "android.jar"])
		if !File.exists!(android_jar) {
			return Err(Failed("no Android platform 36 (platforms/android-36) in ${sdk}: ${Android.get_sdk}"))
		}
		java_home = Android.java_home!()?
		own = !of.dir.is_empty() and !Android.kotlin_files!(Fs.join([of.dir, "android"])).is_empty()
		kotlinc = if (clone or own) Android.kotlinc!()? else ""
		kotlin_stdlib = if (clone) Fs.join([Fs.dirname(Fs.dirname(kotlinc)), "lib", "kotlin-stdlib.jar"]) else Android.released(native, "kotlin").jar
		if !File.exists!(kotlin_stdlib) {
			return Err(Failed("no Kotlin library at ${kotlin_stdlib}${if (clone) ", beside KOTLINC's bin/" else ""}"))
		}
		half = if (clone) Built({ bin: Android.ndk!(of.rocx)?, rust: Native.rust!(of.rocx, Android.triple)? }) else Released
		Ok({ rocx: of.rocx, native, half, build_tools, android_jar, java_home, kotlinc, kotlin_stdlib, styled: of.styled })
	}

	java : Kit -> Cmd
	java = |kit| Cmd.new(Fs.join([kit.java_home, "bin", "java"]))

	keytool : Kit -> Cmd
	keytool = |kit| Cmd.new(Fs.join([kit.java_home, "bin", "keytool"]))

	# ---- The Kotlin's dex parts (D-150) ----

	## A part of the APK: its classes (`jar`) and its folder, which has its classes.dex.
	Part : { dir : Str, jar : Str }

	## The part `name`, made of `files`, in `<into>/<name>-<hash>/`: the hash is of each file (its path
	## from the clone, and its bytes) and the tools, so a part is made when one of them changed, by
	## `make!` (given the folder), one build at a time; its older ones go.
	part! : Kit, { into : Str, name : Str, files : List(Str), step : Str }, (Str => Try({}, [Failed(Str)])) => Try(Part, [Failed(Str)])
	part! = |kit, of, make!| {
		hash = Android.digest!(kit, of.files)?
		dir = Fs.join([of.into, "${of.name}-${hash}"])
		dex = Fs.join([dir, "classes.dex"])
		made = { dir, jar: Fs.join([dir, "${of.name}.jar"]) }
		if File.exists!(dex) {
			return Ok(made)
		}
		Hosts.holding!(
			Fs.join([of.into, ".building"]),
			|| {
				# Another build made it while this one waited.
				if File.exists!(dex) {
					return Ok({})
				}
				Term.step!(
					kit.styled,
					of.step,
					|| {
						making = "${dir}.tmp"
						Fs.delete_all!(making)
						Fs.make_dirs!(making)
						make!(making)?
						for old in Fs.entries!(of.into) {
							if old.starts_with("${of.name}-") and !old.ends_with(".tmp") {
								Fs.delete_all!(Fs.join([of.into, old]))
							}
						}
						Native.replace!(making, dir)
					},
				)
			},
		)?
		Ok(made)
	}

	digest! : Kit, List(Str) => Try(Str, [Failed(Str)])
	digest! = |kit, files| {
		var $bytes = []
		for file in files.append(kit.kotlin_stdlib) {
			match File.read_bytes!(file) {
				Ok(read) => {
					$bytes = $bytes.concat("${file.drop_prefix("${kit.rocx}/")}\n".to_utf8()).concat(read)
				}
				Err(CantRead(why)) => return Err(Failed(why))
			}
		}
		tools = "${Fs.basename(kit.build_tools)}\n${Fs.basename(Fs.dirname(kit.android_jar))}\n"
		Ok(Text.cut(Crypto.SHA256.hash($bytes.concat(tools.to_utf8())).to_hex().to_utf8(), 0, 16))
	}

	## Kotlin sources to a jar, against `classpath` and the Kotlin library the APK has: an installed
	## version's kotlinc may have another beside it.
	kotlin_jar! : Kit, Str, List(Str), List(Str) => Try({}, [Failed(Str)])
	kotlin_jar! = |kit, jar, classpath, sources| {
		command = Cmd.new(kit.kotlinc).args(["-nowarn", "-no-reflect", "-no-stdlib", "-jvm-target", "1.8", "-classpath", Str.join_with(classpath.append(kit.kotlin_stdlib), ":"), "-d", jar].concat(sources)).env("JAVA_HOME", kit.java_home)
		ran = match command.merged!() {
			Ok(done) => done
			Err(CantStart(why)) => return Err(Failed("kotlinc: ${why}"))
		}
		said = Text.trim_end(Str.join_with(Text.lines(ran.output).drop_if(|line| line.starts_with("warning: unable to find kotlin-stdlib")), "\n"))
		if ran.code != 0 or !File.exists!(jar) {
			return Err(Failed("${said}\nkotlinc failed"))
		}
		if !said.is_empty() {
			Term.note!(said)
		}
		Ok({})
	}

	## Classes to dex (min API 29, nothing shrunk), into a folder.
	dex! : Kit, Str, Str, List(Str) => Try({}, [Failed(Str)])
	dex! = |kit, into, jar, classpath| {
		against = classpath.join_map(|each| ["--classpath", each])
		command = Android.java(kit).args(["-cp", Fs.join([kit.build_tools, "lib", "d8.jar"]), "com.android.tools.r8.D8", "--release", "--min-api", "29", "--lib", kit.android_jar, "--output", into, jar].concat(against))
		ran = match command.merged!() {
			Ok(done) => done
			Err(CantStart(why)) => return Err(Failed("d8: ${why}"))
		}
		said = Android.d8_said(ran.output)
		if ran.code != 0 or !File.exists!(Fs.join([into, "classes.dex"])) {
			return Err(Failed("${said}\nd8 failed"))
		}
		if !said.is_empty() {
			Term.note!(said)
		}
		Ok({})
	}

	## What d8 said, but that it can't read the Kotlin metadata of a kotlinc newer than itself, which
	## it says of every class, with a stack: one line for them all (the metadata is for Kotlin's
	## reflection, which nothing here uses).
	d8_said : Str -> Str
	d8_said = |output| {
		var $kept = []
		var $skipping = Bool.False
		var $count = 0.U64
		for line in Text.lines(Text.trim_end(output)) {
			if line.starts_with("Warning: ") and (line.contains("kotlin metadata") or line.contains("Kotlin metadata")) {
				$skipping = Bool.True
				$count = $count + 1
			} else if line.starts_with("Info: Class ") and line.contains(" malformed kotlin.Metadata") {
				{}
			} else if $skipping and (line.is_empty() or [" ", "\t", "com.android", "java.", "kotlin.", "Caused by"].any(|start| line.starts_with(start))) {
				{}
			} else {
				$skipping = Bool.False
				$kept = $kept.append(line)
			}
		}
		counted = if ($count == 0) [] else ["d8 couldn't read Kotlin's metadata of ${$count.to_str()} classes (a kotlinc newer than d8; only Kotlin's reflection reads it)"]
		Text.trim_end(Str.join_with($kept.concat(counted), "\n"))
	}

	parts : Kit -> Str
	parts = |kit| Fs.join([kit.native, "android", "build", "parts"])

	## A part as an installed version has it (D-277).
	released : Str, Str -> Part
	released = |native, name| {
		dir = Fs.join([native, "android", "parts", name])
		{ dir, jar: Fs.join([dir, "${name}.jar"]) }
	}

	## The phones' half of an APK, the same whatever the app: the host's library, and the Kotlin's
	## parts, Google's sheet among them for one that asks for it.
	Half : { host : Str, shell : Part, kotlin : Part, verifier : Part, google : [Some(Part), None] }

	half! : Kit, { google : Bool } => Try(Half, [Failed(Str)])
	half! = |kit, asks|
		match kit.half {
			Released => {
				part = |name| Android.released(kit.native, name)
				Ok({ host: Fs.join([kit.native, "android", "librocx.so"]), shell: part("shell"), kotlin: part("kotlin"), verifier: part("verifier"), google: if (asks.google) Some(part("google")) else None })
			}
			Built({ bin, rust }) => {
				host = Android.host!(kit, bin, rust)?
				shell = Android.shell!(kit)?
				kotlin = Android.kotlin!(kit)?
				verifier = Android.verifier!(kit, rust)?
				google = if (asks.google) Some(Android.google!(kit, shell)?) else None
				Ok({ host, shell, kotlin, verifier, google })
			}
		}

	## The phones' half for Android, as an installed version has it, into `<out>/` (`rocx self-build --host android`,
	## for release/pack.sh): `platform/`, what an app's Roc is linked with, and `android/`, the
	## library and the parts, each part's classes beside its dex: an app's Kotlin is
	## compiled against them, and `--shrink` starts from them.
	release! : Str, Bool, Str => Try({}, [Failed(Str)])
	release! = |rocx, styled, out| {
		_ = Native.sources!(rocx)?
		kit = Android.kit!({ rocx, dir: "", styled })?
		platform = Fs.dirname(Hosts.phone_platform!(rocx, Hosts.zig!(rocx))?)
		half = Android.half!(kit, { google: Bool.True })?
		into = Fs.join([out, "android"])
		Fs.make_dirs!(Fs.join([out, "platform", "targets", "wasm32"]))
		Fs.make_dirs!(into)
		# In place of what was there: a copy of a read-only file (a Kotlin from Nix) is read-only too.
		put! = |from, to| {
			Fs.delete!(to)
			Native.copy!(from, to)
		}
		for name in Fs.entries!(platform).keep_if(|each| each.ends_with(".roc")).append(Fs.join(["targets", "wasm32", "host.wasm"])) {
			put!(Fs.join([platform, name]), Fs.join([out, "platform", name]))?
		}
		put!(half.host, Fs.join([into, "librocx.so"]))?
		sheet = match half.google {
			Some(part) => [{ name: "google", part, jar: part.jar }]
			None => []
		}
		for each in [{ name: "shell", part: half.shell, jar: half.shell.jar }, { name: "verifier", part: half.verifier, jar: half.verifier.jar }, { name: "kotlin", part: half.kotlin, jar: kit.kotlin_stdlib }].concat(sheet) {
			to = Android.released(out, each.name)
			Fs.make_dirs!(to.dir)
			put!(each.jar, to.jar)?
			for dex in Android.dexes_in!(each.part.dir) {
				put!(dex, Fs.join([to.dir, Fs.basename(dex)]))?
			}
		}
		Ok({})
	}

	kotlin_files! : Str => List(Str)
	kotlin_files! = |dir| Fs.files!(dir, ".kt", |_| Bool.False)

	## The shell's (native/android/app).
	shell! : Kit => Try(Part, [Failed(Str)])
	shell! = |kit| {
		sources = Android.kotlin_files!(Fs.join([kit.native, "android", "app", "src"]))
		Android.part!(
			kit,
			{ into: Android.parts(kit), name: "shell", files: sources, step: "Kotlin shell, once" },
			|dir| {
				jar = Fs.join([dir, "shell.jar"])
				Android.kotlin_jar!(kit, jar, [kit.android_jar], sources)?
				Android.dex!(kit, dir, jar, [kit.kotlin_stdlib])
			},
		)
	}

	## Kotlin's library, whole: what the shell, the sheet and any app's halves call.
	kotlin! : Kit => Try(Part, [Failed(Str)])
	kotlin! = |kit| Android.part!(kit, { into: Android.parts(kit), name: "kotlin", files: [], step: "Kotlin's library, once" }, |dir| Android.dex!(kit, dir, kit.kotlin_stdlib, []))

	## Google's account sheet (native/android/google), against the shell's classes.
	google! : Kit, Part => Try(Part, [Failed(Str)])
	google! = |kit, shell| {
		sources = Android.kotlin_files!(Fs.join([kit.native, "android", "google", "src"]))
		Android.part!(
			kit,
			{ into: Android.parts(kit), name: "google", files: sources.append(shell.jar), step: "Google's sheet, once" },
			|dir| {
				jar = Fs.join([dir, "google.jar"])
				Android.kotlin_jar!(kit, jar, [kit.android_jar, shell.jar], sources)?
				Android.dex!(kit, dir, jar, [shell.jar, kit.kotlin_stdlib])
			},
		)
	}

	## The certificate check's Kotlin half (D-165): rustls-platform-verifier's classes, which Android's
	## check of an https:// server's certificate calls through JNI, from the AAR its crate
	## (rustls-platform-verifier-android, in cargo's registry) carries.
	verifier! : Kit, Native.Rust => Try(Part, [Failed(Str)])
	verifier! = |kit, rust| {
		metadata = Hosts.run!(Native.with_rust(Cmd.new("cargo").args(["metadata", "--format-version", "1", "--filter-platform", Android.triple]).cwd(kit.native), rust), "cargo metadata (native)")?
		none = Err(Failed("no rustls-platform-verifier-android AAR in cargo's registry (cargo metadata in native/)"))
		crate = match Android.crate_dir(metadata, "rustls-platform-verifier-android") {
			Ok(found) => found
			Err(NotFound) => return none
		}
		versions = Fs.join([crate, "maven", "rustls", "rustls-platform-verifier"])
		var $aars = []
		for version in Fs.entries!(versions) {
			dir = Fs.join([versions, version])
			$aars = $aars.concat(Fs.entries!(dir).keep_if(|name| name.ends_with(".aar")).map(|name| Fs.join([dir, name])))
		}
		aar = match $aars.first() {
			Ok(found) => found
			Err(_) => return none
		}
		Android.part!(
			kit,
			{ into: Android.parts(kit), name: "verifier", files: [aar], step: "certificate check, once" },
			|dir| {
				_ = Hosts.run!(Cmd.new("unzip").args(["-q", "-o", "-j", aar, "classes.jar", "-d", dir]), "unzip ${Fs.basename(aar)}")?
				jar = Fs.join([dir, "verifier.jar"])
				Native.replace!(Fs.join([dir, "classes.jar"]), jar)?
				Android.dex!(kit, dir, jar, [kit.kotlin_stdlib])
			},
		)
	}

	## The folder of a crate in `cargo metadata`'s answer, by its manifest's path.
	crate_dir : Str, Str -> Try(Str, [NotFound])
	crate_dir = |metadata, name|
		metadata.split_on("\"manifest_path\":\"").drop_first(1).map(|rest| rest.split_on("\"").first() ?? "").find_first(|path| path.contains("/${name}-") and path.ends_with("/Cargo.toml")).map_ok(Fs.dirname).map_err(|_| NotFound)

	## The app's phone halves (D-139, D-141): the Kotlin in its android/ folder and their list (`list`,
	## a class of its own name for the APK's and the dev client's), against the shell's classes, in
	## `work`; `None` for an app without any.
	halves! : Kit, { dir : Str, work : Str, list : { space : Str, name : Str } }, Part => Try([Some(Part), None], [Failed(Str)])
	halves! = |kit, of, shell| {
		sources = Android.kotlin_files!(Fs.join([of.dir, "android"]))
		if sources.is_empty() {
			return Ok(None)
		}
		var $elements = []
		var $pages = []
		for file in sources {
			found = Android.halves_in(Fs.read_or_empty!(file))
			$elements = $elements.concat(found.elements)
			$pages = $pages.concat(found.pages)
		}
		listed = Fs.join([of.work, "halves-gen", "${of.list.name}.kt"])
		Native.write!(listed, Android.halves_list(of.list, $elements, $pages))?
		all = sources.append(listed)
		name = Text.lower(of.list.name)
		made = Android.part!(
			kit,
			{ into: of.work, name, files: all.append(shell.jar), step: "the app's Kotlin" },
			|dir| {
				jar = Fs.join([dir, "${name}.jar"])
				Android.kotlin_jar!(kit, jar, [kit.android_jar, shell.jar], all)?
				Android.dex!(kit, dir, jar, [shell.jar, kit.kotlin_stdlib])
			},
		)?
		Ok(Some(made))
	}

	## A Kotlin file's halves, by their full names: each `object <Name> : ElementHalf("<tag>")` and
	## `object <Name> : PageHalf()` that starts a line.
	halves_in : Str -> { elements : List(Str), pages : List(Str) }
	halves_in = |source| {
		lines = Text.lines(source)
		space = lines.find_first(|line| line.starts_with("package ") or line.starts_with("package\t")).map_ok(|line| Android.name_at(line.drop_prefix("package"))) ?? ""
		full = |name| if (space.is_empty()) name else "${space}.${name}"
		of = |kind| lines.join_map(
			|line| {
				code = Text.trim_start(line)
				match code.split_on(":") {
					[head, .. as rest] if (head.starts_with("object ") or head.starts_with("object\t")) and Text.trim_start(Str.join_with(rest, ":")).starts_with("${kind}(") => {
						name = Text.trim(head.drop_prefix("object"))
						if (!name.is_empty() and Text.all_of(name, Text.is_word)) [full(name)] else []
					}
					_ => []
				}
			},
		)
		{ elements: of("ElementHalf"), pages: of("PageHalf") }
	}

	## The dotted name text starts with, past its spaces.
	name_at : Str -> Str
	name_at = |text| {
		bytes = Text.trim_start(text).to_utf8()
		Text.cut(bytes, 0, Text.run_end(bytes, 0, |c| Text.is_word(c) or c == '.'))
	}

	halves_list : { space : Str, name : Str }, List(Str), List(Str) -> Str
	halves_list = |list, elements, pages|
		\\package ${list.space}
		\\
		\\import dev.rocx.phone.ElementHalf
		\\import dev.rocx.phone.PageHalf
		\\
		\\// Written by rocx: the app's phone halves (D-139, D-141), from its android/ folder.
		\\object ${list.name} {
		\\    @JvmField val elements: List<ElementHalf> = listOf(${Str.join_with(elements, ", ")})
		\\    @JvmField val pages: List<PageHalf> = listOf(${Str.join_with(pages, ", ")})
		\\}
		\\

	# ---- The host ----

	## native/android's host, built: librocx.so.
	host! : Kit, Str, Native.Rust => Try(Str, [Failed(Str)])
	host! = |kit, bin, rust| {
		cargo = Native.with_rust(Cmd.new("cargo").args(["build", "--release", "--target", Android.triple, "-p", "rocx-android"]).cwd(kit.native), rust)
			.env("CARGO_ENCODED_RUSTFLAGS", Native.no_home!(kit.native))
			.env("CC_aarch64_linux_android", Android.clang(bin))
			.env("AR_aarch64_linux_android", Fs.join([bin, "llvm-ar"]))
			.env("CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER", Android.clang(bin))
		_ = Term.step!(kit.styled, "Android host", || Hosts.run!(cargo, "cargo build (rocx-android)"))?
		Ok(Fs.join([kit.native, "target", Android.triple, "release", "librocx.so"]))
	}

	# ---- The APK ----

	## The manifest's intent filter by which rocx dev's page opens the dev client
	## (`rocx-dev://connect?origin=…`, `rocx dev --android --lan`), and what says it is the dev client.
	dev_link : Str
	dev_link = "<meta-data android:name=\"rocx.dev\" android:value=\"true\" /><intent-filter><action android:name=\"android.intent.action.VIEW\" /><category android:name=\"android.intent.category.DEFAULT\" /><category android:name=\"android.intent.category.BROWSABLE\" /><data android:scheme=\"rocx-dev\" android:host=\"connect\" /></intent-filter>"

	## The app's icon (D-276) as Android's resources, compiled: an adaptive icon, which the launcher
	## cuts to its own shape. The picture fills the part every shape shows some of (the middle 72 of
	## 108 units), and the same picture, bigger, is under it: where the launcher moves the two apart,
	## the picture's own edge shows.
	icon! : Str, Str, Str => Try(Str, [Failed(Str)])
	icon! = |aapt2, work, picture| {
		res = Fs.join([work, "res"])
		compiled = Fs.join([work, "res.zip"])
		Fs.delete_all!(res)
		Fs.delete!(compiled)
		png = Fs.join([res, "mipmap-xxxhdpi", "picture.png"])
		xml = Fs.join([res, "mipmap-anydpi", "launcher.xml"])
		Fs.make_dirs!(Fs.dirname(png))
		Fs.make_dirs!(Fs.dirname(xml))
		Native.copy!(picture, png)?
		Native.write!(xml, "<adaptive-icon xmlns:android=\"http://schemas.android.com/apk/res/android\"><background android:drawable=\"@mipmap/picture\" /><foreground><inset android:drawable=\"@mipmap/picture\" android:inset=\"16.67%\" /></foreground></adaptive-icon>\n")?
		_ = Hosts.run!(Cmd.new(aapt2).args(["compile", "--dir", res, "-o", compiled]), "aapt2 compile (the icon)")?
		Ok(compiled)
	}

	## What an APK and an app bundle are made of.
	Pieces : { named : Named, icon : Str, updates : Str, dev : Bool, work : Str, host : Str, dexes : List(Str), assets : [Some(Str), None], key : Key, out : Str }

	## The dexes' names in an APK, in their order.
	dex_names : List(Str) -> List(Str)
	dex_names = |dexes| dexes.map_with_index(|_, i| if (i == 0) "classes.dex" else "classes${(i + 1).to_str()}.dex")

	## The manifest filled in, with the icon and the assets: aapt2's, at `base`, with `form` its flags.
	linked! : Kit, Pieces, List(Str), Str => Try({}, [Failed(Str)])
	linked! = |kit, apk, form, base| {
		manifest = Fs.join([apk.work, "AndroidManifest.xml"])
		template = Fs.read_or_empty!(Fs.join([kit.native, "android", "app", "AndroidManifest.xml"]))
		filled = Native.filled(
			template,
			[
				{ name: "PACKAGE", value: apk.named.id },
				{ name: "LABEL", value: apk.named.label },
				{ name: "VERSION", value: apk.named.version },
				{ name: "VERSION_CODE", value: Mobile.version_code!() },
				{ name: "ORIGIN", value: apk.named.origin },
				{ name: "HANDOFF", value: apk.named.handoff },
				{ name: "GOOGLE", value: apk.named.google },
				{ name: "UPDATES", value: apk.updates },
			],
		)
		Native.write!(manifest, filled.replace_each("@DEV_LINK@", if (apk.dev) Android.dev_link else "").replace_each("@ICON@", if (apk.icon.is_empty()) "" else "android:icon=\"@mipmap/launcher\""))?
		aapt2 = Fs.join([kit.build_tools, "aapt2"])
		resources = if (apk.icon.is_empty()) [] else [Android.icon!(aapt2, apk.work, apk.icon)?]
		assets = match apk.assets {
			Some(dir) => ["-A", dir]
			None => []
		}
		Fs.delete!(base)
		_ = Hosts.run!(Cmd.new(aapt2).args(["link"].concat(form).concat(["-o", base, "-I", kit.android_jar, "--manifest", manifest]).concat(assets).concat(resources)), "aapt2 link")?
		Ok({})
	}

	## The APK at `out`, of the library and the dexes: aapt2, zip, zipalign, apksigner.
	package! : Kit, Pieces => Try({}, [Failed(Str)])
	package! = |kit, apk|
		Term.step!(
			kit.styled,
			"APK, signed",
			|| {
				stage = Fs.join([apk.work, "stage"])
				lib = Fs.join(["lib", "arm64-v8a", "librocx.so"])
				Fs.delete_all!(stage)
				Fs.make_dirs!(Fs.dirname(Fs.join([stage, lib])))
				Native.copy!(apk.host, Fs.join([stage, lib]))?
				names = Android.dex_names(apk.dexes)
				for each in apk.dexes.map_with_index(|from, i| { from, i }) {
					Native.copy!(each.from, Fs.join([stage, names.get(each.i) ?? ""]))?
				}
				base = Fs.join([apk.work, "base.apk"])
				aligned = Fs.join([apk.work, "aligned.apk"])
				signed = Fs.join([apk.work, "signed.apk"])
				# The app's module is stored, not compressed: read at each start.
				Android.linked!(kit, apk, ["-0", ".wasm"], base)?
				_ = Hosts.run!(Cmd.new("zip").args(["-q", "-D", base].concat(names)).cwd(stage), "zip (the dexes)")?
				# Stored, not compressed: Android maps it from the APK (extractNativeLibs="false").
				_ = Hosts.run!(Cmd.new("zip").args(["-q", "-D", "-0", base, lib]).cwd(stage), "zip (the library)")?
				_ = Hosts.run!(Cmd.new(Fs.join([kit.build_tools, "zipalign"])).args(["-f", "-P", "16", "4", base, aligned]), "zipalign")?
				_ = Hosts.run!(Android.java(kit).args(["--enable-native-access=ALL-UNNAMED", "-jar", Fs.join([kit.build_tools, "lib", "apksigner.jar"]), "sign", "--ks", apk.key.path, "--ks-pass", "env:ROCX_KEY_PASS", "--key-pass", "env:ROCX_KEY_PASS"].concat(if (apk.key.alias.is_empty()) [] else ["--ks-key-alias", apk.key.alias]).concat(["--out", signed, aligned])).env("ROCX_KEY_PASS", apk.key.password), "apksigner")?
				for made in [base, aligned, "${signed}.idsig"] {
					Fs.delete!(made)
				}
				Native.replace!(signed, apk.out)
			},
		)

	## What an APK is signed with: a keystore, its password, and which of its keys ("" for the
	## one it has).
	Key : { path : Str, password : Str, alias : Str, kind : KeyKind }

	## The app's own key, or Android's debug key.
	KeyKind : [Release, Debug]

	# ---- The app bundle (D-278) ----

	## The app as Google Play takes it, at `out`: the APK's parts in one module (`base/`), its manifest and
	## resources in protobuf's form, and what says how Play makes APKs of it (`bundle_config`,
	## `bundle_library`, `bundle_assets`), zipped, and signed as a JAR is. It is what bundletool, Google's
	## tool, makes of the same parts, without it: for an app of rocx's, all it adds are those three.
	bundle! : Kit, Pieces => Try({}, [Failed(Str)])
	bundle! = |kit, app|
		Term.step!(
			kit.styled,
			"app bundle, signed",
			|| {
				stage = Fs.join([app.work, "bundle"])
				base = Fs.join([stage, "base"])
				Fs.delete_all!(stage)
				for dir in [["manifest"], ["dex"], ["lib", "arm64-v8a"]] {
					Fs.make_dirs!(Fs.join([base].concat(dir)))
				}
				linked = Fs.join([app.work, "linked.zip"])
				Android.linked!(kit, app, ["--proto-format"], linked)?
				_ = Hosts.run!(Cmd.new("unzip").args(["-q", linked, "-d", base]), "unzip (what aapt2 linked)")?
				Native.replace!(Fs.join([base, "AndroidManifest.xml"]), Fs.join([base, "manifest", "AndroidManifest.xml"]))?
				Native.copy!(app.host, Fs.join([base, "lib", "arm64-v8a", "librocx.so"]))?
				names = Android.dex_names(app.dexes)
				for each in app.dexes.map_with_index(|from, i| { from, i }) {
					Native.copy!(each.from, Fs.join([base, "dex", names.get(each.i) ?? ""]))?
				}
				for file in [{ at: ["BundleConfig.pb"], bytes: Android.bundle_config }, { at: ["base", "native.pb"], bytes: Android.bundle_library }, { at: ["base", "assets.pb"], bytes: Android.bundle_assets }] {
					match File.write_bytes!(Fs.join([stage].concat(file.at)), file.bytes) {
						Ok({}) => {}
						Err(CantWrite(why)) => return Err(Failed("can't write ${why}"))
					}
				}
				unsigned = Fs.join([app.work, "unsigned.aab"])
				signed = Fs.join([app.work, "signed.aab"])
				Fs.delete!(unsigned)
				_ = Hosts.run!(Cmd.new("zip").args(["-q", "-r", "-D", "-X", unsigned, "BundleConfig.pb", "base"]).cwd(stage), "zip (the bundle)")?
				_ = Hosts.run!(Cmd.new(Fs.join([kit.java_home, "bin", "jarsigner"])).args(["-keystore", app.key.path, "-storepass:env", "ROCX_KEY_PASS", "-signedjar", signed, unsigned, Android.alias!(kit, app.key)?]).env("ROCX_KEY_PASS", app.key.password), "jarsigner")?
				Fs.delete!(linked)
				Fs.delete!(unsigned)
				Native.replace!(signed, app.out)
			},
		)

	## A protobuf field with a length (a text, a message): its number, how long it is, and it. None here is as
	## long as 128 bytes, past which a length takes two.
	field : U8, List(U8) -> List(U8)
	field = |number, bytes| [number * 8 + 2, bytes.len().to_u8_wrap()].concat(bytes)

	## A protobuf field that is a small number, a yes or a case of an enum.
	value : U8, U8 -> List(U8)
	value = |number, it| [number * 8, it]

	## BundleConfig.pb (config.proto in bundletool, whose version's rules it follows): Play's APKs hold the library as it
	## is, at pages of 16 KB, as Android maps it from the APK, and the app's module as it is, as it is read at each
	## start.
	bundle_config : List(U8)
	bundle_config = {
		bundletool = Android.field(1, Android.field(2, "1.18.3".to_utf8()))
		uncompressed_library = Android.value(1, 1).concat(Android.value(2, 2))
		optimizations = Android.field(2, Android.field(2, uncompressed_library))
		compression = Android.field(3, Android.field(1, "assets/rocx/*.wasm".to_utf8()))
		bundletool.concat(optimizations).concat(compression)
	}

	## native.pb (files.proto): the library's folder is for arm64 phones.
	bundle_library : List(U8)
	bundle_library = Android.field(1, Android.field(1, "lib/arm64-v8a".to_utf8()).concat(Android.field(2, Android.field(1, Android.value(1, 3)))))

	## assets.pb (files.proto): the assets' folder is for every phone.
	bundle_assets : List(U8)
	bundle_assets = Android.field(1, Android.field(1, "assets/rocx".to_utf8()).concat(Android.field(2, [])))

	## Which of the keystore's keys signs, as jarsigner is told it: the one named, else the only one there is.
	alias! : Kit, Key => Try(Str, [Failed(Str)])
	alias! = |kit, key| {
		if !key.alias.is_empty() {
			return Ok(key.alias)
		}
		listed = Hosts.run!(Android.keytool(kit).args(["-J-Duser.language=en", "-list", "-v", "-keystore", key.path, "-storepass:env", "ROCX_KEY_PASS"]).env("ROCX_KEY_PASS", key.password), "keytool -list")?
		match Android.aliases(listed) {
			[one] => Ok(one)
			several => Err(Failed("ROCX_ANDROID_KEYSTORE has ${several.len().to_str()} keys, and a bundle is signed with the only one: keep the app's in a keystore of its own"))
		}
	}

	aliases : Str -> List(Str)
	aliases = |listed| Text.lines(listed).map(Text.trim).keep_if(|line| line.starts_with("Alias name:")).map(|line| Text.trim(line.drop_prefix("Alias name:")))

	## The app's release key (D-272), when it has one: `ROCX_ANDROID_KEYSTORE` (a keystore in base64)
	## and `ROCX_ANDROID_KEYSTORE_PASSWORD`, in the environment or its `.env`; else Android's debug key.
	## `use!` has it; the keystore is a file of this user's alone for as long.
	with_key! : Kit, { dir : Str, work : Str }, (Key => Try(a, [Failed(Str)])) => Try(a, [Failed(Str)])
	with_key! = |kit, of, use!| {
		keystore = Mobile.secret!(of.dir, "ROCX_ANDROID_KEYSTORE")
		if keystore.is_empty() {
			return use!({ path: Android.debug_key!(kit)?, password: "android", alias: "androiddebugkey", kind: Debug })
		}
		password = Mobile.secret!(of.dir, "ROCX_ANDROID_KEYSTORE_PASSWORD")
		if password.is_empty() {
			return Err(Failed("ROCX_ANDROID_KEYSTORE has no password: ROCX_ANDROID_KEYSTORE_PASSWORD, beside it"))
		}
		path = Fs.join([of.work, "release.keystore"])
		Fs.delete!(path)
		written = Hosts.run!(Cmd.new("sh").args(["-c", "umask 077; printf %s \"$ROCX_ANDROID_KEYSTORE\" | base64 -d > \"$1\"", "sh", path]).env("ROCX_ANDROID_KEYSTORE", keystore), "ROCX_ANDROID_KEYSTORE isn't base64: base64 -d")
		done = match written {
			Ok(_) => use!({ path, password, alias: "", kind: Release })
			Err(Failed(why)) => Err(Failed(why))
		}
		Fs.delete!(path)
		done
	}

	## Android's debug key, as Android Studio signs a debug build (D-150): the same certificate on
	## every build, so a Google Android OAuth client (its package and this SHA-1) keeps working.
	debug_key! : Kit => Try(Str, [Failed(Str)])
	debug_key! = |kit| {
		key = Android.debug_key_path!()
		if !File.exists!(key) {
			Fs.make_dirs!(Fs.dirname(key))
			_ = Hosts.run!(Android.keytool(kit).args(["-genkeypair", "-keystore", key, "-storetype", "PKCS12", "-storepass", "android", "-keypass", "android", "-alias", "androiddebugkey", "-keyalg", "RSA", "-keysize", "2048", "-validity", "10950", "-dname", "CN=Android Debug,O=Android,C=US"]), "keytool -genkeypair")?
		}
		Ok(key)
	}

	debug_key_path! : () => Str
	debug_key_path! = || Fs.join([Env.var!("HOME") ?? "", ".android", "debug.keystore"])

	## The key's SHA-1, which a Google Android OAuth client names; "" if keytool can't say.
	sha1! : Kit, Key => Str
	sha1! = |kit, key|
		match Android.keytool(kit).args(["-list", "-v", "-keystore", key.path, "-storepass:env", "ROCX_KEY_PASS"].concat(if (key.alias.is_empty()) [] else ["-alias", key.alias])).env("ROCX_KEY_PASS", key.password).output!() {
			Ok(ran) => Text.lines(ran.stdout).map(Text.trim).find_first(|line| line.starts_with("SHA1:")).map_ok(|line| Text.trim(line.drop_prefix("SHA1:"))) ?? ""
			Err(_) => ""
		}

	# ---- What is built ----

	## The app's APK at `out`, with work files in `work`: what signed it, and its SHA-1.
	apk! : Asked, { rocx : Str, roc : Str, work : Str, out : Str, named : Named, icon : Str, updates : Str, styled : Bool } => Try({ key : KeyKind, sha1 : Str }, [Failed(Str)])
	apk! = |asked, given| {
		kit = Android.kit!({ rocx: given.rocx, dir: asked.dir, styled: given.styled })?
		if asked.makes == Bundle and !File.exists!(Fs.join([kit.java_home, "bin", "jarsigner"])) {
			return Err(Failed("no jarsigner in ${kit.java_home}, which signs an app bundle: a JDK has it (JAVA_HOME says which)"))
		}
		{ client, wasm } = Android.module!(asked, { rocx: given.rocx, roc: given.roc, work: given.work, styled: given.styled })?
		half = Android.half!(kit, { google: !given.named.google.is_empty() })?
		sheet = match half.google {
			Some(part) => [part]
			None => []
		}
		halves = match Android.halves!(kit, { dir: asked.dir, work: given.work, list: { space: "dev.rocx.apphalves", name: "AppHalves" } }, half.shell)? {
			Some(part) => [part]
			None => []
		}
		own = [half.shell, half.verifier].concat(sheet).concat(halves)
		dexes = if (asked.shrink) Android.shrunk!(kit, given.work, own.map(|part| part.jar))? else Android.dexes!(own.append(half.kotlin))
		assets = Fs.join([given.work, "assets"])
		Fs.delete_all!(assets)
		styles = Native.styles!({ rocx: given.rocx, client, into: assets, styled: given.styled })?
		_ = Native.trust!(asked.trust, assets)?
		Fs.make_dirs!(Fs.join([assets, "rocx"]))
		Native.copy!(wasm, Fs.join([assets, "rocx", "app.wasm"]))?
		signed = Android.with_key!(
			kit,
			{ dir: asked.dir, work: given.work },
			|key| {
				pieces = { named: given.named, icon: given.icon, updates: given.updates, dev: Bool.False, work: given.work, host: half.host, dexes, assets: Some(assets), key, out: given.out }
				match asked.makes {
					Bundle => Android.bundle!(kit, pieces)?
					App | Update => Android.package!(kit, pieces)?
				}
				Ok({ key: key.kind, sha1: Android.sha1!(kit, key) })
			},
		)?
		match styles {
			Compiled(lines) => Native.ignored!(given.styled, lines)
			None => {}
		}
		Android.mounted!(given, wasm)
		Ok(signed)
	}

	## The app's Roc for the phone, in `work`: the browser's copy, and its module.
	module! : Asked, { rocx : Str, roc : Str, work : Str, styled : Bool } => Try({ client : Str, wasm : Str }, [Failed(Str)])
	module! = |asked, given| {
		client = Fs.join([given.work, "client"])
		wasm = Fs.join([given.work, "app.wasm"])
		if !(asked.host_only and File.exists!(wasm)) {
			Native.app!({ rocx: given.rocx, roc: given.roc, dir: asked.dir, client, stories: asked.stories, styled: given.styled })?
			Term.step!(given.styled, "app · --opt=${asked.opt}", || Native.module!({ rocx: given.rocx, roc: given.roc, opt: asked.opt, client, out: wasm }))?
		}
		Ok({ client, wasm })
	}

	## What an update brings (D-268): the app's module and its stylesheets' tables. It needs none of
	## Android's tools.
	update! : Asked, { rocx : Str, roc : Str, work : Str, styled : Bool } => Try(List(Str), [Failed(Str)])
	update! = |asked, given| {
		{ client, wasm } = Android.module!(asked, given)?
		into = Fs.join([given.work, "update"])
		Fs.delete_all!(into)
		match Native.styles!({ rocx: given.rocx, client, into, styled: given.styled })? {
			Compiled(lines) => Native.ignored!(given.styled, lines)
			None => {}
		}
		tables = Fs.join([into, "rocx"])
		Ok([wasm].concat(Fs.entries!(tables).map(|name| Fs.join([tables, name]))))
	}

	## Each part's dexes, in the parts' order (Kotlin's library may be several).
	dexes! : List(Part) => List(Str)
	dexes! = |all| {
		var $out = []
		for part in all {
			$out = $out.concat(Android.dexes_in!(part.dir))
		}
		$out
	}

	dexes_in! : Str => List(Str)
	dexes_in! = |dir| Fs.entries!(dir).keep_if(|name| name.starts_with("classes") and name.ends_with(".dex")).map(|name| Fs.join([dir, name]))

	## One dex of the parts' classes and Kotlin's library (`--shrink`: R8, cut to what is used).
	shrunk! : Kit, Str, List(Str) => Try(List(Str), [Failed(Str)])
	shrunk! = |kit, work, jars| {
		keep = Fs.join([work, "shrink.pro"])
		Native.write!(keep, "-keep class dev.rocx.google.Google { *; }\n-keep class dev.rocx.apphalves.** { *; }\n")?
		rules = Fs.join([kit.native, "android", "app", "rules.pro"])
		made = Android.part!(
			kit,
			{ into: work, name: "shrunk", files: jars.concat([rules, keep]), step: "one dex (R8)" },
			|dir| {
				_ = Hosts.run!(Android.java(kit).args(["-cp", Fs.join([kit.build_tools, "lib", "d8.jar"]), "com.android.tools.r8.R8", "--release", "--min-api", "29", "--lib", kit.android_jar, "--pg-conf", rules, "--pg-conf", keep, "--output", dir].concat(jars).append(kit.kotlin_stdlib)), "R8")?
				Ok({})
			},
		)?
		Ok(Android.dexes_in!(made.dir))
	}

	## The app's module mounted once on this Mac (native/mac), for what a phone ignores of it (tags, its
	## `style`s' CSS). Said, never a failure: the APK is made. An Apple silicon Mac's alone.
	mounted! : { rocx : Str, styled : Bool, .. }, Str => {}
	mounted! = |given, wasm| {
		if Hosts.native_target!() != Ok(Arm64Mac) {
			return {}
		}
		step = Term.begin!(given.styled, "what a phone ignores")
		ran! = || {
			match Cmd.new(Native.program!(given.rocx, Runner)?).args(["--app", wasm, "--origin", "http://127.0.0.1:9"]).merged!() {
				Ok(mounted) if mounted.code == 0 => Ok(Text.lines(mounted.output).keep_if(|line| line.contains("[Warn]")).map(|line| Text.trim(line.replace_each("[Warn]", ""))))
				Ok(mounted) => Err(Failed(Text.trim_end(mounted.output)))
				Err(CantStart(why)) => Err(Failed(why))
			}
		}
		match ran!() {
			Ok(lines) => {
				Term.done!(step)
				Native.ignored!(given.styled, lines)
			}
			Err(Failed(why)) => {
				Term.failed!(step)
				Term.warn!(given.styled, "the app is built; what a phone ignores of the app can't be said: ${why}")
			}
		}
	}

	# ---- For `rocx dev --android` ----

	## The dev client: an app's APK with no app in it, which starts each build rocx dev serves, and Kotlin's library whole, for the app's halves it loads.
	dev_client! : Str, Bool, Str => Try({}, [Failed(Str)])
	dev_client! = |rocx, styled, out| {
		kit = Android.kit!({ rocx, dir: "", styled })?
		half = Android.half!(kit, { google: Bool.False })?
		client = { id: "dev.rocx.devclient", label: "rocx dev", version: "0.1", origin: "", handoff: "/auth/app", google: "" }
		key = { path: Android.debug_key!(kit)?, password: "android", alias: "androiddebugkey", kind: Debug }
		Android.package!(kit, { named: client, icon: "", updates: "", dev: Bool.True, work: Fs.dirname(out), host: half.host, dexes: Android.dexes!([half.shell, half.verifier, half.kotlin]), assets: None, key, out })
	}

	## The app's phone halves for the dev client (D-141): its Kotlin and their list
	## (`dev.rocx.devhalves.DevHalves`), compiled against the dev client's shell into one dex at `out`,
	## which the client loads with each build.
	dev_halves! : Str, Bool, { dir : Str, work : Str, out : Str } => Try({}, [Failed(Str)])
	dev_halves! = |rocx, styled, of| {
		kit = Android.kit!({ rocx, dir: of.dir, styled })?
		shell = match kit.half {
			Built(_) => Android.shell!(kit)?
			Released => Android.released(kit.native, "shell")
		}
		match Android.halves!(kit, { dir: of.dir, work: of.work, list: { space: "dev.rocx.devhalves", name: "DevHalves" } }, shell)? {
			Some(part) => {
				partial = "${of.out}.part"
				Native.copy!(Fs.join([part.dir, "classes.dex"]), partial)?
				Native.replace!(partial, of.out)
			}
			None => Err(Failed("${of.dir}/android has no Kotlin"))
		}
	}
}

expect Android.is_id("dev.acme.app_2") and !Android.is_id("acme") and !Android.is_id("dev.2048") and !Android.is_id("dev..x") and !Android.is_id("dev.a-b")
expect Android.newest_first(["9.0.0", "36.1.0", "36.0.0", "35.0.1"]) == ["36.1.0", "36.0.0", "35.0.1", "9.0.0"]
expect Android.halves_in("package dev.acme.app\n\nobject Upload : ElementHalf(\"image-upload\") {\n}\n  object Confirm: PageHalf() {}\n// object No : PageHalf()\nobject Other : Thing()\n") == { elements: ["dev.acme.app.Upload"], pages: ["dev.acme.app.Confirm"] }
expect Android.halves_in("object Bare : PageHalf()") == { elements: [], pages: ["Bare"] }
expect Android.crate_dir("{\"manifest_path\":\"/r/other-1/Cargo.toml\"},{\"manifest_path\":\"/r/rustls-platform-verifier-android-0.2/Cargo.toml\"}", "rustls-platform-verifier-android") == Ok("/r/rustls-platform-verifier-android-0.2")
expect Android.d8_said("Warning: a.jar: an error in kotlin metadata\n  at x\njava.lang.X\nInfo: Class y has malformed kotlin.Metadata\nWarning: real\n") == "Warning: real\nd8 couldn't read Kotlin's metadata of 1 classes (a kotlinc newer than d8; only Kotlin's reflection reads it)"
# As bundletool 1.18.3 writes them for the same parts.
expect Android.bundle_config == [0x0a, 0x08, 0x12, 0x06, 0x31, 0x2e, 0x31, 0x38, 0x2e, 0x33, 0x12, 0x06, 0x12, 0x04, 0x08, 0x01, 0x10, 0x02, 0x1a, 0x14, 0x0a, 0x12, 0x61, 0x73, 0x73, 0x65, 0x74, 0x73, 0x2f, 0x72, 0x6f, 0x63, 0x78, 0x2f, 0x2a, 0x2e, 0x77, 0x61, 0x73, 0x6d]
expect Android.bundle_library == [0x0a, 0x15, 0x0a, 0x0d, 0x6c, 0x69, 0x62, 0x2f, 0x61, 0x72, 0x6d, 0x36, 0x34, 0x2d, 0x76, 0x38, 0x61, 0x12, 0x04, 0x0a, 0x02, 0x08, 0x03]
expect Android.bundle_assets == [0x0a, 0x0f, 0x0a, 0x0b, 0x61, 0x73, 0x73, 0x65, 0x74, 0x73, 0x2f, 0x72, 0x6f, 0x63, 0x78, 0x12, 0x00]
expect Android.aliases("Your keystore contains 1 entry\n\nAlias name: acme\nCreation date: x\n") == ["acme"]
