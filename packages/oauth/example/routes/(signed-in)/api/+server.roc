import pf.Endpoint
import pf.Server
import oauth.OAuth
import ../../../Middlewares

## GET /api, the home page's data: who is signed in, and the agents they approved that can still
## get tokens, most recently used first.
get! : { request : Server.Request, params : {}, context : Middlewares.Me } => Try({ email : Str, agents : List({ id : Str, name : Str, space : Str }) }, Endpoint.Refusal)
get! = |{ context, .. }| {
	grants = OAuth.grants!(User(context.user))?
	Ok({ email: context.email, agents: grants.map(|grant| { id: grant.id, name: grant.client_name, space: grant.tenant }) })
}
