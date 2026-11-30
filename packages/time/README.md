# time

Days on the calendar and moments in time, for Roc Solid apps, in plain Roc on no platform: the
server, a page in the browser, a phone and an `expect` count them the same way. `Date` is a day (a
year, a month and a day, with no time and no zone): read and written as ISO 8601 (`2026-11-21`), as
a form's field and as JSON, counted in days from 1970-01-01 both ways, moved by days and months,
compared and sorted. `Moment` writes and reads a moment (milliseconds since 1970-01-01 at midnight
UTC) in the formats that carry one: ISO 8601 (`2026-11-21T14:05:03.250Z`), HTTP's headers
(`Sat, 21 Nov 2026 14:05:03 GMT`) and email's (`Sat, 21 Nov 2026 14:05:03 +0000`).

The docs site's [Time page](https://roc-solid.github.io/ecosystem/time) is the reference: a day's
calls worked as the page renders, a day in a form and in JSON, a moment's formats, every function's
type, and how it is tested.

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

## API

```roc
due = Date.from_iso_str("2026-12-01")?            # Err(InvalidDateFormat) for "2026-02-30"
Date.to_iso_str(due.add_days(7))                  # "2026-12-08"
Date.days_between(today, due)                     # 3: due in three days
if (due < today) "Overdue" else "Open"
```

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

`Moment` has `to_iso_str`, `from_iso_str`, `to_http_date`, `from_http_date` and `to_email_date`
([A moment](https://roc-solid.github.io/ecosystem/time#moment-api)).

## On a phone

Pure Roc runs the same everywhere: in the browser, on Android and on iOS, a `Date` is the same day
and a `Moment` the same text. Nothing here reaches past Roc, so there is nothing for a phone to
answer.

`PROPOSALS.md` says what it waits on.
