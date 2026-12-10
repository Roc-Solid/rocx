# Its markup isn't code: text, an attribute's quoted value and a story's name that name a removed API
# are none, nor are a comment and a string.
import pf.Html

Note := [].{
	view! : {} => Html
	view! = |{}| Html.element("p", [Html.attr_literal("title", "Search.here and latest!(x)"),], [Html.text("Html.flag( is gone; Log.line!( too"),])

	# Search.here
	said = "Html.flag("
}

# rocx: generated from markup.rocx: edit that file, not this one. Line N here is line N there.
