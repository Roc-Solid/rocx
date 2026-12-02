import crypto.Base64
import tools.JsonValue

## A message of a conversation with the model: who says it (`User`, or the model, `Assistant`) and
## its content blocks, as the Messages API has them (text, the model's thinking, a tool's use and its
## result). The model's own messages are kept exactly as they came, thinking and all: the API reads
## them again in the next turn of the conversation, and refuses some that were changed.
##
## A conversation is a `List(Message)`; `save` writes one as JSON text to keep (in `Kv`, a table),
## `load` reads it back.
Message := { role : [User, Assistant], content : List(JsonValue) }.{
	is_eq : _

	## The user's message: `text`.
	user : Str -> Message
	user = |said| { role: User, content: [text_block(said)] }

	## A part of the user's message: text, an image (its bytes and type: `image/jpeg`, `image/png`,
	## `image/gif` or `image/webp`), or a PDF's bytes.
	Part : [Text(Str), Image({ data : List(U8), mime : Str }), Pdf(List(U8))]

	## A file sent with a prompt (`Ai.Request`'s `files`): an image, or a PDF.
	File : [Image({ data : List(U8), mime : Str }), Pdf(List(U8))]

	## The user's message of its parts, in order: text, images and PDFs, sent as base64. Text that is
	## empty is left out (the API refuses an empty text block). The API reads images and documents
	## best before the text about them; with several, a line of text before each names it.
	##
	##     Message.user_with([Image({ data: photo, mime: "image/jpeg" }), Text("What's on this receipt?")])
	user_with : List(Message.Part) -> Message
	user_with = |parts| { role: User, content: parts.keep_oks(part_block) }

	## A message of the model's, of text alone: an earlier answer, written by the app.
	assistant : Str -> Message
	assistant = |said| { role: Assistant, content: [text_block(said)] }

	## A message of its content blocks, as the API writes them.
	of_blocks : [User, Assistant], List(JsonValue) -> Message
	of_blocks = |role, content| { role: role, content: content }

	## Who says the message.
	role_of : Message -> [User, Assistant]
	role_of = |message| message.role

	## Its content blocks, as the API writes them.
	blocks : Message -> List(JsonValue)
	blocks = |message| message.content

	## Its text: its text blocks' text, joined, without the model's thinking or its tools' use.
	text : Message -> Str
	text = |message|
		Str.join_with(
			message.content.keep_oks(
				|block|
					if block.get("type") == Ok(String("text")) {
						block.get("text")?.to_text().map_err(|_| Missing)
					} else {
						Err(Missing)
					},
			),
			"",
		)

	## The message as the API takes it: `{"role":"user","content":[…]}`.
	to_json : Message -> JsonValue
	to_json = |message| {
		role =
			match message.role {
				User => "user"
				Assistant => "assistant"
			}
		Object([{ name: "role", value: String(role) }, { name: "content", value: Array(message.content) }])
	}

	## A message the API (or `to_json`) wrote. Content that is text alone (`"content":"Hi"`) is one
	## text block.
	from_json : JsonValue -> Try(Message, [InvalidJson(Str)])
	from_json = |value| {
		role =
			match value.get("role") {
				Ok(String("user")) => User
				Ok(String("assistant")) => Assistant
				_ => return Err(InvalidJson("a message's role is user or assistant"))
			}
		match value.get("content") {
			Ok(Array(content)) => Ok({ role: role, content: content })
			Ok(String(said)) => Ok({ role: role, content: [text_block(said)] })
			_ => Err(InvalidJson("a message's content is a list of blocks, or text"))
		}
	}

	## A conversation as JSON text, to keep.
	save : List(Message) -> Str
	save = |messages| JsonValue.to_str(Array(messages.map(Message.to_json)))

	## A conversation `save` wrote.
	load : Str -> Try(List(Message), [InvalidJson(Str)])
	load = |kept_text|
		match JsonValue.parse(kept_text)? {
			Array(items) => {
				var $messages = []
				for item in items {
					$messages = $messages.append(Message.from_json(item)?)
				}
				Ok($messages)
			}
			_ => Err(InvalidJson("a conversation is a list of messages"))
		}
}

## A part as a content block: `Missing` for empty text.
part_block : Message.Part -> Try(JsonValue, [Missing])
part_block = |part|
	match part {
		Text(said) => if (said.is_empty()) Err(Missing) else Ok(text_block(said))
		Image({ data, mime }) => Ok(Object([{ name: "type", value: String("image") }, { name: "source", value: base64_source(mime, data) }]))
		Pdf(data) => Ok(Object([{ name: "type", value: String("document") }, { name: "source", value: base64_source("application/pdf", data) }]))
	}

## Bytes as a content block's source: base64, with their type.
base64_source : Str, List(U8) -> JsonValue
base64_source = |mime, data| Object([{ name: "type", value: String("base64") }, { name: "media_type", value: String(mime) }, { name: "data", value: String(Base64.encode(data)) }])

## A text block.
text_block : Str -> JsonValue
text_block = |said| Object([{ name: "type", value: String("text") }, { name: "text", value: String(said) }])

expect Message.text(Message.user("Hi")) == "Hi"

expect JsonValue.to_str(Message.to_json(Message.user("Hi"))) == "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"Hi\"}]}"

# Thinking and a tool's use aren't its text; two text blocks are.
expect {
	blocks = [
		Object([{ name: "type", value: String("thinking") }, { name: "thinking", value: String("hmm") }, { name: "signature", value: String("s") }]),
		text_block("Let me look. "),
		Object([{ name: "type", value: String("tool_use") }, { name: "id", value: String("t1") }, { name: "name", value: String("find") }, { name: "input", value: Object([]) }]),
		text_block("Found it."),
	]
	Message.text(Message.of_blocks(Assistant, blocks)) == "Let me look. Found it."
}

# A conversation saved and loaded is the same, exactly.
expect {
	thinking = Object([{ name: "type", value: String("thinking") }, { name: "thinking", value: String("") }, { name: "signature", value: String("EqQBCgIYAhIM") }])
	conversation = [Message.user("Hi"), Message.of_blocks(Assistant, [thinking, text_block("Hello")])]
	Message.load(Message.save(conversation)) == Ok(conversation)
}

expect Message.from_json(Object([{ name: "role", value: String("user") }, { name: "content", value: String("Hi") }])) == Ok(Message.user("Hi"))

# Images and PDFs, as the API takes them, before the text; empty text left out.
expect {
	message = Message.user_with([Image({ data: [1, 2, 3], mime: "image/png" }), Pdf([37, 80, 68, 70]), Text(""), Text("What are these?")])
	JsonValue.to_str(Message.to_json(message)) == "{\"role\":\"user\",\"content\":[{\"type\":\"image\",\"source\":{\"type\":\"base64\",\"media_type\":\"image/png\",\"data\":\"AQID\"}},{\"type\":\"document\",\"source\":{\"type\":\"base64\",\"media_type\":\"application/pdf\",\"data\":\"JVBERg==\"}},{\"type\":\"text\",\"text\":\"What are these?\"}]}" and Message.text(message) == "What are these?"
}
