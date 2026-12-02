import pf.Server
import pf.Endpoint
import posthog.PostHog

## GET /order: an order placed, tracked for who asks (the `x-user` header, or `Nobody`), and
## their plan set on their person.
get! : { request : Server.Request, params : {}, context : { started : Str, user : PostHog.Who } } => Try(Str, Endpoint.Refusal)
get! = |{ context, .. }| {
	PostHog.track!(context.user, "order placed", { items: 3, total: 12.5 })
	PostHog.identify!(context.user, { plan: "pro" })
	Ok("Thank you for your order.")
}
