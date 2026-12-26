## Which of a chart's marks someone looks at (a day of a line, a bar, a cell), by its key: the one
## the pointer is over, or else the one they kept. A press shows the mark under it, and a finger held
## down takes the choice along as it moves; let go, the mark stays chosen, so its numbers can be read
## with the finger off the screen. A press on the kept mark lets go of it. A touch the browser takes
## for a scroll (the pointer leaves without being lifted) changes nothing kept.
##
## A chart keeps one in a signal and gives it what the pointer does, in the pointer's order: `over`
## as it moves, `press`, `lift` and `leave`. A mark with the keyboard's focus is kept while it has it
## (`focus`, `blur`).
Pick := [].{

	## Someone's choice of a mark: the one pointed at, the one kept, and, while pressed, where the
	## press began (none once it moved to another) and what was kept then.
	Of(key) : { over : Try(key, [None]), kept : Try(key, [None]), pressed : [Up, Down({ began : Try(key, [None]), was : Try(key, [None]) })] }

	## Nothing pointed at, and nothing kept.
	none : Pick.Of(key)
	none = { over: Err(None), kept: Err(None), pressed: Up }

	## The mark to show: the one pointed at, else the one kept.
	shown : Pick.Of(key) -> Try(key, [None])
	shown = |pick|
		match pick.over {
			Ok(key) => Ok(key)
			Err(_) => pick.kept
		}

	## The pointer is over `key`, pressed or not.
	over : Pick.Of(key), key -> Pick.Of(key) where [key.is_eq : key, key -> Bool]
	over = |pick, key| {
		pressed =
			match pick.pressed {
				Down({ began, was }) => Down({ began: if (began == Ok(key)) began else Err(None), was })
				Up => Up
			}
		{ over: Ok(key), kept: pick.kept, pressed }
	}

	## Pressed on `key`: a finger down, or a mouse's button.
	press : Pick.Of(key), key -> Pick.Of(key)
	press = |pick, key| { over: Ok(key), kept: pick.kept, pressed: Down({ began: Ok(key), was: pick.kept }) }

	## Lifted over `key`: it is kept, unless it was already and the press never left it.
	lift : Pick.Of(key), key -> Pick.Of(key) where [key.is_eq : key, key -> Bool]
	lift = |pick, key|
		match pick.pressed {
			Down({ began, was }) => {
				again = began == Ok(key) and was == Ok(key)
				{ over: Ok(key), kept: if (again) Err(None) else Ok(key), pressed: Up }
			}
			Up => pick
		}

	## The pointer is gone: a mouse's off the chart, a finger's lifted, or taken for a scroll.
	leave : Pick.Of(key) -> Pick.Of(key)
	leave = |pick| { over: Err(None), kept: pick.kept, pressed: Up }

	## `key` has the keyboard's focus.
	focus : Pick.Of(key), key -> Pick.Of(key)
	focus = |pick, key| { ..pick, kept: Ok(key) }

	## `key` lost the keyboard's focus.
	blur : Pick.Of(key), key -> Pick.Of(key) where [key.is_eq : key, key -> Bool]
	blur = |pick, key| if (pick.kept == Ok(key)) { ..pick, kept: Err(None) } else pick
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

tap : Pick.Of(U64), U64 -> Pick.Of(U64)
tap = |pick, key| Pick.leave(Pick.lift(Pick.press(pick, key), key))
