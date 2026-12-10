# <Lazy> (D-254): what is inside is boxed (Html.lazy), as it is written anywhere else, under a name
# made of the file's path and where the part starts; the box's function names the part, by which a
# split build finds its code. The browser's copy is the server's: the same name, the same children.
import pf.Html
import Ui/Editor

Page := [].{
	view! : {} => Html
	view! = |{}|
		Html.element("main", [], [
			Html.lazy("f2725308", Box.box(|| { mark: "rocx:lazy part f2725308", children: [
				Html.component(|| Editor.view!({})), Html.text(" "),
				Html.element("p", [], [Html.hole_of(|| Html.hole(count!().to_str())),]),
			] })),
		])
}

# rocx: generated from part.rocx: edit that file, not this one. Line N here is line N there.
