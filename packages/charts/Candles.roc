import Format
import Ticks

## The arithmetic of a candlestick chart (`<CandleChart>`): sessions put together into weeks or
## months (`bars`), the bars a range of days shows (`window`), a range moved (`pan`) and zoomed
## (`zoom`), marks placed on their bars (`place`), rules down the chart where a day begins (`rules`;
## `quarters` gives each quarter's first day), and the drawing: the candles' bodies and wicks
## as four SVG paths, so a frame of a drag rewrites four attributes rather than thousands of
## elements, the volume or value under them, and the axes' ticks. Days are counted from
## 1970-01-01 (`day`), as packages/time's `Date.to_days_since_epoch` counts them; `date` turns one
## back into its year, month and day.
Candles := [].{

	## A session: its day, its prices, how many units changed hands (`volume`), and what they were
	## worth together (`value`).
	Candle : { day : I64, open : Dec, high : Dec, low : Dec, close : Dec, volume : Dec, value : Dec }

	## How long a bar is.
	Interval : [Day, Week, Month]

	## A bar: a session, or a week's or a month's put together. `day` is its first session's and
	## `last` its last's; `before` is the close of the bar before it (its own open, for the first).
	Bar : { day : I64, last : I64, open : Dec, high : Dec, low : Dec, close : Dec, volume : Dec, value : Dec, before : Dec }

	## What the panel under the candles shows.
	Lower : [Volume, Value]

	## The sessions put together by `interval`: a week from Monday, a month from its first day.
	bars : List(Candles.Candle), Candles.Interval -> List(Candles.Bar)
	bars = |candles, interval| {
		key = |candle|
			match interval {
				Day => candle.day
				Week => (candle.day + 3) // 7
				Month => month_count(candle.day)
			}
		var $out = []
		var $current = Err(None)
		for candle in candles {
			match $current {
				Ok((at, bar)) if at == key(candle) => {
					$current = Ok((at, { ..bar, last: candle.day, high: Dec.max(bar.high, candle.high), low: Dec.min(bar.low, candle.low), close: candle.close, volume: bar.volume + candle.volume, value: bar.value + candle.value }))
				}
				Ok((_, bar)) => {
					$out = $out.append(bar)
					$current = Ok((key(candle), opening(candle, bar.close)))
				}
				Err(_) => {
					$current = Ok((key(candle), opening(candle, candle.open)))
				}
			}
		}
		match $current {
			Ok((_, bar)) => $out.append(bar)
			Err(_) => $out
		}
	}

	## The bars a range of days (`from`, `to`, both in) shows: the first and the last by their place
	## in `bars`. At least one, while there are any.
	window : List(Candles.Bar), (I64, I64) -> { first : U64, final : U64 }
	window = |series, (from, to)| {
		count = series.len()
		if count == 0 {
			{ first: 0, final: 0 }
		} else {
			first = series.find_first_index(|bar| bar.last >= from) ?? (count - 1)
			after = series.find_first_index(|bar| bar.day > to) ?? count
			final = if (after == 0) 0 else after - 1
			if (final < first) { first: first, final: first } else { first: first, final: final }
		}
	}

	## The bars a range shows, themselves.
	shown : List(Candles.Bar), (I64, I64) -> List(Candles.Bar)
	shown = |series, range| {
		{ first, final } = Candles.window(series, range)
		if (series.is_empty()) [] else series.sublist({ start: first, len: final - first + 1 })
	}

	## The days the bars from `first` to `final` cover.
	range_of : List(Candles.Bar), U64, U64 -> (I64, I64)
	range_of = |series, first, final| {
		from = series.get(first).map_ok(|bar| bar.day) ?? 0
		to = series.get(final).map_ok(|bar| bar.last) ?? from
		(from, to)
	}

	## A range moved by `by` bars (back when negative), as many bars shown, kept within the bars.
	pan : List(Candles.Bar), (I64, I64), I64 -> (I64, I64)
	pan = |series, range, by| {
		{ first, final } = Candles.window(series, range)
		count = series.len().to_i64_wrap()
		across = final.to_i64_wrap() - first.to_i64_wrap()
		start = clamp(first.to_i64_wrap() + by, 0, I64.max(0, count - 1 - across))
		Candles.range_of(series, start.to_u64_wrap(), (start + across).to_u64_wrap())
	}

	## A range zoomed: `factor` times as many bars shown (0.5 is half as many: in), the bar at
	## `around` (a share of the width, 0 to 1) kept where it is. Ten bars at least.
	zoom : List(Candles.Bar), (I64, I64), Dec, Dec -> (I64, I64)
	zoom = |series, range, factor, around| {
		{ first, final } = Candles.window(series, range)
		count = series.len().to_i64_wrap()
		across = (final - first + 1).to_i64_wrap()
		wanted = clamp((across.to_dec() * factor).round().to_i64_wrap(), I64.min(10, count), count)
		pivot = first.to_i64_wrap() + (around * across.to_dec()).floor().to_i64_wrap()
		start = clamp(pivot - (around * wanted.to_dec()).floor().to_i64_wrap(), 0, count - wanted)
		Candles.range_of(series, start.to_u64_wrap(), (start + wanted - 1).to_u64_wrap())
	}

	## The `days` days up to the last session; every session when `days` is 0.
	recent : List(Candles.Candle), I64 -> (I64, I64)
	recent = |candles, days| {
		end = candles.last().map_ok(|candle| candle.day) ?? 0
		from = if (days == 0) candles.first().map_ok(|candle| candle.day) ?? 0 else end - days
		(from, end)
	}

	## The ranges a chart's menu offers, in days: a month, three, six, a year, three, five, ten, and
	## everything (0).
	ranges : List(I64)
	ranges = [31, 92, 183, 365, 1_096, 1_827, 3_653, 0]

	## Where things go, in the SVG's units: pixels, as wide as the chart is drawn.
	Layout : { width : Dec, left : Dec, right : Dec, top : Dec, bottom : Dec, lower_top : Dec, lower_bottom : Dec, height : Dec }

	layout : Dec -> Candles.Layout
	layout = |width| { width: width, left: 56.0, right: width - 84.0, top: 12.0, bottom: 330.0, lower_top: 346.0, lower_bottom: 426.0, height: 450.0 }

	## How the bars are drawn: as candlesticks (their open, high, low and close), or their closes
	## alone, as a line through them or as steps (each close held across its bar's slot: for what
	## changes now and then, a count of shares).
	Look : [Candlesticks, Line, Steps]

	## A tick along the bottom: where a week, a month or a year begins.
	Period : [Week, Month, Year]

	## The drawing of the bars shown: the candles that rose (`up`, `up_wicks`) and fell, or the line
	## or the steps through their closes (`line`), the lower panel's bars, the price axis's range
	## (`low`, `high`) and ticks, the time axis's ticks, and how wide a bar's slot is.
	Drawing : {
		up : Str,
		down : Str,
		up_wicks : Str,
		down_wicks : Str,
		line : Str,
		lower_up : Str,
		lower_down : Str,
		low : Dec,
		high : Dec,
		lower_max : Dec,
		slot : Dec,
		price_ticks : List({ y : Dec, label : Str }),
		time_ticks : List({ x : Dec, day : I64, period : Candles.Period }),
	}

	draw : List(Candles.Bar), Candles.Layout, { lower : Candles.Lower, format : Dec -> Str, look : Candles.Look } -> Candles.Drawing
	draw = |visible, frame, { lower, format, look }| {
		count = visible.len()
		slot = if (count == 0) 1.0 else (frame.right - frame.left) / count.to_dec()
		sticks =
			match look {
				Candlesticks => Bool.True
				Line | Steps => Bool.False
			}
		# A line or steps span the closes alone; candles, their highs and lows.
		(low, high) =
			if sticks {
				padded(visible.map(|bar| bar.low).min() ?? 0.0, visible.map(|bar| bar.high).max() ?? 0.0)
			} else {
				padded(visible.map(|bar| bar.close).min() ?? 0.0, visible.map(|bar| bar.close).max() ?? 0.0)
			}
		y = |value| Candles.y_of(frame, (low, high), value)
		lower_of = |bar|
			match lower {
				Volume => bar.volume
				Value => bar.value
			}
		lower_max = visible.map(lower_of).fold(0.0, Dec.max)
		body = Dec.max(1.0, Dec.min(slot * 0.7, slot - 1.0))
		# Under three pixels a bar is its wick alone: a body would only blur it.
		thin = slot < 3.0
		var $up = []
		var $down = []
		var $up_wicks = []
		var $down_wicks = []
		var $lower_up = []
		var $lower_down = []
		var $line = []
		var $i = 0.U64
		for bar in visible {
			cx = frame.left + ($i.to_dec() + 0.5) * slot
			wick = "M${Format.coord(cx)} ${Format.coord(y(bar.high))}V${Format.coord(Dec.max(y(bar.low), y(bar.high) + 1.0))}"
			top = y(Dec.max(bar.open, bar.close))
			tall = Dec.max(1.0, y(Dec.min(bar.open, bar.close)) - top)
			box = "M${Format.coord(cx - body / 2.0)} ${Format.coord(top)}h${Format.coord(body)}v${Format.coord(tall)}h${Format.coord(-body)}Z"
			share = if (lower_max > 0.0) lower_of(bar) / lower_max else 0.0
			column_top = frame.lower_bottom - share * (frame.lower_bottom - frame.lower_top)
			column = "M${Format.coord(cx - body / 2.0)} ${Format.coord(column_top)}h${Format.coord(body)}V${Format.coord(frame.lower_bottom)}h${Format.coord(-body)}Z"
			if bar.close >= bar.open {
				if sticks {
					$up_wicks = $up_wicks.append(wick)
					if !thin {
						$up = $up.append(box)
					}
				}
				$lower_up = $lower_up.append(column)
			} else {
				if sticks {
					$down_wicks = $down_wicks.append(wick)
					if !thin {
						$down = $down.append(box)
					}
				}
				$lower_down = $lower_down.append(column)
			}
			at = Format.coord(y(bar.close))
			$line =
				match look {
					Candlesticks => $line
					Line => $line.append("${if ($i == 0) "M" else "L"}${Format.coord(cx)} ${at}")
					Steps => {
						# Across the bar's slot at its close; the first starts there, each next one first
						# goes up or down to its own.
						start = if ($i == 0) "M${Format.coord(cx - slot / 2.0)} ${at}" else "V${at}"
						$line.append("${start}H${Format.coord(cx + slot / 2.0)}")
					}
				}
			$i = $i + 1
		}
		{
			up: Str.join_with($up, ""),
			down: Str.join_with($down, ""),
			up_wicks: Str.join_with($up_wicks, ""),
			down_wicks: Str.join_with($down_wicks, ""),
			line: Str.join_with($line, ""),
			lower_up: Str.join_with($lower_up, ""),
			lower_down: Str.join_with($lower_down, ""),
			low: low,
			high: high,
			lower_max: lower_max,
			slot: slot,
			price_ticks: Ticks.between(low, high, 6).map(|tick| { y: y(tick), label: format(tick) }),
			time_ticks: Candles.time_ticks(visible, frame, slot),
		}
	}

	## Where a value is on an axis that runs from `low` (the plot's bottom) to `high` (its top).
	y_of : Candles.Layout, (Dec, Dec), Dec -> Dec
	y_of = |frame, (low, high), value|
		if high <= low {
			(frame.top + frame.bottom) / 2.0
		} else {
			frame.bottom - (value - low) / (high - low) * (frame.bottom - frame.top)
		}

	## The middle of the `index`-th bar shown.
	x_of : Candles.Layout, Dec, U64 -> Dec
	x_of = |frame, slot, index| frame.left + (index.to_dec() + 0.5) * slot

	## Ticks along the bottom where a period begins: each week's for a month or so shown, each
	## month's (a year's in January) for a year or so, each quarter's for a few years, and each year's
	## (or every few years') for more.
	time_ticks : List(Candles.Bar), Candles.Layout, Dec -> List({ x : Dec, day : I64, period : Candles.Period })
	time_ticks = |visible, frame, slot| {
		span = (visible.last().map_ok(|bar| bar.last) ?? 0) - (visible.first().map_ok(|bar| bar.day) ?? 0)
		years = span // 365
		key = |bar|
			if span <= 50 {
				(bar.day + 3) // 7
			} else if span <= 420 {
				month_count(bar.day)
			} else if span <= 1_600 {
				month_count(bar.day) // 3
			} else {
				month_count(bar.day) // (12 * I64.max(1, years // 10))
			}
		period = |bar|
			if span <= 50 {
				Week
			} else if span <= 1_600 and Candles.date(bar.day).month != 1 {
				Month
			} else {
				Year
			}
		var $out = []
		var $before = Err(None)
		var $i = 0.U64
		for bar in visible {
			at = key(bar)
			match $before {
				Ok(was) if was != at => {
					$out = $out.append({ x: Candles.x_of(frame, slot, $i) - slot / 2.0, day: bar.day, period: period(bar) })
				}
				_ => {}
			}
			$before = Ok(at)
			$i = $i + 1
		}
		$out
	}

	## A share of the plot's width (0 to 1) as the bar under it.
	index_at : Dec, U64 -> U64
	index_at = |share, count|
		if count == 0 {
			0
		} else {
			at = (Dec.max(0.0, share) * count.to_dec()).floor().to_i64_wrap()
			I64.min(at, count.to_i64_wrap() - 1).to_u64_wrap()
		}

	## A mark on a day: over its bar's high (`Above`), under its low (`Below`), along the plot's foot
	## as a badge (`Foot`), or as a dot on the rail at the very foot (`Rail`). `glyph` is what it
	## shows ("▲", "D", or "" for a dot), `color` a CSS colour, `tip` what pointing at it says.
	Mark : { id : Str, day : I64, place : Candles.Place, glyph : Str, color : Str, tip : Str }

	Place : [Above, Below, Foot, Rail]

	## A mark where it is drawn, in the SVG's units.
	Placed : { id : Str, place : Candles.Place, glyph : Str, color : Str, tip : Str, x : Dec, y : Dec }

	## The marks on the bars shown, each on the bar its day falls in (a day with no session, on the
	## next bar), marks of a place on one bar stacked; the rest left out.
	place : List(Candles.Bar), List(Candles.Mark), Candles.Layout, Candles.Drawing -> List(Candles.Placed)
	place = |visible, marks, frame, drawing| {
		y = |value| Candles.y_of(frame, (drawing.low, drawing.high), value)
		var $out = []
		var $at = 0.U64
		var $stacks = []
		for mark in marks.sort_with(|a, b| I64.order_relative_to(a.day, b.day)) {
			var $looking = Bool.True
			while $looking {
				match visible.get($at) {
					Ok(bar) if bar.last < mark.day => {
						$at = $at + 1
						$stacks = []
					}
					_ => {
						$looking = Bool.False
					}
				}
			}
			match visible.get($at) {
				Ok(bar) if bar.day <= mark.day or $at > 0 => {
					stacked = $stacks.count_if(|each| each == mark.place).to_dec()
					$stacks = $stacks.append(mark.place)
					at_y =
						match mark.place {
							Below => y(bar.low) + 12.0 + stacked * 13.0
							Above => y(bar.high) - 12.0 - stacked * 13.0
							Foot => frame.bottom - 22.0 - stacked * 13.0
							Rail => frame.bottom - 7.0 - stacked * 7.0
						}
					$out = $out.append({ id: mark.id, place: mark.place, glyph: mark.glyph, color: mark.color, tip: mark.tip, x: Candles.x_of(frame, drawing.slot, $at), y: at_y })
				}
				_ => {}
			}
		}
		$out
	}

	## A rule: a line down the chart where a day begins (a quarter's first, say), with a word at its
	## top ("Q1", or "" for none).
	Rule : { day : I64, label : Str }

	## The rules on the bars shown: their lines as one SVG path, each at the left edge of the bar its
	## day falls in (a day with no session, of the next bar), and their words where they go. One rule
	## a bar: of two on the same one, the first. Words are left out when the rules stand too close to
	## read them; rules on days before the bars shown, or after them, are left out whole.
	rules : List(Candles.Bar), List(Candles.Rule), Candles.Layout, Dec -> { path : Str, labels : List({ x : Dec, day : I64, label : Str }) }
	rules = |visible, given, frame, slot| {
		var $path = []
		var $labels = []
		var $at = 0.U64
		var $last = Err(None)
		var $crowded = Bool.False
		for rule in given.sort_with(|a, b| I64.order_relative_to(a.day, b.day)) {
			var $looking = Bool.True
			while $looking {
				match visible.get($at) {
					Ok(bar) if bar.last < rule.day => {
						$at = $at + 1
					}
					_ => {
						$looking = Bool.False
					}
				}
			}
			match visible.get($at) {
				Ok(bar) if (bar.day <= rule.day or $at > 0) and $last != Ok($at) => {
					x = frame.left + $at.to_dec() * slot
					match $last {
						Ok(before) if ($at - before).to_dec() * slot < 44.0 => {
							$crowded = Bool.True
						}
						_ => {}
					}
					$last = Ok($at)
					$path = $path.append("M${Format.coord(x)} ${Format.coord(frame.top)}V${Format.coord(frame.lower_bottom)}")
					if !rule.label.is_empty() {
						$labels = $labels.append({ x: x, day: rule.day, label: rule.label })
					}
				}
				_ => {}
			}
		}
		{ path: Str.join_with($path, ""), labels: if ($crowded) [] else $labels }
	}

	## The quarters that begin from `from` to `to` (both in): each one's first day, its year, and
	## which of the year's it is (1 to 4). For `rules`: a chart's quarters marked.
	quarters : I64, I64 -> List({ day : I64, year : I64, quarter : I64 })
	quarters = |from, to| {
		start = Candles.date(from)
		var $out = []
		var $count = start.year * 4 + (start.month - 1) // 3
		var $going = Bool.True
		while $going {
			year = $count // 4
			quarter = $count % 4 + 1
			day = civil(year, quarter * 3 - 2, 1)
			if day > to {
				$going = Bool.False
			} else if day >= from {
				$out = $out.append({ day: day, year: year, quarter: quarter })
			}
			$count = $count + 1
		}
		$out
	}

	## A day as ISO 8601 writes it, as `<input type="date">` takes it: "2026-12-04".
	iso : I64 -> Str
	iso = |days| {
		when = Candles.date(days)
		"${when.year.to_str()}-${two(when.month)}-${two(when.day)}"
	}

	## The day ISO 8601 text names ("2026-12-04"), as `<input type="date">` gives it.
	from_iso : Str -> Try(I64, [BadDay])
	from_iso = |text|
		match text.split_on("-") {
			[y, m, d] =>
				match (I64.from_str(y), I64.from_str(m), I64.from_str(d)) {
					(Ok(year), Ok(month), Ok(day)) if month >= 1 and month <= 12 and day >= 1 and day <= 31 => Ok(civil(year, month, day))
					_ => Err(BadDay)
				}
			_ => Err(BadDay)
		}

	## A day's year, month (1 to 12) and day of the month.
	date : I64 -> { year : I64, month : I64, day : I64 }
	date = |days| {
		# Howard Hinnant's civil_from_days: eras of 400 years, from March, so February ends one.
		z = days + 719_468
		era = (if (z >= 0) z else z - 146_096) // 146_097
		of_era = z - era * 146_097
		year_of_era = (of_era - of_era // 1_460 + of_era // 36_524 - of_era // 146_096) // 365
		of_year = of_era - (365 * year_of_era + year_of_era // 4 - year_of_era // 100)
		from_march = (5 * of_year + 2) // 153
		month = if (from_march < 10) from_march + 3 else from_march - 9
		{ year: year_of_era + era * 400 + (if (month <= 2) 1 else 0), month: month, day: of_year - (153 * from_march + 2) // 5 + 1 }
	}
}

## The day a year, a month (1 to 12) and a day of it name, the other way from `Candles.date`: Howard
## Hinnant's days_from_civil.
civil : I64, I64, I64 -> I64
civil = |year, month, day| {
	shifted = if (month <= 2) year - 1 else year
	era = (if (shifted >= 0) shifted else shifted - 399) // 400
	of_era = shifted - era * 400
	of_year = (153 * (if (month > 2) month - 3 else month + 9) + 2) // 5 + day - 1
	of_cycle = of_era * 365 + of_era // 4 - of_era // 100 + of_year
	era * 146_097 + of_cycle - 719_468
}

## Two digits, with a zero before one.
two : I64 -> Str
two = |n| if (n < 10) "0${n.to_str()}" else n.to_str()

opening : Candles.Candle, Dec -> Candles.Bar
opening = |candle, before| { day: candle.day, last: candle.day, open: candle.open, high: candle.high, low: candle.low, close: candle.close, volume: candle.volume, value: candle.value, before: before }

## A day's month as a count: its year times 12 and its month.
month_count : I64 -> I64
month_count = |day| {
	when = Candles.date(day)
	when.year * 12 + when.month - 1
}

## An axis's range around the least and the greatest value, 4% more each way.
padded : Dec, Dec -> (Dec, Dec)
padded = |low, high|
	if high <= low {
		(low - 1.0, high + 1.0)
	} else {
		room = (high - low) * 0.04
		(Dec.max(0.0, low - room), high + room)
	}

clamp : I64, I64, I64 -> I64
clamp = |value, least, most| if (value < least) least else if (value > most) most else value

# Four sessions: Thursday 2026-12-03 to Tuesday 2026-12-08, a weekend between.
sample : List(Candles.Candle)
sample = [
	{ day: 20_790, open: 10.0, high: 11.0, low: 9.0, close: 10.5, volume: 100.0, value: 1000.0 },
	{ day: 20_791, open: 10.5, high: 12.0, low: 10.0, close: 11.0, volume: 50.0, value: 500.0 },
	{ day: 20_794, open: 11.0, high: 11.5, low: 8.0, close: 9.0, volume: 70.0, value: 700.0 },
	{ day: 20_795, open: 9.0, high: 9.5, low: 8.5, close: 9.2, volume: 10.0, value: 100.0 },
]

expect Candles.date(20_791) == { year: 2026, month: 12, day: 4 }
expect Candles.date(0) == { year: 1970, month: 1, day: 1 }
expect Candles.date(11_016) == { year: 2000, month: 2, day: 29 }
expect Candles.date(-1) == { year: 1969, month: 12, day: 31 }

expect Candles.iso(20_791) == "2026-12-04"
expect Candles.from_iso("2026-12-04") == Ok(20_791)
expect Candles.from_iso("2000-02-29") == Ok(11_016)
expect Candles.from_iso("1969-12-31") == Ok(-1)
expect Candles.from_iso("4 Dec") == Err(BadDay)

expect Candles.bars(sample, Day).len() == 4

expect {
	weeks = Candles.bars(sample, Week)
	weeks.map(|bar| (bar.day, bar.last, bar.open, bar.high, bar.low, bar.close, bar.volume, bar.before)) == [(20_790, 20_791, 10.0, 12.0, 9.0, 11.0, 150.0, 10.0), (20_794, 20_795, 11.0, 11.5, 8.0, 9.2, 80.0, 11.0)]
}

expect Candles.bars(sample, Month).len() == 1

expect Candles.window(Candles.bars(sample, Day), (20_791, 20_794)) == { first: 1, final: 2 }

expect Candles.pan(Candles.bars(sample, Day), (20_790, 20_791), 5) == (20_794, 20_795)

expect Candles.zoom(Candles.bars(sample, Day), (20_791, 20_791), 4.0, 0.5) == (20_790, 20_795)

expect Candles.recent(sample, 2) == (20_793, 20_795)

expect {
	bars = Candles.bars(sample, Day)
	frame = Candles.layout(1000.0)
	drawing = Candles.draw(bars, frame, { lower: Volume, format: |x| Format.num(x, 1), look: Candlesticks })
	marks = [{ id: "a", day: 20_792, place: Below, glyph: "▲", color: "green", tip: "" }, { id: "b", day: 20_700, place: Rail, glyph: "", color: "grey", tip: "" }]
	# A Saturday's mark goes on Monday's bar; one before the bars shown is left out.
	Candles.place(bars, marks, frame, drawing).map(|placed| placed.id) == ["a"] and !drawing.up.is_empty() and !drawing.down.is_empty()
}

expect {
	pair = [{ day: 1, open: 5.0, high: 5.0, low: 5.0, close: 5.0, volume: 0.0, value: 0.0 }, { day: 2, open: 5.0, high: 6.0, low: 5.0, close: 6.0, volume: 0.0, value: 0.0 }]
	frame = { width: 300.0, left: 100.0, right: 300.0, top: 0.0, bottom: 100.0, lower_top: 110.0, lower_bottom: 120.0, height: 130.0 }
	steps = Candles.draw(Candles.bars(pair, Day), frame, { lower: Volume, format: |x| Format.num(x, 0), look: Steps })
	# Two bars 100 wide: the first at its close across the first slot, then up to the second's and across it.
	steps.up == "" and steps.up_wicks == "" and steps.line.starts_with("M100 ") and steps.line.contains("H200V") and steps.line.ends_with("H300")
}

# 2026-10-01 is day 20_727: the one quarter that begins in the last months of 2026.
expect Candles.quarters(20_700, 20_800) == [{ day: 20_727, year: 2026, quarter: 4 }]
expect Candles.quarters(20_727, 20_727).len() == 1
expect Candles.quarters(20_728, 20_800) == []
expect Candles.quarters(20_454, 20_800).map(|each| each.quarter) == [1, 2, 3, 4]

expect {
	bars = Candles.bars(sample, Day)
	frame = Candles.layout(1000.0)
	slot = (frame.right - frame.left) / 4.0
	# A Sunday's rule stands at the left of Monday's bar, the third; one before the bars is left out,
	# and so is a second on the same bar.
	made = Candles.rules(bars, [{ day: 20_793, label: "Q" }, { day: 20_792, label: "P" }, { day: 20_700, label: "old" }], frame, slot)
	made.path == "M${Format.coord(frame.left + 2.0 * slot)} ${Format.coord(frame.top)}V${Format.coord(frame.lower_bottom)}" and made.labels.map(|each| each.label) == ["P"]
}

expect {
	bars = Candles.bars(sample, Day)
	frame = Candles.layout(200.0)
	# Rules a few pixels apart keep their lines and lose their words.
	made = Candles.rules(bars, [{ day: 20_790, label: "a" }, { day: 20_791, label: "b" }], frame, 15.0)
	made.labels == [] and made.path.contains("V") and !made.path.is_empty()
}
