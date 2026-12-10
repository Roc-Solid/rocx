import time.Moment

## Events as PostHog takes them, sent many at once to its batch endpoint (`POST <host>/batch/`, with
## the project's key): an error is an `$exception` event (`exception`); what the app tracks, a page
## view and who someone is are events of their own (`tracked`). One nobody known caused is sent with
## a distinct id of its own (a visitor's, or the event's id) and `$process_person_profile` false, so
## it makes no person.
Event := [].{

	## What the package keeps of one error until it is sent.
	##
	## - `kind`: the exception's type (`ServerError`, `Error`, `JobFailed`, a browser's `TypeError`).
	## - `handled`: whether the app dealt with it (`capture!`) or it ended something (a 5xx answer, a
	##   job failed for good, an error nothing caught in a browser).
	## - `source`: where it happened (`Source`).
	## - `place`: the route's pattern, the page's path or the job's kind; "" for none.
	## - `method` ("" for none) and `status` (the answer's; 0 for none).
	## - `user`: who, as the app names them; "" for nobody known.
	## - `fields`: the app's fields, a JSON object.
	## - `stack`: a browser's stack, as it gave it; "" for none.
	## - `session`: the PostHog session a browser's error happened in (posthog-js's, when the page
	##   runs it), which ties it to the session's replay; "" for none.
	## - `id`: the event's own id (a UUID).
	Problem : {
		kind : Str,
		message : Str,
		handled : Bool,
		source : Source,
		place : Str,
		method : Str,
		status : U16,
		user : Str,
		fields : Str,
		stack : Str,
		session : Str,
		fingerprint : Str,
		at_ms : I64,
		id : Str,
	}

	## What the package keeps of an event the app tracks (`PostHog.track!`), a page view
	## (`PostHog.middleware`, with `pageviews`) or who someone is (`PostHog.identify!`) until it is sent.
	##
	## - `event`: its name (`post scheduled`, `$pageview`, `$identify`).
	## - `user`: who, as the app names them; "" for nobody known.
	## - `visitor`: for nobody known, a distinct id that stays the same for one visitor for a day
	##   (a page view's), or "" for none (the event's id is used).
	## - `properties`: the app's properties and the package's, a JSON object.
	## - `set`: the person's properties to set (`$set`), a JSON object; "" for none.
	## - `id`: the event's own id (a UUID).
	Tracked : {
		event : Str,
		user : Str,
		visitor : Str,
		properties : Str,
		set : Str,
		at_ms : I64,
		id : Str,
	}

	## The batch endpoint's body: the project's `key`, and each problem an event. `release` (the
	## app's version, a commit) goes on each, when there is one.
	batch : Str, Str, List(Problem) -> Str
	batch = |key, release, problems| Event.body(key, problems.map(|problem| Event.exception(release, problem)))

	## The batch endpoint's body: the project's `key`, and the events, each written already
	## (`exception`, `tracked`).
	body : Str, List(Str) -> Str
	body = |key, events| "{\"api_key\":${quoted(key)},\"historical_migration\":false,\"batch\":[${Str.join_with(events, ",")}]}"

	## An event the app tracked, a page view or an `$identify`: the app's properties first, then the
	## package's (who, its library, the release, where PostHog shouldn't look up a place), so the
	## package's win. The server sends it, so PostHog would place everyone where the server is:
	## `$geoip_disable` stops that.
	tracked : Str, Tracked -> Str
	tracked = |release, event| {
		nobody = event.user.is_empty()
		who = if (!nobody) event.user else if (event.visitor.is_empty()) event.id else event.visitor
		given = inside(event.properties)
		properties =
			[
				if (given.is_empty()) Err(None) else Ok(given),
				Ok("\"distinct_id\":${quoted(who)}"),
				if (nobody) Ok("\"$process_person_profile\":false") else Err(None),
				Ok("\"$lib\":\"rocx-posthog\""),
				Ok("\"$geoip_disable\":true"),
				property("release", release),
				if (event.set.is_empty() or event.set == "{}") Err(None) else Ok("\"$set\":${event.set}"),
			].keep_oks(|each| each)
		"{\"event\":${quoted(event.event)},\"uuid\":${quoted(event.id)},\"timestamp\":${quoted(Moment.to_iso_str(event.at_ms))},\"properties\":{${Str.join_with(properties, ",")}}}"
	}

	## Where an error happened: the server (an answer, `capture!`), a browser, or a job. Sent as the
	## event's `source` property, `server`, `browser` or `job` (`source_name`).
	Source : [Server, Browser, Job]

	## A source as the event's `source` property and the fingerprint name it.
	source_name : Source -> Str
	source_name = |source|
		match source {
			Server => "server"
			Browser => "browser"
			Job => "job"
		}

	## One problem as an `$exception` event.
	exception : Str, Problem -> Str
	exception = |release, problem| {
		nobody = problem.user.is_empty()
		who = if (nobody) problem.id else problem.user
		mechanism = "{\"handled\":${bool(problem.handled)},\"synthetic\":false}"
		frame =
			if problem.place.is_empty() {
				""
			} else {
				function = if (problem.method.is_empty()) problem.place else "${problem.method} ${problem.place}"
				lang =
					match problem.source {
						Browser => "javascript"
						Server | Job => "roc"
					}
				",\"stacktrace\":{\"type\":\"raw\",\"frames\":[{\"platform\":\"custom\",\"lang\":${quoted(lang)},\"function\":${quoted(function)},\"filename\":${quoted(problem.place)},\"in_app\":true}]}"
			}
		exception_list = "[{\"type\":${quoted(problem.kind)},\"value\":${quoted(problem.message)},\"mechanism\":${mechanism}${frame}}]"
		properties =
			[
				Ok("\"distinct_id\":${quoted(who)}"),
				if (nobody) Ok("\"$process_person_profile\":false") else Err(None),
				Ok("\"$exception_list\":${exception_list}"),
				Ok("\"$exception_fingerprint\":${quoted(problem.fingerprint)}"),
				Ok("\"$lib\":\"rocx-posthog\""),
				Ok("\"source\":${quoted(Event.source_name(problem.source))}"),
				property("place", problem.place),
				property("method", problem.method),
				if (problem.status == 0) Err(None) else Ok("\"status\":${problem.status.to_str()}"),
				property("release", release),
				if (problem.fields == "{}" or problem.fields.is_empty()) Err(None) else Ok("\"fields\":${problem.fields}"),
				property("stack", problem.stack),
				property("$session_id", problem.session),
			].keep_oks(|each| each)
		"{\"event\":\"$exception\",\"uuid\":${quoted(problem.id)},\"timestamp\":${quoted(Moment.to_iso_str(problem.at_ms))},\"properties\":{${Str.join_with(properties, ",")}}}"
	}

	## A version 4 UUID from 16 random bytes (`Random.bytes!(16)`): `3f2a9c1e-8b7d-4e2a-9c1e-0b7d4e2a9c1e`.
	uuid : List(U8) -> Str
	uuid = |bytes| {
		var $out = []
		var $at = 0
		for each in bytes.take_first(16) {
			byte =
				if $at == 6 {
					each.bitwise_and(0x0f).bitwise_or(0x40)
				} else if $at == 8 {
					each.bitwise_and(0x3f).bitwise_or(0x80)
				} else {
					each
				}
			$out = if ($at == 4 or $at == 6 or $at == 8 or $at == 10) $out.append('-') else $out
			$out = $out.append(hex_digit(byte // 16)).append(hex_digit(byte % 16))
			$at = $at + 1
		}
		Str.from_utf8_lossy($out)
	}
}

## What is between a JSON object's braces (`{"a":1}` is `"a":1`); "" for an empty one, or text that
## isn't an object.
inside : Str -> Str
inside = |object| {
	trimmed = object.trim()
	if (trimmed.starts_with("{") and trimmed.ends_with("}")) trimmed.drop_prefix("{").drop_suffix("}").trim() else ""
}

expect inside("{\"a\":1}") == "\"a\":1"
expect inside(" {} ") == ""
expect inside("[1]") == ""

## A JSON string.
quoted : Str -> Str
quoted = |text| Json.to_str(text)

bool : Bool -> Str
bool = |value| if (value) "true" else "false"

## A property holding `value`, or none when it is "".
property : Str, Str -> Try(Str, [None])
property = |name, value| if (value.is_empty()) Err(None) else Ok("${quoted(name)}:${quoted(value)}")

hex_digit : U8 -> U8
hex_digit = |n| if (n < 10) '0' + n else 'a' + n - 10

sample : Event.Problem
sample = {
	kind: "ServerError",
	message: "answered 500: row 42 is locked",
	handled: Bool.False,
	source: Server,
	place: "/posts/[id]",
	method: "GET",
	status: 500,
	user: "",
	fields: "{}",
	stack: "",
	session: "",
	fingerprint: "server | ServerError | /posts/[id] | answered <n>: row <n> is locked",
	at_ms: 1_795_352_592_345,
	id: "3f2a9c1e-8b7d-4e2a-9c1e-0b7d4e2a9c1e",
}

expect Event.uuid(List.repeat(0xff, 16)) == "ffffffff-ffff-4fff-bfff-ffffffffffff"
expect Event.uuid(List.repeat(0, 16)) == "00000000-0000-4000-8000-000000000000"

# Nobody known: the event's id is its distinct id, and it makes no person.
expect
	Event.exception("abc123", sample)
		== "{\"event\":\"$exception\",\"uuid\":\"3f2a9c1e-8b7d-4e2a-9c1e-0b7d4e2a9c1e\",\"timestamp\":\"2026-11-22T13:03:12.345Z\",\"properties\":{\"distinct_id\":\"3f2a9c1e-8b7d-4e2a-9c1e-0b7d4e2a9c1e\",\"$process_person_profile\":false,\"$exception_list\":[{\"type\":\"ServerError\",\"value\":\"answered 500: row 42 is locked\",\"mechanism\":{\"handled\":false,\"synthetic\":false},\"stacktrace\":{\"type\":\"raw\",\"frames\":[{\"platform\":\"custom\",\"lang\":\"roc\",\"function\":\"GET /posts/[id]\",\"filename\":\"/posts/[id]\",\"in_app\":true}]}}],\"$exception_fingerprint\":\"server | ServerError | /posts/[id] | answered <n>: row <n> is locked\",\"$lib\":\"rocx-posthog\",\"source\":\"server\",\"place\":\"/posts/[id]\",\"method\":\"GET\",\"status\":500,\"release\":\"abc123\"}}"

# Someone known, the app's fields, no place: no frame, no release.
expect {
	written = Event.exception("", { ..sample, user: "member-7", place: "", method: "", status: 0, handled: Bool.True, fields: "{\"order\":12}" })
	written.contains("\"distinct_id\":\"member-7\",\"$exception_list\"")
		and !written.contains("$process_person_profile")
		and !written.contains("stacktrace")
		and !written.contains("release")
		and written.contains("\"mechanism\":{\"handled\":true,")
		and written.ends_with("\"source\":\"server\",\"fields\":{\"order\":12}}}")
}

# Quotes and new lines in a message stay JSON.
expect Event.exception("", { ..sample, message: "a \"b\"\nc" }).contains("\"value\":\"a \\\"b\\\"\\nc\"")

# A browser's error in a session of posthog-js's: tied to it.
expect Event.exception("", { ..sample, source: Browser, session: "0193a1b2-c3d4" }).ends_with("\"$session_id\":\"0193a1b2-c3d4\"}}")

tracked_sample : Event.Tracked
tracked_sample = { event: "post scheduled", user: "", visitor: "", properties: "{\"platforms\":2}", set: "", at_ms: 1_795_352_592_345, id: "3f2a9c1e-8b7d-4e2a-9c1e-0b7d4e2a9c1e" }

# Someone known: their id, the app's properties first, no profile flag.
expect
	Event.tracked("abc123", { ..tracked_sample, user: "member-7" })
		== "{\"event\":\"post scheduled\",\"uuid\":\"3f2a9c1e-8b7d-4e2a-9c1e-0b7d4e2a9c1e\",\"timestamp\":\"2026-11-22T13:03:12.345Z\",\"properties\":{\"platforms\":2,\"distinct_id\":\"member-7\",\"$lib\":\"rocx-posthog\",\"$geoip_disable\":true,\"release\":\"abc123\"}}"

# Nobody known: the visitor's id when there is one, else the event's; no person made.
expect Event.tracked("", { ..tracked_sample, visitor: "v-1" }).contains("\"distinct_id\":\"v-1\",\"$process_person_profile\":false")
expect Event.tracked("", tracked_sample).contains("\"distinct_id\":\"3f2a9c1e-8b7d-4e2a-9c1e-0b7d4e2a9c1e\",\"$process_person_profile\":false")

# No properties of the app's; a person's to set.
expect Event.tracked("", { ..tracked_sample, user: "m", properties: "{}", set: "{\"plan\":\"pro\"}" }).contains("\"properties\":{\"distinct_id\":\"m\",\"$lib\":\"rocx-posthog\",\"$geoip_disable\":true,\"$set\":{\"plan\":\"pro\"}}")

expect Event.batch("phc_key", "", []) == "{\"api_key\":\"phc_key\",\"historical_migration\":false,\"batch\":[]}"
expect Event.batch("phc_key", "", [sample, sample]).starts_with("{\"api_key\":\"phc_key\",\"historical_migration\":false,\"batch\":[{\"event\":\"$exception\"")
