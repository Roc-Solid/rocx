## What rocx finds wrong in an app's files, or warns about (D-255): the file, where in it when rocx
## knows, and what to do. Every check rocx makes of an app says what it finds as one: the
## transpiler's of a .rocx file, the routes' (Routes), the build's across files (Build), the
## content collections' (Content), the stories' (Stories), what an API that is gone left
## (Retired), and what the browser's copy reaches that only the server has (ServerOnly). `text` is
## the one place one is written out as text, which `rocx check`, `rocx dev` (and its overlay),
## `rocx generate` and `rocx build` print and an editor's task reads (editors/vscode's reports.js);
## `rocx lsp` gives an open .rocx file's to the editor as a diagnostic at its place.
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
	file : Problem.File,
	at : Problem.At,

	## What is wrong, and what to do about it.
	reason : Str,
}.{

	## The file: one named from the app's directory (`InApp("routes/blog/+page.rocx")`), as a check
	## that reads no files knows it, which the build places under the app (`under`) before it says
	## it; or a path, absolute or from the working directory.
	File : [InApp(Str), Path(Str)]

	## Where in its file: a line and a column there (from 1, the column in UTF-16 units, as an
	## editor counts them), a line, or the file (or folder) as a whole.
	At : [Spot({ line : U64, column : U64 }), Line(U64), Whole]

	is_eq : _

	## An error: the build fails.
	error : Problem.File, Problem.At, Str -> Problem
	error = |file, at, reason| { severity: Error, file, at, reason }

	## A warning: said, and the build goes on.
	warning : Problem.File, Problem.At, Str -> Problem
	warning = |file, at, reason| { severity: Warning, file, at, reason }

	is_error : Problem -> Bool
	is_error = |problem| problem.severity == Error

	## The problem with its file placed under the app's directory `dir`: one named from the app
	## becomes the path there; a path stays.
	under : Problem, Str -> Problem
	under = |problem, dir|
		match problem.file {
			InApp(name) => { severity: problem.severity, file: Path(Fs.resolve(dir, [name])), at: problem.at, reason: problem.reason }
			Path(_) => problem
		}

	## The problem with an absolute path named from `dir` instead (the working directory, say):
	## `../packages/jobs/routes/+page.rocx` from an app beside the packages.
	relative_to : Problem, Str -> Problem
	relative_to = |problem, dir|
		match problem.file {
			Path(path) if path.starts_with("/") => { severity: problem.severity, file: Path(Fs.relative(dir, path)), at: problem.at, reason: problem.reason }
			_ => problem
		}

	## The problem with its reason written again (`rewrite`, given the reason it has).
	reworded : Problem, (Str -> Str) -> Problem
	reworded = |problem, rewrite| { severity: problem.severity, file: problem.file, at: problem.at, reason: rewrite(problem.reason) }

	## The problems, each once, in the order they came.
	unique : List(Problem) -> List(Problem)
	unique = |problems| problems.fold([], |kept, problem| if (kept.contains(problem)) kept else kept.append(problem))

	## Where the problem is, as rocx says it: its file as the problem names it, and its line and
	## column when it has them (`routes/+page.rocx:3:5`).
	place : Problem -> Str
	place = |problem| {
		name =
			match problem.file {
				InApp(file) | Path(file) => file
			}
		match problem.at {
			Spot(spot) => "${name}:${spot.line.to_str()}:${spot.column.to_str()}"
			Line(number) => "${name}:${number.to_str()}"
			Whole => name
		}
	}

	## The problem as rocx says it: a mark (`✗`, `⚠` for a warning), its place, and why. At a
	## column, the file's `line` there follows, with a caret under the column: after the line's own
	## indent, so that a tab is as wide above the caret as under it.
	text : Problem, Str -> Str
	text = |problem, line| {
		mark =
			match problem.severity {
				Error => "✗"
				Warning => "⚠"
			}
		first = "${mark} ${Problem.place(problem)}: ${problem.reason}"
		match problem.at {
			Spot(spot) => {
				before = spot.column - 1
				indent = Text.indent(line).to_utf8()
				kept = if (indent.len() > before) before else indent.len()
				"${first}\n    ${line}\n    ${Text.cut(indent, 0, kept)}${" ".repeat(before - kept)}^"
			}
			Line(_) | Whole => first
		}
	}

	## `text`, its absolute path named from `cwd`, the working directory, with the line at a
	## column read from the file. A file named from the app, not placed yet, has no line read.
	said! : Problem, Str => Str
	said! = |problem, cwd| {
		line =
			match (problem.file, problem.at) {
				(Path(path), Spot(spot)) => Text.lines(Fs.read_or_empty!(Fs.resolve(cwd, [path]))).get(spot.line - 1) ?? ""
				_ => ""
			}
		Problem.text(Problem.relative_to(problem, cwd), line)
	}
}

expect Problem.text(Problem.error(Path("/app/routes/+page.rocx"), Spot({ line: 3, column: 5 }), "<br> has no children").relative_to("/app"), "  <br>x") == "✗ routes/+page.rocx:3:5: <br> has no children\n      <br>x\n        ^"
# Under a tab, a tab: the caret under its column however wide a terminal draws one.
expect Problem.text(Problem.error(Path("routes/+page.rocx"), Spot({ line: 3, column: 4 }), "<br> has no children"), "\t\t<br>x") == "✗ routes/+page.rocx:3:4: <br> has no children\n    \t\t<br>x\n    \t\t ^"
expect Problem.text(Problem.warning(InApp("routes/old/+middleware.roc"), Whole, "guards nothing").relative_to("/elsewhere"), "") == "⚠ routes/old/+middleware.roc: guards nothing"
# An absolute path stays absolute until it is named from a directory.
expect Problem.text(Problem.error(Path("/app/routes/a/+server.roc"), Line(12), "get! has no type"), "") == "✗ /app/routes/a/+server.roc:12: get! has no type"
expect Problem.error(Path("/pkg/routes/+page.rocx"), Whole, "x").relative_to("/app").place() == "../pkg/routes/+page.rocx"
expect Problem.under(Problem.error(InApp("routes/+page.rocx"), Whole, "x"), "/app").file == Path("/app/routes/+page.rocx")
expect Problem.under(Problem.error(Path("/pkg/routes/+page.rocx"), Whole, "x"), "/app").file == Path("/pkg/routes/+page.rocx")
expect Problem.unique([Problem.error(Path("a"), Whole, "x"), Problem.warning(Path("a"), Whole, "x"), Problem.error(Path("a"), Whole, "x")]).len() == 2
