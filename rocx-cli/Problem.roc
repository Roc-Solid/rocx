## What rocx finds wrong in an app's files, or warns about (D-255): the file, where in it when rocx
## knows, and what to do. Every check rocx makes of an app says what it finds as one: the
## transpiler's of a .rocx file, the routes' (Routes), the build's across files (Build), the
## content collections' (Content), the stories' (Stories), what an API that is gone left
## (Retired), and what the browser's copy reaches that only the server has (ServerOnly). `said!` is
## the one place one is written out as text, which `rocx check`, `rocx dev` (and its overlay),
## `rocx generate` and `rocx build` print and an editor's task reads (editors/vscode's reports.js);
## `rocx lsp` gives one to the editor as a diagnostic at its place.
##
##     ✗ routes/+page.rocx:3:5: <br> has no children or closing tag
##         <br>x</br>
##         ^
##     ✗ routes/api/tasks/+server.roc:12: get! has no type annotation, …
##     ⚠ routes/old/+middleware.roc: guards nothing: …
import Fs
import Text

Problem := {
	severity : [Error, Warning],

	## The file, as the check knows it: relative to the app's directory from a check that reads no
	## files (`routes/blog/+page.rocx`), or absolute. The build resolves it under the app (`under`).
	file : Str,

	at : Problem.At,

	## What is wrong, and what to do about it.
	reason : Str,
}.{

	## Where in its file: a line and a column there (from 1), a line, or the file (or folder) as a
	## whole.
	At : [Spot({ line : U64, column : U64 }), Line(U64), Whole]

	is_eq : _

	## An error: the build fails.
	error : Str, Problem.At, Str -> Problem
	error = |file, at, reason| { severity: Error, file, at, reason }

	## A warning: said, and the build goes on.
	warning : Str, Problem.At, Str -> Problem
	warning = |file, at, reason| { severity: Warning, file, at, reason }

	is_error : Problem -> Bool
	is_error = |problem| problem.severity == Error

	## The problem with its file resolved under `dir`: a file relative to the app's directory made
	## absolute; an absolute one stays.
	under : Problem, Str -> Problem
	under = |problem, dir| { severity: problem.severity, file: Fs.resolve(dir, [problem.file]), at: problem.at, reason: problem.reason }

	## The problem with its reason written again (`rewrite`, given the reason it has).
	reworded : Problem, (Str -> Str) -> Problem
	reworded = |problem, rewrite| { severity: problem.severity, file: problem.file, at: problem.at, reason: rewrite(problem.reason) }

	## The problems, each once, in the order they came.
	unique : List(Problem) -> List(Problem)
	unique = |problems| problems.fold([], |kept, problem| if (kept.contains(problem)) kept else kept.append(problem))

	## The problem as rocx says it: a mark (`✗`, `⚠` for a warning), its file (an absolute one
	## relative to `cwd`), its line and column when it has them, and why. At a column, the file's
	## `line` follows, with a caret under the column: after the line's own indent, so that a tab is
	## as wide above the caret as under it.
	text : Problem, Str, Str -> Str
	text = |problem, cwd, line| {
		mark =
			match problem.severity {
				Error => "✗"
				Warning => "⚠"
			}
		shown = if (problem.file.starts_with("/")) Fs.relative(cwd, problem.file) else problem.file
		match problem.at {
			Spot(spot) => {
				before = spot.column - 1
				indent = Text.indent(line).to_utf8()
				kept = if (indent.len() > before) before else indent.len()
				"${mark} ${shown}:${spot.line.to_str()}:${spot.column.to_str()}: ${problem.reason}\n    ${line}\n    ${Text.cut(indent, 0, kept)}${" ".repeat(before - kept)}^"
			}
			Line(number) => "${mark} ${shown}:${number.to_str()}: ${problem.reason}"
			Whole => "${mark} ${shown}: ${problem.reason}"
		}
	}

	## `text`, with the line at a column read from the file (from `cwd`, for a relative one).
	said! : Problem, Str => Str
	said! = |problem, cwd| {
		line =
			match problem.at {
				Spot(spot) => Text.lines(Fs.read_or_empty!(Fs.resolve(cwd, [problem.file]))).get(spot.line - 1) ?? ""
				_ => ""
			}
		Problem.text(problem, cwd, line)
	}
}

expect Problem.text(Problem.error("/app/routes/+page.rocx", Spot({ line: 3, column: 5 }), "<br> has no children"), "/app", "  <br>x") == "✗ routes/+page.rocx:3:5: <br> has no children\n      <br>x\n        ^"
# Under a tab, a tab: the caret under its column however wide a terminal draws one.
expect Problem.text(Problem.error("/app/routes/+page.rocx", Spot({ line: 3, column: 4 }), "<br> has no children"), "/app", "\t\t<br>x") == "✗ routes/+page.rocx:3:4: <br> has no children\n    \t\t<br>x\n    \t\t ^"
expect Problem.text(Problem.warning("routes/old/+middleware.roc", Whole, "guards nothing"), "/elsewhere", "") == "⚠ routes/old/+middleware.roc: guards nothing"
expect Problem.text(Problem.error("/app/routes/a/+server.roc", Line(12), "get! has no type"), "/", "") == "✗ app/routes/a/+server.roc:12: get! has no type"
expect Problem.under(Problem.error("routes/+page.rocx", Whole, "x"), "/app").file == "/app/routes/+page.rocx"
expect Problem.under(Problem.error("/pkg/routes/+page.rocx", Whole, "x"), "/app").file == "/pkg/routes/+page.rocx"
expect Problem.unique([Problem.error("a", Whole, "x"), Problem.warning("a", Whole, "x"), Problem.error("a", Whole, "x")]).len() == 2
