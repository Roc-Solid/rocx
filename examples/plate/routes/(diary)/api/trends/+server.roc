import pf.Server
import pf.Endpoint
import ../../../../Plate
import ../../../../Query
import ../../../../Store

## GET /api/trends: each of the last 7, 30 or 90 days (`?days=30`; a week otherwise) with what was
## eaten, today's targets, and the weights logged in that time.
get! : { request : Server.Request, params : {}, context : {} } => Try(Plate.Trends, Endpoint.Refusal)
get! = |{ request, .. }| {
	range = Plate.range_of(Query.value(request.query, "days"))
	totals = Store.totals!(range)?
	weights = Store.weights!(range)?
	target = Store.aim!({})?
	today = Store.today!({})?
	Ok({ range, today, totals, target, weights })
}
