import pf.Server
import pf.Endpoint
import pf.Log

## GET /away: a link that leaves the site through an endpoint (a provider's sign-in starts so),
## noted each time it runs (`e2e away`).
get! : { request : Server.Request, params : {}, context : { started : Str } } => Try(Server.Response, Endpoint.Refusal)
get! = |_| {
	Log.info!("e2e away", {})
	Ok(Server.redirect("http://localhost:9/elsewhere"))
}
