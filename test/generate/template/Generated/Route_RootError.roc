import pf.Html
Route_RootError := [].{
## What a path no page has shows (404), and a page that failed (500): what happened, and the way
## home.
meta = { title: "Not here" }

view! = |{ status: status!, problem: problem! }|
	Html.element("section", [Html.attr_literal("class", "error rx-k1mukl"), Html.attr_literal("role", "alert"),], [
		Html.element("p", [Html.attr_literal("class", "code rx-k1mukl"),], [Html.hole_of(|| Html.hole(status!().to_str())),]), Html.text(" "),
		Html.element("h1", [Html.attr_literal("class", "rx-k1mukl"),], [Html.hole_of(|| Html.hole(if (status!() == 404) "There's nothing here" else "Something went wrong")),]), Html.text(" "),
		Html.element("p", [Html.attr_literal("class", "rx-k1mukl"),], [Html.branched(|| Ok(if (status!() == 404) "0" else "1"), || if (status!() == 404) Html.shown( "No page has this address." ) else Html.hole_of(|| Html.hole( problem!()))),]), Html.text(" "),
		Html.element("p", [Html.attr_literal("class", "rx-k1mukl"),], [Html.element("a", [Html.attr_literal("href", "/"), Html.attr_literal("class", "rx-k1mukl"),], [Html.text("Back home"),]),]),
	])
}

# rocx: generated from ../routes/+error.rocx: edit that file, not this one. Line N here is line N there.
