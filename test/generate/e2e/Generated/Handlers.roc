## Written by rocx build from the app's routes/: each endpoint and channel of Api with its handler,
## for the server's router alone. Code that calls an endpoint sends Api's (`Endpoint.send!`, which
## the server answers in-process, behind the endpoint's middleware). Edit the routes.
import pf.Endpoint
import Api
import Route_ApiHitServer
import Route_ApiThingsIdServer
import Route_AwayServer
import Route_MembersApiMembersServer

Handlers := [].{
	## GET /api/hit, from routes/api/hit/+server.roc
	get_hit = |params| Endpoint.bind(Api.get_hit(params), |request, context, {}| Route_ApiHitServer.get!({ request: request, params: params, context: context }))

	## GET /api/members, from routes/(members)/api/members/+server.roc
	get_members = |params| Endpoint.bind(Api.get_members(params), |request, context, {}| Route_MembersApiMembersServer.get!({ request: request, params: params, context: context }))

	## GET /away, from routes/away/+server.roc
	get_away = |params| Endpoint.bind(Api.get_away(params), |request, context, {}| Route_AwayServer.get!({ request: request, params: params, context: context }))

	## GET /api/things/[id], from routes/api/things/[id]/+server.roc
	get_things_id = |params| Endpoint.bind(Api.get_things_id(params), |request, context, {}| Route_ApiThingsIdServer.get!({ request: request, params: params, context: context }))

}

# rocx: generated from the routes: rocx build writes it.
