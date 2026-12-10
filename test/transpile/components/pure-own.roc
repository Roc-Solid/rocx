# This file's own pure component.
Card := [].{
	view : { title : Str } -> Html
	view = |{ title }| Html.element("h2", [], [Html.shown(title),])
}
x = Card.view({ title: "T", })

# rocx: generated from pure-own.rocx: edit that file, not this one. Line N here is line N there.
