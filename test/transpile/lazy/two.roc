# Two parts in one file: each its own name, by where it starts.
import pf.Html
import Ui/Chart
import Ui/Table

view! = |{}|
	Html.element("section", [], [
		Html.lazy("4b7574b8", Box.box(|| { mark: "rocx:lazy part 4b7574b8", children: [Html.component(|| Chart.view!({})),] })), Html.text(" "),
		Html.lazy("de819514", Box.box(|| { mark: "rocx:lazy part de819514", children: [Html.component(|| Table.view!({})),] })),
	])

# rocx: generated from two.rocx: edit that file, not this one. Line N here is line N there.
