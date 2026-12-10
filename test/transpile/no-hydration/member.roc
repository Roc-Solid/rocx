# A member of a block is left as it is: another module may read it.
import pf.Html

Card := [].{
	title = "Hi"

	view! : {} => Html
	view! = |{}| Html.element("main", [], [Html.no_hydration([Html.element("p", [], [Html.shown(title),]),]),])
}

# rocx: generated from member.rocx: edit that file, not this one. Line N here is line N there.
