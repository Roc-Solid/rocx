import pf.Html
Route_LinksPage := [].{
meta = { title: "Links" }

## Links to what isn't a page of the app's (D-226): an endpoint that notes each call, a file, an
## endpoint that sends the visitor to another site, and a path nothing has. The browser's root has
## no table of the app's pages, so it asks the server about each before it follows it, and nothing
## of these runs for the question.
view! = |_|
	Html.element("section", [Html.attr_literal("class", "links"),], [
		Html.element("h1", [], [Html.text("Links"),]), Html.text(" "),
		Html.element("p", [], [Html.element("a", [Html.attr_literal("class", "to-hit"), Html.attr_literal("href", "/api/hit"),], [Html.text("An endpoint"),]),]), Html.text(" "),
		Html.element("p", [], [Html.element("a", [Html.attr_literal("class", "to-file"), Html.attr_literal("href", "/plain.txt"),], [Html.text("A file"),]),]), Html.text(" "),
		Html.element("p", [], [Html.element("a", [Html.attr_literal("class", "to-away"), Html.attr_literal("href", "/away"),], [Html.text("Another site, by an endpoint"),]),]), Html.text(" "),
		Html.element("p", [], [Html.element("a", [Html.attr_literal("class", "to-nowhere"), Html.attr_literal("href", "/nowhere-at-all"),], [Html.text("Nowhere"),]),]),
	])
}

# rocx: generated from ../routes/links/+page.rocx: edit that file, not this one. Line N here is line N there.
