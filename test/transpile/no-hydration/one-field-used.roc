# Two fields, one still used: only the other.
import pf.Html

view! = |{ status: status!, problem: problem! }|
	Html.element("main", [], [
		Html.element("h1", [], [Html.hole_of(|| Html.hole(status!().to_str())),]), Html.text(" "),
		Html.no_hydration([Html.element("p", [], [Html.hole_of(|| Html.hole(problem!())),]),]),
	])

# rocx: generated from one-field-used.rocx: edit that file, not this one. Line N here is line N there.
