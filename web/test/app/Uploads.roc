## For the tests (`Actions.rocx`): rules a checked endpoint reads its arg by (`Endpoint.checked`,
## D-093), with the three methods packages/forms' `Form` has: a title and a photo's URL, a form's
## fields both. Its arg is sent as those fields (D-249), and a field holding a file's URL as that file.
## One with no title isn't written, as a form's value made into another isn't: it goes as JSON.
Uploads := [Rules].{
	Upload : { title : Str, photo : Str }

	parse : Uploads, List({ name : Str, value : Str }) -> Try(Upload, List(Str))
	parse = |_, fields| {
		value_of = |name| fields.find_first(|field| field.name == name).map_ok(|field| field.value)
		match value_of("title") {
			Ok(title) =>
				match value_of("photo") {
					Ok(photo) => Ok({ title: title, photo: photo })
					Err(_) => Err(["photo"])
				}
			Err(_) => Err(["title"])
		}
	}

	write : Uploads, Upload -> Try(List({ name : Str, value : Str }), [Unwritten])
	write = |_, upload| if (upload.title.is_empty()) Err(Unwritten) else Ok([{ name: "title", value: upload.title }, { name: "photo", value: upload.photo }])

	json_schema : Uploads -> Str
	json_schema = |_| "{\"type\":\"object\",\"properties\":{\"title\":{\"type\":\"string\"},\"photo\":{\"type\":\"string\"}}}"
}
