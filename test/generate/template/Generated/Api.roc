## Written by rocx build from the app's routes/: the app's contract. Each endpoint a +server.roc has,
## as a function of its params: its method, its URL and the types its handler's annotation gives,
## and nothing it does, so any module may import it (`Endpoint.publish!`, `Endpoint.read!`). The
## handlers are Generated/Handlers'. Edit the routes.
import pf.Endpoint
import pf.Server

Api := [].{
	## POST /api/account/two-factor/confirm, from routes/(signed-in)/api/account/two-factor/confirm/+server.roc
	post_account_two_factor_confirm : {} -> Endpoint(context, { code : Str }, { recovery_codes : List(Str) })
	post_account_two_factor_confirm = |_params| Endpoint.remote("POST", "/api/account/two-factor/confirm")

	## POST /api/account/two-factor/off, from routes/(signed-in)/api/account/two-factor/off/+server.roc
	post_account_two_factor_off : {} -> Endpoint(context, { code : Str }, {})
	post_account_two_factor_off = |_params| Endpoint.remote("POST", "/api/account/two-factor/off")

	## POST /api/account/two-factor, from routes/(signed-in)/api/account/two-factor/+server.roc
	post_account_two_factor : {} -> Endpoint(context, {}, {})
	post_account_two_factor = |_params| Endpoint.remote("POST", "/api/account/two-factor")

	## GET /api/sign-in/code, from routes/api/sign-in/code/+server.roc
	get_sign_in_code : {} -> Endpoint(context, {}, { email : Str })
	get_sign_in_code = |_params| Endpoint.remote("GET", "/api/sign-in/code")

	## GET /api/sign-in/link, from routes/api/sign-in/link/+server.roc
	get_sign_in_link : {} -> Endpoint(context, {}, { email : Str })
	get_sign_in_link = |_params| Endpoint.remote("GET", "/api/sign-in/link")

	## POST /api/sign-in/mail, from routes/api/sign-in/mail/+server.roc
	post_sign_in_mail : {} -> Endpoint(context, { email : Str, then : Str }, { sent : Str })
	post_sign_in_mail = |_params| Endpoint.remote("POST", "/api/sign-in/mail")

	## GET /api/account, from routes/(signed-in)/api/account/+server.roc
	get_account : {} -> Endpoint(context, {}, { email : Str, sessions : List({ id : Str, current : Bool, started : Str }), two_factor : [Off, Pending({ secret : Str, uri : Str }), On({ recovery_codes : U64 })] })
	get_account = |_params| Endpoint.remote("GET", "/api/account")

	## POST /api/account, from routes/(signed-in)/api/account/+server.roc
	post_account : {} -> Endpoint(context, {}, Server.Response)
	post_account = |_params| Endpoint.remote("POST", "/api/account")

	## GET /api/me, from routes/api/me/+server.roc
	get_me : {} -> Endpoint(context, {}, { email : Str })
	get_me = |_params| Endpoint.remote("GET", "/api/me")

	## GET /api/sign-in, from routes/api/sign-in/+server.roc
	get_sign_in : {} -> Endpoint(context, {}, { providers : List({ name : Str, label : Str, path : Str }), dev : Bool })
	get_sign_in = |_params| Endpoint.remote("GET", "/api/sign-in")

}

# rocx: generated from the routes: rocx build writes it.
