## Which of a chart's marks someone looks at (a day of a line, a bar, a cell), by its key: the one
## the pointer is over, or else the one they kept. A press shows the mark under it, and a finger held
## down takes the choice along as it moves; let go, the mark stays chosen, so its numbers can be read
## with the finger off the screen. A press on the kept mark lets go of it. A touch the browser takes
## for a scroll (the pointer leaves without being lifted) changes nothing kept.
##
## A chart keeps one in a signal and gives it what the pointer does, in the pointer's order: `over`
## as it moves, `press`, `lift` and `leave`. A mark with the keyboard's focus is kept while it has it
## (`focus`, `blur`).
##
## Dragged from one mark to another, it is a stretch of them too (`span`), for a chart that says what
## changed between its ends: kept once let go, as its last mark is, until another is.
Pick := [].{

	## Someone's choice of a mark: the one pointed at, the one kept and where the drag to it began
	## (`since`: none for a tap), and, while pressed, the mark the press began on (`from`), the same
	## until it moved to another (`began`), and what was kept then.
	Of(key) : { over : Try(key, [None]), kept : Try(key, [None]), since : Try(key, [None]), pressed : [Up, Down({ from : key, began : Try(key, [None]), was : Try(key, [None]) })] }

	## Nothing pointed at, and nothing kept.
	none : Pick.Of(key)
	none = { over: Err(None), kept: Err(None), since: Err(None), pressed: Up }

	## The mark to show: the one pointed at, else the one kept.
	shown : Pick.Of(key) -> Try(key, [None])
	shown = |pick|
		match pick.over {
			Ok(key) => Ok(key)
			Err(_) => pick.kept
		}

	## The stretch dragged over: from the mark the press began on to the one it is over, or that it was
	## let go on, while that is the one shown. None for a tap, or back where it began.
	span : Pick.Of(key) -> Try((key, key), [None]) where [key.is_eq : key, key -> Bool]
	span = |pick| {
		(from, to) =
			match pick.pressed {
				Down({ from: began, .. }) => (Ok(began), pick.over)
				Up => (if (pick.over == Err(None) or pick.over == pick.kept) pick.since else Err(None), pick.kept)
			}
		match (from, to) {
			(Ok(a), Ok(b)) if a != b => Ok((a, b))
			_ => Err(None)
		}
	}

	## The pointer is over `key`, pressed or not.
	over : Pick.Of(key), key -> Pick.Of(key) where [key.is_eq : key, key -> Bool]
	over = |pick, key| {
		pressed =
			match pick.pressed {
				Down({ from, began, was }) => Down({ from, began: if (began == Ok(key)) began else Err(None), was })
				Up => Up
			}
		{ ..pick, over: Ok(key), pressed }
	}

	## Pressed on `key`: a finger down, or a mouse's button.
	press : Pick.Of(key), key -> Pick.Of(key)
	press = |pick, key| { ..pick, over: Ok(key), pressed: Down({ from: key, began: Ok(key), was: pick.kept }) }

	## Lifted over `key`: it is kept, unless it was already and the press never left it.
	lift : Pick.Of(key), key -> Pick.Of(key) where [key.is_eq : key, key -> Bool]
	lift = |pick, key|
		match pick.pressed {
			Down({ from, began, was }) => {
				again = began == Ok(key) and was == Ok(key)
				{ over: Ok(key), kept: if (again) Err(None) else Ok(key), since: if (from == key) Err(None) else Ok(from), pressed: Up }
			}
			Up => pick
		}

	## The pointer is gone: a mouse's off the chart, a finger's lifted, or taken for a scroll.
	leave : Pick.Of(key) -> Pick.Of(key)
	leave = |pick| { ..pick, over: Err(None), pressed: Up }

	## `key` has the keyboard's focus.
	focus : Pick.Of(key), key -> Pick.Of(key)
	focus = |pick, key| { ..pick, kept: Ok(key), since: Err(None) }

	## `key` lost the keyboard's focus.
	blur : Pick.Of(key), key -> Pick.Of(key) where [key.is_eq : key, key -> Bool]
	blur = |pick, key| if (pick.kept == Ok(key)) { ..pick, kept: Err(None), since: Err(None) } else pick
}

# A tap: shown under the finger, and kept once it is lifted; a second on it lets go of it.
expect Pick.shown(Pick.press(Pick.none, 3.U64)) == Ok(3)
expect Pick.shown(tap(Pick.none, 3)) == Ok(3)
expect Pick.shown(tap(tap(Pick.none, 3), 3)) == Err(None)
expect Pick.shown(tap(tap(Pick.none, 3), 5)) == Ok(5)

# Held and dragged: where it is lifted is kept, on the kept mark again too, once it has left it.
expect Pick.shown(Pick.leave(Pick.lift(Pick.over(Pick.press(Pick.none, 3.U64), 6), 6))) == Ok(6)
expect Pick.shown(Pick.leave(Pick.lift(Pick.over(Pick.over(Pick.press(tap(Pick.none, 3), 3), 4), 3), 3))) == Ok(3)

# Taken for a scroll: what was kept still is.
expect Pick.shown(Pick.leave(Pick.press(tap(Pick.none, 3), 7))) == Ok(3)
expect Pick.shown(Pick.leave(Pick.press(Pick.none, 7.U64))) == Err(None)

# A mouse passing over shows each mark, and what was kept once it is off.
expect Pick.shown(Pick.over(tap(Pick.none, 3), 9)) == Ok(9)
expect Pick.shown(Pick.leave(Pick.over(tap(Pick.none, 3), 9))) == Ok(3)

expect Pick.shown(Pick.blur(Pick.focus(Pick.none, 2.U64), 2)) == Err(None)
expect Pick.shown(Pick.blur(tap(Pick.none, 3), 2)) == Ok(3)

# Dragged from one to another: the stretch between them as it goes, and once it is let go, the way it went.
expect Pick.span(Pick.over(Pick.press(Pick.none, 3.U64), 6)) == Ok((3, 6))
expect Pick.span(Pick.lift(Pick.over(Pick.press(Pick.none, 6.U64), 3), 3)) == Ok((6, 3))
expect Pick.span(drag(Pick.none, 3, 6)) == Ok((3, 6)) and Pick.shown(drag(Pick.none, 3, 6)) == Ok(6)

# A tap has none, nor a drag back to where it began; a tap after a drag lets go of the stretch, on its
# last mark too.
expect Pick.span(tap(Pick.none, 3)) == Err(None) and Pick.span(Pick.press(Pick.none, 3.U64)) == Err(None)
expect Pick.span(Pick.over(Pick.over(Pick.press(Pick.none, 3.U64), 6), 3)) == Err(None)
expect Pick.span(tap(drag(Pick.none, 3, 6), 8)) == Err(None) and Pick.shown(tap(drag(Pick.none, 3, 6), 6)) == Err(None)

# A mouse passing over another mark shows that one, and the stretch again once it is off; so does a
# touch taken for a scroll.
expect Pick.span(Pick.over(drag(Pick.none, 3, 6), 9)) == Err(None)
expect Pick.span(Pick.leave(Pick.over(drag(Pick.none, 3, 6), 9))) == Ok((3, 6))
expect Pick.span(Pick.leave(Pick.press(drag(Pick.none, 3, 6), 9))) == Ok((3, 6))

drag : Pick.Of(U64), U64, U64 -> Pick.Of(U64)
drag = |pick, from, to| Pick.leave(Pick.lift(Pick.over(Pick.press(pick, from), to), to))

tap : Pick.Of(U64), U64 -> Pick.Of(U64)
tap = |pick, key| Pick.leave(Pick.lift(Pick.press(pick, key), key))
