import pf.Server
import pf.Endpoint
import ../../../../Account
import ../../../../Middlewares
import ../../../../Pages
import ../../../../Store
import ../../../../Token

## GET /api/settings: your personal access tokens (never the tokens themselves), and the MCP
## server's address, for connecting a client.
get! : { request : Server.Request, params : {}, context : Middlewares.Me } => Try(Pages.Settings, Endpoint.Refusal)
get! = |{ context, .. }| {
	tokens = Store.tokens!(context.person.id)?
	Ok({ email: context.person.email, mcp: "${Account.origin!({})}/mcp", tokens })
}

## POST /api/settings, from its form (`name`, and `write`, a box: ticked, the token may write too;
## left unticked, it sends nothing, which is `Bool.False`): a new personal access token. The token
## itself is in this answer, and nowhere else, ever: only its SHA-256 is kept.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : { name : Str, write : Bool } } => Try(Token.Made, Endpoint.Refusal)
post! = |{ context, body, .. }|
	match Token.name_of(body.name) {
		Err(why) => Err(BadRequest(why))
		Ok(name) => {
			made = Account.make_token!(context.person.id, { name, read_only: !body.write })?
			Ok(made)
		}
	}
