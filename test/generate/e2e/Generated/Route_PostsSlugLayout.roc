import pf.Html
Route_PostsSlugLayout := [].{
## A post's part of the app, inside the document: its own param, the post's slug (a layout is
## given the params its directory names, D-040).
view! = |{ children, params: params!, .. }| Html.element("div", [Html.attr_literal("class", "posts"), Html.attr_of("data-slug", || Html.attr_value(params!().slug)),], [Html.join(children),])
}

# rocx: generated from ../routes/posts/[slug]/+layout.rocx: edit that file, not this one. Line N here is line N there.
