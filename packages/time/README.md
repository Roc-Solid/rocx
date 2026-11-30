# time

Days on the calendar and moments in time, for Roc Solid apps, in plain Roc on no platform: the
server, a page in the browser, a phone and an `expect` count them the same way. `Date` is a day (a
year, a month and a day, with no time and no zone): read and written as ISO 8601 (`2026-11-21`), as
a form's field and as JSON, counted in days from 1970-01-01 both ways, moved by days and months,
compared and sorted. `Moment` writes and reads a moment (milliseconds since 1970-01-01 at midnight
UTC) in the formats that carry one: ISO 8601 (`2026-11-21T14:05:03.250Z`), HTTP's headers
(`Sat, 21 Nov 2026 14:05:03 GMT`) and email's (`Sat, 21 Nov 2026 14:05:03 +0000`).

packages/forms reads a date field into a `Date`, packages/intl writes one as each locale does, and
packages/jobs, admin, email, posthog, storage and push count their dates with it. The user guide is
the docs site's [Time page](https://roc-solid.github.io/ecosystem/time); this file is the reference.

## Installing it

Name the package in the app's header, then import what you use:

```roc
app [program] { pf: platform "../server/platform/main.roc", time: "../packages/time/main.roc" }
```

```roc
import time.Date     # a day
import time.Moment   # a moment's formats
```

A package that uses it (forms, intl) names it in its own header, so an app that only passes a form's
day along doesn't have to; an app that names `Date` in its own code does.

## A day

```roc
due = Date.from_iso_str("2026-12-01")?            # Err(InvalidDateFormat) for "2026-02-30"
Date.to_iso_str(due.add_days(7))                  # "2026-12-08"
Date.days_between(today, due)                     # 3: due in three days
if (due < today) "Overdue" else "Open"
Date.from_millis_since_epoch(Time.now_millis!({}).to_i64_wrap())  # today, in UTC
```

A `Date` is a record underneath (`date.year`, `date.month` from 1 for January, `date.day`), in the
proleptic Gregorian calendar. Days count from 1970-01-01 in both directions (Howard Hinnant's
algorithms), so a day before it is a negative count, and a chart's axis of days is a number.

| Function | Type | What it does |
|---|---|---|
| `ymd` | `I64, I64, I64 -> Date` | The day `year`-`month`-`day`. A day or a month past its end rolls over: `ymd(2026, 2, 30)` is March 2nd. |
| `from_iso_str` | `Str -> Try(Date, [InvalidDateFormat])` | The day ISO 8601 text names, as `<input type="date">` sends it: a year of four digits or more (from 1), two of month, two of day. `2026-02-30` isn't one, nor `2026-2-28`, nor text with a space around it. |
| `to_iso_str` | `Date -> Str` | `2026-01-09`. |
| `from_days_since_epoch` | `I64 -> Date` | The day `days` after 1970-01-01 (0 is that day, -1 the one before). |
| `to_days_since_epoch` | `Date -> I64` | The other way. |
| `from_millis_since_epoch` | `I64 -> Date` | The day a moment is on, in UTC. In a zone `offset` minutes east of UTC: `from_millis_since_epoch(ms + offset * 60_000)`. |
| `weekday` | `Date -> I64` | 0 for Sunday, 1 for Monday, to 6 for Saturday. |
| `add_days` | `Date, I64 -> Date` | `count` days later (earlier when negative). |
| `add_months` | `Date, I64 -> Date` | `count` months later, the day kept within its month: January 31st and one month is February 28th (29th in a leap year). |
| `days_between` | `Date, Date -> I64` | From the first to the second: 1 from one day to the next, fewer than none backwards. |
| `days_in_month` | `I64, I64 -> I64` | How many days a month of a year has. |
| `is_leap` | `I64 -> Bool` | Whether a year has February 29th. |

Days compare with `==`, `<`, `<=`, `>` and `>=` (`is_eq`, `is_lt` and the rest), and sort
(`order_relative_to`: `days.sort()`).

## In a form and in JSON

A `Date` is read and written as its text, `"2026-11-21"`, by any format that reads text: JSON, and a
form's fields (the platform's `FormBody`). Text that isn't a day is the format's invalid value. So a
record that holds a day is an endpoint's body like any other, and packages/forms' `Value.date` and
`Form.date` read a field into one (examples/tasks):

```roc
Adding : { title : Str, due : Try(Date, [Missing]) }

adding : Form(Adding)
adding = { title: Form.text("title", [Required]), due: Form.optional("due", Value.date([Min("2026-01-01")])) }.Form
```

## As a reader's language writes it

packages/intl writes a day as each locale does: `intl.day(date, Long)` is `January 5, 2026` in
English and `5 stycznia 2026` in Polish, and `intl.month_year(date)` a calendar's heading. A moment
in a reader's zone is intl's too (`intl.date_time(ms, Medium, Short)`).

## A moment

`Moment` writes and reads milliseconds since 1970-01-01 at midnight UTC (before it, fewer than
none), as the platforms' `Time.now_millis!({})` gives them (a `U64`: `.to_i64_wrap()` it). Each
writes UTC.

| Function | Type | What it does |
|---|---|---|
| `to_iso_str` | `I64 -> Str` | ISO 8601 (RFC 3339), as JavaScript's `toISOString` writes it, to the millisecond: `2026-11-21T14:05:03.250Z`. |
| `from_iso_str` | `Str -> Try(I64, [InvalidDateTimeFormat])` | ISO 8601 text: a day, `T`, the hour and minute, its second and a fraction of it if it has them (digits past the millisecond are dropped), and the zone, `Z` or an offset (`+01:00`, `-0230`). Text with no zone isn't a moment. |
| `to_http_date` | `I64 -> Str` | As HTTP writes one (RFC 9110's IMF-fixdate: `Expires`, `Last-Modified`, `Retry-After`), to the second: `Sat, 21 Nov 2026 14:05:03 GMT`. |
| `from_http_date` | `Str -> Try(I64, [InvalidDateTimeFormat])` | The other way. HTTP's two older forms (`Saturday, 21-Nov-26 …`, C's `asctime`) aren't read. |
| `to_email_date` | `I64 -> Str` | As email writes one (RFC 5322, a message's `Date:` header), to the second: `Sat, 21 Nov 2026 14:05:03 +0000`. |

The server platform writes a cookie's `Expires` itself (`Server.set_cookie`), since a platform
can't import a package.

## On a phone

Pure Roc runs the same everywhere: in the browser, on Android and on iOS, a `Date` is the same day
and a `Moment` the same text. Nothing here reaches past Roc, so there is nothing for a phone to
answer.

## How it is tested

`roc test packages/time/main.roc` runs the `expect`s (`just test-rocx` runs every package's): ISO
text both ways, and what isn't a day; leap years (2000, 1900, 2024); every month's end; the epoch
and days before it, back to the year 1; every day of four centuries counted there and back; weekdays;
months added past a month's end; sorting; JSON both ways; ISO moments with offsets and fractions;
and HTTP and email dates against known strings (RFC 9110's own example among them).

## Not yet

Time zones (a moment's wall-clock time in `Europe/Warsaw`), a time of day on its own, durations and
ISO weeks: see [PROPOSALS.md](PROPOSALS.md).
