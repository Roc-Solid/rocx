## A chart over time on its way from some points to others: more of them, fewer, or some of each. The
## points of both are drawn meanwhile, each where its `x` puts it, so days added before the first come
## in from the left as the axis makes room for them, and those left out go out the same way.
Glide := [].{

	## Where an `x` is among a line's points: on or after one of them (its place in the list, and how far
	## to the next, 0 to 1), or past the line's ends.
	Spot : [On(U64, Dec), Outside]

	## The `x`s of both, left to right, each once. Each list goes left to right itself.
	together : List(Dec), List(Dec) -> List(Dec)
	together = |was, now| {
		var $all = List.with_capacity(was.len() + now.len())
		var $i = 0
		var $j = 0
		while $i < was.len() or $j < now.len() {
			match (was.get($i), now.get($j)) {
				(Ok(a), Ok(b)) => {
					$all = $all.append(Dec.min(a, b))
					$i = if (a <= b) $i + 1 else $i
					$j = if (b <= a) $j + 1 else $j
				}
				(Ok(a), Err(_)) => {
					$all = $all.append(a)
					$i = $i + 1
				}
				(Err(_), Ok(b)) => {
					$all = $all.append(b)
					$j = $j + 1
				}
				(Err(_), Err(_)) => {
					$i = $i + 1
				}
			}
		}
		$all
	}

	## Where each of `places` is among `xs`, both left to right.
	spots : List(Dec), List(Dec) -> List(Glide.Spot)
	spots = |xs, places| {
		var $found = List.with_capacity(places.len())
		var $i = 0
		for place in places {
			# The last point at or before the place.
			while (xs.get($i + 1) ?? place + 1.0) <= place {
				$i = $i + 1
			}
			spot =
				match (xs.get($i), xs.get($i + 1)) {
					(Ok(at), _) if at == place => On($i, 0.0)
					(Ok(at), Ok(next)) if at < place => On($i, (place - at) / (next - at))
					_ => Outside
				}
			$found = $found.append(spot)
		}
		$found
	}

	## The spots of `count` points in their own list: each on itself.
	each : U64 -> List(Glide.Spot)
	each = |count| List.repeat(0.0, count).map_with_index(|_, i| On(i, 0.0))

	## A line's value at a spot, straight between two of its points.
	value : List(Dec), Glide.Spot -> Try(Dec, [Outside])
	value = |values, spot|
		match spot {
			On(i, part) => {
				here = values.get(i) ?? 0.0
				Ok(if (part == 0.0) here else here + ((values.get(i + 1) ?? here) - here) * part)
			}
			Outside => Err(Outside)
		}

	## Whether an axis from `drawn`'s one end to its other is still so much longer than `goal`'s, which it is
	## closing to, that the goal's ticks would stand on each other: they show once they are over half as
	## far apart as they will be.
	crowded : (Dec, Dec), (Dec, Dec) -> Bool
	crowded = |(d0, d1), (g0, g1)| Dec.abs(g1 - g0) < 0.6 * Dec.abs(d1 - d0)

	## Whether points at `was` can glide to points at `now`: as many of them, each to its own, or some
	## of them the same.
	reaches : List(Dec), List(Dec) -> Bool
	reaches = |was, now| was.len() == now.len() or Glide.together(was, now).len() < was.len() + now.len()
}

expect Glide.together([-2.0, -1.0, 0.0], [-1.0, 0.0]) == [-2.0, -1.0, 0.0]
expect Glide.together([0.0, 2.0], [1.0, 2.0, 3.0]) == [0.0, 1.0, 2.0, 3.0]
expect Glide.together([], [1.0]) == [1.0] and Glide.together([], []) == []
expect Glide.spots([0.0, 2.0, 4.0], [-1.0, 0.0, 1.0, 2.0, 4.0, 5.0]) == [Outside, On(0, 0.0), On(0, 0.5), On(1, 0.0), On(2, 0.0), Outside]
expect Glide.spots([], [1.0]) == [Outside]
expect Glide.spots([0.0, 1.0], [0.0, 1.0]) == Glide.each(2)
expect Glide.value([10.0, 20.0], On(0, 0.5)) == Ok(15.0) and Glide.value([10.0, 20.0], On(1, 0.0)) == Ok(20.0) and Glide.value([10.0], Outside) == Err(Outside)
expect Glide.crowded((0.0, 30.0), (24.0, 30.0)) and !Glide.crowded((21.0, 30.0), (24.0, 30.0)) and !Glide.crowded((24.0, 30.0), (0.0, 30.0))
# A week becoming a month shares the week; two weeks far apart share nothing, but are as long.
expect Glide.reaches([5.0, 6.0], [3.0, 4.0, 5.0, 6.0]) and Glide.reaches([1.0, 2.0], [8.0, 9.0])
expect !Glide.reaches([1.0, 2.0], [7.0, 8.0, 9.0]) and !Glide.reaches([], [1.0])
