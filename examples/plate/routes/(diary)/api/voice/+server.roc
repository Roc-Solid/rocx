import pf.Server
import pf.Endpoint
import ../../../../Accounts
import ../../../../I18n
import ../../../../Plate
import ../../../../Query
import ../../../../Store
import ../../../../Voice

## GET /api/voice: whether the server can work out what is said, today, the meal the time of day
## suggests, and the recipe it is for, when the page is asked for one (`?recipe=`).
get! : { request : Server.Request, params : {}, context : Accounts.Person } => Try(Plate.Microphone, Endpoint.Refusal)
get! = |{ request, context, .. }| {
	recipe =
		match Query.value(request.query, "recipe") {
			"" => ""
			id => Store.recipe!(context.id, English, I64.from_str(id).map_err(|_| NotFound)?)?.name
		}
	Ok({ on: Voice.on!(), today: Store.today!(context.id)?, meal: Store.meal_now!(context.id)?, recipe })
}

## POST /api/voice: the foods in what was said, as Claude works them out (`Voice.understand!`).
## Nothing is kept yet: the page shows them, and posts what is left of them to `/api/spoken`.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : { said : Str } } => Try(Plate.Heard, Endpoint.Refusal)
post! = |{ request, body, context, .. }| {
	said = body.said.trim()
	if !Voice.on!() {
		Err(I18n.refused("said", "voice-off"))
	} else if said.is_empty() {
		Err(I18n.refused("said", "voice-none"))
	} else if said.count_utf8_bytes() > Voice.most {
		Err(I18n.refused("said", "voice-long"))
	} else {
		Voice.understand!({ owner: context.id, language: I18n.language(I18n.of_request(request)) }, said).map_err(|Failed| I18n.refused("said", "voice-failed"))
	}
}
