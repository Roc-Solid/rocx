# An element in a styled component of a styled file gets both classes; several components, each with
# its own <style>.
import pf.Html

Card := [].{
	view! : {} => Html
	view! = |{}| Html.element("p", [Html.attr_literal("class", "rx-wdky11 rx-3qon5b"),], [Html.text("card"),])


}

Pill := [].{
	view! : {} => Html
	view! = |{}| Html.element("span", [Html.attr_literal("class", "rx-qpqyi0 rx-3qon5b"),], [Html.text("pill"),])


}

view! = |{}| Html.element("div", [Html.attr_literal("class", "rx-3qon5b"),], [Html.component(|| Card.view!({})), Html.component(|| Pill.view!({})),])

# rocx: generated from both.rocx: edit that file, not this one. Line N here is line N there.
