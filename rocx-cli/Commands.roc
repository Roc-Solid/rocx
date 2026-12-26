## `rocx check`: a command's reports pointed into .rocx files, and the app's hand-written Roc
## refused where it calls `Html.source_text`.
import pf.Cmd
import pf.Stdout
import pf.Stderr
import Fs
import Problem
import RocLex
import Text
import Remap

Commands := [].{

	## `rocx check -- <command>`: runs the command (`roc check app/main.roc`) with its reports pointed
	## into .rocx files (Remap): what it printed, its output then its errors, and its exit code.
	check! : List(Str) => I32
	check! = |command| {
		match command {
			[] => {
				_ = Stderr.line!("usage: rocx check -- <command> [args…]")
				2
			}
			[program, .. as rest] => {
				match Commands.checked!(program, rest) {
					Ok(ran) => {
						said = ran.said
						_ = Stdout.write!(if (said.is_empty() or said.ends_with("\n")) said else said.concat("\n"))
						ran.code
					}
					Err(CantStart(why)) => {
						_ = Stderr.line!("✗ rocx check: ${why}")
						1
					}
				}
			}
		}
	}

	## `check!`'s run, saying nothing: the command's exit code, and what it printed (its output, then
	## its errors) with its reports pointed into .rocx files. For a step that is silent unless it
	## fails (`rocx check --sql` building the app's server).
	checked! : Str, List(Str) => Try({ code : I32, said : Str }, [CantStart(Str)])
	checked! = |program, rest|
		match Cmd.new(program).args(rest).env("NO_COLOR", "1").output!() {
			Ok(output) => Ok({ code: output.code, said: Remap.remap!(output.stdout.concat(output.stderr)) })
			Err(CantStart(why)) => Err(CantStart(why))
		}

	## Whether rocx wrote the file: its last line is the marker (a file that only mentions it, in a
	## string, isn't).
	is_generated : Str -> Bool
	is_generated = |text| (Remap.trim_end(text).split_on("\n").last() ?? "").starts_with(Remap.marker)

	## Whether code calls `Html.source_text` (`/\bHtml\.source_text\b/`).
	calls_source_text : Str -> Bool
	calls_source_text = |code| {
		bytes = code.to_utf8()
		needle = "Html.source_text".to_utf8()
		var $from = 0
		while $from < bytes.len() {
			match Text.index_of(bytes, needle, $from) {
				Ok(at) => {
					before = at == 0 or !Text.is_word(Text.at(bytes, at - 1))
					after = at + needle.len() >= bytes.len() or !Text.is_word(Text.at(bytes, at + needle.len()))
					if before and after {
						return Bool.True
					}
					$from = at + 1
				}
				Err(_) => return Bool.False
			}
		}
		Bool.False
	}

	## A call of `Html.source_text` at `path`'s `line`, as a problem there.
	source_text_problem : Str, U64 -> Problem
	source_text_problem = |path, line| Problem.error(Path(path), Line(line), "Html.source_text puts text in a page as markup; only rocx may write it")

	## Where the hand-written .roc files under the app's `dir` call `Html.source_text`, which puts
	## text in a page as markup and only rocx may write (a call, not a mention: comments, `\\` lines
	## and string literals don't count): a problem at each file and line. What rocx wrote (a file
	## that ends with its marker, Generated/, the app's build/ and dist/) and folders starting with a
	## dot (an app's `.rocx` link) are passed over.
	source_texts! : Str => List(Problem)
	source_texts! = |dir| {
		skip = |path| path == Fs.join([dir, "build"]) or path == Fs.join([dir, "dist"]) or Fs.basename(path) == "Generated"
		var $found = []
		for path in Fs.files!(dir, ".roc", skip) {
			text = Fs.read_or_empty!(path)
			if !Commands.is_generated(text) {
				code = Str.from_utf8_lossy(RocLex.blank(text.to_utf8(), []))
				for numbered in code.split_on("\n").map_with_index(|line, i| { line, n: i + 1 }) {
					if Commands.calls_source_text(numbered.line) {
						$found = $found.append(Commands.source_text_problem(path, numbered.n))
					}
				}
			}
		}
		$found
	}
}

expect Problem.text(Commands.source_text_problem("/app/Sneaky.roc", 1), "") == "✗ /app/Sneaky.roc:1: Html.source_text puts text in a page as markup; only rocx may write it"
expect Commands.calls_source_text(code_alone("x = Html.source_text(\"<script>\")"))
expect !Commands.calls_source_text(code_alone("x = \"calls Html.source_text(…)\" # Html.source_text"))
expect !Commands.calls_source_text(code_alone("\t\\\\ Html.source_text"))
expect !Commands.calls_source_text(code_alone("x = Html.source_texts(y)"))

# A line's code, as `source_texts!` looks at it.
code_alone : Str -> Str
code_alone = |line| Str.from_utf8_lossy(RocLex.blank(line.to_utf8(), []))
