import pf.Endpoint
import pf.Server
import oauth.OAuth
import ../../../../Middlewares

## POST /api/revoke: an agent the person approved stops acting for them (`grant`), its tokens
## refused from then on; 404 for one that isn't theirs.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : { grant : Str } } => Try({}, Endpoint.Refusal)
post! = |{ context, body, .. }|
	match OAuth.revoke!({ grant: body.grant, of: User(context.user) })? {
		Revoked => Ok({})
		Missing => Err(NotFound)
	}
