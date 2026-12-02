import pf.Kv
import RateLimit
import Tally

## What the guards keep between requests: each rate limit's tallies, in `shards` pieces (a hit
## reads and writes one, a few hundred clients at most), in the server's memory (`Kv`, D-043),
## under `guard:<limit>/<shard>`. A hit reads its tally, decides, and keeps the next one
## (`Kv.update!`): of two requests at once, one wins and the other reads again, so no hit is lost and
## nothing is written to the database. A restart starts every limit again.
Kept := [].{

	## Into how many tallies a limit's clients are split.
	shards : U64
	shards = 64

	## One more request from `key`, under the limit called `name`: what `policy` says, keeping at
	## most `max_keys` clients for it. An `Err` when the tally kept changing under it (`Kv.update!`'s
	## `Busy`) or isn't one: the caller lets the request through, rather than refuse everyone.
	hit! : Str, RateLimit, Str, I64, U64 => Try(RateLimit.Decision, [KeptErr(Str)])
	hit! = |name, policy, key, now, max_keys| {
		at = "guard:${name}/${Tally.shard(key, Kept.shards).to_str()}"
		room = U64.max(max_keys // Kept.shards, 1)
		hit = |text| {
			{ decision, tally } = Tally.hit(Tally.from_str(text), policy, key, now, room)
			Ok({ value: tally.to_str(), out: decision })
		}
		decided : Try(RateLimit.Decision, [Busy, BadValue(Str), Refused([])])
		decided = Kv.update!(at, "", hit, {})
		match decided {
			Ok(decision) => Ok(decision)
			Err(Busy) => Err(KeptErr("${at} kept changing while a hit tried"))
			Err(BadValue(why)) => Err(KeptErr(why))
		}
	}
}
