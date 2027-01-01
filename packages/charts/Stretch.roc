import Format

## Some of a chart's marks next to each other, dragged over from the first to the last (`Pick.span`):
## which they are, and what a chart says of them. Of a level over time (how many follow, a balance)
## that is what changed between its ends (`changed`). Of amounts (visits each day) it is their sum,
## beside the sum of as many marks before them (`sum`, `earlier`, `summed`).
##
## The places are in the charts' own drawing, 640 units wide.
Stretch := [].{

	## The places of its first and its last mark among the chart's, left to right.
	Ends : (U64, U64)

	## The stretch between two marks given by their keys, whichever way it was dragged, while both are
	## still among the chart's `keys`.
	between : Try((key, key), [None]), List(key) -> Try(Stretch.Ends, [None]) where [key.is_eq : key, key -> Bool]
	between = |span, keys|
		match span {
			Ok((from, to)) =>
				match (keys.find_first_index(|key| key == from), keys.find_first_index(|key| key == to)) {
					(Ok(a), Ok(b)) => Ok((U64.min(a, b), U64.max(a, b)))
					_ => Err(None)
				}
			Err(_) => Err(None)
		}

	## Whether the `i`th mark is in it.
	holds : Try(Stretch.Ends, [None]), U64 -> Bool
	holds = |ends, i|
		match ends {
			Ok((a, b)) => i >= a and i <= b
			Err(_) => Bool.False
		}

	## Its marks' values added up, both ends' too.
	sum : List(Dec), Stretch.Ends -> Dec
	sum = |values, (a, b)| values.drop_first(a).take_first(b - a + 1).fold(0.0, |total, value| total + value)

	## The sum of as many marks just before it: of `values`, and of `before`, those ahead of the chart's
	## first, oldest first. None when there aren't as many.
	earlier : List(Dec), List(Dec), Stretch.Ends -> Try(Dec, [None])
	earlier = |before, values, (a, b)| {
		count = b - a + 1
		start = before.len() + a
		if (start < count) Err(None) else Ok(Stretch.sum(before.concat(values), (start - count, start - 1)))
	}

	## How much more or less `to` is than `from`, in percent of it: `"+20%"`, `"−3.3%"`, to a tenth under
	## 10%, whole above. Nothing and what is below it have no percent: `""`.
	percent : Dec, Dec -> Str
	percent = |from, to|
		if from > 0.0 {
			apart = Dec.abs(to - from) * 100.0 / from
			said = Format.num(apart, if (apart < 9.95) 1 else 0)
			"${if (said == "0") "" else if (to > from) "+" else "−"}${said}%"
		} else {
			""
		}

	## What changed from one value to another, each as `format` writes it: `"91 → 109 (+20%)"`.
	changed : Dec, Dec, (Dec -> Str) -> Str
	changed = |from, to, format| {
		more = Stretch.percent(from, to)
		"${format(from)} → ${format(to)}${if (more.is_empty()) "" else " (${more})"}"
	}

	## A sum and the one it is compared with, when there is one, `word` after it:
	## `"12.4k (+35%, 9.2k before)"`.
	summed : Dec, Try(Dec, [None]), (Dec -> Str), Str -> Str
	summed = |total, was, format, word|
		match was {
			Ok(then) => {
				more = Stretch.percent(then, total)
				"${format(total)} (${if (more.is_empty()) "" else "${more}, "}${format(then)} ${word})"
			}
			Err(_) => format(total)
		}

	## Where `words` are centred to be at `x`, or as near it as keeps them on the drawing: about ten of
	## its units a letter, which has room for letters larger than the chart's own.
	held_in : Dec, Str -> Dec
	held_in = |x, words| {
		half = words.count_utf8_bytes().to_dec() * 5.0
		Dec.max(half, Dec.min(x, width - half))
	}

	## Where a box stands that says more of it: beside it, on the side with more room (`flip` is on the
	## left), or, where neither has room for the box, at `x`, toward the middle.
	beside : (Dec, Dec), Dec -> { x : Dec, flip : Bool }
	beside = |(from, to), x| {
		if Dec.max(from, width - to) < room {
			{ x, flip: x > width / 2.0 }
		} else if width - to >= from {
			{ x: to, flip: Bool.False }
		} else {
			{ x: from, flip: Bool.True }
		}
	}
}

## The drawing's width.
width : Dec
width = 640.0

## About how wide such a box is on a phone's screen, in the drawing's units.
room : Dec
room = 290.0

# Dragged either way, its ends are left to right; none once one of them is gone.
expect Stretch.between(Ok((5.0, 3.0)), [2.0, 3.0, 4.0, 5.0]) == Ok((1, 3)) and Stretch.between(Ok((3.0, 9.0)), [2.0, 3.0]) == Err(None)
expect [0, 1, 2, 3, 4].map(|i| Stretch.holds(Ok((1, 3)), i)) == [Bool.False, Bool.True, Bool.True, Bool.True, Bool.False] and !Stretch.holds(Err(None), 0)

# Two days and the two before them: in the chart, partly ahead of it, wholly, and not there.
expect Stretch.sum([1.0, 2.0, 3.0, 4.0], (2, 3)) == 7.0 and Stretch.earlier([], [1.0, 2.0, 3.0, 4.0], (2, 3)) == Ok(3.0)
expect Stretch.earlier([10.0, 20.0], [1.0, 2.0, 3.0], (1, 2)) == Ok(21.0) and Stretch.earlier([10.0, 20.0], [1.0, 2.0, 3.0], (0, 1)) == Ok(30.0)
expect Stretch.earlier([], [1.0, 2.0, 3.0], (1, 2)) == Err(None) and Stretch.earlier([10.0], [1.0, 2.0], (0, 1)) == Err(None)

# A change and its percent: a tenth of one while it is small, none of nothing.
expect Stretch.changed(91.0, 109.0, Format.short) == "91 → 109 (+20%)"
expect Stretch.changed(72.5, 70.1, Format.short) == "72.5 → 70.1 (−3.3%)"
expect Stretch.changed(90.0, 90.0, Format.short) == "90 → 90 (0%)" and Stretch.changed(0.0, 5.0, Format.short) == "0 → 5"

expect Stretch.summed(12_400.0, Ok(9_200.0), Format.short, "before") == "12.4k (+35%, 9.2k before)"
expect Stretch.summed(5.0, Ok(0.0), Format.short, "before") == "5 (0 before)" and Stretch.summed(5.0, Err(None), Format.short, "before") == "5"

expect Stretch.held_in(300.0, "Mon") == 300.0 and Stretch.held_in(610.0, "0123456789") == 590.0 and Stretch.held_in(10.0, "0123456789") == 50.0

# On the side with more room, and at the pointer when the stretch leaves none.
expect Stretch.beside((60.0, 200.0), 200.0) == { x: 200.0, flip: Bool.False } and Stretch.beside((400.0, 600.0), 600.0) == { x: 400.0, flip: Bool.True }
expect Stretch.beside((100.0, 600.0), 600.0) == { x: 600.0, flip: Bool.True } and Stretch.beside((100.0, 600.0), 100.0) == { x: 100.0, flip: Bool.False }
