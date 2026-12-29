import pf.Server
import pf.Endpoint
import ../../../../Accounts
import ../../../../Plate
import ../../../../Query
import ../../../../Store

## GET /api/trends: each of the last 7, 30 or 90 days (`?days=30`; a week otherwise) with what was
## eaten, today's targets, and the weights logged in that time.
get! : { request : Server.Request, params : {}, context : Accounts.Person } => Try(Plate.Trends, Endpoint.Refusal)
get! = |{ request, context, .. }| {
	range = Plate.range_of(Query.value(request.query, "days"))
	totals = Store.totals!(context.id, range)?
	weights = Store.weights!(context.id, range)?
	target = Store.aim!(context.id)?
	today = Store.today!(context.id)?
	Ok({ range, today, totals, target, weights })
}
