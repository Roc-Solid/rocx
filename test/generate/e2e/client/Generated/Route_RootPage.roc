import pf.Html
import ../Counter
import ../Marked
import ../Ui/Badge
Route_RootPage := [].{

meta = { title: "Home" }

view! = |_|
	Html.element("section", [Html.attr_literal("class", "home"),], [
		Html.element("h1", [], [Html.text("Home"),]), Html.text(" "),
		Badge.view({ text: "pure", }), Html.text(" "),
		Html.component(|| Counter.view!({ start: || 1, })), Html.text(" "),
		Html.component(|| Marked.view!({})), Html.text(" "),
		Html.no_hydration([
			
		]),
	])
}

# rocx: generated from ../routes/+page.rocx: edit that file, not this one. Line N here is line N there.
