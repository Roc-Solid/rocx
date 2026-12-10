# A route's view!, in no type's block, has the route's props: it needs no type.
import pf.Html

view! = |{ params: params! }| Html.element("p", [], [Html.hole_of(|| Html.hole(params!().lang)),])

# rocx: generated from route-view.rocx: edit that file, not this one. Line N here is line N there.
