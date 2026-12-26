import pf.Solid exposing [create_signal!, on_settled!]
import Answer

## A list kept on the device as a page shows it (`StorageList.signal!`, D-273): the items read so
## far, read again after each change made through it. What it says is what the device keeps, so an
## item the device wouldn't keep isn't shown as if it were.
ListSignal(a) := { shown! : () => ListSignal.Shown(a), set! : ListSignal.Shown(a) => {}, limit : U64, kept : ListSignal.Kept(a) }.{

	## The items read, the newest first, and how many the list has.
	Shown(a) : { items : List(Answer.Item(a)), count : U64 }

	## The list it is of: `StorageList`'s own functions, given its name.
	Kept(a) : {
		latest! : U64, [Newest, Before(U64)] => Try(List(Answer.Item(a)), [Unanswered, BadAnswer(Str)]),
		count! : () => Try(U64, [Unanswered, BadAnswer(Str)]),
		put! : Str, a => Try({}, [NotKept, Unanswered]),
		remove! : Str => Try({}, [NotKept, Unanswered]),
	}

	## `StorageList.signal!`, which an app calls.
	of! : ListSignal.Kept(a), U64 => ListSignal(a) where [a.is_eq : a, a -> Bool]
	of! = |kept, limit| {
		(shown!, set!) = create_signal!({ items: [], count: 0 })
		on_settled!(|| set!(newest!(kept, limit, { items: [], count: 0 })))
		{ shown!, set!, limit, kept }
	}

	## The items read so far, the newest first: `Kept({ id, at, value })`, or `Unreadable({ id, at,
	## json, why })` for one that isn't the list's type's JSON any more.
	items! : ListSignal(a) => List(Answer.Item(a))
	items! = |list| (list.shown!)().items

	## How many items the list has, those not read yet too.
	count! : ListSignal(a) => U64
	count! = |list| (list.shown!)().count

	## Whether the list has items older than those read, which `load_more!` reads.
	more! : ListSignal(a) => Bool
	more! = |list| {
		shown = (list.shown!)()
		shown.items.len() < shown.count
	}

	## Reads the next items, as many as the first time, after those there are.
	load_more! : ListSignal(a) => {}
	load_more! = |list| {
		shown = (list.shown!)()
		before =
			match shown.items.last() {
				Ok(item) => Before(place_of(item))
				Err(_) => Newest
			}
		match (list.kept.latest!)(list.limit, before) {
			Ok(older) => (list.set!)({ items: shown.items.concat(older), count: (list.kept.count!)() ?? shown.count })
			Err(_) => {}
		}
	}

	## Keeps `value` under `id`, as `StorageList.put!` does, and shows it.
	put! : ListSignal(a), Str, a => Try({}, [NotKept, Unanswered])
	put! = |list, id, value| {
		done = (list.kept.put!)(id, value)
		again!(list)
		done
	}

	## Keeps the item `id` no more, as `StorageList.remove!` does, and shows it no more.
	remove! : ListSignal(a), Str => Try({}, [NotKept, Unanswered])
	remove! = |list, id| {
		done = (list.kept.remove!)(id)
		again!(list)
		done
	}
}

## Reads as many of the newest items as there are now, one page at least.
again! : ListSignal(a) => {}
again! = |list| {
	shown = (list.shown!)()
	(list.set!)(newest!(list.kept, U64.max(shown.items.len(), list.limit), shown))
}

## The list's newest items, `limit` at most; `was` where the device doesn't answer.
newest! : ListSignal.Kept(a), U64, ListSignal.Shown(a) => ListSignal.Shown(a)
newest! = |kept, limit, was|
	match (kept.latest!)(limit, Newest) {
		Ok(items) => { items, count: (kept.count!)() ?? items.len() }
		Err(_) => was
	}

## An item's place in its list.
place_of : Answer.Item(a) -> U64
place_of = |item|
	match item {
		Kept({ at, .. }) => at
		Unreadable({ at, .. }) => at
	}

expect place_of(Kept({ id: "a", at: 7, value: "x" })) == 7
