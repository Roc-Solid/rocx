import pf.Server
import pf.Endpoint
import ../../../../../Middlewares
import ../../../../../Store

## POST /api/settings/revoke, from a token's Revoke button (`id`): the token gone, so the next
## request with it is refused.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : { id : I64 } } => Try({ revoked : I64 }, Endpoint.Refusal)
post! = |{ context, body, .. }| {
	Store.revoke_token!(context.person.id, body.id)?
	Ok({ revoked: body.id })
}
