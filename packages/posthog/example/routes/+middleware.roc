import pf.Middleware
import pf.Server
import posthog.PostHog

## Who asks, from the `x-user` header (`Nobody` without one).
who : Middleware({ started : Str }, { started : Str, user : PostHog.Who })
who = Middleware.make(
	|request, context, next!| {
		user =
			match Server.header(request, "x-user") {
				Ok(name) if !name.is_empty() => User(name)
				_ => Nobody
			}
		next!(request, { started: context.started, user: user })
	},
)

## Every request: who asks, then every 5xx answer reported, and every page view counted, with them.
middleware = who.then(PostHog.middleware({ user: |context| context.user, pageviews: Bool.True }))
