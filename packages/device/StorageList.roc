import pf.Browser
import Answer
import ListSignal

## A list kept on the device (`Storage.list`, D-271), whose items are each an `a`, kept as its JSON
## under an id the app gives it. An app imports this module to name the type of a list it defines
## (`games : StorageList(Game)`); `Storage.list` says how one is used.
##
## In a browser each item is a key of `localStorage`; on a phone it is a row of a table the shell
## keeps, the same for every app. There is no SQL to write and no migration to run: an item is JSON
## the app reads, and one whose shape the app has changed comes back as it was kept (`Unreadable`).
StorageList(a) := { name : Str }.{

	## The list kept under `name`: `Storage.list(name)`.
	named : Str -> StorageList(a)
	named = |name| { name: name }

	## An item a list gives: `Kept` with its value, or, when what is kept isn't the list's type's JSON
	## any more (an older shape of it), `Unreadable` with that JSON and what is wrong with it, for the
	## app to convert and put again, or to pass over: it is never left out unsaid. `at` is its place
	## in the list, larger the later it was first put.
	Item(a) : Answer.Item(a)

	## Which items `latest!` gives: `limit` at most (50 when left out), the newest (`Newest`), or those
	## put before a place, `Before(at)`: the page after one whose last item was at `at`.
	Page := { limit : U64 ?? 50, before : [Newest, Before(U64)] ?? Newest }

	## The list as a signal a page shows: the newest `limit` items (50 when left out), read once the
	## page is drawn, as `Storage.signal!` reads (`Storage.loaded!` says when, asked for after it), and
	## again after each `put!` and `remove!` called on it. `load_more!` reads the next ones.
	##
	##     games = Acme.games.signal!({ limit: 20 })
	##     <ul>{...games.items!().map(line)}</ul>
	##     {if (games.more!()) <button on:click={|| games.load_more!()}>Older</button> else <></>}
	##
	## It doesn't see a change made past it: on the list itself (`Acme.games.put!`), by another
	## signal of the list, or in another tab.
	signal! : StorageList(a), Shown => ListSignal(a) where [a.is_eq : a, a -> Bool, a.Json.Encodable([]), a.Json.Parseable([InvalidJson(Str)])]
	signal! = |list, shown|
		ListSignal.of!(
			{
				latest!: |limit, before| list.latest!({ limit, before }),
				count!: || list.count!(),
				put!: |id, value| list.put!(id, value),
				remove!: |id| list.remove!(id),
			},
			shown.limit,
		)

	## How many items a signal of the list reads at a time.
	Shown := { limit : U64 ?? 50 }

	## Keeps `value` under `id` now, as the list's newest item, or where it was when the list has
	## that id already: `Err(NotKept)` when the device wouldn't (as `Storage.write!`).
	put! : StorageList(a), Str, a => Try({}, [NotKept, Unanswered]) where [a.Json.Encodable([])]
	put! = |list, id, value| Answer.done(Browser.ask!("storage.list.put", { list: list.name, id: id, value: Json.to_str(value) }))

	## Keeps the item `id` no more: `Ok` when there was none either.
	remove! : StorageList(a), Str => Try({}, [NotKept, Unanswered])
	remove! = |list, id| Answer.done(Browser.ask!("storage.list.remove", { list: list.name, id: id }))

	## The item kept under `id`: `Err(Missing)` when there is none, and `Err(Unreadable({ json, why }))`
	## when what is kept isn't the list's type's JSON any more, as `latest!` says it. It stays kept,
	## until the app puts another under its id.
	get! : StorageList(a), Str => Try(a, [Missing, Unanswered, BadAnswer(Str), Unreadable({ json : Str, why : Str })]) where [a.Json.Parseable([InvalidJson(Str)])]
	get! = |list, id| kept_of(Browser.ask!("storage.list.get", { list: list.name, id: id }))

	## How many items the list has.
	count! : StorageList(a) => Try(U64, [Unanswered, BadAnswer(Str)])
	count! = |list| Browser.ask!("storage.list.count", { list: list.name })

	## The list's newest items, the last put first.
	latest! : StorageList(a), Page => Try(List(StorageList.Item(a)), [Unanswered, BadAnswer(Str)]) where [a.Json.Parseable([InvalidJson(Str)])]
	latest! = |list, page| {
		before =
			match page.before {
				Newest => 0
				Before(at) => at
			}
		# Nothing is before the first place, and 0 asks for the newest.
		if page.before == Before(0) or page.limit == 0 {
			return Ok([])
		}
		found : Try(List({ id : Str, at : U64, value : Str }), [Unanswered, BadAnswer(Str)])
		found = Browser.ask!("storage.list.latest", { list: list.name, limit: page.limit, before })
		found.map_ok(|each| each.map(item_of))
	}
}

## The item a kept text is the JSON of ("": the list has none).
kept_of : Try(Str, [Unanswered, BadAnswer(Str)]) -> Try(a, [Missing, Unanswered, BadAnswer(Str), Unreadable({ json : Str, why : Str })]) where [a.Json.Parseable([InvalidJson(Str)])]
kept_of = |kept|
	match kept {
		Ok("") => Err(Missing)
		Ok(json) =>
			match Json.parse(json) {
				Ok(value) => Ok(value)
				Err(InvalidJson(why)) => Err(Unreadable({ json, why }))
			}
		Err(Unanswered) => Err(Unanswered)
		Err(BadAnswer(why)) => Err(BadAnswer(why))
	}

## An item as the device gives it, its value read.
item_of : { id : Str, at : U64, value : Str } -> StorageList.Item(a) where [a.Json.Parseable([InvalidJson(Str)])]
item_of = |{ id, at, value }|
	match Json.parse(value) {
		Ok(read) => Kept({ id, at, value: read })
		Err(InvalidJson(why)) => Unreadable({ id, at, json: value, why })
	}

expect {
	items : List(StorageList.Item(List(U64)))
	items = [{ id: "a", at: 2, value: "[1,2]" }, { id: "b", at: 1, value: "{}" }].map(item_of)
	match items {
		[Kept({ id: "a", at: 2, value: [1, 2] }), Unreadable({ id: "b", at: 1, json: "{}", .. })] => Bool.True
		_ => Bool.False
	}
}

expect {
	read : Str -> Try({ score : U64 }, [Missing, Unanswered, BadAnswer(Str), Unreadable({ json : Str, why : Str })])
	read = |json| kept_of(Ok(json))
	unreadable =
		match read("{\"points\":1}") {
			Err(Unreadable({ json: "{\"points\":1}", .. })) => Bool.True
			_ => Bool.False
		}
	unreadable and read("") == Err(Missing) and read("{\"score\":1}") == Ok({ score: 1 })
}
