import pf.Server
import pf.Endpoint
import posthog.PostHog

## GET /bare: an event whose properties aren't a record (`{ shop }` alone is a block answering
## `shop`): sent without them, and said on the log.
get! : { request : Server.Request, params : {}, context : c } => Try(Str, Endpoint.Refusal)
get! = |_input| {
	shop = "acme"
	PostHog.track!(
		Nobody,
		"bare visit",
		{
			shop
		},
	)
	Ok("Seen.")
}
