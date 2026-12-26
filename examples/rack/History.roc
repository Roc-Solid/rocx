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

	## The games among a list's items. One this Rack can't read (kept by a Rack whose games had another shape)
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

expect History.readable([Unreadable({ id: "1", at: 7, json: "{}", why: "" })]) == []
