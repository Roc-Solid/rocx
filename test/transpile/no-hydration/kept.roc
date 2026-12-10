# What the browser's copy still uses is left as it is.
import pf.Html

view! = |{ name: name! }|
	Html.element("main", [], [Html.element("p", [], [Html.hole_of(|| Html.hole(name!())),]), Html.no_hydration([Html.element("p", [], [Html.hole_of(|| Html.hole(name!())),]),]),])

# rocx: generated from kept.rocx: edit that file, not this one. Line N here is line N there.
