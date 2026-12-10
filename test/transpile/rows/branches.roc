# A row that is an if (or a match) is one shape or another: no template, which is one skeleton for
# every row.
x = Html.element("tr", [], [Html.rows_at!(|| cells!(), |cell!, i|  if i == 0 { Html.element("th", [Html.key(i),], [Html.hole_of(|| Html.hole(cell!())),]) } else { Html.element("td", [Html.key(i),], [Html.element("a", [Html.attr_literal("href", "/"),], [Html.hole_of(|| Html.hole(cell!())),]),]) }),])

# rocx: generated from branches.rocx: edit that file, not this one. Line N here is line N there.
