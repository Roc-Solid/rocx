import pf.Server
import pf.Endpoint
import auth.Auth
import ../Middlewares
Route_SignedInApiAccountTwoFactorOffServer := [].{
## POST /api/account/two-factor/off: a code the authenticator app shows now, or a recovery code,
## turns two-factor sign-in off.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : { code : Str } } => Try({}, Endpoint.Refusal)
post! = |{ context, body, .. }|
	match Auth.two_factor_disable!(context.user.id, body.code)? {
		Disabled => Ok({})
		WrongCode => Err(BadRequest("That code didn't work: enter the one your app shows now, or a recovery code."))
		NotOn => Err(Conflict("Two-factor sign-in is off already."))
		TooManyTries => Err(Status(429, "Too many wrong codes in a row. Wait a quarter of an hour, then try again."))
	}
}

# rocx: generated from ../routes/(signed-in)/api/account/two-factor/off/+server.roc: edit that file, not this one. Line N here is line N there.
