## The app's MCP server (/mcp) as an AI client talks to it: JSON-RPC over Streamable HTTP, with a
## personal access token (`""` for none), and what it answers read a field at a time
## (packages/tools' `JsonValue`).
import pf.Http
import pf.Test
import tools.JsonValue

JsonRpc := [].{

	## A POST to /mcp of `body` (a JSON-RPC message's text) with `token`: the HTTP answer.
	send! = |token, body| {
		auth = if (token.is_empty()) [] else [{ name: "authorization", value: "Bearer ${token}" }]
		headers = [{ name: "content-type", value: "application/json" }, { name: "accept", value: "application/json, text/event-stream" }].concat(auth)
		Test.fetch!("/mcp", { method: Post, headers, body: Http.plain_text(body), redirect: Manual })
	}

	## A JSON-RPC request to /mcp (`params` as JSON's text): the HTTP answer.
	ask! = |token, method, params| JsonRpc.send!(token, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":${Json.to_str(method)},\"params\":${params}}")

	## A JSON-RPC request's message, answered with a 200 (anything else, `Err(Status(status, text))`).
	message! = |token, method, params| {
		answer = JsonRpc.ask!(token, method, params)?
		if answer.status == 200 {
			Ok(JsonValue.parse(answer.text())?)
		} else {
			Err(Status(answer.status, answer.text()))
		}
	}

	## A JSON-RPC request's result (one that answers an error is `Err(RpcError(…))`).
	result! = |token, method, params| {
		message = JsonRpc.message!(token, method, params)?
		match message.get("result") {
			Ok(result) => Ok(result)
			Err(Missing) => Err(RpcError(JsonValue.to_str(message)))
		}
	}

	## Whether a JSON-RPC request is answered with an error.
	refused! = |token, method, params| {
		message = JsonRpc.message!(token, method, params)?
		Ok(message.get("error").is_ok())
	}

	## A tool's answer: what it says (its structured content, `Said`) or, for a tool error, why
	## (`Refused`).
	call! = |token, name, args| {
		result = JsonRpc.result!(token, "tools/call", "{\"name\":${Json.to_str(name)},\"arguments\":${args}}")?
		if result.get("isError") == Ok(Boolean(Bool.True)) {
			Ok(Refused(JsonRpc.text_at(result, ["content"], 0, "text")))
		} else {
			Ok(Said(result.get("structuredContent") ?? Null))
		}
	}

	## What a tool says, as a Roc type (`said : { title : Str }`); its refusal, `Err(ToolRefused(why))`.
	said! = |token, name, args| {
		answer = JsonRpc.call!(token, name, args)?
		match answer {
			Said(value) => Ok(JsonValue.decode(value)?)
			Refused(why) => Err(ToolRefused(why))
		}
	}

	## The items of an array (none, for anything else).
	items : JsonValue -> List(JsonValue)
	items = |value|
		match value {
			Array(list) => list
			_ => []
		}

	## The names of an object's fields (none, for anything else).
	keys : JsonValue -> List(Str)
	keys = |value|
		match value {
			Object(fields) => fields.map(|field| field.name)
			_ => []
		}

	## The value at the fields `path` inside `value` (`Null` where there is none).
	at : JsonValue, List(Str) -> JsonValue
	at = |value, path| path.fold(value, |so_far, name| so_far.get(name) ?? Null)

	## The text of the field `field` of the `n`-th item of the array at `path`, "" for none.
	text_at : JsonValue, List(Str), U64, Str -> Str
	text_at = |value, path, n, field| {
		item = JsonRpc.items(JsonRpc.at(value, path)).get(n) ?? Null
		(item.get(field) ?? Null).to_text() ?? ""
	}

	## The text at the fields `path`, "" for none.
	text : JsonValue, List(Str) -> Str
	text = |value, path| JsonRpc.at(value, path).to_text() ?? ""

	## Whether two values are the same JSON, whatever the order of an object's fields.
	same : JsonValue, JsonValue -> Bool
	same = |a, b|
		match (a, b) {
			(Object(xs), Object(ys)) =>
				xs.len() == ys.len() and xs.all(
					|x| match ys.find_first(|y| y.name == x.name) {
						Ok(y) => JsonRpc.same(x.value, y.value)
						Err(_) => Bool.False
					},
				)
			(Array(xs), Array(ys)) => xs.len() == ys.len() and List.map2(xs, ys, JsonRpc.same).all(|each| each)
			_ => a == b
		}
}
