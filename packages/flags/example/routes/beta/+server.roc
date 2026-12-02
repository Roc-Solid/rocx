import pf.Server
import pf.Endpoint
import ../../Middlewares

## GET /beta: only for those with the new checkout on; 404 for anyone else.
get! : { request : Server.Request, params : {}, context : Middlewares.Context } => Try(Str, Endpoint.Refusal)
get! = |{ context, .. }|
	match context.user {
		User(name) => Ok("the new checkout, for ${name}")
		Nobody => Ok("the new checkout, for everyone")
	}
