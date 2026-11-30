import pf.Server
import pf.Endpoint
import auth.Auth
import ../../../../../Middlewares
import ../../../../../Store
import ../../../../../Generated/Paths

## POST /api/settings/everywhere: signed out on every browser, this one too (packages/auth's
## `Auth.sign_out_everywhere!` ends every session of yours), and on to signing in again. Tokens
## stay: revoke those one by one. Its form is a plain one (`data-rocx-reload`), so the browser loads
## the sign-in page whole, and nothing of the signed-in pages stays in it.
post! : { request : Server.Request, params : {}, context : Middlewares.Me, body : {} } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, context, .. }|
	match Auth.sign_out_everywhere!(context.person.id.to_str()) {
		Ok(_) => Ok(Auth.sign_out!(request, Server.redirect(Paths.sign_in)))
		Err(DbErr(why)) => Err(Store.refused(DbErr(why)))
	}
