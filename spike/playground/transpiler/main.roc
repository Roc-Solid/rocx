## The transpiler (rocx-cli/Transpile.roc and the modules it imports, linked here) running in a
## browser page: a textarea of .rocx, transpiled on every keystroke by the page's own wasm.
app [main!] { pf: platform "../../../web/platform/main.roc" }

import pf.Html
import pf.Solid exposing [create_memo!, create_signal!]
import Transpile

sample = "import pf.Html\nimport pf.Solid exposing [create_signal!]\n\nPage := [].{\n\tview! = |_| {\n\t\t(count!, set_count!) = create_signal!(0.I64)\n\t\t<main>\n\t\t\t<h1>Hello, Roc Solid</h1>\n\t\t\t<button on:click={|| set_count!(count!() + 1)}>\n\t\t\t\tClicked {count!().to_str()} times\n\t\t\t</button>\n\t\t</main>\n\t}\n}\n"

main! : {} => Html
main! = |{}| {
	(source!, set_source!) = create_signal!(sample)
	roc! = create_memo!(
		|| match Transpile.transpile_module(source!(), "Page.rocx", { module_path: "Page", client: Bool.True, contexts: [], views: [], route: Bool.False, dev: Bool.True }) {
			Ok(done) => done.code
			Err(Rocx(problem)) => "Page.rocx:${problem.line.to_str()}:${problem.column.to_str()}: ${problem.reason}"
			Err(Crash(why)) => "the transpiler crashed: ${why}"
		},
	)
	Html.element(
		"main",
		[],
		[
			Html.element("textarea", [Html.attr("id", "rocx"), Html.attr("rows", "16"), Html.attr("cols", "80"), Html.attr_of("value", || Html.attr_value(source!())), Html.on_value("input", set_source!)], []),
			Html.element("p", [Html.attr("id", "chars")], [Html.hole_of(|| Html.hole(source!().count_utf8_bytes().to_str()))]),
			Html.element("pre", [Html.attr("id", "roc")], [Html.hole_of(|| Html.hole(roc!()))]),
		],
	)
}
