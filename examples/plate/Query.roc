import pf.Search

## A URL's query, read (`?day=2026-11-22&meal=lunch&q=green+beans`) as an endpoint reads its
## request's and a page its location's, and written for a link or a read, by the platform's
## `Search` (its names and values, decoded; its one encoder). Plain Roc, with its `expect`s.
Query := [].{

	## The first value given for `name`, decoded (`+` is a space), or `""`.
	value : Str, Str -> Str
	value = |query, name| Search.pairs(query).find_first(|pair| pair.name == name).map_ok(|pair| pair.value) ?? ""

	## The names and values whose value isn't empty: what a link or a read asks with.
	given : List({ name : Str, value : Str }) -> List({ name : Str, value : Str })
	given = |pairs| pairs.keep_if(|pair| !pair.value.is_empty())

	## A path with the names and values whose value isn't empty as its query, or the path alone when there are none.
	link : Str, List({ name : Str, value : Str }) -> Str
	link = |path, pairs| {
		query = Search.text(Query.given(pairs))
		if (query.is_empty()) path else "${path}?${query}"
	}
}

expect Query.value("day=2026-11-22&q=green+beans", "q") == "green beans"
expect Query.value("q=caf%C3%A9", "q") == "café"
expect Query.value("", "q") == ""
expect Query.given([{ name: "day", value: "2026-11-22" }, { name: "meal", value: "" }, { name: "q", value: "a b" }]) == [{ name: "day", value: "2026-11-22" }, { name: "q", value: "a b" }]
expect Query.link("/add", [{ name: "meal", value: "" }]) == "/add"
expect Query.link("/add", [{ name: "meal", value: "lunch" }, { name: "q", value: "a b" }]) == "/add?meal=lunch&q=a%20b"
