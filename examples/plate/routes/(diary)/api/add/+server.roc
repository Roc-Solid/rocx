import pf.Server
import pf.Endpoint
import ../../../../Accounts
import ../../../../I18n
import ../../../../Plate
import ../../../../Query
import ../../../../Store

## GET /api/add: a search of the foods (`?q=oats`), for a day and a meal (`?day=…&meal=…`, today and
## the meal the time suggests when they're left out): the best 30 matches; before a search, the 12
## foods logged most lately.
get! : { request : Server.Request, params : {}, context : Accounts.Person } => Try(Plate.Search, Endpoint.Refusal)
get! = |{ request, context, .. }| {
	query = Query.value(request.query, "q").trim()
	today = Store.today!(context.id)?
	asked_day = Query.value(request.query, "day")
	asked_meal = Query.value(request.query, "meal")
	meal = if (asked_meal.is_empty()) Store.meal_now!(context.id)? else Plate.meal_of(asked_meal)
	language = I18n.language(I18n.of_request(request))
	hits = Store.search!(context.id, language, query, { limit: 30, except: 0 })?
	recent = if (query.is_empty()) Store.recent!(context.id, language, 12)? else []
	Ok({ query, day: if (asked_day.is_empty()) today else asked_day, today, meal, hits, recent })
}
