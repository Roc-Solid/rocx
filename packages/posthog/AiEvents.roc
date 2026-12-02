import pf.Trace

## A model's calls as PostHog's AI observability takes them (D-199), from the spans packages/ai
## records (OpenTelemetry's GenAI conventions, `gen_ai.*`): a call to the model (`chat`) is a
## `$ai_generation`, with its model, tokens, cost and time; a tool's run (`execute_tool`) and an
## agent's (`invoke_agent`) an `$ai_span`. Each says its trace, its span and its parent, so PostHog
## draws the run as a tree and adds up its tokens and cost; who it was for is the trace's
## `enduser.id` (`Trace.baggage!`), else nobody (no person). What was asked and answered isn't in
## the spans, so it isn't sent. Any other span isn't the AI's, and isn't sent: PostHog isn't where
## the app's traces go (packages/otel is).
AiEvents := [].{

	## An event, as the plugin keeps it to send: its name, who, its properties (a JSON object) and
	## when it began.
	Made : { event : Str, user : Str, properties : Str, at_ms : I64 }

	## The span as an event, if it is the AI's.
	of : Trace.Span -> Try(AiEvents.Made, [NotAi])
	of = |span| {
		operation =
			match Trace.attribute(span, "gen_ai.operation.name") {
				Ok(Text(name)) => name
				_ => ""
			}
		text = |key| (Trace.attribute(span, key) ?? Text("")) |> Trace.text
		int = |key, name|
			match Trace.attribute(span, key) {
				Ok(Int(n)) => Ok("${quoted(name)}:${n.to_str()}")
				_ => Err(Missing)
			}
		took_s = (span.end_ns - span.start_ns).to_dec() / 1_000_000_000.0
		common = [
			Ok("\"$ai_trace_id\":${quoted(span.trace_id)}"),
			Ok("\"$ai_span_id\":${quoted(span.span_id)}"),
			if (span.parent_id.is_empty()) Err(Missing) else Ok("\"$ai_parent_id\":${quoted(span.parent_id)}"),
			Ok("\"$ai_latency\":${took_s.to_str()}"),
			Ok("\"$ai_is_error\":${if (span.error.is_empty()) "false" else "true"}"),
			if (span.error.is_empty()) Err(Missing) else Ok("\"$ai_error\":${quoted(span.error)}"),
		]
		made = |event, own| {
			properties = common.concat(own).keep_oks(|each| each)
			Ok({ event: event, user: text("enduser.id"), properties: "{${Str.join_with(properties, ",")}}", at_ms: (span.start_ns // 1_000_000).to_i64_wrap() })
		}
		match operation {
			"chat" => {
				model = if (text("gen_ai.response.model").is_empty()) text("gen_ai.request.model") else text("gen_ai.response.model")
				label = text("rocx.ai.label")
				cost =
					match Trace.attribute(span, "rocx.ai.cost_usd") {
						Ok(Float(usd)) => Ok("\"$ai_total_cost_usd\":${usd.to_str()}")
						Ok(Int(usd)) => Ok("\"$ai_total_cost_usd\":${usd.to_str()}")
						_ => Err(Missing)
					}
				stop =
					match Trace.attribute(span, "gen_ai.response.finish_reasons") {
						Ok(Json(reasons)) => reasons.drop_prefix("[\"").drop_suffix("\"]")
						_ => ""
					}
				made(
					"$ai_generation",
					[
						Ok("\"$ai_span_name\":${quoted(if (label.is_empty()) span.name else label)}"),
						Ok("\"$ai_model\":${quoted(model)}"),
						Ok("\"$ai_provider\":${quoted(text("gen_ai.provider.name"))}"),
						int("gen_ai.usage.input_tokens", "$ai_input_tokens"),
						int("gen_ai.usage.output_tokens", "$ai_output_tokens"),
						int("gen_ai.usage.cache_read.input_tokens", "$ai_cache_read_input_tokens"),
						int("gen_ai.usage.cache_creation.input_tokens", "$ai_cache_creation_input_tokens"),
						# Anthropic counts what was read from the cache, and written to it, apart from
						# the rest of the input.
						Ok("\"$ai_cache_reporting_exclusive\":true"),
						cost,
						if (stop.is_empty()) Err(Missing) else Ok("\"$ai_stop_reason\":${quoted(stop)}"),
					],
				)
			}
			"execute_tool" => made("$ai_span", [Ok("\"$ai_span_name\":${quoted(text("gen_ai.tool.name"))}")])
			"invoke_agent" => {
				agent = text("gen_ai.agent.name")
				made("$ai_span", [Ok("\"$ai_span_name\":${quoted(if (agent.is_empty()) "agent" else agent)}")])
			}
			_ => Err(NotAi)
		}
	}
}

quoted : Str -> Str
quoted = |text| Json.to_str(text)

sample : Trace.Span
sample = {
	trace_id: "0af7651916cd43dd8448eb211c80319c",
	span_id: "b7ad6b7169203331",
	parent_id: "a1b2c3d4e5f60718",
	name: "chat claude-sonnet-5-5",
	start_ns: 1_795_352_592_345_000_000,
	end_ns: 1_795_352_594_845_000_000,
	error: "",
	attributes: [
		{ name: "gen_ai.operation.name", value: Text("chat") },
		{ name: "gen_ai.provider.name", value: Text("anthropic") },
		{ name: "gen_ai.request.model", value: Text("claude-sonnet-5-5") },
		{ name: "gen_ai.response.model", value: Text("claude-sonnet-5-5-20261101") },
		{ name: "rocx.ai.label", value: Text("hatch") },
		{ name: "gen_ai.usage.input_tokens", value: Int(12) },
		{ name: "gen_ai.usage.output_tokens", value: Int(40) },
		{ name: "gen_ai.usage.cache_read.input_tokens", value: Int(4000) },
		{ name: "gen_ai.usage.cache_creation.input_tokens", value: Int(0) },
		{ name: "gen_ai.response.finish_reasons", value: Json("[\"tool_use\"]") },
		{ name: "rocx.ai.cost_usd", value: Float(0.0123) },
		{ name: "enduser.id", value: Text("member-7") },
	],
}

expect
	AiEvents.of(sample)
		== Ok({
			event: "$ai_generation",
			user: "member-7",
			at_ms: 1_795_352_592_345,
			properties: "{\"$ai_trace_id\":\"0af7651916cd43dd8448eb211c80319c\",\"$ai_span_id\":\"b7ad6b7169203331\",\"$ai_parent_id\":\"a1b2c3d4e5f60718\",\"$ai_latency\":2.5,\"$ai_is_error\":false,\"$ai_span_name\":\"hatch\",\"$ai_model\":\"claude-sonnet-5-5-20261101\",\"$ai_provider\":\"anthropic\",\"$ai_input_tokens\":12,\"$ai_output_tokens\":40,\"$ai_cache_read_input_tokens\":4000,\"$ai_cache_creation_input_tokens\":0,\"$ai_cache_reporting_exclusive\":true,\"$ai_total_cost_usd\":0.0123,\"$ai_stop_reason\":\"tool_use\"}",
		})

# A tool's run, failed, for nobody known.
expect {
	tool = { ..sample, error: "no such file", attributes: [{ name: "gen_ai.operation.name", value: Text("execute_tool") }, { name: "gen_ai.tool.name", value: Text("read_file") }] }
	match AiEvents.of(tool) {
		Ok(made) => made.event == "$ai_span" and made.user == "" and made.properties.contains("\"$ai_is_error\":true,\"$ai_error\":\"no such file\",\"$ai_span_name\":\"read_file\"")
		Err(_) => Bool.False
	}
}

# A span that isn't the AI's isn't sent.
expect AiEvents.of({ ..sample, attributes: [{ name: "http.route", value: Text("/") }] }) == Err(NotAi)
