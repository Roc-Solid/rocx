import pf.Search

## A URL's query, read (`?day=2026-11-22&meal=lunch&q=green+beans`) as an endpoint reads its
## request's and a page its location's, and written for a link or a read, by the platform's
## `Search` (its pairs, decoded; its one encoder). Plain Roc, with its `expect`s.
Query := [].{

	## The first value given for `name`, decoded (`+` is a space), or `""`.
	value : Str, Str -> Str
	value = |query, name| Search.pairs(query).find_first(|(key, _)| key == name).map_ok(|(_, said)| said) ?? ""

	## The pairs whose value isn't empty: what a link or a read asks with.
	given : List((Str, Str)) -> List((Str, Str))
	given = |pairs| pairs.keep_if(|(_, said)| !said.is_empty())

	## A path with the pairs whose value isn't empty as its query, or the path alone when there are none.
	link : Str, List((Str, Str)) -> Str
	link = |path, pairs| {
		query = Search.text(Query.given(pairs))
		if (query.is_empty()) path else "${path}?${query}"
	}
}

expect Query.value("day=2026-11-22&q=green+beans", "q") == "green beans"
expect Query.value("q=caf%C3%A9", "q") == "café"
expect Query.value("", "q") == ""
expect Query.given([("day", "2026-11-22"), ("meal", ""), ("q", "a b")]) == [("day", "2026-11-22"), ("q", "a b")]
expect Query.link("/add", [("meal", "")]) == "/add"
expect Query.link("/add", [("meal", "lunch"), ("q", "a b")]) == "/add?meal=lunch&q=a%20b"
