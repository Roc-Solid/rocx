import pf.Server
import pf.Endpoint
import time.Date
import ../../../../../Accounts
import ../../../../../I18n
import ../../../../../Links
import ../../../../../Plate
import ../../../../../PlateForm
import ../../../../../Store

## GET /api/foods/:id: the food (what 100 g has, its portions), today, and the meal the time of day
## suggests, which the page's form starts at unless its address says another. The id is a number
## (`params : { id : I64 }`, D-092): a path whose part isn't one is a 404 before this runs.
get! : { request : Server.Request, params : { id : I64 }, context : Accounts.Person } => Try(Plate.Pick, Endpoint.Refusal)
get! = |{ request, params, context, .. }| {
	food = Store.food!(context.id, I18n.language(I18n.of_request(request)), params.id)?
	today = Store.today!(context.id)?
	meal = Store.meal_now!(context.id)?
	Ok({ food, today, meal })
}

## What POST /api/foods/:id is sent: an amount, a meal and a day, read and checked by
## `PlateForm.amount` (D-093).
post_body = PlateForm.amount

## POST /api/foods/:id: an amount of the food logged to a meal on a day, from the food's page, then
## on to that day of the diary; or the form's issues (422), shown under its fields. What the amount
## has is worked out from the food as it is now, and kept with the entry (`Store.log!`).
post! : { request : Server.Request, params : { id : I64 }, context : Accounts.Person, body : PlateForm.Amount } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, params, body, context, .. }| {
	day = Date.to_iso_str(body.day)
	_ = Store.log!(context.id, I18n.of_request(request), { food: params.id, day, meal: body.meal, count: body.amount, unit: body.unit })?
	today = Store.today!(context.id)?
	Ok(Server.redirect(Links.diary(day, today)))
}
