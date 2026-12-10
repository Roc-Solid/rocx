# Whether a row's <input> may lose its value as it is made (Html.unfilled leaves a password's out),
# so that the row is written whole: it has an attribute named value, and one named type that isn't
# written in the file as other than a password. A class named value or type is no attribute so
# named, and neither is code that mentions one.
class_named = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template("rows/value-at-risk:0",  Html.element("li", [Html.key(x!().id),], [Html.void("input", [Html.attr_literal("type", "text"), Html.class_of("type", || x!().on), Html.attr_of("value", || Html.attr_value(x!().v)),]),]))),])
code_says = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template("rows/value-at-risk:1",  Html.element("li", [Html.key(x!().id),], [Html.void("input", [Html.attr_literal("type", "text"), Html.attr_of("title", || Html.attr_value(said("type", x!().v))), Html.attr_of("value", || Html.attr_value(x!().v)),]),]))),])
no_value = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template("rows/value-at-risk:2",  Html.element("li", [Html.key(x!().id),], [Html.void("input", [Html.class_of("value", || x!().on), Html.attr_of("type", || Html.attr_value(x!().kind)),]),]))),])
optional = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template("rows/value-at-risk:3",  Html.element("li", [Html.key(x!().id),], [Html.void("input", [Html.attr_of("type", || Html.attr_value(x!().kind)), Html.optional_of("value", || x!().v),]),]))),])

# rocx: generated from value-at-risk.rocx: edit that file, not this one. Line N here is line N there.
