# A component is a type with a view! in its block, imported or this file's: a package's is markup,
# made where it is written; any other runs where it is rendered (Html.component), its value props
# getters (D-039). Modules imported by path count too.
import ui.StatusPill
import Button as Btn
import Ui/Card
import ../Ui/Pill as P

packaged = StatusPill.view!({ status: s, })
renamed = Html.component(|| Btn.view!({ label: || "Go", primary: || Bool.True, }))
own = Html.component(|| Local.view!({ children: [Html.text("hi"),], }))
by_path = Html.component(|| Card.view!({ children: [Html.component(|| P.view!({})),], }))

Local := [].{
	view! : { children : List(Html) } => Html
	view! = |{ children }| Html.element("p", [], [Html.join(children),])
}

# rocx: generated from tags.rocx: edit that file, not this one. Line N here is line N there.
