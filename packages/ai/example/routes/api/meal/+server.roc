import pf.Server
import pf.Endpoint
import ai.Ai

## POST /api/meal: a meal described in words, and perhaps photographed (a form with a file,
## `photo`), read into a record (`Ai.extract!`): each food, about how much of it, and its calories,
## as the model reckons them.
post! : { request : Server.Request, params : {}, context : c, body : { text : Str } } => Try({ items : List({ food : Str, grams : U32, kcal : U32 }), total_kcal : U32 }, Endpoint.Refusal)
post! = |{ request, body, .. }| {
	files =
		match Server.file(request, "photo") {
			Ok(photo) => [Image({ data: photo.bytes, mime: photo.type })]
			Err(_) => []
		}
	match Ai.extract!({ system: "Read the meal the user describes, or shows in the photo, into its foods, one item per food (two eggs are one item): its name, about how many grams of it, and its calories. Reckon a usual portion when no amount is given. total_kcal is the items' calories added up.", prompt: body.text, files: files, effort: Low }, Ai.schema([])) {
		Ok(meal) => Ok(meal)
		Err(problem) => Err(Status(502, Ai.explain(problem)))
	}
}
