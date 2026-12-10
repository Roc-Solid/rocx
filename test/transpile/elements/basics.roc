# Elements, attributes, text and holes: each element an Html.element (a void one Html.void), each
# attribute an Html call, a hole Html.shown, a list hole Html.join.
link = Html.element("a", [Html.attr("href", target), Html.attr_literal("title", "Hi"),], [Html.shown(caption),])
flags = Html.element("div", [Html.class_if("on", a), Html.attr("hidden", b), Html.attr("required", Bool.True),], [])
holes = Html.element("p", [], [Html.shown(pill), Html.text(" "), Html.join(rows),])
void = Html.void("br", [])
empty = Html.element("div", [], [])
doctype = Html.doctype()
fragment = Html.join([Html.element("b", [], [Html.text("a"),]),])
document = Html.join([Html.doctype(), Html.element("html", [], [Html.element("body", [], [Html.hole_of(|| Html.hole(n!())),]),]),])
# The empty fragment: nothing, as Html.empty() is.
nothing = Html.join([])

# rocx: generated from basics.rocx: edit that file, not this one. Line N here is line N there.
