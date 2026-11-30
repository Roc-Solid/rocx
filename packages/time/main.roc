## Time: days on the calendar and moments in time, in plain Roc on no platform, so the server, a page
## in the browser and an `expect` count them the same way. `Date` is a day (a year, a month and a
## day, with no time and no zone): read and written as ISO 8601 (`2026-11-21`), as a form's field
## and as JSON, counted in days from 1970-01-01, moved by days and months, compared and sorted.
## `Moment` writes and reads a moment (milliseconds since 1970-01-01 at midnight UTC, as
## `Time.now_millis!` gives it) as ISO 8601 (`2026-11-21T14:05:03.250Z`), as HTTP's headers do
## (`Sat, 21 Nov 2026 14:05:03 GMT`) and as email's (`Sat, 21 Nov 2026 14:05:03 +0000`). packages/intl
## writes them as each locale does. See README.md.
package [Date, Moment] {}
