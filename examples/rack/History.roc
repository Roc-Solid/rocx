import device.Storage
import device.StorageList
import Rack

## The games played, kept on the device, each by itself (packages/device's `Storage.list`): finishing
## a game writes that game, however many are kept.
History := [].{

	games : StorageList(Rack.Finished)
	games = Storage.list("rack.games")

	## A game's id in the list: when it started, which its address has too (`?game=`).
	id_of : Rack.Finished -> Str
	id_of = |game| game.started.to_str()

	keep! : Rack.Finished => {}
	keep! = |game| {
		_ = History.games.put!(History.id_of(game), game)
		{}
	}

	forget! : Rack.Finished => {}
	forget! = |game| {
		_ = History.games.remove!(History.id_of(game))
		{}
	}

	## The game with this id, when there is one.
	find! : Str => History.Found
	find! = |id|
		match History.games.get!(id) {
			Ok(game) => Found(game)
			Err(_) => Nothing
		}

	Found : [Found(Rack.Finished), Nothing]

	nothing : History.Found
	nothing = Nothing

	## A page of the games, the newest first, and where the next one goes on.
	Shown : { games : List(Rack.Finished), older : [Older(U64), NoMore] }

	none : History.Shown
	none = { games: [], older: NoMore }

	## `shown` with the next page after it (`History.none`: the first).
	more! : History.Shown => History.Shown
	more! = |shown| {
		before =
			match shown.older {
				Older(at) => Before(at)
				NoMore => Newest
			}
		items = History.games.latest!({ limit: History.page, before }) ?? []
		{ games: shown.games.concat(History.readable(items)), older: History.after(items) }
	}

	page : U64
	page = 50

	## The games of a page. One this Rack can't read (kept by a Rack whose games had another shape)
	## has no line on the page, and stays on the device.
	readable : List(StorageList.Item(Rack.Finished)) -> List(Rack.Finished)
	readable = |items|
		items.join_map(
			|item|
				match item {
					Kept({ value, .. }) => [value]
					Unreadable(_) => []
				},
		)

	## Where the page after `items` goes on: nowhere after one that isn't full.
	after : List(StorageList.Item(Rack.Finished)) -> [Older(U64), NoMore]
	after = |items|
		match items.last() {
			Ok(Kept({ at, .. })) if items.len() == History.page => Older(at)
			Ok(Unreadable({ at, .. })) if items.len() == History.page => Older(at)
			_ => NoMore
		}

	## How many games there are, and the last one.
	Summary : { count : U64, last : History.Found }

	no_games : History.Summary
	no_games = { count: 0, last: Nothing }

	summary! : () => History.Summary
	summary! = || {
		newest = History.readable(History.games.latest!({ limit: 1 }) ?? [])
		{
			count: History.games.count!() ?? 0,
			last: match newest.first() {
				Ok(game) => Found(game)
				Err(_) => Nothing
			},
		}
	}

	## The games a Rack from before the list kept, one value with every game (the newest first), put
	## in the list, the oldest first; that value goes once each of them is there, so nothing is lost
	## when the device stops in between. Called before the games are read; it does nothing once done.
	move_old! : () => {}
	move_old! = || {
		old : Try(List(Rack.Finished), [Missing, Unanswered, BadAnswer(Str)])
		old = Storage.read!("rack.games")
		match old {
			Ok(all) => {
				var $moved = Bool.True
				for game in all.rev() {
					if History.games.put!(History.id_of(game), game).is_err() {
						$moved = Bool.False
					}
				}
				if $moved {
					_ = Storage.remove!("rack.games")
				}
			}
			Err(_) => {}
		}
	}
}

expect History.after([]) == NoMore
expect History.after([Unreadable({ id: "1", at: 7, json: "{}", why: "" })]) == NoMore
expect History.after(List.repeat(Unreadable({ id: "1", at: 7, json: "{}", why: "" }), 50)) == Older(7)
