# A component inside it is allowed, and renders once; outside it, handlers are a component's as ever.
import pf.Html


view! = |{}| Html.element("div", [], [Html.no_hydration([]), Html.element("button", [Html.on("click", go!),], [Html.text("Go"),]),])

# rocx: generated from component.rocx: edit that file, not this one. Line N here is line N there.
