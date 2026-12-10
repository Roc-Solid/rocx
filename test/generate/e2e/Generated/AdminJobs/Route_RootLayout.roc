import pf.Html
import admin.Console
import admin.Look
import Styles
Route_RootLayout := [].{
## The jobs console's document (D-167): its own, so none of the app's layouts or styles reach it.
## Its icon in the browser's tab (the bird on a conveyor belt, `Look.brand_icon_url`), the
## console's look (`Console`), the stylesheet of the tree's components, and the page, which says its
## title (`<Title>`).
view! = |{ children, .. }|
	Html.join([
		Html.doctype(), Html.text(" "),
		Html.element("html", [Html.attr_literal("lang", "en"),], [
			Html.element("head", [], [
				Html.void("meta", [Html.attr_literal("charset", "utf-8"),]), Html.text(" "),
				Html.void("meta", [Html.attr_literal("name", "viewport"), Html.attr_literal("content", "width=device-width, initial-scale=1"),]), Html.text(" "),
				Html.void("meta", [Html.attr_literal("name", "color-scheme"), Html.attr_literal("content", "light dark"),]), Html.text(" "),
				Html.void("meta", [Html.attr_literal("name", "robots"), Html.attr_literal("content", "noindex"),]), Html.text(" "),
				Html.element("title", [], [Html.text("Jobs"),]), Html.text(" "),
				Html.void("link", [Html.attr_literal("rel", "icon"), Html.attr("href", Look.brand_icon_url(Jobs)),]), Html.text(" "),
				Html.no_hydration([Html.shown(Html.element("style", [], [Html.source_text(Console.css)])),]), Html.text(" "),
				Html.no_hydration([Html.shown(Styles.style),]),
			]), Html.text(" "),
			Html.element("body", [Html.attr_literal("class", "rocx-admin"),], [Html.join(children),]),
		]),
	])
}

# rocx: generated from ../../../../../packages/admin/Jobs/routes/+layout.rocx: edit that file, not this one. Line N here is line N there.
