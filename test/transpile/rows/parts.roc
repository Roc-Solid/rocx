# A row's parts are written apart from its markup (D-201), each on the line it is written on (indented
# as its line of the row is: one in the first column would read as a definition of the module's),
# the markup they go in on the row's last. An attribute not written in the file is a part, with its
# element's tag; one written in it isn't. A child that isn't an element or text written in the file is
# a part too.
x = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template_row!("rows/parts:0", [
	Html.part("li", Html.key(x!().id)), 
		Html.part("li", Html.attr_of("title", || Html.attr_value(x!().title))), 
		Html.slot(Html.hole_of(|| Html.hole(x!().name))), 
		Html.part("input", Html.attr_of("checked", || Html.attr_value(x!().done))), Html.part("input", Html.on("change", || toggle!(x!().id))), 
		Html.slot(Html.branched(|| Ok(if (x!().done ) "0" else "1"), || if (x!().done ) Html.shown({ Html.element("i", [], [Html.text("done"),]) } ) else Html.shown( { Html.element("i", [], [Html.text("open"),]) }))), 
	], |rocx_row_parts| Html.element("li", [Html.part_at(rocx_row_parts, 0), Html.attr_literal("class", "row"),Html.part_at(rocx_row_parts, 1),], [Html.element("b", [], [Html.kept_at(rocx_row_parts, 2),]), Html.text(" and "),Html.void("input", [Html.attr_literal("type", "checkbox"), Html.part_at(rocx_row_parts, 3), Html.part_at(rocx_row_parts, 4),]), Html.text(" "),Html.kept_at(rocx_row_parts, 5),]))),])

# rocx: generated from parts.rocx: edit that file, not this one. Line N here is line N there.
