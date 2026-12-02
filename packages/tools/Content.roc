import crypto.Base64
import JsonValue

## What a tool answers with, and what a prompt's message holds: text; an image or a sound, its bytes
## and their type; a link to a resource the agent can read (`resources/read`); or a resource's
## contents in full.
Content := [
	Text(Str),
	Image({ data : List(U8), mime : Str }),
	Audio({ data : List(U8), mime : Str }),
	Link({ uri : Str, name : Str, mime : Str, description : Str }),
	Embedded(Content.Contents),
].{
	is_eq : _

	## Some text.
	text : Str -> Content
	text = |said| Text(said)

	## An image: its bytes, and their type (`image/png`).
	image : List(U8), Str -> Content
	image = |data, mime| Image({ data: data, mime: mime })

	## A link to a resource: its URI and its name.
	link : Str, Str -> Content
	link = |uri, name| Link({ uri: uri, name: name, mime: "", description: "" })

	## A resource's contents, held whole (`Embedded`), as reading it gives them: its URI, its type,
	## and its text or bytes. packages/mcp's `Resource.Contents` is this.
	Contents : { uri : Str, mime : Str, body : [Text(Str), Blob(List(U8))] }

	## Contents as MCP writes them (`resources/read`, an embedded resource): text, or bytes as Base64.
	contents_json : Content.Contents -> JsonValue
	contents_json = |read| {
		body =
			match read.body {
				Text(said) => { name: "text", value: Ok(String(said)) }
				Blob(bytes) => { name: "blob", value: Ok(String(Base64.encode(bytes))) }
			}
		JsonValue.object_of([{ name: "uri", value: Ok(String(read.uri)) }, { name: "mimeType", value: JsonValue.text_unless_empty(read.mime) }, body])
	}

	## The content as MCP writes it (a `ContentBlock`).
	to_json : Content -> JsonValue
	to_json = |content|
		match content {
			Text(said) => Object([{ name: "type", value: String("text") }, { name: "text", value: String(said) }])
			Image(media) => Object([{ name: "type", value: String("image") }, { name: "data", value: String(Base64.encode(media.data)) }, { name: "mimeType", value: String(media.mime) }])
			Audio(media) => Object([{ name: "type", value: String("audio") }, { name: "data", value: String(Base64.encode(media.data)) }, { name: "mimeType", value: String(media.mime) }])
			Link(linked) =>
				JsonValue.object_of([
					{ name: "type", value: Ok(String("resource_link")) },
					{ name: "uri", value: Ok(String(linked.uri)) },
					{ name: "name", value: Ok(String(linked.name)) },
					{ name: "description", value: JsonValue.text_unless_empty(linked.description) },
					{ name: "mimeType", value: JsonValue.text_unless_empty(linked.mime) },
				])
			Embedded(contents) => Object([{ name: "type", value: String("resource") }, { name: "resource", value: Content.contents_json(contents) }])
		}
}

expect Content.to_json(Content.text("hi")) == Object([{ name: "type", value: String("text") }, { name: "text", value: String("hi") }])
expect Content.to_json(Content.image([1, 2, 3], "image/png")) == Object([{ name: "type", value: String("image") }, { name: "data", value: String("AQID") }, { name: "mimeType", value: String("image/png") }])
expect Content.to_json(Content.link("notes://note/1", "note 1")) == Object([{ name: "type", value: String("resource_link") }, { name: "uri", value: String("notes://note/1") }, { name: "name", value: String("note 1") }])
expect JsonValue.to_str(Content.to_json(Embedded({ uri: "notes://index", mime: "text/plain", body: Text("hi") }))) == "{\"type\":\"resource\",\"resource\":{\"uri\":\"notes://index\",\"mimeType\":\"text/plain\",\"text\":\"hi\"}}"
