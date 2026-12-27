## `rocx build`'s words, read once (D-107, D-172): which build, and what it was asked, as that build
## takes it (`Release.Asked`, `Image.Asked`, `Static.Asked`), its paths from the directory rocx runs
## in; and which phone's app (`Android.Asked`, `Ios.Asked`, D-265).
##
## - `rocx build [dir]` is the release (`<dir>/dist`), `--image` the container image
##   (`<dir>/<name>.tar`), and `--static` the static copy (`<dir>/dist`); `--out PATH` says where.
## - `--android` is an Android app (`<dir>/<name>.apk`), `--ios` one for the iOS simulator
##   (`<dir>/<Name>.app`); `--origin` says the server it asks, `--no-server` that it has none.
## - What follows `--` goes to a static copy's server.
## - The words before D-107 are refused, each saying what to write: `--release <out>`, `--image
##   <file.tar>` and `<dir> --static <out>` are `--out`'s; `--client`, `--dev` and several
##   directories are `rocx generate`'s.
import Android
import Fs
import Hosts
import Image
import Ios
import Phone
import Release
import Static

BuildArgs := [].{

	## What `rocx build` was asked: the release, the image, the static copy or a phone's app.
	Asked : [Release(Release.Asked), Image(Image.Asked), Static(Static.Asked), Android(Android.Asked), Ios(Ios.Asked)]

	## The flags that say which build.
	modes : List(Str)
	modes = ["--image", "--static", "--android", "--ios"]

	## The flags both phones' builds take, and Android's alone.
	phones : List(Str)
	phones = ["--origin", "--no-server", "--id", "--label", "--trust", "--stories", "--host-only"]

	androids : List(Str)
	androids = ["--google", "--handoff", "--shrink", "--updates", "--update", "--aab"]

	## The flags that take a value, their value the next word.
	valued : List(Str)
	valued = ["--out", "--target", "--opt", "--tag", "--base", "--route", "--built", "--origin", "--label", "--trust", "--id", "--google", "--handoff", "--updates"]

	## The words after `rocx build`, read, with paths from `cwd`; `Usage` says what is wrong, and for
	## words from before D-107, what to write instead.
	read : List(Str), Str -> Try(Asked, [Usage(Str)])
	read = |args, cwd| {
		before = BuildArgs.until_dashes(args)
		dashed = before.len() < args.len()
		flags = args.drop_first(before.len() + 1)
		image = before.contains("--image")
		static = before.contains("--static")
		android = before.contains("--android")
		ios = before.contains("--ios")
		phone = android or ios
		mode = if (image) " --image" else if (static) " --static" else if (android) " --android" else if (ios) " --ios" else ""
		usage = if (image) Image.usage else if (static) Static.usage else if (android) Phone.android_usage else if (ios) Phone.ios_usage else Release.usage
		match BuildArgs.modes.keep_if(|each| before.contains(each)) {
			[one, other, ..] => return Err(Usage("rocx build: ${one} or ${other}, not both\n${usage}"))
			_ => {}
		}
		var $dirs = []
		var $out = ""
		var $target = None
		var $opt = ""
		var $tag = ""
		var $base = "/"
		var $routes = []
		var $built = None
		var $origin = Setting
		var $label = ""
		var $trust = None
		var $id = ""
		var $google = Setting
		var $handoff = "/auth/app"
		var $updates = Setting
		var $i = 0
		while $i < before.len() {
			word = before.get($i) ?? ""
			value = before.get($i + 1) ?? ""
			if (BuildArgs.phones.contains(word) and !phone) or (BuildArgs.androids.contains(word) and !android) {
				return Err(Usage("rocx build${mode}: not with ${word}\n${usage}"))
			} else if BuildArgs.modes.contains(word) or ["--shrink", "--stories", "--host-only", "--update", "--aab"].contains(word) {
				$i = $i + 1
			} else if word == "--no-server" {
				$origin = Given(NoServer)
				$i = $i + 1
			} else if word == "--release" {
				return Err(Usage("rocx build --release: a build is a release without it; where it goes is --out's: rocx build [dir] --out ${if (value.is_empty() or value.starts_with("-")) "dist" else value}"))
			} else if word == "--client" {
				return Err(Usage("rocx build --client: rocx generate [dir] --client <out> writes the browser's copy, and builds nothing"))
			} else if word == "--dev" {
				return Err(Usage("rocx build --dev: rocx build makes what is deployed; rocx generate [dir] --dev writes what rocx dev builds from, and rocx dev serves it"))
			} else if BuildArgs.valued.contains(word) {
				# An empty --google, --handoff or --updates turns it off.
				off = ["--google", "--handoff", "--updates"].contains(word) and before.get($i + 1) == Ok("")
				if (value.is_empty() and !off) or value.starts_with("-") {
					return Err(Usage("rocx build ${word}: give it a value\n${usage}"))
				}
				not_here = Err(Usage("rocx build${mode}: not with ${word}\n${usage}"))
				if word == "--out" {
					$out = value
				} else if word == "--target" {
					if static or phone {
						return not_here
					}
					found = Hosts.target_of(value)
					if image and !(found.map_ok(Hosts.is_musl) ?? Bool.False) {
						return Err(Usage("rocx build --image --target: arm64musl or x64musl (a container is Linux), not ${value}"))
					}
					match found {
						Ok(target) => {
							$target = Some(target)
						}
						Err(Unknown) => return Err(Usage("rocx build --target: one of ${Str.join_with(Hosts.all_targets.map(Hosts.target_name), ", ")}, not ${value}"))
					}
				} else if word == "--opt" {
					if static {
						return not_here
					}
					if !Release.levels.contains(value) {
						return Err(Usage("rocx build --opt: one of ${Str.join_with(Release.levels, ", ")}\n${usage}"))
					}
					$opt = value
				} else if word == "--tag" {
					if !image {
						return not_here
					}
					$tag = value
				} else if word == "--origin" {
					if !value.starts_with("http://") and !value.starts_with("https://") {
						return Err(Usage("rocx build${mode} --origin: the app's server, http:// or https://, not ${value}"))
					}
					$origin = Given(At(value.drop_suffix("/")))
				} else if word == "--label" {
					$label = value
				} else if word == "--trust" {
					$trust = Some(Fs.resolve(cwd, [value]))
				} else if word == "--id" {
					$id = value
				} else if word == "--google" {
					$google = Given(value)
				} else if word == "--handoff" {
					$handoff = value
				} else if word == "--updates" {
					$updates = Given(value)
				} else if !static {
					return not_here
				} else if word == "--base" {
					$base = value
				} else if word == "--route" {
					$routes = $routes.append(value)
				} else {
					$built = Some(Fs.resolve(cwd, [value]))
				}
				$i = $i + 2
			} else if word.starts_with("-") {
				return Err(Usage("rocx build${mode}: not with ${word}\n${usage}"))
			} else {
				$dirs = $dirs.append(word)
				$i = $i + 1
			}
		}
		match $dirs {
			[_, _, _, ..] => return Err(Usage("rocx build: one directory, the app's; rocx generate <dir>… writes several apps' code"))
			[named, other] => return Err(Usage("rocx build: one directory, the app's; where the build goes is --out's: rocx build ${named}${mode} --out ${other} (rocx generate writes several apps' code)"))
			_ => {}
		}
		if dashed and !static {
			return Err(Usage("rocx build: what follows -- goes to a static copy's server (--static)\n${usage}"))
		}
		dir = Fs.resolve(cwd, [$dirs.first() ?? "."])
		given = $out
		out = |default| if (given.is_empty()) Fs.join([dir, default]) else Fs.resolve(cwd, [given])
		if image {
			name = Image.name_of(Fs.basename(dir))
			tag = if ($tag.is_empty()) "${name}:latest" else if (Image.has_tag($tag)) $tag else "${$tag}:latest"
			Ok(Image({ dir, file: out("${name}.tar"), tag, target: $target, opt: $opt }))
		} else if static {
			if !$base.starts_with("/") or !$base.ends_with("/") {
				return Err(Usage("rocx build --base: a base begins and ends with / (/ or /docs/): ${$base}"))
			}
			match $routes.find_first(|route| !route.starts_with("/") or route.starts_with("//")) {
				Ok(route) => return Err(Usage("rocx build --route: a path of this site, from its root (/feed.xml): ${route}"))
				Err(_) => {}
			}
			Ok(Static({ dir, out: out("dist"), base: $base, routes: $routes, built: $built, flags }))
		} else if phone {
			at = if (given.is_empty()) Beside else Given(Fs.resolve(cwd, [given]))
			opt = if ($opt.is_empty()) "speed" else $opt
			stories = before.contains("--stories")
			host_only = before.contains("--host-only")
			if android {
				if before.contains("--update") and before.contains("--aab") {
					return Err(Usage("rocx build --android: --aab (an app for Google Play) or --update (an update of an installed one), not both\n${usage}"))
				}
				Ok(Android({ dir, out: at, origin: $origin, id: $id, label: $label, google: $google, handoff: $handoff, opt, shrink: before.contains("--shrink"), trust: $trust, stories, host_only, updates: $updates, makes: if (before.contains("--update")) Update else if (before.contains("--aab")) Bundle else App }))
			} else {
				Ok(Ios({ dir, out: at, origin: $origin, id: $id, label: $label, opt, trust: $trust, stories, host_only }))
			}
		} else {
			Ok(Release({ dir, out: out("dist"), target: $target, opt: $opt }))
		}
	}

	## The words before `--` (the server's options, for `--static`, come after it).
	until_dashes : List(Str) -> List(Str)
	until_dashes = |args|
		match args.find_first_index(|word| word == "--") {
			Ok(at) => args.take_first(at)
			Err(_) => args
		}
}

expect BuildArgs.read([], "/w") == Ok(Release({ dir: "/w", out: "/w/dist", target: None, opt: "" }))
expect BuildArgs.read(["app", "--target", "arm64musl", "--opt", "dev"], "/w") == Ok(Release({ dir: "/w/app", out: "/w/app/dist", target: Some(Arm64Musl), opt: "dev" }))
expect BuildArgs.read(["--out", "out"], "/w") == Ok(Release({ dir: "/w", out: "/w/out", target: None, opt: "" }))
expect BuildArgs.read(["--image"], "/w/Acme Notes") == Ok(Image({ dir: "/w/Acme Notes", file: "/w/Acme Notes/acmenotes.tar", tag: "acmenotes:latest", target: None, opt: "" }))
expect BuildArgs.read(["app", "--image", "--out", "build/app.tar", "--tag", "ghcr.io/x/app", "--target", "x64musl"], "/w") == Ok(Image({ dir: "/w/app", file: "/w/build/app.tar", tag: "ghcr.io/x/app:latest", target: Some(X64Musl), opt: "" }))
expect BuildArgs.read(["--static", "site", "--out", "site/dist", "--base", "/docs/", "--route", "/a.json", "--built", "b", "--", "--context-file", "c.txt"], "/w") == Ok(Static({ dir: "/w/site", out: "/w/site/dist", base: "/docs/", routes: ["/a.json"], built: Some("/w/b"), flags: ["--context-file", "c.txt"] }))
expect BuildArgs.read(["app", "--static"], "/w") == Ok(Static({ dir: "/w/app", out: "/w/app/dist", base: "/", routes: [], built: None, flags: [] }))
expect BuildArgs.read(["app", "--android"], "/w") == Ok(Android({ dir: "/w/app", out: Beside, origin: Setting, id: "", label: "", google: Setting, handoff: "/auth/app", opt: "speed", shrink: Bool.False, trust: None, stories: Bool.False, host_only: Bool.False, updates: Setting, makes: App }))
expect BuildArgs.read(["--android", "app", "--origin", "https://app.acme.example/", "--id", "dev.acme.app", "--label", "Acme", "--google", "", "--handoff", "", "--shrink", "--trust", "ca.pem", "--opt", "dev", "--stories", "--host-only", "--updates", "/updates", "--update", "--out", "acme.apk"], "/w") == Ok(Android({ dir: "/w/app", out: Given("/w/acme.apk"), origin: Given(At("https://app.acme.example")), id: "dev.acme.app", label: "Acme", google: Given(""), handoff: "", opt: "dev", shrink: Bool.True, trust: Some("/w/ca.pem"), stories: Bool.True, host_only: Bool.True, updates: Given("/updates"), makes: Update }))
expect BuildArgs.read(["app", "--ios", "--no-server", "--id", "dev.acme.app"], "/w") == Ok(Ios({ dir: "/w/app", out: Beside, origin: Given(NoServer), id: "dev.acme.app", label: "", opt: "speed", trust: None, stories: Bool.False, host_only: Bool.False }))
expect {
	refused = |args|
		match BuildArgs.read(args, "/w") {
			Err(Usage(said)) => said
			Ok(_) => ""
		}
	# The words before D-107, each refused with what to write.
	refused([".", "--release", "dist"]).contains("rocx build [dir] --out dist")
		and refused(["app", "--image", "build/app.tar"]).contains("rocx build app --image --out build/app.tar")
		and refused(["site", "--static", "site/dist"]).contains("rocx build site --static --out site/dist")
		and refused(["app", "--client", "out"]).contains("rocx generate [dir] --client <out>")
		and refused(["app", "--dev"]).contains("rocx generate [dir] --dev")
		and refused(["a", "b", "c"]).contains("rocx generate <dir>…")
		# And what a build can't take.
		and refused(["app", "--static", "--out"]).contains("--out: give it a value")
		and refused(["app", "--image", "--target", "arm64mac"]).contains("arm64musl or x64musl")
		and refused(["app", "--target", "windows"]).contains("not windows")
		and refused(["app", "--opt", "fast"]).contains("--opt: one of")
		and refused(["app", "--tag", "x"]).contains("not with --tag")
		and refused(["app", "--image", "--base", "/x/"]).contains("not with --base")
		and refused(["app", "--static", "--opt", "size"]).contains("not with --opt")
		and refused(["app", "--static", "--base", "docs"]).contains("a base begins and ends with /")
		and refused(["app", "--static", "--route", "x"]).contains("a path of this site")
		and refused(["app", "--", "--debug"]).contains("goes to a static copy's server")
		and refused(["app", "--image", "--static"]).contains("not both")
		and refused(["app", "--nope"]).contains("not with --nope")
		and refused(["app", "--android", "--ios"]).contains("--android or --ios, not both")
		and refused(["app", "--ios", "--google", "/x"]).contains("rocx build --ios: not with --google")
		and refused(["app", "--ios", "--update"]).contains("rocx build --ios: not with --update")
		and refused(["app", "--ios", "--aab"]).contains("rocx build --ios: not with --aab")
		and refused(["app", "--android", "--aab", "--update"]).contains("--aab (an app for Google Play) or --update")
		and refused(["app", "--android", "--target", "arm64musl"]).contains("not with --target")
		and refused(["app", "--android", "--origin", "acme.example"]).contains("http:// or https://")
		and refused(["app", "--android", "--id", ""]).contains("--id: give it a value")
		and refused(["app", "--origin", "https://acme.example"]).contains("not with --origin")
}
