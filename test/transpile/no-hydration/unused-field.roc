# A name only what is inside used is rewritten in the browser's copy where it is bound, so the
# compiler doesn't warn (D-044): a field of the view's record pattern is `params: _`.
import pf.Html

view! = |{ params: params! }|
	Html.element("main", [], [
		Html.no_hydration([Html.element("p", [], [Html.hole_of(|| Html.hole(params!().lang)),]),]),
	])

# rocx: generated from unused-field.rocx: edit that file, not this one. Line N here is line N there.
