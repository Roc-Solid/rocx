## Reactions to a post (👏 ❤️ 💡 😄): the kinds, what the server answers, what a reader sends, and how
## a toggle still on its way changes what is shown. Plain Roc, shared: the server counts with it
## (`Reactions.roc`, in `Kv`) and the browser's island shows a toggle before the server has it
## (`apply`, a guess in an optimistic store, applied again to each tally read until it is in).
Reaction := [].{

	## A kind of reaction: its id (the catalog's `react.<id>` names it) and its emoji.
	Kind : { id : Str, emoji : Str }

	kinds : List(Reaction.Kind)
	kinds = [
		{ id: "clap", emoji: "👏" },
		{ id: "heart", emoji: "❤️" },
		{ id: "idea", emoji: "💡" },
		{ id: "smile", emoji: "😄" },
	]

	## What the server answers for a post: each kind's count, in the order of `kinds`, and the kinds
	## this reader has given.
	Tally : { counts : List({ kind : Str, count : I64 }), mine : List(Str) }

	## What a reader sends: a kind, and whether it is to be given (`on`) or taken back. A plain form
	## posts the same fields when there is no JavaScript, `on` as `true` or `false`: a form's fields
	## are read by the body's type (D-038).
	Toggle : { kind : Str, on : Bool }

	## Whether `id` is one of the kinds.
	known : Str -> Bool
	known = |id| Reaction.kinds.any(|kind| kind.id == id)

	## How many of `kind` the post has.
	count_of : Reaction.Tally, Str -> I64
	count_of = |tally, kind| tally.counts.find_first(|each| each.kind == kind).map_ok(|each| each.count) ?? 0

	## Whether this reader has given `kind`.
	given : Reaction.Tally, Str -> Bool
	given = |tally, kind| tally.mine.contains(kind)

	## The tally with a toggle applied, as the server will have it. Applying it twice changes
	## nothing more (the page applies a toggle on its way to each tally it reads, which may have it
	## already): giving what is given, or taking back what isn't, is no change.
	apply : Reaction.Tally, Reaction.Toggle -> Reaction.Tally
	apply = |tally, { kind, on }| {
		if on == Reaction.given(tally, kind) {
			tally
		} else {
			step = if (on) 1 else -1
			counts = tally.counts.map(|each| if (each.kind == kind) { kind, count: I64.max(each.count + step, 0) } else each)
			mine = if (on) tally.mine.append(kind) else tally.mine.drop_if(|each| each == kind)
			{ counts, mine }
		}
	}

	## Where a post's counts start, the first time the server is asked about them: a few, the same
	## every time for the same post, so the journal looks read on its first run.
	seed : Str, Str -> I64
	seed = |slug, kind| {
		hash = "${slug}/${kind}".to_utf8().fold(7, |so_far, byte| (so_far * 31 + byte.to_u64()) % 1000003)
		span = if (kind == "clap") 24 else if (kind == "heart") 12 else 7
		(hash % span).to_i64_wrap() + (if (kind == "clap") 4 else 0)
	}
}

empty : Reaction.Tally
empty = { counts: Reaction.kinds.map(|kind| { kind: kind.id, count: 2 }), mine: [] }

expect Reaction.count_of(Reaction.apply(empty, { kind: "clap", on: Bool.True }), "clap") == 3
expect Reaction.given(Reaction.apply(empty, { kind: "clap", on: Bool.True }), "clap")
expect Reaction.apply(Reaction.apply(empty, { kind: "clap", on: Bool.True }), { kind: "clap", on: Bool.True }) == Reaction.apply(empty, { kind: "clap", on: Bool.True })
expect Reaction.apply(Reaction.apply(empty, { kind: "idea", on: Bool.True }), { kind: "idea", on: Bool.False }) == empty
expect Reaction.apply(empty, { kind: "heart", on: Bool.False }) == empty
expect Reaction.seed("slow-bread", "clap") == Reaction.seed("slow-bread", "clap") and Reaction.seed("slow-bread", "clap") >= 4
expect Reaction.known("smile") and !Reaction.known("boo")
