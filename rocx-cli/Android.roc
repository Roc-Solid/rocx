## An app built for Android (`rocx build --android`, D-063, D-265), and the dev client and the app's
## phone halves for `rocx dev --android`: native views, no JavaScript, no WebView, no Gradle.
##
## 1. The app's browser copy (`rocx generate --client`), whose main.roc is the app on web/platform.
## 2. Its Roc for the phone: the arm64musl target, the app alone as an archive (Roc has no Android
##    target; its static Linux objects for arm64 are Android's ELF too).
## 3. The host for Android (native/android with native/core), a Rust static library.
## 4. One library, lib/arm64-v8a/libapp.so: the two linked by the NDK's clang, exporting only JNI.
## 5. The Kotlin, as dex parts (D-150): the shell (native/android/app), Kotlin's library, the
##    certificate check's Kotlin half (rustls-platform-verifier's, D-165), Google's account sheet
##    (native/android/google, for an app that asks for it), and the app's phone halves of its custom
##    elements and page scripts (the Kotlin in its android/ folder, D-139, D-141). All but the app's
##    are made once (kotlinc, d8) and kept in native/android/build/parts/ by a hash of what they are
##    made of; the app's are compiled alone, against the shell's classes, when they changed. Each part
##    is a dex of the APK's. `--shrink` makes one of them all (R8), for an APK to ship.
## 6. The app's stylesheet compiled (D-156), and `--trust`'s certificates (D-165): assets/rocx/.
## 7. The APK: aapt2, the dexes and the library, zipalign, apksigner with Android's debug key
##    (~/.android/debug.keystore, made as Android Studio makes it if there is none), so the signing
##    certificate is the same on every build and in every checkout (what a Google Android OAuth
##    client names, with the package).
## 8. On an Apple silicon Mac, the app mounted once by native/mac, which says what a phone ignores.
##
## Its tools: the Android SDK ($ANDROID_HOME, else ~/Library/Android/sdk: build-tools,
## platforms/android-36), the NDK ($ANDROID_NDK, else the clone's .tools/android-ndk from Nix, else the
## SDK's ndk/), Java ($JAVA_HOME, else Android Studio's), kotlinc ($KOTLINC, else Android Studio's),
## and Rust (its Android target added when missing).
import pf.Cmd
import pf.Env
import pf.File
import Fs
import Hosts
import Native
import Term
import Text

Android := [].{

	## What `rocx build --android` was asked (`BuildArgs.read`), over the app's own settings
	## (`settings`). Paths are absolute; `id` and `label` are "" and `out` `Beside` (`<dir>/<name>.apk`)
	## when not given; `google` and `handoff` are paths of the server's, "" for none. `host_only`
	## keeps the app's Roc as last built.
	Asked : { dir : Str, out : [Given(Str), Beside], origin : Native.Origin, id : Str, label : Str, google : [Given(Str), Setting], handoff : Str, opt : Str, shrink : Bool, trust : [Some(Str), None], stories : Bool, host_only : Bool }

	## What an APK is known by and told: its application id, its label, its server, and the server's
	## paths for signing in through a browser tab (D-144) and with Google (D-150).
	Named : { id : Str, label : Str, origin : Str, handoff : Str, google : Str }

	triple : Str
	triple = "aarch64-linux-android"

	# ---- The app's settings ----

	## The app's names, from what was asked, else its android/app.properties (`properties`, D-150:
	## `id`, `label`, `google`), else its folder's name.
	named : Asked, Str, Str -> Try(Named, [Failed(Str)])
	named = |asked, folder, properties| {
		first = |given, key, default| if (!given.is_empty()) given else (Android.setting(properties, key) ?? default)
		id = first(asked.id, "id", "dev.rocx.example.${Native.plain(folder)}")
		if !Android.is_id(id) {
			return Err(Failed("\"${id}\" isn't an application id (two or more names, dots between: dev.acme.app): --id says it, or `id` in the app's android/app.properties"))
		}
		google = match asked.google {
			Given(path) => path
			Setting => Android.setting(properties, "google") ?? ""
		}
		Ok({ id, label: first(asked.label, "label", folder), origin: Native.origin_said(asked.origin), handoff: asked.handoff, google })
	}

	## A `name=value` line's value in app.properties, the last if there are several; spaces around
	## either don't count, and an empty value is none.
	setting : Str, Str -> Try(Str, [NotFound])
	setting = |properties, key|
		Text.lines(properties).fold(
			Err(NotFound),
			|found, line| {
				(name, value) = match line.split_on("=") {
					[before, .. as after] if !after.is_empty() => (Text.trim(before), Text.trim(Str.join_with(after, "=")))
					_ => ("", "")
				}
				if (name == key and !value.is_empty()) Ok(value) else found
			},
		)

	## Two or more names with dots between, each a letter, then letters, digits and `_`.
	is_id : Str -> Bool
	is_id = |id| {
		names = id.split_on(".")
		names.len() >= 2 and names.all(|name| Text.is_letter(Text.at(name.to_utf8(), 0)) and Text.all_of(name, Text.is_word))
	}

	# ---- Tools ----

	## The Android SDK's folder.
	sdk! : () => Str
	sdk! = ||
		match Env.var!("ANDROID_HOME") {
			Ok(given) => given
			Err(NotFound) => Fs.join([Env.var!("HOME") ?? "", "Library", "Android", "sdk"])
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
			Err(_) => Err(Failed("no Android build-tools in ${sdk} (set ANDROID_HOME, or see native/README.md, Setting up)"))
		}
	}

	## What the Kotlin and the APK are made with.
	Kit : { rocx : Str, native : Str, build_tools : Str, android_jar : Str, java_home : Str, kotlinc : Str, kotlin_stdlib : Str, styled : Bool }

	kit! : Str, Bool => Try(Kit, [Failed(Str)])
	kit! = |rocx, styled| {
		native = Native.dir!(rocx)?
		sdk = Android.sdk!()
		see = "see native/README.md, Setting up"
		build_tools = Android.build_tools!()?
		android_jar = Fs.join([sdk, "platforms", "android-36", "android.jar"])
		studio = Fs.join(["/Applications", "Android Studio.app", "Contents"])
		java_home = Env.var!("JAVA_HOME") ?? Fs.join([studio, "jbr", "Contents", "Home"])
		kotlinc = Env.var!("KOTLINC") ?? Fs.join([studio, "plugins", "Kotlin", "kotlinc", "bin", "kotlinc"])
		kotlin_stdlib = Fs.join([Fs.dirname(Fs.dirname(kotlinc)), "lib", "kotlin-stdlib.jar"])
		for need in [
			{ path: android_jar, what: "no Android platform 36 (platforms/android-36) in ${sdk}: ${see}" },
			{ path: Fs.join([java_home, "bin", "java"]), what: "no Java in ${java_home}: set JAVA_HOME, or install Android Studio" },
			{ path: kotlinc, what: "no Kotlin compiler at ${kotlinc}: set KOTLINC, or install Android Studio" },
			{ path: kotlin_stdlib, what: "no kotlin-stdlib.jar at ${kotlin_stdlib}, beside KOTLINC's bin/" },
		] {
			if !File.exists!(need.path) {
				return Err(Failed(need.what))
			}
		}
		Ok({ rocx, native, build_tools, android_jar, java_home, kotlinc, kotlin_stdlib, styled })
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

	## Kotlin sources to a jar, against `classpath`.
	kotlin_jar! : Kit, Str, List(Str), List(Str) => Try({}, [Failed(Str)])
	kotlin_jar! = |kit, jar, classpath, sources| {
		command = Cmd.new(kit.kotlinc).args(["-nowarn", "-no-reflect", "-jvm-target", "1.8", "-classpath", Str.join_with(classpath, ":"), "-d", jar].concat(sources)).env("JAVA_HOME", kit.java_home)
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

	# ---- The host and the library ----

	## `crate` (native/android's host, or native/android-dev's) for Android: its folder of builds.
	host! : Kit, Str, Str, Native.Rust => Try(Str, [Failed(Str)])
	host! = |kit, bin, crate, rust| {
		cargo = Native.with_rust(Cmd.new("cargo").args(["build", "--release", "--target", Android.triple, "-p", crate]).cwd(kit.native), rust)
			.env("CC_aarch64_linux_android", Android.clang(bin))
			.env("AR_aarch64_linux_android", Fs.join([bin, "llvm-ar"]))
			.env("CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER", Android.clang(bin))
		_ = Term.step!(kit.styled, "Android host", || Hosts.run!(cargo, "cargo build (${crate})"))?
		Ok(Fs.join([kit.native, "target", Android.triple, "release"]))
	}

	## What the shell calls in the host by JNI, kept though nothing else names it.
	jni : List(Str)
	jni = ["JNI_OnLoad"].concat(["start", "send", "viewport", "back", "files", "ask", "fetch", "tick", "key"].map(|name| "Java_dev_rocx_phone_Rocx_${name}"))

	## The host and the app's Roc linked into one library at `out`, exporting only JNI's functions.
	link! : Kit, Str, { host : Str, archive : Str, work : Str, out : Str } => Try({}, [Failed(Str)])
	link! = |kit, bin, asked| {
		exports = Fs.join([asked.work, "exports.map"])
		Native.write!(exports, "{ global: JNI_OnLoad; Java_dev_rocx_phone_*; local: *; };\n")?
		command = Cmd.new(Android.clang(bin)).args(
			["-shared", "-o", asked.out]
				.concat(Android.jni.map(|name| "-Wl,--undefined=${name}"))
				.concat([asked.host, asked.archive, "-llog", "-landroid", "-ldl", "-lm", "-Wl,--gc-sections", "-Wl,--version-script=${exports}", "-Wl,-z,max-page-size=16384", "-Wl,--no-undefined", "-Wl,--build-id=none", "-s"]),
		)
		_ = Term.step!(kit.styled, "libapp.so", || Hosts.run!(command, "the NDK's clang"))?
		Ok({})
	}

	# ---- The APK ----

	## The manifest's intent filter by which rocx dev's page opens the dev client
	## (`rocx-dev://connect?origin=…`, `rocx dev --android --lan`).
	dev_link : Str
	dev_link = "<intent-filter><action android:name=\"android.intent.action.VIEW\" /><category android:name=\"android.intent.category.DEFAULT\" /><category android:name=\"android.intent.category.BROWSABLE\" /><data android:scheme=\"rocx-dev\" android:host=\"connect\" /></intent-filter>"

	## The APK at `out`, of the library and the dexes: aapt2, zip, zipalign, apksigner.
	package! : Kit, { named : Named, dev : Bool, work : Str, library : { from : Str, name : Str }, dexes : List(Str), assets : [Some(Str), None], out : Str } => Try({}, [Failed(Str)])
	package! = |kit, apk|
		Term.step!(
			kit.styled,
			"APK, signed",
			|| {
				stage = Fs.join([apk.work, "stage"])
				lib = Fs.join(["lib", "arm64-v8a", apk.library.name])
				Fs.delete_all!(stage)
				Fs.make_dirs!(Fs.dirname(Fs.join([stage, lib])))
				Native.copy!(apk.library.from, Fs.join([stage, lib]))?
				names = apk.dexes.map_with_index(|_, i| if (i == 0) "classes.dex" else "classes${(i + 1).to_str()}.dex")
				for each in apk.dexes.map_with_index(|from, i| { from, i }) {
					Native.copy!(each.from, Fs.join([stage, names.get(each.i) ?? ""]))?
				}
				manifest = Fs.join([apk.work, "AndroidManifest.xml"])
				template = Fs.read_or_empty!(Fs.join([kit.native, "android", "app", "AndroidManifest.xml"]))
				filled = Native.filled(
					template,
					[
						{ name: "PACKAGE", value: apk.named.id },
						{ name: "LABEL", value: apk.named.label },
						{ name: "ORIGIN", value: apk.named.origin },
						{ name: "HANDOFF", value: apk.named.handoff },
						{ name: "GOOGLE", value: apk.named.google },
					],
				)
				Native.write!(manifest, filled.replace_each("@DEV_LINK@", if (apk.dev) Android.dev_link else ""))?
				tool = |name| Fs.join([kit.build_tools, name])
				base = Fs.join([apk.work, "base.apk"])
				aligned = Fs.join([apk.work, "aligned.apk"])
				signed = Fs.join([apk.work, "signed.apk"])
				Fs.delete!(base)
				assets = match apk.assets {
					Some(dir) => ["-A", dir]
					None => []
				}
				_ = Hosts.run!(Cmd.new(tool("aapt2")).args(["link", "-o", base, "-I", kit.android_jar, "--manifest", manifest].concat(assets)), "aapt2 link")?
				_ = Hosts.run!(Cmd.new("zip").args(["-q", "-D", base].concat(names)).cwd(stage), "zip (the dexes)")?
				# Stored, not compressed: Android maps it from the APK (extractNativeLibs="false").
				_ = Hosts.run!(Cmd.new("zip").args(["-q", "-D", "-0", base, lib]).cwd(stage), "zip (the library)")?
				_ = Hosts.run!(Cmd.new(tool("zipalign")).args(["-f", "-P", "16", "4", base, aligned]), "zipalign")?
				key = Android.debug_key!(kit)?
				_ = Hosts.run!(Android.java(kit).args(["--enable-native-access=ALL-UNNAMED", "-jar", Fs.join([kit.build_tools, "lib", "apksigner.jar"]), "sign", "--ks", key, "--ks-pass", "pass:android", "--key-pass", "pass:android", "--ks-key-alias", "androiddebugkey", "--out", signed, aligned]), "apksigner")?
				for made in [base, aligned, "${signed}.idsig"] {
					Fs.delete!(made)
				}
				Native.replace!(signed, apk.out)
			},
		)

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

	## The debug key's SHA-1, which a Google Android OAuth client names; "" if keytool can't say.
	sha1! : Kit => Str
	sha1! = |kit|
		match Android.keytool(kit).args(["-list", "-v", "-keystore", Android.debug_key_path!(), "-storepass", "android", "-alias", "androiddebugkey"]).output!() {
			Ok(ran) => Text.lines(ran.stdout).map(Text.trim).find_first(|line| line.starts_with("SHA1:")).map_ok(|line| Text.trim(line.drop_prefix("SHA1:"))) ?? ""
			Err(_) => ""
		}

	# ---- What is built ----

	## The app's APK at `out`, with work files in `work`: the debug key's SHA-1.
	apk! : Asked, { rocx : Str, roc : Str, work : Str, out : Str, named : Named, styled : Bool } => Try({ sha1 : Str }, [Failed(Str)])
	apk! = |asked, given| {
		kit = Android.kit!(given.rocx, given.styled)?
		bin = Android.ndk!(given.rocx)?
		rust = Native.rust!(given.rocx, Android.triple)?
		client = Fs.join([given.work, "client"])
		archive = Fs.join([given.work, "libapp-roc.a"])
		kept = asked.host_only and File.exists!(archive)
		if !kept {
			Native.app!({ rocx: given.rocx, roc: given.roc, dir: asked.dir, client, stories: asked.stories, styled: given.styled })?
			Term.step!(given.styled, "app · --opt=${asked.opt}", || Native.archive!({ roc: given.roc, target: Arm64Musl, opt: asked.opt, client, archive, quietly: Bool.False }))?
		}
		builds = Android.host!(kit, bin, "rocx-android", rust)?
		library = Fs.join([given.work, "libapp.so"])
		Android.link!(kit, bin, { host: Fs.join([builds, "librocx_android.a"]), archive, work: given.work, out: library })?
		shell = Android.shell!(kit)?
		kotlin = Android.kotlin!(kit)?
		verifier = Android.verifier!(kit, rust)?
		sheet = if (given.named.google.is_empty()) [] else [Android.google!(kit, shell)?]
		halves = match Android.halves!(kit, { dir: asked.dir, work: given.work, list: { space: "dev.rocx.apphalves", name: "AppHalves" } }, shell)? {
			Some(part) => [part]
			None => []
		}
		own = [shell, verifier].concat(sheet).concat(halves)
		dexes = if (asked.shrink) Android.shrunk!(kit, given.work, own.map(|part| part.jar))? else Android.dexes!(own.append(kotlin))
		assets = Fs.join([given.work, "assets"])
		Fs.delete_all!(assets)
		styles = Native.styles!({ rocx: given.rocx, client, into: assets, styled: given.styled })?
		trusts = Native.trust!(asked.trust, assets)?
		Android.package!(kit, { named: given.named, dev: Bool.False, work: given.work, library: { from: library, name: "libapp.so" }, dexes, assets: if (styles != None or trusts) Some(assets) else None, out: given.out })?
		match styles {
			Compiled(lines) => Native.ignored!(given.styled, lines)
			None => {}
		}
		Android.mounted!(asked, given, client, kept)
		Ok({ sha1: Android.sha1!(kit) })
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

	## The app mounted once on this Mac (native/mac), built as the APK's is, for what a phone ignores
	## of it (tags, its `style`s' CSS). Said, never a failure: the APK is made. An Apple silicon Mac's
	## alone.
	mounted! : Asked, { rocx : Str, roc : Str, work : Str, out : Str, named : Named, styled : Bool }, Str, Bool => {}
	mounted! = |asked, given, client, kept| {
		if Hosts.native_target!() != Ok(Arm64Mac) {
			return {}
		}
		archive = Fs.join([given.work, "libapp-mac.a"])
		native = Fs.join([given.rocx, "native"])
		step = Term.begin!(given.styled, "what a phone ignores")
		ran! = || {
			if !(kept and File.exists!(archive)) {
				Native.archive!({ roc: given.roc, target: Arm64Mac, opt: asked.opt, client, archive, quietly: Bool.True })?
			}
			_ = Hosts.run!(Hosts.rust_env!(Cmd.new("cargo").args(["build", "-q", "-p", "rocx-native-mac"]).cwd(native).env("ROCX_APP_ARCHIVE", archive), given.rocx, Bool.False), "cargo build (rocx-native-mac)")?
			match Cmd.new(Fs.join([native, "target", "debug", "rocx-native-mac"])).args(["--origin", "http://127.0.0.1:9"]).merged!() {
				Ok(mounted) => Ok(Text.lines(mounted.output).keep_if(|line| line.contains("[Warn]")).map(|line| Text.trim(line.replace_each("[Warn]", ""))))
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
				Term.warn!(given.styled, "the APK is built; what a phone ignores of the app can't be said: ${why}")
			}
		}
	}

	# ---- For `rocx dev --android` ----

	## The dev client (native/android-dev): no app in it, but the host as libhost.so, which loads each
	## build of an app rocx dev serves, and Kotlin's library whole, for the app's halves it loads.
	dev_client! : Str, Bool, Str => Try({}, [Failed(Str)])
	dev_client! = |rocx, styled, out| {
		kit = Android.kit!(rocx, styled)?
		bin = Android.ndk!(rocx)?
		rust = Native.rust!(rocx, Android.triple)?
		builds = Android.host!(kit, bin, "rocx-android-dev", rust)?
		shell = Android.shell!(kit)?
		kotlin = Android.kotlin!(kit)?
		verifier = Android.verifier!(kit, rust)?
		client = { id: "dev.rocx.devclient", label: "rocx dev", origin: "", handoff: "/auth/app", google: "" }
		Android.package!(kit, { named: client, dev: Bool.True, work: Fs.dirname(out), library: { from: Fs.join([builds, "libhost.so"]), name: "libhost.so" }, dexes: Android.dexes!([shell, verifier, kotlin]), assets: None, out })
	}

	## The app's phone halves for the dev client (D-141): its Kotlin and their list
	## (`dev.rocx.devhalves.DevHalves`), compiled against the dev client's shell into one dex at `out`,
	## which the client loads with each build.
	dev_halves! : Str, Bool, { dir : Str, work : Str, out : Str } => Try({}, [Failed(Str)])
	dev_halves! = |rocx, styled, of| {
		kit = Android.kit!(rocx, styled)?
		shell = Android.shell!(kit)?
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

expect Android.setting("# ids\nid = dev.acme.app \nlabel=A = B\ngoogle=\n", "id") == Ok("dev.acme.app")
expect Android.setting("label=A = B\nlabel=C", "label") == Ok("C") and Android.setting("label=A = B", "label") == Ok("A = B")
expect Android.setting("#id=x\ngoogle=\n", "google") == Err(NotFound) and Android.setting("#id=x", "id") == Err(NotFound)
expect Android.is_id("dev.acme.app_2") and !Android.is_id("acme") and !Android.is_id("dev.2048") and !Android.is_id("dev..x") and !Android.is_id("dev.a-b")
expect Android.newest_first(["9.0.0", "36.1.0", "36.0.0", "35.0.1"]) == ["36.1.0", "36.0.0", "35.0.1", "9.0.0"]
expect Android.halves_in("package dev.acme.app\n\nobject Upload : ElementHalf(\"image-upload\") {\n}\n  object Confirm: PageHalf() {}\n// object No : PageHalf()\nobject Other : Thing()\n") == { elements: ["dev.acme.app.Upload"], pages: ["dev.acme.app.Confirm"] }
expect Android.halves_in("object Bare : PageHalf()") == { elements: [], pages: ["Bare"] }
expect Android.crate_dir("{\"manifest_path\":\"/r/other-1/Cargo.toml\"},{\"manifest_path\":\"/r/rustls-platform-verifier-android-0.2/Cargo.toml\"}", "rustls-platform-verifier-android") == Ok("/r/rustls-platform-verifier-android-0.2")
expect Android.d8_said("Warning: a.jar: an error in kotlin metadata\n  at x\njava.lang.X\nInfo: Class y has malformed kotlin.Metadata\nWarning: real\n") == "Warning: real\nd8 couldn't read Kotlin's metadata of 1 classes (a kotlinc newer than d8; only Kotlin's reflection reads it)"
