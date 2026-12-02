import pf.Server
import pf.Endpoint
import pf.Trace
import posthog.PostHog

## GET /answer: what packages/ai records of a run (D-199), for who asks (the `x-user` header,
## as the trace's `enduser.id`): an agent's span, a call to the model inside it, with its tokens and
## cost, and a tool's run that failed. The plugin sends them as PostHog's AI observability takes
## them (`AiEvents`).
get! : { request : Server.Request, params : {}, context : { started : Str, user : PostHog.Who } } => Try(Str, Endpoint.Refusal)
get! = |{ context, .. }| {
	match context.user {
		User(id) => Trace.baggage!([{ name: "enduser.id", value: Text(id) }])
		Nobody => {}
	}
	Trace.span!(
		"invoke_agent support",
		[{ name: "gen_ai.operation.name", value: Text("invoke_agent") }, { name: "gen_ai.agent.name", value: Text("support") }],
		|| {
			Trace.span!(
				"chat claude-haiku-5-5",
				[
					{ name: "gen_ai.operation.name", value: Text("chat") },
					{ name: "gen_ai.provider.name", value: Text("anthropic") },
					{ name: "gen_ai.request.model", value: Text("claude-haiku-5-5") },
					{ name: "gen_ai.usage.input_tokens", value: Int(12) },
					{ name: "gen_ai.usage.output_tokens", value: Int(40) },
					{ name: "gen_ai.usage.cache_read.input_tokens", value: Int(300) },
					{ name: "gen_ai.usage.cache_creation.input_tokens", value: Int(0) },
					{ name: "gen_ai.response.finish_reasons", value: Json("[\"tool_use\"]") },
					{ name: "rocx.ai.cost_usd", value: Float(0.0021) },
				],
				|| {},
			)
			Trace.span!("execute_tool lookup_order", [{ name: "gen_ai.operation.name", value: Text("execute_tool") }, { name: "gen_ai.tool.name", value: Text("lookup_order") }], || Trace.failed!("no such order"))
		},
	)
	Ok("Answered.")
}
