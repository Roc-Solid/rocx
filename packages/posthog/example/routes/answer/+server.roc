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
		User(id) => Trace.baggage!([("enduser.id", Text(id))])
		Nobody => {}
	}
	Trace.span!(
		"invoke_agent support",
		[("gen_ai.operation.name", Text("invoke_agent")), ("gen_ai.agent.name", Text("support"))],
		|| {
			Trace.span!(
				"chat claude-haiku-5-5",
				[
					("gen_ai.operation.name", Text("chat")),
					("gen_ai.provider.name", Text("anthropic")),
					("gen_ai.request.model", Text("claude-haiku-5-5")),
					("gen_ai.usage.input_tokens", Int(12)),
					("gen_ai.usage.output_tokens", Int(40)),
					("gen_ai.usage.cache_read.input_tokens", Int(300)),
					("gen_ai.usage.cache_creation.input_tokens", Int(0)),
					("gen_ai.response.finish_reasons", Json("[\"tool_use\"]")),
					("rocx.ai.cost_usd", Float(0.0021)),
				],
				|| {},
			)
			Trace.span!("execute_tool lookup_order", [("gen_ai.operation.name", Text("execute_tool")), ("gen_ai.tool.name", Text("lookup_order"))], || Trace.failed!("no such order"))
		},
	)
	Ok("Answered.")
}
