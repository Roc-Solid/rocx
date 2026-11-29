## The jobs console's data, as its endpoints send it and its pages show it (packages/admin's jobs
## tree, `Jobs/routes/`, D-167), and the words and numbers its pages say: on no platform, so the
## browser's half has it too. Times are milliseconds since the epoch, 0 for none; a text that isn't
## there is "".
JobsView := [].{

	## A job, as the queue has it: its state is `queued`, `running`, `done`, `failed` or `canceled`;
	## `attempts` how many times it has been tried; `run_at` when it is due, or was; `locked_at` when
	## its last attempt began.
	Row : { id : I64, kind : Str, input : Str, state : Str, attempts : U64, max_attempts : U64, key : Str, run_at : I64, locked_at : I64, finished_at : I64, last_error : Str, created_at : I64 }

	## How many jobs of a kind are in a state.
	Count : { kind : Str, state : Str, count : U64 }

	## A kind of job: its name, its attempts and time limit (0: none), and whether it is this app's
	## (`own`: one the queue has jobs of that the app doesn't run is another app's).
	Kind : { name : Str, attempts : U64, timeout_ms : U64, own : Bool }

	## Five minutes of the last hour (`bucket` 0 is the latest): how many jobs were done, done after
	## a retry, and failed.
	Column : { bucket : I64, done : I64, retried : I64, failed : I64 }

	## A schedule: its name, the kind of job it queues, its cron and when it runs next (0: never again).
	Schedule : { name : Str, job : Str, schedule : Str, next_at : I64 }

	## What the console shows for a query (`?state=`, `?kind=`, `?before=`): the server's time; what
	## the sidebar says of the queue (`note`); the app's link back (`back`, "" `href` for none); how
	## long finished jobs are kept; how many of each kind are in each state; the kinds; the last hour
	## (`hour`, when no state is asked for and it is the newest page) and the latest failures
	## (`failures`, on the overview), each with why it couldn't be read ("" when it could); the
	## schedules (on the overview); and the jobs the query picks, newest first, `per_page` at most.
	View : {
		now : I64,
		note : Str,
		back : { label : Str, href : Str },
		keeps : { done_ms : U64, failed_ms : U64 },
		counts : List(Count),
		kinds : List(Kind),
		hour : { problem : Str, columns : List(Column) },
		failures : { problem : Str, rows : List(Row) },
		schedules : List(Schedule),
		jobs : List(Row),
		per_page : U64,
	}

	## One job, for its drawer: the server's time, whether there is such a job, the job, and its
	## kind (`Kind`, with `own` false when it isn't this app's).
	Detail : { now : I64, found : Bool, row : Row, kind : Kind, keeps : { done_ms : U64, failed_ms : U64 } }

	## What an action is sent with, from a form's fields: `retry`, `cancel` or `run_now` with the
	## job's `id`; `run_schedule` with the schedule's `name`. A field it doesn't need is "".
	Action : { action : Str, id : Str, name : Str }

	## The states a job is in, in the order the console lists them.
	states : List(Str)
	states = ["queued", "running", "failed", "done", "canceled"]

	## How many are in `state` (of `kind`, or of all if ""; in every state if "").
	count_of : List(Count), Str, Str -> U64
	count_of = |counts, kind, state| counts.keep_if(|each| (kind.is_empty() or each.kind == kind) and (state.is_empty() or each.state == state)).fold(0, |sum, each| sum + each.count)

	## The colour a state is drawn in (a `tone-` class).
	tone : Str -> Str
	tone = |state|
		match state {
			"queued" => "warn"
			"running" => "active"
			"failed" => "bad"
			"done" => "good"
			_ => "neutral"
		}

	## Each kind's name: the app's, then any other the queue has jobs of.
	kind_names : List(Kind), List(Count) -> List(Str)
	kind_names = |kinds, counts| {
		listed = kinds.map(|each| each.name)
		counts.map(|each| each.kind).fold(listed, |seen, name| if (seen.contains(name)) seen else seen.append(name))
	}

	## What a kind says of itself: its attempts and time limit, or that it is another app's.
	kind_meta : List(Kind), Str -> Str
	kind_meta = |kinds, name|
		match kinds.find_first(|each| each.name == name and each.own) {
			Ok(kind) => "${kind.attempts.to_str()} attempts · ${if (kind.timeout_ms == 0) "no time limit" else "${JobsView.span(kind.timeout_ms.to_i64_wrap())} limit"}"
			Err(_) => "another app's kind"
		}

	## A span of milliseconds, roughly: `300 ms`, `5 s`, `3 min`, `2 h`, `4 d`.
	span : I64 -> Str
	span = |ms| {
		size = I64.abs(ms)
		if size < 1000 {
			"${size.to_str()} ms"
		} else if size < 60_000 {
			"${(size // 1000).to_str()} s"
		} else if size < 3_600_000 {
			"${(size // 60_000).to_str()} min"
		} else if size < 86_400_000 {
			"${(size // 3_600_000).to_str()} h"
		} else {
			"${(size // 86_400_000).to_str()} d"
		}
	}

	## A moment as it stands from `now`: `in 5 s`, `3 min ago`, `now`.
	relative : I64, I64 -> Str
	relative = |at, now| if (at - now >= 1000) "in ${JobsView.span(at - now)}" else if (now - at >= 1000) "${JobsView.span(now - at)} ago" else "now"

	## A moment as `2026-11-21 14:05:03 UTC`.
	moment : I64 -> Str
	moment = |ms| {
		seconds = ms // 1000
		of_day = seconds % 86400
		date = JobsView.civil(seconds // 86400)
		"${date.year.to_str()}-${two(date.month)}-${two(date.day)} ${two(of_day // 3600)}:${two(of_day % 3600 // 60)}:${two(of_day % 60)} UTC"
	}

	## The date `days` after 1970-01-01, in the proleptic Gregorian calendar (Howard Hinnant's
	## `civil_from_days`).
	civil : I64 -> { year : I64, month : I64, day : I64 }
	civil = |days| {
		z = days + 719468
		era = (if (z >= 0) z else z - 146096) // 146097
		doe = z - era * 146097
		yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
		doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
		mp = (5 * doy + 2) // 153
		day = doy - (153 * mp + 2) // 5 + 1
		month = if (mp < 10) mp + 3 else mp - 9
		year = yoe + era * 400
		{ year: if (month <= 2) year + 1 else year, month, day }
	}

	## A text's first line, 140 bytes at most (an error, in a table).
	shortened : Str -> Str
	shortened = |text| {
		line = (text.split_on("\n").first()) ?? text
		bytes = line.to_utf8()
		if (bytes.len() <= 140 and line == text) line else "${Str.from_utf8_lossy(bytes.take_first(140))}…"
	}

	## A word with its first letter a capital (ASCII).
	capitalized : Str -> Str
	capitalized = |word| {
		bytes = word.to_utf8()
		match bytes.first() {
			Ok(first) if first >= 'a' and first <= 'z' => Str.from_utf8_lossy(bytes.drop_first(1).prepend(first - 32))
			_ => word
		}
	}

	## What the sidebar says of the queue: the database it is in (Turso by its name, though its SQL
	## is SQLite's).
	queue_note : [Postgres, Sqlite, Turso, None] -> Str
	queue_note = |engine|
		match engine {
			Postgres => "The queue, in Postgres"
			Sqlite => "The queue, in SQLite"
			Turso => "The queue, in Turso"
			None => "The queue"
		}

	## When a job runs, ran, or finished, as it stands at `now`.
	timing : Row, I64 -> Str
	timing = |row, now|
		match row.state {
			"queued" =>
				if row.run_at > now {
					"${if (row.attempts > 0) "again " else "runs "}${JobsView.relative(row.run_at, now)}"
				} else {
					"due ${JobsView.relative(row.run_at, now)}"
				}
			"running" => if (row.locked_at == 0) "" else "started ${JobsView.relative(row.locked_at, now)}"
			_ => if (row.finished_at == 0) "" else "${row.state} ${JobsView.relative(row.finished_at, now)}"
		}

	## A job's times, in order: queued, due, its last attempt, finished; each with its tone and label.
	timeline : Row, I64 -> List({ tone : Str, label : Str, at : I64 })
	timeline = |row, now| {
		queued = [{ tone: "neutral", label: "Queued", at: row.created_at }]
		due_past = if (row.run_at <= now and row.run_at - row.created_at > 1000) [{ tone: "neutral", label: "Due", at: row.run_at }] else []
		began = if (row.locked_at == 0) [] else [{ tone: "active", label: if (row.state == "running") "Started" else if (row.attempts > 1) "Last attempt began" else "Started", at: row.locked_at }]
		due_later = if (row.run_at > now) [{ tone: "warn", label: if (row.attempts > 0) "Tried again" else "Runs", at: row.run_at }] else []
		finished = if (row.finished_at == 0) [] else [{ tone: JobsView.tone(row.state), label: JobsView.capitalized(row.state), at: row.finished_at }]
		queued.concat(due_past).concat(began).concat(due_later).concat(finished)
	}

	## A schedule in words, for the common ones (`every 5 minutes`, `daily at 03:00`); "" for others.
	described : Str -> Str
	described = |schedule| {
		fields = schedule.split_on(" ").keep_if(|each| !each.is_empty())
		at = |index| fields.get(index) ?? ""
		rest = |from| fields.drop_first(from).all(|each| each == "*")
		number = |text| U64.from_str(text).is_ok()
		if fields.len() == 6 {
			if rest(0) {
				"every second"
			} else if rest(1) and at(0).starts_with("*/") {
				"every ${at(0).drop_prefix("*/")} seconds"
			} else {
				""
			}
		} else if fields.len() == 5 {
			minute = at(0)
			hour = at(1)
			clock = "${padded(hour)}:${padded(minute)}"
			plain_days = at(2) == "*" and at(3) == "*"
			if rest(0) {
				"every minute"
			} else if rest(1) and minute.starts_with("*/") {
				"every ${minute.drop_prefix("*/")} minutes"
			} else if rest(1) and number(minute) {
				"hourly at :${padded(minute)}"
			} else if number(minute) and hour.starts_with("*/") and rest(2) {
				"every ${hour.drop_prefix("*/")} hours at :${padded(minute)}"
			} else if number(minute) and number(hour) and rest(2) {
				"daily at ${clock}"
			} else if number(minute) and number(hour) and plain_days and at(4) == "1-5" {
				"weekdays at ${clock}"
			} else if number(minute) and number(hour) and plain_days and number(at(4)) {
				"${weekday(at(4))} at ${clock}"
			} else if number(minute) and number(hour) and number(at(2)) and at(3) == "*" and at(4) == "*" {
				"monthly, on day ${at(2)}, at ${clock}"
			} else {
				""
			}
		} else {
			""
		}
	}

	## JSON as text (a job's input), indented, in pieces a page draws each its own way: keys,
	## strings, other values (`Literal`: numbers, `true`, `false`, `null`) and what is between them
	## (`Plain`). Text that isn't JSON is one `Plain` piece, as it was.
	json_pieces : Str -> List({ kind : [Key, Text, Literal, Plain], text : Str })
	json_pieces = |text| {
		bytes = text.to_utf8()
		count = bytes.len()
		var $out = []
		var $plain = []
		var $at = 0
		var $depth = 0
		var $bad = Bool.False
		while $at < count and !$bad {
			byte = bytes.get($at) ?? ' '
			if byte == '"' {
				# A string, to its closing quote; a key when a colon comes next.
				var $end = $at + 1
				var $closed = Bool.False
				while $end < count and !$closed {
					each = bytes.get($end) ?? '"'
					if each == '\\' {
						$end = $end + 2
					} else if each == '"' {
						$closed = Bool.True
					} else {
						$end = $end + 1
					}
				}
				var $after = $end + 1
				while $after < count and is_space(bytes.get($after) ?? 'x') {
					$after = $after + 1
				}
				if !$plain.is_empty() {
					$out = $out.append({ kind: Plain, text: Str.from_utf8_lossy($plain) })
					$plain = []
				}
				$out = $out.append({ kind: if (bytes.get($after) == Ok(':')) Key else Text, text: Str.from_utf8_lossy(bytes.sublist({ start: $at, len: $end + 1 - $at })) })
				$at = $end + 1
			} else if byte == '{' or byte == '[' {
				var $peek = $at + 1
				while $peek < count and is_space(bytes.get($peek) ?? 'x') {
					$peek = $peek + 1
				}
				closing = if (byte == '{') '}' else ']'
				if bytes.get($peek) == Ok(closing) {
					$plain = $plain.append(byte).append(closing)
					$at = $peek + 1
				} else {
					$depth = $depth + 1
					$plain = $plain.append(byte).concat(indent($depth))
					$at = $at + 1
				}
			} else if byte == '}' or byte == ']' {
				$depth = if ($depth > 0) $depth - 1 else 0
				$plain = $plain.concat(indent($depth)).append(byte)
				$at = $at + 1
			} else if byte == ',' {
				$plain = $plain.append(',').concat(indent($depth))
				$at = $at + 1
			} else if byte == ':' {
				$plain = $plain.append(':').append(' ')
				$at = $at + 1
			} else if is_space(byte) {
				$at = $at + 1
			} else {
				# A number, `true`, `false` or `null`: to the next byte that ends it.
				var $stop = $at
				while $stop < count and !ends_literal(bytes.get($stop) ?? ',') {
					$stop = $stop + 1
				}
				if $stop == $at {
					$bad = Bool.True
				} else {
					if !$plain.is_empty() {
						$out = $out.append({ kind: Plain, text: Str.from_utf8_lossy($plain) })
						$plain = []
					}
					$out = $out.append({ kind: Literal, text: Str.from_utf8_lossy(bytes.sublist({ start: $at, len: $stop - $at })) })
					$at = $stop
				}
			}
		}
		if $bad {
			[{ kind: Plain, text }]
		} else if $plain.is_empty() {
			$out
		} else {
			$out.append({ kind: Plain, text: Str.from_utf8_lossy($plain) })
		}
	}

	## The class a piece of JSON is drawn with (`json_pieces`): `j-key`, `j-str`, `j-lit`, `j-plain`.
	piece_class : [Key, Text, Literal, Plain] -> Str
	piece_class = |kind|
		match kind {
			Key => "j-key"
			Text => "j-str"
			Literal => "j-lit"
			Plain => "j-plain"
		}

	## A query's value for `name` (`state=failed&kind=send+email`, `kind`: `send email`): its `+` a
	## space and its `%XX` decoded; "" when it has none.
	param : Str, Str -> Str
	param = |text, name| {
		found = text.split_on("&").keep_oks(
			|pair|
				match pair.split_first("=") {
					Ok({ before, after }) => if (decoded(before) == name) Ok(decoded(after)) else Err(Elsewhere)
					Err(_) => if (decoded(pair) == name) Ok("") else Err(Elsewhere)
				},
		)
		found.first() ?? ""
	}

	## A query's text without `name` (`state=failed&id=12`, `id`: `state=failed`).
	without : Str, Str -> Str
	without = |text, name|
		Str.join_with(
			text.split_on("&").drop_if(
				|pair|
					match pair.split_first("=") {
						Ok({ before, .. }) => decoded(before) == name
						Err(_) => pair.is_empty() or decoded(pair) == name
					},
			),
			"&",
		)

	## A link's query (`?state=failed&before=12`): the non-empty ones of `params`, or "" with none.
	query : List((Str, Str)) -> Str
	query = |params| {
		given = params.keep_if(|(_, value)| !value.is_empty()).map(|(name, value)| "${encoded(name)}=${encoded(value)}")
		if (given.is_empty()) "" else "?${Str.join_with(given, "&")}"
	}
}

two : I64 -> Str
two = |n| if (n < 10) "0${n.to_str()}" else n.to_str()

padded : Str -> Str
padded = |text| if (text.to_utf8().len() == 1) "0${text}" else text

weekday : Str -> Str
weekday = |day|
	match day {
		"0" | "7" => "Sundays"
		"1" => "Mondays"
		"2" => "Tuesdays"
		"3" => "Wednesdays"
		"4" => "Thursdays"
		"5" => "Fridays"
		"6" => "Saturdays"
		_ => "on day ${day} of the week"
	}

is_space : U8 -> Bool
is_space = |byte| byte == ' ' or byte == '\n' or byte == '\r' or byte == '\t'

ends_literal : U8 -> Bool
ends_literal = |byte| is_space(byte) or byte == ',' or byte == '}' or byte == ']' or byte == ':' or byte == '"' or byte == '{' or byte == '['

indent : U64 -> List(U8)
indent = |depth| [10].concat(List.repeat(' ', depth * 2))

## A query's name or value as it was written: `+` a space, `%XX` its byte; a `%` that isn't one as
## it is.
decoded : Str -> Str
decoded = |text| {
	bytes = text.to_utf8()
	var $out = []
	var $i = 0
	while $i < bytes.len() {
		byte = bytes.get($i) ?? ' '
		if byte == '+' {
			$out = $out.append(' ')
			$i = $i + 1
		} else if byte == '%' and $i + 2 < bytes.len() and hex_value(bytes.get($i + 1) ?? 'x') < 16 and hex_value(bytes.get($i + 2) ?? 'x') < 16 {
			$out = $out.append(hex_value(bytes.get($i + 1) ?? '0') * 16 + hex_value(bytes.get($i + 2) ?? '0'))
			$i = $i + 3
		} else {
			$out = $out.append(byte)
			$i = $i + 1
		}
	}
	Str.from_utf8_lossy($out)
}

## A hex digit's value; 16 for a byte that isn't one.
hex_value : U8 -> U8
hex_value = |byte|
	if byte >= '0' and byte <= '9' {
		byte - '0'
	} else if byte >= 'a' and byte <= 'f' {
		byte - 'a' + 10
	} else if byte >= 'A' and byte <= 'F' {
		byte - 'A' + 10
	} else {
		16
	}

## A query's name or value, as a URL has it: letters, digits and `-._~` as they are, the rest as
## `%XX`.
encoded : Str -> Str
encoded = |text|
	Str.join_with(
		text.to_utf8().map(
			|byte|
				if (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') or byte == '-' or byte == '.' or byte == '_' or byte == '~' {
					Str.from_utf8_lossy([byte])
				} else {
					hex = "0123456789ABCDEF".to_utf8()
					Str.from_utf8_lossy(['%', hex.get((byte // 16).to_u64()) ?? '0', hex.get((byte % 16).to_u64()) ?? '0'])
				},
		),
		"",
	)

expect JobsView.queue_note(Postgres) == "The queue, in Postgres"
expect JobsView.queue_note(Turso) == "The queue, in Turso"
expect JobsView.described("*/5 * * * *") == "every 5 minutes"
expect JobsView.described("0 3 * * *") == "daily at 03:00"
expect JobsView.described("0 9 * * 1") == "Mondays at 09:00"
expect JobsView.described("30 8 * * 1-5") == "weekdays at 08:30"
expect JobsView.described("* * * * * *") == "every second"
expect JobsView.described("15 * * * *") == "hourly at :15"
expect JobsView.described("0 0 1 * *") == "monthly, on day 1, at 00:00"
expect JobsView.described("0 3 * 1 *") == ""
expect JobsView.relative(10_000, 5_000) == "in 5 s"
expect JobsView.relative(0, 180_000) == "3 min ago"
expect JobsView.relative(1_000, 1_500) == "now"
expect JobsView.moment(1_763_733_903_000) == "2025-11-21 14:05:03 UTC"
expect JobsView.civil(19782) == { year: 2024, month: 2, day: 29 }
expect JobsView.query([("state", "failed"), ("kind", ""), ("before", "12")]) == "?state=failed&before=12"
expect JobsView.query([("kind", "send email")]) == "?kind=send%20email"
expect JobsView.query([]) == ""
expect JobsView.param("state=failed&kind=send+email", "kind") == "send email"
expect JobsView.param("kind=a%2Fb", "kind") == "a/b"
expect JobsView.param("state=failed", "kind") == ""
expect JobsView.without("state=failed&id=12", "id") == "state=failed"
expect JobsView.without("id=12", "id") == ""
expect JobsView.json_pieces("{\"a\":1}").map(|piece| piece.text) == ["{\n  ", "\"a\"", ": ", "1", "\n}"]
expect JobsView.json_pieces("[1,true]") == [{ kind: Plain, text: "[\n  " }, { kind: Literal, text: "1" }, { kind: Plain, text: ",\n  " }, { kind: Literal, text: "true" }, { kind: Plain, text: "\n]" }]
expect JobsView.count_of([{ kind: "a", state: "done", count: 2 }, { kind: "b", state: "done", count: 3 }, { kind: "a", state: "failed", count: 1 }], "a", "") == 3
