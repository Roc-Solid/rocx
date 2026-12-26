import pf.Server
import pf.Endpoint
import auth.Auth
Route_ApiSignInCodeServer := [].{
## GET /api/sign-in/code: whom the sign-in waiting in this browser for its code is for (their
## address); 410 when none waits (it waited over ten minutes, or there was none).
get! : { request : Server.Request, params : {}, context : {} } => Try({ email : Str }, Endpoint.Refusal)
get! = |{ request, .. }|
	match Auth.waiting!(request) {
		Ok(waiting) =>
			match Auth.user!(waiting.user) {
				Ok(user) => Ok({ email: user.email })
				Err(NotFound) => Err(Status(410, "Sign in again."))
				Err(DbErr(why)) | Err(BadRow(why)) => Err(Failed(why))
			}
		Err(SignedOut) => Err(Status(410, "No sign-in is waiting for a code here. Sign in again."))
	}
}

# rocx: generated from ../routes/api/sign-in/code/+server.roc: edit that file, not this one. Line N here is line N there.
