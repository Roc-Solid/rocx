import pf.Html
import pf.Context
import pf.Solid exposing [use_context!]
Route_BrokenPage := [].{
meta = { title: "Broken" }

## A context no one provides: reading it fails, and the page with it.
missing : Context({ name : Str })
missing = Context.required("Generated/Route_BrokenPage.missing")

view! = |_| Html.element("p", [Html.attr_literal("class", "broken"),], [Html.hole_of(|| Html.hole(use_context!(missing).name)),])
}

# rocx: generated from ../routes/broken/+page.rocx: edit that file, not this one. Line N here is line N there.
