import Host
import Server

## The page's query, as Solid Router's `useSearchParams` gives it (D-040): `Router.use_search_params!`
## makes one. A read (`get!`, `all!`) reads `Router.location!` underneath, so a hole or a memo that
## reads it runs again when the query changes, and only those; `set!` changes the query in place.
##
##     search = use_search_params!()
##     days! = || search.get!("days") ?? "7"
##     report! = create_memo!(|| stats.with_query([{ name: "days", value: days!() }]).read!())
##     <button aria-pressed={if (days!() == "30") "true" else "false"} on:click={|| search.set!([{ name: "days", value: "30" }])}>30 days</button>
##
## A change of the query alone is made in place: the address changes (an entry pushed, Back goes
## back to the last query), the page and its layouts are kept, no document is fetched, and what read
## the query reads again (a read whose URL changed asks its endpoint, behind that endpoint's
## middleware, its last value shown meanwhile). A layout that read the location once, in its body, is
## made anew instead, and the page's document fetched for it.
Search :: [Here].{

	## The page's query: what `Router.use_search_params!` gives, the platform's own. An app calls the
	## hook (`rocx build` refuses `Search.here` in an app's code, saying so).
	here : Search
	here = Here

	## The first value of `name` in the query, decoded (`+` a space, `%XX` what it stands for);
	## `Err(Missing)` when the query has none. Tracked: what reads it follows the query.
	get! : Search, Str => Try(Str, [Missing])
	get! = |_search, name|
		match Search.pairs(Search.query!()).find_first(|pair| pair.name == name) {
			Ok(pair) => Ok(pair.value)
			Err(_) => Err(Missing)
		}

	## Every pair of the query, in order, decoded. Tracked, as `get!` is.
	all! : Search => List({ name : Str, value : Str })
	all! = |_search| Search.pairs(Search.query!())

	## From a handler: the query with `changes` merged in (`Search.merged`), navigated to in place on
	## the page's own path, an entry pushed, the scroll left where it is (Solid Router's
	## `setSearchParams`). A value of `""` takes its name out. Queued with the handler's writes, as
	## `Router.navigate!` is; anywhere but a handler it fails.
	##
	##     search.set!([{ name: "days", value: "30" }, { name: "page", value: "" }])
	set! : Search, List({ name : Str, value : Str }) => {}
	set! = |search, changes| search.set_with!(changes, {})

	## `set_with!`'s options, each with its default when left out, as `set!` has them: `replace`
	## replaces the entry instead of pushing one (`Bool.False`); `scroll` takes the page to its top
	## (`Bool.False`: the scroll stays where it is).
	SetOptions := { replace : Bool ?? Bool.False, scroll : Bool ?? Bool.False }

	## `set!` with options (`SetOptions`): whether the entry is replaced instead of a new one pushed,
	## and whether the page scrolls to its top.
	##
	##     search.set_with!([{ name: "size", value: "m" }], { replace: Bool.True })
	set_with! : Search, List({ name : Str, value : Str }), SetOptions => {}
	set_with! = |_search, changes, options| {
		query = Search.text(Search.merged(Search.pairs(Search.query!()), changes))
		path = Search.path!()
		Host.navigate!(if (query.is_empty()) path else "${path}?${query}", options.replace, options.scroll)
	}

	## A query (`days=7&tag=a+b`, without its `?`) as its pairs, decoded, in order.
	pairs : Str -> List({ name : Str, value : Str })
	pairs = |query| Server.form_fields(query)

	## A query's pairs with `changes` merged in, as `set!` merges them: each name `changes` gives
	## replaces every pair of that name, its values put where the first one was (after the others when
	## there was none), in the order `changes` has them; a value of `""` is none, so a name given only
	## `""` is taken out. The other pairs stay as they are.
	merged : List({ name : Str, value : Str }), List({ name : Str, value : Str }) -> List({ name : Str, value : Str })
	merged = |given_pairs, changes| {
		names = changes.fold([], |seen, change| if (seen.contains(change.name)) seen else seen.append(change.name))
		given = |name| changes.keep_if(|change| change.name == name and !change.value.is_empty())
		var $out = []
		var $placed = []
		for pair in given_pairs {
			if !names.contains(pair.name) {
				$out = $out.append(pair)
			} else if !$placed.contains(pair.name) {
				$out = $out.concat(given(pair.name))
				$placed = $placed.append(pair.name)
			}
		}
		for name in names {
			if !$placed.contains(name) {
				$out = $out.concat(given(name))
			}
		}
		$out
	}

	## Pairs as a query, without its `?`: each name and value encoded (`Server.encode_segment`). The
	## platform's one encoder of a query or a form's body: `Endpoint.with_query`, a submission's form,
	## a flash's, and the server's `Http.Init` query write theirs with it.
	text : List({ name : Str, value : Str }) -> Str
	text = |all| Str.join_with(all.map(|pair| "${Server.encode_segment(pair.name)}=${Server.encode_segment(pair.value)}"), "&")

	## The location's query (`Router.location!`'s), without its `?`: tracked.
	query! : () => Str
	query! = ||
		match Host.location!({}).split_first("?") {
			Ok({ after, .. }) => after
			Err(_) => ""
		}

	## The location's path.
	path! : () => Str
	path! = ||
		match Host.location!({}).split_first("?") {
			Ok({ before, .. }) => if (before.is_empty()) "/" else before
			Err(_) => Host.location!({})
		}
}

expect Search.pairs("days=7&tag=a+b&tag=c%26d&bare") == [{ name: "days", value: "7" }, { name: "tag", value: "a b" }, { name: "tag", value: "c&d" }, { name: "bare", value: "" }]
expect Search.pairs("") == []
expect Search.merged([{ name: "days", value: "7" }, { name: "page", value: "2" }], [{ name: "days", value: "30" }]) == [{ name: "days", value: "30" }, { name: "page", value: "2" }]
expect Search.merged([{ name: "days", value: "7" }, { name: "page", value: "2" }], [{ name: "page", value: "" }]) == [{ name: "days", value: "7" }]
expect Search.merged([{ name: "tag", value: "a" }, { name: "q", value: "x" }, { name: "tag", value: "b" }], [{ name: "tag", value: "c" }, { name: "tag", value: "d" }]) == [{ name: "tag", value: "c" }, { name: "tag", value: "d" }, { name: "q", value: "x" }]
expect Search.merged([{ name: "q", value: "x" }], [{ name: "card", value: "12" }]) == [{ name: "q", value: "x" }, { name: "card", value: "12" }]
expect Search.merged([], [{ name: "gone", value: "" }]) == []
expect Search.text([{ name: "q", value: "a b&c" }, { name: "card", value: "12" }]) == "q=a%20b%26c&card=12"
