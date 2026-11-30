import pf.Server
import pf.Endpoint
import ../../../Entry
import ../../../Visitor

## POST /api/rooms, from a set on the host's page (`set`, its id): a new room for it, and on to its
## screen. A `set` that isn't a whole number is refused before the handler runs (400, naming it).
post! : { request : Server.Request, params : {}, context : Visitor.Context, body : { set : I64 } } => Try(Server.Response, Endpoint.Refusal)
post! = |{ context, body, .. }| Entry.open!(context, body.set)
