import Host

## Traces (D-199): what a request, a job or a loop did, as spans, each timed, named and with
## attributes, nested in the trace they belong to, for packages to send where they're read
## (packages/otel over OTLP; packages/posthog, a model's calls as AI observability).
##
## Every call into Roc carries its trace, kept by the host, so no one passes ids around:
##
## - A request's call has its root span, `http.request` (named `<method> <route>` once the route is
##   known, with `http.route`, `http.request.method`, `url.path` and the answer's
##   `http.response.status_code`; an error from 500), continuing the trace of its `traceparent`
##   header (W3C Trace Context) if it has one.
## - A call run inside another (`Plugin.isolated!`: a job's run) is part of its caller's trace.
## - Any other call (a loop, an interval's tick) has none until it opens a span, which starts one.
##
## ```roc
## Trace.baggage!([{ name: "enduser.id", value: Text(member.id) }])
## made = Trace.span!("invoice", [{ name: "invoice.lines", value: Int(List.len(lines).to_i64_wrap()) }], || Invoices.make!(order))
## ```
##
## A span's attributes are a list of `{ name, value }`, each a name (OpenTelemetry's are dotted:
## `http.route`) and a `Value`. Prompts, bodies and addresses don't belong in them: a span goes wherever an exporter
## sends it. With no exporter (no plugin has subscribed), a span costs its ids and a clock read, and
## nothing is kept. A line on the log written inside a span has its `trace_id` and `span_id`.
Trace := [].{

	## A span named `name`, with `attributes`, around `run!`, the child of the current span (or the
	## first of a trace of its own): it closes as `run!` returns, and its answer is `run!`'s.
	##
	##     Trace.span!("resize", [{ name: "image.width", value: Int(640) }], || Images.resize!(photo, 640))
	span! : Str, List({ name : Str, value : Trace.Value }), (() => answer) => answer
	span! = |name, attributes, run!| {
		Host.trace_open!(name, Trace.written(attributes))
		answer = run!()
		Host.trace_close!({})
		answer
	}

	## A span that begins a trace of its own, or continues the one `from` carries (what
	## `Trace.current!` answered in another call; "" for none), whatever this call's current span is:
	## a loop's turn at work another call asked for (a job, queued in a request).
	##
	##     Trace.start!({ from: job.trace, name: "job ${job.kind}", attributes: [{ name: "job.id", value: Int(job.id) }] }, || run!(job))
	start! : { from : Str, name : Str, attributes : List({ name : Str, value : Trace.Value }) }, (() => answer) => answer
	start! = |{ from, name, attributes }, run!| {
		Host.trace_start!(from, name, Trace.written(attributes))
		answer = run!()
		Host.trace_close!({})
		answer
	}

	## Adds `attributes` to the current span (outside a trace: nothing).
	set! : List({ name : Str, value : Trace.Value }) => {}
	set! = |attributes| Host.trace_set!(Trace.written(attributes))

	## Adds `attributes` to the trace's baggage: every span of the trace open now carries them, and
	## every one opened under them, here and in the jobs this call queues. Who a trace is for, in
	## one place: `Trace.baggage!([{ name: "enduser.id", value: Text(user.id) }])`.
	baggage! : List({ name : Str, value : Trace.Value }) => {}
	baggage! = |attributes| Host.trace_baggage!(Trace.written(attributes))

	## Marks the current span as an error, saying why.
	failed! : Str => {}
	failed! = |why| Host.trace_fail!(why)

	## The current span, as text another call continues its trace from (`Trace.start!`'s `from`): its
	## `traceparent` and the trace's baggage. "" outside a trace.
	current! : () => Str
	current! = || Host.trace_current!({})

	## A span as an exporter reads it: its ids (hex; `parent_id` "" for a trace's first), its name,
	## when it began and ended (nanoseconds since the Unix epoch), why it failed ("" if it didn't),
	## and its attributes, the trace's baggage among them.
	Span : {
		trace_id : Str,
		span_id : Str,
		parent_id : Str,
		name : Str,
		start_ns : U64,
		end_ns : U64,
		error : Str,
		attributes : List({ name : Str, value : Trace.Value }),
	}

	## An attribute's value, as it was written: text, a whole number, a number with a fraction, a
	## Bool, or anything else (a list, a record) as JSON.
	Value : [Text(Str), Int(I64), Float(Dec), Bool(Bool), Json(Str)]

	## From now on, every span that finishes is kept for `name` too: an exporter's plugin, in its
	## start. The host keeps the newest 4,096 for each, until it takes them.
	subscribe! : Str => {}
	subscribe! = |name| Host.trace_subscribe!(name)

	## The spans finished since `name` last took them, oldest first, and how many its queue had to
	## drop meanwhile (it took them too seldom).
	take! : Str => { spans : List(Trace.Span), dropped : U64 }
	take! = |name| Trace.read(Host.trace_take!(name))

	## What `take!` reads: the host's JSON, each attribute's kind made a `Value` here, once.
	read : Str -> { spans : List(Trace.Span), dropped : U64 }
	read = |taken_text| {
		parsed : Try({ spans : List(Wire), dropped : U64 }, [InvalidJson(Str)])
		parsed = Json.parse(taken_text)
		match parsed {
			Ok(taken) => { spans: taken.spans.map(span_of), dropped: taken.dropped }
			Err(_) => { spans: [], dropped: 0 }
		}
	}

	## Attributes as a JSON object, as the host keeps them: a `Json` value as the JSON it holds
	## (anything else, as text).
	written : List({ name : Str, value : Trace.Value }) -> Str
	written = |attributes| {
		pairs = attributes.map(
			|each| {
				said =
					match each.value {
						Text(said_text) => Json.to_str(said_text)
						Int(n) => n.to_str()
						Float(x) => x.to_str()
						Bool(yes) => if (yes) "true" else "false"
						Json(json) => if (json.trim().is_empty()) "null" else json
					}
				"${Json.to_str(each.name)}:${said}"
			},
		)
		"{${Str.join_with(pairs, ",")}}"
	}

	## An attribute's value as text (a `Json` one as JSON).
	text : Trace.Value -> Str
	text = |value|
		match value {
			Text(said) => said
			Int(n) => n.to_str()
			Float(x) => x.to_str()
			Bool(yes) => if (yes) "true" else "false"
			Json(json) => json
		}

	## The value of the attribute called `name`, if the span has it.
	attribute : Trace.Span, Str -> Try(Trace.Value, [Missing])
	attribute = |span, name|
		match span.attributes.find_first(|each| each.name == name) {
			Ok(found) => Ok(found.value)
			Err(_) => Err(Missing)
		}
}

## A span as the host writes it.
Wire : { trace_id : Str, span_id : Str, parent_id : Str, name : Str, start_ns : U64, end_ns : U64, error : Str, attributes : List({ key : Str, kind : Str, value : Str }) }

span_of : Wire -> Trace.Span
span_of = |wire| {
	trace_id: wire.trace_id,
	span_id: wire.span_id,
	parent_id: wire.parent_id,
	name: wire.name,
	start_ns: wire.start_ns,
	end_ns: wire.end_ns,
	error: wire.error,
	attributes: wire.attributes.map(|each| { name: each.key, value: value_of(each.kind, each.value) }),
}

## The host's kind of an attribute, made a `Value`: the one place its words are read.
value_of : Str, Str -> Trace.Value
value_of = |kind, value|
	match kind {
		"text" => Text(value)
		"int" =>
			match I64.from_str(value) {
				Ok(n) => Int(n)
				Err(_) => Json(value)
			}
		"float" =>
			match Dec.from_str(value) {
				Ok(x) => Float(x)
				Err(_) => Json(value)
			}
		"bool" => Bool(value == "true")
		_ => Json(value)
	}

expect Trace.written([{ name: "http.route", value: Text("/a \"b\"") }, { name: "n", value: Int(3) }, { name: "x", value: Float(0.5) }, { name: "ok", value: Bool(Bool.True) }, { name: "l", value: Json("[1]") }]) == "{\"http.route\":\"/a \\\"b\\\"\",\"n\":3,\"x\":0.5,\"ok\":true,\"l\":[1]}"
expect Trace.written([]) == "{}"
expect {
	taken = Trace.read("{\"spans\":[{\"trace_id\":\"ab\",\"span_id\":\"cd\",\"parent_id\":\"\",\"name\":\"GET /\",\"start_ns\":1,\"end_ns\":2,\"error\":\"\",\"attributes\":[{\"key\":\"n\",\"kind\":\"int\",\"value\":\"3\"},{\"key\":\"who\",\"kind\":\"text\",\"value\":\"ada\"},{\"key\":\"x\",\"kind\":\"float\",\"value\":\"0.5\"},{\"key\":\"ok\",\"kind\":\"bool\",\"value\":\"true\"},{\"key\":\"l\",\"kind\":\"json\",\"value\":\"[1]\"}]}],\"dropped\":4}")
	match taken.spans {
		[span] =>
			taken.dropped == 4
				and Trace.attribute(span, "n") == Ok(Int(3))
				and Trace.attribute(span, "who") == Ok(Text("ada"))
				and Trace.attribute(span, "ok") == Ok(Bool(Bool.True))
				and Trace.attribute(span, "l") == Ok(Json("[1]"))
				and Trace.attribute(span, "nope") == Err(Missing)
		_ => Bool.False
	}
}
expect Trace.read("not json") == { spans: [], dropped: 0 }
