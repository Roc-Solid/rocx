import pf.Html
import pf.Title
import ../Counter
import Paths
Route_PostsSlugPage := [].{
meta = { title: "A post" }

view! = |{ params: params! }|
	Html.element("article", [Html.attr_literal("class", "post"),], [
		Title.view!({ children: [Html.text("Post "), Html.hole_of(|| Html.hole(params!().slug)),], }), Html.text(" "),
		Html.document_head(Html.void("meta", [Html.attr_literal("name", "description"), Html.attr_of("content", || Html.attr_value(params!().slug)),])), Html.text(" "),
		Html.element("h1", [], [Html.text("Post "), Html.hole_of(|| Html.hole(params!().slug)),]), Html.text(" "),
		Html.element("a", [Html.attr("href", Paths.posts_slug({ slug: "other" })),], [Html.text("The other one"),]), Html.text(" "),
		Html.component(|| Counter.view!({ start: || 10, })),
	])
}

# rocx: generated from ../routes/posts/[slug]/+page.rocx: edit that file, not this one. Line N here is line N there.
