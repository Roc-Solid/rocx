## `rocx build`'s words, read once (D-107, D-172): which build, and what it was asked, as that build
## takes it (`Release.Asked`, `Image.Asked`, `Static.Asked`), its paths from the directory rocx runs
## in.
##
## - `rocx build [dir]` is the release (`<dir>/dist`), `--image` the container image
##   (`<dir>/<name>.tar`), and `--static` the static copy (`<dir>/dist`); `--out PATH` says where.
## - What follows `--` goes to a static copy's server.
## - The words before D-107 are refused, each saying what to write: `--release <out>`, `--image
##   <file.tar>` and `<dir> --static <out>` are `--out`'s; `--client`, `--dev` and several
##   directories are `rocx generate`'s.
import Fs
import Hosts
import Image
import Release
import Static

BuildArgs := [].{

	## What `rocx build` was asked: the release, the image or the static copy.
	Asked : [Release(Release.Asked), Image(Image.Asked), Static(Static.Asked)]

	## The flags that take a value, their value the next word.
	valued : List(Str)
	valued = ["--out", "--target", "--opt", "--tag", "--base", "--route", "--built"]

	## The words after `rocx build`, read, with paths from `cwd`; `Usage` says what is wrong, and for
	## words from before D-107, what to write instead.
	read : List(Str), Str -> Try(Asked, [Usage(Str)])
	read = |args, cwd| {
		before = BuildArgs.until_dashes(args)
		dashed = before.len() < args.len()
		flags = args.drop_first(before.len() + 1)
		image = before.contains("--image")
		static = before.contains("--static")
		mode = if (image) " --image" else if (static) " --static" else ""
		usage = if (image) Image.usage else if (static) Static.usage else Release.usage
		if image and static {
			return Err(Usage("rocx build: --image or --static, not both\n${usage}"))
		}
		var $dirs = []
		var $out = ""
		var $target = None
		var $opt = ""
		var $tag = ""
		var $base = "/"
		var $routes = []
		var $built = None
		var $i = 0
		while $i < before.len() {
			word = before.get($i) ?? ""
			value = before.get($i + 1) ?? ""
			if word == "--image" or word == "--static" {
				$i = $i + 1
			} else if word == "--release" {
				return Err(Usage("rocx build --release: a build is a release without it; where it goes is --out's: rocx build [dir] --out ${if (value.is_empty() or value.starts_with("-")) "dist" else value}"))
			} else if word == "--client" {
				return Err(Usage("rocx build --client: rocx generate [dir] --client <out> writes the browser's copy, and builds nothing"))
			} else if word == "--dev" {
				return Err(Usage("rocx build --dev: rocx build makes what is deployed; rocx generate [dir] --dev writes what rocx dev builds from, and rocx dev serves it"))
			} else if BuildArgs.valued.contains(word) {
				if value.is_empty() or value.starts_with("-") {
					return Err(Usage("rocx build ${word}: give it a value\n${usage}"))
				}
				not_here = Err(Usage("rocx build${mode}: not with ${word}\n${usage}"))
				if word == "--out" {
					$out = value
				} else if word == "--target" {
					if static {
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
}
