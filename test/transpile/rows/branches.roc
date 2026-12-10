# A row that is an if (or a match) is one shape or another: no template, which is one skeleton for
# every row.
x = Html.element("tr", [], [Html.rows_at!(|| cells!(), |cell!, i|  if i == 0 { Html.element("th", [Html.key(i),], [Html.hole_of(|| Html.hole(cell!())),]) } else { Html.element("td", [Html.key(i),], [Html.element("a", [Html.attr_literal("href", "/"),], [Html.hole_of(|| Html.hole(cell!())),]),]) }),])
# So is a block whose last expression is an if (or a match): what comes before it is the rows' values,
# their shape the branch's.
y = Html.element("ul", [], [Html.rows!(|| links!(), |link| link.id, |link!, _|  {
	label = link!().name.trim()
	if (link!().live) Html.element("a", [Html.key(link!().id), Html.attr_of("href", || Html.attr_value(link!().href)),], [Html.shown(label),]) else Html.element("span", [Html.key_of(|| link!().id),], [Html.shown(label),])
}),])

# rocx: generated from branches.rocx: edit that file, not this one. Line N here is line N there.
