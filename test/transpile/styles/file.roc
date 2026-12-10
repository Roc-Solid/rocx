# A page's <style>, at the file's top level, styles the file's markup; not what goes in <head>; a
# component's class is a prop, a component's tag gets none.
import pf.Html
import Badge

view! = |{}|
	Html.element("main", [Html.attr_literal("class", "rx-ce4bly"),], [
		Html.element("h1", [Html.attr_literal("class", "title rx-ce4bly"),], [Html.text("Hi"),]), Html.text(" "),
		Html.document_head(Html.void("meta", [Html.attr_literal("name", "description"), Html.attr_literal("content", "x"),])), Html.text(" "),
		Html.component(|| Badge.view!({})), Html.text(" "),
		Html.void("input", [Html.class_if("on", on), Html.attr_literal("class", "rx-ce4bly"),]),
	])

# rocx: generated from file.rocx: edit that file, not this one. Line N here is line N there.
