import pf.Html
Route_RootError := [].{
meta = { title: "Not here" }

view! = |{ status: status!, problem: problem! }|
	Html.element("section", [Html.attr_literal("class", "error"),], [
		Html.element("h1", [], [Html.hole_of(|| Html.hole(status!().to_str())),]), Html.text(" "),
		Html.element("p", [Html.attr_literal("class", "problem"),], [Html.hole_of(|| Html.hole(problem!())),]),
	])
}

# rocx: generated from ../routes/+error.rocx: edit that file, not this one. Line N here is line N there.
