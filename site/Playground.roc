## The docs' playground's Roc half (site/routes/playground): the component it starts with, and the
## transpiler run on what is typed, in the page's own wasm. The transpiler is rocx's own
## (rocx-cli/Transpile.roc and the modules it imports), which `rocx site prepare` copies into
## Generated/Syntax. What it makes goes to the playground element (site/static/playground-files),
## whose worker compiles it with the Roc compiler built as wasm, and whose frame runs it.
import Generated/Syntax/Transpile

Playground := [].{

	## What one edit gives: the Roc the transpiler made of App.rocx, and its scoped styles' CSS; or
	## the transpiler's problem, at its line and column of App.rocx.
	Made : Try({ roc : Str, css : Str }, { line : U64, column : U64, reason : Str })

	## The file the playground edits: a component, as the docs' examples are, whose `view!` the
	## preview runs.
	file : Str
	file = "App.rocx"

	## App.rocx, transpiled for the browser.
	transpile : Str -> Made
	transpile = |source|
		match Transpile.transpile_module(source, Playground.file, { module_path: "App", client: Bool.True, contexts: [], views: [], route: Bool.False, dev: Bool.True, release: Bool.False, files: [] }) {
			Ok(made) => Ok({ roc: made.code, css: Str.join_with(made.styles.map(|style| style.css), "\n") })
			Err(Rocx(problem)) => Err({ line: problem.line, column: problem.column, reason: problem.reason })
			Err(Crash(why)) => Err({ line: 1, column: 1, reason: "the transpiler stopped: ${why}" })
		}

	## The component the playground starts with: a signal, a derived value, a handler and a scoped
	## style.
	sample : Str
	sample =
		\\import pf.Html
		\\import pf.Solid exposing [create_signal!, create_memo!]
		\\
		\\App := [].{
		\\	view! : {} => Html
		\\	view! = |{}| {
		\\		(count!, set_count!) = create_signal!(0.I64)
		\\		doubled! = create_memo!(|| count!() * 2)
		\\		<main>
		\\			<h1>Hello, Roc Solid</h1>
		\\			<button on:click={|| set_count!(count!() + 1)}>
		\\				Clicked {count!().to_str()} times
		\\			</button>
		\\			<p>Twice that is {doubled!().to_str()}.</p>
		\\		</main>
		\\	}
		\\
		\\	<style>
		\\		main { font-family: system-ui, sans-serif; }
		\\		button { font-size: 1rem; padding: 0.4rem 0.9rem; }
		\\	</style>
		\\}
		\\
}

expect
	match Playground.transpile(Playground.sample) {
		Ok(made) => made.roc.contains("Html.element(\"button\"") and made.css.contains("button")
		Err(_) => Bool.False
	}

expect
	match Playground.transpile("App := [].{\n\tview! : {} => Html\n\tview! = |{}| <p>\n}\n") {
		Err(problem) => problem.line >= 3
		Ok(_) => Bool.False
	}
