import pf.Server
import pf.Endpoint
import ../../../../../Accounts
import ../../../../../Store

## POST /api/ingredients/delete: an ingredient out of its recipe, which its food then follows.
## Gone already is no problem.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : { id : Str } } => Try({}, Endpoint.Refusal)
post! = |{ body, context, .. }| {
	_ = Store.remove_ingredient!(context.id, body.id)?
	Ok({})
}
