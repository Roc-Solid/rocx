import pf.Html
import Api
Route_ThingsIdPage := [].{
meta = { title: "A thing" }

## A thing, read from its endpoint (`GET /api/things/<id>`) with `read!`: one that isn't there is the
## app's error page, 404; a shelf that is down, 500.
view! = |{ params: params! }| Html.element("p", [Html.attr_literal("class", "thing"),], [Html.hole_of(|| Html.hole(Api.get_things_id({ id: params!().id }).read!())),])
}

# rocx: generated from ../routes/things/[id]/+page.rocx: edit that file, not this one. Line N here is line N there.
