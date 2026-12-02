## `rocx check --fix` (D-190): the rewrites of `Retired`'s rules made in place in the app's own `.roc`
## and `.rocx` files, each file and line changed said, before `rocx check` checks it as usual, so what
## had no rewrite is still said with its message. Only files under the app's directory are read and
## written: not under `build/`, `dist/`, `Generated/` or a directory whose name starts with a dot
## (`.rocx/`), not one rocx wrote (its last line the transpiler's marker), and not one git ignores.
import pf.Cmd
import pf.Stdout
import Build
import Fs
import Retired
import Term
import Text
import Transpile

Fix := [].{

	## The app in `dir` with what `Retired` can rewrite rewritten (`Retired.fixed`), its header
	## naming the packages the moved code imports (`Retired.fixed_header`), and each change said on
	## standard output, relative to where rocx runs: `path:line: what changed`. How many changes.
	app! : Str => Try(U64, [Failed(Str)])
	app! = |dir| {
		styled = Term.styled!()
		home = Fs.real!(dir)
		main_path = Fs.join([home, "main.roc"])
		aims = Retired.planned(Fs.read_or_empty!(main_path))
		shorthands = Build.header_names!(home)
		api = Build.renamed_api!(home)
		skip = |path| {
			last = Fs.basename(path)
			last == "build" or last == "dist" or last == Build.generated
		}
		# A link to a file elsewhere isn't the app's to change.
		var $found = []
		for path in Fs.files!(home, ".roc", skip).concat(Fs.files!(home, ".rocx", skip)) {
			if Fs.real!(path).starts_with("${home}/") {
				$found = $found.append(path)
			}
		}
		found = $found
		ignored = Fix.ignored!(home, found)
		cwd = Fs.cwd!()
		said! = |path, change| Stdout.line!("${Term.green(styled, "fixed")} ${Fs.relative(cwd, path)}:${change.line.to_str()}: ${change.said}")
		var $needs = []
		var $count = 0
		for path in found {
			code = Fs.read_or_empty!(path)
			generated = (Text.lines(Text.trim_end(code)).last() ?? "").starts_with(Transpile.marker)
			if !ignored.contains(path) and !generated {
				done = Retired.fixed(code, { rocx: path.ends_with(".rocx"), shorthands, api }, aims)
				if done.text != code {
					match Fs.write!(path, done.text) {
						Ok({}) => {}
						Err(CantWrite(why)) => return Err(Failed("can't write ${Fs.relative(cwd, path)}: ${why}"))
					}
					for change in done.changes {
						_ = said!(path, change)
					}
					$count = $count + done.changes.len()
					$needs = $needs.concat(done.needs)
				}
			}
		}
		if Fs.exists!(main_path) and !ignored.contains(main_path) {
			main = Fs.read_or_empty!(main_path)
			header = Retired.fixed_header(main, aims, Text.unique($needs))
			if header.text != main {
				match Fs.write!(main_path, header.text) {
					Ok({}) => {}
					Err(CantWrite(why)) => return Err(Failed("can't write ${Fs.relative(cwd, main_path)}: ${why}"))
				}
				for change in header.changes {
					_ = said!(main_path, change)
				}
				$count = $count + header.changes.len()
			}
		}
		Ok($count)
	}

	## Which of `paths` (under `dir`) git ignores: none where `dir` is in no repository, or git isn't
	## there.
	ignored! : Str, List(Str) => List(Str)
	ignored! = |dir, paths|
		if paths.is_empty() {
			[]
		} else {
			match Cmd.new("git").args(["-C", dir, "check-ignore", "--stdin"]).stdin(Str.join_with(paths, "\n").concat("\n")).output!() {
				Ok(ran) if ran.code == 0 => Text.lines(ran.stdout).keep_if(|line| !line.is_empty())
				_ => []
			}
		}
}
