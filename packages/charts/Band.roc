## Bands: `count` equal slots across a range, one for each bar, with `padding` (a share of each
## slot, 0 to 1) left empty, half on each side of the bar. A count and a slot may be fractions: a
## chart gliding from seven bars to six has six and a half slots on the way, and a bar moving from
## the first slot to the third is in slot 1.5 halfway there.
Band := { count : Dec, range : (Dec, Dec), padding : Dec }.{

	## Two bands are the same when their counts, ranges and paddings are: a memo of one (D-109)
	## tells no one of bands computed again the same.
	is_eq : Band, Band -> Bool
	is_eq = |a, b| a.count == b.count and a.range == b.range and a.padding == b.padding

	## `count` slots across `range`, a `padding` share of each left empty.
	band : Dec, (Dec, Dec), Dec -> Band
	band = |count, range, padding| { count, range, padding: Dec.min(Dec.max(padding, 0.0), 1.0) }

	## How wide a slot is: the range shared out.
	slot : Band -> Dec
	slot = |self| {
		(r0, r1) = self.range
		if (self.count <= 0.0) 0.0 else (r1 - r0) / self.count
	}

	## How wide a bar is: its slot, less the padding.
	width : Band -> Dec
	width = |self| self.slot() * (1.0 - self.padding)

	## Where the bar in slot `index` starts.
	at : Band, Dec -> Dec
	at = |self, index| {
		(r0, _) = self.range
		r0 + self.slot() * (index + self.padding / 2.0)
	}

	## Which of the slots `place` is in, or the nearest, past either end: 0 for the first.
	slot_at : Band, Dec -> U64
	slot_at = |self, place| {
		(r0, _) = self.range
		if self.count < 1.0 {
			0
		} else {
			nth = ((place - r0) / self.slot()).floor()
			Dec.max(0.0, Dec.min(nth, self.count - 1.0)).to_u64_wrap()
		}
	}

	## The middle of slot `index`: where its label goes.
	center : Band, Dec -> Dec
	center = |self, index| {
		(r0, _) = self.range
		r0 + self.slot() * (index + 0.5)
	}
}

expect Band.band(4, (0.0, 400.0), 0.2).slot() == 100.0
expect Band.band(4, (0.0, 400.0), 0.2).width() == 80.0
expect Band.band(4, (0.0, 400.0), 0.2).at(0) == 10.0
expect Band.band(4, (0.0, 400.0), 0.2).at(3) == 310.0
expect [-9.0, 0.0, 99.0, 100.0, 399.0, 400.0, 900.0].map(|place| Band.band(4, (0.0, 400.0), 0.2).slot_at(place)) == [0, 0, 0, 1, 3, 3, 3]
expect Band.band(0, (0.0, 400.0), 0.2).slot_at(7.0) == 0
expect Band.band(4, (0.0, 400.0), 0.2).center(1) == 150.0
expect Band.band(4, (40.0, 440.0), 0.0).at(2) == 240.0
expect Band.band(0, (0.0, 400.0), 0.2).width() == 0.0
expect Band.band(2, (0.0, 100.0), 7.0).width() == 0.0
expect Band.band(6.5, (0.0, 650.0), 0.0).at(1.5) == 150.0
