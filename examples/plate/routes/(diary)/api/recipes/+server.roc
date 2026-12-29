import pf.Server
import pf.Endpoint
import ../../../../Accounts
import ../../../../Plate
import ../../../../PlateForm
import ../../../../Store
import ../../../../Generated/Paths

## GET /api/recipes: every recipe, by name, with what a serving has.
get! : { request : Server.Request, params : {}, context : Accounts.Person } => Try(List(Plate.Card), Endpoint.Refusal)
get! = |{ context, .. }| Ok(Store.recipes!(context.id)?)

## What POST /api/recipes is sent: a name and servings, read and checked by `PlateForm.recipe`
## (D-093).
post_body = PlateForm.recipe

## POST /api/recipes: a recipe of no ingredients yet, from the new recipe form, and on to it.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : PlateForm.Recipe } => Try(Server.Response, Endpoint.Refusal)
post! = |{ body, context, .. }| {
	id = Store.add_recipe!(context.id, body)?
	Ok(Server.redirect(Paths.recipes_id({ id: id })))
}
