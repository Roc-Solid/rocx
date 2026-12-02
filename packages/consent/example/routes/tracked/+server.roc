import pf.Server
import pf.Endpoint
import consent.ConsentServer
import ../../Middlewares
import ../../Privacy

## GET /tracked: whether the server may count this reader, as a middleware that tracks from the
## server asks before it does.
get! : { request : Server.Request, params : {}, context : Middlewares.Context } => Try({ analytics : Bool, marketing : Bool }, Endpoint.Refusal)
get! = |{ request, context, .. }|
	Ok({
		analytics: ConsentServer.granted!(Privacy.consent, request, context.user, Analytics),
		marketing: ConsentServer.granted!(Privacy.consent, request, context.user, Marketing),
	})
