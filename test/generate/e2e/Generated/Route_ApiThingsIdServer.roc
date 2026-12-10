import pf.Server
import pf.Endpoint
Route_ApiThingsIdServer := [].{
## GET /api/things/<id>, for JSON: a thing; one that isn't there, 404; a shelf that is down, 503.
get! : { request : Server.Request, params : { id : Str }, context : { started : Str } } => Try(Str, Endpoint.Refusal)
get! = |{ params, .. }|
	match params.id {
		"gone" => Err(NotFound)
		"down" => Err(Status(503, "the shelf is down"))
		id => Ok("Thing ${id}")
	}
}

# rocx: generated from ../routes/api/things/[id]/+server.roc: edit that file, not this one. Line N here is line N there.
