## Written by rocx build from the app's routes/: each endpoint and channel of Api with its handler,
## for the server's router alone. Code that calls an endpoint sends Api's (`Endpoint.send!`, which
## the server answers in-process, behind the endpoint's middleware). Edit the routes.
import pf.Endpoint
import Api
import Route_ApiJobsIdServer
import Route_ApiServer

Handlers := [].{
	## GET /admin/jobs/api, from routes/api/+server.roc
	get_api = |params| Endpoint.bind(Api.get_api(params), |request, context, {}| Route_ApiServer.get!({ request: request, params: params, context: context }))

	## POST /admin/jobs/api, from routes/api/+server.roc
	post_api = |params| Endpoint.bind(Api.post_api(params), |request, context, body| Route_ApiServer.post!({ request: request, params: params, context: context, body: body }))

	## GET /admin/jobs/api, its events, from routes/api/+server.roc
	events_api = |params| Endpoint.bind(Api.events_api(params), |request, context, {}| Route_ApiServer.events!({ request: request, params: params, context: context }))

	## GET /admin/jobs/api/jobs/[id], from routes/api/jobs/[id]/+server.roc
	get_jobs_id = |params| Endpoint.bind(Api.get_jobs_id(params), |request, context, {}| Route_ApiJobsIdServer.get!({ request: request, params: params, context: context }))

}

# rocx: generated from the routes: rocx build writes it.
