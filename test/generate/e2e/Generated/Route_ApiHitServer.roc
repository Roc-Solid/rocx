import pf.Server
import pf.Endpoint
import pf.Log
Route_ApiHitServer := [].{
## GET /api/hit: an endpoint with an effect, which the server's log notes each time it runs
## (`e2e hit`): a link to it must run it once when it is followed, and never when it is hovered.
get! : { request : Server.Request, params : {}, context : { started : Str } } => Try(Str, Endpoint.Refusal)
get! = |_| {
	Log.info!("e2e hit", {})
	Ok("hit")
}
}

# rocx: generated from ../routes/api/hit/+server.roc: edit that file, not this one. Line N here is line N there.
