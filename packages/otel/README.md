# otel

OpenTelemetry for Roc Solid apps: **metrics** and **traces** sent over OTLP, and **logs** read from
the server's JSON log. The middleware times every request by its route, and the app records numbers
of its own; every span the app and its packages record (the server platform's `Trace`, D-199: each
request, each job, each call to a model) is sent as it finishes. Everything goes to any
OpenTelemetry Collector, or to a backend that accepts OTLP/HTTP (Grafana Cloud, Honeycomb, Datadog,
and others). `examples/uptime` uses it for each check's latency and each monitor's state, and its
requests' and jobs' spans.

The docs site's [OpenTelemetry page](https://roc-solid.github.io/ecosystem/otel) is the reference:
every request timed, the app's own instruments, where they go, the collector's configuration for
the log, how it works and what it was checked against.

## Installing it

Name the package in the app's header, list its plugin, and put `Otel.middleware()` first in
`routes/+middleware.roc`, the middleware around every request (`import otel.Otel` wherever you
record). Nothing is copied into the app.

```roc
# main.roc
app [program] { otel: "…/packages/otel/main.roc", pf: platform "…/server/platform/main.roc" }

import otel.Otel
import Generated/App

program = App.program({
    init!: |started| Ok({ facts: started }),
    plugins: [Otel.plugin({})],
})
```

```roc
# routes/+middleware.roc
import otel.Otel
import ../Middlewares

middleware = Otel.middleware().then(Middlewares.default)
```

The plugin reads the standard variables once, as the server starts (`rocx dev` reads them from the
app's `.env` too). **With no endpoint, metrics are off**: nothing is measured, kept or sent.

| Variable | What it sets |
| --- | --- |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | The collector; `/v1/metrics` is added (`http://localhost:4318`). |
| `OTEL_EXPORTER_OTLP_METRICS_ENDPOINT` | The full URL, used instead when set. |
| `OTEL_EXPORTER_OTLP_HEADERS`, `OTEL_EXPORTER_OTLP_METRICS_HEADERS` | Headers, `name=value,…`, each value percent-decoded (`Authorization=Basic%20…`). The second, if set, is used instead. Or the plugin's `headers! : () => Str`, called once as the server starts (`Otel.plugin({ headers!: \|\| Vault.otel_headers!() })`), so a collector's credentials are never a value in the code (D-177). |
| `OTEL_SERVICE_NAME`, `OTEL_RESOURCE_ATTRIBUTES` | The service's name (or `service.name` in the attributes; `unknown_service` without either) and attributes (`key=value,…`). |
| `OTEL_METRIC_EXPORT_INTERVAL` | Milliseconds between sends (60000, at least 1000). |
| `OTEL_METRIC_EXPORT_TIMEOUT` | Milliseconds a send may take (30000). |
| `OTEL_SDK_DISABLED=true`, `OTEL_METRICS_EXPORTER=none` | Off. |
| `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` | Where spans go, instead of the endpoint with `/v1/traces`. With no endpoint, spans are off: none is kept for the plugin. |
| `OTEL_EXPORTER_OTLP_TRACES_HEADERS`, `OTEL_EXPORTER_OTLP_TRACES_TIMEOUT` | The spans' own headers (else the metrics'), and the milliseconds a send may take (10000). Spans go every five seconds, and as the server stops, 512 at most a request. |
| `OTEL_TRACES_EXPORTER=none` | Spans off, metrics on. |

## API

| Function | What it does |
|---|---|
| `Metric.counter({ name, description, unit })` | A counter: the sum of what it is given. It can't go down; a negative value is dropped. |
| `Metric.histogram({ name, description, unit, buckets })` | A histogram: how many values fell in each bucket (`buckets` are upper bounds, smallest first; a value past every bound goes in the last), how many in all, and their sum. |
| `Metric.gauge({ name, description, unit })` | A gauge: the last value set for each set of attributes, negative values too. |
| `Metric.seconds` | OpenTelemetry's buckets for durations in seconds, 5 ms to 10 s. |
| `Otel.plugin({ headers! })` | The plugin: reads the `OTEL_*` settings once at start (the headers from `headers!`, if the app gives it), says where the metrics and the spans go (the `otel.metrics` and `otel.traces` checks, on the log), and runs the loops that add up and send the metrics, and send the spans that finished. |
| `Otlp.spans(resource, spans)` | Spans as OTLP/HTTP JSON's body for `/v1/traces`: a request's span `SERVER`, a call to a model `CLIENT`, the rest `INTERNAL`; an error's status `ERROR`, with why. |
| `Otel.record!(instrument, value, attributes)` | Records a `Dec` value with attributes, each `{ name, value }`. An attribute with an empty value is left out. Does nothing with metrics off. |
| `Otel.middleware()` | Times every request it runs around, as `http.server.request.duration`. |
| `Otel.request_duration` | The middleware's instrument, `http.server.request.duration`. |
| `Otel.buffered` | 20,000: the most measurements that wait in the server's memory for the loop; past it, the oldest go. |
| `Metric.measure(instrument, value, attributes)` | A measurement, as `record!` hands it to the loop (`Metric.Measurement`). |
| `Otlp.metrics(resource, state, now_nanos)` | The sums as OTLP/HTTP JSON's body for `/v1/metrics`. |
| `Points.empty`, `Points.add(state, measurement)`, `Points.limit`, `Points.bucket_of(bounds, value)` | The sums the loop keeps: none yet, one measurement added, the 2000 series an instrument keeps at most, the bucket a value falls in. |
| `Config.from(found, service)`, `Config.traces(found, service)`, `Config.variables` | The settings for metrics and for spans that the variables give (`Err(Off)` when off), and the variables they read. |

`Metric`, `Points`, `Otlp` and `Config` are plain Roc on no platform (`browser.roc` lists them for
a page); `Otel` is on the server's platform. Spans are recorded with the server platform's `Trace`
(`Trace.span!`, `Trace.baggage!`, `Trace.failed!`), not with this package: the plugin only sends
them.

## On a phone

Nothing runs on the phone. The plugin, the middleware and the spans are the server's, and a phone
app's pages reach the same server, so their requests are timed and traced there as a browser's are.
The plain modules run the same on any target, but a page has nothing to send their sums to.

`PROPOSALS.md` says what it waits on.
