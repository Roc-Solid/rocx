import pf.Server
import pf.Endpoint
import auth.Auth
import ../Middlewares
Route_SignedInApiAccountTwoFactorServer := [].{
## POST /api/account/two-factor: sets up two-factor sign-in: a new secret for an authenticator app,
## which the account page shows (as a QR code, and as a key to type in) until the app's first code
## turns it on (`confirm/`). Signed-in requests only: it is the user's own.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : {} } => Try({}, Endpoint.Refusal)
post! = |{ context, .. }|
	match Auth.two_factor_start!(context.user.id, context.user.email)? {
		Started(_) => Ok({})
		AlreadyOn => Err(Conflict("Two-factor sign-in is on already."))
		NotOffered => Err(NotFound)
	}
}

# rocx: generated from ../routes/(signed-in)/api/account/two-factor/+server.roc: edit that file, not this one. Line N here is line N there.
