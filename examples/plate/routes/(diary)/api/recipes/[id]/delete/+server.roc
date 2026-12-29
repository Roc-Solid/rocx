import pf.Server
import pf.Endpoint
import ../../../../../../Accounts
import ../../../../../../I18n
import ../../../../../../Store
import ../../../../../../Generated/Paths

## POST /api/recipes/:id/delete: the recipe gone, and on to the others. What was eaten of it stays in
## the diary. One that another recipe is made with is refused (422). Gone already is no problem.
post! : { request : Server.Request, params : { id : I64 }, context : Accounts.Person, body : {} } => Try(Server.Response, Endpoint.Refusal)
post! = |{ params, context, .. }|
	match Store.remove_recipe!(context.id, params.id)? {
		Removed => Ok(Server.redirect(Paths.recipes))
		Used(_) => Err(I18n.refused("recipe", "recipe-used"))
	}
