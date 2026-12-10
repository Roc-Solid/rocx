import pf.Html
import pf.Router
import ../Ui/Badge
import Styles
Route_RootLayout := [].{
## The document around every page: its title is the page's, the app's stylesheet is linked (outside a
## <NoHydration>, as the default document has it: the browser renders the same <link>), and its
## footer says where it is.
view! = |{ meta: meta!, children, .. }|
	Html.join([
		Html.doctype(), Html.text(" "),
		Html.element("html", [Html.attr_literal("lang", "en"),], [
			Html.element("head", [], [
				Html.void("meta", [Html.attr_literal("charset", "utf-8"),]), Html.text(" "),
				Html.element("title", [], [Html.hole_of(|| Html.hole(meta!().title)),]), Html.text(" "),
				Html.shown(Styles.style),
			]), Html.text(" "),
			Html.element("body", [], [
				Html.element("nav", [], [Html.element("a", [Html.attr_literal("href", "/"),], [Html.text("Home"),]), Html.text(" "), Html.element("a", [Html.attr_literal("href", "/posts/hello"),], [Html.text("A post"),]), Html.text(" "), Badge.view({ text: "e2e", }),]), Html.text(" "),
				Html.element("main", [], [Html.join(children),]), Html.text(" "),
				Html.element("footer", [Html.attr_literal("class", "at"),], [Html.hole_of(|| Html.hole(Router.location!().path)),]),
			]),
		]),
	])
}

# rocx: generated from ../routes/+layout.rocx: edit that file, not this one. Line N here is line N there.
