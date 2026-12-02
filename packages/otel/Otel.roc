import pf.Env
import pf.Http
import pf.Kv
import pf.Log
import pf.Middleware
import pf.Plugin
import pf.Server
import pf.Time
import pf.Trace
import Config
import Metric
import Otlp
import Points

## OpenTelemetry metrics on the server, as a plugin (`Otel.plugin({})`): `record!` a measurement,
## `middleware` to time every request (`http.server.request.duration`, by method, route and
## status). A measurement goes into the server's memory (`Kv`, a list of the newest
## `Otel.buffered`); the plugin's loop takes what is there each second into its sums, and sends them
## every `OTEL_METRIC_EXPORT_INTERVAL` to `OTEL_EXPORTER_OTLP_ENDPOINT` as OTLP/HTTP JSON (`Config`),
## and once more as the server stops. With no endpoint, nothing is measured, kept or sent. Nothing
## is written to the database: a restart starts the sums again, as their start time says (OTLP's
## cumulative sums), which a collector reads as a counter that was reset.
Otel := [].{

	## The plugin's options: the headers each export is sent with (`name=value,…`, as
	## `OTEL_EXPORTER_OTLP_HEADERS` has them), which carry a collector's credentials, so a secret:
	## `headers!` finds them as the server starts, `OTEL_EXPORTER_OTLP_METRICS_HEADERS` or else
	## `OTEL_EXPORTER_OTLP_HEADERS` from the environment, unless the app gives a function of its own
	## (D-177).
	Options := { headers! : (() => Str) ?? headers_from_env! }

	## The plugin: its start reads the `OTEL_*` settings once (`Config`; the headers from
	## `headers!`), its check says where the metrics go (`otel.metrics`, on the log), and its loop
	## (`otel.export`) adds up and sends.
	##
	##     # main.roc
	##     plugins: [Otel.plugin({})],
	##
	##     # routes/+middleware.roc
	##     middleware = Otel.middleware().then(Middlewares.default)
	plugin : Otel.Options -> Plugin.Value(context)
	plugin = |options| {
		headers! = options.headers!
		{
			name: "otel",
			starts: [|_context| started!(headers!())],
			checks: [{ name: "otel.metrics", run!: |_context| checked!() }, { name: "otel.traces", run!: |_context| traces_checked!() }],
			loops: [{ name: "otel.export", run!: |_context| exporter!() }, { name: "otel.spans", run!: |_context| spans_exporter!() }],
		}
	}

	## A measurement of `instrument`, labelled with `attributes`: added to its sums (a gauge's: its
	## value now), which go out with the next export. Nothing with metrics off; nothing, said once on
	## the log, when the app's plugins don't list `Otel.plugin`.
	##
	##     Otel.record!(signups, 1, [{ name: "plan", value: "pro" }])
	##     Otel.record!(waiting, 12, [])
	record! : Metric.Instrument, Dec, List(Metric.Attribute) => {}
	record! = |instrument, value, attributes|
		match Plugin.kept!(on_key) {
			Ok("on") => Kv.push!(buffer_key, Metric.measure(instrument, value, attributes), { keep: Otel.buffered })
			Ok(_) => {}
			Err(NotFound) =>
				match Kv.add!("otel:unlisted", Bool.True, {}) {
					Ok({}) => Log.warn!("otel: Otel.record! was called, but the app's plugins don't list Otel.plugin({}), so nothing is measured", { instrument: instrument.name })
					Err(Exists) => {}
				}
		}

	## How many measurements wait in memory for the loop at most (it takes them each second): past
	## it, the oldest go, which only a server measuring more than this a second would see.
	buffered : U64
	buffered = 20_000

	## How long the server took to answer a request, in seconds, by `http.request.method`,
	## `http.route` (the route's pattern, `/posts/[id]`, never its path) and
	## `http.response.status_code`, as OpenTelemetry's HTTP conventions name them.
	request_duration : Metric.Instrument
	request_duration = Metric.histogram({ name: "http.server.request.duration", description: "Duration of HTTP server requests.", unit: "s", buckets: Metric.seconds })

	## Times every request it runs around (`request_duration`). First in the app's middleware
	## (routes/+middleware.roc), so it times the rest too:
	##
	##     middleware = Otel.middleware().then(Middlewares.default)
	middleware : () -> Middleware(context, context)
	middleware = ||
		Middleware.make(
			|request, context, next!| {
				started = Time.now_nanos!()
				answer = next!(request, context)
				took = Time.now_nanos!() - started
				Otel.record!(Otel.request_duration, took.to_dec() / 1_000_000_000.0, [{ name: "http.request.method", value: method_of(request) }, { name: "http.route", value: request.route }, { name: "http.response.status_code", value: answer.status.to_str() }])
				answer
			},
		)
}

## Where the plugin's start says whether metrics are on (`on`, `off`), for `record!` to read.
on_key : Str
on_key = "otel:metrics"

## The measurements waiting for the loop, newest first.
buffer_key : Str
buffer_key = "otel:measurements"

## How often the loop takes the measurements waiting: each second (or each export, if sooner).
drain_ms : U64
drain_ms = 1_000

## Where the plugin's start keeps the headers `headers!` found.
headers_key : Str
headers_key = "otel:headers"

## The headers the variables give: `OTEL_EXPORTER_OTLP_METRICS_HEADERS`, or else
## `OTEL_EXPORTER_OTLP_HEADERS`; "" for none.
headers_from_env! : () => Str
headers_from_env! = || Env.var!("OTEL_EXPORTER_OTLP_METRICS_HEADERS") ?? (Env.var!("OTEL_EXPORTER_OTLP_HEADERS") ?? "")

## The plugin's start: the headers `headers!` found, and whether metrics are on, kept for
## `record!`.
started! : Str => Try({}, Str)
started! = |headers| {
	Plugin.keep!(headers_key, headers)
	Plugin.keep!(on_key, if (settings!().is_ok()) "on" else "off")
	# Traces (D-199): the spans that finish kept for the loop that sends them.
	if (trace_settings!().is_ok()) Trace.subscribe!(subscriber) else {}
	Ok({})
}

## The plugin's name for the spans it takes (`Trace.subscribe!`).
subscriber : Str
subscriber = "otel"

## How often the spans that finished are sent: every five seconds (OpenTelemetry's batch processor's
## `OTEL_BSP_SCHEDULE_DELAY`), and as the server stops.
spans_every_ms : U64
spans_every_ms = 5_000

## The most spans one request sends: what is left goes in the next.
spans_at_once : U64
spans_at_once = 512

## The plugin's check for traces: where the spans go, or why they don't.
traces_checked! : () => Try(Str, Str)
traces_checked! = ||
	match trace_settings!() {
		Ok(settings) => Ok("traces sent to ${settings.endpoint}")
		Err(Off) => Ok("traces off: no endpoint, or OTEL_SDK_DISABLED or OTEL_TRACES_EXPORTER=none says so")
	}

## Where spans go (`Config.traces`), the headers as the metrics' (the plugin's `headers!`, unless
## `OTEL_EXPORTER_OTLP_TRACES_HEADERS` names its own).
trace_settings! : () => Try(Config.TraceSettings, [Off])
trace_settings! = || {
	headers = Plugin.kept!(headers_key) ?? headers_from_env!()
	var $found = [{ name: "OTEL_EXPORTER_OTLP_HEADERS", value: headers }]
	for name in Config.variables {
		if name != "OTEL_EXPORTER_OTLP_HEADERS" and name != "OTEL_EXPORTER_OTLP_METRICS_HEADERS" {
			match Env.var!(name) {
				Ok(value) => {
					$found = $found.append({ name, value })
				}
				Err(NotFound) => {}
			}
		}
	}
	Config.traces($found, "unknown_service")
}

## The plugin's loop for spans, for as long as the server runs: every five seconds, and as the
## server stops, the spans that finished sent, so many at once; spans dropped (taken too seldom)
## said on the log.
spans_exporter! : () => {}
spans_exporter! = ||
	match trace_settings!() {
		Err(Off) => {}
		Ok(settings) => {
			var $going = Bool.True
			while $going {
				$going = waited!(spans_every_ms)
				taken = Trace.take!(subscriber)
				if taken.dropped > 0 {
					Log.warn!("otel: spans were dropped", { dropped: taken.dropped, why: "more finished between two sends than the host keeps" })
				}
				var $left = taken.spans
				while !$left.is_empty() {
					spans_sent!(settings, $left.take_first(spans_at_once))
					$left = $left.drop_first(spans_at_once)
				}
			}
		}
	}

## Sends spans to the collector; what goes wrong is logged, and those spans go.
spans_sent! : Config.TraceSettings, List(Trace.Span) => {}
spans_sent! = |settings, spans| {
	body = Otlp.spans(settings.resource, spans)
	init : Http.Init
	init = { method: Post, headers: [{ name: "content-type", value: "application/json" }].concat(settings.headers), body: Http.bytes(body.to_utf8()), timeout_ms: settings.timeout_ms, max_bytes: 1_048_576, redirect: Manual }
	match Http.fetch!(settings.endpoint, init) {
		Ok(answer) =>
			if answer.status >= 200 and answer.status < 300 {
				{}
			} else {
				Log.warn!("otel: the collector refused the spans", { endpoint: settings.endpoint, status: answer.status, count: spans.len(), answer: Str.from_utf8_lossy(answer.body.take_first(300)) })
			}
		Err(HttpErr(why)) => Log.warn!("otel: the spans couldn't be sent", { endpoint: settings.endpoint, count: spans.len(), error: why })
		Err(TimedOut) => Log.warn!("otel: the spans couldn't be sent", { endpoint: settings.endpoint, count: spans.len(), error: "timed out" })
		Err(TooLarge) => Log.warn!("otel: the collector's answer was too large", { endpoint: settings.endpoint })
	}
}

## The plugin's check: where the metrics go, or why they don't.
checked! : () => Try(Str, Str)
checked! = ||
	match settings!() {
		Ok(settings) => Ok("sent to ${settings.endpoint} every ${(settings.interval_ms // 1000).to_str()} s")
		Err(Off) => Ok("off: OTEL_EXPORTER_OTLP_ENDPOINT isn't set, or OTEL_SDK_DISABLED or OTEL_METRICS_EXPORTER=none says so")
	}

## The settings the environment gives (`Config`), with the headers the plugin's start found
## (without the plugin, the environment's), or `Err(Off)`.
settings! : () => Try(Config.Settings, [Off])
settings! = || {
	headers = Plugin.kept!(headers_key) ?? headers_from_env!()
	var $found = [{ name: "OTEL_EXPORTER_OTLP_METRICS_HEADERS", value: headers }]
	for name in Config.variables {
		if name != "OTEL_EXPORTER_OTLP_METRICS_HEADERS" and name != "OTEL_EXPORTER_OTLP_HEADERS" {
			match Env.var!(name) {
				Ok(value) => {
					$found = $found.append({ name, value })
				}
				Err(NotFound) => {}
			}
		}
	}
	Config.from($found, "unknown_service")
}

## The plugin's loop, for as long as the server runs: each second the measurements waiting added to
## the sums (kept here, in the loop's own memory); every export interval, and as the server stops,
## the sums sent; measurements dropped since the last export (`Points.add`'s) said on the log.
exporter! : () => {}
exporter! = ||
	match settings!() {
		Err(Off) => {}
		Ok(settings) => {
			step = U64.min(drain_ms, settings.interval_ms)
			var $state = { ..Points.empty, start_nanos: Time.now_nanos!() }
			var $since_ms = 0
			var $dropped = 0
			var $going = Bool.True
			while $going {
				$going = waited!(step)
				$state = drained!($state)
				$since_ms = $since_ms + step
				if $since_ms >= settings.interval_ms or !$going {
					send!(settings, $state)
					if $state.dropped > $dropped {
						Log.warn!("otel: measurements were dropped", { dropped: $state.dropped - $dropped, why: "a counter's negative value, an instrument measured as two kinds, or a series past the limit of each instrument's" })
						$dropped = $state.dropped
					}
					$since_ms = 0
				}
			}
		}
	}

## `state` with the measurements waiting added, oldest first (so a gauge ends at its newest value).
drained! : Points.State => Points.State
drained! = |state| {
	taken : Try(List(Metric.Measurement), [NotFound, BadValue(Str)])
	taken = Kv.take!(buffer_key)
	match taken {
		Ok(measurements) => measurements.fold_rev(state, |measurement, sums| Points.add(sums, measurement))
		Err(NotFound) => state
		Err(BadValue(why)) => {
			Log.error!("otel: the measurements waiting couldn't be read, and are dropped", { error: why })
			state
		}
	}
}

## Sleeps `ms`, a quarter of a second at a time: `Bool.False` as soon as the server is stopping.
waited! : U64 => Bool
waited! = |ms| {
	var $left = ms
	var $going = !Plugin.stopping!()
	while $going and $left > 0 {
		step = U64.min($left, 250)
		Time.sleep!(step)
		$left = $left - step
		$going = !Plugin.stopping!()
	}
	$going
}

## Sends the sums to the collector. What goes wrong is logged, and the next export sends it all
## again: the sums are cumulative.
send! : Config.Settings, Points.State => {}
send! = |settings, state|
	if state.series.is_empty() {
		{}
	} else {
		body = Otlp.metrics(settings.resource, state, Time.now_nanos!())
		init : Http.Init
		init = { method: Post, headers: [{ name: "content-type", value: "application/json" }].concat(settings.headers), body: Http.bytes(body.to_utf8()), timeout_ms: settings.timeout_ms, max_bytes: 1_048_576, redirect: Manual }
		match Http.fetch!(settings.endpoint, init) {
			Ok(answer) =>
				if answer.status >= 200 and answer.status < 300 {
					{}
				} else {
					Log.warn!("otel: the collector refused the metrics", { endpoint: settings.endpoint, status: answer.status, answer: Str.from_utf8_lossy(answer.body.take_first(300)) })
				}
			Err(HttpErr(why)) => Log.warn!("otel: the metrics couldn't be sent", { endpoint: settings.endpoint, error: why })
			Err(TimedOut) => Log.warn!("otel: the metrics couldn't be sent", { endpoint: settings.endpoint, error: "timed out" })
			Err(TooLarge) => Log.warn!("otel: the collector's answer was too large", { endpoint: settings.endpoint })
		}
	}

## A method OpenTelemetry knows, or `_OTHER`: a client can send any, and each would be a series.
method_of : Server.Request -> Str
method_of = |request|
	match request.method {
		Other("CONNECT") | Other("TRACE") => Server.method_name(request.method)
		Other(_) => "_OTHER"
		known => Server.method_name(known)
	}
