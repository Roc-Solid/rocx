# A plain parameter: `_props`.
import pf.Html

view! = |props|
	Html.element("main", [], [Html.no_hydration([Html.element("p", [], [Html.hole_of(|| Html.hole((props.text)())),]),]),])

# rocx: generated from parameter.rocx: edit that file, not this one. Line N here is line N there.
