import pf.Server
import pf.Endpoint
import auth.Auth
import ../../../Middlewares

## GET /password: whether the user has a password, so a form asks for the current one only then.
get! : { request : Server.Request, params : {}, context : Middlewares.Me } => Try({ has_password : Bool }, Endpoint.Refusal)
get! = |{ context, .. }| Ok({ has_password: Auth.has_password!(context.user)? })

## POST /password: sets the user's password, or changes it given the current one (`current`, which
## a user without one leaves empty). Every session of theirs ends (`Auth.password!`), and this
## browser gets a new one (`Auth.switch!`), on to the home page. The person's own request only:
## an admin acting as them is refused (403).
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : { current : Str, password : Str } } => Try({}, Endpoint.Refusal)
post! = |{ request, context, body, .. }|
	if context.user != context.real_user {
		Err(Forbidden)
	} else if Auth.has_password!(context.user)? and !(Auth.password_right!(context.user, body.current)?) {
		Err(BadRequest("That isn't your current password."))
	} else {
		match Auth.password!(context.user, body.password)? {
			Changed => Err(Answer(Auth.switch!(request, Server.redirect("/"), context.user)?))
			TooShort => Err(BadRequest("A password needs at least eight characters."))
		}
	}
