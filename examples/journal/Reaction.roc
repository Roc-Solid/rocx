## Reactions to a post (👏 ❤️ 💡 😄): the kinds, what the server answers, what a reader sends, and how
## a toggle still on its way changes what is shown. Plain Roc, shared: the server counts with it
## (`Reactions.roc`, in `Kv`) and the browser's island shows a toggle before the server has it
## (`apply`, a guess in an optimistic store, applied again to each tally read until it is in).
Reaction := [].{

	## A kind of reaction. JSON and forms carry it by its tag's name (`"Clap"`), read by the
	## endpoint's body type, so a kind the journal doesn't have is refused where it arrives.
	Kind : [Clap, Heart, Idea, Smile]

	## Every kind, in the order they are shown.
	kinds : List(Reaction.Kind)
	kinds = [Clap, Heart, Idea, Smile]

	## Its id: the catalog's `react.<id>` names it, and the server's counters are kept under it.
	id : Reaction.Kind -> Str
	id = |kind|
		match kind {
			Clap => "clap"
			Heart => "heart"
			Idea => "idea"
			Smile => "smile"
		}

	## Its tag's name, as a form's field sends it (`kind=Clap`).
	field : Reaction.Kind -> Str
	field = |kind|
		match kind {
			Clap => "Clap"
			Heart => "Heart"
			Idea => "Idea"
			Smile => "Smile"
		}

	## Its emoji.
	emoji : Reaction.Kind -> Str
	emoji = |kind|
		match kind {
			Clap => "👏"
			Heart => "❤️"
			Idea => "💡"
			Smile => "😄"
		}

	## What the server answers for a post: each kind's count, in the order of `kinds`, and the kinds
	## this reader has given.
	Tally : { counts : List({ kind : Reaction.Kind, count : I64 }), mine : List(Reaction.Kind) }

	## What a reader sends: a kind, and whether it is to be given (`on`) or taken back. A plain form
	## posts the same fields when there is no JavaScript, `on` as `true` or `false`: a form's fields
	## are read by the body's type (D-038).
	Toggle : { kind : Reaction.Kind, on : Bool }

	## How many of `kind` the post has.
	count_of : Reaction.Tally, Reaction.Kind -> I64
	count_of = |tally, kind| tally.counts.find_first(|each| each.kind == kind).map_ok(|each| each.count) ?? 0

	## Whether this reader has given `kind`.
	given : Reaction.Tally, Reaction.Kind -> Bool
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
	seed : Str, Reaction.Kind -> I64
	seed = |slug, kind| {
		hash = "${slug}/${Reaction.id(kind)}".to_utf8().fold(7, |so_far, byte| (so_far * 31 + byte.to_u64()) % 1000003)
		(span, least) =
			match kind {
				Clap => (24, 4)
				Heart => (12, 0)
				Idea | Smile => (7, 0)
			}
		(hash % span).to_i64_wrap() + least
	}
}

empty : Reaction.Tally
empty = { counts: Reaction.kinds.map(|kind| { kind, count: 2 }), mine: [] }

expect Reaction.count_of(Reaction.apply(empty, { kind: Clap, on: Bool.True }), Clap) == 3
expect Reaction.given(Reaction.apply(empty, { kind: Clap, on: Bool.True }), Clap)
expect Reaction.apply(Reaction.apply(empty, { kind: Clap, on: Bool.True }), { kind: Clap, on: Bool.True }) == Reaction.apply(empty, { kind: Clap, on: Bool.True })
expect Reaction.apply(Reaction.apply(empty, { kind: Idea, on: Bool.True }), { kind: Idea, on: Bool.False }) == empty
expect Reaction.apply(empty, { kind: Heart, on: Bool.False }) == empty
expect Reaction.seed("slow-bread", Clap) == Reaction.seed("slow-bread", Clap) and Reaction.seed("slow-bread", Clap) >= 4
expect Reaction.kinds.map(Reaction.id) == ["clap", "heart", "idea", "smile"]
