import Host

## Chance, in the browser: random numbers from its cryptographic source
## (`crypto.getRandomValues`), under the server platform's names and types, so a component's
## handler reads them on both (D-249). A key made in the browser, say, for a row it shows before
## the server has it (packages/crypto's `Uuid`):
##
## ```roc
## key = Uuid.v4(Random.bytes!(16)) # in a handler
## ```
##
## Read it in a handler, an effect's apply or a timer's tick, never while rendering: the server
## rendered the page with chance of its own, so markup made from it would differ from what the
## server sent, and hydration would refuse it. On a phone, the numbers are its shell's.
Random := [].{

	## A random U64. Always `Ok`: the `Try` is the server's shape.
	seed_u64! : () => Try(U64, [RandomErr(Str)])
	seed_u64! = || Ok(Host.random_u64!({}))

	## `count` random bytes: a key, an id.
	bytes! : U64 => List(U8)
	bytes! = |count| {
		var $bytes = List.with_capacity(count)
		while $bytes.len() < count {
			# A word's 8 bytes, as many as are still wanted.
			word = Host.random_u64!({})
			var $shift = 0.U8
			while $shift < 64 and $bytes.len() < count {
				$bytes = $bytes.append(word.shr_zf_wrap($shift).to_u8_wrap())
				$shift = $shift + 8
			}
		}
		$bytes
	}
}
