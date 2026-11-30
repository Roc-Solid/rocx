import pf.Server
import pf.Endpoint
import stripe.Stripe
import ../../../../../Middlewares

## POST /api/billing/portal: off to Stripe's Customer Portal (their plan, their card, their invoices,
## cancelling), coming back to /account. Someone who has never checked out goes to the pricing page.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : {} } => Try(Server.Response, Endpoint.Refusal)
post! = |{ context, .. }|
	match Stripe.portal!(context.user, "/account") {
		Ok(url) => Ok(Server.redirect(url))
		Err(NoCustomer) => Ok(Server.redirect("/"))
		Err(StripeErr(why)) => Err(Status(502, why))
		Err(DbErr(why)) => Err(Failed(why))
	}
