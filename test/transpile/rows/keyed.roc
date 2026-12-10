# A hole's .map (D-071): a list that changes is its rows, by the root's key, its names getters (the
# row's item read now); by position with .map_with_index and key={i}. Each row a template (D-201):
# its parts apart from its markup. A list that doesn't change is made once, as before.
import Row
keyed = Html.element("ul", [], [Html.rows!(|| posts!(), |post| post.id, |post!, _| Html.template_row!("rows/keyed:2", [Html.part("li", Html.key(post!().id)), Html.slot(Html.hole_of(|| Html.hole(post!().title))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.kept_at(rocx_row_parts, 1),]))),])
get = Html.element("ul", [], [Html.rows!(|| items.get!(), |i| i, |i!, _| Html.template_row!("rows/keyed:3", [Html.part("li", Html.key(i!())), Html.slot(Html.hole_of(|| Html.hole(i!()))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.kept_at(rocx_row_parts, 1),]))),])
by_position = Html.element("ul", [], [Html.rows_at!(|| names!(), |name!, i| Html.template_row!("rows/keyed:4", [Html.part("li", Html.key(i)), Html.slot(Html.shown(i.to_str())), Html.slot(Html.hole_of(|| Html.hole(name!()))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.kept_at(rocx_row_parts, 1), Html.text(" "), Html.kept_at(rocx_row_parts, 2),]))),])
component = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template("rows/keyed:5",  Html.component(|| Row.view!({ label: || x!().name, })))),])
static = Html.element("ul", [], [Html.join(names.map(|name| Html.element("li", [], [Html.shown(name),]))),])

# rocx: generated from keyed.rocx: edit that file, not this one. Line N here is line N there.
