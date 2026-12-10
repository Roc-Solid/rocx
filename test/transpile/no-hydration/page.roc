# <NoHydration>: what is inside renders on the server only, as it is anywhere else, in
# Html.no_hydration; the browser's copy has a placeholder, its children gone, every line kept, nor an
# import only they used (its line left empty); the rest is as on the server.
import pf.Html
import Ui/Code
import Ui/Counter

Page := [].{
	view! : {} => Html
	view! = |{}|
		Html.element("main", [], [
			Html.no_hydration([
				Html.element("p", [], [Html.text("Prose, "), Code.view({ code: "x", }), Html.text(", "), Html.hole_of(|| Html.hole(count!().to_str())),]), Html.text(" "),
				Html.component(|| Counter.view!({})), Html.text(" "),
				Html.element("ul", [], [
					Html.element("li", [], [Html.text("A child over lines"),]),
				]),
			]), Html.text(" "),
			Html.component(|| Counter.view!({})),
		])
}

# rocx: generated from page.rocx: edit that file, not this one. Line N here is line N there.
