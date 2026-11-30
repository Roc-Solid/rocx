import Date

## A moment in time, as a number: milliseconds since 1970-01-01 at midnight UTC (before it, fewer
## than none), as the platforms' `Time.now_millis!({})` gives it (a `U64`: `.to_i64_wrap()` it).
## Here it is written and read as the formats that carry one: ISO 8601 (`to_iso_str`,
## `from_iso_str`), HTTP's headers (`to_http_date`, `from_http_date`) and email's (`to_email_date`).
## Each writes UTC. The day a moment is on is `Date.from_millis_since_epoch(ms)`, and packages/intl
## writes one as a locale does, in a zone (`intl.date_time(ms, Medium, Short)`).
Moment := [].{

	## As ISO 8601 (RFC 3339) writes a moment, and JavaScript's `toISOString`, in UTC to the
	## millisecond: `2026-11-21T14:05:03.250Z`.
	to_iso_str : I64 -> Str
	to_iso_str = |ms| {
		at = parts(ms)
		"${Date.to_iso_str(at.date)}T${two(at.hour)}:${two(at.minute)}:${two(at.second)}.${three(at.milli)}Z"
	}

	## The moment ISO 8601 text names: a day (`Date.from_iso_str`'s), `T`, the hour and minute, its
	## second if it has one, a fraction of it if it has one (to the millisecond: further digits are
	## dropped), and the zone, `Z` or an offset (`+01:00`, `-0230`): `2026-11-21T14:05Z`,
	## `2026-11-21T15:05:03.250+01:00`. Text with no zone isn't a moment (where would it be?), nor
	## an hour past 23.
	from_iso_str : Str -> Try(I64, [InvalidDateTimeFormat])
	from_iso_str = |text| {
		bytes = text.to_utf8()
		at = bytes.find_first_index(|byte| byte == 'T' or byte == 't') ?? return Err(InvalidDateTimeFormat)
		date = Date.from_iso_str(Str.from_utf8_lossy(bytes.take_first(at))) ?? return Err(InvalidDateTimeFormat)
		time = bytes.drop_first(at + 1)
		hour = digits(time, 0, 2)?
		minute = if (time.get(2) == Ok(':')) digits(time, 3, 2)? else return Err(InvalidDateTimeFormat)
		has_second = time.get(5) == Ok(':')
		second = if (has_second) digits(time, 6, 2)? else 0
		after_second = if (has_second) 8 else 5
		fraction = if (time.get(after_second) == Ok('.')) time.drop_first(after_second + 1).keep_while(is_digit) else []
		if time.get(after_second) == Ok('.') and fraction.is_empty() {
			return Err(InvalidDateTimeFormat)
		}
		milli = digits(fraction.take_first(3).concat(List.repeat('0', 3 - U64.min(3, fraction.len()))), 0, 3)?
		zone = time.drop_first(if (fraction.is_empty()) after_second else after_second + 1 + fraction.len())
		offset = offset_minutes(zone)?
		if hour > 23 or minute > 59 or second > 59 {
			Err(InvalidDateTimeFormat)
		} else {
			Ok(Date.to_days_since_epoch(date) * 86_400_000 + hour * 3_600_000 + minute * 60_000 + second * 1000 + milli - offset * 60_000)
		}
	}

	## As HTTP writes a moment (RFC 9110's IMF-fixdate: `Expires`, `Last-Modified`, `Retry-After`),
	## in UTC to the second: `Sat, 21 Nov 2026 14:05:03 GMT`.
	to_http_date : I64 -> Str
	to_http_date = |ms| {
		at = parts(ms)
		"${weekday_name(at.date)}, ${two(at.date.day)} ${month_name(at.date)} ${four(at.date.year)} ${two(at.hour)}:${two(at.minute)}:${two(at.second)} GMT"
	}

	## The moment an HTTP date names, as `to_http_date` writes one: `Sat, 21 Nov 2026 14:05:03 GMT`.
	## The two older forms HTTP once had (`Saturday, 21-Nov-26 …`, C's `asctime`) aren't read.
	from_http_date : Str -> Try(I64, [InvalidDateTimeFormat])
	from_http_date = |text|
		match text.split_on(" ") {
			[weekday, day, month, year, time, "GMT"] if weekdays.any(|name| "${name}," == weekday) => {
				d = digits(day.to_utf8(), 0, 2)?
				m = (months.find_first_index(|name| name == month) ?? return Err(InvalidDateTimeFormat)).to_i64_wrap() + 1
				y = if (year.count_utf8_bytes() == 4) digits(year.to_utf8(), 0, 4)? else return Err(InvalidDateTimeFormat)
				clock = time.to_utf8()
				if clock.len() != 8 or clock.get(2) != Ok(':') or clock.get(5) != Ok(':') {
					return Err(InvalidDateTimeFormat)
				}
				hour = digits(clock, 0, 2)?
				minute = digits(clock, 3, 2)?
				second = digits(clock, 6, 2)?
				if y < 1 or d < 1 or d > Date.days_in_month(y, m) or hour > 23 or minute > 59 or second > 59 {
					Err(InvalidDateTimeFormat)
				} else {
					Ok(Date.to_days_since_epoch(Date.ymd(y, m, d)) * 86_400_000 + hour * 3_600_000 + minute * 60_000 + second * 1000)
				}
			}
			_ => Err(InvalidDateTimeFormat)
		}

	## As email writes a moment (RFC 5322's date-time, a message's `Date:` header), in UTC to the
	## second: `Sat, 21 Nov 2026 14:05:03 +0000`.
	to_email_date : I64 -> Str
	to_email_date = |ms| {
		at = parts(ms)
		"${weekday_name(at.date)}, ${at.date.day.to_str()} ${month_name(at.date)} ${four(at.date.year)} ${two(at.hour)}:${two(at.minute)}:${two(at.second)} +0000"
	}
}

weekdays : List(Str)
weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

months : List(Str)
months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

weekday_name : Date -> Str
weekday_name = |date| weekdays.get(Date.weekday(date).to_u64_wrap()) ?? "?"

month_name : Date -> Str
month_name = |date| months.get((date.month - 1).to_u64_wrap()) ?? "?"

## A moment's day, and the time of day on it, in UTC.
parts : I64 -> { date : Date, hour : I64, minute : I64, second : I64, milli : I64 }
parts = |ms| {
	date = Date.from_millis_since_epoch(ms)
	of_day = ms - Date.to_days_since_epoch(date) * 86_400_000
	{ date, hour: of_day // 3_600_000, minute: of_day // 60_000 % 60, second: of_day // 1000 % 60, milli: of_day % 1000 }
}

## `Z` (or `z`) as 0; `+01:00`, `-0230` as minutes east of UTC.
offset_minutes : List(U8) -> Try(I64, [InvalidDateTimeFormat])
offset_minutes = |zone|
	match zone {
		['Z'] | ['z'] => Ok(0)
		[sign, h1, h2, ':', m1, m2] | [sign, h1, h2, m1, m2] if sign == '+' or sign == '-' => {
			hours = digits([h1, h2], 0, 2)?
			minutes = digits([m1, m2], 0, 2)?
			if hours > 23 or minutes > 59 {
				Err(InvalidDateTimeFormat)
			} else {
				Ok((if (sign == '-') -1 else 1) * (hours * 60 + minutes))
			}
		}
		_ => Err(InvalidDateTimeFormat)
	}

is_digit : U8 -> Bool
is_digit = |byte| byte >= '0' and byte <= '9'

## The number `count` digits from `start` are: digits alone (no sign, no space).
digits : List(U8), U64, U64 -> Try(I64, [InvalidDateTimeFormat])
digits = |bytes, start, count| {
	taken = bytes.sublist({ start, len: count })
	if taken.len() != count or !taken.all(is_digit) {
		Err(InvalidDateTimeFormat)
	} else {
		Ok(taken.fold(0, |sum, byte| sum * 10 + (byte - '0').to_i64()))
	}
}

two : I64 -> Str
two = |n| if (n < 10) "0${n.to_str()}" else n.to_str()

three : I64 -> Str
three = |n| if (n < 10) "00${n.to_str()}" else if (n < 100) "0${n.to_str()}" else n.to_str()

four : I64 -> Str
four = |n| {
	text = n.to_str()
	"${Str.repeat("0", 4 - U64.min(4, text.count_utf8_bytes()))}${text}"
}

# ISO 8601, both ways: the epoch, a leap day, before the epoch, the last moment of a year.
expect Moment.to_iso_str(0) == "1970-01-01T00:00:00.000Z"
expect Moment.to_iso_str(1_795_042_077_181) == "2026-11-18T22:47:57.181Z"
expect Moment.to_iso_str(951_782_400_000) == "2000-02-29T00:00:00.000Z"
expect Moment.to_iso_str(-1) == "1969-12-31T23:59:59.999Z"
expect Moment.to_iso_str(4_102_444_799_999) == "2099-12-31T23:59:59.999Z"
expect [0, 1_795_042_077_181, 951_782_400_000, -1, -86_400_000, 4_102_444_799_999, -62_135_596_800_000].all(|ms| Moment.from_iso_str(Moment.to_iso_str(ms)) == Ok(ms))
expect Moment.from_iso_str("1970-01-01T00:00:00Z") == Ok(0)
expect Moment.from_iso_str("2026-11-18T22:47:57.181Z") == Ok(1_795_042_077_181)
expect Moment.from_iso_str("2026-11-20T15:00:00+01:00") == Ok(1_795_183_200_000)
expect Moment.from_iso_str("2026-11-20T15:00:00+0100") == Ok(1_795_183_200_000)
expect Moment.from_iso_str("2026-11-20T14:00Z") == Ok(1_795_183_200_000)
expect Moment.from_iso_str("2026-11-20t14:00:00z") == Ok(1_795_183_200_000)
expect Moment.from_iso_str("2026-11-20T11:30:00-02:30") == Ok(1_795_183_200_000)
expect Moment.from_iso_str("2026-11-20T14:00:00.5Z") == Ok(1_795_183_200_500)
expect Moment.from_iso_str("2026-11-20T14:00:00.25Z") == Ok(1_795_183_200_250)
expect Moment.from_iso_str("2026-11-20T14:00:00.123456789Z") == Ok(1_795_183_200_123)
expect Moment.from_iso_str("1969-12-31T23:59:59.999Z") == Ok(-1)
expect Moment.from_iso_str("2028-02-29T10:00:00Z").is_ok()
expect ["2026-11-20T14:00:00", "2026-11-20", "2026-11-20T24:00:00Z", "2026-11-20T23:60:00Z", "2026-11-20T23:00:60Z", "2026-02-29T10:00:00Z", "2026-11-20T10:00:00+24:00", "2026-11-20T10:00:00.Z", "2026-11-20T10:00:00Z ", "2026-11-20T1:00:00Z", "2026-11-20T10:+0:00Z", "2026-11-20 10:00:00Z", "tomorrow"].all(|text| Moment.from_iso_str(text) == Err(InvalidDateTimeFormat))

# HTTP dates, both ways (RFC 9110's own example).
expect Moment.to_http_date(784_111_777_000) == "Sun, 06 Nov 1994 08:49:37 GMT"
expect Moment.to_http_date(0) == "Thu, 01 Jan 1970 00:00:00 GMT"
expect Moment.to_http_date(951_782_400_000) == "Tue, 29 Feb 2000 00:00:00 GMT"
expect Moment.to_http_date(4_102_444_799_999) == "Thu, 31 Dec 2099 23:59:59 GMT"
expect Moment.from_http_date("Sun, 06 Nov 1994 08:49:37 GMT") == Ok(784_111_777_000)
expect Moment.from_http_date("Wed, 21 Oct 2015 07:28:00 GMT") == Ok(1_445_412_480_000)
expect Moment.from_http_date("Thu, 01 Jan 1970 00:00:00 GMT") == Ok(0)
expect Moment.from_http_date("Sat, 29 Feb 2020 23:59:59 GMT") == Ok(1_583_020_799_000)
expect Moment.from_http_date("Fri, 31 Dec 2100 12:00:00 GMT") == Ok(4_133_937_600_000)
expect Moment.from_http_date("Wed, 31 Dec 1969 23:59:59 GMT") == Ok(-1000)
expect [0, 784_111_777_000, 951_782_400_000, -1000].all(|ms| Moment.from_http_date(Moment.to_http_date(ms)) == Ok(ms))
expect ["Wed, 21 Oct 2015 07:28:00 PST", "Wed, 21 Okt 2015 07:28:00 GMT", "Wed, 32 Oct 2015 07:28:00 GMT", "Sat, 29 Feb 2026 00:00:00 GMT", "Wed, 21 Oct 2015 7:28 GMT", "Wed, 21 Oct 2015 07:28:00", "Wednesday, 21-Oct-15 07:28:00 GMT", "Wed Oct 21 07:28:00 2015", "Wed, 21 Oct 15 07:28:00 GMT", "Wed, +1 Oct 2015 07:28:00 GMT", "21 Oct 2015 07:28:00 GMT"].all(|text| Moment.from_http_date(text) == Err(InvalidDateTimeFormat))

# Email's dates (RFC 5322).
expect Moment.to_email_date(1_795_211_647_000) == "Fri, 20 Nov 2026 21:54:07 +0000"
expect Moment.to_email_date(0) == "Thu, 1 Jan 1970 00:00:00 +0000"
expect Moment.to_email_date(951_782_400_000) == "Tue, 29 Feb 2000 00:00:00 +0000"
