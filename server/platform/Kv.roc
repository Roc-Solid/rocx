import Host

## The server's key-value store: values by key, kept in its memory for as long as you say, or
## until it stops. Never written anywhere, so a restart forgets them all: for what is cheap to lose
## and read often (a rate limit's counts, a cache, a one-time token, the dev mailbox). What must
## last goes in the database (`Db`).
##
## A value is any type JSON can write, kept as JSON and read back as the type its reader asks for.
## Each operation is atomic: two requests incrementing one counter both count, two adding one key
## let one in, a value taken is taken once, and two updating one value both change it (`update!`).
## A key names its owner first, by convention (`email:mailbox`, `guard:login:203.0.113.7`), so a
## package's keys never meet an app's.
##
## The store holds 64 MiB (`--kv-max-mb`, or `KV_MAX_MB`); past that the least recently read or
## written values go, so a cache can't grow without end. One instance of an app means one store.
Kv := [].{

	## How long a value is kept: `ttl_ms` milliseconds; 0, the default, until the server stops.
	Opts := { ttl_ms : U64 ?? 0 }

	## A list's: how many of its newest values it keeps, and how long the list is kept from when it
	## is made (0, the default: until the server stops).
	ListOpts := { keep : U64, ttl_ms : U64 ?? 0 }

	## Keeps `value` under `key` for as long as `opts` says, replacing what was there (and its time
	## to live).
	set! : Str, value, Opts => {} where [value.Json.Encodable([])]
	set! = |key, value, opts| Host.kv_set!(key, Json.to_str(value), opts.ttl_ms)

	## The value under `key`. `NotFound` when there is none, or it has expired; `BadValue` when what
	## is there isn't the type asked for (with why).
	get! : Str => Try(value, [NotFound, BadValue(Str)]) where [value.Json.Parseable([InvalidJson(Str)])]
	get! = |key|
		match Host.kv_get!(key) {
			Err(_) => Err(NotFound)
			Ok(text) => parsed(key, text)
		}

	## Forgets `key`. One that isn't there is forgotten already.
	delete! : Str => {}
	delete! = |key| Host.kv_delete!(key)

	## The value under `key`, forgotten as it is read: of two requests taking it at once, one gets
	## it and the other `NotFound`. What one-time tokens are made of (OAuth's state, a sign-in
	## link's nonce).
	take! : Str => Try(value, [NotFound, BadValue(Str)]) where [value.Json.Parseable([InvalidJson(Str)])]
	take! = |key|
		match Host.kv_take!(key) {
			Err(_) => Err(NotFound)
			Ok(text) => parsed(key, text)
		}

	## Keeps `value` under `key` only if nothing is there (or what was has expired): `Exists`
	## otherwise. Of two requests adding one key at once, one gets `Ok`: a claim, or a request
	## seen once (an idempotency key).
	add! : Str, value, Opts => Try({}, [Exists]) where [value.Json.Encodable([])]
	add! = |key, value, opts| if (Host.kv_add!(key, Json.to_str(value), opts.ttl_ms)) Ok({}) else Err(Exists)

	## Changes the value under `key` with `change`, as one step as far as anyone else can tell (D-043,
	## D-207): what is there (`start` when nothing is, or it has expired) is read and given to
	## `change`, which answers the next value and what the call answers (`out`); the next value is
	## kept, for as long as `opts` says, only if nothing changed the key meanwhile. If something did,
	## it is read and changed again, so `change` may run more than once: keep it pure. When `change`
	## refuses (`Err`), nothing is written and the call answers `Refused` with why.
	##
	## ```roc
	## Kv.update!("visits", 0, |count| Ok({ value: count + 1, out: count + 1 }), {})?    # 42
	##
	## # A claim: refused while another holds it.
	## Kv.update!("lease:${card}", "", |holder| if (holder == "" or holder == me) Ok({ value: me, out: {} }) else Err(HeldBy(holder)), { ttl_ms: 30_000 })
	## ```
	##
	## A next value that is what was there is written again only to renew a time to live
	## (`ttl_ms` > 0); with none, nothing is written. A change that keeps losing to others isn't
	## starved: after three lost tries each waits a moment first, up to 4 ms chosen at random, so
	## writers that keep colliding spread out instead of trying again in step; after a thousand lost
	## tries it gives up, `Busy`, nothing written. `BadValue` when what is there isn't the type
	## (nothing written).
	update! : Str, value, (value -> Try({ value : value, out : out }, err)), Opts => Try(out, [Busy, BadValue(Str), Refused(err)]) where [value.Json.Encodable([]), value.Json.Parseable([InvalidJson(Str)])]
	update! = |key, start, change, opts| {
		var $tries = 0
		while $tries < update_tries {
			if $tries >= 3 {
				Host.sleep!(spread!(4))
			}
			read = Host.kv_get!(key)
			(was, text) =
				match read {
					Ok(found) =>
						match parsed(key, found) {
							Ok(value) => (value, found)
							Err(NotFound) => (start, "")
							Err(BadValue(why)) => return Err(BadValue(why))
						}
					Err(_) => (start, "")
				}
			next =
				match change(was) {
					Ok(changed) => changed
					Err(why) => return Err(Refused(why))
				}
			written = Json.to_str(next.value)
			kept =
				if read.is_ok() and written == text and opts.ttl_ms == 0 {
					Bool.True
				} else if read.is_ok() {
					Host.kv_swap!(key, text, written, opts.ttl_ms)
				} else {
					Host.kv_add!(key, written, opts.ttl_ms)
				}
			if kept {
				return Ok(next.out)
			}
			$tries = $tries + 1
		}
		Err(Busy)
	}

	## Adds `by` to the integer under `key`, starting from 0 when there is none: the new value. A
	## new counter's time to live starts then and isn't moved by later increments, so
	## `increment!(key, 1, { ttl_ms: 60_000 })` counts in windows of a minute (a rate limit).
	## `NotAnInteger` when what is there is something else.
	increment! : Str, I64, Opts => Try(I64, [NotAnInteger(Str)])
	increment! = |key, by, opts|
		match Host.kv_increment!(key, by, opts.ttl_ms) {
			Ok(text) =>
				match I64.from_str(text) {
					Ok(now) => Ok(now)
					Err(_) => Err(NotAnInteger("${key} holds ${text}"))
				}
			Err(why) => Err(NotAnInteger(why))
		}

	## Puts `value` at the front of the list under `key`, keeping its newest `keep` (at least one).
	## A value that isn't a list is replaced by one. A new list's time to live starts then.
	push! : Str, value, ListOpts => {} where [value.Json.Encodable([])]
	push! = |key, value, opts| Host.kv_push!(key, Json.to_str(value), opts.keep, opts.ttl_ms)

	## The list under `key`, newest first; empty when there is none, or it has expired.
	list! : Str => Try(List(value), [BadValue(Str)]) where [value.Json.Parseable([InvalidJson(Str)])]
	list! = |key|
		match Host.kv_get!(key) {
			Err(_) => Ok([])
			Ok(text) =>
				match Json.parse(text) {
					Ok(values) => Ok(values)
					Err(InvalidJson(why)) => Err(BadValue("${key}: ${why}"))
				}
		}
}

## How many times `update!` reads and changes a value that others keep changing before it gives up.
update_tries : U64
update_tries = 1000

## A wait of 0 to `most` milliseconds, chosen at random: `update!`'s, so writers that collide
## don't try again in step.
spread! : U64 => U64
spread! = |most|
	match Host.random_bytes!(1) {
		[byte] => byte.to_u64() % (most + 1)
		_ => most
	}

## What is under `key`, as the type its reader asks for.
parsed : Str, Str -> Try(value, [NotFound, BadValue(Str)]) where [value.Json.Parseable([InvalidJson(Str)])]
parsed = |key, text|
	match Json.parse(text) {
		Ok(value) => Ok(value)
		Err(InvalidJson(why)) => Err(BadValue("${key}: ${why}"))
	}
