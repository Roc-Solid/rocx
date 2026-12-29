import pf.Server
import pf.Endpoint
import time.Date
import ../../../../Accounts
import ../../../../I18n
import ../../../../Links
import ../../../../PlateForm
import ../../../../Store
import ../../../../Generated/Paths

## What POST /api/spoken is sent: where to (a day and a meal, or a recipe), and the foods as JSON,
## read and checked by `PlateForm.spoken` (D-093).
post_body = PlateForm.spoken

## POST /api/spoken: the foods someone said, as they were left on the page, into a meal on a day or a
## recipe, then on to it. A food the database hasn't got is made first, the person's own. The numbers
## come from the page, so each is checked again (`Plate.sayable`), and a food's own are the
## database's.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : PlateForm.Spoken } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, body, context, .. }| {
	items = PlateForm.sayings(body.items)
	match I64.from_str(body.recipe) {
		Ok(recipe) => {
			Store.add_spoken!(context.id, I18n.of_request(request), Recipe(recipe), items)?
			Ok(Server.redirect(Paths.recipes_id({ id: recipe })))
		}
		Err(_) => {
			day = Date.to_iso_str(body.day)
			Store.add_spoken!(context.id, I18n.of_request(request), Meal({ day, meal: body.meal }), items)?
			Ok(Server.redirect(Links.diary(day, Store.today!(context.id)?)))
		}
	}
}
