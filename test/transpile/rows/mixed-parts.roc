# A component put off, rows of their own and a hole are known not to be elements (kept_at); a pure
# component's call may be one, and is one part whatever it is (slot_at). A row's rows are a part of
# it, with parts of their own.
import Row
import Heading
x = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template_row!("rows/mixed-parts:0", [Html.part("li", Html.key(x!().id)), Html.slot(Html.component(|| Row.view!({ label: || x!().name, }))), Html.slot(Heading.view({ text: "a", })), Html.slot(Html.rows!(|| x!().kids!(), |k| k, |k!, _| Html.template_row!("rows/mixed-parts:1", [Html.part("b", Html.key(k!())), Html.slot(Html.hole_of(|| Html.hole(k!()))), ], |rocx_row_parts|  Html.element("b", [Html.part_at(rocx_row_parts, 0),], [Html.kept_at(rocx_row_parts, 1),])))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.kept_at(rocx_row_parts, 1), Html.slot_at(rocx_row_parts, 2), Html.kept_at(rocx_row_parts, 3),]))),])

# rocx: generated from mixed-parts.rocx: edit that file, not this one. Line N here is line N there.
