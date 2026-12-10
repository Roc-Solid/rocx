# <script> and <style> keep their text as written, its lines kept as lines; ${…} in it is text.
style = Html.element("style", [], [Html.source_text("a { color: red }"),])
script = Html.element("script", [], [Html.source_text(Str.join_with(["", 
	"\tlet s = `\${1}`", 
""], "\n")),])
inside = Html.element("div", [], [Html.element("style", [], [Html.source_text("p > a { color: red }"),]), Html.element("script", [], [Html.source_text("if (a < b) go()"),]),])
lines = Html.element("div", [], [Html.element("script", [], [Html.source_text(Str.join_with(["", 
	"\tlet s = `\${n}`", 
""], "\n")),]),])
empty_script = Html.element("script", [Html.attr_literal("src", "/a.js"),], [Html.source_text("")])

# rocx: generated from raw.rocx: edit that file, not this one. Line N here is line N there.
