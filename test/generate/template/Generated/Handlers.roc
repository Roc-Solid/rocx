## Written by rocx build from the app's routes/: each endpoint and channel of Api with its handler,
## for the server's router alone. Code that calls an endpoint sends Api's (`Endpoint.send!`, which
## the server answers in-process, behind the endpoint's middleware). Edit the routes.
import pf.Endpoint
import Api
import Route_ApiMeServer
import Route_ApiSignInCodeServer
import Route_ApiSignInLinkServer
import Route_ApiSignInMailServer
import Route_ApiSignInServer
import Route_SignedInApiAccountServer
import Route_SignedInApiAccountTwoFactorConfirmServer
import Route_SignedInApiAccountTwoFactorOffServer
import Route_SignedInApiAccountTwoFactorServer

Handlers := [].{
	## POST /api/account/two-factor/confirm, from routes/(signed-in)/api/account/two-factor/confirm/+server.roc
	post_account_two_factor_confirm = |params| Endpoint.bind(Api.post_account_two_factor_confirm(params), |request, context, body| Route_SignedInApiAccountTwoFactorConfirmServer.post!({ request: request, params: params, context: context, body: body }))

	## POST /api/account/two-factor/off, from routes/(signed-in)/api/account/two-factor/off/+server.roc
	post_account_two_factor_off = |params| Endpoint.bind(Api.post_account_two_factor_off(params), |request, context, body| Route_SignedInApiAccountTwoFactorOffServer.post!({ request: request, params: params, context: context, body: body }))

	## POST /api/account/two-factor, from routes/(signed-in)/api/account/two-factor/+server.roc
	post_account_two_factor = |params| Endpoint.bind(Api.post_account_two_factor(params), |request, context, body| Route_SignedInApiAccountTwoFactorServer.post!({ request: request, params: params, context: context, body: body }))

	## GET /api/sign-in/code, from routes/api/sign-in/code/+server.roc
	get_sign_in_code = |params| Endpoint.bind(Api.get_sign_in_code(params), |request, context, {}| Route_ApiSignInCodeServer.get!({ request: request, params: params, context: context }))

	## GET /api/sign-in/link, from routes/api/sign-in/link/+server.roc
	get_sign_in_link = |params| Endpoint.bind(Api.get_sign_in_link(params), |request, context, {}| Route_ApiSignInLinkServer.get!({ request: request, params: params, context: context }))

	## POST /api/sign-in/mail, from routes/api/sign-in/mail/+server.roc
	post_sign_in_mail = |params| Endpoint.bind(Api.post_sign_in_mail(params), |request, context, body| Route_ApiSignInMailServer.post!({ request: request, params: params, context: context, body: body }))

	## GET /api/account, from routes/(signed-in)/api/account/+server.roc
	get_account = |params| Endpoint.bind(Api.get_account(params), |request, context, {}| Route_SignedInApiAccountServer.get!({ request: request, params: params, context: context }))

	## POST /api/account, from routes/(signed-in)/api/account/+server.roc
	post_account = |params| Endpoint.bind(Api.post_account(params), |request, context, body| Route_SignedInApiAccountServer.post!({ request: request, params: params, context: context, body: body }))

	## GET /api/me, from routes/api/me/+server.roc
	get_me = |params| Endpoint.bind(Api.get_me(params), |request, context, {}| Route_ApiMeServer.get!({ request: request, params: params, context: context }))

	## GET /api/sign-in, from routes/api/sign-in/+server.roc
	get_sign_in = |params| Endpoint.bind(Api.get_sign_in(params), |request, context, {}| Route_ApiSignInServer.get!({ request: request, params: params, context: context }))

}

# rocx: generated from the routes: rocx build writes it.
