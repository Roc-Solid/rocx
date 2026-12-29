import tools.JsonValue
import Message

## One turn of the model's, put together from the events of its stream (`step`, an event's data at
## a time): its content blocks, why it stopped, and what it cost. While it comes, `step` says what
## there is to pass on: text as it is written (`Text`), a tool the model is about to use
## (`Calling`), and a progress note it wrote between tool calls (`Progress`).
##
## Each block is kept as the API wrote it, its deltas joined: a text block's text, a thinking block's
## thinking and signature (the API checks the signature when the conversation goes on), a tool use's
## input (its JSON, read once whole).
Turn := {
	id : Str,
	model : Str,
	blocks : List(Block),
	stop : Str,
	category : Str,
	usage : Usage,
	attempts : List({ kind : Str, model : Str, usage : Usage }),
	searches : U64,
}.{
	is_eq : _

	## What a turn cost: the tokens read (`input`; `cache_read` of them from the prompt cache, and
	## `cache_write` written to it) and the tokens written (`output`, thinking too).
	Usage : { input : U64, output : U64, cache_read : U64, cache_write : U64 }

	## What a turn says while it comes: text, as the model writes it; the name of a tool it is about
	## to use; and a progress note it wrote between its tool calls (a thinking block with text, which
	## the API sends when a call asks for `display: "updates"`).
	Heard : [Text(Str), Calling(Str), Progress(Str)]

	## Why a turn stopped: it was done (`EndTurn`); it reached `max_tokens` (`MaxTokens`); it wants
	## its tools used (`ToolUse`); it paused a long turn, to be sent again to go on (`PauseTurn`); the
	## API couldn't hold its answer to the schema asked for (`SchemaUnmet`: `Ai.extract!`'s alone); it
	## declined (`Refusal`, with the API's category, "" for none); or another reason, as the API
	## names it.
	Stop : [EndTurn, MaxTokens, StopSequence, ToolUse, PauseTurn, SchemaUnmet, Refusal(Str), Other(Str)]

	## A turn before its first event.
	start : Turn
	start = { id: "", model: "", blocks: [], stop: "", category: "", usage: { input: 0, output: 0, cache_read: 0, cache_write: 0 }, attempts: [], searches: 0 }

	## The turn after one more event (its data), and what to pass on. An `error` event is `Failed`,
	## with the error's type (`overloaded_error`) and message.
	step : Turn, Str -> Try({ turn : Turn, heard : List(Turn.Heard) }, [Failed(Str, Str), InvalidJson(Str)])
	step = |turn, data| {
		event = JsonValue.parse(data)?
		quiet = |changed| Ok({ turn: changed, heard: [] })
		match event.get("type") {
			Ok(String("message_start")) => {
				started = event.get("message") ?? Null
				quiet({
					..turn,
					id: text_at(started, "id"),
					model: text_at(started, "model"),
					usage: counted(turn.usage, started.get("usage") ?? Null),
					attempts: attempts_in(started.get("usage") ?? Null) ?? turn.attempts,
				})
			}
			Ok(String("content_block_start")) => {
				index = count_at(event, "index")
				given = event.get("content_block") ?? Null
				fields =
					match given {
						Object(each) => each
						_ => []
					}
				kind = text_at(given, "type")
				block = { start: fields, kind: kind, text: text_at(given, "text"), thinking: text_at(given, "thinking"), signature: text_at(given, "signature"), json: "" }
				blocks = if (index < turn.blocks.len()) replaced(turn.blocks, index, block) else turn.blocks.append(block)
				heard = if (kind == "tool_use") [Calling(text_at(given, "name"))] else []
				Ok({ turn: { ..turn, blocks: blocks }, heard: heard })
			}
			Ok(String("content_block_delta")) => {
				index = count_at(event, "index")
				delta = event.get("delta") ?? Null
				match turn.blocks.get(index) {
					Ok(block) =>
						match delta.get("type") {
							Ok(String("text_delta")) => {
								said = text_at(delta, "text")
								Ok({ turn: { ..turn, blocks: replaced(turn.blocks, index, { ..block, text: Str.concat(block.text, said) }) }, heard: if (said.is_empty()) [] else [Text(said)] })
							}
							Ok(String("thinking_delta")) => quiet({ ..turn, blocks: replaced(turn.blocks, index, { ..block, thinking: Str.concat(block.thinking, text_at(delta, "thinking")) }) })
							Ok(String("signature_delta")) => quiet({ ..turn, blocks: replaced(turn.blocks, index, { ..block, signature: Str.concat(block.signature, text_at(delta, "signature")) }) })
							# What a text cites (a web search's sources), kept: the next turn sends it back.
							Ok(String("citations_delta")) => {
								cited =
									match object(block.start).get("citations") {
										Ok(Array(before)) => before
										_ => []
									}
								quiet({ ..turn, blocks: replaced(turn.blocks, index, { ..block, start: with_field(block.start, "citations", Array(cited.append(delta.get("citation") ?? Null))) }) })
							}
							Ok(String("input_json_delta")) => quiet({ ..turn, blocks: replaced(turn.blocks, index, { ..block, json: Str.concat(block.json, text_at(delta, "partial_json")) }) })
							_ => quiet(turn)
						}
					Err(_) => quiet(turn)
				}
			}
			Ok(String("content_block_stop")) => {
				index = count_at(event, "index")
				match turn.blocks.get(index) {
					Ok(block) if block.kind == "thinking" and is_progress(block.thinking) => Ok({ turn: turn, heard: [Progress(block.thinking.trim())] })
					_ => quiet(turn)
				}
			}
			Ok(String("message_delta")) => {
				delta = event.get("delta") ?? Null
				stop =
					match delta.get("stop_reason") {
						Ok(String(reason)) => reason
						_ => turn.stop
					}
				details = delta.get("stop_details") ?? (event.get("stop_details") ?? Null)
				quiet({ ..turn, stop: stop, category: text_at(details, "category"), usage: counted(turn.usage, event.get("usage") ?? Null), attempts: attempts_in(event.get("usage") ?? Null) ?? turn.attempts, searches: count_at((event.get("usage") ?? Null).get("server_tool_use") ?? Null, "web_search_requests") })
			}
			Ok(String("error")) => {
				error = event.get("error") ?? Null
				Err(Failed(text_at(error, "type"), text_at(error, "message")))
			}
			_ => quiet(turn)
		}
	}

	## Whether the turn has stopped: its `message_delta` said why. A stream that ends before then
	## broke off.
	stopped : Turn -> Bool
	stopped = |turn| !turn.stop.is_empty()

	## Why the turn stopped.
	stop_of : Turn -> Turn.Stop
	stop_of = |turn|
		match turn.stop {
			"end_turn" => EndTurn
			"max_tokens" => MaxTokens
			"stop_sequence" => StopSequence
			"tool_use" => ToolUse
			"pause_turn" => PauseTurn
			"schema_enforcement_failed" => SchemaUnmet
			"refusal" => Refusal(turn.category)
			other => Other(other)
		}

	## What the turn cost.
	usage_of : Turn -> Turn.Usage
	usage_of = |turn| turn.usage

	## How many web searches the API ran in it (`Ai.Request`'s `web_searches`), each paid for.
	searches_of : Turn -> U64
	searches_of = |turn| turn.searches

	## The model that wrote it, as the API names it (a fallback's, when one took over).
	model_of : Turn -> Str
	model_of = |turn| turn.model

	## What the turn is billed for, each attempt by the model that ran it: the turn's model and
	## usage; or, when a model declined and the API ran the request again on another (`fallbacks`),
	## each attempt the API lists (`usage.iterations`; `usage` is the last one's alone). A model that
	## declined before writing anything is billed only for the categories the API bills then
	## (`bio`, `frontier_llm`, `reasoning_extraction`), the turn's own refusal too; one that declined
	## partway through is billed.
	billed : Turn -> List({ model : Str, usage : Turn.Usage })
	billed = |turn| {
		# The turn ended declined: free when nothing was written first, but in a billed category.
		refused_free = |wrote| turn.stop == "refusal" and !wrote and !billed_before_output(turn.category)
		# An attempt the API lists with no model (`"model": null`: no fallback ran, the requested
		# model answered) ran on the turn's own.
		attempts = turn.attempts.map(|attempt| if (attempt.model.is_empty()) { ..attempt, model: turn.model } else attempt)
		if attempts.is_empty() {
			if (refused_free(!turn.blocks.is_empty())) [] else [{ model: turn.model, usage: turn.usage }]
		} else {
			# Why each model declined, in order: the `fallback` blocks' triggers.
			declined = turn.blocks.keep_if(|block| block.kind == "fallback").map(|block| text_at(object(block.start).get("trigger") ?? Null, "category"))
			last = attempts.len() - 1
			var $index = 0
			var $refused = 0
			var $billed = []
			for attempt in attempts {
				if $index < last and attempt.kind == "message" {
					category = declined.get($refused) ?? ""
					$refused = $refused + 1
					if attempt.usage.output > 0 or billed_before_output(category) {
						$billed = $billed.append({ model: attempt.model, usage: attempt.usage })
					}
				} else if !($index == last and refused_free(attempt.usage.output > 0)) {
					$billed = $billed.append({ model: attempt.model, usage: attempt.usage })
				}
				$index = $index + 1
			}
			$billed
		}
	}

	## The model's message: its content blocks, as the next turn sends them back. After a fallback
	## mid-turn (a `fallback` block, where another model took over), the thinking and tool uses
	## before it are left out, as the API asks; the `fallback` block stays where it was.
	message : Turn -> Message
	message = |turn| Message.of_blocks(Assistant, kept(turn).map(written))

	## The tools the model asked to use, in order: each use's id, the tool's name, and its input
	## (`InvalidJson` with the text the model wrote, when that isn't JSON).
	calls : Turn -> List({ id : Str, name : Str, input : Try(JsonValue, [InvalidJson(Str)]) })
	calls = |turn|
		kept(turn)
			.keep_if(|block| block.kind == "tool_use")
			.map(
				|block| {
					fields = Object(block.start)
					{ id: text_at(fields, "id"), name: text_at(fields, "name"), input: input_of(block) }
				},
			)
}

## A content block as it comes: the fields its start gave, and its deltas joined.
Block : { start : List({ name : Str, value : JsonValue }), kind : Str, text : Str, thinking : Str, signature : Str, json : Str }

## The blocks the next turn is sent: after the last `fallback` block, all; before it, none of the
## declining model's thinking or tool uses.
kept : Turn -> List(Block)
kept = |turn| {
	var $last = Err(NoFallback)
	var $index = 0
	for block in turn.blocks {
		if block.kind == "fallback" {
			$last = Ok($index)
		}
		$index = $index + 1
	}
	match $last {
		Ok(boundary) => {
			var $kept = []
			var $at = 0
			for block in turn.blocks {
				dropped = $at < boundary and ["thinking", "redacted_thinking", "tool_use"].contains(block.kind)
				if !dropped {
					$kept = $kept.append(block)
				}
				$at = $at + 1
			}
			$kept
		}
		Err(NoFallback) => turn.blocks
	}
}

## Whether a thinking block's text is a progress note: any text, but the one the API puts where
## work was cut off (`max_tokens`), which says nothing a page should show.
is_progress : Str -> Bool
is_progress = |text| {
	said = text.trim()
	!said.is_empty() and said != interrupted
}

interrupted : Str
interrupted = "This part of the response was interrupted before it finished."

## A block as the API wrote it, its deltas in.
written : Block -> JsonValue
written = |block|
	match block.kind {
		"text" => Object(with_field(block.start, "text", String(block.text)))
		"thinking" => Object(with_field(with_field(block.start, "thinking", String(block.thinking)), "signature", String(block.signature)))
		"tool_use" | "server_tool_use" => Object(with_field(block.start, "input", input_of(block) ?? Object([])))
		_ => Object(block.start)
	}

## A tool use's input: its JSON, once whole; the start's (`{}`) when no delta came.
input_of : Block -> Try(JsonValue, [InvalidJson(Str)])
input_of = |block|
	if block.json.trim().is_empty() {
		Ok(object(block.start).get("input") ?? Object([]))
	} else {
		match JsonValue.parse(block.json) {
			Ok(input) => Ok(input)
			Err(_) => Err(InvalidJson(block.json))
		}
	}

## The fields with the one called `name` set to `value`: in its place if it is there, else last.
with_field : List({ name : Str, value : JsonValue }), Str, JsonValue -> List({ name : Str, value : JsonValue })
with_field = |fields, name, value|
	if fields.any(|field| field.name == name) {
		fields.map(|field| if (field.name == name) { name: name, value: value } else field)
	} else {
		fields.append({ name: name, value: value })
	}

## A field that is text; "" if it isn't there, or isn't text.
text_at : JsonValue, Str -> Str
text_at = |value, key|
	match value.get(key) {
		Ok(String(said)) => said
		_ => ""
	}

## A field that is a count; 0 if it isn't there, or isn't one.
count_at : JsonValue, Str -> U64
count_at = |value, key|
	match value.get(key) {
		Ok(Number(written_as)) => U64.from_str(written_as) ?? 0
		_ => 0
	}

## The usage after a `usage` object: each count it gives replaces the one before (the API's
## counts are totals so far).
counted : Turn.Usage, JsonValue -> Turn.Usage
counted = |usage, given| {
	or_before = |key, before|
		match given.get(key) {
			Ok(Number(written_as)) => U64.from_str(written_as) ?? before
			_ => before
		}
	{
		input: or_before("input_tokens", usage.input),
		output: or_before("output_tokens", usage.output),
		cache_read: or_before("cache_read_input_tokens", usage.cache_read),
		cache_write: or_before("cache_creation_input_tokens", usage.cache_write),
	}
}

## Whether a refusal before any output is billed in its category (the API's, as of 2026-11-29).
billed_before_output : Str -> Bool
billed_before_output = |category| ["bio", "frontier_llm", "reasoning_extraction"].contains(category)

## The attempts a `usage` object lists (`iterations`, after a fallback): each one's kind
## (`message` for a model that declined, `fallback_message` for the one that answered), model and
## usage. `Missing` when it lists none.
attempts_in : JsonValue -> Try(List({ kind : Str, model : Str, usage : Turn.Usage }), [Missing])
attempts_in = |usage|
	match usage.get("iterations") {
		Ok(Array(entries)) if !entries.is_empty() => Ok(entries.map(|entry| { kind: text_at(entry, "type"), model: text_at(entry, "model"), usage: counted(Turn.start.usage, entry) }))
		_ => Err(Missing)
	}

## Each event in turn, from the start.
played : List(Str) -> Try({ turn : Turn, heard : List(Turn.Heard) }, [Failed(Str, Str), InvalidJson(Str)])
played = |events| {
	var $turn = Turn.start
	var $heard = []
	for event in events {
		next = Turn.step($turn, event)?
		$turn = next.turn
		$heard = $heard.concat(next.heard)
	}
	Ok({ turn: $turn, heard: $heard })
}

# A turn of thinking, text and a tool's use, its deltas joined.
expect {
	events = [
		"{\"type\":\"message_start\",\"message\":{\"id\":\"msg_1\",\"type\":\"message\",\"role\":\"assistant\",\"model\":\"claude-haiku-5-5\",\"content\":[],\"usage\":{\"input_tokens\":12,\"cache_read_input_tokens\":0,\"cache_creation_input_tokens\":0,\"output_tokens\":1}}}",
		"{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\",\"signature\":\"\"}}",
		"{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"signature_delta\",\"signature\":\"EqQB\"}}",
		"{\"type\":\"content_block_stop\",\"index\":0}",
		"{\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}",
		"{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"text_delta\",\"text\":\"Let me \"}}",
		"{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"text_delta\",\"text\":\"look.\"}}",
		"{\"type\":\"content_block_stop\",\"index\":1}",
		"{\"type\":\"content_block_start\",\"index\":2,\"content_block\":{\"type\":\"tool_use\",\"id\":\"toolu_1\",\"name\":\"find\",\"input\":{}}}",
		"{\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"q\\\": \\\"te\"}}",
		"{\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"a\\\"}\"}}",
		"{\"type\":\"content_block_stop\",\"index\":2}",
		"{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\",\"stop_sequence\":null},\"usage\":{\"output_tokens\":40}}",
		"{\"type\":\"message_stop\"}",
	]
	match played(events) {
		Ok({ turn, heard }) =>
			heard == [Text("Let me "), Text("look."), Calling("find")]
				and Turn.stop_of(turn) == ToolUse
				and Turn.usage_of(turn) == { input: 12, output: 40, cache_read: 0, cache_write: 0 }
				and Turn.model_of(turn) == "claude-haiku-5-5"
				and JsonValue.to_str(Message.to_json(Turn.message(turn))) == "{\"role\":\"assistant\",\"content\":[{\"type\":\"thinking\",\"thinking\":\"\",\"signature\":\"EqQB\"},{\"type\":\"text\",\"text\":\"Let me look.\"},{\"type\":\"tool_use\",\"id\":\"toolu_1\",\"name\":\"find\",\"input\":{\"q\":\"tea\"}}]}"
				and Turn.calls(turn) == [{ id: "toolu_1", name: "find", input: JsonValue.parse("{\"q\":\"tea\"}") }]
		Err(_) => Bool.False
	}
}

# With `fallbacks` on and no fallback run, the API lists the one attempt with `"model": null`
# (as of 2026-12-01): it is billed at the turn's model, not at none.
expect {
	events = [
		"{\"type\":\"message_start\",\"message\":{\"model\":\"claude-opus-5-6\",\"id\":\"msg_3\",\"usage\":{\"input_tokens\":12,\"cache_creation_input_tokens\":0,\"cache_read_input_tokens\":0,\"output_tokens\":8}}}",
		"{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"input_tokens\":12,\"cache_creation_input_tokens\":0,\"cache_read_input_tokens\":0,\"output_tokens\":18,\"iterations\":[{\"input_tokens\":12,\"output_tokens\":18,\"cache_read_input_tokens\":0,\"cache_creation_input_tokens\":0,\"type\":\"message\",\"model\":null}]}}",
	]
	match played(events) {
		Ok({ turn, .. }) => Turn.billed(turn) == [{ model: "claude-opus-5-6", usage: { input: 12, output: 18, cache_read: 0, cache_write: 0 } }]
		Err(_) => Bool.False
	}
}

# A refusal, with its category.
expect {
	events = [
		"{\"type\":\"message_start\",\"message\":{\"id\":\"msg_2\",\"model\":\"claude-opus-5-6\",\"usage\":{\"input_tokens\":5,\"output_tokens\":0}}}",
		"{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"refusal\",\"stop_details\":{\"type\":\"refusal\",\"category\":\"cyber\"}},\"usage\":{\"output_tokens\":0}}",
	]
	match played(events) {
		Ok({ turn, .. }) => Turn.stop_of(turn) == Refusal("cyber") and Turn.stopped(turn)
		Err(_) => Bool.False
	}
}

# A web search the API ran: its blocks and what the text cites go back as they came, and it is counted.
expect {
	events = [
		"{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"server_tool_use\",\"id\":\"srvtoolu_1\",\"name\":\"web_search\",\"input\":{}}}",
		"{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"query\\\":\\\"tea\\\"}\"}}",
		"{\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"web_search_tool_result\",\"tool_use_id\":\"srvtoolu_1\",\"content\":[]}}",
		"{\"type\":\"content_block_start\",\"index\":2,\"content_block\":{\"type\":\"text\",\"text\":\"\",\"citations\":[]}}",
		"{\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"citations_delta\",\"citation\":{\"url\":\"https://example.com\"}}}",
		"{\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"text_delta\",\"text\":\"Hot.\"}}",
		"{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":9,\"server_tool_use\":{\"web_search_requests\":1}}}",
	]
	match played(events) {
		Ok({ turn, .. }) =>
			Turn.searches_of(turn) == 1
				and JsonValue.to_str(Message.to_json(Turn.message(turn))) == "{\"role\":\"assistant\",\"content\":[{\"type\":\"server_tool_use\",\"id\":\"srvtoolu_1\",\"name\":\"web_search\",\"input\":{\"query\":\"tea\"}},{\"type\":\"web_search_tool_result\",\"tool_use_id\":\"srvtoolu_1\",\"content\":[]},{\"type\":\"text\",\"text\":\"Hot.\",\"citations\":[{\"url\":\"https://example.com\"}]}]}"
		Err(_) => Bool.False
	}
}

# An error event fails the turn.
expect Turn.step(Turn.start, "{\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}") == Err(Failed("overloaded_error", "Overloaded"))

# A tool use whose input isn't JSON: its text kept for the model, `{}` in the message.
expect {
	events = [
		"{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"tool_use\",\"id\":\"t\",\"name\":\"find\",\"input\":{}}}",
		"{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"q\\\": \"}}",
	]
	match played(events) {
		Ok({ turn, .. }) => Turn.calls(turn) == [{ id: "t", name: "find", input: Err(InvalidJson("{\"q\": ")) }]
		Err(_) => Bool.False
	}
}

# After a fallback mid-turn, the declining model's thinking goes; its text and the fallback stay.
expect {
	events = [
		"{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\",\"signature\":\"a\"}}",
		"{\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"text\",\"text\":\"Part\"}}",
		"{\"type\":\"content_block_start\",\"index\":2,\"content_block\":{\"type\":\"fallback\",\"from\":{\"model\":\"claude-opus-5-6\"},\"to\":{\"model\":\"claude-opus-5\"}}}",
		"{\"type\":\"content_block_start\",\"index\":3,\"content_block\":{\"type\":\"text\",\"text\":\"ly\"}}",
		"{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"}}",
	]
	match played(events) {
		Ok({ turn, .. }) => Turn.message(turn).blocks().map(|block| block.get("type") ?? Null) == [String("text"), String("fallback"), String("text")]
		Err(_) => Bool.False
	}
}

## The list with its item at `index` replaced (as it was, if there is none there).
replaced : List(a), U64, a -> List(a)
replaced = |items, index, item| items.set(index, item) ?? items

## An object of these fields.
object : List({ name : Str, value : JsonValue }) -> JsonValue
object = |fields| Object(fields)

# A progress note: a thinking block with text, heard when it ends; an empty one (reasoning, hidden)
# and the interrupted-work sentinel are not.
expect {
	events = [
		"{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\",\"signature\":\"\"}}",
		"{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"signature_delta\",\"signature\":\"a\"}}",
		"{\"type\":\"content_block_stop\",\"index\":0}",
		"{\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\",\"signature\":\"\"}}",
		"{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"Looking through \"}}",
		"{\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"your notes.\"}}",
		"{\"type\":\"content_block_stop\",\"index\":1}",
		"{\"type\":\"content_block_start\",\"index\":2,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"This part of the response was interrupted before it finished.\",\"signature\":\"b\"}}",
		"{\"type\":\"content_block_stop\",\"index\":2}",
	]
	match played(events) {
		Ok({ heard, .. }) => heard == [Progress("Looking through your notes.")]
		Err(_) => Bool.False
	}
}

# Without a fallback, the turn is billed as its model and usage.
expect {
	events = [
		"{\"type\":\"message_start\",\"message\":{\"id\":\"msg_3\",\"model\":\"claude-opus-5-6\",\"usage\":{\"input_tokens\":30,\"cache_read_input_tokens\":4,\"output_tokens\":1}}}",
		"{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":9}}",
	]
	match played(events) {
		Ok({ turn, .. }) => Turn.billed(turn) == [{ model: "claude-opus-5-6", usage: { input: 30, output: 9, cache_read: 4, cache_write: 0 } }]
		Err(_) => Bool.False
	}
}

# A model that declined before writing anything, then a fallback that answered: the attempts the API
# lists, each by its model; the declined one billed only in a category the API bills.
expect {
	declined_in = |category| [
		"{\"type\":\"message_start\",\"message\":{\"id\":\"msg_4\",\"model\":\"claude-opus-4-8\",\"usage\":{\"input_tokens\":412,\"output_tokens\":1}}}",
		"{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"fallback\",\"from\":{\"model\":\"claude-fable-5-2\"},\"to\":{\"model\":\"claude-opus-4-8\"},\"trigger\":{\"type\":\"refusal\",\"category\":\"${category}\"}}}",
		"{\"type\":\"content_block_stop\",\"index\":0}",
		"{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":264,\"iterations\":[{\"type\":\"message\",\"model\":\"claude-fable-5-2\",\"input_tokens\":535,\"output_tokens\":0,\"cache_read_input_tokens\":0,\"cache_creation_input_tokens\":0},{\"type\":\"fallback_message\",\"model\":\"claude-opus-4-8\",\"input_tokens\":412,\"output_tokens\":264,\"cache_read_input_tokens\":0,\"cache_creation_input_tokens\":0}]}}",
	]
	answered = { model: "claude-opus-4-8", usage: { input: 412, output: 264, cache_read: 0, cache_write: 0 } }
	free = played(declined_in("cyber")).map_ok(|{ turn, .. }| Turn.billed(turn))
	charged = played(declined_in("bio")).map_ok(|{ turn, .. }| Turn.billed(turn))
	free == Ok([answered]) and charged == Ok([{ model: "claude-fable-5-2", usage: { input: 535, output: 0, cache_read: 0, cache_write: 0 } }, answered])
}

# A refusal before any output is free, but in a category the API bills then; one partway through
# is billed.
expect {
	refused = |category, text| {
		streamed = if (text) ["{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"Sure\"}}", "{\"type\":\"content_block_stop\",\"index\":0}"] else []
		events = ["{\"type\":\"message_start\",\"message\":{\"id\":\"msg_5\",\"model\":\"claude-opus-5-6\",\"usage\":{\"input_tokens\":50,\"output_tokens\":0}}}"]
			.concat(streamed)
			.append("{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"refusal\",\"stop_details\":{\"type\":\"refusal\",\"category\":\"${category}\"}},\"usage\":{\"output_tokens\":${if (text) "3" else "0"}}}")
		played(events).map_ok(|{ turn, .. }| Turn.billed(turn).len())
	}
	refused("cyber", Bool.False) == Ok(0) and refused("bio", Bool.False) == Ok(1) and refused("cyber", Bool.True) == Ok(1)
}
