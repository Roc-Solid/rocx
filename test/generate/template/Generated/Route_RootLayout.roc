import pf.Html
import pf.Solid exposing [create_memo!]
import pf.Errored
import pf.Router
import Api
import Styles
import ../components/Nav
Route_RootLayout := [].{
## The document around every page: its head (the page's title, the stylesheet every component's
## `<style>` is in), the bar at the top (`Nav`: who is signed in, from `GET /api/me`), and the page.
## A story (a dev build's catalog, /__rocx/stories/…) is the component alone, without the bar.
view! = |{ meta: meta!, children, .. }| {
	me! = create_memo!(|| Api.get_me({}).read!())
	story! = create_memo!(|| Router.location!().path.starts_with("/__rocx/stories/"))
	Html.join([
		Html.doctype(), Html.text(" "),
		Html.element("html", [Html.attr_literal("lang", "en"), Html.attr_literal("class", "rx-82rwjf"),], [
			Html.element("head", [], [
				Html.void("meta", [Html.attr_literal("charset", "utf-8"),]), Html.text(" "),
				Html.void("meta", [Html.attr_literal("name", "viewport"), Html.attr_literal("content", "width=device-width, initial-scale=1"),]), Html.text(" "),
				Html.void("meta", [Html.attr_literal("name", "color-scheme"), Html.attr_literal("content", "light dark"),]), Html.text(" "),
				Html.element("title", [], [Html.hole_of(|| Html.hole("${meta!().title} · Acme")),]), Html.text(" "),
				Html.no_hydration([Html.shown(Styles.style),]),
			]), Html.text(" "),
			Html.element("body", [Html.attr_literal("class", "rx-82rwjf"),], [
				Html.element("a", [Html.attr_literal("class", "skip rx-82rwjf"), Html.attr_literal("href", "#main"),], [Html.text("Skip to the page"),]), Html.text(" "),
				Html.branched(|| Ok(if (!story!() ) "0" else "1"), || if (!story!() ) Html.hole_of(|| Html.hole({
					Errored.view!({ fallback: |_, _| Nav.view({ name: "Acme", email: "" }), children: [
						Html.hole_of(|| Html.hole(Nav.view({ name: "Acme", email: me!().email }))),
					], })
				})) else Html.empty()), Html.text(" "),
				Html.element("main", [Html.attr_literal("id", "main"), Html.attr_literal("class", "rx-82rwjf"),], [Html.join(children),]),
			]),
		]),
	])
}
}

# rocx: generated from ../routes/+layout.rocx: edit that file, not this one. Line N here is line N there.
