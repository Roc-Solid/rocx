import Metric
import Points

## The sums (`Points`) as OpenTelemetry's protocol has them sent over HTTP as JSON (OTLP/HTTP, to
## `/v1/metrics`): one resource (the service: `service.name` and the other resource attributes),
## one scope (`rocx.otel`), a metric for each instrument, a data point for each series. Sums and
## histograms are cumulative (`aggregationTemporality` 2): each request says what has added up since
## `start_nanos`, so one that is lost loses nothing. A gauge is its last value (`gauge`, which has no
## temporality), sent again each time until it is set to another.
Otlp := [].{

	## A span as `spans` writes it: the shape of the server platform's `Trace.Span` (D-199), which
	## this module, on no platform, can't name.
	Span : {
		trace_id : Str,
		span_id : Str,
		parent_id : Str,
		name : Str,
		start_ns : U64,
		end_ns : U64,
		error : Str,
		attributes : List({ name : Str, value : [Text(Str), Int(I64), Float(Dec), Bool(Bool), Json(Str)] }),
	}

	## The request's body for spans (OTLP/HTTP JSON, to `/v1/traces`): one resource, one scope
	## (`rocx`), each span with its ids (hex, as OTLP's JSON writes them), its kind (a request's
	## `SERVER`, a call to a model `CLIENT`, else `INTERNAL`), its times, its attributes, typed, and
	## its status (`ERROR` with why, else unset).
	spans : List(Metric.Attribute), List(Otlp.Span) -> Str
	spans = |resource, given| {
		written = given.map(span_json)
		"{\"resourceSpans\":[{\"resource\":{\"attributes\":${attributes(resource)}},\"scopeSpans\":[{\"scope\":{\"name\":\"rocx\",\"version\":\"0.1.0\"},\"spans\":[${Str.join_with(written, ",")}]}]}]}"
	}

	## The request's body for the sums in `state`, as of `now_nanos` (Unix nanoseconds).
	metrics : List(Metric.Attribute), Points.State, U64 -> Str
	metrics = |resource, state, now_nanos| {
		names = state.series.fold([], |seen, series| if (seen.contains(series.name)) seen else seen.append(series.name))
		written = names.map(|name| metric(state.series.keep_if(|series| series.name == name), state.start_nanos, now_nanos))
		"{\"resourceMetrics\":[{\"resource\":{\"attributes\":${attributes(resource)}},\"scopeMetrics\":[{\"scope\":{\"name\":\"rocx.otel\",\"version\":\"0.1.0\"},\"metrics\":[${Str.join_with(written, ",")}]}]}]}"
	}
}

## One instrument's series, all of the same name.
metric : List(Points.Series), U64, U64 -> Str
metric = |series, start, now|
	match series.first() {
		Err(_) => ""
		Ok(first) => {
			head = "\"name\":${quoted(first.name)},\"description\":${quoted(first.description)},\"unit\":${quoted(first.unit)}"
			points = Str.join_with(series.map(|one| point(one, start, now)), ",")
			if first.histogram {
				"{${head},\"histogram\":{\"aggregationTemporality\":2,\"dataPoints\":[${points}]}}"
			} else if first.gauge {
				"{${head},\"gauge\":{\"dataPoints\":[${points}]}}"
			} else {
				"{${head},\"sum\":{\"aggregationTemporality\":2,\"isMonotonic\":true,\"dataPoints\":[${points}]}}"
			}
		}
	}

point : Points.Series, U64, U64 -> Str
point = |series, start, now| {
	head = "\"attributes\":${attributes(series.attributes)},\"startTimeUnixNano\":${big(start)},\"timeUnixNano\":${big(now)}"
	if series.histogram {
		buckets = Str.join_with(series.buckets.map(big), ",")
		bounds = Str.join_with(series.bounds.map(Json.to_str), ",")
		"{${head},\"count\":${big(series.count)},\"sum\":${Json.to_str(series.sum)},\"bucketCounts\":[${buckets}],\"explicitBounds\":[${bounds}]}"
	} else {
		"{${head},\"asDouble\":${Json.to_str(series.sum)}}"
	}
}

span_json : Otlp.Span -> Str
span_json = |span| {
	# A request answered (it has its status): SERVER; a call to a model: CLIENT; else INTERNAL.
	kind : U8
	kind =
		if span.attributes.any(|each| each.name == "http.response.status_code") {
			2
		} else if span.attributes.any(|each| each.name == "gen_ai.operation.name" and each.value == Text("chat")) {
			3
		} else {
			1
		}
	parent = if (span.parent_id.is_empty()) "" else ",\"parentSpanId\":${quoted(span.parent_id)}"
	status = if (span.error.is_empty()) "{}" else "{\"code\":2,\"message\":${quoted(span.error)}}"
	typed = span.attributes.map(|each| "{\"key\":${quoted(each.name)},\"value\":${any_value(each.value)}}")
	"{\"traceId\":${quoted(span.trace_id)},\"spanId\":${quoted(span.span_id)}${parent},\"name\":${quoted(span.name)},\"kind\":${kind.to_str()},\"startTimeUnixNano\":${big(span.start_ns)},\"endTimeUnixNano\":${big(span.end_ns)},\"attributes\":[${Str.join_with(typed, ",")}],\"status\":${status}}"
}

## An attribute's value as OTLP's `AnyValue`: anything a span can't say otherwise, as its JSON text.
any_value : [Text(Str), Int(I64), Float(Dec), Bool(Bool), Json(Str)] -> Str
any_value = |value|
	match value {
		Text(text) => "{\"stringValue\":${quoted(text)}}"
		Int(n) => "{\"intValue\":\"${n.to_str()}\"}"
		Float(x) => "{\"doubleValue\":${x.to_str()}}"
		Bool(yes) => "{\"boolValue\":${if (yes) "true" else "false"}}"
		Json(json) => "{\"stringValue\":${quoted(json)}}"
	}

attributes : List(Metric.Attribute) -> Str
attributes = |list| {
	written = list.map(|attribute| "{\"key\":${quoted(attribute.name)},\"value\":{\"stringValue\":${quoted(attribute.value)}}}")
	"[${Str.join_with(written, ",")}]"
}

quoted : Str -> Str
quoted = |text| Json.to_str(text)

## A 64-bit integer, written as a string, as protobuf's JSON writes one.
big : U64 -> Str
big = |n| "\"${n.to_str()}\""

expect {
	signups = Metric.counter({ name: "app.signups", description: "Members", unit: "1" })
	state = { ..Points.add(Points.empty, Metric.measure(signups, 2.0, [{ name: "plan", value: "pro" }])), start_nanos: 5 }
	Otlp.metrics([{ name: "service.name", value: "shop" }], state, 9)
		== "{\"resourceMetrics\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"shop\"}}]},\"scopeMetrics\":[{\"scope\":{\"name\":\"rocx.otel\",\"version\":\"0.1.0\"},\"metrics\":[{\"name\":\"app.signups\",\"description\":\"Members\",\"unit\":\"1\",\"sum\":{\"aggregationTemporality\":2,\"isMonotonic\":true,\"dataPoints\":[{\"attributes\":[{\"key\":\"plan\",\"value\":{\"stringValue\":\"pro\"}}],\"startTimeUnixNano\":\"5\",\"timeUnixNano\":\"9\",\"asDouble\":2.0}]}}]}]}]}"
}

expect {
	took = Metric.histogram({ name: "took", description: "", unit: "s", buckets: [0.1, 1.0] })
	state = Points.add(Points.add(Points.empty, Metric.measure(took, 0.05, [{ name: "route", value: "/a" }])), Metric.measure(took, 0.5, [{ name: "route", value: "/b" }]))
	written = Otlp.metrics([], state, 1)
	written.contains("\"metrics\":[{\"name\":\"took\",\"description\":\"\",\"unit\":\"s\",\"histogram\":{\"aggregationTemporality\":2,\"dataPoints\":[{\"attributes\":[{\"key\":\"route\",\"value\":{\"stringValue\":\"/a\"}}],\"startTimeUnixNano\":\"0\",\"timeUnixNano\":\"1\",\"count\":\"1\",\"sum\":0.05,\"bucketCounts\":[\"1\",\"0\",\"0\"],\"explicitBounds\":[0.1,1.0]},{")
}

expect {
	up = Metric.gauge({ name: "uptime.up", description: "Up (1) or down (0)", unit: "1" })
	state = { ..Points.add(Points.add(Points.add(Points.empty, Metric.measure(up, 1.0, [{ name: "monitor", value: "api" }])), Metric.measure(up, 0.0, [{ name: "monitor", value: "api" }])), Metric.measure(up, -1.5, [{ name: "monitor", value: "web" }])), start_nanos: 5 }
	Otlp.metrics([], state, 9)
		== "{\"resourceMetrics\":[{\"resource\":{\"attributes\":[]},\"scopeMetrics\":[{\"scope\":{\"name\":\"rocx.otel\",\"version\":\"0.1.0\"},\"metrics\":[{\"name\":\"uptime.up\",\"description\":\"Up (1) or down (0)\",\"unit\":\"1\",\"gauge\":{\"dataPoints\":[{\"attributes\":[{\"key\":\"monitor\",\"value\":{\"stringValue\":\"api\"}}],\"startTimeUnixNano\":\"5\",\"timeUnixNano\":\"9\",\"asDouble\":0.0},{\"attributes\":[{\"key\":\"monitor\",\"value\":{\"stringValue\":\"web\"}}],\"startTimeUnixNano\":\"5\",\"timeUnixNano\":\"9\",\"asDouble\":-1.5}]}}]}]}]}"
}

# A name or value with quotes in it stays JSON.
expect attributes([{ name: "q\"", value: "a\nb" }]) == "[{\"key\":\"q\\\"\",\"value\":{\"stringValue\":\"a\\nb\"}}]"

expect {
	span = { trace_id: "0af7651916cd43dd8448eb211c80319c", span_id: "b7ad6b7169203331", parent_id: "", name: "GET /items/[id]", start_ns: 5, end_ns: 9, error: "answered 500", attributes: [{ name: "http.request.method", value: Text("GET") }, { name: "http.response.status_code", value: Int(500) }, { name: "x", value: Float(0.5) }, { name: "ok", value: Bool(Bool.True) }, { name: "l", value: Json("[1]") }] }
	Otlp.spans([{ name: "service.name", value: "shop" }], [span])
		== "{\"resourceSpans\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"shop\"}}]},\"scopeSpans\":[{\"scope\":{\"name\":\"rocx\",\"version\":\"0.1.0\"},\"spans\":[{\"traceId\":\"0af7651916cd43dd8448eb211c80319c\",\"spanId\":\"b7ad6b7169203331\",\"name\":\"GET /items/[id]\",\"kind\":2,\"startTimeUnixNano\":\"5\",\"endTimeUnixNano\":\"9\",\"attributes\":[{\"key\":\"http.request.method\",\"value\":{\"stringValue\":\"GET\"}},{\"key\":\"http.response.status_code\",\"value\":{\"intValue\":\"500\"}},{\"key\":\"x\",\"value\":{\"doubleValue\":0.5}},{\"key\":\"ok\",\"value\":{\"boolValue\":true}},{\"key\":\"l\",\"value\":{\"stringValue\":\"[1]\"}}],\"status\":{\"code\":2,\"message\":\"answered 500\"}}]}]}]}"
}

expect Otlp.spans([], [{ trace_id: "t", span_id: "s", parent_id: "p", name: "chat m", start_ns: 1, end_ns: 2, error: "", attributes: [{ name: "gen_ai.operation.name", value: Text("chat") }] }]).contains("\"parentSpanId\":\"p\",\"name\":\"chat m\",\"kind\":3,")
