import pf.Server
import pf.Endpoint
import auth.Auth
import ../Middlewares
Route_SignedInApiAccountTwoFactorConfirmServer := [].{
## POST /api/account/two-factor/confirm: the code the authenticator app shows turns two-factor
## sign-in on. The answer is the user's ten recovery codes, which the page shows this once.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : { code : Str } } => Try({ recovery_codes : List(Str) }, Endpoint.Refusal)
post! = |{ context, body, .. }|
	match Auth.two_factor_confirm!(context.user.id, body.code)? {
		Confirmed(codes) => Ok({ recovery_codes: codes })
		WrongCode => Err(BadRequest("That isn't the code your app shows. Enter the newest one."))
		NotStarted => Err(Conflict("Set it up again: that key has gone."))
		AlreadyOn => Err(Conflict("Two-factor sign-in is on already."))
	}
}

# rocx: generated from ../routes/(signed-in)/api/account/two-factor/confirm/+server.roc: edit that file, not this one. Line N here is line N there.
