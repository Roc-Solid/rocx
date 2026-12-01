import charts.Format
import Days
import Report

## The words the pages put around the numbers: plain Roc, on no platform, so the server and the
## browser write them alike.
Words := [].{

	## A latency: `168 ms`, or `<1 ms` for a check of this machine.
	latency : U64 -> Str
	latency = |ms| if (ms == 0) "<1 ms" else "${ms.to_str()} ms"

	## Latencies each half hour, oldest first, as a line chart's points: across by the hours before
	## the last (`-23.5` to `0` for a day's 48), up by milliseconds.
	half_hours : List(U64) -> List({ x : Dec, y : Dec })
	half_hours = |latencies| {
		last = latencies.len().to_dec() - 1.0
		latencies.map_with_index(|ms, i| { x: (i.to_dec() - last) / 2.0, y: ms.to_dec() })
	}

	## An `x` of `half_hours`, as the chart's axis says it: `now`, `5 h ago`, `3.5 h ago`.
	hours_ago : Dec -> Str
	hours_ago = |hours| if (hours >= 0.0) "now" else "${Format.num(-hours, 1)} h ago"

	## The 90-day strip, for a screen reader: how many days went how.
	strip : List(Report.Day) -> Str
	strip = |days| {
		count = |level| days.count_if(|each| each.level == level)
		parts = [(Good, "fine"), (Minor, "with some downtime"), (Major, "with a lot of downtime"), (NoData, "without checks")]
			.keep_if(|(level, _)| count(level) > 0)
			.map(|(level, words)| "${count(level).to_str()} ${words}")
		"The last ${days.len().to_str()} days: ${Str.join_with(parts, ", ")}."
	}

	## A day of the strip, for its tooltip: `Nov 10: 99.62%`, or `Nov 10: no checks`.
	day : Report.Day -> Str
	day = |each|
		match each.level {
			NoData => "${Days.label(each.day)}: no checks"
			Good | Minor | Major => "${Days.label(each.day)}: ${each.uptime}"
		}

	## What the live channel said, as the page announces it (`aria-live`): nothing for a check that
	## passed.
	news : { name : Str, what : Report.What } -> Str
	news = |{ name, what }|
		match what {
			Opened => "${name} is down: an incident is open."
			Closed => "${name} is back: its incident is resolved."
			Up => ""
			Down => "${name} failed a check."
			Paused => "${name} is paused."
			Resumed => "${name} is checked again."
			Updated => "There is news about ${name}."
		}

	## How often a monitor is checked: `every 30 s`, `every 5 min`, `every 2 h`.
	every : U64 -> Str
	every = |seconds|
		if seconds % 3600 == 0 {
			"every ${(seconds // 3600).to_str()} h"
		} else if seconds % 60 == 0 {
			"every ${(seconds // 60).to_str()} min"
		} else {
			"every ${seconds.to_str()} s"
		}
}

expect Words.latency(0) == "<1 ms"
expect Words.latency(168) == "168 ms"
expect Words.half_hours([120, 80, 95]) == [{ x: -1.0, y: 120.0 }, { x: -0.5, y: 80.0 }, { x: 0.0, y: 95.0 }]
expect Words.hours_ago(0.0) == "now" and Words.hours_ago(-20.0) == "20 h ago" and Words.hours_ago(-3.5) == "3.5 h ago"
expect Words.strip([{ day: "2026-11-20", level: Good, uptime: "100%" }, { day: "2026-11-21", level: Good, uptime: "100%" }, { day: "2026-11-22", level: Minor, uptime: "98.10%" }]) == "The last 3 days: 2 fine, 1 with some downtime."
expect Words.day({ day: "2026-11-10", level: Minor, uptime: "98.10%" }) == "Nov 10: 98.10%"
expect Words.day({ day: "2026-11-10", level: NoData, uptime: "—" }) == "Nov 10: no checks"
expect Words.news({ name: "Payments API", what: Opened }) == "Payments API is down: an incident is open."
expect Words.news({ name: "Payments API", what: Up }) == ""
expect Words.every(30) == "every 30 s"
expect Words.every(300) == "every 5 min"
expect Words.every(7200) == "every 2 h"
