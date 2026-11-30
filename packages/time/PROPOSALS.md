# time: proposals

What the package doesn't do yet, each with what it would take. Nothing is waiting on the platform.

1. **Time zones.** A moment's wall-clock time in a named zone (`Europe/Warsaw`), summer time
   included, needs the zone's rules (the IANA database), which the package doesn't carry.
   packages/intl writes a moment at a fixed offset (`intl.in_offset(60)`); its PROPOSALS (5, "Time
   zones") weighs where the rules would come from (the browser's `Intl`, the server's host, or a
   table in Roc).
2. **A time of day, and durations.** `14:05` on its own (an opening hour), and a span such as
   `PT1H30M` (ISO 8601's durations). Today a time of day is minutes or seconds in an `I64`, and a span
   milliseconds.
3. **ISO weeks and days of the year.** `2026-W47-6` and `2026-325`: the week a day is in, for a
   planner's view.
4. **roc-isodate.** imclerran/roc-isodate covers all of these, for the older compiler, under the
   GPL-3.0 (Roc Solid is MIT). This package uses its names where they overlap (`from_iso_str`,
   `to_iso_str`, `from_days_since_epoch`, `add_days`, `add_months`, `weekday`, `days_in_month`,
   `is_leap`, `InvalidDateFormat`), so moving to it, or to a package like it under a licence Roc
   Solid can take, stays cheap.
