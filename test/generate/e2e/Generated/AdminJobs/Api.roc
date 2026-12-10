## Written by rocx build from the app's routes/: the app's contract. Each endpoint a +server.roc has,
## as a function of its params: its method, its URL and the types its handler's annotation gives,
## and nothing it does, so any module may import it (`Endpoint.publish!`, `Endpoint.read!`). The
## handlers are Generated/Handlers'. Edit the routes.
import pf.Endpoint
import pf.Server
import admin.JobsView
import pf.Events

Api := [].{
	## GET /admin/jobs/api, from routes/api/+server.roc
	get_api : {} -> Endpoint(context, {}, JobsView.View)
	get_api = |_params| Endpoint.remote("GET", "/admin/jobs/api")

	## POST /admin/jobs/api, from routes/api/+server.roc
	post_api : {} -> Endpoint(context, JobsView.Action, Str)
	post_api = |_params| Endpoint.remote("POST", "/admin/jobs/api")

	## GET /admin/jobs/api, its events (`Endpoint.listen!`), from routes/api/+server.roc
	events_api : {} -> Endpoint(context, {}, Events(Str))
	events_api = |_params| Endpoint.remote("GET", "/admin/jobs/api")

	## GET /admin/jobs/api/jobs/[id], from routes/api/jobs/[id]/+server.roc
	get_jobs_id : { id : I64 } -> Endpoint(context, {}, JobsView.Detail)
	get_jobs_id = |params| Endpoint.remote("GET", "/admin/jobs/api/jobs/${Server.encode_param(params.id)}")

}

# rocx: generated from the routes: rocx build writes it.
