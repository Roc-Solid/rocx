## Where an axis's ticks go: on round numbers, 1, 2 or 5 times a power of ten, about as many as
## asked for. Counted in `Dec`, so the ticks from 0 to 1 are 0.2, 0.4, 0.6 and 0.8, exactly.
Ticks := [].{

	## The step between about `count` ticks from `from` to `to`: `Ticks.step(0.0, 100.0, 5)` is
	## 20, `Ticks.step(0.0, 1.0, 4)` is 0.2. Nothing to span (or no ticks wanted) is a step of 0.
	step : Dec, Dec, U64 -> Dec
	step = |from, to, count| {
		span = Dec.abs(to - from)
		if span == 0.0 or count == 0 {
			0.0
		} else {
			raw = span / count.to_dec()
			power = power_of_ten(raw)
			ratio = raw / power
			# Round in proportion: 7.07 is about √50, between 5 and 10; 3.16 √10; 1.41 √2.
			if ratio >= 7.07 {
				power * 10.0
			} else if ratio >= 3.16 {
				power * 5.0
			} else if ratio >= 1.41 {
				power * 2.0
			} else {
				power
			}
		}
	}

	## About `count` ticks from `from` to `to`: every multiple of the step between them, ends
	## included. `Ticks.between(0.0, 10.0, 5)` is `[0, 2, 4, 6, 8, 10]`.
	between : Dec, Dec, U64 -> List(Dec)
	between = |from, to, count| {
		low = Dec.min(from, to)
		high = Dec.max(from, to)
		size = Ticks.step(low, high, count)
		if size == 0.0 {
			[low]
		} else {
			last = Dec.floor(high / size)
			var $ticks = []
			var $k = Dec.ceiling(low / size)
			while $k <= last {
				$ticks = $ticks.append($k * size)
				$k = $k + 1.0
			}
			$ticks
		}
	}

	## The ticks for these `values`: `between`'s, on whole numbers alone while every value is one, as
	## there is no half a visit: from 0 to 3 they are 0, 1, 2 and 3, not every half.
	for_values : Dec, Dec, U64, List(Dec) -> List(Dec)
	for_values = |from, to, count, values| {
		ticks = Ticks.between(from, to, count)
		if (values.all(whole)) ticks.keep_if(whole) else ticks
	}

	## `from` and `to` widened to ticks, so an axis starts and ends on one: `Ticks.nice(3.0,
	## 97.0, 5)` is `(0, 100)`.
	nice : Dec, Dec, U64 -> (Dec, Dec)
	nice = |from, to, count| {
		# Widening can change the step (12 to 99 in 20s is 0 to 100, which is in 20s too; but not
		# always), so widen again until it doesn't.
		var $low = Dec.min(from, to)
		var $high = Dec.max(from, to)
		var $tries = 0
		var $settled = Bool.False
		while !$settled and $tries < 4 {
			size = Ticks.step($low, $high, count)
			if size == 0.0 {
				$settled = Bool.True
			} else {
				low = Dec.floor($low / size) * size
				high = Dec.ceiling($high / size) * size
				$settled = low == $low and high == $high
				$low = low
				$high = high
			}
			$tries = $tries + 1
		}
		if from <= to {
			($low, $high)
		} else {
			($high, $low)
		}
	}
}

## Whether a number is a whole one.
whole : Dec -> Bool
whole = |value| Dec.round(value) == value

## The power of ten at or under `raw`: 18.8 → 10, 0.25 → 0.1. A `Dec` goes no finer than 10⁻¹⁸.
power_of_ten : Dec -> Dec
power_of_ten = |raw| {
	var $power = 1.0
	while $power <= raw / 10.0 {
		$power = $power * 10.0
	}
	while $power > raw and $power > 0.000000000000000001 {
		$power = $power / 10.0
	}
	$power
}

expect Ticks.step(0.0, 100.0, 5) == 20.0
expect Ticks.step(0.0, 1.0, 4) == 0.2
expect Ticks.step(0.0, 1.0, 10) == 0.1
expect Ticks.step(0.0, 7.0, 5) == 1.0
expect Ticks.step(0.0, 0.0, 5) == 0.0
expect Ticks.step(-50.0, 50.0, 4) == 20.0
expect Ticks.between(0.0, 10.0, 5) == [0.0, 2.0, 4.0, 6.0, 8.0, 10.0]
expect Ticks.between(0.0, 1.0, 5) == [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]
expect Ticks.between(0.1, 0.35, 5) == [0.1, 0.15, 0.2, 0.25, 0.3, 0.35]
expect Ticks.between(10.0, 0.0, 5) == [0.0, 2.0, 4.0, 6.0, 8.0, 10.0]
expect Ticks.between(-3.0, 3.0, 3) == [-2.0, 0.0, 2.0]
expect Ticks.between(4.0, 4.0, 5) == [4.0]
# Along a line chart's bottom: a week of days since 1970, a day apart; a day's half hours, counted
# back from now in hours, five apart.
expect Ticks.between(20777.0, 20783.0, 5) == [20777.0, 20778.0, 20779.0, 20780.0, 20781.0, 20782.0, 20783.0]
expect Ticks.between(-23.5, 0.0, 5) == [-20.0, -15.0, -10.0, -5.0, 0.0]
expect Ticks.between(0.0, 23.0, 5) == [0.0, 5.0, 10.0, 15.0, 20.0]
# Of counts, whole numbers alone; of amounts, what fits; of nothing, whole ones too.
expect Ticks.for_values(0.0, 3.0, 5, [1.0, 3.0]) == [0.0, 1.0, 2.0, 3.0]
expect Ticks.for_values(0.0, 3.0, 5, [1.0, 2.5]) == [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0]
expect Ticks.for_values(0.0, 1.0, 5, []) == [0.0, 1.0]
expect Ticks.nice(3.0, 97.0, 5) == (0.0, 100.0)
expect Ticks.nice(0.0, 113.0, 5) == (0.0, 120.0)
expect Ticks.nice(97.0, 3.0, 5) == (100.0, 0.0)
expect Ticks.nice(-0.37, 0.92, 5) == (-0.4, 1.0)
