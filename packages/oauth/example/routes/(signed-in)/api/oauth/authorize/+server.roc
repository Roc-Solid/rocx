import pf.Endpoint
import pf.Server
import oauth.OAuth
import oauth.Rules
import oauth.Url
import ../../../../../Accounts
import ../../../../../Consent
import ../../../../../Middlewares

## GET /api/oauth/authorize, the consent page's data, for the request in its query
## (`OAuth.asked!`).
get! : { request : Server.Request, params : {}, context : Middlewares.Me } => Try(Consent.Page, Endpoint.Refusal)
get! = |{ request, context, .. }| {
	nothing = { problem: "", email: context.email, agent: { name: "", known: Registered }, redirect_host: "", loopback: Bool.False, spaces: [], params: "" }
	match OAuth.asked!(request.query)? {
		Allowed(asked) =>
			Ok({
				..nothing,
				agent: { name: asked.client.name, known: asked.client.kind },
				redirect_host: Url.host_of(asked.redirect_uri),
				loopback: Rules.is_loopback(asked.redirect_uri),
				spaces: Accounts.spaces,
				params: request.query,
			})
		Problem(why) => Ok({ ..nothing, problem: why })
		Back(_) => Ok({ ..nothing, problem: "Start again from the agent you were connecting." })
	}
}

## POST /api/oauth/authorize: the person's answer to the request the form carries (`params`,
## checked again as anything posted is): `approve` for one of their spaces, which sends them back to
## the agent with a code (`OAuth.approve!`), or `decline`, which sends them back saying so. A
## request whose redirect URI is the agent's goes back there with its error; any other problem is a
## 400.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : { params : Str, space : Str, choice : Str } } => Try({}, Endpoint.Refusal)
post! = |{ context, body, .. }| {
	asked =
		match OAuth.asked!(body.params)? {
			Allowed(found) => found
			Problem(why) => return Err(BadRequest(why))
			Back(location) => return Err(Answer(Server.redirect(location)))
		}
	match body.choice {
		"approve" =>
			if Accounts.spaces.contains(body.space) {
				Err(Answer(Server.redirect(OAuth.approve!(asked, { user: context.user, tenant: body.space })?)))
			} else {
				Err(BadRequest("Choose one of your spaces."))
			}
		"decline" => Err(Answer(Server.redirect(OAuth.declined(asked))))
		_ => Err(BadRequest("Approve or decline."))
	}
}
