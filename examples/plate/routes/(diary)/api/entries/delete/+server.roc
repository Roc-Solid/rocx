import pf.Server
import pf.Endpoint
import ../../../../../Accounts
import ../../../../../Store

## POST /api/entries/delete: an entry off the diary. Each entry's remove button is a form that
## posts here. Without JavaScript the browser posts it, and goes back to the day (a 303, which
## `Endpoint.respond!` sends a plain form); with it, the runtime sends it with fetch, and the entry
## is gone from the page before the answer is in. Deleting one that's gone already is no problem.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : { id : Str } } => Try({}, Endpoint.Refusal)
post! = |{ body, context, .. }| {
	_ = Store.unlog!(context.id, body.id)?
	Ok({})
}
