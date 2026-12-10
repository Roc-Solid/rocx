import pf.Html
import Api
Route_MembersMembersPage := [].{
## Members only: it runs behind its group's middleware (routes/(members)/+middleware.roc, D-103).
meta = { title: "Members" }

## Who is asking: the page's endpoint (`GET /api/members`, for JSON), behind the same middleware,
## which says who. The server answers it as it renders the page, and the page carries the answer.
who! : () => Str
who! = || Api.get_members({}).read!()

view! = |_|
	Html.join([
		Html.element("p", [Html.attr_literal("class", "who"),], [Html.hole_of(|| Html.hole(who!())),]), Html.text(" "),
		Html.no_hydration([
			Html.element("p", [Html.attr_literal("class", "again"),], [Html.hole_of(|| Html.hole(who!())), Html.text(", said once"),]),
		]),
	])
}

# rocx: generated from ../routes/(members)/members/+page.rocx: edit that file, not this one. Line N here is line N there.
