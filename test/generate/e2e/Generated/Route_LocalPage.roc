import pf.Html
import pf.Title
import pf.Solid exposing [create_signal!]
Route_LocalPage := [].{
meta = { title: "Local" }

## A page with components of its own, defined below it: one that may make signals, and a pure one.
## They see the file's own definitions, as the page does (`shown`).
view! = |_| {
	(count!, set_count!) = create_signal!(0.U64)
	Html.element("section", [Html.attr_literal("class", "local"),], [
		Title.view!({ children: [Html.text("Local "), Html.hole_of(|| Html.hole(count!().to_str())),], }), Html.text(" "),
		Html.component(|| Board.view!({ count!: count!, })), Html.text(" "),
		Tag.view({ text: "its own", }), Html.text(" "),
		Html.element("button", [Html.attr_literal("class", "bump"), Html.attr_literal("type", "button"), Html.on("click", || set_count!(count!() + 1)),], [Html.text("Bump"),]),
	])
}

## A count, as the page shows it.
shown : U64 -> Str
shown = |count| count.to_str()
}
## The count, as a board shows it.
Board := [].{ shown = Route_LocalPage.shown
	view! : { count! : () => U64 } => Html
	view! = |{ count! }| Html.element("p", [Html.attr_literal("class", "board rx-t8bxep"),], [Html.hole_of(|| Html.hole(shown(count!()))),])




}

Tag := [].{
	view : { text : Str } -> Html
	view = |{ text }| Html.element("span", [Html.attr_literal("class", "tag"),], [Html.shown(text),])
}

# rocx: generated from ../routes/local/+page.rocx: edit that file, not this one. Line N here is line N there.
