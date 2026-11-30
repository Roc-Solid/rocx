## A day on the calendar: a year, a month (1 for January to 12) and a day of the month (1 to 31), in
## the proleptic Gregorian calendar, with no time and no zone (a birthday, a due date, the day a
## chart's point is on). `<input type="date">` sends one as `2026-11-21`, which is also how JSON and
## a form carry it. Days count from 1970-01-01, in both directions (Howard Hinnant's algorithms).
##
## Days compare with `==`, `<` and `>` (`start < end`), sort (`days.sort()`), are counted
## (`Date.days_between(start, end)`), are numbers and back (`to_days_since_epoch`,
## `from_days_since_epoch`: a line chart's axis of days), and are moved by days and by months. A
## moment's day in UTC is `Date.from_millis_since_epoch(ms)`; in another zone, add its offset first.
## packages/intl writes one as each locale does (`intl.day(date, Long)`).
Date := { year : I64, month : I64, day : I64 }.{

	## The day `year`-`month`-`day`. A day or a month past its end rolls over, as the arithmetic
	## does: `Date.ymd(2026, 2, 30)` is March 2nd, `Date.ymd(2026, 13, 1)` January 1st, 2027.
	## `from_iso_str` is the one that refuses a day that isn't.
	ymd : I64, I64, I64 -> Date
	ymd = |year, month, day| {
		first = Date.add_months({ year, month: 1, day: 1 }, month - 1)
		Date.from_days_since_epoch(Date.to_days_since_epoch(first) + day - 1)
	}

	## The day `text` names, as ISO 8601 writes it and `<input type="date">` sends it: `2026-02-28`
	## (a year of four digits or more, from 1). `2026-02-30` isn't one, nor `2026-2-28`, nor anything
	## around it (a space: trim it first).
	from_iso_str : Str -> Try(Date, [InvalidDateFormat])
	from_iso_str = |text| {
		bytes = text.to_utf8()
		size = bytes.len()
		if size < 10 or bytes.get(size - 6) != Ok('-') or bytes.get(size - 3) != Ok('-') {
			return Err(InvalidDateFormat)
		}
		year = whole(bytes.take_first(size - 6))?
		month = whole(bytes.sublist({ start: size - 5, len: 2 }))?
		day = whole(bytes.sublist({ start: size - 2, len: 2 }))?
		if year < 1 or month < 1 or month > 12 or day < 1 or day > Date.days_in_month(year, month) {
			Err(InvalidDateFormat)
		} else {
			Ok({ year, month, day })
		}
	}

	## As ISO 8601 writes it, and `<input type="date">` reads it: `2026-01-09`. A year before 1 (which
	## `from_iso_str` doesn't read) is written as best it can be.
	to_iso_str : Date -> Str
	to_iso_str = |date| "${padded(date.year, 4)}-${padded(date.month, 2)}-${padded(date.day, 2)}"

	## The day `days` after 1970-01-01: `from_days_since_epoch(0)` is that day, -1 the one before.
	from_days_since_epoch : I64 -> Date
	from_days_since_epoch = |days| {
		# Howard Hinnant's civil_from_days: a year starts in March, so a leap day ends one, and 400
		# years (an era) are 146097 days.
		z = days + 719468
		era = floor_div(z, 146097)
		day_of_era = z - era * 146097
		year_of_era = (day_of_era - day_of_era // 1460 + day_of_era // 36524 - day_of_era // 146096) // 365
		day_of_year = day_of_era - (365 * year_of_era + year_of_era // 4 - year_of_era // 100)
		shifted = (5 * day_of_year + 2) // 153
		month = if (shifted < 10) shifted + 3 else shifted - 9
		year = year_of_era + era * 400 + (if (month <= 2) 1 else 0)
		{ year, month, day: day_of_year - (153 * shifted + 2) // 5 + 1 }
	}

	## How many days the date is after 1970-01-01 (before it, fewer than none): `from_days_since_epoch`,
	## the other way.
	to_days_since_epoch : Date -> I64
	to_days_since_epoch = |date| {
		# Howard Hinnant's days_from_civil.
		year = if (date.month <= 2) date.year - 1 else date.year
		era = floor_div(year, 400)
		year_of_era = year - era * 400
		day_of_year = (153 * (if (date.month > 2) date.month - 3 else date.month + 9) + 2) // 5 + date.day - 1
		day_of_era = year_of_era * 365 + year_of_era // 4 - year_of_era // 100 + day_of_year
		era * 146097 + day_of_era - 719468
	}

	## The day a moment (milliseconds since 1970-01-01 at midnight UTC) falls on, in UTC. For a zone
	## `offset` minutes east of UTC: `Date.from_millis_since_epoch(ms + offset * 60_000)`.
	from_millis_since_epoch : I64 -> Date
	from_millis_since_epoch = |ms| Date.from_days_since_epoch(floor_div(ms, 86_400_000))

	## The day of the week: 0 for Sunday, 1 for Monday, to 6 for Saturday.
	weekday : Date -> I64
	weekday = |date| ((Date.to_days_since_epoch(date) + 4) % 7 + 7) % 7

	## `count` days later (earlier when negative).
	add_days : Date, I64 -> Date
	add_days = |date, count| Date.from_days_since_epoch(Date.to_days_since_epoch(date) + count)

	## `count` months later (earlier when negative), the day kept within its month: January 31st and
	## one month is February 28th (29th in a leap year).
	add_months : Date, I64 -> Date
	add_months = |date, count| {
		index = date.year * 12 + date.month - 1 + count
		year = floor_div(index, 12)
		month = index - year * 12 + 1
		{ year, month, day: I64.min(date.day, Date.days_in_month(year, month)) }
	}

	## How many days from `start` to `end`: 1 from one day to the next, fewer than none backwards.
	days_between : Date, Date -> I64
	days_between = |start, end| Date.to_days_since_epoch(end) - Date.to_days_since_epoch(start)

	## How many days a month of a year has (`month` from 1).
	days_in_month : I64, I64 -> I64
	days_in_month = |year, month|
		if month == 2 {
			if (Date.is_leap(year)) 29 else 28
		} else if month == 4 or month == 6 or month == 9 or month == 11 {
			30
		} else {
			31
		}

	## Whether a year has February 29th: every fourth, but not every hundredth, but every 400th.
	is_leap : I64 -> Bool
	is_leap = |year| (year % 4 == 0 and year % 100 != 0) or year % 400 == 0

	is_eq : Date, Date -> Bool
	is_eq = |a, b| a.year == b.year and a.month == b.month and a.day == b.day

	## Which comes first: what `List.sort` sorts days by.
	order_relative_to : Date, Date -> [Before, Same, After]
	order_relative_to = |a, b| Date.to_days_since_epoch(a).order_relative_to(Date.to_days_since_epoch(b))

	## `a < b`: `a` is the earlier day.
	is_lt : Date, Date -> Bool
	is_lt = |a, b| Date.order_relative_to(a, b) == Before

	## `a > b`: `a` is the later day.
	is_gt : Date, Date -> Bool
	is_gt = |a, b| Date.order_relative_to(a, b) == After

	## `a <= b`.
	is_lte : Date, Date -> Bool
	is_lte = |a, b| Date.order_relative_to(a, b) != After

	## `a >= b`.
	is_gte : Date, Date -> Bool
	is_gte = |a, b| Date.order_relative_to(a, b) != Before

	## A day read as its text (`"2026-11-21"`) by any format that reads text: JSON, a form's field
	## (the platform's `FormBody`). Text that isn't a day is the format's invalid value. So a record
	## that holds a day is read and written as any other: an endpoint's checked body (D-093).
	parser_for : encoding -> (state -> Try({ value : Date, rest : state }, err))
		where [
			encoding.parse_str : encoding, state -> Try({ value : Str, rest : state }, err),
			encoding.invalid_value : encoding, state -> err,
		]
	parser_for = |encoding| {
		Format : encoding
		|state| {
			read = Format.parse_str(encoding, state)?
			match Date.from_iso_str(read.value) {
				Ok(date) => Ok({ value: date, rest: read.rest })
				Err(InvalidDateFormat) => Err(Format.invalid_value(encoding, state))
			}
		}
	}

	## A day written as its text (`to_iso_str`), as JSON writes text.
	encoder_for : encoding -> (Date, state -> Try(state, err))
		where [encoding.encode_str : Str, state -> Try(state, err)]
	encoder_for = |_| {
		Format : encoding
		|date, state| Format.encode_str(Date.to_iso_str(date), state)
	}
}

## Digits as a number; anything else (none, a sign) isn't a date.
whole : List(U8) -> Try(I64, [InvalidDateFormat])
whole = |bytes|
	if bytes.is_empty() or bytes.len() > 18 {
		Err(InvalidDateFormat)
	} else {
		bytes.fold_try(0, |sum, byte| if (byte >= '0' and byte <= '9') Ok(sum * 10 + (byte - '0').to_i64()) else Err(InvalidDateFormat))
	}

## Division rounding down, for days and moments before the epoch.
floor_div : I64, I64 -> I64
floor_div = |a, b| {
	q = a // b
	if (a % b != 0 and (a < 0) != (b < 0)) q - 1 else q
}

## `number` in decimal, zero-padded to `width` digits (a minus sign before them).
padded : I64, U64 -> Str
padded = |number, width| {
	digits = I64.abs(number).to_str()
	size = digits.count_utf8_bytes()
	sign = if (number < 0) "-" else ""
	if (size >= width) "${sign}${digits}" else "${sign}${Str.repeat("0", width - size)}${digits}"
}

day_of : Str -> Date
day_of = |text|
	match Date.from_iso_str(text) {
		Ok(date) => date
		Err(InvalidDateFormat) => crash "not a date: ${text}"
	}

# Text, both ways: four digits of year (or more), two of month, two of day, and nothing else.
expect Date.from_iso_str("2026-11-21").map_ok(Date.to_iso_str) == Ok("2026-11-21")
expect Date.from_iso_str("0001-01-09").map_ok(Date.to_iso_str) == Ok("0001-01-09")
expect Date.from_iso_str("12026-03-04").map_ok(Date.to_iso_str) == Ok("12026-03-04")
expect Date.from_iso_str("2026-11-21") == Ok(Date.ymd(2026, 11, 21))
expect Date.from_iso_str("0000-01-01") == Err(InvalidDateFormat)
expect Date.from_iso_str("2026-13-01") == Err(InvalidDateFormat)
expect Date.from_iso_str("2026-00-10") == Err(InvalidDateFormat)
expect Date.from_iso_str("2026-01-00") == Err(InvalidDateFormat)
expect Date.from_iso_str("2026-1-01") == Err(InvalidDateFormat)
expect Date.from_iso_str("026-01-01") == Err(InvalidDateFormat)
expect Date.from_iso_str("2026/01/01") == Err(InvalidDateFormat)
expect Date.from_iso_str("20x6-01-01") == Err(InvalidDateFormat)
expect Date.from_iso_str("+2026-01-01") == Err(InvalidDateFormat)
expect Date.from_iso_str("-2026-01-01") == Err(InvalidDateFormat)
expect Date.from_iso_str(" 2026-01-01") == Err(InvalidDateFormat)
expect Date.from_iso_str("2026-01-01T00:00:00Z") == Err(InvalidDateFormat)
expect Date.from_iso_str("21.11.2026") == Err(InvalidDateFormat)
expect Date.from_iso_str("") == Err(InvalidDateFormat)
expect Date.to_iso_str(Date.ymd(987, 3, 4)) == "0987-03-04"
expect Date.to_iso_str(Date.from_days_since_epoch(-719163)) == "0000-12-31"
expect Date.to_iso_str(Date.from_days_since_epoch(-719529)) == "-0001-12-31"

# Leap years: every fourth, not every hundredth, every 400th.
expect Date.from_iso_str("2024-02-29").is_ok() and Date.from_iso_str("2000-02-29").is_ok()
expect Date.from_iso_str("1900-02-29") == Err(InvalidDateFormat) and Date.from_iso_str("2026-02-29") == Err(InvalidDateFormat)
expect Date.is_leap(2000) and !Date.is_leap(1900) and Date.is_leap(2024) and !Date.is_leap(2026)

# Month ends: each month's last day is a date, the next isn't.
expect [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31].map_with_index(|_, index| Date.days_in_month(2026, index.to_i64_wrap() + 1)) == [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
expect Date.from_iso_str("2026-04-30").is_ok() and Date.from_iso_str("2026-04-31") == Err(InvalidDateFormat)
expect Date.from_iso_str("2026-12-31").is_ok() and Date.from_iso_str("2026-12-32") == Err(InvalidDateFormat)

# The epoch, and days before it.
expect Date.to_days_since_epoch(day_of("1970-01-01")) == 0
expect Date.to_days_since_epoch(day_of("1970-01-02")) == 1
expect Date.to_days_since_epoch(day_of("1969-12-31")) == -1
expect Date.to_days_since_epoch(day_of("2000-03-01")) == 11017
expect Date.to_days_since_epoch(day_of("1900-03-01")) == -25508
expect Date.to_days_since_epoch(day_of("2026-11-20")) == 20777
expect Date.from_days_since_epoch(0) == Date.ymd(1970, 1, 1)
expect Date.from_days_since_epoch(-1) == Date.ymd(1969, 12, 31)
expect Date.from_days_since_epoch(11016) == Date.ymd(2000, 2, 29)
expect Date.from_days_since_epoch(19782) == Date.ymd(2024, 2, 29)
expect Date.from_days_since_epoch(-719162) == Date.ymd(1, 1, 1)
expect Date.from_days_since_epoch(-719468) == Date.ymd(0, 3, 1)
# Every day of four centuries, there and back (1600 to 2000: each kind of leap year, each month's end).
expect {
	var $n = -135140
	var $same = Bool.True
	while $n < 11000 {
		$same = $same and Date.to_days_since_epoch(Date.from_days_since_epoch($n)) == $n
		$n = $n + 1
	}
	$same
}
# And each day the next one's eve.
expect {
	var $date = Date.ymd(1999, 1, 1)
	var $count = 0
	while $date.year < 2002 {
		$date = $date.add_days(1)
		$count = $count + 1
	}
	$count == 365 + 366 + 365 and $date == Date.ymd(2002, 1, 1)
}

# A moment's day, before the epoch too.
expect Date.from_millis_since_epoch(1795211647000) == Date.ymd(2026, 11, 20)
expect Date.from_millis_since_epoch(1795211647000 + 180 * 60_000) == Date.ymd(2026, 11, 21)
expect Date.from_millis_since_epoch(0) == Date.ymd(1970, 1, 1)
expect Date.from_millis_since_epoch(-1) == Date.ymd(1969, 12, 31)
expect Date.from_millis_since_epoch(-86_400_000) == Date.ymd(1969, 12, 31)
expect Date.from_millis_since_epoch(-86_400_001) == Date.ymd(1969, 12, 30)

# Weekdays: 1970-01-01 was a Thursday.
expect Date.weekday(Date.ymd(1970, 1, 1)) == 4
expect Date.weekday(Date.ymd(1969, 12, 28)) == 0
expect Date.weekday(Date.ymd(1969, 12, 27)) == 6
expect Date.weekday(Date.ymd(2026, 11, 20)) == 5
expect Date.weekday(Date.ymd(2026, 11, 22)) == 0
expect Date.weekday(Date.ymd(2000, 2, 29)) == 2

# Rolling over, and moving by days and months.
expect Date.ymd(2026, 2, 30) == Date.ymd(2026, 3, 2)
expect Date.ymd(2026, 13, 1) == Date.ymd(2027, 1, 1)
expect Date.ymd(2026, 1, 0) == Date.ymd(2025, 12, 31)
expect Date.add_days(Date.ymd(2026, 12, 31), 1) == Date.ymd(2027, 1, 1)
expect Date.add_days(Date.ymd(2024, 3, 1), -1) == Date.ymd(2024, 2, 29)
expect Date.add_months(Date.ymd(2026, 1, 31), 1) == Date.ymd(2026, 2, 28)
expect Date.add_months(Date.ymd(2024, 1, 31), 1) == Date.ymd(2024, 2, 29)
expect Date.add_months(Date.ymd(2026, 1, 15), -2) == Date.ymd(2025, 11, 15)
expect Date.add_months(Date.ymd(2026, 3, 31), -1) == Date.ymd(2026, 2, 28)
expect Date.add_months(Date.ymd(2026, 5, 31), 12) == Date.ymd(2027, 5, 31)
expect Date.days_between(Date.ymd(2026, 1, 1), Date.ymd(2026, 12, 31)) == 364
expect Date.days_between(Date.ymd(2024, 2, 28), Date.ymd(2024, 3, 1)) == 2
expect Date.days_between(Date.ymd(2027, 1, 1), Date.ymd(2026, 12, 31)) == -1

# Comparing and sorting.
expect day_of("2026-11-21") == day_of("2026-11-21")
expect day_of("2026-11-21") != day_of("2026-11-22")
expect day_of("2026-11-21") < day_of("2026-11-22") and !(day_of("2026-11-21") < day_of("2026-11-21"))
expect day_of("2027-01-01") > day_of("2026-12-31")
expect day_of("2026-11-21") <= day_of("2026-11-21") and day_of("2026-11-21") >= day_of("2026-11-21")
expect Date.order_relative_to(day_of("1969-12-31"), day_of("1970-01-01")) == Before
expect [day_of("2026-03-01"), day_of("1969-12-31"), day_of("2026-02-28")].sort() == [day_of("1969-12-31"), day_of("2026-02-28"), day_of("2026-03-01")]

# In JSON, as its text, both ways; text that isn't a day isn't read.
expect Json.to_str({ due: day_of("2026-12-01") }) == "{\"due\":\"2026-12-01\"}"
expect {
	read : Try({ due : Date }, [InvalidJson(Str)])
	read = Json.parse("{\"due\":\"2026-12-01\"}")
	read.map_ok(|it| Date.to_iso_str(it.due)) == Ok("2026-12-01")
}
expect {
	read : Try({ due : Date }, [InvalidJson(Str)])
	read = Json.parse("{\"due\":\"2026-02-30\"}")
	read.is_err()
}
