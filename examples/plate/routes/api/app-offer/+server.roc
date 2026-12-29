import pf.Server
import pf.Endpoint
import auth.Auth
import ../../../Accounts
import ../../../Phone

## GET /api/app-offer: whether to offer the Android app here: to someone signed in, in a browser on
## Android, when this server has the app and they haven't said "Not now" lately. Outside the diary's
## group, since the layout asks on every page, the sign-in page too.
get! : { request : Server.Request, params : {}, context : {} } => Try(Bool, Endpoint.Refusal)
get! = |{ request, .. }|
	Ok(Phone.on_android(request) and Phone.release!().is_ok() and Server.cookie(request, "app_offer").is_err() and (Accounts.open!() or Auth.session!(request).is_ok()))

## POST /api/app-offer: "Not now", kept in this browser's `app_offer` cookie for 30 days. The page then
## asks again, and the offer is gone.
post! : { request : Server.Request, params : {}, context : {}, body : {} } => Try(Server.Response, Endpoint.Refusal)
post! = |_| Ok(Server.set_cookie(Server.response({ status: 204, headers: [], body: Text("") }), "app_offer", "later", { ..Server.cookie_defaults, max_age_s: 30 * 86400 }))
