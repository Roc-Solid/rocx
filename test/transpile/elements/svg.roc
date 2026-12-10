# SVG's elements named with capitals are written as SVG names them; SVG's and XML's namespaces are
# written as they are.
gradient = Html.element("svg", [], [Html.element("defs", [], [Html.element("linearGradient", [Html.attr_literal("id", "g"),], [Html.element("stop", [Html.attr_literal("offset", "0"),], []),]), Html.element("clipPath", [Html.attr_literal("id", "c"),], [Html.element("rect", [], []),]),]),])
spaces = Html.element("svg", [Html.attr_literal("xmlns:xlink", "http://www.w3.org/1999/xlink"), Html.attr_literal("xml:lang", "en"),], [Html.element("use", [Html.attr_literal("xlink:href", "#a"),], []),])

# rocx: generated from svg.rocx: edit that file, not this one. Line N here is line N there.
