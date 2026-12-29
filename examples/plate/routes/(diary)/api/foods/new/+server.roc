import pf.Server
import pf.Endpoint
import ../../../../../Accounts
import ../../../../../I18n
import ../../../../../Links
import ../../../../../PlateForm
import ../../../../../Query
import ../../../../../Store

## What POST /api/foods/new is sent: a food as its packet says it, read and checked by
## `PlateForm.food` (D-093).
post_body = PlateForm.food

## POST /api/foods/new: a food of your own, from the food form, as its packet says it, kept as what
## 100 g of it has; then on to its page, to log it to the day and meal the form was opened for
## (its `then_day` and `then_meal` fields). A barcode another food has already is refused.
post! : { request : Server.Request, params : {}, context : Accounts.Person, body : PlateForm.Food } => Try(Server.Response, Endpoint.Refusal)
post! = |{ request, body, context, .. }| {
	food = body
	taken = if (food.barcode.is_empty()) Bool.False else Store.by_barcode!(context.id, food.barcode)? != Missing
	if taken {
		Err(I18n.refused("barcode", "barcode-taken"))
	} else {
		per = |amount| amount * 100.0 / food.per
		extras =
			[(Fibre, food.fiber), (Sugars, food.sugars), (SatFat, food.sat_fat), (Sodium, food.sodium)]
				.keep_oks(|(nutrient, amount)| amount.map_ok(|known| { nutrient, amount: per(known) }).map_err(|_| Unknown))
		portion =
			match food.serving_grams {
				Ok(grams) => Ok({ label: if (food.serving.is_empty()) "1 serving" else food.serving, grams })
				Err(Missing) => Err(Missing)
			}
		id =
			Store.add_food!(
				context.id,
				{
					source: Mine,
					name: food.name,
					name_pl: "",
					brand: food.brand,
					barcode: food.barcode,
					per100: { kcal: per(food.kcal), protein: per(food.protein), carbs: per(food.carbs), fat: per(food.fat) },
					extras,
					portion,
				},
			)?
		# Where to go after: the form's own fields, beside the food's.
		posted = Server.text_of(request)
		Ok(Server.redirect(Links.food(id, { day: Query.value(posted, "then_day"), meal: Query.value(posted, "then_meal") })))
	}
}
