import pf.Server
import pf.Endpoint
import pf.Router
import ai.Ai

## POST /api/meal: a meal described in words, and perhaps photographed (a form with a file,
## `photo`), read into a record (`Ai.extract_with_cost!`): each food, about how much of it, and its
## calories, as the model reckons them, and what reading it cost. An answer that didn't fit was
## billed too, and its refusal says so.
post! : { request : Server.Request, params : {}, context : c, body : { text : Str } } => Try({ items : List({ food : Str, grams : U32, kcal : U32 }), total_kcal : U32, cost_usd : Dec }, Endpoint.Refusal)
post! = |{ request, body, .. }| {
	# The page reads nothing again: this answer is all that changed, and reading `GET /api` again
	# would start a new chat.
	Router.revalidate!([])
	files =
		match Server.file(request, "photo") {
			Ok(photo) => [Image({ data: photo.bytes, mime: photo.type })]
			Err(_) => []
		}
	read : { result : Try({ items : List({ food : Str, grams : U32, kcal : U32 }), total_kcal : U32 }, Ai.Problem([])), cost_usd : Dec }
	read = Ai.extract_with_cost!({ system: "Read the meal the user describes, or shows in the photo, into its foods, one item per food (two eggs are one item): its name, about how many grams of it, and its calories. Reckon a usual portion when no amount is given. total_kcal is the items' calories added up.", prompt: body.text, files: files, effort: Low }, Ai.schema([]))
	match read.result {
		Ok(meal) => Ok({ items: meal.items, total_kcal: meal.total_kcal, cost_usd: read.cost_usd })
		Err(problem) => Err(Status(502, "${Ai.explain(problem)} (${read.cost_usd.to_str()} USD spent)"))
	}
}
