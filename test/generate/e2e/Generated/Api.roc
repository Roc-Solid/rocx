## Written by rocx build from the app's routes/: the app's contract. Each endpoint a +server.roc has,
## as a function of its params: its method, its URL and the types its handler's annotation gives,
## and nothing it does, so any module may import it (`Endpoint.publish!`, `Endpoint.read!`). The
## handlers are Generated/Handlers'. Edit the routes.
import pf.Endpoint
import pf.Server

Api := [].{
	## GET /api/hit, from routes/api/hit/+server.roc
	get_hit : {} -> Endpoint(context, {}, Str)
	get_hit = |_params| Endpoint.remote("GET", "/api/hit")

	## GET /api/members, from routes/(members)/api/members/+server.roc
	get_members : {} -> Endpoint(context, {}, Str)
	get_members = |_params| Endpoint.remote("GET", "/api/members")

	## GET /away, from routes/away/+server.roc
	get_away : {} -> Endpoint(context, {}, Server.Response)
	get_away = |_params| Endpoint.remote("GET", "/away")

	## GET /api/things/[id], from routes/api/things/[id]/+server.roc
	get_things_id : { id : Str } -> Endpoint(context, {}, Str)
	get_things_id = |params| Endpoint.remote("GET", "/api/things/${Server.encode_segment(params.id)}")

}

# rocx: generated from the routes: rocx build writes it.
