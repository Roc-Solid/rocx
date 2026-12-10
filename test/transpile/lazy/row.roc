# In a .map row (D-201), a part is one of the row's kept parts, as an if's is: the row's skeleton
# holds the <li>, and the part's place in it.
import pf.Html
import Ui/Detail

view! = |{}|
	Html.element("ul", [], [
		Html.rows!(|| items!(), |item| item.id, |item!, _| Html.template_row!("lazy/row:1", [Html.part("li", Html.key(item!().id)), Html.slot(Html.lazy("fd63265c", Box.box(|| { mark: "rocx:lazy part fd63265c", children: [Html.component(|| Detail.view!({ id: || item!().id, })),] }))), ], |rocx_row_parts|  Html.element("li", [Html.part_at(rocx_row_parts, 0),], [Html.kept_at(rocx_row_parts, 1),]))),
	])

# rocx: generated from row.rocx: edit that file, not this one. Line N here is line N there.
