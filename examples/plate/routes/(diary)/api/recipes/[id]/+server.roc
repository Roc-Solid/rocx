import pf.Server
import pf.Endpoint
import ../../../../../Accounts
import ../../../../../I18n
import ../../../../../Plate
import ../../../../../PlateForm
import ../../../../../Query
import ../../../../../Store

## GET /api/recipes/:id: the recipe, its ingredients each with what its amount has, and the foods a
## search for another ingredient finds (`?q=`; the recipe itself left out, and those made with it).
get! : { request : Server.Request, params : { id : I64 }, context : Accounts.Person } => Try(Plate.Kitchen, Endpoint.Refusal)
get! = |{ request, params, context, .. }| {
	language = I18n.language(I18n.of_request(request))
	recipe = Store.recipe!(context.id, language, params.id)?
	query = Query.value(request.query, "q").trim()
	hits = Store.search!(context.id, language, query, { limit: 12, except: recipe.id })?
	Ok({ recipe, query, hits })
}

## What POST /api/recipes/:id is sent: the recipe's name, servings and notes, read and checked by
## `PlateForm.recipe_edit` (D-093).
post_body = PlateForm.recipe_edit

## POST /api/recipes/:id: the recipe's name, servings and notes changed, from its page's form.
post! : { request : Server.Request, params : { id : I64 }, context : Accounts.Person, body : PlateForm.RecipeEdit } => Try({}, Endpoint.Refusal)
post! = |{ params, body, context, .. }| Ok(Store.save_recipe!(context.id, params.id, body)?)
