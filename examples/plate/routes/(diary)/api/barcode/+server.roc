import pf.Server
import pf.Endpoint
import pf.Log
import ../../../../Accounts
import ../../../../I18n
import ../../../../Links
import ../../../../OpenFoodFacts
import ../../../../PlateForm
import ../../../../Query
import ../../../../Store

## What POST /api/barcode is sent: a barcode, read and checked by `PlateForm.barcode` (D-093).
post_body = PlateForm.barcode

## POST /api/barcode: the food with a barcode, from the barcode form, and on to its page. One the
## diary has already is found in the database; any other is asked of Open Food Facts once, and kept
## as a food (source `Off`). One Open Food Facts doesn't know, or can't give the energy of, is
## refused under the field (422), and the page offers to make it yourself.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : Str } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, body, context, .. }| {
	code = body
	# Where to go after the food's page: the form's own fields, beside the barcode.
	posted = Server.text_of(request)
	then = { day: Query.value(posted, "then_day"), meal: Query.value(posted, "then_meal") }
	match Store.by_barcode!(context.id, code)? {
		Found(food) => Ok(Server.redirect(Links.food(food.id, then)))
		Missing =>
			match OpenFoodFacts.lookup!(code) {
				Ok(product) => {
					id = Store.add_food!(context.id, { source: Off, name: product.name, name_pl: product.name_pl, brand: product.brand, barcode: code, per100: product.per100, extras: product.extras, portion: product.portion })?
					Log.info!("found on Open Food Facts", { barcode: code, name: product.name })
					Ok(Server.redirect(Links.food(id, then)))
				}
				Err(NotFound) => refused("barcode-unknown")
				Err(Unreadable(why)) => {
					Log.warn!("Open Food Facts' product can't be kept", { barcode: code, why })
					refused("barcode-unreadable")
				}
				Err(Unreachable(why)) => {
					Log.warn!("Open Food Facts couldn't be asked", { barcode: code, why })
					refused("barcode-unreachable")
				}
			}
	}
}

## The form refused, with why under the barcode: one of the app's own reasons (`I18n.refused`).
refused : Str -> Try(Server.Response, Endpoint.Refusal)
refused = |key| Err(I18n.refused("barcode", key))
