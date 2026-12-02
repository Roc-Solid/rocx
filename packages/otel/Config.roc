import Metric
import crypto.Percent

## Where the sums go, and how often, from the environment variables every OpenTelemetry SDK reads:
##
## - `OTEL_EXPORTER_OTLP_METRICS_ENDPOINT` (the URL itself), or `OTEL_EXPORTER_OTLP_ENDPOINT` (a base,
##   `/v1/metrics` added). Neither: metrics are off, and cost nothing.
## - `OTEL_EXPORTER_OTLP_METRICS_HEADERS` or `OTEL_EXPORTER_OTLP_HEADERS`: `name=value,name=value`,
##   each value percent-decoded (`Authorization=Basic%20…`).
## - `OTEL_SERVICE_NAME`, and `OTEL_RESOURCE_ATTRIBUTES` (`key=value,key=value`).
## - `OTEL_METRIC_EXPORT_INTERVAL` (milliseconds, 60000) and `OTEL_METRIC_EXPORT_TIMEOUT` (30000).
## - `OTEL_SDK_DISABLED=true`, or `OTEL_METRICS_EXPORTER=none`: off.
##
## Traces (`traces`, D-199) go to `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`, or the base with `/v1/traces`,
## with `OTEL_EXPORTER_OTLP_TRACES_HEADERS` or the base's headers, within
## `OTEL_EXPORTER_OTLP_TRACES_TIMEOUT` (10000); `OTEL_TRACES_EXPORTER=none` turns them off alone.
Config := [].{

	Settings : {
		endpoint : Str,
		headers : List({ name : Str, value : Str }),
		resource : List(Metric.Attribute),
		interval_ms : U64,
		timeout_ms : U64,
	}

	## Where spans go: their own endpoint and headers, the same resource as the metrics'.
	TraceSettings : {
		endpoint : Str,
		headers : List({ name : Str, value : Str }),
		resource : List(Metric.Attribute),
		timeout_ms : U64,
	}

	## The variables `from` and `traces` read: the server reads each (`Env.var!`) and passes those
	## it has.
	variables : List(Str)
	variables = [
		"OTEL_SDK_DISABLED",
		"OTEL_METRICS_EXPORTER",
		"OTEL_EXPORTER_OTLP_METRICS_ENDPOINT",
		"OTEL_EXPORTER_OTLP_ENDPOINT",
		"OTEL_EXPORTER_OTLP_METRICS_HEADERS",
		"OTEL_EXPORTER_OTLP_HEADERS",
		"OTEL_SERVICE_NAME",
		"OTEL_RESOURCE_ATTRIBUTES",
		"OTEL_METRIC_EXPORT_INTERVAL",
		"OTEL_METRIC_EXPORT_TIMEOUT",
		"OTEL_TRACES_EXPORTER",
		"OTEL_EXPORTER_OTLP_TRACES_ENDPOINT",
		"OTEL_EXPORTER_OTLP_TRACES_HEADERS",
		"OTEL_EXPORTER_OTLP_TRACES_TIMEOUT",
	]

	## Where spans go, from the variables in `found`, as `from` reads them; `Err(Off)` when traces
	## are off (no endpoint, `OTEL_SDK_DISABLED=true` or `OTEL_TRACES_EXPORTER=none`).
	traces : List({ name : Str, value : Str }), Str -> Try(TraceSettings, [Off])
	traces = |found, service| {
		off = lookup(found, "OTEL_SDK_DISABLED").with_ascii_lowercased() == "true" or lookup(found, "OTEL_TRACES_EXPORTER").with_ascii_lowercased() == "none"
		own = lookup(found, "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT")
		base = lookup(found, "OTEL_EXPORTER_OTLP_ENDPOINT")
		endpoint = if (!own.is_empty()) own else if (base.is_empty()) "" else "${base.drop_suffix("/")}/v1/traces"
		if off or endpoint.is_empty() {
			Err(Off)
		} else {
			own_headers = lookup(found, "OTEL_EXPORTER_OTLP_TRACES_HEADERS")
			headers = pairs(if (own_headers.is_empty()) lookup(found, "OTEL_EXPORTER_OTLP_HEADERS") else own_headers)
			Ok({ endpoint: endpoint, headers: headers, resource: resource_of(found, service), timeout_ms: number(lookup(found, "OTEL_EXPORTER_OTLP_TRACES_TIMEOUT"), 10_000) })
		}
	}

	## The settings the variables in `found` (a name, its value) give, with `service` as the
	## service's name when they don't name one; `Err(Off)` when metrics are off.
	from : List({ name : Str, value : Str }), Str -> Try(Settings, [Off])
	from = |found, service| {
		off = lookup(found, "OTEL_SDK_DISABLED").with_ascii_lowercased() == "true" or lookup(found, "OTEL_METRICS_EXPORTER").with_ascii_lowercased() == "none"
		own = lookup(found, "OTEL_EXPORTER_OTLP_METRICS_ENDPOINT")
		base = lookup(found, "OTEL_EXPORTER_OTLP_ENDPOINT")
		endpoint =
			if !own.is_empty() {
				own
			} else if base.is_empty() {
				""
			} else {
				"${base.drop_suffix("/")}/v1/metrics"
			}
		if off or endpoint.is_empty() {
			Err(Off)
		} else {
			own_headers = lookup(found, "OTEL_EXPORTER_OTLP_METRICS_HEADERS")
			headers = pairs(if (own_headers.is_empty()) lookup(found, "OTEL_EXPORTER_OTLP_HEADERS") else own_headers)
			Ok({
				endpoint: endpoint,
				headers: headers,
				resource: resource_of(found, service),
				interval_ms: U64.max(number(lookup(found, "OTEL_METRIC_EXPORT_INTERVAL"), 60_000), 1_000),
				timeout_ms: number(lookup(found, "OTEL_METRIC_EXPORT_TIMEOUT"), 30_000),
			})
		}
	}
}

## The service: its name (`OTEL_SERVICE_NAME`, else `service.name` in `OTEL_RESOURCE_ATTRIBUTES`,
## else `service`) and the resource's other attributes.
resource_of : List({ name : Str, value : Str }), Str -> List(Metric.Attribute)
resource_of = |found, service| {
	given = pairs(lookup(found, "OTEL_RESOURCE_ATTRIBUTES"))
	named = lookup(found, "OTEL_SERVICE_NAME")
	service_name =
		if !named.is_empty() {
			named
		} else {
			match given.find_first(|each| each.name == "service.name") {
				Ok(given_name) => given_name.value
				Err(_) => service
			}
		}
	others = given.keep_if(|each| each.name != "service.name")
	[{ name: "service.name", value: service_name }].concat(others)
}

## The value of the variable `name` in `found`, trimmed, or "".
lookup : List({ name : Str, value : Str }), Str -> Str
lookup = |found, name|
	match found.find_first(|each| each.name == name) {
		Ok(each) => each.value.trim()
		Err(_) => ""
	}

## `name=value,name=value`, each part trimmed and each value percent-decoded; a part with no `=` or
## no name is skipped.
pairs : Str -> List({ name : Str, value : Str })
pairs = |text|
	text.split_on(",").fold(
		[],
		|kept, part|
			match part.split_first("=") {
				Ok({ before, after }) =>
					if before.trim().is_empty() {
						kept
					} else {
						kept.append({ name: before.trim(), value: Percent.decode(after.trim()) })
					}
				Err(_) => kept
			},
	)

## A whole number of milliseconds, or `default` when it isn't one.
number : Str, U64 -> U64
number = |text, default|
	match U64.from_str(text) {
		Ok(n) => n
		Err(_) => default
	}

expect Config.from([], "shop") == Err(Off)
expect Config.from([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://collector:4318/" }], "shop").map_ok(|s| s.endpoint) == Ok("http://collector:4318/v1/metrics")
expect Config.from([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c:4318" }, { name: "OTEL_EXPORTER_OTLP_METRICS_ENDPOINT", value: "https://m.example/otlp/v1/metrics" }], "shop").map_ok(|s| s.endpoint) == Ok("https://m.example/otlp/v1/metrics")
expect Config.from([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c:4318" }, { name: "OTEL_SDK_DISABLED", value: "TRUE" }], "shop") == Err(Off)
expect Config.from([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c:4318" }, { name: "OTEL_METRICS_EXPORTER", value: "none" }], "shop") == Err(Off)

expect {
	settings = Config.from(
		[
			{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c:4318" },
			{ name: "OTEL_EXPORTER_OTLP_HEADERS", value: "Authorization=Basic%20abc%3D%3D, x-tenant = 7 ,broken" },
			{ name: "OTEL_RESOURCE_ATTRIBUTES", value: "service.name=from-resource,deployment.environment=prod" },
			{ name: "OTEL_METRIC_EXPORT_INTERVAL", value: "10" },
		],
		"shop",
	)
	settings
		== Ok({
			endpoint: "http://c:4318/v1/metrics",
			headers: [{ name: "Authorization", value: "Basic abc==" }, { name: "x-tenant", value: "7" }],
			resource: [{ name: "service.name", value: "from-resource" }, { name: "deployment.environment", value: "prod" }],
			interval_ms: 1_000,
			timeout_ms: 30_000,
		})
}

expect Config.from([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c" }, { name: "OTEL_SERVICE_NAME", value: "named" }, { name: "OTEL_RESOURCE_ATTRIBUTES", value: "service.name=other" }], "shop").map_ok(|s| s.resource) == Ok([{ name: "service.name", value: "named" }])
expect Config.from([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c" }], "shop").map_ok(|s| (s.resource, s.interval_ms)) == Ok(([{ name: "service.name", value: "shop" }], 60_000))
expect Percent.decode("100%25%zz%4") == "100%%zz%4"

expect Config.traces([], "shop") == Err(Off)
expect Config.traces([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c:4318/" }], "shop").map_ok(|s| s.endpoint) == Ok("http://c:4318/v1/traces")
expect Config.traces([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c" }, { name: "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT", value: "https://t.example/v1/traces" }, { name: "OTEL_EXPORTER_OTLP_TRACES_HEADERS", value: "k=v" }], "shop").map_ok(|s| (s.endpoint, s.headers)) == Ok(("https://t.example/v1/traces", [{ name: "k", value: "v" }]))
expect Config.traces([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c" }, { name: "OTEL_TRACES_EXPORTER", value: "none" }], "shop") == Err(Off)
# Metrics off, traces on: each is its own.
expect Config.traces([{ name: "OTEL_EXPORTER_OTLP_ENDPOINT", value: "http://c" }, { name: "OTEL_METRICS_EXPORTER", value: "none" }], "shop").is_ok()
