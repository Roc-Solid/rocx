import ActorTimers
Actor := [].{
	kind.Kind(key, state) : where [kind.name : () -> Str, kind.initial : key -> state]
	key.Keyed : where [key.to_str : key -> Str, key.from_quote : Str -> Try(key, [BadQuotedBytes(Str)])]
	Me(kind, key, state) := { key : key, named : Str }.{
		after! : Actor.Me(kind, key, state), U64, Actor.Method(kind, context, input, reply), input => Actor.Timer
			where [kind.Kind(key, state), input.Json.Encodable([])]
		after! = |Actor.Me.({ named, .. }), ms, called, input| {
			Kind : kind
			ActorTimers.set!(Kind.name(), named, ms, Actor.call_of(called.name_of(), input))
		}
	}
	Turn(kind, context, key, state, input) : { me : Actor.Me(kind, key, state), context : context, state : state, input : input }
	Method(kind, context, input, reply) := { name : Str, lane : Actor.Lane, run! : context, Str, Str, Str => Try({ state : Str, reply : Str }, Str) }.{
		name_of = |Actor.Method.({ name, .. })| name
		tell_after! : Actor.Method(kind, context, input, reply), key, U64, input => Actor.Timer
			where [kind.Kind(key, state), key.Keyed, input.Json.Encodable([])]
		tell_after! = |Actor.Method.({ name, .. }), key, ms, input| {
			Kind : kind
			ActorTimers.set!(Kind.name(), key.to_str(), ms, Actor.call_of(name, input))
		}
	}
	Timer : U64
	Lane : [Normal, Urgent]
	method : Str, (Actor.Turn(kind, context, key, state, input) => { state : state, reply : reply }) -> Actor.Method(kind, context, input, reply)
		where [kind.Kind(key, state), key.Keyed, state.Json.Encodable([]), state.Json.Parseable([InvalidJson(Str)]), input.Json.Parseable([InvalidJson(Str)]), reply.Json.Encodable([])]
	method = |name, step!| made(name, Normal, step!)
	urgent : Str, (Actor.Turn(kind, context, key, state, input) => { state : state, reply : reply }) -> Actor.Method(kind, context, input, reply)
		where [kind.Kind(key, state), key.Keyed, state.Json.Encodable([]), state.Json.Parseable([InvalidJson(Str)]), input.Json.Parseable([InvalidJson(Str)]), reply.Json.Encodable([])]
	urgent = |name, step!| made(name, Urgent, step!)
	call_of : Str, input -> Str
		where [input.Json.Encodable([])]
	call_of = |name, input| "${name}\n${Json.to_str(input)}"
}
made : Str, Actor.Lane, (Actor.Turn(kind, context, key, state, input) => { state : state, reply : reply }) -> Actor.Method(kind, context, input, reply)
	where [kind.Kind(key, state), key.Keyed, state.Json.Encodable([]), state.Json.Parseable([InvalidJson(Str)]), input.Json.Parseable([InvalidJson(Str)]), reply.Json.Encodable([])]
made = |name, lane, step!| Actor.Method.({ name, lane, run!: |context, named, kept, sent| turn!(name, step!, context, named, kept, sent) })
turn! : Str, (Actor.Turn(kind, context, key, state, input) => { state : state, reply : reply }), context, Str, Str, Str => Try({ state : Str, reply : Str }, Str)
	where [kind.Kind(key, state), key.Keyed, state.Json.Encodable([]), state.Json.Parseable([InvalidJson(Str)]), input.Json.Parseable([InvalidJson(Str)]), reply.Json.Encodable([])]
turn! = |name, run!, context, named, kept, sent| {
	Kind : kind
	Key : key
	kind_name = Kind.name()
	key =
		match Key.from_quote(named) {
			Ok(read) => read
			Err(BadQuotedBytes(why)) => return Err("${kind_name} ${named}: not one of its keys: ${why}")
		}
	state =
		if kept.is_empty() {
			Ok(Kind.initial(key))
		} else {
			match Json.parse(kept) {
				Ok(parsed) => Ok(parsed)
				Err(InvalidJson(why)) => Err("${kind_name} ${named}: its state isn't what its kind keeps: ${why}")
			}
		}
	input =
		match Json.parse(sent) {
			Ok(parsed) => Ok(parsed)
			Err(InvalidJson(why)) => Err("${kind_name} ${named}: an input its ${name} doesn't take: ${why}")
		}
	match (state, input) {
		(Ok(now), Ok(given)) => {
			me = Actor.Me.({ key, named })
			answered = run!({ me, context, state: now, input: given })
			Ok({ state: Json.to_str(answered.state), reply: Json.to_str(answered.reply) })
		}
		(Err(why), _) => Err(why)
		(_, Err(why)) => Err(why)
	}
}