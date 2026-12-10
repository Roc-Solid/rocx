# Written whole (Html.template): a row whose root is a component, one that holds a <style> or a
# <script>, and one with an <input> whose value the runtime may leave out (a password's: its type a
# password, or not written in the file). One with a text input's value, or an input with no value, is
# written apart.
import Row
component = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template("rows/whole:0",  Html.component(|| Row.view!({ label: || x!().name, })))),])
style = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template("rows/whole:1",  Html.element("li", [Html.key(x!().id),], [Html.element("style", [], [Html.source_text("{\"b{}\"}"),]),]))),])
password = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template("rows/whole:2",  Html.element("li", [Html.key(x!().id),], [Html.void("input", [Html.attr_literal("type", "password"), Html.attr_of("value", || Html.attr_value(x!().secret)),]),]))),])
unknown_type = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template("rows/whole:3",  Html.element("li", [Html.key(x!().id),], [Html.void("input", [Html.attr_of("type", || Html.attr_value(x!().kind)), Html.attr_of("value", || Html.attr_value(x!().v)),]),]))),])
text = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template_row!("rows/whole:4", [Html.part("li", Html.key(x!().id)), Html.part("input", Html.attr_of("value", || Html.attr_value(x!().v))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.void("input", [Html.attr_literal("type", "text"), Html.part_at(rocx_row_parts, 1),]),]))),])
no_value = Html.element("ul", [], [Html.rows!(|| xs!(), |x| x.id, |x!, _| Html.template_row!("rows/whole:5", [Html.part("li", Html.key(x!().id)), Html.part("input", Html.on_value("input", |v| set!(v))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.void("input", [Html.part_at(rocx_row_parts, 1),]),]))),])

# rocx: generated from whole.rocx: edit that file, not this one. Line N here is line N there.
