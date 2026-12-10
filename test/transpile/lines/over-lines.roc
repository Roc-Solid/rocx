# Output lines are input lines: line N of what rocx writes is line N of the .rocx file, so the
# compiler's lines point into it.
view = |posts|
	Html.element("ul", [
		Html.attr_literal("class", "list"),
	], [
		Html.join(posts.map(|post|
			Html.element("li", [], [
				Html.shown(post.title),
				Html.text(" more text"),
			])
		)),
		Html.text(" "),
		     
		
		   
		Html.element("script", [], [Html.source_text(Str.join_with(["", 
			"\t\t\tif (a < b) { go() }", 
		"\t\t"], "\n")),]),
	])

# rocx: generated from over-lines.rocx: edit that file, not this one. Line N here is line N there.
