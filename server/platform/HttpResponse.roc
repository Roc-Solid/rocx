## What another server answered a request (`Http.fetch!`): `Http.Response`, which apps name it as.
## It is a module of its own, not a type inside `Http`, because a type's methods share its module's
## scope: its `json` and `bytes` would meet `Http.json` and `Http.bytes`, the bodies a request sends.
HttpResponse := { status : U16, ok : Bool, headers : List({ name : Str, value : Str }), body : List(U8) }.{

	## The answer to a request: `ok` from its `status`.
	new : U16, List({ name : Str, value : Str }), List(U8) -> HttpResponse
	new = |status, headers, body| { status, ok: status >= 200 and status < 300, headers, body }

	## The first header called `name` (in any case), or `Err(Missing)`.
	header : HttpResponse, Str -> Try(Str, [Missing])
	header = |res, name| {
		wanted = name.with_ascii_lowercased()
		match res.headers.find_first(|each| each.name.with_ascii_lowercased() == wanted) {
			Ok(found) => Ok(found.value)
			Err(_) => Err(Missing)
		}
	}

	## The body as text, UTF-8: a byte that isn't is U+FFFD.
	text : HttpResponse -> Str
	text = |res| Str.from_utf8_lossy(res.body)

	## The body as JSON, read as the type wanted (`weather : Try({ high : I64 }, _)`), as `Json.parse`
	## reads it: `Err(InvalidJson(why))` if it isn't JSON, or isn't of that shape.
	json : HttpResponse -> Try(a, [InvalidJson(Str)]) where [a.Json.Parseable([InvalidJson(Str)])]
	json = |res| Json.parse(Str.from_utf8_lossy(res.body))

	## The body as it came, bytes.
	bytes : HttpResponse -> List(U8)
	bytes = |res| res.body
}

expect HttpResponse.new(200, [], []).ok
expect HttpResponse.new(299, [], []).ok
expect !HttpResponse.new(199, [], []).ok
expect !HttpResponse.new(300, [], []).ok
expect !HttpResponse.new(404, [], []).ok
expect HttpResponse.new(200, [{ name: "content-type", value: "text/plain" }, { name: "x-empty", value: "" }], []).header("Content-Type") == Ok("text/plain")
expect HttpResponse.new(200, [{ name: "content-type", value: "text/plain" }, { name: "x-empty", value: "" }], []).header("x-empty") == Ok("")
expect HttpResponse.new(200, [], []).header("location") == Err(Missing)
expect HttpResponse.new(200, [], [104, 105, 255]).text() == "hi\u(FFFD)"
expect HttpResponse.new(200, [], [0, 255]).bytes() == [0, 255]
expect {
	read : Try({ high : I64, sky : Str }, [InvalidJson(Str)])
	read = HttpResponse.new(200, [], "{\"high\":21,\"sky\":\"clear\"}".to_utf8()).json()
	read == Ok({ high: 21, sky: "clear" })
}
expect {
	read : Try({ high : I64 }, [InvalidJson(Str)])
	read = HttpResponse.new(200, [], "<html>".to_utf8()).json()
	read.is_err()
}
expect {
	read : Try({ high : I64 }, [InvalidJson(Str)])
	read = HttpResponse.new(200, [], "{\"high\":\"warm\"}".to_utf8()).json()
	read.is_err()
}
