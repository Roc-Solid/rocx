import pf.Server
import pf.Endpoint
import consent.Consent
import consent.ConsentServer
import ../../../../Middlewares
import ../../../../Privacy

## GET /api/later/<user>: what `user` left analytics as on their account, read with no cookie of
## theirs, as a job that counts something they did later would ask (`account_choice!`).
get! : { request : Server.Request, params : { user : Str }, context : Middlewares.Context } => Try(Consent.Choice, Endpoint.Refusal)
get! = |{ params, .. }|
	match ConsentServer.account_choice!(Privacy.consent, User(params.user), Analytics) {
		Ok(choice) => Ok(choice)
		Err(ConsentErr(why)) => Err(Failed(why))
	}
