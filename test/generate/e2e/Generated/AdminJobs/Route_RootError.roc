import pf.Html
import ../admin/Empty
import ../admin/Icon
import Paths
Route_RootError := [].{
## What the jobs console shows where nothing is, or where its page failed (the queue can't be read):
## why, and the way back to its front page.
view! = |{ status: status!, problem: problem! }|
	Html.element("div", [Html.attr_literal("class", "shell bare"),], [
		Html.element("main", [], [
			Html.element("header", [Html.attr_literal("class", "top"),], [
				Html.element("div", [Html.attr_literal("class", "top-title"),], [
					Html.element("p", [Html.attr_literal("class", "eyebrow"),], [Html.hole_of(|| Html.hole(if (status!() == 404) "Not here" else "Jobs")),]), Html.text(" "),
					Html.element("h1", [], [Html.hole_of(|| Html.hole(if (status!() == 404) "Nothing is here" else "The jobs console couldn't be shown")),]),
				]),
			]), Html.text(" "),
			Html.element("section", [Html.attr_literal("class", "panel"),], [
				Html.branched(|| Ok(if (status!() == 404 ) "0" else "1"), || if (status!() == 404 ) Html.hole_of(|| Html.hole({
					Html.html_of(|| Empty.view({ icon: Layers, title: "Nothing is here", line: problem!(), }))
				} )) else Html.hole_of(|| Html.hole( {
					Html.element("div", [Html.attr_literal("class", "callout tone-bad"),], [
						Icon.view({ name: Alert, }), Html.text(" "),
						Html.element("div", [], [Html.element("strong", [], [Html.hole_of(|| Html.hole("It failed (${status!().to_str()})")),]), Html.element("p", [Html.attr_literal("class", "problem"),], [Html.hole_of(|| Html.hole(problem!())),]),]),
					])
				}))), Html.text(" "),
				Html.element("div", [Html.attr_literal("class", "panel-foot"),], [Html.element("a", [Html.attr_literal("class", "btn"), Html.attr("href", Paths.root),], [Icon.view({ name: Back, }), Html.text("The jobs"),]),]),
			]),
		]),
	])
}

# rocx: generated from ../../../../../packages/admin/Jobs/routes/+error.rocx: edit that file, not this one. Line N here is line N there.
