# A component's children are its view!'s `children`: markup, or a function child as it is. A
# platform's component (import pf.Loading) is markup, made where it is written.
import pf.Loading
import pf.Repeat
markup = Loading.view!({ fallback: Html.element("p", [], [Html.text("Wait"),]), children: [Html.element("p", [], [Html.text("Some"),]),], })
function_child = Repeat.view!({ count!: || n!(), children: |index| Html.element("i", [], [Html.shown(index.to_str()),]), })
over_lines = Repeat.view!({ count!: || n!(), children: [
	Html.text("Save"),
], })

# rocx: generated from children.rocx: edit that file, not this one. Line N here is line N there.
