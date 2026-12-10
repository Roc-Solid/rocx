import pf.Server
import pf.Endpoint
import pf.Time
import auth.Auth
import ../Accounts
import ../Middlewares
Route_SignedInApiAccountServer := [].{
## GET /api/account: the signed-in user's address, their sessions (a browser each), the newest first
## (whether it is this browser's, and when it started), and their two-factor sign-in: `Off`,
## `Pending` (set up, waiting for the app's first code: the key, and the URI its QR code holds) or
## `On` (with the recovery codes left). Signed-in requests only (the group's `+middleware.roc`,
## around the page at /account too): it is the user's own.
get! : { request : Server.Request, params : {}, context : Middlewares.Me } => Try({ email : Str, sessions : List({ id : Str, current : Bool, started : Str }), two_factor : [Off, Pending({ secret : Str, uri : Str }), On({ recovery_codes : U64 })] }, Endpoint.Refusal)
get! = |{ context, .. }| {
	sessions = Auth.sessions!(context.user.id)?
	two_factor = two_factor!(context.user)?
	now = Time.now_millis!()
	Ok({ email: context.user.email, sessions: sessions.map(|session| { id: session.id, current: session.id == context.session, started: Accounts.ago(now, session.created_ms) }), two_factor: two_factor })
}

## `user`'s two-factor sign-in, for the page.
two_factor! : Accounts.User => Try([Off, Pending({ secret : Str, uri : Str }), On({ recovery_codes : U64 })], [DbErr(Str), BadRow(Str)])
two_factor! = |user|
	match Auth.two_factor!(user.id)? {
		On({ recovery_codes, .. }) => Ok(On({ recovery_codes: recovery_codes }))
		Pending =>
			match Auth.two_factor_pending!(user.id, user.email)? {
				Pending(key) => Ok(Pending(key))
				NotPending => Ok(Off)
			}
		Off => Ok(Off)
	}

## POST /api/account, from the account page's "Sign out everywhere" form: signed out everywhere,
## this browser too, and on to the sign-in page. Its answer is its own (a redirect that clears the
## session's cookie), so the page posts a form to it and reads nothing back.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : {} } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, context, .. }| {
	_ = Auth.sign_out_everywhere!(context.user.id)?
	Ok(Auth.sign_out!(request, Server.redirect("/sign-in")))
}
}

# rocx: generated from ../routes/(signed-in)/api/account/+server.roc: edit that file, not this one. Line N here is line N there.
